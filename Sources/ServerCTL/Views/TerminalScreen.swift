import SwiftUI
import AppKit
import UserNotifications

// MARK: - Models & Tab Manager

final class TerminalTabState: ObservableObject, Identifiable {
    let id = UUID()
    @Published var title: String
    @Published var terminal = PTYTerminalController()
    @Published var history: [String] = []
    @Published var historyCursor: Int? = nil
    @Published var cwd: String = "$HOME"
    @Published var execBusy = false
    @Published var initialDir: String?
    @Published var started = false

    init(title: String, initialDir: String? = nil) {
        self.title = title
        self.initialDir = initialDir
        if let dir = initialDir, !dir.isEmpty {
            self.cwd = "'\(dir.replacingOccurrences(of: "'", with: "'\\''"))'"
        }
    }
}

struct TerminalSnippet: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var command: String
    var category: String
    var hint: String
    var isCustom: Bool = false
}

private enum CustomSnippetsStore {
    private static let key = "stt.term.custom_snippets"

    static func load() -> [TerminalSnippet] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([TerminalSnippet].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ items: [TerminalSnippet]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - Main Terminal Screen View

struct TerminalScreen: View {
    var workingDirectory: String? = nil
    var showsHeader: Bool = true

    @EnvironmentObject var app: AppState

    // Multi-Tab Management
    @State private var tabs: [TerminalTabState] = []
    @State private var activeTabId: UUID?

    // UI Input State
    @State private var input = ""
    @State private var suggestionIndex = 0
    @FocusState private var inputFocused: Bool

    // Modals & Panels
    @State private var showHistory = false
    @State private var showSnippetsModal = false
    @State private var showAIAssistant = false
    @State private var copyFeedback = false

    // Output Search & Filtering
    @State private var showSearch = false
    @State private var searchQuery = ""
    @State private var isFilterMode = false

    // Custom Snippets
    @State private var customSnippets: [TerminalSnippet] = []

    private var activeTab: TerminalTabState? {
        tabs.first { $0.id == activeTabId } ?? tabs.first
    }

    private var historyKey: String {
        "stt.term.history.\(app.username)@\(app.host):\(app.port)"
    }

    private var suggestions: [CommandSuggestion] {
        guard let tab = activeTab else { return [] }
        return CommandCatalog.matches(input, history: tab.history)
    }

    private var showSuggestions: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !suggestions.isEmpty
    }

    private var safetyWarning: String? {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.contains("rm -rf /") || q.contains("rm -rf *") || q.hasPrefix("rm -rf ") {
            return "⚠️ Caution: Recursive forced deletion command detected."
        } else if q.contains("chmod 777") || q.contains("chmod -r 777") {
            return "⚠️ Caution: Opening full read/write/execute permissions to all users."
        } else if q.contains("mkfs") || q.contains("dd if=") {
            return "⚠️ Warning: Low-level disk formatting / block device write."
        } else if q.contains("drop database") || q.contains("drop table") {
            return "⚠️ Warning: Destructive database deletion query."
        } else if q.contains("systemctl stop ssh") || q.contains("service ssh stop") {
            return "⚠️ Caution: Stopping SSH service will disconnect your shell session!"
        }
        return nil
    }

    private var matchCountInfo: String {
        guard let raw = activeTab?.terminal.output, !searchQuery.isEmpty else { return "" }
        let q = searchQuery.lowercased()
        var count = 0
        raw.enumerateLines { line, _ in
            if line.lowercased().contains(q) { count += 1 }
        }
        return "\(count) line\(count == 1 ? "" : "s") matched"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if showsHeader {
                    PageHeader(
                        title: "Terminal",
                        subtitle: app.connectionLabel,
                        actions: AnyView(headerActions)
                    )
                } else {
                    compactHeader
                }

                tabBar

                if let err = activeTab?.terminal.error {
                    ErrorBanner(text: err) { startActiveTab() }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                if showSearch {
                    searchFilterBar
                }

                pathNavigatorBar

                outputPane
                    .padding(.bottom, 12)
            }

            // Command History Modal
            if showHistory, let tab = activeTab {
                STTModal(
                    title: "Command History",
                    subtitle: "Search and rerun previous commands in this session",
                    width: 640,
                    height: 520,
                    onClose: { showHistory = false }
                ) {
                    CommandHistoryPanel(
                        commands: Binding(
                            get: { tab.history },
                            set: { tab.history = $0 }
                        ),
                        onRun: { cmd in
                            showHistory = false
                            input = cmd
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                inputFocused = true
                                submit()
                            }
                        },
                        onInsert: { cmd in
                            showHistory = false
                            input = cmd
                            inputFocused = true
                        },
                        onClear: {
                            tab.history = []
                            CommandHistoryStore.save(tab.history, key: historyKey)
                        }
                    )
                }
                .zIndex(20)
            }

            // Snippets Library Modal
            if showSnippetsModal {
                STTModal(
                    title: "Command Snippets Library",
                    subtitle: "Browse preset commands or save custom presets",
                    width: 680,
                    height: 560,
                    onClose: { showSnippetsModal = false }
                ) {
                    SnippetsLibraryPanel(
                        customSnippets: $customSnippets,
                        onExecute: { cmd in
                            showSnippetsModal = false
                            input = cmd
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                inputFocused = true
                                submit()
                            }
                        },
                        onInsert: { cmd in
                            showSnippetsModal = false
                            input = cmd
                            inputFocused = true
                        }
                    )
                }
                .zIndex(20)
            }

