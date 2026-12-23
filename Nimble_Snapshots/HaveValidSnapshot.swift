import Foundation
import iOSSnapshotTestCase
// Nimble 14 expressions and results are handed off synchronously by mainActorMatcher.
@preconcurrency import Nimble
import QuartzCore
import UIKit

@MainActor
@objc
public protocol Snapshotable: Sendable {
    var snapshotObject: UIView? { get }
}

extension UIViewController: Snapshotable {
    public var snapshotObject: UIView? {
        beginAppearanceTransition(true, animated: false)
        endAppearanceTransition()
        return view
    }
}

extension UIView: Snapshotable {
    public var snapshotObject: UIView? {
        self
    }
}

@MainActor
@objc
public class FBSnapshotTest: NSObject {
    var referenceImagesDirectory: String?
    var tolerance: CGFloat = 0
    var pixelTolerance: CGFloat = 0

    static let sharedInstance = FBSnapshotTest()

    public class func setReferenceImagesDirectory(_ directory: String?) {
        sharedInstance.referenceImagesDirectory = directory
    }

    // swiftlint:disable:next function_parameter_count
    class func compareSnapshot(_ snapshotObject: UIView,
                               isDeviceAgnostic: Bool = false,
                               usesDrawRect: Bool = false,
                               snapshot: String,
                               record: Bool,
                               referenceDirectory: String,
                               tolerance: CGFloat,
                               perPixelTolerance: CGFloat,
                               filename: String,
                               identifier: String? = nil,
                               shouldIgnoreScale: Bool = false) -> Bool {
        let testName = parseFilename(filename: filename)
        let snapshotController = FBSnapshotTestController(test: self)
        snapshotController.folderName = testName
        if isDeviceAgnostic {
            snapshotController.fileNameOptions = [.device, .OS, .screenSize, .screenScale]
        } else if shouldIgnoreScale {
            snapshotController.fileNameOptions = .none
        } else {
            snapshotController.fileNameOptions = .screenScale
        }
        snapshotController.recordMode = record
        snapshotController.referenceImagesDirectory = referenceDirectory
        snapshotController.imageDiffDirectory = defaultImageDiffDirectory
        // Render usesDrawRect snapshots with drawHierarchy into a standard-range image
        // because iOSSnapshotTestCase's UIImage+Compare cannot build a CGBitmapContext
        // for the extended-range P3 image produced by FBSnapshotTestController's renderer.
        snapshotController.usesDrawViewHierarchyInRect = false
        let viewOrLayer: Any
        if usesDrawRect {
            DeterministicDrawingHelper.normalizeForSnapshot(snapshotObject)
            viewOrLayer = DeterministicDrawingHelper.snapshotLayerUsingDrawHierarchy(for: snapshotObject)
                ?? snapshotObject
        } else {
            viewOrLayer = snapshotObject
        }

        do {
            try snapshotController.compareSnapshot(ofViewOrLayer: viewOrLayer,
                                                   selector: Selector(snapshot),
                                                   identifier: identifier,
                                                   perPixelTolerance: perPixelTolerance,
                                                   overallTolerance: tolerance)

            let image = try snapshotController.referenceImage(for: Selector(snapshot), identifier: identifier)
            attach(image: image, named: "Reference_\(snapshot)")
        } catch {
            let info = (error as NSError).userInfo
            if let ref = info[FBReferenceImageKey] as? UIImage {
                attach(image: ref, named: "Reference_\(snapshot)")
            }
            if let captured = info[FBCapturedImageKey] as? UIImage {
                attach(image: captured, named: "Captured_\(snapshot)")
            }
            if let diff = info[FBDiffedImageKey] as? UIImage {
                attach(image: diff, named: "Diffed_\(snapshot)")
            }
            return false
        }
        return true
    }

    private static func attach(image: UIImage, named name: String) {
        XCTContext.runActivity(named: name) { activity in
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            activity.add(attachment)
        }
    }
}

/// Note that these must be lower case.
@MainActor private var testFolderSuffixes = ["tests", "specs"]

@MainActor
public func setNimbleTestFolder(_ testFolder: String) {
    testFolderSuffixes = [testFolder.lowercased()]
}

@MainActor
public func setNimbleTolerance(_ tolerance: CGFloat) {
    FBSnapshotTest.sharedInstance.tolerance = tolerance
}

@MainActor
public func setNimblePixelTolerance(_ pixelTolerance: CGFloat) {
    FBSnapshotTest.sharedInstance.pixelTolerance = pixelTolerance
}

@MainActor
public func recordAllSnapshots() {
    switchChecksWithRecords = true
}

