import AppKit
import ApplicationServices

struct ManagedProcess {
    let id: String
    let pid: pid_t
    let launched: Double
}
struct ScreenGeometry {
    let id: String
    let frame: CGRect
    let usable: CGRect
}
struct ManagedWindow: Identifiable {
    let id: String
    let app: String
    let pid: pid_t
    let element: AXUIElement?
    let number: Int?
    let title: String
    let frame: CGRect
    var directory: String?
    var isTerminal: Bool { app == "com.apple.Terminal" || app == "com.googlecode.iterm2" }
}
struct AutomationReport {
    var windows: [ManagedWindow] = []
    var moved = 0
    var failed = 0
    var pendingZoom = false
    var canUndo = false
    var pathAccessIssue = false
    var ledgerError: String?
}

final class AutomationLease: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

protocol WindowBackend {
    var canDiscoverPaths: Bool { get }
    func scan(_ processes: [ManagedProcess]) -> [ManagedWindow]
    func move(_ window: ManagedWindow, to frame: CGRect) -> Bool
    func zoomOne(_ window: ManagedWindow) -> Bool
    func focus(_ window: ManagedWindow)
}

struct NativeWindowBackend: WindowBackend {
    var canDiscoverPaths: Bool { true }
    func scan(_ processes: [ManagedProcess]) -> [ManagedWindow] {
        var result: [ManagedWindow] = []
        let cgWindows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for process in processes {
            let app = AXUIElementCreateApplication(process.pid)
            AXUIElementSetMessagingTimeout(app, 0.6)
            guard let windows = WindowManager.attribute(app, kAXWindowsAttribute as CFString) as? [AXUIElement] else { continue }
            for element in windows {
                guard WindowManager.attribute(element, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole,
                      WindowManager.attribute(element, kAXMinimizedAttribute as CFString) as? Bool != true,
                      WindowManager.attribute(element, "AXFullScreen" as CFString) as? Bool != true,
                      let frame = WindowManager.frame(element) else { continue }
                var number = (WindowManager.attribute(element, "AXWindowNumber" as CFString) as? NSNumber)?.intValue
                if number == 0 { number = nil }
                if number == nil {
                    let matching = cgWindows.filter { info in
                        guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == process.pid,
                              (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                              let bounds = info[kCGWindowBounds as String] as? [String: Any],
                              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
                        return abs(rect.minX - frame.minX) < 2 && abs(rect.minY - frame.minY) < 2
                            && abs(rect.width - frame.width) < 2 && abs(rect.height - frame.height) < 2
                    }
                    if matching.count == 1 { number = (matching[0][kCGWindowNumber as String] as? NSNumber)?.intValue }
                }
                // Code does not expose AXWindowNumber. The geometry fallback
                // becomes ambiguous as soon as two editors share a tile, so
                // keep its AX identity stable before and after the move.
                let identity = [AppTarget.codeID, "com.apple.finder"].contains(process.id) ? String(CFHash(element)) : (number.map(String.init) ?? String(CFHash(element)))
                let key = "\(process.id):\(process.pid):\(process.launched):\(identity)"
                let title = WindowManager.attribute(element, kAXTitleAttribute as CFString) as? String ?? ""
                let document = WindowManager.attribute(element, kAXDocumentAttribute as CFString) as? String
                let directory = document.flatMap { value -> String? in
                    guard let url = URL(string: value), url.isFileURL else { return nil }
                    return url.standardizedFileURL.path
                }
                result.append(ManagedWindow(id: key, app: process.id, pid: process.pid, element: element,
                    number: number, title: title, frame: frame, directory: directory))
            }
        }
        return result
    }

    func move(_ window: ManagedWindow, to frame: CGRect) -> Bool {
        guard let element = window.element else { return false }
        guard WindowManager.setFrame(frame, window: element),
              let actual = WindowManager.frame(element) else { return false }
        return abs(actual.width - frame.width) < 24 && abs(actual.height - frame.height) < 24
            && abs(actual.minX - frame.minX) < 24 && abs(actual.minY - frame.minY) < 24
    }

    // Invoke the terminal's own Bigger Text command, once per step. No global key injection.
    func zoomOne(_ window: ManagedWindow) -> Bool {
        // Wait until a stable native ID is available so app restarts cannot reapply a boost.
        guard window.isTerminal, window.number != nil, let element = window.element else { return false }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        guard WindowManager.attribute(app, kAXFrontmostAttribute as CFString) as? Bool == true,
              let focused = WindowManager.attribute(app, kAXFocusedWindowAttribute as CFString),
              CFEqual(focused, element),
              let menuBar = WindowManager.attribute(app, kAXMenuBarAttribute as CFString),
              CFGetTypeID(menuBar) == AXUIElementGetTypeID(),
              let command = biggerCommand(in: menuBar as! AXUIElement, depth: 0) else { return false }
        // Recheck focus after the menu search, in case the user switched windows.
        guard WindowManager.attribute(app, kAXFrontmostAttribute as CFString) as? Bool == true,
              let stillFocused = WindowManager.attribute(app, kAXFocusedWindowAttribute as CFString),
              CFEqual(stillFocused, element) else { return false }
        return AXUIElementPerformAction(command, kAXPressAction as CFString) == .success
    }

    private func biggerCommand(in element: AXUIElement, depth: Int, deadline: Date = Date().addingTimeInterval(0.5)) -> AXUIElement? {
        guard depth < 5, Date() < deadline else { return nil }
        let character = WindowManager.attribute(element, kAXMenuItemCmdCharAttribute as CFString) as? String
        let modifiers = (WindowManager.attribute(element, kAXMenuItemCmdModifiersAttribute as CFString) as? NSNumber)?.intValue ?? 0
        if (character == "+" || character == "="), modifiers & 14 == 0,
           WindowManager.attribute(element, kAXEnabledAttribute as CFString) as? Bool != false {
            return element
        }
        let children = WindowManager.attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] ?? []
        for child in children {
            if Date() >= deadline { break }
            if let found = biggerCommand(in: child, depth: depth + 1, deadline: deadline) { return found }
        }
        return nil
    }

    func focus(_ window: ManagedWindow) {
        guard let element = window.element else { return }
        NSRunningApplication(processIdentifier: window.pid)?.activate(options: .activateIgnoringOtherApps)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }
}

actor WindowCoordinator {
    private let backend: any WindowBackend
    private let ledgerFile: URL
    private var ledger = ZoomLedger()
    private var originals: [String: ManagedWindow] = [:]
    private var current: [ManagedWindow] = []
    private var order: [String: Int] = [:]
    private var quickWindowNumbers: [Int] = []
    private var workspaceBrowserID: String?
    private var workspaceCompanionWindowID: String?
    private var projectCompanionIDs: [String: String] = [:]
    private var nextOrder = 0
    private var lastSignature: [String] = []
    private var lastOptions: String?
    private var settleLayout = false
    private var retries = 0
    private var ledgerFailure: String?
    private var pathDiscovery = DirectoryDiscovery()
    private var pathRefresh = Date.distantPast
    private var cachedPaths: [String: String] = [:]
    private var pathIssue = false
    private var wasGrouping = false
    private var pathTask: Task<Void, Never>?
    private var pathGeneration = 0

    init(ledgerFile: URL, backend: any WindowBackend = NativeWindowBackend()) {
        self.ledgerFile = ledgerFile
        self.backend = backend
        if FileManager.default.fileExists(atPath: ledgerFile.path) {
            do { ledger = try JSONDecoder().decode(ZoomLedger.self, from: Data(contentsOf: ledgerFile)) }
            catch { ledgerFailure = error.localizedDescription }
        }
    }

    func refresh(processes: [ManagedProcess], screens: [ScreenGeometry],
                 preferences: Preferences, force: Bool = false, lease: AutomationLease? = nil) -> AutomationReport {
        var report = AutomationReport()
        guard lease?.isCancelled != true else { return report }
        var windows = backend.scan(processes)
        for window in windows where order[window.id] == nil {
            order[window.id] = nextOrder
            nextOrder += 1
        }
        if preferences.groupByDirectory && backend.canDiscoverPaths {
            if !wasGrouping { pathDiscovery.reset(); pathRefresh = .distantPast }
            let newWindow = windows.contains { $0.isTerminal && cachedPaths[$0.id] == nil }
            if pathTask == nil && (Date().timeIntervalSince(pathRefresh) > 3 || (newWindow && Date().timeIntervalSince(pathRefresh) > 1)) {
                let provider = pathDiscovery
                let input = windows
                let generation = pathGeneration
                pathRefresh = Date()
                // Folder discovery can require a consent dialog. It must never delay layout or text sizing.
                pathTask = Task.detached { [weak self] in
                    var discovery = provider
                    let result = discovery.paths(for: input, processes: processes)
                    await self?.receivePaths(result, provider: discovery, generation: generation)
                }
            }
            for index in windows.indices where windows[index].directory == nil {
                windows[index].directory = cachedPaths[windows[index].id]
            }
        } else if wasGrouping {
            pathGeneration += 1
            pathTask?.cancel()
            pathTask = nil
            cachedPaths = [:]
            pathIssue = false
        }
        wasGrouping = preferences.groupByDirectory
        windows.sort {
            let aQuick = $0.app == "com.apple.Terminal" ? $0.number.flatMap { quickWindowNumbers.firstIndex(of: $0) } : nil
            let bQuick = $1.app == "com.apple.Terminal" ? $1.number.flatMap { quickWindowNumbers.firstIndex(of: $0) } : nil
            if aQuick != nil || bQuick != nil {
                return (aQuick ?? Int.max) < (bQuick ?? Int.max)
            }
            if preferences.groupByDirectory {
                let a = $0.isTerminal ? $0.directory ?? "\u{10FFFF}" : "\u{10FFFF}"
                let b = $1.isTerminal ? $1.directory ?? "\u{10FFFF}" : "\u{10FFFF}"
                if a != b { return a < b }
            }
            return (order[$0.id] ?? 0) < (order[$1.id] ?? 0)
        }
        current = windows
        report.windows = windows
        report.pathAccessIssue = preferences.groupByDirectory && pathIssue

        let active = preferences.automatic || force
        var zoomed = false
        if active && preferences.enlargeText && ledgerFailure == nil {
            for window in windows where window.isTerminal {
                let remaining = ledger.remaining(for: window.id, target: preferences.zoomSteps)
                for _ in 0..<remaining {
                    if lease?.isCancelled == true { break }
                    guard backend.zoomOne(window) else { report.pendingZoom = true; break }
                    ledger.didZoom(window.id)
                    zoomed = true
                    do {
                        try FileManager.default.createDirectory(at: ledgerFile.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        try JSONEncoder().encode(ledger).write(to: ledgerFile, options: .atomic)
                    } catch {
                        ledgerFailure = error.localizedDescription
                        break
                    }
                }
                if ledgerFailure != nil || lease?.isCancelled == true { break }
            }
        }
        report.ledgerError = ledgerFailure
        let signature = windows.map { window in
            "\(window.id)|\(screen(for: window.frame, screens: screens)?.id ?? "")|\(preferences.groupByDirectory ? window.directory ?? "" : "")"
        }
        let options = "\(preferences.preset.rawValue)|\(preferences.workspaceMode.rawValue)|\(preferences.gap)|\(preferences.selectedApps)|\(screens.map { "\($0.id):\($0.usable)" })"
        let changed = signature != lastSignature || options != lastOptions
        if active && lease?.isCancelled != true && (force || zoomed || changed || settleLayout) {
            if changed || force { retries = 3 }
            for display in screens {
                let matching = windows.filter { screen(for: $0.frame, screens: screens)?.id == display.id }
                let terminals = matching.filter(\.isTerminal)
                let quickTerminals = terminals.filter { $0.app == "com.apple.Terminal" && $0.number.map(quickWindowNumbers.contains) == true }
                let leftTerminals = terminals.filter { $0.frame.midX < display.frame.midX }.sorted { $0.frame.minY < $1.frame.minY }
                // Recover the visible left-hand pair after an app relaunch,
                // when the in-memory quick-window IDs are no longer available.
                let recoverCodePair = preferences.workspaceMode == .codeRight && leftTerminals.count == 2
                    && terminals.count < 4 && quickWindowNumbers.count != 4
                let workspaceTerminals = quickTerminals.count == 2 ? quickTerminals : recoverCodePair ? leftTerminals
                    : preferences.workspaceMode == .codeRight && terminals.count != 2 ? [] : terminals
                let browser: ManagedWindow?
                if preferences.workspaceMode == .codeRight {
                    if let id = workspaceCompanionWindowID { browser = matching.first { $0.id == id && $0.app == AppTarget.codeID } }
                    else { browser = matching.first { $0.app == AppTarget.codeID } }
                } else {
                    browser = matching.first { $0.app == workspaceBrowserID && AppTarget.isBrowser($0.app) }
                        ?? matching.first { AppTarget.isBrowser($0.app) }
                }
                let useWorkspace = preferences.preset == .grid && preferences.workspaceMode != .terminalsOnly && preferences.workspaceMode != .projectDesk
                    && (quickTerminals.count == 2 || terminals.count == 2 || recoverCodePair || (preferences.workspaceMode == .codeRight && terminals.count < 2))
                    && (browser != nil || preferences.workspaceMode == .codeRight)
                let frames = useWorkspace ? preferences.workspaceMode.rectangles(in: display.usable, gap: preferences.gap)
                    : preferences.preset.rectangles(in: display.usable, gap: preferences.gap)
                var placements = useWorkspace ? Array(zip(workspaceTerminals.prefix(2), frames.prefix(2))) : Array(zip(matching, frames))
                if useWorkspace, let browser { placements.append((browser, frames[2])) }
                if preferences.workspaceMode == .projectDesk && preferences.preset == .grid && quickWindowNumbers.count != 4 {
                    // A missing/closed companion never shifts another app into its slot.
                    // Known project IDs prevent moving an unrelated editor or Finder window.
                    let projectFrames = preferences.workspaceMode.rectangles(in: display.usable, gap: preferences.gap)
                    let terminal = quickTerminals.first ?? (terminals.count == 1 ? terminals.first : nil)
                    placements = []
                    if let terminal {
                        placements.append((terminal, projectFrames[0]))
                        if let browser { placements.append((browser, projectFrames[1])) }
                        for (app, slot) in [(AppTarget.codeID, 2), ("com.apple.finder", 3)] {
                            let companion = projectCompanionIDs[app].flatMap { id in matching.first { $0.id == id } }
                                ?? (projectCompanionIDs[app] == nil ? matching.first { $0.app == app } : nil)
                            if let companion { placements.append((companion, projectFrames[slot])) }
                        }
                    }
                }
                if preferences.workspaceMode == .projectDesk && preferences.preset == .grid && quickWindowNumbers.count == 4 {
                    placements = Array(zip(quickTerminals, preferences.preset.rectangles(in: display.usable, gap: preferences.gap)))
                }
                for (window, frame) in placements {
                    if lease?.isCancelled == true { break }
                    if originals[window.id] == nil { originals[window.id] = window }
                    let fittedQuickWindow = window.app == "com.apple.Terminal"
                        && window.number.map(quickWindowNumbers.contains) == true
                        && frame.contains(window.frame)
                    if fittedQuickWindow || backend.move(window, to: frame) { report.moved += 1 }
                    else { report.failed += 1 }
                }
            }
            if lease?.isCancelled != true {
                lastSignature = signature
                lastOptions = options
            }
            // A new terminal can still be initializing; retry a bounded number of times.
            settleLayout = zoomed || (report.failed > 0 && retries > 0)
            if report.failed > 0 { retries = max(0, retries - 1) }
        }
        report.canUndo = !originals.isEmpty
        return report
    }

    private func screen(for frame: CGRect, screens: [ScreenGeometry]) -> ScreenGeometry? {
        screens.max { a, b in
            let first = a.frame.intersection(frame)
            let second = b.frame.intersection(frame)
            return (first.isNull ? 0 : first.width * first.height) < (second.isNull ? 0 : second.width * second.height)
        }
    }

    // Record text sizing done by the launcher so polling never enlarges it twice.
    func adoptQuickWindows(numbers: [Int], processes: [ManagedProcess], zoomSteps: Int, browserAppID: String? = nil, companionWindowID: String? = nil, projectCompanionIDs: [String: String] = [:]) throws {
        quickWindowNumbers = numbers
        workspaceBrowserID = browserAppID
        workspaceCompanionWindowID = companionWindowID
        self.projectCompanionIDs = projectCompanionIDs
        for window in backend.scan(processes) where window.app == "com.apple.Terminal" && window.number.map(numbers.contains) == true {
            for _ in 0..<ledger.remaining(for: window.id, target: zoomSteps) { ledger.didZoom(window.id) }
        }
        try FileManager.default.createDirectory(at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ledger).write(to: ledgerFile, options: .atomic)
        lastSignature = []
    }

    func restore() -> Int {
        var failures = 0
        for (id, window) in originals {
            guard current.contains(where: { $0.id == id }) else { originals.removeValue(forKey: id); continue }
            if backend.move(window, to: window.frame) { originals.removeValue(forKey: id) }
            else { failures += 1 }
        }
        lastSignature = []
        settleLayout = false
        return failures
    }

    func focus(id: String) {
        if let window = current.first(where: { $0.id == id }) { backend.focus(window) }
    }
    func retryDirectories() {
        pathGeneration += 1
        pathTask?.cancel()
        pathTask = nil
        pathDiscovery.reset()
        pathRefresh = .distantPast
    }
    private func receivePaths(_ result: DirectoryResult, provider: DirectoryDiscovery, generation: Int) {
        guard generation == pathGeneration else { return }
        pathDiscovery = provider
        cachedPaths = result.paths
        pathIssue = result.accessIssue
        pathTask = nil
    }
}


enum CodeWorkspaceLauncher {
    static func diagnostics() -> [[String: String]] {
        processes().flatMap { process -> [[String: String]] in
            let app = AXUIElementCreateApplication(process.pid)
            AXUIElementSetMessagingTimeout(app, 1)
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            let windows = value as? [AXUIElement] ?? []
            return [["pid": String(process.pid), "windowsError": String(error.rawValue), "windowCount": String(windows.count)]] + windows.map { window in
                ["role": String(describing: WindowManager.attribute(window, kAXRoleAttribute as CFString)),
                 "subrole": String(describing: WindowManager.attribute(window, kAXSubroleAttribute as CFString)),
                 "fullScreen": String(describing: WindowManager.attribute(window, "AXFullScreen" as CFString)),
                 "minimized": String(describing: WindowManager.attribute(window, kAXMinimizedAttribute as CFString)),
                 "frame": String(describing: WindowManager.frame(window))]
            }
        }
    }
    struct Result { var windowID: String?; var warning: String? }
    static func arguments(for directory: URL) -> [String] { ["--new-window", directory.path] }

    // Run through Launch Services so this probe uses the actual GUI's TCC grant.
    // Only the uniquely named disposable project window is ever closed.
    @MainActor static func testNewWindow(mode: WorkspaceMode = .codeRight) async throws -> [String: Any] {
        guard AXIsProcessTrusted(), let screen = NSScreen.screens.first else {
            throw NSError(domain: "CodeWorkspaceTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "GUI Accessibility permission is required."])
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TerminalLayout-CodeTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            for window in rawWindows() where (WindowManager.attribute(window, kAXTitleAttribute as CFString) as? String)?.contains(root.lastPathComponent) == true {
                if let value = WindowManager.attribute(window, kAXCloseButtonAttribute as CFString), CFGetTypeID(value) == AXUIElementGetTypeID() {
                    AXUIElementPerformAction(value as! AXUIElement, kAXPressAction as CFString)
                }
            }
            try? FileManager.default.removeItem(at: root)
        }
        let existing = rawWindows().map { ($0, WindowManager.frame($0), WindowManager.attribute($0, kAXMinimizedAttribute as CFString) as? Bool) }
        let visible = screen.visibleFrame
        let bounds = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        let target = mode.rectangles(in: bounds, gap: 12)[2]
        let result = try await open(directory: root, frame: target, language: "en")
        guard let id = result.windowID, result.warning == nil else {
            throw NSError(domain: "CodeWorkspaceTest", code: 2, userInfo: [NSLocalizedDescriptionKey: result.warning ?? "No new editor window found."])
        }
        // Check after Electron has finished opening, not just during its first AX frame.
        for _ in 0..<4 {
            try await Task.sleep(nanoseconds: 500_000_000)
            let window = await Task.detached { NativeWindowBackend().scan(processes()).first { $0.id == id } }.value
            guard let window, window.title.contains(root.lastPathComponent),
                  abs(window.frame.minX - target.minX) < 2, abs(window.frame.minY - target.minY) < 2,
                  abs(window.frame.width - target.width) < 2, abs(window.frame.height - target.height) < 2 else {
                throw NSError(domain: "CodeWorkspaceTest", code: 3, userInfo: [NSLocalizedDescriptionKey: "New project folder or settled right-hand bounds did not match: \(window.map { "title=\($0.title), frame=\($0.frame), target=\(target)" } ?? "window missing: \(id)")."])
            }
        }
        guard existing.allSatisfy({ WindowManager.frame($0.0) == $0.1 && (WindowManager.attribute($0.0, kAXMinimizedAttribute as CFString) as? Bool) == $0.2 }) else {
            throw NSError(domain: "CodeWorkspaceTest", code: 4, userInfo: [NSLocalizedDescriptionKey: "An existing editor window changed."])
        }
        return ["passed": true, "folderVerified": true, "existingEditorsUnchanged": true, "settledFrame": NSStringFromRect(target)]
    }

    static func prepareFocusedWindowForTiling() {
        guard let process = processes().first else { return }
        let app = AXUIElementCreateApplication(process.pid)
        let value = WindowManager.attribute(app, kAXFocusedWindowAttribute as CFString)
        let focused = value.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        guard let window = focused ?? rawWindows().first else { return }
        if WindowManager.attribute(window, kAXMinimizedAttribute as CFString) as? Bool == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            let restoreDeadline = Date().addingTimeInterval(3)
            while Date() < restoreDeadline && WindowManager.attribute(window, kAXMinimizedAttribute as CFString) as? Bool == true {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        guard WindowManager.attribute(window, "AXFullScreen" as CFString) as? Bool == true else { return }
        AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && WindowManager.attribute(window, "AXFullScreen" as CFString) as? Bool == true {
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    @MainActor static func open(directory: URL, frame: CGRect, language: String) async throws -> Result {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppTarget.codeID) else {
            throw NSError(domain: "CodeWorkspace", code: 1, userInfo: [NSLocalizedDescriptionKey: "Visual Studio Code is not installed."])
        }
        let trusted = AXIsProcessTrusted()
        let before = trusted ? await Task.detached { rawWindows() }.value : []
        let executable = appURL.appendingPathComponent("Contents/Resources/app/bin/code")
        try await Task.detached { try launch(executable: executable, directory: directory) }.value
        guard trusted else {
            return Result(warning: language == "de"
                ? "VS Code öffnet denselben Ordner. Für die Anordnung rechts fehlt die macOS-Freigabe unter Bedienungshilfen."
                : "VS Code opens the same folder. Accessibility permission is required to position it on the right.")
        }
        let deadline = Date().addingTimeInterval(10)
        repeat {
            let result = await Task.detached { () -> Result? in
                // --new-window creates an isolated project window; do not move
                // a previously open editor window belonging to another project.
                guard let element = rawWindows().first(where: { candidate in !before.contains { CFEqual($0, candidate) } }) else { return nil }
                if WindowManager.attribute(element, "AXFullScreen" as CFString) as? Bool == true {
                    AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanFalse)
                    return nil // Wait for macOS to finish leaving the full-screen Space.
                }
                if WindowManager.attribute(element, kAXMinimizedAttribute as CFString) as? Bool == true {
                    AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                    return nil
                }
                guard let window = NativeWindowBackend().scan(processes()).first(where: { $0.element.map { CFEqual($0, element) } == true }) else { return nil }
                guard NativeWindowBackend().move(window, to: frame) else { return nil }
                return Result(windowID: window.id)
            }.value
            if let result { return result }
            try await Task.sleep(nanoseconds: 100_000_000)
        } while Date() < deadline
        return Result(warning: "VS Code opened the folder, but its new window could not yet be positioned. Enable Accessibility and use Arrange windows.")
    }

    private static func processes() -> [ManagedProcess] {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppTarget.codeID).map {
            ManagedProcess(id: AppTarget.codeID, pid: $0.processIdentifier, launched: $0.launchDate?.timeIntervalSince1970 ?? 0)
        }
    }
    private static func rawWindows() -> [AXUIElement] {
        processes().flatMap { process -> [AXUIElement] in
            let app = AXUIElementCreateApplication(process.pid)
            let windows = WindowManager.attribute(app, kAXWindowsAttribute as CFString) as? [AXUIElement] ?? []
            return windows.filter { WindowManager.attribute($0, kAXSubroleAttribute as CFString) as? String == kAXStandardWindowSubrole }
        }
    }
    private static func launch(executable: URL, directory: URL) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments(for: directory)
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        DirectoryScriptLifecycle.shared.track(process)
        defer { DirectoryScriptLifecycle.shared.untrack(process) }
        guard finished.wait(timeout: .now() + 15) == .success else {
            process.terminate()
            throw NSError(domain: "CodeWorkspace", code: 2, userInfo: [NSLocalizedDescriptionKey: "Opening VS Code timed out."])
        }
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "CodeWorkspace", code: 3, userInfo: [NSLocalizedDescriptionKey: String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)])
        }
    }
}

