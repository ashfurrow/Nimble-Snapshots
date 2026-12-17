import Nimble
@testable import Nimble_Snapshots
import XCTest

@MainActor
class WithoutQuickTests: XCTestCase {
    func testItWorksWithXCTest() {
        expect(makeOrangeView()).to(haveValidSnapshot())
    }

    nonisolated func testItWorksWithAsyncExpectation() async {
        await expect { () async -> Snapshotable in
            await makeOrangeView()
        } == snapshot(kOrangeSnapshotName)
    }

    func testMainActorAsyncMatcher() async {
        await expect { @Sendable in await makeOrangeView() }
            .to(haveValidSnapshot(named: kOrangeSnapshotName))
    }

    nonisolated func testNonisolatedAsyncMatcher() async {
        await expect { await makeOrangeView() }.to(haveValidSnapshot(named: kOrangeSnapshotName))
    }

    nonisolated func testConcreteAsyncPrettySyntax() async {
        await expect { await makeOrangeView() } == snapshot(kOrangeSnapshotName)
    }

    func testOptionalViewPrettySyntax() {
        let view: UIView? = makeOrangeView()
        expect(view) == snapshot(kOrangeSnapshotName)
    }

    func testDrawRectReadsSnapshotObjectOnce() {
        let instance = CountingSnapshot(makeOrangeView())
        expect(instance).to(haveValidSnapshot(named: kOrangeSnapshotName, usesDrawRect: true))
        XCTAssertEqual(instance.accessCount, 1)
    }

