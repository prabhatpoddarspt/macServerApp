import SwiftUI

struct PM2View: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var terminalJobs: TerminalJobCenter
    @StateObject private var logs = LogStreamController()
    @State private var processes: [PM2Process] = []
    @State private var error: String?
    @State private var loading = true
    @State private var backgroundSyncing = false
    @State private var loadGeneration = 0
    @State private var activeLoadTask: Task<Void, Never>?
    @State private var busyOps: Set<String> = []
    @State private var logSource = ""
    @State private var logMode = "all" // "all", "err", "out"
    @State private var showLogs = false
    @State private var showClean = false
    @State private var disk = PM2DiskUsage()
    @State private var loadingDisk = false
    @State private var pendingDelete: PM2Process?
    @State private var showStopAllAlert = false
    @State private var cleaning = false
    @State private var searchQuery = ""
    @State private var filter: PM2Filter = .all
    @State private var debugTarget: String?
    @State private var scaleTarget: PM2Process?
    @State private var scaleInstancesStr = "1"
    @State private var maxMemTarget: PM2Process?
    @State private var maxMemLimitStr = "500M"
    @State private var branchTarget: PM2Process?
    @State private var availableBranches: [String] = []
    @State private var currentBranchName: String = ""
    @State private var loadingBranches: Bool = false
    @State private var branchError: String? = nil
    @State private var branchFilterQuery: String = ""
    @State private var switchingBranch: String? = nil

    enum PM2Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case online = "Online"
        case stopped = "Stopped"
        var id: String { rawValue }
    }

    private var filteredProcesses: [PM2Process] {
        processes.filter { p in
            let matchesSearch = searchQuery.isEmpty || p.name.lowercased().contains(searchQuery.lowercased()) || "\(p.id)".contains(searchQuery)
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .online: matchesFilter = p.status == "online"
            case .stopped: matchesFilter = p.status != "online"
            }
            return matchesSearch && matchesFilter
        }
    }

    private var crashLoopingProcesses: [PM2Process] {
        processes.filter { $0.isRestartingLoop || $0.status == "errored" }
    }

    private var totalCpu: Double {
        processes.reduce(0) { $0 + $1.cpu }
    }

    private var totalMemory: Int {
        processes.reduce(0) { $0 + $1.memory }
    }

    private var totalStorageBytes: Int64 {
        var seenCwds = Set<String>()
        var total: Int64 = 0
        for p in processes {
            let key = p.cwd.isEmpty ? p.name : p.cwd
            if seenCwds.insert(key).inserted {
                total += max(0, p.storageBytes - p.logBytes)
            }
            total += p.logBytes
        }
        return total
    }

    private var totalRestarts: Int {
        processes.reduce(0) { $0 + $1.restarts }
    }

    private var onlineCount: Int {
        processes.filter { $0.status == "online" }.count
    }

    private var logSources: [LogSource] {
        var items = [LogSource(id: "", label: "All processes")]
            + processes.map { LogSource(id: $0.name, label: $0.name) }
        if !logSource.isEmpty && !items.contains(where: { $0.id == logSource }) {
            items.append(LogSource(id: logSource, label: logSource))
        }
        return items
    }

    private func isBusy(_ key: String) -> Bool {
        busyOps.contains(key)
    }

    private func setBusy(_ key: String, _ busy: Bool) {
        if busy {
            busyOps.insert(key)
        } else {
            busyOps.remove(key)
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                PageHeader(
                    title: "PM2 Process Manager",
                    subtitle: "\(onlineCount) of \(processes.count) processes online",
                    actions: AnyView(
                        HStack(spacing: 8) {
                            STTButton(title: "Save PM2", symbol: "tray.and.arrow.down", kind: .outline) {
                                Task { await savePM2State() }
                            }
                            STTButton(title: "Resurrect", symbol: "arrow.clockwise.icloud", kind: .outline) {
                                Task { await resurrectPM2State() }
                            }
                            .help("Restore PM2 processes from saved dump (pm2 resurrect)")
                            STTButton(title: loadingDisk ? "Junk…" : "Junk \(Formatters.bytes(disk.junkBytes))", symbol: "trash", kind: .outline) {
                                showClean = true
                                Task { await loadDisk() }
                            }
                            STTButton(title: "Bench", symbol: "speedometer", kind: .outline) {
                                app.openBenchmark()
                            }
                            STTButton(title: "Logs", symbol: "doc.text", kind: .outline) {
                                openLogs(logSource)
                            }
                            if backgroundSyncing && !loading {
                                SyncingPill()
                            }
                            STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loading) {
                                triggerLoad()
                            }
                        }
                    )
                )
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        crashLoopBanner

                        deploymentQueueBanner

                        statsOverviewGrid

                        toolbar

                        if let error { ErrorBanner(text: error) { Task { await load() } } }

                        table
                    }
                    .padding(24)
                }
            }

            if showLogs {
                STTModal(
                    title: "PM2 logs",
                    subtitle: logSource.isEmpty ? "All processes" : logSource,
                    width: 920,
                    height: 580,
                    onClose: { showLogs = false }
                ) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Stream Mode:").font(STT.monoXs).foregroundStyle(STT.zinc400)
                            Button("All Logs") {
                                logMode = "all"
                                logs.start(session: app.session, command: app.session.pm2LogsCommand(target: logSource.isEmpty ? nil : logSource, mode: "all"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(logMode == "all" ? STT.cyan : STT.zinc400)

                            Button("Error Only (--err)") {
                                logMode = "err"
                                logs.start(session: app.session, command: app.session.pm2LogsCommand(target: logSource.isEmpty ? nil : logSource, mode: "err"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(logMode == "err" ? STT.cyan : STT.zinc400)

                            Button("Output Only (--out)") {
                                logMode = "out"
                                logs.start(session: app.session, command: app.session.pm2LogsCommand(target: logSource.isEmpty ? nil : logSource, mode: "out"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(logMode == "out" ? STT.cyan : STT.zinc400)
                            Spacer()
                        }
                        .padding(.horizontal, 4)

                        LiveLogPane(
                            controller: logs,
                            sources: logSources,
                            selected: $logSource,
                            allowsEmptySelection: true,
                            emptyHint: "All PM2 processes"
                        ) { source in
                            logs.start(session: app.session, command: app.session.pm2LogsCommand(target: source.isEmpty ? nil : source, mode: logMode))
                        }
                    }
                    .padding(12)
                }
                .zIndex(20)
            }

            if showClean {
                STTModal(
                    title: "Clean PM2 junk",
                    subtitle: disk.home.isEmpty ? "pm2 flush" : disk.home,
                    width: 560,
                    height: 400,
                    onClose: { showClean = false }
                ) {
                    PM2CleanForm(
                        disk: disk,
                        loading: loadingDisk,
                        cleaning: cleaning,
                        onCancel: { showClean = false },
                        onConfirm: {
                            Task { await cleanPM2() }
                        }
                    )
                    .padding(16)
                }
                .zIndex(20)
            }

            if let p = scaleTarget {
                STTModal(
                    title: "Scale PM2 Process",
                    subtitle: p.name,
                    width: 440,
                    height: 240,
                    onClose: { scaleTarget = nil }
                ) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Scale process instances for zero-downtime cluster mode load balancing.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        STTField(label: "Target Instances:", text: $scaleInstancesStr, placeholder: "e.g. 4, +1, -1, max")
                        HStack(spacing: 8) {
                            Spacer()
                            STTButton(title: "Cancel", kind: .ghost) { scaleTarget = nil }
                            STTButton(title: "Apply Scale", kind: .primary) {
                                let targetName = p.name
                                let inst = scaleInstancesStr
                                scaleTarget = nil
                                Task { await scaleProcess(targetName, inst) }
                            }
                        }
                    }
                    .padding(16)
                }
                .zIndex(20)
            }

            if let p = maxMemTarget {
                STTModal(
                    title: "Max Memory Auto-Restart Limit",
                    subtitle: p.name,
                    width: 440,
                    height: 260,
                    onClose: { maxMemTarget = nil }
                ) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("PM2 will automatically restart this process if memory consumption exceeds this threshold.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        STTField(label: "Memory Limit:", text: $maxMemLimitStr, placeholder: "e.g. 500M, 1G, 2G")
                        HStack(spacing: 6) {
                            ForEach(["250M", "500M", "1G", "2G"], id: \.self) { preset in
                                Button {
                                    maxMemLimitStr = preset
                                } label: {
                                    Text(preset)
                                        .font(STT.monoXs)
                                        .foregroundStyle(maxMemLimitStr == preset ? STT.cyan : STT.zinc400)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(STT.zinc800)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 8) {
                            Spacer()
                            STTButton(title: "Cancel", kind: .ghost) { maxMemTarget = nil }
                            STTButton(title: "Set Limit", kind: .primary) {
                                let targetName = p.name
                                let limit = maxMemLimitStr
                                maxMemTarget = nil
                                Task { await setMaxMemProcess(targetName, limit) }
                            }
                        }
                    }
                    .padding(16)
                }
                .zIndex(20)
            }

            if let p = branchTarget {
                STTModal(
                    title: "Switch Git Branch",
                    subtitle: "\(p.name) • \(p.cwd.isEmpty ? app.projectsRoot : p.cwd)",
                    width: 480,
                    height: 440,
                    onClose: { branchTarget = nil }
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.branch")
                                    .foregroundStyle(STT.cyan)
                                Text("Current:")
                                    .foregroundStyle(STT.zinc400)
                                Text(currentBranchName.isEmpty ? "unknown" : currentBranchName)
                                    .foregroundStyle(STT.emerald)
                                    .fontWeight(.semibold)
                            }
                            .font(STT.monoXs)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 4))

                            Spacer()

                            STTButton(title: "Fetch & Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loadingBranches) {
                                Task { await loadBranchesFor(p) }
                            }
                        }

                        STTSearchField(text: $branchFilterQuery, placeholder: "Filter branches…", width: 220)

                        if let branchError {
                            ErrorBanner(text: branchError) {
                                Task { await loadBranchesFor(p) }
                            }
                        }

                        if loadingBranches && availableBranches.isEmpty {
                            VStack(spacing: 8) {
                                ProgressView().controlSize(.regular)
                                Text("Fetching latest branches from remote (git fetch --prune)…")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if availableBranches.isEmpty && !loadingBranches {
                            VStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(STT.amber)
                                Text("No git branches found in this directory")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            let filtered = availableBranches.filter {
                                branchFilterQuery.isEmpty || $0.lowercased().contains(branchFilterQuery.lowercased())
                            }
                            ScrollView {
                                VStack(spacing: 4) {
                                    ForEach(filtered, id: \.self) { branch in
                                        let isCurrent = branch == currentBranchName
                                        let isSwitching = switchingBranch == branch

                                        HStack(spacing: 8) {
                                            Image(systemName: "arrow.triangle.branch")
                                                .font(.system(size: 11))
                                                .foregroundStyle(isCurrent ? STT.emerald : STT.cyan)

                                            Text(branch)
                                                .font(STT.mono)
                                                .foregroundStyle(isCurrent ? STT.emerald : STT.zinc100)
                                                .lineLimit(1)

                                            Spacer()

                                            if isCurrent {
                                                Badge(text: "active", kind: .success)
                                            } else {
                                                Button {
                                                    Task { await performSwitchBranch(to: branch, for: p) }
                                                } label: {
                                                    if isSwitching {
                                                        ProgressView().controlSize(.mini)
                                                            .frame(width: 54, height: 22)
                                                    } else {
                                                        Text("Switch")
                                                            .font(.system(size: 11, weight: .medium))
                                                            .foregroundStyle(STT.zinc200)
                                                            .padding(.horizontal, 10)
                                                            .padding(.vertical, 3)
                                                            .background(STT.zinc800)
                                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(switchingBranch != nil)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(isCurrent ? STT.emerald.opacity(0.08) : STT.zinc900.opacity(0.4))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                            }
                            .frame(maxHeight: .infinity)
                        }
                    }
                    .padding(16)
                }
                .zIndex(20)
            }
        }
        .sheet(item: Binding(get: { debugTarget.map { IdentifiableString(value: $0) } }, set: { debugTarget = $0?.value })) { target in
            ContainerDebuggerSheet(containerId: target.value, type: "pm2") {
                Task { await act(target.value, "restart") }
            }
        }
        .task { await load() }
        .onDisappear { activeLoadTask?.cancel() }
        .alert("Delete PM2 process?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let p = pendingDelete {
                    Task { await act(p.name, "delete") }
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            if let p = pendingDelete {
                Text("Removes \(p.name) from PM2. The project files stay on disk.")
            }
        }
        .alert("Stop all PM2 processes?", isPresented: $showStopAllAlert) {
            Button("Stop All", role: .destructive) {
                Task { await act("all", "stop") }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will stop all running PM2 processes on the server.")
        }
        .onChange(of: terminalJobs.runningCount) { oldCount, newCount in
            if newCount < oldCount {
                Task { await load() }
            }
        }
    }

    private var deploymentQueueBanner: some View {
        let running = terminalJobs.runningJobs.filter { $0.kind == "deploy" || $0.pm2Target != nil }
        let queued = terminalJobs.queuedJobs.filter { $0.kind == "deploy" || $0.pm2Target != nil }

        guard !running.isEmpty || !queued.isEmpty else { return AnyView(EmptyView()) }

        return AnyView(
            HStack(spacing: 12) {
                // Running task indicator
                if let active = running.first {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(STT.cyan)

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text("DEPLOYING")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(STT.cyan.opacity(0.18))
                                    .foregroundStyle(STT.cyan)
                                    .clipShape(RoundedRectangle(cornerRadius: 3))

                                Text(active.project)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(STT.zinc100)
                            }
                            Text(active.logs.lines.isEmpty ? "Building & installing…" : "\(active.logs.lines.count) log lines")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc400)
                        }

                        Button {
                            terminalJobs.restore(active)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "terminal.fill")
                                Text("View")
                            }
                            .font(STT.monoXs)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(STT.zinc800)
                            .foregroundStyle(STT.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help("View live deploy terminal")
                    }
                }

                if !running.isEmpty && !queued.isEmpty {
                    STT.border.frame(width: 1, height: 24)
                }

                // Queued tasks indicator
                if !queued.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(STT.amber)

                        Text("QUEUE (\(queued.count)):")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.amber)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(queued.enumerated()), id: \.element.id) { idx, qJob in
                                    HStack(spacing: 4) {
                                        Text("#\(idx + 1) \(qJob.project)")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc200)

                                        Button {
                                            terminalJobs.dismiss(qJob)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundStyle(STT.zinc500)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Remove \(qJob.project) from queue")
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(STT.zinc800)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.amber.opacity(0.3), lineWidth: 1))
                                }
                            }
                        }

                        Button {
                            terminalJobs.clearQueue()
                        } label: {
                            Text("Clear Queue")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                        }
                        .buttonStyle(.plain)
                        .help("Cancel all queued deployments")
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(red: 20 / 255, green: 20 / 255, blue: 26 / 255))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(!queued.isEmpty ? STT.amber.opacity(0.35) : STT.cyan.opacity(0.35), lineWidth: 1)
            )
        )
    }

    private var crashLoopBanner: some View {
        guard !crashLoopingProcesses.isEmpty else { return AnyView(EmptyView()) }
        return AnyView(
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(STT.amber)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(crashLoopingProcesses.count) PM2 process\(crashLoopingProcesses.count > 1 ? "es" : "") errored or in crash loop")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                    Text(crashLoopingProcesses.map(\.name).joined(separator: ", "))
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .lineLimit(1)
                }
                Spacer()
                if let first = crashLoopingProcesses.first {
                    STTButton(title: "Debug", symbol: "ladybug", kind: .outline) {
                        debugTarget = first.name
                    }
                    STTButton(title: "Error Logs", symbol: "doc.text", kind: .ghost) {
                        openLogs(first.name, mode: "err")
                    }
                }
            }
            .padding(12)
            .background(STT.amber.opacity(0.12))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.3), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        )
    }

    private var statsOverviewGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
            STTStatCard(
                title: "Online Processes",
                value: "\(onlineCount) / \(processes.count)",
                symbol: "bolt.fill",
                subtitle: onlineCount == processes.count ? "All active" : "\(processes.count - onlineCount) offline",
                accentColor: onlineCount > 0 ? STT.emerald : STT.zinc400
            )
            STTStatCard(
                title: "Total CPU Load",
                value: String(format: "%.1f%%", totalCpu),
                symbol: "cpu",
                subtitle: "PM2 load",
                accentColor: totalCpu > 50 ? STT.amber : STT.cyan
            )
            STTStatCard(
                title: "Total RAM Usage",
                value: "\(totalMemory) MB",
                symbol: "memorychip",
                subtitle: "Consumed",
                accentColor: STT.cyan
            )
            STTStatCard(
                title: "Total Storage",
                value: totalStorageBytes > 0 ? Formatters.bytes(totalStorageBytes) : "—",
                symbol: "internaldrive.fill",
                subtitle: "Project + log disk",
                accentColor: STT.violet
            )
            STTStatCard(
                title: "Total Restarts",
                value: "\(totalRestarts)",
                symbol: "arrow.clockwise",
                subtitle: totalRestarts > 0 ? "Lifetime restarts" : "Stable",
                accentColor: totalRestarts > 5 ? STT.amber : STT.zinc400
            )
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            STTSearchField(text: $searchQuery, placeholder: "Filter processes…", width: 220)

            HStack(spacing: 2) {
                ForEach(PM2Filter.allCases) { item in
                    Button {
                        filter = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(filter == item ? STT.cyan : STT.zinc500)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(filter == item ? STT.zinc800 : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Spacer()

            HStack(spacing: 6) {
                STTButton(title: "Start All", symbol: "play.fill", kind: .ghost) {
                    Task { await act("all", "start") }
                }
                STTButton(title: "Reload All", symbol: "arrow.triangle.2.circlepath", kind: .ghost) {
                    Task { await act("all", "reload") }
                }
                STTButton(title: "Restart All", symbol: "arrow.clockwise", kind: .ghost) {
                    Task { await act("all", "restart") }
                }
                STTButton(title: "Stop All", symbol: "stop.fill", kind: .ghost) {
                    showStopAllAlert = true
                }
                STTButton(title: "Resurrect", symbol: "arrow.clockwise.icloud", kind: .ghost) {
                    Task { await resurrectPM2State() }
                }
                .help("Restore PM2 processes from saved dump (pm2 resurrect)")
            }
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            headerRow
            if !loading && filteredProcesses.isEmpty && error == nil {
                VStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 24))
                        .foregroundStyle(STT.zinc600)
                    Text(searchQuery.isEmpty ? "No PM2 processes found" : "No processes match “\(searchQuery)”")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc500)
                }
                .frame(maxWidth: .infinity)
                .padding(36)
            }
            ForEach(filteredProcesses) { p in
                HStack(spacing: 0) {
                    cell("#\(p.id)", STT.zinc500, 50)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(p.name)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(STT.zinc100)
                                .lineLimit(1)
                            if p.execMode == "cluster" || p.instances > 1 {
                                Badge(text: "\(p.instances)x cluster", kind: .info)
                            }
                            if !p.maxMemoryRestart.isEmpty {
                                Badge(text: "max \(p.maxMemoryRestart)", kind: .outline)
                            }
                        }
                        if !p.cwd.isEmpty {
                            Button {
                                openProjectFor(p)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 9))
                                    Text(p.cwd)
                                        .font(STT.monoXs)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(STT.zinc500)
                            }
                            .buttonStyle(.plain)
                            .help("Open project at \(p.cwd)")
                        }
                    }
                    .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

                    // Branch
                    HStack(spacing: 4) {
                        Button {
                            openBranchSwitcher(p)
                        } label: {
                            HStack(spacing: 4) {
                                let displayBranch = (p.branch.isEmpty || p.branch == "HEAD" || p.branch == "origin" || p.branch.hasPrefix("(HEAD")) ? "branch" : p.branch
                                let isPlaceholder = displayBranch == "branch"
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(isPlaceholder ? STT.zinc500 : STT.cyan)
                                Text(displayBranch)
                                    .font(STT.monoXs)
                                    .foregroundStyle(isPlaceholder ? STT.zinc500 : STT.zinc200)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(STT.zinc500)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(STT.zinc800.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Git branch: \((p.branch.isEmpty || p.branch == "HEAD" || p.branch == "origin") ? "Click to fetch" : p.branch). Click to switch branch.")
                    }
                    .frame(width: 105, alignment: .leading)

                    PM2StatusDotCell(status: p.status).frame(width: 65, alignment: .leading)

                    MiniMetricBar(label: "", value: String(format: "%.1f%%", p.cpu), percentage: p.cpu, tint: STT.cyan)
                        .frame(width: 85, alignment: .leading)
                        .padding(.trailing, 10)

                    MiniMetricBar(label: "", value: "\(p.memory)MB", percentage: min(Double(p.memory) / 10.0, 100.0), tint: STT.emerald)
                        .frame(width: 85, alignment: .leading)
                        .padding(.trailing, 10)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.storageDisplay)
                            .font(STT.monoXs)
                            .foregroundStyle(p.storageBytes > 0 ? STT.zinc200 : STT.zinc600)
                        if p.logBytes > 0 {
                            Text("\(Formatters.bytes(p.logBytes)) logs")
                                .font(.system(size: 8))
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                    .frame(width: 95, alignment: .leading)
                    .help(p.storageTooltip)

                    cell(Formatters.uptime(p.uptime), STT.zinc400, 80)

                    HStack(spacing: 4) {
                        Text("\(p.restarts)")
                            .font(STT.monoXs)
                            .foregroundStyle(p.restarts > 0 ? STT.amber : STT.zinc500)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(p.restarts > 0 ? STT.amber.opacity(0.12) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    .frame(width: 65, alignment: .leading)

                    cell(p.port.isEmpty ? "—" : p.port, p.port.isEmpty ? STT.zinc600 : STT.cyan, 65)
                        .help(p.port.isEmpty ? (p.pid > 0 ? "No active port detected" : "Process offline") : "Listening on port \(p.port)")

                    HStack(spacing: 4) {
                        Spacer(minLength: 0)

                        let isDeploying = terminalJobs.isRunning(project: p.name)
                        let isQueued = terminalJobs.isQueued(project: p.name)
                        let isDeployBusy = isDeploying || isQueued
                        let qPos = terminalJobs.queuePosition(project: p.name)

                        // 1. Open project in Projects tab
                        iconBtn("folder", isBusy("\(p.name)-open"), help: "Open project in Projects tab") {
                            openProjectFor(p)
                        }

                        // 2. Deploy project
                        if isDeploying {
                            iconBtn(
                                "bolt.fill",
                                true,
                                disabled: true,
                                help: "Deploying \(p.name)..."
                            ) {}
                        } else if isQueued {
                            Button {
                                if let pos = qPos {
                                    app.showToast("\(p.name) is #\(pos) in deployment queue")
                                }
                            } label: {
                                HStack(spacing: 2) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 9, weight: .bold))
                                    if let pos = qPos {
                                        Text("#\(pos)")
                                            .font(STT.monoXs)
                                            .fontWeight(.bold)
                                    }
                                }
                                .frame(height: 22)
                                .padding(.horizontal, 4)
                                .background(STT.amber.opacity(0.18))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.amber.opacity(0.4), lineWidth: 1))
                                .foregroundStyle(STT.amber)
                            }
                            .buttonStyle(.plain)
                            .help("Queued \(qPos.map { "(#\($0))" } ?? "") - Waiting for previous deployment to finish")
                        } else {
                            iconBtn(
                                "bolt.fill",
                                false,
                                disabled: false,
                                help: terminalJobs.hasRunning ? "Queue deployment for \(p.name)" : "Deploy project"
                            ) {
                                deployPM2Process(p)
                            }
                        }

                        // 3. Logs
                        iconBtn("doc.text", false, help: "Open logs") {
                            openLogs(p.name)
                        }

                        // 4. Restart
                        iconBtn(
                            "arrow.clockwise",
                            isBusy("\(p.name)-restart"),
                            disabled: isDeployBusy || isBusy("\(p.name)-restart"),
                            help: isDeployBusy ? "Cannot restart while deployment is in progress/queued" : "Restart process"
                        ) {
                            Task { await act(p.name, "restart") }
                        }

                        // 5. Stop or Start
                        if p.status != "online" {
                            iconBtn(
                                "play.fill",
                                isBusy("\(p.name)-start"),
                                disabled: isDeployBusy || isBusy("\(p.name)-start"),
                                help: isDeployBusy ? "Cannot start while deployment is in progress/queued" : "Start process"
                            ) {
                                Task { await act(p.name, "start") }
                            }
                        } else {
                            iconBtn(
                                "stop.fill",
                                isBusy("\(p.name)-stop"),
                                disabled: isDeployBusy || isBusy("\(p.name)-stop"),
                                help: isDeployBusy ? "Cannot stop while deployment is in progress/queued" : "Stop process"
                            ) {
                                Task { await act(p.name, "stop") }
                            }
                        }

                        // 6. More features menu replacing delete
                        pm2RowMenu(p)
                            .disabled(isDeployBusy)
                    }
                    .frame(width: 176, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            }
        }
        .frame(maxWidth: .infinity)
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Text("ID").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 50, alignment: .leading)
            Text("Name & Path").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
            Text("Branch").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 100, alignment: .leading)
            Text("Status").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 65, alignment: .leading)
            Text("CPU").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
            Text("RAM").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
            Text("Storage").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
            Text("Uptime").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 80, alignment: .leading)
            Text("Restarts").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 65, alignment: .leading)
            Text("Port").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 65, alignment: .leading)
            Text("Actions").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 176, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(STT.zinc900.opacity(0.6))
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private func cell(_ text: String, _ color: Color, _ width: CGFloat, align: Alignment = .leading) -> some View {
        Text(text).font(STT.mono).foregroundStyle(color).frame(width: width, alignment: align).lineLimit(1)
    }

    private func openProjectFor(_ p: PM2Process) {
        let path = p.cwd.isEmpty ? "\(app.projectsRoot)/\(p.name)" : p.cwd
        setBusy("\(p.name)-open", true)
        Task {
            defer { setBusy("\(p.name)-open", false) }
            let entry = (try? await app.session.inspectProject(path: path)) ?? ProjectEntry(
                id: p.name,
                name: p.name,
                kind: "project",
                type: "pm2",
                path: path,
                relativePath: p.name,
                branch: p.branch.isEmpty ? nil : p.branch,
                remote: nil,
                status: p.status,
                childCount: 0,
                stack: "node",
                pm2Target: p.name
            )
            await MainActor.run {
                app.openProject(id: entry.id, entry: entry, returnPage: .pm2)
            }
        }
    }

    private func openBranchSwitcher(_ p: PM2Process) {
        branchTarget = p
        let clean = (p.branch == "HEAD" || p.branch == "origin" || p.branch.hasPrefix("(HEAD")) ? "" : p.branch
        currentBranchName = clean
        availableBranches = clean.isEmpty ? [] : [clean]
        branchError = nil
        branchFilterQuery = ""
        Task {
            await loadBranchesFor(p)
        }
    }

    private func loadBranchesFor(_ p: PM2Process) async {
        let path = p.cwd.isEmpty ? "\(app.projectsRoot)/\(p.name)" : p.cwd
        loadingBranches = true
        branchError = nil
        defer { loadingBranches = false }
        do {
            let res = try await app.session.fetchGitBranches(path: path)
            currentBranchName = res.current
            availableBranches = res.branches
            if let idx = processes.firstIndex(where: { $0.id == p.id }) {
                processes[idx].branch = res.current
            }
        } catch {
            branchError = error.localizedDescription
        }
    }

    private func performSwitchBranch(to branch: String, for p: PM2Process) async {
        let path = p.cwd.isEmpty ? "\(app.projectsRoot)/\(p.name)" : p.cwd
        switchingBranch = branch
        defer { switchingBranch = nil }
        do {
            _ = try await app.session.switchGitBranch(path: path, branch: branch)
            currentBranchName = branch
            if let idx = processes.firstIndex(where: { $0.id == p.id }) {
                processes[idx].branch = branch
            }
            app.log("Git switched branch to \(branch) for \(p.name)")
            app.showToast("Switched to branch \(branch)")
            branchTarget = nil
            await load()
        } catch {
            app.log("Git switch branch failed: \(error.localizedDescription)", status: .failure)
            app.showToast("Failed to switch branch: \(error.localizedDescription)", isError: true)
            branchError = error.localizedDescription
        }
    }

    private func deployPM2Process(_ p: PM2Process) {
        if terminalJobs.isBusy(project: p.name) {
            if terminalJobs.isQueued(project: p.name) {
                if let pos = terminalJobs.queuePosition(project: p.name) {
                    app.showToast("\(p.name) is already #\(pos) in queue")
                }
            } else {
                app.showToast("Deployment for \(p.name) is already running")
            }
            return
        }
        let path = p.cwd.isEmpty ? "\(app.projectsRoot)/\(p.name)" : p.cwd
        let cmd = app.session.deployCommand(
            path: path,
            stack: "node",
            pm2Target: p.name,
            githubToken: app.githubToken
        )
        let job = terminalJobs.start(
            session: app.session,
            title: "Deploy \(p.name)",
            project: p.name,
            projectPath: path,
            pm2Target: p.name,
            kind: "deploy",
            command: cmd
        )
        if job.isQueued {
            if let pos = terminalJobs.queuePosition(project: p.name) {
                app.showToast("Deploy \(p.name) queued (#\(pos))")
            } else {
                app.showToast("Deploy \(p.name) added to queue")
            }
        } else {
            app.showToast("Deploying \(p.name)...")
        }
    }

    private func pm2RowMenu(_ p: PM2Process) -> some View {
        Menu {
            Button {
                Task { await act(p.name, "reload") }
            } label: {
                Label("Reload (Zero-downtime)", systemImage: "arrow.triangle.2.circlepath")
            }

            Button {
                scaleTarget = p
                scaleInstancesStr = "\(p.instances)"
            } label: {
                Label("Scale Instances (\(p.instances)x)", systemImage: "plus.forwardslash.minus")
            }

            Button {
                maxMemTarget = p
                maxMemLimitStr = p.maxMemoryRestart.isEmpty ? "500M" : p.maxMemoryRestart
            } label: {
                Label("Set Memory Limit", systemImage: "memorychip")
            }

            Button {
                app.openBenchmark(target: p.name)
            } label: {
                Label("Benchmark HTTP", systemImage: "speedometer")
            }

            if p.isRestartingLoop || p.status != "online" {
                Button {
                    debugTarget = p.name
                } label: {
                    Label("Debug Crashes", systemImage: "ladybug")
                }
            }

            Divider()

            Button(role: .destructive) {
                pendingDelete = p
            } label: {
                Label("Delete Process", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 22)
                .background(STT.zinc800.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(STT.zinc300)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24, height: 22)
        .help("More actions")
    }

    private func iconBtn(
        _ symbol: String,
        _ loading: Bool,
        disabled: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if loading { ProgressView().controlSize(.mini) }
                else { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
            }
            .frame(width: 24, height: 22)
            .background(STT.zinc800.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(symbol == "trash" ? STT.red.opacity(0.85) : STT.zinc300)
        }
        .buttonStyle(.plain)
        .disabled(disabled || loading)
        .help(help ?? "")
    }

    private func openLogs(_ source: String, mode: String = "all") {
        logSource = source
        logMode = mode
        logs.clear()
        showLogs = true
    }

    private func scaleProcess(_ target: String, _ instances: String) async {
        let key = "\(target)-scale"
        setBusy(key, true)
        defer { setBusy(key, false) }
        do {
            _ = try await app.session.pm2Scale(target: target, instances: instances)
            app.log("PM2 scale \(target) \(instances)")
            app.showToast("Scaled \(target) to \(instances) instances")
            await load()
        } catch {
            app.log("PM2 scale \(target)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func setMaxMemProcess(_ target: String, _ limit: String) async {
        let key = "\(target)-maxmem"
        setBusy(key, true)
        defer { setBusy(key, false) }
        do {
            _ = try await app.session.pm2SetMaxMemory(target: target, limit: limit)
            app.log("PM2 max memory limit \(target) \(limit)")
            app.showToast("Set \(target) max memory limit to \(limit)")
            await load()
        } catch {
            app.log("PM2 max memory limit \(target)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func triggerLoad() {
        activeLoadTask?.cancel()
        activeLoadTask = Task { await load() }
    }

    private func load() async {
        loadGeneration += 1
        let gen = loadGeneration

        if processes.isEmpty && !app.cachedPM2Processes.isEmpty {
            processes = app.cachedPM2Processes
            if app.cachedPM2Disk.totalBytes > 0 || app.cachedPM2Disk.junkBytes > 0 {
                disk = app.cachedPM2Disk
            }
            loading = false
        } else {
            loading = processes.isEmpty
        }

        backgroundSyncing = true
        defer {
            if loadGeneration == gen {
                loading = false
                backgroundSyncing = false
            }
        }

        do {
            let fastList = try await app.session.fetchPM2Fast()
            guard !Task.isCancelled, loadGeneration == gen else { return }

            let mergedList = app.mergeCachedPM2(fastList)
            processes = mergedList
            error = nil
            loading = false

            let uniqueCwds = Array(Set(mergedList.map(\.cwd).filter { !$0.isEmpty }))
            let session = app.session

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let meta = await session.fetchPM2QuickMetadata()
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        for i in processes.indices {
                            let p = processes[i]
                            if let m = meta.byId[p.id] ?? meta.byName[p.name] {
                                if !m.branch.isEmpty { processes[i].branch = m.branch }
                                if !m.port.isEmpty { processes[i].port = m.port }
                                let oldLog = processes[i].logBytes
                                processes[i].logBytes = m.logBytes
                                if processes[i].storageBytes > 0 {
                                    let dirOnly = max(0, processes[i].storageBytes - oldLog)
                                    processes[i].storageBytes = dirOnly + m.logBytes
                                } else if m.logBytes > 0 {
                                    processes[i].storageBytes = m.logBytes
                                }
                            }
                        }
                        app.cachedPM2Processes = processes
                    }
                }

                group.addTask {
                    let storage = await session.fetchPM2Storage(cwds: uniqueCwds)
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        for i in processes.indices {
                            let cwd = processes[i].cwd
                            if let dirBytes = storage[cwd], dirBytes > 0 {
                                processes[i].storageBytes = dirBytes + processes[i].logBytes
                            }
                        }
                        app.cachedPM2Processes = processes
                    }
                }

                group.addTask {
                    await loadDisk()
                }
            }
        } catch {
            guard !Task.isCancelled, loadGeneration == gen else { return }
            self.error = error.localizedDescription
        }
    }

    private func loadDisk() async {
        loadingDisk = true
        defer { loadingDisk = false }
        let fetched = await app.session.fetchPM2DiskUsage()
        disk = fetched
        app.cachedPM2Disk = fetched
    }

    private func savePM2State() async {
        do {
            _ = try await app.session.pm2Save()
            app.log("PM2 save")
            app.showToast("PM2 process list saved (pm2 save)")
        } catch {
            app.log("PM2 save", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func resurrectPM2State() async {
        do {
            _ = try await app.session.pm2Resurrect()
            app.log("PM2 resurrect")
            app.showToast("PM2 processes resurrected (pm2 resurrect)")
            await load()
        } catch {
            app.log("PM2 resurrect", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cleanPM2() async {
        cleaning = true
        defer { cleaning = false }
        do {
            _ = try await app.session.flushPM2Logs()
            app.log("PM2 flush")
            app.showToast("PM2 logs cleaned")
            await loadDisk()
            showClean = false
        } catch {
            app.log("PM2 flush", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func act(_ target: String, _ action: String) async {
        let key = "\(target)-\(action)"
        setBusy(key, true)
        defer { setBusy(key, false) }
        do {
            _ = try await app.session.pm2Action(target: target, action: action)
            app.log("PM2 \(action) \(target)")
            app.showToast("PM2 \(action) successful")
            await load()
        } catch {
            app.log("PM2 \(action) \(target)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }
}


struct DockerView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dockerTasks: DockerTaskCenter
    @EnvironmentObject var terminalJobs: TerminalJobCenter
    @StateObject private var logs = LogStreamController()
    @State private var containers: [DockerContainer] = []
    @State private var images: [DockerImageInfo] = []
    @State private var error: String?
    @State private var loading = true
    @State private var backgroundSyncing = false
    @State private var loadGeneration = 0
    @State private var activeLoadTask: Task<Void, Never>?
    @State private var busy: String?
    @State private var logSource = ""
    @State private var showLogs = false
    @State private var showPull = false
    @State private var showRun = false
    @State private var runImage = ""
    @State private var showPrune = false
    @State private var diskUsage = DockerDiskUsage()
    @State private var loadingDisk = false
    @State private var imageQuery = ""
    @State private var containerQuery = ""
    @State private var inspectTarget: DockerContainer?
    @State private var inspectJSON: String = ""
    @State private var loadingInspect = false
    @State private var copyInspectFeedback = false

    // Category Filter: All, Projects, Utilities
    @State private var categoryFilter: DockerCategoryFilter = .all

    // Container delete alert
    @State private var pendingDeleteContainer: DockerContainer? = nil

    // Git branch switcher for Project containers
    @State private var branchTarget: DockerContainer?
    @State private var availableBranches: [String] = []
    @State private var currentBranchName: String = ""
    @State private var loadingBranches: Bool = false
    @State private var branchError: String? = nil
    @State private var branchFilterQuery: String = ""
    @State private var switchingBranch: String? = nil

    enum DockerSubTab: String, CaseIterable, Identifiable {
        case containers = "Containers"
        case images = "Images"
        case storage = "Storage & Prune"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .containers: return "shippingbox.fill"
            case .images: return "square.stack.3d.up.fill"
            case .storage: return "externaldrive.fill"
            }
        }
    }

    @State private var subTab: DockerSubTab = .containers

    enum DockerCategoryFilter: String, CaseIterable, Identifiable {
        case all = "All Containers"
        case projects = "App Projects"
        case utilities = "Utilities & Databases"
        var id: String { rawValue }
    }

    private var runningCount: Int {
        containers.filter { $0.status == "running" }.count
    }

    private var totalCpu: Double {
        containers.reduce(0) { $0 + $1.cpu }
    }

    private var totalMemoryMB: Int {
        containers.reduce(0) { $0 + $1.memory }
    }

    private var filteredContainers: [DockerContainer] {
        let q = containerQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return containers }
        return containers.filter {
            $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) || $0.image.lowercased().contains(q)
        }
    }

    private var projectContainers: [DockerContainer] {
        filteredContainers.filter { $0.isProject }
    }

    private var utilityContainers: [DockerContainer] {
        filteredContainers.filter { $0.isUtility }
    }

    private var logSources: [LogSource] {
        var items = [LogSource(id: "", label: "Select a container")]
            + containers.map { LogSource(id: $0.id, label: $0.name.isEmpty ? $0.id : $0.name) }
        if !logSource.isEmpty && !items.contains(where: { $0.id == logSource }) {
            items.append(LogSource(id: logSource, label: logSource))
        }
        return items
    }

    private var filteredImages: [DockerImageInfo] {
        let q = imageQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return images }
        return images.filter {
            $0.ref.lowercased().contains(q) || $0.imageID.lowercased().contains(q)
        }
    }

    private var headerSubtitle: String {
        if dockerTasks.runningCount == 1 { return "1 task running" }
        if dockerTasks.runningCount > 1 { return "\(dockerTasks.runningCount) tasks running" }
        return "Host containers and images"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                PageHeader(
                    title: "Docker",
                    subtitle: headerSubtitle,
                    actions: AnyView(
                        HStack(spacing: 8) {
                            if subTab == .containers {
                                STTButton(title: "Run Container", symbol: "play.circle", kind: .outline) {
                                    runImage = ""
                                    showRun = true
                                }
                            } else if subTab == .images {
                                STTButton(title: "Pull Image", symbol: "arrow.down.circle", kind: .outline) {
                                    showPull = true
                                }
                            } else {
                                STTButton(
                                    title: diskUsage.junkBytes > 0 ? "Clean Junk (\(Formatters.bytes(diskUsage.junkBytes)))" : "Prune System",
                                    symbol: "trash",
                                    kind: diskUsage.junkBytes > 0 ? .primary : .outline
                                ) {
                                    showPrune = true
                                    Task { await loadDisk() }
                                }
                            }
                            STTButton(title: "Logs", symbol: "doc.text", kind: .outline) {
                                openLogs(logSource)
                            }
                            if backgroundSyncing && !loading {
                                SyncingPill()
                            }
                            STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loading) {
                                triggerLoad()
                            }
                        }
                    )
                )

                subTabBar

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !dockerTasks.jobs.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(dockerTasks.jobs) { job in
                                    DockerJobBanner(
                                        job: job,
                                        onOpen: { dockerTasks.focusedJobID = job.id },
                                        onCancel: { dockerTasks.cancel(job) },
                                        onDismiss: { dockerTasks.dismiss(job) }
                                    )
                                }
                            }
                        }
                        if let error { ErrorBanner(text: error) { Task { await load() } } }

                        switch subTab {
                        case .containers:
                            containersSubView
                        case .images:
                            imagesSubView
                        case .storage:
                            storageSubView
                        }
                    }
                    .padding(24)
                }
            }

            if let target = inspectTarget {
                STTModal(
                    title: "Docker Inspect",
                    subtitle: target.name.isEmpty ? target.id : target.name,
                    width: 860,
                    height: 560,
                    onClose: { inspectTarget = nil }
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        if loadingInspect {
                            ProgressView().controlSize(.small).padding(20)
                        } else {
                            HStack {
                                Spacer()
                                STTButton(
                                    title: copyInspectFeedback ? "Copied!" : "Copy JSON",
                                    symbol: copyInspectFeedback ? "checkmark" : "doc.on.doc",
                                    kind: .ghost,
                                    enabled: !inspectJSON.isEmpty
                                ) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(inspectJSON, forType: .string)
                                    withAnimation(.easeInOut(duration: 0.15)) { copyInspectFeedback = true }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        withAnimation(.easeInOut(duration: 0.15)) { copyInspectFeedback = false }
                                    }
                                }
                            }
                            ScrollView {
                                Text(inspectJSON.isEmpty ? "No inspection data" : inspectJSON)
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc300)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .padding(12)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(12)
                }
                .zIndex(25)
            }

            if showLogs {
                STTModal(
                    title: "Docker logs",
                    subtitle: selectedLogLabel,
                    width: 920,
                    height: 580,
                    onClose: { showLogs = false }
                ) {
                    LiveLogPane(
                        controller: logs,
                        sources: logSources,
                        selected: $logSource,
                        allowsEmptySelection: false,
                        emptyHint: "Select a container to stream live logs"
                    ) { source in
                        logs.start(session: app.session, command: app.session.dockerLogsCommand(id: source))
                    }
                    .padding(12)
                }
                .zIndex(20)
            }

            if showPull {
                STTModal(
                    title: "Pull image",
                    subtitle: "Starts in the background — close anytime",
                    width: 520,
                    height: 460,
                    onClose: { showPull = false }
                ) {
                    DockerPullForm { image in
                        showPull = false
                        _ = dockerTasks.startPull(session: app.session, image: image)
                    }
                    .padding(16)
                }
                .zIndex(20)
            }

            if showRun {
                STTModal(
                    title: "Run image",
                    subtitle: "docker run",
                    width: 560,
                    height: 640,
                    onClose: { showRun = false }
                ) {
                    DockerRunForm(initialImage: runImage) {
                        showRun = false
                        Task { await load() }
                    }
                    .padding(16)
                }
                .zIndex(20)
            }

            if showPrune {
                STTModal(
                    title: "Clean Docker junk",
                    subtitle: diskUsage.junkBytes > 0 ? "\(Formatters.bytes(diskUsage.junkBytes)) reclaimable" : "docker system prune -af",
                    width: 560,
                    height: 480,
                    onClose: { showPrune = false }
                ) {
                    DockerPruneForm(
                        diskUsage: diskUsage,
                        loading: loadingDisk,
                        onCancel: { showPrune = false },
                        onConfirm: {
                            showPrune = false
                            _ = dockerTasks.startPrune(session: app.session)
                        }
                    )
                    .padding(16)
                }
                .zIndex(20)
            }

            if let job = dockerTasks.focusedJob {
                STTModal(
                    title: job.title,
                    subtitle: job.phase == .running ? "Close keeps it running in the background" : job.target,
                    width: 860,
                    height: 560,
                    onClose: { dockerTasks.focusedJobID = nil }
                ) {
                    DockerJobLogPane(job: job, onCancel: { dockerTasks.cancel(job) })
                        .padding(12)
                }
                .zIndex(30)
            }

            if let target = branchTarget {
                STTModal(
                    title: "Switch Git Branch",
                    subtitle: "\(target.name) (\(target.projectPath ?? "\(app.projectsRoot)/\(target.name)"))",
                    width: 520,
                    height: 480,
                    onClose: { branchTarget = nil }
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.branch")
                                    .foregroundStyle(STT.cyan)
                                Text("Current:")
                                    .foregroundStyle(STT.zinc400)
                                Text(currentBranchName.isEmpty ? "unknown" : currentBranchName)
                                    .foregroundStyle(STT.emerald)
                                    .fontWeight(.semibold)
                            }
                            .font(STT.monoXs)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 4))

                            Spacer()

                            STTButton(title: "Fetch & Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loadingBranches) {
                                Task { await loadBranchesFor(target) }
                            }
                        }

                        STTSearchField(text: $branchFilterQuery, placeholder: "Filter branches…", width: 220)

                        if let branchError {
                            ErrorBanner(text: branchError) {
                                Task { await loadBranchesFor(target) }
                            }
                        }

                        if loadingBranches && availableBranches.isEmpty {
                            VStack(spacing: 8) {
                                ProgressView().controlSize(.regular)
                                Text("Fetching latest branches from remote (git fetch --prune)…")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if availableBranches.isEmpty && !loadingBranches {
                            VStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(STT.amber)
                                Text("No git branches found in this directory")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            let filtered = availableBranches.filter {
                                branchFilterQuery.isEmpty || $0.lowercased().contains(branchFilterQuery.lowercased())
                            }
                            ScrollView {
                                VStack(spacing: 4) {
                                    ForEach(filtered, id: \.self) { branch in
                                        let isCurrent = branch == currentBranchName
                                        let isSwitching = switchingBranch == branch

                                        HStack(spacing: 8) {
                                            Image(systemName: "arrow.triangle.branch")
                                                .font(.system(size: 11))
                                                .foregroundStyle(isCurrent ? STT.emerald : STT.cyan)

                                            Text(branch)
                                                .font(STT.mono)
                                                .foregroundStyle(isCurrent ? STT.emerald : STT.zinc100)
                                                .lineLimit(1)

                                            Spacer()

                                            if isCurrent {
                                                Badge(text: "active", kind: .success)
                                            } else {
                                                Button {
                                                    Task { await performSwitchBranch(to: branch, for: target) }
                                                } label: {
                                                    if isSwitching {
                                                        ProgressView().controlSize(.mini)
                                                            .frame(width: 54, height: 22)
                                                    } else {
                                                        Text("Switch")
                                                            .font(.system(size: 11, weight: .medium))
                                                            .foregroundStyle(STT.zinc200)
                                                            .padding(.horizontal, 10)
                                                            .padding(.vertical, 3)
                                                            .background(STT.zinc800)
                                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(switchingBranch != nil)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(isCurrent ? STT.emerald.opacity(0.08) : STT.zinc900.opacity(0.4))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                            }
                            .frame(maxHeight: .infinity)
                        }
                    }
                    .padding(16)
                }
                .zIndex(20)
            }
        }
        .task { await load() }
        .onDisappear { activeLoadTask?.cancel() }
        .alert("Delete container?", isPresented: Binding(
            get: { pendingDeleteContainer != nil },
            set: { if !$0 { pendingDeleteContainer = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let c = pendingDeleteContainer {
                    Task { await act(c.id, "rm-force") }
                }
                pendingDeleteContainer = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteContainer = nil }
        } message: {
            if let c = pendingDeleteContainer {
                Text("Removes container '\(c.name)' (\(c.id)). Named Docker volumes and database data will be kept.")
            }
        }
        .onChange(of: dockerTasks.runningCount) { old, new in
            if new < old { Task { await load() } }
        }
        .onChange(of: terminalJobs.runningCount) { old, new in
            if new < old {
                busy = nil
                Task { await load() }
            }
        }
    }

    // MARK: - SubTabBar

    private var subTabBar: some View {
        HStack(spacing: 6) {
            dockerSubTabButton(
                .containers,
                badge: containers.isEmpty ? nil : "\(containers.count)",
                badgeColor: runningCount > 0 ? STT.emerald : nil
            )
            dockerSubTabButton(
                .images,
                badge: images.isEmpty ? nil : "\(images.count)"
            )
            dockerSubTabButton(
                .storage,
                badge: diskUsage.junkBytes > 0 ? Formatters.bytes(diskUsage.junkBytes) : nil,
                badgeColor: diskUsage.junkBytes > 0 ? STT.amber : nil
            )
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(STT.zinc900.opacity(0.4))
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private func dockerSubTabButton(_ tab: DockerSubTab, badge: String? = nil, badgeColor: Color? = nil) -> some View {
        let active = subTab == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                subTab = tab
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.icon)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? app.accent : STT.zinc400)
                Text(tab.rawValue)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? STT.zinc100 : STT.zinc400)

                if let badge {
                    Text(badge)
                        .font(STT.monoXs)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(badgeColor?.opacity(0.18) ?? (active ? app.accent.opacity(0.2) : STT.zinc800))
                        .foregroundStyle(badgeColor ?? (active ? app.accent : STT.zinc400))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(active ? STT.zinc800 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(active ? STT.border : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - SubViews

    private var containersSubView: some View {
        VStack(alignment: .leading, spacing: 16) {
            containerStatsGrid

            containerFilterToolbar

            containersContent
        }
    }

    private var imagesSubView: some View {
        VStack(alignment: .leading, spacing: 16) {
            imageStatsGrid

            imageFilterToolbar

            imageTable
        }
    }

    private var storageSubView: some View {
        VStack(alignment: .leading, spacing: 16) {
            storageStatsGrid

            storageCleanPanel
        }
    }

    // MARK: - Containers Components

    private var totalContainerStorageBytes: Int64 {
        containers.reduce(0) { $0 + ($1.virtualSizeBytes > 0 ? $1.virtualSizeBytes : $1.sizeBytes) }
    }

    private var containerStatsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
            STTStatCard(
                title: "Running Containers",
                value: "\(runningCount) / \(containers.count)",
                symbol: "shippingbox.fill",
                subtitle: runningCount == containers.count ? "All active" : "\(containers.count - runningCount) stopped",
                accentColor: runningCount > 0 ? STT.emerald : STT.zinc400
            )
            STTStatCard(
                title: "Total CPU Load",
                value: String(format: "%.1f%%", totalCpu),
                symbol: "cpu",
                subtitle: "Containers load",
                accentColor: totalCpu > 50 ? STT.amber : STT.cyan
            )
            STTStatCard(
                title: "Total RAM Memory",
                value: "\(totalMemoryMB) MB",
                symbol: "memorychip",
                subtitle: "Container memory",
                accentColor: STT.cyan
            )
            STTStatCard(
                title: "Container Storage",
                value: totalContainerStorageBytes > 0 ? Formatters.bytes(totalContainerStorageBytes) : (diskUsage.rows.first(where: { $0.type.lowercased().contains("container") })?.size ?? "—"),
                symbol: "internaldrive.fill",
                subtitle: "Virtual footprint",
                accentColor: STT.violet
            )
            STTStatCard(
                title: "Workloads Split",
                value: "\(projectContainers.count) Apps • \(utilityContainers.count) Infra",
                symbol: "square.grid.2x2.fill",
                subtitle: "\(containers.count) total workloads",
                accentColor: STT.emerald
            )
        }
    }

    @ViewBuilder
    private var containersContent: some View {
        if containers.isEmpty && !loading {
            emptyContainersCard
        } else if filteredContainers.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24))
                    .foregroundStyle(STT.zinc600)
                Text("No containers match “\(containerQuery)”")
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc400)
            }
            .frame(maxWidth: .infinity)
            .padding(40)
            .background(STT.card)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        } else {
            switch categoryFilter {
            case .all:
                if !projectContainers.isEmpty {
                    appProjectsSection
                }
                if !utilityContainers.isEmpty {
                    utilitiesSection
                }
            case .projects:
                if projectContainers.isEmpty {
                    emptyProjectsCard
                } else {
                    appProjectsSection
                }
            case .utilities:
                if utilityContainers.isEmpty {
                    emptyUtilitiesCard
                } else {
                    utilitiesSection
                }
            }
        }
    }

    private var emptyContainersCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "shippingbox")
                .font(.system(size: 34))
                .foregroundStyle(STT.zinc600)
            Text("No Docker Containers Running")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(STT.zinc200)
            Text("There are currently no active or stopped Docker containers on this server.")
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc500)
            HStack(spacing: 8) {
                STTButton(title: "Run Container", symbol: "play.circle", kind: .primary) {
                    runImage = ""
                    showRun = true
                }
                STTButton(title: "Pull Image", symbol: "arrow.down.circle", kind: .outline) {
                    showPull = true
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
    }

    private var emptyProjectsCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox")
                .font(.system(size: 28))
                .foregroundStyle(STT.zinc600)
            Text("No App Project Containers")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(STT.zinc200)
            Text("Containers created for your web apps and backend services will appear here with PM2-style lifecycle controls.")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    private var emptyUtilitiesCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 28))
                .foregroundStyle(STT.zinc600)
            Text("No Utility or Database Containers")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(STT.zinc200)
            Text("Containers running Redis, MongoDB, PostgreSQL, Nginx, or other infrastructure services will appear here.")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    // MARK: - Images Components

    private var imageStatsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            STTStatCard(
                title: "Local Images",
                value: "\(images.count)",
                symbol: "square.stack.3d.up.fill",
                subtitle: "\(images.filter { !$0.dangling }.count) tagged images",
                accentColor: STT.cyan
            )
            STTStatCard(
                title: "Untagged / Dangling",
                value: "\(images.filter { $0.dangling }.count)",
                symbol: "exclamationmark.triangle",
                subtitle: images.filter { $0.dangling }.isEmpty ? "Clean image registry" : "Can be safely pruned",
                accentColor: images.filter { $0.dangling }.isEmpty ? STT.emerald : STT.amber
            )
            STTStatCard(
                title: "Active Workloads",
                value: "\(containers.count)",
                symbol: "shippingbox.fill",
                subtitle: "Containers on host",
                accentColor: STT.emerald
            )
        }
    }

    private var imageFilterToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc600)
                TextField("Filter images by repository, tag, or ID…", text: $imageQuery)
                    .textFieldStyle(.plain)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc200)
                if !imageQuery.isEmpty {
                    Button {
                        imageQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(STT.zinc600)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 280, height: 32)
            .background(STT.card)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Spacer()

            if images.contains(where: { $0.dangling }) {
                STTButton(title: "Prune Untagged", symbol: "trash", kind: .outline) {
                    _ = dockerTasks.startPrune(session: app.session)
                }
            }

            STTButton(title: "Pull Image", symbol: "arrow.down.circle", kind: .primary) {
                showPull = true
            }
        }
    }

    // MARK: - Storage Components

    private var storageStatsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            STTStatCard(
                title: "Reclaimable Junk",
                value: Formatters.bytes(diskUsage.junkBytes),
                symbol: "trash",
                subtitle: diskUsage.junkBytes > 0 ? "Prune available to free disk" : "Storage is clean",
                accentColor: diskUsage.junkBytes > 0 ? STT.amber : STT.emerald
            )
            STTStatCard(
                title: "Named Volumes",
                value: Formatters.bytes(diskUsage.volumeBytes),
                symbol: "cylinder.split.1x2",
                subtitle: "Persistent databases (never deleted)",
                accentColor: STT.cyan
            )
            STTStatCard(
                title: "Storage Categories",
                value: "\(diskUsage.rows.count) Types",
                symbol: "chart.pie.fill",
                subtitle: "Images, containers, build cache",
                accentColor: STT.emerald
            )
        }
    }

    private var storageCleanPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "externaldrive.badge.timemachine")
                    .font(.system(size: 20))
                    .foregroundStyle(diskUsage.junkBytes > 0 ? STT.amber : STT.emerald)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Docker Storage Optimization")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(STT.zinc100)
                    Text("Reclaims space from stopped containers, untagged images, dangling layers, and build cache. Running containers and persistent named volumes are preserved safely.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc400)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                STTButton(
                    title: diskUsage.junkBytes > 0 ? "Clean \(Formatters.bytes(diskUsage.junkBytes)) Junk" : "Prune System",
                    symbol: "trash",
                    kind: diskUsage.junkBytes > 0 ? .primary : .outline
                ) {
                    showPrune = true
                    Task { await loadDisk() }
                }
            }

            if !diskUsage.rows.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text("Type").font(STT.monoXs).foregroundStyle(STT.zinc600).frame(width: 140, alignment: .leading)
                        Text("Total Size").font(STT.monoXs).foregroundStyle(STT.zinc600).frame(width: 120, alignment: .leading)
                        Text("Reclaimable").font(STT.monoXs).foregroundStyle(STT.zinc600).frame(width: 140, alignment: .leading)
                        Text("Status").font(STT.monoXs).foregroundStyle(STT.zinc600).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(STT.zinc900.opacity(0.6))
                    .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                    ForEach(diskUsage.rows) { row in
                        HStack(spacing: 0) {
                            Text(row.type).font(STT.monoSm).foregroundStyle(STT.zinc200).frame(width: 140, alignment: .leading)
                            Text(row.size).font(STT.monoSm).foregroundStyle(STT.zinc400).frame(width: 120, alignment: .leading)
                            Text(row.reclaimable).font(STT.monoSm).foregroundStyle(row.kept ? STT.zinc500 : STT.amber).frame(width: 140, alignment: .leading)
                            HStack(spacing: 4) {
                                if row.kept {
                                    Badge(text: "Protected", kind: .outline)
                                } else {
                                    Badge(text: "Cleanable", kind: .warning)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                    }
                }
                .background(STT.card)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            } else if loadingDisk {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading Docker disk usage breakdown…").font(STT.monoSm).foregroundStyle(STT.zinc400)
                }
                .padding(16)
            }

            if !diskUsage.raw.isEmpty {
                DisclosureGroup("View Raw Docker Disk Usage Output") {
                    Text(diskUsage.raw)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(.top, 8)
                }
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
    }

    private func sectionLabel(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(STT.monoXs)
                .tracking(0.8)
                .foregroundStyle(STT.zinc400)
            Text("\(count)")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc600)
            Spacer()
        }
    }

    private var containerFilterToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc600)
                TextField("Filter containers by name, ID, or image…", text: $containerQuery)
                    .textFieldStyle(.plain)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc200)
                if !containerQuery.isEmpty {
                    Button {
                        containerQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(STT.zinc600)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 280, height: 32)
            .background(STT.card)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 2) {
                ForEach(DockerCategoryFilter.allCases) { item in
                    Button {
                        categoryFilter = item
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                                .font(.system(size: 11, weight: .medium))
                            let count = (item == .all) ? filteredContainers.count : ((item == .projects) ? projectContainers.count : utilityContainers.count)
                            Text("\(count)")
                                .font(STT.monoXs)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(categoryFilter == item ? STT.cyan.opacity(0.18) : STT.zinc800)
                                .clipShape(Capsule())
                        }
                        .foregroundStyle(categoryFilter == item ? STT.cyan : STT.zinc500)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(categoryFilter == item ? STT.zinc800 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Spacer()
        }
    }

    private var appProjectsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.cyan)
                Text("App Projects & Services")
                    .font(STT.monoXs)
                    .tracking(0.8)
                    .foregroundStyle(STT.zinc300)
                Text("\(projectContainers.count)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Badge(text: "PM2 Lifecycle Features", kind: .info)
                Spacer()
            }

            VStack(spacing: 0) {
                // Header row identical to PM2
                HStack(spacing: 0) {
                    Text("ID").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 50, alignment: .leading)
                    Text("Name & Path").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
                    Text("Branch").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 100, alignment: .leading)
                    Text("Status").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 65, alignment: .leading)
                    Text("CPU").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
                    Text("RAM").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
                    Text("Storage").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 95, alignment: .leading)
                    Text("Created").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 80, alignment: .leading)
                    Text("Port").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 65, alignment: .leading)
                    Text("Actions").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 176, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(STT.zinc900.opacity(0.6))
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                if projectContainers.isEmpty {
                    Text(containerQuery.isEmpty ? "No app project containers found" : "No project containers match “\(containerQuery)”")
                        .font(STT.mono).foregroundStyle(STT.zinc600).frame(maxWidth: .infinity).padding(24)
                } else {
                    ForEach(projectContainers, id: \.id) { (c: DockerContainer) in
                        HStack(spacing: 0) {
                            cell("#\(c.id.prefix(8))", STT.zinc500, 50)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(c.name)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(STT.zinc100)
                                        .lineLimit(1)
                                    if let serv = c.composeService, !serv.isEmpty {
                                        Badge(text: serv, kind: .info)
                                    }
                                    Badge(text: c.image, kind: .outline)
                                }
                                let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
                                Button {
                                    openProjectForContainer(c)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "folder")
                                            .font(.system(size: 9))
                                        Text(path)
                                            .font(STT.monoXs)
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(STT.zinc500)
                                }
                                .buttonStyle(.plain)
                                .help("Open project at \(path) in Projects tab")
                            }
                            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

                            // Branch column with interactive switcher
                            HStack(spacing: 4) {
                                Button {
                                    openBranchSwitcher(c)
                                } label: {
                                    HStack(spacing: 4) {
                                        let displayBranch = (c.branch == nil || c.branch?.isEmpty == true || c.branch == "HEAD" || c.branch == "origin" || c.branch?.hasPrefix("(HEAD") == true) ? "branch" : c.branch!
                                        let isPlaceholder = displayBranch == "branch"
                                        Image(systemName: "arrow.triangle.branch")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(isPlaceholder ? STT.zinc500 : STT.cyan)
                                        Text(displayBranch)
                                            .font(STT.monoXs)
                                            .foregroundStyle(isPlaceholder ? STT.zinc500 : STT.zinc200)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 7, weight: .bold))
                                            .foregroundStyle(STT.zinc500)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(STT.zinc800.opacity(0.6))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .help("Git branch: \(c.branch ?? "Click to fetch"). Click to switch branch.")
                            }
                            .frame(width: 105, alignment: .leading)

                            PM2StatusDotCell(status: c.status).frame(width: 65, alignment: .leading)

                            MiniMetricBar(label: "", value: String(format: "%.1f%%", c.cpu), percentage: c.cpu, tint: STT.cyan)
                                .frame(width: 85, alignment: .leading)
                                .padding(.trailing, 10)

                            MiniMetricBar(label: "", value: "\(c.memory)MB", percentage: min(Double(c.memory) / 10.0, 100.0), tint: STT.emerald)
                                .frame(width: 85, alignment: .leading)
                                .padding(.trailing, 10)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.storageDisplay)
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc200)
                                if !c.writableSize.isEmpty && c.writableSize != "—" && !c.virtualSize.isEmpty {
                                    Text("\(c.writableSize) diff")
                                        .font(.system(size: 8))
                                        .foregroundStyle(STT.zinc500)
                                }
                            }
                            .frame(width: 95, alignment: .leading)
                            .help(c.storageTooltip)

                            cell(c.created, STT.zinc400, 80)

                            cell(c.primaryPort.isEmpty ? "—" : c.primaryPort, c.primaryPort.isEmpty ? STT.zinc600 : STT.cyan, 65)
                                .help(c.primaryPort.isEmpty ? "No active port exposed" : "Exposed port \(c.primaryPort)")

                            HStack(spacing: 4) {
                                Spacer(minLength: 0)

                                // 1. Open project in Projects tab
                                iconBtn("folder", busy == "\(c.name)-open", help: "Open project in Projects tab") {
                                    openProjectForContainer(c)
                                }

                                // 2. Deploy project
                                iconBtn(
                                    "bolt.fill",
                                    busy == "\(c.name)-deploy" || terminalJobs.isBusy(project: c.name),
                                    help: "Deploy / Rebuild container"
                                ) {
                                    deployDockerContainer(c)
                                }

                                // 3. Logs
                                iconBtn("doc.text", false, help: "Open live logs") {
                                    openLogs(c.id)
                                }

                                // 4. Restart
                                iconBtn("arrow.clockwise", busy == "\(c.id)-restart", help: "Restart container") {
                                    Task { await act(c.id, "restart") }
                                }

                                // 5. Stop or Start
                                if c.status != "running" {
                                    iconBtn("play.fill", busy == "\(c.id)-start", help: "Start container") {
                                        Task { await act(c.id, "start") }
                                    }
                                } else {
                                    iconBtn("stop.fill", busy == "\(c.id)-stop", help: "Stop container") {
                                        Task { await act(c.id, "stop") }
                                    }
                                }

                                // 6. More features menu
                                dockerProjectRowMenu(c)
                            }
                            .frame(width: 176, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .background(STT.card)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var utilitiesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.emerald)
                Text("Utilities & Databases")
                    .font(STT.monoXs)
                    .tracking(0.8)
                    .foregroundStyle(STT.zinc300)
                Text("\(utilityContainers.count)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Badge(text: "Infrastructure Management", kind: .success)
                Spacer()
            }

            VStack(spacing: 0) {
                if utilityContainers.isEmpty {
                    Text(containerQuery.isEmpty ? "No utility or database containers found" : "No utility containers match “\(containerQuery)”")
                        .font(STT.mono).foregroundStyle(STT.zinc600).frame(maxWidth: .infinity).padding(24)
                } else {
                    ForEach(utilityContainers, id: \.id) { (c: DockerContainer) in
                        HStack(alignment: .center, spacing: 14) {
                            // Engine Icon Box
                            ZStack {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(utilityAccentColor(c).opacity(0.12))
                                    .frame(width: 38, height: 38)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(utilityAccentColor(c).opacity(0.25), lineWidth: 1))
                                Image(systemName: c.utilityIcon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(utilityAccentColor(c))
                            }

                            // Title & Image info
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(c.name)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundStyle(STT.zinc100)
                                        .lineLimit(1)
                                    Badge(text: c.utilityType, kind: .info)
                                    if c.isMongo && c.utilityType != "MongoDB" {
                                        Badge(text: "MongoDB", kind: .success)
                                    }
                                }
                                HStack(spacing: 8) {
                                    Text(c.image)
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc400)
                                        .lineLimit(1)
                                    Text("•")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc600)
                                    Text("#\(c.id.prefix(8))")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc600)
                                }
                            }
                            .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)

                            // Status & Ports
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    PM2StatusDotCell(status: c.status)
                                    Badge(text: c.status, kind: c.status == "running" ? .success : c.status == "paused" ? .warning : .outline)
                                }
                                HStack(spacing: 4) {
                                    Image(systemName: "network")
                                        .font(.system(size: 9))
                                        .foregroundStyle(c.primaryPort.isEmpty ? STT.zinc600 : STT.cyan)
                                    Text(c.portsDisplay)
                                        .font(STT.monoXs)
                                        .foregroundStyle(c.primaryPort.isEmpty ? STT.zinc600 : STT.cyan)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 140, alignment: .leading)

                            // Metrics
                            HStack(spacing: 10) {
                                MiniMetricBar(label: "CPU", value: String(format: "%.1f%%", c.cpu), percentage: c.cpu, tint: STT.cyan)
                                    .frame(width: 75)
                                MiniMetricBar(label: "RAM", value: "\(c.memory)MB", percentage: min(Double(c.memory) / 10.0, 100.0), tint: STT.emerald)
                                    .frame(width: 75)
                                MiniMetricBar(label: "Disk", value: c.storageDisplay, percentage: 0, tint: STT.violet)
                                    .frame(width: 75)
                                    .help(c.storageTooltip)
                            }

                            // Utility Actions
                            HStack(spacing: 5) {
                                // If MongoDB: Browse Data button
                                if c.isMongo && c.status == "running" {
                                    Button {
                                        app.openMongo(containerID: c.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "cylinder.split.1x2")
                                                .font(.system(size: 10, weight: .semibold))
                                            Text("Browse Data")
                                                .font(.system(size: 11, weight: .medium))
                                        }
                                        .foregroundStyle(STT.emerald)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(STT.emerald.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Browse MongoDB collections and documents")
                                }

                                // If Valkey or Redis: Browse Data button
                                if c.isValkey && c.status == "running" {
                                    Button {
                                        app.openValkey(containerID: c.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "bolt.horizontal.fill")
                                                .font(.system(size: 10, weight: .semibold))
                                            Text("Browse Data")
                                                .font(.system(size: 11, weight: .medium))
                                        }
                                        .foregroundStyle(STT.red)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(STT.red.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.red.opacity(0.3), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Browse Valkey / Redis keys, types, and values")
                                }

                                // Interactive Database Shell
                                iconBtn("terminal", false, help: "Interactive database shell") {
                                    app.openTerminal(initialCommand: utilityCliCommand(c))
                                }

                                // Update Image Action
                                iconBtn("arrow.triangle.2.circlepath", busy == "\(c.id)-update", help: "Update \(c.utilityType) image and recreate") {
                                    updateUtilityContainer(c)
                                }

                                // Logs
                                iconBtn("doc.text", false, help: "Live logs") {
                                    openLogs(c.id)
                                }

                                // Inspect
                                iconBtn("info.circle", false, help: "Inspect container JSON") {
                                    inspectTarget = c
                                    Task { await inspectContainer(c.id) }
                                }

                                // Restart
                                iconBtn("arrow.clockwise", busy == "\(c.id)-restart", help: "Restart container") {
                                    Task { await act(c.id, "restart") }
                                }

                                // Stop / Start
                                if c.status != "running" {
                                    iconBtn("play.fill", busy == "\(c.id)-start", help: "Start container") {
                                        Task { await act(c.id, "start") }
                                    }
                                } else {
                                    iconBtn("stop.fill", busy == "\(c.id)-stop", help: "Stop container") {
                                        Task { await act(c.id, "stop") }
                                    }
                                }

                                // Delete container
                                iconBtn("trash", false, help: "Delete container") {
                                    pendingDeleteContainer = c
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .background(STT.card)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var imageTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Image Repository").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                Text("Tag").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 90, alignment: .leading)
                Text("ID").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 120, alignment: .leading)
                Text("Size").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 100, alignment: .leading)
                Text("Created").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 130, alignment: .leading)
                Text("Actions").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600).frame(width: 80, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(STT.zinc900.opacity(0.6))
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if !loading && images.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 26))
                        .foregroundStyle(STT.zinc600)
                    Text("No local Docker images")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc400)
                    STTButton(title: "Pull Image", symbol: "arrow.down.circle", kind: .outline) {
                        showPull = true
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(32)
            } else if !imageQuery.isEmpty && filteredImages.isEmpty {
                Text("No images match “\(imageQuery)”")
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc500)
                    .frame(maxWidth: .infinity)
                    .padding(28)
            }

            ForEach(filteredImages) { img in
                HStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 11))
                            .foregroundStyle(img.dangling ? STT.amber : STT.cyan)
                        Text(img.repository.isEmpty ? img.ref : img.repository)
                            .font(STT.monoSm)
                            .foregroundStyle(img.dangling ? STT.zinc400 : STT.zinc100)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

                    Badge(text: img.tag.isEmpty ? "latest" : img.tag, kind: img.tag == "latest" ? .info : img.dangling ? .warning : .outline)
                        .frame(width: 90, alignment: .leading)

                    Text(img.imageID)
                        .font(STT.monoXs).foregroundStyle(STT.zinc500)
                        .frame(width: 120, alignment: .leading)

                    Text(img.size)
                        .font(STT.monoSm).foregroundStyle(STT.zinc200)
                        .frame(width: 100, alignment: .leading)

                    Text(img.created)
                        .font(STT.monoSm).foregroundStyle(STT.zinc500).lineLimit(1)
                        .frame(width: 130, alignment: .leading)

                    HStack(spacing: 6) {
                        iconBtn("play.fill", false, help: "Run container from this image") {
                            runImage = img.ref
                            showRun = true
                        }
                        iconBtn("trash", false, help: "Remove image") {
                            Task { await removeImage(img) }
                        }
                    }
                    .frame(width: 80, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .frame(height: 42)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            }
        }
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var selectedLogLabel: String {
        if let c = containers.first(where: { $0.id == logSource }) {
            return c.name.isEmpty ? c.id : c.name
        }
        return logSource.isEmpty ? "Pick a container" : logSource
    }

    private func cell(_ text: String, _ color: Color, _ width: CGFloat, align: Alignment = .leading) -> some View {
        Text(text).font(STT.monoSm).foregroundStyle(color).frame(width: width, alignment: align).lineLimit(1)
    }

    private func iconBtn(_ symbol: String, _ loading: Bool, help: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if loading { ProgressView().controlSize(.mini) }
                else { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
            }
            .frame(width: 24, height: 22)
            .background(STT.zinc800.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(symbol == "trash" ? STT.red.opacity(0.85) : STT.zinc300)
        }
        .buttonStyle(.plain)
        .disabled(busy != nil && symbol != "doc.text")
        .help(help ?? "")
    }

    private func icon(_ symbol: String, help: String? = nil, action: @escaping () -> Void) -> some View {
        iconBtn(symbol, false, help: help, action: action)
    }

    private func dockerProjectRowMenu(_ c: DockerContainer) -> some View {
        Menu {
            Button {
                rebuildDockerContainer(c)
            } label: {
                Label("Rebuild & Up (No Cache)", systemImage: "hammer")
            }

            if c.status == "running" {
                Button {
                    app.openTerminal(initialCommand: "docker exec -it '\(c.id)' sh -c 'bash || sh'")
                } label: {
                    Label("Container Shell", systemImage: "terminal")
                }
            }

            Button {
                inspectTarget = c
                Task { await inspectContainer(c.id) }
            } label: {
                Label("Inspect JSON", systemImage: "info.circle")
            }

            Button {
                app.openBenchmark(target: c.name)
            } label: {
                Label("Benchmark HTTP", systemImage: "speedometer")
            }

            Divider()

            Button(role: .destructive) {
                pendingDeleteContainer = c
            } label: {
                Label("Delete Container", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 22)
                .background(STT.zinc800.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(STT.zinc400)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24, height: 22)
        .help("More container options")
    }

    private func openProjectForContainer(_ c: DockerContainer) {
        let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
        busy = "\(c.name)-open"
        Task {
            defer { busy = nil }
            let entry = (try? await app.session.inspectProject(path: path)) ?? ProjectEntry(
                id: c.name,
                name: c.name,
                kind: "project",
                type: "docker",
                path: path,
                relativePath: c.name,
                branch: c.branch,
                remote: nil,
                status: c.status,
                childCount: 0,
                stack: "docker",
                dockerName: c.name
            )
            await MainActor.run {
                app.openProject(id: entry.id, entry: entry, returnPage: .docker)
            }
        }
    }

    private func deployDockerContainer(_ c: DockerContainer) {
        let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
        let cmd = """
cd '\(path.replacingOccurrences(of: "'", with: "'\\''"))'
echo "==> Deploying Docker project '\(c.name)'..."
if [ -d ".git" ]; then
    echo "==> Checking git remote updates..."
    git pull --ff-only 2>/dev/null || true
fi
if [ -f "docker-compose.yml" ] || [ -f "docker-compose.yaml" ] || [ -f "compose.yaml" ]; then
    echo "==> Building and restarting docker compose services..."
    docker compose up -d --build 2>/dev/null || docker-compose up -d --build
elif [ -f "Dockerfile" ]; then
    echo "==> Building Dockerfile image '\(c.image)'..."
    docker build -t '\(c.image)' . && docker restart '\(c.id)'
else
    echo "==> Restarting container '\(c.id)'..."
    docker restart '\(c.id)'
fi
echo "==> Deploy completed successfully!"
"""
        _ = terminalJobs.start(
            session: app.session,
            title: "Deploy \(c.name)",
            project: c.name,
            projectPath: path,
            kind: "deploy",
            command: cmd
        )
        busy = "\(c.name)-deploy"
    }

    private func rebuildDockerContainer(_ c: DockerContainer) {
        let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
        let cmd = """
cd '\(path.replacingOccurrences(of: "'", with: "'\\''"))'
echo "==> Rebuilding '\(c.name)' without cache..."
if [ -f "docker-compose.yml" ] || [ -f "docker-compose.yaml" ] || [ -f "compose.yaml" ]; then
    docker compose build --no-cache && docker compose up -d 2>/dev/null || docker-compose build --no-cache && docker-compose up -d
elif [ -f "Dockerfile" ]; then
    docker build --no-cache -t '\(c.image)' . && docker restart '\(c.id)'
else
    docker restart '\(c.id)'
fi
echo "==> Rebuild completed!"
"""
        _ = terminalJobs.start(
            session: app.session,
            title: "Rebuild \(c.name)",
            project: c.name,
            projectPath: path,
            kind: "rebuild",
            command: cmd
        )
    }

    private func updateUtilityContainer(_ c: DockerContainer) {
        busy = "\(c.id)-update"
        Task {
            defer { busy = nil }
            app.showToast("Updating \(c.utilityType) image (\(c.image))…")
            let cmd = """
echo "==> Pulling latest image for \(c.image)..."
docker pull '\(c.image.replacingOccurrences(of: "'", with: "'\\''"))'
echo "==> Restarting container '\(c.name)'..."
docker restart '\(c.id)'
echo "==> \(c.name) updated and restarted!"
"""
            _ = terminalJobs.start(
                session: app.session,
                title: "Update \(c.utilityType)",
                project: c.name,
                kind: "update",
                command: cmd
            )
        }
    }

    private func openBranchSwitcher(_ c: DockerContainer) {
        branchTarget = c
        let clean = (c.branch == nil || c.branch == "HEAD" || c.branch == "origin" || c.branch?.hasPrefix("(HEAD") == true) ? "" : (c.branch ?? "")
        currentBranchName = clean
        availableBranches = clean.isEmpty ? [] : [clean]
        branchError = nil
        branchFilterQuery = ""
        Task {
            await loadBranchesFor(c)
        }
    }

    private func loadBranchesFor(_ c: DockerContainer) async {
        let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
        loadingBranches = true
        branchError = nil
        defer { loadingBranches = false }
        do {
            let res = try await app.session.fetchGitBranches(path: path)
            currentBranchName = res.current
            availableBranches = res.branches
            if let idx = containers.firstIndex(where: { $0.id == c.id }) {
                containers[idx].branch = res.current
            }
        } catch {
            branchError = error.localizedDescription
        }
    }

    private func performSwitchBranch(to branch: String, for c: DockerContainer) async {
        let path = c.projectPath ?? "\(app.projectsRoot)/\(c.name)"
        switchingBranch = branch
        defer { switchingBranch = nil }
        do {
            _ = try await app.session.switchGitBranch(path: path, branch: branch)
            currentBranchName = branch
            if let idx = containers.firstIndex(where: { $0.id == c.id }) {
                containers[idx].branch = branch
            }
            app.log("Git switched branch to \(branch) for \(c.name)")
            app.showToast("Switched to branch \(branch)")
            branchTarget = nil
            await load()
        } catch {
            app.log("Git switch branch failed: \(error.localizedDescription)", status: .failure)
            app.showToast("Failed to switch branch: \(error.localizedDescription)", isError: true)
            branchError = error.localizedDescription
        }
    }

    private func utilityAccentColor(_ c: DockerContainer) -> Color {
        let hay = "\(c.name) \(c.image)".lowercased()
        if hay.contains("mongo") { return STT.emerald }
        if hay.contains("redis") || hay.contains("valkey") { return STT.red }
        if hay.contains("postgres") || hay.contains("mysql") || hay.contains("mariadb") { return STT.cyan }
        if hay.contains("nginx") || hay.contains("traefik") || hay.contains("caddy") { return STT.cyan }
        if hay.contains("rabbit") || hay.contains("kafka") { return STT.amber }
        if hay.contains("minio") { return STT.amber }
        return STT.zinc400
    }

    private func utilityCliCommand(_ c: DockerContainer) -> String {
        let hay = "\(c.name) \(c.image)".lowercased()
        if hay.contains("mongo") {
            return "docker exec -it '\(c.id)' sh -c 'mongosh || mongo || sh'"
        }
        if hay.contains("redis") || hay.contains("valkey") {
            return "docker exec -it '\(c.id)' sh -c 'valkey-cli || redis-cli || sh'"
        }
        if hay.contains("postgres") {
            return "docker exec -it '\(c.id)' sh -c 'psql -U postgres || sh'"
        }
        if hay.contains("mysql") || hay.contains("mariadb") {
            return "docker exec -it '\(c.id)' sh -c 'mysql -u root || sh'"
        }
        return "docker exec -it '\(c.id)' sh -c 'bash || sh'"
    }

    private func openLogs(_ source: String) {
        logSource = source
        logs.clear()
        showLogs = true
    }

    private func triggerLoad() {
        activeLoadTask?.cancel()
        activeLoadTask = Task { await load() }
    }

    private func load() async {
        loadGeneration += 1
        let gen = loadGeneration

        if containers.isEmpty && !app.cachedDockerContainers.isEmpty {
            containers = app.cachedDockerContainers
            app.setMongoAvailable(from: containers)
            app.setValkeyAvailable(from: containers)
            loading = false
        } else {
            loading = containers.isEmpty
        }
        if images.isEmpty && !app.cachedDockerImages.isEmpty {
            images = app.cachedDockerImages
        }
        if diskUsage.raw.isEmpty && !app.cachedDockerDisk.raw.isEmpty {
            diskUsage = app.cachedDockerDisk
        }

        backgroundSyncing = true
        defer {
            if loadGeneration == gen {
                loading = false
                backgroundSyncing = false
            }
        }

        do {
            let fastContainers = try await app.session.fetchDockerFast()
            guard !Task.isCancelled, loadGeneration == gen else { return }

            let merged = app.mergeCachedDocker(fastContainers)
            containers = merged
            error = nil
            app.setMongoAvailable(from: merged)
            app.setValkeyAvailable(from: merged)
            loading = false

            let session = app.session

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let stats = await session.fetchDockerStats()
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        for i in containers.indices {
                            let c = containers[i]
                            if c.status == "running", let st = stats[c.id] ?? stats[c.name] {
                                containers[i].cpu = st.0
                                containers[i].memory = st.1
                            } else if c.status != "running" {
                                containers[i].cpu = 0
                                containers[i].memory = 0
                            }
                        }
                        app.cachedDockerContainers = containers
                    }
                }

                group.addTask {
                    let meta = await session.fetchDockerProjectMeta(for: merged)
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        for i in containers.indices {
                            if let info = meta[containers[i].id] {
                                if let p = info.path { containers[i].projectPath = p }
                                if let b = info.branch { containers[i].branch = b }
                            }
                        }
                        app.cachedDockerContainers = containers
                    }
                }

                group.addTask {
                    let sizes = await session.fetchDockerSizes()
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        for i in containers.indices {
                            if let s = sizes[containers[i].id] {
                                containers[i].size = s.size
                                containers[i].sizeBytes = s.sizeBytes
                                containers[i].virtualSizeBytes = s.virtualSizeBytes
                            }
                        }
                        app.cachedDockerContainers = containers
                    }
                }

                group.addTask {
                    let fetchedImages = await session.fetchDockerImageList()
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen else { return }
                        images = fetchedImages
                        app.cachedDockerImages = fetchedImages
                    }
                }

                group.addTask {
                    await loadDisk()
                }
            }
        } catch {
            guard !Task.isCancelled, loadGeneration == gen else { return }
            self.error = error.localizedDescription
        }
    }

    private func loadDisk() async {
        loadingDisk = true
        defer { loadingDisk = false }
        let fetched = await app.session.fetchDockerDiskUsage()
        diskUsage = fetched
        app.cachedDockerDisk = fetched
    }

    private func inspectContainer(_ id: String) async {
        loadingInspect = true
        inspectJSON = ""
        defer { loadingInspect = false }
        do {
            inspectJSON = try await app.session.dockerInspect(id: id)
        } catch {
            inspectJSON = "Error fetching docker inspect: \(error.localizedDescription)"
        }
    }

    private func act(_ id: String, _ action: String) async {
        busy = "\(id)-\(action)"
        defer { busy = nil }
        do {
            _ = try await app.session.dockerAction(id: id, action: action)
            app.log("Docker \(action) \(id)")
            app.showToast("Docker \(action) successful")
            await load()
        } catch {
            app.log("Docker \(action) \(id)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeImage(_ img: DockerImageInfo) async {
        busy = "rmi-\(img.id)"
        defer { busy = nil }
        do {
            _ = try await app.session.dockerRemoveImage(img.dangling ? img.imageID : img.ref)
            app.log("Docker rmi \(img.ref)")
            app.showToast("Removed \(img.ref)")
            await load()
        } catch {
            app.log("Docker rmi \(img.ref)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct DockerJobBanner: View {
    @ObservedObject var job: DockerJob
    var onOpen: () -> Void
    var onCancel: () -> Void
    var onDismiss: () -> Void

    private var tint: Color {
        switch job.phase {
        case .running: return STT.amber
        case .succeeded: return STT.emerald
        case .failed: return STT.red
        case .cancelled: return STT.zinc500
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .shadow(color: job.phase == .running ? tint.opacity(0.85) : .clear, radius: 3)
                Text(job.title.uppercased())
                    .font(STT.monoXs)
                    .tracking(0.7)
                    .foregroundStyle(tint)
                Text(job.target)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc200)
                    .lineLimit(1)
                Spacer()
                Text(job.phase.label.uppercased())
                    .font(STT.monoXs)
                    .foregroundStyle(tint)
            }
            ProgressBar(
                value: job.progress ?? 0,
                label: job.statusLine,
                tint: job.phase == .running ? STT.cyan : tint,
                indeterminate: job.kind == .prune && job.phase == .running
            )
            HStack(spacing: 8) {
                STTButton(title: "View logs", symbol: "doc.text", kind: .ghost, action: onOpen)
                Spacer()
                if job.phase == .running {
                    STTButton(title: "Cancel", symbol: "stop.fill", kind: .destructive, action: onCancel)
                } else {
                    STTButton(title: "Dismiss", symbol: "xmark", kind: .ghost, action: onDismiss)
                }
            }
        }
        .padding(12)
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct DockerJobLogPane: View {
    @ObservedObject var job: DockerJob
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            ProgressBar(
                value: job.progress ?? 0,
                label: job.statusLine,
                indeterminate: job.kind == .prune && job.phase == .running
            )
            .padding(.horizontal, 4)
            JobTerminalPane(controller: job.logs, onCancel: onCancel)
        }
    }
}

private struct PM2CleanForm: View {
    var disk: PM2DiskUsage
    var loading: Bool
    var cleaning: Bool
    var onCancel: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Clears PM2 log files and temp files under the PM2 home. Running processes are not stopped.")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc300)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Reclaimable junk")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.zinc300)
                Spacer()
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Text(Formatters.bytes(disk.junkBytes))
                        .font(STT.mono)
                        .foregroundStyle(disk.junkBytes > 0 ? STT.amber : STT.zinc300)
                }
            }
            .padding(10)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 6) {
                row("PM2 home", disk.home.isEmpty ? "—" : disk.home)
                row("Logs", Formatters.bytes(disk.logsBytes))
                row("Other (pm2.log, pids)", Formatters.bytes(disk.extraBytes))
                row("Total PM2 home", Formatters.bytes(disk.totalBytes))
            }
            Spacer()
            HStack {
                STTButton(title: "Back", kind: .ghost, action: onCancel)
                Spacer()
                STTButton(title: "Clean logs", symbol: "trash", kind: .destructive, loading: cleaning, action: onConfirm)
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(STT.monoXs).foregroundStyle(STT.zinc600)
            Spacer()
            Text(v).font(STT.monoSm).foregroundStyle(STT.zinc300).lineLimit(1)
        }
    }
}

