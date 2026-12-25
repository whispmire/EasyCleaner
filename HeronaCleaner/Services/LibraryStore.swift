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
    var reasons: [String] = []

    /// Stable across launches while the group has the same photos.
    var key: String { assets.map(\.localIdentifier).sorted().joined(separator: "|") }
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

/// File sizes are slow to read, so they are kept between launches.
private struct SizeEntry: Codable {
    var mod: Double
    var size: Int64
    var paired: Int64

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("size-cache.plist")

    static func load() -> [String: SizeEntry] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? PropertyListDecoder().decode([String: SizeEntry].self, from: data)) ?? [:]
    }

    static func save(_ entries: [String: SizeEntry]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(entries) { try? data.write(to: url, options: .atomic) }
    }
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
    @Published private(set) var unreadCount = 0
    /// Changes whenever photos or videos were added or removed.
    @Published private(set) var revision = 0
    /// The refresh button was pressed and new photos are being looked for.
    @Published private(set) var refreshing = false

    /// While on, nothing in the photo library can be deleted or added (see LibraryGuard).
    @Published var protectionOn = LibraryGuard.isOn {
        didSet { UserDefaults.standard.set(protectionOn, forKey: LibraryGuard.key) }
    }
    @Published var showLockedAlert = false
    @Published var lastError: String?

    /// Groups the user has reviewed and wants to keep as they are.
    @Published private(set) var keptGroups = Set(UserDefaults.standard.stringArray(forKey: "keptGroups") ?? [])

    private let scanner = SimilarityScanner()
    private var scanCancel: CancelFlag?
    private var silentScan = false
    private var restartAfterCancel = false
    private var quality: [String: ShotQuality] = [:]
    private var lastReload: Date = .distantPast
    private var reloading = false
    private var reloadAgain = false
    private var stopped = false

    var hasScannedBefore: Bool { UserDefaults.standard.bool(forKey: "didScan") }
    /// Nothing to show yet, but results are on the way.
    var isPreparing: Bool { scanState != .done && (isLoading || isScanning || (hasScannedBefore && !stopped)) }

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
        guard isAuthorized else { return }
        // A change made during a reload must not be lost: the running one starts over.
        guard !reloading else { reloadAgain = true; return }
        reloading = true
        defer { reloading = false }
        repeat {
            reloadAgain = false
            await loadLibrary()
        } while reloadAgain
    }

    /// Refresh button: looks for new photos and scans them, results stay on screen.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        await reload()
        startScan()
        while scanCancel != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        refreshing = false
    }

    private func loadLibrary() async {
        isLoading = photos.isEmpty && videos.isEmpty
        lastReload = Date()

        let snap = await Task.detached(priority: .userInitiated) { LibrarySnapshot.load() }.value
        photos = snap.photos
        screenshots = snap.screenshots.reversed()
        livePhotos = snap.livePhotos.reversed()
        videos = sortedBySize(snap.videos)
        isLoading = false
        storage = StorageInfo.current()
        revision += 1

        let existing = Set(snap.photos.map(\.localIdentifier))
        duplicateGroups = filterGroups(duplicateGroups, existing: existing, dup: true)
        similarGroups = filterGroups(similarGroups, existing: existing, dup: false)

        // Results of the previous scan come from the cache and must not wait for the sizes.
        if hasScannedBefore, scanCancel == nil { startScan() }
        await computeSizes()
        if scanState == .done { await regroup() }   // sizes help to choose between equal copies
    }

    private func computeSizes() async {
        let box = AssetBox(assets: photos + videos)
        let result = await Task.detached(priority: .utility) { () -> [String: SizeEntry] in
            let known = SizeEntry.load()
            var out: [String: SizeEntry] = [:]
            out.reserveCapacity(box.assets.count)
            var fresh = 0
            for a in box.assets {
                let id = a.localIdentifier
                let mod = a.modificationDate?.timeIntervalSince1970 ?? 0
                if let k = known[id], k.mod == mod, k.size > 0 {
                    out[id] = k
                    continue
                }
                var e = SizeEntry(mod: mod, size: 0, paired: 0)
                for r in PHAssetResource.assetResources(for: a) {
                    let v = (r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                    e.size += v
                    if r.type == .pairedVideo || r.type == .fullSizePairedVideo { e.paired += v }
                }
                out[id] = e
                fresh += 1
                // The first run over a large library is long: do not lose it if the app is closed.
                if fresh % 3000 == 0 { SizeEntry.save(known.merging(out) { $1 }) }
            }
            if fresh > 0 || known.count != out.count { SizeEntry.save(out) }
            return out
        }.value

        sizes = result.mapValues(\.size)
        pairedVideoSizes = result.filter { $0.value.paired > 0 }.mapValues(\.paired)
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
        stopped = false
        if !silentScan { scanState = .running(0) }
        let box = AssetBox(assets: photos)
        let scanner = self.scanner
        let (sensitivity, gap) = Self.similaritySettings
        KeepAwake.begin()

        Task {
            let finished = await Task.detached(priority: .userInitiated) { () -> Bool in
                var lastReport = 0.0
                return scanner.scan(assets: box.assets, multiplier: sensitivity, maxGap: gap, progress: { p in
                    if p - lastReport >= 0.005 || p >= 1 {
                        lastReport = p
                        Task { @MainActor in self.updateProgress(p) }
                    }
                }, cancel: cancel)
            }.value
            KeepAwake.end()
            self.scanCancel = nil
            if self.restartAfterCancel {
                self.restartAfterCancel = false
                self.rescanFromScratch()
                return
            }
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
        stopped = true
        scanCancel?.cancel()
    }

    private static var similaritySettings: (sensitivity: Double, gap: TimeInterval) {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: "sensitivity") as? Double ?? 1.0,
                (defaults.object(forKey: "maxGapMinutes") as? Double ?? 60) * 60)
    }

    /// New groups at once; shots that were not measured before are measured in the background.
    func applySettings() async {
        guard scanState == .done else { return }
        await regroup()
        startScan()
    }

    func regroup() async {
        guard scanCancel == nil else { return }
        let (sensitivity, gap) = Self.similaritySettings
        let existing = Set(photos.map(\.localIdentifier))
        let scanner = self.scanner
        let result = await Task.detached(priority: .userInitiated) {
            scanner.groups(multiplier: sensitivity, maxGap: gap, existing: existing)
        }.value
        quality = result.quality
        unreadCount = result.unread
        // Something may have been deleted while the groups were being built.
        let now = Set(photos.map(\.localIdentifier))
        duplicateGroups = filterGroups(result.duplicates.map { makeGroup($0, dup: true) }, existing: now, dup: true)
            .filter { !keptGroups.contains($0.key) }
        similarGroups = filterGroups(result.similar.map { makeGroup($0, dup: false) }, existing: now, dup: false)
            .filter { !keptGroups.contains($0.key) }
    }

    func debugDistances() async -> [String] {
        let scanner = self.scanner
        return await Task.detached { scanner.debugDistances() }.value
    }

    /// The scanner is not thread-safe: a running scan has to stop before its cache is cleared.
    func rescanFromScratch() {
        guard scanCancel == nil else {
            restartAfterCancel = true
            cancelScan()
            return
        }
        scanner.clearCache()
        UserDefaults.standard.set(false, forKey: "didScan")
        duplicateGroups = []
        similarGroups = []
        scanState = .idle
        startScan()
    }

    // MARK: Groups

    private func makeGroup(_ assets: [PHAsset], dup: Bool) -> AssetGroup {
        if dup {
            let best = assets.max { isBetterCopy($1, than: $0) } ?? assets[0]
            return AssetGroup(id: assets[0].localIdentifier, assets: assets, bestId: best.localIdentifier)
        }
        let verdict = ShotRanker.judge(assets.map {
            ShotRanker.Candidate(quality: quality[$0.localIdentifier], favorite: $0.isFavorite,
                                 edited: $0.hasAdjustments, pixels: $0.pixelWidth * $0.pixelHeight)
        })
        return AssetGroup(id: assets[0].localIdentifier, assets: assets,
                          bestId: assets[verdict.best].localIdentifier, reasons: verdict.reasons)
    }

    /// Copies show the same picture: keep the favourite, then the largest, then the oldest.
    private func isBetterCopy(_ a: PHAsset, than b: PHAsset) -> Bool {
        if a.isFavorite != b.isFavorite { return a.isFavorite }
        let pa = a.pixelWidth * a.pixelHeight, pb = b.pixelWidth * b.pixelHeight
        if pa != pb { return pa > pb }
        let sa = size(of: a), sb = size(of: b)
        if sa != sb { return sa > sb }
        return (a.creationDate ?? .distantFuture) < (b.creationDate ?? .distantFuture)
    }

    /// "Keep all": hides the group from the results. Nothing changes in the library.
    func keepGroup(_ group: AssetGroup) {
        keptGroups.insert(group.key)
        UserDefaults.standard.set(Array(keptGroups), forKey: "keptGroups")
        duplicateGroups.removeAll { $0.key == group.key }
        similarGroups.removeAll { $0.key == group.key }
    }

    func forgetKeptGroups() {
        keptGroups = []
        UserDefaults.standard.removeObject(forKey: "keptGroups")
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
    func delete(_ chosen: [PHAsset]) async -> Bool {
        guard !chosen.isEmpty else { return false }
        // One photo that iOS does not let apps delete would make the whole request fail.
        let assets = chosen.filter { $0.canPerform(.delete) }
        let refused = chosen.count - assets.count
        let refusedText = "Не удаляются через приложения: \(refused). Обычно это фото, загруженные с компьютера."
        if assets.isEmpty && !protectionOn {
            lastError = refusedText
            return false
        }
        let freed = bytes(assets)
        do {
            try await LibraryGuard.change { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
        } catch GuardError.locked {
            showLockedAlert = true
            return false
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
        removeLocal(Set(assets.map(\.localIdentifier)))
        lastFreedBytes = freed
        showRecentlyDeletedTip = true
        storage = StorageInfo.current()
        if refused > 0 { lastError = refusedText }
        return true
    }

    private func removeLocal(_ ids: Set<String>) {
        revision += 1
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
