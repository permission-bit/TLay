import Foundation
import CoreGraphics

enum LayoutPreset: String, Codable, CaseIterable {
    case grid, columns, focus
    var capacity: Int { self == .grid ? 4 : self == .columns ? 2 : 1 }
    func rectangles(in screen: CGRect, gap: Double) -> [CGRect] {
        let columns = self == .focus ? 1 : 2
        let rows = self == .grid ? 2 : 1
        let spacing = min(max(0, gap), min(screen.width, screen.height) / 8)
        let width = (screen.width - spacing * Double(columns + 1)) / Double(columns)
        let height = (screen.height - spacing * Double(rows + 1)) / Double(rows)
        return (0..<capacity).map { index in
            CGRect(x: screen.minX + spacing + Double(index % columns) * (width + spacing),
                   y: screen.minY + spacing + Double(index / columns) * (height + spacing),
                   width: width, height: height)
        }
    }
}

enum WorkspaceMode: String, Codable, CaseIterable {
    case browserBelow, browserRight, codeRight, terminalsOnly, githubRight, projectDesk
    var terminalCount: Int { self == .projectDesk ? 1 : 2 }
    var launchTitle: String {
        self == .projectDesk ? "Terminal + GitHub + VS Code + Finder" : self == .codeRight ? "2 Terminals + VS Code" : self == .githubRight ? "2 Terminals + GitHub" : "2 Terminals + Browser"
    }
    func title(language: String) -> String {
        switch self {
        case .browserBelow: return language == "de" ? "2 Terminals oben · Browser unten" : "2 terminals above · browser below"
        case .browserRight: return language == "de" ? "2 Terminals links · Browser rechts" : "2 terminals left · browser right"
        case .codeRight: return language == "de" ? "2 Terminals links · VS Code rechts" : "2 terminals left · VS Code right"
        case .githubRight: return language == "de" ? "2 Terminals links · GitHub rechts" : "2 terminals left · GitHub right"
        case .projectDesk: return language == "de" ? "Projekt-Schreibtisch" : "Project desktop"
        case .terminalsOnly: return language == "de" ? "Nur Terminals" : "Terminals only"
        }
    }
    // Same spacing and coordinate system as the four-quarter layout.
    func rectangles(in screen: CGRect, gap: Double) -> [CGRect] {
        let quarters = LayoutPreset.grid.rectangles(in: screen, gap: gap)
        switch self {
        case .browserBelow: return [quarters[0], quarters[1], quarters[2].union(quarters[3])]
        case .browserRight, .codeRight, .githubRight: return [quarters[0], quarters[2], quarters[1].union(quarters[3])]
        case .terminalsOnly: return LayoutPreset.columns.rectangles(in: screen, gap: gap)
        case .projectDesk: return quarters
        }
    }
    func detail(language: String) -> String {
        let german = language == "de"
        switch self {
        case .browserBelow: return german ? "Browser in der unteren Hälfte" : "Browser across the lower half"
        case .browserRight: return german ? "Browser neben zwei Terminals" : "Browser beside two terminals"
        case .codeRight: return german ? "Editor im gleichen Ordner" : "Editor in the same folder"
        case .githubRight: return german ? "GitHub-Repository im Browser" : "GitHub repository in the browser"
        case .terminalsOnly: return german ? "Zwei Terminals nebeneinander" : "Two terminals side by side"
        case .projectDesk: return "Terminal · GitHub · VS Code · Finder"
        }
    }
}

enum GitHubRepository {
    static func webURL(remote: String) -> URL? {
        let text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized: String
        if text.lowercased().hasPrefix("git@github.com:") {
            normalized = "ssh://git@github.com/" + text.dropFirst("git@github.com:".count)
        } else { normalized = text }
        guard let components = URLComponents(string: normalized),
              components.host?.lowercased() == "github.com",
              ["https", "http", "ssh", "git"].contains(components.scheme?.lowercased() ?? ""),
              components.query == nil, components.fragment == nil else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") { repo.removeLast(4) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard [owner, repo].allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return nil }
        return URL(string: "https://github.com/\(owner)/\(repo)")
    }

    // Local metadata only; Git finds the repository from subfolders and worktrees.
    // Called off the UI thread, bounded and without shell interpolation/network access.
    static func url(in directory: URL) -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-C", directory.path, "remote", "-v"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        guard finished.wait(timeout: .now() + 2) == .success else { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let remotes = text.split(separator: "\n").compactMap { line -> (String, URL)? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 3, fields[2] == "(fetch)", let url = webURL(remote: String(fields[1])) else { return nil }
            return (String(fields[0]), url)
        }
        return remotes.first(where: { $0.0 == "origin" })?.1 ?? remotes.first?.1
    }
}

