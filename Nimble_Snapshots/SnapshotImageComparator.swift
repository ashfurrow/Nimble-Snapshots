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

        guard let refBytes = extractRGBABytes(from: refCG),
              let capBytes = extractRGBABytes(from: capCG) else {
            return .invalidImage
        }

        if refBytes.isEmpty {
            return .equal
        }

        return refBytes.withUnsafeBytes { reference in
            capBytes.withUnsafeBytes { captured in
                guard let refBase = reference.baseAddress, let capBase = captured.baseAddress else {
                    return .invalidImage
                }
                if memcmp(refBase, capBase, reference.count) == 0 {
                    return .equal
                }
                if overallTolerance == 0, perPixelTolerance == 0 {
                    return .differentPixels(diffPercentage: 1.0)
                }
                return comparePixelBuffers(
                    reference: refBase,
                    captured: capBase,
                    byteCount: reference.count,
                    perPixelTolerance: perPixelTolerance,
                    overallTolerance: overallTolerance
                )
            }
        }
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

    private static func extractRGBABytes(from cgImage: CGImage) -> [UInt8]? {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        let totalBytes = height * bytesPerRow
        guard totalBytes > 0 else {
            return []
        }

        var bytes = [UInt8](repeating: 0, count: totalBytes)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let drew = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let context = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        return drew ? bytes : nil
    }

    private static func comparePixelBuffers(reference: UnsafeRawPointer,
                                            captured: UnsafeRawPointer,
                                            byteCount: Int,
                                            perPixelTolerance: CGFloat,
                                            overallTolerance: CGFloat) -> SnapshotComparisonResult {
        if perPixelTolerance >= 1 {
            return .equal
        }

        // For integer deltas, delta / 256 <= tolerance is equivalent to delta <= floor(tolerance * 256).
        let maxDifference = perPixelTolerance > 0 ? Int(perPixelTolerance * 256) : 0
        let pixelCount = CGFloat(byteCount / 4)
        var diffPixelCount = 0
        var offset = 0
        while offset < byteCount {
            let refPixel = reference.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            let capPixel = captured.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            offset += 4
            if refPixel == capPixel || pixelsMatch(refPixel, capPixel, maxDifference: maxDifference) {
                continue
            }

            diffPixelCount += 1
            let percent = CGFloat(diffPixelCount) / pixelCount
            if percent > overallTolerance {
                return .differentPixels(diffPercentage: percent)
            }
        }

        return .equal
    }

    private static func pixelsMatch(_ reference: UInt32, _ captured: UInt32, maxDifference: Int) -> Bool {
        guard maxDifference > 0 else {
            return false
        }

        return abs(Int(reference & 0xFF) - Int(captured & 0xFF)) <= maxDifference &&
            abs(Int((reference >> 8) & 0xFF) - Int((captured >> 8) & 0xFF)) <= maxDifference &&
            abs(Int((reference >> 16) & 0xFF) - Int((captured >> 16) & 0xFF)) <= maxDifference &&
            abs(Int(reference >> 24) - Int(captured >> 24)) <= maxDifference
    }
}
