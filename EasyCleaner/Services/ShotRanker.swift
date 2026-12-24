import CoreImage
import Foundation
import Vision

/// What is measured on each shot of a "similar" group.
struct ShotQuality: Codable, Equatable {
    var sharp: Float            // Laplacian variance on a 512 px copy
    var exposure: Float         // 0…1, share of pixels that are neither crushed nor blown out
    var faces: Int
    var faceQuality: Float?     // 0…1, Vision capture quality, average over faces
    var closedEyes: Int         // faces with a closed eye
    var aesthetics: Float?      // -1…1, iOS 18+
}

/// Picks the best shot of a group. Pure logic: scores are only comparable inside one group.
enum ShotRanker {
    struct Candidate {
        var quality: ShotQuality?
        var favorite: Bool
        var edited: Bool
        var pixels: Int
    }

    struct Verdict: Equatable {
        var best: Int
        var reasons: [String]
    }

    static func scores(_ c: [Candidate]) -> [Double] {
        let maxSharp = c.compactMap { $0.quality?.sharp }.max() ?? 0
        let maxPixels = c.map(\.pixels).max() ?? 0
        let groupHasFaces = c.contains { ($0.quality?.faces ?? 0) > 0 }
        // Compare quality only when every shot was measured, otherwise it would be unfair.
        let measured = c.allSatisfy { $0.quality != nil }
        return c.map { x in
            var s = 0.0
            if maxPixels > 0 { s += 0.10 * Double(x.pixels) / Double(maxPixels) }
            if x.favorite { s += 10 }          // the user already chose this one
            if x.edited { s += 0.30 }
            guard measured, let q = x.quality else { return s }
            if maxSharp > 0 { s += 0.40 * Double((q.sharp / maxSharp).squareRoot()) }
            s += 0.15 * Double(q.exposure)
            if let a = q.aesthetics { s += 0.15 * Double((a + 1) / 2) }
            if groupHasFaces {
                s += 0.30 * Double(q.faceQuality ?? 0)
                if q.faces > 0 { s -= 0.35 * Double(q.closedEyes) / Double(q.faces) }
            }
            return s
        }
    }

    static func judge(_ c: [Candidate]) -> Verdict {
        let s = scores(c)
        guard let best = s.indices.max(by: { s[$0] < s[$1] }) else { return Verdict(best: 0, reasons: []) }
        var why: [String] = []
        let others = c.indices.filter { $0 != best }
        if c[best].favorite { why.append("в избранном") }
        if c[best].edited && others.contains(where: { !c[$0].edited }) { why.append("отредактировано") }
        if let q = c[best].quality {
            let rest = others.compactMap { c[$0].quality }
            if !rest.isEmpty {
                func mean(_ f: (ShotQuality) -> Float) -> Float { rest.map(f).reduce(0, +) / Float(rest.count) }
                if q.faces > 0, q.closedEyes == 0, rest.contains(where: { $0.closedEyes > 0 }) { why.append("глаза открыты") }
                if q.sharp > mean({ $0.sharp }) * 1.15 { why.append("резче") }
                if let f = q.faceQuality, f > mean({ $0.faceQuality ?? 0 }) + 0.05 { why.append("лица лучше") }
                if q.exposure > mean({ $0.exposure }) + 0.03 { why.append("лучше свет") }
            }
        }
        if let big = others.map({ c[$0].pixels }).max(), Double(c[best].pixels) > Double(big) * 1.1 { why.append("больше разрешение") }
        return Verdict(best: best, reasons: Array(why.prefix(3)))
    }

    // MARK: Measuring

    private static let eyeDetector = CIDetector(ofType: CIDetectorTypeFace, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])

    static func measure(_ cg: CGImage, orientation: CGImagePropertyOrientation) -> ShotQuality {
        let side = 512
        let w = cg.width >= cg.height ? side : max(16, side * cg.width / max(cg.height, 1))
        let h = cg.width >= cg.height ? max(16, side * cg.height / max(cg.width, 1)) : side
        let gray = ImageMath.gray(cg, width: w, height: h) ?? []
        var q = ShotQuality(sharp: ImageMath.laplacianVariance(gray, width: w, height: h),
                            exposure: ImageMath.exposure(gray),
                            faces: 0, faceQuality: nil, closedEyes: 0, aesthetics: nil)

        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
        let faceRequest = VNDetectFaceCaptureQualityRequest()
        if (try? handler.perform([faceRequest])) != nil, let faces = faceRequest.results, !faces.isEmpty {
            q.faces = faces.count
            let values = faces.compactMap(\.faceCaptureQuality)
            if !values.isEmpty { q.faceQuality = values.reduce(0, +) / Float(values.count) }
            let found = eyeDetector?.features(in: CIImage(cgImage: cg), options: [
                CIDetectorEyeBlink: true, CIDetectorImageOrientation: Int(orientation.rawValue)
            ]) ?? []
            let closed = found.compactMap { $0 as? CIFaceFeature }.filter { $0.leftEyeClosed || $0.rightEyeClosed }.count
            q.closedEyes = min(closed, q.faces)
        }
        if #available(iOS 18.0, *) {
            let request = VNCalculateImageAestheticsScoresRequest()
            if (try? handler.perform([request])) != nil { q.aesthetics = request.results?.first?.overallScore }
        }
        return q
    }
}
