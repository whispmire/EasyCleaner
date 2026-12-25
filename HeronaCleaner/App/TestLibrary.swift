#if targetEnvironment(simulator)
import AVFoundation
import CoreLocation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

/// Fills the simulator's library with things `simctl addmedia` cannot make. Not part of the iPhone build.
@MainActor
enum TestLibrary {
    private static let args = ProcessInfo.processInfo.arguments

    static func write(_ report: [String: Any], _ name: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: docs.appendingPathComponent(name))
        }
    }

    static func runIfAsked(store: LibraryStore) async {
        if args.contains("-seed") { await seed(store: store) }
        if let i = args.firstIndex(of: "-stress"), i + 1 < args.count, let n = Int(args[i + 1]) {
            await stress(store: store, count: n)
        }
    }

    // MARK: Pictures

    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let x = s ^ (s >> 33)
            return x &* 0xff51afd7ed558ccd ^ (x >> 29)
        }
    }

    /// Random shapes; `shift` moves the camera a little, `label` adds a line of text.
    nonisolated static func picture(seed: Int, size: CGSize, shift: CGFloat = 0, label: String? = nil) -> UIImage {
        var dice = Dice(s: UInt64(seed) &* 7919 &+ 17)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            func color() -> UIColor {
                UIColor(hue: .random(in: 0...1, using: &dice), saturation: .random(in: 0.3...1, using: &dice),
                        brightness: .random(in: 0.2...1, using: &dice), alpha: 1)
            }
            color().setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.translateBy(x: shift, y: shift / 2)
            for k in 0..<14 {
                color().setFill()
                let r = CGRect(x: .random(in: -0.1...0.9, using: &dice) * size.width,
                               y: .random(in: -0.1...0.9, using: &dice) * size.height,
                               width: .random(in: 0.1...0.5, using: &dice) * size.width,
                               height: .random(in: 0.1...0.5, using: &dice) * size.height)
                if k % 2 == 0 { ctx.cgContext.fillEllipse(in: r) } else { ctx.fill(r) }
            }
            if let label {
                (label as NSString).draw(at: CGPoint(x: 40, y: 120), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 64)])
            }
        }
    }

    nonisolated private static func save(_ image: UIImage, type: UTType, properties: [CFString: Any]) throws -> URL {
        let url = TempFiles.url(ext: type.preferredFilenameExtension ?? "jpg")
        guard let cg = image.cgImage,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw CompressionError.cannotWrite }
        CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CompressionError.cannotWrite }
        return url
    }

    // MARK: Live Photo

    private static func liveVideo(_ image: UIImage, id: String) async throws -> URL {
        let url = TempFiles.url(ext: "mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let w = Int(image.size.width), h = Int(image.size.height)

        let ident = AVMutableMetadataItem()
        ident.identifier = .quickTimeMetadataContentIdentifier
        ident.dataType = kCMMetadataBaseDataType_UTF8 as String
        ident.value = id as NSString
        writer.metadata = [ident]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)

        let still = "mdta/com.apple.quicktime.still-image-time"
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: still,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8 as String]
        var desc: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &desc)
        let metaInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: desc)
        let meta = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metaInput)
        writer.add(metaInput)

        guard writer.startWriting() else { throw writer.error ?? CompressionError.cannotWrite }
        writer.startSession(atSourceTime: .zero)
        let mark = AVMutableMetadataItem()
        mark.identifier = AVMetadataIdentifier(rawValue: still)
        mark.dataType = kCMMetadataBaseDataType_SInt8 as String
        mark.value = 0 as NSNumber
        meta.append(AVTimedMetadataGroup(items: [mark], timeRange: CMTimeRange(
            start: CMTime(value: 15, timescale: 30), duration: CMTime(value: 1, timescale: 30))))
        metaInput.markAsFinished()

        for i in 0..<45 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            guard let pool = frames.pixelBufferPool else { throw CompressionError.cannotWrite }
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer, let cg = image.cgImage else { throw CompressionError.cannotWrite }
            CVPixelBufferLockBaseAddress(buffer, [])
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)?
                .draw(cg, in: CGRect(x: i, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CompressionError.cannotWrite }
        return url
    }

    private static func addLivePhoto(_ n: Int) async throws {
        let id = UUID().uuidString
        let image = picture(seed: 9000 + n * 31, size: CGSize(width: 1200, height: 900))
        let photo = try save(image, type: .jpeg, properties: [kCGImagePropertyMakerAppleDictionary: ["17": id]])
        let video = try await liveVideo(image, id: id)
        try await PHPhotoLibrary.shared().performChanges {
            let r = PHAssetCreationRequest.forAsset()
            let o = PHAssetResourceCreationOptions()
            o.originalFilename = "IMG_70\(n).JPG"
            r.addResource(with: .photo, fileURL: photo, options: o)
            r.addResource(with: .pairedVideo, fileURL: video, options: nil)
            r.creationDate = Date(timeIntervalSince1970: 1_600_000_000 + Double(n) * 86_400)
            r.location = CLLocation(latitude: 47.37, longitude: 8.54)
            r.isFavorite = true
        }
    }

    // MARK: Seed

    private static func seed(store: LibraryStore) async {
        var report: [String: Any] = [:]
        do {
            for n in 0..<3 { try await addLivePhoto(n) }
        } catch { report["liveError"] = "\(error)" }
        do {
            // Same receipt with another sum: must never count as duplicates.
            for n in 0..<3 {
                let image = picture(seed: 77, size: CGSize(width: 1179, height: 2556), label: "Сумма: 1\(n)4,50")
                let url = try save(image, type: .png, properties: [
                    kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"]])
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
                }
            }
        } catch { report["screenshotError"] = "\(error)" }

        let snap = LibrarySnapshot.load()
        report["live"] = snap.livePhotos.count
        report["screenshots"] = snap.screenshots.count

        // A converted Live Photo keeps date, place, favourite flag, albums and name.
        if let live = snap.livePhotos.first {
            let wasOn = LibraryGuard.isOn
            UserDefaults.standard.set(false, forKey: LibraryGuard.key)
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "Отпуск")
                    album.addAssets([live] as NSArray)
                }
                let before = Set(snap.photos.map(\.localIdentifier))
                try await LivePhotoConverter.convertToStill(live)
                if let copy = LibrarySnapshot.load().photos.first(where: { !before.contains($0.localIdentifier) }) {
                    report["copyIsStill"] = !copy.mediaSubtypes.contains(.photoLive)
                    report["copyDate"] = copy.creationDate == live.creationDate
                    report["copyPlace"] = copy.location.map { abs($0.coordinate.latitude - 47.37) < 0.01 } ?? false
                    report["copyFavorite"] = copy.isFavorite
                    report["copyAlbum"] = LibraryGuard.albums(of: copy).contains { $0.localizedTitle == "Отпуск" }
                    report["copyName"] = copy.debugName
                    report["copySize"] = copy.pixelWidth == live.pixelWidth && copy.pixelHeight == live.pixelHeight
                }
            } catch { report["copyError"] = "\(error)" }
            UserDefaults.standard.set(wasOn, forKey: LibraryGuard.key)
        }
        await store.refresh()
        report["finished"] = true
        write(report, "seed.json")
    }

    // MARK: Large library

    private static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    /// Series of three shots of one scene, two hours apart, plus twenty exact copies far away in time.
    private static func stress(store: LibraryStore, count: Int) async {
        var report: [String: Any] = [:]
        let started = Date()
        let base = Date(timeIntervalSince1970: 1_300_000_000)
        do {
            var n = 0
            while n < count {
                let batch = n..<min(count, n + 60)
                let files = await Task.detached { () -> [(Int, Data)] in
                    batch.compactMap { i -> (Int, Data)? in
                        autoreleasepool {
                            let image = picture(seed: 20_000 + i / 3, size: CGSize(width: 1024, height: 768), shift: CGFloat(i % 3) * 5)
                            return image.jpegData(compressionQuality: 0.85).map { (i, $0) }
                        }
                    }
                }.value
                try await PHPhotoLibrary.shared().performChanges {
                    for (i, data) in files {
                        let r = PHAssetCreationRequest.forAsset()
                        r.addResource(with: .photo, data: data, options: nil)
                        r.creationDate = base.addingTimeInterval(Double(i / 3) * 7200 + Double(i % 3) * 4)
                        if i % 3 == 0, i / 3 < 20 {
                            let copy = PHAssetCreationRequest.forAsset()
                            copy.addResource(with: .photo, data: data, options: nil)
                            copy.creationDate = base.addingTimeInterval(-90_000 * Double(i + 1))
                        }
                    }
                }
                n = batch.upperBound
            }
        } catch { report["error"] = "\(error)" }
        report["seedSeconds"] = Date().timeIntervalSince(started)

        // Longest time the interface could not react.
        var worst = 0.0, peak = 0, running = true
        let watch = Task { @MainActor in
            var last = Date()
            while running {
                try? await Task.sleep(nanoseconds: 20_000_000)
                worst = max(worst, Date().timeIntervalSince(last) - 0.02)
                last = Date()
                peak = max(peak, footprintMB())
            }
        }
        func measure(_ name: String) async {
            worst = 0
            let t = Date()
            await store.refresh()
            report[name + "Seconds"] = Date().timeIntervalSince(t)
            report[name + "Freeze"] = worst
        }
        await measure("firstScan")
        await measure("secondScan")
        running = false
        await watch.value
        report["peakMB"] = peak
        report["photos"] = store.photos.count
        report["duplicateGroups"] = store.duplicateGroups.count
        report["similarGroups"] = store.similarGroups.count
        report["biggestSimilar"] = store.similarGroups.map(\.assets.count).max() ?? 0
        report["finished"] = true
        write(report, "stress.json")
    }
}
#endif