enum FinderWorkspaceLauncher {
    @MainActor static func open(directory: URL, frame: CGRect) async throws -> String? {
        // Match “open .” through Launch Services; no extra Finder Automation grant.
        guard NSWorkspace.shared.open(directory) else {
            throw NSError(domain: "FinderWorkspace", code: 1, userInfo: [NSLocalizedDescriptionKey: "The folder could not be opened in Finder."])
        }
        guard AXIsProcessTrusted() else { return nil }
        let deadline = Date().addingTimeInterval(5)
        repeat {
            let result = await Task.detached { () -> String? in
                let processes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").map {
                    ManagedProcess(id: "com.apple.finder", pid: $0.processIdentifier, launched: $0.launchDate?.timeIntervalSince1970 ?? 0)
                }
                let windows = NativeWindowBackend().scan(processes)
                // Never resize an unrelated Finder window while the requested folder opens.
                guard let window = windows.first(where: { window in
                    if let document = window.directory {
                        return URL(fileURLWithPath: document).resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path
                    }
                    return window.title == directory.lastPathComponent
                }), NativeWindowBackend().move(window, to: frame) else { return nil }
                return window.id
            }.value
            if let result { return result }
            try await Task.sleep(nanoseconds: 100_000_000)
        } while Date() < deadline
        throw NSError(domain: "FinderWorkspace", code: 2, userInfo: [NSLocalizedDescriptionKey: "Finder opened the folder but its window could not be positioned."])
    }

    @MainActor static func testWindow() async throws -> [String: Any] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Finder Test O'Brien \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        guard AXIsProcessTrusted(), let screen = NSScreen.screens.first else { throw NSError(domain: "FinderWorkspaceTest", code: 1) }
        let v = screen.visibleFrame
        let bounds = CGRect(x: v.minX, y: screen.frame.maxY - v.maxY, width: v.width, height: v.height)
        let target = WorkspaceMode.projectDesk.rectangles(in: bounds, gap: 12)[3]
        guard let id = try await open(directory: directory, frame: target) else { throw NSError(domain: "FinderWorkspaceTest", code: 2) }
        let processes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").map {
            ManagedProcess(id: "com.apple.finder", pid: $0.processIdentifier, launched: $0.launchDate?.timeIntervalSince1970 ?? 0)
        }
        guard let window = NativeWindowBackend().scan(processes).first(where: { $0.id == id }), let element = window.element else { throw NSError(domain: "FinderWorkspaceTest", code: 3) }
        defer {
            if let button = WindowManager.attribute(element, kAXCloseButtonAttribute as CFString), CFGetTypeID(button) == AXUIElementGetTypeID() {
                AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
            }
        }
        guard window.title == directory.lastPathComponent, abs(window.frame.minX - target.minX) < 24,
              abs(window.frame.minY - target.minY) < 24, abs(window.frame.width - target.width) < 24,
              abs(window.frame.height - target.height) < 24 else { throw NSError(domain: "FinderWorkspaceTest", code: 4) }
        return ["passed": true, "folderVerified": true, "frame": NSStringFromRect(window.frame)]
    }
}

