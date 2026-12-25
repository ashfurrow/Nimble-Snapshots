// This Swift image comparison and diff logic is based on the MIT-licensed
// iOSSnapshotTestCase (originally FBSnapshotTestCase) by Facebook and Uber.
// https://github.com/uber/ios-snapshot-test-case

import CoreGraphics
import Foundation
import UIKit

enum SnapshotComparisonResult: Equatable, Sendable {
    case equal
    case differentSizes(reference: CGSize, captured: CGSize)
    case differentPixels(diffPercentage: CGFloat)
    case invalidImage
}

enum SnapshotImageComparator {
    static func compare(reference: UIImage,
                        captured: UIImage,
                        perPixelTolerance: CGFloat,
                        overallTolerance: CGFloat) -> SnapshotComparisonResult {
        guard let refCG = reference.cgImage, let capCG = captured.cgImage else {
            return .invalidImage
        }

        let width = refCG.width
        let height = refCG.height
        guard width == capCG.width, height == capCG.height else {
            return .differentSizes(
                reference: CGSize(width: width, height: height),
                captured: CGSize(width: capCG.width, height: capCG.height)
            )
        }

        let pixelCount = width * height
        guard pixelCount > 0 else {
            return .equal
        }

        guard let refBuffer = extractRGBABuffer(from: refCG) else {
            return .invalidImage
        }
        defer { free(refBuffer) }

        guard let capBuffer = extractRGBABuffer(from: capCG) else {
            return .invalidImage
        }
        defer { free(capBuffer) }

        return compareBuffers(
            reference: refBuffer,
            captured: capBuffer,
            pixelCount: pixelCount,
            perPixelTolerance: perPixelTolerance,
            overallTolerance: overallTolerance
        )
    }

    private static func compareBuffers(reference: UnsafeMutableRawPointer,
                                       captured: UnsafeMutableRawPointer,
                                       pixelCount: Int,
                                       perPixelTolerance: CGFloat,
                                       overallTolerance: CGFloat) -> SnapshotComparisonResult {
        if memcmp(reference, captured, pixelCount * 4) == 0 {
            return .equal
        }
        if overallTolerance == 0, perPixelTolerance == 0 {
            return .differentPixels(diffPercentage: 1.0)
        }

        let refPixels = reference.bindMemory(to: UInt32.self, capacity: pixelCount)
        let capPixels = captured.bindMemory(to: UInt32.self, capacity: pixelCount)
        return comparePixelBuffers(
            reference: refPixels,
            captured: capPixels,
            pixelCount: pixelCount,
            perPixelTolerance: perPixelTolerance,
            overallTolerance: overallTolerance
        )
    }

    static func diffImage(reference: UIImage, captured: UIImage) -> UIImage {
        let size = CGSize(
            width: max(reference.size.width, captured.size.width),
            height: max(reference.size.height, captured.size.height)
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.preferredRange = .standard
        format.opaque = true
        format.scale = max(reference.scale, captured.scale)

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cgContext = context.cgContext
            reference.draw(in: CGRect(origin: .zero, size: reference.size))
            cgContext.setAlpha(0.5)
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            captured.draw(in: CGRect(origin: .zero, size: captured.size))
            cgContext.setBlendMode(.difference)
            cgContext.setFillColor(UIColor.white.cgColor)
            cgContext.fill(CGRect(origin: .zero, size: reference.size))
            cgContext.endTransparencyLayer()
        }
    }

    private static func extractRGBABuffer(from cgImage: CGImage) -> UnsafeMutableRawPointer? {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        let totalBytes = height * bytesPerRow
        guard let buffer = calloc(1, totalBytes) else {
            return nil
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            free(buffer)
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private static func comparePixelBuffers(reference: UnsafePointer<UInt32>,
                                            captured: UnsafePointer<UInt32>,
                                            pixelCount: Int,
                                            perPixelTolerance: CGFloat,
                                            overallTolerance: CGFloat) -> SnapshotComparisonResult {
        if perPixelTolerance >= 1 {
            return .equal
        }

        // For integer deltas, delta / 256 <= tolerance is equivalent to delta <= floor(tolerance * 256).
        let maxDifference = perPixelTolerance > 0 ? Int(perPixelTolerance * 256) : 0
        let totalPixels = CGFloat(pixelCount)
        var diffPixelCount = 0
        var index = 0
        while index < pixelCount {
            let refPixel = reference[index]
            let capPixel = captured[index]
            index &+= 1
            if refPixel == capPixel {
                continue
            }
            if maxDifference > 0, pixelsMatch(refPixel, capPixel, maxDifference: maxDifference) {
                continue
            }

            diffPixelCount &+= 1
            let percent = CGFloat(diffPixelCount) / totalPixels
            if percent > overallTolerance {
                return .differentPixels(diffPercentage: percent)
            }
        }

        return .equal
    }

    private static func pixelsMatch(_ reference: UInt32, _ captured: UInt32, maxDifference: Int) -> Bool {
        let minDifference = -maxDifference
        let diff0 = Int(reference & 0xFF) &- Int(captured & 0xFF)
        let diff1 = Int((reference &>> 8) & 0xFF) &- Int((captured &>> 8) & 0xFF)
        let diff2 = Int((reference &>> 16) & 0xFF) &- Int((captured &>> 16) & 0xFF)
        let diff3 = Int(reference &>> 24) &- Int(captured &>> 24)
        return diff0 >= minDifference && diff0 <= maxDifference &&
            diff1 >= minDifference && diff1 <= maxDifference &&
            diff2 >= minDifference && diff2 <= maxDifference &&
            diff3 >= minDifference && diff3 <= maxDifference
    }
}
