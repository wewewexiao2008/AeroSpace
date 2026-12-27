import AppKit
import Common

@MainActor private var workspaceNameToWorkspace: [String: Workspace] = [:]

final class Workspace: TreeNode, NonLeafTreeNodeObject, Hashable, Comparable {
    let name: String
    nonisolated private let nameLogicalSegments: StringLogicalSegments

    @MainActor private init(_ name: String) {
        self.name = name
        self.nameLogicalSegments = name.toLogicalSegments()
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        super.init(parent: container, adaptiveWeight: 0, index: 0)
        check(forceAssignedMonitorInfo?.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().bindWorkspace(self) != false)
    }

    @MainActor static var all: [Workspace] {
        workspaceNameToWorkspace.values.sorted()
    }

    @MainActor static func getOrCreate(byName name: String) -> Workspace {
        if let existing = workspaceNameToWorkspace[name] {
            return existing
        } else {
            let workspace = Workspace(name)
            workspaceNameToWorkspace[name] = workspace
            return workspace
        }
    }

    nonisolated static func < (lhs: Workspace, rhs: Workspace) -> Bool {
        lhs.nameLogicalSegments < rhs.nameLogicalSegments
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        workspaceMonitorInfo.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Workspace")
    }

    @MainActor
    var description: String {
        let description = [
            ("name", name),
            ("isVisible", String(isVisible)),
            ("isEffectivelyEmpty", String(isEffectivelyEmpty)),
            ("doKeepAlive", String(config.persistentWorkspaces.contains(name))),
        ].map { "\($0.0): \(String(describing: $0.1).singleQuoted)" }.joined(separator: ", ")
        return "Workspace(\(description))"
    }

    @MainActor static func forceAssignWorkspaces() {
        if config.workspaceToMonitorForceAssignment.isEmpty { return }
        let assignments = workspaceNameToWorkspace.values.compactMap { ws in
            ws.forceAssignedMonitorInfo.map { (workspace: ws, monitor: $0) }
        }
        // Each bind appends the workspace and promotes it in MRU. Compare the result of the entire pass:
        // multiple workspaces on the same monitor can't all be last individually.
        let byMonitor = assignments.grouped { $0.monitor.rect.topLeftCorner }
        let isCurrent = byMonitor.allSatisfy { point, group in
            guard let container = group.first?.workspace.parent as? WorkspacesContainer,
                  container.nodeMonitorInfo?.rect.topLeftCorner == point else { return false }
            return container.children.suffix(group.count).elementsEqual(group, by: { $0 === $1.workspace }) &&
                container._mruChildren.starts(with: group.reversed(), by: { $0 === $1.workspace })
        }
        if isCurrent { return }
        for (ws, monitor) in assignments {
            check(monitor.bindWorkspace(ws))
        }
    }

    @MainActor static func garbageCollectUnusedWorkspaces() {
        for name in config.persistentWorkspaces {
            _ = getOrCreate(byName: name) // Make sure that all persistent workspaces are "cached"
        }
        let focus = globalFocus
        let garbage = workspaceNameToWorkspace.values.filter { workspace in
            !config.persistentWorkspaces.contains(workspace.name) &&
                workspace.isEffectivelyEmpty &&
                !workspace.isVisible &&
                workspace.name != focus.workspace.name
        }
        for workspace in garbage {
            workspaceNameToWorkspace.removeValue(forKey: workspace.name)
            workspace.unbindFromParent()
        }
    }

    nonisolated static func == (lhs: Workspace, rhs: Workspace) -> Bool {
        check((lhs === rhs) == (lhs.name == rhs.name), "lhs: \(lhs) rhs: \(rhs)")
        return lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(name) }
}
