import AVFoundation
import Photos
import UIKit

enum MediaError: LocalizedError {
    case noPhotoResource
    var errorDescription: String? { "У Live Photo не найдено фото" }
}

enum LivePhotoConverter {
    /// Saves the still image of a Live Photo as a new photo (date, location, favourite kept).
    static func convertToStill(_ asset: PHAsset) async throws {
        guard !LibraryGuard.isOn else { throw GuardError.locked }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let photo = resources.first(where: { $0.type == .fullSizePhoto })
                ?? resources.first(where: { $0.type == .photo })
        else { throw MediaError.noPhotoResource }

        var ext = (photo.originalFilename as NSString).pathExtension
        if ext.isEmpty { ext = "heic" }
        let url = TempFiles.url(ext: ext)

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: photo, toFile: url, options: opts) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }

        do {
            try await LibraryGuard.saveCopy(of: asset, file: url, type: .photo)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let manager = PHCachingImageManager()

    /// Result of one request: whichever comes first, the picture or the cancellation.
    private final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<UIImage?, Never>?
        private var request: PHImageRequestID?
        private var cancelled = false

        func start(_ c: CheckedContinuation<UIImage?, Never>) { lock.lock(); cont = c; lock.unlock() }

        func finish(_ image: UIImage?) {
            lock.lock()
            let c = cont
            cont = nil
            lock.unlock()
            c?.resume(returning: image)
        }

        func began(_ id: PHImageRequestID, _ manager: PHImageManager) {
            lock.lock()
            request = id
            let late = cancelled
            lock.unlock()
            if late { stop(manager) }
        }

        func stop(_ manager: PHImageManager) {
            lock.lock()
            cancelled = true
            let id = request
            lock.unlock()
            if let id {
                manager.cancelImageRequest(id)
                finish(nil)
            }
        }
    }

    /// A cell that scrolled away cancels its request, so fast scrolling does not pile up work.
    func image(for asset: PHAsset, side: CGFloat, contentMode: PHImageContentMode = .aspectFill) async -> UIImage? {
        let pending = Pending()
        let manager = self.manager
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                pending.start(cont)
                let opts = PHImageRequestOptions()
                opts.deliveryMode = .highQualityFormat   // exactly one callback
                opts.resizeMode = .fast
                opts.isNetworkAccessAllowed = true
                let id = manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: contentMode, options: opts) { image, _ in
                    pending.finish(image)
                }
                pending.began(id, manager)
            }
        } onCancel: {
            pending.stop(manager)
        }
    }

    func playerItem(for asset: PHAsset) async -> AVPlayerItem? {
        await withCheckedContinuation { (cont: CheckedContinuation<AVPlayerItem?, Never>) in
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .automatic
            manager.requestPlayerItem(forVideo: asset, options: opts) { item, _ in
                cont.resume(returning: item)
            }
        }
    }
}