@MainActor
func getDefaultReferenceDirectory(_ sourceFileName: FileString) -> String {
    if let globalReference = FBSnapshotTest.sharedInstance.referenceImagesDirectory {
        return globalReference
    }

    if let environmentReference = ProcessInfo.processInfo.environment["FB_REFERENCE_IMAGE_DIR"] {
        return environmentReference
    }

    // Search the test file's path to find the first folder with a test suffix,
    // then append "/ReferenceImages" and use that.

    // Grab the file's path
    let fileName = NSString(string: "\(sourceFileName)")
    let pathComponents = fileName.pathComponents as NSArray

    // Find the directory in the path that ends with a test suffix.
    let testPath = pathComponents.first { component -> Bool in
        return !testFolderSuffixes.filter {
            (component as AnyObject).lowercased.hasSuffix($0)
        }.isEmpty
    }

    guard let testDirectory = testPath else {
        fatalError("Could not infer reference image folder – You should provide a reference dir using " +
            "FBSnapshotTest.setReferenceImagesDirectory(FB_REFERENCE_IMAGE_DIR) " +
            "or by setting the FB_REFERENCE_IMAGE_DIR environment variable")
    }

    // Recombine the path components and append our own image directory.
    let currentIndex = pathComponents.index(of: testDirectory) + 1
    let folderPathComponents = pathComponents.subarray(with: NSRange(location: 0, length: currentIndex)) as NSArray
    let folderPath = folderPathComponents.componentsJoined(by: "/")

    return folderPath + "/ReferenceImages"
}

private var defaultImageDiffDirectory: String {
    if let environmentReference = ProcessInfo.processInfo.environment["IMAGE_DIFF_DIR"] {
        return environmentReference
    }
    return NSTemporaryDirectory()
}

private func parseFilename(filename: String) -> String {
    let nsName = filename as NSString

    let type = ".\(nsName.pathExtension)"
    return nsName.lastPathComponent.replacingOccurrences(of: type, with: "")
}

func sanitizedTestName(_ name: String?) -> String {
    guard let testName = name ?? CurrentTestCaseTracker.shared.currentTestName else {
        fatalError("Test matchers must be called from inside a test block")
    }

    var filename = testName
    filename = filename.replacingOccurrences(of: "root example group, ", with: "")
    let characterSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
    let components = filename.components(separatedBy: characterSet.inverted)
    // Remove empty components to avoid leading/trailing or duplicate underscores
    let filtered = components.filter { !$0.isEmpty }
    return filtered.joined(separator: "_")
}

@MainActor
func getPixelTolerance() -> CGFloat {
    FBSnapshotTest.sharedInstance.pixelTolerance
}

@MainActor
func getTolerance() -> CGFloat {
    FBSnapshotTest.sharedInstance.tolerance
}

@MainActor
private func performSnapshotTest(_ name: String?,
                                 identifier: String? = nil,
                                 isDeviceAgnostic: Bool = false,
                                 usesDrawRect: Bool = false,
                                 actualExpression: Nimble.Expression<some Snapshotable>,
                                 pixelTolerance: CGFloat? = nil,
                                 tolerance: CGFloat?,
                                 shouldIgnoreScale: Bool) throws -> MatcherResult {
    guard let instance = try actualExpression.evaluate(), let view = instance.snapshotObject else {
        return MatcherResult(status: .fail, message: .fail("expected a Snapshotable instance with a view"))
    }
    let testFileLocation = actualExpression.location.filePath
    let referenceImageDirectory = getDefaultReferenceDirectory(testFileLocation)
    let snapshotName = sanitizedTestName(name)
    let tolerance = tolerance ?? getTolerance()
    let pixelTolerance = pixelTolerance ?? getPixelTolerance()
    let filename = "\(actualExpression.location.filePath)"

    let result = FBSnapshotTest.compareSnapshot(view, isDeviceAgnostic: isDeviceAgnostic,
                                                usesDrawRect: usesDrawRect,
                                                snapshot: snapshotName, record: false,
                                                referenceDirectory: referenceImageDirectory, tolerance: tolerance,
                                                perPixelTolerance: pixelTolerance,
                                                filename: filename, identifier: identifier,
                                                shouldIgnoreScale: shouldIgnoreScale)

    return MatcherResult(status: MatcherStatus(bool: result),
                         message: .fail("expected a matching snapshot in \(snapshotName)"))
}

