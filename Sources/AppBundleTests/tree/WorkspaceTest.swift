@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WorkspaceTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGarbageCollectedWorkspaceIsUnbound() {
        let garbage = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(garbage.parent == nil)
        #expect(Workspace.getOrCreate(byName: "a") !== garbage)
    }

    @Test func testGarbageCollectAndForceAssignDontDuplicateWorkspaces() {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        #expect(Workspace.getOrCreate(byName: "a").focusWorkspace())
        for _ in 1 ... 3 {
            Workspace.garbageCollectUnusedWorkspaces()
            Workspace.forceAssignWorkspaces()
        }
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        #expect(container.children.filterIsInstance(of: Workspace.self).count { $0.name == "a" } == 1)
    }

    @Test func testForceAssignmentKeepsSettledWorkspacesBound() {
        config.workspaceToMonitorForceAssignment = ["a": [.main], "b": [.main]]
        _ = Workspace.getOrCreate(byName: "a")
        _ = Workspace.getOrCreate(byName: "b")
        Workspace.forceAssignWorkspaces()
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        let mru = Array(container._mruChildren)
        // Removing a workspace severs its MRU node's link even if it's immediately reinserted.
        let previousLinks = IteratorSequence(container._mruChildren.makeIterator())
        Workspace.forceAssignWorkspaces()
        #expect(Array(previousLinks) == mru)
    }

    @Test func testForceAssignmentRestoresOrderAndRecencyWithoutChangingFocus() {
        let focused = globalFocus.workspace
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        let assigned = Workspace.getOrCreate(byName: "a")
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()

        focused.markAsMostRecentChild() // Only MRU changed
        Workspace.forceAssignWorkspaces()
        #expect(container.mostRecentChild === assigned)

        #expect(assigned.focusWorkspace())
        #expect(focused.focusWorkspace())
        assigned.markAsMostRecentChild() // Only child order differs now
        Workspace.forceAssignWorkspaces()
        #expect(container.children.last === assigned)
        #expect(container.mostRecentChild === assigned)
        #expect(globalFocus.workspace === focused)
        #expect(mainMonitorInfo.visibleWorkspace === focused)
    }

    @Test func testForceAssignmentMovesWorkspaceWhenFallbackStartsMatching() {
        let focused = globalFocus.workspace
        let assigned = Workspace.getOrCreate(byName: "a")
        let monitor = mainMonitorInfo.toMonitorOrRearrangeMonitors()
        let previous = monitor.getWorkspacesContainerOrCreate()
        previous.unbindFromParent()
        let current = monitor.getWorkspacesContainerOrCreate()
        #expect(current.setVisibleWorkspace(focused))

        config.workspaceToMonitorForceAssignment = ["a": [.secondary]]
        Workspace.forceAssignWorkspaces()
        #expect(assigned.parent === previous)
        config.workspaceToMonitorForceAssignment = ["a": [.secondary, .main]]
        Workspace.forceAssignWorkspaces()
        #expect(assigned.parent === current)
        #expect(previous.children.isEmpty)
        #expect(current.mostRecentChild === assigned)
    }

    @Test func testForceAssignedWorkspaceIsGarbageCollected() {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        _ = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        #expect(!Workspace.all.contains { $0.name == "a" })
    }

    @Test func testUpdateTrayTextAfterGarbageCollection() {
        _ = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(Workspace.getOrCreate(byName: "a").focusWorkspace())
        updateTrayText()
        #expect(mainMonitorInfo.visibleWorkspace === globalFocus.workspace)
    }
}
