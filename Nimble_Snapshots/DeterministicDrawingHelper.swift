import Foundation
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

        // Allow one run loop cycle for any pending operations
        RunLoop.main.run(until: Date())
    }

    static func snapshotLayerUsingDrawHierarchy(for view: UIView) -> CALayer? {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            return nil
        }

        let sceneWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        let keyWindow = sceneWindows.first(where: \.isKeyWindow) ?? sceneWindows.first
        let hostWindow = (view as? UIWindow) ?? view.window ?? keyWindow
        let shouldTemporarilyAttach = view.window == nil && view.superview == nil && view !== hostWindow

        if shouldTemporarilyAttach, let hostWindow {
            hostWindow.addSubview(view)
        }
        defer {
            if shouldTemporarilyAttach {
                view.removeFromSuperview()
            }
        }

        view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat.default()
        format.preferredRange = .standard
        format.opaque = false

        let drawRect = CGRect(origin: .zero, size: bounds.size)
        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        let image = renderer.image { _ in
            view.drawHierarchy(in: drawRect, afterScreenUpdates: true)
        }

        guard let cgImage = image.cgImage else {
            return nil
        }

        let layer = CALayer()
        layer.bounds = drawRect
        layer.contentsScale = image.scale
        layer.contents = cgImage
        return layer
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
