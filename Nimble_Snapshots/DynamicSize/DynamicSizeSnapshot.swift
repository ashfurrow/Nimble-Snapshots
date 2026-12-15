import Foundation
import Nimble
import QuartzCore
import UIKit

public enum ResizeMode: Sendable {
    case frame
    case constrains
    case block(resizeBlock: @MainActor @Sendable (UIView, CGSize) -> Void)
    case custom(viewResizer: ViewResizer)

    @MainActor
    func viewResizer() -> ViewResizer {
        switch self {
        case .frame:
            FrameViewResizer()

        case .constrains:
            ConstraintViewResizer()

        case let .block(resizeBlock: block):
            BlockViewResizer(block: block)

        case let .custom(viewResizer: resizer):
            resizer
        }
    }
}

@MainActor
public protocol ViewResizer: Sendable {
    func resize(view: UIView, for size: CGSize)
}

struct FrameViewResizer: ViewResizer {
    func resize(view: UIView, for size: CGSize) {
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
    }
}

struct BlockViewResizer: ViewResizer {
    let resizeBlock: @MainActor @Sendable (UIView, CGSize) -> Void

    init(block: @MainActor @Sendable @escaping (UIView, CGSize) -> Void) {
        resizeBlock = block
    }

    func resize(view: UIView, for size: CGSize) {
        resizeBlock(view, size)
    }
}

class ConstraintViewResizer: ViewResizer {
    typealias SizeConstrainsWrapper = (heightConstrain: NSLayoutConstraint, widthConstrain: NSLayoutConstraint)

    func resize(view: UIView, for size: CGSize) {
        let sizesConstrains = findConstrains(of: view)

        sizesConstrains.heightConstrain.constant = size.height
        sizesConstrains.widthConstrain.constant = size.width

        NSLayoutConstraint.activate([sizesConstrains.heightConstrain,
                                     sizesConstrains.widthConstrain])

        view.layoutIfNeeded()

        // iOS 9+ BUG: Before the first draw, iOS will not calculate the layout,
        // it add a _UITemporaryLayoutWidth equals to its bounds and create a conflict.
        // So to it do all the layout we create a Window and add it as subview
        if view.bounds.width != size.width || view.bounds.height != size.height {
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            let viewController = UIViewController()
            viewController.view = UIView()
            viewController.view.addSubview(view)
            window.rootViewController = viewController
            window.makeKeyAndVisible()
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }
    }

    func findConstrains(of view: UIView) -> SizeConstrainsWrapper {
        var height: NSLayoutConstraint! // swiftlint:disable:this implicitly_unwrapped_optional
        var width: NSLayoutConstraint! // swiftlint:disable:this implicitly_unwrapped_optional

        #if swift(>=4.2)
            let heightLayout = NSLayoutConstraint.Attribute.height
            let widthLayout = NSLayoutConstraint.Attribute.width
            let equalRelation = NSLayoutConstraint.Relation.equal
        #else
            let heightLayout = NSLayoutAttribute.height
            let widthLayout = NSLayoutAttribute.width
            let equalRelation = NSLayoutRelation.equal
        #endif

        for constrain in view.constraints {
            if constrain.firstAttribute == heightLayout,
               constrain.relation == equalRelation, constrain.secondItem == nil {
                height = constrain
            }

            if constrain.firstAttribute == widthLayout,
               constrain.relation == equalRelation, constrain.secondItem == nil {
                width = constrain
            }
        }

        if height == nil {
            height = NSLayoutConstraint(item: view, attribute: heightLayout, relatedBy: equalRelation, toItem: nil,
                                        attribute: heightLayout, multiplier: 1, constant: 0)
            view.addConstraint(height)
        }

        if width == nil {
            width = NSLayoutConstraint(item: view, attribute: widthLayout, relatedBy: equalRelation, toItem: nil,
                                       attribute: widthLayout, multiplier: 1, constant: 0)
            view.addConstraint(width)
        }

        return (height, width)
    }
}

public struct DynamicSizeSnapshot: Sendable {
    let name: String?
    let identifier: String?
    let record: Bool
    let sizes: [String: CGSize]
    let resizeMode: ResizeMode
}

public func snapshot(_ name: String? = nil,
                     identifier: String? = nil,
                     sizes: [String: CGSize],
                     resizeMode: ResizeMode = .frame) -> DynamicSizeSnapshot {
    DynamicSizeSnapshot(name: name, identifier: identifier, record: false, sizes: sizes, resizeMode: resizeMode)
}

public func haveValidDynamicSizeSnapshot<T: Snapshotable>(named name: String? = nil,
                                                          identifier: String? = nil,
                                                          sizes: [String: CGSize],
                                                          isDeviceAgnostic: Bool = false,
                                                          usesDrawRect: Bool = false,
                                                          pixelTolerance: CGFloat? = nil,
                                                          tolerance: CGFloat? = nil,
                                                          resizeMode: ResizeMode = .frame,
                                                          shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    mainActorMatcher { actualExpression in
        try performDynamicSizeSnapshotTest(name,
                                           identifier: identifier,
                                           sizes: sizes,
                                           isDeviceAgnostic: isDeviceAgnostic,
                                           usesDrawRect: usesDrawRect,
                                           actualExpression: actualExpression,
                                           tolerance: tolerance,
                                           pixelTolerance: pixelTolerance,
                                           isRecord: switchChecksWithRecords,
                                           resizeMode: resizeMode,
                                           shouldIgnoreScale: shouldIgnoreScale)
    }
}

