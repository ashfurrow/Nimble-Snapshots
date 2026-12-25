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
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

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

        if perPixelTolerance >= 1 {
            return .equal
        }

        // Integer channel deltas satisfy delta / 256 <= tolerance up to floor(tolerance * 256).
        var comparator = PixelBufferComparator(
            pixelCount: pixelCount,
            maxDifference: perPixelTolerance > 0 ? UInt64(perPixelTolerance * 256) : 0,
            overallTolerance: overallTolerance
        )
        return comparator.compare(reference: reference, captured: captured)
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

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: sRGBColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            free(buffer)
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}

private struct PixelBufferComparator {
    private static let chunkPairs = 16

    let pixelCount: Int
    let totalPixels: CGFloat
    let maxDifference: UInt64
    let overallTolerance: CGFloat
    var diffPixelCount = 0

    init(pixelCount: Int, maxDifference: UInt64, overallTolerance: CGFloat) {
        self.pixelCount = pixelCount
        self.totalPixels = CGFloat(pixelCount)
        self.maxDifference = maxDifference
        self.overallTolerance = overallTolerance
    }

    private var diffPercentage: CGFloat {
        CGFloat(diffPixelCount) / totalPixels
    }

    mutating func compare(reference: UnsafeMutableRawPointer,
                          captured: UnsafeMutableRawPointer) -> SnapshotComparisonResult {
        // calloc aligns both buffers for UInt64. Leave any final unpaired pixel outside the binding.
        let pairCount = pixelCount / 2
        if pairCount > 0 {
            let refPairs = reference.bindMemory(to: UInt64.self, capacity: pairCount)
            let capPairs = captured.bindMemory(to: UInt64.self, capacity: pairCount)
            if exceedsTolerance(refPairs, capPairs, pairCount: pairCount) {
                return .differentPixels(diffPercentage: diffPercentage)
            }
        }

        if pixelCount % 2 != 0 {
            let offset = pairCount * MemoryLayout<UInt64>.stride
            let refPixel = reference.load(fromByteOffset: offset, as: UInt32.self)
            let capPixel = captured.load(fromByteOffset: offset, as: UInt32.self)
            if pixelExceedsTolerance(UInt64(refPixel), UInt64(capPixel)) {
                return .differentPixels(diffPercentage: diffPercentage)
            }
        }
        return .equal
    }

    private mutating func exceedsTolerance(_ reference: UnsafePointer<UInt64>,
                                           _ captured: UnsafePointer<UInt64>,
                                           pairCount: Int) -> Bool {
        var index = 0
        while index < pairCount {
            let count = min(Self.chunkPairs, pairCount - index)
            let end = index + count
            if memcmp(reference + index, captured + index, count * MemoryLayout<UInt64>.stride) == 0 {
                index = end
                continue
            }

            while index < end {
                let refPair = reference[index]
                let capPair = captured[index]
                index &+= 1
                if refPair == capPair {
                    continue
                }

                // iOS and tvOS are little-endian. Check the low pixel first and stop at the first excess.
                if pixelExceedsTolerance(refPair & 0xFFFF_FFFF, capPair & 0xFFFF_FFFF) ||
                    pixelExceedsTolerance(refPair &>> 32, capPair &>> 32) {
                    return true
                }
            }
        }
        return false
    }

    private mutating func pixelExceedsTolerance(_ reference: UInt64, _ captured: UInt64) -> Bool {
        if reference == captured {
            return false
        }
        if maxDifference > 0, pixelsMatch(reference, captured) {
            return false
        }
        diffPixelCount &+= 1
        return diffPercentage > overallTolerance
    }

    private func pixelsMatch(_ reference: UInt64, _ captured: UInt64) -> Bool {
        // Shift [-limit, limit] to [0, 2 * limit]. Smaller deltas wrap above the upper bound.
        let limit = maxDifference
        let upperBound = limit &* 2
        let delta0 = ((reference & 0xFF) &- (captured & 0xFF)) &+ limit
        let delta1 = (((reference &>> 8) & 0xFF) &- ((captured &>> 8) & 0xFF)) &+ limit
        let delta2 = (((reference &>> 16) & 0xFF) &- ((captured &>> 16) & 0xFF)) &+ limit
        let delta3 = ((reference &>> 24) &- (captured &>> 24)) &+ limit
        return delta0 <= upperBound && delta1 <= upperBound && delta2 <= upperBound && delta3 <= upperBound
    }
}
