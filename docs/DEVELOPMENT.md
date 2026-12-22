# Developing Heka

Building, testing and contributing. Back to the [README](../README.md).

## Build from source

```sh
git clone git@github.com:lebojo/Heka.git
cd Heka
open Heka.xcodeproj
```

Select the **Heka / My Mac** scheme, then **Run** (⌘R).

Xcode resolves the Swift Package Manager dependencies on first launch:

| Dependency | Version |
| --- | --- |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | 1.99.3 (pinned) |
| [Textual](https://github.com/gonzalezreal/textual) | 0.5.0 (pinned) |

SwiftTerm is pinned to 1.99.3, a preview of its 2.0 API. Heka follows upstream's `MigratingFrom1To2` guide:

- `SharedProcessTerminalView` is a plain `TerminalView` that runs its own `LocalProcess` on the main queue. Its `LocalProcessDelegate` receives the output bytes, feeds the view and passes them on to the phone mirror, `heka terminal wait --idle` and agent activity. Terminal answers produced while that output is parsed (device attributes, cursor reports) go straight to the PTY, so they never count as typing on the Mac.
- Heka never reaches the emulator: it reads copied values (`terminalDimensions`, `terminalInputStateSnapshot()`, `terminalContentSnapshot(region:)`, `visibleRowsText(_:)`). The phone mirror (`TerminalScreen`) is built from a content snapshot, and the modes a snapshot does not carry are tracked by `TerminalMirrorModes`.
- `processTerminated` passes the exit code itself (nil after a signal), not a raw wait status.
- On the phone, `MobileMirrorTerminalView` drops the answers its emulator produces while it replays the Mac's screen, because 2.0 delivers them after `feed` returns.

Kept workarounds: 1.99.3 still does not set close-on-exec on the PTY primary descriptor, so `TerminalSession` sets `FD_CLOEXEC` itself; `terminate()` only sends `SIGTERM`, so closing a terminal still sends `SIGHUP` to the shell and foreground process groups and `SIGKILL` after two seconds; bracketed paste and link opening keep Heka's own filters. Upstream now reaps the child after `terminate()`, resets one ANSI color for OSC 104 to the installed palette and refuses OSC 52 unless the host serves the clipboard, so Heka no longer reaps the shell or registers OSC handlers.

Xcode may ask you to enable the `SwiftTermBuildInfoPlugin` plugin, which generates SwiftTerm's version information.

Command-line build:

```sh
xcodebuild -project Heka.xcodeproj -scheme Heka -configuration Debug \
  -derivedDataPath /tmp/heka-build -skipPackagePluginValidation build CODE_SIGNING_ALLOWED=NO
```

The repository includes a shared **Heka-iOS** scheme and Xcode Cloud build scripts for iOS beta distribution. The **iOS Beta** workflow builds and archives release tags for TestFlight. Its settings and first-run checks are documented in [ci_scripts/README.md](../ci_scripts/README.md).


## Project structure

```
Heka/
├── Heka/
│   ├── MyApp.swift
│   ├── Core/         # Remote channel, security, chat journals and terminal mirror
│   ├── Models/       # Workspace, stores, bridge protocol, inspector models
│   ├── Services/     # Git, heka CLI, bridge, command execution, persistence
│   ├── Platforms/    # macOS and iOS adapters
│   ├── Views/        # One folder per screen (ContentView, WorkspaceSidebar, TerminalDetail, …), one view per file
│   │   └── Components/  # Views shared between screens
│   └── Heka.icon  # Icon Composer icon
├── Tests/            # Unit tests (run.sh) and integration tests (integration.py)
└── Heka.xcodeproj
```

## Panes

A worktree's `layouts` (persisted in `workspace.json`) are trees of `TerminalLayout` (`Heka/Models/TerminalLayout.swift`): `.split(axis, children)` nodes and leaves, a leaf being either `.terminal(id)` (a real terminal of the worktree, in the sidebar, unchanged encoding) or `.pane(LayoutPane)` (a view of the worktree with no terminal behind it, no sidebar row). A `LayoutPane` is an `id` and a `PaneContent` (`.diff`, `.file`, `.unsupported`). It is encoded as `{"id", "kind", "version", "payload"}`; `.unsupported` keeps the kind, version and raw payload of anything this version cannot read (unknown kind, newer version, malformed payload) and writes it back unchanged.

Splitting, dragging, closing and persistence only deal with leaves, so they do not change for a new kind. To add one (the browser pane is the worked example: `BrowserPane`, `BrowserPaneView/`, `Heka/Platforms/macOS/Browser*.swift`):

1. Add a payload struct and a `case` to `PaneContent`, and a `kind` and `version` in `LayoutPane`'s `init(from:)` and `encode(to:)`; add `title`, `systemImage` and `path` in `Heka/Extensions/PaneContent+Presentation.swift`.
2. Add the view to the `switch` of `LayoutPaneView` (`Heka/Views/TerminalDetail/LayoutPaneView/`), which provides the title bar, drag handle, close button, focus and the drop zone. Do the work in `.task` so it stops when the pane is not on screen.
3. Add an entry point that calls `WorkspaceStore.openPane(_:in:)` (it reuses a pane showing the same content), and for drags `WorkspaceStore.beginDragging(_:in:)`; see `PaneTarget` and `OpenInSplitButton`.
4. Extend the tests in `Tests/PaneTests.swift`.

The browser pane keeps WebKit out of everything shared: `WebAddress`, `DesignSelection` and `BrowserFailure` are plain Foundation types (tested by `Tests/BrowserTests.swift`), `BrowserPage` owns the `WKWebView` and creates it only in `show(address:)`, `BrowserPages` is the registry used by the pane view and by `AgentBridge+Browser.swift`. Files named `Browser*.swift` and `DesignSelection*.swift` are excluded from the iOS target.

Rules: a layout holding no terminal is dropped (`Worktree.layouts(removing:)`), the layouts sent to the iPhone and to `heka list` go through `withoutPanes`, the diff and file panes reuse the inspector's preview views (`environment(\.isPaneEmbedded)` hides their Close button and sheet sizing), and `focusedPane` is the focused non-terminal leaf (cleared when a terminal is selected).

## Windows

`WorkspaceStore` holds the shared data. Each workspace window owns a `WindowState` (`Heka/Models/WindowState.swift`): its selection (a `WindowSelection`, shared with the sidebar through the environment, which also carries the sidebar reveal), subagent, resolved `TerminalContext` and focused pane. `store.activeWindow` is the key window (set by `WindowAccessor` on `didBecomeKey`); the store's `selection`, `selectedContext`, `focusedPane` and the actions that select something apply to it, so store code and tests do not change. Views of a window read their own `WindowState` or `WindowSelection` from the environment, never `store.selection`. A fallback `WindowState` keeps the selection when no window is open.

`DisplayOwnership` (pure, tested) decides which window displays which layout (key: the layout's id): the first window showing a layout owns it, `claim` is Show Here, and releasing a layout hands it to the next window waiting for it in opening order. `WindowTerminalDetail` shows `SharedElsewhereView` for the others. Per-window work that must run once (monitors, agent detection) is gated on `WindowState.isLeader`, the first open window, and `store.hasVisibleWindow` (replaces the former app-wide visibility). Windows come from `WindowGroup(for: WindowSeed.self)`.

## Tests

```sh
# Unit tests (compiled with swiftc, no Xcode needed)
./Tests/run.sh

# Integration tests against a Debug app built in /tmp/heka-build
python3 Tests/integration.py

# Companion integration (isolated Mac host, real TCP + PTY; needs Python 3.13+ for TLS-PSK)
python3 Tests/remote-integration.py /tmp/heka-mobile-build/Build/Products/Debug/Heka.app/Contents/MacOS/Heka

# Terminal checkpoints, a real PTY session (output, host answers, exit codes) and a UIKit regression app in a disposable simulator.
# First build macOS and iOS Simulator Debug into these derived-data directories.
bash Tests/run-terminal-mirror.sh /tmp/heka-mobile-build /tmp/heka-ios-build
```

Integration tests launch a Debug instance with temporary state and repositories, never the user's data. Companion integration tests use a dynamically allocated loopback port and verify the fixture path before sending input, so an already-running Mac host is never used. With `Tests/remote-integration.py --hold` (app path before `--hold`), launch a disposable iPhone simulator with `SIMCTL_CHILD_HEKA_TEST_HOST_PORT` set to the printed port, and pass `-remoteHost 127.0.0.1 -remotePairingCode <printed code>` as launch arguments. `HEKA_SIM=<UDID> SERVE_SIM_ROOT=<serve-sim/dist> node Tests/mobile-navigation.cjs` checks project/worktree expansion, terminal navigation and back navigation through real UI taps. They check the real PTY, delegation from a terminal, paths, Git and persistence. Regression tests also cover write failures, save ordering, Observation isolation, stopping a stuck Git hook, partial worktree recovery and local reads during a slow GitHub request.

If the macOS session cannot focus the test window, `HEKA_SKIP_WINDOW_TESTS=1 python3 Tests/integration.py` runs the other scenarios and explicitly reports the skipped keyboard/window tests. Automated captures do not validate the native appearance under Stage Manager; visual inspection still has to be done in a normal window.

## Continuous integration

Every pull request and every push to `main` triggers the [CI](../.github/workflows/ci.yml) workflow on GitHub `xcode-27` runners. The **Build** job lints the views, runs the unit tests, builds the macOS and iOS Simulator Debug apps and runs the terminal mirror tests; the **Release build** job compiles the universal (arm64 and x86_64) macOS Release configuration in parallel. The `main` branch is protected: changes go through a pull request whose **Build** check must pass.

## Contributing

1. Create a branch from `main`.
2. Check the build and `./Tests/run.sh` locally.
3. Open a pull request; it can be merged once CI is green and conversations are resolved.

## Workspaces

A workspace is a `HekaWorkspace` (`environmentID` is fixed at creation) stored in `EnvironmentConfiguration.workspaces`. Its environment's main workspace has the same id as the environment (`isDefault`), which is why `workspaceID ?? environment` needs no migration of projects. Decoding `environments.json` turns former `.local` environments into workspaces on This Mac and adds the missing main workspaces. `EnvironmentStore.executionID(of:)` maps a workspace to its environment. `Project` and `ProjectFolder` carry two ids: `environment` (execution: routing, paths, runtimes, Git) and `workspace` (`workspaceID ?? environment`: sidebar, selection, Work in Progress, `heka`/remote scope). Scoping code uses `.workspace`; routing code keeps `.environment`. `WorkspaceStore.activeWorkspaceID` is the active workspace; `executionID(of:)` maps it to its execution environment (wired from `EnvironmentSynchronization`). The active workspace stays app-wide: the selection is per window, the workspace is not, because the project list, collapsed set, floating terminal and persistence all hang on one active id; windows slide together through `WorkspaceSlide`.

The slide: `SidebarSwipeMonitor` (AppKit local scroll-wheel monitor, installed only with two or more workspaces) locks the axis with `WorkspacePaging.Swipe` and feeds `SidebarPager`, which offsets the current list and the neighbour's real list (`SidebarPages`), then commits once through `environments.activeWorkspaceID` and `store.switchEnvironment`. Each list is identified by its workspace, so the incoming one becomes the current one without being rebuilt. SwiftUI scroll paging was rejected: it would instantiate every workspace's sidebar and nest a horizontal scroll view around the vertical lists.