struct Preferences: Codable, Equatable {
    static let zoomStepRange = 0...20
    var language = "en"
    var completedWelcome = false
    var preset = LayoutPreset.grid
    var gap = 12.0
    var selectedApps = ["com.apple.Terminal", "com.googlecode.iterm2"]
    var automatic = true
    var enlargeText = true
    var zoomSteps = 4
    var groupByDirectory = false
    var workspaceMode = WorkspaceMode.browserBelow
    var safetyRevision = 1

    init() {}
    enum CodingKeys: String, CodingKey {
        case language, completedWelcome, preset, gap, selectedApps, automatic, enlargeText, zoomSteps, groupByDirectory, workspaceMode, safetyRevision
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = try values.decodeIfPresent(String.self, forKey: .language) ?? "en"
        completedWelcome = try values.decodeIfPresent(Bool.self, forKey: .completedWelcome) ?? false
        preset = try values.decodeIfPresent(LayoutPreset.self, forKey: .preset) ?? .grid
        gap = try values.decodeIfPresent(Double.self, forKey: .gap) ?? 12
        selectedApps = try values.decodeIfPresent([String].self, forKey: .selectedApps) ?? selectedApps
        automatic = try values.decodeIfPresent(Bool.self, forKey: .automatic) ?? true
        enlargeText = try values.decodeIfPresent(Bool.self, forKey: .enlargeText) ?? true
        zoomSteps = try values.decodeIfPresent(Int.self, forKey: .zoomSteps) ?? 4
        groupByDirectory = try values.decodeIfPresent(Bool.self, forKey: .groupByDirectory) ?? false
        workspaceMode = try values.decodeIfPresent(WorkspaceMode.self, forKey: .workspaceMode) ?? .browserBelow
        safetyRevision = try values.decodeIfPresent(Int.self, forKey: .safetyRevision) ?? 0
    }
    func validated() -> Preferences {
        var copy = self
        if !Language.all.contains(where: { $0.id == language }) { copy.language = "en" }
        copy.gap = gap.isFinite ? min(32, max(0, gap)) : 12
        copy.zoomSteps = min(Self.zoomStepRange.upperBound, max(Self.zoomStepRange.lowerBound, zoomSteps))
        copy.selectedApps = selectedApps.filter { id in AppTarget.all.contains { $0.id == id } }
        return copy
    }
}

enum WorkingDirectoryInput {
    static func suggestions(_ input: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // An exact directory is already complete; do not keep a suggestion
        // display open or unexpectedly complete it to one of its children.
        if !text.isEmpty && !text.hasSuffix("/") && isDirectory(resolve(text, home: home)) { return [] }
        let parent: URL
        let prefix: String
        if text.hasSuffix("/") {
            parent = resolve(text, home: home)
            prefix = ""
        } else {
            let path = text as NSString
            parent = resolve(path.deletingLastPathComponent, home: home)
            prefix = path.lastPathComponent.lowercased()
        }
        let options: FileManager.DirectoryEnumerationOptions = prefix.hasPrefix(".") ? [] : [.skipsHiddenFiles]
        guard let children = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: options) else { return [] }
        return Array(children.filter {
            $0.lastPathComponent.lowercased().hasPrefix(prefix) && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.prefix(6))
    }

    static func resolve(_ input: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty || path == "~" { return home }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).standardizedFileURL }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        return home.appendingPathComponent(path).standardizedFileURL
    }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }
}

struct QuickLaunchUndo {
    private(set) var numbers: [Int] = []
    private var deadline = Date.distantPast
    mutating func arm(numbers: [Int], now: Date = Date()) {
        self.numbers = numbers
        deadline = now.addingTimeInterval(3)
    }
    func isAvailable(now: Date = Date()) -> Bool { !numbers.isEmpty && now < deadline }
    mutating func consume(now: Date = Date()) -> [Int] {
        let result = isAvailable(now: now) ? numbers : []
        numbers = []
        return result
    }
}

enum VirtualEnvironmentActivation {
    // These are the usual Python environment names. The fallback below also
    // supports project-specific names such as `python-env` when they contain
    // the standard activation script.
    private static let conventionalNames = [
        ".venv", "venv", "env", ".env", "virtualenv", ".virtualenv",
        "python-env", ".python-env"
    ]

