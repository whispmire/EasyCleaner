import ImageIO
import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 0.30, green: 0.56, blue: 1.0)
    static let purple = Color(red: 0.72, green: 0.40, blue: 1.0)
    static let card = Color(red: 0.075, green: 0.086, blue: 0.122)
    static let cardStroke = Color.white.opacity(0.05)

    static let background = LinearGradient(
        colors: [Color(red: 0.043, green: 0.051, blue: 0.078), Color(red: 0.027, green: 0.031, blue: 0.051)],
        startPoint: .top, endPoint: .bottom
    )

    static let brand = LinearGradient(
        colors: [Color(red: 0.10, green: 0.45, blue: 1.0), Color(red: 0.60, green: 0.32, blue: 1.0)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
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
