import SwiftUI

enum TaskManagerTab: String, CaseIterable, Identifiable {
    case processes = "Processes"
    case performance = "Performance"
    case zombies = "Zombie & Heavy"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .processes: return "slider.horizontal.3"
        case .performance: return "chart.bar.fill"
        case .zombies: return "exclamationmark.triangle.fill"
        }
    }
}

enum ProcessSortField {
    case name, pid, ppid, user, status, cpu, memory, threads
}

struct TaskManagerView: View {
    @EnvironmentObject var app: AppState
    @State private var snapshot = TaskManagerSnapshot()
    @State private var loading = true
    @State private var error: String?
    @State private var searchText = ""
    @State private var activeTab: TaskManagerTab = .processes
    @State private var selectedPID: Int?
    @State private var sortField: ProcessSortField = .cpu
    @State private var sortAscending = false
    @State private var refreshIntervalSeconds: Double = 2.0
    @State private var autoRefresh = true
    @State private var busyActionPID: Int?
    @State private var cpuHistory: [Double] = []

    var body: some View {
        ZStack {
            SceneBackdrop(dim: 0.64, vignette: true)
            VStack(spacing: 0) {
                headerBar
                tabToolbar
                
                if let error {
                    ErrorBanner(text: error) { Task { await loadSnapshot() } }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                Group {
                    switch activeTab {
                    case .processes:
                        processesTab
                    case .performance:
                        performanceTab
                    case .zombies:
                        zombiesTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                statusBar
            }
        }
        .task {
            await loadSnapshot()
        }
        .task {
            while !Task.isCancelled {
                let interval = UInt64(max(1.0, refreshIntervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: interval)
                if autoRefresh {
                    await loadSnapshot(quiet: true)
                }
            }
        }
    }

    // MARK: - Header & Toolbar

    private var headerBar: some View {
        PageHeader(
            title: "Task Manager",
            subtitle: "Windows 11 process & resource manager · \(snapshot.totalProcessesCount) processes (\(snapshot.zombieCount) zombies)",
            actions: AnyView(
                HStack(spacing: 10) {
                    if snapshot.zombieCount > 0 {
                        Button {
                            activeTab = .zombies
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                Text("\(snapshot.zombieCount) Zombie\(snapshot.zombieCount == 1 ? "" : "s")")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(STT.red)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }

                    if let selectedPID, let proc = snapshot.processes.first(where: { $0.pid == selectedPID }) {
                        STTButton(
                            title: proc.isZombie ? "Kill Zombie" : "End Task (\(proc.pid))",
                            symbol: proc.isZombie ? "bolt.fill" : "xmark.circle.fill",
                            kind: .destructive,
                            loading: busyActionPID == proc.pid
                        ) {
                            Task { await terminateProcess(proc) }
                        }
                    }

                    Menu {
                        Button("1 second refresh") { refreshIntervalSeconds = 1.0; autoRefresh = true }
                        Button("2 seconds refresh") { refreshIntervalSeconds = 2.0; autoRefresh = true }
                        Button("5 seconds refresh") { refreshIntervalSeconds = 5.0; autoRefresh = true }
                        Divider()
                        Button(autoRefresh ? "Pause Auto-Refresh" : "Resume Auto-Refresh") {
                            autoRefresh.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: autoRefresh ? "arrow.clockwise.circle.fill" : "pause.circle")
                                .font(.system(size: 11))
                            Text(autoRefresh ? "\(Int(refreshIntervalSeconds))s" : "Paused")
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(STT.zinc300)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(STT.zinc800)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)

                    STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loading) {
                        Task { await loadSnapshot() }
                    }
                }
            )
        )
    }

    private var tabToolbar: some View {
        HStack(spacing: 12) {
            // Win11 Tab Selector
            HStack(spacing: 2) {
                ForEach(TaskManagerTab.allCases) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.12)) {
                            activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 11))
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: activeTab == tab ? .semibold : .medium))
                            if tab == .zombies && snapshot.zombieCount > 0 {
                                Text("\(snapshot.zombieCount)")
                                    .font(STT.monoXs)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(STT.red)
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundStyle(activeTab == tab ? STT.zinc100 : STT.zinc500)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(activeTab == tab ? STT.zinc800 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(STT.zinc900.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

            Spacer()

            // Win11 Search Box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                TextField("Search process, PID, command...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(STT.mono)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 260, height: 30)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(STT.sidebar.opacity(0.5))
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    // MARK: - Tab 1: Processes Table (Win11 Heatmap)

    private var filteredProcesses: [ServerProcess] {
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list: [ServerProcess]
        if text.isEmpty {
            list = snapshot.processes
        } else {
            list = snapshot.processes.filter { p in
                "\(p.name) \(p.command) \(p.pid) \(p.user) \(p.statusDisplay)".lowercased().contains(text)
            }
        }

        return list.sorted { a, b in
            let res: Bool
            switch sortField {
            case .name: res = a.name.lowercased() < b.name.lowercased()
            case .pid: res = a.pid < b.pid
            case .ppid: res = a.ppid < b.ppid
            case .user: res = a.user.lowercased() < b.user.lowercased()
            case .status: res = a.statusDisplay < b.statusDisplay
            case .cpu: res = a.cpu < b.cpu
            case .memory: res = a.rssBytes < b.rssBytes
            case .threads: res = a.threads < b.threads
            }
            return sortAscending ? res : !res
        }
    }

    private var processesTab: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Table Header
                HStack(spacing: 0) {
                    sortableHeader("Name / Command", .name, width: 220)
                    sortableHeader("PID", .pid, width: 75)
                    sortableHeader("PPID", .ppid, width: 75)
                    sortableHeader("User", .user, width: 90)
                    sortableHeader("Status", .status, width: 110)
                    sortableHeader("CPU %", .cpu, width: 95)
                    sortableHeader("Memory", .memory, width: 110)
                    sortableHeader("Threads", .threads, width: 80)
                    Text("Actions")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(STT.zinc900)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                if filteredProcesses.isEmpty && !loading {
                    Text("No matching processes found")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc500)
                        .frame(maxWidth: .infinity)
                        .padding(40)
                }

                LazyVStack(spacing: 1) {
                    ForEach(filteredProcesses) { proc in
                        processRow(proc)
                    }
                }
            }
            .padding(16)
        }
    }

    private func sortableHeader(_ title: String, _ field: ProcessSortField, width: CGFloat) -> some View {
        Button {
            if sortField == field {
                sortAscending.toggle()
            } else {
                sortField = field
                sortAscending = false
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(STT.monoXs)
                    .foregroundStyle(sortField == field ? app.accent : STT.zinc400)
                if sortField == field {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(app.accent)
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func processRow(_ proc: ServerProcess) -> some View {
        let isSelected = selectedPID == proc.pid
        let isZombie = proc.isZombie

        return Button {
            selectedPID = (selectedPID == proc.pid) ? nil : proc.pid
        } label: {
            HStack(spacing: 0) {
                // Name & Command
                HStack(spacing: 8) {
                    Image(systemName: processIcon(proc))
                        .font(.system(size: 11))
                        .foregroundStyle(isZombie ? STT.red : (proc.cpu > 20 ? STT.amber : STT.cyan))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proc.name)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isZombie ? STT.red : STT.zinc100)
                            .lineLimit(1)
                        Text(proc.command)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(STT.zinc500)
                            .lineLimit(1)
                    }
                }
                .frame(width: 220, alignment: .leading)

                // PID
                Text(verbatim: Formatters.digits(proc.pid))
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc300)
                    .frame(width: 75, alignment: .leading)

                // PPID
                Text(verbatim: Formatters.digits(proc.ppid))
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc500)
                    .frame(width: 75, alignment: .leading)

                // User
                Text(proc.user)
                    .font(.system(size: 11))
                    .foregroundStyle(proc.user == "root" ? STT.rootAccent : STT.zinc400)
                    .frame(width: 90, alignment: .leading)

                // Status
                HStack(spacing: 5) {
                    if isZombie {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.red)
                    } else {
                        Circle()
                            .fill(proc.stat.hasPrefix("R") ? STT.emerald : STT.zinc600)
                            .frame(width: 6, height: 6)
                    }
                    Text(proc.statusDisplay)
                        .font(STT.monoXs)
                        .foregroundStyle(isZombie ? STT.red : STT.zinc300)
                }
                .frame(width: 110, alignment: .leading)

                // CPU % (Heatmap)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(cpuHeatColor(proc.cpu))
                    Text(String(format: "%.1f%%", proc.cpu))
                        .font(STT.mono)
                        .foregroundStyle(proc.cpu > 40 ? Color.white : STT.zinc200)
                        .padding(.horizontal, 6)
                }
                .frame(width: 85, height: 22)
                .frame(width: 95, alignment: .leading)

                // Memory (Heatmap)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ramHeatColor(proc.memoryPercent))
                    Text("\(Formatters.bytes(proc.rssBytes)) (\(String(format: "%.1f%%", proc.memoryPercent)))")
                        .font(STT.monoXs)
                        .foregroundStyle(proc.memoryPercent > 30 ? Color.white : STT.zinc200)
                        .padding(.horizontal, 6)
                }
                .frame(width: 100, height: 22)
                .frame(width: 110, alignment: .leading)

                // Threads
                Text("\(proc.threads)")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc400)
                    .frame(width: 80, alignment: .leading)

