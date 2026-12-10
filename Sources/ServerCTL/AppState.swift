import Foundation
import Combine
import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General & Connection"
    case backup = "Cloud & Backup"
    case setup = "Server Setup"
    case security = "Security & Network"
    case health = "Health & Uptime"
    case taskManager = "Task Manager"
    case cron = "Cron Jobs"
    case users = "User Management"
    case storage = "Storage & Services"
    case packages = "System Packages (APT)"
    case github = "GitHub Integration"
    case gemini = "Gemini AI"
    case appPrefs = "App & Terminal"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .backup: return "arrow.triangle.2.circlepath.icloud.fill"
        case .setup: return "wrench.and.screwdriver"
        case .security: return "shield.checkerboard"
        case .health: return "heart.text.square"
        case .taskManager: return "cpu"
        case .cron: return "clock.arrow.2.circlepath"
        case .users: return "person.2.fill"
        case .storage: return "internaldrive"
        case .packages: return "shippingbox"
        case .github: return "key.fill"
        case .gemini: return "sparkles"
        case .appPrefs: return "terminal"
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case dashboard, files, projects, pm2, benchmark, docker, mongo, valkey, nginx, terminal, sessions, tunnels, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .files: return "Files"
        case .projects: return "Projects"
        case .pm2: return "PM2"
        case .benchmark: return "Benchmark"
        case .docker: return "Docker"
        case .mongo: return "MongoDB"
        case .valkey: return "Valkey / Redis"
        case .nginx: return "Nginx"
        case .terminal: return "Terminal"
        case .sessions: return "Sessions"
        case .tunnels: return "SSH Tunnels"
        case .settings: return "Settings"
        }
    }

    var subtitle: String {
        switch self {
        case .dashboard: return "Server overview"
        case .files: return "Browse, download, upload, copy, move"
        case .projects: return "Git apps under projects root"
        case .pm2: return "Host process manager"
        case .benchmark: return "HTTP timing and resource use from PM2 logs"
        case .docker: return "Host containers"
        case .mongo: return "Browse data in Docker MongoDB"
        case .valkey: return "Browse data in Valkey & Redis"
        case .nginx: return "Web server & reverse proxy"
        case .terminal: return "Interactive SSH shell"
        case .sessions: return "Live users, SSH logins & session control"
        case .tunnels: return "Port forwarding between server and PC"
        case .settings: return "Connection & paths"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .files: return "folder"
        case .projects: return "server.rack"
        case .pm2: return "terminal"
        case .benchmark: return "speedometer"
        case .docker: return "shippingbox"
        case .mongo: return "cylinder.split.1x2"
        case .valkey: return "bolt.horizontal.fill"
        case .nginx: return "globe"
        case .terminal: return "chevron.left.forwardslash.chevron.right"
        case .sessions: return "person.2.fill"
        case .tunnels: return "arrow.triangle.swap"
        case .settings: return "gearshape"
        }
    }
}

struct Toast: Equatable {
    let message: String
    let isError: Bool
}

@MainActor
final class AppState: ObservableObject {
    @Published var isConnected = false
    @Published var connecting = false
    @Published var connectError = ""
    @Published var page: Page = .dashboard
    @Published var settingsTab: SettingsTab = .general
    @Published var sidebarCollapsed = false
    @Published var toast: Toast?
    @Published var showBackupSheet = false
    @Published var activity: [ActivityItem] = []
    @Published var projectsRoot = UserDefaults.standard.string(forKey: "stt.projectsRoot") ?? "/var/www"
    @Published var terminalFontSize: Double = UserDefaults.standard.double(forKey: "stt.terminalFontSize") == 0 ? 13.0 : UserDefaults.standard.double(forKey: "stt.terminalFontSize")
    @Published var refreshInterval: Int = UserDefaults.standard.object(forKey: "stt.refreshInterval") == nil ? 5 : UserDefaults.standard.integer(forKey: "stt.refreshInterval")
    @Published var pendingTerminalCommand: String = ""
    @Published var pendingTerminalDirectory: String? = nil
    @Published var defaultShell: String = UserDefaults.standard.string(forKey: "stt.defaultShell") ?? "/bin/bash"
    @Published var autoScrollTerminal: Bool = UserDefaults.standard.object(forKey: "stt.autoScrollTerminal") == nil ? true : UserDefaults.standard.bool(forKey: "stt.autoScrollTerminal")

    @Published var cronJobs: [CronJob] = []
    @Published var cronLogs: String = ""
    @Published var loadingCronJobs: Bool = false
    @Published var loadingCronLogs: Bool = false

    // MARK: - Active Sessions & Logins
    @Published var activeSessions: [ActiveUserSession] = []
    @Published var loginHistory: [LoginAuditEntry] = []
    @Published var failedLogins: [FailedLoginEntry] = []
    @Published var loadingSessions: Bool = false
    @Published var terminatingSessionId: String? = nil
    private var knownSessionKeys: Set<String> = []
    private var hasTrackedInitialSessions: Bool = false

    // MARK: - Server Setup & Package State
    @Published var serverSetupItems: [ServerSetupItem] = []
    @Published var loadingServerSetup: Bool = false
    @Published var lastSetupScanDate: Date? = nil

    @Published var host = UserDefaults.standard.string(forKey: "stt.host") ?? "010-p"
    @Published var port = UserDefaults.standard.string(forKey: "stt.port") ?? "49779"
    @Published var username = UserDefaults.standard.string(forKey: "stt.user") ?? "prabhat_stt"
    @Published var serverName = UserDefaults.standard.string(forKey: "stt.serverName") ?? ""
    @Published var serverColor: ServerColor = .slate
    @Published var authMethod: SSHAuthMethod = {
        if let raw = UserDefaults.standard.string(forKey: "stt.authMethod"),
           let method = SSHAuthMethod(rawValue: raw) {
            return method
        }
        return .password
    }()
    @Published var keyPath: String = UserDefaults.standard.string(forKey: "stt.keyPath") ?? ""
    @Published var password = ""
    @Published var rememberPassword = true
    @Published var useSudo = UserDefaults.standard.bool(forKey: "stt.sudo")
    @Published var sudoPassword = ""
    @Published var sudoActive = false
    @Published var savedServers: [SavedServer] = ServerStore.load()
    @Published var selectedServerID: String?
    @Published var mongoContainerID: String?
    @Published var mongoAvailable = false
    @Published var valkeyContainerID: String?
    @Published var valkeyAvailable = false
    @Published var benchmarkTarget = ""
    @Published var benchmarkSnapshots: [BenchmarkSnapshot] = []
    @Published var sloTargets: SLOTargets = SLOTargets()
    @Published var gitTokens: [GitToken] = []
    @Published var githubToken = ""
    @Published var githubTokenSaved = false

    @Published var geminiApiKey = ""
    @Published var geminiApiKeySaved = false

    // MARK: - Health & Uptime State
    @Published var healthAlertRules: [HealthAlertRule] = [
        HealthAlertRule(metricName: "CPU Usage", thresholdPercent: 85.0),
        HealthAlertRule(metricName: "Memory Usage", thresholdPercent: 90.0),
        HealthAlertRule(metricName: "Disk Usage", thresholdPercent: 90.0)
    ]
    @Published var uptimeTargets: [UptimeTarget] = [
        UptimeTarget(name: "Local HTTP Port 80", url: "http://localhost:80"),
        UptimeTarget(name: "Local Node Service", url: "http://localhost:3000")
    ]
    @Published var healthHistory: [HealthHistoryPoint] = []

    // MARK: - Security & Network State
    @Published var listeningPorts: [ListeningPortInfo] = []
    @Published var ufwRules: [UFWRuleInfo] = []
    @Published var ufwStatusText: String = "Status: inactive"
    @Published var sslCerts: [SSLCertInfo] = []
    @Published var loadingSecurity: Bool = false

    // MARK: - Dashboard & Deep-Linking State
    @Published var selectedProjectId: String? = nil
    @Published var selectedProjectEntry: ProjectEntry? = nil
    @Published var projectReturnPage: Page? = nil
    @Published var activeProjectTab: String = "overview"
    @Published var dashboardCpuHistory: [Double] = []
    @Published var dashboardRamHistory: [Double] = []
    @Published var lastCleanResult: SystemCleanResult?
    @Published var isCleaningSystem = false

    // MARK: - Swap & Storage State
    @Published var swapOverview: SwapOverview?
    @Published var loadingSwapOverview: Bool = false
    @Published var storageOverview: StorageOverview?
    @Published var loadingStorageOverview: Bool = false

    // MARK: - Cached Tab Data (Instant Load + Background Refresh)
    @Published var cachedPM2Processes: [PM2Process] = []
    @Published var cachedPM2Disk: PM2DiskUsage = PM2DiskUsage()
    @Published var cachedDockerContainers: [DockerContainer] = []
    @Published var cachedDockerImages: [DockerImageInfo] = []
    @Published var cachedDockerDisk: DockerDiskUsage = DockerDiskUsage()
    @Published var cachedProjectsByPath: [String: (parent: String?, entries: [ProjectEntry])] = [:]
    let session = SSHSession()
    let dockerTasks = DockerTaskCenter()
    let terminalJobs = TerminalJobCenter()
    let tunnelManager = SSHTunnelManager()
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?

    var currentServerKey: String {
        if let sid = selectedServerID, !sid.isEmpty {
            return sid
        }
        return "\(username)@\(host):\(port)"
    }

    var serverTitle: String {
        let name = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { return h }
        return "OpsDeck"
    }

    var connectionLabel: String {
        let name = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = name.isEmpty ? host : name
        var base = "\(label) · \(username)@\(host):\(port)"
        if authMethod == .pemKey {
            base += " · pem"
        }
        return sudoActive ? "\(base) · sudo" : base
    }

    var displayUser: String {
        sudoActive ? "root" : username
    }

    var accent: Color {
        sudoActive ? STT.rootAccent : STT.cyan
    }

    var defaultGitToken: GitToken? {
        gitTokens.first(where: { $0.isDefault }) ?? gitTokens.first
    }

    var hasGitHubToken: Bool {
        !gitTokens.isEmpty || githubTokenSaved || !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var githubTokenMasked: String {
        if let def = defaultGitToken {
            let t = def.token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count > 8 else { return "\(def.name) (Saved)" }
            return "\(def.name) (\(t.prefix(4))…\(t.suffix(4)))"
        }
        let t = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 8 else { return githubTokenSaved ? "Saved in Keychain" : "Not set" }
        return "\(t.prefix(4))…\(t.suffix(4))"
    }

    static let githubKeychainAccount = "github-pat"
    static let gitTokensMetaKey = "stt.git_tokens_meta_v1"

    var hasGeminiApiKey: Bool {
        geminiApiKeySaved || !geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var geminiApiKeyMasked: String {
        let k = geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k.count > 8 else { return geminiApiKeySaved ? "Saved in Keychain" : "Not set" }
        return "\(k.prefix(4))…\(k.suffix(4))"
    }

    static let geminiKeychainAccount = "gemini-api-key"

    func saveGeminiApiKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(account: Self.geminiKeychainAccount)
            geminiApiKey = ""
            geminiApiKeySaved = false
        } else {
            Keychain.save(password: trimmed, account: Self.geminiKeychainAccount)
            geminiApiKey = trimmed
            geminiApiKeySaved = true
        }
        BackupManager.shared.triggerAutoBackupIfEnabled(app: self)
    }

