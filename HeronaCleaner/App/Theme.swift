import ImageIO
import SwiftUI
import UIKit

/// Black shapes on white, like the logo. The orange of its sun marks only what needs attention.
enum Theme {
    static let ink = Color(red: 0.043, green: 0.043, blue: 0.043)
    static let sun = Color(red: 1.0, green: 0.57, blue: 0.0)
    static let paper = Color.white
    static let card = Color(red: 0.957, green: 0.957, blue: 0.945)
    static let line = Color(red: 0.87, green: 0.87, blue: 0.85)
}

private let byteFormatter: ByteCountFormatter = {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false   // "0 KB" instead of "Zero KB"
    return f
}()

/// Zero shown in kilobytes ("0 KB" / "0 КБ") so empty states match the other sizes.
private let zeroBytesText: String = {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = [.useKB]
    f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: 0)
}()

func formatBytes(_ bytes: Int64) -> String {
    guard bytes > 0 else { return zeroBytesText }
    return byteFormatter.string(fromByteCount: bytes)
}

func formatDuration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Russian plural form: plural(5, "группа", "группы", "групп")
func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let n10 = n % 10, n100 = n % 100
    if n10 == 1 && n100 != 11 { return one }
    if (2...4).contains(n10) && !(12...14).contains(n100) { return few }
    return many
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// Thread-safe cancellation flag shared between UI and background work.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
}
