import AppKit
import SwiftUI
import WebKit

/// PhoneBox Server: the Mac app that serves the iPhone. It runs the PhoneBox agent (the server the phone connects to)
/// and shows everything in one window: whether it runs, the addresses the iPhone can reach, pairing (QR code), the
/// Claude chat for the phone and the log. A menu bar icon keeps it at hand when the window is closed.
/// It uses the same AgentController and ChatRelay as PhoneBox Starter, so it replaces the Starter (don't run both).
@main
struct PhoneBoxServerApp: App {
    @NSApplicationDelegateAdaptor(ServerDelegate.self) private var delegate
    @StateObject private var agent = AgentController()
    @StateObject private var network = NetworkInfo()

    var body: some Scene {
        Window("PhoneBox Server", id: "main") {
            ServerWindow(agent: agent, network: network)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 900, height: 620)

        MenuBarExtra {
            ServerMenu(agent: agent)
        } label: {
            Image(systemName: agent.state.symbol)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Keeps the app (and with it the chat relay) alive in the menu bar when the window is closed, and makes sure the
/// older Starter is not running next to it: both would answer the phone's chat messages.
final class ServerDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let starters = NSRunningApplication.runningApplications(withBundleIdentifier: "net.oxog.phonebox.starter")
        guard !starters.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "PhoneBox Starter läuft noch"
        alert.informativeText = "Der Server ersetzt den Starter. Laufen beide, beantworten beide die Chat-Nachrichten des iPhones. Soll der Starter beendet werden?"
        alert.addButton(withTitle: "Starter beenden")
        alert.addButton(withTitle: "Beide laufen lassen")
        if alert.runModal() == .alertFirstButtonReturn { starters.forEach { $0.terminate() } }
    }
}

// MARK: - Menu bar

struct ServerMenu: View {
    @ObservedObject var agent: AgentController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(agent.state.title)
        if let version = agent.version, agent.state == .running { Text("Version \(version)") }
        Divider()
        Button("Fenster öffnen") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("o")
        Button("Starten") { agent.start() }
            .disabled(agent.state == .running || agent.state == .busy || agent.state == .notInstalled)
        Button("Stoppen") { agent.stop() }
            .disabled(agent.state == .stopped || agent.state == .busy || agent.state == .notInstalled)
        Button("Neu starten") { agent.restart() }
            .disabled(agent.state == .busy || agent.state == .notInstalled)
        Divider()
        Button("Server-App beenden (Agent läuft weiter)") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
        Button("Agent stoppen und beenden") {
            Task {
                await AgentController.stopAgent()
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

// MARK: - Window

enum ServerSection: String, CaseIterable, Identifiable {
    case overview = "Übersicht"
    case pairing = "Kopplung & Einstellungen"
    case chat = "Claude-Chat"
    case log = "Log"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "server.rack"
        case .pairing: return "qrcode"
        case .chat: return "bubble.left.and.bubble.right"
        case .log: return "doc.plaintext"
        }
    }
}

struct ServerWindow: View {
    @ObservedObject var agent: AgentController
    @ObservedObject var network: NetworkInfo
    @State private var selection: ServerSection? = .overview

    var body: some View {
        NavigationSplitView {
            List(ServerSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 6) {
                    Circle().fill(agent.state.color).frame(width: 9, height: 9)
                    Text(agent.state.shortTitle).font(.callout)
                    Spacer()
                }
                .padding(10)
            }
        } detail: {
            switch selection ?? .overview {
            case .overview: OverviewView(agent: agent, network: network)
            case .pairing: PairingView(agent: agent)
            case .chat: ChatSettingsView(agent: agent)
            case .log: LogView()
            }
        }
        .navigationTitle("PhoneBox Server")
    }
}

extension AgentController.State {
    var color: Color {
        switch self {
        case .running: return .green
        case .stopped: return .gray
        case .busy: return .orange
        case .notInstalled: return .red
        }
    }

