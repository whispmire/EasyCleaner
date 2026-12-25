import UIKit
import XCTest
@testable import HeronaCleaner

final class LogicTests: XCTestCase {
    private func shot(_ sharp: Float, faces: Int = 0, closed: Int = 0, face: Float? = nil) -> ShotQuality {
        ShotQuality(sharp: sharp, exposure: 1, faces: faces, faceQuality: face, closedEyes: closed, aesthetics: nil)
    }

    private func candidate(_ q: ShotQuality?, favorite: Bool = false, edited: Bool = false) -> ShotRanker.Candidate {
        ShotRanker.Candidate(quality: q, favorite: favorite, edited: edited, pixels: 12_000_000)
    }

    func testPlural() {
        let forms = [0, 1, 2, 5, 11, 12, 21, 22, 25, 101, 111].map { plural($0, "группа", "группы", "групп") }
        XCTAssertEqual(forms, ["групп", "группа", "группы", "групп", "групп", "групп", "группа", "группы", "групп", "группа", "групп"])
    }

    func testDuration() {
        XCTAssertEqual(formatDuration(59.6), "1:00")
        XCTAssertEqual(formatDuration(3725), "1:02:05")
    }

    func testRankerPrefersSharpShot() {
        let v = ShotRanker.judge([candidate(shot(20)), candidate(shot(200)), candidate(shot(30))])
        XCTAssertEqual(v.best, 1)
        XCTAssertEqual(v.reasons, ["резче"])
    }

    func testRankerPrefersOpenEyes() {
        let v = ShotRanker.judge([candidate(shot(110, faces: 1, closed: 1, face: 0.5)), candidate(shot(100, faces: 1, face: 0.5))])
        XCTAssertEqual(v.best, 1)
        XCTAssertTrue(v.reasons.contains("глаза открыты"))
    }

    func testFavouriteAlwaysWins() {
        XCTAssertEqual(ShotRanker.judge([candidate(shot(1), favorite: true), candidate(shot(500))]).best, 0)
    }

    func testUnmeasuredGroupStillHasBest() {
        XCTAssertEqual(ShotRanker.judge([candidate(nil), candidate(shot(500), edited: true)]).best, 1)
    }

    func testPlanNeverGrowsVideo() {
        for q in CompressionQuality.allCases {
            for size in [CGSize(width: 3840, height: 2160), CGSize(width: 1080, height: 1920), CGSize(width: 641, height: 361)] {
                for rate in [200_000.0, 2_000_000, 50_000_000] {
                    let p = VideoCompressor.plan(displaySize: size, sourceBitrate: rate, quality: q)
                    XCTAssertLessThan(Double(p.videoBitrate), rate)
                    XCTAssertEqual(p.width % 2 + p.height % 2, 0)
                    XCTAssertLessThanOrEqual(CGFloat(max(p.width, p.height)), min(q.maxSide, max(size.width, size.height) + 1))
                }
            }
        }
    }

    func testSamePictureSurvivesResizeButNotChange() throws {
        func draw(_ side: CGFloat, dot: Bool) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
                UIColor.darkGray.setFill()
                c.fill(CGRect(x: 0, y: 0, width: side, height: side))
                UIColor.orange.setFill()
                c.cgContext.fillEllipse(in: CGRect(x: side * 0.2, y: side * 0.3, width: side * 0.5, height: side * 0.4))
                if dot {
                    UIColor.white.setFill()
                    c.fill(CGRect(x: side * 0.8, y: side * 0.1, width: side * 0.06, height: side * 0.06))
                }
            }
            return try XCTUnwrap(ImageMath.signature(XCTUnwrap(image.cgImage)))
        }
        XCTAssertTrue(ImageMath.isSamePicture(try draw(640, dot: false), try draw(320, dot: false)))
        XCTAssertFalse(ImageMath.isSamePicture(try draw(640, dot: false), try draw(640, dot: true)))
    }
}