enum BrowserWorkspaceLauncher {
    static func testLayouts() throws {
        guard let screen = NSScreen.screens.first else { throw NSError(domain: "BrowserWorkspaceTest", code: 1) }
        let visible = screen.visibleFrame
        let bounds = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        for mode in [WorkspaceMode.browserBelow, .browserRight, .githubRight] {
            let frame = mode.rectangles(in: bounds, gap: 12)[2]
            let url = mode == .githubRight ? URL(string: "https://github.com/octocat/Hello-World") : nil
            let placement = script(id: "com.apple.Safari", frame: frame, url: url)
                .replacingOccurrences(of: "var win = app.windows[0];", with: "var win = app.windows.byId(testWindowID);")
            let test = """
            var browser = Application('com.apple.Safari');
            browser.launch();
            browser.Document().make();
            var testWindowID = browser.windows[0].id();
            var originalTabURL = browser.windows[0].tabs[0].url();
            try {
                \(placement)
                if (\(mode == .githubRight)) {
                    var testWindow = browser.windows.byId(testWindowID);
                    if (testWindow.tabs().length !== 2 || testWindow.currentTab().url() !== 'https://github.com/octocat/Hello-World' || testWindow.tabs[0].url() !== originalTabURL)
                        throw new Error('GitHub tab or preserved original tab did not match.');
                }
            } finally {
                browser.windows.byId(testWindowID).close();
            }
            """
            try runScript(id: "com.apple.Safari", frame: frame, source: test)
            print("PASS: \(mode.rawValue), Safari bounds\(url == nil ? "" : ", GitHub tab and preserved original tab") verified using a disposable test window.")
        }
    }

