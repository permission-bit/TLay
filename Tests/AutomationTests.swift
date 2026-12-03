import AppKit
import Foundation

final class FakeWindowBackend: WindowBackend {
    let canDiscoverPaths = false
    var windows: [ManagedWindow] = []
    var activeID: String?
    var zooms: [String: Int] = [:]
    var moves: [String] = []
    var failAfter: Int?
    var focusedID: String?
    var moveFailures = 0
    var moveAttempts = 0
    var scans = 0

    func scan(_ processes: [ManagedProcess]) -> [ManagedWindow] { scans += 1; return windows }
    func move(_ window: ManagedWindow, to frame: CGRect) -> Bool {
        moveAttempts += 1
        if moveFailures > 0 { moveFailures -= 1; return false }
        guard let index = windows.firstIndex(where: { $0.id == window.id }) else { return false }
        let old = windows[index]
        windows[index] = ManagedWindow(id: old.id, app: old.app, pid: old.pid, element: nil, number: old.number,
                                      title: old.title, frame: frame, directory: old.directory)
        moves.append(window.id)
        return true
    }
    func zoomOne(_ window: ManagedWindow) -> Bool {
        guard activeID == window.id, failAfter == nil || zooms[window.id, default: 0] < failAfter! else { return false }
        zooms[window.id, default: 0] += 1
        return true
    }
    func focus(_ window: ManagedWindow) { focusedID = window.id }
    func add(_ id: String, path: String? = nil, x: Double = 30, app: String = "com.apple.Terminal") {
        windows.append(ManagedWindow(id: id, app: app, pid: 1, element: nil, number: nil,
                                     title: id, frame: CGRect(x: x, y: 30, width: 700, height: 500), directory: path))
    }
    func frame(_ id: String) -> CGRect { windows.first { $0.id == id }!.frame }
}

