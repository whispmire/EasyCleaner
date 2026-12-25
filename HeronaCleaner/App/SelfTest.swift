import AVFoundation
import Foundation
import Photos

/// Automated smoke test, only active when launched with `-selftest` (used by CI in the
/// iOS Simulator). Writes Documents/selftest.json. Never runs in normal use.
@MainActor
enum SelfTest {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-selftest") }

    /// `-route similar` etc. opens a screen directly (CI screenshots).
    static var initialRoute: Route? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-route"), i + 1 < args.count else { return nil }
        switch args[i + 1] {
        case "duplicates": return .duplicates
        case "similar": return .similar
        case "screenshots": return .screenshots
        case "live": return .livePhotos
        case "videos": return .videos
        case "months": return .months
        default: return nil
        }
    }

    static var opensCompressSheet: Bool {
        ProcessInfo.processInfo.arguments.contains("-compressSheet")
    }

    static func writeFailure(auth: Int) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let json = "{\"finished\": false, \"auth\": \(auth)}"
        try? json.data(using: .utf8)?.write(to: docs.appendingPathComponent("selftest.json"))
    }

    /// "ok" or what is wrong with the compressed copy.
    private static func checkClip(_ clip: PHAsset, bytes: Int64) async -> String {
        do {
            let url = try await VideoCompressor.compress(asset: clip, sourceBytes: bytes, quality: .high, cancel: CancelFlag()) { _ in }
            defer { try? FileManager.default.removeItem(at: url) }
            func frame(_ asset: AVAsset) async throws -> CGImage {
                let g = AVAssetImageGenerator(asset: asset)
                g.appliesPreferredTrackTransform = true
                g.maximumSize = CGSize(width: 320, height: 320)
                g.requestedTimeToleranceBefore = .zero
                g.requestedTimeToleranceAfter = .zero
                return try await g.image(at: CMTime(seconds: clip.duration / 2, preferredTimescale: 600)).image
            }
            let a = try await frame(VideoCompressor.loadAVAsset(clip)), b = try await frame(AVURLAsset(url: url))
            guard let x = ImageMath.signature(a), let y = ImageMath.signature(b), let d = ImageMath.difference(x, y) else { return "no frame" }
            if abs(Double(a.width) / Double(a.height) - Double(b.width) / Double(b.height)) > 0.02 {
                return "shape \(a.width)x\(a.height) -> \(b.width)x\(b.height)"
            }
            return d.mean < 12 ? "ok" : String(format: "picture differs %.1f", d.mean)
        } catch { return "\(error)" }
    }

    static func run(store: LibraryStore) async {
        guard enabled else { return }
        var report: [String: Any] = [:]
        report["auth"] = store.auth.rawValue
        report["photos"] = store.photos.count
        report["videos"] = store.videos.count
        report["totalBytes"] = store.totalMediaBytes

        let started = Date()
        store.startScan()
        while Date().timeIntervalSince(started) < 240 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if store.scanState == .done { break }
        }
        report["scanState"] = store.scanState == .done ? "done" : "not finished"
        report["scanSeconds"] = Date().timeIntervalSince(started)
        func names(_ groups: [AssetGroup]) -> [[String]] { groups.map { $0.assets.map(\.debugName) } }
        func best(_ groups: [AssetGroup]) -> [String] {
            groups.map { g in g.assets.first { $0.localIdentifier == g.bestId }?.debugName ?? "?" }
        }
        report["duplicateGroups"] = names(store.duplicateGroups)
        report["similarGroups"] = names(store.similarGroups)
        report["duplicateBest"] = best(store.duplicateGroups)
        report["similarBest"] = best(store.similarGroups)
        report["similarReasons"] = store.similarGroups.map(\.reasons)
        report["unread"] = store.unreadCount

        // Protection is on by default and must refuse every change.
        let before = PHAsset.fetchAssets(with: nil).count
        report["protectionDefault"] = store.protectionOn
        report["lockedDelete"] = await store.delete(store.photos)
        store.showLockedAlert = false
        if let photo = store.photos.first {
            do {
                try await LivePhotoConverter.convertToStill(photo)
                report["lockedSave"] = true
            } catch { report["lockedSave"] = false }
        }
        report["lockedUnchanged"] = PHAsset.fetchAssets(with: nil).count == before
        store.protectionOn = false
        report["reclaimableBytes"] = store.reclaimableBytes
        report["distances"] = await store.debugDistances()
        report["revision"] = SimilarityScanner.revision

        if let video = store.videos.first {
            let source = store.size(of: video)
            report["videoSourceBytes"] = source
            report["videoSourceSize"] = "\(video.pixelWidth)x\(video.pixelHeight)"
            report["videoEstimateMedium"] = VideoCompressor.estimate(asset: video, sourceBytes: source, quality: .medium)
            let t0 = Date()
            do {
                let url = try await VideoCompressor.compress(asset: video, sourceBytes: source,
                                                             quality: .medium, cancel: CancelFlag()) { _ in }
                report["videoOutBytes"] = VideoCompressor.fileSize(url)
                report["videoSeconds"] = Date().timeIntervalSince(t0)
                let out = AVURLAsset(url: url)
                if let track = try await out.loadTracks(withMediaType: .video).first {
                    let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                    let rect = CGRect(origin: .zero, size: size).applying(transform)
                    report["videoOutDisplaySize"] = "\(Int(abs(rect.width)))x\(Int(abs(rect.height)))"
                }
                report["videoOutAudioTracks"] = try await out.loadTracks(withMediaType: .audio).count
                report["videoOutDuration"] = try await out.load(.duration).seconds
                try await VideoCompressor.saveToLibrary(url: url, original: video)
                report["videoSaved"] = true
            } catch {
                report["videoError"] = "\(error)"
            }
        }

        // Every kind of video: same picture and orientation, same length.
        var clips: [String: String] = [:]
        for clip in store.videos where clip.debugName.hasPrefix("2") || clip.debugName.hasPrefix("09") {
            clips[clip.debugName] = await checkClip(clip, bytes: store.size(of: clip))
        }
        report["clips"] = clips

        // HDR must stay HDR.
        if let hdr = store.videos.first(where: { $0.debugName.hasPrefix("09_") }) {
            do {
                let url = try await VideoCompressor.compress(asset: hdr, sourceBytes: store.size(of: hdr), quality: .medium,
                                                             limit: 2, cancel: CancelFlag()) { _ in }
                let out = AVURLAsset(url: url)
                report["hdrKept"] = try await !out.loadTracks(withMediaCharacteristic: .containsHDRVideo).isEmpty
                report["trialSeconds"] = try await out.load(.duration).seconds
                try? FileManager.default.removeItem(at: url)
            } catch { report["hdrError"] = "\(error)" }
        }
        store.protectionOn = true

        report["finished"] = true
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: docs.appendingPathComponent("selftest.json"))
        }
        NSLog("SELFTEST %@", report.description)
    }
}