                // Actions
                HStack(spacing: 6) {
                    if isZombie {
                        Button("Kill Zombie") {
                            Task { await terminateProcess(proc) }
                        }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(STT.red)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    } else {
                        Button {
                            Task { await terminateProcess(proc) }
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(STT.zinc500)
                        }
                        .buttonStyle(.plain)
                        .help("End Task (SIGTERM)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                isZombie
                    ? Color.red.opacity(0.12)
                    : (isSelected ? app.accent.opacity(0.18) : (proc.pid % 2 == 0 ? STT.zinc900.opacity(0.4) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isZombie ? STT.red.opacity(0.5) : (isSelected ? app.accent : Color.clear), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func processIcon(_ proc: ServerProcess) -> String {
        if proc.isZombie { return "exclamationmark.triangle.fill" }
        let n = proc.name.lowercased()
        if n.contains("node") || n.contains("npm") || n.contains("next") { return "terminal.fill" }
        if n.contains("python") { return "chevron.left.forwardslash.chevron.right" }
        if n.contains("nginx") || n.contains("apache") || n.contains("caddy") { return "globe" }
        if n.contains("docker") || n.contains("containerd") { return "shippingbox.fill" }
        if n.contains("mongo") || n.contains("postgres") || n.contains("mysql") || n.contains("redis") { return "cylinder.split.1x2.fill" }
        if n.contains("bash") || n.contains("zsh") || n.contains("sh") || n.contains("ssh") { return "terminal" }
        return "gearshape.fill"
    }

    // Heatmap cell colors matching Windows 11 Task Manager intensity
    private func cpuHeatColor(_ pct: Double) -> Color {
        if pct < 5.0 { return STT.zinc800.opacity(0.5) }
        if pct < 20.0 { return STT.amber.opacity(0.25) }
        if pct < 50.0 { return Color.orange.opacity(0.45) }
        return STT.red.opacity(0.65)
    }

    private func ramHeatColor(_ pct: Double) -> Color {
        if pct < 5.0 { return STT.zinc800.opacity(0.5) }
        if pct < 15.0 { return STT.cyan.opacity(0.25) }
        if pct < 35.0 { return STT.violet.opacity(0.45) }
        return STT.red.opacity(0.65)
    }

    // MARK: - Tab 2: Performance Tab

    private var performanceTab: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Top Metrics Grid
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                    metricCard(
                        title: "CPU UTILIZATION",
                        value: String(format: "%.1f%%", snapshot.totalCpu),
                        detail: "\(snapshot.totalProcessesCount) processes active",
                        symbol: "cpu",
                        color: snapshot.totalCpu > 70 ? STT.red : app.accent,
                        progress: snapshot.totalCpu / 100.0
                    )

                    metricCard(
                        title: "MEMORY (RAM)",
                        value: String(format: "%.1f%%", snapshot.totalRamPercent),
                        detail: "\(Formatters.bytes(snapshot.ramUsedBytes)) / \(Formatters.bytes(snapshot.ramTotalBytes))",
                        symbol: "memorychip",
                        color: STT.violet,
                        progress: snapshot.totalRamPercent / 100.0
                    )

                    metricCard(
                        title: "ACTIVE PROCESSES",
                        value: "\(snapshot.totalProcessesCount)",
                        detail: "\(snapshot.zombieCount) Zombie process\(snapshot.zombieCount == 1 ? "" : "es")",
                        symbol: "slider.horizontal.3",
                        color: snapshot.zombieCount > 0 ? STT.red : STT.emerald,
                        progress: nil
                    )

                    metricCard(
                        title: "HOST STATUS",
                        value: app.sudoActive ? "Root" : "Standard",
                        detail: app.connectionLabel,
                        symbol: "server.rack",
                        color: app.sudoActive ? STT.rootAccent : STT.sky,
                        progress: nil
                    )
                }

                // CPU History Graph
                STTCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("REAL-TIME CPU HISTORY")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.zinc300)
                            Spacer()
                            Text(String(format: "%.1f%%", snapshot.totalCpu))
                                .font(STT.mono)
                                .foregroundStyle(app.accent)
                        }

                        // Sparkline Chart
                        GeometryReader { geo in
                            Path { path in
                                guard cpuHistory.count > 1 else { return }
                                let step = geo.size.width / CGFloat(max(1, cpuHistory.count - 1))
                                for (i, val) in cpuHistory.enumerated() {
                                    let x = CGFloat(i) * step
                                    let y = geo.size.height * (1.0 - CGFloat(min(100.0, max(0.0, val))) / 100.0)
                                    if i == 0 {
                                        path.move(to: CGPoint(x: x, y: y))
                                    } else {
                                        path.addLine(to: CGPoint(x: x, y: y))
                                    }
                                }
                            }
                            .stroke(app.accent, lineWidth: 2)

                            // Gridlines
                            VStack {
                                Divider().background(STT.border)
                                Spacer()
                                Divider().background(STT.border)
                                Spacer()
                                Divider().background(STT.border)
                            }
                        }
                        .frame(height: 120)
                        .background(STT.zinc900.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }

                // Top Resource Consumers Side-by-Side
                HStack(alignment: .top, spacing: 14) {
                    // Top CPU
                    STTCard(padding: 0) {
                        HStack {
                            Text("TOP CPU CONSUMERS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                            Spacer()
                        }
                        .padding(12)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                        ForEach(snapshot.processes.sorted(by: { $0.cpu > $1.cpu }).prefix(5)) { p in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(STT.mono).foregroundStyle(STT.zinc100).lineLimit(1)
                                    Text(verbatim: "PID \(Formatters.digits(p.pid)) · \(p.command)").font(.system(size: 10)).foregroundStyle(STT.zinc500).lineLimit(1)
                                }
                                Spacer()
                                Text(String(format: "%.1f%%", p.cpu))
                                    .font(STT.mono)
                                    .foregroundStyle(p.cpu > 20 ? STT.amber : STT.zinc200)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    // Top RAM
                    STTCard(padding: 0) {
                        HStack {
                            Text("TOP MEMORY CONSUMERS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                            Spacer()
                        }
                        .padding(12)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                        ForEach(snapshot.processes.sorted(by: { $0.rssBytes > $1.rssBytes }).prefix(5)) { p in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(STT.mono).foregroundStyle(STT.zinc100).lineLimit(1)
                                    Text(verbatim: "PID \(Formatters.digits(p.pid)) · \(p.command)").font(.system(size: 10)).foregroundStyle(STT.zinc500).lineLimit(1)
                                }
                                Spacer()
                                Text(Formatters.bytes(p.rssBytes))
                                    .font(STT.mono)
                                    .foregroundStyle(STT.violet)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(16)
        }
    }

    private func metricCard(title: String, value: String, detail: String, symbol: String, color: Color, progress: Double?) -> some View {
        STTCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(STT.monoXs).foregroundStyle(STT.zinc400).lineLimit(1)
                    Spacer()
                    Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color)
                }
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(STT.zinc100)
                    .lineLimit(1)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(STT.zinc800)
                    if let progress {
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 2).fill(color)
                                .frame(width: geo.size.width * CGFloat(min(1.0, max(0.0, progress))))
                        }
                    }
                }
                .frame(height: 4)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Tab 3: Zombie Process Killer Cockpit

    private var zombieProcesses: [ServerProcess] {
        snapshot.processes.filter { $0.isZombie }
    }

    private var heavyProcesses: [ServerProcess] {
        snapshot.processes.filter { $0.cpu > 15.0 || $0.memoryPercent > 10.0 }
    }

    private var zombiesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Zombie Cockpit Alert Banner
                STTCard {
                    HStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(zombieProcesses.isEmpty ? STT.emerald : STT.red)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(zombieProcesses.isEmpty ? "No Zombie Processes Detected" : "\(zombieProcesses.count) Zombie Process\(zombieProcesses.count == 1 ? "" : "es") Found!")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(zombieProcesses.isEmpty ? STT.emerald : STT.red)
                            Text(zombieProcesses.isEmpty ? "All server processes are executing cleanly without defunct parent-child leaks." : "Zombie processes have terminated but linger in the process table because their parent process hasn't reaped them. Terminate them below.")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc400)
                        }

