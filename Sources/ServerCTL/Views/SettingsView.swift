import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var notifier = NotificationManager.shared
    @State private var testingNotification = false

    // Diagnostics State
    @State private var diagnostics: ServerDiagnosticResult?
    @State private var runningDiagnostics = false

    // Path Verification State
    @State private var folderVerifyState: VerifyState = .idle

    // Services & Storage State
    @State private var servicesSpace: [InstalledServiceSpace] = []
    @State private var checkingServicesSpace = false

    // APT Packages State
    @State private var aptInfo: AptUpdateInfo?
    @State private var checkingApt = false
    @State private var runningAptUpdate = false
    @State private var runningAptUpgrade = false
    @State private var aptOutputLog: String?
    @State private var showAptLogModal = false

    // GitHub Integration State
    @State private var testingGitHubToken = false
    @State private var gitHubTokenStatus: (valid: Bool, message: String)?

    // Gemini AI Integration State
    @State private var geminiKeyInput = ""
    @State private var testingGeminiKey = false
    @State private var geminiKeyStatus: (valid: Bool, message: String)?

    // User Management State
    @State private var remoteUsers: [RemoteUser] = []
    @State private var userActivities: [RemoteUserActivity] = []
    @State private var loadingUsers = false
    @State private var showAddUserSheet = false
    @State private var newUsername = ""
    @State private var newUserPassword = ""
    @State private var grantSudoPrivilege = false
    @State private var generateSSHKey = true
    @State private var creatingUser = false

    // Edit User State
    @State private var selectedUserForEdit: RemoteUser?
    @State private var editPassword = ""
    @State private var editSudo = false
    @State private var editShell = "/bin/bash"
    @State private var updatingUser = false

    // Delete User State
    @State private var selectedUserForDelete: RemoteUser?
    @State private var removeHomeOnDelete = false
    @State private var deletingUser = false

    // SSH Dialog State after User Creation
    @State private var createdUserSSHModal: CreatedUserSSHItem?

    @State private var selectedUserForSSHKey: RemoteUser?
    @State private var customSSHPublicKey = ""
    @State private var addingSSHKey = false
    @State private var selectedUserForProjectAccess: RemoteUser?
    @State private var customProjectDir = ""
    @State private var grantingAccess = false

    // Cron Jobs State
    @State private var cronViewMode: CronViewMode = .jobs
    @State private var showAddCronSheet = false
    @State private var editingCronJob: CronJob? = nil
    @State private var cronScheduleInput = "*/5 * * * *"
    @State private var cronCommandInput = ""
    @State private var cronCommentInput = ""
    @State private var savingCronJob = false
    @State private var selectedCronForDelete: CronJob? = nil
    @State private var deletingCronJob = false

    @State private var runningCronJobId: String? = nil
    @State private var showCronRunModal = false
    @State private var activeCronRunResult: CronRunResult? = nil
    @State private var cronLogSearch = ""

    enum CronViewMode: String, CaseIterable, Identifiable {
        case jobs = "Cron Jobs"
        case logs = "Server Logs"
        var id: String { rawValue }
    }

    enum VerifyState {
        case idle, checking, exists, fileNotDir, missing
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Settings",
                subtitle: "Tabbed server configuration, task manager, user access control, service space & system package updates"
            )

            HStack(spacing: 0) {
                // Left Sidebar Tabs
                VStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { tab in
                        Button {
                            app.settingsTab = tab
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .frame(width: 18)
                                Text(tab.rawValue)
                                    .font(STT.monoSm)
                                Spacer()
                            }
                            .foregroundStyle(app.settingsTab == tab ? STT.cyan : STT.zinc400)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(app.settingsTab == tab ? STT.cyan.opacity(0.12) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(app.settingsTab == tab ? STT.cyan.opacity(0.4) : Color.clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(16)
                .frame(width: 220)
                .background(STT.zinc900)
                .overlay(Rectangle().frame(width: 1).foregroundStyle(STT.border), alignment: .trailing)

                // Main Content Area
                VStack(spacing: 0) {
                    if app.settingsTab == .taskManager {
                        TaskManagerView()
                    } else if app.settingsTab == .security {
                        SecurityView()
                    } else if app.settingsTab == .health {
                        HealthView()
                    } else if app.settingsTab == .setup {
                        ServerSetupView()
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                switch app.settingsTab {
                                case .general:
                                    sessionDiagnosticsCard
                                    projectsRootCard
                                    securityCard
                                    aboutCard
                                case .backup:
                                    BackupView()
                                case .security, .health, .taskManager, .setup:
                                    EmptyView()
                                case .cron:
                                    cronSection
                                case .users:
                                    userManagementSection
                                case .storage:
                                    StorageExpansionCard()
                                    SwapMemoryCard()
                                    servicesSpaceCard
                                case .packages:
                                    aptUpdatesCard
                                case .github:
                                    githubIntegrationCard
                                case .gemini:
                                    geminiIntegrationCard
                                case .appPrefs:
                                    preferencesCard
                                }
                            }
                            .padding(24)
                            .frame(maxWidth: 850, alignment: .leading)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if app.isConnected {
                loadTabContent(app.settingsTab)
            }
        }
        .onChange(of: app.settingsTab) { oldValue, newTab in
            if app.isConnected {
                loadTabContent(newTab)
            }
        }
    }

    private func loadTabContent(_ tab: SettingsTab) {
        switch tab {
        case .setup:
            if app.serverSetupItems.isEmpty {
                Task { await app.fetchServerSetupStatus() }
            }
        case .security:
            Task { await app.fetchSecurityData() }
        case .storage:
            if servicesSpace.isEmpty { loadServicesSpace() }
            if app.swapOverview == nil {
                Task { await app.refreshSwapOverview() }
            }
            if app.storageOverview == nil {
                Task { await app.refreshStorageOverview(rescan: false) }
            }
        case .packages:
            if aptInfo == nil { loadAptStatus() }
        case .users:
            if remoteUsers.isEmpty { loadUsersAndActivities() }
        case .cron:
            if app.cronJobs.isEmpty {
                Task {
                    await app.loadCronJobs()
                    await app.fetchCronLogs()
                }
            }
        default:
            break
        }
    }

    // MARK: - Section 1: General & Diagnostics
    private var sessionDiagnosticsCard: some View {
        STTCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ACTIVE SSH SESSION & DIAGNOSTICS")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Live connection status and remote host health inspect")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(
                    title: runningDiagnostics ? "Testing…" : "Run Diagnostics",
                    symbol: "bolt.horizontal.circle",
                    kind: .primary,
                    loading: runningDiagnostics
                ) {
                    executeDiagnostics()
                }
            }

            VStack(spacing: 8) {
                row("Host Target", "\(app.username)@\(app.host):\(app.port)")
                row("Privileges", app.sudoActive ? "Root privileges active (sudo)" : "Standard user (\(app.username))")
                row("Transport", "ControlMaster UNIX socket multiplexer")
            }
            .padding(.top, 10)

            if let diag = diagnostics {
                Divider()
                    .background(STT.border)
                    .padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(STT.emerald)
                            .font(.system(size: 12))
                        Text("DIAGNOSTIC RESULTS")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.emerald)
                        Spacer()
                        HStack(spacing: 4) {
                            Circle().fill(STT.emerald).frame(width: 6, height: 6)
                            Text("\(diag.latencyMs) ms latency")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.emerald)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(STT.emerald.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        diagTile(title: "OS & Kernel", value: diag.osInfo, symbol: "cpu")
                        diagTile(title: "Uptime", value: diag.uptime, symbol: "clock")
                        diagTile(title: "Root Disk Space", value: diag.diskUsage, symbol: "internaldrive")
                        diagTile(title: "Memory Info", value: diag.memoryUsage, symbol: "memorychip")
                        diagTile(title: "Docker Engine", value: diag.dockerVersion, symbol: "shippingbox")
                        diagTile(title: "Sudo Access", value: diag.sudoPrivilege, symbol: "shield")
                    }
                }
            }
        }
    }

    private func diagTile(title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(STT.cyan)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text(value)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc200)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(STT.zinc900)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    // MARK: - Section 2: User Management (Root / Sudo restricted)
    private var userManagementSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !app.sudoActive && app.username != "root" {
                STTCard {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(STT.amber)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ROOT / SUDO REQUIRED")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.amber)
                            Text("User management, SSH credential creation, activity tracking, and project permission delegation can only be performed by the root user or accounts with active sudo privileges.")
                                .font(.system(size: 12))
                                .foregroundStyle(STT.zinc400)
                        }
                    }
                }
            } else {
                STTCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("LINUX SYSTEM USERS & ACCESS CONTROL")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.zinc400)
                            Text("Create, update & manage server users, SSH keys, sudo privileges & project permissions")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            STTButton(
                                title: app.activeSessions.isEmpty ? "Active Sessions" : "Active Sessions (\(app.activeSessions.count))",
                                symbol: "person.2.fill",
                                kind: .outline
                            ) {
                                app.page = .sessions
                            }
                            STTButton(
                                title: loadingUsers ? "Loading…" : "Refresh Users",
                                symbol: "arrow.clockwise",
                                kind: .outline,
                                loading: loadingUsers
                            ) {
                                loadUsersAndActivities()
                            }
                            STTButton(
                                title: "Create New User",
                                symbol: "person.badge.plus",
                                kind: .primary
                            ) {
                                showAddUserSheet = true
                            }
                        }
                    }

                    if remoteUsers.isEmpty {
                        VStack(spacing: 8) {
                            if loadingUsers {
                                ProgressView().controlSize(.small)
                                Text("Fetching linux users & SSH keys…")
                                    .font(STT.monoSm)
                                    .foregroundStyle(STT.zinc400)
                            } else {
                                Text("Click 'Refresh Users' to inspect system users.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc500)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(remoteUsers) { u in
                                HStack(spacing: 12) {
                                    Image(systemName: u.hasSudo ? "shield.fill" : "person.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(u.hasSudo ? STT.rootAccent : STT.cyan)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(u.username)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(STT.zinc100)
                                            Text("(UID: \(u.uid))")
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.zinc500)
                                            if u.hasSudo {
                                                Text("SUDO")
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.rootAccent)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(STT.rootAccent.opacity(0.15))
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text("\(u.homeDir) · Shell: \(u.shell)")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc500)
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 4) {
                                        HStack(spacing: 6) {
                                            if u.hasSSHKey {
                                                Badge(text: "SSH Key Set", kind: .success)
                                            } else {
                                                Badge(text: "No Key", kind: .warning)
                                            }

                                            Button("Edit User") {
                                                selectedUserForEdit = u
                                                editPassword = ""
                                                editSudo = u.hasSudo
                                                editShell = u.shell
                                            }
                                            .buttonStyle(.plain)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)

                                            Button("Add SSH Key") {
                                                selectedUserForSSHKey = u
                                            }
                                            .buttonStyle(.plain)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)

                                            Button("Grant Access") {
                                                selectedUserForProjectAccess = u
                                                customProjectDir = app.projectsRoot
                                            }
                                            .buttonStyle(.plain)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)

                                            if u.username != "root" {
                                                Button("Delete") {
                                                    selectedUserForDelete = u
                                                    removeHomeOnDelete = false
                                                }
                                                .buttonStyle(.plain)
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.red)
                                            }
                                        }

                                        Text("Projects: \(u.projectAccess.joined(separator: ", "))")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc400)
                                    }
                                }
                                .padding(10)
                                .background(STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                            }
                        }
                        .padding(.top, 10)
                    }
                }

                // USER ACTIVITIES CARD
                STTCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("USER ACTIVITIES & RUNNING PROCESSES")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.zinc400)
                            Text("Real-time snapshot of active commands and process execution by users")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                        Spacer()
                    }

                    if userActivities.isEmpty {
                        Text("No active user processes registered.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                            .padding(.vertical, 12)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(userActivities.prefix(15)) { act in
                                HStack {
                                    Text(act.user)
                                        .font(STT.monoSm)
                                        .fontWeight(.bold)
                                        .foregroundStyle(act.user == "root" ? STT.rootAccent : STT.cyan)
                                        .frame(width: 80, alignment: .leading)

                                    Text(act.pid)
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                        .frame(width: 50, alignment: .leading)

                                    Text(act.command)
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc300)
                                        .lineLimit(1)

                                    Spacer()

                                    Text(act.time)
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                }
                                .padding(8)
                                .background(STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .padding(.top, 10)
                    }
                }
            }
        }
        .sheet(isPresented: $showAddUserSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Create New Linux System User")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(STT.zinc100)

                STTField(label: "Username", text: $newUsername, placeholder: "e.g. dev_deployer")

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Password")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        Spacer()
                        Button("Auto Generate") {
                            newUsername = newUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                            newUserPassword = generateSecurePassword()
                        }
                        .buttonStyle(.plain)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.cyan)
                    }
                    STTField(label: "", text: $newUserPassword, placeholder: "Enter or auto generate password")
                }

                Toggle("Grant Sudo Privileges (Admin / Root access)", isOn: $grantSudoPrivilege)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                Toggle("Generate Ed25519 SSH Keypair & Authorized Key", isOn: $generateSSHKey)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                        showAddUserSheet = false
                    }
                    STTButton(title: creatingUser ? "Creating…" : "Create User", symbol: "person.badge.plus", kind: .primary, loading: creatingUser) {
                        executeCreateUser()
                    }
                }
            }
            .padding(20)
            .frame(width: 460)
            .background(STT.bg)
        }
        .sheet(item: $createdUserSSHModal) { item in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(STT.emerald)
                        .font(.system(size: 18))
                    Text("User '\(item.username)' Created Successfully")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                }

                Text("You can now connect to this server as user '@\(item.username)' using SSH:")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc400)

                VStack(alignment: .leading, spacing: 8) {
                    Text("SSH Terminal Command:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)

                    HStack {
                        Text(item.sshCmd)
                            .font(STT.monoSm)
                            .foregroundStyle(STT.cyan)
                            .textSelection(.enabled)
                        Spacer()
                        STTButton(title: "Copy SSH Command", symbol: "doc.on.doc", kind: .outline) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.sshCmd, forType: .string)
                            app.showToast("SSH command copied to clipboard")
                        }
                    }
                    .padding(10)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.cyan.opacity(0.3), lineWidth: 1))
                }

                HStack {
                    Spacer()
                    STTButton(title: "Done", symbol: "checkmark", kind: .primary) {
                        createdUserSSHModal = nil
                    }
                }
            }
            .padding(20)
            .frame(width: 520)
            .background(STT.bg)
        }
        .sheet(item: $selectedUserForEdit) { u in
            VStack(alignment: .leading, spacing: 14) {
                Text("Edit User Settings: @\(u.username)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(STT.zinc100)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("New Password (leave blank to keep current)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        Spacer()
                        Button("Auto Generate") {
                            editPassword = generateSecurePassword()
                        }
                        .buttonStyle(.plain)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.cyan)
                    }
                    STTField(label: "", text: $editPassword, placeholder: "New password")
                }

                Toggle("Sudo Privileges", isOn: $editSudo)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                STTField(label: "Login Shell", text: $editShell, placeholder: "/bin/bash")

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                        selectedUserForEdit = nil
                    }
                    STTButton(title: updatingUser ? "Updating…" : "Save Changes", symbol: "checkmark", kind: .primary, loading: updatingUser) {
                        executeUpdateUser(username: u.username)
                    }
                }
            }
            .padding(20)
            .frame(width: 440)
            .background(STT.bg)
        }
        .sheet(item: $selectedUserForDelete) { u in
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(STT.red)
                    Text("Delete Remote User @\(u.username)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                }

                Text("Are you sure you want to delete system user '\(u.username)' from this server?")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                Toggle("Delete Home Directory (\(u.homeDir))", isOn: $removeHomeOnDelete)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.red)

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                        selectedUserForDelete = nil
                    }
                    STTButton(title: deletingUser ? "Deleting…" : "Delete User", symbol: "trash.fill", kind: .destructive, loading: deletingUser) {
                        executeDeleteUser(username: u.username)
                    }
                }
            }
            .padding(20)
            .frame(width: 440)
            .background(STT.bg)
        }
        .sheet(item: $selectedUserForSSHKey) { u in
            VStack(alignment: .leading, spacing: 14) {
                Text("Add Public SSH Key for @\(u.username)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(STT.zinc100)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Paste Public SSH Key (ssh-ed25519 or ssh-rsa)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    TextEditor(text: $customSSHPublicKey)
                        .font(STT.monoSm)
                        .frame(height: 100)
                        .padding(6)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                        selectedUserForSSHKey = nil
                    }
                    STTButton(title: addingSSHKey ? "Saving…" : "Save SSH Key", symbol: "key.fill", kind: .primary, loading: addingSSHKey) {
                        executeAddSSHKey(username: u.username)
                    }
                }
            }
            .padding(20)
            .frame(width: 500)
            .background(STT.bg)
        }
        .sheet(item: $selectedUserForProjectAccess) { u in
            VStack(alignment: .leading, spacing: 14) {
                Text("Grant Project Workspace Permission to @\(u.username)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(STT.zinc100)

                STTField(label: "Directory Path", text: $customProjectDir, placeholder: "/var/www")

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                        selectedUserForProjectAccess = nil
                    }
                    STTButton(title: grantingAccess ? "Granting…" : "Grant Write Access", symbol: "checkmark.shield", kind: .primary, loading: grantingAccess) {
                        executeGrantProjectAccess(username: u.username)
                    }
                }
            }
            .padding(20)
            .frame(width: 440)
            .background(STT.bg)
        }
    }

    // MARK: - Section 3: Installed Services Storage Inspector
    private var servicesSpaceCard: some View {
        STTCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("INSTALLED SERVICES & STORAGE USAGE")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Check how much disk space installed tools (Node, Docker, Git, PM2, MongoDB, etc.) occupy")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(
                    title: checkingServicesSpace ? "Inspecting…" : "Check Service Space",
                    symbol: "arrow.clockwise",
                    kind: .outline,
                    loading: checkingServicesSpace
                ) {
                    loadServicesSpace()
                }
            }

            if servicesSpace.isEmpty {
                VStack(spacing: 8) {
                    if checkingServicesSpace {
                        ProgressView().controlSize(.small)
                        Text("Calculating disk usage for installed services…")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                    } else {
                        Text("Click 'Check Service Space' to measure disk footprint of Node, Docker, Git, PM2 & installed services.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(servicesSpace) { svc in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(svc.isInstalled ? STT.emerald : STT.zinc600)
                                .frame(width: 8, height: 8)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(svc.name)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(svc.isInstalled ? STT.zinc100 : STT.zinc400)

                                    Text("(\(svc.command))")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                }

                                Text(svc.path)
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Text(svc.spaceUsage)
                                .font(STT.monoSm)
                                .fontWeight(.bold)
                                .foregroundStyle(svc.isInstalled ? STT.cyan : STT.zinc500)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(svc.isInstalled ? STT.cyan.opacity(0.1) : STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(svc.isInstalled ? STT.cyan.opacity(0.3) : STT.zinc800, lineWidth: 1)
                                )
                        }
                        .padding(10)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    // MARK: - Section 4: System Package Updates (APT)
    private var aptUpdatesCard: some View {
        STTCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SYSTEM PACKAGE UPDATES (APT)")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Check last apt update date and run package updates or upgrades")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(
                    title: checkingApt ? "Checking…" : "Check Updates",
                    symbol: "arrow.clockwise",
                    kind: .outline,
                    loading: checkingApt
                ) {
                    loadAptStatus()
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if let apt = aptInfo {
                    HStack(spacing: 12) {
                        diagTile(title: "Last APT Update", value: apt.lastUpdateDate, symbol: "calendar")
                        diagTile(title: "Upgradable Packages", value: apt.upgradableSummary, symbol: "arrow.up.cube")
                    }

                    HStack(spacing: 10) {
                        STTButton(
                            title: runningAptUpdate ? "Updating APT…" : "Run apt update",
                            symbol: "arrow.triangle.2.circlepath",
                            kind: .primary,
                            loading: runningAptUpdate
                        ) {
                            executeAptUpdate()
                        }

                        STTButton(
                            title: runningAptUpgrade ? "Upgrading Packages…" : "Run apt upgrade (-y)",
                            symbol: "arrow.up.circle.fill",
                            kind: .outline,
                            loading: runningAptUpgrade
                        ) {
                            executeAptUpgrade()
                        }

                        if aptOutputLog != nil {
                            STTButton(
                                title: "View Output Log",
                                symbol: "doc.text",
                                kind: .ghost
                            ) {
                                showAptLogModal = true
                            }
                        }
                    }
                    .padding(.top, 6)
                } else {
                    HStack(spacing: 8) {
                        if checkingApt {
                            ProgressView().controlSize(.small)
                            Text("Fetching system package update status…")
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc400)
                        } else {
                            Text("Click 'Check Updates' to view package update status.")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.top, 10)
            .sheet(isPresented: $showAptLogModal) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("APT Execution Output")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                        Spacer()
                        Button("Close") { showAptLogModal = false }
                            .buttonStyle(.plain)
                            .foregroundStyle(STT.cyan)
                    }

                    ScrollView {
                        Text(aptOutputLog ?? "")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc300)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(20)
                .frame(width: 600, height: 400)
                .background(STT.bg)
            }
        }
    }

    // MARK: - Projects & Workspace Root Card
    private var projectsRootCard: some View {
        STTCard {
            Text("PROJECTS & WORKSPACE ROOT")
                .font(STT.monoXs)
                .tracking(1)
                .foregroundStyle(STT.zinc400)

            Text("Default remote directory where server applications & git repositories reside.")
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc500)
                .padding(.top, 4)
                .padding(.bottom, 12)

            HStack(alignment: .bottom, spacing: 10) {
                STTField(label: "Remote directory path", text: $app.projectsRoot, placeholder: "/var/www")

                STTButton(
                    title: "Save",
                    symbol: "checkmark",
                    kind: .primary
                ) {
                    app.updateProjectsRoot(app.projectsRoot)
                }

                STTButton(
                    title: "Verify Path",
                    symbol: "folder.badge.gearshape",
                    kind: .outline
                ) {
                    verifyPath()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Quick Presets")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)

                HStack(spacing: 8) {
                    presetChip("/var/www")
                    presetChip("/home/\(app.username)")
                    presetChip("/srv/apps")
                    presetChip("/opt/projects")
                    presetChip("/root")
                }
            }
            .padding(.top, 12)

            if folderVerifyState != .idle {
                HStack(spacing: 8) {
                    switch folderVerifyState {
                    case .checking:
                        ProgressView().controlSize(.small)
                        Text("Verifying remote folder…").font(STT.monoSm).foregroundStyle(STT.zinc400)
                    case .exists:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(STT.emerald)
                        Text("Remote directory exists and is accessible").font(STT.monoSm).foregroundStyle(STT.emerald)
                    case .fileNotDir:
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(STT.amber)
                        Text("Path exists on remote server but is a file, not a directory").font(STT.monoSm).foregroundStyle(STT.amber)
                    case .missing:
                        Image(systemName: "xmark.circle.fill").foregroundStyle(STT.red)
                        Text("Directory does not exist on remote server").font(STT.monoSm).foregroundStyle(STT.red)
                        Spacer()
                        STTButton(title: "Create Folder", symbol: "folder.badge.plus", kind: .outline) {
                            Task {
                                let success = await app.createRemoteDirectory(app.projectsRoot)
                                if success { folderVerifyState = .exists }
                            }
                        }
                    case .idle:
                        EmptyView()
                    }
                }
                .padding(10)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(.top, 10)
            }
        }
    }

    private func presetChip(_ path: String) -> some View {
        Button {
            app.updateProjectsRoot(path)
            folderVerifyState = .idle
        } label: {
            Text(path)
                .font(STT.monoXs)
                .foregroundStyle(app.projectsRoot == path ? STT.cyan : STT.zinc400)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(app.projectsRoot == path ? STT.cyan.opacity(0.12) : STT.zinc800)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(app.projectsRoot == path ? STT.cyan.opacity(0.4) : STT.zinc700, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section: App & Terminal Preferences
    @State private var showSetupWizardModal = false

    private var preferencesCard: some View {
        STTCard {
            Text("APP & TERMINAL PREFERENCES")
                .font(STT.monoXs)
                .tracking(1)
                .foregroundStyle(STT.zinc400)

            VStack(alignment: .leading, spacing: 16) {

                // Setup Wizard Section
                VStack(alignment: .leading, spacing: 8) {
                    Text("System Permissions & Guided Setup")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc300)

                    Text("Re-run the step-by-step setup wizard to authorize local network access, notification alerts, and macOS Keychain security.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)

                    Button(action: { showSetupWizardModal = true }) {
                        HStack(spacing: 6) {
                            Image(systemName: "shield.authconnector")
                            Text("Run Setup & Permissions Wizard")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(STT.cyan, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                .sheet(isPresented: $showSetupWizardModal) {
                    OnboardingView(isPresented: $showSetupWizardModal)
                }

                Divider().background(STT.border)

                // Terminal Font Size
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Terminal Font Size")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(STT.zinc300)
                        Spacer()
                        Text("\(Int(app.terminalFontSize)) pt")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.cyan)
                    }

                    HStack(spacing: 8) {
                        ForEach([11.0, 12.0, 13.0, 14.0, 16.0], id: \.self) { size in
                            Button {
                                app.updateTerminalFontSize(size)
                            } label: {
                                Text("\(Int(size))pt")
                                    .font(STT.monoXs)
                                    .foregroundStyle(app.terminalFontSize == size ? STT.cyan : STT.zinc400)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(app.terminalFontSize == size ? STT.cyan.opacity(0.12) : STT.zinc900)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(app.terminalFontSize == size ? STT.cyan : STT.zinc800, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Preview: root@server:~# systemctl status nginx")
                        .font(.system(size: CGFloat(app.terminalFontSize), design: .monospaced))
                        .foregroundStyle(STT.emerald)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Divider().background(STT.border)

                // Default Remote Shell
                VStack(alignment: .leading, spacing: 8) {
                    Text("Default Remote Shell")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc300)

                    HStack(spacing: 8) {
                        ForEach(["/bin/bash", "/bin/zsh", "/bin/sh"], id: \.self) { shell in
                            Button {
                                app.updateDefaultShell(shell)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: app.defaultShell == shell ? "largecircle.fill.circle" : "circle")
                                        .font(.system(size: 11))
                                    Text(shell)
                                        .font(STT.monoSm)
                                }
                                .foregroundStyle(app.defaultShell == shell ? STT.cyan : STT.zinc400)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(app.defaultShell == shell ? STT.cyan.opacity(0.12) : STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(app.defaultShell == shell ? STT.cyan : STT.zinc800, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider().background(STT.border)

                // Refresh Interval
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Dashboard Monitoring Refresh Rate")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(STT.zinc300)
                        Spacer()
                        Text(app.refreshInterval == 0 ? "Manual / Off" : (app.refreshInterval == 1 ? "Live · Every 1s" : "Every \(app.refreshInterval)s"))
                            .font(STT.monoSm)
                            .foregroundStyle(app.refreshInterval == 1 ? STT.emerald : STT.cyan)
                    }

                    HStack(spacing: 8) {
                        ForEach([1, 2, 3, 5, 10, 30, 0], id: \.self) { sec in
                            Button {
                                app.updateRefreshInterval(sec)
                            } label: {
                                Text(sec == 0 ? "Off" : (sec == 1 ? "1s (Live)" : "\(sec)s"))
                                    .font(STT.monoXs)
                                    .foregroundStyle(app.refreshInterval == sec ? (sec == 1 ? STT.emerald : STT.cyan) : STT.zinc400)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(app.refreshInterval == sec ? (sec == 1 ? STT.emerald.opacity(0.15) : STT.cyan.opacity(0.12)) : STT.zinc900)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(app.refreshInterval == sec ? (sec == 1 ? STT.emerald : STT.cyan) : STT.zinc800, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider().background(STT.border)

                // System & Push Notifications
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("System & Push Notifications")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(STT.zinc200)
                            Text("Background task alerts, terminal completions, and server health triggers")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                        Spacer()

                        HStack(spacing: 5) {
                            Circle()
                                .fill(notifier.authorizationStatus == .authorized ? STT.emerald : (notifier.authorizationStatus == .denied ? STT.red : STT.amber))
                                .frame(width: 7, height: 7)
                            Text(notificationStatusText(notifier.authorizationStatus))
                                .font(STT.monoXs)
                                .foregroundStyle(notifier.authorizationStatus == .authorized ? STT.emerald : (notifier.authorizationStatus == .denied ? STT.red : STT.amber))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }

                    HStack(spacing: 8) {
                        STTButton(title: "Enable / Request Permission", symbol: "bell.badge.fill", kind: .primary) {
                            NotificationManager.shared.requestAuthorization { granted in
                                if granted {
                                    app.showToast("Notification permission granted!", isError: false)
                                } else {
                                    app.showToast("Notification permission denied in macOS System Settings.", isError: true)
                                }
                            }
                        }

                        STTButton(title: testingNotification ? "Sending..." : "Send Test Notification", symbol: "paperplane.fill", kind: .normal, loading: testingNotification) {
                            testingNotification = true
                            NotificationManager.shared.sendTestNotification { success, msg in
                                testingNotification = false
                                app.showToast(msg, isError: !success)
                            }
                        }

                        STTButton(title: "Open System Settings", symbol: "gearshape", kind: .outline) {
                            NotificationManager.shared.openSystemNotificationSettings()
                        }
                    }
                }
            }
            .padding(.top, 12)
        }
    }

    private func notificationStatusText(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Enabled"
        case .denied: return "Disabled in macOS"
        case .provisional: return "Provisional"
        case .notDetermined: return "Not Requested"
        @unknown default: return "Unknown"
        }
    }

    // MARK: - Section: GitHub Integration
    private var githubIntegrationCard: some View {
        STTCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GITHUB INTEGRATION & API TOKEN")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Personal access token used for private git pull, clone and deployment operations.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                if app.githubTokenSaved {
                    Badge(text: "Keychain Secured", kind: .success)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                GitHubTokenEditor()

                if app.githubTokenSaved || !app.githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 10) {
                        STTButton(
                            title: testingGitHubToken ? "Testing…" : "Test Token via GitHub API",
                            symbol: "paperplane",
                            kind: .outline,
                            loading: testingGitHubToken
                        ) {
                            testToken()
                        }

                        if let status = gitHubTokenStatus {
                            HStack(spacing: 5) {
                                Image(systemName: status.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(status.valid ? STT.emerald : STT.red)
                                Text(status.message)
                                    .font(STT.monoSm)
                                    .foregroundStyle(status.valid ? STT.emerald : STT.red)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: - Section: Gemini AI Integration
    private var geminiIntegrationCard: some View {
        STTCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GEMINI AI INTEGRATION")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Configure your Google Gemini API key to enable AI-powered deployment error diagnosis and resolution suggestions.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                if app.geminiApiKeySaved {
                    Badge(text: "Keychain Secured", kind: .success)
                } else {
                    Badge(text: "Key Not Set", kind: .warning)
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Gemini API Key")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)

                    HStack(spacing: 8) {
                        SecureField("Enter Gemini API key (e.g. AIzaSy...)", text: $geminiKeyInput)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            .onAppear {
                                if geminiKeyInput.isEmpty && app.hasGeminiApiKey {
                                    geminiKeyInput = app.geminiApiKey
                                }
                            }

                        STTButton(title: "Save Key", symbol: "checkmark", kind: .primary) {
                            app.saveGeminiApiKey(geminiKeyInput)
                            app.showToast("Gemini API key saved to Keychain")
                            geminiKeyStatus = nil
                        }

                        if app.hasGeminiApiKey {
                            STTButton(title: "Clear", symbol: "trash", kind: .ghost) {
                                app.clearGeminiApiKey()
                                geminiKeyInput = ""
                                geminiKeyStatus = nil
                                app.showToast("Gemini API key cleared")
                            }
                        }
                    }
                }

                if app.hasGeminiApiKey {
                    HStack(spacing: 10) {
                        STTButton(
                            title: testingGeminiKey ? "Testing…" : "Test API Key",
                            symbol: "sparkles",
                            kind: .outline,
                            loading: testingGeminiKey
                        ) {
                            executeTestGeminiKey()
                        }

                        if let status = geminiKeyStatus {
                            HStack(spacing: 6) {
                                Image(systemName: status.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(status.valid ? STT.emerald : STT.red)
                                Text(status.message)
                                    .font(STT.monoSm)
                                    .foregroundStyle(status.valid ? STT.emerald : STT.red)
                                    .textSelection(.enabled)
                                if !status.valid {
                                    STTCopyButton(text: status.message)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(STT.cyan)
                    Text("Don't have an API key? Get a free key from ")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400) +
                    Text("Google AI Studio (aistudio.google.com)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(STT.cyan)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(STT.cyan.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.2), lineWidth: 1))
            }
            .padding(.top, 10)
        }
    }

    private func executeTestGeminiKey() {
        let key = app.geminiApiKey.isEmpty ? geminiKeyInput : app.geminiApiKey
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        testingGeminiKey = true
        geminiKeyStatus = nil
        Task {
            do {
                let valid = try await GeminiService.shared.testApiKey(key)
                await MainActor.run {
                    self.testingGeminiKey = false
                    if valid {
                        self.geminiKeyStatus = (true, "Gemini API key is valid and operational!")
                    } else {
                        self.geminiKeyStatus = (false, "Key validation failed.")
                    }
                }
            } catch {
                await MainActor.run {
                    self.testingGeminiKey = false
                    self.geminiKeyStatus = (false, error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Section: Security & Maintenance
    private var securityCard: some View {
        STTCard {
            Text("SECURITY & MAINTENANCE")
                .font(STT.monoXs)
                .tracking(1)
                .foregroundStyle(STT.zinc400)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cloud Backup & Disaster Recovery")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(STT.zinc200)
                        Text("Back up servers, Keychain credentials, Git tokens & Gemini API keys to Google Drive.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    Spacer()
                    STTButton(title: "Manage Cloud Vault", symbol: "arrow.triangle.2.circlepath.icloud.fill", kind: .ghost) {
                        app.settingsTab = .backup
                    }
                }

                Divider().background(STT.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clear Saved Passwords")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(STT.zinc200)
                        Text("Remove saved SSH and sudo credentials from macOS Keychain for this host.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    Spacer()
                    STTButton(title: "Wipe Keychain", symbol: "key.slash", kind: .ghost) {
                        app.clearSavedCredentials()
                    }
                }

                Divider().background(STT.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Disconnect Active Session")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(STT.zinc200)
                        Text("Close control master SSH socket and return to connect screen.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    Spacer()
                    STTButton(title: "Disconnect", symbol: "rectangle.portrait.and.arrow.right", kind: .destructive) {
                        app.disconnect()
                    }
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: - Section: About App
    private var aboutCard: some View {
        STTCard {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(STT.cyan.opacity(0.15)).frame(width: 38, height: 38)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(STT.cyan)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("OpsDeck for macOS")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                    Text("Version 1.2.0 · Native Swift 5.9 · SSH ControlMaster Transport")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }

                Spacer()

                Text("Spacetotech")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
        }
    }

    // MARK: - Actions
    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 12)).foregroundStyle(STT.zinc500)
            Spacer()
            Text(v).font(STT.monoSm).foregroundStyle(STT.zinc200)
        }
    }

    private func executeDiagnostics() {
        runningDiagnostics = true
        Task {
            let result = await app.runDiagnostics()
            await MainActor.run {
                self.diagnostics = result
                self.runningDiagnostics = false
                if result != nil {
                    app.showToast("Diagnostics complete (\(result?.latencyMs ?? 0)ms latency)")
                } else {
                    app.showToast("Failed to run diagnostics", isError: true)
                }
            }
        }
    }

    private func verifyPath() {
        folderVerifyState = .checking
        Task {
            let res = await app.verifyRemotePath(app.projectsRoot)
            await MainActor.run {
                if res.exists {
                    folderVerifyState = res.isDir ? .exists : .fileNotDir
                } else {
                    folderVerifyState = .missing
                }
            }
        }
    }

    private func testToken() {
        testingGitHubToken = true
        gitHubTokenStatus = nil
        Task {
            let res = await app.testGitHubToken()
            await MainActor.run {
                self.gitHubTokenStatus = res
                self.testingGitHubToken = false
            }
        }
    }

    private func loadServicesSpace() {
        checkingServicesSpace = true
        Task {
            let res = await app.fetchServicesDiskSpace()
            await MainActor.run {
                self.servicesSpace = res
                self.checkingServicesSpace = false
            }
        }
    }

    private func loadAptStatus() {
        checkingApt = true
        Task {
            let res = await app.fetchAptUpdateStatus()
            await MainActor.run {
                self.aptInfo = res
                self.checkingApt = false
            }
        }
    }

    private func executeAptUpdate() {
        runningAptUpdate = true
        Task {
            let res = await app.runAptUpdate()
            await MainActor.run {
                self.runningAptUpdate = false
                self.aptOutputLog = res.output
                self.loadAptStatus()
            }
        }
    }

    private func executeAptUpgrade() {
        runningAptUpgrade = true
        Task {
            let res = await app.runAptUpgrade()
            await MainActor.run {
                self.runningAptUpgrade = false
                self.aptOutputLog = res.output
                self.loadAptStatus()
            }
        }
    }

    private func loadUsersAndActivities() {
        loadingUsers = true
        Task {
            let users = await app.fetchRemoteUsers()
            let acts = await app.fetchUserActivities()
            await MainActor.run {
                self.remoteUsers = users
                self.userActivities = acts
                self.loadingUsers = false
            }
        }
    }

    private func generateSecurePassword() -> String {
        let chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*"
        return String((0..<16).compactMap { _ in chars.randomElement() })
    }

    private func executeCreateUser() {
        creatingUser = true
        let u = newUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let res = await app.createRemoteUser(
                username: u,
                pass: newUserPassword,
                grantSudo: grantSudoPrivilege,
                createSSH: generateSSHKey
            )
            await MainActor.run {
                self.creatingUser = false
                if res.success {
                    let host = app.host
                    let port = app.port
                    let sshCmd = "ssh \(u)@\(host) -p \(port)"

                    self.showAddUserSheet = false
                    self.newUsername = ""
                    self.newUserPassword = ""
                    self.createdUserSSHModal = CreatedUserSSHItem(username: u, sshCmd: sshCmd)
                    self.loadUsersAndActivities()
                }
            }
        }
    }

    private func executeUpdateUser(username: String) {
        updatingUser = true
        Task {
            let res = await app.updateRemoteUser(
                username: username,
                newPassword: editPassword,
                changeSudo: editSudo,
                newShell: editShell
            )
            await MainActor.run {
                self.updatingUser = false
                if res.success {
                    self.selectedUserForEdit = nil
                    self.editPassword = ""
                    self.loadUsersAndActivities()
                }
            }
        }
    }

    private func executeDeleteUser(username: String) {
        deletingUser = true
        Task {
            let res = await app.deleteRemoteUser(username: username, removeHome: removeHomeOnDelete)
            await MainActor.run {
                self.deletingUser = false
                if res.success {
                    self.selectedUserForDelete = nil
                    self.loadUsersAndActivities()
                }
            }
        }
    }

    private func executeAddSSHKey(username: String) {
        addingSSHKey = true
        Task {
            let res = await app.addSSHKeyForUser(username: username, publicKey: customSSHPublicKey)
            await MainActor.run {
                self.addingSSHKey = false
                if res.success {
                    self.selectedUserForSSHKey = nil
                    self.customSSHPublicKey = ""
                    self.loadUsersAndActivities()
                }
            }
        }
    }

    private func executeGrantProjectAccess(username: String) {
        grantingAccess = true
        Task {
            let res = await app.grantProjectAccessToUser(username: username, directory: customProjectDir)
            await MainActor.run {
                self.grantingAccess = false
                if res.success {
                    self.selectedUserForProjectAccess = nil
                    self.loadUsersAndActivities()
                }
            }
        }
    }

    // MARK: - Section: Cron Jobs & Logs
    private var cronSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            STTCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("SERVER CRON JOBS & AUTOMATION")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.zinc400)
                            Text("Schedule, trigger, enable/disable, and inspect execution logs for Linux crontab")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                        Spacer()

                        Picker("", selection: $cronViewMode) {
                            ForEach(CronViewMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)

                        STTButton(
                            title: (app.loadingCronJobs || app.loadingCronLogs) ? "Refreshing…" : "Refresh",
                            symbol: "arrow.clockwise",
                            kind: .normal,
                            loading: app.loadingCronJobs || app.loadingCronLogs
                        ) {
                            Task {
                                await app.loadCronJobs()
                                await app.fetchCronLogs()
                            }
                        }

                        STTButton(
                            title: "Add Cron Job",
                            symbol: "plus",
                            kind: .primary
                        ) {
                            openAddCronSheet()
                        }
                    }

                    HStack(spacing: 10) {
                        let totalJobs = app.cronJobs.filter { !$0.isEnvVar }.count
                        let activeCount = app.cronJobs.filter { $0.isEnabled && !$0.isEnvVar }.count
                        let disabledCount = app.cronJobs.filter { !$0.isEnabled && !$0.isEnvVar }.count
                        let envCount = app.cronJobs.filter { $0.isEnvVar }.count

                        cronStatBadge(title: "TOTAL JOBS", count: "\(totalJobs)", color: STT.cyan)
                        cronStatBadge(title: "ACTIVE", count: "\(activeCount)", color: STT.emerald)
                        cronStatBadge(title: "DISABLED", count: "\(disabledCount)", color: STT.zinc400)
                        if envCount > 0 {
                            cronStatBadge(title: "ENV VARS", count: "\(envCount)", color: STT.amber)
                        }
                    }
                }
            }

            if cronViewMode == .jobs {
                cronJobsListCard
            } else {
                cronLogsCard
            }
        }
        .sheet(isPresented: $showAddCronSheet) {
            addEditCronModal
        }
        .sheet(isPresented: $showCronRunModal) {
            cronRunResultModal
        }
        .sheet(item: $selectedCronForDelete) { job in
            deleteCronSheet(job)
        }
    }

    private func cronStatBadge(title: String, count: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
            Text(count)
                .font(STT.monoSmBold)
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(STT.zinc900)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    private var cronJobsListCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 12) {
                if app.loadingCronJobs {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading server crontab (\(app.username))…")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                    }
                    .frame(maxWidth: .infinity, minHeight: 100)
                } else if app.cronJobs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 28))
                            .foregroundStyle(STT.zinc600)
                        Text("No cron jobs configured")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(STT.zinc300)
                        Text("Crontab for user '\(app.username)' is currently empty. Click 'Add Cron Job' to schedule server automated tasks.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    VStack(spacing: 10) {
                        ForEach(app.cronJobs) { job in
                            cronJobRow(job)
                        }
                    }
                }
            }
        }
    }

    private func cronJobRow(_ job: CronJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if job.isEnvVar {
                    Badge(text: "ENV VAR", kind: .warning)
                    Text(job.command)
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc200)
                    Spacer()
                } else {
                    Badge(
                        text: job.isEnabled ? "ACTIVE" : "DISABLED",
                        kind: job.isEnabled ? .success : .info
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(job.humanSchedule)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(job.isEnabled ? STT.zinc100 : STT.zinc500)
                        Text(job.schedule)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.cyan)
                    }

                    if !job.comment.isEmpty {
                        Text("• \(job.comment)")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc400)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            executeRunCronNow(job)
                        } label: {
                            HStack(spacing: 4) {
                                if runningCronJobId == job.id {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.fill")
                                }
                                Text("Run Now")
                            }
                            .font(STT.monoXs)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(STT.cyan.opacity(0.12))
                            .foregroundStyle(STT.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .disabled(runningCronJobId != nil)

                        Button {
                            Task {
                                await app.toggleCronJob(id: job.id)
                            }
                        } label: {
                            Text(job.isEnabled ? "Disable" : "Enable")
                                .font(STT.monoXs)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(STT.zinc800)
                                .foregroundStyle(job.isEnabled ? STT.zinc400 : STT.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)

                        Button {
                            openEditCronSheet(job)
                        } label: {
                            Text("Edit")
                                .font(STT.monoXs)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(STT.zinc800)
                                .foregroundStyle(STT.zinc300)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)

                        Button {
                            selectedCronForDelete = job
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .padding(5)
                                .background(STT.rose.opacity(0.12))
                                .foregroundStyle(STT.rose)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !job.isEnvVar {
                HStack(spacing: 8) {
                    Text(job.command)
                        .font(STT.monoXs)
                        .foregroundStyle(job.isEnabled ? STT.zinc200 : STT.zinc500)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(STT.zinc950)
                        .clipShape(RoundedRectangle(cornerRadius: 4))

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(job.command, forType: .string)
                        app.showToast("Command copied")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc400)
                            .padding(7)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(job.isEnabled ? STT.zinc900 : STT.zinc900.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(job.isEnabled ? STT.border : STT.zinc800.opacity(0.5), lineWidth: 1)
        )
    }

    private var cronLogsCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .foregroundStyle(STT.zinc400)
                            .font(.system(size: 12))
                        TextField("Search / filter logs…", text: $cronLogSearch)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc100)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    .frame(maxWidth: 300)

                    Spacer()

                    Text("Sources: journalctl • /var/log/syslog • /var/log/cron")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }

                if app.loadingCronLogs {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Fetching cron execution logs from server…")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    let filteredLogs: String = {
                        guard !cronLogSearch.trimmingCharacters(in: .whitespaces).isEmpty else {
                            return app.cronLogs
                        }
                        let query = cronLogSearch.lowercased()
                        let lines = app.cronLogs.components(separatedBy: .newlines)
                        return lines.filter { $0.lowercased().contains(query) }.joined(separator: "\n")
                    }()

                    ScrollView {
                        Text(filteredLogs.isEmpty ? "No matching cron log entries." : filteredLogs)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc300)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(height: 340)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                }
            }
        }
    }

    private var addEditCronModal: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(editingCronJob != nil ? "EDIT CRON JOB" : "ADD CRON JOB")
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.cyan)
                    Text("Configure automated Linux server schedule and command")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)
                }
                Spacer()
                Button {
                    showAddCronSheet = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(STT.zinc500)
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
            }

            Divider().background(STT.border)

            VStack(alignment: .leading, spacing: 6) {
                Text("SCHEDULE PRESETS")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        let presets: [(name: String, expr: String)] = [
                            ("Every 5m", "*/5 * * * *"),
                            ("Every 15m", "*/15 * * * *"),
                            ("Every 30m", "*/30 * * * *"),
                            ("Hourly", "0 * * * *"),
                            ("Daily 00:00", "0 0 * * *"),
                            ("Daily 12:00", "0 12 * * *"),
                            ("Weekly (Sun)", "0 0 * * 0"),
                            ("Monthly (1st)", "0 0 1 * *"),
                            ("On Reboot", "@reboot")
                        ]
                        ForEach(presets, id: \.expr) { p in
                            Button {
                                cronScheduleInput = p.expr
                            } label: {
                                Text(p.name)
                                    .font(STT.monoXs)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(cronScheduleInput == p.expr ? STT.cyan.opacity(0.2) : STT.zinc900)
                                    .foregroundStyle(cronScheduleInput == p.expr ? STT.cyan : STT.zinc300)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(cronScheduleInput == p.expr ? STT.cyan.opacity(0.5) : STT.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("CRON SCHEDULE EXPRESSION")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                    let previewJob = CronJob(schedule: cronScheduleInput, command: "")
                    Text(previewJob.humanSchedule)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.emerald)
                }

                STTField(
                    label: "",
                    text: $cronScheduleInput,
                    placeholder: "* * * * * (min hour dom month dow)"
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("COMMAND / SCRIPT TO EXECUTE")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                }

                TextEditor(text: $cronCommandInput)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc100)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    .frame(height: 75)

                HStack(spacing: 8) {
                    Text("QUICK REDIRECT:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)

                    Button("+ Log to file") {
                        if !cronCommandInput.contains(">>") {
                            cronCommandInput += " >> /var/log/stt_cron.log 2>&1"
                        }
                    }
                    .buttonStyle(.plain)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)

                    Button("+ Discard output") {
                        if !cronCommandInput.contains(">/dev/null") {
                            cronCommandInput += " >/dev/null 2>&1"
                        }
                    }
                    .buttonStyle(.plain)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)
                }
            }

            STTField(
                label: "DESCRIPTION / LABEL (OPTIONAL)",
                text: $cronCommentInput,
                placeholder: "e.g. Daily Database Backup & Cleanup"
            )

            Divider().background(STT.border)

            HStack {
                Button("Cancel") {
                    showAddCronSheet = false
                }
                .buttonStyle(.plain)
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc400)

                Spacer()

                STTButton(
                    title: savingCronJob ? "Saving…" : (editingCronJob != nil ? "Update Job" : "Create Job"),
                    symbol: "checkmark",
                    kind: .primary,
                    loading: savingCronJob
                ) {
                    executeSaveCronJob()
                }
                .disabled(cronScheduleInput.trimmingCharacters(in: .whitespaces).isEmpty || cronCommandInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(STT.bg)
    }

    private var cronRunResultModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MANUAL CRON TEST EXECUTION")
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.cyan)
                    Text("Triggered execution status and output")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)
                }
                Spacer()
                Button {
                    showCronRunModal = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(STT.zinc500)
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
            }

            Divider().background(STT.border)

            if let res = activeCronRunResult {
                HStack(spacing: 12) {
                    Badge(
                        text: res.exitCode == 0 ? "SUCCESS (EXIT 0)" : "FAILED (EXIT \(res.exitCode))",
                        kind: res.exitCode == 0 ? .success : .error
                    )
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 11))
                        Text("\(res.durationMs) ms")
                            .font(STT.monoXs)
                    }
                    .foregroundStyle(STT.zinc400)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("COMMAND EXECUTED:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Text(res.command)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc200)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc950)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("STDOUT & STDERR OUTPUT:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        Spacer()
                        if !res.output.isEmpty {
                            STTCopyButton(text: res.output, label: res.exitCode == 0 ? "Copy Output" : "Copy Error Output", copiedLabel: "Copied!")
                        }
                    }

                    ScrollView {
                        Text(res.output.isEmpty ? "(No output returned)" : res.output)
                            .font(STT.monoXs)
                            .foregroundStyle(res.exitCode == 0 ? STT.zinc200 : STT.rose)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 220)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text("Executing cron command on remote server…")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc300)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            }

            Divider().background(STT.border)

            HStack {
                Spacer()
                STTButton(title: "Close", symbol: "", kind: .normal) {
                    showCronRunModal = false
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(STT.bg)
    }

    private func deleteCronSheet(_ job: CronJob) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(STT.rose)
                    .font(.system(size: 16))
                Text("CONFIRM CRON JOB DELETION")
                    .font(STT.monoSmBold)
                    .foregroundStyle(STT.zinc100)
                Spacer()
            }

            Text("Are you sure you want to remove this cron job from server crontab? This action cannot be undone.")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc400)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(job.schedule) — \(job.humanSchedule)")
                    .font(STT.monoSmBold)
                    .foregroundStyle(STT.cyan)
                Text(job.command)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc300)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Button("Cancel") {
                    selectedCronForDelete = nil
                }
                .buttonStyle(.plain)
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc400)

                Spacer()

                STTButton(
                    title: deletingCronJob ? "Deleting…" : "Delete Cron Job",
                    symbol: "trash",
                    kind: .destructive,
                    loading: deletingCronJob
                ) {
                    executeDeleteCronJob(job)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(STT.bg)
    }

    private func openAddCronSheet() {
        editingCronJob = nil
        cronScheduleInput = "*/5 * * * *"
        cronCommandInput = ""
        cronCommentInput = ""
        showAddCronSheet = true
    }

    private func openEditCronSheet(_ job: CronJob) {
        editingCronJob = job
        cronScheduleInput = job.schedule
        cronCommandInput = job.command
        cronCommentInput = job.comment
        showAddCronSheet = true
    }

    private func executeSaveCronJob() {
        savingCronJob = true
        let sched = cronScheduleInput.trimmingCharacters(in: .whitespaces)
        let cmd = cronCommandInput.trimmingCharacters(in: .whitespaces)
        let comm = cronCommentInput.trimmingCharacters(in: .whitespaces)

        Task {
            let success: Bool
            if let editJob = editingCronJob {
                success = await app.updateCronJob(id: editJob.id, schedule: sched, command: cmd, comment: comm)
            } else {
                success = await app.addCronJob(schedule: sched, command: cmd, comment: comm)
            }
            await MainActor.run {
                self.savingCronJob = false
                if success {
                    self.showAddCronSheet = false
                    self.editingCronJob = nil
                }
            }
        }
    }

    private func executeRunCronNow(_ job: CronJob) {
        runningCronJobId = job.id
        activeCronRunResult = nil
        showCronRunModal = true
        Task {
            let res = await app.runCronJobNow(command: job.command)
            await MainActor.run {
                self.activeCronRunResult = res
                self.runningCronJobId = nil
            }
        }
    }

    private func executeDeleteCronJob(_ job: CronJob) {
        deletingCronJob = true
        Task {
            await app.deleteCronJob(id: job.id)
            await MainActor.run {
                self.deletingCronJob = false
                self.selectedCronForDelete = nil
            }
        }
    }
}

struct CreatedUserSSHItem: Identifiable {
    let id = UUID()
    let username: String
    let sshCmd: String
}
