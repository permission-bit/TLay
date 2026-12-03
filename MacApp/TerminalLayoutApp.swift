import AppKit
import ApplicationServices
import SwiftUI
import ServiceManagement
import Darwin

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    static var oneShotLayoutModel: LayoutModel?
    private var instanceLock: Int32 = -1
    private var statusMenu: NativeStatusMenu?
    func installMenu(model: LayoutModel, openSettings: @escaping () -> Void) {
        guard statusMenu == nil else { return }
        statusMenu = NativeStatusMenu(model: model, openSettings: openSettings)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--test-code-workspace") || CommandLine.arguments.contains("--test-finder-workspace") {
            Task { @MainActor in
                var report: [String: Any]
                let finder = CommandLine.arguments.contains("--test-finder-workspace")
                do { report = try await finder ? FinderWorkspaceLauncher.testWindow() : CodeWorkspaceLauncher.testNewWindow(mode: CommandLine.arguments.contains("--project-quarter") ? .projectDesk : .codeRight) }
                catch { report = ["passed": false, "error": error.localizedDescription] }
                let file = PreferencesStore.standard.directory.appendingPathComponent(finder ? "finder-launch-test.json" : "code-launch-test.json")
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                    try? data.write(to: file, options: .atomic)
                }
                NSApplication.shared.terminate(nil)
            }
            return
        }
        if let model = Self.oneShotLayoutModel {
            Self.oneShotLayoutModel = nil
            DispatchQueue.main.async { model.applyLayout() }
        }
    }
    func applicationWillFinishLaunching(_ notification: Notification) {
        do {
            let directory = PreferencesStore.standard.directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            instanceLock = open(directory.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR, 0o600)
            if instanceLock >= 0 && flock(instanceLock, LOCK_EX | LOCK_NB) != 0 {
                NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                    .first { $0.processIdentifier != getpid() }?.activate(options: .activateIgnoringOtherApps)
                NSApplication.shared.terminate(nil)
            }
        } catch {
            // The model reports settings-directory errors in the interface.
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window = sender.windows.first(where: { $0.title == "Terminal Layout" }) {
            window.makeKeyAndOrderFront(nil)
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        DirectoryScriptLifecycle.shared.terminate()
        if instanceLock >= 0 { close(instanceLock) }
    }
}

#if !TESTING
@main
struct TerminalLayoutApp: App {
    init() {
        if CommandLine.arguments.contains("--request-window-access") {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            print("Accessibility: \(AXIsProcessTrustedWithOptions(options))")
            exit(0)
        }
        if CommandLine.arguments.contains("--check-window-access") {
            let file = PreferencesStore.standard.directory.appendingPathComponent("window-access.json")
            if let data = try? Data(contentsOf: file),
               let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pid = report["pid"] as? Int, let allowed = report["trusted"] as? Bool,
               NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier == Bundle.main.bundleIdentifier {
                print("GUI Accessibility: \(allowed)")
                exit(allowed ? 0 : 1)
            }
            fputs("No live GUI permission report available. Start Terminal Layout first.\n", stderr)
            exit(2)
        }
        // Explicit integration mode uses the signed app's own TCC identity.
        if CommandLine.arguments.contains("--test-terminals") || CommandLine.arguments.contains("--test-browser-layouts") || CommandLine.arguments.contains("--test-menu") {
            do {
                print("Accessibility: \(AXIsProcessTrusted())")
                if CommandLine.arguments.contains("--test-menu") { try NativeStatusMenu.testInteractions() }
                else if CommandLine.arguments.contains("--test-browser-layouts") { try BrowserWorkspaceLauncher.testLayouts() }
                else { try QuickTerminalLauncher.testTerminals(zoomSteps: CommandLine.arguments.contains("--max-text") ? Preferences.zoomStepRange.upperBound : 0) }
                exit(0)
            } catch {
                fputs("Terminal integration failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        if CommandLine.arguments.contains("--test-code-workspace") || CommandLine.arguments.contains("--test-finder-workspace") {
            _model = StateObject(wrappedValue: LayoutModel(monitoringEnabled: false))
        } else if CommandLine.arguments.contains("--arrange-once") || CommandLine.arguments.contains("--arrange-code-once") {
            let launchModel = LayoutModel()
            if CommandLine.arguments.contains("--arrange-code-once") {
                launchModel.preferences.workspaceMode = .codeRight
                launchModel.preferences.preset = .grid
            }
            _model = StateObject(wrappedValue: launchModel)
            ApplicationDelegate.oneShotLayoutModel = launchModel
        }
    }
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @StateObject private var model = LayoutModel()
    var body: some Scene {
        Window("Terminal Layout", id: "main") {
            NativeMenuContent(delegate: delegate)
                .environmentObject(model)
                .environment(\.locale, Locale(identifier: model.preferences.language))
                .environment(\.layoutDirection, model.preferences.language == "ar" ? .rightToLeft : .leftToRight)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 800, height: 780)
    }
}
#endif

@MainActor
final class LayoutModel: ObservableObject {
    @Published var preferences: Preferences {
        didSet {
            scanLease?.cancel()
            do { try store.save(preferences) }
            catch { statusKey = "error"; detail = error.localizedDescription }
        }
    }
    @Published var showWelcome = false
    @Published var showReset = false
    @Published var trusted = AXIsProcessTrusted()
    @Published var busy = false
    @Published var statusKey = "ready"
    @Published var detail = ""
    @Published var promptInstalled = false
    @Published var canUndo = false
    @Published var quickUndoAvailable = false
    @Published var showOverview = false
    @Published var observedWindows: [ManagedWindow] = []
    @Published var backgroundKey = "autoActive"
    @Published var pendingZoom = false
    @Published var pathAccessIssue = false
    @Published var loginEnabled = false
    private let coordinator: WindowCoordinator
    private let monitoringEnabled: Bool
    private var timer: Timer?
    private var scanning = false
    private var scanLease: AutomationLease?
    private var requestedForce = false
    private var needsPermissionLayout = false
    private var reportedPermission: Bool?
    private var codePlacementRetries = 0
    private let runtimeModelID = UUID().uuidString
    private var layoutRequestCount = 0
    private var forcedScanCount = 0
    private var interactionCount = 0
    private var operationGeneration = 0
    var isInteracting: Bool { interactionCount > 0 }
    func beginInteraction() { interactionCount += 1; scanLease?.cancel() }
    func endInteraction() { interactionCount = max(0, interactionCount - 1) }
    private var quickUndo = QuickLaunchUndo()
    private var quickUndoTimer: Timer?
    private var localEscapeMonitor: Any?
    private var globalEscapeMonitor: Any?
    private var workspaceBrowserAppID: String?
    private let store: PreferencesStore
    private let shellFile: URL

    init(store: PreferencesStore = .standard, shellFile: URL? = nil, monitoringEnabled: Bool = true) {
        self.store = store
        self.monitoringEnabled = monitoringEnabled
        self.coordinator = WindowCoordinator(ledgerFile: store.directory.appendingPathComponent("window-zoom.json"))
        self.shellFile = shellFile ?? PromptConfiguration.shellFile(
            home: FileManager.default.homeDirectoryForCurrentUser,
            environment: ProcessInfo.processInfo.environment)
        do {
            var loaded = try store.load()
            if loaded.safetyRevision < 1 {
                loaded.automatic = false
                loaded.safetyRevision = 1
                try store.save(loaded)
            }
            preferences = loaded
        }
        catch {
            preferences = Preferences()
            statusKey = "error"
            detail = error.localizedDescription
        }
        showWelcome = !preferences.completedWelcome
        refresh()
        // Once the user has completed setup, keep the compact prompt active for
        // every newly opened zsh terminal. Older builds required a second,
        // easy-to-miss button click here.
        if preferences.completedWelcome && (try? PromptConfiguration.read(self.shellFile).contains(PromptConfiguration.block)) != true {
            do {
                try PromptConfiguration.update(file: self.shellFile,
                    backupDirectory: store.directory.appendingPathComponent("Shell Backups"), install: true)
                refresh()
            } catch {
                statusKey = "error"
                detail = error.localizedDescription
            }
        }
        if monitoringEnabled {
            loginEnabled = SMAppService.mainApp.status == .enabled
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    // TCC can change while System Settings is open. Recheck
                    // independently of the welcome screen and current scan.
                    self?.refreshPermissions()
                    self?.updateBackground()
                }
            }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    deinit {
        quickUndoTimer?.invalidate()
        if let monitor = localEscapeMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalEscapeMonitor { NSEvent.removeMonitor(monitor) }
    }

    func t(_ key: String) -> String { Translations.bundled.text(key, language: preferences.language) }
    var isRTL: Bool { preferences.language == "ar" }
    func refresh() {
        refreshPermissions()
        if monitoringEnabled { loginEnabled = SMAppService.mainApp.status == .enabled }
        do {
            let text = try PromptConfiguration.read(shellFile)
            promptInstalled = text.contains(PromptConfiguration.start)
                || text.contains(PromptConfiguration.legacy) || text.contains(PromptConfiguration.earlierLegacy)
        } catch {
            statusKey = "error"; detail = error.localizedDescription
        }
    }
    func refreshPermissions() {
        let wasTrusted = trusted
        trusted = AXIsProcessTrusted()
        if monitoringEnabled && reportedPermission != trusted {
            // Report the GUI process's own identity, not a separately launched
            // diagnostic process that may have a different TCC responsibility.
            let report: [String: Any] = ["trusted": trusted, "pid": getpid(), "app": Bundle.main.bundlePath]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                try? data.write(to: store.directory.appendingPathComponent("window-access.json"), options: .atomic)
            }
            reportedPermission = trusted
        }
        if trusted && !wasTrusted { needsPermissionLayout = true }
        if monitoringEnabled && quickUndo.isAvailable() && trusted && (!wasTrusted || globalEscapeMonitor == nil) {
            if let monitor = globalEscapeMonitor { NSEvent.removeMonitor(monitor) }
            globalEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53, !event.isARepeat,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return }
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Terminal" else { return }
                Task { @MainActor in self?.undoQuickLaunch() }
            }
        }
        backgroundKey = trusted ? (preferences.automatic ? "autoActive" : "autoPaused") : "permissionNeeded"
        if monitoringEnabled && (CommandLine.arguments.contains("--arrange-once") || CommandLine.arguments.contains("--arrange-code-once")) {
            let state: [String: Any] = ["pid": getpid(), "model": runtimeModelID, "busy": busy, "scanning": scanning,
                "interacting": isInteracting, "requestedForce": requestedForce, "pendingLayout": needsPermissionLayout,
                "layoutRequests": layoutRequestCount, "forcedScans": forcedScanCount, "retries": codePlacementRetries,
                "status": statusKey, "mode": preferences.workspaceMode.rawValue, "arguments": CommandLine.arguments]
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
                try? data.write(to: store.directory.appendingPathComponent("runtime-status.json"), options: .atomic)
            }
        }
    }
    func toggle(_ id: String, enabled: Bool) {
        if enabled {
            if !preferences.selectedApps.contains(id) { preferences.selectedApps.append(id) }
        } else {
            preferences.selectedApps.removeAll { $0 == id }
        }
    }
    func openPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        // The TCC database is updated after the settings UI changes. Polling
        // here makes the green status appear without requiring a relaunch.
        for delay in [1.0, 2.5, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.refreshPermissions()
                if self.trusted { self.updateBackground(force: true) }
            }
        }
    }
    func openTerminals(count: Int, workingDirectory: URL) {
        guard !busy, !isInteracting, count == 2 || count == 4 || (count == 1 && preferences.workspaceMode == .projectDesk) else { return }
        guard WorkingDirectoryInput.isDirectory(workingDirectory) else {
            statusKey = "error"
            detail = preferences.language == "de" ? "Der Arbeitsordner existiert nicht." : "The working folder does not exist."
            return
        }
        refreshPermissions()
        guard let primary = NSScreen.screens.first,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        // Install before starting shells so the first prompt already uses the left edge.
        do {
            try PromptConfiguration.update(file: shellFile,
                backupDirectory: store.directory.appendingPathComponent("Shell Backups"), install: true)
            promptInstalled = true
        } catch { statusKey = "error"; detail = error.localizedDescription; return }
        scanLease?.cancel()
        operationGeneration += 1
        busy = true
        statusKey = "arranging"
        detail = ""
        let project = count == 1 && preferences.workspaceMode == .projectDesk
        let withBrowser = count == 2 && ![WorkspaceMode.terminalsOnly, .projectDesk].contains(preferences.workspaceMode) && preferences.preset == .grid
        preferences.preset = project || withBrowser || count == 4 ? .grid : .columns
        if !preferences.selectedApps.contains("com.apple.Terminal") { preferences.selectedApps.append("com.apple.Terminal") }
        let usable = screen.visibleFrame
        let frame = CGRect(x: usable.minX, y: primary.frame.maxY - usable.maxY, width: usable.width, height: usable.height)
        let workspaceFrames = preferences.workspaceMode.rectangles(in: frame, gap: preferences.gap)
        let frames = project ? Array(workspaceFrames.prefix(1)) : withBrowser ? Array(workspaceFrames.prefix(2)) : preferences.preset.rectangles(in: frame, gap: preferences.gap)
        let steps = preferences.enlargeText ? preferences.zoomSteps : 0
        let workspaceMode = preferences.workspaceMode
        let language = preferences.language
        Task {
            var createdNumbers: [Int] = []
            var requestWindowAccess = false
            defer {
                busy = false
                if !createdNumbers.isEmpty { armQuickUndo(numbers: createdNumbers) }
                if requestWindowAccess { DispatchQueue.main.async { self.openPermissions() } }
            }
            do {
                var editorResult: CodeWorkspaceLauncher.Result?
                var browserID: String?
                var companions: [String: String] = [:]
                var warnings: [String] = []
                if project {
                    companions = [AppTarget.codeID: "", "com.apple.finder": ""]
                    let repository = await Task.detached { GitHubRepository.url(in: workingDirectory) }.value
                    do { browserID = try await BrowserWorkspaceLauncher.open(frame: workspaceFrames[1], url: repository) }
                    catch { warnings.append(error.localizedDescription) }
                    do {
                        editorResult = try await CodeWorkspaceLauncher.open(directory: workingDirectory, frame: workspaceFrames[2], language: language)
                        companions[AppTarget.codeID] = editorResult?.windowID ?? ""
                    } catch { warnings.append(error.localizedDescription) }
                    do { companions["com.apple.finder"] = try await FinderWorkspaceLauncher.open(directory: workingDirectory, frame: workspaceFrames[3]) ?? "" }
                    catch { warnings.append(error.localizedDescription) }
                    requestWindowAccess = !trusted
                } else if withBrowser && workspaceMode == .codeRight {
                    editorResult = try await CodeWorkspaceLauncher.open(directory: workingDirectory, frame: workspaceFrames[2], language: language)
                    requestWindowAccess = !trusted
                    browserID = AppTarget.codeID
                } else {
                    let repository = withBrowser && workspaceMode == .githubRight
                        ? await Task.detached { GitHubRepository.url(in: workingDirectory) }.value : nil
                    browserID = withBrowser ? try await BrowserWorkspaceLauncher.open(frame: workspaceFrames[2], url: repository) : nil
                }
                workspaceBrowserAppID = browserID
                let numbers = try await Task.detached {
                    try QuickTerminalLauncher.open(frames: frames, zoomSteps: steps, workingDirectory: workingDirectory)
                }.value
                guard numbers.count == count else { throw NSError(domain: "QuickTerminal", code: 3) }
                createdNumbers = numbers
                let processes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").map {
                    ManagedProcess(id: "com.apple.Terminal", pid: $0.processIdentifier, launched: $0.launchDate?.timeIntervalSince1970 ?? 0)
                }
                try await coordinator.adoptQuickWindows(numbers: numbers, processes: processes, zoomSteps: steps, browserAppID: browserID, companionWindowID: editorResult?.windowID, projectCompanionIDs: companions)
                if let warning = editorResult?.warning { warnings.append(warning) }
                statusKey = warnings.isEmpty ? "arranged" : "partial"
                detail = warnings.joined(separator: "\n")
                busy = false
            } catch {
                statusKey = "error"
                detail = error.localizedDescription
                NSApplication.shared.activate(ignoringOtherApps: true)
                busy = false
            }
        }
    }

    func browseWorkingDirectory(initial: URL, completion: @escaping (URL?) -> Void) {
        beginInteraction()
        NSApplication.shared.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = WorkingDirectoryInput.isDirectory(initial) ? initial : FileManager.default.homeDirectoryForCurrentUser
        panel.title = preferences.language == "de" ? "Arbeitsordner für neue Terminals auswählen" : "Choose a working folder for the new terminals"
        panel.prompt = preferences.language == "de" ? "Ordner verwenden" : "Use folder"
        let finished: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.endInteraction()
            completion(response == .OK ? panel.url : nil)
        }
        if let window = NSApplication.shared.keyWindow { panel.beginSheetModal(for: window, completionHandler: finished) }
        else { panel.begin(completionHandler: finished) }
    }

    private func installEscapeMonitors() {
        localEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, !event.isARepeat,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            return self?.undoQuickLaunch() == true ? nil : event
        }
        refreshPermissions()
    }

    private func armQuickUndo(numbers: [Int]) {
        removeEscapeMonitors()
        quickUndoTimer?.invalidate()
        quickUndo.arm(numbers: numbers)
        quickUndoAvailable = !numbers.isEmpty
        guard quickUndoAvailable else { return }
        if monitoringEnabled { installEscapeMonitors() }
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            Task { @MainActor in
                if let self {
                    self.quickUndoAvailable = self.quickUndo.isAvailable()
                    if !self.quickUndoAvailable { self.removeEscapeMonitors() }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        quickUndoTimer = timer
    }

    private func removeEscapeMonitors() {
        if let monitor = localEscapeMonitor { NSEvent.removeMonitor(monitor); localEscapeMonitor = nil }
        if let monitor = globalEscapeMonitor { NSEvent.removeMonitor(monitor); globalEscapeMonitor = nil }
    }

    @discardableResult func undoQuickLaunch() -> Bool {
        guard quickUndoAvailable, !busy, !isInteracting else { return false }
        let numbers = quickUndo.consume()
        guard !numbers.isEmpty else { quickUndoAvailable = false; removeEscapeMonitors(); return false }
        quickUndoTimer?.invalidate()
        quickUndoAvailable = false
        removeEscapeMonitors()
        scanLease?.cancel()
        operationGeneration += 1
        busy = true
        Task {
            do {
                try await Task.detached { try QuickTerminalLauncher.close(numbers: numbers) }.value
                statusKey = "arranged"
                detail = ""
                busy = false
            } catch {
                statusKey = "error"
                detail = error.localizedDescription
                busy = false
            }
        }
        return true
    }

    func applyLayout() {
        layoutRequestCount += 1
        refreshPermissions()
        updateBackground(force: true)
    }
    func updateBackground(force requested: Bool = false) {
        let force = requested || needsPermissionLayout
        guard !isInteracting && !busy && !quickUndoAvailable else { return }
        if scanning {
            if force { requestedForce = true; statusKey = "arranging" }
            return
        }
        // Always refresh TCC before checking setup state. Previously a failed
        // check during launch could leave the interface stuck forever.
        refreshPermissions()
        guard !busy && !quickUndoAvailable && preferences.completedWelcome else { return }
        guard trusted else { backgroundKey = "permissionNeeded"; if force { statusKey = "permissionNeeded" }; return }
        guard !preferences.selectedApps.isEmpty else { backgroundKey = "noApps"; if force { statusKey = "noApps" }; return }
        var appIDs = preferences.selectedApps
        if preferences.preset == .grid && preferences.workspaceMode != .terminalsOnly {
            let companions = preferences.workspaceMode == .codeRight ? [AppTarget.codeID] : AppTarget.browsers.map(\.id)
            for id in companions where !appIDs.contains(id) { appIDs.append(id) }
            if let id = workspaceBrowserAppID, !appIDs.contains(id) { appIDs.append(id) }
            if preferences.workspaceMode == .projectDesk {
                for id in [AppTarget.codeID, "com.apple.finder"] where !appIDs.contains(id) { appIDs.append(id) }
            }
        }
        let processes = appIDs.flatMap { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).map {
                ManagedProcess(id: id, pid: $0.processIdentifier, launched: $0.launchDate?.timeIntervalSince1970 ?? 0)
            }
        }
        guard let primary = NSScreen.screens.first else { return }
        let screens = NSScreen.screens.map { screen in
            func converted(_ frame: CGRect) -> CGRect {
                CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
            }
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return ScreenGeometry(id: number?.stringValue ?? screen.localizedName, frame: converted(screen.frame),
                                  usable: converted(screen.visibleFrame))
        }
        scanning = true
        if force { forcedScanCount += 1; busy = true; statusKey = "arranging"; detail = "" }
        let options = preferences
        let permissionLayout = needsPermissionLayout
        needsPermissionLayout = false
        let generation = operationGeneration
        let lease = AutomationLease()
        scanLease = lease
        Task {
            if force && options.workspaceMode == .codeRight {
                await Task.detached { CodeWorkspaceLauncher.prepareFocusedWindowForTiling() }.value
            }
            let report = await coordinator.refresh(processes: processes, screens: screens,
                                                  preferences: options, force: force, lease: lease)
            if force && options.workspaceMode == .codeRight {
                let raw = await Task.detached { CodeWorkspaceLauncher.diagnostics() }.value
                let diagnostic: [String: Any] = ["pid": getpid(), "moved": report.moved, "failed": report.failed, "processApps": processes.map(\.id),
                    "apps": report.windows.map(\.app), "code": raw]
                if let data = try? JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: store.directory.appendingPathComponent("code-layout.json"), options: .atomic)
                }
            }
            if lease.isCancelled || generation != operationGeneration {
                if generation == operationGeneration && (permissionLayout || requestedForce) { needsPermissionLayout = true }
                scanning = false
                requestedForce = false
                if force && generation == operationGeneration { busy = false }
                return
            }
            if force && options.workspaceMode == .codeRight {
                let codeReady = report.windows.contains { $0.app == AppTarget.codeID }
                if (!codeReady || report.failed > 0) && codePlacementRetries < 5 {
                    codePlacementRetries += 1
                    needsPermissionLayout = true
                } else if codeReady && report.failed == 0 {
                    codePlacementRetries = 0
                }
            }
            observedWindows = report.windows
            pendingZoom = report.pendingZoom
            pathAccessIssue = report.pathAccessIssue
            canUndo = report.canUndo
            backgroundKey = preferences.automatic ? "autoActive" : "autoPaused"
            if report.failed > 0 {
                statusKey = "partial"
            } else if force {
                statusKey = report.failed > 0 ? "partial" : report.windows.isEmpty ? "noWindows" : "arranged"
            } else if report.moved > 0 {
                statusKey = "arranged"
            }
            if force && options.workspaceMode == .codeRight && !report.windows.contains(where: { $0.app == AppTarget.codeID }) {
                statusKey = needsPermissionLayout ? "arranging" : "partial"
                if !needsPermissionLayout {
                    detail = preferences.language == "de" ? "Kein anordnungsbereites VS-Code-Fenster gefunden. Öffne den Projektordner und versuche es erneut."
                        : "No VS Code window became available for arranging. Open the project folder and retry."
                }
            }
            if let error = report.ledgerError {
                statusKey = "error"
                detail = error
                preferences.automatic = false
                backgroundKey = "autoPaused"
            }
            scanning = false
            if force { busy = false }
            if requestedForce {
                requestedForce = false
                updateBackground(force: true)
            }
        }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginEnabled = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { statusKey = "error"; detail = error.localizedDescription }
    }
    func openMissionControlSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
    func retryDirectories() {
        Task {
            await coordinator.retryDirectories()
            updateBackground()
        }
    }
    func focusWindow(_ id: String) {
        showOverview = false
        Task { await coordinator.focus(id: id) }
    }
    func changePrompt(install: Bool) {
        do {
            try PromptConfiguration.update(file: shellFile,
                backupDirectory: store.directory.appendingPathComponent("Shell Backups"), install: install)
            refresh(); detail = ""
            statusKey = install ? "newTerminal" : "promptRemoved"
        } catch { statusKey = "error"; detail = error.localizedDescription }
    }
    func undoLayout() {
        guard !busy, !isInteracting else { return }
        guard AXIsProcessTrusted() else { statusKey = "permissionNeeded"; return }
        scanLease?.cancel()
        operationGeneration += 1
        preferences.automatic = false
        backgroundKey = "autoPaused"
        busy = true
        Task {
            let failed = await coordinator.restore()
            if failed == 0 { canUndo = false }
            statusKey = failed == 0 ? "restored" : "partial"
            busy = false
        }
    }
    func factoryReset() {
        scanLease?.cancel()
        do {
            if monitoringEnabled && SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
            try PromptConfiguration.update(file: shellFile,
                backupDirectory: store.directory.appendingPathComponent("Shell Backups"), install: false)
            try store.save(Preferences())
        } catch { statusKey = "error"; detail = error.localizedDescription; return }
        preferences = Preferences()
        loginEnabled = false
        promptInstalled = false; statusKey = "resetDone"; detail = ""
        showWelcome = true
    }
}

