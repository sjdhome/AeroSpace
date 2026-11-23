import AppKit
import Common

struct DumpTreeCommand: Command {
    let args: DumpTreeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        // Query Accessibility API first. The tree is read afterwards without suspension points, so the dump is consistent
        var axInfo: [OpaqueWindowId: WindowAxInfo] = [:]
        let minimizedWindows = macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self)
        for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) + minimizedWindows {
            var info = WindowAxInfo(title: try? await window.getTitle(.nonCancellable))
            if window.isFloating {
                info.size = try? await window.getAxSize(.nonCancellable)
                // Windows of invisible workspaces are hidden in a screen corner. Their position is meaningless
                if window.nodeWorkspace?.isVisible == true {
                    info.topLeft = (try? await window.getAxRect(.nonCancellable))?.topLeftCorner
                }
            }
            axInfo[window.windowId] = info
        }

        let focus = globalFocus
        let dump = TreeDumpDto(
            focusedWindowId: focus.windowOrNil?.windowId,
            focusedWorkspace: focus.workspace.name,
            monitors: globalSortedMonitorInfos.enumerated().map { index, monitor in
                MonitorDto(monitorId: index + 1, monitorName: monitor.name, workspace: monitor.visibleWorkspace.name)
            },
            workspaces: Workspace.all.map { workspace in
                // Don't use Workspace.rootTilingContainer and friends. They create the missing containers,
                // and a dump must not change the tree
                WorkspaceDto(
                    workspace: workspace.name,
                    monitorId: workspace.workspaceMonitorInfo.monitorId_oneBased,
                    workspaceIsVisible: workspace.isVisible,
                    workspaceIsFocused: workspace == focus.workspace,
                    rootContainer: workspace.children.filterIsInstance(of: TilingContainer.self).first
                        .map { containerDto($0, axInfo) },
                    floatingWindows: workspace.windowDtos(in: FloatingWindowsContainer.self, axInfo),
                    macosFullscreenWindows: workspace.windowDtos(in: MacosFullscreenWindowsContainer.self, axInfo),
                    macosHiddenAppWindows: workspace.windowDtos(in: MacosHiddenAppsWindowsContainer.self, axInfo),
                )
            },
            macosMinimizedWindows: macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self)
                .map { windowDto($0, axInfo) },
        )
        return JSONEncoder.aeroSpaceDefault.encodeToString(dump).map { .succ(io.out($0)) }
            ?? .fail(io.err("Failed to encode JSON"))
    }
}

private struct WindowAxInfo {
    var title: String?
    var size: CGSize? = nil
    var topLeft: Point? = nil
}

extension Workspace {
    @MainActor
    fileprivate func windowDtos<T: TreeNode>(in _: T.Type, _ axInfo: [OpaqueWindowId: WindowAxInfo]) -> [WindowDto] {
        children.filterIsInstance(of: T.self)
            .flatMap { $0.children.filterIsInstance(of: Window.self) }
            .map { windowDto($0, axInfo) }
    }
}

@MainActor
private func containerDto(_ container: TilingContainer, _ axInfo: [OpaqueWindowId: WindowAxInfo]) -> ContainerDto {
    ContainerDto(
        layout: container.layout.rawValue,
        orientation: container.orientation == .h ? "h" : "v",
        weight: container.weightInTilingParent,
        mruIndex: container.mruIndex,
        children: container.children.map {
            switch $0.nodeCases {
                case .tilingContainer(let child): .container(containerDto(child, axInfo))
                case .window(let child): .window(windowDto(child, axInfo))
                default: dieT("Tiling container can contain only windows and tiling containers")
            }
        },
    )
}

@MainActor
private func windowDto(_ window: Window, _ axInfo: [OpaqueWindowId: WindowAxInfo]) -> WindowDto {
    let info = axInfo[window.windowId]
    return WindowDto(
        windowId: window.windowId,
        appBundleId: window.app.rawAppBundleId,
        appName: window.app.name,
        appPid: window.app.pid,
        windowTitle: info?.title,
        windowIsFullscreen: window.isFullscreen,
        weight: window.weightInTilingParent,
        mruIndex: window.mruIndex,
        size: info?.size.map { SizeDto(width: $0.width, height: $0.height) },
        topLeft: info?.topLeft.map { PointDto(x: $0.x, y: $0.y) },
    )
}