    var shortTitle: String {
        switch self {
        case .running: return "Läuft"
        case .stopped: return "Gestoppt"
        case .busy: return "Bitte warten …"
        case .notInstalled: return "Nicht installiert"
        }
    }
}

// MARK: Overview

struct OverviewView: View {
    @ObservedObject var agent: AgentController
    @ObservedObject var network: NetworkInfo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if agent.state == .notInstalled { notInstalledHint }
                connectionBox
                startupBox
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: agent.state.symbol)
                .font(.system(size: 40))
                .foregroundStyle(agent.state.color)
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.state.shortTitle).font(.title.bold())
                if let version = agent.version, agent.state == .running {
                    Text("PhoneBox-Agent \(version)").foregroundStyle(.secondary)
                } else {
                    Text("Der Server, mit dem sich dein iPhone verbindet").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Starten") { agent.start() }
                .disabled(agent.state == .running || agent.state == .busy || agent.state == .notInstalled)
            Button("Stoppen") { agent.stop() }
                .disabled(agent.state == .stopped || agent.state == .busy || agent.state == .notInstalled)
            Button("Neu starten") { agent.restart() }
                .disabled(agent.state == .busy || agent.state == .notInstalled)
        }
    }

    private var notInstalledHint: some View {
        GroupBox {
            Text("Der PhoneBox-Agent fehlt unter ~/Library/Application Support/PhoneBox/app. Installiere ihn zuerst mit dem Setup der PhoneBox-Mac-App (https://github.com/ersinkoc/phonebox); danach erkennt der Server ihn von selbst.")
                .fixedSize(horizontal: false, vertical: true)
                .padding(4)
        } label: {
            Label("PhoneBox ist nicht installiert", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private var connectionBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                row("Mac-Name", network.hostName ?? "unbekannt")
                if network.addresses.isEmpty {
                    row("Adresse", "kein Netzwerk gefunden")
                } else {
                    ForEach(network.addresses) { address in
                        row(address.label, address.ip + (network.port.map { ":\($0)" } ?? ""))
                    }
                }
                row("WLAN-Kopplung", network.lanEnabled ? "eingeschaltet" : "ausgeschaltet")
                Divider()
                Text(network.lanEnabled
                     ? "Das iPhone findet den Mac im selben WLAN (oder per Tailscale) von selbst. Neues iPhone? Reiter „Kopplung & Einstellungen“ öffnen und den QR-Code scannen."
                     : "Zum Koppeln ohne Kabel im Reiter „Kopplung & Einstellungen“ unter General › Wi-Fi & Tailscale „Let the phone connect without the USB cable“ einschalten.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(4)
        } label: {
            Label("So erreicht dich das iPhone", systemImage: "wifi")
        }
    }

    private var startupBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Agent starten, sobald die Server-App sich öffnet", isOn: $agent.startOnLaunch)
                Toggle("Server-App beim Anmelden öffnen", isOn: Binding(get: { agent.openAtLogin }, set: { agent.setOpenAtLogin($0) }))
                Text("Beides zusammen: Der Mac ist nach dem Einschalten und Anmelden ohne weiteres Zutun für das iPhone da. Das Programm liegt dafür am besten im Ordner „Programme“.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(4)
        } label: {
            Label("Automatisch starten", systemImage: "power")
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
            Text(value).textSelection(.enabled)
            Spacer()
        }
    }
}

// MARK: Pairing / agent settings

/// The agent's own settings page (http://127.0.0.1:8765) inside the window: Wi-Fi pairing with the QR code, widgets,
/// everything the agent offers. Nothing of it is rebuilt here, so it always matches the installed agent version.
struct PairingView: View {
    @ObservedObject var agent: AgentController
    @State private var reload = 0

    var body: some View {
        VStack(spacing: 0) {
            if agent.state == .running {
                WebPanel(url: AgentController.settingsURL, reloadToken: reload)
            } else {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "iphone.gen3.slash").font(.system(size: 36)).foregroundStyle(.secondary)
                    Text(agent.state == .busy ? "Der Agent startet …" : "Der Agent läuft nicht.")
                        .foregroundStyle(.secondary)
                    if agent.state == .stopped { Button("Jetzt starten") { agent.start() } }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            ToolbarItem {
                Button { reload += 1 } label: { Label("Neu laden", systemImage: "arrow.clockwise") }
                    .disabled(agent.state != .running)
            }
            ToolbarItem {
                Button { NSWorkspace.shared.open(AgentController.settingsURL) } label: { Label("Im Browser öffnen", systemImage: "safari") }
                    .disabled(agent.state != .running)
            }
        }
    }
}

struct WebPanel: NSViewRepresentable {
    let url: URL
    let reloadToken: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.load(URLRequest(url: url))
        context.coordinator.token = reloadToken
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.token != reloadToken {
            context.coordinator.token = reloadToken
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    final class Coordinator { var token = 0 }
}

// MARK: Claude chat

struct ChatSettingsView: View {
    @ObservedObject var agent: AgentController