// Name the property-wrapper type explicitly: newer SDKs also export a State
// macro that is unavailable to the standalone command-line Swift build.
private typealias MenuState<Value> = SwiftUI.State<Value>

struct NativeMenuContent: View {
    let delegate: ApplicationDelegate
    @EnvironmentObject private var model: LayoutModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        ContentView().onAppear {
            delegate.installMenu(model: model) {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }
}

// Use the system menu itself, including its native material, spacing and highlights.
@MainActor
final class NativeStatusMenu: NSObject, NSMenuDelegate {
    static func testInteractions() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TerminalLayout-MenuTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LayoutModel(store: PreferencesStore(directory: root), shellFile: root.appendingPathComponent(".zshrc"), monitoringEnabled: false)
        let fixture = root.appendingPathComponent("MenuTestFolder")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        var launches: [(Int, URL)] = []
        let controller = NativeStatusMenu(model: model, openSettings: {}, openTerminals: { launches.append(($0, $1)) })
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        for cycle in 0..<10 {
            controller.testDeferredActionRan = false
            let cancel = Timer(timeInterval: 0.1, target: controller, selector: #selector(testDeferredAction(_:)), userInfo: nil, repeats: false)
            RunLoop.main.add(cancel, forMode: .common)
            let start = Date()
            controller.menu.popUp(positioning: nil, at: NSPoint(x: 80, y: (NSScreen.main?.frame.maxY ?? 600) - 60), in: nil)
            cancel.invalidate()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            guard !model.isInteracting, Date().timeIntervalSince(start) < 2 else {
                throw NSError(domain: "MenuTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Menu did not close cleanly or release the interaction guard."])
            }
            guard controller.testDeferredActionRan else {
                throw NSError(domain: "MenuTest", code: 5, userInfo: [NSLocalizedDescriptionKey: "Menu action ran before tracking ended, or never ran."])
            }
            for entry in controller.menu.items {
                guard entry.view == nil, entry.submenu?.items.allSatisfy({ $0.view == nil }) ?? true else {
                    throw NSError(domain: "MenuTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "A custom input view remains inside the system menu."])
                }
            }
            let count = [1, 2, 4][cycle % 3]
            model.preferences.workspaceMode = count == 1 ? .projectDesk : .browserBelow
            controller.rebuild()
            guard let submenu = controller.menu.items.compactMap(\.submenu).first(where: { $0.items.contains { $0.action == #selector(enterFolder(_:)) && $0.tag == count } }),
                  let index = submenu.items.firstIndex(where: { $0.action == #selector(enterFolder(_:)) }) else { throw NSError(domain: "MenuTest", code: 3) }
            // Exercise the real Enter-folder menu action, not the window constructor.
            submenu.performActionForItem(at: index)
            let deadline = Date().addingTimeInterval(1)
            while controller.folderWindow == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            guard let panel = controller.folderWindow, panel.window?.isVisible == true, model.isInteracting,
                  panel.terminalCount == count else {
                throw NSError(domain: "MenuTest", code: 4, userInfo: [NSLocalizedDescriptionKey:
                    "Enter folder: controller=\(controller.folderWindow != nil), visible=\(controller.folderWindow?.window?.isVisible == true), interacting=\(model.isInteracting), count=\(controller.folderWindow?.terminalCount ?? -1), expected=\(count), tracking=\(controller.tracking), enabled=\(submenu.items[index].isEnabled)"])
            }
            try panel.testCompletionAndEnter(prefix: root.appendingPathComponent("MenuTestF").path)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            guard launches.count == cycle + 1, launches.last?.0 == count, launches.last?.1.path == fixture.path,
                  !model.isInteracting, controller.folderWindow == nil else {
                throw NSError(domain: "MenuTest", code: 6, userInfo: [NSLocalizedDescriptionKey: "Enter did not launch exactly once with the completed folder and chosen terminal count."])
            }
        }
        print("PASS: 10 real Enter-folder actions for 1/2/4 terminals, live suggestions, click completion, suggestions hidden for exact folders, Enter launches exactly once, interaction guards released.")
    }

    private let model: LayoutModel
    private let openSettings: () -> Void
    private let launchTerminals: @MainActor (Int, URL) -> Void
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var folderInput = ""
    private var folderWindow: FolderLaunchWindowController?
    private var tracking = false
    private var testDeferredActionRan = false
    private var undoItem: NSMenuItem?
    private var german: Bool { model.preferences.language == "de" }

    init(model: LayoutModel, openSettings: @escaping () -> Void, openTerminals: (@MainActor (Int, URL) -> Void)? = nil) {
        self.model = model
        self.openSettings = openSettings
        self.launchTerminals = openTerminals ?? { model.openTerminals(count: $0, workingDirectory: $1) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.split.2x2", accessibilityDescription: "Terminal Layout")
        statusItem.button?.image?.isTemplate = true
        statusItem.menu = menu
        menu.autoenablesItems = false
        menu.delegate = self
        rebuild()
    }

    private func item(_ title: String, action: Selector? = nil, in menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = action != nil
        menu.addItem(item)
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        if !tracking { tracking = true; model.beginInteraction() }
        rebuild()
    }
    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        finishTracking()
    }
    private func finishTracking() {
        guard tracking else { return }
        tracking = false
        model.endInteraction()
    }
    private func afterMenuCloses(_ action: @escaping @MainActor () -> Void) {
        if tracking { menu.cancelTracking() }
        // The default mode resumes only after AppKit's menu-tracking loop
        // has returned. Do not rely on delegate/action notification ordering.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                self?.finishTracking()
                action()
            }
        }
    }
    @objc private func testDeferredAction(_ timer: Timer) {
        afterMenuCloses { [self] in testDeferredActionRan = !tracking && !model.isInteracting }
    }

    private func rebuild() {
        menu.removeAllItems()
        _ = item("Terminal Layout", in: menu)
        _ = item(model.t(model.trusted ? (model.preferences.automatic ? "autoActive" : "autoPaused") : "permissionNeeded"), in: menu)
        menu.addItem(.separator())
        addLaunchMenu(count: 4, title: model.t("newFourTerminals"))
        let twoTitle = model.preferences.preset == .grid && model.preferences.workspaceMode != .terminalsOnly
            ? (german ? "\(model.preferences.workspaceMode.launchTitle) öffnen" : "Open \(model.preferences.workspaceMode.launchTitle)") : model.t("newTwoTerminals")
        addLaunchMenu(count: model.preferences.workspaceMode.terminalCount, title: twoTitle)
        let modes = NSMenu()
        modes.autoenablesItems = false
        for (index, mode) in WorkspaceMode.allCases.enumerated() {
            let choice = item(mode.title(language: model.preferences.language), action: #selector(selectMode(_:)), in: modes)
            choice.tag = index
            choice.state = model.preferences.workspaceMode == mode ? .on : .off
        }
        let modeItem = item(model.preferences.workspaceMode.title(language: model.preferences.language), in: menu)
        modeItem.submenu = modes
        modeItem.isEnabled = !model.busy
        undoItem = item(german ? "Neue Terminals rückgängig · Esc (3 s)" : "Undo new terminals · Esc (3 s)", action: #selector(undo), in: menu)
        undoItem?.isHidden = !model.quickUndoAvailable
        if !model.detail.isEmpty { _ = item(model.detail, in: menu) }
        menu.addItem(.separator())
        _ = item(model.t("settings"), action: #selector(settings), in: menu)
        let automatic = item(model.t("automatic"), action: #selector(toggleAutomatic), in: menu)
        automatic.state = model.preferences.automatic ? .on : .off
        let arrange = item(model.t("arrange"), action: #selector(arrange), in: menu)
        arrange.isEnabled = !model.busy
        _ = item(model.t("folderOverview"), action: #selector(overview), in: menu)
        menu.addItem(.separator())
        let quit = item(model.t("quit"), action: #selector(quit), in: menu)
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = .command
    }

    private func addLaunchMenu(count: Int, title: String) {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let entry = item(title, in: menu)
        entry.isEnabled = !model.busy
        entry.submenu = submenu
        let enter = item(german ? "Ordner eingeben …" : "Enter folder…", action: #selector(enterFolder(_:)), in: submenu)
        enter.tag = count
        _ = item(WorkingDirectoryInput.resolve(folderInput).path, in: submenu)
        let start = item(german ? "\(count) \(count == 1 ? "Terminal" : "Terminals") starten" : "Start \(count) \(count == 1 ? "terminal" : "terminals")", action: #selector(launchFromItem(_:)), in: submenu)
        start.tag = count
        start.isEnabled = WorkingDirectoryInput.isDirectory(WorkingDirectoryInput.resolve(folderInput))
        submenu.addItem(.separator())
        let browse = item(german ? "Finder-Ansicht auswählen …" : "Choose in Finder view…", action: #selector(browse(_:)), in: submenu)
        browse.tag = count
    }

    private func launch(count: Int) {
        let directory = WorkingDirectoryInput.resolve(folderInput)
        guard !model.busy, WorkingDirectoryInput.isDirectory(directory) else { return }
        afterMenuCloses { [launchTerminals] in launchTerminals(count, directory) }
    }
    @objc private func enterFolder(_ sender: NSMenuItem) {
        let count = sender.tag
        let anchor = NSEvent.mouseLocation
        afterMenuCloses { [weak self] in
            guard let self else { return }
            if let controller = self.folderWindow, let window = controller.window, window.isVisible, controller.terminalCount == count {
                window.makeKeyAndOrderFront(nil)
                NSApplication.shared.activate(ignoringOtherApps: true)
                return
            }
            self.folderWindow?.window?.close()
            let controller = FolderLaunchWindowController(model: self.model, count: count, input: self.folderInput, anchor: anchor, onLaunch: self.launchTerminals) { [weak self] value in
                self?.folderInput = value
                self?.folderWindow = nil
            }
            self.folderWindow = controller
            controller.present()
        }
    }
    @objc private func launchFromItem(_ sender: NSMenuItem) { launch(count: sender.tag) }
    @objc private func browse(_ sender: NSMenuItem) {
        let count = sender.tag
        afterMenuCloses { [weak self] in
            guard let self else { return }
            self.model.browseWorkingDirectory(initial: WorkingDirectoryInput.resolve(self.folderInput)) { [weak self] selected in
                guard let self, let selected else { return }
                self.folderInput = selected.path
                self.launch(count: count)
            }
        }
    }
    @objc private func selectMode(_ sender: NSMenuItem) {
        model.preferences.workspaceMode = WorkspaceMode.allCases[sender.tag]
        model.preferences.preset = .grid
    }
    @objc private func settings() { afterMenuCloses(openSettings) }
    @objc private func toggleAutomatic() { model.preferences.automatic.toggle() }
    @objc private func arrange() { afterMenuCloses { [model] in model.applyLayout() } }
    @objc private func overview() {
        afterMenuCloses { [self] in
            openSettings()
            if model.preferences.completedWelcome {
                model.preferences.groupByDirectory = true
                model.showOverview = true
                model.updateBackground()
            }
        }
    }
    @objc private func undo() { afterMenuCloses { [model] in model.undoQuickLaunch() } }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

@MainActor
final class FolderInputPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FolderLaunchWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    func testCompletionAndEnter(prefix: String) throws {
        input.stringValue = prefix
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: input))
        let deadline = Date().addingTimeInterval(1)
        while suggestions.count != 1 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard !suggestionsView.isHidden, let button = suggestionsView.arrangedSubviews.first as? NSButton,
              !start.isEnabled else { throw NSError(domain: "FolderTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Typing did not display the matching folder."]) }
        button.performClick(nil)
        let completionDeadline = Date().addingTimeInterval(1)
        while !suggestionsView.isHidden && Date() < completionDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard suggestionsView.isHidden, start.isEnabled, window?.firstResponder is NSTextView else {
            throw NSError(domain: "FolderTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "Completion did not dismiss suggestions or focus the input."])
        }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window!.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        NSApplication.shared.sendEvent(event)
    }

    private let model: LayoutModel
    private let count: Int
    private let onClose: (String) -> Void
    private let onLaunch: @MainActor (Int, URL) -> Void
    private let anchor: NSPoint?
    private let panelWidth: CGFloat
    var terminalCount: Int { count }
    private let input: NSTextField
    private let pathLabel = NSTextField(wrappingLabelWithString: "")
    private let start = NSButton()
    private let suggestionsView = NSStackView()
    private var suggestions: [URL] = []
    private var completionTask: Task<Void, Never>?
    private var completionGeneration = 0
    private var closed = false
    private var presented = false

    init(model: LayoutModel, count: Int, input value: String, anchor: NSPoint? = nil, onLaunch: @escaping @MainActor (Int, URL) -> Void, onClose: @escaping (String) -> Void) {
        self.model = model
        self.count = count
        self.onClose = onClose
        self.onLaunch = onLaunch
        self.anchor = anchor
        panelWidth = anchor == nil ? 460 : 380
        input = NSTextField(string: value)
        let panel = FolderInputPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 190),
                            styleMask: anchor == nil ? [.titled, .closable] : [.borderless], backing: .buffered, defer: false)
        super.init(window: panel)
        let german = model.preferences.language == "de"
        panel.title = german ? "Arbeitsordner für \(count) Terminals" : "Working folder for \(count) terminals"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        if anchor != nil {
            let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
            glass.material = .menu
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 10
            glass.layer?.masksToBounds = true
            glass.autoresizingMask = [.width, .height]
            panel.contentView = glass
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            input.isBezeled = false
            input.drawsBackground = false
            input.focusRingType = .none
        }
        input.placeholderString = german ? "Ordnername oder Pfad, z. B. TerminalLayout" : "Folder name or path, e.g. TerminalLayout"
        input.delegate = self
        // NSTextField can send its action when editing ends during activation
        // or a focus change. Only an explicit Return command or Start click
        // may launch; opening/focusing the field must never submit it.
        input.target = nil
        input.action = nil
        panel.hidesOnDeactivate = false
        start.title = german ? "Terminals starten" : "Start terminals"
        start.bezelStyle = .rounded
        start.target = self
        start.action = #selector(launch)
        start.keyEquivalent = "\r"
        let browse = NSButton(title: german ? "Finder-Ansicht …" : "Finder view…", target: self, action: #selector(browse))
        let cancel = NSButton(title: model.t("cancel"), target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [browse, cancel, start])
        buttons.orientation = .horizontal
        buttons.spacing = 12
        suggestionsView.orientation = .vertical
        suggestionsView.alignment = .leading
        suggestionsView.spacing = 4
        suggestionsView.isHidden = true
        let stack = NSStackView(views: [input, pathLabel, suggestionsView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor, constant: 20),
            input.widthAnchor.constraint(equalTo: stack.widthAnchor),
            pathLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        updatePath()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        guard !presented else { return }
        presented = true
        model.beginInteraction()
        if let anchor, let window {
            let visible = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.visibleFrame ?? window.frame
            var frame = window.frame
            // Put the editable row exactly where the clicked menu row was.
            frame.origin.x = min(max(visible.minX, anchor.x - 20), visible.maxX - frame.width)
            frame.origin.y = min(max(visible.minY, anchor.y + 34 - frame.height), visible.maxY - frame.height)
            window.setFrame(frame, display: false)
        } else { window?.center() }
        showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(input)
    }
    func controlTextDidChange(_ notification: Notification) { updatePath() }
    private func updatePath() {
        completionTask?.cancel()
        completionGeneration += 1
        let generation = completionGeneration
        let text = input.stringValue
        let directory = WorkingDirectoryInput.resolve(input.stringValue)
        pathLabel.stringValue = directory.path
        start.isEnabled = false
        completionTask = Task { [weak self] in
            let result = await Task.detached {
                (WorkingDirectoryInput.isDirectory(directory), WorkingDirectoryInput.suggestions(text))
            }.value
            guard let self, !Task.isCancelled, generation == self.completionGeneration, !self.closed else { return }
            self.start.isEnabled = !self.model.busy && result.0
            self.suggestions = result.1
            for view in self.suggestionsView.arrangedSubviews { self.suggestionsView.removeArrangedSubview(view); view.removeFromSuperview() }
            for (index, suggestion) in result.1.enumerated() {
                let button = NSButton(title: suggestion.lastPathComponent, target: self, action: #selector(self.acceptSuggestion(_:)))
                button.isBordered = false
                button.alignment = .left
                button.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                button.imagePosition = .imageLeft
                button.tag = index
                self.suggestionsView.addArrangedSubview(button)
            }
            self.suggestionsView.isHidden = result.1.isEmpty
            if let window = self.window {
                let top = window.frame.maxY
                window.setContentSize(NSSize(width: self.panelWidth, height: CGFloat(190 + result.1.count * 28)))
                var frame = window.frame
                frame.origin.y = top - frame.height
                window.setFrame(frame, display: true)
            }
        }
    }
    private func complete(_ directory: URL) {
        input.stringValue = directory.path
        updatePath()
        window?.makeFirstResponder(input)
        input.currentEditor()?.selectedRange = NSRange(location: (input.stringValue as NSString).length, length: 0)
    }
    @objc private func acceptSuggestion(_ sender: NSButton) {
        guard suggestions.indices.contains(sender.tag) else { return }
        complete(suggestions[sender.tag])
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertTab(_:)), let first = suggestions.first {
            complete(first)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let directory = WorkingDirectoryInput.resolve(input.stringValue)
            if WorkingDirectoryInput.isDirectory(directory) { launch() }
            else if suggestions.count == 1 { complete(suggestions[0]) }
            return true
        }
        return false
    }
    @objc private func launch() {
        let directory = WorkingDirectoryInput.resolve(input.stringValue)
        guard !closed, !model.busy, WorkingDirectoryInput.isDirectory(directory) else { return }
        window?.close()
        DispatchQueue.main.async { [onLaunch, count] in onLaunch(count, directory) }
    }
    @objc private func browse() {
        model.browseWorkingDirectory(initial: WorkingDirectoryInput.resolve(input.stringValue)) { [weak self] selected in
            guard let self, let selected else { return }
            self.input.stringValue = selected.path
            self.updatePath()
        }
    }
    @objc private func cancel() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        guard !closed else { return }
        closed = true
        completionTask?.cancel()
        if presented { model.endInteraction() }
        onClose(input.stringValue)
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: LayoutModel
    @Environment(\.scenePhase) private var phase
    @MenuState private var workspaceFolder = ""
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !model.trusted { permissionBanner }
                    workspaceCard
                    automationCard
                    layoutCard
                    appsCard
                    folderCard
                    promptCard
                    resetRow
                }
                .frame(maxWidth: 960)
                .padding(24)
                .frame(maxWidth: .infinity)
                .disabled(model.busy)
            }
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 710, minHeight: 640)
        .sheet(isPresented: $model.showWelcome) { WelcomeView().environmentObject(model) }
        .sheet(isPresented: $model.showOverview) { FolderOverview().environmentObject(model) }
        .alert(model.t("resetTitle"), isPresented: $model.showReset) {
            Button(model.t("cancel"), role: .cancel) {}
            Button(model.t("reset"), role: .destructive) { model.factoryReset() }
        } message: { Text(model.t("resetDetail")) }
        .onChange(of: phase) { value in if value == .active { model.refresh() } }
    }
    private var header: some View {
        HStack(spacing: 14) {
            AppMark(size: 36)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Terminal Layout").font(.title3.weight(.semibold))
                    Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(model.t("tagline")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.applyLayout() } label: {
                Label(model.t("arrange"), systemImage: "rectangle.3.group")
            }
            .disabled(model.busy).keyboardShortcut(.return, modifiers: .command)
            Menu {
                ForEach(Language.all) { language in
                    Button { model.preferences.language = language.id } label: {
                        if language.id == model.preferences.language { Label(language.name, systemImage: "checkmark") }
                        else { Text(language.name) }
                    }
                }
            } label: {
                Label(Language.all.first { $0.id == model.preferences.language }?.name ?? "English", systemImage: "globe")
            }
            .fixedSize()
            .accessibilityLabel(model.t("language"))
        }
        .controlSize(.regular)
        .frame(maxWidth: 960)
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }
    private var permissionBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.raised").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.t("permissionTitle")).font(.headline)
                Text(model.t("permissionDetail")).font(.caption).foregroundStyle(.secondary)
                Text(model.t("permissionExact") + "\n" + Bundle.main.bundlePath)
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(model.preferences.language == "de"
                    ? "Falls bereits aktiviert: App beenden, den alten Eintrag mit − entfernen und diese App mit + erneut hinzufügen. Danach neu starten. Terminalstart benötigt zusätzlich die Freigabe unter Automation → Terminal."
                    : "If already enabled: quit this app, remove its old entry with −, add this exact app with +, then relaunch. Opening terminals also requires Automation → Terminal.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button(model.t("openSettings")) { model.openPermissions() }.buttonStyle(.bordered)
                Button(model.t("recheck")) { model.refreshPermissions(); model.applyLayout() }
                    .buttonStyle(.borderless).font(.caption)
            }
        }
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
    private var layoutCard: some View {
        SettingsCard(title: model.t("layout"), subtitle: model.t("layoutDetail")) {
            HStack(spacing: 12) {
                ForEach(LayoutPreset.allCases, id: \.self) { preset in
                    Button { model.preferences.preset = preset } label: {
                        VStack(spacing: 10) {
                            LayoutPreview(preset: preset, selected: model.preferences.preset == preset).frame(height: 65)
                            Text(model.t(preset.rawValue)).font(.subheadline.weight(.medium))
                        }
                        .padding(12).frame(maxWidth: .infinity)
                        .background(model.preferences.preset == preset ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(model.preferences.preset == preset ? Color.accentColor : Color.primary.opacity(0.08),
                                    lineWidth: model.preferences.preset == preset ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.preferences.preset == preset ? .isSelected : [])
                }
            }
            HStack {
                Text(model.t("gap")).font(.subheadline)
                Slider(value: $model.preferences.gap, in: 0...32, step: 1)
                    .accessibilityLabel(model.t("gap")).frame(maxWidth: 260)
                Spacer()
                Text("\(Int(model.preferences.gap)) pt").monospacedDigit().foregroundStyle(.secondary)
            }.padding(.top, 4)
        }
    }
    private var workspaceCard: some View {
        let german = model.preferences.language == "de"
        let directory = WorkingDirectoryInput.resolve(workspaceFolder)
        let valid = WorkingDirectoryInput.isDirectory(directory)
        return SettingsCard(title: german ? "Arbeitsbereich öffnen" : "Open a workspace",
                            subtitle: german ? "Layout wählen und alle Fenster im gewünschten Projektordner öffnen."
                            : "Choose a layout and open your project in the apps you need.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 275))], spacing: 10) {
                ForEach([WorkspaceMode.browserBelow, .browserRight, .codeRight, .githubRight, .projectDesk, .terminalsOnly], id: \.self) { mode in
                    Button {
                        model.preferences.workspaceMode = mode
                        model.preferences.preset = .grid
                    } label: {
                        HStack(spacing: 12) {
                            WorkspacePreview(mode: mode).frame(width: 76, height: 50)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mode.title(language: model.preferences.language)).font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(mode.detail(language: model.preferences.language)).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: model.preferences.workspaceMode == mode ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.preferences.workspaceMode == mode ? Color.accentColor : Color.secondary)
                        }
                        .padding(12).frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                        .background(model.preferences.workspaceMode == mode ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.preferences.workspaceMode == mode ? Color.accentColor : Color(nsColor: .separatorColor)))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(mode.title(language: model.preferences.language))
                        .accessibilityHint(mode.detail(language: model.preferences.language))
                        .accessibilityAddTraits(model.preferences.workspaceMode == mode ? .isSelected : [])
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(german ? "Projektordner" : "Project folder").font(.subheadline.weight(.medium))
                HStack {
                    TextField(german ? "Ordnername oder Pfad" : "Folder name or path", text: $workspaceFolder)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(german ? "Projektordner" : "Project folder")
                        .onSubmit { if valid && !model.busy { launchWorkspace(directory) } }
                    Button(german ? "Auswählen …" : "Choose…") {
                    model.browseWorkingDirectory(initial: directory) { selected in
                        if let selected { workspaceFolder = selected.path }
                    }
                    }
                }
                Label(valid ? directory.path : (german ? "Dieser Ordner wurde nicht gefunden." : "This folder could not be found."),
                      systemImage: valid ? "folder" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(valid ? Color.secondary : Color.orange)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    .help(directory.path)
            }
            HStack {
                Text(german ? "venv wird automatisch aktiviert, falls vorhanden." : "Activates a virtual environment when available.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { launchWorkspace(directory) } label: {
                    HStack {
                        if model.busy { ProgressView().controlSize(.small) }
                        Text(german ? "Arbeitsbereich öffnen" : "Open workspace")
                        Image(systemName: "arrow.up.forward")
                    }
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!valid || model.busy)
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .help(model.preferences.workspaceMode.launchTitle)
            }
        }
    }
    private func launchWorkspace(_ directory: URL) {
        model.preferences.preset = .grid
        model.openTerminals(count: model.preferences.workspaceMode.terminalCount, workingDirectory: directory)
    }
    private var automationCard: some View {
        SettingsCard(title: model.t("background"), subtitle: model.t("backgroundHint")) {
            Toggle(model.t("automatic"), isOn: $model.preferences.automatic)
                .toggleStyle(.switch).help(model.t("automaticHint"))
            HStack(spacing: 8) {
                Circle().fill(model.trusted && model.preferences.automatic ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(model.t(model.backgroundKey)).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Toggle(model.t("enlargeText"), isOn: $model.preferences.enlargeText).toggleStyle(.switch)
                Stepper(value: $model.preferences.zoomSteps, in: Preferences.zoomStepRange) {
                    Text("\(model.preferences.zoomSteps) × ⌘+").monospacedDigit()
                }
                .fixedSize().disabled(!model.preferences.enlargeText)
                .accessibilityLabel(model.t("enlargeText"))
            }
            Text(model.t("zoomHint")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.pendingZoom {
                Label(model.t("zoomPending"), systemImage: "textformat.size")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Toggle(model.t("openAtLogin"), isOn: Binding(get: { model.loginEnabled }, set: model.setLogin))
                .toggleStyle(.switch).help(model.t("loginHint"))
            Label(model.t("startHint"), systemImage: "lightbulb")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private var folderCard: some View {
        SettingsCard(title: model.t("folders"), subtitle: model.t("folderHint")) {
            Toggle(model.t("groupFolders"), isOn: $model.preferences.groupByDirectory).toggleStyle(.switch)
            HStack {
                Button(model.t("folderOverview")) {
                    model.showOverview = true
                    model.updateBackground()
                }
                .buttonStyle(.bordered).disabled(!model.preferences.groupByDirectory)
                Spacer()
                Button(model.t("missionSettings")) { model.openMissionControlSettings() }
                    .buttonStyle(.borderless)
            }
            Label(model.t("missionHint"), systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.pathAccessIssue {
                Text(model.t("pathAccess")).font(.caption).foregroundStyle(.orange)
                HStack {
                    Button(model.t("openSettings")) { model.openAutomationSettings() }
                    Button(model.t("retry")) { model.retryDirectories() }
                }.controlSize(.small)
            }
        }
    }
    private var appsCard: some View {
        SettingsCard(title: model.t("apps"), subtitle: model.t("appsDetail")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(AppTarget.all) { app in
                    Toggle(isOn: Binding(get: { model.preferences.selectedApps.contains(app.id) },
                                         set: { model.toggle(app.id, enabled: $0) })) {
                        Label(app.name, systemImage: app.symbol).font(.subheadline)
                    }
                    .toggleStyle(.switch).controlSize(.small).padding(12)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
    private var promptCard: some View {
        SettingsCard(title: model.t("prompt"), subtitle: model.t("promptDetail")) {
            HStack {
                Text("❯").foregroundStyle(Color(red: 1, green: 0.37, blue: 0.37))
                Text("ls -la").foregroundStyle(Color(red: 1, green: 0.47, blue: 0.51))
                Spacer()
                Text("TerminalLayout").fontWeight(.semibold).foregroundStyle(Color(red: 1, green: 0.37, blue: 0.37))
            }
            .font(.system(size: 13, design: .monospaced)).padding(16)
            .background(Color(red: 0.039, green: 0.024, blue: 0.031), in: RoundedRectangle(cornerRadius: 10))
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 14) {
                Text(model.t("promptBackup")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(model.t(model.promptInstalled ? "removePrompt" : "installPrompt")) {
                    model.changePrompt(install: !model.promptInstalled)
                }.buttonStyle(.bordered).fixedSize()
            }
            Text(model.t("fontHint")).font(.caption).foregroundStyle(.secondary)
        }
    }
    private var resetRow: some View {
        HStack {
            Label(model.t("privacy"), systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(model.t("reset")) { model.showReset = true }
                .buttonStyle(.borderless).foregroundStyle(.red).font(.caption)
        }.padding(.horizontal, 3)
    }
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: model.statusKey == "error" || model.statusKey == "partial" || !model.trusted ? "exclamationmark.triangle" : model.busy ? "clock" : model.statusKey == "arranged" ? "checkmark.circle" : "info.circle")
                    .foregroundStyle(model.statusKey == "error" ? Color.red : model.statusKey == "partial" || !model.trusted ? Color.orange : Color.secondary)
                Text(model.t(model.statusKey)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently)
                Spacer()
                if model.quickUndoAvailable {
                    Label(model.preferences.language == "de" ? "Neue Terminals rückgängig · Esc (3 s)" : "Undo new terminals · Esc (3 s)", systemImage: "escape")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.canUndo {
                    Button(model.t("undoLayout")) { model.undoLayout() }.disabled(model.busy)
                }
            }
            if !model.detail.isEmpty {
                Text(model.detail).font(.caption).foregroundStyle(model.statusKey == "error" ? Color.red : Color.secondary).textSelection(.enabled)
            }
        }
        .frame(maxWidth: 960)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(maxWidth: .infinity).background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .disabled(model.busy)
    }
}

struct FolderOverview: View {
    @EnvironmentObject private var model: LayoutModel
    private var groups: [(String, [ManagedWindow])] {
        let terminals = model.observedWindows.filter(\.isTerminal)
        let grouped = Dictionary(grouping: terminals) { $0.directory ?? "" }
        return grouped.keys.sorted().map { ($0, grouped[$0]!) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(model.t("folderOverview"), systemImage: "folder").font(.title2.weight(.semibold))
                Spacer()
                Button(model.t("done")) { model.showOverview = false }.keyboardShortcut(.cancelAction)
            }
            Text(model.t("overviewHint")).font(.subheadline).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if groups.isEmpty {
                        Text(model.t(model.trusted ? "noWindows" : "permissionNeeded"))
                            .foregroundStyle(.secondary).padding(.vertical, 30)
                    }
                    ForEach(groups, id: \.0) { path, windows in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(path.isEmpty ? model.t("unknownFolder") : path)
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                            ForEach(windows) { window in
                                Button { model.focusWindow(window.id) } label: {
                                    HStack {
                                        Image(systemName: "terminal")
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(window.title.isEmpty ? "Terminal" : window.title).lineLimit(2)
                                            Text(AppTarget.all.first { $0.id == window.app }?.name ?? window.app)
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.forward")
                                    }
                                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Label(model.t("missionHint"), systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(28).frame(width: 640, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, Locale(identifier: model.preferences.language))
        .environment(\.layoutDirection, model.isRTL ? .rightToLeft : .leftToRight)
    }
}

struct WelcomeView: View {
    @EnvironmentObject private var model: LayoutModel
    var body: some View {
        VStack(spacing: 20) {
            AppMark(size: 70).padding(.top, 12)
            VStack(spacing: 8) {
                Text(model.t("welcome")).font(.system(size: 27, weight: .semibold, design: .rounded))
                Text(model.t("welcomeDetail")).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(model.t("chooseLanguage")).font(.subheadline.weight(.medium))
                Picker(model.t("language"), selection: $model.preferences.language) {
                    ForEach(Language.all) { language in Text(language.name).tag(language.id) }
                }
                .labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
            }
            .padding(18).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
            Button {
                model.preferences.completedWelcome = true
                model.showWelcome = false
            } label: {
                Text(model.t("continue")).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            Text(model.t("privacy")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(36).frame(width: 430)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.blue)
        .environment(\.locale, Locale(identifier: model.preferences.language))
        .environment(\.layoutDirection, model.isRTL ? .rightToLeft : .leftToRight)
        .interactiveDismissDisabled()
    }
}

struct AppMark: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "rectangle.split.2x2").font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(LinearGradient(colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.25))
            .accessibilityHidden(true)
    }
}

struct WorkspacePreview: View {
    let mode: WorkspaceMode
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(Array(mode.rectangles(in: CGRect(origin: .zero, size: proxy.size), gap: 4).enumerated()), id: \.offset) { index, rect in
                    let symbol = mode == .projectDesk ? ["terminal", "globe", "curlybraces", "folder"][index]
                        : (mode != .terminalsOnly && index == 2 ? (mode == .codeRight ? "curlybraces" : "globe") : "terminal")
                    RoundedRectangle(cornerRadius: 4)
                        .fill(symbol == "terminal" ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.14))
                        .overlay { Image(systemName: symbol).font(.system(size: mode == .projectDesk ? 8 : 10, weight: .medium)).foregroundStyle(.primary) }
                        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                }
            }
        }.environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
    }
}

struct LayoutPreview: View {
    let preset: LayoutPreset
    let selected: Bool
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.04))
                ForEach(Array(preset.rectangles(in: CGRect(origin: .zero, size: proxy.size), gap: 4).enumerated()),
                        id: \.offset) { index, rect in
                    RoundedRectangle(cornerRadius: 3)
                        .fill((selected ? Color.accentColor : Color.secondary).opacity(0.55 - Double(index) * 0.08))
                        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            content
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor).opacity(0.45)))
    }
}
