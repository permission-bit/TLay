import Foundation
import CoreGraphics

@main
enum CoreTests {
    static var checks = 0
    static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        checks += 1
        if try !condition() { throw Failure(message: message) }
    }
    struct Failure: Error { let message: String }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TerminalLayoutTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let user = "# My shell\nexport MY_WORK=unchanged\nprecmd() { print custom }\n"
        let installed = try PromptConfiguration.installing(in: user)
        try check(try PromptConfiguration.installing(in: installed) == installed, "Installation must be idempotent")
        func renderedFolder(_ directory: URL) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", PromptConfiguration.sessionSetup + "\nCOLUMNS=160\ncd -- " + VirtualEnvironmentActivation.shellQuote(directory.path) + "\n_terminal_layout_precmd\nbuiltin print -Pr -- \"$RPROMPT\""]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            try check(process.terminationStatus == 0, "Folder prompt runs in real zsh")
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .replacingOccurrences(of: "\u{001B}\\[[0-9;]*m", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try check(try renderedFolder(FileManager.default.homeDirectoryForCurrentUser) == FileManager.default.homeDirectoryForCurrentUser.lastPathComponent,
                  "Home prompt shows only the folder name, without user/host or tilde")
        let percentFolder = root.appendingPathComponent("folder %n@%m")
        try FileManager.default.createDirectory(at: percentFolder, withIntermediateDirectories: true)
        try check(try renderedFolder(percentFolder) == percentFolder.lastPathComponent, "Spaces and percent signs remain literal folder names")
        try check(try PromptConfiguration.removingManagedPrompt(from: installed) == user, "Uninstall preserves user content")
        let laterEdit = "\n# Added after installation\nalias mycommand='ls -la'\n"
        try check(try PromptConfiguration.removingManagedPrompt(from: installed + laterEdit) == user + laterEdit,
                  "Reset preserves edits made after installation")
        let old = user + PromptConfiguration.legacy + "\n" + PromptConfiguration.legacy + "\n"
        try check(try PromptConfiguration.removingManagedPrompt(from: old) == user, "Remove repeated CLI installations")
        try check(try PromptConfiguration.removingManagedPrompt(from: user + PromptConfiguration.earlierLegacy + "\n") == user,
                  "Remove the first CLI version")
        try check(try PromptConfiguration.removingManagedPrompt(from: user + "\n" + PromptConfiguration.block + "\n") == user + "\n",
                  "Remove the previous GUI prompt")
        var refused = false
        do { _ = try PromptConfiguration.removingManagedPrompt(from: user + PromptConfiguration.start) }
        catch { refused = true }
        try check(refused, "Incomplete markers must not cause deletion of user content")

        let shell = root.appendingPathComponent(".zshrc")
        let backups = root.appendingPathComponent("Backups")
        try Data(user.utf8).write(to: shell)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: shell.path)
        let link = root.appendingPathComponent("zshrc-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shell)
        try PromptConfiguration.update(file: link, backupDirectory: backups, install: true)
        try check(try String(contentsOf: shell, encoding: .utf8) == installed, "Update resolves symlink target")
        try check(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == shell.path, "Preserve symlink")
        let attributes = try FileManager.default.attributesOfItem(atPath: shell.path)
        try check((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640, "Preserve shell file permissions")
        try PromptConfiguration.update(file: link, backupDirectory: backups, install: false)
        try check(try String(contentsOf: shell, encoding: .utf8) == user, "Reset restores original shell settings")
        let backupFiles = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        try check(backupFiles.count == 2, "Every modification must have a backup")
        for backup in backupFiles {
            let attrs = try FileManager.default.attributesOfItem(atPath: backup.path)
            try check((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "Shell backups must be private")
        }
        let missing = root.appendingPathComponent("missing-zshrc")
        try PromptConfiguration.update(file: missing, backupDirectory: backups, install: false)
        try check(!FileManager.default.fileExists(atPath: missing.path), "Reset must not create a missing .zshrc")

        let store = PreferencesStore(directory: root.appendingPathComponent("Settings"))
        try check(try store.load() == Preferences(), "First launch uses factory defaults")
        let oldSettings = Data(#"{"language":"de","completedWelcome":true,"preset":"columns","gap":8,"selectedApps":["com.apple.Terminal"]}"#.utf8)
        let migrated = try JSONDecoder().decode(Preferences.self, from: oldSettings)
        try check(migrated.automatic && migrated.enlargeText && migrated.zoomSteps == 4
                  && !migrated.groupByDirectory && migrated.language == "de",
                  "Existing settings migrate without losing language or disabling the new defaults")
        var selected = Preferences()
        selected.language = "ja"
        selected.preset = .columns
        selected.gap = 26
        selected.completedWelcome = true
        selected.selectedApps = ["com.apple.Safari"]
        try store.save(selected)
        try check(try store.load() == selected, "Settings and language survive relaunch")
        selected.zoomSteps = 20
        try store.save(selected)
        try check(try store.load().zoomSteps == 20, "Twenty text steps survive saving and relaunch")
        selected.zoomSteps = 100
        try check(selected.validated().zoomSteps == 20, "Text steps above twenty are clamped")
        selected.zoomSteps = -1
        try check(selected.validated().zoomSteps == 0, "Negative text steps are clamped")
        try store.save(Preferences())
        try check(try store.load() == Preferences(), "All settings return to factory defaults")
        try check(try store.load().language == "en" && !store.load().completedWelcome, "Reset returns to English and onboarding")
        selected.language = "unknown"
        selected.gap = -100
        selected.selectedApps = ["unknown"]
        try check(selected.validated().language == "en" && selected.validated().gap == 0
                  && selected.validated().selectedApps.isEmpty, "Validate settings on disk")

        var undo = QuickLaunchUndo()
        let openedAt = Date(timeIntervalSince1970: 1_000)
        undo.arm(numbers: [41, 42], now: openedAt)
        try check(undo.isAvailable(now: openedAt.addingTimeInterval(2.999)), "Escape works within three seconds")
        try check(!undo.isAvailable(now: openedAt.addingTimeInterval(3)), "Escape expires at the deadline even if the UI timer is delayed")
        try check(undo.consume(now: openedAt.addingTimeInterval(4)).isEmpty, "Expired undo never closes windows")
        undo.arm(numbers: [41, 42], now: openedAt)
        undo.arm(numbers: [51, 52, 53, 54], now: openedAt)
        try check(undo.consume(now: openedAt.addingTimeInterval(1)) == [51, 52, 53, 54], "Only the latest launch is undone")
        try check(undo.consume(now: openedAt.addingTimeInterval(2)).isEmpty, "Repeated Escape cannot close another launch")

        let project = root.appendingPathComponent("Project with spaces")
        let completionHome = root.appendingPathComponent("Completion")
        for folder in ["Camera", "Cambridge", "dev/Canvas"] {
            try FileManager.default.createDirectory(at: completionHome.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data().write(to: completionHome.appendingPathComponent("Cam-not-a-directory"))
        try check(WorkingDirectoryInput.suggestions("Cam", home: completionHome).map(\.lastPathComponent) == ["Cambridge", "Camera"],
                  "Typing a prefix suggests matching folders, never ordinary files")
        try check(WorkingDirectoryInput.suggestions("Camera", home: completionHome).isEmpty,
                  "Suggestions disappear as soon as the folder name is complete")
        try check(WorkingDirectoryInput.suggestions("~/dev/Can", home: completionHome).map(\.lastPathComponent) == ["Canvas"],
                  "Completion supports nested home-relative folders")
        try check(WorkingDirectoryInput.suggestions(completionHome.appendingPathComponent("Cam").path).count == 2,
                  "Completion also works for absolute paths")
        try check(WorkingDirectoryInput.resolve("TerminalLayout", home: root).path == root.appendingPathComponent("TerminalLayout").path,
                  "A folder name entered in the menu resolves relative to the user's home")
        try check(WorkingDirectoryInput.resolve("~/dev/cam", home: root).path == root.appendingPathComponent("dev/cam").path,
                  "Menu accepts a home-relative nested path")
        try check(WorkingDirectoryInput.resolve(project.path, home: root).path == project.path,
                  "Menu preserves an absolute path with spaces")
        try check(WorkingDirectoryInput.resolve("", home: root) == root && WorkingDirectoryInput.resolve("~", home: root) == root,
                  "Empty input and tilde select the user's home")
        try check(!WorkingDirectoryInput.isDirectory(root.appendingPathComponent("does-not-exist"))
                  && !WorkingDirectoryInput.isDirectory(shell) && WorkingDirectoryInput.isDirectory(root),
                  "Menu only enables launch for an existing directory, not files or missing paths")
        let hiddenVenv = project.appendingPathComponent(".venv/bin")
        try FileManager.default.createDirectory(at: hiddenVenv, withIntermediateDirectories: true)
        try Data("# activate".utf8).write(to: hiddenVenv.appendingPathComponent("activate"))
        let startup = VirtualEnvironmentActivation.command(for: project)
        try check(startup == "cd -- '" + project.path + "' && source '" + hiddenVenv.appendingPathComponent("activate").path + "'",
                  "New terminals cd into the selected folder and activate .venv")
        try check(VirtualEnvironmentActivation.activationURL(in: root) == nil,
                  "A folder without a virtual environment is not sourced")
        let noVenv = root.appendingPathComponent("No environment")
        try FileManager.default.createDirectory(at: noVenv, withIntermediateDirectories: true)
        try check(VirtualEnvironmentActivation.command(for: noVenv) == "cd -- '" + noVenv.path + "'",
                  "New terminals still cd when no virtual environment exists")

        let screen = CGRect(x: -1440, y: -300, width: 1440, height: 875)
        try check(migrated.workspaceMode == .browserBelow, "Existing settings receive the preselected browser-below mode")
        selected.workspaceMode = .browserRight
        try store.save(selected)
        try check(try store.load().workspaceMode == .browserRight, "Browser workspace choice persists")
        for mode in [WorkspaceMode.browserBelow, .browserRight, .codeRight, .githubRight] {
            let frames = mode.rectangles(in: screen, gap: 12)
            try check(frames.count == 3 && frames.allSatisfy(screen.contains), "Workspace frames stay on the selected display")
            try check(!frames[0].intersects(frames[1]) && !frames[0].intersects(frames[2]) && !frames[1].intersects(frames[2]), "Terminals and browser never overlap")
            if mode == .browserBelow {
                try check(frames[2].width == screen.width - 24 && frames[0].maxY < frames[2].minY && frames[1].maxY < frames[2].minY,
                          "Browser occupies the entire lower half below both terminals")
            } else {
                try check(frames[2].height == screen.height - 24 && frames[0].maxX < frames[2].minX && frames[1].maxX < frames[2].minX,
                          "Browser occupies the full right half beside two stacked terminals")
            }
        }
        selected.workspaceMode = .githubRight
        try store.save(selected)
        try check(try store.load().workspaceMode == .githubRight, "Additional GitHub layout persists without replacing existing modes")
        selected.workspaceMode = .projectDesk
        try store.save(selected)
        try check(try store.load().workspaceMode == .projectDesk && selected.workspaceMode.terminalCount == 1, "Project desktop persists and launches exactly one terminal")
        try check(WorkspaceMode.projectDesk.rectangles(in: screen, gap: 12) == LayoutPreset.grid.rectangles(in: screen, gap: 12), "Project desktop uses four fixed non-overlapping quarters")
        for remote in ["git@github.com:owner/repo.git", "ssh://git@github.com/owner/repo.git", "https://github.com/owner/repo.git", "git://github.com/owner/repo", "https://token@github.com/owner/repo.git"] {
            try check(GitHubRepository.webURL(remote: remote)?.absoluteString == "https://github.com/owner/repo", "GitHub remotes normalize to a credential-free web URL")
        }
        for remote in ["https://gitlab.com/owner/repo.git", "https://github.com.evil.test/owner/repo", "/tmp/repo", "https://github.com/owner", "https://github.com/owner/../repo", "https://github.com/owner/repo?secret=value"] {
            try check(GitHubRepository.webURL(remote: remote) == nil, "Non-repository and non-GitHub URLs are ignored")
        }
        let gitFolder = root.appendingPathComponent("Git project O'Brien")
        func git(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try check(process.terminationStatus == 0, "Local Git fixture command succeeds")
        }
        try check(GitHubRepository.url(in: noVenv) == nil, "Ordinary folders have no repository link")
        try git(["init", "--quiet", gitFolder.path])
        try check(GitHubRepository.url(in: gitFolder) == nil, "Repository without remotes has no link")
        try git(["-C", gitFolder.path, "remote", "add", "origin", "https://gitlab.com/owner/repo.git"])
        try git(["-C", gitFolder.path, "remote", "add", "upstream", "git@github.com:upstream/project.git"])
        try check(GitHubRepository.url(in: gitFolder)?.absoluteString == "https://github.com/upstream/project", "Other GitHub remotes are used when origin is hosted elsewhere")
        try git(["-C", gitFolder.path, "remote", "set-url", "origin", "git@github.com:owner/repo.git"])
        let nested = gitFolder.appendingPathComponent("src/nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try check(GitHubRepository.url(in: nested)?.absoluteString == "https://github.com/owner/repo", "Origin takes priority and repository lookup works from nested folders with apostrophes/spaces")
        for preset in LayoutPreset.allCases {
            for gap in [0.0, 12, 32] {
                let rectangles = preset.rectangles(in: screen, gap: gap)
                try check(rectangles.count == preset.capacity, "Preset capacity")
                for rect in rectangles {
                    try check(screen.contains(rect), "Layout respects screen bounds and negative origins")
                }
                for i in rectangles.indices {
                    for j in rectangles.indices where j > i {
                        try check(!rectangles[i].intersects(rectangles[j]), "Windows must not overlap")
                    }
                }
                let last = rectangles.last!
                try check(abs(last.maxX - (screen.maxX - gap)) < 0.01
                          && abs(last.maxY - (screen.maxY - gap)) < 0.01, "Symmetrical screen spacing")
            }
        }

        let resource = URL(fileURLWithPath: CommandLine.arguments[1])
        let translations = try Translations(url: resource)
        let expected = Set(translations.table["en"]!.keys)
        try check(expected.contains("background") && expected.contains("missionHint"), "Background UI resources must be bundled")
        try check(Set(translations.table.keys) == Set(Language.all.map(\.id)), "Translation coverage for all languages")
        for language in Language.all {
            let strings = translations.table[language.id]!
            try check(Set(strings.keys) == expected, "Missing translated keys in \(language.id)")
            try check(strings.values.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                      "Empty translation in \(language.id)")
        }
        try check(translations.text("reset", language: "unknown") == translations.text("reset", language: "en"),
                  "Unsupported languages fall back to English")
        print("Passed \(checks) checks: prompt migration, safe reset, backups, persistence, layout geometry and 12 languages.")
    }
}
