import Foundation
import Photos
import UIKit
import Vision

/// Per-asset analysis result, persisted between launches so rescans are fast.
struct ScanEntry: Codable {
    var mod: Double        // asset.modificationDate (epoch seconds) at analysis time
    var hash: Int64        // 64-bit difference hash, bit pattern
    var prev: String?      // localIdentifier of the previous asset (by date)
    var dist: Float?       // Vision feature-print distance to `prev`
    var rev: Int           // Vision feature print revision used for `dist`
    var sig: Data?         // fine signature, only for duplicate candidates
    var bytes: Int64?      // file size, only for duplicate candidates
    var quality: ShotQuality?   // only for members of similar groups
}

struct GroupResult: @unchecked Sendable {
    var duplicates: [[PHAsset]] = []
    var similar: [[PHAsset]] = []
    var quality: [String: ShotQuality] = [:]
    var unread = 0         // photos that could not be opened (only in iCloud)
}

/// Finds duplicates (perceptual hash confirmed by a fine comparison) and similar shots (Vision
/// feature prints of neighbours in time). Only reads. A lock lets one operation run at a time.
final class SimilarityScanner: @unchecked Sendable {
    /// Photos by date, then screenshots by date, so a screenshot does not split a photo series.
    private(set) var assets: [PHAsset] = []
    private var entries: [String: ScanEntry] = [:]
    private let cacheURL: URL
    private let busy = NSLock()

    static let revision: Int = {
        if #available(iOS 17.0, *) { return 2 }
        return 1
    }()