                        Spacer()

                        if !zombieProcesses.isEmpty {
                            STTButton(
                                title: "Kill All Zombies (\(zombieProcesses.count))",
                                symbol: "bolt.fill",
                                kind: .destructive
                            ) {
                                Task { await batchKillAllZombies() }
                            }
                        }
                    }
                }

                if !zombieProcesses.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ACTIVE ZOMBIE (DEFUNCT) PROCESSES")
                            .font(STT.monoXs)
                            .tracking(0.8)
                            .foregroundStyle(STT.red)

                        STTCard(padding: 0) {
                            ForEach(zombieProcesses) { z in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(z.name)
                                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                                .foregroundStyle(STT.red)
                                            Badge(text: "Zombie", kind: .error)
                                        }
                                        Text(verbatim: "PID: \(Formatters.digits(z.pid)) · Parent PID: \(Formatters.digits(z.ppid)) · User: \(z.user)")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc400)
                                        Text(z.command)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(STT.zinc500)
                                    }
                                    Spacer()
                                    STTButton(title: "Kill Zombie (PID \(z.pid))", symbol: "bolt.fill", kind: .destructive) {
                                        Task { await terminateProcess(z) }
                                    }
                                }
                                .padding(12)
                                .background(Color.red.opacity(0.1))
                                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                            }
                        }
                    }
                }

                // Heavy Resource Consumers
                VStack(alignment: .leading, spacing: 10) {
                    Text("HEAVY RESOURCE CONSUMERS (>15% CPU or >10% RAM)")
                        .font(STT.monoXs)
                        .tracking(0.8)
                        .foregroundStyle(STT.amber)

                    if heavyProcesses.isEmpty {
                        STTCard {
                            Text("No heavy resource consumers right now.")
                                .font(STT.mono)
                                .foregroundStyle(STT.zinc500)
                        }
                    } else {
                        STTCard(padding: 0) {
                            ForEach(heavyProcesses) { p in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name)
                                            .font(STT.mono)
                                            .foregroundStyle(STT.zinc100)
                                        Text(verbatim: "PID \(Formatters.digits(p.pid)) · \(p.command)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(STT.zinc500)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    HStack(spacing: 12) {
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text(String(format: "%.1f%% CPU", p.cpu))
                                                .font(STT.mono)
                                                .foregroundStyle(p.cpu > 30 ? STT.red : STT.amber)
                                            Text("\(Formatters.bytes(p.rssBytes)) RAM")
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.violet)
                                        }
                                        STTButton(title: "End Task", symbol: "xmark.circle", kind: .destructive) {
                                            Task { await terminateProcess(p) }
                                        }
                                    }
                                }
                                .padding(12)
                                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Footer Status Bar

    private var statusBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                StatusDot(status: "running")
                Text("\(snapshot.totalProcessesCount) Total Processes")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc300)
            }

            Text("·")
                .foregroundStyle(STT.zinc700)

            HStack(spacing: 4) {
                Text("CPU:")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text(String(format: "%.1f%%", snapshot.totalCpu))
                    .font(STT.monoXs)
                    .foregroundStyle(snapshot.totalCpu > 70 ? STT.red : app.accent)
            }

            HStack(spacing: 4) {
                Text("RAM:")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text(String(format: "%.1f%%", snapshot.totalRamPercent))
                    .font(STT.monoXs)
                    .foregroundStyle(STT.violet)
            }

            Spacer()

            if snapshot.zombieCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(STT.red)
                    Text("\(snapshot.zombieCount) Zombie\(snapshot.zombieCount == 1 ? "" : "s")")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.red)
                }
            }

            Text("Updated \(Formatters.relative(snapshot.timestamp))")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc600)
        }
        .padding(.horizontal, 16)
        .frame(height: 28)
        .background(STT.sidebar)
        .overlay(alignment: .top) { STT.border.frame(height: 1) }
    }

    // MARK: - Actions & SSH Calls

    private func loadSnapshot(quiet: Bool = false) async {
        if !quiet { loading = true }
        do {
            let snap = try await app.session.fetchTaskManagerSnapshot()
            snapshot = snap
            error = nil
            cpuHistory.append(snap.totalCpu)
            if cpuHistory.count > 30 { cpuHistory.removeFirst() }
        } catch {
            if !quiet { self.error = error.localizedDescription }
        }
        loading = false
    }

    private func terminateProcess(_ proc: ServerProcess) async {
        busyActionPID = proc.pid
        defer { busyActionPID = nil }
        do {
            if proc.isZombie {
                _ = try await app.session.killZombieProcess(pid: proc.pid, ppid: proc.ppid)
                app.showToast("Killed Zombie process (PID \(proc.pid))")
                app.log("Kill Zombie PID \(proc.pid) (PPID \(proc.ppid))", status: .success)
            } else {
                _ = try await app.session.killProcess(pid: proc.pid, signal: "9")
                app.showToast("Terminated process \(proc.name) (PID \(proc.pid))")
                app.log("Kill Process \(proc.name) PID \(proc.pid)", status: .success)
            }
            await loadSnapshot()
        } catch {
            app.showToast("Failed to kill process: \(error.localizedDescription)", isError: true)
        }
    }

    private func batchKillAllZombies() async {
        let zombies = zombieProcesses
        guard !zombies.isEmpty else { return }
        do {
            _ = try await app.session.batchKillZombies(zombies: zombies)
            app.showToast("Batch killed \(zombies.count) zombie process\(zombies.count == 1 ? "" : "es")")
            app.log("Batch Kill \(zombies.count) Zombies", status: .success)
            await loadSnapshot()
        } catch {
            app.showToast("Zombie cleanup error: \(error.localizedDescription)", isError: true)
        }
    }
}
