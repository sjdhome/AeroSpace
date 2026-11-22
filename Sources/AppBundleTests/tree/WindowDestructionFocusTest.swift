@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowDestructionFocusTest {
    init() { setUpWorkspacesForTests() }

    @Test func testNativeFocusWhenAnotherAppIsFocused() {
        let workspace = Workspace.get(byName: "a")
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 2, focusedWorkspace: workspace, deadWindowAppPid: 1, deadWindowWorkspace: workspace, restoredWindowAppPid: 1,
        ))
    }

    @Test func testNativeFocusWhenNoWindowIsFocused() {
        let workspace = Workspace.get(byName: "a")
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: nil, focusedWorkspace: workspace, deadWindowAppPid: 1, deadWindowWorkspace: workspace, restoredWindowAppPid: 1,
        ))
    }

    // https://github.com/nikitabobko/AeroSpace/issues/201
    @Test func testNoNativeFocusWhenSameAppIsFocusedOnDeadWindowWorkspace() {
        let workspace = Workspace.get(byName: "a")
        assertFalse(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 1, focusedWorkspace: workspace, deadWindowAppPid: 1, deadWindowWorkspace: workspace, restoredWindowAppPid: 1,
        ))
    }

    // macOS hands the focus to a window of the same app on another workspace, e.g. on another monitor.
    // AeroSpace switches back to the dead window's workspace, so macOS must follow.
    @Test func testNativeFocusWhenSameAppIsFocusedOnAnotherWorkspace() {
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 1,
            focusedWorkspace: Workspace.get(byName: "b"),
            deadWindowAppPid: 1,
            deadWindowWorkspace: Workspace.get(byName: "a"),
            restoredWindowAppPid: 1,
        ))
    }

    // The dead window's app is still focused, but AeroSpace restores a window of another app.
    // E.g. closing the System Settings window by its close button: System Settings quits right after,
    // and without the native focus macOS activates the app of the topmost window, not the restored one.
    @Test func testNativeFocusWhenRestoredWindowBelongsToAnotherApp() {
        let workspace = Workspace.get(byName: "a")
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 1, focusedWorkspace: workspace, deadWindowAppPid: 1, deadWindowWorkspace: workspace, restoredWindowAppPid: 2,
        ))
    }
}
