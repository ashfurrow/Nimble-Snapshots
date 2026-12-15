import ObjectiveC
import QuartzCore
import UIKit

@MainActor
enum DeterministicDrawingHelper {
    static func normalizeForSnapshot(_ snapshotView: UIView) {
        normalizeViewHierarchyLayout(snapshotView)
        normalizeDrawRectViews(snapshotView)
        snapshotView.setNeedsDisplay()
        CATransaction.flush()
    }

    private static func normalizeViewHierarchyLayout(_ view: UIView) {
        view.setNeedsLayout()
        view.layoutIfNeeded()

        for subview in view.subviews {
            normalizeViewHierarchyLayout(subview)
        }
    }

    private static func normalizeDrawRectViews(_ view: UIView) {
        // Check if this view overrides drawRect by checking if it has custom drawing
        let viewClass = type(of: view)
        let drawRectMethod = class_getInstanceMethod(viewClass, #selector(UIView.draw(_:)))
        let baseDrawRectMethod = class_getInstanceMethod(UIView.self, #selector(UIView.draw(_:)))

        if drawRectMethod != baseDrawRectMethod {
            // This view has custom drawRect implementation
            view.setNeedsDisplay()
            view.layer.setNeedsDisplay()
        }

        for subview in view.subviews {
            normalizeDrawRectViews(subview)
        }
    }
}
