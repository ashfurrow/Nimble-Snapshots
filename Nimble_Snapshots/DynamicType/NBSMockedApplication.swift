import Foundation
import UIKit

// UIKit may invoke the replacement methods off-main. The lock protects every access to the stack.
private final class MockedContentSizeCategories: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(id: UUID, category: UIContentSizeCategory)] = []

    var current: UIContentSizeCategory? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last?.category
    }

    func set(_ category: UIContentSizeCategory, for id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasEmpty = entries.isEmpty
        entries.removeAll { $0.id == id }
        entries.append((id, category))
        return wasEmpty
    }

    func remove(_ id: UUID) -> (removed: Bool, isEmpty: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let countBefore = entries.count
        entries.removeAll { $0.id == id }
        return (entries.count != countBefore, entries.isEmpty)
    }
}

@MainActor
public class NBSMockedApplication {
    nonisolated fileprivate static let categories = MockedContentSizeCategories()

    private let id = UUID()
    private var isSwizzled = false

    public init() {}

    deinit {
        guard isSwizzled else {
            return
        }
        let id = id
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                NBSMockedApplication.releaseSwizzle(for: id)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    NBSMockedApplication.releaseSwizzle(for: id)
                }
            }
        }
    }

    public func mockPreferredContentSizeCategory(_ category: UIContentSizeCategory) {
        if Self.categories.set(category, for: id) {
            Self.toggleSwizzling()
        }
        isSwizzled = true

        NotificationCenter.default.post(name: UIContentSizeCategory.didChangeNotification,
                                        object: UIApplication.shared,
                                        userInfo: [UIContentSizeCategory.newValueUserInfoKey: category])
    }

    public func stopMockingPreferredContentSizeCategory() {
        guard isSwizzled else {
            return
        }
        isSwizzled = false
        NBSMockedApplication.releaseSwizzle(for: id)
    }

    private static func releaseSwizzle(for id: UUID) {
        let result = Self.categories.remove(id)
        if result.removed, result.isEmpty {
            Self.toggleSwizzling()
        }
    }

    // Install on the first active mock and restore UIKit's methods when the last one stops.
    private static func toggleSwizzling() {
        UIApplication.nbs_swizzle()
        UIFont.nbs_swizzle()
        UITraitCollection.nbs_swizzle()
    }
}

extension UIFont {
    static func nbs_swizzle() {
        if !UITraitCollection.instancesRespond(to: #selector(getter: UIApplication.preferredContentSizeCategory)) {
            return
        }

        let selector = #selector(UIFont.preferredFont(forTextStyle:))
        let replacedSelector = #selector(nbs_preferredFont(for:))

        let originalMethod = class_getClassMethod(self, selector)
        let extendedMethod = class_getClassMethod(self, replacedSelector)
        if let originalMethod, let extendedMethod {
            method_exchangeImplementations(originalMethod, extendedMethod)
        }
    }

    @objc
    private static func nbs_preferredFont(for style: UIFont.TextStyle) -> UIFont {
        let traits = NBSMockedApplication.categories.current.map {
            UITraitCollection(preferredContentSizeCategory: $0)
        }
        return UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
    }
}

extension UIApplication {
    @objc nonisolated private var nbs_preferredContentSizeCategory: UIContentSizeCategory {
        NBSMockedApplication.categories.current ?? .unspecified
    }

    static func nbs_swizzle() {
        let selector = #selector(getter: UIApplication.preferredContentSizeCategory)
        let replacedSelector = #selector(getter: nbs_preferredContentSizeCategory)

        let originalMethod = class_getInstanceMethod(self, selector)
        let extendedMethod = class_getInstanceMethod(self, replacedSelector)
        if let originalMethod, let extendedMethod {
            method_exchangeImplementations(originalMethod, extendedMethod)
        }
    }
}

extension UITraitCollection {
    @objc
    private func nbs_preferredContentSizeCategory() -> UIContentSizeCategory {
        NBSMockedApplication.categories.current ?? .unspecified
    }

    @objc
    func nbs__changedContentSizeCategory(fromTraitCollection arg: Any?) -> Bool {
        true
    }

    static func nbs_swizzlePreferredContentSizeCategory() {
        let selector = #selector(getter: UIApplication.preferredContentSizeCategory)

        if !instancesRespond(to: selector) {
            return
        }

        let replacedSelector = #selector(nbs_preferredContentSizeCategory)

        let originalMethod = class_getInstanceMethod(self, selector)
        let extendedMethod = class_getInstanceMethod(self, replacedSelector)

        if let originalMethod, let extendedMethod {
            method_exchangeImplementations(originalMethod, extendedMethod)
        }
    }

    static func nbs_swizzleChangedContentSizeCategoryFromTraitCollection() {
        let selector = sel_registerName("_changedContentSizeCategoryFromTraitCollection:")

        if !instancesRespond(to: selector) {
            return
        }

        let replacedSelector = #selector(nbs__changedContentSizeCategory(fromTraitCollection:))

        let originalMethod = class_getInstanceMethod(self, selector)
        let extendedMethod = class_getInstanceMethod(self, replacedSelector)

        if let originalMethod, let extendedMethod {
            method_exchangeImplementations(originalMethod, extendedMethod)
        }
    }

    static func nbs_swizzle() {
        nbs_swizzlePreferredContentSizeCategory()
        nbs_swizzleChangedContentSizeCategoryFromTraitCollection()
    }
}