    /// Base distance threshold for "similar". Revision 2 prints are normalised (0…2),
    /// revision 1 prints are not.
    static var baseThreshold: Float { revision >= 2 ? 0.50 : 15.0 }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheURL = dir.appendingPathComponent("scan-cache-2.plist")
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("scan-cache.plist"))   // format of 1.0
        loadCache()
    }

    // MARK: Cache

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? PropertyListDecoder().decode([String: ScanEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func saveCache() {
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(entries) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    func clearCache() {
        busy.lock()
        defer { busy.unlock() }
        entries = [:]
        assets = []
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: Scan

    private struct Computed {
        var hash: UInt64
        var print: VNFeaturePrintObservation?
    }

    private static func modKey(_ a: PHAsset) -> Double {
        a.modificationDate?.timeIntervalSince1970 ?? 0
    }

    private static func isScreenshot(_ a: PHAsset) -> Bool { a.mediaSubtypes.contains(.photoScreenshot) }

    /// Analyses `photos` (sorted by creation date ascending). Returns false when cancelled.
    func scan(assets photos: [PHAsset], multiplier: Double, maxGap: TimeInterval,
              progress: (Double) -> Void, cancel: CancelFlag) -> Bool {
        busy.lock()
        defer { busy.unlock() }
        assets = photos.filter { !Self.isScreenshot($0) } + photos.filter { Self.isScreenshot($0) }
        let ids = Set(assets.map(\.localIdentifier))
        entries = entries.filter { ids.contains($0.key) }
        guard !assets.isEmpty else { saveCache(); return true }

        let ok = scanPrints(progress: { progress($0 * 0.7) }, cancel: cancel)
            && refineDuplicates(progress: { progress(0.7 + $0 * 0.1) }, cancel: cancel)
            && measureQuality(multiplier: multiplier, maxGap: maxGap, progress: { progress(0.8 + $0 * 0.2) }, cancel: cancel)
        saveCache()
        if ok { progress(1) }
        return ok
    }

    /// Stage 1: hash of every photo, Vision distance between neighbours.
    private func scanPrints(progress: (Double) -> Void, cancel: CancelFlag) -> Bool {
        let n = assets.count
        let rev = Self.revision
        let changed = assets.map { entries[$0.localIdentifier]?.mod != Self.modKey($0) }
        let chunk = 48
        var start = 0
        var lastSave = Date()
        while start < n {
            if cancel.isCancelled { return false }
            let end = min(n, start + chunk)

            var needImage = Set<Int>()
            var needDist = Set<Int>()
            var needPrint = Set<Int>()
            for i in start..<end {
                if changed[i] { needImage.insert(i) }
                guard i > 0, !Self.isScreenshot(assets[i]) else { continue }
                let e = entries[assets[i].localIdentifier]
                let pairOK = !changed[i] && !changed[i - 1]
                    && e?.prev == assets[i - 1].localIdentifier
                    && e?.dist != nil && e?.rev == rev
                if !pairOK {
                    needDist.insert(i)
                    needPrint.insert(i)
                    needPrint.insert(i - 1)
                }
            }

            let wantPrint = needPrint
            let computed = Self.parallel(Array(needImage.union(needPrint))) { [assets] idx in
                Self.compute(asset: assets[idx], wantPrint: wantPrint.contains(idx), revision: rev)
            }

            for i in start..<end {
                let a = assets[i]
                let id = a.localIdentifier
                var entry: ScanEntry
                if changed[i] {
                    guard let c = computed[i] else { entries[id] = nil; continue }
                    entry = ScanEntry(mod: Self.modKey(a), hash: Int64(bitPattern: c.hash), rev: rev)
                    // The next photo was compared with the old version, even if this scan stops here.
                    if i + 1 < n { entries[assets[i + 1].localIdentifier]?.prev = nil }
                } else if let old = entries[id] {
                    entry = old
                } else {
                    continue
                }
                if needDist.contains(i) {
                    entry.prev = assets[i - 1].localIdentifier
                    entry.rev = rev
                    entry.dist = nil
                    if let p1 = computed[i]?.print, let p0 = computed[i - 1]?.print {
                        var d: Float = 0
                        if (try? p1.computeDistance(&d, to: p0)) != nil { entry.dist = d }
                    }
                }
                entries[id] = entry
            }

            start = end
            progress(Double(end) / Double(n))
            if Date().timeIntervalSince(lastSave) > 20 {
                saveCache()
                lastSave = Date()
            }
        }
        return true
    }

    /// Stage 2: fine signature for photos whose hash is close to another photo's hash.
    private func refineDuplicates(progress: (Double) -> Void, cancel: CancelFlag) -> Bool {
        let need = Set(hashPairs().flatMap { [$0.0, $0.1] }).filter { entries[assets[$0].localIdentifier]?.sig == nil }
        return batches(Array(need).sorted(), progress: progress, cancel: cancel) { [assets] (i: Int) -> (Data, Int64)? in
            guard let (cg, _) = Self.loadImage(assets[i], side: 320), let s = ImageMath.signature(cg) else { return nil }
            let bytes = PHAssetResource.assetResources(for: assets[i]).reduce(Int64(0)) {
                $0 + (($1.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
            }
            return (s, bytes)
        } store: { (e: inout ScanEntry, r: (Data, Int64)) in
            e.sig = r.0
            e.bytes = r.1
        }
    }

    /// Stage 3: sharpness, light, faces and eyes for shots that can appear in a similar group.
    private func measureQuality(multiplier: Double, maxGap: TimeInterval,
                                progress: (Double) -> Void, cancel: CancelFlag) -> Bool {
        let need = similarIndices(multiplier: multiplier, maxGap: maxGap, existing: nil)
            .flatMap { $0 }.filter { entries[assets[$0].localIdentifier]?.quality == nil }
        return batches(need, progress: progress, cancel: cancel) { [assets] (i: Int) -> ShotQuality? in
            Self.loadImage(assets[i], side: 1024).map { ShotRanker.measure($0.0, orientation: $0.1) }
        } store: { (e: inout ScanEntry, q: ShotQuality) in e.quality = q }
    }

    private func batches<T>(_ work: [Int], progress: (Double) -> Void, cancel: CancelFlag,
                            _ make: @escaping (Int) -> T?, store: (inout ScanEntry, T) -> Void) -> Bool {
        var start = 0
        while start < work.count {
            if cancel.isCancelled { return false }
            let end = min(work.count, start + 32)
            for (i, value) in Self.parallel(Array(work[start..<end]), make) {
                let id = assets[i].localIdentifier
                if var e = entries[id] {
                    store(&e, value)
                    entries[id] = e
                }
            }
            start = end
            progress(Double(end) / Double(work.count))
        }
        return true
    }

    private static func parallel<T>(_ work: [Int], _ make: @escaping (Int) -> T?) -> [Int: T] {
        var out = [Int: T]()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: work.count) { k in
            autoreleasepool {
                if let v = make(work[k]) {
                    lock.lock()
                    out[work[k]] = v
                    lock.unlock()
                }
            }
        }
        return out
    }

    /// Never downloads from iCloud: falls back to the thumbnail kept on the phone.
    private static func loadImage(_ asset: PHAsset, side: CGFloat) -> (CGImage, CGImagePropertyOrientation)? {
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let opts = PHImageRequestOptions()
            opts.isSynchronous = true
            opts.deliveryMode = mode
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            var image: UIImage?
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: opts) { img, _ in image = img }
            if let image, let cg = image.cgImage { return (cg, CGImagePropertyOrientation(image.imageOrientation)) }
        }
        return nil
    }

    private static func compute(asset: PHAsset, wantPrint: Bool, revision: Int) -> Computed? {
        guard let (cg, orientation) = loadImage(asset, side: 320) else { return nil }
        var result = Computed(hash: ImageMath.dHash(cg))
        guard wantPrint else { return result }
        let request = VNGenerateImageFeaturePrintRequest()
        if #available(iOS 17.0, *), revision >= 2 {
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
        } else {
            request.revision = VNGenerateImageFeaturePrintRequestRevision1
        }
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true   // the simulator returns empty prints otherwise
        #endif
        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
        if (try? handler.perform([request])) != nil { result.print = request.results?.first }
        return result
    }

    // MARK: Duplicates

    /// Pairs whose hashes differ in at most 3 bits. Four 16-bit bands: such a pair always shares one.
    private func hashPairs() -> [(Int, Int)] {
        var buckets: [UInt32: [Int]] = [:]
        var hashes: [Int: UInt64] = [:]
        for (i, a) in assets.enumerated() {
            guard let e = entries[a.localIdentifier] else { continue }
            let h = UInt64(bitPattern: e.hash)
            // Flat pictures (black frame, blank page) have almost no bits and match anything.
            guard (5...59).contains(h.nonzeroBitCount) else { continue }
            hashes[i] = h
            for band in 0..<4 {
                let part = UInt32((h >> UInt64(band * 16)) & 0xFFFF)
                buckets[UInt32(band) << 16 | part, default: []].append(i)
            }
        }
        var seen = Set<UInt64>()
        var pairs: [(Int, Int)] = []
        for list in buckets.values where list.count > 1 {
            for (k, i) in list.enumerated() {
                for j in list[(k + 1)...].prefix(300) {
                    guard let a = hashes[i], let b = hashes[j], (a ^ b).nonzeroBitCount <= 3 else { continue }
                    if seen.insert(UInt64(i) << 32 | UInt64(j)).inserted { pairs.append((i, j)) }
                }
            }
        }
        return pairs
    }

    private func isDuplicate(_ i: Int, _ j: Int) -> Bool {
        let a = assets[i], b = assets[j]
        guard let ea = entries[a.localIdentifier], let eb = entries[b.localIdentifier],
              let sa = ea.sig, let sb = eb.sig else { return false }
        // Screenshots can differ by one digit (receipts, chats): only an exact copy counts.
        if Self.isScreenshot(a) || Self.isScreenshot(b) {
            guard let x = ea.bytes, x > 0, x == eb.bytes else { return false }
            return a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight && sa == sb
        }
        let ra = Double(a.pixelWidth) / Double(max(a.pixelHeight, 1))
        let rb = Double(b.pixelWidth) / Double(max(b.pixelHeight, 1))
        return abs(ra - rb) < 0.02 && ImageMath.isSamePicture(sa, sb)
    }

    // MARK: Grouping

    /// Series of neighbouring shots. Vision decides: on real photos (tools/visioncheck.swift) shots of
    /// one scene are below 0.65 and different scenes above 1.10, while the hash misses a fifth of the
    /// repeats. The hash decides only when Vision gave nothing usable.
    private func similarIndices(multiplier: Double, maxGap: TimeInterval, existing: Set<String>?) -> [[Int]] {
        let threshold = Self.baseThreshold * Float(multiplier)
        var out: [[Int]] = []
        var current: [Int] = []

        func bits(_ a: ScanEntry, _ b: ScanEntry) -> Double {
            Double((UInt64(bitPattern: a.hash) ^ UInt64(bitPattern: b.hash)).nonzeroBitCount)
        }
        func flush() {
            if current.count >= 2 { out.append(current) }
            current = []
        }

        for (i, a) in assets.enumerated() {
            guard !Self.isScreenshot(a), existing?.contains(a.localIdentifier) ?? true,
                  let e = entries[a.localIdentifier] else {
                flush()
                continue
            }
            var linked = false
            if let last = current.last, last == i - 1, e.prev == assets[last].localIdentifier,
               let p = entries[assets[last].localIdentifier], let first = entries[assets[current[0]].localIdentifier] {
                // A zero distance between pictures with different hashes means the model did not run.
                let vision = e.dist.flatMap { $0 < 0.01 && bits(e, p) > 8 ? nil : $0 }
                var near = vision.map { $0 < threshold } ?? (bits(e, p) <= 12 * multiplier)
                // A long series may drift: be stricter once a shot stops resembling the first one.
                if near, current.count > 1, bits(e, first) > 24 * multiplier {
                    near = vision.map { $0 < threshold * 0.7 } ?? false
                }
                let gap = abs((a.creationDate ?? .distantPast).timeIntervalSince(assets[last].creationDate ?? .distantPast))
                linked = near && gap <= maxGap
            }
            if !linked { flush() }
            current.append(i)
        }
        flush()
        return out
    }

    /// Builds groups from the cached analysis. Cheap, so it can run after a settings change.
    func groups(multiplier: Double, maxGap: TimeInterval, existing: Set<String>) -> GroupResult {
        busy.lock()
        defer { busy.unlock() }
        var parent = Array(assets.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r {
                parent[r] = parent[parent[r]]
                r = parent[r]
            }
            return r
        }
        for (i, j) in hashPairs()
        where existing.contains(assets[i].localIdentifier) && existing.contains(assets[j].localIdentifier) && isDuplicate(i, j) {
            parent[root(j)] = root(i)
        }
        let sets = Dictionary(grouping: assets.indices, by: root).values.filter { $0.count >= 2 }

        var result = GroupResult()
        result.duplicates = sets.sorted { ($0.last ?? 0) > ($1.last ?? 0) }.map { $0.map { assets[$0] } }
        // A similar group that is nothing more than one duplicate set is already listed above.
        result.similar = similarIndices(multiplier: multiplier, maxGap: maxGap, existing: existing)
            .filter { Set($0.map(root)).count > 1 }.reversed().map { $0.map { assets[$0] } }
        for a in result.similar.joined() {
            result.quality[a.localIdentifier] = entries[a.localIdentifier]?.quality
        }
        result.unread = assets.filter { existing.contains($0.localIdentifier) && entries[$0.localIdentifier] == nil }.count
        return result
    }

    /// "filename: distance / hash bits to the previous photo" (self-test diagnostics).
    func debugDistances() -> [String] {
        busy.lock()
        defer { busy.unlock() }
        return assets.enumerated().map { i, a in
            guard let e = entries[a.localIdentifier] else { return "\(a.debugName): no entry" }
            var bits = "-"
            if i > 0, let p = entries[assets[i - 1].localIdentifier] {
                bits = "\((UInt64(bitPattern: e.hash) ^ UInt64(bitPattern: p.hash)).nonzeroBitCount)"
            }
            return "\(a.debugName): \(e.dist.map { String(format: "%.3f", $0) } ?? "-") / \(bits)"
        }
    }
}

extension PHAsset {
    var debugName: String { PHAssetResource.assetResources(for: self).first?.originalFilename ?? localIdentifier }
}
