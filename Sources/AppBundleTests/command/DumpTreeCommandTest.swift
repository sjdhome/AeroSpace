@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DumpTreeCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("dump-tree", DumpTreeCmdArgs(rawArgs: []))
        assertEquals(parseCommand("dump-tree --json").errorOrNil, "ERROR: Unknown flag '--json'")
    }

    @Test func testDumpNestedTilingTree() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TilingContainer(parent: $0, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST).apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
            TestWindow.new(id: 3, parent: $0, adaptiveWeight: 2)
        }
        assertEquals(workspace.focusWorkspace(), true)
        assertEquals(Window.get(byId: 1)?.focusWindow(), true)

        let dump = try await dumpTree()
        assertEquals(dump["focused-window-id"] as? Int, 1)
        assertEquals(dump["focused-workspace"] as? String, name)

        let root = try #require(try workspaceDump(dump, name)["root-container"] as? [String: Any])
        assertEquals(root["type"] as? String, "container")
        assertEquals(root["layout"] as? String, "tiles")
        assertEquals(root["orientation"] as? String, "h")
        #expect(root["weight"] == nil)
        #expect(root["mru-index"] == nil)

        let rootChildren = try #require(root["children"] as? [[String: Any]])
        assertEquals(rootChildren.count, 2)

        let accordion = rootChildren[0]
        assertEquals(accordion["type"] as? String, "container")
        assertEquals(accordion["layout"] as? String, "accordion")
        assertEquals(accordion["orientation"] as? String, "v")
        assertEquals(accordion["weight"] as? Double, 1)
        assertEquals(accordion["mru-index"] as? Int, 0)

        let accordionChildren = try #require(accordion["children"] as? [[String: Any]])
        assertEquals(accordionChildren.map { $0["window-id"] as? Int }, [1, 2])
        assertEquals(accordionChildren.map { $0["mru-index"] as? Int }, [0, 1])
        assertEquals(accordionChildren[0]["window-title"] as? String, "TestWindow(1)")

        let window3 = rootChildren[1]
        assertEquals(window3["type"] as? String, "window")
        assertEquals(window3["window-id"] as? Int, 3)
        assertEquals(window3["weight"] as? Double, 2)
        assertEquals(window3["mru-index"] as? Int, 1)
        assertEquals(window3["window-is-fullscreen"] as? Bool, false)
    }

    @Test func testDumpFloatingWindows() async throws {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(
            id: 2,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 400),
        )
        assertEquals(workspace.focusWorkspace(), true)

        let dumped = try workspaceDump(try await dumpTree(), name)
        let floating = try #require(dumped["floating-windows"] as? [[String: Any]])
        assertEquals(floating.map { $0["window-id"] as? Int }, [2])
        #expect(floating[0]["weight"] == nil)
        assertEquals(floating[0]["size"] as? [String: Double], ["width": 300, "height": 400])
        assertEquals(floating[0]["top-left"] as? [String: Double], ["x": 10, "y": 20])
    }

    @Test func testDumpDoesntCreateFloatingWindowsContainer() async throws {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        assertEquals(workspace.focusWorkspace(), true)
        assertEquals(workspace.children.count, 1)

        let dumped = try workspaceDump(try await dumpTree(), name)
        assertEquals((dumped["floating-windows"] as? [Any])?.count, 0)
        // A new empty container would become the most recent child of the workspace and hijack the focus
        assertEquals(workspace.children.count, 1)
        assertEquals(workspace.mostRecentWindowRecursive?.windowId, 1)
    }

    private func dumpTree() async throws -> [String: Any] {
        let result = await parseCommand("dump-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        let json = try JSONSerialization.jsonObject(with: Data(result.stdout.joined(separator: "\n").utf8))
        return try #require(json as? [String: Any])
    }

    private func workspaceDump(_ dump: [String: Any], _ name: String) throws -> [String: Any] {
        let workspaces = try #require(dump["workspaces"] as? [[String: Any]])
        return try #require(workspaces.first { $0["workspace"] as? String == name })
    }
}