    @MainActor static func open(frame: CGRect, url: URL? = nil) async throws -> String {
        let workspace = NSWorkspace.shared
        let defaultURL = workspace.urlForApplication(toOpen: URL(string: "https://example.com")!)
        let defaultID = defaultURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
        let running = AppTarget.browsers.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty }
        let id = running.first(where: { $0.id == defaultID })?.id ?? running.first?.id ?? defaultID ?? "com.apple.Safari"
        let scriptable = id == "com.apple.Safari" || ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "org.chromium.Chromium"].contains(id)
        if scriptable {
            try await Task.detached { try runScript(id: id, frame: frame, url: url) }.value
            return id
        }
        guard AXIsProcessTrusted() else {
            throw NSError(domain: "BrowserWorkspace", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Enable Accessibility for Terminal Layout to arrange this browser. Safari and Chromium browsers can also use Automation permission."])
        }
        guard let appURL = workspace.urlForApplication(withBundleIdentifier: id) else {
            throw NSError(domain: "BrowserWorkspace", code: 2, userInfo: [NSLocalizedDescriptionKey: "The browser application could not be found."])
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        let app = try await workspace.openApplication(at: appURL, configuration: configuration)
        let process = ManagedProcess(id: id, pid: app.processIdentifier, launched: app.launchDate?.timeIntervalSince1970 ?? 0)
        let needsWindow = await Task.detached {
            if !NativeWindowBackend().scan([process]).isEmpty { return false }
            let element = AXUIElementCreateApplication(process.pid)
            let windows = WindowManager.attribute(element, kAXWindowsAttribute as CFString) as? [AXUIElement] ?? []
            if let minimized = windows.first(where: { WindowManager.attribute($0, kAXMinimizedAttribute as CFString) as? Bool == true }) {
                AXUIElementSetAttributeValue(minimized, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                return false
            }
            return windows.isEmpty
        }.value
        if url != nil || needsWindow {
            _ = try await workspace.open([url ?? URL(string: "about:blank")!], withApplicationAt: appURL, configuration: configuration)
        }
        let deadline = Date().addingTimeInterval(5)
        for _ in 0..<30 {
            let placed = await Task.detached { () -> Bool? in
                guard let window = NativeWindowBackend().scan([process]).first else { return nil }
                return NativeWindowBackend().move(window, to: frame)
            }.value
            if let placed {
                guard placed else {
                    throw NSError(domain: "BrowserWorkspace", code: 3, userInfo: [NSLocalizedDescriptionKey: "The browser could not fit the requested half-screen layout."])
                }
                return id
            }
            if Date() >= deadline { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NSError(domain: "BrowserWorkspace", code: 4, userInfo: [NSLocalizedDescriptionKey: "No browser window became available. Open a browser window and retry."])
    }

    static func script(id: String, frame: CGRect, url: URL? = nil) -> String {
        let encodedID = String(data: try! JSONEncoder().encode(id), encoding: .utf8)!
        let navigation = url.map { target in
            let encodedURL = String(data: try! JSONEncoder().encode(target.absoluteString), encoding: .utf8)!
            return """
            win.tabs.push(app.Tab({url: \(encodedURL)}));
            if (\(encodedID) === 'com.apple.Safari') win.currentTab = win.tabs[win.tabs().length - 1];
            else win.activeTabIndex = win.tabs().length;
            """
        } ?? ""
        return """
        var app = Application(\(encodedID));
        app.launch();
        if (app.windows().length === 0) {
            if (\(encodedID) === 'com.apple.Safari') app.Document().make();
            else app.Window().make();
        }
        var win = app.windows[0];
        \(navigation)
        if (\(encodedID) === 'com.apple.Safari') win.miniaturized = false;
        else win.minimized = false;
        win.bounds = {x:\(Int(ceil(frame.minX))), y:\(Int(ceil(frame.minY))), width:\(Int(floor(frame.width))), height:\(Int(floor(frame.height)))};
        var actual = win.bounds();
        if (Math.abs(actual.x - \(frame.minX)) > 24 || Math.abs(actual.y - \(frame.minY)) > 24 ||
            Math.abs(actual.width - \(frame.width)) > 24 || Math.abs(actual.height - \(frame.height)) > 24)
            throw new Error('Browser window cannot fit the requested layout. Check its minimum size or full-screen state.');
        app.activate();
        """
    }

    private static func runScript(id: String, frame: CGRect, url: URL? = nil, source: String? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", source ?? script(id: id, frame: frame, url: url)]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        DirectoryScriptLifecycle.shared.track(process)
        defer { DirectoryScriptLifecycle.shared.untrack(process) }
        guard finished.wait(timeout: .now() + 45) == .success else {
            process.terminate()
            throw NSError(domain: "BrowserWorkspace", code: 5, userInfo: [NSLocalizedDescriptionKey: "Browser automation timed out. Check Privacy & Security → Automation."])
        }
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "BrowserWorkspace", code: 6, userInfo: [NSLocalizedDescriptionKey: "Allow Terminal Layout to control your browser in Privacy & Security → Automation.\n" + detail])
        }
    }
}

// Run away from the UI thread; no commands are typed into existing sessions.
enum QuickTerminalLauncher {
    // Opt-in end-to-end check invoked from the signed app with --test-terminals.
    // Only the windows returned by this test's launcher calls are closed.
    static func testTerminals(zoomSteps: Int = 0) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Cyber O'Brien \(UUID().uuidString.prefix(8))")
        let environment = root.appendingPathComponent(".venv")
        try FileManager.default.createDirectory(at: environment.appendingPathComponent("bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let activation = """
        export VIRTUAL_ENV=\(VirtualEnvironmentActivation.shellQuote(environment.path))
        if [ -z "${VIRTUAL_ENV_DISABLE_PROMPT-}" ]; then PROMPT="(venv) $PROMPT"; fi
        printf '%s\\n%s\\n' "$PWD" "$VIRTUAL_ENV" > \(VirtualEnvironmentActivation.shellQuote(root.path))/report-$$
        """
        try Data(activation.utf8).write(to: environment.appendingPathComponent("bin/activate"))
        guard let screen = NSScreen.screens.first else { throw NSError(domain: "TerminalTest", code: 1) }
        let usable = screen.visibleFrame
        let rect = CGRect(x: usable.minX, y: screen.frame.maxY - usable.maxY, width: usable.width, height: usable.height)
        let savedProfile = try testStyle(window: nil)
        for count in [1, 2, 4] {
            let existingReports = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("report-") }
            let frames = Array((count == 2 ? LayoutPreset.columns : .grid).rectangles(in: rect, gap: 12).prefix(count))
            let numbers = try open(frames: frames, zoomSteps: zoomSteps, workingDirectory: root)
            do {
                let deadline = Date().addingTimeInterval(5)
                var reports: [String] = []
                repeat {
                    reports = try FileManager.default.contentsOfDirectory(atPath: root.path).filter {
                        $0.hasPrefix("report-") && !existingReports.contains($0)
                    }
                    if reports.count == count { break }
                    Thread.sleep(forTimeInterval: 0.1)
                } while Date() < deadline
                guard numbers.count == count, reports.count == count else {
                    throw NSError(domain: "TerminalTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing shell activation reports for \(count) windows."])
                }
                for report in reports {
                    let lines = try String(contentsOf: root.appendingPathComponent(report), encoding: .utf8).split(separator: "\n").map(String.init)
                    guard lines.count == 2,
                          URL(fileURLWithPath: lines[0]).resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path,
                          lines[1] == environment.path else {
                        throw NSError(domain: "TerminalTest", code: 3, userInfo: [NSLocalizedDescriptionKey: "Working directory or virtual environment mismatch: \(lines)"])
                    }
                }
                for number in numbers {
                    let style = try testStyle(window: number).split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    let expected = [2570, 1542, 2056, 65535, 30840, 33410, 65535, 45232, 47288, 65535, 15163, 21845]
                    let baseSize = Int(savedProfile.split(separator: ",").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
                    guard style.count == 14, zip(style.prefix(12), expected).allSatisfy({ abs((Int($0.0) ?? -100) - $0.1) <= 2 }), style[12].contains("Menlo"), Int(style[13]) == baseSize + zoomSteps * 2,
                          try testStyle(window: nil) == savedProfile else {
                        throw NSError(domain: "TerminalTest", code: 7, userInfo: [NSLocalizedDescriptionKey: "Cyber palette mismatch or saved default profile changed."])
                    }
                    var visible = ""
                    let promptDeadline = Date().addingTimeInterval(3)
                    repeat {
                        visible = try testContents(window: number).trimmingCharacters(in: .whitespacesAndNewlines)
                        if visible.hasPrefix("❯") { break }
                        Thread.sleep(forTimeInterval: 0.1)
                    } while Date() < promptDeadline
                    guard visible.hasPrefix("❯"), visible.contains(root.lastPathComponent.suffix(8)), !visible.contains(NSUserName() + "@"), !visible.contains("Last login:"), !visible.contains("source "),
                          !visible.contains("cd --"), !visible.contains("(venv)"), !visible.contains("\n") else {
                        throw NSError(domain: "TerminalTest", code: 4, userInfo: [NSLocalizedDescriptionKey: "Expected only a single clean prompt, got: \(visible)"])
                    }
                }
            } catch {
                try? close(numbers: numbers)
                throw error
            }
            try close(numbers: numbers)
            print("PASS: \(count) terminals, \(zoomSteps) text steps, red cyber palette, dark background, Menlo, saved default unchanged, folder-only prompt, .venv active, targeted close.")
        }
    }

    private static func testStyle(window: Int?) throws -> String {
        let target = window.map { "selected tab of window id \($0)" } ?? "default settings"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application \"/System/Applications/Utilities/Terminal.app\"\nset t to \(target)\nget {background color of t, normal text color of t, bold text color of t, cursor color of t, font name of t, font size of t}\nend tell"]
        let output = Pipe()
        process.standardOutput = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + 5) == .success else { process.terminate(); throw NSError(domain: "TerminalTest", code: 8) }
        guard process.terminationStatus == 0 else { throw NSError(domain: "TerminalTest", code: 9) }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func testContents(window number: Int) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application \"/System/Applications/Utilities/Terminal.app\" to get contents of selected tab of window id \(number)"]
        let output = Pipe()
        process.standardOutput = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + 5) == .success else {
            process.terminate()
            throw NSError(domain: "TerminalTest", code: 5)
        }
        guard process.terminationStatus == 0 else { throw NSError(domain: "TerminalTest", code: 6) }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    private static func appleScriptString(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func openScript(frames: [CGRect], zoomSteps: Int, workingDirectory: URL) -> String {
        let placements = frames.map { rect in
            "{\(Int(ceil(rect.minX))), \(Int(ceil(rect.minY))), \(Int(floor(rect.maxX))), \(Int(floor(rect.maxY)))}"
        }.joined(separator: ", ")
        let startupCommand = appleScriptString(PromptConfiguration.cleanStartupCommand(for: workingDirectory))
        return """
        tell application "/System/Applications/Utilities/Terminal.app"
            launch
            set placements to {\(placements)}
            set createdWindows to {}
            set createdIDs to {}
            try
            repeat with placement in placements
                set newTab to do script ""
                set newWindow to window id (id of front window)
                set end of createdWindows to newWindow
                set end of createdIDs to id of newWindow
                -- Per-tab working settings: leave saved/default profiles and other windows alone.
                set background color of newTab to {2570, 1542, 2056}
                set normal text color of newTab to {65535, 30840, 33410}
                set bold text color of newTab to {65535, 45232, 47288}
                set cursor color of newTab to {65535, 15163, 21845}
                set font name of newTab to "Menlo"
                set font size of newTab to (font size of newTab) + \(max(Preferences.zoomStepRange.lowerBound, min(Preferences.zoomStepRange.upperBound, zoomSteps)) * 2)
                set targetBounds to contents of placement
                set bounds of newWindow to targetBounds
                -- Terminal fits whole character cells. Shrink any outward rounding.
                repeat 12 times
                    set actualBounds to bounds of newWindow
                    set tooWide to item 3 of actualBounds > item 3 of targetBounds
                    set tooTall to item 4 of actualBounds > item 4 of targetBounds
                    if not tooWide and not tooTall then exit repeat
                    if tooWide then set number of columns of newTab to (number of columns of newTab) - 1
                    if tooTall then set number of rows of newTab to (number of rows of newTab) - 1
                end repeat
                if tooWide or tooTall then error "Terminal window cannot fit on this display. Reduce its profile font size."
                do script \(startupCommand) in newTab

            end repeat
            on error errorMessage number errorNumber
                repeat with createdID in createdIDs
                    try
                        close window id (contents of createdID)
                    end try
                end repeat
                error errorMessage number errorNumber
            end try
            activate
            repeat with newWindow in createdWindows
                set index of newWindow to 1
            end repeat
            set index of item 1 of createdWindows to 1
        end tell
        set AppleScript's text item delimiters to ","
        return createdIDs as text
        """
    }

    static func open(frames: [CGRect], zoomSteps: Int, workingDirectory: URL) throws -> [Int] {
        let script = openScript(frames: frames, zoomSteps: zoomSteps, workingDirectory: workingDirectory)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        DirectoryScriptLifecycle.shared.track(process)
        defer { DirectoryScriptLifecycle.shared.untrack(process) }
        guard finished.wait(timeout: .now() + 60) == .success else {
            process.terminate()
            throw NSError(domain: "QuickTerminal", code: 1, userInfo: [NSLocalizedDescriptionKey: "Terminal automation timed out. Check System Settings → Privacy & Security → Automation."])
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let explanation = message.contains("-1743")
                ? "Terminal automation was denied. Enable Terminal for Terminal Layout in System Settings → Privacy & Security → Automation, then retry.\n" + message
                : message
            throw NSError(domain: "QuickTerminal", code: 2, userInfo: [NSLocalizedDescriptionKey: explanation])
        }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func closeScript(numbers: [Int]) -> String {
        let ids = numbers.map(String.init).joined(separator: ", ")
        return """
        tell application "/System/Applications/Utilities/Terminal.app"
            repeat with windowNumber in {\(ids)}
                if exists window id (contents of windowNumber) then
                    set targetWindow to window id (contents of windowNumber)
                    close targetWindow
                end if
            end repeat
        end tell
        """
    }

    static func close(numbers: [Int]) throws {
        guard !numbers.isEmpty else { return }
        let script = closeScript(numbers: numbers)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errors = Pipe()
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        DirectoryScriptLifecycle.shared.track(process)
        defer { DirectoryScriptLifecycle.shared.untrack(process) }
        guard finished.wait(timeout: .now() + 10) == .success else {
            process.terminate()
            throw NSError(domain: "QuickTerminal", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "Closing the new Terminal windows timed out."])
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "QuickTerminal", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
