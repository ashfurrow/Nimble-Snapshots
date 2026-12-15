import XCTest

/// Tracks the current XCTest case name. The lock protects state shared by XCTest observation callbacks.
@objc
public final class CurrentTestCaseTracker: NSObject, XCTestObservation, @unchecked Sendable {
    @objc(sharedInstance)
    public static let shared = CurrentTestCaseTracker()

    private let lock = NSLock()
    private var currentTest: (id: ObjectIdentifier, name: String?)?

    var currentTestName: String? {
        lock.lock()
        defer { lock.unlock() }
        return currentTest?.name
    }

    @objc
    public func testCaseWillStart(_ testCase: XCTestCase) {
        let name = testCase.sanitizedName
        let id = ObjectIdentifier(testCase)
        lock.lock()
        defer { lock.unlock() }
        currentTest = (id, name)
    }

    @objc
    public func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.lock()
        defer { lock.unlock() }
        if currentTest?.id == ObjectIdentifier(testCase) {
            currentTest = nil
        }
    }
}

extension XCTestCase {
    var sanitizedName: String? {
        let fullName = name
        let characterSet = CharacterSet(charactersIn: "[]+-")
        #if swift(>=4)
            let name = fullName.components(separatedBy: characterSet).joined()
        #else
            let name = (fullName ?? "").components(separatedBy: characterSet).joined()
        #endif

        #if SWIFT_PACKAGE
            let className: AnyClass? = NSClassFromString("Quick.QuickSpec")
        #else
            let className: AnyClass? = NSClassFromString("QuickSpec")
        #endif
        if let quickClass = className, isKind(of: quickClass) {
            let className = String(describing: type(of: self))
            if let range = name.range(of: className), range.lowerBound == name.startIndex {
                return name.replacingCharacters(in: range, with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return name
    }
}