    var body: some View {
        Form {
            Section {
                Toggle("Claude-Chat fürs iPhone", isOn: $agent.chatEnabled)
                Text("Das iPhone schreibt mit Claude Code auf diesem Mac (dein Claude-Abo). Nachrichten laufen über die bestehende, verschlüsselte PhoneBox-Verbindung und sind mit dem Kopplungsschlüssel des iPhones signiert.")
                    .font(.callout).foregroundStyle(.secondary)
                if agent.chatEnabled && ChatRelay.claudePath() == nil {
                    Label("Claude Code ist nicht installiert", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section("Ordner") {
                LabeledContent("Chat-Ordner") {
                    HStack {
                        Text(agent.chatFolder.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Button("Ändern …") { agent.chooseChatFolder() }
                    }
                }
                LabeledContent("Projekte aus") {
                    HStack {
                        Text(ChatRelay.projectRoots().map(\.lastPathComponent).joined(separator: ", "))
                            .lineLimit(1).truncationMode(.middle)
                        Button("Ändern …") { agent.chooseProjectRoot() }
                    }
                }
            }
            .disabled(!agent.chatEnabled)
            Section("Verhalten") {
                Toggle("Claude darf Dateien bearbeiten", isOn: $agent.chatAllowEdits)
                Toggle("Claude antwortet auf Deutsch", isOn: $agent.chatGerman)
            }
            .disabled(!agent.chatEnabled)
        }
        .formStyle(.grouped)
    }
}

// MARK: Log

struct LogView: View {
    @State private var text = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? "Noch kein Log vorhanden." : text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                Color.clear.frame(height: 1).id("end")
            }
            .onChange(of: text) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .task {
            while !Task.isCancelled {
                let latest = await Task.detached { LogView.tail(AgentController.logURL) }.value
                if latest != text { text = latest }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .toolbar {
            ToolbarItem {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) } label: {
                    Label("Kopieren", systemImage: "doc.on.doc")
                }
                .disabled(text.isEmpty)
            }
            ToolbarItem {
                Button { NSWorkspace.shared.activateFileViewerSelecting([AgentController.logURL]) } label: {
                    Label("Im Finder zeigen", systemImage: "folder")
                }
            }
        }
    }

    /// The last ~64 KB of the log, cut at a line start.
    nonisolated static func tail(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 64 * 1024
        let start = size > window ? size - window : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        var string = String(decoding: data, as: UTF8.self)
        if start > 0, let newline = string.firstIndex(of: "\n") { string = String(string[string.index(after: newline)...]) }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Network

struct NetworkAddress: Identifiable, Equatable {
    let interface: String
    let ip: String
    var id: String { interface + ip }

    var label: String {
        if interface.hasPrefix("utun") { return "Tailscale/VPN" }
        return interface == "en0" ? "Adresse (WLAN/LAN)" : "Adresse (\(interface))"
    }
}

/// What the iPhone needs to find this Mac: its sharing name, its addresses and the Wi-Fi port from the agent's config.
@MainActor
final class NetworkInfo: ObservableObject {
    @Published private(set) var addresses: [NetworkAddress] = []
    @Published private(set) var hostName: String?
    @Published private(set) var port: Int?
    @Published private(set) var lanEnabled = false
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        Task.detached {
            let addresses = Self.ipv4Addresses()
            let host = ChatRelay.localHostName()
            let lan = Self.lanConfig()
            await MainActor.run {
                self.addresses = addresses
                self.hostName = host
                self.port = lan.port
                self.lanEnabled = lan.enabled
            }
        }
    }

    nonisolated static func lanConfig() -> (enabled: Bool, port: Int?) {
        let config = AgentController.support.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: config),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lan = (json["lan"] ?? json["Lan"]) as? [String: Any] else { return (false, nil) }
        return ((lan["enabled"] as? Bool) == true, lan["port"] as? Int)
    }

    /// IPv4 addresses of this Mac that a phone could use: Wi-Fi/Ethernet (en*) and Tailscale-style tunnels (100.x).
    nonisolated static func ipv4Addresses() -> [NetworkAddress] {
        var result: [NetworkAddress] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            let ip = String(cString: buffer)
            let isLAN = name.hasPrefix("en")
            let isTunnel = name.hasPrefix("utun") && ip.hasPrefix("100.")
            if (isLAN || isTunnel) && !ip.hasPrefix("169.254.") { result.append(NetworkAddress(interface: name, ip: ip)) }
        }
        return result
    }
}
