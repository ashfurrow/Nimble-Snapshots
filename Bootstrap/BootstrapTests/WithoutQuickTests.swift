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

    func testUsesDrawRectUsesDrawViewHierarchyInRect() {
        let drawRectView = DrawHierarchySpyView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        drawRectView.backgroundColor = .orange
        expect(drawRectView).to(haveValidSnapshot(named: kOrangeSnapshotName, usesDrawRect: true))
        XCTAssertEqual(drawRectView.drawHierarchyCallCount, 1)

        let layerView = DrawHierarchySpyView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        layerView.backgroundColor = .orange
        expect(layerView).to(haveValidSnapshot(named: kOrangeSnapshotName, usesDrawRect: false))
        XCTAssertEqual(layerView.drawHierarchyCallCount, 0)
    }

    func testUsesDrawRectRoundTripAndOrientation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NimbleSnapshotsDrawRect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        FBSnapshotTest.setReferenceImagesDirectory(tempDir.path)
        defer {
            FBSnapshotTest.setReferenceImagesDirectory(nil)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let asymmetricView = makeAsymmetricView()
        let recordLayerMatcher: Nimble.Matcher<UIView> = recordSnapshot(
            named: "asymmetric_layer",
            usesDrawRect: false
        )
        _ = try recordLayerMatcher.satisfies(expect(asymmetricView).expression)
        expect(asymmetricView).to(haveValidSnapshot(named: "asymmetric_layer", usesDrawRect: true))

        let drawRectSpy = makeAsymmetricSpyView()
        let recordDrawRectMatcher: Nimble.Matcher<UIView> = recordSnapshot(
            named: "asymmetric_draw_rect",
            usesDrawRect: true
        )
        _ = try recordDrawRectMatcher.satisfies(expect(drawRectSpy).expression)
        expect(drawRectSpy).to(haveValidSnapshot(named: "asymmetric_draw_rect", usesDrawRect: true))
        XCTAssertEqual(drawRectSpy.drawHierarchyCallCount, 2)
    }

    func testUsesDrawRectCapturesUISwitchThumb() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NimbleSnapshotsSwitch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        FBSnapshotTest.setReferenceImagesDirectory(tempDir.path)
        defer {
            FBSnapshotTest.setReferenceImagesDirectory(nil)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let toggle = UISwitch()
        toggle.isOn = true
        toggle.sizeToFit()

        let recordDrawRect: Nimble.Matcher<UIView> = recordSnapshot(
            named: "uiswitch_draw_rect",
            usesDrawRect: true
        )
        _ = try recordDrawRect.satisfies(expect(toggle).expression)
        expect(toggle).to(haveValidSnapshot(named: "uiswitch_draw_rect", usesDrawRect: true))

        let recordLayer: Nimble.Matcher<UIView> = recordSnapshot(
            named: "uiswitch_layer",
            usesDrawRect: false
        )
        _ = try recordLayer.satisfies(expect(toggle).expression)

        let folderURL = tempDir.appendingPathComponent("WithoutQuickTests")
        let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        let drawRectURL = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("uiswitch_draw_rect") })
        let layerURL = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("uiswitch_layer") })

        let drawRectData = try Data(contentsOf: drawRectURL)
        let layerData = try Data(contentsOf: layerURL)
        XCTAssertNotEqual(
            drawRectData,
            layerData,
            "UISwitch thumb should differ between drawHierarchy and layer rendering"
        )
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

@MainActor
private func makeAsymmetricView() -> UIView {
    makeAsymmetricContainer(UIView(frame: CGRect(x: 0, y: 0, width: 60, height: 60)))
}

@MainActor
private func makeAsymmetricSpyView() -> DrawHierarchySpyView {
    makeAsymmetricContainer(DrawHierarchySpyView(frame: CGRect(x: 0, y: 0, width: 60, height: 60)))
}

@MainActor
private func makeAsymmetricContainer<T: UIView>(_ container: T) -> T {
    let top = UIView(frame: CGRect(x: 0, y: 0, width: 60, height: 30))
    top.backgroundColor = .red
    let bottom = UIView(frame: CGRect(x: 0, y: 30, width: 60, height: 30))
    bottom.backgroundColor = .blue
    container.addSubview(top)
    container.addSubview(bottom)
    return container
}

private final class DrawHierarchySpyView: UIView {
    private(set) var drawHierarchyCallCount = 0

    override func drawHierarchy(in rect: CGRect, afterScreenUpdates afterUpdates: Bool) -> Bool {
        drawHierarchyCallCount += 1
        return super.drawHierarchy(in: rect, afterScreenUpdates: afterUpdates)
    }
}

private enum SnapshotExpressionError: Error {
    case failed
}
