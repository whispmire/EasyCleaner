import CoreGraphics
import Foundation

/// Small image measurements used by the scanner. No Photos or Vision here.
enum ImageMath {
    private static func draw(_ cg: CGImage, _ ctx: CGContext?, _ w: Int, _ h: Int) -> Bool {
        guard let ctx else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }

    static func gray(_ cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { buf in
            draw(cg, CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGImageAlphaInfo.none.rawValue), width, height)
        }
        return ok ? pixels : nil
    }

    static func rgbx(_ cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ok = pixels.withUnsafeMutableBytes { buf in
            draw(cg, CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), width, height)
        }
        return ok ? pixels : nil
    }

    /// 64-bit difference hash: survives re-encoding and resizing.
    static func dHash(_ cg: CGImage) -> UInt64 {
        guard let p = gray(cg, width: 9, height: 8) else { return 0 }
        var h: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                h <<= 1
                if p[y * 9 + x] > p[y * 9 + x + 1] { h |= 1 }
            }
        }
        return h
    }

    static let signatureSide = 32

    /// 32x32 grey + 8x8 colour thumbnail, used to confirm that two photos are the same picture.
    static func signature(_ cg: CGImage) -> Data? {
        guard let g = gray(cg, width: signatureSide, height: signatureSide),
              let c = rgbx(cg, width: 8, height: 8) else { return nil }
        return Data(g + c)
    }

    /// Mean and largest cell difference of two signatures.
    static func difference(_ a: Data, _ b: Data) -> (mean: Double, max: Int)? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var sum = 0, top = 0
        for (x, y) in zip(a, b) {
            let d = abs(Int(x) - Int(y))
            sum += d
            top = max(top, d)
        }
        return (Double(sum) / Double(a.count), top)
    }

    /// Same picture, at most re-encoded or resized. Two frames of a burst must not pass.
    static func isSamePicture(_ a: Data, _ b: Data) -> Bool {
        guard let d = difference(a, b) else { return false }
        return d.mean <= 1.0 && d.max <= 4
    }

    static func laplacianVariance(_ p: [UInt8], width w: Int, height h: Int) -> Float {
        guard w > 2, h > 2, p.count == w * h else { return 0 }
        var sum = 0.0, sumSq = 0.0
        p.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let around: Int = Int(p[i - w]) + Int(p[i + w]) + Int(p[i - 1]) + Int(p[i + 1])
                    let v = Double(4 * Int(p[i]) - around)
                    sum += v
                    sumSq += v * v
                }
            }
        }
        let n = Double((w - 2) * (h - 2))
        let mean = sum / n
        return Float(sumSq / n - mean * mean)
    }

    static func exposure(_ p: [UInt8]) -> Float {
        guard !p.isEmpty else { return 0 }
        var bad = 0
        for v in p where v < 6 || v > 249 { bad += 1 }
        return 1 - Float(bad) / Float(p.count)
    }
}
