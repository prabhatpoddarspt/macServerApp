import SwiftUI
import AppKit

struct DashboardView: View {
    @EnvironmentObject var app: AppState
    @State private var health: ServerHealth?
    @State private var healthError: String?
    @State private var pm2: [PM2Process] = []
    @State private var pm2Error = false
    @State private var docker: [DockerContainer] = []
    @State private var dockerError = false
    @State private var projects: [ProjectEntry] = []
    @State private var taskSnapshot: TaskManagerSnapshot?
    @State private var loading = true
    @State private var actionBusy = false
    @State private var isRefreshing = false
    @State private var restartingProjectId: String? = nil
    @State private var killingPid: Int? = nil
    @State private var showCleanSheet = false
    @State private var showSwapSheet = false
    @State private var showDiskExpandSheet = false
    @State private var cleaningTarget: String? = nil

    var body: some View {
        ZStack {
            SceneBackdrop(dim: 0.64, vignette: true)
            dashboardBody
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dashboardBody: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Dashboard",
                subtitle: app.sudoActive ? "Root session · \(app.username)" : "Welcome back, \(app.username)",
                actions: AnyView(
                    HStack(spacing: 10) {
                        if actionBusy || app.isCleaningSystem || cleaningTarget != nil {
                            ProgressView()
                                .controlSize(.small)
                        }

                        // Clean System Menu Button
                        Menu {
                            Button {
                                runDeepClean()
                            } label: {
                                Label("Deep Clean All (Temp, RAM, Swap, CPU)", systemImage: "wand.and.stars")
                            }
                            Divider()
                            Button {
                                runCleanTemp()
                            } label: {
                                Label("Clean Temp Files & Journals", systemImage: "trash")
                            }
                            Button {
                                runCleanRAM()
                            } label: {
                                Label("Clean RAM Caches (drop_caches)", systemImage: "memorychip")
                            }
                            Button {
                                runCleanSwap()
                            } label: {
                                Label("Clean Swap Memory", systemImage: "arrow.triangle.2.circlepath")
                            }
                            Button {
                                runCleanCPU()
                            } label: {
                                Label("Clean CPU & Defunct Tasks", systemImage: "cpu")
                            }
                            Divider()
                            Button {
                                cleaningTarget = nil
                                showCleanSheet = true
                            } label: {
                                Label("System Cleaner Panel…", systemImage: "slider.horizontal.3")
                            }
                            Divider()
                            Button {
                                showSwapSheet = true
                            } label: {
                                Label("Add / Manage Swap Memory…", systemImage: "plus.circle")
                            }
                            Button {
                                showDiskExpandSheet = true
                            } label: {
                                Label("Auto-Expand Disk Storage…", systemImage: "arrow.up.left.and.arrow.down.right")
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(STT.cyan)
                                Text("Clean System")
                                    .font(STT.monoXs)
                            }
                            .foregroundStyle(STT.zinc200)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(STT.card)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                        .help("Clean and optimize Temp, RAM, Swap, and CPU")

                        // Live Refresh Rate Selector Menu
                        Menu {
                            Button("1 second (Live)") { app.updateRefreshInterval(1) }
                            Button("2 seconds") { app.updateRefreshInterval(2) }
                            Button("5 seconds") { app.updateRefreshInterval(5) }
                            Button("10 seconds") { app.updateRefreshInterval(10) }
                            Divider()
                            Button(app.refreshInterval > 0 ? "Pause Auto-Refresh" : "Resume (5s)") {
                                app.updateRefreshInterval(app.refreshInterval > 0 ? 0 : 5)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(app.refreshInterval > 0 ? STT.emerald : STT.zinc500)
                                    .frame(width: 6, height: 6)
                                Text(app.refreshInterval == 0 ? "Paused" : (app.refreshInterval == 1 ? "Live · 1s" : "Live · \(app.refreshInterval)s"))
                                    .font(STT.monoXs)
                                    .foregroundStyle(app.refreshInterval == 1 ? STT.emerald : STT.zinc200)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 7))
                                    .foregroundStyle(STT.zinc500)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(STT.card)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(app.refreshInterval == 1 ? STT.emerald.opacity(0.35) : STT.border, lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                        .help("Live metric refresh rate (1s = real-time live like htop)")

                        // Manual Refresh Button
                        Button {
                            Task {
                                isRefreshing = true
                                await refresh()
                                isRefreshing = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                                    .animation(isRefreshing ? Animation.linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: isRefreshing)
                                Text(isRefreshing ? "Refreshing…" : "Refresh")
                                    .font(STT.monoXs)
                            }
                            .foregroundStyle(STT.zinc300)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(STT.card)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("r", modifiers: [.command])
                        .help("Refresh metrics, projects & daemons (⌘R)")

                        if app.sudoActive {
                            HStack(spacing: 4) {
                                Image(systemName: "shield.fill")
                                    .font(.system(size: 10))
                                Text("ROOT SESSION")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .tracking(1)
                            }
                            .foregroundStyle(STT.amber)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(STT.amber.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                        }
                    }
                )
            )

            overviewContent
        }
        .sheet(isPresented: $showCleanSheet) {
            CleanSystemSheet(initialTarget: cleaningTarget) {
                Task {
                    await refresh()
                }
            }
            .environmentObject(app)
        }
        .sheet(isPresented: $showSwapSheet) {
            SwapManagerSheet {
                Task {
                    await refreshHealth()
                }
            }
            .environmentObject(app)
        }
        .sheet(isPresented: $showDiskExpandSheet) {
            DiskExpandSheet {
                Task {
                    await refreshHealth()
                }
            }
            .environmentObject(app)
        }
        .task { await refresh() }
        .task {
            var tickCount = 0
            while !Task.isCancelled {
                let interval = app.refreshInterval <= 0 ? 0 : max(1, app.refreshInterval)
                if interval == 0 || !NSApp.isActive {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                await refreshHealth()
                tickCount += 1
                if interval > 1 || tickCount % 2 == 0 {
                    await refreshTasks()
                }
            }
        }
    }

    private var overviewContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Interactive Stat Grid
                statGrid

                // Zombie Alert Banner if zombies exist
                if let taskSnapshot, taskSnapshot.zombieCount > 0 {
                    zombieAlertBanner(taskSnapshot)
                }

                // System Daemons & Quick Actions Bar
                daemonsAndQuickActionsBar

                // System Resource Cleaner (Temp, RAM, Swap, CPU)
                systemResourceCleanerCard

                // Server Health & System Ports
                HStack(alignment: .top, spacing: 14) {
                    serverHealthCard
                        .frame(minWidth: 360, maxWidth: 500, maxHeight: .infinity, alignment: .topLeading)

                    systemAndPortsCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                // Top Consuming Processes & Projects List
                HStack(alignment: .top, spacing: 14) {
                    topProcessesCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    projectsCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                // Recent Activity Card
                recentActivityCard
            }
            .padding(22)
        }
    }

    // MARK: - 1. Stat Grid (Interactive)
    private var statGrid: some View {
        let totalProjCount = projects.filter { $0.kind == "project" }.count
        let runningProjCount = projects.filter { $0.status == "running" && $0.kind == "project" }.count
        let onlinePm2Count = pm2.filter { $0.status == "online" }.count
        let runningDockerCount = docker.filter { $0.status == "running" }.count
        let totalProcs = taskSnapshot?.totalProcessesCount ?? 0
        let zombieProcs = taskSnapshot?.zombieCount ?? 0

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 12) {
            interactiveStatCard(
                label: "Total Projects",
                value: "\(totalProjCount)",
                symbol: "server.rack",
                color: app.accent,
                hint: "Manage Projects"
            ) {
                app.page = .projects
            }

            interactiveStatCard(
                label: "Projects Running",
                value: "\(runningProjCount)",
                symbol: "checkmark.circle.fill",
                color: runningProjCount > 0 ? STT.emerald : STT.zinc500,
                hint: runningProjCount == totalProjCount ? "All active" : "\(runningProjCount)/\(totalProjCount) online"
            ) {
                app.page = .projects
            }

            interactiveStatCard(
                label: "PM2 Online",
                value: pm2Error ? "—" : "\(onlinePm2Count)",
                symbol: "terminal",
                color: onlinePm2Count > 0 ? app.accent : STT.zinc500,
                hint: "Manage PM2"
            ) {
                app.page = .pm2
            }

            interactiveStatCard(
                label: "Docker Running",
                value: dockerError ? "—" : "\(runningDockerCount)",
                symbol: "shippingbox",
                color: runningDockerCount > 0 ? STT.sky : STT.zinc500,
                hint: "Manage Docker"
            ) {
                app.page = .docker
            }

            interactiveStatCard(
                label: "Processes / Zombies",
                value: taskSnapshot != nil ? "\(totalProcs) (\(zombieProcs) Z)" : "—",
                symbol: "cpu",
                color: zombieProcs > 0 ? STT.red : STT.amber,
                hint: zombieProcs > 0 ? "Zombies active!" : "Task Manager"
            ) {
                app.openTaskManager()
            }

            interactiveStatCard(
                label: "TCP Connections",
                value: health.map { "\($0.connections)" } ?? "—",
                symbol: "network",
                color: STT.violet,
                hint: "Security & Ports"
            ) {
                app.openSecurity()
            }
        }
    }

    private func interactiveStatCard(
        label: String,
        value: String,
        symbol: String,
        color: Color,
        hint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            STTCard {
                HStack {
                    Text(label)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(color)
                }

                HStack(alignment: .lastTextBaseline) {
                    Text(value)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(STT.zinc600)
                }
                .padding(.top, 6)

                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to open \(label)")
    }

    // MARK: - 2. Zombie Alert Banner
    private func zombieAlertBanner(_ snap: TaskManagerSnapshot) -> some View {
        STTCard {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(STT.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(snap.zombieCount) Zombie (Defunct) Process\(snap.zombieCount == 1 ? "" : "es") Detected!")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(STT.red)
                    Text("Zombie processes hold entries in the Linux process table. Click to batch-kill their parents or inspect in Task Manager.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)
                }
                Spacer()
                HStack(spacing: 8) {
                    STTButton(title: "Kill Zombies Now", symbol: "bolt.fill", kind: .destructive) {
                        let zombies = snap.processes.filter { $0.isZombie }
                        runQuickAction("Batch Kill Zombies") {
                            _ = try await app.session.batchKillZombies(zombies: zombies)
                        }
                    }
                    STTButton(title: "Task Manager", symbol: "cpu", kind: .normal) {
                        app.openTaskManager()
                    }
                }
            }
        }
    }

    // MARK: - 3. Daemons & Quick Actions Bar
    private var daemonsAndQuickActionsBar: some View {
        HStack(alignment: .top, spacing: 14) {
            // Daemons / Services Health Badges
            STTCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("SYSTEM DAEMONS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                        Spacer()
                        Text("Click daemon to manage")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.zinc600)
                    }

                    if let health {
                        let isPm2Active = health.overview.pm2Running || !pm2.isEmpty
                        let isDockerActive = health.overview.dockerRunning || !docker.isEmpty
                        let isMongoActive = health.overview.mongoRunning || docker.contains { $0.isMongo && $0.status == "running" }
                        let isRedisActive = health.overview.redisRunning || health.overview.listeningPorts.contains("6379") || docker.contains { $0.isValkey && $0.status == "running" }

                        HStack(spacing: 8) {
                            interactiveDaemonBadge(
                                "Nginx",
                                active: health.overview.nginxRunning,
                                icon: "globe"
                            ) {
                                app.page = .nginx
                            } contextMenu: {
                                Button("Open Nginx Dashboard") { app.page = .nginx }
                                Button("Reload Nginx (zero-downtime)") {
                                    runQuickAction("Reload Nginx") { _ = try await app.session.nginxReload() }
                                }
                                Button("Test Nginx Configuration") {
                                    runQuickAction("Test Nginx Config") {
                                        let (ok, msg) = try await app.session.nginxTest()
                                        if !ok { throw RemoteError.failed(msg) }
                                    }
                                }
                            }

                            interactiveDaemonBadge(
                                "PM2",
                                active: isPm2Active,
                                icon: "terminal"
                            ) {
                                app.page = .pm2
                            } contextMenu: {
                                Button("Open PM2 Dashboard") { app.page = .pm2 }
                                Button("Restart All Processes") {
                                    runQuickAction("Restart All PM2") { _ = try await app.session.pm2Action(target: "all", action: "restart") }
                                }
                                Button("Flush Logs") {
                                    runQuickAction("Flush PM2 Logs") { _ = try await app.session.flushPM2Logs() }
                                }
                            }

                            interactiveDaemonBadge(
                                "Docker",
                                active: isDockerActive,
                                icon: "shippingbox"
                            ) {
                                app.page = .docker
                            } contextMenu: {
                                Button("Open Docker Dashboard") { app.page = .docker }
                                Button("Prune Stopped Containers") {
                                    _ = app.dockerTasks.startPrune(session: app.session)
                                }
                            }

                            interactiveDaemonBadge(
                                "Valkey / Redis",
                                active: isRedisActive,
                                icon: "bolt.horizontal.fill"
                            ) {
                                if isRedisActive {
                                    app.openValkey()
                                } else {
                                    app.openTerminal(initialCommand: "valkey-cli ping 2>/dev/null || redis-cli ping 2>/dev/null")
                                }
                            } contextMenu: {
                                Button("Open Valkey / Redis Browser") { app.openValkey() }
                                Button("Test Connection in Terminal") {
                                    app.openTerminal(initialCommand: "valkey-cli ping 2>/dev/null || redis-cli ping 2>/dev/null")
                                }
                            }

                            interactiveDaemonBadge(
                                "MongoDB",
                                active: isMongoActive,
                                icon: "cylinder.split.1x2"
                            ) {
                                if isMongoActive {
                                    app.page = .mongo
                                } else {
                                    app.showToast("MongoDB service is inactive", isError: true)
                                }
                            } contextMenu: {
                                Button("Open Mongo Cockpit") { app.page = .mongo }
                            }

                            interactiveDaemonBadge(
                                "UFW Firewall",
                                active: health.overview.ufwActive,
                                icon: "shield"
                            ) {
                                app.openSecurity()
                            } contextMenu: {
                                Button("Manage Security & Firewall Rules") { app.openSecurity() }
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Quick Actions Controls Widget
            STTCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("QUICK MAINTENANCE ACTIONS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        STTButton(title: "Restart PM2 All", symbol: "arrow.clockwise.circle", kind: .normal) {
                            runQuickAction("Restart PM2 All") {
                                _ = try await app.session.pm2Action(target: "all", action: "restart")
                            }
                        }
                        STTButton(title: "Flush PM2 Logs", symbol: "trash.fill", kind: .normal) {
                            runQuickAction("Flush PM2 Logs") {
                                _ = try await app.session.flushPM2Logs()
                            }
                        }
                        STTButton(title: "Docker Prune", symbol: "shippingbox.circle.fill", kind: .normal) {
                            _ = app.dockerTasks.startPrune(session: app.session)
                        }
                        STTButton(title: "Nginx Reload", symbol: "arrow.clockwise", kind: .normal) {
                            runQuickAction("Reload Nginx") {
                                _ = try await app.session.nginxReload()
                            }
                        }
                        STTButton(title: app.activeSessions.isEmpty ? "Sessions" : "Sessions (\(app.activeSessions.count))", symbol: "person.2.fill", kind: .normal) {
                            app.page = .sessions
                        }
                        STTButton(title: "Terminal Shell", symbol: "terminal.fill", kind: .primary) {
                            app.page = .terminal
                        }
                    }
                }
            }
        }
    }

    private func interactiveDaemonBadge<MenuContent: View>(
        _ title: String,
        active: Bool,
        icon: String,
        action: @escaping () -> Void,
        @ViewBuilder contextMenu: () -> MenuContent
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(active ? STT.emerald : STT.zinc500)
                Text(title)
                    .font(STT.monoXs)
                    .foregroundStyle(active ? STT.zinc200 : STT.zinc500)
                Circle()
                    .fill(active ? STT.emerald : STT.zinc600)
                    .frame(width: 5, height: 5)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(active ? STT.emerald.opacity(0.12) : STT.zinc800.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(active ? STT.emerald.opacity(0.35) : STT.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu { contextMenu() }
        .help("Click to manage \(title) (or right click for options)")
    }

    // MARK: - 3b. System Resource Cleaner Card
    private var systemResourceCleanerCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(STT.cyan)
                        Text("SYSTEM RESOURCE CLEANER")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc300)
                    }

                    Text("· Free RAM buffers, flush swap, purge /tmp caches & reap zombie tasks")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)

                    Spacer()

                    if actionBusy || app.isCleaningSystem || cleaningTarget != nil {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.trailing, 4)
                    }

