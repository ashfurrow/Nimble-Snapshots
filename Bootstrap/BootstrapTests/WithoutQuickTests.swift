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
        let tempDir = try makeTempDirectory("DrawRect")
        FBSnapshotTest.setReferenceImagesDirectory(tempDir.path)
        defer {
            FBSnapshotTest.setReferenceImagesDirectory(nil)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let asymmetricView = makeAsymmetricView()
        _ = try recordSnapshot(named: "asymmetric_layer", usesDrawRect: false)
            .satisfies(expect(asymmetricView).expression)
        expect(asymmetricView).to(haveValidSnapshot(named: "asymmetric_layer", usesDrawRect: true))

        let drawRectSpy = makeAsymmetricSpyView()
        _ = try recordSnapshot(named: "asymmetric_draw_rect", usesDrawRect: true)
            .satisfies(expect(drawRectSpy).expression)
        expect(drawRectSpy).to(haveValidSnapshot(named: "asymmetric_draw_rect", usesDrawRect: true))
        XCTAssertEqual(drawRectSpy.drawHierarchyCallCount, 2)
    }

    func testUsesDrawRectCapturesUISwitchThumb() throws {
        let tempDir = try makeTempDirectory("Switch")
        FBSnapshotTest.setReferenceImagesDirectory(tempDir.path)
        defer {
            FBSnapshotTest.setReferenceImagesDirectory(nil)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let toggle = UISwitch()
        toggle.isOn = true
        toggle.sizeToFit()

        _ = try recordSnapshot(named: "uiswitch_draw_rect", usesDrawRect: true).satisfies(expect(toggle).expression)
        expect(toggle).to(haveValidSnapshot(named: "uiswitch_draw_rect", usesDrawRect: true))
        _ = try recordSnapshot(named: "uiswitch_layer", usesDrawRect: false).satisfies(expect(toggle).expression)

        let folderURL = tempDir.appendingPathComponent("WithoutQuickTests")
        let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        let drawRectURL = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("uiswitch_draw_rect") })
        let layerURL = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("uiswitch_layer") })
        XCTAssertNotEqual(
            try Data(contentsOf: drawRectURL),
            try Data(contentsOf: layerURL),
            "UISwitch thumb should differ between drawHierarchy and layer rendering"
        )
    }

    func testSnapshotImageComparatorTolerancesAndWideColor() {
        let size = CGSize(width: 10, height: 10)
        let widerSize = CGSize(width: 12, height: 10)
        let base = makeSolidImage(color: UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1), size: size)
        let slightlyOff = makeSolidImage(color: UIColor(red: 0.51, green: 0.5, blue: 0.5, alpha: 1), size: size)
        let wider = makeSolidImage(color: .gray, size: widerSize)
        let extended = makeSolidImage(
            color: UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1), size: size, preferredRange: .extended
        )

        XCTAssertEqual(compare(base, base), .equal)
        XCTAssertEqual(compare(base, wider), .differentSizes(reference: size, captured: widerSize))
        XCTAssertNotEqual(compare(base, slightlyOff), .equal)
        XCTAssertEqual(compare(base, slightlyOff, perPixel: 0.02), .equal)
        XCTAssertEqual(compare(base, extended, perPixel: 0.01), .equal)
        XCTAssertEqual(SnapshotImageComparator.diffImage(reference: base, captured: wider).size, widerSize)
    }

    func testSnapshotFileNameNormalization() {
        let scaled = SnapshotController.normalizedFileName(
            baseName: "snap", identifier: nil, options: .screenScale, screenScale: 3
        )
        XCTAssertEqual(scaled, "snap@3x.png")

        let unscaled = SnapshotController.normalizedFileName(
            baseName: "my.snap", identifier: "id", options: [], screenScale: 3
        )
        XCTAssertEqual(unscaled, "my.snap_id.png")

        let agnostic = SnapshotController.normalizedFileName(
            baseName: "custom",
            identifier: "bootstrap",
            options: [.device, .os, .screenSize, .screenScale],
            deviceModel: "iPhone",
            osVersion: "27.2",
            screenSize: CGSize(width: 402, height: 874),
            screenScale: 3
        )
        XCTAssertEqual(agnostic, "custom_bootstrap_iPhone_27_2_402x874@3x.png")
    }

    func testSnapshotControllerSavesFailureDiffArtifacts() throws {
        let tempDir = try makeTempDirectory("Diff")
        let refDir = tempDir.appendingPathComponent("ref")
        let diffDir = tempDir.appendingPathComponent("diff")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = SnapshotController(
            folderName: "DiffSuite",
            fileNameOptions: .screenScale,
            recordMode: true,
            referenceImagesDirectory: refDir.path,
            imageDiffDirectory: diffDir.path,
            usesDrawRect: false
        )
        XCTAssertTrue(recorder.compareSnapshot(
            of: makeOrangeView(), named: "mismatch", identifier: nil, perPixelTolerance: 0, overallTolerance: 0
        ))

        let blue = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        blue.backgroundColor = .blue
        let verifier = SnapshotController(
            folderName: "DiffSuite",
            fileNameOptions: .screenScale,
            recordMode: false,
            referenceImagesDirectory: refDir.path,
            imageDiffDirectory: diffDir.path,
            usesDrawRect: false
        )
        XCTAssertFalse(verifier.compareSnapshot(
            of: blue, named: "mismatch", identifier: nil, perPixelTolerance: 0, overallTolerance: 0
        ))

        let files = try FileManager.default.contentsOfDirectory(
            atPath: diffDir.appendingPathComponent("DiffSuite").path
        )
        XCTAssertTrue(files.contains { $0.hasPrefix("reference_mismatch") })
        XCTAssertTrue(files.contains { $0.hasPrefix("failed_mismatch") })
        XCTAssertTrue(files.contains { $0.hasPrefix("diff_mismatch") })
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

private func makeTempDirectory(_ suffix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("NimbleSnapshots\(suffix)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func compare(_ reference: UIImage,
                     _ captured: UIImage,
                     perPixel: CGFloat = 0,
                     overall: CGFloat = 0) -> SnapshotComparisonResult {
    SnapshotImageComparator.compare(
        reference: reference, captured: captured, perPixelTolerance: perPixel, overallTolerance: overall
    )
}

@MainActor
private func makeSolidImage(color: UIColor,
                            size: CGSize,
                            preferredRange: UIGraphicsImageRendererFormat.Range = .standard) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = true
    format.preferredRange = preferredRange
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        color.setFill()
        context.fill(CGRect(origin: .zero, size: size))
    }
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