    static func activationURL(in directory: URL, fileManager: FileManager = .default) -> URL? {
        let candidates = conventionalNames.map { directory.appendingPathComponent($0) }
        for candidate in candidates {
            let activation = candidate.appendingPathComponent("bin/activate")
            if fileManager.fileExists(atPath: activation.path) { return activation }
        }

        // Also recognize a directly nested environment with a custom name.
        // Only a real activation script qualifies, so ordinary project
        // folders are never sourced by accident.
        guard let children = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let activation = child.appendingPathComponent("bin/activate")
            if fileManager.fileExists(atPath: activation.path) { return activation }
        }
        return nil
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func command(for directory: URL, fileManager: FileManager = .default) -> String {
        let changeDirectory = "cd -- \(shellQuote(directory.path))"
        guard let activation = activationURL(in: directory, fileManager: fileManager) else {
            return changeDirectory
        }
        return "\(changeDirectory) && source \(shellQuote(activation.path))"
    }
}

struct ZoomLedger: Codable {
    var applied: [String: Int] = [:]
    func remaining(for id: String, target: Int) -> Int { max(0, target - (applied[id] ?? 0)) }
    mutating func didZoom(_ id: String) { applied[id, default: 0] += 1 }
}

struct AppTarget: Identifiable {
    static let codeID = "com.microsoft.VSCode"
    let id: String
    let name: String
    let symbol: String
    static let browsers = [
        AppTarget(id: "com.apple.Safari", name: "Safari", symbol: "safari"),
        AppTarget(id: "com.google.Chrome", name: "Google Chrome", symbol: "globe"),
        AppTarget(id: "org.mozilla.firefox", name: "Firefox", symbol: "globe"),
        AppTarget(id: "com.microsoft.edgemac", name: "Microsoft Edge", symbol: "globe"),
        AppTarget(id: "com.brave.Browser", name: "Brave", symbol: "globe"),
        AppTarget(id: "com.operasoftware.Opera", name: "Opera", symbol: "globe"),
        AppTarget(id: "company.thebrowser.Browser", name: "Arc", symbol: "globe"),
        AppTarget(id: "com.vivaldi.Vivaldi", name: "Vivaldi", symbol: "globe"),
        AppTarget(id: "org.chromium.Chromium", name: "Chromium", symbol: "globe")
    ]
    static let all = [
        AppTarget(id: "com.apple.Terminal", name: "Terminal", symbol: "terminal"),
        AppTarget(id: "com.googlecode.iterm2", name: "iTerm2", symbol: "chevron.left.forwardslash.chevron.right"),
        AppTarget(id: codeID, name: "Visual Studio Code", symbol: "chevron.left.forwardslash.chevron.right")
    ] + browsers
    static func isBrowser(_ id: String) -> Bool { browsers.contains { $0.id == id } }
}

struct PreferencesStore {
    let directory: URL
    var file: URL { directory.appendingPathComponent("preferences.json") }
    static var standard: PreferencesStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PreferencesStore(directory: base.appendingPathComponent("com.rastafari.terminallayout"))
    }
    func load() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: file.path) else { return Preferences() }
        return try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file)).validated()
    }
    func save(_ preferences: Preferences) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(preferences.validated()).write(to: file, options: .atomic)
    }
}