private struct DockerPruneForm: View {
    var diskUsage: DockerDiskUsage
    var loading: Bool
    var onCancel: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Removes unused images, stopped containers, unused networks, and build cache. Running containers and named volumes are kept.")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc300)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Reclaimable junk")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.zinc300)
                Spacer()
                if loading && diskUsage.raw.isEmpty {
                    ProgressView().controlSize(.small)
                } else {
                    Text(Formatters.bytes(diskUsage.junkBytes))
                        .font(STT.mono)
                        .foregroundStyle(diskUsage.junkBytes > 0 ? STT.amber : STT.zinc300)
                }
            }
            .padding(10)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            if !diskUsage.rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(diskUsage.rows) { row in
                        HStack {
                            Text(row.type).font(STT.monoXs).foregroundStyle(STT.zinc500)
                            if row.kept {
                                Text("kept").font(STT.monoXs).foregroundStyle(STT.zinc600)
                            }
                            Spacer()
                            Text(row.size).font(STT.monoSm).foregroundStyle(STT.zinc400)
                            Text(row.reclaimable)
                                .font(STT.monoSm)
                                .foregroundStyle(row.kept ? STT.zinc600 : STT.amber)
                        }
                    }
                    if diskUsage.volumeBytes > 0 {
                        Text("Named volumes \(Formatters.bytes(diskUsage.volumeBytes)) are not removed by this clean.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc600)
                            .padding(.top, 4)
                    }
                }
            } else {
                ScrollView {
                    if loading && diskUsage.raw.isEmpty {
                        ProgressView().controlSize(.small).padding(.vertical, 12)
                    } else {
                        Text(diskUsage.raw.isEmpty ? "—" : diskUsage.raw)
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc300)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
                .frame(maxHeight: 160)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            Spacer()
            HStack {
                STTButton(title: "Back", kind: .ghost, action: onCancel)
                Spacer()
                STTButton(title: "Clean junk", symbol: "trash", kind: .destructive, action: onConfirm)
            }
        }
    }
}