    func clearGeminiApiKey() {
        Keychain.delete(account: Self.geminiKeychainAccount)
        geminiApiKey = ""
        geminiApiKeySaved = false
    }

    init() {
        if UserDefaults.standard.object(forKey: "stt.refreshInterval_v2") == nil {
            refreshInterval = 1
            UserDefaults.standard.set(1, forKey: "stt.refreshInterval")
            UserDefaults.standard.set(true, forKey: "stt.refreshInterval_v2")
        }
        // v2 forced every install onto a 1s poll. That sudo loop was the top CPU process on a 2-core server.
        if UserDefaults.standard.object(forKey: "stt.refreshInterval_v3") == nil {
            if refreshInterval == 1 {
                refreshInterval = 5
                UserDefaults.standard.set(5, forKey: "stt.refreshInterval")
            }
            UserDefaults.standard.set(true, forKey: "stt.refreshInterval_v3")
        }
        NotificationManager.shared.requestAuthorization()
        let account = "\(username)@\(host):\(port)"
        if let saved = Keychain.password(account: account) {
            password = saved
        }
        if let saved = Keychain.password(account: "sudo:\(account)") {
            sudoPassword = saved
        }
        loadGitTokens()
        if let key = Keychain.password(account: Self.geminiKeychainAccount), !key.isEmpty {
            geminiApiKey = key
            geminiApiKeySaved = true
        }
        dockerTasks.onNotify = { [weak self] message, isError in
            self?.showToast(message, isError: isError)
            let action: String
            if message.lowercased().contains("pulled") { action = "Docker pull" }
            else if message.lowercased().contains("clean") || message.lowercased().contains("junk") { action = "Docker cleanup" }
            else { action = message }
            self?.log(action, status: isError ? .failure : .success)
        }
        terminalJobs.onNotify = { [weak self] message, isError, project in
            self?.showToast(message, isError: isError)
            self?.log(message, status: isError ? .failure : .success, project: project)
            NotificationManager.shared.sendNotification(
                title: isError ? "Task Failed: \(project)" : "Task Finished: \(project)",
                body: message,
                identifierKey: "terminalJob-\(project)"
            )
        }

        terminalJobs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        dockerTasks.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func connect() async {
        connectError = ""
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !user.isEmpty else {
            connectError = "Host and username are required"
            return
        }
        guard let portNum = Int(port), portNum > 0, portNum < 65536 else {
            connectError = "Port must be a number between 1 and 65535"
            return
        }

        connecting = true
        defer { connecting = false }

        let effectiveKeyPath = authMethod == .pemKey ? keyPath.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if authMethod == .pemKey {
            guard let key = effectiveKeyPath, !key.isEmpty else {
                connectError = "Please select or enter a .pem private key file"
                return
            }
        }

        do {
            try await session.connect(
                host: host,
                port: portNum,
                username: user,
                password: password,
                keyPath: effectiveKeyPath,
                useSudo: useSudo,
                sudoPassword: sudoPassword
            )
            UserDefaults.standard.set(host, forKey: "stt.host")
            UserDefaults.standard.set(port, forKey: "stt.port")
            UserDefaults.standard.set(user, forKey: "stt.user")
            UserDefaults.standard.set(useSudo, forKey: "stt.sudo")
            UserDefaults.standard.set(serverName, forKey: "stt.serverName")
            UserDefaults.standard.set(authMethod.rawValue, forKey: "stt.authMethod")
            UserDefaults.standard.set(keyPath, forKey: "stt.keyPath")
            let account = "\(user)@\(host):\(port)"
            if rememberPassword, !password.isEmpty {
                Keychain.save(password: password, account: account)
            }
            if rememberPassword, useSudo, !sudoPassword.isEmpty {
                Keychain.save(password: sudoPassword, account: "sudo:\(account)")
            }
            sudoActive = session.isSudo
            isConnected = true
            clearTabCaches()
            page = .dashboard
            mongoAvailable = false
            valkeyAvailable = false
            rememberServer(name: serverName, host: host, port: port, user: user)
            log("SSH connected \(user)@\(host):\(portNum)\(sudoActive ? " (sudo)" : "")", status: .success)
            showToast(sudoActive ? "Connected as sudo (root)" : "Connected to \(serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : serverName)")
            NotificationManager.shared.sendNotification(
                title: "🔌 SSH Connected",
                body: "Connected to \(serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : serverName) (\(user)@\(host):\(portNum))"
            )
            startHeartbeat()
            await refreshMongoAvailability()
            await refreshValkeyAvailability()
            await tunnelManager.autoConnectTunnels(forServerKey: currentServerKey, session: session)
        } catch {
            connectError = error.localizedDescription
            isConnected = false
        }
    }

    func disconnect(quiet: Bool = false) {
        heartbeat?.cancel()
        heartbeat = nil
        dockerTasks.clear()
        terminalJobs.clear()
        tunnelManager.markAllStopped()
        session.disconnect()
        isConnected = false
        sudoActive = false
        mongoAvailable = false
        mongoContainerID = nil
        valkeyAvailable = false
        valkeyContainerID = nil
        benchmarkTarget = ""
        activeSessions = []
        loginHistory = []
        failedLogins = []
        knownSessionKeys.removeAll()
        hasTrackedInitialSessions = false
        healthHistory = []
        dashboardCpuHistory = []
        dashboardRamHistory = []
        clearTabCaches()
        page = .dashboard
        if !quiet {
            log("SSH disconnected", status: .success)
            showToast("Disconnected")
            NotificationManager.shared.sendNotification(
                title: "⚠️ SSH Disconnected",
                body: "SSH session ended."
            )
        }
    }

    func openTunnelForPort(_ port: Int, name: String? = nil, type: SSHTunnelType = .local) {
        if let existing = tunnelManager.tunnels.first(where: { $0.remotePort == port && $0.type == type }) {
            page = .tunnels
            if !tunnelManager.status(for: existing.id).isActive && isConnected {
                Task {
                    try? await tunnelManager.startTunnel(existing, session: session)
                }
            }
        } else {
            let label = name ?? (port == 27017 ? "MongoDB Compass" : (port == 6379 ? "Redis / Valkey" : "Port :\(port)"))
            let newTunnel = SSHTunnel(
                name: label,
                type: type,
                localHost: "127.0.0.1",
                localPort: port,
                remoteHost: "localhost",
                remotePort: port,
                autoConnect: false,
                serverId: currentServerKey,
                notes: "Created from listening ports"
            )
            tunnelManager.addOrUpdateTunnel(newTunnel)
            page = .tunnels
            if isConnected {
                Task {
                    try? await tunnelManager.startTunnel(newTunnel, session: session)
                }
            }
        }
    }

    func loadGitTokens() {
        var loaded: [GitToken] = []
        if let data = UserDefaults.standard.data(forKey: Self.gitTokensMetaKey),
           let metas = try? JSONDecoder().decode([GitTokenMeta].self, from: data) {
            for meta in metas {
                if let secret = Keychain.password(account: "github-token-\(meta.id)"), !secret.isEmpty {
                    loaded.append(GitToken(id: meta.id, name: meta.name, token: secret, isDefault: meta.isDefault, createdAt: meta.createdAt))
                }
            }
        }

        // Migration from legacy single token
        if loaded.isEmpty {
            if let legacy = Keychain.password(account: Self.githubKeychainAccount), !legacy.isEmpty {
                let initial = GitToken(name: "Default Token", token: legacy, isDefault: true)
                loaded.append(initial)
                Keychain.save(password: legacy, account: "github-token-\(initial.id)")
                if let data = try? JSONEncoder().encode([GitTokenMeta(id: initial.id, name: initial.name, isDefault: true, createdAt: initial.createdAt)]) {
                    UserDefaults.standard.set(data, forKey: Self.gitTokensMetaKey)
                }
            }
        }

        // Ensure at least one is default if list is not empty
        if !loaded.isEmpty {
            if !loaded.contains(where: { $0.isDefault }) {
                loaded[0].isDefault = true
            }
        }

        self.gitTokens = loaded
        syncDefaultTokenState()
        BackupManager.shared.triggerAutoBackupIfEnabled(app: self)
    }

    private func syncDefaultTokenState() {
        if let def = defaultGitToken {
            githubToken = def.token
            githubTokenSaved = true
            Keychain.save(password: def.token, account: Self.githubKeychainAccount)
        } else {
            githubToken = ""
            githubTokenSaved = false
            Keychain.delete(account: Self.githubKeychainAccount)
        }
    }

    func saveGitTokens() {
        if !gitTokens.isEmpty && !gitTokens.contains(where: { $0.isDefault }) {
            gitTokens[0].isDefault = true
        }

        let metas = gitTokens.map { GitTokenMeta(id: $0.id, name: $0.name, isDefault: $0.isDefault, createdAt: $0.createdAt) }
        if let data = try? JSONEncoder().encode(metas) {
            UserDefaults.standard.set(data, forKey: Self.gitTokensMetaKey)
        }

        for token in gitTokens {
            Keychain.save(password: token.token, account: "github-token-\(token.id)")
        }

        syncDefaultTokenState()
        BackupManager.shared.triggerAutoBackupIfEnabled(app: self)
    }

    func addGitToken(name: String, token: String, setAsDefault: Bool = false) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            showToast("Token cannot be empty", isError: true)
            return
        }
        let finalName = trimmedName.isEmpty ? "Token \(gitTokens.count + 1)" : trimmedName
        let isFirst = gitTokens.isEmpty
        let makeDefault = setAsDefault || isFirst

        if makeDefault {
            for i in gitTokens.indices { gitTokens[i].isDefault = false }
        }

