import CoreGraphics
@testable import Nimble_Snapshots
import UIKit
import XCTest

@MainActor
final class SnapshotEngineTests: XCTestCase {
    func testSnapshotImageComparatorTolerancesAndWideColor() {
        let size = CGSize(width: 10, height: 10)
        let widerSize = CGSize(width: 12, height: 10)
        let base = makeSolidImage(color: UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1), size: size)
        let slightlyOff = makeSolidImage(color: UIColor(red: 0.51, green: 0.5, blue: 0.5, alpha: 1), size: size)
        let wider = makeSolidImage(color: .gray, size: widerSize)
        let extended = makeSolidImage(
            color: UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1), size: size, preferredRange: .extended
        )

        XCTAssertEqual(compare(base, base), .equal)
        XCTAssertEqual(compare(base, wider), .differentSizes(reference: size, captured: widerSize))
        XCTAssertNotEqual(compare(base, slightlyOff), .equal)
        XCTAssertEqual(compare(base, slightlyOff, perPixel: 0.02), .equal)
        XCTAssertEqual(compare(base, extended, perPixel: 0.01), .equal)
        XCTAssertEqual(SnapshotImageComparator.diffImage(reference: base, captured: wider).size, widerSize)
    }

    func testOverallToleranceIncludesExactBoundary() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { $0 < 5 ? [255, 0, 0, 255] : [0, 0, 0, 255] }

        XCTAssertEqual(compare(reference, captured, overall: 0.10), .equal)
        XCTAssertEqual(compare(reference, captured, overall: 0.05), .equal)
        XCTAssertEqual(compare(reference, captured, overall: 0.04), .differentPixels(diffPercentage: 0.05))
    }

    func testOverallToleranceReportsFirstExcessPixel() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { $0 < 50 ? [255, 0, 0, 255] : [0, 0, 0, 255] }

        XCTAssertEqual(compare(reference, captured, overall: 0.10), .differentPixels(diffPercentage: 0.11))
        XCTAssertEqual(compare(reference, captured, overall: 0.29), .differentPixels(diffPercentage: 0.30))
    }

    func testZeroPerPixelToleranceCountsSingleChannelSteps() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { $0 >= 96 ? [0, 1, 0, 255] : [0, 0, 0, 255] }

        XCTAssertEqual(compare(reference, captured, overall: 0.04), .equal)
        XCTAssertEqual(compare(reference, captured, overall: 0.03), .differentPixels(diffPercentage: 0.04))
    }

    func testOverallToleranceCountsOnlyPixelsOutsidePerPixelTolerance() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { index in
            if index < 20 {
                return [2, 0, 0, 255]
            }
            return index < 25 ? [255, 0, 0, 255] : [0, 0, 0, 255]
        }

        XCTAssertEqual(compare(reference, captured, perPixel: 0.01, overall: 0.05), .equal)
        XCTAssertEqual(
            compare(reference, captured, perPixel: 0.01, overall: 0.04),
            .differentPixels(diffPercentage: 0.05)
        )
        XCTAssertEqual(compare(reference, captured, overall: 0.05), .differentPixels(diffPercentage: 0.06))
    }

    func testIdenticalImagesWithAndWithoutTolerances() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage()

        XCTAssertEqual(compare(reference, captured), .equal)
        XCTAssertEqual(compare(reference, captured, perPixel: 0.02), .equal)
        XCTAssertEqual(compare(reference, captured, overall: 0.1), .equal)
        XCTAssertEqual(compare(reference, captured, perPixel: 0.05, overall: 0.1), .equal)
    }

    func testZeroTolerancesReportFullMismatchForOnePixel() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { $0 == 99 ? [0, 0, 1, 255] : [0, 0, 0, 255] }

        XCTAssertEqual(compare(reference, captured), .differentPixels(diffPercentage: 1.0))
    }

    func testPerPixelToleranceIncludesExactBoundaryForEveryChannel() throws {
        let reference = try makeRGBAImage()
        let tolerance = CGFloat(2) / 256
        let atLimit = try makeRGBAImage { _ in [2, 2, 2, 253] }
        XCTAssertEqual(compare(reference, atLimit, perPixel: tolerance), .equal)
        XCTAssertEqual(
            compare(reference, atLimit, perPixel: tolerance.nextDown),
            .differentPixels(diffPercentage: 0.01)
        )

        let overLimit: [RGBA] = [[3, 0, 0, 255], [0, 3, 0, 255], [0, 0, 3, 255], [0, 0, 0, 252]]
        for pixel in overLimit {
            let captured = try makeRGBAImage { _ in pixel }
            XCTAssertEqual(compare(reference, captured, perPixel: tolerance), .differentPixels(diffPercentage: 0.01))
        }
    }

    func testPerPixelToleranceExtremesAndInvalidImage() throws {
        let reference = try makeRGBAImage()
        let captured = try makeRGBAImage { _ in [255, 255, 255, 255] }

        XCTAssertEqual(compare(reference, captured, perPixel: 1), .equal)
        XCTAssertEqual(compare(reference, captured, perPixel: .infinity), .equal)
        XCTAssertEqual(compare(reference, captured, perPixel: .nan), .differentPixels(diffPercentage: 0.01))
        XCTAssertEqual(compare(reference, captured, perPixel: -1), .differentPixels(diffPercentage: 0.01))
        XCTAssertEqual(compare(reference, UIImage(), perPixel: 1), .invalidImage)
    }

    func testSnapshotFileNameNormalization() {
        let scaled = SnapshotController.normalizedFileName(
            baseName: "snap", identifier: nil, options: .screenScale, screenScale: 3
        )
        XCTAssertEqual(scaled, "snap@3x.png")

        let unscaled = SnapshotController.normalizedFileName(
            baseName: "my.snap", identifier: "id", options: [], screenScale: 3
        )
        XCTAssertEqual(unscaled, "my.snap_id.png")

        let agnostic = SnapshotController.normalizedFileName(
            baseName: "custom",
            identifier: "bootstrap",
            options: [.device, .os, .screenSize, .screenScale],
            deviceModel: "iPhone",
            osVersion: "27.2",
            screenSize: CGSize(width: 402, height: 874),
            screenScale: 3
        )
        XCTAssertEqual(agnostic, "custom_bootstrap_iPhone_27_2_402x874@3x.png")
    }

    func testSnapshotControllerSavesFailureDiffArtifacts() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let refDir = tempDir.appendingPathComponent("ref")
        let diffDir = tempDir.appendingPathComponent("diff")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.backgroundColor = .orange
        let recorder = SnapshotController(
            folderName: "DiffSuite",
            fileNameOptions: .screenScale,
            recordMode: true,
            referenceImagesDirectory: refDir.path,
            imageDiffDirectory: diffDir.path,
            usesDrawRect: false
        )
        XCTAssertTrue(recorder.compareSnapshot(
            of: view, named: "mismatch", identifier: nil, perPixelTolerance: 0, overallTolerance: 0
        ))

        view.backgroundColor = .blue
        let verifier = SnapshotController(
            folderName: "DiffSuite",
            fileNameOptions: .screenScale,
            recordMode: false,
            referenceImagesDirectory: refDir.path,
            imageDiffDirectory: diffDir.path,
            usesDrawRect: false
        )
        XCTAssertFalse(verifier.compareSnapshot(
            of: view, named: "mismatch", identifier: nil, perPixelTolerance: 0, overallTolerance: 0
        ))

        let files = try FileManager.default.contentsOfDirectory(
            atPath: diffDir.appendingPathComponent("DiffSuite").path
        )
        XCTAssertTrue(files.contains { $0.hasPrefix("reference_mismatch") })
        XCTAssertTrue(files.contains { $0.hasPrefix("failed_mismatch") })
        XCTAssertTrue(files.contains { $0.hasPrefix("diff_mismatch") })
    }
}