@MainActor
func performDynamicSizeSnapshotTest(_ name: String?,
                                    identifier: String? = nil,
                                    sizes: [String: CGSize],
                                    isDeviceAgnostic: Bool = false,
                                    usesDrawRect: Bool = false,
                                    actualExpression: Nimble.Expression<some Snapshotable>,
                                    tolerance: CGFloat? = nil,
                                    pixelTolerance: CGFloat? = nil,
                                    isRecord: Bool,
                                    resizeMode: ResizeMode,
                                    shouldIgnoreScale: Bool = false) throws -> MatcherResult {
    guard let instance = try actualExpression.evaluate() else {
        return MatcherResult(status: .fail, message: .fail("expected a Snapshotable instance, got nil"))
    }
    let testFileLocation = actualExpression.location.filePath
    let referenceImageDirectory = getDefaultReferenceDirectory(testFileLocation)
    let snapshotName = sanitizedTestName(name)
    let tolerance = tolerance ?? getTolerance()
    let pixelTolerance = pixelTolerance ?? getPixelTolerance()

    let resizer = resizeMode.viewResizer()

    let result = sizes.map { sizeName, size -> Bool in
        guard let view = instance.snapshotObject else {
            return false
        }
        let finalSnapshotName = if let identifier {
            "\(snapshotName)_\(identifier)_\(sizeName)"
        } else {
            "\(snapshotName)_\(sizeName)"
        }

        resizer.resize(view: view, for: size)

        let filename = "\(actualExpression.location.filePath)"

        return FBSnapshotTest.compareSnapshot(view, isDeviceAgnostic: isDeviceAgnostic, usesDrawRect: usesDrawRect,
                                              snapshot: finalSnapshotName, record: isRecord,
                                              referenceDirectory: referenceImageDirectory, tolerance: tolerance,
                                              perPixelTolerance: pixelTolerance,
                                              filename: filename, identifier: nil,
                                              shouldIgnoreScale: shouldIgnoreScale)
    }

    if isRecord {
        var message = ""
        let name = name ?? snapshotName
        if result.filter({ !$0 }).isEmpty {
            message = "snapshot \(name) successfully recorded, replace recordSnapshot with a check"
        } else {
            message = "expected to record a snapshot in \(name)"
        }

        return MatcherResult(status: MatcherStatus(bool: false),
                             message: .fail(message))
    } else {
        var message = ""
        if !result.filter({ !$0 }).isEmpty {
            message = "expected a matching snapshot in \(snapshotName)"
            return MatcherResult(status: MatcherStatus(bool: false),
                                 message: .fail(message))
        }

        return MatcherResult(status: MatcherStatus(bool: true),
                             message: .fail(message))
    }
}

public func recordSnapshot(_ name: String? = nil,
                           identifier: String? = nil,
                           sizes: [String: CGSize],
                           resizeMode: ResizeMode = .frame) -> DynamicSizeSnapshot {
    DynamicSizeSnapshot(name: name, identifier: identifier, record: true, sizes: sizes, resizeMode: resizeMode)
}

public func recordDynamicSizeSnapshot<T: Snapshotable>(named name: String? = nil,
                                                       identifier: String? = nil,
                                                       sizes: [String: CGSize],
                                                       isDeviceAgnostic: Bool = false,
                                                       usesDrawRect: Bool = false,
                                                       resizeMode: ResizeMode = .frame,
                                                       shouldIgnoreScale: Bool = false) -> Nimble.Matcher<T> {
    mainActorMatcher { actualExpression in
        try performDynamicSizeSnapshotTest(name,
                                           identifier: identifier,
                                           sizes: sizes,
                                           isDeviceAgnostic: isDeviceAgnostic,
                                           usesDrawRect: usesDrawRect,
                                           actualExpression: actualExpression,
                                           isRecord: true,
                                           resizeMode: resizeMode,
                                           shouldIgnoreScale: shouldIgnoreScale)
    }
}

@MainActor
public func == <T: Snapshotable>(lhs: Nimble.SyncExpectation<T>, rhs: DynamicSizeSnapshot) {
    if rhs.record {
        lhs.to(recordDynamicSizeSnapshot(named: rhs.name,
                                         identifier: rhs.identifier,
                                         sizes: rhs.sizes,
                                         resizeMode: rhs.resizeMode))
    } else {
        lhs.to(haveValidDynamicSizeSnapshot(named: rhs.name,
                                            identifier: rhs.identifier,
                                            sizes: rhs.sizes,
                                            resizeMode: rhs.resizeMode))
    }
}

public func == <T: Snapshotable>(lhs: Nimble.AsyncExpectation<T>, rhs: DynamicSizeSnapshot) async {
    await evaluateOnMainActor(lhs) { $0 == rhs }
}
