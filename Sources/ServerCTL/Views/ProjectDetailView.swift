import SwiftUI

struct ProjectDetailView: View {
    @EnvironmentObject var app: AppState
    @State var project: ProjectEntry
    var initialProjects: [ProjectEntry] = []
    var initialTab: Tab = .overview
    var onBack: () -> Void
    var onSelectProject: ((ProjectEntry) -> Void)? = nil
    var onRun: (_ title: String, _ projectName: String, _ command: String, _ pm2Target: String?) -> Void
    var onRefresh: () -> Void
    var onDelete: () -> Void

    @StateObject private var logs = LogStreamController()
    @State private var tab: Tab = .overview
    @State private var showProjectSwitcher = false
    @State private var availableProjects: [ProjectEntry] = []
    @State private var loadingOpenableProjects = false
    @State private var projectFilterQuery = ""
    @State private var envText = ""
    @State private var envSaved = ""
    @State private var envError: String?
    @State private var envBusy = false
    @State private var files: [RemoteFile] = []
    @State private var currentFilesPath: String = ""
    @State private var showTokenSheet: Bool = false
    @State private var fileError: String?
    @State private var fileSearchQuery = ""
    @State private var editing: RemoteFile?
    @State private var fileText = ""
    @State private var fileBusy = false
    @State private var showPm2 = false
    @State private var pm2List: [PM2Process] = []
    @State private var logSource = ""
    @State private var showConflictResolver = false
    @State private var showRollback = false
    @State private var showContainerDebugger = false
    @State private var projectScripts: [ProjectScript] = []
    @State private var shellScripts: [ProjectShellScript] = []
    @State private var gitCommits: [GitCommitItem] = []
    @State private var healthResult: ProjectHealthResult? = nil
    @State private var healthPingUrl: String = "http://localhost:3000"
    @State private var isPingingHealth = false
    @State private var envValidationResult: (missing: [String], extra: [String])? = nil
    @State private var envBackupMsg: String? = nil