enum PromptConfiguration {
    static let leftPrompt = "%F{203}❯%f "
    static let rightPrompt = "%F{203}%B%1/%b%f"
    static let sessionSetup = """
    autoload -Uz add-zsh-hook
    _terminal_layout_precmd() { PROMPT='\(leftPrompt)'; local pathWidth=$(( COLUMNS - 6 )); (( pathWidth < 1 )) && pathWidth=1; RPROMPT="%F{203}%B%${pathWidth}<…<%1/%<<%b%f"; }
    add-zsh-hook -d precmd _terminal_layout_precmd
    add-zsh-hook precmd _terminal_layout_precmd
    _terminal_layout_precmd
    """
    // Applied after activation as virtualenv may otherwise prepend `(venv)`.
    // Erase only the newly created terminal's display and scrollback.
    static func cleanStartupCommand(for directory: URL) -> String {
        var command = "cd -- \(VirtualEnvironmentActivation.shellQuote(directory.path))"
        if let activation = VirtualEnvironmentActivation.activationURL(in: directory) {
            command += " && { export VIRTUAL_ENV_DISABLE_PROMPT=1; source \(VirtualEnvironmentActivation.shellQuote(activation.path)); }"
        }
        command += " && { \(sessionSetup.replacingOccurrences(of: "\n", with: "; ")); builtin printf '\\033[H\\033[2J\\033[3J'; }"
        return command
    }
    static let start = "# >>> terminal-layout prompt >>>"
    static let end = "# <<< terminal-layout prompt <<<"
    static let block = """
    # >>> terminal-layout prompt >>>
    \(sessionSetup)
    # <<< terminal-layout prompt <<<
    """
    // Exact output of the original Rust CLI. Never remove an arbitrary precmd hook.
    static let legacy = """
    # terminal-layout: kompakter Prompt
    # Die Eingabe beginnt immer links; Benutzer, Rechner und Ordner stehen rechts.
    autoload -Uz colors && colors
    setopt prompt_subst
    precmd() {
      PROMPT="%F{yellow}❯%f "
      RPROMPT="%F{cyan}%n@%m%f %F{blue}%1~%f"
    }
    PROMPT='%F{yellow}❯%f '
    RPROMPT='%F{cyan}%n@%m%f %F{blue}%1~%f'
    """
    static let earlierLegacy = """
    # terminal-layout: kompakter Prompt
    # Der Ordnername bleibt sichtbar, sehr lange Pfade werden abgekürzt.
    autoload -Uz colors && colors
    setopt prompt_subst
    precmd() {
      PROMPT="%F{cyan}%n@%m%f %F{blue}%~%f %F{yellow}❯%f "
    }
    PROMPT='%F{cyan}%n@%m%f %F{blue}%~%f %F{yellow}❯%f '
    """
    enum EditError: Error { case incompleteManagedBlock, unexpectedFileType }
    static func removingManagedPrompt(from source: String) throws -> String {
        var text = source
        while let begin = text.range(of: start) {
            guard let finish = text.range(of: end, range: begin.upperBound..<text.endIndex) else {
                throw EditError.incompleteManagedBlock
            }
            guard (begin.lowerBound == text.startIndex || text[text.index(before: begin.lowerBound)] == "\n"),
                  (finish.upperBound == text.endIndex || text[finish.upperBound] == "\n") else {
                throw EditError.incompleteManagedBlock
            }
            var upper = finish.upperBound
            if upper < text.endIndex && text[upper] == "\n" { upper = text.index(after: upper) }
            text.removeSubrange(begin.lowerBound..<upper)
        }
        if text.contains(end) { throw EditError.incompleteManagedBlock }
        for legacyBlock in [legacy, earlierLegacy] {
            text = text.replacingOccurrences(of: legacyBlock + "\n", with: "")
            if text.hasSuffix(legacyBlock) { text.removeLast(legacyBlock.count) }
        }
        return text
    }
    static func installing(in source: String) throws -> String {
        let clean = try removingManagedPrompt(from: source)
        return clean + (clean.isEmpty || clean.hasSuffix("\n") ? "" : "\n") + block + "\n"
    }
    static func shellFile(home: URL, environment: [String: String]) -> URL {
        if let directory = environment["ZDOTDIR"], directory.hasPrefix("/") {
            return URL(fileURLWithPath: directory).appendingPathComponent(".zshrc")
        }
        return home.appendingPathComponent(".zshrc")
    }
    static func read(_ url: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        let resolved = url.resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw EditError.unexpectedFileType
        }
        return try String(contentsOf: resolved, encoding: .utf8)
    }
    // Keep user edits made after installation and back up every file before changing it.
    static func update(file: URL, backupDirectory: URL, install: Bool) throws {
        let resolved = file.resolvingSymlinksInPath()
        let exists = FileManager.default.fileExists(atPath: resolved.path)
        let source = try read(resolved)
        let updated = try install ? installing(in: source) : removingManagedPrompt(from: source)
        guard source != updated else { return }
        var mode: NSNumber?
        if exists {
            let attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw EditError.unexpectedFileType
            }
            mode = attributes[.posixPermissions] as? NSNumber
            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
            let backup = backupDirectory.appendingPathComponent("zshrc-\(UUID().uuidString).backup")
            try Data(source.utf8).write(to: backup, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try Data(updated.utf8).write(to: resolved, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode ?? NSNumber(value: 0o600)],
                                             ofItemAtPath: resolved.path)
    }
}
