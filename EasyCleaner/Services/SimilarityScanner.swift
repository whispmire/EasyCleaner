import Foundation
import Photos
import UIKit
import Vision

/// Per-asset analysis result, persisted between launches so rescans are fast.
struct ScanEntry: Codable {
    var mod: Double        // asset.modificationDate (epoch seconds) at analysis time
    var hash: Int64        // 64-bit difference hash, bit pattern (exact duplicates)
    var sharp: Float       // Laplacian variance (higher = sharper)
    var aspect: Float      // pixelWidth / pixelHeight
    var prev: String?      // localIdentifier of the previous asset (by date)
    var dist: Float?       // Vision feature-print distance to `prev`
    var rev: Int           // Vision feature print revision used for `dist`
}

struct GroupResult: @unchecked Sendable {
    var duplicates: [[PHAsset]] = []
    var similar: [[PHAsset]] = []
    var sharpness: [String: Float] = [:]
}

/// Finds exact duplicates (perceptual hash) and similar shots (Vision feature prints
/// of neighbouring photos in time). Not thread-safe: run one operation at a time.
final class SimilarityScanner: @unchecked Sendable {
    private(set) var assets: [PHAsset] = []
    private var entries: [String: ScanEntry] = [:]
    private let cacheURL: URL

    static let revision: Int = {
        if #available(iOS 17.0, *) { return 2 }
        return 1
    }()