            // AI Assistant Sheet Modal
            if showAIAssistant {
                STTModal(
                    title: "AI Command Assistant",
                    subtitle: "Convert natural language intent into Linux commands",
                    width: 640,
                    height: 520,
                    onClose: { showAIAssistant = false }
                ) {
                    AIAssistantPanel(
                        onSelectCommand: { cmd in
                            showAIAssistant = false
                            input = cmd
                            inputFocused = true
                        }
                    )
                }
                .zIndex(20)
            }
        }
        .onAppear {
            customSnippets = CustomSnippetsStore.load()
            let initialDir = app.pendingTerminalDirectory ?? workingDirectory
            app.pendingTerminalDirectory = nil
            if tabs.isEmpty {
                let initialTitle: String
                if let dir = initialDir, !dir.isEmpty {
                    let folder = (dir as NSString).lastPathComponent
                    initialTitle = "Session 1 (\(folder.isEmpty ? "/" : folder))"
                } else {
                    initialTitle = "Session 1"
                }
                addNewTab(workingDir: initialDir, title: initialTitle)
            } else if let dir = initialDir, !dir.isEmpty {
                addNewTab(workingDir: dir)
            }
            if !app.pendingTerminalCommand.isEmpty {
                let cmd = app.pendingTerminalCommand
                app.pendingTerminalCommand = ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    quickRunCommand(cmd)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                inputFocused = true
            }
        }
        .onChange(of: app.pendingTerminalDirectory) { _, newDir in
            guard let dir = newDir, !dir.isEmpty else { return }
            app.pendingTerminalDirectory = nil
            addNewTab(workingDir: dir)
        }
        .onChange(of: app.pendingTerminalCommand) { _, newCmd in
            guard !newCmd.isEmpty else { return }
            let cmd = newCmd
            app.pendingTerminalCommand = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                quickRunCommand(cmd)
            }
        }
        .onChange(of: input) { _, _ in
            suggestionIndex = 0
        }
    }

    // MARK: - Subviews & Controls

    private var headerActions: some View {
        HStack(spacing: 8) {
            STTButton(
                title: "Launch Native Terminal",
                symbol: "square.and.arrow.up.forward",
                kind: .primary
            ) {
                NativeTerminalLauncher.launch(
                    host: app.host,
                    port: app.port,
                    username: app.username,
                    workingDirectory: activeTab?.initialDir ?? workingDirectory,
                    controlPath: app.session.activeControlPath,
                    keyPath: app.authMethod == .pemKey ? app.keyPath : nil
                )
            }
            .help("Open real session directly in macOS Terminal.app")

            STTButton(
                title: (activeTab?.terminal.connected ?? false) ? "Connected" : "Reconnect",
                symbol: "arrow.clockwise",
                kind: .outline
            ) {
                startActiveTab()
            }

            STTButton(title: "Snippets", symbol: "text.quote", kind: .outline) {
                showSnippetsModal = true
            }
            .help("Open Snippet Presets Library")

            STTButton(title: "AI Helper", symbol: "sparkles", kind: .outline) {
                showAIAssistant = true
            }
            .help("Natural Language Command Helper")

            STTButton(title: "History", symbol: "clock.arrow.circlepath", kind: .outline) {
                showHistory = true
            }
            .help("Search command history")

            HStack(spacing: 2) {
                Button {
                    app.updateTerminalFontSize(max(10.0, app.terminalFontSize - 1.0))
                } label: {
                    Text("A-")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                        .frame(width: 24, height: 26)
                        .background(STT.zinc800)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)

                Button {
                    app.updateTerminalFontSize(min(24.0, app.terminalFontSize + 1.0))
                } label: {
                    Text("A+")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                        .frame(width: 24, height: 26)
                        .background(STT.zinc800)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
            }

            Menu {
                Button("Copy Output Text") { copyTerminalOutput() }
                Button("Export Log File (.log)") { exportOutputLog() }
                Divider()
                Button("Clear Output") { activeTab?.terminal.clear() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copyFeedback ? "checkmark" : "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                    Text(copyFeedback ? "Copied!" : "Export")
                        .font(STT.monoSm)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(STT.zinc800)
                .foregroundStyle(copyFeedback ? STT.emerald : STT.zinc200)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc700, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
        }
    }

    private var compactHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(STT.cyan)
            Text(workingDirectory ?? "Remote shell")
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc400)
                .lineLimit(1)
            Circle()
                .fill((activeTab?.terminal.connected ?? false) ? STT.emerald : STT.amber)
                .frame(width: 7, height: 7)
            Text((activeTab?.terminal.connected ?? false) ? "live" : "exec")
                .font(STT.monoXs)
                .foregroundStyle((activeTab?.terminal.connected ?? false) ? STT.emerald : STT.amber)
            Spacer()
            headerActions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1).allowsHitTesting(false) }
    }

    // MARK: - Multi-Tab Bar

    private var tabBar: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(tabs) { tab in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(tab.terminal.connected ? STT.emerald : STT.zinc600)
                                .frame(width: 6, height: 6)
                            Text(tab.title)
                                .font(STT.monoSm)
                                .foregroundStyle(tab.id == activeTabId ? STT.zinc100 : STT.zinc400)
                                .lineLimit(1)

                            if tabs.count > 1 {
                                Button {
                                    closeTab(tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(STT.zinc500)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(tab.id == activeTabId ? STT.zinc800 : STT.zinc900.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(tab.id == activeTabId ? app.accent.opacity(0.7) : STT.zinc800, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            activeTabId = tab.id
                            inputFocused = true
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            Button {
                addNewTab()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text("New Tab")
                        .font(STT.monoXs)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(STT.zinc900)
                .foregroundStyle(STT.zinc300)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 16)
        }
        .padding(.vertical, 6)
        .background(STT.bg)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    // MARK: - Search & Filter Bar

    private var searchFilterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(STT.cyan)

            TextField("Search in terminal output…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(STT.mono)
                .foregroundStyle(STT.zinc100)

            if !searchQuery.isEmpty {
                Text(matchCountInfo)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)

                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(STT.zinc500)
                }
                .buttonStyle(.plain)
            }

            Toggle(isOn: $isFilterMode) {
                Text("Filter Lines Only")
                    .font(STT.monoXs)
                    .foregroundStyle(isFilterMode ? STT.cyan : STT.zinc400)
            }
            .toggleStyle(.checkbox)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: - Path Navigator Bar

    private var pathNavigatorBar: some View {
        HStack(spacing: 6) {
            Text("Quick Path:")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    let shortcuts = ["~", "/var/www", "/etc/nginx", "/var/log", "/tmp", "/opt", "/etc"]
                    ForEach(shortcuts, id: \.self) { path in
                        Button {
                            executeDirectoryJump(path)
                        } label: {
                            Text(path)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.cyan)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: - Output Pane

    private var outputPane: some View {
        VStack(spacing: 0) {
            // Real macOS Window Titlebar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 255/255, green: 95/255, blue: 86/255)).frame(width: 10, height: 10)
                    Circle().fill(Color(red: 255/255, green: 189/255, blue: 46/255)).frame(width: 10, height: 10)
                    Circle().fill(Color(red: 39/255, green: 201/255, blue: 63/255)).frame(width: 10, height: 10)
                }
                Spacer()
                Text(terminalHeaderTitle)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill((activeTab?.terminal.connected ?? false) ? STT.emerald : STT.amber)
                        .frame(width: 6, height: 6)
                    Text((activeTab?.terminal.connected ?? false) ? "live PTY shell" : "disconnected")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(STT.zinc950)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if tabs.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Initializing terminal session…")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc400)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255))
            } else {
                ZStack {
                    ForEach(tabs) { tab in
                        RealTerminalView(
                            terminalController: tab.terminal,
                            fontSize: app.terminalFontSize,
                            onCommandSubmitted: { cmd in
                                CommandHistoryStore.push(cmd, onto: &tab.history, key: historyKey)
                            }
                        )
                        .opacity(tab.id == activeTabId ? 1 : 0)
                        .allowsHitTesting(tab.id == activeTabId)
                        .zIndex(tab.id == activeTabId ? 1 : 0)
                    }
                }
                .background(Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var terminalPromptPrefix: String {
        let user = app.username.isEmpty ? "user" : app.username
        let host = app.host.isEmpty ? "server" : app.host
        let promptSymbol = app.sudoActive ? "#" : "$"
        let folder: String
        if let dir = activeTab?.initialDir ?? workingDirectory, !dir.isEmpty {
            folder = (dir as NSString).lastPathComponent
        } else {
            folder = "~"
        }
        return "\(user)@\(host):~/\(folder)\(promptSymbol)"
    }

    private var terminalHeaderTitle: String {
        if let dir = activeTab?.initialDir ?? workingDirectory, !dir.isEmpty {
            return "zsh — \((dir as NSString).lastPathComponent)"
        }
        return "zsh — \(app.host)"
    }



    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, item in
                Button {
                    input = item.command
                    suggestionIndex = i
                    inputFocused = true
                } label: {
                    HStack(spacing: 10) {
                        Text(item.command)
                            .font(STT.mono)
                            .foregroundStyle(i == suggestionIndex ? app.accent : STT.zinc100)
                            .lineLimit(1)
                        Spacer()
                        Text(item.hint)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(i == suggestionIndex ? STT.zinc800 : Color.clear)
                }
                .buttonStyle(.plain)
            }
        }
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Logic & Actions

    private func addNewTab(workingDir: String? = nil, title: String? = nil) {
        let count = tabs.count + 1
        let dirToUse = workingDir ?? workingDirectory
        let folderName = dirToUse != nil && !dirToUse!.isEmpty ? (dirToUse! as NSString).lastPathComponent : nil
        let tabTitle = title ?? (folderName != nil ? "Terminal (\(folderName!))" : "Session \(count)")
        let newTab = TerminalTabState(title: tabTitle, initialDir: dirToUse)
        newTab.history = CommandHistoryStore.load(historyKey)
        tabs.append(newTab)
        activeTabId = newTab.id
        startTab(newTab)
    }

    private func closeTab(_ id: UUID) {
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            tabs[idx].terminal.stop()
            tabs.remove(at: idx)
            if activeTabId == id {
                activeTabId = tabs.last?.id
            }
            if tabs.isEmpty {
                addNewTab()
            }
        }
    }

    private func startActiveTab() {
        guard let tab = activeTab else { return }
        startTab(tab)
    }

    private func startTab(_ tab: TerminalTabState) {
        let targetDir = tab.initialDir ?? workingDirectory
        do {
            let args = try app.session.sshArgumentsForShell(workingDirectory: targetDir)
            tab.terminal.start(arguments: args, sudoPassword: app.session.terminalSudoPassword())
            tab.started = true

            if let dir = targetDir, !dir.isEmpty {
                tab.cwd = dir
            }
        } catch {
            tab.terminal.error = error.localizedDescription
        }
        inputFocused = true
    }

    private func submit() {
        let cmd = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tab = activeTab, !cmd.isEmpty else { return }

        CommandHistoryStore.push(cmd, onto: &tab.history, key: historyKey)
        tab.historyCursor = nil
        input = ""
        suggestionIndex = 0

        if tab.terminal.connected {
            _ = tab.terminal.sendCommand(cmd)
        } else {
            Task { await runExec(cmd, on: tab, echoCommand: true) }
        }
    }

    private func quickRunCommand(_ cmd: String) {
        if let tab = activeTab, tab.terminal.connected {
            _ = tab.terminal.sendCommand(cmd)
            CommandHistoryStore.push(cmd, onto: &tab.history, key: historyKey)
        } else {
            input = cmd
            submit()
        }
    }

    private func executeDirectoryJump(_ path: String) {
        let cmd = "cd \(path)"
        quickRunCommand(cmd)
    }

    private func acceptSuggestion() {
        guard showSuggestions, suggestions.indices.contains(suggestionIndex) else { return }
        input = suggestions[suggestionIndex].command
    }

    private func recallHistory(older: Bool) {
        guard let tab = activeTab, !tab.history.isEmpty else { return }
        if older {
            let next = min((tab.historyCursor ?? -1) + 1, tab.history.count - 1)
            tab.historyCursor = next
            input = tab.history[next]
        } else if let cursor = tab.historyCursor {
            if cursor == 0 {
                tab.historyCursor = nil
                input = ""
            } else {
                tab.historyCursor = cursor - 1
                input = tab.history[cursor - 1]
            }
        }
    }

    private func runExec(_ cmd: String, on tab: TerminalTabState, echoCommand: Bool = true) async {
        let startTime = Date()
        tab.execBusy = true
        defer { tab.execBusy = false }

        let marker = "__SCTL_META__"
        let script = """
        cd \(tab.cwd) >/dev/null 2>&1 || cd "$HOME" || true
        \(cmd)
        STATUS=$?
        printf '\\n\(marker)%s %s\\n' "$(pwd)" "$STATUS"
        """
        if echoCommand {
            tab.terminal.appendOutput("\n\(app.sudoActive ? "#" : "$") \(cmd)\n")
        }
        let result = await app.session.execAllowFail(script, timeout: 90)
        var text = [result.stdout, result.stderr].joined(separator: "\n")
        if let range = text.range(of: marker) {
            let meta = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            text = String(text[..<range.lowerBound])
            let parts = meta.split(separator: " ", maxSplits: 1).map(String.init)
            if let path = parts.first, path.hasPrefix("/") {
                tab.cwd = "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
            }
        }
        let cleaned = PTYTerminalController.stripANSI(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            tab.terminal.appendOutput(cleaned + "\n")
        } else if result.status != 0 {
            tab.terminal.appendOutput("command failed (exit \(result.status))\n")
        }

        let duration = Date().timeIntervalSince(startTime)
        if duration > 8.0 {
            sendCompletionNotification(command: cmd, status: result.status, durationSeconds: duration)
        }
    }

    private func sendCompletionNotification(command: String, status: Int32, durationSeconds: Double) {
        let statusStr = status == 0 ? "✅ Success" : "❌ Exit \(status)"
        let title = "Terminal Command Completed"
        let body = "'\(command)' finished in \(String(format: "%.1f", durationSeconds))s (\(statusStr))"
        NotificationManager.shared.sendNotification(title: title, body: body, cooldownSeconds: 0)
    }

    private func copyTerminalOutput() {
        guard let output = activeTab?.terminal.output else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
        copyFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copyFeedback = false
        }
    }

    private func exportOutputLog() {
        guard let output = activeTab?.terminal.output, !output.isEmpty else { return }
        let savePanel = NSSavePanel()
        savePanel.title = "Export Terminal Output"
        savePanel.nameFieldStringValue = "terminal-\(Int(Date().timeIntervalSince1970)).log"
        savePanel.allowedContentTypes = [.plainText]
        savePanel.begin { result in
            if result == .OK, let url = savePanel.url {
                try? output.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}

// MARK: - UI Components & Custom Button Styles

private struct PillButtonStyle: ButtonStyle {
    var color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(STT.monoXs)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(configuration.isPressed ? 0.25 : 0.1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.4), lineWidth: 1))
    }
}

private struct CommandSuggestion: Identifiable, Hashable {
    var command: String
    var hint: String
    var fromHistory: Bool = false
    var id: String { (fromHistory ? "h:" : "c:") + command }
}

private enum CommandCatalog {
    static let common: [CommandSuggestion] = [
        .init(command: "ls -la", hint: "List files with details"),
        .init(command: "pwd", hint: "Print working directory"),
        .init(command: "cd /var/www", hint: "Go to projects root"),
        .init(command: "cd ~", hint: "Go to home"),
        .init(command: "whoami", hint: "Current user"),
        .init(command: "uname -a", hint: "Kernel and OS"),
        .init(command: "df -h", hint: "Disk usage"),
        .init(command: "free -h", hint: "Memory usage"),
        .init(command: "top -bn1 | head", hint: "Process snapshot"),
        .init(command: "htop", hint: "Interactive process view"),
        .init(command: "ss -tulpn", hint: "Listening ports"),
        .init(command: "uptime", hint: "Load and uptime"),
        .init(command: "docker ps", hint: "Running containers"),
        .init(command: "docker ps -a", hint: "All containers"),
        .init(command: "docker images", hint: "Local images"),
        .init(command: "docker logs -f --tail 200", hint: "Follow container logs"),
        .init(command: "docker system prune -af", hint: "Clean unused containers & images"),
        .init(command: "pm2 list", hint: "List PM2 processes"),
        .init(command: "pm2 logs", hint: "Follow PM2 logs"),
        .init(command: "pm2 restart all", hint: "Restart all processes"),
        .init(command: "nginx -t", hint: "Test nginx config"),
        .init(command: "systemctl status nginx", hint: "Nginx service status"),
        .init(command: "git status", hint: "Working tree status"),
        .init(command: "git pull", hint: "Fetch and merge"),
        .init(command: "tail -n 100 -f /var/log/syslog", hint: "Follow syslog"),
        .init(command: "cat /etc/os-release", hint: "OS release info"),
        .init(command: "apt update", hint: "Refresh apt packages"),
        .init(command: "clear", hint: "Clear local output")
    ]

    static func matches(_ query: String, history: [String]) -> [CommandSuggestion] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var seen = Set<String>()
        var rows: [CommandSuggestion] = []

        for cmd in history where cmd.lowercased().contains(q) {
            if seen.insert(cmd).inserted {
                rows.append(.init(command: cmd, hint: "History", fromHistory: true))
            }
        }
        for item in common {
            let hit = item.command.lowercased().hasPrefix(q)
                || item.command.lowercased().contains(q)
                || item.hint.lowercased().contains(q)
            if hit, seen.insert(item.command).inserted {
                rows.append(item)
            }
        }
        return Array(rows.prefix(8))
    }
}

private enum CommandHistoryStore {
    static func load(_ key: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ items: [String], key: String) {
        UserDefaults.standard.set(items, forKey: key)
    }

    static func push(_ command: String, onto items: inout [String], key: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        items.removeAll { $0 == cmd }
        items.insert(cmd, at: 0)
        if items.count > 300 { items = Array(items.prefix(300)) }
        save(items, key: key)
    }
}

// MARK: - Command History Panel

private struct CommandHistoryPanel: View {
    @Binding var commands: [String]
    var onRun: (String) -> Void
    var onInsert: (String) -> Void
    var onClear: () -> Void
    @State private var query = ""

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return commands }
        return commands.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc500)
                TextField("Search commands…", text: $query)
                    .textFieldStyle(.plain)
                    .font(STT.mono)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(STT.zinc600)
                    }
                    .buttonStyle(.plain)
                }
                Text("\(filtered.count)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            .padding(12)

            if filtered.isEmpty {
                Text(commands.isEmpty ? "No commands yet — run something in the terminal" : "No matches")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc600)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered, id: \.self) { cmd in
                            HStack(spacing: 8) {
                                Text(cmd)
                                    .font(STT.mono)
                                    .foregroundStyle(STT.zinc200)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("Insert") { onInsert(cmd) }
                                    .font(.system(size: 11, weight: .medium))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(STT.zinc400)
                                Button("Run") { onRun(cmd) }
                                    .font(.system(size: 11, weight: .semibold))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(STT.cyan)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                            .onTapGesture { onInsert(cmd) }
                            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                STTButton(title: "Clear history", symbol: "trash", kind: .ghost, enabled: !commands.isEmpty, action: onClear)
            }
            .padding(12)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
    }
}

// MARK: - Snippets Library Panel

private struct SnippetsLibraryPanel: View {
    @Binding var customSnippets: [TerminalSnippet]
    var onExecute: (String) -> Void
    var onInsert: (String) -> Void

    @State private var selectedCategory = "All"
    @State private var searchQuery = ""
    @State private var showAddCustom = false

    @State private var newTitle = ""
    @State private var newCommand = ""
    @State private var newCategory = "Custom"
    @State private var newHint = ""

    private let categories = ["All", "Web & Proxy", "Docker", "System & Stats", "Processes", "Custom"]

    private let defaultSnippets: [TerminalSnippet] = [
        .init(title: "Nginx Test & Reload", command: "nginx -t && systemctl reload nginx", category: "Web & Proxy", hint: "Validate config then reload service"),
        .init(title: "Certbot Renew SSL", command: "certbot renew --dry-run", category: "Web & Proxy", hint: "Dry-run test SSL cert renewal"),
        .init(title: "Docker Prune System", command: "docker system prune -af", category: "Docker", hint: "Delete stopped containers, unused networks & images"),
        .init(title: "Docker Container Stats", command: "docker stats --no-stream", category: "Docker", hint: "Snapshot of CPU/memory usage per container"),
        .init(title: "Docker Container Logs", command: "docker logs --tail 200 -f $(docker ps -q -n 1)", category: "Docker", hint: "Follow logs of newest running container"),
        .init(title: "Disk Usage Summary", command: "df -h && du -sh /var/log/* 2>/dev/null | sort -hr | head -n 10", category: "System & Stats", hint: "Inspect disk partition space and top log directories"),
        .init(title: "Memory & Swap Info", command: "free -h && swapon --show", category: "System & Stats", hint: "Show free and used physical memory + swap"),
        .init(title: "Listening TCP Ports", command: "ss -tulpn | grep LISTEN", category: "System & Stats", hint: "List processes listening on active ports"),
        .init(title: "PM2 Process Status", command: "pm2 list && pm2 status", category: "Processes", hint: "Show status of Node.js app processes"),
        .init(title: "PM2 Restart All Apps", command: "pm2 restart all", category: "Processes", hint: "Restart all PM2 managed processes"),
        .init(title: "Follow System Logs", command: "journalctl -xe -f -n 100", category: "System & Stats", hint: "Tail systemd journal logs")
    ]

    private var allSnippets: [TerminalSnippet] {
        defaultSnippets + customSnippets
    }

    private var filteredSnippets: [TerminalSnippet] {
        allSnippets.filter { item in
            let catMatch = selectedCategory == "All" || item.category == selectedCategory
            let queryMatch = searchQuery.isEmpty ||
                item.title.localizedCaseInsensitiveContains(searchQuery) ||
                item.command.localizedCaseInsensitiveContains(searchQuery) ||
                item.hint.localizedCaseInsensitiveContains(searchQuery)
            return catMatch && queryMatch
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc500)
                TextField("Search snippet presets…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(STT.mono)

                Spacer()

                STTButton(title: "Add Custom Snippet", symbol: "plus", kind: .primary) {
                    showAddCustom.toggle()
                }
            }
            .padding(12)

            HStack(spacing: 6) {
                ForEach(categories, id: \.self) { cat in
                    Button {
                        selectedCategory = cat
                    } label: {
                        Text(cat)
                            .font(STT.monoXs)
                            .foregroundStyle(selectedCategory == cat ? STT.cyan : STT.zinc400)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selectedCategory == cat ? STT.cyan.opacity(0.12) : STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selectedCategory == cat ? STT.cyan.opacity(0.5) : STT.zinc800, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if showAddCustom {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New Custom Snippet")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc100)

                    HStack(spacing: 8) {
                        TextField("Title (e.g. Flush Redis Cache)", text: $newTitle)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(6)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                        TextField("Command (e.g. redis-cli flushall)", text: $newCommand)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(6)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                    }

                    HStack {
                        TextField("Description / Hint", text: $newHint)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(6)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                        STTButton(title: "Save Snippet", symbol: "checkmark", kind: .primary, enabled: !newTitle.isEmpty && !newCommand.isEmpty) {
                            let snip = TerminalSnippet(title: newTitle, command: newCommand, category: "Custom", hint: newHint, isCustom: true)
                            customSnippets.append(snip)
                            CustomSnippetsStore.save(customSnippets)
                            newTitle = ""
                            newCommand = ""
                            newHint = ""
                            showAddCustom = false
                        }
                    }
                }
                .padding(12)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredSnippets) { snip in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(snip.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(STT.zinc100)

                                    Text(snip.category)
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.cyan)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(STT.cyan.opacity(0.1))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }

                                Text(snip.command)
                                    .font(STT.mono)
                                    .foregroundStyle(STT.amber)
                                    .lineLimit(1)

                                if !snip.hint.isEmpty {
                                    Text(snip.hint)
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc500)
                                }
                            }

                            Spacer()

                            if snip.isCustom {
                                Button {
                                    customSnippets.removeAll { $0.id == snip.id }
                                    CustomSnippetsStore.save(customSnippets)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(STT.rose)
                                }
                                .buttonStyle(.plain)
                            }

                            STTButton(title: "Insert", symbol: "square.and.pencil", kind: .outline) {
                                onInsert(snip.command)
                            }

                            STTButton(title: "Run", symbol: "play.fill", kind: .primary) {
                                onExecute(snip.command)
                            }
                        }
                        .padding(12)
                        .background(STT.card)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
                .padding(12)
            }
        }
    }
}