private struct DockerPullForm: View {
    @EnvironmentObject var app: AppState
    var onPull: (String) -> Void
    @State private var image = ""
    @State private var error: String?
    @State private var localImages: [String] = []
    @State private var hubResults: [DockerHubImage] = []
    @State private var searchingHub = false
    @State private var hubTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DockerImageField(
                text: $image,
                placeholder: "mongo, nginx:latest…",
                localImages: localImages,
                hubResults: hubResults,
                searching: searchingHub
            )
            .onChange(of: image) { _, newValue in
                scheduleHubSearch(newValue)
            }
            if let error { ErrorBanner(text: error) }
            Text("Pull continues in the background if you close this. Progress and cancel stay on the Docker tab.")
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc500)
            Spacer()
            HStack {
                Spacer()
                STTButton(
                    title: "Pull image",
                    symbol: "arrow.down.circle",
                    kind: .primary,
                    enabled: !image.trimmingCharacters(in: .whitespaces).isEmpty
                ) {
                    let img = image.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard app.session.acceptsDockerImage(img) else {
                        error = "Invalid image name"
                        return
                    }
                    onPull(img)
                }
            }
        }
        .task {
            localImages = await app.session.fetchDockerImages()
        }
        .onDisappear { hubTask?.cancel() }
    }

    private func scheduleHubSearch(_ query: String) {
        hubTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            hubResults = []
            searchingHub = false
            return
        }
        searchingHub = true
        hubTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            let rows = await app.session.dockerSearch(query: q)
            guard !Task.isCancelled else { return }
            hubResults = rows
            searchingHub = false
        }
    }
}

