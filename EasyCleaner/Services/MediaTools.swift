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
        let resources = PHAssetResource.assetResources(for: asset)
        guard let photo = resources.first(where: { $0.type == .fullSizePhoto })
                ?? resources.first(where: { $0.type == .photo })
        else { throw MediaError.noPhotoResource }

        var ext = (photo.originalFilename as NSString).pathExtension
        if ext.isEmpty { ext = "heic" }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: photo, toFile: url, options: opts) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }

        let creationDate = asset.creationDate
        let location = asset.location
        let favorite = asset.isFavorite
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let o = PHAssetResourceCreationOptions()
                o.shouldMoveFile = true
                request.addResource(with: .photo, fileURL: url, options: o)
                request.creationDate = creationDate
                request.location = location
                request.isFavorite = favorite
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let manager = PHCachingImageManager()

    func image(for asset: PHAsset, side: CGFloat, contentMode: PHImageContentMode = .aspectFill) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat   // exactly one callback
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                 contentMode: contentMode, options: opts) { image, _ in
                cont.resume(returning: image)
            }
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
