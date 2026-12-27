@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ActivationPreLayoutTest {
    private let activation = RefreshSessionEvent.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue)

    init() { setUpWorkspacesForTests() }

    @Test func testSettledTilesRequireAcceptedFocus() async throws {
        let workspace = globalFocus.workspace
        let target = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()

        let wasVisible = workspace.isVisible
        #expect(other.focusWindow())
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: wasVisible))
        #expect(target.focusWindow())
        #expect(canSkipActivationPreLayout(activation, target, wasVisible: wasVisible))
        #expect(!canSkipActivationPreLayout(.resetManipulatedWithMouse, target, wasVisible: wasVisible))

        currentlyManipulatedWithMouseWindowId = other.windowId
        defer { currentlyManipulatedWithMouseWindowId = nil }
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: wasVisible))
    }

    @Test func testRevealedWorkspaceStillNeedsLayout() async throws {
        let workspace = globalFocus.workspace
        let target = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()
        #expect(Workspace.getOrCreate(byName: "other").focusWorkspace())
        let wasVisible = workspace.isVisible
        #expect(target.focusWindow())
        #expect(workspace.isVisible)
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: wasVisible))
    }

    @Test func testFullscreenCoverSurvivesFocusChangeUntilLayout() async throws {
        config.defaultRootContainerOrientation = .vertical
        let workspace = globalFocus.workspace
        let target = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let cover = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(cover.focusWindow())
        try await workspace.layoutWorkspace()
        cover.isFullscreen = true
        #expect(!canSkipActivationPreLayout(activation, cover, wasVisible: true))
        try await workspace.layoutWorkspace()

        #expect(target.focusWindow())
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        try await workspace.layoutWorkspace()
        #expect(!cover.isFullscreen)
        #expect(canSkipActivationPreLayout(activation, target, wasVisible: true))
    }

    @Test func testUnsettledTilesNeedLayout() async throws {
        let workspace = globalFocus.workspace
        let target = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        #expect(target.focusWindow())
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        let other = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()
        target.isHiddenInCornerForTest = true
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        target.isHiddenInCornerForTest = false
        other.unbindFromParent()
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        try await workspace.layoutWorkspace()
        #expect(canSkipActivationPreLayout(activation, target, wasVisible: true))
        target.lifeStatus = .invisible
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
    }

    @Test func testAccordionAndNonTilesNeedLayout() async throws {
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        root.layout = .accordion
        let target = TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        try await workspace.layoutWorkspace()
        #expect(target.focusWindow())
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        target.bindAsFloatingWindow(to: workspace)
        #expect(!canSkipActivationPreLayout(activation, target, wasVisible: true))
        let popup = TestWindow.new(id: 3, parent: macosPopupWindowsContainer)
        defer { popup.unbindFromParent() }
        #expect(!canSkipActivationPreLayout(activation, popup, wasVisible: false))
        #expect(!canSkipActivationPreLayout(activation, nil, wasVisible: false))
    }
}
