import Foundation
import Photos
import UIKit

enum GuardError: LocalizedError {
    case locked
    var errorDescription: String? { "Включена защита галереи — ничего не изменено" }
}

/// The only door to the photo library. Every change (delete, save) goes through `change`,
/// which refuses while protection is on. Protection is on until the user turns it off.
enum LibraryGuard {
    static let key = "protectionOn"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func change(_ block: @escaping () -> Void) async throws {
        guard !isOn else { throw GuardError.locked }
        try await PHPhotoLibrary.shared().performChanges(block)
    }

    /// User albums that contain the asset and accept new items.
    static func albums(of asset: PHAsset) -> [PHAssetCollection] {
        let found = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        return (0..<found.count).map { found.object(at: $0) }.filter { $0.canPerform(.addContent) }
    }

    private final class Created: @unchecked Sendable { var id: String? }

    /// Saves a file as a new asset that keeps date, place, favourite flag, albums and file name of `original`.
    /// Returns the identifier of the new asset.
    @discardableResult
    static func saveCopy(of original: PHAsset, file url: URL, type: PHAssetResourceType) async throws -> String? {
        let date = original.creationDate
        let location = original.location
        let favorite = original.isFavorite
        let targets = albums(of: original)
        let baseName = (original.debugName as NSString).deletingPathExtension
        let name = baseName.isEmpty || original.debugName == original.localIdentifier ? nil : baseName + "." + url.pathExtension
        let created = Created()
        try await change {
            let request = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.shouldMoveFile = true
            opts.originalFilename = name
            request.addResource(with: type, fileURL: url, options: opts)
            request.creationDate = date
            request.location = location
            request.isFavorite = favorite
            if let placeholder = request.placeholderForCreatedAsset {
                created.id = placeholder.localIdentifier
                for album in targets {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }
        return created.id
    }
}

/// Videos made by this app, so that a copy can be told from its original in the list.
enum CompressedLog {
    private static let key = "compressedVideos"
    static var ids: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func add(_ id: String) { UserDefaults.standard.set(Array(ids.union([id])), forKey: key) }
}

/// Keeps the screen on while something long is running (a locked iPhone suspends the app).
@MainActor
enum KeepAwake {
    private static var count = 0
    static func begin() { count += 1; UIApplication.shared.isIdleTimerDisabled = true }
    static func end() {
        count = max(0, count - 1)
        if count == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

/// Temporary files made by this app. Leftovers of an interrupted run are removed at launch.
enum TempFiles {
    private static let prefix = "heronacleaner-"

    static func url(ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(prefix + UUID().uuidString)
            .appendingPathExtension(ext)
    }

    static func cleanUp() {
        let dir = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: f)
        }
    }
}
