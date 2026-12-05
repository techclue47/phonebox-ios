import AppKit
import ServiceManagement
import SwiftUI

/// PhoneBox Starter: a small menu bar app for the Mac that starts, stops and restarts the PhoneBox agent (the server the
/// phone connects to) and shows whether it is running.
/// Without arguments the menu bar app; with --start, --stop, --restart or --status a command for the Terminal or the
/// Shortcuts app ("Run Shell Script"), e.g. "PhoneBox Starter.app/Contents/MacOS/PhoneBoxStarter" --stop
@main
enum Entry {
    static func main() {
        let command = CommandLine.arguments.dropFirst().first ?? ""
        guard ["--start", "--stop", "--restart", "--status"].contains(command) else { PhoneBoxStarterApp.main(); return }
        let done = DispatchSemaphore(value: 0)
        var code: Int32 = 0
        Task.detached {
            switch command {
            case "--start": await AgentController.startAgent()
            case "--stop": await AgentController.stopAgent()
            case "--restart": await AgentController.stopAgent(); await AgentController.startAgent()
            default: break
            }
            let running = await AgentController.info() != nil
            print(running ? "PhoneBox läuft" : "PhoneBox gestoppt")
            code = (command == "--stop") == running ? 1 : 0
            done.signal()
        }
        done.wait()
        exit(code)
    }
}

struct PhoneBoxStarterApp: App {
    @StateObject private var agent = AgentController()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(agent: agent)
        } label: {
            Image(systemName: agent.state.symbol)
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuContent: View {
    @ObservedObject var agent: AgentController

    var body: some View {
        Text(agent.state.title)
        if let version = agent.version, agent.state == .running { Text("Version \(version)") }
        Divider()
        Button("Starten") { agent.start() }
            .disabled(agent.state == .running || agent.state == .busy || agent.state == .notInstalled)
            .keyboardShortcut("s")
        Button("Stoppen") { agent.stop() }
            .disabled(agent.state == .stopped || agent.state == .busy || agent.state == .notInstalled)
            .keyboardShortcut("x")
        Button("Neu starten") { agent.restart() }
            .disabled(agent.state == .busy || agent.state == .notInstalled)
            .keyboardShortcut("r")
        Divider()
        Button("Einstellungen öffnen") { NSWorkspace.shared.open(AgentController.settingsURL) }
            .disabled(agent.state != .running)
            .keyboardShortcut(",")
        Button("Log anzeigen") { NSWorkspace.shared.open(AgentController.logURL) }
        Divider()
        Toggle("Claude-Chat fürs iPhone", isOn: $agent.chatEnabled)
        Button("Chat-Ordner: \(agent.chatFolder.lastPathComponent) …") { agent.chooseChatFolder() }
            .disabled(!agent.chatEnabled)
        Button("Projekte aus: \(ChatRelay.projectRoots().map(\.lastPathComponent).joined(separator: ", ")) …") { agent.chooseProjectRoot() }
            .disabled(!agent.chatEnabled)
        Toggle("Claude darf Dateien bearbeiten", isOn: $agent.chatAllowEdits)
            .disabled(!agent.chatEnabled)
        Toggle("Claude antwortet auf Deutsch", isOn: $agent.chatGerman)
            .disabled(!agent.chatEnabled)
        if agent.chatEnabled && ChatRelay.claudePath() == nil { Text("Claude Code ist nicht installiert") }
        Divider()
        Toggle("Agent beim Öffnen starten", isOn: $agent.startOnLaunch)
        Toggle("Starter beim Anmelden öffnen", isOn: Binding(get: { agent.openAtLogin }, set: { agent.setOpenAtLogin($0) }))
        Divider()
        Button("Starter beenden") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
