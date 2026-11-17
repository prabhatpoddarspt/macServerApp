import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var app: AppState

    @State private var selectedTab: SessionTab = .active
    @State private var searchQuery: String = ""
    @State private var autoRefreshEnabled: Bool = true
    @State private var sessionToTerminate: ActiveUserSession? = nil
    @State private var showWallMessageSheet: Bool = false
    @State private var wallMessageText: String = ""
    @State private var sendingWallMessage: Bool = false
    @State private var autoRefreshTimer: Timer? = nil

    enum SessionTab: String, CaseIterable, Identifiable {
        case active = "Active Sessions"
        case history = "Login History"
        case failed = "Failed Logins & Security"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .active: return "person.2.fill"
            case .history: return "clock.arrow.circlepath"
            case .failed: return "shield.slash.fill"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            tabSelectorBar

            ScrollView {
                VStack(spacing: 16) {
                    summaryMetricsRow

                    switch selectedTab {
                    case .active:
                        activeSessionsSection
                    case .history:
                        loginHistorySection
                    case .failed:
                        failedLoginsSection
                    }
                }
                .padding(16)
            }
        }
        .background(STT.bg)
        .task {
            await app.refreshActiveSessions()
        }
        .onAppear {
            setupTimer()
        }
        .onDisappear {
            autoRefreshTimer?.invalidate()
            autoRefreshTimer = nil
        }
        .sheet(item: $sessionToTerminate) { session in
            terminateConfirmationSheet(session)
        }
        .sheet(isPresented: $showWallMessageSheet) {
            wallMessageModal
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(STT.cyan.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(STT.cyan)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("User Sessions & Logins")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(STT.zinc100)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(app.activeSessions.isEmpty ? STT.zinc500 : STT.emerald)
                            .frame(width: 6, height: 6)
                        Text("\(app.activeSessions.count) LIVE")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(app.activeSessions.isEmpty ? STT.zinc400 : STT.emerald)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((app.activeSessions.isEmpty ? STT.zinc700 : STT.emerald).opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke((app.activeSessions.isEmpty ? STT.zinc600 : STT.emerald).opacity(0.3), lineWidth: 1)
                    )

                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 8))
                        Text("IST")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.cyan.opacity(0.14))
                    .foregroundStyle(STT.cyan)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(STT.cyan.opacity(0.3), lineWidth: 1)
                    )
                    .help("All session & login timestamps are displayed in Indian Standard Time (IST, UTC+5:30)")
                }

                Text("Audit live SSH logins, terminal sessions, activity tracking & authentication history (IST)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
            }

            Spacer()

            HStack(spacing: 8) {
                Toggle(isOn: $autoRefreshEnabled) {
                    Text("Auto 10s")
                        .font(STT.monoXs)
                        .foregroundStyle(autoRefreshEnabled ? STT.cyan : STT.zinc500)
                }
                .toggleStyle(.checkbox)
                .onChange(of: autoRefreshEnabled) { _, enabled in
                    if enabled {
                        setupTimer()
                    } else {
                        autoRefreshTimer?.invalidate()
                        autoRefreshTimer = nil
                    }
                }

                STTButton(
                    title: "Broadcast Alert",
                    symbol: "megaphone.fill",
                    kind: .outline
                ) {
                    wallMessageText = ""
                    showWallMessageSheet = true
                }

                STTButton(
                    title: "Refresh",
                    symbol: "arrow.clockwise",
                    kind: .normal,
                    loading: app.loadingSessions
                ) {
                    Task { await app.refreshActiveSessions() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(STT.card)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    // MARK: - Sub-tab Bar

    private var tabSelectorBar: some View {
        HStack(spacing: 12) {
            ForEach(SessionTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11))
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: selectedTab == tab ? .semibold : .medium))

                        if tab == .active && !app.activeSessions.isEmpty {
                            Text("\(app.activeSessions.count)")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(selectedTab == tab ? STT.cyan.opacity(0.25) : STT.zinc700)
                                .foregroundStyle(selectedTab == tab ? STT.cyan : STT.zinc300)
                                .clipShape(Capsule())
                        } else if tab == .failed && !app.failedLogins.isEmpty {
                            Text("\(app.failedLogins.count)")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(STT.red.opacity(0.25))
                                .foregroundStyle(STT.red)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(selectedTab == tab ? STT.zinc100 : STT.zinc500)
                    .background(selectedTab == tab ? STT.zinc800 : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Quick search filter
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                TextField("Filter by user, tty or host…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc100)
                    .frame(width: 180)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.zinc500)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(STT.sidebar)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    // MARK: - Summary Metrics Row

    private var summaryMetricsRow: some View {
        let distinctUsers = Set(app.activeSessions.map { $0.user }).count
        let activeNowCount = app.activeSessions.filter { !$0.isIdle }.count
        let distinctHosts = Set(app.activeSessions.map { $0.fromHost }).count

        return HStack(spacing: 12) {
            statCard(
                title: "ACTIVE SESSIONS",
                value: "\(app.activeSessions.count)",
                subtitle: "\(activeNowCount) active, \(app.activeSessions.count - activeNowCount) idle",
                icon: "terminal.fill",
                accent: STT.cyan
            )

            statCard(
                title: "LOGGED-IN USERS",
                value: "\(distinctUsers)",
                subtitle: app.activeSessions.map { $0.user }.joined(separator: ", "),
                icon: "person.fill",
                accent: STT.emerald
            )

            statCard(
                title: "CONNECTED HOSTS",
                value: "\(distinctHosts)",
                subtitle: "\(app.activeSessions.filter { $0.fromHost != "local" }.count) remote IP(s)",
                icon: "network",
                accent: STT.violet
            )

            statCard(
                title: "SECURITY AUDIT",
                value: "\(app.failedLogins.count)",
                subtitle: app.failedLogins.isEmpty ? "No recent failed logins" : "Recent failed attempt(s)",
                icon: app.failedLogins.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                accent: app.failedLogins.isEmpty ? STT.emerald : STT.red
            )
        }
    }

    private func statCard(title: String, value: String, subtitle: String, icon: String, accent: Color) -> some View {
        STTCard(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(STT.monoXs)
                        .tracking(0.5)
                        .foregroundStyle(STT.zinc500)
                    Spacer()
                    Image(systemName: icon)
                        .font(.system(size: 13))
                        .foregroundStyle(accent)
                }

                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(STT.zinc100)

                Text(subtitle.isEmpty ? "—" : subtitle)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    // MARK: - Tab 1: Active Sessions

    private var filteredActiveSessions: [ActiveUserSession] {
        if searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return app.activeSessions
        }
        let q = searchQuery.lowercased()
        return app.activeSessions.filter {
            $0.user.lowercased().contains(q) ||
            $0.tty.lowercased().contains(q) ||
            $0.fromHost.lowercased().contains(q) ||
            $0.what.lowercased().contains(q) ||
            $0.pid.contains(q)
        }
    }

    private var activeSessionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CURRENT OPEN TERMINALS & SESSIONS")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Real-time list of users currently connected via SSH, TTY or terminal multiplexer")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()

                let otherSessions = app.activeSessions.filter { !$0.isCurrentAppSession }
                if otherSessions.count > 0 {
                    STTButton(
                        title: "Kick Other Sessions (\(otherSessions.count))",
                        symbol: "xmark.circle.fill",
                        kind: .destructive
                    ) {
                        Task {
                            let count = await app.terminateAllOtherSessions()
                            app.showToast("Kicked \(count) session(s)")
                        }
                    }
                }
            }

            if filteredActiveSessions.isEmpty {
                STTCard(padding: 28) {
                    VStack(spacing: 8) {
                        Image(systemName: "person.2.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(STT.zinc600)
                        Text(searchQuery.isEmpty ? "No active sessions found" : "No sessions match '\(searchQuery)'")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(STT.zinc300)
                        Text(app.isConnected ? "All connections have closed, or check server permissions." : "Connect to a server to inspect active user sessions.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(filteredActiveSessions) { session in
                        sessionRow(session)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: ActiveUserSession) -> some View {
        let isMe = session.user == app.username
        let isRoot = session.isRoot
        let isCurrentApp = session.isCurrentAppSession

        return STTCard(padding: 12) {
            HStack(spacing: 12) {
                // User avatar
                ZStack {
                    Circle()
                        .fill(isRoot ? STT.rootAccent.opacity(0.18) : (isCurrentApp ? STT.cyan.opacity(0.22) : (isMe ? STT.sky.opacity(0.15) : STT.zinc800)))
                        .frame(width: 36, height: 36)
                    Image(systemName: isRoot ? "shield.fill" : (isCurrentApp ? "person.crop.circle.badge.checkmark" : (isMe ? "person.fill" : "person")))
                        .font(.system(size: 15))
                        .foregroundStyle(isRoot ? STT.rootAccent : (isCurrentApp ? STT.cyan : (isMe ? STT.sky : STT.zinc300)))
                }

                // User + TTY details
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(session.user)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(STT.zinc100)

                        if isRoot {
                            Text("ROOT")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(STT.rootAccent.opacity(0.2))
                                .foregroundStyle(STT.rootAccent)
                                .clipShape(Capsule())
                        }

                        if isCurrentApp {
                            Text("THIS APP")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(STT.cyan.opacity(0.22))
                                .foregroundStyle(STT.cyan)
                                .clipShape(Capsule())
                        } else if isMe {
                            Text("CURRENT USER")
                                .font(STT.monoXs)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(STT.zinc700.opacity(0.5))
                                .foregroundStyle(STT.zinc300)
                                .clipShape(Capsule())
                        }

                        // TTY badge
                        HStack(spacing: 3) {
                            Image(systemName: session.isNoTTY ? "network" : "terminal")
                                .font(.system(size: 9))
                            Text(session.isNoTTY ? "ssh (no tty)" : session.tty)
                                .font(STT.monoXs)
                                .fontWeight(.medium)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(STT.zinc800)
                        .foregroundStyle(session.isNoTTY ? STT.amber : STT.zinc300)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(session.isNoTTY ? STT.amber.opacity(0.3) : STT.zinc700, lineWidth: 0.5))
                    }

                    HStack(spacing: 8) {
                        // Remote Host
                        HStack(spacing: 3) {
                            Image(systemName: session.fromHost == "local" ? "desktopcomputer" : "network")
                                .font(.system(size: 9))
                            Text(session.fromHost)
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(session.fromHost == "local" ? STT.zinc500 : STT.sky)

                        Text("·").foregroundStyle(STT.zinc700)

                        // Login Time
                        Text("Logged in: \(session.loginTime)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)

                        if !session.pid.isEmpty {
                            Text("·").foregroundStyle(STT.zinc700)
                            Text(verbatim: "PID: \(session.pid)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                }

                Spacer()

                // Running command and idle status
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(session.what)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc200)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(STT.zinc800, lineWidth: 1))
                            .lineLimit(1)
                    }

                    HStack(spacing: 4) {
                        Circle()
                            .fill(session.isIdle ? STT.zinc600 : STT.emerald)
                            .frame(width: 5, height: 5)
                        Text(session.isIdle ? "Idle (\(session.idleTime))" : "Active now")
                            .font(STT.monoXs)
                            .foregroundStyle(session.isIdle ? STT.zinc500 : STT.emerald)
                    }
                }

                // Kick / Terminate button
                Button {
                    sessionToTerminate = session
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCurrentApp ? "link.badge.plus" : "xmark.circle.fill")
                            .font(.system(size: 11))
                        Text(isCurrentApp ? "Disconnect" : "Kick")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(isCurrentApp ? STT.amber.opacity(0.12) : STT.red.opacity(0.12))
                    .foregroundStyle(isCurrentApp ? STT.amber : STT.red)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke((isCurrentApp ? STT.amber : STT.red).opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(isCurrentApp ? "Disconnect current app connection" : "Terminate this login session (\(session.isNoTTY ? "PID \(session.pid)" : session.tty))")
            }
        }
    }

    // MARK: - Tab 2: Login History

    private var filteredLoginHistory: [LoginAuditEntry] {
        if searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return app.loginHistory
        }
        let q = searchQuery.lowercased()
        return app.loginHistory.filter {
            $0.user.lowercased().contains(q) ||
            $0.tty.lowercased().contains(q) ||
            $0.fromHost.lowercased().contains(q) ||
            $0.logoutTime.lowercased().contains(q)
        }
    }

    private var loginHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AUTHENTICATION AUDIT LOG (LAST 30 ENTRIES)")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Historical log of user logins, disconnections, session durations, and reboot cycles")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
            }

            if filteredLoginHistory.isEmpty {
                STTCard(padding: 28) {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.badge.questionmark")
                            .font(.system(size: 28))
                            .foregroundStyle(STT.zinc600)
                        Text("No audit log records available")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(STT.zinc300)
                        Text("Click 'Refresh' to query wtmp records from the remote host.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 6) {
                    ForEach(filteredLoginHistory) { entry in
                        historyRow(entry)
                    }
                }
            }
        }
    }

    private func historyRow(_ entry: LoginAuditEntry) -> some View {
        STTCard(padding: 10) {
            HStack(spacing: 12) {
                Image(systemName: entry.isSystemReboot ? "power" : (entry.isStillLoggedIn ? "person.crop.circle.badge.checkmark" : "person.fill"))
                    .font(.system(size: 13))
                    .foregroundStyle(entry.isSystemReboot ? STT.amber : (entry.isStillLoggedIn ? STT.emerald : STT.zinc400))
                    .frame(width: 18)

                Text(entry.user)
                    .font(STT.monoSm)
                    .fontWeight(.bold)
                    .foregroundStyle(entry.isSystemReboot ? STT.amber : STT.zinc100)
                    .frame(width: 110, alignment: .leading)

                HStack(spacing: 3) {
                    Image(systemName: "terminal").font(.system(size: 8))
                    Text(entry.tty).font(STT.monoXs)
                }
                .foregroundStyle(STT.zinc400)
                .frame(width: 90, alignment: .leading)

                HStack(spacing: 3) {
                    Image(systemName: entry.fromHost == "local" ? "desktopcomputer" : "network").font(.system(size: 8))
                    Text(entry.fromHost).font(STT.monoXs)
                }
                .foregroundStyle(entry.fromHost == "local" || entry.fromHost == "kernel" ? STT.zinc500 : STT.sky)
                .frame(width: 130, alignment: .leading)

                Text(entry.loginTime)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc300)

                Spacer()

                if entry.isStillLoggedIn {
                    Text("STILL LOGGED IN")
                        .font(STT.monoXs)
                        .fontWeight(.bold)
                        .foregroundStyle(STT.emerald)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(STT.emerald.opacity(0.14))
                        .clipShape(Capsule())
                } else {
                    HStack(spacing: 6) {
                        Text(entry.logoutTime)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                        if !entry.duration.isEmpty {
                            Text(entry.duration)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Failed Logins & Security

    private var filteredFailedLogins: [FailedLoginEntry] {
        if searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return app.failedLogins
        }
        let q = searchQuery.lowercased()
        return app.failedLogins.filter {
            $0.user.lowercased().contains(q) ||
            $0.source.lowercased().contains(q) ||
            $0.message.lowercased().contains(q)
        }
    }

    private var failedLoginsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("FAILED LOGIN ATTEMPTS & BRUTE-FORCE AUDIT")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("Security audit inspecting /var/log/auth.log and btmp for failed passwords and unauthorized intrusion attempts")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
            }

            if filteredFailedLogins.isEmpty {
                STTCard(padding: 28) {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(STT.emerald)
                        Text("No recent failed authentication attempts detected")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(STT.zinc200)
                        Text("The server authentication logs report clean login activity with no recorded brute-force spikes.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 6) {
                    ForEach(filteredFailedLogins) { entry in
                        failedRow(entry)
                    }
                }
            }
        }
    }

    private func failedRow(_ entry: FailedLoginEntry) -> some View {
        STTCard(padding: 10) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.red)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Failed user: \(entry.user)")
                            .font(STT.monoSm)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.red)

                        Text("· Source: \(entry.source)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)

                        Spacer()

                        Text(entry.timestamp)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }

                    Text(entry.message)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .lineLimit(2)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.source, forType: .string)
                    app.showToast("Copied IP '\(entry.source)' to clipboard")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)
                }
                .buttonStyle(.plain)
                .help("Copy source IP")
            }
        }
    }

    // MARK: - Terminate Confirmation Modal

    private func terminateConfirmationSheet(_ session: ActiveUserSession) -> some View {
        let isCurrentApp = session.isCurrentAppSession
        let isMe = session.user == app.username
        let sessionDisplay = session.isNoTTY ? (session.pid.isEmpty ? "SSH (no tty)" : "SSH PID \(session.pid)") : session.tty

        return STTModal(
            title: isCurrentApp ? "Disconnect Current App Session" : "Terminate User Session",
            subtitle: "Terminal / Session: \(sessionDisplay)",
            width: 500,
            height: 310,
            onClose: { sessionToTerminate = nil }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if isCurrentApp {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(STT.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Warning: Active App Connection")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.amber)
                            Text("This is the active SSH connection used by macServerApp. Terminating this session will disconnect the app from the server.")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                        }
                    }
                    .padding(10)
                    .background(STT.amber.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.3), lineWidth: 1))
                } else if isMe {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(STT.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Extra User Session")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.cyan)
                            Text("This is a separate connection from your user account. Terminating this will NOT disconnect your current macServerApp session.")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                        }
                    }
                    .padding(10)
                    .background(STT.cyan.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.cyan.opacity(0.25), lineWidth: 1))
                } else {
                    Text("Are you sure you want to forcibly terminate the session for user '\(session.user)' on terminal \(sessionDisplay)? All running commands on this session will be terminated.")
                        .font(.system(size: 13))
                        .foregroundStyle(STT.zinc200)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("User:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                        Text(session.user).font(STT.monoXs).fontWeight(.bold).foregroundStyle(STT.zinc200)
                    }
                    HStack {
                        Text("Terminal:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                        Text(session.isNoTTY ? "SSH (no tty)" : session.tty).font(STT.monoXs).foregroundStyle(STT.zinc200)
                    }
                    HStack {
                        Text("Host / IP:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                        Text(session.fromHost).font(STT.monoXs).foregroundStyle(STT.zinc200)
                    }
                    if !session.pid.isEmpty {
                        HStack {
                            Text("PID:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                            Text(session.pid).font(STT.monoXs).foregroundStyle(STT.zinc200)
                        }
                    }
                    HStack {
                        Text("Logged in:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                        Text(session.loginTime).font(STT.monoXs).foregroundStyle(STT.zinc200)
                        Text("(\(session.isIdle ? "Idle " + session.idleTime : "Active now"))").font(STT.monoXs).foregroundStyle(session.isIdle ? STT.zinc500 : STT.emerald)
                    }
                    if !session.what.isEmpty {
                        HStack {
                            Text("Running:").font(STT.monoXs).foregroundStyle(STT.zinc500).frame(width: 70, alignment: .leading)
                            Text(session.what).font(STT.monoXs).foregroundStyle(STT.zinc200)
                        }
                    }
                }
                .padding(10)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Spacer()

                HStack {
                    STTButton(title: "Cancel", kind: .normal) {
                        sessionToTerminate = nil
                    }
                    Spacer()
                    STTButton(
                        title: isCurrentApp ? "Confirm Disconnect" : "Confirm Terminate",
                        symbol: "xmark.circle.fill",
                        kind: .destructive,
                        loading: app.terminatingSessionId == session.id
                    ) {
                        Task {
                            let ok = await app.terminateSession(session: session)
                            if ok {
                                sessionToTerminate = nil
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Wall Message Modal

    private var wallMessageModal: some View {
        STTModal(
            title: "Broadcast Wall Message",
            subtitle: "Send a notification banner to all open server terminals",
            width: 480,
            height: 260,
            onClose: { showWallMessageSheet = false }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Broadcasts an immediate alert to all logged-in terminal sessions on the server using the Linux 'wall' utility.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)

                TextField("Type announcement (e.g., Server maintenance starting in 5 minutes)...", text: $wallMessageText)
                    .textFieldStyle(.plain)
                    .font(STT.monoSm)
                    .padding(10)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    .foregroundStyle(STT.zinc100)

                Spacer()

                HStack {
                    STTButton(title: "Cancel", kind: .normal) {
                        showWallMessageSheet = false
                    }
                    Spacer()
                    STTButton(
                        title: "Send Broadcast",
                        symbol: "paperplane.fill",
                        kind: .primary,
                        enabled: !wallMessageText.trimmingCharacters(in: .whitespaces).isEmpty,
                        loading: sendingWallMessage
                    ) {
                        sendingWallMessage = true
                        Task {
                            _ = await app.broadcastMessage(wallMessageText)
                            sendingWallMessage = false
                            showWallMessageSheet = false
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func setupTimer() {
        autoRefreshTimer?.invalidate()
        guard autoRefreshEnabled else { return }
        autoRefreshTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { _ in
            Task { @MainActor in
                if app.isConnected && app.page == .sessions {
                    await app.refreshActiveSessions()
                }
            }
        }
    }
}
