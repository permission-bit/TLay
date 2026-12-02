import AppKit
import Foundation

@main
enum ModelTests {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TerminalLayoutModel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PreferencesStore(directory: root.appendingPathComponent("Settings"))
        let shell = root.appendingPathComponent(".zshrc")
        let user = "# keep my shell\nexport MY_CONFIG=safe\n"
        try Data((user + PromptConfiguration.legacy + "\n").utf8).write(to: shell)
        let model = LayoutModel(store: store, shellFile: shell, monitoringEnabled: false)
        precondition(model.showWelcome && model.preferences.language == "en")
        precondition(model.promptInstalled)
        model.statusKey = "ready"
        model.beginInteraction()
        model.beginInteraction()
        model.applyLayout()
        model.openTerminals(count: 2, workingDirectory: root)
        precondition(model.statusKey == "ready" && !model.busy && model.isInteracting,
                     "An open menu or folder window prevents starting or arranging terminals")
        model.endInteraction()
        precondition(model.isInteracting, "Closing a nested chooser must not resume automation behind its parent")
        model.endInteraction()
        model.endInteraction()
        precondition(!model.isInteracting && !model.undoQuickLaunch(), "Interaction counters cannot underflow; inactive Escape passes through")

        var old = Preferences()
        old.safetyRevision = 0
        old.automatic = true
        let recoveryStore = PreferencesStore(directory: root.appendingPathComponent("Recovery"))
        try recoveryStore.save(old)
        let recovered = LayoutModel(store: recoveryStore, shellFile: shell, monitoringEnabled: false)
        precondition(!recovered.preferences.automatic && recovered.preferences.safetyRevision == 1,
                     "Updating the affected build starts once with automation paused")
        recovered.preferences.automatic = true
        let afterRecovery = LayoutModel(store: recoveryStore, shellFile: shell, monitoringEnabled: false)
        precondition(afterRecovery.preferences.automatic, "After recovery a user's explicit automatic choice persists")
        let beforeInvalidLaunch = model.preferences
        model.openTerminals(count: 4, workingDirectory: shell)
        precondition(model.statusKey == "error" && !model.busy && model.preferences == beforeInvalidLaunch,
                     "An invalid menu path must not launch terminals or change layout settings")
        model.preferences.language = "ar"
        model.preferences.completedWelcome = true
        model.preferences.preset = .focus
        model.preferences.gap = 30
        model.preferences.selectedApps = ["com.apple.Safari"]
        let savedLanguage = try store.load().language
        precondition(savedLanguage == "ar")
        let reopened = LayoutModel(store: store, shellFile: shell, monitoringEnabled: false)
        precondition(!reopened.showWelcome && reopened.isRTL)
        model.factoryReset()
        precondition(model.preferences == Preferences())
        precondition(model.showWelcome && !model.promptInstalled && model.statusKey == "resetDone")
        let resetShell = try String(contentsOf: shell, encoding: .utf8)
        precondition(resetShell == user)
        let savedDefaults = try store.load()
        precondition(savedDefaults == Preferences())

        model.changePrompt(install: true)
        precondition(model.promptInstalled && model.statusKey == "newTerminal")
        model.changePrompt(install: false)
        precondition(!model.promptInstalled && model.statusKey == "promptRemoved")
        let afterRemoval = try String(contentsOf: shell, encoding: .utf8)
        precondition(afterRemoval == user)

        model.preferences.language = "ja"
        try Data((user + PromptConfiguration.start + "\n").utf8).write(to: shell)
        model.factoryReset()
        precondition(model.statusKey == "error")
        precondition(model.preferences.language == "ja")
        let incomplete = try String(contentsOf: shell, encoding: .utf8)
        precondition(incomplete == user + PromptConfiguration.start + "\n")
        print("Passed model integration: first launch, language persistence, RTL, factory reset, legacy migration and failure handling.")
    }
}
