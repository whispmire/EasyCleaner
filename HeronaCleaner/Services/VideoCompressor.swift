import AVFoundation
import Photos
import UIKit
import VideoToolbox

enum CompressionQuality: String, CaseIterable, Identifiable {
    case high, medium, low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "Высокое"
        case .medium: return "Среднее"
        case .low: return "Компактное"
        }
    }

    var detail: String {
        switch self {
        case .high: return "до 1080p · разница почти незаметна"
        case .medium: return "до 720p · хорошо для телефона"
        case .low: return "до 540p · максимальная экономия"
        }
    }

    /// Longest side of the output in pixels.
    var maxSide: CGFloat {
        switch self {
        case .high: return 1920
        case .medium: return 1280
        case .low: return 960
        }
    }

    /// Fraction of the source bitrate to aim for.
    var factor: Double {
        switch self {
        case .high: return 0.55
        case .medium: return 0.35
        case .low: return 0.2
        }
    }

    /// Video bitrate ceiling, bits per second.
    var cap: Double {
        switch self {
        case .high: return 6_000_000
        case .medium: return 2_500_000
        case .low: return 1_200_000
        }
    }
}

enum CompressionError: LocalizedError {
    case loadFailed, noVideoTrack, cannotRead, cannotWrite, failed, badResult, noSpace, spatial

    var errorDescription: String? {
        switch self {
        case .loadFailed: return "Не удалось загрузить видео (проверьте iCloud и интернет)"
        case .noVideoTrack: return "В файле нет видеодорожки"
        case .cannotRead: return "Не удалось прочитать видео"
        case .cannotWrite: return "Не удалось записать видео"
        case .failed: return "Ошибка сжатия"
        case .badResult: return "Сжатый файл не прошёл проверку, оригинал не тронут"
        case .noSpace: return "Не хватает свободного места"
        case .spatial: return "Пространственное видео: сжатие убрало бы объём"
        }
    }
}

struct CompressionPlan {
    let width: Int
    let height: Int
    let videoBitrate: Int
}

enum VideoCompressor {
    static let audioBitrate = 128_000

    /// Why a video is left alone, or nil when it can be compressed.
    static func skipReason(_ asset: PHAsset) -> String? {
        if asset.mediaSubtypes.contains(.videoHighFrameRate) { return "Замедленное: сжатие убрало бы эффект" }
        if asset.mediaSubtypes.contains(.videoCinematic) { return "Киноэффект: сжатие убрало бы настройку фокуса" }
        if #available(iOS 18.0, *), asset.mediaSubtypes.contains(.spatialMedia) { return CompressionError.spatial.errorDescription }
        return nil
    }

    static func plan(displaySize: CGSize, sourceBitrate: Double, quality: CompressionQuality) -> CompressionPlan {
        let w = max(displaySize.width, 2), h = max(displaySize.height, 2)
        let scale = min(1, quality.maxSide / max(w, h))
        let outW = max(2, Int((w * scale / 2).rounded()) * 2)
        let outH = max(2, Int((h * scale / 2).rounded()) * 2)
        var bitrate = min(sourceBitrate * quality.factor, quality.cap)
        bitrate = max(bitrate, 450_000)
        if sourceBitrate > 0 { bitrate = min(bitrate, sourceBitrate * 0.9) }
        return CompressionPlan(width: outW, height: outH, videoBitrate: Int(bitrate))
    }

    /// Rough estimate of the compressed size, used before compressing.
    static func estimate(asset: PHAsset, sourceBytes: Int64, quality: CompressionQuality) -> Int64 {
        let duration = max(asset.duration, 0.5)
        let sourceBitrate = Double(sourceBytes) * 8 / duration
        let p = plan(displaySize: CGSize(width: asset.pixelWidth, height: asset.pixelHeight),
                     sourceBitrate: sourceBitrate, quality: quality)
        let bytes = Int64(Double(p.videoBitrate + audioBitrate) * duration / 8)
        return min(sourceBytes, bytes)
    }