        let newToken = GitToken(name: finalName, token: trimmedToken, isDefault: makeDefault)
        gitTokens.append(newToken)
        saveGitTokens()
        showToast(makeDefault ? "Added '\(finalName)' as default token" : "Added token '\(finalName)'")
    }

    func setDefaultGitToken(id: String) {
        guard let idx = gitTokens.firstIndex(where: { $0.id == id }) else { return }
        for i in gitTokens.indices {
            gitTokens[i].isDefault = (gitTokens[i].id == id)
        }
        saveGitTokens()
        showToast("Set '\(gitTokens[idx].name)' as default token")
    }

    func removeGitToken(id: String) {
        guard let idx = gitTokens.firstIndex(where: { $0.id == id }) else { return }
        let removed = gitTokens.remove(at: idx)
        Keychain.delete(account: "github-token-\(removed.id)")
        if removed.isDefault && !gitTokens.isEmpty {
            gitTokens[0].isDefault = true
        }
        saveGitTokens()
        showToast("Removed token '\(removed.name)'")
    }

    func saveGitHubToken() {
        let token = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            if let def = defaultGitToken {
                removeGitToken(id: def.id)
            }
            return
        }
        if let def = defaultGitToken, let idx = gitTokens.firstIndex(where: { $0.id == def.id }) {
            gitTokens[idx].token = token
            saveGitTokens()
            showToast("Updated default token in Keychain")
        } else {
            addGitToken(name: "Default Token", token: token, setAsDefault: true)
        }
    }

    func clearGitHubToken() {
        if let def = defaultGitToken {
            removeGitToken(id: def.id)
        } else {
            githubToken = ""
            githubTokenSaved = false
            Keychain.delete(account: Self.githubKeychainAccount)
            showToast("GitHub token removed")
        }
    }

    func reloadStateAfterRestore() {
        savedServers = ServerStore.load()
        loadGitTokens()
        if let key = Keychain.password(account: Self.geminiKeychainAccount), !key.isEmpty {
            geminiApiKey = key
            geminiApiKeySaved = true
        } else {
            geminiApiKey = ""
            geminiApiKeySaved = false
        }

        projectsRoot = UserDefaults.standard.string(forKey: "stt.projectsRoot") ?? "/var/www"
        terminalFontSize = UserDefaults.standard.double(forKey: "stt.terminalFontSize") == 0 ? 13.0 : UserDefaults.standard.double(forKey: "stt.terminalFontSize")
        refreshInterval = UserDefaults.standard.integer(forKey: "stt.refreshInterval") == 0 ? 5 : UserDefaults.standard.integer(forKey: "stt.refreshInterval")
        defaultShell = UserDefaults.standard.string(forKey: "stt.defaultShell") ?? "/bin/bash"
        autoScrollTerminal = UserDefaults.standard.object(forKey: "stt.autoScrollTerminal") == nil ? true : UserDefaults.standard.bool(forKey: "stt.autoScrollTerminal")

        if let savedHost = UserDefaults.standard.string(forKey: "stt.host"), !savedHost.isEmpty {
            host = savedHost
            port = UserDefaults.standard.string(forKey: "stt.port") ?? "22"
            username = UserDefaults.standard.string(forKey: "stt.user") ?? ""
            serverName = UserDefaults.standard.string(forKey: "stt.serverName") ?? ""
            keyPath = UserDefaults.standard.string(forKey: "stt.keyPath") ?? ""
            useSudo = UserDefaults.standard.bool(forKey: "stt.sudo")
            if let raw = UserDefaults.standard.string(forKey: "stt.authMethod"), let m = SSHAuthMethod(rawValue: raw) {
                authMethod = m
            }
        }

        tunnelManager.loadTunnels()

        if let first = savedServers.first {
            apply(server: first)
        } else {
            let account = "\(username)@\(host):\(port)"
            password = Keychain.password(account: account) ?? ""
            sudoPassword = Keychain.password(account: "sudo:\(account)") ?? ""
        }
        showToast("Restored all credentials, servers & settings")
    }

    func openMongo(containerID: String) {
        mongoAvailable = true
        mongoContainerID = containerID
        page = .mongo
    }

    func openValkey(containerID: String? = nil) {
        valkeyAvailable = true
        if let containerID {
            valkeyContainerID = containerID
        }
        page = .valkey
    }

    func openBenchmark(target: String = "") {
        benchmarkTarget = target
        page = .benchmark
    }

    func openTerminal(workingDirectory: String? = nil, initialCommand: String = "") {
        pendingTerminalDirectory = workingDirectory
        pendingTerminalCommand = initialCommand
        page = .terminal
    }

    func openNativeTerminal(workingDirectory: String? = nil) {
        NativeTerminalLauncher.launch(
            host: host,
            port: port,
            username: username,
            workingDirectory: workingDirectory,
            controlPath: session.activeControlPath,
            keyPath: authMethod == .pemKey ? keyPath : nil
        )
    }

    func openTaskManager() {
        settingsTab = .taskManager
        page = .settings
    }

    func openProject(id: String, entry: ProjectEntry? = nil, returnPage: Page? = nil) {
        selectedProjectId = id
        selectedProjectEntry = entry
        projectReturnPage = returnPage ?? (page != .projects ? page : nil)
        page = .projects
    }

    func openSecurity() {
        settingsTab = .security
        page = .settings
    }

    func openStorage() {
        settingsTab = .storage
        page = .settings
    }

    func setMongoAvailable(from containers: [DockerContainer]) {
        applyMongoAvailable(containers.contains { $0.isMongo && $0.status == "running" })
    }

    func setMongoRunning(_ running: Bool) {
        applyMongoAvailable(running)
    }

    func refreshMongoAvailability() async {
        let running = await session.hasRunningMongo()
        applyMongoAvailable(running)
    }

    private func applyMongoAvailable(_ running: Bool) {
        guard mongoAvailable != running else { return }
        mongoAvailable = running
        if !running {
            if page == .mongo { page = .dashboard }
            mongoContainerID = nil
        }
    }

    func setValkeyAvailable(from containers: [DockerContainer]) {
        applyValkeyAvailable(containers.contains { $0.isValkey && $0.status == "running" })
    }

    func setValkeyRunning(_ running: Bool) {
        applyValkeyAvailable(running)
    }

    func refreshValkeyAvailability() async {
        let running = await session.hasRunningValkey()
        applyValkeyAvailable(running)
    }

    private func applyValkeyAvailable(_ running: Bool) {
        guard valkeyAvailable != running else { return }
        valkeyAvailable = running
        if !running {
            if page == .valkey { page = .dashboard }
            valkeyContainerID = nil
        }
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        let detectedError = isError
            || message.localizedCaseInsensitiveContains("error")
            || message.localizedCaseInsensitiveContains("failed")
            || message.localizedCaseInsensitiveContains("failure")
            || message.localizedCaseInsensitiveContains("fatal")
        toast = Toast(message: message, isError: detectedError)
        let nanos: UInt64 = detectedError ? 12_000_000_000 : 3_000_000_000
        toastTask = Task {
            try? await Task.sleep(nanoseconds: nanos)
            if !Task.isCancelled { toast = nil }
        }
    }

    func log(_ action: String, status: ActivityItem.Status = .success, project: String? = nil) {
        activity.insert(
            ActivityItem(action: action, projectName: project, userName: username, status: status, serverKey: currentServerKey),
            at: 0
        )
        if activity.count > 80 { activity = Array(activity.prefix(80)) }
    }

    var activityForCurrentServer: [ActivityItem] {
        activity.filter { $0.serverKey == currentServerKey }
    }

    func apply(server: SavedServer) {
        serverName = server.name
        host = server.host
        port = server.port
        username = server.username
        authMethod = server.authMethod
        keyPath = server.keyPath ?? ""
        useSudo = server.useSudo
        serverColor = server.color
        selectedServerID = server.id
        password = Keychain.password(account: server.account) ?? ""
        sudoPassword = Keychain.password(account: "sudo:\(server.account)") ?? ""
        connectError = ""
    }

    func connect(to server: SavedServer) async {
        apply(server: server)
        await connect()
    }

    func removeServer(_ server: SavedServer) {
        savedServers = ServerStore.remove(id: server.id)
        if selectedServerID == server.id {
            selectedServerID = nil
            password = ""
            sudoPassword = ""
            keyPath = ""
            authMethod = .password
        }
    }

    func clearForm() {
        selectedServerID = nil
        serverName = ""
        serverColor = .slate
        host = ""
        port = "22"
        username = ""
        authMethod = .password
        keyPath = ""
        password = ""
        sudoPassword = ""
        useSudo = false
        connectError = ""
    }

    private func rememberServer(name: String, host: String, port: String, user: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let server = SavedServer(
            name: trimmed.isEmpty ? host : trimmed,
            host: host,
            port: port,
            username: user,
            authMethod: authMethod,
            keyPath: authMethod == .pemKey ? keyPath.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            useSudo: useSudo,
            lastConnected: Date(),
            color: serverColor
        )
        savedServers = ServerStore.upsert(server)
        selectedServerID = server.id
        if serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            serverName = server.name
        }
        BackupManager.shared.triggerAutoBackupIfEnabled(app: self)
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, self.isConnected else { return }
                let alive = await self.session.isAlive()
                if !alive {
                    await MainActor.run {
                        self.isConnected = false
                        self.mongoAvailable = false
                        self.valkeyAvailable = false
                        self.connectError = "SSH session dropped"
                        self.showToast("SSH session dropped", isError: true)
                        NotificationManager.shared.sendNotification(
                            title: "🚨 SSH Session Dropped",
                            body: "Connection to remote server was lost.",
                            identifierKey: "ssh_dropped"
                        )
                    }
                    return
                }
                tick += 1
                if tick % 5 == 0 {
                    await self.refreshMongoAvailability()
                    await self.refreshValkeyAvailability()
                }
                await self.checkUptimeTargets()
                await self.pollBackgroundAlertsAndLogins()
            }
        }
    }

    func updateTerminalFontSize(_ size: Double) {
        terminalFontSize = size
        UserDefaults.standard.set(size, forKey: "stt.terminalFontSize")
    }

    func updateRefreshInterval(_ seconds: Int) {
        refreshInterval = seconds
        UserDefaults.standard.set(seconds, forKey: "stt.refreshInterval")
    }

    func updateDefaultShell(_ shell: String) {
        defaultShell = shell
        UserDefaults.standard.set(shell, forKey: "stt.defaultShell")
    }

    func updateAutoScrollTerminal(_ enabled: Bool) {
        autoScrollTerminal = enabled
        UserDefaults.standard.set(enabled, forKey: "stt.autoScrollTerminal")
    }

    func updateProjectsRoot(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        projectsRoot = trimmed.isEmpty ? "/var/www" : trimmed
        UserDefaults.standard.set(projectsRoot, forKey: "stt.projectsRoot")
        cachedProjectsByPath = [:]
        showToast("Projects root updated to \(projectsRoot)")
    }

    func clearTabCaches() {
        cachedPM2Processes = []
        cachedPM2Disk = PM2DiskUsage()
        cachedDockerContainers = []
        cachedDockerImages = []
        cachedDockerDisk = DockerDiskUsage()
        cachedProjectsByPath = [:]
    }

    @discardableResult
    func mergeCachedDocker(_ fresh: [DockerContainer]) -> [DockerContainer] {
        let prevById = Dictionary(cachedDockerContainers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let prevByName = Dictionary(cachedDockerContainers.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var merged = fresh
        for i in merged.indices {
            if let prev = prevById[merged[i].id] ?? prevByName[merged[i].name] {
                if merged[i].status == "running" {
                    if merged[i].cpu == 0 { merged[i].cpu = prev.cpu }
                    if merged[i].memory == 0 { merged[i].memory = prev.memory }
                }
                if (merged[i].projectPath ?? "").isEmpty { merged[i].projectPath = prev.projectPath }
                if (merged[i].branch ?? "").isEmpty { merged[i].branch = prev.branch }
                if merged[i].size.isEmpty { merged[i].size = prev.size }
                if merged[i].sizeBytes == 0 { merged[i].sizeBytes = prev.sizeBytes }
                if merged[i].virtualSizeBytes == 0 { merged[i].virtualSizeBytes = prev.virtualSizeBytes }
            }
        }
        cachedDockerContainers = merged
        return merged
    }

    @discardableResult
    func mergeCachedPM2(_ fresh: [PM2Process]) -> [PM2Process] {
        let prevById = Dictionary(cachedPM2Processes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let prevByName = Dictionary(cachedPM2Processes.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var merged = fresh
        for i in merged.indices {
            if let prev = prevById[merged[i].id] ?? prevByName[merged[i].name] {
                if merged[i].branch.isEmpty { merged[i].branch = prev.branch }
                if merged[i].port.isEmpty { merged[i].port = prev.port }
                if merged[i].logBytes == 0 { merged[i].logBytes = prev.logBytes }
                if merged[i].storageBytes == 0 { merged[i].storageBytes = prev.storageBytes }
            }
        }
        cachedPM2Processes = merged
        return merged
    }

    func runDiagnostics() async -> ServerDiagnosticResult? {
        guard isConnected else { return nil }
        let startTime = Date()
        let cmd = "uname -sr 2>/dev/null; uptime 2>/dev/null; df -h / 2>/dev/null | tail -n 1; free -h 2>/dev/null | grep Mem || vmstat 2>/dev/null | tail -n 1; docker --version 2>/dev/null || echo 'Not installed'; id"
        do {
            let output = try await session.exec(cmd)
            let latencyMs = Int(Date().timeIntervalSince(startTime) * 1000)
            let lines = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

            let osInfo = lines.indices.contains(0) ? lines[0] : "Linux"
            let uptime = lines.indices.contains(1) ? lines[1] : "N/A"
            let diskLine = lines.indices.contains(2) ? lines[2] : ""

            let diskParts = diskLine.split(separator: " ").map(String.init)
            let diskUsage: String
            if diskParts.count >= 5 {
                diskUsage = "\(diskParts[4]) used (\(diskParts[3]) free of \(diskParts[1]))"
            } else {
                diskUsage = diskLine.isEmpty ? "N/A" : diskLine
            }

            let memLine = lines.indices.contains(3) ? lines[3] : "N/A"
            let dockerLine = lines.indices.contains(4) ? lines[4] : "N/A"
            let idLine = lines.indices.contains(5) ? lines[5] : ""

            let sudoPriv: String
            if sudoActive {
                sudoPriv = "Root Active (sudo)"
            } else if idLine.contains("uid=0") {
                sudoPriv = "Root User"
            } else {
                sudoPriv = "Standard User"
            }

            return ServerDiagnosticResult(
                latencyMs: latencyMs,
                osInfo: osInfo,
                uptime: uptime,
                diskUsage: diskUsage,
                memoryUsage: memLine,
                sudoPrivilege: sudoPriv,
                dockerVersion: dockerLine
            )
        } catch {
            return nil
        }
    }

    func verifyRemotePath(_ path: String) async -> (exists: Bool, isDir: Bool) {
        guard isConnected else { return (false, false) }
        do {
            let res = try await session.exec("test -d '\(path)' && echo 'DIR' || (test -e '\(path)' && echo 'FILE' || echo 'NONE')")
            let trimmed = res.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "DIR" { return (true, true) }
            if trimmed == "FILE" { return (true, false) }
            return (false, false)
        } catch {
            return (false, false)
        }
    }

    func createRemoteDirectory(_ path: String) async -> Bool {
        guard isConnected else { return false }
        do {
            _ = try await session.exec("mkdir -p '\(path)'")
            showToast("Created directory \(path)")
            return true
        } catch {
            showToast("Failed to create directory: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func testGitToken(_ tokenString: String) async -> (valid: Bool, message: String) {
        let token = tokenString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return (false, "No GitHub token configured") }
        do {
            let cmd = "curl -s -H 'Authorization: token \(token)' https://api.github.com/user"
            let output = try await session.exec(cmd)
            if output.contains("\"login\":") {
                if let range = output.range(of: "\"login\":\\s*\"([^\"]+)\"", options: .regularExpression) {
                    let match = String(output[range])
                    let username = match.replacingOccurrences(of: "\"login\":", with: "")
                        .replacingOccurrences(of: "\"", with: "")
                        .replacingOccurrences(of: ":", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (true, "Valid token for @\(username)")
                }
                return (true, "Token validated successfully")
            } else if output.contains("Bad credentials") {
                return (false, "Bad credentials — token invalid or expired")
            } else {
                let clean = output.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                return (false, "Validation response: \(clean.prefix(60))…")
            }
        } catch {
            return (false, "Connection error: \(error.localizedDescription)")
        }
    }

    func testGitHubToken() async -> (valid: Bool, message: String) {
        let token = defaultGitToken?.token ?? githubToken
        return await testGitToken(token)
    }

    func clearSavedCredentials() {
        let account = "\(username)@\(host):\(port)"
        Keychain.delete(account: account)
        Keychain.delete(account: "sudo:\(account)")
        password = ""
        sudoPassword = ""
        showToast("Saved passwords removed from Keychain")
    }

    // MARK: - Installed Services & APT Operations
    func fetchServicesDiskSpace() async -> [InstalledServiceSpace] {
        guard isConnected else { return [] }
        let servicesToCheck = [
            ("Docker", "docker", ["/var/lib/docker"]),
            ("Node.js / npm / nvm", "node", ["/usr/lib/node_modules", "~/.nvm", "/usr/local/lib/node_modules", "~/.npm"]),
            ("Git", "git", ["/usr/lib/git-core", "/usr/share/git-core"]),
            ("PM2", "pm2", ["~/.pm2"]),
            ("MongoDB", "mongod", ["/var/lib/mongodb"]),
            ("Nginx", "nginx", ["/var/log/nginx", "/etc/nginx"]),
            ("Python", "python3", ["/usr/lib/python3", "~/.cache/pip"]),
            ("Go", "go", ["~/go", "/usr/local/go"])
        ]

        var results: [InstalledServiceSpace] = []

        for (name, cmd, targetPaths) in servicesToCheck {
            do {
                let whichPath = try await session.exec("command -v \(cmd) 2>/dev/null || true").trimmingCharacters(in: .whitespacesAndNewlines)
                let isInstalled = !whichPath.isEmpty

                if !isInstalled {
                    results.append(InstalledServiceSpace(name: name, command: cmd, path: "Not installed", spaceUsage: "0 B", isInstalled: false))
                } else {
                    var pathsToMeasure = targetPaths
                    if !whichPath.isEmpty && !pathsToMeasure.contains(whichPath) {
                        pathsToMeasure.insert(whichPath, at: 0)
                    }
                    let pathsArg = pathsToMeasure.joined(separator: " ")
                    let duCmd = "du -shc \(pathsArg) 2>/dev/null | tail -n 1 | cut -f1"
                    let usage = try await session.exec(duCmd).trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalUsage = usage.isEmpty ? "N/A" : usage
                    let displayPath = whichPath.isEmpty ? targetPaths.joined(separator: ", ") : whichPath

                    results.append(InstalledServiceSpace(name: name, command: cmd, path: displayPath, spaceUsage: finalUsage, isInstalled: true))
                }
            } catch {
                results.append(InstalledServiceSpace(name: name, command: cmd, path: "Error", spaceUsage: "N/A", isInstalled: false))
            }
        }
        return results
    }

    func fetchAptUpdateStatus() async -> AptUpdateInfo {
        guard isConnected else {
            return AptUpdateInfo(lastUpdateDate: "Not connected", upgradableCount: 0, upgradableSummary: "N/A")
        }
        do {
            let dateCmd = """
            if [ -f /var/lib/apt/periodic/update-success-stamp ]; then
                stat -c %y /var/lib/apt/periodic/update-success-stamp 2>/dev/null || date -r /var/lib/apt/periodic/update-success-stamp 2>/dev/null
            elif [ -f /var/cache/apt/pkgcache.bin ]; then
                stat -c %y /var/cache/apt/pkgcache.bin 2>/dev/null || date -r /var/cache/apt/pkgcache.bin 2>/dev/null
            else
                echo "Unknown"
            fi
            """
            let dateRaw = try await session.exec(dateCmd).trimmingCharacters(in: .whitespacesAndNewlines)
            let formattedDate = dateRaw.components(separatedBy: ".").first ?? dateRaw

            let upgradableRaw = try await session.exec("apt list --upgradable 2>/dev/null | grep -v 'Listing...' | wc -l").trimmingCharacters(in: .whitespacesAndNewlines)
            let count = Int(upgradableRaw) ?? 0

            let summary = count > 0 ? "\(count) package\(count == 1 ? "" : "s") can be upgraded" : "All system packages up to date"
            return AptUpdateInfo(lastUpdateDate: formattedDate.isEmpty ? "Never / Unknown" : formattedDate, upgradableCount: count, upgradableSummary: summary)
        } catch {
            return AptUpdateInfo(lastUpdateDate: "Error checking", upgradableCount: 0, upgradableSummary: error.localizedDescription)
        }
    }

    func runAptUpdate() async -> (success: Bool, output: String) {
        guard isConnected else { return (false, "Not connected") }
        do {
            let cmd = sudoActive ? "sudo apt update" : "apt update"
            let output = try await session.exec(cmd)
            showToast("apt update completed successfully")
            log("Executed apt update", status: .success)
            return (true, output)
        } catch {
            showToast("apt update failed: \(error.localizedDescription)", isError: true)
            log("apt update failed", status: .failure)
            return (false, error.localizedDescription)
        }
    }

    func runAptUpgrade() async -> (success: Bool, output: String) {
        guard isConnected else { return (false, "Not connected") }
        do {
            let cmd = sudoActive ? "sudo apt upgrade -y" : "apt upgrade -y"
            let output = try await session.exec(cmd)
            showToast("apt upgrade completed successfully")
            log("Executed apt upgrade", status: .success)
            return (true, output)
        } catch {
            showToast("apt upgrade failed: \(error.localizedDescription)", isError: true)
            log("apt upgrade failed", status: .failure)
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Server Setup & Package Center
    func defaultServerSetupItems() -> [ServerSetupItem] {
        return [
            ServerSetupItem(
                id: "apt_upgrade",
                name: "System Update & Upgrade",
                category: .maintenance,
                summary: "Refresh APT package index and upgrade all outdated packages with latest security patches",
                icon: "arrow.triangle.2.circlepath.circle.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get upgrade -y",
                updateCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update"
            ),
            ServerSetupItem(
                id: "git",
                name: "Git Version Control",
                category: .devtools,
                summary: "Fast, distributed source code management system essential for deployment and repo sync",
                icon: "arrow.triangle.branch",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y git",
                updateCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install --only-upgrade -y git"
            ),
            ServerSetupItem(
                id: "nginx",
                name: "Nginx Web Server",
                category: .web,
                summary: "High-performance HTTP reverse proxy, static file server, and SSL termination engine",
                icon: "globe.europe.africa.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y nginx && $SUDO systemctl enable nginx && $SUDO systemctl start nginx && ($SUDO ufw allow 'Nginx Full' 2>/dev/null || true)"
            ),
            ServerSetupItem(
                id: "node_nvm",
                name: "Node.js (via NVM)",
                category: .runtimes,
                summary: "Node Version Manager (NVM) with latest stable LTS Node.js runtime and npm package manager",
                icon: "hexagon.fill",
                installCommand: "curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash && export NVM_DIR=\"$HOME/.nvm\" && [ -s \"$NVM_DIR/nvm.sh\" ] && \\. \"$NVM_DIR/nvm.sh\" && nvm install --lts && nvm alias default 'lts/*' && nvm use default && node -v && npm -v"
            ),
            ServerSetupItem(
                id: "docker",
                name: "Docker Engine & Compose",
                category: .runtimes,
                summary: "Docker daemon container runtime with Docker Compose v2 plugin for multi-container deployments",
                icon: "shippingbox.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; curl -fsSL https://get.docker.com -o /tmp/get-docker.sh && $SUDO sh /tmp/get-docker.sh && $SUDO systemctl enable docker && $SUDO systemctl start docker && $SUDO usermod -aG docker $USER && $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y docker-compose-plugin && docker --version"
            ),
            ServerSetupItem(
                id: "build_tools",
                name: "Build Tools & Curl / Wget",
                category: .devtools,
                summary: "Essential C/C++ build toolchain (build-essential, make, gcc) plus curl, wget, zip, unzip, ca-certificates",
                icon: "hammer.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y curl wget unzip zip build-essential make gcc software-properties-common ca-certificates"
            ),
            ServerSetupItem(
                id: "pm2",
                name: "PM2 Process Manager",
                category: .runtimes,
                summary: "Production runtime process supervisor with clustering, zero-downtime reloads, and log streaming",
                icon: "play.circle.fill",
                installCommand: "export NVM_DIR=\"$HOME/.nvm\"; [ -s \"$NVM_DIR/nvm.sh\" ] && \\. \"$NVM_DIR/nvm.sh\"; (command -v npm >/dev/null && npm install -g pm2 && pm2 startup 2>/dev/null) || (SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y npm && $SUDO npm install -g pm2)"
            ),
            ServerSetupItem(
                id: "python",
                name: "Python 3 & Pip",
                category: .runtimes,
                summary: "Python 3 runtime environment with pip package manager, python3-venv, and C header development files",
                icon: "terminal.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y python3 python3-pip python3-venv python3-dev"
            ),
            ServerSetupItem(
                id: "ufw",
                name: "UFW Firewall",
                category: .web,
                summary: "Uncomplicated Host Firewall with automatic OpenSSH rule enforcement to protect exposed ports",
                icon: "shield.checkerboard",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y ufw && $SUDO ufw allow OpenSSH && $SUDO ufw --force enable"
            ),
            ServerSetupItem(
                id: "certbot",
                name: "Certbot (Let's Encrypt SSL)",
                category: .web,
                summary: "Automatic SSL/TLS cryptographic certificate issuer with automated Nginx reverse proxy hooks",
                icon: "lock.shield.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y certbot python3-certbot-nginx"
            ),
            ServerSetupItem(
                id: "redis",
                name: "Redis Server",
                category: .databases,
                summary: "In-memory caching store and key-value database engine configured with systemd auto-restart",
                icon: "cylinder.split.1x2.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y redis-server && $SUDO systemctl enable redis-server && $SUDO systemctl start redis-server"
            ),
            ServerSetupItem(
                id: "cli_tools",
                name: "Server CLI Utilities",
                category: .devtools,
                summary: "Interactive system monitor (htop), neofetch, tmux terminal multiplexer, tree, jq, and net-tools",
                icon: "wrench.adjustable.fill",
                installCommand: "SUDO=\"\"; if [ \"$(id -u)\" -ne 0 ]; then SUDO=\"sudo \"; fi; $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y htop neofetch tmux tree jq net-tools"
            )
        ]
    }

    func fullWebStackSetupCommand() -> String {
        return """
        SUDO=""; if [ "$(id -u)" -ne 0 ]; then SUDO="sudo "; fi
        echo "=== [1/6] Updating APT Repositories & Upgrading System ==="
        $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
        echo "=== [2/6] Installing Git, Curl, Wget & Build Tools ==="
        $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y git curl wget unzip zip build-essential make gcc software-properties-common ca-certificates ufw htop tmux jq
        echo "=== [3/6] Setting Up UFW Firewall ==="
        $SUDO ufw allow OpenSSH
        $SUDO ufw --force enable
        echo "=== [4/6] Installing Nginx Web Server ==="
        $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y nginx
        $SUDO systemctl enable nginx
        $SUDO systemctl start nginx
        $SUDO ufw allow 'Nginx Full' 2>/dev/null || true
        echo "=== [5/6] Installing NVM & Node.js LTS ==="
        curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
        export NVM_DIR="$HOME/.nvm"
        [ -s "$NVM_DIR/nvm.sh" ] && \\. "$NVM_DIR/nvm.sh"
        nvm install --lts
        nvm alias default 'lts/*'
        nvm use default
        npm install -g pm2 || true
        echo "=== [6/6] Installing Docker Engine & Docker Compose ==="
        curl -fsSL https://get.docker.com -o /tmp/get-docker.sh && $SUDO sh /tmp/get-docker.sh
        $SUDO systemctl enable docker
        $SUDO systemctl start docker
        $SUDO usermod -aG docker $USER
        $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y docker-compose-plugin || true
        echo "=== SERVER SETUP COMPLETE ==="
        """
    }

    func fetchServerSetupStatus() async {
        guard isConnected else { return }
        await MainActor.run { loadingServerSetup = true }
        defer {
            Task { @MainActor in
                self.loadingServerSetup = false
            }
        }

        if serverSetupItems.isEmpty {
            await MainActor.run { self.serverSetupItems = defaultServerSetupItems() }
        }

        let probeScript = """
        echo "===GIT==="
        git --version 2>/dev/null || echo "NOT_INSTALLED"
        echo "===NGINX==="
        nginx -v 2>&1 || echo "NOT_INSTALLED"
        systemctl is-active nginx 2>/dev/null || echo "inactive"
        echo "===NODE==="
        ([ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" && node -v 2>/dev/null) || node -v 2>/dev/null || echo "NOT_INSTALLED"
        echo "===NVM==="
        ([ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" && nvm --version 2>/dev/null) || echo "NOT_INSTALLED"
        echo "===DOCKER==="
        docker --version 2>/dev/null || echo "NOT_INSTALLED"
        systemctl is-active docker 2>/dev/null || echo "inactive"
        docker compose version 2>/dev/null || echo "NO_COMPOSE"
        echo "===BUILD_TOOLS==="
        (gcc --version 2>/dev/null | head -n 1) || echo "NOT_INSTALLED"
        echo "===PM2==="
        ([ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" && pm2 -v 2>/dev/null) || pm2 -v 2>/dev/null || echo "NOT_INSTALLED"
        echo "===PYTHON==="
        python3 --version 2>/dev/null || echo "NOT_INSTALLED"
        echo "===UFW==="
        ufw status 2>/dev/null | head -n 1 || echo "NOT_INSTALLED"
        echo "===CERTBOT==="
        certbot --version 2>/dev/null || echo "NOT_INSTALLED"
        echo "===REDIS==="
        redis-server --version 2>/dev/null || echo "NOT_INSTALLED"
        systemctl is-active redis-server 2>/dev/null || echo "inactive"
        echo "===CLI_TOOLS==="
        (htop -v 2>&1 | head -n 1) || echo "NOT_INSTALLED"
        echo "===APT==="
        apt-get -s upgrade 2>/dev/null | grep -E '^[0-9]+ upgraded' || echo "0 upgraded"
        """

        do {
            let output = try await session.exec("cat << 'EOF' | bash\n\(probeScript)\nEOF\n")
            var items = self.serverSetupItems.isEmpty ? defaultServerSetupItems() : self.serverSetupItems
            
            let sections = output.components(separatedBy: "===")
            var dict: [String: String] = [:]
            for section in sections {
                let trimmed = section.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let lines = trimmed.components(separatedBy: CharacterSet.newlines)
                if let key = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    dict[key] = body
                }
            }

            for i in 0..<items.count {
                let id = items[i].id
                switch id {
                case "git":
                    if let raw = dict["GIT"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw.components(separatedBy: CharacterSet.newlines).first ?? raw
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "nginx":
                    if let raw = dict["NGINX"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        let lines = raw.components(separatedBy: CharacterSet.newlines)
                        items[i].versionString = lines.first?.replacingOccurrences(of: "nginx version: ", with: "") ?? raw
                        items[i].serviceStatus = lines.count > 1 ? lines[1] : nil
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                        items[i].serviceStatus = nil
                    }
                case "node_nvm":
                    let nodeVer = dict["NODE"] ?? ""
                    let nvmVer = dict["NVM"] ?? ""
                    let hasNode = !nodeVer.contains("NOT_INSTALLED") && !nodeVer.isEmpty
                    let hasNvm = !nvmVer.contains("NOT_INSTALLED") && !nvmVer.isEmpty
                    items[i].isInstalled = hasNode || hasNvm
                    if hasNode && hasNvm {
                        items[i].versionString = "Node \(nodeVer) · NVM v\(nvmVer)"
                    } else if hasNode {
                        items[i].versionString = "Node \(nodeVer)"
                    } else if hasNvm {
                        items[i].versionString = "NVM v\(nvmVer)"
                    } else {
                        items[i].versionString = ""
                    }
                case "docker":
                    if let raw = dict["DOCKER"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        let lines = raw.components(separatedBy: CharacterSet.newlines)
                        var ver = lines.first?.replacingOccurrences(of: "Docker version ", with: "v") ?? raw
                        if let compose = dict["DOCKER_COMPOSE"], !compose.contains("NO_COMPOSE") && !compose.isEmpty {
                            ver += " · Compose \(compose)"
                        }
                        items[i].versionString = ver
                        items[i].serviceStatus = lines.count > 1 ? lines[1] : nil
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                        items[i].serviceStatus = nil
                    }
                case "build_tools":
                    if let raw = dict["BUILD_TOOLS"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw.components(separatedBy: CharacterSet.newlines).first ?? raw
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "pm2":
                    if let raw = dict["PM2"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = "v" + (raw.components(separatedBy: CharacterSet.newlines).first ?? raw)
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "python":
                    if let raw = dict["PYTHON"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw.components(separatedBy: CharacterSet.newlines).first ?? raw
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "ufw":
                    if let raw = dict["UFW"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw
                        items[i].serviceStatus = raw.lowercased().contains("active") ? "active" : "inactive"
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                        items[i].serviceStatus = nil
                    }
                case "certbot":
                    if let raw = dict["CERTBOT"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw.components(separatedBy: CharacterSet.newlines).first ?? raw
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "redis":
                    if let raw = dict["REDIS"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        let lines = raw.components(separatedBy: CharacterSet.newlines)
                        items[i].versionString = lines.first ?? raw
                        items[i].serviceStatus = lines.count > 1 ? lines[1] : nil
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                        items[i].serviceStatus = nil
                    }
                case "cli_tools":
                    if let raw = dict["CLI_TOOLS"], !raw.contains("NOT_INSTALLED") && !raw.isEmpty {
                        items[i].isInstalled = true
                        items[i].versionString = raw.components(separatedBy: CharacterSet.newlines).first ?? raw
                    } else {
                        items[i].isInstalled = false
                        items[i].versionString = ""
                    }
                case "apt_upgrade":
                    items[i].isInstalled = true
                    if let raw = dict["APT"], !raw.isEmpty {
                        items[i].versionString = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                default:
                    break
                }
            }

            let updatedItems = items
            await MainActor.run {
                self.serverSetupItems = updatedItems
                self.lastSetupScanDate = Date()
            }
        } catch {
            await MainActor.run {
                self.showToast("Failed to scan server setup: \(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Remote User Management (Root / Sudo restricted)
    func fetchRemoteUsers() async -> [RemoteUser] {
        guard isConnected else { return [] }
        do {
            let passwdRaw = try await session.exec("cat /etc/passwd | awk -F: '$3>=1000 || $3==0 {print $1\":\"$3\":\"$4\":\"$6\":\"$7}'").trimmingCharacters(in: .whitespacesAndNewlines)
            let sudoersRaw = try await session.exec("getent group sudo wheel 2>/dev/null || cat /etc/group | grep -E 'sudo|wheel' || true").trimmingCharacters(in: .whitespacesAndNewlines)
            
            let lines = passwdRaw.components(separatedBy: "\n").filter { !$0.isEmpty }
            var users: [RemoteUser] = []
            
            for line in lines {
                let parts = line.components(separatedBy: ":")
                guard parts.count >= 5 else { continue }
                let uname = parts[0]
                let uid = parts[1]
                let gid = parts[2]
                let home = parts[3]
                let shell = parts[4]
                
                // Exclude system pseudo users if needed (except root)
                if uid != "0" && (shell.contains("nologin") || shell.contains("false")) { continue }

                let hasSudo = uid == "0" || sudoersRaw.contains(uname)
                
                // Check ssh key existence
                let sshCheck = try await session.exec("test -f '\(home)/.ssh/authorized_keys' && echo 'YES' || echo 'NO'").trimmingCharacters(in: .whitespacesAndNewlines)
                let hasKey = sshCheck == "YES"
                
                // Check project root directory write access
                let permCheck = try await session.exec("test -w '\(projectsRoot)' && echo 'ROOT' || (sudo -u '\(uname)' test -w '\(projectsRoot)' 2>/dev/null && echo 'WRITE' || echo 'READ')").trimmingCharacters(in: .whitespacesAndNewlines)
                let accessList = permCheck == "WRITE" || permCheck == "ROOT" || hasSudo ? ["All Projects (\(projectsRoot))"] : ["Read-Only"]

                users.append(RemoteUser(
                    username: uname,
                    uid: uid,
                    gid: gid,
                    homeDir: home,
                    shell: shell,
                    hasSudo: hasSudo,
                    hasSSHKey: hasKey,
                    projectAccess: accessList
                ))
            }
            return users
        } catch {
            return []
        }
    }

    func fetchUserActivities() async -> [RemoteUserActivity] {
        guard isConnected else { return [] }
        do {
            let psRaw = try await session.exec("ps aux --sort=-%cpu | head -n 25 | awk 'NR>1 {print $1\"|\"$2\"|\"$10\"|\"$11\" \"$12\" \"$13}'").trimmingCharacters(in: .whitespacesAndNewlines)
            let lines = psRaw.components(separatedBy: "\n").filter { !$0.isEmpty }
            var list: [RemoteUserActivity] = []
            for line in lines {
                let p = line.components(separatedBy: "|")
                if p.count >= 4 {
                    list.append(RemoteUserActivity(user: p[0], command: p[3], time: p[2], pid: p[1]))
                }
            }
            return list
        } catch {
            return []
        }
    }

    func createRemoteUser(username: String, pass: String, grantSudo: Bool, createSSH: Bool) async -> (success: Bool, message: String) {
        guard isConnected else { return (false, "Not connected") }
        guard sudoActive || username == "root" else { return (false, "Root / Sudo privilege required to manage users") }
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return (false, "Username is required") }
        
        do {
            let p = pass.trimmingCharacters(in: .whitespacesAndNewlines)
            let createCmd = "useradd -m -s /bin/bash '\(u)'"
            _ = try await session.exec(sudoActive ? "sudo \(createCmd)" : createCmd)

            if !p.isEmpty {
                let passCmd = "echo '\(u):\(p)' | chpasswd"
                _ = try await session.exec(sudoActive ? "sudo sh -c \"\(passCmd)\"" : passCmd)
            }

            if grantSudo {
                let sudoCmd = "usermod -aG sudo '\(u)' 2>/dev/null || usermod -aG wheel '\(u)' 2>/dev/null || true"
                _ = try await session.exec(sudoActive ? "sudo \(sudoCmd)" : sudoCmd)
            }

            if createSSH {
                let sshCmd = """
                mkdir -p '/home/\(u)/.ssh' &&
                chmod 700 '/home/\(u)/.ssh' &&
                ssh-keygen -t ed25519 -N '' -f '/home/\(u)/.ssh/id_ed25519' -C '\(u)@server' 2>/dev/null &&
                cat '/home/\(u)/.ssh/id_ed25519.pub' >> '/home/\(u)/.ssh/authorized_keys' &&
                chmod 600 '/home/\(u)/.ssh/authorized_keys' &&
                chown -R '\(u):\(u)' '/home/\(u)/.ssh'
                """
                _ = try await session.exec(sudoActive ? "sudo sh -c \"\(sshCmd)\"" : sshCmd)
            }

            showToast("User '\(u)' created successfully")
            log("Created linux user '\(u)'", status: .success)
            return (true, "User '\(u)' created successfully")
        } catch {
            showToast("Failed to create user: \(error.localizedDescription)", isError: true)
            return (false, error.localizedDescription)
        }
    }

    func grantProjectAccessToUser(username: String, directory: String) async -> (success: Bool, message: String) {
        guard isConnected else { return (false, "Not connected") }
        guard sudoActive else { return (false, "Root / Sudo required") }
        let targetDir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetDir.isEmpty else { return (false, "Target directory is required") }
        
        do {
            // Strategy:
            // 1. Ensure setfacl tool is installed or fallback to POSIX directory permissions.
            // 2. Grant execute-only (+x) on parent paths (e.g., /var/www) so the user can traverse to their folder without listing other folders.
            // 3. Set directory permissions on /var/www to 711 or 750 so unprivileged users cannot 'ls' /var/www unless granted access.
            // 4. Grant explicit read/write (+rwx) access on the specific subfolder using setfacl or chown.
            let aclCmd = """
            if command -v setfacl >/dev/null 2>&1; then
                sudo chmod 711 '\(projectsRoot)' 2>/dev/null || true &&
                sudo setfacl -m u:\(username):x '\(projectsRoot)' 2>/dev/null || true &&
                sudo setfacl -R -m u:\(username):rwx '\(targetDir)' 2>/dev/null &&
                sudo setfacl -d -m u:\(username):rwx '\(targetDir)' 2>/dev/null
            else
                sudo chmod 711 '\(projectsRoot)' 2>/dev/null || true &&
                sudo chown -R \(username):\(username) '\(targetDir)' &&
                sudo chmod -R 770 '\(targetDir)'
            fi
            """
            _ = try await session.exec(aclCmd)
            showToast("Restricted visibility: \(username) can now only access '\(targetDir)'")
            log("Configured folder access restriction for \(username) on '\(targetDir)'", status: .success)
            return (true, "Folder access successfully restricted for \(username)")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func addSSHKeyForUser(username: String, publicKey: String) async -> (success: Bool, message: String) {
        guard isConnected else { return (false, "Not connected") }
        guard sudoActive else { return (false, "Root / Sudo required") }
        let key = publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return (false, "Public key cannot be empty") }
        do {
            let cmd = """
            sudo mkdir -p /home/\(username)/.ssh &&
            sudo chmod 700 /home/\(username)/.ssh &&
            echo '\(key)' | sudo tee -a /home/\(username)/.ssh/authorized_keys >/dev/null &&
            sudo chmod 600 /home/\(username)/.ssh/authorized_keys &&
            sudo chown -R \(username):\(username) /home/\(username)/.ssh
            """
            _ = try await session.exec(cmd)
            showToast("Added SSH Key for \(username)")
            return (true, "Key added successfully")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func deleteRemoteUser(username: String, removeHome: Bool) async -> (success: Bool, message: String) {
        guard isConnected else { return (false, "Not connected") }
        guard sudoActive || username == "root" else { return (false, "Root / Sudo required") }
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, u != "root" else { return (false, "Cannot delete root user") }
        do {
            let flag = removeHome ? "-r" : ""
            let cmd = sudoActive ? "sudo userdel \(flag) '\(u)'" : "userdel \(flag) '\(u)'"
            _ = try await session.exec(cmd)
            showToast("User '\(u)' deleted successfully")
            log("Deleted user '\(u)'", status: .success)
            return (true, "User deleted successfully")
        } catch {
            showToast("Failed to delete user: \(error.localizedDescription)", isError: true)
            return (false, error.localizedDescription)
        }
    }

    func updateRemoteUser(username: String, newPassword: String?, changeSudo: Bool?, newShell: String?) async -> (success: Bool, message: String) {
        guard isConnected else { return (false, "Not connected") }
        guard sudoActive || username == "root" else { return (false, "Root / Sudo required") }
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let pass = newPassword, !pass.isEmpty {
                let passCmd = "echo '\(u):\(pass)' | chpasswd"
                _ = try await session.exec(sudoActive ? "sudo sh -c \"\(passCmd)\"" : passCmd)
            }
            if let grantSudo = changeSudo {
                if grantSudo {
                    let sudoCmd = "usermod -aG sudo '\(u)' 2>/dev/null || usermod -aG wheel '\(u)' 2>/dev/null || true"
                    _ = try await session.exec(sudoActive ? "sudo \(sudoCmd)" : sudoCmd)
                } else {
                    let remCmd = "gpasswd -d '\(u)' sudo 2>/dev/null || gpasswd -d '\(u)' wheel 2>/dev/null || true"
                    _ = try await session.exec(sudoActive ? "sudo \(remCmd)" : remCmd)
                }
            }
            if let shell = newShell, !shell.isEmpty {
                let shellCmd = "usermod -s '\(shell)' '\(u)'"
                _ = try await session.exec(sudoActive ? "sudo \(shellCmd)" : shellCmd)
            }
            showToast("Updated user '\(u)'")
            log("Updated user '\(u)'", status: .success)
            return (true, "User updated successfully")
        } catch {
            showToast("Failed to update user: \(error.localizedDescription)", isError: true)
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Cron Jobs Management
    func loadCronJobs() async {
        guard isConnected else { return }
        loadingCronJobs = true
        do {
            let jobs = try await session.fetchCronJobs()
            self.cronJobs = jobs
            self.loadingCronJobs = false
        } catch {
            self.loadingCronJobs = false
            showToast("Failed to fetch cron jobs: \(error.localizedDescription)", isError: true)
        }
    }

    func addCronJob(schedule: String, command: String, comment: String) async -> Bool {
        guard isConnected else { return false }
        var updated = cronJobs
        let newJob = CronJob(
            id: UUID().uuidString,
            schedule: schedule.trimmingCharacters(in: .whitespaces),
            command: command.trimmingCharacters(in: .whitespaces),
            comment: comment.trimmingCharacters(in: .whitespaces),
            isEnabled: true,
            rawLine: "",
            isEnvVar: false
        )
        updated.append(newJob)
        do {
            try await session.saveCronJobs(updated)
            self.cronJobs = updated
            showToast("Added cron job")
            log("Added cron job: \(newJob.schedule) \(newJob.command)", status: .success)
            return true
        } catch {
            showToast("Failed to add cron job: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func updateCronJob(id: String, schedule: String, command: String, comment: String) async -> Bool {
        guard isConnected else { return false }
        var updated = cronJobs
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return false }
        updated[idx].schedule = schedule.trimmingCharacters(in: .whitespaces)
        updated[idx].command = command.trimmingCharacters(in: .whitespaces)
        updated[idx].comment = comment.trimmingCharacters(in: .whitespaces)
        do {
            try await session.saveCronJobs(updated)
            self.cronJobs = updated
            showToast("Updated cron job")
            log("Updated cron job", status: .success)
            return true
        } catch {
            showToast("Failed to update cron job: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func toggleCronJob(id: String) async {
        guard isConnected else { return }
        var updated = cronJobs
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[idx].isEnabled.toggle()
        do {
            try await session.saveCronJobs(updated)
            self.cronJobs = updated
            let state = updated[idx].isEnabled ? "enabled" : "disabled"
            showToast("Cron job \(state)")
            log("Toggled cron job to \(state)", status: .success)
        } catch {
            showToast("Failed to update cron job state: \(error.localizedDescription)", isError: true)
        }
    }

    func deleteCronJob(id: String) async {
        guard isConnected else { return }
        var updated = cronJobs
        updated.removeAll(where: { $0.id == id })
        do {
            try await session.saveCronJobs(updated)
            self.cronJobs = updated
            showToast("Deleted cron job")
            log("Deleted cron job", status: .success)
        } catch {
            showToast("Failed to delete cron job: \(error.localizedDescription)", isError: true)
        }
    }

    func runCronJobNow(command: String) async -> CronRunResult {
        guard isConnected else {
            return CronRunResult(command: command, durationMs: 0, exitCode: 1, output: "Not connected to server", timestamp: Date())
        }
        do {
            let res = try await session.runCronJobNow(command: command)
            return CronRunResult(command: command, durationMs: res.durationMs, exitCode: res.exitCode, output: res.output, timestamp: Date())
        } catch {
            return CronRunResult(command: command, durationMs: 0, exitCode: 1, output: "Execution failed: \(error.localizedDescription)", timestamp: Date())
        }
    }

    func fetchCronLogs() async {
        guard isConnected else { return }
        loadingCronLogs = true
        do {
            let logs = try await session.fetchCronLogs()
            self.cronLogs = logs
            self.loadingCronLogs = false
        } catch {
            self.loadingCronLogs = false
            showToast("Failed to fetch cron logs: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Security & Network Methods
    func fetchSecurityData() async {
        guard isConnected else { return }
        loadingSecurity = true
        defer { loadingSecurity = false }

        // 1. Fetch Listening Ports
        do {
            let cmd = "ss -tulpn 2>/dev/null || netstat -tulpn 2>/dev/null || lsof -i -P -n 2>/dev/null"
            let output = try await session.exec(cmd)
            var ports: [ListeningPortInfo] = []
            let lines = output.components(separatedBy: CharacterSet.newlines)
            for line in lines {
                if line.contains("LISTEN") || line.contains("udp") || line.contains("tcp") {
                    let parts = line.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }
                    if parts.count >= 4 {
                        let proto = parts.first?.lowercased().contains("udp") == true ? "UDP" : "TCP"
                        var portNum = 0
                        var bindAddr = "0.0.0.0"
                        let addrCol = parts.first(where: { $0.contains(":") || $0.contains("*") }) ?? ""
                        let subParts = addrCol.components(separatedBy: ":")
                        if let last = subParts.last, let p = Int(last) {
                            portNum = p
                            bindAddr = subParts.dropLast().joined(separator: ":")
                            if bindAddr.isEmpty { bindAddr = "*" }
                        }
                        let procName = parts.last ?? "unknown"
                        if portNum > 0 {
                            ports.append(ListeningPortInfo(port: portNum, protocolType: proto, processName: procName, pid: 0, user: "system", bindAddress: bindAddr))
                        }
                    }
                }
            }
            self.listeningPorts = Array(Set(ports)).sorted(by: { $0.port < $1.port })
        } catch {}

        // 2. Fetch UFW Status & Rules
        do {
            let ufwCmd = sudoActive ? "sudo ufw status numbered" : "ufw status numbered"
            let output = try await session.exec(ufwCmd)
            let outputLines = output.components(separatedBy: CharacterSet.newlines)
            self.ufwStatusText = outputLines.first ?? "Status: unknown"
            var rules: [UFWRuleInfo] = []
            for line in outputLines {
                if line.contains("[") && line.contains("]") {
                    let parts = line.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }
                    if parts.count >= 3 {
                        let numStr = parts[0].replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
                        let num = Int(numStr) ?? 0
                        let toP = parts[1]
                        let act = parts[2]
                        let fromP = parts.count > 3 ? parts[3] : "Anywhere"
                        rules.append(UFWRuleInfo(ruleNumber: num, toPort: toP, action: act, fromIP: fromP, v6: line.contains("(v6)")))
                    }
                }
            }
            self.ufwRules = rules
        } catch {
            self.ufwStatusText = "UFW not active / available"
        }

        // 3. Fetch SSL Certificates
        do {
            let certCmd = sudoActive ? "sudo certbot certificates 2>/dev/null || ls -la /etc/letsencrypt/live 2>/dev/null" : "certbot certificates 2>/dev/null"
            let output = try await session.exec(certCmd)
            var certs: [SSLCertInfo] = []
            var currentDomain = ""
            var days = 60

            let lines = output.components(separatedBy: CharacterSet.newlines)
            for line in lines {
                if line.contains("Certificate Name:") || line.contains("Domains:") {
                    let parts = line.components(separatedBy: ":")
                    if parts.count > 1 {
                        currentDomain = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
                    }
                } else if line.contains("Expiry Date:") || line.contains("VALID:") {
                    if line.contains("VALID:") {
                        let parts = line.components(separatedBy: "VALID:")
                        if parts.count > 1, let d = Int(parts[1].components(separatedBy: " ").first(where: { Int($0) != nil }) ?? "") {
                            days = d
                        }
                    }
                    if !currentDomain.isEmpty {
                        certs.append(SSLCertInfo(domain: currentDomain, issuer: "Let's Encrypt", expiryDate: Date().addingTimeInterval(Double(days * 86400)), daysRemaining: days, certPath: "/etc/letsencrypt/live/\(currentDomain)"))
                        currentDomain = ""
                    }
                }
            }
            self.sslCerts = certs
        } catch {}
    }

    func toggleUFWRule(addPort: String, action: String) async {
        guard isConnected else { return }
        do {
            let cmd = sudoActive ? "sudo ufw \(action.lowercased()) \(addPort)" : "ufw \(action.lowercased()) \(addPort)"
            _ = try await session.exec(cmd)
            showToast("UFW rule updated: \(action) \(addPort)")
            await fetchSecurityData()
        } catch {
            showToast("Failed to update UFW rule: \(error.localizedDescription)", isError: true)
        }
    }






    // MARK: - Health & Uptime Methods
    func checkUptimeTargets() async {
        guard isConnected else { return }
        var updated = uptimeTargets
        for i in 0..<updated.count {
            let target = updated[i]
            let cmd = "curl -s -o /dev/null -w \"%{http_code}:%{time_total}\" --max-time 5 \"\(target.url)\" 2>/dev/null || echo \"000:0\""
            if let res = try? await session.exec(cmd) {
                let parts = res.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).components(separatedBy: ":")
                if parts.count >= 2, let code = Int(parts[0]), let latencyDouble = Double(parts[1]) {
                    let wasUp = target.isUp
                    let nowUp = (code >= 200 && code < 400)
                    updated[i].statusCode = code
                    updated[i].latencyMs = Int(latencyDouble * 1000)
                    updated[i].isUp = nowUp
                    updated[i].lastChecked = Date()

                    if wasUp && !nowUp {
                        NotificationManager.shared.sendNotification(
                            title: "🚨 Uptime Alert: \(target.name) is DOWN",
                            body: "\(target.url) returned HTTP status \(code).",
                            identifierKey: "uptime_down_\(target.id)",
                            cooldownSeconds: 300
                        )
                    } else if !wasUp && nowUp {
                        NotificationManager.shared.sendNotification(
                            title: "🟢 Uptime Recovery: \(target.name) is UP",
                            body: "\(target.url) is back online (HTTP \(code)).",
                            identifierKey: "uptime_up_\(target.id)",
                            cooldownSeconds: 300
                        )
                    }
                }
            }
        }
        if !updated.isEmpty {
            self.uptimeTargets = updated
        }
    }

    func recordHealthHistory(cpu: Double, ram: Double, disk: Double, connections: Int) {
        dashboardCpuHistory.append(cpu)
        if dashboardCpuHistory.count > 45 { dashboardCpuHistory.removeFirst() }
        dashboardRamHistory.append(ram)
        if dashboardRamHistory.count > 45 { dashboardRamHistory.removeFirst() }
        healthHistory.append(HealthHistoryPoint(timestamp: Date(), cpu: cpu, ram: ram, disk: disk, connections: connections))
        if healthHistory.count > 60 { healthHistory.removeFirst() }
    }

    func evaluateHealthTelemetry(cpu: Double, ram: Double, disk: Double) {
        if let idx = healthAlertRules.firstIndex(where: { $0.metricName == "CPU Usage" }), healthAlertRules[idx].isEnabled {
            let threshold = healthAlertRules[idx].thresholdPercent
            if cpu > threshold {
                if !healthAlertRules[idx].isTriggered {
                    healthAlertRules[idx].isTriggered = true
                    healthAlertRules[idx].lastTriggeredAt = Date()
                }
                NotificationManager.shared.sendNotification(
                    title: "🔥 High CPU Usage Alert",
                    body: String(format: "Server CPU load is at %.1f%% (threshold: %.0f%%)", cpu, threshold),
                    identifierKey: "alert_cpu_high",
                    cooldownSeconds: 300
                )
            } else if healthAlertRules[idx].isTriggered {
                healthAlertRules[idx].isTriggered = false
            }
        }

        if let idx = healthAlertRules.firstIndex(where: { $0.metricName == "Memory Usage" }), healthAlertRules[idx].isEnabled {
            let threshold = healthAlertRules[idx].thresholdPercent
            if ram > threshold {
                if !healthAlertRules[idx].isTriggered {
                    healthAlertRules[idx].isTriggered = true
                    healthAlertRules[idx].lastTriggeredAt = Date()
                }
                NotificationManager.shared.sendNotification(
                    title: "🧠 High Memory Usage Alert",
                    body: String(format: "Server RAM usage is at %.1f%% (threshold: %.0f%%)", ram, threshold),
                    identifierKey: "alert_ram_high",
                    cooldownSeconds: 300
                )
            } else if healthAlertRules[idx].isTriggered {
                healthAlertRules[idx].isTriggered = false
            }
        }

        if let idx = healthAlertRules.firstIndex(where: { $0.metricName == "Disk Usage" }), healthAlertRules[idx].isEnabled {
            let threshold = healthAlertRules[idx].thresholdPercent
            if disk > threshold {
                if !healthAlertRules[idx].isTriggered {
                    healthAlertRules[idx].isTriggered = true
                    healthAlertRules[idx].lastTriggeredAt = Date()
                }
                NotificationManager.shared.sendNotification(
                    title: "💾 Storage Warning: Disk Full",
                    body: String(format: "Server disk usage is at %.1f%% (threshold: %.0f%%)", disk, threshold),
                    identifierKey: "alert_disk_high",
                    cooldownSeconds: 300
                )
            } else if healthAlertRules[idx].isTriggered {
                healthAlertRules[idx].isTriggered = false
            }
        }
    }

    func pollBackgroundAlertsAndLogins() async {
        guard isConnected else { return }
        if let h = try? await session.fetchHealth() {
            await MainActor.run {
                self.recordHealthHistory(cpu: h.cpu, ram: h.ram, disk: h.disk, connections: h.connections)
                self.evaluateHealthTelemetry(cpu: h.cpu, ram: h.ram, disk: h.disk)
            }
        }

        // Live sessions audit and new login detection
        if let sessions = try? await session.fetchActiveUserSessions() {
            await MainActor.run {
                self.processActiveSessionsPoll(sessions)
            }
        }
    }

    private func processActiveSessionsPoll(_ currentSessions: [ActiveUserSession]) {
        let currentKeys = Set(currentSessions.map { $0.id })

        if !hasTrackedInitialSessions {
            // Seed baseline on first poll so pre-existing sessions do not cause notification spam
            knownSessionKeys = currentKeys
            hasTrackedInitialSessions = true
            activeSessions = currentSessions
            return
        }

        // Identify newly connected sessions
        let newKeys = currentKeys.subtracting(knownSessionKeys)
        for key in newKeys {
            if let s = currentSessions.first(where: { $0.id == key }) {
                let fromInfo = (s.fromHost.isEmpty || s.fromHost == "local") ? "" : " from \(s.fromHost)"
                let cmdInfo = (s.what.isEmpty || s.what == "shell") ? "" : " (\(s.what))"
                NotificationManager.shared.sendNotification(
                    title: "👤 New User Logged In",
                    body: "User '\(s.user)' logged in on \(s.tty)\(fromInfo)\(cmdInfo).",
                    identifierKey: "user_login_\(s.id)",
                    cooldownSeconds: 86400
                )
                log("New user session detected: \(s.user) on \(s.tty)\(fromInfo)")
            }
        }

        // Log sessions that ended
        let departedKeys = knownSessionKeys.subtracting(currentKeys)
        for key in departedKeys {
            if let old = activeSessions.first(where: { $0.id == key }) {
                log("Session ended: \(old.user) on \(old.tty)")
            }
        }

        knownSessionKeys = currentKeys
        if activeSessions != currentSessions {
            activeSessions = currentSessions
        }
    }

    func refreshActiveSessions() async {
        guard isConnected else { return }
        loadingSessions = true
        defer { loadingSessions = false }
        do {
            let sessions = try await session.fetchActiveUserSessions()
            let history = (try? await session.fetchLoginAuditHistory(limit: 30)) ?? []
            let failed = (try? await session.fetchFailedLogins(limit: 20)) ?? []
            await MainActor.run {
                self.processActiveSessionsPoll(sessions)
                self.loginHistory = history
                self.failedLogins = failed
            }
        } catch {
            showToast("Failed to refresh sessions: \(error.localizedDescription)", isError: true)
        }
    }

    func terminateSession(session: ActiveUserSession) async -> Bool {
        guard isConnected else { return false }
        terminatingSessionId = session.id
        defer { terminatingSessionId = nil }
        do {
            let msg = try await self.session.terminateUserSession(
                tty: session.tty,
                pid: session.pid.isEmpty ? nil : session.pid,
                user: session.user,
                sessionId: session.sessionId.isEmpty ? nil : session.sessionId
            )
            let sessionLabel = session.isNoTTY ? (session.pid.isEmpty ? "notty" : "PID \(session.pid)") : session.tty
            log("Terminated session \(session.user) on \(sessionLabel): \(msg)", status: .success)
            showToast("Terminated session on \(sessionLabel)")
            try? await Task.sleep(nanoseconds: 500_000_000)
            await refreshActiveSessions()
            return true
        } catch {
            log("Failed to terminate session on \(session.tty): \(error.localizedDescription)", status: .failure)
            showToast("Failed to terminate session: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func terminateAllOtherSessions() async -> Int {
        guard isConnected else { return 0 }
        let toKick = activeSessions.filter { !$0.isCurrentAppSession }
        guard !toKick.isEmpty else { return 0 }
        var kicked = 0
        for s in toKick {
            let ok = await terminateSession(session: s)
            if ok { kicked += 1 }
        }
        await refreshActiveSessions()
        return kicked
    }

    func broadcastMessage(_ text: String) async -> Bool {
        guard isConnected else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            let msg = try await self.session.broadcastWallMessage(trimmed)
            log("Broadcasted wall message: \(trimmed)", status: .success)
            showToast(msg.isEmpty ? "Broadcast message sent to all users" : msg)
            return true
        } catch {
            showToast("Failed to broadcast: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func openSessions() {
        page = .sessions
    }

    // MARK: - System Resource Cleaning (Temp, RAM, Swap, CPU)

    func cleanTemp() async -> (freedBytes: Int64, summary: String) {
        guard isConnected else { return (0, "Not connected to server") }
        do {
            let res = try await session.cleanTemp()
            log("Cleaned temporary files (\(Formatters.bytes(res.freedBytes)) freed)", status: .success)
            showToast(res.summary)
            return res
        } catch {
            log("Failed to clean temp files: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return (0, error.localizedDescription)
        }
    }

    func cleanRAM() async -> (freedBytes: Int64, summary: String) {
        guard isConnected else { return (0, "Not connected to server") }
        do {
            let res = try await session.cleanRAM()
            log("Cleaned RAM cache (\(Formatters.bytes(res.freedBytes)) freed)", status: .success)
            showToast(res.summary)
            return res
        } catch {
            log("Failed to clean RAM caches: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return (0, error.localizedDescription)
        }
    }

    func cleanSwap() async -> (freedBytes: Int64, summary: String) {
        guard isConnected else { return (0, "Not connected to server") }
        do {
            let res = try await session.cleanSwap()
            log("Cleaned swap space (\(Formatters.bytes(res.freedBytes)) freed)", status: .success)
            showToast(res.summary)
            return res
        } catch {
            log("Failed to clean swap: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return (0, error.localizedDescription)
        }
    }

    func cleanCPU() async -> (zombiesKilled: Int, summary: String) {
        guard isConnected else { return (0, "Not connected to server") }
        do {
            let res = try await session.cleanCPU()
            log("Cleaned CPU / Defunct processes (\(res.zombiesKilled) reaped)", status: .success)
            showToast(res.summary)
            return res
        } catch {
            log("Failed to clean CPU: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return (0, error.localizedDescription)
        }
    }

    func cleanAllSystemResources() async -> SystemCleanResult {
        guard isConnected else {
            return SystemCleanResult(statusMessage: "Not connected to server", isSuccess: false)
        }
        isCleaningSystem = true
        defer { isCleaningSystem = false }
        do {
            let res = try await session.cleanAllSystemResources()
            lastCleanResult = res
            log(res.statusMessage, status: .success)
            showToast(res.statusMessage)
            return res
        } catch {
            let fail = SystemCleanResult(statusMessage: error.localizedDescription, isSuccess: false)
            lastCleanResult = fail
            log("Deep clean failed: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return fail
        }
    }

    // MARK: - Swap Memory & Automatic Disk Expansion

    func refreshSwapOverview() async {
        guard isConnected else { return }
        loadingSwapOverview = true
        defer { loadingSwapOverview = false }
        do {
            swapOverview = try await session.fetchSwapOverview()
        } catch {
            showToast("Failed to inspect swap: \(error.localizedDescription)", isError: true)
        }
    }

    func addSwapMemory(
        sizeMB: Int,
        path: String = "/swapfile",
        persistFstab: Bool = true,
        swappiness: Int? = nil,
        replaceExisting: Bool = false
    ) async -> SwapOperationResult {
        guard isConnected else {
            return SwapOperationResult(success: false, message: "Not connected to server")
        }
        do {
            let res = try await session.addSwapMemory(
                sizeMB: sizeMB,
                path: path,
                persistFstab: persistFstab,
                swappiness: swappiness,
                replaceExisting: replaceExisting
            )
            log(res.message, status: .success)
            showToast(res.message)
            await refreshSwapOverview()
            return res
        } catch {
            log("Failed to add swap: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return SwapOperationResult(success: false, message: error.localizedDescription)
        }
    }

    func removeSwapMemory(path: String) async -> SwapOperationResult {
        guard isConnected else {
            return SwapOperationResult(success: false, message: "Not connected to server")
        }
        do {
            let res = try await session.removeSwapMemory(path: path)
            log(res.message, status: .success)
            showToast(res.message)
            await refreshSwapOverview()
            return res
        } catch {
            log("Failed to remove swap: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return SwapOperationResult(success: false, message: error.localizedDescription)
        }
    }

    func updateSwappiness(_ value: Int) async -> SwapOperationResult {
        guard isConnected else {
            return SwapOperationResult(success: false, message: "Not connected to server")
        }
        do {
            let res = try await session.setSwappiness(value)
            log(res.message, status: .success)
            showToast(res.message)
            await refreshSwapOverview()
            return res
        } catch {
            log("Failed to set swappiness: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return SwapOperationResult(success: false, message: error.localizedDescription)
        }
    }

    func refreshStorageOverview(rescan: Bool = false) async {
        guard isConnected else { return }
        loadingStorageOverview = true
        defer { loadingStorageOverview = false }
        do {
            storageOverview = try await session.fetchStorageOverview(rescan: rescan)
        } catch {
            showToast("Failed to inspect storage: \(error.localizedDescription)", isError: true)
        }
    }

    func autoExpandStorage(mountPoint: String? = "/") async -> StorageExpandResult {
        guard isConnected else {
            return StorageExpandResult(success: false, message: "Not connected to server")
        }
        do {
            let res = try await session.autoExpandStorage(mountPoint: mountPoint)
            log(res.message, status: .success)
            showToast(res.message)
            await refreshStorageOverview(rescan: false)
            return res
        } catch {
            log("Storage expansion failed: \(error.localizedDescription)", status: .failure)
            showToast(error.localizedDescription, isError: true)
            return StorageExpandResult(success: false, message: error.localizedDescription)
        }
    }
}

struct RemoteUser: Identifiable {
    let id = UUID()
    let username: String
    let uid: String
    let gid: String
    let homeDir: String
    let shell: String
    let hasSudo: Bool
    let hasSSHKey: Bool
    let projectAccess: [String]
}

struct RemoteUserActivity: Identifiable {
    let id = UUID()
    let user: String
    let command: String
    let time: String
    let pid: String
}

struct InstalledServiceSpace: Identifiable {
    let id = UUID()
    let name: String
    let command: String
    let path: String
    let spaceUsage: String
    let isInstalled: Bool
}

struct AptUpdateInfo {
    let lastUpdateDate: String
    let upgradableCount: Int
    let upgradableSummary: String
}

struct ServerDiagnosticResult {
    let latencyMs: Int
    let osInfo: String
    let uptime: String
    let diskUsage: String
    let memoryUsage: String
    let sudoPrivilege: String
    let dockerVersion: String
}

struct ActivityItem: Identifiable {
    enum Status { case success, failure }
    let id = UUID()
    let action: String
    let projectName: String?
    let userName: String
    let status: Status
    let serverKey: String
    let timestamp = Date()
}
