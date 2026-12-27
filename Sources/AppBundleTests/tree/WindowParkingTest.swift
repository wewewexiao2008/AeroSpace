@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowParkingTest {
    private let workspace: Workspace
    private let monitorOrigin = mainMonitorInfo.rect.topLeftCorner

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.getOrCreate(byName: "hidden")
    }

    @Test(.timeLimit(.minutes(1))) func testMixedAppsOverlapButKeepWindowOrder() async throws {
        let first = ParkingWindow(1, workspace)
        let other = ParkingWindow(2, workspace, app: TestApp(pid: 1))
        let last = ParkingWindow(3, workspace)
        let firstStarted = AwaitableOneTimeBroadcastLatch()
        let otherStarted = AwaitableOneTimeBroadcastLatch()
        first.onNextRead = { _ in
            await firstStarted.signalToAll()
            try await otherStarted.await(.cancellable)
        }
        other.onNextRead = { _ in
            await otherStarted.signalToAll()
            try await firstStarted.await(.cancellable)
        }
        let target = mainMonitorInfo.visibleRect.bottomRightCorner - Point(x: 1, y: 1)
        last.onNextRead = { _ in #expect(first.moves == [target]) }

        try await workspace.hideWindowsInCorner(.bottomRightCorner, monitorOrigin: monitorOrigin)
        #expect(other.moves == [target])
        #expect(last.moves == [target])
    }

    @Test func testSingleAppKeepsOrderAndUnhideWinsOverPendingSizeRead() async throws {
        let first = ParkingWindow(1, workspace)
        let second = ParkingWindow(2, workspace)
        let target = mainMonitorInfo.visibleRect.bottomLeftCorner + Point(x: 1 - first.rect.width, y: -1)
        second.onNextRead = { _ in #expect(first.moves == [target]) }
        try await workspace.hideWindowsInCorner(.bottomLeftCorner, monitorOrigin: monitorOrigin)
        #expect(second.moves == [target])

        first.onNextRead = { $0.unhideFromCorner() }
        try await workspace.hideWindowsInCorner(.bottomLeftCorner, monitorOrigin: monitorOrigin)
        #expect(first.moves == [target, first.rect.topLeftCorner])
        #expect(!first.isHiddenInCorner)
    }

    @Test func testMovedWindowDoesNotSaveOrApplyStaleFrame() async throws {
        let window = ParkingWindow(1, workspace)
        let destination = Workspace.getOrCreate(byName: "other-hidden")
        window.onNextRead = { $0.bindAsFloatingWindow(to: destination) }
        try await workspace.hideWindowsInCorner(.bottomLeftCorner, monitorOrigin: monitorOrigin)
        #expect(window.moves.isEmpty)
        #expect(!window.isHiddenInCorner)
        #expect(window.lastFloatingSize == nil)
    }

    @Test func testShowingWorkspaceStopsPendingAndSubsequentMoves() async throws {
        let first = ParkingWindow(1, workspace)
        let second = ParkingWindow(2, workspace)
        first.onNextRead = { _ in #expect(workspace.focusWorkspace()) }
        try await workspace.hideWindowsInCorner(.bottomRightCorner, monitorOrigin: monitorOrigin)
        #expect(first.moves.isEmpty)
        #expect(second.moves.isEmpty)
        #expect(!first.isHiddenInCorner)
    }

    @Test func testWindowRecreatedDuringReadCannotBeParkedByTheOldRequest() async throws {
        let window = ParkingWindow(1, workspace)
        window.onNextRead = { old in
            old.unbindFromParent()
            Workspace.garbageCollectUnusedWorkspaces()
            _ = ParkingWindow(old.windowId, Workspace.getOrCreate(byName: workspace.name))
        }
        try await workspace.hideWindowsInCorner(.bottomRightCorner, monitorOrigin: monitorOrigin)
        #expect(window.moves.isEmpty)
        #expect(!window.isHiddenInCorner)
    }

    @Test(.timeLimit(.minutes(1))) func testCancelledReadDoesNotParkWindow() async throws {
        let window = ParkingWindow(1, workspace)
        let started = AwaitableOneTimeBroadcastLatch()
        let resume = AwaitableOneTimeBroadcastLatch()
        window.onNextRead = { _ in
            await started.signalToAll()
            try await resume.await(.nonCancellable) // An AX request already in flight can still return a frame.
        }
        let task = Task.startUnstructured { try await workspace.hideWindowsInCorner(.bottomLeftCorner, monitorOrigin: monitorOrigin) }
        try await started.await(.cancellable)
        task.cancel()
        await resume.signalToAll()
        do {
            try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {}
        #expect(window.moves.isEmpty)
        #expect(!window.isHiddenInCorner)
        #expect(window.lastFloatingSize == nil)
    }
}

private final class ParkingWindow: Window {
    let rect = Rect(topLeftX: 240, topLeftY: 135, width: 400, height: 300)
    var moves: [Point] = []
    var onNextRead: (@MainActor (ParkingWindow) async throws -> Void)?

    @MainActor init(_ id: OpaqueWindowId, _ workspace: Workspace, app: TestApp = .shared) {
        super.init(id: id, app, lastFloatingSize: nil, parent: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        let read = onNextRead
        onNextRead = nil
        try await read?(self)
        return rect
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        try await getAxRect(cm)?.size
    }

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        if let topLeft { moves.append(topLeft) }
    }
}