    func testMatchersPropagateExpressionErrors() {
        let expression = expect { () throws -> UIView in
            throw SnapshotExpressionError.failed
        }.expression
        let matchers: [Nimble.Matcher<UIView>] = [
            haveValidSnapshot(), haveValidDynamicSizeSnapshot(sizes: ["small": .zero]),
            haveValidDynamicTypeSnapshot(sizes: [.small]), recordSnapshot(named: nil)
        ]
        let original = UIApplication.shared.preferredContentSizeCategory
        for matcher in matchers {
            XCTAssertThrowsError(try matcher.satisfies(expression)) { error in
                XCTAssertEqual(error as? SnapshotExpressionError, .failed)
            }
        }
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, original)
    }

    func testOffMainMockDeinitRestoresCategory() async {
        let original = UIApplication.shared.preferredContentSizeCategory
        let category = UIContentSizeCategory.accessibilityExtraExtraLarge
        let retainedMock = makeRetainedMock(category)
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, category)

        await Task.detached { retainedMock.release() }.value
        await drainMainQueue()

        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, original)
        let next = NBSMockedApplication()
        next.mockPreferredContentSizeCategory(.extraSmall)
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, .extraSmall)
        next.stopMockingPreferredContentSizeCategory()
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, original)
    }

    func testOffMainMockDeinitLeavesOverlappingMockActive() async {
        let original = UIApplication.shared.preferredContentSizeCategory
        let retainedMock = makeRetainedMock(.accessibilityExtraExtraLarge)
        let next = NBSMockedApplication()
        next.mockPreferredContentSizeCategory(.extraSmall)
        defer { next.stopMockingPreferredContentSizeCategory() }

        await Task.detached { retainedMock.release() }.value
        await drainMainQueue()

        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, .extraSmall)
        next.stopMockingPreferredContentSizeCategory()
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, original)
    }

    func testMainActorMockDeinitRestoresOuterCategory() {
        let outer = NBSMockedApplication()
        outer.mockPreferredContentSizeCategory(.extraSmall)
        defer { outer.stopMockingPreferredContentSizeCategory() }

        do {
            let inner = NBSMockedApplication()
            inner.mockPreferredContentSizeCategory(.accessibilityLarge)
            withExtendedLifetime(inner) {
                XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, .accessibilityLarge)
            }
        }
        XCTAssertEqual(UIApplication.shared.preferredContentSizeCategory, .extraSmall)
    }

    func testBackgroundUIKitQueriesDuringMock() async {
        let category = UIContentSizeCategory.accessibilityLarge
        let expectedFontSize = UIFont.preferredFont(forTextStyle: .body,
                                                    compatibleWith: UITraitCollection(
                                                        preferredContentSizeCategory: category
                                                    )).pointSize
        let mock = NBSMockedApplication()
        mock.mockPreferredContentSizeCategory(category)
        defer { mock.stopMockingPreferredContentSizeCategory() }

        let (queriedCategory, fontSize) = await Task.detached {
            (UITraitCollection().preferredContentSizeCategory, UIFont.preferredFont(forTextStyle: .body).pointSize)
        }.value

        XCTAssertEqual(queriedCategory, category)
        XCTAssertEqual(fontSize, expectedFontSize)
    }

    func testDynamicTypeMatcherFailsOnNonFinalCategoryMismatch() throws {
        let matchingFallback = UIContentSizeCategory(rawValue: "UICTContentSizeCategory")
        let matcher: Nimble.Matcher<UIView> = haveValidDynamicTypeSnapshot(
            named: kOrangeSnapshotName,
            sizes: [.small, matchingFallback]
        )
        let expression = expect(makeOrangeView()).expression
        let result = try matcher.satisfies(expression)
        XCTAssertEqual(result.status, .doesNotMatch)
        XCTAssertTrue(String(describing: result.message).contains("\(kOrangeSnapshotName)_S"))
    }

    func testDynamicTypeMatcherEvaluatesExpressionOncePerCategory() throws {
        var evaluations = 0
        let location = expect(makeOrangeView()).expression.location
        let expression = Expression(
            memoizedExpression: { _ in
                evaluations += 1
                return makeOrangeView()
            },
            location: location,
            withoutCaching: true,
            isClosure: true
        )
        let matcher: Nimble.Matcher<UIView> = haveValidDynamicTypeSnapshot(
            named: kOrangeSnapshotName,
            sizes: [.small, .large]
        )
        _ = try matcher.satisfies(expression)
        XCTAssertEqual(evaluations, 2)
    }

    nonisolated func testTrackerIgnoresUnrelatedFinishes() async {
        let tracker = Nimble_Snapshots.CurrentTestCaseTracker()
        let active = self
        let unrelated = XCTestCase(selector: #selector(XCTestCase.setUp))

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<32 {
                group.addTask {
                    let testCase = XCTestCase(selector: #selector(XCTestCase.setUp))
                    tracker.testCaseWillStart(testCase)
                    _ = tracker.currentTestName
                    tracker.testCaseDidFinish(testCase)
                }
            }
        }

        tracker.testCaseWillStart(active)
        let name = tracker.currentTestName
        XCTAssertNotNil(name)
        tracker.testCaseDidFinish(unrelated)
        XCTAssertEqual(tracker.currentTestName, name)
        tracker.testCaseDidFinish(active)
        XCTAssertNil(tracker.currentTestName)
    }

    // The detached task releases the sole retained reference on its own executor.
    private func makeRetainedMock(_ category: UIContentSizeCategory) -> Unmanaged<NBSMockedApplication> {
        let mock = NBSMockedApplication()
        mock.mockPreferredContentSizeCategory(category)
        return Unmanaged.passRetained(mock)
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

private let kOrangeSnapshotName = "WithoutQuickTests_testItWorksWithXCTest"

@MainActor
private func makeOrangeView() -> UIView {
    let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    view.backgroundColor = .orange
    return view
}

private final class CountingSnapshot: Snapshotable {
    private let view: UIView
    private(set) var accessCount = 0

    init(_ view: UIView) {
        self.view = view
    }

    var snapshotObject: UIView? {
        accessCount += 1
        return view
    }
}

private enum SnapshotExpressionError: Error {
    case failed
}