extension TreeNode {
    /// The weight along the orientation of the parent tiling container. nil for the root container and for
    /// the nodes outside of the tiling tree
    @MainActor
    fileprivate var weightInTilingParent: Double? {
        guard let parent = parent as? TilingContainer else { return nil }
        return Double(getWeight(parent.orientation))
    }

    /// Position among the siblings in the most-recently-used order. 0 is the most recent one.
    /// nil for the root container, because its siblings are not a part of the dump
    fileprivate var mruIndex: Int? {
        guard let parent, !(parent is Workspace) else { return nil }
        return Array(parent._mruChildren).firstIndex(of: self)
    }
}

private struct TreeDumpDto: Encodable {
    let focusedWindowId: OpaqueWindowId?
    let focusedWorkspace: String
    let monitors: [MonitorDto]
    let workspaces: [WorkspaceDto]
    let macosMinimizedWindows: [WindowDto]

    enum CodingKeys: String, CodingKey {
        case focusedWindowId = "focused-window-id"
        case focusedWorkspace = "focused-workspace"
        case monitors
        case workspaces
        case macosMinimizedWindows = "macos-minimized-windows"
    }
}

private struct MonitorDto: Encodable {
    let monitorId: Int
    let monitorName: String
    let workspace: String

    enum CodingKeys: String, CodingKey {
        case monitorId = "monitor-id"
        case monitorName = "monitor-name"
        case workspace
    }
}

private struct WorkspaceDto: Encodable {
    let workspace: String
    let monitorId: Int?
    let workspaceIsVisible: Bool
    let workspaceIsFocused: Bool
    let rootContainer: ContainerDto?
    let floatingWindows: [WindowDto]
    let macosFullscreenWindows: [WindowDto]
    let macosHiddenAppWindows: [WindowDto]

    enum CodingKeys: String, CodingKey {
        case workspace
        case monitorId = "monitor-id"
        case workspaceIsVisible = "workspace-is-visible"
        case workspaceIsFocused = "workspace-is-focused"
        case rootContainer = "root-container"
        case floatingWindows = "floating-windows"
        case macosFullscreenWindows = "macos-fullscreen-windows"
        case macosHiddenAppWindows = "macos-hidden-app-windows"
    }
}

private enum NodeDto: Encodable {
    case container(ContainerDto)
    case window(WindowDto)

    func encode(to encoder: any Encoder) throws {
        switch self {
            case .container(let value): try value.encode(to: encoder)
            case .window(let value): try value.encode(to: encoder)
        }
    }
}

private struct ContainerDto: Encodable {
    let type = "container"
    let layout: String
    let orientation: String
    let weight: Double?
    let mruIndex: Int?
    let children: [NodeDto]

    enum CodingKeys: String, CodingKey {
        case type
        case layout
        case orientation
        case weight
        case mruIndex = "mru-index"
        case children
    }
}

private struct WindowDto: Encodable {
    let type = "window"
    let windowId: OpaqueWindowId
    let appBundleId: String?
    let appName: String?
    let appPid: Int32
    let windowTitle: String?
    let windowIsFullscreen: Bool
    let weight: Double?
    let mruIndex: Int?
    let size: SizeDto?
    let topLeft: PointDto?

    enum CodingKeys: String, CodingKey {
        case type
        case windowId = "window-id"
        case appBundleId = "app-bundle-id"
        case appName = "app-name"
        case appPid = "app-pid"
        case windowTitle = "window-title"
        case windowIsFullscreen = "window-is-fullscreen"
        case weight
        case mruIndex = "mru-index"
        case size
        case topLeft = "top-left"
    }
}

private struct SizeDto: Encodable {
    let width: Double
    let height: Double
}

private struct PointDto: Encodable {
    let x: Double
    let y: Double
}
