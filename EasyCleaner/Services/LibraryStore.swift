import Foundation
import Photos
import SwiftUI

enum ScanState: Equatable {
    case idle
    case running(Double)
    case done
}

struct AssetGroup: Identifiable {
    let id: String
    var assets: [PHAsset]
    var bestId: String
}

struct StorageInfo {
    var total: Int64
    var free: Int64
    var used: Int64 { max(0, total - free) }

    static func current() -> StorageInfo {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return StorageInfo(total: 0, free: 0) }
        return StorageInfo(total: Int64(v.volumeTotalCapacity ?? 0),
                           free: v.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

/// Immutable snapshot of the photo library, built off the main thread.
struct LibrarySnapshot: @unchecked Sendable {
    var photos: [PHAsset] = []
    var videos: [PHAsset] = []
    var screenshots: [PHAsset] = []
    var livePhotos: [PHAsset] = []

    static func load() -> LibrarySnapshot {
        var s = LibrarySnapshot()
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        let images = PHAsset.fetchAssets(with: .image, options: options)
        s.photos.reserveCapacity(images.count)
        for i in 0..<images.count {
            let a = images.object(at: i)
            s.photos.append(a)
            if a.mediaSubtypes.contains(.photoScreenshot) { s.screenshots.append(a) }
            if a.mediaSubtypes.contains(.photoLive) { s.livePhotos.append(a) }
        }
        let vids = PHAsset.fetchAssets(with: .video, options: options)
        s.videos.reserveCapacity(vids.count)
        for i in 0..<vids.count { s.videos.append(vids.object(at: i)) }
        return s
    }
}

private struct SizeResult: @unchecked Sendable {
    var sizes: [String: Int64]
    var paired: [String: Int64]
}

private struct AssetBox: @unchecked Sendable {
    let assets: [PHAsset]
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    @Published private(set) var photos: [PHAsset] = []
    @Published private(set) var videos: [PHAsset] = []          // largest first once sizes are known
    @Published private(set) var screenshots: [PHAsset] = []     // newest first
    @Published private(set) var livePhotos: [PHAsset] = []      // newest first

    @Published private(set) var duplicateGroups: [AssetGroup] = []
    @Published private(set) var similarGroups: [AssetGroup] = []

    @Published private(set) var sizes: [String: Int64] = [:]
    @Published private(set) var pairedVideoSizes: [String: Int64] = [:]
    @Published private(set) var sizesReady = false
    @Published private(set) var isLoading = false
    @Published private(set) var scanState: ScanState = .idle
    @Published private(set) var storage = StorageInfo.current()

    @Published var lastFreedBytes: Int64 = 0
    @Published var showRecentlyDeletedTip = false

    private let scanner = SimilarityScanner()
    private var scanCancel: CancelFlag?
    private var silentScan = false
    private var sharpness: [String: Float] = [:]
    private var lastReload: Date = .distantPast
    private var reloading = false

    var isAuthorized: Bool { auth == .authorized || auth == .limited }

    // MARK: Authorization

    func requestAccess() async {
        auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if isAuthorized { await reload() }
    }

    func refreshAuthorization() {
        auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    // MARK: Loading

    func reloadIfStale() async {
        guard isAuthorized, Date().timeIntervalSince(lastReload) > 10 else { return }
        await reload()
    }

    func reload() async {
        guard isAuthorized, !reloading else { return }
        reloading = true
        defer { reloading = false }
        isLoading = photos.isEmpty && videos.isEmpty
        lastReload = Date()

        let snap = await Task.detached(priority: .userInitiated) { LibrarySnapshot.load() }.value
        photos = snap.photos
        screenshots = snap.screenshots.reversed()
        livePhotos = snap.livePhotos.reversed()
        videos = sortedBySize(snap.videos)
        isLoading = false
        storage = StorageInfo.current()

        let existing = Set(snap.photos.map(\.localIdentifier))
        duplicateGroups = filterGroups(duplicateGroups, existing: existing, dup: true)
        similarGroups = filterGroups(similarGroups, existing: existing, dup: false)

        await computeSizes()

        if UserDefaults.standard.bool(forKey: "didScan"), scanCancel == nil {
            startScan()
        }
    }

    private func computeSizes() async {
        let box = AssetBox(assets: photos + videos)
        let known = sizes
        let knownPaired = pairedVideoSizes
        let liveIds = Set(livePhotos.map(\.localIdentifier))

        let result = await Task.detached(priority: .utility) { () -> SizeResult in
            var s: [String: Int64] = [:]
            var p: [String: Int64] = [:]
            s.reserveCapacity(box.assets.count)
            for a in box.assets {
                let id = a.localIdentifier
                if let k = known[id] {
                    s[id] = k
                    if let kp = knownPaired[id] { p[id] = kp }
                    continue
                }
                var total: Int64 = 0
                var paired: Int64 = 0
                for r in PHAssetResource.assetResources(for: a) {
                    let v = (r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                    total += v
                    if r.type == .pairedVideo || r.type == .fullSizePairedVideo { paired += v }
                }
                s[id] = total
                if liveIds.contains(id) { p[id] = paired }
            }
            return SizeResult(sizes: s, paired: p)
        }.value

        sizes = result.sizes
        pairedVideoSizes = result.paired
        sizesReady = true
        videos = sortedBySize(videos)
    }

    private func sortedBySize(_ list: [PHAsset]) -> [PHAsset] {
        list.sorted {
            let a = sizes[$0.localIdentifier] ?? 0, b = sizes[$1.localIdentifier] ?? 0
            if a != b { return a > b }
            return $0.duration > $1.duration
        }
    }

    // MARK: Sizes

    func size(of asset: PHAsset) -> Int64 { sizes[asset.localIdentifier] ?? 0 }

    func bytes(_ assets: [PHAsset]) -> Int64 {
        assets.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) }
    }

    func bytes(ids: Set<String>) -> Int64 {
        ids.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    var totalMediaBytes: Int64 { sizes.values.reduce(0, +) }

    func extras(_ groups: [AssetGroup]) -> [PHAsset] {
        groups.flatMap { g in g.assets.filter { $0.localIdentifier != g.bestId } }
    }

    var reclaimableBytes: Int64 {
        var ids = Set(extras(duplicateGroups).map(\.localIdentifier))
        ids.formUnion(extras(similarGroups).map(\.localIdentifier))
        return bytes(ids: ids)
    }

    var livePairedBytes: Int64 {
        livePhotos.reduce(0) { $0 + (pairedVideoSizes[$1.localIdentifier] ?? 0) }
    }

    // MARK: Scanning

    var isScanning: Bool { if case .running = scanState { return true } else { return false } }

    func startScan() {
        guard scanCancel == nil, isAuthorized else { return }
        let cancel = CancelFlag()
        scanCancel = cancel
        // A rescan after a finished scan only picks up new photos: keep showing results.
        silentScan = scanState == .done
        if !silentScan { scanState = .running(0) }
        let box = AssetBox(assets: photos)
        let scanner = self.scanner

        Task {
            let finished = await Task.detached(priority: .userInitiated) { () -> Bool in
                var lastReport = 0.0
                return scanner.scan(assets: box.assets, progress: { p in
                    if p - lastReport >= 0.005 || p >= 1 {
                        lastReport = p
                        Task { @MainActor in self.updateProgress(p) }
                    }
                }, cancel: cancel)
            }.value
            self.scanCancel = nil
            if finished {
                UserDefaults.standard.set(true, forKey: "didScan")
                await self.regroup()
                self.scanState = .done
            } else {
                self.scanState = self.duplicateGroups.isEmpty && self.similarGroups.isEmpty ? .idle : .done
            }
        }
    }

    private func updateProgress(_ p: Double) {
        guard scanCancel != nil, !silentScan else { return }
        scanState = .running(p)
    }

    func cancelScan() {
        scanCancel?.cancel()
    }

    func regroup() async {
        guard scanCancel == nil else { return }
        let defaults = UserDefaults.standard
        let sensitivity = defaults.object(forKey: "sensitivity") as? Double ?? 1.0
        let gap = (defaults.object(forKey: "maxGapMinutes") as? Double ?? 60) * 60
        let existing = Set(photos.map(\.localIdentifier))
        let scanner = self.scanner
        let result = await Task.detached(priority: .userInitiated) {
            scanner.groups(multiplier: sensitivity, maxGap: gap, existing: existing)
        }.value
        sharpness = result.sharpness
        duplicateGroups = result.duplicates.map { makeGroup($0, dup: true) }
        similarGroups = result.similar.map { makeGroup($0, dup: false) }
    }

    func debugDistances() async -> [String] {
        let scanner = self.scanner
        return await Task.detached { scanner.debugDistances() }.value
    }

    func resetScan() {
        cancelScan()
        scanner.clearCache()
        UserDefaults.standard.set(false, forKey: "didScan")
        duplicateGroups = []
        similarGroups = []
        scanState = .idle
    }

    // MARK: Groups

    private func makeGroup(_ assets: [PHAsset], dup: Bool) -> AssetGroup {
        let best = assets.max { a, b in isBetter(b, than: a, dup: dup) } ?? assets[0]
        return AssetGroup(id: assets[0].localIdentifier, assets: assets, bestId: best.localIdentifier)
    }

    private func isBetter(_ a: PHAsset, than b: PHAsset, dup: Bool) -> Bool {
        if a.isFavorite != b.isFavorite { return a.isFavorite }
        let pa = a.pixelWidth * a.pixelHeight
        let pb = b.pixelWidth * b.pixelHeight
        if dup {
            if pa != pb { return pa > pb }
            let sa = size(of: a), sb = size(of: b)
            if sa != sb { return sa > sb }
            return (a.creationDate ?? .distantFuture) < (b.creationDate ?? .distantFuture)
        }
        let ha = sharpness[a.localIdentifier] ?? 0
        let hb = sharpness[b.localIdentifier] ?? 0
        if abs(ha - hb) > max(ha, hb) * 0.05 { return ha > hb }
        return pa > pb
    }

    private func filterGroups(_ groups: [AssetGroup], existing: Set<String>, dup: Bool) -> [AssetGroup] {
        groups.compactMap { g in
            let kept = g.assets.filter { existing.contains($0.localIdentifier) }
            guard kept.count >= 2 else { return nil }
            if kept.count == g.assets.count { return g }
            return makeGroup(kept, dup: dup)
        }
    }

    // MARK: Deletion

    /// Deletes assets (iOS shows its own confirmation). Returns true when deleted.
    @discardableResult
    func delete(_ assets: [PHAsset]) async -> Bool {
        guard !assets.isEmpty else { return false }
        let freed = bytes(assets)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
        } catch {
            return false
        }
        removeLocal(Set(assets.map(\.localIdentifier)))
        lastFreedBytes = freed
        showRecentlyDeletedTip = true
        storage = StorageInfo.current()
        return true
    }

    private func removeLocal(_ ids: Set<String>) {
        photos.removeAll { ids.contains($0.localIdentifier) }
        videos.removeAll { ids.contains($0.localIdentifier) }
        screenshots.removeAll { ids.contains($0.localIdentifier) }
        livePhotos.removeAll { ids.contains($0.localIdentifier) }
        let existing = Set(photos.map(\.localIdentifier))
        duplicateGroups = filterGroups(duplicateGroups, existing: existing, dup: true)
        similarGroups = filterGroups(similarGroups, existing: existing, dup: false)
        for id in ids {
            sizes[id] = nil
            pairedVideoSizes[id] = nil
        }
    }

    // MARK: Months

    struct Month: Identifiable, Hashable {
        let id: String
        let title: String
        let count: Int
    }

    func months(of list: [PHAsset]? = nil) -> [Month] {
        var buckets: [String: Int] = [:]
        let cal = Calendar.current
        for a in list ?? photos {
            guard let d = a.creationDate else { continue }
            let c = cal.dateComponents([.year, .month], from: d)
            buckets[String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0), default: 0] += 1
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"
        return buckets.keys.sorted(by: >).map { key in
            let parts = key.split(separator: "-")
            var comps = DateComponents()
            comps.year = Int(parts[0])
            comps.month = Int(parts[1])
            comps.day = 1
            let title = cal.date(from: comps).map { f.string(from: $0).capitalized } ?? key
            return Month(id: key, title: title, count: buckets[key] ?? 0)
        }
    }

    func photosInMonth(_ key: String) -> [PHAsset] {
        let cal = Calendar.current
        return photos.filter { a in
            guard let d = a.creationDate else { return false }
            let c = cal.dateComponents([.year, .month], from: d)
            return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0) == key
        }
    }
}