private struct DockerRunForm: View {
    @EnvironmentObject var app: AppState
    var initialImage: String = ""
    var onDone: () -> Void
    @State private var image = ""
    @State private var name = ""
    @State private var ports = ""
    @State private var env = ""
    @State private var extra = ""
    @State private var restart = "unless-stopped"
    @State private var detach = true
    @State private var pullFirst = false
    @State private var images: [String] = []
    @State private var hubResults: [DockerHubImage] = []
    @State private var searchingHub = false
    @State private var hubTask: Task<Void, Never>?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DockerImageField(
                text: $image,
                placeholder: "mongo, nginx:latest…",
                localImages: images,
                hubResults: hubResults,
                searching: searchingHub
            )
            .onChange(of: image) { _, newValue in
                scheduleHubSearch(newValue)
            }
            if image.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(images.prefix(12), id: \.self) { img in
                            Button(img) { image = img }
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(STT.zinc800)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                STTField(label: "Name", text: $name, placeholder: "optional")
                STTField(label: "Ports", text: $ports, placeholder: "8080:80, 443:443")
            }
            STTField(label: "Environment", text: $env, placeholder: "KEY=value, OTHER=1")
            STTField(label: "Args", text: $extra, placeholder: "optional command after image")
            HStack(spacing: 16) {
                Picker("Restart", selection: $restart) {
                    Text("no").tag("no")
                    Text("always").tag("always")
                    Text("unless-stopped").tag("unless-stopped")
                    Text("on-failure").tag("on-failure")
                }
                .pickerStyle(.menu)
                Toggle("Detach", isOn: $detach).toggleStyle(.checkbox).font(.system(size: 12)).foregroundStyle(STT.zinc300)
                Toggle("Pull first", isOn: $pullFirst).toggleStyle(.checkbox).font(.system(size: 12)).foregroundStyle(STT.zinc300)
            }
            if let error { ErrorBanner(text: error) }
            Spacer()
            HStack {
                Spacer()
                STTButton(title: "Run container", symbol: "play.fill", kind: .primary, enabled: !image.trimmingCharacters(in: .whitespaces).isEmpty, loading: busy) {
                    Task { await run() }
                }
            }
        }
        .task {
            if image.isEmpty, !initialImage.isEmpty {
                image = initialImage
            }
            images = await app.session.fetchDockerImages()
        }
        .onDisappear { hubTask?.cancel() }
    }

    private func scheduleHubSearch(_ query: String) {
        hubTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            hubResults = []
            searchingHub = false
            return
        }
        searchingHub = true
        hubTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            let rows = await app.session.dockerSearch(query: q)
            guard !Task.isCancelled else { return }
            hubResults = rows
            searchingHub = false
        }
    }

    private func run() async {
        busy = true
        error = nil
        defer { busy = false }
        let img = image.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if pullFirst {
                _ = try await app.session.dockerPull(image: img)
            }
            _ = try await app.session.dockerRun(
                image: img,
                name: name,
                ports: splitList(ports),
                env: splitList(env),
                restart: restart,
                detach: detach,
                extraArgs: extra
            )
            app.log("Docker run \(img)")
            app.showToast("Started \(name.isEmpty ? img : name)")
            onDone()
        } catch {
            self.error = error.localizedDescription
            app.log("Docker run \(img)", status: .failure)
        }
    }

    private func splitList(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private struct DockerImageField: View {
    @Binding var text: String
    var placeholder: String = "nginx:latest"
    var localImages: [String] = []
    var hubResults: [DockerHubImage] = []
    var searching: Bool = false
    @State private var suggestionIndex = 0
    @FocusState private var focused: Bool

    private var suggestions: [DockerImageSuggestion] {
        DockerImageCatalog.matches(text, local: localImages, hub: hubResults)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Image")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.zinc400)
                Spacer()
                if searching {
                    Text("Searching Hub…")
                        .font(.system(size: 10))
                        .foregroundStyle(STT.zinc600)
                }
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(STT.mono)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(focused ? STT.cyan : STT.zinc800, lineWidth: 1))
                .focused($focused)
                .onChange(of: text) { _, _ in
                    suggestionIndex = 0
                }
                .onKeyPress(.tab) {
                    acceptSuggestion()
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !suggestions.isEmpty else { return .ignored }
                    suggestionIndex = max(0, suggestionIndex - 1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !suggestions.isEmpty else { return .ignored }
                    suggestionIndex = min(suggestions.count - 1, suggestionIndex + 1)
                    return .handled
                }

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, item in
                        Button {
                            text = item.name
                            suggestionIndex = i
                            focused = true
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.name)
                                    .font(STT.mono)
                                    .foregroundStyle(i == suggestionIndex ? STT.cyan : STT.zinc100)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.hint)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc500)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(i == suggestionIndex ? STT.zinc800 : Color.clear)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func acceptSuggestion() {
        guard suggestions.indices.contains(suggestionIndex) else { return }
        text = suggestions[suggestionIndex].name
    }
}

struct PM2StatusDotCell: View {
    let status: String
    @State private var isHovered = false

    private var label: String {
        switch status.lowercased() {
        case "online", "running": return "Online"
        case "errored", "error": return "Errored"
        default: return "Offline"
        }
    }

    private var dotColor: Color {
        switch status.lowercased() {
        case "online", "running": return STT.emerald
        case "errored", "error": return STT.red
        case "paused", "deploying": return STT.amber
        default: return STT.zinc500
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .shadow(color: dotColor.opacity(status == "online" ? 0.8 : 0), radius: 3)

            if isHovered {
                Text(label)
                    .font(STT.monoXs)
                    .foregroundStyle(dotColor)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = h
            }
        }
        .help(label)
    }
}