@main
enum AutomationTests {
    static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        precondition(value(), message)
    }

    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TerminalLayoutAutomation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Compile the actual generated AppleScripts against Terminal's dictionary.
        // This catches script errors without opening or closing user windows.
        for count in [2, 4] {
            let frames = (count == 2 ? LayoutPreset.columns : .grid).rectangles(
                in: CGRect(x: 0, y: 30, width: 1400, height: 850), gap: 12)
            let script = QuickTerminalLauncher.openScript(frames: frames, zoomSteps: 0,
                workingDirectory: directory.appendingPathComponent("O'Brien \"quoted\" \\ folder"))
            let source = directory.appendingPathComponent("open-\(count).applescript")
            try Data(script.utf8).write(to: source)
            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compiler.arguments = ["-o", directory.appendingPathComponent("open-\(count).scpt").path, source.path]
            try compiler.run()
            compiler.waitUntilExit()
            check(compiler.terminationStatus == 0, "Generated launch script compiles for \(count) terminals")
        }
        let closeSource = directory.appendingPathComponent("close.applescript")
        try Data(QuickTerminalLauncher.closeScript(numbers: [41, 42]).utf8).write(to: closeSource)
        let closeCompiler = Process()
        closeCompiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        closeCompiler.arguments = ["-o", directory.appendingPathComponent("close.scpt").path, closeSource.path]
        try closeCompiler.run()
        closeCompiler.waitUntilExit()
        check(closeCompiler.terminationStatus == 0, "Undo script compiles against Terminal's dictionary")
        let screen = ScreenGeometry(id: "one", frame: CGRect(x: 0, y: 0, width: 1400, height: 900),
                                    usable: CGRect(x: 0, y: 25, width: 1400, height: 850))
        let backend = FakeWindowBackend()
        let ledger = directory.appendingPathComponent("zoom.json")
        let coordinator = WindowCoordinator(ledgerFile: ledger, backend: backend)
        var preferences = Preferences()
        preferences.completedWelcome = true
        let slots = preferences.preset.rectangles(in: screen.usable, gap: preferences.gap)
        backend.add("A", path: "/work/z")
        let originalA = backend.frame("A")
        backend.activeID = "A"
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["A"] == 4, "New active terminal gets exactly four Bigger Text commands")
        check(backend.frame("A") == slots[0], "A single window already occupies one quarter")
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        let settledMoves = backend.moves.count
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["A"] == 4 && backend.moves.count == settledMoves, "Idle polls must not zoom or move again")

        backend.add("B", path: "/work/z")
        backend.activeID = "B"
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["A"] == 4 && backend.zooms["B"] == 4, "A second window zooms only once")
        check(backend.frame("A") == slots[0] && backend.frame("B") == slots[1], "New windows get consecutive quarters")
        backend.windows.reverse()
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.frame("A") == slots[0], "AX front-to-back order must not reshuffle the layout")

        preferences.automatic = false
        backend.add("C", path: "/work/a")
        backend.activeID = "C"
        let pausedMoves = backend.moves.count
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["C"] == nil && backend.moves.count == pausedMoves, "Pause stops both window and text changes")
        preferences.automatic = true
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["C"] == 4 && backend.frame("C") == slots[2], "Resume handles windows opened while paused")
        backend.windows.removeAll { $0.id == "B" }
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.frame("C") == slots[1], "Closing a window compacts the remaining layout")
        let manual = CGRect(x: 90, y: 200, width: 300, height: 300)
        _ = backend.move(backend.windows.first { $0.id == "C" }!, to: manual)
        let afterDrag = backend.moves.count
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.moves.count == afterDrag && backend.frame("C") == manual, "Manual dragging is respected between topology changes")

        preferences.groupByDirectory = true
        let grouped = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(grouped.windows.map(\.id) == ["C", "A"], "Groups use exact full local paths")
        check(backend.frame("C") == slots[0] && backend.frame("A") == slots[1], "Related path groups occupy adjacent slots")
        backend.add("D")
        backend.activeID = nil
        let pending = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(pending.pendingZoom && backend.zooms["D"] == nil, "Inactive windows wait without stealing focus")
        check(pending.windows.last?.id == "D", "An unknown folder stays explicitly unknown")
        backend.activeID = "D"
        _ = await coordinator.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["D"] == 4, "Pending text size applies when the window becomes active")
        let relaunched = WindowCoordinator(ledgerFile: ledger, backend: backend)
        _ = await relaunched.refresh(processes: [], screens: [screen], preferences: preferences)
        check(backend.zooms["A"] == 4 && backend.zooms["C"] == 4 && backend.zooms["D"] == 4,
              "Persisted progress prevents repeated enlargement after an app restart")
        await coordinator.focus(id: "C")
        check(backend.focusedID == "C", "Folder overview focuses the selected window")
        let restoreFailures = await coordinator.restore()
        check(restoreFailures == 0 && backend.frame("A") == originalA, "Restore returns existing windows to their original positions")

        let partial = FakeWindowBackend()
        partial.add("E")
        partial.activeID = "E"
        partial.failAfter = 2
        let partialLedger = directory.appendingPathComponent("partial.json")
        let retry = WindowCoordinator(ledgerFile: partialLedger, backend: partial)
        let failed = await retry.refresh(processes: [], screens: [screen], preferences: preferences)
        check(failed.pendingZoom && partial.zooms["E"] == 2, "A failed action records only successful text steps")
        partial.failAfter = nil
        _ = await retry.refresh(processes: [], screens: [screen], preferences: preferences)
        check(partial.zooms["E"] == 4, "Retry completes only the remaining two steps")
        let decoded = try JSONDecoder().decode(ZoomLedger.self, from: Data(contentsOf: partialLedger))
        check(decoded.applied["E"] == 4, "Successful steps are journaled")

        let cancelled = FakeWindowBackend()
        cancelled.add("F")
        cancelled.activeID = "F"
        let lease = AutomationLease()
        lease.cancel()
        let cancellation = WindowCoordinator(ledgerFile: directory.appendingPathComponent("cancelled.json"), backend: cancelled)
        _ = await cancellation.refresh(processes: [], screens: [screen], preferences: preferences, lease: lease)
        check(cancelled.moves.isEmpty && cancelled.zooms.isEmpty, "A cancelled in-flight poll cannot change any windows")
        check(cancelled.scans == 0, "A menu-cancelled refresh must not even inspect other applications")

        let overflow = FakeWindowBackend()
        for id in ["1", "2", "3", "4", "5"] { overflow.add(id) }
        let fifthFrame = overflow.frame("5")
        let bounded = WindowCoordinator(ledgerFile: directory.appendingPathComponent("bounded.json"), backend: overflow)
        _ = await bounded.refresh(processes: [], screens: [screen], preferences: Preferences())
        check(overflow.moves.count == 4 && overflow.frame("5") == fifthFrame, "Extra windows stay untouched instead of overlapping quarters")

        let multi = FakeWindowBackend()
        multi.add("left", x: 100)
        multi.add("right", x: 1600)
        let second = ScreenGeometry(id: "two", frame: CGRect(x: 1400, y: 0, width: 1400, height: 900),
                                    usable: CGRect(x: 1400, y: 25, width: 1400, height: 850))
        let multiCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("multi.json"), backend: multi)
        _ = await multiCoordinator.refresh(processes: [], screens: [screen, second], preferences: Preferences())
        check(multi.frame("left") == slots[0] && multi.frame("right").minX > 1400, "Each display has its own four-quarter layout")
        let initializing = FakeWindowBackend()
        initializing.add("initializing")
        initializing.moveFailures = 2
        var noZoom = Preferences()
        noZoom.enlargeText = false
        let delayed = WindowCoordinator(ledgerFile: directory.appendingPathComponent("delayed.json"), backend: initializing)
        for _ in 0..<5 { _ = await delayed.refresh(processes: [], screens: [screen], preferences: noZoom) }
        check(initializing.moveAttempts == 3 && initializing.frame("initializing") == slots[0],
              "A briefly unavailable new window is retried and then left alone")
        let refusing = FakeWindowBackend()
        refusing.add("refusing")
        refusing.moveFailures = 100
        let boundedRetries = WindowCoordinator(ledgerFile: directory.appendingPathComponent("refusing.json"), backend: refusing)
        for _ in 0..<8 { _ = await boundedRetries.refresh(processes: [], screens: [screen], preferences: noZoom) }
        check(refusing.moveAttempts == 4, "A window which permanently rejects resizing is not fought indefinitely")
        let quick = FakeWindowBackend()
        quick.add("old")
        quick.add("newLeft")
        quick.add("newRight")
        for index in quick.windows.indices {
            let w = quick.windows[index]
            quick.windows[index] = ManagedWindow(id: w.id, app: w.app, pid: w.pid, element: nil,
                number: index + 1, title: w.title, frame: w.frame, directory: w.directory)
        }
        let quickCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("quick.json"), backend: quick)
        _ = await quickCoordinator.refresh(processes: [], screens: [screen], preferences: noZoom)
        let oldFrame = quick.frame("old")
        try await quickCoordinator.adoptQuickWindows(numbers: [2, 3], processes: [], zoomSteps: 4)
        var two = Preferences()
        two.preset = .columns
        quick.activeID = "newLeft"
        _ = await quickCoordinator.refresh(processes: [], screens: [screen], preferences: two)
        let halves = LayoutPreset.columns.rectangles(in: screen.usable, gap: two.gap)
        check(quick.frame("newLeft") == halves[0] && quick.frame("newRight") == halves[1],
              "Quick windows take symmetric slots ahead of existing windows")
        check(quick.frame("old") == oldFrame, "Quick launch leaves extra existing windows in place")
        check(quick.zooms["newLeft"] == nil, "Pre-enlarged quick windows are not enlarged again")
        quick.activeID = "newRight"
        _ = await quickCoordinator.refresh(processes: [], screens: [screen], preferences: two)
        check(quick.zooms["newRight"] == nil, "Switching quick window focus does not repeat text sizing")
        let workspace = FakeWindowBackend()
        workspace.add("topLeft")
        workspace.add("topRight")
        workspace.add("safari", app: "com.apple.Safari")
        workspace.add("chrome", app: "com.google.Chrome")
        workspace.add("olderTerminal")
        for index in workspace.windows.indices {
            let old = workspace.windows[index]
            workspace.windows[index] = ManagedWindow(id: old.id, app: old.app, pid: old.pid, element: nil,
                number: index + 1, title: old.title, frame: old.frame, directory: nil)
        }
        let originalSafari = workspace.frame("safari"), originalTerminal = workspace.frame("olderTerminal")
        let workspaceCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("workspace.json"), backend: workspace)
        try await workspaceCoordinator.adoptQuickWindows(numbers: [1, 2], processes: [], zoomSteps: 0, browserAppID: "com.google.Chrome")
        var workspacePreferences = Preferences()
        workspacePreferences.enlargeText = false
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        let below = WorkspaceMode.browserBelow.rectangles(in: screen.usable, gap: 12)
        check(workspace.frame("topLeft") == below[0] && workspace.frame("topRight") == below[1] && workspace.frame("chrome") == below[2],
              "Grid plus two quick terminals keeps the chosen browser across the lower half")
        check(workspace.frame("safari") == originalSafari && workspace.frame("olderTerminal") == originalTerminal,
              "Workspace mode leaves other browsers and extra terminals untouched")
        workspacePreferences.workspaceMode = .browserRight
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        let right = WorkspaceMode.browserRight.rectangles(in: screen.usable, gap: 12)
        check(workspace.frame("topLeft") == right[0] && workspace.frame("topRight") == right[1] && workspace.frame("chrome") == right[2],
              "Changing the workspace mode stacks terminals left and moves the browser right")
        workspacePreferences.workspaceMode = .githubRight
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        check(workspace.frame("topLeft") == right[0] && workspace.frame("topRight") == right[1] && workspace.frame("chrome") == right[2]
              && workspace.frame("safari") == originalSafari && workspace.frame("olderTerminal") == originalTerminal,
              "Additional GitHub layout uses the selected browser right and leaves unrelated windows untouched")
        workspacePreferences.automatic = false
        workspacePreferences.workspaceMode = .browserBelow
        let beforePause = workspace.moves.count
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        check(workspace.moves.count == beforePause, "Pausing also pauses browser workspace changes")
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences, force: true)
        check(workspace.frame("chrome") == below[2], "Manual arrange applies the workspace even while paused")

        workspace.add("oldCode", app: AppTarget.codeID)
        workspace.add("projectCode", app: AppTarget.codeID)
        let oldCodeFrame = workspace.frame("oldCode")
        workspacePreferences.automatic = true
        workspacePreferences.workspaceMode = .codeRight
        try await workspaceCoordinator.adoptQuickWindows(numbers: [1, 2], processes: [], zoomSteps: 0,
            browserAppID: AppTarget.codeID, companionWindowID: "projectCode")
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        check(workspace.frame("topLeft") == right[0] && workspace.frame("topRight") == right[1] && workspace.frame("projectCode") == right[2],
              "VS Code mode stacks the two terminals left and puts the new project editor on the right")
        check(workspace.frame("oldCode") == oldCodeFrame && workspace.frame("chrome") == below[2],
              "VS Code mode preserves existing editor windows and does not substitute a browser")
        let folder = directory.appendingPathComponent("Project with spaces and 'quotes'")
        check(CodeWorkspaceLauncher.arguments(for: folder) == ["--new-window", folder.path],
              "VS Code receives the identical terminal folder as one argument without shell interpretation")
        workspace.windows.removeAll { $0.id == "projectCode" }
        _ = await workspaceCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences)
        check(workspace.frame("oldCode") == oldCodeFrame && workspace.frame("chrome") == below[2],
              "Closing the project editor never moves another editor or substitutes a browser")

        let restored = FakeWindowBackend()
        restored.add("leftTop")
        restored.add("leftBottom")
        restored.add("unrelatedRight", x: 800)
        restored.add("restoredCode", x: 800, app: AppTarget.codeID)
        let untouched = restored.frame("unrelatedRight")
        let restoredCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("restored-code.json"), backend: restored)
        _ = await restoredCoordinator.refresh(processes: [], screens: [screen], preferences: workspacePreferences, force: true)
        check(restored.frame("restoredCode") == right[2] && restored.frame("unrelatedRight") == untouched,
              "After relaunch or permission grant, recover the left terminal pair and place VS Code across the right half")

        let four = FakeWindowBackend()
        for id in ["1", "2", "3", "4"] { four.add(id) }
        four.add("browser", app: "com.apple.Safari")
        let browserBefore = four.frame("browser")
        let fourCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("four-browser.json"), backend: four)
        _ = await fourCoordinator.refresh(processes: [], screens: [screen], preferences: Preferences())
        check(four.frame("4") == slots[3] && four.frame("browser") == browserBefore, "Four terminals retain four quarters rather than reserving a browser half")
        var codeFour = Preferences()
        codeFour.workspaceMode = .codeRight
        _ = four.move(four.windows.first { $0.id == "4" }!, to: CGRect(x: 800, y: 80, width: 300, height: 300))
        _ = await fourCoordinator.refresh(processes: [], screens: [screen], preferences: codeFour, force: true)
        check(four.frame("4") == slots[3], "Code mode must not replace a four-terminal grid with an editor workspace")

        let editorOnly = FakeWindowBackend()
        editorOnly.add("unrelated", x: 800)
        editorOnly.add("editor", x: 800, app: AppTarget.codeID)
        let unrelatedBefore = editorOnly.frame("unrelated")
        let editorCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("editor-only.json"), backend: editorOnly)
        _ = await editorCoordinator.refresh(processes: [], screens: [screen], preferences: codeFour, force: true)
        check(editorOnly.frame("editor") == right[2] && editorOnly.frame("unrelated") == unrelatedBefore,
              "Editor keeps its right-hand slot when project terminals are minimized or unavailable")
        let project = FakeWindowBackend()
        for (id, app) in [("terminal", "com.apple.Terminal"), ("browser", "com.apple.Safari"), ("oldEditor", AppTarget.codeID), ("editor", AppTarget.codeID), ("oldFinder", "com.apple.finder"), ("finder", "com.apple.finder")] { project.add(id, app: app) }
        let terminal = project.windows.first { $0.id == "terminal" }!
        project.windows[0] = ManagedWindow(id: terminal.id, app: terminal.app, pid: terminal.pid, element: nil, number: 42, title: "", frame: terminal.frame, directory: nil)
        let projectCoordinator = WindowCoordinator(ledgerFile: directory.appendingPathComponent("project.json"), backend: project)
        var projectPreferences = Preferences()
        projectPreferences.enlargeText = false
        projectPreferences.workspaceMode = .projectDesk
        let oldEditor = project.frame("oldEditor"), oldFinder = project.frame("oldFinder")
        try await projectCoordinator.adoptQuickWindows(numbers: [42], processes: [], zoomSteps: 0, browserAppID: "com.apple.Safari", projectCompanionIDs: [AppTarget.codeID: "editor", "com.apple.finder": "finder"])
        _ = await projectCoordinator.refresh(processes: [], screens: [screen], preferences: projectPreferences, force: true)
        check(project.frame("terminal") == slots[0] && project.frame("browser") == slots[1] && project.frame("editor") == slots[2] && project.frame("finder") == slots[3], "Project desktop assigns terminal/browser/editor/Finder to fixed quarters")
        check(project.frame("oldEditor") == oldEditor && project.frame("oldFinder") == oldFinder, "Project desktop preserves unrelated editor and Finder windows")
        project.windows.removeAll { $0.id == "editor" }
        _ = await projectCoordinator.refresh(processes: [], screens: [screen], preferences: projectPreferences, force: true)
        check(project.frame("oldEditor") == oldEditor && project.frame("finder") == slots[3], "Closing the project editor never substitutes an unrelated editor or shifts Finder")
        projectPreferences.automatic = false
        let movesBeforePause = project.moves.count
        _ = await projectCoordinator.refresh(processes: [], screens: [screen], preferences: projectPreferences)
        check(project.moves.count == movesBeforePause, "Project desktop obeys paused automation")
        try await projectCoordinator.adoptQuickWindows(numbers: [42], processes: [], zoomSteps: 0, projectCompanionIDs: [AppTarget.codeID: "", "com.apple.finder": "finder"])
        _ = await projectCoordinator.refresh(processes: [], screens: [screen], preferences: projectPreferences, force: true)
        check(project.frame("oldEditor") == oldEditor, "An unavailable new editor never falls back to an unrelated open editor")
        for index in 1...4 {
            let id = "new\(index)"
            project.add(id)
            let last = project.windows.removeLast()
            project.windows.append(ManagedWindow(id: last.id, app: last.app, pid: last.pid, element: nil, number: index, title: "", frame: last.frame, directory: nil))
        }
        let preservedBrowser = project.frame("browser")
        try await projectCoordinator.adoptQuickWindows(numbers: [1, 2, 3, 4], processes: [], zoomSteps: 0)
        _ = await projectCoordinator.refresh(processes: [], screens: [screen], preferences: projectPreferences, force: true)
        check((1...4).allSatisfy { project.frame("new\($0)") == slots[$0 - 1] } && project.frame("browser") == preservedBrowser, "Four-terminal launch still fills four quarters in project mode and preserves companions")
        print("Passed \(checks) automation checks including browser, VS Code, project desktop, preserved windows, pause and four-terminal regression.")
    }
}
