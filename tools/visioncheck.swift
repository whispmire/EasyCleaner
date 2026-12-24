// Measures real Vision feature-print distances on macOS (the simulator may not run the model).
// usage: visioncheck <dir>; files named <scene>__<variant>.jpg
import Foundation
import ImageIO
import Vision

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }
var prints: [(String, String, VNFeaturePrintObservation)] = []
for f in files {
    let src = CGImageSourceCreateWithURL(f as CFURL, nil)!
    let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                          kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary)!
    let r = VNGenerateImageFeaturePrintRequest()
    r.revision = VNGenerateImageFeaturePrintRequestRevision2
    try VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
    let parts = f.deletingPathExtension().lastPathComponent.components(separatedBy: "__")
    prints.append((parts[0], parts[1], r.results!.first!))
}
var same: [Float] = [], other: [Float] = []
for i in prints.indices {
    for j in prints.indices where j > i {
        var d: Float = 0
        try prints[i].2.computeDistance(&d, to: prints[j].2)
        if prints[i].0 == prints[j].0 {
            same.append(d)
            print(String(format: "same  %.3f  %@ %@/%@", d, prints[i].0, prints[i].1, prints[j].1))
        } else { other.append(d) }
    }
}
other.sort()
print(String(format: "SAME max %.3f | OTHER min %.3f, 5%% %.3f, median %.3f | threshold 0.50",
             same.max()!, other.first!, other[other.count / 20], other[other.count / 2]))
