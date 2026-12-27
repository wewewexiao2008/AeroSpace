@testable import AppBundle
import Dispatch
import Testing

@MainActor
@Suite(.serializedGlobally)
struct AssignmentTiming {
    @Test func measureForcedWorkspaces() {
        setUpWorkspacesForTests()
        let focus = globalFocus.workspace
        let workspaces = (1 ... 10).map { Workspace.getOrCreate(byName: "bench-\($0)") }
        for count in [0, 1, 4, 10] {
            config.workspaceToMonitorForceAssignment = [:]
            for workspace in workspaces.prefix(count) {
                config.workspaceToMonitorForceAssignment[workspace.name] = [.main]
            }
            for _ in 0 ..< 5 { Workspace.forceAssignWorkspaces() }
            var samples: [UInt64] = []
            for _ in 0 ..< 51 {
                let start = DispatchTime.now().uptimeNanoseconds
                Workspace.forceAssignWorkspaces()
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                samples.append(elapsed)
            }
            samples.sort()
            print("ASSIGNMENT_TIMING assigned=\(count) n=\(samples.count) p50_ns=\(samples[25]) p90_ns=\(samples[45])")
            #expect(mainMonitorInfo.visibleWorkspace === focus)
            #expect(globalFocus.workspace === focus)
            let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
            #expect(workspaces.allSatisfy { $0.parent === container })
        }
    }
}