// MARK: - AI Assistant Panel

private struct AIAssistantRecipe: Identifiable {
    let id = UUID()
    let intent: String
    let command: String
    let explanation: String
}

@MainActor
final class AIAssistantState: ObservableObject {
    @Published var userPrompt = ""
    @Published var isGenerating = false
    @Published var aiResult: GeminiTerminalCommandResponse? = nil
    @Published var errorMessage: String? = nil

    func generate(app: AppState) {
        guard !userPrompt.isEmpty else { return }
        errorMessage = nil

        if app.hasGeminiApiKey {
            isGenerating = true
            Task {
                do {
                    let result = try await GeminiService.shared.generateTerminalCommand(
                        userPrompt: userPrompt,
                        osInfo: "Linux / macOS server",
                        apiKey: app.geminiApiKey
                    )
                    await MainActor.run {
                        self.aiResult = result
                        self.isGenerating = false
                    }
                } catch {
                    await MainActor.run {
                        self.errorMessage = error.localizedDescription
                        self.isGenerating = false
                    }
                }
            }
        } else {
            let p = userPrompt.lowercased()
            let cmd: String
            let exp: String
            let risk: String

            if p.contains("log") && p.contains("large") {
                cmd = "find /var/log -type f -name \"*.log\" -size +50M -exec ls -lh {} \\; | sort -k 5 -hr"
                exp = "Finds log files larger than 50MB and sorts them by size."
                risk = "safe"
            } else if p.contains("port") || p.contains("listen") {
                cmd = "ss -tulpn | grep LISTEN"
                exp = "Lists all listening TCP/UDP ports and assigned process PIDs."
                risk = "safe"
            } else if p.contains("disk") || p.contains("space") {
                cmd = "df -h && du -sh /* 2>/dev/null | sort -hr | head -n 10"
                exp = "Displays disk usage overview and top consumed root directories."
                risk = "safe"
            } else if p.contains("process") || p.contains("cpu") {
                cmd = "ps aux --sort=-%cpu | head -n 15"
                exp = "Lists top 15 CPU consuming processes."
                risk = "safe"
            } else if p.contains("memory") || p.contains("ram") {
                cmd = "ps aux --sort=-%mem | head -n 15"
                exp = "Lists top 15 memory consuming processes."
                risk = "safe"
            } else if p.contains("kill") {
                cmd = "pkill -9 -f <process_name>"
                exp = "Sends SIGKILL signal to matching processes."
                risk = "destructive"
            } else {
                cmd = "grep -rnw '/var/log/' -e '\(userPrompt)' 2>/dev/null"
                exp = "Searches for matching text pattern in log directory."
                risk = "safe"
            }
            aiResult = GeminiTerminalCommandResponse(command: cmd, explanation: exp, riskLevel: risk)
        }
    }
}