    static func loadAVAsset(_ asset: PHAsset) async throws -> AVAsset {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<AVAsset, Error>) in
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            opts.version = .current
            PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { av, _, _ in
                if let av {
                    cont.resume(returning: av)
                } else {
                    cont.resume(throwing: CompressionError.loadFailed)
                }
            }
        }
    }

    /// Re-encodes the video to HEVC into a temporary .mov file, keeping HDR. The library is not touched.
    /// `limit`: only the first seconds, for a trial.
    static func compress(asset: PHAsset, sourceBytes: Int64, quality: CompressionQuality, limit: Double? = nil,
                         cancel: CancelFlag, progress: @escaping (Double) -> Void) async throws -> URL {
        let expected = estimate(asset: asset, sourceBytes: sourceBytes, quality: quality)
        guard limit != nil || StorageInfo.current().free > expected + 200_000_000 else { throw CompressionError.noSpace }
        let avAsset = try await loadAVAsset(asset)
        guard let videoTrack = try await avAsset.loadTracks(withMediaType: .video).first else {
            throw CompressionError.noVideoTrack
        }
        if #available(iOS 17.0, *), try await !avAsset.loadTracks(withMediaCharacteristic: .containsStereoMultiviewVideo).isEmpty {
            throw CompressionError.spatial
        }
        // Newer iPhones add a second, disabled track with the same sound: mixing both would double it.
        var audioTracks: [AVAssetTrack] = []
        for track in try await avAsset.loadTracks(withMediaType: .audio) {
            if try await track.load(.isEnabled) { audioTracks.append(track) }
        }
        let fullDuration = try await avAsset.load(.duration)
        let duration = limit.map { CMTimeMinimum(fullDuration, CMTime(seconds: $0, preferredTimescale: 600)) } ?? fullDuration
        let hdr = try await !avAsset.loadTracks(withMediaCharacteristic: .containsHDRVideo).isEmpty
        let primaries = hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2
        let transfer = hdr ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2
        let matrix = hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
        let (naturalSize, transform, nominalFPS, dataRate) = try await videoTrack.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate)

        let displayRect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let displaySize = CGSize(width: abs(displayRect.width), height: abs(displayRect.height))
        let seconds = max(duration.seconds, 0.1)
        let sourceBitrate = dataRate > 0 ? Double(dataRate) : Double(sourceBytes) * 8 / seconds
        let outPlan = Self.plan(displaySize: displaySize, sourceBitrate: sourceBitrate, quality: quality)
        let fps = Int32(min(max(nominalFPS > 0 ? nominalFPS.rounded() : 30, 15), 60))

        // Video composition: apply orientation and scale to the output size.
        let sx = CGFloat(outPlan.width) / displaySize.width
        let sy = CGFloat(outPlan.height) / displaySize.height
        let layerTransform = transform
            .concatenating(CGAffineTransform(translationX: -displayRect.minX, y: -displayRect.minY))
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))

        let composition = AVMutableVideoComposition()
        composition.renderSize = CGSize(width: outPlan.width, height: outPlan.height)
        composition.frameDuration = CMTime(value: 1, timescale: fps)
        composition.colorPrimaries = primaries
        composition.colorTransferFunction = transfer
        composition.colorYCbCrMatrix = matrix
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: fullDuration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        layer.setTransform(layerTransform, at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

        // Reader
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: avAsset) } catch { throw CompressionError.cannotRead }
        if limit != nil { reader.timeRange = CMTimeRange(start: .zero, duration: duration) }
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: hdr
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw CompressionError.cannotRead }
        reader.add(videoOutput)

        var stereo = AudioChannelLayout()
        stereo.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &stereo, count: MemoryLayout<AudioChannelLayout>.size)

        // Writer
        let outURL = TempFiles.url(ext: "mov")
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: outURL, fileType: .mov) } catch { throw CompressionError.cannotWrite }
        writer.shouldOptimizeForNetworkUse = true
        writer.metadata = (try? await avAsset.load(.metadata)) ?? []   // camera, place, date

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: outPlan.width,
            AVVideoHeightKey: outPlan.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: transfer,
                AVVideoYCbCrMatrixKey: matrix
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: outPlan.videoBitrate,
                AVVideoProfileLevelKey: (hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2
            ]
        ])
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw CompressionError.cannotWrite }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        var audioOutput: AVAssetReaderAudioMixOutput?
        if !audioTracks.isEmpty {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVChannelLayoutKey: layoutData,
                AVEncoderBitRateKey: audioBitrate
            ])
            input.expectsMediaDataInRealTime = false
            let out = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVChannelLayoutKey: layoutData,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            out.alwaysCopiesSampleData = false
            // Only read audio when it can also be written, otherwise the reader stalls.
            if writer.canAdd(input), reader.canAdd(out) {
                writer.add(input)
                reader.add(out)
                audioInput = input
                audioOutput = out
            }
        }

        guard reader.startReading() else { throw reader.error ?? CompressionError.cannotRead }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? CompressionError.cannotWrite
        }
        writer.startSession(atSourceTime: .zero)

        let job = PumpJob(reader: reader, writer: writer,
                          videoOutput: videoOutput, videoInput: videoInput,
                          audioOutput: audioOutput, audioInput: audioInput,
                          duration: seconds, cancel: cancel, progress: progress)
        do {
            try await job.run()
            try await verify(outURL, seconds: seconds, plan: outPlan, audio: !audioTracks.isEmpty, hdr: hdr)
        } catch {
            try? FileManager.default.removeItem(at: outURL)
            throw error
        }
        return outURL
    }

    /// The result must be complete before the original may be offered for deletion.
    private static func verify(_ url: URL, seconds: Double, plan: CompressionPlan, audio: Bool, hdr: Bool) async throws {
        let out = AVURLAsset(url: url)
        let length = try await out.load(.duration).seconds
        guard abs(length - seconds) <= max(0.5, seconds * 0.01),
              let track = try await out.loadTracks(withMediaType: .video).first else { throw CompressionError.badResult }
        let size = try await track.load(.naturalSize)
        let hasAudio = try await !out.loadTracks(withMediaType: .audio).isEmpty
        let isHDR = try await !out.loadTracks(withMediaCharacteristic: .containsHDRVideo).isEmpty
        guard Int(size.width) == plan.width, Int(size.height) == plan.height, hasAudio == audio, isHDR == hdr
        else { throw CompressionError.badResult }
        // The last second must decode, not only be listed in the header.
        let frames = AVAssetImageGenerator(asset: out)
        frames.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        guard (try? await frames.image(at: CMTime(seconds: max(0, length - 0.2), preferredTimescale: 600))) != nil
        else { throw CompressionError.badResult }
    }

    static func saveToLibrary(url: URL, original: PHAsset) async throws {
        do {
            if let id = try await LibraryGuard.saveCopy(of: original, file: url, type: .video) { CompressedLog.add(id) }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// Moves samples from reader outputs to writer inputs.
private final class PumpJob: @unchecked Sendable {
    let reader: AVAssetReader
    let writer: AVAssetWriter
    let videoOutput: AVAssetReaderOutput
    let videoInput: AVAssetWriterInput
    let audioOutput: AVAssetReaderOutput?
    let audioInput: AVAssetWriterInput?
    let duration: Double
    let cancel: CancelFlag
    let progress: (Double) -> Void

    init(reader: AVAssetReader, writer: AVAssetWriter,
         videoOutput: AVAssetReaderOutput, videoInput: AVAssetWriterInput,
         audioOutput: AVAssetReaderOutput?, audioInput: AVAssetWriterInput?,
         duration: Double, cancel: CancelFlag, progress: @escaping (Double) -> Void) {
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.videoInput = videoInput
        self.audioOutput = audioOutput
        self.audioInput = audioInput
        self.duration = duration
        self.cancel = cancel
        self.progress = progress
    }

    func run() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let group = DispatchGroup()

            pump(output: videoOutput, input: videoInput, queue: DispatchQueue(label: "compress.video"),
                 group: group, reportsProgress: true)
            if let audioOutput, let audioInput {
                pump(output: audioOutput, input: audioInput, queue: DispatchQueue(label: "compress.audio"),
                     group: group, reportsProgress: false)
            }

            group.notify(queue: .global(qos: .userInitiated)) {
                if self.cancel.isCancelled {
                    self.reader.cancelReading()
                    self.writer.cancelWriting()
                    cont.resume(throwing: CancellationError())
                    return
                }
                if self.reader.status == .failed || self.writer.status == .failed {
                    let err = self.reader.error ?? self.writer.error ?? CompressionError.failed
                    self.reader.cancelReading()
                    self.writer.cancelWriting()
                    cont.resume(throwing: err)
                    return
                }
                self.writer.finishWriting {
                    if self.writer.status == .completed {
                        cont.resume()
                    } else {
                        cont.resume(throwing: self.writer.error ?? CompressionError.failed)
                    }
                }
            }
        }
    }

    private func pump(output: AVAssetReaderOutput, input: AVAssetWriterInput, queue: DispatchQueue,
                      group: DispatchGroup, reportsProgress: Bool) {
        group.enter()
        var finished = false
        input.requestMediaDataWhenReady(on: queue) {
            if finished { return }
            while input.isReadyForMoreMediaData {
                if self.cancel.isCancelled || self.writer.status == .failed {
                    finished = true
                    input.markAsFinished()
                    group.leave()
                    return
                }
                if let buffer = output.copyNextSampleBuffer() {
                    if reportsProgress {
                        let t = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                        if t.isFinite { self.progress(min(1, max(0, t / self.duration))) }
                    }
                    if !input.append(buffer) {
                        finished = true
                        input.markAsFinished()
                        group.leave()
                        return
                    }
                } else {
                    finished = true
                    input.markAsFinished()
                    group.leave()
                    return
                }
            }
        }
    }
}
