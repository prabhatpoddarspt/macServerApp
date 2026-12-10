import SwiftUI

struct ProjectsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var terminalJobs: TerminalJobCenter
    @StateObject private var pm2Logs = LogStreamController()
    @State private var showPm2Logs = false
    @State private var pm2LogTarget = ""
    @State private var pm2LogMode = "all"
    @State private var path = ""
    @State private var parent: String?
    @State private var entries: [ProjectEntry] = []
    @State private var error: String?
    @State private var loading = true
    @State private var backgroundSyncing = false
    @State private var loadGeneration = 0
    @State private var activeLoadTask: Task<Void, Never>?
    @State private var busy: String?
    @State private var showToken = false
    @State private var showAdd = false
    @State private var selected: ProjectEntry?
    @State private var pendingDelete: ProjectEntry?
    @State private var openInTerminal = false
    @State private var searchQuery = ""
    @State private var filterKind: ProjectFilter = .all
    @State private var viewMode: ViewMode = .list
    @State private var sortOrder: ProjectSortOrder = .name
    @AppStorage("projects.foldersCollapsed") private var foldersCollapsed = false
    @State private var projectsCollapsed = false

    enum ProjectFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case projects = "Projects"
        case folders = "Folders"
        case running = "Running"
        var id: String { rawValue }
    }

    enum ViewMode: String, CaseIterable, Identifiable {
        case grid, list
        var id: String { rawValue }
    }

    enum ProjectSortOrder: String, CaseIterable, Identifiable {
        case name = "Name"
        case status = "Running"
        case memory = "RAM"
        case storage = "Storage"
        var id: String { rawValue }
    }

    private struct ProjectJob: Equatable {
        var title: String
        var project: String
        var projectPath: String?
        var kind: Kind
        var pm2Target: String?
        enum Kind: String { case pull, push, deploy, create, runScript }
    }

    private var cloneParent: String {
        path.isEmpty ? app.projectsRoot : "\(app.projectsRoot)/\(path)"
    }

    var crumbs: [String] {
        path.split(separator: "/").map(String.init)
    }

    private func isRunningProject(_ entry: ProjectEntry) -> Bool {
        entry.kind == "project" && (entry.status == "running" || entry.status == "online")
    }

    private var searchMatchedEntries: [ProjectEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { entry in
            entry.name.lowercased().contains(q)
                || entry.stack.lowercased().contains(q)
                || (entry.branch ?? "").lowercased().contains(q)
                || (entry.shortRemote ?? "").lowercased().contains(q)
        }
    }

    private var filteredProjects: [ProjectEntry] {
        let base = searchMatchedEntries.filter { entry in
            guard entry.kind == "project" else { return false }
            if filterKind == .running {
                return isRunningProject(entry)
            }
            return filterKind != .folders
        }
        return base.sorted { lhs, rhs in
            switch sortOrder {
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .status:
                let lr = isRunningProject(lhs) ? 0 : 1
                let rr = isRunningProject(rhs) ? 0 : 1
                if lr != rr { return lr < rr }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .memory:
                let lm = lhs.memory ?? -1
                let rm = rhs.memory ?? -1
                if lm != rm { return lm > rm }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .storage:
                let ls = lhs.storageBytes ?? -1
                let rs = rhs.storageBytes ?? -1
                if ls != rs { return ls > rs }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    private var filteredFolders: [ProjectEntry] {
        guard filterKind == .all || filterKind == .folders else { return [] }
        return searchMatchedEntries
            .filter { $0.kind == "folder" }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var filteredEntries: [ProjectEntry] {
        filteredProjects + filteredFolders
    }

    private func filterCount(for filter: ProjectFilter) -> Int {
        switch filter {
        case .all: return searchMatchedEntries.count
        case .projects: return searchMatchedEntries.filter { $0.kind == "project" }.count
        case .folders: return searchMatchedEntries.filter { $0.kind == "folder" }.count
        case .running: return searchMatchedEntries.filter { isRunningProject($0) }.count
        }
    }

    private var totalProjects: Int {
        entries.filter { $0.kind == "project" }.count
    }

    private var totalFolders: Int {
        entries.filter { $0.kind == "folder" }.count
    }

    private var runningCount: Int {
        entries.filter { isRunningProject($0) }.count
    }

    private var gitRepoCount: Int {
        entries.filter { $0.branch != nil || $0.remote != nil }.count
    }

    private var totalProjectMemoryMB: Int {
        entries.compactMap(\.memory).reduce(0, +)
    }

    private var totalProjectStorageBytes: Int64 {
        entries.compactMap(\.storageBytes).reduce(0, +)
    }

    var body: some View {
        ZStack {
            if let selected {
                ProjectDetailView(
                    project: selected,
                    initialProjects: entries.filter { $0.kind == "project" },
                    initialTab: openInTerminal ? .terminal : (ProjectDetailView.Tab(rawValue: app.activeProjectTab) ?? .overview),
                    onBack: {
                        self.selected = nil
                        openInTerminal = false
                        if let ret = app.projectReturnPage {
                            app.projectReturnPage = nil
                            app.page = ret
                        }
                    },
                    onSelectProject: { newProject in
                        self.selected = newProject
                    },
                    onRun: { title, name, command, target in
                        let kind: ProjectJob.Kind
                        let lower = title.lowercased()
                        if lower.contains("push") { kind = .push }
                        else if lower.contains("pull") && !lower.contains("deploy") { kind = .pull }
                        else if lower.hasPrefix("run ") || lower.contains(".sh") { kind = .runScript }
                        else { kind = .deploy }
                        startCommand(
                            title: title,
                            project: name,
                            projectPath: selected.path,
                            kind: kind,
                            command: command,
                            pm2Target: target ?? selected.pm2Target ?? selected.pm2Name
                        )
                    },
                    onRefresh: { Task { await load() } },
                    onDelete: { pendingDelete = selected }
                )
            } else {
                listBody
            }

            if showAdd {
                STTModal(
                    title: "Create project",
                    subtitle: "Clone, configure .env, build/run, and attach Nginx & SSL",
                    width: 700,
                    height: 640,
                    onClose: { showAdd = false }
                ) {
                    AddProjectWizard(
                        destRoot: cloneParent,
                        projectsRoot: app.projectsRoot,
                        onClose: { showAdd = false },
                        onCreate: startCreate
                    )
                }
                .zIndex(25)
            }

            if showToken {
                STTModal(
                    title: "Git Tokens",
                    subtitle: "Personal access tokens for git pull, push, and deploy",
                    width: 540,
                    height: 480,
                    onClose: { showToken = false }
                ) {
                    GitHubTokenEditor()
                        .padding(20)
                }
                .zIndex(20)
            }

            if showPm2Logs {
                STTModal(
                    title: "PM2 logs",
                    subtitle: pm2LogTarget,
                    width: 920,
                    height: 580,
                    onClose: {
                        pm2Logs.stop()
                        showPm2Logs = false
                    }
                ) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Stream Mode:").font(STT.monoXs).foregroundStyle(STT.zinc400)
                            Button("All Logs") {
                                pm2LogMode = "all"
                                pm2Logs.start(session: app.session, command: app.session.pm2LogsCommand(target: pm2LogTarget, mode: "all"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(pm2LogMode == "all" ? STT.cyan : STT.zinc400)

                            Button("Error Only (--err)") {
                                pm2LogMode = "err"
                                pm2Logs.start(session: app.session, command: app.session.pm2LogsCommand(target: pm2LogTarget, mode: "err"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(pm2LogMode == "err" ? STT.cyan : STT.zinc400)

                            Button("Output Only (--out)") {
                                pm2LogMode = "out"
                                pm2Logs.start(session: app.session, command: app.session.pm2LogsCommand(target: pm2LogTarget, mode: "out"))
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(pm2LogMode == "out" ? STT.cyan : STT.zinc400)
                            Spacer()
                        }
                        .padding(.horizontal, 4)

                        LiveLogPane(
                            controller: pm2Logs,
                            sources: [LogSource(id: pm2LogTarget, label: pm2LogTarget)],
                            selected: $pm2LogTarget,
                            allowsEmptySelection: false,
                            emptyHint: pm2LogTarget
                        ) { target in
                            pm2Logs.start(session: app.session, command: app.session.pm2LogsCommand(target: target, mode: pm2LogMode))
                        }
                    }
                    .padding(12)
                }
                .zIndex(28)
            }
        }
        .task {
            if let entry = app.selectedProjectEntry {
                self.selected = entry
                app.selectedProjectEntry = nil
                app.selectedProjectId = nil
            }
            await load()
            if self.selected == nil, let pid = app.selectedProjectId {
                await selectProjectByIdOrPath(pid)
            }
        }
        .onDisappear {
            activeLoadTask?.cancel()
        }
        .onAppear {
            if let entry = app.selectedProjectEntry {
                self.selected = entry
                app.selectedProjectEntry = nil
                app.selectedProjectId = nil
            }
        }
        .onChange(of: app.selectedProjectEntry) { _, entry in
            if let entry {
                self.selected = entry
                app.selectedProjectEntry = nil
                app.selectedProjectId = nil
            }
        }
        .onChange(of: app.selectedProjectId) { _, pid in
            if let pid {
                Task { await selectProjectByIdOrPath(pid) }
            }
        }
        .alert("Delete project?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let entry = pendingDelete {
                    Task { await deleteProject(entry) }
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            if let entry = pendingDelete {
                Text("Permanently removes \(entry.path) on the server, including files and git history. This cannot be undone.")
            }
        }
        .onChange(of: terminalJobs.runningCount) { oldCount, newCount in
            if newCount < oldCount {
                busy = nil
                Task { await load() }
            }
        }
    }

    private var listBody: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Projects Hub",
                subtitle: path.isEmpty ? app.projectsRoot : "\(app.projectsRoot)/\(path)",
                actions: AnyView(
                    HStack(spacing: 8) {
                        STTButton(
                            title: app.hasGitHubToken ? (app.gitTokens.count > 1 ? "\(app.defaultGitToken?.name ?? "Token") (\(app.gitTokens.count))" : "\(app.defaultGitToken?.name ?? "Token")") : "Add Git token",
                            symbol: "key.fill",
                            kind: .outline
                        ) {
                            showToken = true
                        }
                        if backgroundSyncing && !loading {
                            SyncingPill()
                        }
                        STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loading) {
                            triggerLoad()
                        }
                        STTButton(title: "Add project", symbol: "plus", kind: .primary) {
                            showAdd = true
                        }
                    }
                )
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statsOverviewGrid

                    breadcrumbsBar

                    toolbar

                    if !app.hasGitHubToken {
                        githubTokenBanner
                    }

                    if let error { ErrorBanner(text: error) { Task { await load() } } }

                    if filteredEntries.isEmpty && !loading {
                        emptyState
                    } else {
                        contentSections
                    }
                }
                .padding(24)
            }
        }
    }

    private var statsOverviewGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
            STTStatCard(
                title: "Total Projects",
                value: loading && entries.isEmpty ? "—" : "\(totalProjects)",
                symbol: "shippingbox",
                subtitle: loading && entries.isEmpty ? "Loading…" : (totalFolders > 0 ? "\(totalFolders) \(totalFolders == 1 ? "folder" : "folders")" : "\(entries.count) items"),
                accentColor: STT.cyan
            )
            STTStatCard(
                title: "Running Apps",
                value: loading && entries.isEmpty ? "—" : "\(runningCount)",
                symbol: "bolt.fill",
                subtitle: loading && entries.isEmpty ? "Loading…" : (runningCount > 0 ? "Active runtime" : "None active"),
                accentColor: runningCount > 0 ? STT.emerald : STT.zinc400
            )
            STTStatCard(
                title: "Total RAM Load",
                value: totalProjectMemoryMB > 0 ? "\(totalProjectMemoryMB) MB" : "—",
                symbol: "memorychip",
                subtitle: "Active runtime RAM",
                accentColor: totalProjectMemoryMB > 0 ? STT.emerald : STT.zinc500
            )
            STTStatCard(
                title: "Total Storage",
                value: totalProjectStorageBytes > 0 ? Formatters.bytes(totalProjectStorageBytes) : "—",
                symbol: "internaldrive.fill",
                subtitle: "Directory footprint",
                accentColor: STT.violet
            )
            STTStatCard(
                title: "Git Repositories",
                value: loading && entries.isEmpty ? "—" : "\(gitRepoCount)",
                symbol: "arrow.triangle.pull",
                subtitle: app.hasGitHubToken ? "Token active" : "Source controlled",
                accentColor: app.hasGitHubToken ? STT.emerald : STT.cyan,
                action: { showToken = true }
            )
        }
    }

    private var breadcrumbsBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 12))
                .foregroundStyle(STT.amber)
            Button(app.projectsRoot) { path = ""; Task { await load() } }
                .buttonStyle(.plain)
                .font(STT.monoSm)
                .foregroundStyle(path.isEmpty ? STT.cyan : STT.zinc400)
            ForEach(Array(crumbs.enumerated()), id: \.offset) { i, crumb in
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(STT.zinc700)
                Button(crumb) {
                    path = crumbs.prefix(i + 1).joined(separator: "/")
                    Task { await load() }
                }
                .buttonStyle(.plain)
                .font(STT.monoSm)
                .foregroundStyle(i == crumbs.count - 1 ? STT.cyan : STT.zinc400)
            }
            Spacer()
            if !path.isEmpty {
                Button {
                    path = parent ?? ""
                    Task { await load() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.left.up")
                            .font(.system(size: 10, weight: .medium))
                        Text("Up")
                            .font(STT.monoXs)
                    }
                    .foregroundStyle(STT.zinc400)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(STT.zinc800.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Go up one folder")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            STTSearchField(text: $searchQuery, placeholder: "Search projects or stacks…", width: 240)

            HStack(spacing: 2) {
                ForEach(ProjectFilter.allCases) { item in
                    let count = filterCount(for: item)
                    Button {
                        filterKind = item
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                                .font(.system(size: 11, weight: .medium))
                            if !entries.isEmpty {
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(filterKind == item ? STT.cyan.opacity(0.9) : STT.zinc500)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(filterKind == item ? STT.cyan.opacity(0.14) : STT.zinc800.opacity(0.8))
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundStyle(filterKind == item ? STT.cyan : STT.zinc400)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(filterKind == item ? STT.zinc800 : Color.clear)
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

            if filterKind != .folders {
                Menu {
                    ForEach(ProjectSortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            HStack {
                                Text(order.rawValue)
                                if sortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(STT.zinc400)
                        Text(sortOrder.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(STT.zinc300)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(STT.zinc900)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort projects")
            }

            HStack(spacing: 2) {
                Button {
                    viewMode = .grid
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(viewMode == .grid ? STT.cyan : STT.zinc500)
                        .frame(width: 28, height: 28)
                        .background(viewMode == .grid ? STT.zinc800 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Grid view")

                Button {
                    viewMode = .list
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(viewMode == .list ? STT.cyan : STT.zinc500)
                        .frame(width: 28, height: 28)
                        .background(viewMode == .list ? STT.zinc800 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("List view")
            }
            .padding(2)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var githubTokenBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill").foregroundStyle(STT.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text("GitHub token recommended for private repos")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.zinc200)
                Text("Git pull, push, and deploy actions require a PAT token stored securely in your macOS Keychain.")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
            }
            Spacer()
            STTButton(title: "Add token", symbol: "plus", kind: .primary) {
                showToken = true
            }
        }
        .padding(12)
        .background(Color(red: 66 / 255, green: 32 / 255, blue: 6 / 255).opacity(0.4))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: filterKind == .folders ? "folder" : "folder.badge.plus")
                .font(.system(size: 32))
                .foregroundStyle(STT.zinc600)
            Text(emptyStateMessage)
                .font(STT.mono)
                .foregroundStyle(STT.zinc400)
            if !searchQuery.isEmpty {
                STTButton(title: "Clear search", symbol: "xmark", kind: .outline) {
                    searchQuery = ""
                }
            } else if filterKind == .running {
                STTButton(title: "Show all items", symbol: "line.3.horizontal.decrease.circle", kind: .outline) {
                    filterKind = .all
                }
            } else if filterKind != .folders {
                STTButton(title: "Add a new project", symbol: "plus", kind: .primary) {
                    showAdd = true
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(48)
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var emptyStateMessage: String {
        if !searchQuery.isEmpty {
            return "No matches for “\(searchQuery)”"
        }
        switch filterKind {
        case .all: return "No projects or folders in this path"
        case .projects: return "No projects detected in this path"
        case .folders: return "No subfolders in this path"
        case .running: return "No running projects in this path"
        }
    }

    @ViewBuilder
    private var contentSections: some View {
        switch filterKind {
        case .all:
            let hasBoth = !filteredProjects.isEmpty && !filteredFolders.isEmpty
            VStack(alignment: .leading, spacing: 20) {
                if !filteredProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if hasBoth {
                            sectionHeader(
                                title: "Projects",
                                count: filteredProjects.count,
                                icon: "shippingbox.fill",
                                tint: STT.cyan,
                                running: filteredProjects.filter { isRunningProject($0) }.count,
                                collapsed: $projectsCollapsed
                            )
                        }
                        if !projectsCollapsed || !hasBoth {
                            if viewMode == .grid {
                                projectsGrid(filteredProjects)
                            } else {
                                projectsTable(filteredProjects)
                            }
                        }
                    }
                }

                if !filteredFolders.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if hasBoth {
                            sectionHeader(
                                title: "Folders",
                                count: filteredFolders.count,
                                icon: "folder.fill",
                                tint: STT.amber,
                                collapsed: $foldersCollapsed
                            )
                        }
                        if !foldersCollapsed || !hasBoth {
                            compactFoldersGrid(filteredFolders)
                        }
                    }
                }
            }
        case .projects, .running:
            if viewMode == .grid {
                projectsGrid(filteredProjects)
            } else {
                projectsTable(filteredProjects)
            }
        case .folders:
            if viewMode == .grid {
                foldersCardGrid(filteredFolders)
            } else {
                foldersTable(filteredFolders)
            }
        }
    }

    private func sectionHeader(
        title: String,
        count: Int,
        icon: String,
        tint: Color,
        running: Int = 0,
        collapsed: Binding<Bool>
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                collapsed.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: collapsed.wrappedValue ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(STT.zinc500)
                    .frame(width: 12)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)

                Text(title.uppercased())
                    .font(STT.monoXs)
                    .fontWeight(.semibold)
                    .tracking(0.8)
                    .foregroundStyle(STT.zinc300)

                Text("\(count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.12))
                    .overlay(Capsule().stroke(tint.opacity(0.3), lineWidth: 1))
                    .clipShape(Capsule())

                if running > 0 {
                    HStack(spacing: 4) {
                        Circle().fill(STT.emerald).frame(width: 5, height: 5)
                        Text("\(running) running")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.emerald.opacity(0.1))
                    .clipShape(Capsule())
                }

                Rectangle()
                    .fill(STT.border)
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func projectsGrid(_ items: [ProjectEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16)], spacing: 16) {
            ForEach(items) { entry in
                ProjectCardView(
                    entry: entry,
                    busy: projectBusyState(for: entry),
                    onSelect: {
                        openInTerminal = false
                        selected = entry
                    },
                    onTerminal: {
                        openInTerminal = true
                        selected = entry
                    },
                    onPull: { startJob(.pull, entry) },
                    onDeploy: { startJob(.deploy, entry) },
                    onDelete: { pendingDelete = entry },
                    onLogs: { openProjectLogs(entry) }
                )
            }
        }
    }

    private func foldersCardGrid(_ items: [ProjectEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
            ForEach(items) { entry in
                FolderCardView(
                    entry: entry,
                    onOpen: {
                        path = entry.relativePath
                        Task { await load() }
                    }
                )
            }
        }
    }

    private func compactFoldersGrid(_ items: [ProjectEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
            ForEach(items) { entry in
                FolderCompactTileView(
                    entry: entry,
                    onOpen: {
                        path = entry.relativePath
                        Task { await load() }
                    }
                )
            }
        }
    }

    private func projectsTable(_ items: [ProjectEntry]) -> some View {
        VStack(spacing: 0) {
            // Table Header
            HStack(spacing: 0) {
                Text("NAME & PATH").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(minWidth: 184, maxWidth: .infinity, alignment: .leading)
                Text("STACK").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 96, alignment: .leading)
                Text("BRANCH").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 100, alignment: .leading)
                Text("STATUS & RESTART").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 174, alignment: .leading)
                Text("RAM").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 72, alignment: .leading)
                Text("STORAGE").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 78, alignment: .leading)
                Text("ACTIONS").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 268, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(STT.zinc950)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            // Table Rows
            ForEach(items) { entry in
                ProjectListRowView(
                    entry: entry,
                    busy: projectBusyState(for: entry),
                    onSelect: {
                        openInTerminal = false
                        selected = entry
                    },
                    onTerminal: {
                        openInTerminal = true
                        selected = entry
                    },
                    onPull: { startJob(.pull, entry) },
                    onDeploy: { startJob(.deploy, entry) },
                    onDelete: { pendingDelete = entry },
                    onLogs: { openProjectLogs(entry) }
                )
            }
        }
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func foldersTable(_ items: [ProjectEntry]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("FOLDER").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                Text("PATH").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 180, alignment: .leading)
                Text("SUB-ITEMS").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 110, alignment: .leading)
                Text("STORAGE").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 100, alignment: .leading)
                Text("ACTION").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                    .frame(width: 120, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(STT.zinc950)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ForEach(items) { entry in
                FolderListRowView(
                    entry: entry,
                    onOpen: {
                        path = entry.relativePath
                        Task { await load() }
                    }
                )
            }
        }
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func projectBusyState(for entry: ProjectEntry) -> String? {
        (busy?.hasPrefix(entry.id) == true ? busy : nil)
            ?? (terminalJobs.isBusy(project: entry.name) ? "\(entry.id)-\(terminalJobs.isQueued(project: entry.name) ? "queued" : "deploy")" : nil)
    }

    private func triggerLoad() {
        activeLoadTask?.cancel()
        activeLoadTask = Task { await load() }
    }

    private func load() async {
        loadGeneration += 1
        let gen = loadGeneration
        let targetPath = path

        if let cached = app.cachedProjectsByPath[targetPath], !cached.entries.isEmpty {
            parent = cached.parent
            var hydrated = cached.entries
            if !app.cachedPM2Processes.isEmpty || !app.cachedDockerContainers.isEmpty {
                for i in hydrated.indices {
                    hydrated[i].applyRuntime(pm2: app.cachedPM2Processes, docker: app.cachedDockerContainers)
                }
            }
            entries = hydrated
            loading = false
        } else {
            if entries.first?.relativePath.contains("/") != targetPath.contains("/") || (!targetPath.isEmpty && entries.allSatisfy { !$0.relativePath.hasPrefix(targetPath + "/") }) {
                entries = []
            }
            loading = entries.isEmpty
        }

        backgroundSyncing = true
        defer {
            if loadGeneration == gen {
                loading = false
                backgroundSyncing = false
            }
        }

        do {
            let result = try await app.session.browseProjectsFast(root: app.projectsRoot, path: targetPath)
            guard !Task.isCancelled, loadGeneration == gen, self.path == targetPath else { return }

            parent = result.parent
            var list = result.entries
            let configuredPm2Targets = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.pm2Target) })

            let prevSource = app.cachedProjectsByPath[targetPath]?.entries ?? entries
            let prevById = Dictionary(prevSource.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in list.indices {
                if let prev = prevById[list[i].id] {
                    if (list[i].storageBytes ?? 0) == 0, let prevBytes = prev.storageBytes, prevBytes > 0 {
                        list[i].storageBytes = prevBytes
                    }
                    if list[i].kind == "folder" && list[i].childCount == 0 && prev.childCount > 0 {
                        list[i].childCount = prev.childCount
                    }
                    if (list[i].branch ?? "").isEmpty { list[i].branch = prev.branch }
                    if (list[i].remote ?? "").isEmpty { list[i].remote = prev.remote }
                }
                if !app.cachedPM2Processes.isEmpty || !app.cachedDockerContainers.isEmpty {
                    list[i].applyRuntime(pm2: app.cachedPM2Processes, docker: app.cachedDockerContainers)
                }
            }

            entries = list
            app.cachedProjectsByPath[targetPath] = (result.parent, list)
            error = nil
            loading = false

            if let selected, let updated = list.first(where: { $0.id == selected.id }) {
                self.selected = updated
            }
            if let pid = app.selectedProjectId, let target = list.first(where: { $0.id == pid || $0.name == pid || $0.path == pid || $0.relativePath == pid }) {
                self.selected = target
                app.selectedProjectId = nil
            }

            let session = app.session
            let root = app.projectsRoot
            let parentVal = result.parent

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let pm2 = (try? await session.fetchPM2Fast()) ?? []
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen, self.path == targetPath else { return }
                        let mergedPm2 = app.mergeCachedPM2(pm2)
                        reapplyRuntime(
                            pm2: mergedPm2,
                            docker: app.cachedDockerContainers,
                            configuredPm2Targets: configuredPm2Targets,
                            targetPath: targetPath,
                            parentVal: parentVal
                        )
                    }
                }

                group.addTask {
                    let docker = (try? await session.fetchDockerFast()) ?? []
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen, self.path == targetPath else { return }
                        let mergedDocker = app.mergeCachedDocker(docker)
                        reapplyRuntime(
                            pm2: app.cachedPM2Processes,
                            docker: mergedDocker,
                            configuredPm2Targets: configuredPm2Targets,
                            targetPath: targetPath,
                            parentVal: parentVal
                        )
                    }
                }

                group.addTask {
                    let details = await session.fetchProjectDetails(root: root, path: targetPath)
                    await MainActor.run {
                        guard !Task.isCancelled, loadGeneration == gen, self.path == targetPath else { return }
                        for i in entries.indices {
                            if let d = details[entries[i].id] {
                                if d.storageBytes > 0 { entries[i].storageBytes = d.storageBytes }
                                if entries[i].kind == "folder" { entries[i].childCount = d.childCount }
                                if (entries[i].branch ?? "").isEmpty && !d.branch.isEmpty { entries[i].branch = d.branch }
                                if (entries[i].remote ?? "").isEmpty && !d.remote.isEmpty { entries[i].remote = d.remote }
                            }
                        }
                        app.cachedProjectsByPath[targetPath] = (parentVal, entries)
                        if let selected, let updated = entries.first(where: { $0.id == selected.id }) {
                            self.selected = updated
                        }
                    }
                }
            }
        } catch {
            guard !Task.isCancelled, loadGeneration == gen else { return }
            self.error = error.localizedDescription
        }
    }

    private func reapplyRuntime(
        pm2: [PM2Process],
        docker: [DockerContainer],
        configuredPm2Targets: [String: String?],
        targetPath: String,
        parentVal: String?
    ) {
        for i in entries.indices where entries[i].kind == "project" {
            entries[i].status = "unknown"
            entries[i].pm2Name = nil
            entries[i].dockerName = nil
            entries[i].memory = nil
            entries[i].pm2Uptime = nil
            entries[i].pm2Restarts = nil
            entries[i].pm2StartedAt = nil
            entries[i].pm2Target = configuredPm2Targets[entries[i].id] ?? nil
            entries[i].applyRuntime(pm2: pm2, docker: docker)
        }
        app.cachedProjectsByPath[targetPath] = (parentVal, entries)
        if let selected, let updated = entries.first(where: { $0.id == selected.id }) {
            self.selected = updated
        }
    }

    private func selectProjectByIdOrPath(_ pid: String) async {
        if let target = entries.first(where: { $0.id == pid || $0.name == pid || $0.path == pid || $0.relativePath == pid }) {
            self.selected = target
            app.selectedProjectId = nil
            return
        }
        if pid.hasPrefix("/") {
            let cleanPid = pid.hasSuffix("/") ? String(pid.dropLast()) : pid
            let root = app.projectsRoot.hasSuffix("/") ? String(app.projectsRoot.dropLast()) : app.projectsRoot
            if cleanPid.hasPrefix(root) {
                let rel = String(cleanPid.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let parts = rel.split(separator: "/").map(String.init)
                if parts.count > 1 {
                    let parentRel = parts.dropLast().joined(separator: "/")
                    self.path = parentRel
                    await load()
                    if let target = entries.first(where: { $0.path == cleanPid || $0.name == parts.last || $0.id == rel.replacingOccurrences(of: "/", with: "--") }) {
                        self.selected = target
                        app.selectedProjectId = nil
                        return
                    }
                } else if parts.count == 1 {
                    self.path = ""
                    await load()
                    if let target = entries.first(where: { $0.path == cleanPid || $0.name == parts[0] }) {
                        self.selected = target
                        app.selectedProjectId = nil
                        return
                    }
                }
            }
        }
        if pid.contains("--") {
            let parts = pid.components(separatedBy: "--")
            if parts.count > 1 {
                let parentRel = parts.dropLast().joined(separator: "/")
                self.path = parentRel
                await load()
                if let target = entries.first(where: { $0.id == pid || $0.name == parts.last }) {
                    self.selected = target
                    app.selectedProjectId = nil
                    return
                }
            }
        }
    }

    private func startJob(_ kind: ProjectJob.Kind, _ entry: ProjectEntry) {
        if kind == .deploy, entry.needsPm2, entry.pm2Target == nil {
            selected = entry
            app.showToast("Open the project and assign a PM2 process first", isError: true)
            return
        }
        let command: String
        switch kind {
        case .pull:
            command = app.session.gitPullCommand(path: entry.path, githubToken: app.githubToken)
        case .push:
            command = app.session.gitPushCommand(path: entry.path, githubToken: app.githubToken)
        case .deploy:
            command = app.session.deployCommand(
                path: entry.path,
                stack: entry.stack,
                pm2Target: entry.pm2Target,
                githubToken: app.githubToken
            )
        case .create, .runScript:
            return
        }
        startCommand(
            title: kind == .pull ? "git pull" : (kind == .push ? "git push" : entry.deployLabel),
            project: entry.name,
            projectPath: entry.path,
            kind: kind,
            command: command,
            pm2Target: entry.pm2Target ?? entry.pm2Name
        )
        busy = "\(entry.id)-\(kind.rawValue)"
    }

    private func deleteProject(_ entry: ProjectEntry) async {
        pendingDelete = nil
        busy = "\(entry.id)-delete"
        defer { busy = nil }
        do {
            try await app.session.deleteProject(path: entry.path, id: entry.id, projectsRoot: app.projectsRoot)
            if selected?.id == entry.id {
                selected = nil
                if let ret = app.projectReturnPage {
                    app.projectReturnPage = nil
                    app.page = ret
                }
            }
            app.log("delete project", project: entry.name)
            app.showToast("Deleted \(entry.name)")
            await load()
        } catch {
            app.log("delete project", status: .failure, project: entry.name)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func startCreate(_ plan: AddProjectPlan) {
        showAdd = false
        let command = app.session.createProjectCommand(plan: plan)
        let createdPath = "\(plan.parent)/\(plan.folder)"
        startCommand(
            title: "Create project",
            project: plan.folder,
            projectPath: createdPath,
            kind: .create,
            command: command,
            pm2Target: plan.runtime == .pm2 ? plan.pm2Name : nil
        )
        busy = "create-\(plan.folder)"
    }

    private func startCommand(title: String, project: String, projectPath: String? = nil, kind: ProjectJob.Kind, command: String, pm2Target: String? = nil) {
        let resolvedPath = projectPath ?? selected?.path ?? cloneParent
        let resolvedPm2 = pm2Target ?? selected?.pm2Target ?? selected?.pm2Name ?? entries.first(where: { $0.name == project })?.pm2Target ?? entries.first(where: { $0.name == project })?.pm2Name
        _ = terminalJobs.start(
            session: app.session,
            title: title,
            project: project,
            projectPath: resolvedPath,
            pm2Target: resolvedPm2,
            kind: kind.rawValue,
            command: command
        )
    }

    private func openProjectLogs(_ entry: ProjectEntry) {
        let target = entry.pm2Target ?? entry.pm2Name ?? entry.name
        pm2LogTarget = target
        pm2LogMode = "all"
        pm2Logs.clear()
        showPm2Logs = true
        pm2Logs.start(session: app.session, command: app.session.pm2LogsCommand(target: target, mode: "all"))
    }
}

// MARK: - Subviews

struct ProjectCardView: View {
    let entry: ProjectEntry
    let busy: String?
    let onSelect: () -> Void
    let onTerminal: () -> Void
    let onPull: () -> Void
    let onDeploy: () -> Void
    let onDelete: () -> Void
    var onLogs: (() -> Void)? = nil

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header Row: Stack Icon + Name & Repo + Delete Action
            HStack(alignment: .top, spacing: 10) {
                // Stack Icon Badge
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(stackBgGradient)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(stackColor.opacity(0.3), lineWidth: 1))
                        .shadow(color: stackColor.opacity(isHovered ? 0.25 : 0.1), radius: 6, x: 0, y: 2)

                    Image(systemName: stackIconName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(stackColor)
                }
                .frame(width: 38, height: 38)

                // Title & Subtitle / Repo
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: entry.isGitHub ? "arrow.triangle.pull" : "folder")
                            .font(.system(size: 9))
                            .foregroundStyle(STT.zinc500)

                        Text(formattedRepoPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(STT.zinc400)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                // Delete Button
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(STT.red.opacity(isHovered ? 0.9 : 0.5))
                        .frame(width: 26, height: 26)
                        .background(STT.zinc800.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
                .help("Delete project")
            }
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }

            // Metadata Row: Stack Badge + Branch Badge + Runtime Status
            HStack(spacing: 6) {
                StackBadge(stack: entry.stack)

                if let branch = entry.branch, !branch.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9))
                            .foregroundStyle(STT.cyan.opacity(0.8))
                        Text(branch)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc300)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(STT.zinc900)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Spacer()

                // Runtime status badge
                HStack(spacing: 5) {
                    StatusDot(status: entry.status)
                    Text(entry.status.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(0.5)
                        .foregroundStyle(statusColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(statusColor.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(statusColor.opacity(0.3), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            // Resource Row: Live RAM + Storage
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 8))
                        .foregroundStyle(entry.memory != nil && entry.memory! > 0 ? STT.emerald : STT.zinc600)
                    Text(entry.memory != nil && entry.memory! > 0 ? "\(entry.memory!) MB RAM" : (entry.status == "running" ? "RAM —" : "0 MB RAM"))
                        .font(STT.monoXs)
                        .foregroundStyle(entry.memory != nil && entry.memory! > 0 ? STT.zinc300 : STT.zinc600)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                HStack(spacing: 4) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 8))
                        .foregroundStyle(entry.storageBytes != nil && entry.storageBytes! > 0 ? STT.violet : STT.zinc600)
                    Text(entry.storageBytes != nil && entry.storageBytes! > 0 ? "\(Formatters.bytes(entry.storageBytes!)) Disk" : "— Disk")
                        .font(STT.monoXs)
                        .foregroundStyle(entry.storageBytes != nil && entry.storageBytes! > 0 ? STT.zinc300 : STT.zinc600)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                Spacer()
            }

            if let restartText = entry.lastRestartText {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(STT.emerald)
                    Text("Restarted \(restartText)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    if let restarts = entry.pm2Restarts, restarts > 0 {
                        Text("(↺ \(restarts))")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc600)
                    }
                    Spacer()
                    if let target = entry.pm2Target ?? entry.pm2Name {
                        Text(target)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(STT.zinc950)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800.opacity(0.7), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .help(entry.lastRestartTooltip ?? "")
            }

            Divider()
                .background(STT.border)

            // Action Buttons Bar
            HStack(spacing: 6) {
                // Open Button
                Button(action: onSelect) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11, weight: .medium))
                        Text("Open")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .foregroundStyle(STT.zinc200)
                    .background(STT.zinc800.opacity(0.8))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc700, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                // Terminal Button
                Button(action: onTerminal) {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                            .font(.system(size: 11, weight: .medium))
                        Text("Terminal")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .foregroundStyle(STT.zinc400)
                    .background(Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                // Pull Button
                Button(action: onPull) {
                    HStack(spacing: 4) {
                        if busy == "\(entry.id)-pull" {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text("Pull")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .foregroundStyle(STT.zinc400)
                    .background(Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)

                Spacer(minLength: 0)

                if entry.needsPm2 || entry.pm2Target != nil || entry.type == "pm2", let onLogs {
                    Button(action: onLogs) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(STT.emerald)
                            .frame(width: 28, height: 28)
                            .background(STT.emerald.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Open PM2 Logs (\(entry.pm2Target ?? entry.pm2Name ?? entry.name))")
                }

                // Deploy Button (Sleek accent border & background fill)
                Button(action: onDeploy) {
                    HStack(spacing: 5) {
                        if busy == "\(entry.id)-deploy" {
                            ProgressView().controlSize(.small)
                            Text("Deploying…")
                                .font(.system(size: 11, weight: .bold))
                        } else if busy == "\(entry.id)-queued" {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11, weight: .bold))
                            Text("Queued")
                                .font(.system(size: 11, weight: .bold))
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Deploy")
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .foregroundStyle(busy == "\(entry.id)-queued" ? STT.amber : STT.cyan)
                    .background((busy == "\(entry.id)-queued" ? STT.amber : STT.cyan).opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke((busy == "\(entry.id)-queued" ? STT.amber : STT.cyan).opacity(0.4), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    LinearGradient(
                        colors: [STT.zinc900, Color(red: 16 / 255, green: 16 / 255, blue: 20 / 255)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isHovered ? STT.cyan.opacity(0.45) : STT.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: Color.black.opacity(isHovered ? 0.35 : 0.15), radius: isHovered ? 8 : 4, x: 0, y: isHovered ? 4 : 2)
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = h
            }
        }
    }

    private var formattedRepoPath: String {
        if let short = entry.shortRemote, !short.isEmpty {
            return short
        }
        return entry.path
    }

    private var stackIconName: String {
        switch entry.stack.lowercased() {
        case "next": return "globe"
        case "react": return "atom"
        case "node": return "server.rack"
        case "nestjs": return "cpu"
        case "python": return "curlybraces"
        case "docker": return "shippingbox.fill"
        default: return "app.fill"
        }
    }

    private var stackColor: Color {
        switch entry.stack.lowercased() {
        case "next": return STT.zinc100
        case "react": return STT.cyan
        case "node": return STT.emerald
        case "nestjs": return STT.red
        case "python": return STT.amber
        case "docker": return STT.sky
        default: return STT.cyan
        }
    }

    private var stackBgGradient: LinearGradient {
        LinearGradient(
            colors: [stackColor.opacity(0.2), stackColor.opacity(0.06)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var statusColor: Color {
        switch entry.status {
        case "running", "online": return STT.emerald
        case "errored", "error": return STT.red
        case "paused", "deploying": return STT.amber
        default: return STT.zinc400
        }
    }
}

struct FolderCardView: View {
    let entry: ProjectEntry
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header Row: Amber Folder Icon + Folder Name & Item Count
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(
                            LinearGradient(
                                colors: [STT.amber.opacity(0.22), STT.amber.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                        .shadow(color: STT.amber.opacity(isHovered ? 0.25 : 0.1), radius: 6, x: 0, y: 2)

                    Image(systemName: "folder.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(STT.amber)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)

                    Text(entry.folderSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }

                Spacer(minLength: 0)

                // Directory Badge Tag
                Badge(text: "FOLDER", kind: .outline)
            }

            // Path Context
            HStack(spacing: 4) {
                Image(systemName: "square.split.1x2")
                    .font(.system(size: 9))
                    .foregroundStyle(STT.zinc500)

                Text(entry.relativePath.isEmpty ? "Root Directory" : entry.relativePath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(STT.zinc400)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            if let st = entry.storageBytes, st > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 8))
                        .foregroundStyle(STT.violet)
                    Text("\(Formatters.bytes(st)) Disk")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Spacer(minLength: 0)

            Divider()
                .background(STT.border)

            // Action Bar
            HStack {
                Button(action: onOpen) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11, weight: .medium))
                        Text("Browse Directory")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .foregroundStyle(STT.amber)
                    .background(STT.amber.opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    LinearGradient(
                        colors: [STT.zinc900, Color(red: 18 / 255, green: 18 / 255, blue: 22 / 255)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isHovered ? STT.amber.opacity(0.45) : STT.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: Color.black.opacity(isHovered ? 0.35 : 0.15), radius: isHovered ? 8 : 4, x: 0, y: isHovered ? 4 : 2)
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = h
            }
        }
    }
}

struct ProjectListRowView: View {
    let entry: ProjectEntry
    let busy: String?
    let onSelect: () -> Void
    let onTerminal: () -> Void
    let onPull: () -> Void
    let onDeploy: () -> Void
    let onDelete: () -> Void
    var onLogs: (() -> Void)? = nil

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            // Name & Stack Icon Column
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(stackBgGradient)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(stackColor.opacity(0.3), lineWidth: 1))
                    Image(systemName: stackIconName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(stackColor)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                    Text(entry.shortRemote ?? entry.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                }
            }
            .padding(.trailing, 12)
            .frame(minWidth: 184, maxWidth: .infinity, alignment: .leading)
            .help("\(entry.name) — \(entry.shortRemote ?? entry.path)")

            // Stack Badge Column
            HStack {
                StackBadge(stack: entry.stack)
            }
            .frame(width: 96, alignment: .leading)

            // Branch / Remote Column
            HStack(spacing: 4) {
                if let branch = entry.branch, !branch.isEmpty {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9))
                        .foregroundStyle(STT.cyan.opacity(0.8))
                    Text(branch)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
            }
            .padding(.trailing, 8)
            .frame(width: 100, alignment: .leading)

            // Runtime Status & Last Restart Column
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    StatusDot(status: entry.status)
                    Text(entry.status.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(0.4)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(statusColor.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(statusColor.opacity(0.3), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                if let restartText = entry.lastRestartText {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(STT.emerald.opacity(0.9))
                        Text(restartText)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc300)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(STT.zinc900)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .help(entry.lastRestartTooltip ?? "")
                }
            }
            .padding(.trailing, 8)
            .frame(width: 174, alignment: .leading)

            // RAM Usage Column
            HStack(spacing: 4) {
                if let mem = entry.memory, mem > 0 {
                    Image(systemName: "memorychip")
                        .font(.system(size: 8))
                        .foregroundStyle(STT.emerald)
                    Text("\(mem) MB")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc200)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
            }
            .frame(width: 72, alignment: .leading)

            // Storage / Disk Column
            HStack(spacing: 4) {
                if let bytes = entry.storageBytes, bytes > 0 {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 8))
                        .foregroundStyle(STT.violet)
                    Text(Formatters.bytes(bytes))
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc200)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
            }
            .frame(width: 78, alignment: .leading)

            // Actions Group
            HStack(spacing: 5) {
                Button(action: onSelect) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 10, weight: .medium))
                        Text("Open")
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .foregroundStyle(STT.zinc200)
                    .background(STT.zinc800.opacity(0.8))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc700, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)

                Button(action: onTerminal) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(STT.zinc400)
                        .frame(width: 26, height: 26)
                        .background(STT.zinc900)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Open Terminal")

                Button(action: onPull) {
                    if busy == "\(entry.id)-pull" {
                        ProgressView().controlSize(.small).frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(STT.zinc400)
                            .frame(width: 26, height: 26)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
                .help("Git Pull")

                if entry.needsPm2 || entry.pm2Target != nil || entry.type == "pm2", let onLogs {
                    Button(action: onLogs) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(STT.emerald)
                            .frame(width: 26, height: 26)
                            .background(STT.emerald.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Open PM2 Logs (\(entry.pm2Target ?? entry.pm2Name ?? entry.name))")
                }

                Button(action: onDeploy) {
                    HStack(spacing: 4) {
                        if busy == "\(entry.id)-deploy" {
                            ProgressView().controlSize(.small)
                            Text("Deploying…")
                                .font(.system(size: 11, weight: .bold))
                                .fixedSize(horizontal: true, vertical: false)
                        } else if busy == "\(entry.id)-queued" {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 10, weight: .bold))
                            Text("Queued")
                                .font(.system(size: 11, weight: .bold))
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Deploy")
                                .font(.system(size: 11, weight: .bold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .foregroundStyle(busy == "\(entry.id)-queued" ? STT.amber : STT.cyan)
                    .background((busy == "\(entry.id)-queued" ? STT.amber : STT.cyan).opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke((busy == "\(entry.id)-queued" ? STT.amber : STT.cyan).opacity(0.4), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(STT.red.opacity(isHovered ? 0.9 : 0.4))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
                .help("Delete project")
            }
            .frame(width: 268, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(isHovered ? STT.zinc800.opacity(0.4) : STT.card)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
        .overlay(alignment: .leading) {
            if isHovered {
                Rectangle()
                    .fill(STT.cyan)
                    .frame(width: 3, height: 52)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = h
            }
        }
    }

    private var stackIconName: String {
        switch entry.stack.lowercased() {
        case "next": return "globe"
        case "react": return "atom"
        case "node": return "server.rack"
        case "nestjs": return "cpu"
        case "python": return "curlybraces"
        case "docker": return "shippingbox.fill"
        default: return "app.fill"
        }
    }

    private var stackColor: Color {
        switch entry.stack.lowercased() {
        case "next": return STT.zinc100
        case "react": return STT.cyan
        case "node": return STT.emerald
        case "nestjs": return STT.red
        case "python": return STT.amber
        case "docker": return STT.sky
        default: return STT.cyan
        }
    }

    private var stackBgGradient: LinearGradient {
        LinearGradient(
            colors: [stackColor.opacity(0.2), stackColor.opacity(0.06)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var statusColor: Color {
        switch entry.status {
        case "running", "online": return STT.emerald
        case "errored", "error": return STT.red
        case "paused", "deploying": return STT.amber
        default: return STT.zinc400
        }
    }
}

private extension ProjectEntry {
    var folderSubtitle: String {
        if childCount > 0 {
            return "\(childCount) \(childCount == 1 ? "sub-folder" : "sub-folders")"
        }
        return "Directory"
    }
}

struct FolderCompactTileView: View {
    let entry: ProjectEntry
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(STT.amber.opacity(isHovered ? 0.22 : 0.14))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                Image(systemName: "folder.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.amber)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(entry.folderSubtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                    if let bytes = entry.storageBytes, bytes > 0 {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.zinc600)
                        Text(Formatters.bytes(bytes))
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isHovered ? STT.amber : STT.zinc600)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isHovered ? STT.zinc800.opacity(0.55) : STT.card)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isHovered ? STT.amber.opacity(0.45) : STT.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = h
            }
        }
        .help("Browse \(entry.path)")
    }
}

struct FolderListRowView: View {
    let entry: ProjectEntry
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            // Name & Folder Icon Column
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(STT.amber.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.amber)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                    Text(entry.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                }
            }
            .padding(.trailing, 12)
            .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)

            // Relative Path Column
            Text(entry.relativePath.isEmpty ? "Root" : entry.relativePath)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
                .lineLimit(1)
                .frame(width: 180, alignment: .leading)

            // Sub-items count Column
            Text(entry.folderSubtitle)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
                .frame(width: 110, alignment: .leading)

            // Storage Column
            HStack(spacing: 4) {
                if let bytes = entry.storageBytes, bytes > 0 {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 8))
                        .foregroundStyle(STT.violet)
                    Text(Formatters.bytes(bytes))
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc200)
                } else {
                    Text("—")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
            }
            .frame(width: 100, alignment: .leading)

            // Actions Group
            HStack {
                Button(action: onOpen) {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10, weight: .medium))
                        Text("Browse")
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .foregroundStyle(STT.amber)
                    .background(STT.amber.opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.amber.opacity(0.35), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
            .frame(width: 120, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(isHovered ? STT.zinc800.opacity(0.4) : STT.card)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
        .overlay(alignment: .leading) {
            if isHovered {
                Rectangle()
                    .fill(STT.amber)
                    .frame(width: 3, height: 50)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = h
            }
        }
    }
}