@MainActor
private func recordSnapshot(_ name: String?,
                            identifier: String? = nil,
                            isDeviceAgnostic: Bool = false,
                            usesDrawRect: Bool = false,
                            actualExpression: Nimble.Expression<some Snapshotable>,
                            shouldIgnoreScale: Bool) throws -> MatcherResult {
    guard let instance = try actualExpression.evaluate(), let view = instance.snapshotObject else {
        return MatcherResult(status: .fail, message: .fail("expected a Snapshotable instance with a view"))
    }
    let testFileLocation = actualExpression.location.filePath
    let referenceImageDirectory = getDefaultReferenceDirectory(testFileLocation)
    let snapshotName = sanitizedTestName(name)
    let tolerance = getTolerance()
    let pixelTolerance = getPixelTolerance()
    let filename = "\(actualExpression.location.filePath)"
    var message = ""

    if FBSnapshotTest.compareSnapshot(view,
                                      isDeviceAgnostic: isDeviceAgnostic,
                                      usesDrawRect: usesDrawRect,
                                      snapshot: snapshotName,
                                      record: true,
                                      referenceDirectory: referenceImageDirectory,
                                      tolerance: tolerance,
                                      perPixelTolerance: pixelTolerance,
                                      filename: filename,
                                      identifier: identifier,
                                      shouldIgnoreScale: shouldIgnoreScale) {
        let name = name ?? snapshotName
        message = "snapshot \(name) successfully recorded, replace recordSnapshot with a check"
    } else if let name {
        message = "expected to record a snapshot in \(name)"
    } else {
        message = "expected to record a snapshot"
    }

    return MatcherResult(status: MatcherStatus(bool: false),
                         message: .fail(message))
}

@MainActor var switchChecksWithRecords = false

// Each Nimble invocation owns its expression until the synchronous evaluation returns.
func mainActorMatcher<T>(
    _ body: @escaping @MainActor @Sendable (Nimble.Expression<T>) throws -> MatcherResult
) -> Nimble.Matcher<T> {
    Matcher { expression in
        if Thread.isMainThread {
            return try MainActor.assumeIsolated { try body(expression) }
        }
        return try DispatchQueue.main.sync {
            try MainActor.assumeIsolated { try body(expression) }
        }
    }
}

public func haveValidSnapshot<T: Snapshotable>(named name: String? = nil,
                                               identifier: String? = nil,
                                               usesDrawRect: Bool = false,
                                               pixelTolerance: CGFloat? = nil,
                                               tolerance: CGFloat? = nil,
                                               shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    checkingSnapshot(name, identifier: identifier, isDeviceAgnostic: false, usesDrawRect: usesDrawRect,
                     pixelTolerance: pixelTolerance, tolerance: tolerance, shouldIgnoreScale: shouldIgnoreScale)
}

public func haveValidDeviceAgnosticSnapshot<T: Snapshotable>(named name: String? = nil,
                                                             identifier: String? = nil,
                                                             usesDrawRect: Bool = false,
                                                             pixelTolerance: CGFloat? = nil,
                                                             tolerance: CGFloat? = nil,
                                                             shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    checkingSnapshot(name, identifier: identifier, isDeviceAgnostic: true, usesDrawRect: usesDrawRect,
                     pixelTolerance: pixelTolerance, tolerance: tolerance, shouldIgnoreScale: shouldIgnoreScale)
}

// swiftlint:disable:next function_parameter_count
private func checkingSnapshot<T: Snapshotable>(_ name: String?,
                                               identifier: String?,
                                               isDeviceAgnostic: Bool,
                                               usesDrawRect: Bool,
                                               pixelTolerance: CGFloat?,
                                               tolerance: CGFloat?,
                                               shouldIgnoreScale: Bool) -> Nimble.Matcher<T> {
    mainActorMatcher { expression in
        if switchChecksWithRecords {
            return try recordSnapshot(name, identifier: identifier, isDeviceAgnostic: isDeviceAgnostic,
                                      usesDrawRect: usesDrawRect, actualExpression: expression,
                                      shouldIgnoreScale: shouldIgnoreScale)
        }

        return try performSnapshotTest(name, identifier: identifier, isDeviceAgnostic: isDeviceAgnostic,
                                       usesDrawRect: usesDrawRect, actualExpression: expression,
                                       pixelTolerance: pixelTolerance, tolerance: tolerance,
                                       shouldIgnoreScale: shouldIgnoreScale)
    }
}

public func recordSnapshot<T: Snapshotable>(named name: String? = nil,
                                            identifier: String? = nil,
                                            usesDrawRect: Bool = false,
                                            shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    mainActorMatcher { expression in
        try recordSnapshot(name, identifier: identifier, usesDrawRect: usesDrawRect,
                           actualExpression: expression, shouldIgnoreScale: shouldIgnoreScale)
    }
}

public func recordDeviceAgnosticSnapshot<T: Snapshotable>(named name: String? = nil,
                                                          identifier: String? = nil,
                                                          usesDrawRect: Bool = false,
                                                          shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    mainActorMatcher { expression in
        try recordSnapshot(name, identifier: identifier, isDeviceAgnostic: true, usesDrawRect: usesDrawRect,
                           actualExpression: expression, shouldIgnoreScale: shouldIgnoreScale)
    }
}
