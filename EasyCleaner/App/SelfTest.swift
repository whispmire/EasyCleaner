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
        report["duplicateGroups"] = store.duplicateGroups.map { $0.assets.count }
        report["similarGroups"] = store.similarGroups.map { $0.assets.count }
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

        report["finished"] = true
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: docs.appendingPathComponent("selftest.json"))
        }
        NSLog("SELFTEST %@", report.description)
    }
}