    /// Base distance threshold for "similar". Revision 2 prints are normalised (0…2),
    /// revision 1 prints are not.
    static var baseThreshold: Float { revision >= 2 ? 0.50 : 15.0 }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheURL = dir.appendingPathComponent("scan-cache.plist")
        loadCache()
    }

    var hasCache: Bool { !entries.isEmpty }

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
        entries = [:]
        assets = []
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: Scan

    private struct Computed {
        var hash: UInt64
        var sharp: Float
        var aspect: Float
        var print: VNFeaturePrintObservation?
    }

    private static func modKey(_ a: PHAsset) -> Double {
        a.modificationDate?.timeIntervalSince1970 ?? 0
    }

    /// Analyses `assets` (must be sorted by creation date ascending).
    /// Returns false when cancelled.
    func scan(assets: [PHAsset], progress: (Double) -> Void, cancel: CancelFlag) -> Bool {
        self.assets = assets
        let n = assets.count
        let rev = Self.revision
        guard n > 0 else { entries = [:]; saveCache(); return true }

        var changed = [Bool](repeating: true, count: n)
        for i in 0..<n {
            if let e = entries[assets[i].localIdentifier], e.mod == Self.modKey(assets[i]) {
                changed[i] = false
            }
        }

        let chunk = 48
        var start = 0
        var lastSave = Date()
        while start < n {
            if cancel.isCancelled { saveCache(); return false }
            let end = min(n, start + chunk)

            var needImage = Set<Int>()
            var needDist = Set<Int>()
            var needPrint = Set<Int>()
            for i in start..<end {
                if changed[i] { needImage.insert(i) }
                guard i > 0 else { continue }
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

            let work = Array(needImage.union(needPrint)).sorted()
            var computed = [Int: Computed]()
            let lock = NSLock()
            let snapshot = assets
            let wantPrint = needPrint
            DispatchQueue.concurrentPerform(iterations: work.count) { k in
                let idx = work[k]
                autoreleasepool {
                    if let c = Self.compute(asset: snapshot[idx], wantPrint: wantPrint.contains(idx), revision: rev) {
                        lock.lock()
                        computed[idx] = c
                        lock.unlock()
                    }
                }
            }

            for i in start..<end {
                let a = assets[i]
                let id = a.localIdentifier
                var entry: ScanEntry
                if changed[i] {
                    guard let c = computed[i] else { entries[id] = nil; continue }
                    entry = ScanEntry(mod: Self.modKey(a), hash: Int64(bitPattern: c.hash), sharp: c.sharp, aspect: c.aspect,
                                      prev: nil, dist: nil, rev: rev)
                } else if let old = entries[id] {
                    entry = old
                } else {
                    continue
                }
                if i == 0 {
                    entry.prev = nil
                    entry.dist = nil
                } else if needDist.contains(i) {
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

        let ids = Set(assets.map(\.localIdentifier))
        entries = entries.filter { ids.contains($0.key) }
        saveCache()
        return true
    }

    private static func compute(asset: PHAsset, wantPrint: Bool, revision: Int) -> Computed? {
        let opts = PHImageRequestOptions()
        opts.isSynchronous = true
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false
        var image: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 320, height: 320),
                                              contentMode: .aspectFit, options: opts) { img, _ in
            image = img
        }
        guard let ui = image, let cg = ui.cgImage else { return nil }

        let hash = ImageMath.dHash(cg)
        let sharp = ImageMath.sharpness(cg)
        let aspect = Float(asset.pixelWidth) / Float(max(asset.pixelHeight, 1))

        var print: VNFeaturePrintObservation?
        if wantPrint {
            let request = VNGenerateImageFeaturePrintRequest()
            if revision >= 2 {
                if #available(iOS 17.0, *) {
                    request.revision = VNGenerateImageFeaturePrintRequestRevision2
                }
            } else {
                request.revision = VNGenerateImageFeaturePrintRequestRevision1
            }
            let handler = VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(ui.imageOrientation),
                                                options: [:])
            do {
                try handler.perform([request])
                print = request.results?.first
            } catch {
                print = nil
            }
        }
        return Computed(hash: hash, sharp: sharp, aspect: aspect, print: print)
    }

    /// "filename: distance-to-previous" for every analysed asset (self-test diagnostics).
    func debugDistances() -> [String] {
        assets.map { a in
            let name = PHAssetResource.assetResources(for: a).first?.originalFilename ?? a.localIdentifier
            guard let e = entries[a.localIdentifier] else { return "\(name): no entry" }
            let d = e.dist.map { String(format: "%.3f", $0) } ?? "-"
            return "\(name): \(d)"
        }
    }

    // MARK: Grouping

    /// Builds groups from the cached analysis. Cheap, so it can run after a settings change.
    func groups(multiplier: Double, maxGap: TimeInterval, existing: Set<String>) -> GroupResult {
        let threshold = Self.baseThreshold * Float(multiplier)
        var dupMap: [String: [Int]] = [:]
        var similar: [[Int]] = []
        var current: [Int] = []

        func flush() {
            if current.count >= 2 { similar.append(current) }
            current = []
        }

        for (i, a) in assets.enumerated() {
            guard existing.contains(a.localIdentifier), let e = entries[a.localIdentifier] else {
                flush()
                continue
            }
            if e.hash != 0 && e.hash != -1 {
                let key = "\(e.hash)-\(Int((e.aspect * 50).rounded()))"
                dupMap[key, default: []].append(i)
            }

            // Two independent signals must agree: Vision feature-print distance AND the
            // perceptual-hash Hamming distance. If Vision produced nothing, the hash alone
            // decides with a stricter limit.
            var linked = false
            if i > 0, current.last == i - 1, e.prev == assets[i - 1].localIdentifier,
               let prevEntry = entries[assets[i - 1].localIdentifier] {
                let hamming = (UInt64(bitPattern: e.hash) ^ UInt64(bitPattern: prevEntry.hash)).nonzeroBitCount
                let visionOK: Bool
                let hashLimit: Double
                if let d = e.dist {
                    visionOK = d < threshold
                    hashLimit = 18 * multiplier
                } else {
                    visionOK = true
                    hashLimit = 12 * multiplier
                }
                if visionOK && Double(hamming) <= hashLimit {
                    let t0 = assets[i - 1].creationDate ?? .distantPast
                    let t1 = a.creationDate ?? .distantPast
                    linked = abs(t1.timeIntervalSince(t0)) <= maxGap
                }
            }
            if linked {
                current.append(i)
            } else {
                flush()
                current = [i]
            }
        }
        flush()

        var result = GroupResult()
        let dupGroups = dupMap.values.filter { $0.count >= 2 }.sorted { ($0.first ?? 0) > ($1.first ?? 0) }
        result.duplicates = dupGroups.map { group in group.map { assets[$0] } }

        // Drop similar groups that are nothing more than one duplicate set.
        result.similar = similar.reversed().compactMap { idxs -> [PHAsset]? in
            let hashes = Set(idxs.compactMap { entries[assets[$0].localIdentifier]?.hash })
            if hashes.count <= 1 { return nil }
            return idxs.map { assets[$0] }
        }

        for g in result.similar + result.duplicates {
            for a in g {
                result.sharpness[a.localIdentifier] = entries[a.localIdentifier]?.sharp ?? 0
            }
        }
        return result
    }
}

enum ImageMath {
    static func gray(_ cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? pixels : nil
    }

    static func dHash(_ cg: CGImage) -> UInt64 {
        guard let p = gray(cg, width: 9, height: 8) else { return 0 }
        var h: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                h <<= 1
                if p[y * 9 + x] > p[y * 9 + x + 1] { h |= 1 }
            }
        }
        return h
    }

    static func sharpness(_ cg: CGImage) -> Float {
        let w = 128, h = 128
        guard let p = gray(cg, width: w, height: h) else { return 0 }
        var sum = 0.0, sumSq = 0.0
        var count = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let c = 4 * Int(p[y * w + x]) - Int(p[(y - 1) * w + x]) - Int(p[(y + 1) * w + x])
                    - Int(p[y * w + x - 1]) - Int(p[y * w + x + 1])
                let v = Double(c)
                sum += v
                sumSq += v * v
                count += 1
            }
        }
        let mean = sum / Double(count)
        return Float(sumSq / Double(count) - mean * mean)
    }
}
