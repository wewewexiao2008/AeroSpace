import AppKit
import Common

open class Window: TreeNode, Hashable {
    let windowId: OpaqueWindowId
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    var isFullscreen: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    var lifeStatus: WindowLifeStatus = .alive
    private var prevUnhiddenProportionalPositionInsideWorkspaceRect: Point?
    private var cornerRevision = 0

    @MainActor
    init(id: OpaqueWindowId, _ app: any AbstractApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
        super.init(parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static func get(byId windowId: OpaqueWindowId) -> Window? { // todo make non optional
        isUnitTest
            ? Workspace.all.flatMap { $0.allLeafWindowsRecursive }.first(where: { $0.windowId == windowId })
            : MacWindow.allWindowsMap[windowId]
    }

    @MainActor static func get(byNativeId nativeWindowId: UInt32, pid: pid_t) -> Window? {
        MacApp.allAppsMap[pid]?.opaqueWindowId(of: nativeWindowId).flatMap { get(byId: $0) }
    }

    @MainActor
    func closeAxWindow() { die("Not implemented") }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(windowId)
    }

    func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { die("Not implemented") }
    func getTitle(_ cm: CancellationMode) async throws -> String { die("Not implemented") }

    func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { false }
    func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { false }
    func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState {
        if try await isMacosFullscreen(cm) { return .nativeFullscreen }
        if try await isMacosMinimized(cm) { return .nativeMinimized }
        return .normal
    }

    var isHiddenInCorner: Bool { prevUnhiddenProportionalPositionInsideWorkspaceRect != nil }
    @MainActor func nativeFocus() { die("Not implemented") }
    func getAxRect(_ cm: CancellationMode) async throws -> Rect? { die("Not implemented") }
    func getCenter(_ cm: CancellationMode) async throws -> Point? { try await getAxRect(cm)?.center }

    func setAxFrame(_ topLeft: Point?, _ size: CGSize?) { die("Not implemented") }
}

enum MacosWindowNativeState: Sendable {
    case normal
    case nativeMinimized
    case nativeFullscreen
}

enum LayoutReason: Equatable {
    case standard
    /// Reason for the cur temp layout is macOS native fullscreen, minimize, or hide
    case macos(prevParentKind: WindowParentCases.Kind)
}

extension Window {
    var isFloating: Bool { // todo drop. It will be a source of bugs when sticky is introduced
        switch windowParentCases {
            case .floatingWindowsContainer: true
            case .macosFullscreenWindowsContainer: false
            case .macosHiddenAppsWindowsContainer: false
            case .macosMinimizedWindowsContainer: false
            case .macosPopupWindowsContainer: false
            case .tilingContainer: false
            case nil: false
        }
    }

    @discardableResult
    @MainActor
    func bindAsFloatingWindow(to workspace: Workspace) -> BindingData? {
        bind(to: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    func asMacWindow() -> MacWindow { self as! MacWindow }
}

extension Window {
    @MainActor
    func hideInCorner(_ corner: OptimalHideCorner, workspace: Workspace, monitorOrigin: Point) async throws {
        let macApp = app as? MacApp
        @MainActor func currentMonitor() -> MonitorInfo? {
            if let macApp, MacApp.allAppsMap[macApp.pid] !== macApp { return nil }
            guard TrayMenuModel.shared.isEnabled, !workspace.isVisible, nodeWorkspace === workspace,
                  Window.get(byId: windowId) === self, let monitor = workspace.nodeMonitorInfo,
                  monitor.rect.topLeftCorner == monitorOrigin
            else { return nil }
            return monitor
        }

        try checkCancellation(.cancellable)
        guard var monitor = currentMonitor() else { return }
        // A newer hide or unhide can supersede us even if the workspace is hidden again when AX replies.
        cornerRevision += 1
        let wasHidden = isHiddenInCorner
        var size: CGSize?
        if !wasHidden || corner == .bottomLeftCorner {
            let revision = cornerRevision
            let nativeId = macApp?.nativeWindowId(of: windowId)
            let rect = wasHidden ? nil : try await getAxRect(.cancellable)
            size = wasHidden ? try await getAxSize(.cancellable) : rect?.size

            try checkCancellation(.cancellable)
            guard revision == cornerRevision, macApp?.nativeWindowId(of: windowId) == nativeId, let current = currentMonitor() else { return }
            monitor = current
            if !wasHidden {
                guard let rect else { return }
                let monitorRect = rect.center.monitorApproximation.rect
                let absolutePoint = rect.topLeftCorner - monitorRect.topLeftCorner
                prevUnhiddenProportionalPositionInsideWorkspaceRect =
                    Point(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
                if isFloating { lastFloatingSize = rect.size }
            }
        }

        // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/AeroSpace/issues/527
        let p: Point
        switch corner {
            case .bottomLeftCorner:
                guard let size else { fallthrough }
                let onePixelOffset = macApp?.appId == .zoom ? .zero : Point(x: 1, y: -1)
                p = monitor.visibleRect.bottomLeftCorner + onePixelOffset + Point(x: -size.width, y: 0)
            case .bottomRightCorner:
                let onePixelOffset = macApp?.appId == .zoom ? .zero : Point(x: 1, y: 1)
                p = monitor.visibleRect.bottomRightCorner - onePixelOffset
        }
        setAxFrame(p, nil)
    }

    @MainActor
    func unhideFromCorner() {
        cornerRevision += 1
        guard let prevUnhiddenProportionalPositionInsideWorkspaceRect else { return }
        guard let nodeWorkspace else { return } // hiding only makes sense for workspace windows
        guard let parent else { return }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow:
                let workspaceRect = nodeWorkspace.workspaceMonitorInfo.rect
                var newX = workspaceRect.topLeftX + workspaceRect.width * prevUnhiddenProportionalPositionInsideWorkspaceRect.x
                var newY = workspaceRect.topLeftY + workspaceRect.height * prevUnhiddenProportionalPositionInsideWorkspaceRect.y
                // todo we probably should replace lastFloatingSize with proper floating window sizing
                // https://github.com/nikitabobko/AeroSpace/issues/1519
                let windowWidth = lastFloatingSize?.width ?? 0
                let windowHeight = lastFloatingSize?.height ?? 0
                newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
                newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))

                setAxFrame(Point(x: newX, y: newY), nil)
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow, .macosNativeMinimizedWindow,
                 .macosPopupWindow, .tiling, .rootTilingContainer, .shimContainerRelation: break
        }

        self.prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
    }
}
