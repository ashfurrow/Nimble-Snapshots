import Nimble
import UIKit
#if canImport(SwiftUI)
    import SwiftUI
#endif

public func allContentSizeCategories() -> [UIContentSizeCategory] {
    [
        .extraSmall, .small, .medium,
        .large, .extraLarge, .extraExtraLarge,
        .extraExtraExtraLarge, .accessibilityMedium,
        .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
    ]
}

func shortCategoryName(_ category: UIContentSizeCategory) -> String {
    category.rawValue.replacingOccurrences(of: "UICTContentSizeCategory", with: "")
}

public func haveValidDynamicTypeSnapshot<T: Snapshotable>(named name: String? = nil,
                                                          identifier: String? = nil,
                                                          usesDrawRect: Bool = false,
                                                          pixelTolerance: CGFloat? = nil,
                                                          tolerance: CGFloat? = nil,
                                                          sizes: [UIContentSizeCategory] = allContentSizeCategories(),
                                                          isDeviceAgnostic: Bool = false) -> Nimble.Matcher<T> {
    dynamicTypeMatcher(named: name, sizes: sizes) { categoryName in
        if isDeviceAgnostic {
            return haveValidDeviceAgnosticSnapshot(named: categoryName, identifier: identifier,
                                                   usesDrawRect: usesDrawRect, pixelTolerance: pixelTolerance,
                                                   tolerance: tolerance)
        }
        return haveValidSnapshot(named: categoryName, identifier: identifier, usesDrawRect: usesDrawRect,
                                 pixelTolerance: pixelTolerance, tolerance: tolerance)
    }
}

#if canImport(SwiftUI)
    public func haveValidDynamicTypeSnapshot<T: SwiftUI.View>(
        named name: String? = nil,
        size: SnapshotSize = .intrinsic,
        identifier: String? = nil,
        usesDrawRect: Bool = false,
        pixelTolerance: CGFloat? = nil,
        tolerance: CGFloat? = nil,
        sizes: [UIContentSizeCategory] = allContentSizeCategories(),
        isDeviceAgnostic: Bool = false
    ) -> Nimble.Matcher<T> {
        mainActorMatcher { expression in
            try haveValidDynamicTypeSnapshot(
                named: name,
                identifier: identifier,
                usesDrawRect: usesDrawRect,
                pixelTolerance: pixelTolerance,
                tolerance: tolerance,
                sizes: sizes,
                isDeviceAgnostic: isDeviceAgnostic
            ).satisfies(snapshotableExpression(from: expression, size: size))
        }
    }
#endif

public func recordDynamicTypeSnapshot<T: Snapshotable>(named name: String? = nil,
                                                       identifier: String? = nil,
                                                       usesDrawRect: Bool = false,
                                                       sizes: [UIContentSizeCategory] = allContentSizeCategories(),
                                                       isDeviceAgnostic: Bool = false) -> Nimble.Matcher<T> {
    dynamicTypeMatcher(named: name, sizes: sizes) { categoryName in
        if isDeviceAgnostic {
            return recordDeviceAgnosticSnapshot(named: categoryName, identifier: identifier,
                                                usesDrawRect: usesDrawRect)
        }
        return recordSnapshot(named: categoryName, identifier: identifier, usesDrawRect: usesDrawRect)
    }
}

#if canImport(SwiftUI)
    public func recordDynamicTypeSnapshot<T: SwiftUI.View>(named name: String? = nil,
                                                           size: SnapshotSize = .intrinsic,
                                                           identifier: String? = nil,
                                                           usesDrawRect: Bool = false,
                                                           sizes: [UIContentSizeCategory] = allContentSizeCategories(),
                                                           isDeviceAgnostic: Bool = false) -> Nimble.Matcher<T> {
        mainActorMatcher { expression in
            try recordDynamicTypeSnapshot(
                named: name,
                identifier: identifier,
                usesDrawRect: usesDrawRect,
                sizes: sizes,
                isDeviceAgnostic: isDeviceAgnostic
            ).satisfies(snapshotableExpression(from: expression, size: size))
        }
    }
#endif

private func dynamicTypeMatcher<T: Snapshotable>(
    named name: String?,
    sizes: [UIContentSizeCategory],
    makeMatcher: @escaping @MainActor @Sendable (String) -> Nimble.Matcher<T>
) -> Nimble.Matcher<T> {
    mainActorMatcher { expression in
        guard !sizes.isEmpty else {
            return MatcherResult(status: .fail, message: .fail("expected at least one Dynamic Type size"))
        }
        let snapshotName = sanitizedTestName(name)
        let mock = NBSMockedApplication()
        defer { mock.stopMockingPreferredContentSizeCategory() }

        var failure: MatcherResult?
        var lastMatchMessage = ExpectationMessage.fail("")
        for category in sizes {
            let suffix = shortCategoryName(category)
            let nameWithCategory = suffix.isEmpty ? snapshotName : "\(snapshotName)_\(suffix)"
            mock.mockPreferredContentSizeCategory(category)
            guard let instance = try expression.evaluate() else {
                return MatcherResult(status: .fail, message: .fail("expected a Snapshotable instance, got nil"))
            }
            updateTraitCollection(on: instance)

            let evaluatedExpression = Expression(
                memoizedExpression: { _ in instance },
                location: expression.location,
                withoutCaching: false,
                isClosure: expression.isClosure
            )
            let result = try makeMatcher(nameWithCategory).satisfies(evaluatedExpression)
            lastMatchMessage = result.message
            if result.status != .matches, failure == nil {
                failure = result
            }
        }
        return failure ?? MatcherResult(status: .matches, message: lastMatchMessage)
    }
}

@MainActor
private func updateTraitCollection(on element: Snapshotable) {
    guard let environment = element as? UITraitEnvironment else {
        return
    }

    if let vc = environment as? UIViewController {
        if vc.isViewLoaded {
            vc.beginAppearanceTransition(true, animated: false)
            vc.endAppearanceTransition()
        }
    }

    environment.traitCollectionDidChange(nil)

    if let view = environment as? UIView {
        for subview in view.subviews {
            updateTraitCollection(on: subview)
        }
    } else if let vc = environment as? UIViewController {
        #if swift(>=4.2)
            for child in vc.children {
                updateTraitCollection(on: child)
            }
        #else
            for child in vc.childViewControllers {
                updateTraitCollection(on: child)
            }
        #endif

        if vc.isViewLoaded {
            updateTraitCollection(on: vc.view)
        }
    }

    if let view = (environment as? UIView) ?? ((environment as? UIViewController)?.view) {
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }
    CATransaction.flush()
}
