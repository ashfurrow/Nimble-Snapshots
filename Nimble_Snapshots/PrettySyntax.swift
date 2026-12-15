import Nimble

// MARK: - Nicer syntax using == operator

public struct Snapshot: Sendable {
    let name: String?
    let identifier: String?
    let record: Bool
    let usesDrawRect: Bool
}

public func snapshot(_ name: String? = nil,
                     identifier: String? = nil,
                     usesDrawRect: Bool = false) -> Snapshot {
    Snapshot(name: name, identifier: identifier, record: false, usesDrawRect: usesDrawRect)
}

public func recordSnapshot(_ name: String? = nil,
                           identifier: String? = nil,
                           usesDrawRect: Bool = false) -> Snapshot {
    Snapshot(name: name, identifier: identifier, record: true, usesDrawRect: usesDrawRect)
}

@MainActor
public func == <T: Snapshotable>(lhs: Nimble.SyncExpectation<T>, rhs: Snapshot) {
    if rhs.record {
        lhs.to(recordSnapshot(named: rhs.name, identifier: rhs.identifier, usesDrawRect: rhs.usesDrawRect))
    } else {
        lhs.to(haveValidSnapshot(named: rhs.name, identifier: rhs.identifier, usesDrawRect: rhs.usesDrawRect))
    }
}

public func == <T: Snapshotable>(lhs: Nimble.AsyncExpectation<T>, rhs: Snapshot) async {
    await evaluateOnMainActor(lhs) { $0 == rhs }
}

func evaluateOnMainActor<T: Snapshotable>(
    _ expectation: Nimble.AsyncExpectation<T>,
    perform: @MainActor @Sendable (Nimble.SyncExpectation<T>) -> Void
) async {
    let result: Result<T?, Error>
    do {
        result = .success(try await expectation.expression.evaluate())
    } catch {
        result = .failure(error)
    }
    let location = expectation.location
    let isClosure = expectation.expression.isClosure
    await MainActor.run {
        let syncExpectation = SyncExpectation(expression: Expression(
            memoizedExpression: { _ in try result.get() },
            location: location,
            withoutCaching: false,
            isClosure: isClosure
        ))
        perform(syncExpectation)
    }
}

// MARK: - Nicer syntax using emoji

@MainActor
public func 📷(_ file: FileString = #filePath, line: UInt = #line, snapshottable: Snapshotable) {
    expect(file: file, line: line, snapshottable).to(recordSnapshot())
}

@MainActor
public func 📷(_ name: String, file: FileString = #filePath, line: UInt = #line, snapshottable: Snapshotable) {
    expect(file: file, line: line, snapshottable).to(recordSnapshot(named: name))
}
