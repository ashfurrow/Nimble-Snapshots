// This Swift snapshot controller is based on the MIT-licensed
// iOSSnapshotTestCase (originally FBSnapshotTestCase) by Facebook and Uber.
// https://github.com/uber/ios-snapshot-test-case

import Foundation
import QuartzCore
import UIKit
import XCTest

struct SnapshotFileNameOptions: OptionSet, Sendable {
    let rawValue: UInt

    static let device = SnapshotFileNameOptions(rawValue: 1 << 0)
    static let os = SnapshotFileNameOptions(rawValue: 1 << 1)
    static let screenSize = SnapshotFileNameOptions(rawValue: 1 << 2)
    static let screenScale = SnapshotFileNameOptions(rawValue: 1 << 3)
}

@MainActor
struct SnapshotController {
    let folderName: String
    let fileNameOptions: SnapshotFileNameOptions
    let recordMode: Bool
    let referenceImagesDirectory: String
    let imageDiffDirectory: String
    let usesDrawRect: Bool

    func compareSnapshot(of view: UIView,
                         named snapshot: String,
                         identifier: String?,
                         perPixelTolerance: CGFloat,
                         overallTolerance: CGFloat) -> Bool {
        if recordMode {
            return recordSnapshot(of: view, named: snapshot, identifier: identifier)
        }
        return verifySnapshot(
            of: view,
            named: snapshot,
            identifier: identifier,
            perPixelTolerance: perPixelTolerance,
            overallTolerance: overallTolerance
        )
    }

    static func normalizedFileName(baseName: String,
                                   identifier: String?,
                                   options: SnapshotFileNameOptions,
                                   deviceModel: String = UIDevice.current.model,
                                   osVersion: String = UIDevice.current.systemVersion,
                                   screenSize: CGSize = UIScreen.main.bounds.size,
                                   screenScale: CGFloat = UIScreen.main.scale) -> String {
        var fileName = baseName
        if let identifier, !identifier.isEmpty {
            fileName += "_\(identifier)"
        }

        if !options.isEmpty {
            if options.contains(.device) {
                fileName += "_\(deviceModel)"
            }
            if options.contains(.os) {
                fileName += "_\(osVersion)"
            }
            if options.contains(.screenSize) {
                fileName += "_\(Int(screenSize.width.rounded()))x\(Int(screenSize.height.rounded()))"
            }

            let invalidCharacters = CharacterSet.whitespaces.union(.punctuationCharacters)
            fileName = fileName.components(separatedBy: invalidCharacters).joined(separator: "_")

            if options.contains(.screenScale) {
                fileName += "@\(Int(screenScale.rounded()))x"
            }
        }

        return fileName + ".png"
    }

    private func recordSnapshot(of view: UIView, named snapshot: String, identifier: String?) -> Bool {
        guard let captured = captureImage(for: view), let pngData = captured.pngData() else {
            return false
        }

        attach(image: captured, named: "Recorded Image")

        let filePath = referenceFilePath(named: snapshot, identifier: identifier)
        guard writePNGData(pngData, to: filePath) else {
            return false
        }

        NSLog("Reference image save at: %@", filePath)
        attach(image: captured, named: "Reference_\(snapshot)")
        return true
    }

    private func verifySnapshot(of view: UIView,
                                named snapshot: String,
                                identifier: String?,
                                perPixelTolerance: CGFloat,
                                overallTolerance: CGFloat) -> Bool {
        let filePath = referenceFilePath(named: snapshot, identifier: identifier)
        guard let referenceImage = UIImage(contentsOfFile: filePath) else {
            return false
        }

        guard let capturedImage = captureImage(for: view) else {
            return false
        }

        let result = SnapshotImageComparator.compare(
            reference: referenceImage,
            captured: capturedImage,
            perPixelTolerance: perPixelTolerance,
            overallTolerance: overallTolerance
        )

        if result == .equal {
            attach(image: referenceImage, named: "Reference_\(snapshot)")
            return true
        }

        let diffImage = SnapshotImageComparator.diffImage(reference: referenceImage, captured: capturedImage)
        saveFailureArtifacts(
            referenceImage: referenceImage,
            capturedImage: capturedImage,
            diffImage: diffImage,
            named: snapshot,
            identifier: identifier
        )
        attach(image: referenceImage, named: "Reference_\(snapshot)")
        attach(image: capturedImage, named: "Captured_\(snapshot)")
        attach(image: diffImage, named: "Diffed_\(snapshot)")
        return false
    }

    private func captureImage(for view: UIView) -> UIImage? {
        if usesDrawRect {
            DeterministicDrawingHelper.normalizeForSnapshot(view)
            return DeterministicDrawingHelper.renderUsingDrawHierarchy(view)
        }

        view.layoutIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            return nil
        }

        let format = UIGraphicsImageRendererFormat.default()
        format.preferredRange = .standard
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        return renderer.image { context in
            let cgContext = context.cgContext
            cgContext.saveGState()
            view.layer.layoutIfNeeded()
            view.layer.render(in: cgContext)
            cgContext.restoreGState()
        }
    }

    private func referenceFilePath(named snapshot: String, identifier: String?) -> String {
        let fileName = Self.normalizedFileName(baseName: snapshot, identifier: identifier, options: fileNameOptions)
        return (referenceImagesDirectory as NSString)
            .appendingPathComponent(folderName)
            .appending("/\(fileName)")
    }

    private func failedFilePath(prefix: String, named snapshot: String, identifier: String?) -> String {
        let fileName = Self.normalizedFileName(
            baseName: "\(prefix)\(snapshot)",
            identifier: identifier,
            options: fileNameOptions
        )
        return (imageDiffDirectory as NSString)
            .appendingPathComponent(folderName)
            .appending("/\(fileName)")
    }

    private func saveFailureArtifacts(referenceImage: UIImage,
                                      capturedImage: UIImage,
                                      diffImage: UIImage,
                                      named snapshot: String,
                                      identifier: String?) {
        let referencePath = failedFilePath(prefix: "reference_", named: snapshot, identifier: identifier)
        let failedPath = failedFilePath(prefix: "failed_", named: snapshot, identifier: identifier)
        let diffPath = failedFilePath(prefix: "diff_", named: snapshot, identifier: identifier)

        if let data = referenceImage.pngData() {
            _ = writePNGData(data, to: referencePath)
        }
        if let data = capturedImage.pngData() {
            _ = writePNGData(data, to: failedPath)
        }
        if let data = diffImage.pngData() {
            _ = writePNGData(data, to: diffPath)
        }

        NSLog(
            "If you have Kaleidoscope installed you can run this command to see an image diff:\nksdiff \"%@\" \"%@\"",
            referencePath,
            failedPath
        )
    }

    private func writePNGData(_ data: Data, to filePath: String) -> Bool {
        let url = URL(fileURLWithPath: filePath)
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSLog("Error saving snapshot image at %@: %@", filePath, error.localizedDescription)
            return false
        }
    }

    private func attach(image: UIImage, named name: String) {
        XCTContext.runActivity(named: name) { activity in
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            activity.add(attachment)
        }
    }
}