    enum Tab: String, CaseIterable, Identifiable {
        case overview, env, files, logs, terminal
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return "Overview"
            case .env: return "Environment"
            case .files: return "Files"
            case .logs: return "Logs"
            case .terminal: return "Terminal"
            }
        }
        var symbol: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .env: return "key"
            case .files: return "doc.text"
            case .logs: return "waveform.path.ecg"
            case .terminal: return "terminal"
            }
        }
    }

    private var filteredFiles: [RemoteFile] {
        let q = fileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return files.filter { !$0.name.hasPrefix(".") || $0.name == ".env" } }
        return files.filter { file in
            (!file.name.hasPrefix(".") || file.name == ".env") && file.name.lowercased().contains(q)
        }
    }

    private var fileBreadcrumbs: [(name: String, path: String)] {
        let root = project.path
        let curr = currentFilesPath.isEmpty ? root : currentFilesPath
        guard curr != root else { return [(name: project.name, path: root)] }

        var crumbs: [(name: String, path: String)] = [(name: project.name, path: root)]
        let rel = curr.hasPrefix(root) ? String(curr.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : curr
        let parts = rel.split(separator: "/").map(String.init)
        var acc = root
        for part in parts {
            acc += "/" + part
            crumbs.append((name: part, path: acc))
        }
        return crumbs
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                tabs
                Group {
                    switch tab {
                    case .overview: overview
                    case .env: envPane
                    case .files: filesPane
                    case .logs: logsPane
                    case .terminal:
                        TerminalScreen(workingDirectory: project.path, showsHeader: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showProjectSwitcher {
                projectSwitcherModal
            }
        }
        .task { await bootstrap() }
        .onAppear {
            if let saved = Tab(rawValue: app.activeProjectTab) {
                tab = saved
            } else {
                tab = initialTab
            }
            if availableProjects.isEmpty {
                availableProjects = initialProjects.isEmpty ? [project] : initialProjects
            }
        }
        .onChange(of: tab) {
            app.activeProjectTab = tab.rawValue
            if tab == .env && envText.isEmpty { Task { await loadEnv() } }
            if tab == .files && files.isEmpty { Task { await loadFiles() } }
            if tab == .logs { startLogs() }
        }
        .sheet(isPresented: $showPm2) {
            Pm2PickerSheet(processes: pm2List, projectName: project.name) { target in
                Task { await assignPm2(target) }
            }
        }
        .sheet(item: $editing) { file in
            ProjectFileEditorSheet(file: file, text: $fileText, busy: fileBusy, onSave: {
                Task { await saveFile() }
            }, onRun: {
                runShellFile(file)
            })
        }
        .sheet(isPresented: $showConflictResolver) {
            MergeConflictResolverSheet(projectPath: project.path) {
                onRefresh()
            }
        }
        .sheet(isPresented: $showRollback) {
            RollbackHistorySheet(project: project) { commit in
                run("Rollback Deployment", app.session.rollbackDeployCommand(
                    path: project.path,
                    targetCommit: commit.hash,
                    stack: project.stack,
                    pm2Target: project.pm2Target,
                    githubToken: app.githubToken
                ))
            }
        }
        .sheet(isPresented: $showContainerDebugger) {
            ContainerDebuggerSheet(
                containerId: project.pm2Target ?? project.dockerName ?? project.name,
                type: project.dockerName != nil ? "docker" : "pm2"
            ) {
                pm2("restart")
            }
        }
        .sheet(isPresented: $showTokenSheet) {
            STTModal(
                title: "Git Tokens",
                subtitle: "Manage personal access tokens for git pull, push, and deploy",
                width: 540,
                height: 480,
                onClose: { showTokenSheet = false }
            ) {
                GitHubTokenEditor()
                    .padding(20)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.zinc400)
                    .frame(width: 30, height: 30)
                    .background(STT.zinc800)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(app.projectReturnPage != nil ? "Back to \(app.projectReturnPage!.title)" : "Back to projects list")

            // Clean, interactive Project Switcher Trigger (Like Git Branch Picker)
            Button {
                showProjectSwitcher = true
                Task { await loadOpenableProjects() }
            } label: {
                HStack(spacing: 8) {
                    StackBadge(stack: project.stack)

                    Text(project.name)
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc100)

                    HStack(spacing: 4) {
                        StatusDot(status: project.status)
                        Text(project.status.uppercased())
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(project.status == "running" ? STT.emerald : STT.zinc400)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(project.status == "running" ? STT.emerald.opacity(0.12) : STT.zinc800)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(STT.zinc500)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(STT.zinc800.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Switch to another project (like Git branch switcher)")

            // Clean Git Branch & Path secondary metadata
            HStack(spacing: 6) {
                if let branch = project.branch, !branch.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.cyan)
                        Text(branch)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc300)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text(project.shortRemote ?? project.path)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 8) {
                if !shellScripts.isEmpty {
                    if shellScripts.count == 1, let single = shellScripts.first {
                        STTButton(title: "Run \(single.name)", symbol: "play.fill", kind: .outline) {
                            runShellScript(single)
                        }
                    } else {
                        Menu {
                            ForEach(shellScripts) { s in
                                Button {
                                    runShellScript(s)
                                } label: {
                                    Label("Run \(s.name)", systemImage: "play.fill")
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(STT.emerald)
                                Text("Run Script")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(STT.zinc200)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9))
                                    .foregroundStyle(STT.zinc500)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                    }
                }
                if project.isGit {
                    Menu {
                        Section("Default Git Token") {
                            ForEach(app.gitTokens) { tok in
                                Button {
                                    app.setDefaultGitToken(id: tok.id)
                                } label: {
                                    HStack {
                                        Text("\(tok.name) (\(tok.masked))")
                                        if tok.isDefault {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Manage Git Tokens…") {
                            showTokenSheet = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(app.hasGitHubToken ? STT.emerald : STT.amber)
                            Text(app.defaultGitToken?.name ?? (app.hasGitHubToken ? "Git Token" : "No Token"))
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8))
                                .foregroundStyle(STT.zinc500)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(STT.zinc800)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .help("Git Token used for pull, push and deploy")
                }
                STTButton(title: "Terminal", symbol: "terminal", kind: .ghost) {
                    tab = .terminal
                }
                STTButton(title: "Deploy", symbol: "bolt.fill", kind: .primary) {
                    runDeploy()
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .medium))
                        Text(item.title)
                            .font(.system(size: 12, weight: tab == item ? .semibold : .medium))
                    }
                    .foregroundStyle(tab == item ? STT.cyan : STT.zinc500)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) {
                        (tab == item ? STT.cyan : Color.clear).frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .background(STT.zinc900.opacity(0.4))
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var overview: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    STTCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("RUNTIME & PROCESS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)

                            if let t = project.pm2Name ?? project.pm2Target {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("PM2 Process Name")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc500)
                                        Text(t)
                                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(STT.zinc100)
                                    }
                                    Spacer()
                                    STTButton(title: "Change process", symbol: "link", kind: .outline) {
                                        Task { await openPm2Picker() }
                                    }
                                }

                                HStack(spacing: 8) {
                                    STTButton(title: "Restart PM2", symbol: "arrow.clockwise", kind: .ghost) {
                                        pm2("restart")
                                    }
                                    STTButton(title: "Stop PM2", symbol: "stop.fill", kind: .destructive) {
                                        pm2("stop")
                                    }
                                }
                                .padding(.top, 4)

                                if let restartTime = project.lastRestartFullText {
                                    detail("Last PM2 Restart", restartTime)
                                }
                                if let restarts = project.pm2Restarts {
                                    detail("Restart Count", "\(restarts)")
                                }
                            } else if project.needsPm2 {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("No PM2 process linked yet")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(STT.amber)
                                    Text("Link a PM2 process so ServerCTL can restart and stream logs for \(project.name).")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc500)
                                    STTButton(title: "Assign PM2 process", symbol: "link", kind: .primary) {
                                        Task { await openPm2Picker() }
                                    }
                                }
                            } else if let d = project.dockerName {
                                detail("Docker Container", d)
                            } else {
                                detail("Runtime Type", project.type.uppercased())
                            }

                            Divider().background(STT.border)

                            Text(project.pipelineHint)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                    }

                    STTCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("RESOURCE & REPOSITORY").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                            detail("RAM Consumption", project.memoryDisplay)
                            detail("Storage Consumed", project.storageDisplay)
                            detail("Stack Framework", project.stack)
                            if let b = project.branch { detail("Git Branch", b) }
                            detail("Server Path", project.path)
                            if let r = project.shortRemote { detail("Remote URL", r) }
                            detail("Runtime Mode", project.type.uppercased())
                        }
                    }
                }

                // HTTP Endpoint Health Inspector Card
                STTCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("HTTP HEALTH & UPTIME INSPECTOR").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                            Spacer()
                            if isPingingHealth {
                                ProgressView().scaleEffect(0.6)
                            }
                        }

                        HStack(spacing: 10) {
                            TextField("http://localhost:3000", text: $healthPingUrl)
                                .textFieldStyle(.plain)
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc100)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

                            STTButton(title: "Ping Endpoint", symbol: "waveform.path.ecg", kind: .outline, loading: isPingingHealth) {
                                Task { await runPingHealth() }
                            }
                        }

                        if let healthResult {
                            HStack(spacing: 12) {
                                Badge(
                                    text: healthResult.statusText,
                                    kind: healthResult.isUp ? .success : .error
                                )
                                Text("Response time: \(healthResult.responseTimeMs) ms")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .padding(.top, 2)
                        }
                    }
                }

                // Shell Scripts Card (if .sh files detected)
                if !shellScripts.isEmpty {
                    STTCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                HStack(spacing: 6) {
                                    Image(systemName: "terminal.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.emerald)
                                    Text("SHELL SCRIPTS (.SH)")
                                        .font(STT.monoXs)
                                        .tracking(1)
                                        .foregroundStyle(STT.zinc400)
                                }
                                Spacer()
                                Badge(text: "\(shellScripts.count) script\(shellScripts.count > 1 ? "s" : "")", kind: .success)
                            }

                            VStack(spacing: 8) {
                                ForEach(shellScripts) { s in
                                    HStack(spacing: 12) {
                                        Image(systemName: "doc.text.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(STT.emerald)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(s.name)
                                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(STT.zinc100)
                                            Text(s.commandPreview)
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.zinc500)
                                        }

                                        Spacer()

                                        STTButton(title: "Edit", symbol: "pencil", kind: .ghost) {
                                            Task { await openScriptForEdit(s) }
                                        }

                                        STTButton(title: "Run \(s.name)", symbol: "play.fill", kind: .primary) {
                                            runShellScript(s)
                                        }
                                    }
                                    .padding(10)
                                    .background(STT.zinc900.opacity(0.6))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                                }
                            }
                        }
                    }
                }

                // Project Scripts Card (if scripts available)
                if !projectScripts.isEmpty {
                    STTCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("PROJECT SCRIPTS & TASKS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                                Spacer()
                                Badge(text: "\(projectScripts.count) scripts", kind: .outline)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                                ForEach(projectScripts) { s in
                                    Button {
                                        let cmd: String
                                        if s.command.hasPrefix("bash ") || s.command.hasPrefix("./") || s.command.hasSuffix(".sh") {
                                            cmd = "cd '\(project.path)' && \(s.command)"
                                        } else if s.command.hasPrefix("make") {
                                            cmd = "cd '\(project.path)' && \(s.command)"
                                        } else {
                                            cmd = "cd '\(project.path)' && npm run '\(s.name)'"
                                        }
                                        onRun("Run \(s.name)", project.name, cmd, project.pm2Target ?? project.pm2Name)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(STT.cyan)
                                            Text(s.name)
                                                .font(STT.monoSm)
                                                .foregroundStyle(STT.zinc200)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(STT.zinc800.opacity(0.6))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                    .help(s.command)
                                }
                            }
                        }
                    }
                }

                // Recent Git Commits Timeline Card
                if !gitCommits.isEmpty {
                    STTCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("RECENT GIT COMMITS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                                Spacer()
                                if let branch = project.branch {
                                    Badge(text: branch, kind: .outline)
                                }
                            }
                            VStack(spacing: 8) {
                                ForEach(gitCommits) { c in
                                    HStack(spacing: 10) {
                                        Text(c.shortHash)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)
                                            .frame(width: 60, alignment: .leading)

                                        Text(c.message)
                                            .font(.system(size: 12))
                                            .foregroundStyle(STT.zinc200)
                                            .lineLimit(1)

                                        Spacer()

                                        Text(c.author)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc500)

                                        Text(c.dateString)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc600)
                                    }
                                    .padding(.vertical, 4)
                                    if c.id != gitCommits.last?.id {
                                        Divider().background(STT.border.opacity(0.5))
                                    }
                                }
                            }
                        }
                    }
                }

                STTCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("QUICK ACTIONS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                            action(project.deployLabel, "bolt.fill", .primary) { runDeploy() }
                            action("Rollback Release", "clock.arrow.circlepath", .outline) { showRollback = true }
                            action("Resolve Conflicts", "exclamationmark.triangle", .outline) { showConflictResolver = true }
                            action("Audit Dependencies", "shield.checkerboard", .outline) { runAuditDependencies() }
                            action("Clean & Reinstall", "arrow.triangle.2.circlepath", .outline) { runCleanModules() }
                            action("Git Pull", "arrow.down") { run("git pull", app.session.gitPullCommand(path: project.path, githubToken: app.githubToken)) }
                            action("Git Push", "arrow.up") { run("git push", app.session.gitPushCommand(path: project.path, githubToken: app.githubToken)) }
                            action("Open Terminal", "terminal") { tab = .terminal }
                            if project.pm2Target != nil || project.dockerName != nil {
                                action("Debug Container", "ladybug", .outline) { showContainerDebugger = true }
                            }
                            if project.needsPm2 {
                                action("Assign PM2 Process", "link", .outline) { Task { await openPm2Picker() } }
                            }
                            ForEach(shellScripts) { s in
                                action("Run \(s.name)", "play.fill", .outline) {
                                    runShellScript(s)
                                }
                            }
                            action("Delete Project", "trash", .destructive, run: onDelete)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private var envPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Environment Configuration (.env)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(STT.zinc100)
                    Text("\(project.path)/.env · ⌘/ Comment · ⌘S Save")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(title: "Backup .env", symbol: "arrow.down.doc", kind: .outline) {
                    Task { await runEnvBackup() }
                }
                STTButton(title: "Check .env.example", symbol: "checkmark.seal", kind: .outline) {
                    Task { await runEnvValidate() }
                }
                STTButton(title: "Reload", symbol: "arrow.clockwise", kind: .ghost) { Task { await loadEnv() } }
                STTButton(title: "Save .env", symbol: "checkmark", kind: .primary, enabled: envText != envSaved && !envBusy, loading: envBusy) {
                    Task { await saveEnv() }
                }
            }
            if let envBackupMsg {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(STT.emerald)
                    Text(envBackupMsg).font(STT.monoXs).foregroundStyle(STT.zinc300)
                }
                .padding(8)
                .background(STT.zinc800)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if let envValidationResult {
                VStack(alignment: .leading, spacing: 6) {
                    if envValidationResult.missing.isEmpty && envValidationResult.extra.isEmpty {
                        Text("✅ All environment variables match .env.example perfectly.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                    } else {
                        if !envValidationResult.missing.isEmpty {
                            Text("⚠️ Missing keys from .env.example: \(envValidationResult.missing.joined(separator: ", "))")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.rose)
                        }
                        if !envValidationResult.extra.isEmpty {
                            Text("ℹ️ Extra keys not in .env.example: \(envValidationResult.extra.joined(separator: ", "))")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.cyan)
                        }
                    }
                }
                .padding(8)
                .background(STT.zinc800)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if let envError { ErrorBanner(text: envError) }
            CodeEditorView(
                text: $envText,
                language: .env,
                fontSize: 12,
                showLineNumbers: true,
                onSave: {
                    if envText != envSaved && !envBusy {
                        Task { await saveEnv() }
                    }
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(24)
    }


    private var filesPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                STTSearchField(text: $fileSearchQuery, placeholder: "Search files in folder…", width: 240)
                Spacer()
                let targetPath = currentFilesPath.isEmpty ? project.path : currentFilesPath
                STTButton(title: "Open Terminal", symbol: "terminal", kind: .outline) {
                    app.openTerminal(workingDirectory: targetPath)
                }
                .help("Open Terminal at \(targetPath)")
                STTButton(title: "Terminal.app", symbol: "square.and.arrow.up.forward", kind: .ghost) {
                    app.openNativeTerminal(workingDirectory: targetPath)
                }
                .help("Open macOS Terminal.app at \(targetPath)")
                STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost) {
                    Task { await loadFiles() }
                }
            }

            // Breadcrumb Navigation Bar & Up Button
            HStack(spacing: 8) {
                if !currentFilesPath.isEmpty && currentFilesPath != project.path {
                    Button {
                        let parent = (currentFilesPath as NSString).deletingLastPathComponent
                        let target = parent.count >= project.path.count ? parent : project.path
                        Task { await loadFiles(path: target) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Up")
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(STT.zinc300)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(STT.zinc800)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("Go to parent directory")
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(fileBreadcrumbs.enumerated()), id: \.offset) { i, crumb in
                            let isLast = i == fileBreadcrumbs.count - 1
                            Button {
                                if !isLast {
                                    Task { await loadFiles(path: crumb.path) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if i == 0 {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(STT.amber)
                                    }
                                    Text(crumb.name)
                                        .font(STT.monoSm)
                                        .foregroundStyle(isLast ? STT.cyan : STT.zinc400)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(isLast)

                            if !isLast {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8))
                                    .foregroundStyle(STT.zinc600)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(STT.zinc900.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

            if let fileError { ErrorBanner(text: fileError) }

            ScrollView {
                VStack(spacing: 0) {
                    if filteredFiles.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 28))
                                .foregroundStyle(STT.zinc600)
                            Text("No files or folders here")
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc500)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        ForEach(filteredFiles) { file in
                            Button {
                                if file.isDirectory {
                                    Task { await loadFiles(path: file.path) }
                                } else {
                                    Task { await openFile(file) }
                                }
                            } label: {
                                HStack {
                                    Image(systemName: fileIcon(file.name, isDir: file.isDirectory))
                                        .foregroundStyle(file.isDirectory ? STT.amber : STT.cyan)
                                        .frame(width: 18)
                                    Text(file.name)
                                        .font(STT.monoSm)
                                        .foregroundStyle(STT.zinc200)
                                    Spacer()
                                    if file.isDirectory {
                                        HStack(spacing: 4) {
                                            Text("Folder")
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.zinc600)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(STT.zinc500)
                                        }
                                    } else {
                                        if file.name.hasSuffix(".sh") {
                                            Button {
                                                runShellFile(file)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "play.fill")
                                                        .font(.system(size: 8))
                                                    Text("Run")
                                                        .font(STT.monoXs)
                                                }
                                                .foregroundStyle(STT.emerald)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(STT.emerald.opacity(0.12))
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Run \(file.name)")
                                        }
                                        Text(Formatters.bytes(file.size))
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc600)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if file.isDirectory {
                                    Button("Open Folder") { Task { await loadFiles(path: file.path) } }
                                    Button("Open Terminal Here") { app.openTerminal(workingDirectory: file.path) }
                                    Button("Open in Terminal.app") { app.openNativeTerminal(workingDirectory: file.path) }
                                } else {
                                    let folderPath = currentFilesPath.isEmpty ? project.path : currentFilesPath
                                    Button("Open File") { Task { await openFile(file) } }
                                    Button("Open Terminal in Folder") { app.openTerminal(workingDirectory: folderPath) }
                                    Button("Open Folder in Terminal.app") { app.openNativeTerminal(workingDirectory: folderPath) }
                                }
                            }
                        }
                    }
                }
                .background(STT.card)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(24)
    }

    private var logsPane: some View {
        VStack(spacing: 0) {
            if project.pm2Target == nil && project.dockerName == nil {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 28))
                        .foregroundStyle(STT.zinc600)
                    Text("Link a PM2 process to stream live logs for this project.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc400)
                    STTButton(title: "Assign PM2 Process", symbol: "link", kind: .primary) {
                        Task { await openPm2Picker() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LiveLogPane(
                    controller: logs,
                    sources: [LogSource(id: logSource, label: logSource.isEmpty ? "logs" : logSource)],
                    selected: $logSource,
                    allowsEmptySelection: true
                ) { _ in
                    startLogs()
                }
                .padding(16)
            }
        }
    }

    private func fileIcon(_ name: String, isDir: Bool) -> String {
        if isDir { return "folder.fill" }
        let lower = name.lowercased()
        if lower == ".env" { return "key.fill" }
        if lower.hasSuffix(".sh") { return "terminal.fill" }
        if lower.hasSuffix(".json") { return "curlybraces" }
        if lower.hasSuffix(".js") || lower.hasSuffix(".ts") || lower.hasSuffix(".jsx") || lower.hasSuffix(".tsx") { return "text.badge.checkmark" }
        if lower.hasSuffix(".md") { return "doc.text.fill" }
        return "doc.text"
    }

    private func detail(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(STT.monoXs).foregroundStyle(STT.zinc600)
            Spacer()
            Text(v).font(STT.monoSm).foregroundStyle(STT.zinc300).lineLimit(1)
        }
        .padding(.top, 6)
    }

    private func action(_ title: String, _ symbol: String, _ kind: STTButton.Kind = .normal, run: @escaping () -> Void) -> some View {
        STTButton(title: title, symbol: symbol, kind: kind, action: run)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func run(_ title: String, _ command: String) {
        onRun(title, project.name, command, project.pm2Target ?? project.pm2Name)
    }

    private func runDeploy() {
        if project.needsPm2 && (project.pm2Target == nil || project.pm2Target?.isEmpty == true) {
            Task { await openPm2Picker() }
            return
        }
        run(
            project.deployLabel,
            app.session.deployCommand(
                path: project.path,
                stack: project.stack,
                pm2Target: project.pm2Target,
                githubToken: app.githubToken
            )
        )
    }

    private func pm2(_ action: String) {
        guard let target = project.pm2Target, !target.isEmpty else {
            Task { await openPm2Picker() }
            return
        }
        Task {
            do {
                _ = try await app.session.pm2Action(target: target, action: action)
                app.log("pm2 \(action)", project: project.name)
                app.showToast("PM2 \(action) \(target)")
                onRefresh()
            } catch {
                app.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Project Switcher (Branch-style Switcher)

    private var filteredOpenableProjects: [ProjectEntry] {
        let q = projectFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return availableProjects }
        return availableProjects.filter { p in
            p.name.lowercased().contains(q) ||
            p.stack.lowercased().contains(q) ||
            p.path.lowercased().contains(q) ||
            (p.branch ?? "").lowercased().contains(q)
        }
    }

    private var projectSwitcherModal: some View {
        STTModal(
            title: "Switch Project",
            subtitle: "Currently open: \(project.name) · Click any project to switch",
            width: 540,
            onClose: { showProjectSwitcher = false }
        ) {
            VStack(spacing: 12) {
                // Top search and fetch controls
                HStack(spacing: 10) {
                    STTSearchField(text: $projectFilterQuery, placeholder: "Search openable projects…", width: 280)
                    Spacer()
                    STTButton(
                        title: "Fetch & Refresh",
                        symbol: "arrow.clockwise",
                        kind: .ghost,
                        loading: loadingOpenableProjects
                    ) {
                        Task { await loadOpenableProjects() }
                    }
                }

                Divider().background(STT.border)

                // Projects List
                if loadingOpenableProjects && availableProjects.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Fetching openable projects on server…")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                        Spacer()
                    }
                    .frame(height: 220)
                } else if filteredOpenableProjects.isEmpty {
                    VStack(spacing: 6) {
                        Spacer()
                        Image(systemName: "folder.badge.questionmark")
                            .font(.system(size: 28))
                            .foregroundStyle(STT.zinc600)
                        Text("No matching projects found")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                        Spacer()
                    }
                    .frame(height: 180)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(filteredOpenableProjects) { item in
                                let isCurrent = (item.id == project.id || item.path == project.path)
                                Button {
                                    switchProject(to: item)
                                } label: {
                                    HStack(spacing: 10) {
                                        StackBadge(stack: item.stack)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(item.name)
                                                    .font(.system(size: 13, weight: isCurrent ? .bold : .semibold, design: .monospaced))
                                                    .foregroundStyle(isCurrent ? STT.cyan : STT.zinc100)

                                                StatusDot(status: item.status)

                                                if let branch = item.branch, !branch.isEmpty {
                                                    HStack(spacing: 3) {
                                                        Image(systemName: "arrow.triangle.branch")
                                                            .font(.system(size: 9))
                                                        Text(branch)
                                                            .font(.system(size: 10, design: .monospaced))
                                                    }
                                                    .foregroundStyle(STT.zinc400)
                                                }
                                            }

                                            Text(item.path)
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.zinc500)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        if let mem = item.memory, mem > 0 {
                                            Badge(text: "\(mem) MB", kind: .success)
                                        }

                                        if isCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(STT.cyan)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isCurrent ? STT.zinc800 : STT.zinc900.opacity(0.6))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(isCurrent ? STT.cyan.opacity(0.4) : STT.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 340)
                }
            }
            .padding(16)
        }
    }

    private func loadOpenableProjects() async {
        loadingOpenableProjects = true
        defer { loadingOpenableProjects = false }
        do {
            async let resultTask = app.session.browseProjectsFast(root: app.projectsRoot, path: "")
            async let pm2Task = app.session.fetchPM2Fast()
            async let dockerTask = app.session.fetchDockerFast()

            let result = try await resultTask
            var list = result.entries.filter { $0.kind == "project" }

            let pm2 = (try? await pm2Task) ?? app.cachedPM2Processes
            let docker = (try? await dockerTask) ?? app.cachedDockerContainers

            // Add PM2 processes that have a cwd outside browseProjects or custom projects
            for p in pm2 {
                let pPath = p.cwd.isEmpty ? "\(app.projectsRoot)/\(p.name)" : p.cwd
                if !list.contains(where: { $0.path == pPath || $0.name == p.name }) {
                    list.append(ProjectEntry(
                        id: p.name,
                        name: p.name,
                        kind: "project",
                        type: "pm2",
                        path: pPath,
                        relativePath: p.name,
                        branch: p.branch.isEmpty ? nil : p.branch,
                        remote: nil,
                        status: p.status,
                        childCount: 0,
                        stack: "node",
                        pm2Target: p.name
                    ))
                }
            }

            for i in list.indices {
                list[i].applyRuntime(pm2: pm2, docker: docker)
            }

            if !list.contains(where: { $0.id == project.id || $0.path == project.path }) {
                list.append(project)
            }

            availableProjects = list.sorted { $0.name.lowercased() < $1.name.lowercased() }
        } catch {
            if availableProjects.isEmpty {
                availableProjects = [project]
            }
        }
    }

    private func switchProject(to newProject: ProjectEntry) {
        guard newProject.id != project.id || newProject.path != project.path else {
            showProjectSwitcher = false
            return
        }
        showProjectSwitcher = false

        // Update project instance
        self.project = newProject
        onSelectProject?(newProject)

        // Reset project-specific caches
        currentFilesPath = newProject.path
        envText = ""
        envSaved = ""
        envError = nil
        files = []
        fileError = nil
        editing = nil
        projectScripts = []
        shellScripts = []
        gitCommits = []
        healthResult = nil
        logs.clear()

        // Reload data for the new project while PRESERVING the current active tab
        Task {
            await bootstrap()
            if tab == .env {
                await loadEnv()
            } else if tab == .files {
                await loadFiles()
            } else if tab == .logs {
                startLogs()
            }
        }
    }

    private func bootstrap() async {
        if currentFilesPath.isEmpty || !currentFilesPath.hasPrefix(project.path) {
            currentFilesPath = project.path
        }
        async let pm2Task = app.session.fetchPM2Fast()
        async let dockerTask = app.session.fetchDockerFast()
        async let scripts = app.session.fetchProjectScripts(path: project.path)
        async let shScripts = app.session.fetchProjectShellScripts(path: project.path)
        async let commits = app.session.fetchGitCommits(path: project.path)

        let pm2 = (try? await pm2Task) ?? app.cachedPM2Processes
        let docker = (try? await dockerTask) ?? app.cachedDockerContainers
        project.applyRuntime(pm2: pm2, docker: docker)
        logSource = project.pm2Target ?? project.dockerName ?? ""

        self.projectScripts = await scripts
        self.shellScripts = await shScripts
        self.gitCommits = await commits
    }

    private func runPingHealth() async {
        isPingingHealth = true
        defer { isPingingHealth = false }
        healthResult = await app.session.pingProjectHealth(url: healthPingUrl)
    }

    private func runEnvBackup() async {
        let res = await app.session.backupEnv(path: project.path)
        envBackupMsg = res.message
        if res.success {
            app.showToast(res.message)
        } else {
            app.showToast(res.message, isError: true)
        }
    }

    private func runEnvValidate() async {
        let res = await app.session.validateEnv(path: project.path)
        envValidationResult = (res.missingKeys, res.extraKeys)
        if res.missingKeys.isEmpty && res.extraKeys.isEmpty {
            app.showToast("All .env.example keys present!")
        } else if !res.missingKeys.isEmpty {
            app.showToast("Missing \(res.missingKeys.count) key(s) from .env.example", isError: true)
        }
    }

    private func runAuditDependencies() {
        let cmd = """
        cd '\(project.path)' || exit 1
        if [ -f package.json ]; then
          echo "== npm audit =="
          npm audit || true
          echo ""
          echo "== npm outdated =="
          npm outdated || true
        elif [ -f Cargo.toml ]; then
          cargo audit || true
        elif [ -f requirements.txt ]; then
          pip audit || true
        fi
        """
        onRun("Audit Dependencies", project.name, cmd, project.pm2Target ?? project.pm2Name)
    }

    private func runCleanModules() {
        let cmd = """
        cd '\(project.path)' || exit 1
        echo "== Cleaning build & modules cache =="
        rm -rf node_modules package-lock.json .next .build
        if [ -f package.json ]; then
          echo "== Reinstalling dependencies =="
          npm install
        fi
        """
        onRun("Clean & Reinstall", project.name, cmd, project.pm2Target ?? project.pm2Name)
    }


    private func openPm2Picker() async {
        pm2List = (try? await app.session.fetchPM2()) ?? []
        showPm2 = true
    }

    private func assignPm2(_ target: String) async {
        do {
            try await app.session.saveProjectMeta(id: project.id, path: project.path, pm2Target: target, runtime: "pm2")
            project.pm2Target = target
            project.pm2Name = pm2List.first(where: { $0.name == target || String($0.id) == target })?.name ?? target
            project.type = "pm2"
            showPm2 = false
            app.showToast("Linked PM2 \(target)")
            logSource = target
            if tab == .logs {
                logs.stop()
                startLogs()
            }
            onRefresh()
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadEnv() async {
        envError = nil
        do {
            envText = try await app.session.readTextFile(project.path + "/.env")
            envSaved = envText
        } catch {
            envText = ""
            envSaved = ""
            envError = "No .env yet — save to create \(project.path)/.env"
        }
    }

    private func saveEnv() async {
        envBusy = true
        defer { envBusy = false }
        do {
            try await app.session.writeTextFile(project.path + "/.env", content: envText)
            envSaved = envText
            envError = nil
            app.showToast("Saved .env")
            if project.needsPm2, project.pm2Target != nil {
                app.showToast("Restart PM2 so the app picks up env")
            }
        } catch {
            envError = error.localizedDescription
        }
    }

    private func loadFiles(path: String? = nil) async {
        let target = path ?? (currentFilesPath.isEmpty ? project.path : currentFilesPath)
        currentFilesPath = target
        do {
            files = try await app.session.listFiles(path: target)
            fileError = nil
            if target == project.path {
                self.shellScripts = await app.session.fetchProjectShellScripts(path: project.path)
            }
        } catch {
            fileError = error.localizedDescription
        }
    }

    private func runShellScript(_ script: ProjectShellScript) {
        let safePath = project.path.replacingOccurrences(of: "'", with: "'\\''")
        let safeRel = script.relativePath.replacingOccurrences(of: "'", with: "'\\''")
        let cmd = "cd '\(safePath)' && bash '\(safeRel)'"
        run("Run \(script.name)", cmd)
    }

    private func runShellFile(_ file: RemoteFile) {
        let safePath = project.path.replacingOccurrences(of: "'", with: "'\\''")
        let safeFilePath = file.path.replacingOccurrences(of: "'", with: "'\\''")
        let cmd = "cd '\(safePath)' && bash '\(safeFilePath)'"
        run("Run \(file.name)", cmd)
    }

    private func openScriptForEdit(_ script: ProjectShellScript) async {
        let file = RemoteFile(
            name: script.name,
            path: script.fullPath,
            isDirectory: false,
            size: 0,
            modified: nil,
            mode: "755"
        )
        await openFile(file)
    }

    private func openFile(_ file: RemoteFile) async {
        guard file.size < 600_000 else {
            app.showToast("File is too large to edit here", isError: true)
            return
        }
        do {
            fileText = try await app.session.readTextFile(file.path)
            editing = file
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveFile() async {
        guard let editing else { return }
        fileBusy = true
        defer { fileBusy = false }
        do {
            try await app.session.writeTextFile(editing.path, content: fileText)
            app.showToast("Saved \(editing.name)")
            self.editing = nil
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func startLogs() {
        if let target = project.pm2Target, !target.isEmpty {
            logs.start(session: app.session, command: app.session.pm2LogsCommand(target: target))
        } else if let name = project.dockerName {
            logs.start(session: app.session, command: app.session.dockerLogsCommand(id: name))
        }
    }
}


private struct Pm2PickerSheet: View {
    var processes: [PM2Process]
    var projectName: String
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var manual = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Link PM2 process")
                .font(.system(size: 15, weight: .semibold))
            Text("Choose the process for \(projectName). Saved in /var/www/serverLogs for the next deploy.")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc500)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(processes) { p in
                        Button {
                            onPick(p.name)
                            dismiss()
                        } label: {
                            HStack {
                                StatusDot(status: p.status)
                                Text(p.name).font(STT.mono).foregroundStyle(STT.zinc100)
                                Text("#\(p.id)").font(STT.monoXs).foregroundStyle(STT.zinc600)
                                Spacer()
                                Text(p.status).font(STT.monoXs).foregroundStyle(STT.zinc500)
                            }
                            .padding(10)
                            .background(STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                STTField(label: "Or enter name / id", text: $manual, placeholder: "api")
                STTButton(title: "Save", symbol: "checkmark", kind: .primary, enabled: !manual.trimmingCharacters(in: .whitespaces).isEmpty) {
                    onPick(manual.trimmingCharacters(in: .whitespaces))
                    dismiss()
                }
            }
            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .foregroundStyle(STT.zinc500)
        }
        .padding(20)
        .frame(width: 420, height: 460)
        .background(STT.card)
    }
}

private struct ProjectFileEditorSheet: View {
    var file: RemoteFile
    @Binding var text: String
    var busy: Bool
    var onSave: () -> Void
    var onRun: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private var detectedLanguage: CodeLanguage {
        CodeLanguage.detect(filename: file.name, path: file.path)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(file.path).font(STT.monoSm).foregroundStyle(STT.zinc400).lineLimit(1)
                Text(detectedLanguage.displayName)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.cyan.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Spacer()
                Text("⌘/ Comment · ⌘S Save")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                if file.name.hasSuffix(".sh"), let onRun {
                    STTButton(title: "Run Script", symbol: "play.fill", kind: .outline) {
                        onRun()
                    }
                }
                STTButton(title: "Save", symbol: "checkmark", kind: .primary, loading: busy, action: onSave)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").foregroundStyle(STT.zinc400)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            CodeEditorView(
                text: $text,
                language: detectedLanguage,
                fontSize: 12,
                showLineNumbers: true,
                onSave: {
                    if !busy { onSave() }
                }
            )
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(STT.zinc900)
    }
}

struct MergeConflictResolverSheet: View {
    @EnvironmentObject var app: AppState
    var projectPath: String
    var onResolved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var conflictInfo: MergeConflictInfo?
    @State private var selectedStrategy: ConflictStrategy = .acceptTheirs
    @State private var error: String?
    @State private var resolving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(STT.amber)
                        Text("Git Merge Conflicts Detected")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text(projectPath).font(STT.monoXs).foregroundStyle(STT.zinc500)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(STT.zinc400) }.buttonStyle(.plain)
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let conflictInfo {
                if !conflictInfo.hasConflicts {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 32)).foregroundStyle(STT.emerald)
                        Text("No active merge conflicts found in this working directory.").font(.system(size: 13)).foregroundStyle(STT.zinc300)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("CONFLICTED FILES (\(conflictInfo.conflictedFiles.count))").font(STT.monoXs).foregroundStyle(STT.amber)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(conflictInfo.conflictedFiles, id: \.self) { file in
                                    HStack {
                                        Image(systemName: "doc.triangle.fill").foregroundStyle(STT.red).font(.system(size: 12))
                                        Text(file).font(STT.monoSm).foregroundStyle(STT.zinc200)
                                        Spacer()
                                    }
                                    .padding(8)
                                    .background(STT.zinc800)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                            }
                        }
                        .frame(maxHeight: 140)

                        Text("RESOLUTION STRATEGY").font(STT.monoXs).foregroundStyle(STT.zinc400)
                        VStack(spacing: 8) {
                            ForEach(ConflictStrategy.allCases) { strat in
                                Button {
                                    selectedStrategy = strat
                                } label: {
                                    HStack {
                                        Image(systemName: selectedStrategy == strat ? "largecircle.fill.circle" : "circle")
                                            .foregroundStyle(selectedStrategy == strat ? STT.cyan : STT.zinc500)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(strat.rawValue).font(.system(size: 13, weight: .semibold)).foregroundStyle(STT.zinc100)
                                            Text(strat.description).font(STT.monoXs).foregroundStyle(STT.zinc500)
                                        }
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(selectedStrategy == strat ? STT.cyan.opacity(0.12) : STT.zinc800)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(selectedStrategy == strat ? STT.cyan.opacity(0.5) : Color.clear, lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let error { ErrorBanner(text: error) }

                        HStack {
                            Spacer()
                            STTButton(title: "Apply Strategy", symbol: "checkmark.seal.fill", kind: .primary, loading: resolving) {
                                Task { await resolve() }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 580, height: 560)
        .background(STT.card)
        .task { await check() }
    }

    private func check() async {
        loading = true
        defer { loading = false }
        do {
            conflictInfo = try await app.session.checkGitConflicts(path: projectPath)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func resolve() async {
        resolving = true
        defer { resolving = false }
        do {
            _ = try await app.session.resolveGitConflict(path: projectPath, strategy: selectedStrategy)
            app.showToast("Merge conflict resolved using \(selectedStrategy.rawValue)")
            onResolved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct RollbackHistorySheet: View {
    @EnvironmentObject var app: AppState
    var project: ProjectEntry
    var onRollback: (GitCommit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var commits: [GitCommit] = []
    @State private var loading = true
    @State private var error: String?
    @State private var targetCommit: GitCommit?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(STT.cyan)
                        Text("Deployment Rollback & History")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text("Select a previous release commit to restore for \(project.name).").font(STT.monoXs).foregroundStyle(STT.zinc500)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(STT.zinc400) }.buttonStyle(.plain)
            }

            if let error { ErrorBanner(text: error) }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if commits.isEmpty {
                Text("No git history found.").font(STT.monoSm).foregroundStyle(STT.zinc500).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(commits) { c in
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(c.shortHash)
                                            .font(STT.monoSm)
                                            .foregroundStyle(STT.cyan)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(STT.cyan.opacity(0.15))
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                        Text(c.message)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(STT.zinc100)
                                            .lineLimit(1)
                                        if c.isHEAD {
                                            Badge(text: "CURRENT RELEASE", kind: .success)
                                        }
                                    }
                                    HStack(spacing: 12) {
                                        Text(c.author).font(STT.monoXs).foregroundStyle(STT.zinc400)
                                        Text("•").foregroundStyle(STT.zinc600)
                                        Text(c.date).font(STT.monoXs).foregroundStyle(STT.zinc500)
                                    }
                                }
                                Spacer()
                                if !c.isHEAD {
                                    STTButton(title: "Rollback", symbol: "arrow.uturn.backward", kind: .outline) {
                                        targetCommit = c
                                    }
                                }
                            }
                            .padding(12)
                            .background(c.isHEAD ? STT.zinc800.opacity(0.8) : STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.isHEAD ? STT.emerald.opacity(0.4) : STT.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 540)
        .background(STT.card)
        .task { await load() }
        .alert("Confirm Rollback?", isPresented: Binding(get: { targetCommit != nil }, set: { if !$0 { targetCommit = nil } })) {
            Button("Rollback to \(targetCommit?.shortHash ?? "")", role: .destructive) {
                if let c = targetCommit {
                    onRollback(c)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) { targetCommit = nil }
        } message: {
            if let c = targetCommit {
                Text("Are you sure you want to reset \(project.name) to commit \(c.shortHash) (\"\(c.message)\")? This will reset local git state, run npm install, rebuild, and restart the process.")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            commits = try await app.session.fetchGitCommitHistory(path: project.path)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ContainerDebuggerSheet: View {
    @EnvironmentObject var app: AppState
    var containerId: String
    var type: String // "docker" or "pm2"
    var onRestart: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var diag: ContainerCrashDiagnostic?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: "ladybug.fill")
                            .foregroundStyle(STT.red)
                        Text("Container & Process Crash Debugger")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text("\(type.uppercased()) target: \(containerId)").font(STT.monoXs).foregroundStyle(STT.zinc500)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(STT.zinc400) }.buttonStyle(.plain)
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let diag {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("STATUS").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            Badge(text: diag.status, kind: .error)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("RESTARTS").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            Text("\(diag.restarts)").font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(STT.amber)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("EXIT CODE").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            Text(diag.exitCode).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(STT.red)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "lightbulb.fill").foregroundStyle(STT.amber)
                            Text("POSSIBLE ROOT CAUSE").font(STT.monoXs).tracking(1).foregroundStyle(STT.amber)
                        }
                        Text(diag.possibleCause).font(.system(size: 13, weight: .semibold)).foregroundStyle(STT.zinc100)
                        Divider().background(STT.border)
                        Text("RECOMMENDED ACTION: \(diag.recommendedFix)").font(STT.monoXs).foregroundStyle(STT.zinc300)
                    }
                    .padding(12)
                    .background(STT.amber.opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.3), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    HStack {
                        Text("STDERR / CRASH LOG TAIL").font(STT.monoXs).foregroundStyle(STT.zinc400)
                        Spacer()
                        if !diag.lastLogTail.isEmpty {
                            STTCopyButton(text: diag.lastLogTail, label: "Copy Log", copiedLabel: "Copied!")
                        }
                    }
                    ScrollView {
                        Text(diag.lastLogTail)
                            .font(STT.mono)
                            .foregroundStyle(STT.red.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .background(STT.zinc900)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxHeight: 180)

                    HStack(spacing: 10) {
                        STTButton(title: "Restart Target", symbol: "arrow.clockwise", kind: .primary) {
                            onRestart()
                            dismiss()
                        }
                        Spacer()
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .background(STT.card)
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        diag = await app.session.fetchContainerCrashLogs(id: containerId, type: type)
    }
}