extension SnapshotEngineTests {
    func testOddPixelCountsIncludeTheLastPixel() throws {
        for (width, height) in [(1, 1), (3, 3), (7, 5)] {
            let count = width * height
            let fraction = 1 / CGFloat(count)
            let reference = try makeRGBAImage(width: width, height: height)
            let captured = try makeRGBAImage(width: width, height: height) {
                $0 == count - 1 ? [0, 0, 1, 255] : [0, 0, 0, 255]
            }

            XCTAssertEqual(compare(reference, reference), .equal)
            XCTAssertEqual(compare(reference, captured, perPixel: 1 / 256), .equal)
            XCTAssertEqual(compare(reference, captured, overall: fraction), .equal)
            XCTAssertEqual(
                compare(reference, captured, overall: fraction.nextDown),
                .differentPixels(diffPercentage: fraction)
            )
        }
    }

    func testFirstExcessPixelInPair() throws {
        let reference = try makeRGBAImage(width: 3, height: 3)
        let captured = try makeRGBAImage(width: 3, height: 3) { $0 < 4 ? [1, 0, 0, 255] : [0, 0, 0, 255] }
        XCTAssertEqual(compare(reference, captured, overall: 2 / 9), .differentPixels(diffPercentage: 3 / 9))
    }

    func testChunkBoundariesAndScatteredDifferences() throws {
        let reference = try makeRGBAImage(width: 17, height: 17)
        let singles = [31, 32, 63, 64, 127, 128, 255, 256, 288].map { [$0] }
        for indices in singles + [[62, 63, 64, 65], [0, 100, 200]] {
            let captured = try makeRGBAImage(width: 17, height: 17) {
                indices.contains($0) ? [0, 1, 0, 255] : [0, 0, 0, 255]
            }
            let expected: CGFloat = indices.count == 1 ? 1 / 289 : 3 / 289
            let threshold: CGFloat = indices.count == 1 ? 0.001 : 2 / 289
            XCTAssertEqual(compare(reference, captured, overall: CGFloat(indices.count) / 289), .equal, "\(indices)")
            XCTAssertEqual(
                compare(reference, captured, overall: threshold),
                .differentPixels(diffPercentage: expected),
                "\(indices)"
            )
        }
    }
}

private func compare(_ reference: UIImage,
                     _ captured: UIImage,
                     perPixel: CGFloat = 0,
                     overall: CGFloat = 0) -> SnapshotComparisonResult {
    SnapshotImageComparator.compare(
        reference: reference, captured: captured, perPixelTolerance: perPixel, overallTolerance: overall
    )
}

@MainActor
private func makeSolidImage(color: UIColor,
                            size: CGSize,
                            preferredRange: UIGraphicsImageRendererFormat.Range = .standard) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = true
    format.preferredRange = preferredRange
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        color.setFill()
        context.fill(CGRect(origin: .zero, size: size))
    }
}

private typealias RGBA = SIMD4<UInt8>

// Specify premultiplied bytes to avoid UIColor rounding. By default each pixel represents one percent.
private func makeRGBAImage(width: Int = 10,
                           height: Int = 10,
                           _ pixel: (Int) -> RGBA = { _ in [0, 0, 0, 255] }) throws -> UIImage {
    let pixels = (0..<(width * height)).map(pixel)
    let data = pixels.withUnsafeBytes { Data($0) }
    let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
    let image = try XCTUnwrap(CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    ))
    return UIImage(cgImage: image)
}