struct AIAssistantPanel: View {
    var onSelectCommand: (String) -> Void
    @EnvironmentObject var app: AppState
    @StateObject private var state = AIAssistantState()

    private let recipes: [AIAssistantRecipe] = [
        .init(intent: "Find files larger than 100MB", command: "find / -type f -size +100M 2>/dev/null", explanation: "Scans file system for large files, suppressing permission denied warnings"),
        .init(intent: "Check listening ports & PID", command: "ss -tulpn | grep LISTEN", explanation: "Shows all active TCP/UDP ports and the process handling each port"),
        .init(intent: "Kill process using specific port (e.g. 8080)", command: "fuser -k 8080/tcp", explanation: "Sends termination signal to process bound to port 8080"),
        .init(intent: "Check SSL certificate expiration date", command: "echo | openssl s_client -servername domain.com -connect domain.com:443 2>/dev/null | openssl x509 -noout -dates", explanation: "Fetches SSL certificate details directly from host and displays validity dates"),
        .init(intent: "Compress directory to .tar.gz", command: "tar -czvf archive.tar.gz /path/to/folder", explanation: "Creates a gzip compressed tar archive of specified directory"),
        .init(intent: "Find files modified in last 24 hours", command: "find . -type f -mtime -1", explanation: "Lists all files under current directory modified within 1 day"),
        .init(intent: "Watch live CPU & RAM per process", command: "top -o %CPU -bn1 | head -n 20", explanation: "Outputs snapshot of top CPU consuming processes")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Describe what you want to achieve:")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc200)
                    Spacer()
                    if app.hasGeminiApiKey {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10))
                                .foregroundStyle(STT.emerald)
                            Text("Gemini AI Active")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.emerald)
                        }
                    } else {
                        Text("Gemini API key missing (Using templates)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.amber)
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(STT.cyan)

                    TextField("e.g. find top 10 largest log files in /var/log", text: $state.userPrompt)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                        .onSubmit { state.generate(app: app) }

                    STTButton(
                        title: state.isGenerating ? "Generating..." : "Generate",
                        symbol: state.isGenerating ? "arrow.triangle.2.circlepath" : "bolt.fill",
                        kind: .primary,
                        enabled: !state.userPrompt.isEmpty && !state.isGenerating
                    ) {
                        state.generate(app: app)
                    }
                }
                .padding(10)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if let err = state.errorMessage {
                ErrorBanner(text: err)
                    .padding(.horizontal, 16)
            }

            if let result = state.aiResult {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Suggested Command:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                        Spacer()
                        riskBadge(result.riskLevel)
                    }

                    Text(result.command)
                        .font(STT.mono)
                        .foregroundStyle(STT.amber)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc950)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    Text(result.explanation)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc300)

                    HStack {
                        Spacer()
                        STTButton(title: "Use Command", symbol: "arrow.right.circle.fill", kind: .primary) {
                            onSelectCommand(result.command)
                        }
                    }
                }
                .padding(12)
                .background(STT.emerald.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                .padding(.horizontal, 16)
            }

            Text("Quick Recipe Templates:")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(STT.zinc300)
                .padding(.horizontal, 16)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(recipes) { recipe in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(recipe.intent)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(STT.zinc100)
                                Spacer()
                                STTButton(title: "Insert", symbol: "plus", kind: .outline) {
                                    onSelectCommand(recipe.command)
                                }
                            }

                            Text(recipe.command)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.cyan)

                            Text(recipe.explanation)
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                        .padding(10)
                        .background(STT.card)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder
    private func riskBadge(_ level: String) -> some View {
        let l = level.lowercased()
        if l == "destructive" || l == "danger" {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.shield.fill")
                Text("DESTRUCTIVE")
            }
            .font(STT.monoXs)
            .foregroundStyle(STT.rose)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(STT.rose.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if l == "caution" || l == "warning" {
            HStack(spacing: 4) {
                Image(systemName: "triangle.fill")
                Text("CAUTION")
            }
            .font(STT.monoXs)
            .foregroundStyle(STT.amber)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(STT.amber.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield.fill")
                Text("SAFE")
            }
            .font(STT.monoXs)
            .foregroundStyle(STT.emerald)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(STT.emerald.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}