                    HStack(spacing: 8) {
                        STTButton(
                            title: "Deep Clean All",
                            symbol: "wand.and.stars",
                            kind: .primary,
                            loading: app.isCleaningSystem || cleaningTarget == "all"
                        ) {
                            runDeepClean()
                        }

                        STTButton(
                            title: "Cleaner Options…",
                            symbol: "slider.horizontal.3",
                            kind: .normal
                        ) {
                            cleaningTarget = nil
                            showCleanSheet = true
                        }
                    }
                }

                // 4 Interactive Cleaner Tiles
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    // Tile 1: Temp Files
                    cleanTile(
                        title: "Clean Temp",
                        category: "STORAGE & LOGS",
                        value: "Temp Caches",
                        detail: "/tmp, /var/tmp, journals, apt",
                        icon: "trash.fill",
                        tint: STT.amber,
                        buttonLabel: "Purge Temp",
                        isBusy: cleaningTarget == "temp"
                    ) {
                        runCleanTemp()
                    }

                    // Tile 2: RAM
                    let cacheBytes = health?.ramBuffersCachedBytes ?? 0
                    cleanTile(
                        title: "Clean RAM",
                        category: "MEMORY CACHE",
                        value: cacheBytes > 0 ? "\(Formatters.bytes(cacheBytes)) Cache" : "Page Cache",
                        detail: "Drop pagecache, dentries & inodes",
                        icon: "memorychip",
                        tint: STT.violet,
                        buttonLabel: "Drop Cache",
                        isBusy: cleaningTarget == "ram"
                    ) {
                        runCleanRAM()
                    }

                    // Tile 3: Swap
                    let swapUsed = health?.swapUsedBytes ?? 0
                    cleanTile(
                        title: "Clean Swap",
                        category: "VIRTUAL MEMORY",
                        value: swapUsed > 0 ? "\(Formatters.bytes(swapUsed)) Used" : "0 B Used",
                        detail: "Flush swapped memory to RAM",
                        icon: "arrow.triangle.2.circlepath",
                        tint: swapUsed > 0 ? STT.amber : STT.emerald,
                        buttonLabel: "Flush Swap",
                        isBusy: cleaningTarget == "swap"
                    ) {
                        runCleanSwap()
                    }

                    // Tile 4: CPU
                    let zombieCount = taskSnapshot?.zombieCount ?? 0
                    cleanTile(
                        title: "Clean CPU",
                        category: "PROCESS SCHEDULER",
                        value: zombieCount > 0 ? "\(zombieCount) Defunct Tasks" : "Healthy Queue",
                        detail: "Reap zombies & signal reapers",
                        icon: "cpu",
                        tint: zombieCount > 0 ? STT.red : STT.cyan,
                        buttonLabel: "Reap CPU",
                        isBusy: cleaningTarget == "cpu"
                    ) {
                        runCleanCPU()
                    }
                }
            }
        }
    }

    private func cleanTile(
        title: String,
        category: String,
        value: String,
        detail: String,
        icon: String,
        tint: Color,
        buttonLabel: String,
        isBusy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(tint)
                    Text(category)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Text(value)
                    .font(STT.monoXs)
                    .foregroundStyle(tint)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            Button(action: action) {
                HStack(spacing: 4) {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    Text(buttonLabel)
                        .font(.system(size: 11, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .foregroundStyle(STT.zinc200)
                .background(STT.zinc800.opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isBusy || actionBusy || app.isCleaningSystem)
            .opacity((isBusy || actionBusy || app.isCleaningSystem) ? 0.6 : 1.0)
        }
        .padding(10)
        .background(STT.zinc900.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border.opacity(0.6), lineWidth: 1))
    }

    // MARK: - 4. Server Health Card with Area Charts
    private var serverHealthCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SERVER HEALTH & REALTIME TRENDS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                    Spacer()
                    if healthError != nil {
                        Badge(text: "Offline", kind: .error)
                    } else {
                        HStack(spacing: 4) {
                            StatusDot(status: app.refreshInterval > 0 ? "running" : "stopped")
                            Text(app.refreshInterval == 0 ? "Paused" : (app.refreshInterval == 1 ? "Live · 1s" : "Live · \(app.refreshInterval)s"))
                                .font(STT.monoXs)
                                .foregroundStyle(app.refreshInterval > 0 ? STT.emerald : STT.zinc500)
                        }
                    }
                }

                if let health {
                    // CPU Section with Core Details & Performance
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            MetricBar(
                                value: health.cpu,
                                label: "CPU",
                                detail: "\(health.overview.cpuCores) Cores\(health.overview.cpuMhz.isEmpty ? "" : " · \(health.overview.cpuMhz) MHz")",
                                icon: "cpu",
                                tint: app.accent
                            )
                            Button {
                                runCleanCPU()
                            } label: {
                                HStack(spacing: 3) {
                                    if cleaningTarget == "cpu" {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "broom.fill").font(.system(size: 8))
                                    }
                                    Text("Clean CPU").font(.system(size: 9, weight: .medium, design: .monospaced))
                                }
                                .foregroundStyle(STT.cyan)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(STT.cyan.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.3), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(cleaningTarget != nil || actionBusy)
                            .help("Reap zombie and defunct process entries")

                            Button {
                                app.openTerminal(initialCommand: "htop")
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "terminal.fill").font(.system(size: 8))
                                    Text("htop").font(.system(size: 9, weight: .semibold, design: .monospaced))
                                }
                                .foregroundStyle(STT.emerald)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(STT.emerald.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .help("Launch interactive htop live session in Terminal")
                        }

                        HStack {
                            Text(health.overview.cpuModel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(STT.zinc500)
                                .lineLimit(1)
                            Spacer()
                            Text("I/O Wait: \(String(format: "%.1f%%", health.iowait)) · Steal: \(String(format: "%.1f%%", health.cpuSteal))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(health.iowait > 5 || health.cpuSteal > 5 ? STT.amber : STT.zinc500)
                        }
                    }

                    // RAM Section with Granular Memory Breakdown
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            MetricBar(
                                value: health.ram,
                                label: "RAM",
                                detail: "\(Formatters.bytes(health.ramUsedBytes)) / \(Formatters.bytes(health.ramTotalBytes))",
                                icon: "memorychip",
                                tint: STT.violet
                            )
                            Button {
                                runCleanRAM()
                            } label: {
                                HStack(spacing: 3) {
                                    if cleaningTarget == "ram" {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "sparkles").font(.system(size: 8))
                                    }
                                    Text("Clean RAM").font(.system(size: 9, weight: .medium, design: .monospaced))
                                }
                                .foregroundStyle(STT.violet)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(STT.violet.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.violet.opacity(0.3), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(cleaningTarget != nil || actionBusy)
                            .help("Drop pagecache, dentries & inodes via sync and drop_caches")
                        }

                        HStack {
                            Text("Avail: \(Formatters.bytes(health.ramAvailableBytes))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(STT.zinc400)
                            Text("·")
                                .foregroundStyle(STT.zinc700)
                            Text("Cache: \(Formatters.bytes(health.ramBuffersCachedBytes))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(STT.zinc500)
                            Spacer()
                            Text("Free: \(Formatters.bytes(health.ramFreeBytes))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                    .padding(.top, 2)

                    // Swap RAM Section
                    VStack(alignment: .leading, spacing: 3) {
                        if health.swapTotalBytes > 0 {
                            HStack {
                                MetricBar(
                                    value: health.swapPercent,
                                    label: "Swap RAM",
                                    detail: "\(Formatters.bytes(health.swapUsedBytes)) / \(Formatters.bytes(health.swapTotalBytes))",
                                    icon: "arrow.triangle.2.circlepath",
                                    tint: STT.amber
                                )
                                Button {
                                    runCleanSwap()
                                } label: {
                                    HStack(spacing: 3) {
                                        if cleaningTarget == "swap" {
                                            ProgressView().controlSize(.mini)
                                        } else {
                                            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 8))
                                        }
                                        Text("Clean Swap").font(.system(size: 9, weight: .medium, design: .monospaced))
                                    }
                                    .foregroundStyle(STT.amber)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(STT.amber.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.amber.opacity(0.3), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .disabled(cleaningTarget != nil || actionBusy || health.swapUsedBytes == 0)
                                .opacity(health.swapUsedBytes == 0 ? 0.5 : 1.0)
                                .help(health.swapUsedBytes == 0 ? "Swap is already empty" : "Flush swap memory back to RAM")

                                Button {
                                    showSwapSheet = true
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus.circle").font(.system(size: 8))
                                        Text("Manage Swap").font(.system(size: 9, weight: .medium, design: .monospaced))
                                    }
                                    .foregroundStyle(STT.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(STT.cyan.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.3), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .help("Add more swap memory, configure swappiness, or remove swap")
                            }

                            HStack {
                                Text("Free Swap: \(Formatters.bytes(health.swapFreeBytes))")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(STT.zinc500)
                                Spacer()
                                Text(health.swapPercent > 50 ? "High Swap Usage" : "Swap Normal")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(health.swapPercent > 50 ? STT.amber : STT.emerald)
                            }
                        } else {
                            HStack {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10))
                                    .foregroundStyle(STT.zinc600)
                                Text("Swap RAM")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                                Spacer()
                                Text("No swap configured")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(STT.zinc600)
                                Button {
                                    showSwapSheet = true
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus.circle.fill").font(.system(size: 8))
                                        Text("Add Swap").font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    }
                                    .foregroundStyle(STT.cyan)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(STT.cyan.opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.35), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .help("Create and activate Linux swap memory automatically")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.top, 2)

                    // Disk Metric
                    HStack {
                        MetricBar(
                            value: health.disk,
                            label: "Disk (/)",
                            detail: "Root Filesystem",
                            icon: "internaldrive",
                            tint: STT.emerald
                        )
                        Button {
                            runCleanTemp()
                        } label: {
                            HStack(spacing: 3) {
                                if cleaningTarget == "temp" {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "trash").font(.system(size: 8))
                                }
                                Text("Clean Temp").font(.system(size: 9, weight: .medium, design: .monospaced))
                            }
                            .foregroundStyle(STT.emerald)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(STT.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(cleaningTarget != nil || actionBusy)
                        .help("Purge /tmp, /var/tmp, journals, and package manager cache")

                        Button {
                            showDiskExpandSheet = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 8))
                                Text("Expand Disk").font(.system(size: 9, weight: .medium, design: .monospaced))
                            }
                            .foregroundStyle(STT.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(STT.cyan.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.3), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .help("Automatically rescan disks, grow partitions / LVM & expand filesystem after storage upgrade")
                    }
                    .padding(.top, 2)

                    // Resource History Sparklines (Rendered as area charts)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("RESOURCE TRENDS (LIVE SAMPLES)").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            Spacer()
                        }
                        HStack(spacing: 10) {
                            richSparkline(
                                data: app.dashboardCpuHistory.isEmpty ? [health.cpu] : app.dashboardCpuHistory,
                                color: app.accent,
                                label: "CPU",
                                currentVal: health.cpu
                            )
                            richSparkline(
                                data: app.dashboardRamHistory.isEmpty ? [health.ram] : app.dashboardRamHistory,
                                color: STT.violet,
                                label: "RAM",
                                currentVal: health.ram
                            )
                        }
                        .frame(height: 54)
                    }
                    .padding(.top, 4)

                    Divider().background(STT.border).padding(.vertical, 4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("UPTIME").font(STT.monoXs).foregroundStyle(STT.zinc600)
                            Text(health.uptime).font(STT.mono).foregroundStyle(STT.zinc300)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            let load1 = health.load.first ?? 0
                            let perCore = load1 / Double(max(1, health.overview.cpuCores))
                            HStack(spacing: 4) {
                                Text("LOAD AVG").font(STT.monoXs).foregroundStyle(STT.zinc600)
                                Text("(\(String(format: "%.2f", perCore))/core)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(perCore > 1.0 ? STT.red : (perCore > 0.7 ? STT.amber : STT.emerald))
                            }
                            Text(health.load.map { String(format: "%.2f", $0) }.joined(separator: " "))
                                .font(STT.mono).foregroundStyle(STT.zinc300)
                        }
                    }
                } else if let healthError {
                    ErrorBanner(text: healthError) {
                        Task { await refreshHealth() }
                    }
                    .padding(.vertical, 8)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                }
            }
        }
    }

    private func richSparkline(data: [Double], color: Color, label: String, currentVal: Double) -> some View {
        GeometryReader { geo in
            let rawPoints = data.isEmpty ? [currentVal] : data
            // If only 1 sample exists, project a horizontal baseline so it isn't blank
            let points = rawPoints.count == 1 ? [rawPoints[0], rawPoints[0]] : rawPoints
            let peak = points.max() ?? currentVal
            let maxVal = max(100.0, peak)

            ZStack(alignment: .topLeading) {
                // Background gradient fill
                Path { path in
                    let step = geo.size.width / CGFloat(points.count - 1)
                    path.move(to: CGPoint(x: 0, y: geo.size.height))
                    for (idx, val) in points.enumerated() {
                        let x = CGFloat(idx) * step
                        let y = geo.size.height - (CGFloat(val / maxVal) * (geo.size.height - 12)) - 2
                        if idx == 0 {
                            path.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.32), color.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Foreground Stroke Line
                Path { path in
                    let step = geo.size.width / CGFloat(points.count - 1)
                    for (idx, val) in points.enumerated() {
                        let x = CGFloat(idx) * step
                        let y = geo.size.height - (CGFloat(val / maxVal) * (geo.size.height - 12)) - 2
                        if idx == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, lineWidth: 1.5)

                // Live metric label badge inside the chart
                HStack {
                    Text("\(label): \(String(format: "%.1f%%", currentVal))")
                        .font(STT.monoXs)
                        .foregroundStyle(color)
                    Spacer()
                    Text("Peak \(String(format: "%.1f%%", peak))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                }
                .padding(.horizontal, 6)
                .padding(.top, 4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.2), lineWidth: 1))
        }
    }

    // MARK: - 5. System Overview & Listening Ports Card
    private var systemAndPortsCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "info.circle.fill").font(.system(size: 12)).foregroundStyle(app.accent)
                    Text("SYSTEM & SERVER SPECIFICATIONS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                    Spacer()
                    if let health, !health.overview.serverType.isEmpty && health.overview.serverType != "—" {
                        Badge(text: health.overview.serverType)
                    }
                    Button("Manage Ports ➔") { app.openSecurity() }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(app.accent)
                        .buttonStyle(.plain)
                }

                if let health {
                    VStack(spacing: 8) {
                        infoRow("Server Model / Type", health.overview.serverType, symbol: "server.rack")
                        infoRow("Cloud / Vendor", health.overview.cloudProvider, symbol: "cloud")
                        infoRow("Virtualization", health.overview.virtualization, symbol: "square.stack.3d.up")
                        infoRow("Processor", "\(health.overview.cpuCores) Cores · \(health.overview.cpuModel)", symbol: "cpu")
                        infoRow("Operating System", health.overview.osName, symbol: "desktopcomputer")
                        infoRow("Kernel Version", health.overview.kernel, symbol: "gearshape")
                        infoRow("Architecture", health.overview.arch, symbol: "cpu.fill")

                        // Public IP Row with Click to Copy
                        Button {
                            copyToClipboard(health.overview.publicIP, label: "Public IP")
                        } label: {
                            HStack {
                                Image(systemName: "network")
                                    .font(.system(size: 10))
                                    .foregroundStyle(STT.zinc500)
                                    .frame(width: 14)
                                Text("Public IP")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                                Spacer()
                                Text(health.overview.publicIP)
                                    .font(STT.monoXs)
                                    .foregroundStyle(app.accent)
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 10))
                                    .foregroundStyle(STT.zinc500)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy Public IP to clipboard")
                    }

                    // Realtime I/O Performance Throughput
                    if let snap = taskSnapshot {
                        Divider().background(STT.border).padding(.vertical, 2)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("NETWORK THROUGHPUT").font(STT.monoXs).foregroundStyle(STT.zinc500)
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 9))
                                        .foregroundStyle(STT.sky)
                                    Text("\(Formatters.bytes(Int64(snap.netRxBytesPerSec)))/s")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc200)

                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 9))
                                        .foregroundStyle(STT.emerald)
                                    Text("\(Formatters.bytes(Int64(snap.netTxBytesPerSec)))/s")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc200)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("DISK I/O RATE").font(STT.monoXs).foregroundStyle(STT.zinc500)
                                HStack(spacing: 6) {
                                    Text("R: \(Formatters.bytes(Int64(snap.diskReadBytesPerSec)))/s")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc300)
                                    Text("·")
                                        .foregroundStyle(STT.zinc700)
                                    Text("W: \(Formatters.bytes(Int64(snap.diskWriteBytesPerSec)))/s")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc300)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Divider().background(STT.border).padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("OPEN LISTENING PORTS").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            Spacer()
                            Text("Click web port to open in browser")
                                .font(.system(size: 10))
                                .foregroundStyle(STT.zinc600)
                        }

                        if health.overview.listeningPorts.isEmpty {
                            Text("No active listening ports detected").font(STT.monoXs).foregroundStyle(STT.zinc600)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(health.overview.listeningPorts, id: \.self) { port in
                                        portChip(port: port, publicIP: health.overview.publicIP)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(20)
                }
            }
        }
    }

    private func portChip(port: String, publicIP: String) -> some View {
        let meta = portMetadata(port)
        let isWeb = meta.isWeb
        let urlString = "\(isWeb && port == "443" ? "https" : "http")://\(publicIP):\(port)"

        return Button {
            if isWeb, let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
                app.showToast("Opening \(urlString) in browser")
            } else {
                copyToClipboard(port, label: "Port")
            }
        } label: {
            HStack(spacing: 4) {
                if isWeb {
                    Image(systemName: "globe")
                        .font(.system(size: 9))
                        .foregroundStyle(STT.emerald)
                }
                Text(port)
                    .font(STT.monoXs)
                    .fontWeight(.semibold)
                    .foregroundStyle(isWeb ? STT.emerald : app.accent)
                if !meta.service.isEmpty {
                    Text("· \(meta.service)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(STT.zinc800)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isWeb ? STT.emerald.opacity(0.35) : app.accent.opacity(0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if isWeb {
                Button("Open \(urlString) in Browser") {
                    if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
                }
                Button("Copy Web URL (\(urlString))") {
                    copyToClipboard(urlString, label: "Web URL")
                }
            }
            Button("Copy Port (\(port))") {
                copyToClipboard(port, label: "Port")
            }
            Button("Audit Ports in Security Tab") {
                app.openSecurity()
            }
        }
        .help(isWeb ? "Click to open \(urlString) in browser" : "Click to copy port \(port)")
    }

    private func portMetadata(_ port: String) -> (service: String, isWeb: Bool) {
        switch port {
        case "22": return ("SSH", false)
        case "53": return ("DNS", false)
        case "68": return ("DHCP", false)
        case "80": return ("HTTP", true)
        case "443": return ("HTTPS", true)
        case "323": return ("NTP", false)
        case "3000", "3001", "3002", "3005", "5000", "8000", "8080": return ("Web API", true)
        case "6379": return ("Redis", false)
        case "8443": return ("Web SSL", true)
        case "27017": return ("MongoDB", false)
        default: return ("", port.count >= 4)
        }
    }

    // MARK: - 6. Top Consuming Processes Card (Interactive)
    private var topProcessesCard: some View {
        STTCard(padding: 0) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "cpu").font(.system(size: 12)).foregroundStyle(app.accent)
                    Text("TOP CONSUMING PROCESSES").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                }
                Spacer()
                Button("Task Manager ➔") { app.openTaskManager() }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(app.accent)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if let taskSnapshot {
                ForEach(taskSnapshot.processes.sorted(by: { $0.cpu > $1.cpu }).prefix(5)) { p in
                    HStack {
                        Image(systemName: p.isZombie ? "exclamationmark.triangle.fill" : "gearshape.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(p.isZombie ? STT.red : STT.cyan)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(p.name)
                                    .font(STT.mono)
                                    .foregroundStyle(p.isZombie ? STT.red : STT.zinc200)
                                    .lineLimit(1)
                                if p.isZombie {
                                    Badge(text: "ZOMBIE", kind: .error)
                                }
                            }
                            Text(verbatim: "PID \(Formatters.digits(p.pid)) · \(p.user)")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                                .lineLimit(1)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.1f%% CPU", p.cpu))
                                .font(STT.monoXs)
                                .foregroundStyle(p.cpu > 20 ? STT.amber : STT.zinc300)
                            Text(Formatters.bytes(p.rssBytes))
                                .font(STT.monoXs)
                                .foregroundStyle(STT.violet)
                        }

                        // Quick kill button
                        Button {
                            killSingleProcess(p)
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(STT.zinc500)
                        }
                        .buttonStyle(.plain)
                        .help("Kill process PID \(p.pid)")
                        .padding(.leading, 6)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Terminate Process (SIGTERM \(p.pid))") {
                            killSingleProcess(p, signal: "15")
                        }
                        Button("Force Kill Process (SIGKILL \(p.pid))") {
                            killSingleProcess(p, signal: "9")
                        }
                        Button("Copy PID (\(p.pid))") {
                            copyToClipboard("\(p.pid)", label: "PID")
                        }
                        Button("Inspect in Task Manager") {
                            app.openTaskManager()
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(20)
            }
        }
    }

    private func killSingleProcess(_ proc: ServerProcess, signal: String = "15") {
        killingPid = proc.pid
        Task {
            defer { killingPid = nil }
            do {
                if proc.isZombie {
                    _ = try await app.session.killZombieProcess(pid: proc.pid, ppid: proc.ppid)
                    app.showToast("Killed Zombie process PID \(proc.pid)")
                } else {
                    _ = try await app.session.killProcess(pid: proc.pid, signal: signal)
                    app.showToast("Sent signal \(signal) to process \(proc.name) (PID \(proc.pid))")
                }
                app.log("Kill process \(proc.name) PID \(proc.pid)", status: .success)
                await refreshTasks()
            } catch {
                app.showToast("Failed to kill process: \(error.localizedDescription)", isError: true)
                app.log("Kill process PID \(proc.pid)", status: .failure)
            }
        }
    }

    // MARK: - 7. Projects Card (Live Runtimes & Deep-Linking)
    private var projectsCard: some View {
        STTCard(padding: 0) {
            let projectEntries = projects.filter { $0.kind == "project" }

            HStack {
                Text("PROJECTS (\(projectEntries.count))").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                Spacer()
                Button("Manage All ➔") { app.page = .projects }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(app.accent)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if projectEntries.isEmpty && !loading {
                Text("No projects found in \(app.projectsRoot)").font(STT.mono).foregroundStyle(STT.zinc600).padding(20)
            }

            ForEach(projectEntries.prefix(5)) { p in
                HStack(spacing: 10) {
                    StatusDot(status: p.status)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(p.name).font(STT.mono).foregroundStyle(STT.zinc200)
                            if let up = p.lastRestartText, p.status == "running" {
                                Text("· \(up)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(STT.emerald)
                            }
                        }
                        Text(p.branch ?? p.relativePath).font(.system(size: 11)).foregroundStyle(STT.zinc600)
                    }

                    Spacer()

                    if let mem = p.memory, mem > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "memorychip")
                                .font(.system(size: 8))
                            Text("\(mem) MB")
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(STT.emerald)
                    }

                    if let st = p.storageBytes, st > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "internaldrive")
                                .font(.system(size: 8))
                            Text(Formatters.bytes(st))
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(STT.violet)
                    }

                    Badge(text: p.type.uppercased())

                    // Quick restart button if PM2 project
                    if p.needsPm2 || p.type == "pm2" {
                        Button {
                            restartProject(p)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                                .foregroundStyle(restartingProjectId == p.id ? app.accent : STT.zinc500)
                        }
                        .buttonStyle(.plain)
                        .help("Restart PM2 process for \(p.name)")
                    }

                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(STT.zinc700)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .onTapGesture {
                    app.openProject(id: p.id, returnPage: .dashboard)
                }
                .contextMenu {
                    Button("Open Project Details") {
                        app.openProject(id: p.id, returnPage: .dashboard)
                    }
                    if p.needsPm2 || p.type == "pm2" {
                        Button("Restart PM2 Process") {
                            restartProject(p)
                        }
                    }
                }
            }
        }
    }

    private func restartProject(_ project: ProjectEntry) {
        let target = project.pm2Target ?? project.pm2Name ?? project.name
        restartingProjectId = project.id
        Task {
            defer { restartingProjectId = nil }
            do {
                _ = try await app.session.pm2Action(target: target, action: "restart")
                app.showToast("Restarted PM2 process \(target)")
                app.log("Restart \(target)", status: .success, project: project.name)
                await refresh()
            } catch {
                app.showToast("Restart failed: \(error.localizedDescription)", isError: true)
                app.log("Restart \(target)", status: .failure, project: project.name)
            }
        }
    }

    // MARK: - 8. Recent Activity Card
    private var serverActivity: [ActivityItem] { app.activityForCurrentServer }

    private var recentActivityCard: some View {
        STTCard(padding: 0) {
            HStack {
                Text("RECENT ACTIVITY").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                Spacer()
                if !serverActivity.isEmpty {
                    Button("Clear") {
                        app.activity.removeAll { $0.serverKey == app.currentServerKey }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if serverActivity.isEmpty {
                Text("Actions on this server will be recorded here.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                    .padding(18)
            }

            ForEach(serverActivity.prefix(6)) { item in
                HStack(spacing: 10) {
                    Circle().fill(item.status == .success ? STT.emerald : STT.red).frame(width: 6, height: 6)
                    Text(item.action).font(.system(size: 12)).foregroundStyle(STT.zinc300)
                    if let project = item.projectName {
                        Text("· \(project)").font(.system(size: 12)).foregroundStyle(STT.zinc600)
                    }
                    Spacer()
                    Text(item.userName).font(STT.monoXs).foregroundStyle(STT.zinc600)
                    Text(Formatters.relative(item.timestamp)).font(STT.monoXs).foregroundStyle(STT.zinc600)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Helpers
    private func infoRow(_ label: String, _ value: String, symbol: String) -> some View {
        HStack {
            Image(systemName: symbol)
                .font(.system(size: 10))
                .foregroundStyle(STT.zinc500)
                .frame(width: 14)
            Text(label)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
            Spacer()
            Text(value)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc200)
                .lineLimit(1)
        }
    }

    private func copyToClipboard(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.showToast("Copied \(label) to clipboard: \(text)")
    }

    private func runQuickAction(_ name: String, block: @escaping () async throws -> Void) {
        actionBusy = true
        Task {
            defer { actionBusy = false }
            do {
                try await block()
                app.log(name, status: .success)
                app.showToast("\(name) completed successfully")
                await refresh()
            } catch {
                app.log(name, status: .failure)
                app.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Cleaning Action Runners

    private func runCleanTemp() {
        cleaningTarget = "temp"
        Task {
            defer { cleaningTarget = nil }
            _ = await app.cleanTemp()
            await refresh()
        }
    }

    private func runCleanRAM() {
        cleaningTarget = "ram"
        Task {
            defer { cleaningTarget = nil }
            _ = await app.cleanRAM()
            await refreshHealth()
        }
    }

    private func runCleanSwap() {
        cleaningTarget = "swap"
        Task {
            defer { cleaningTarget = nil }
            _ = await app.cleanSwap()
            await refreshHealth()
        }
    }

    private func runCleanCPU() {
        cleaningTarget = "cpu"
        Task {
            defer { cleaningTarget = nil }
            _ = await app.cleanCPU()
            await refreshTasks()
            await refreshHealth()
        }
    }

    private func runDeepClean() {
        cleaningTarget = "all"
        Task {
            defer { cleaningTarget = nil }
            _ = await app.cleanAllSystemResources()
            await refresh()
        }
    }

    private func refresh() async {
        loading = true
        defer { loading = false }

        await refreshHealth()
        await refreshTasks()

        do {
            pm2 = try await app.session.fetchPM2()
            pm2Error = false
        } catch {
            pm2Error = true
            pm2 = []
        }

        do {
            docker = try await app.session.fetchDocker()
            dockerError = false
            app.setMongoAvailable(from: docker)
            app.setValkeyAvailable(from: docker)
        } catch {
            dockerError = true
            docker = []
        }

        do {
            let res = try await app.session.browseProjects(root: app.projectsRoot, path: "")
            var list = res.entries
            // Resolve live PM2 and Docker runtimes for each project so statuses and metrics are real
            for i in list.indices {
                list[i].applyRuntime(pm2: pm2, docker: docker)
            }
            projects = list
        } catch {
            projects = []
        }
    }

    private func refreshHealth() async {
        do {
            let h = try await app.session.fetchHealth()
            health = h
            healthError = nil

            // Record history sparklines in AppState
            app.recordHealthHistory(cpu: h.cpu, ram: h.ram, disk: h.disk, connections: h.connections)
        } catch {
            healthError = error.localizedDescription
        }
    }

    private func refreshTasks() async {
        do {
            taskSnapshot = try await app.session.fetchTaskManagerSnapshot()
        } catch {
            // Keep previous snapshot if available
        }
    }
}
