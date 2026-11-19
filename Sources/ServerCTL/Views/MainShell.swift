import SwiftUI

struct MainShell: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var terminalJobs: TerminalJobCenter

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                UnifiedTopStatusStrip()
                HStack(spacing: 0) {
                    SidebarView()
                    Group {
                        switch app.page {
                        case .dashboard: DashboardView()
                        case .files: FilesView()
                        case .projects: ProjectsView()
                        case .pm2: PM2View()
                        case .benchmark: BenchmarkView()
                        case .docker: DockerView()
                        case .mongo: MongoView()
                        case .valkey: ValkeyView()
                        case .nginx: NginxView()
                        case .terminal: TerminalScreen()
                        case .sessions: SessionsView()
                        case .tunnels: TunnelsView()
                        case .settings: SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(STT.bg)
                }
            }
            .background(STT.bg)
            .overlay(alignment: .bottomTrailing) {
                FloatingTerminalJobDock()
                    .padding(.trailing, 20)
                    .padding(.bottom, 20)
            }

            // Global foreground terminal modal when focused
            if let job = terminalJobs.focusedJob {
                STTModal(
                    title: job.title,
                    subtitle: job.project,
                    width: 880,
                    height: 580,
                    closeTooltip: "Minimize to floating window (keeps running)",
                    onClose: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            terminalJobs.minimize(job)
                        }
                    }
                ) {
                    JobTerminalPane(
                        controller: job.logs,
                        projectPath: job.projectPath,
                        projectName: job.project,
                        pm2Target: job.pm2Target,
                        jobKind: job.kind,
                        initialCommand: job.command,
                        onCancel: {
                            terminalJobs.cancel(job)
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                terminalJobs.dismiss(job)
                            }
                        },
                        onMinimize: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                terminalJobs.minimize(job)
                            }
                        }
                    )
                    .padding(12)
                }
                .zIndex(100)
            }
        }
    }
}

struct UnifiedTopStatusStrip: View {
    @EnvironmentObject var app: AppState

    var showEnv: Bool { app.serverColor != .slate }
    var showRoot: Bool { app.sudoActive }
    var isVisible: Bool { showEnv || showRoot }

    var body: some View {
        if isVisible {
            HStack(spacing: 8) {
                if showEnv {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(app.serverColor.color)
                            .frame(width: 7, height: 7)
                        if !app.serverColor.envTag.isEmpty {
                            Text(app.serverColor.envTag)
                                .font(STT.monoXs)
                                .fontWeight(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(app.serverColor.color.opacity(0.22))
                                .foregroundStyle(app.serverColor.color)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3)
                                        .stroke(app.serverColor.color.opacity(0.4), lineWidth: 0.5)
                                )
                        }
                        Text(app.serverTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(STT.zinc200)
                    }
                }

                if showEnv && showRoot {
                    Text("·")
                        .foregroundStyle(STT.zinc600)
                }

                if showRoot {
                    HStack(spacing: 5) {
                        Image(systemName: "shield.checkered")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(STT.amber)
                        Text("ROOT PRIVILEGES ACTIVE")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .tracking(0.5)
                            .foregroundStyle(STT.amber)
                        Text("· full access")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.zinc500)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if showRoot {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8))
                            Text("sudo: root")
                                .font(STT.monoXs)
                        }
                        .foregroundStyle(STT.amber)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(STT.amber.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(STT.amber.opacity(0.25), lineWidth: 0.5))
                    }

                    Text(app.connectionLabel)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                showEnv && app.serverColor == .red
                    ? Color(red: 26 / 255, green: 10 / 255, blue: 12 / 255)
                    : (showRoot
                        ? Color(red: 22 / 255, green: 18 / 255, blue: 12 / 255)
                        : Color(red: 16 / 255, green: 16 / 255, blue: 19 / 255))
            )
            .overlay(alignment: .bottom) {
                (showEnv ? app.serverColor.color : STT.amber)
                    .opacity(0.25)
                    .frame(height: 1)
            }
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dockerTasks: DockerTaskCenter

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(app.serverColor != .slate ? app.serverColor.color : (app.sudoActive ? STT.amber : STT.cyan))
                        .frame(width: 22, height: 22)
                    Image(systemName: app.sudoActive ? "shield.fill" : "bolt.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255))
                }
                if !app.sidebarCollapsed {
                    Text("OpsDeck")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)

                    if app.serverColor != .slate && !app.serverColor.envTag.isEmpty {
                        Text(app.serverColor.envTag)
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(app.serverColor.color.opacity(0.18))
                            .foregroundStyle(app.serverColor.color)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(app.serverColor.color.opacity(0.35), lineWidth: 0.5))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if app.sudoActive {
                        HStack(spacing: 2) {
                            Image(systemName: "shield.fill").font(.system(size: 7))
                            Text("ROOT").font(STT.monoXs).fontWeight(.bold)
                        }
                        .foregroundStyle(STT.amber)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(STT.amber.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(STT.amber.opacity(0.3), lineWidth: 1))
                        .lineLimit(1)
                        .fixedSize()
                    }
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { app.sidebarCollapsed.toggle() }
                } label: {
                    Image(systemName: app.sidebarCollapsed ? "sidebar.left" : "sidebar.right")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc600)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(navPages) { page in
                        navRow(page)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }

            VStack(alignment: .leading, spacing: 8) {
                if !app.sidebarCollapsed {
                    Text(app.connectionLabel)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    Circle().fill(app.sudoActive ? STT.amber : STT.emerald).frame(width: 7, height: 7)
                    if !app.sidebarCollapsed {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.displayUser)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(STT.zinc200)
                                .lineLimit(1)
                            if app.sudoActive {
                                HStack(spacing: 3) {
                                    Image(systemName: "shield.checkered").font(.system(size: 8))
                                    Text("root (sudo)").font(STT.monoXs).fontWeight(.semibold)
                                }
                                .foregroundStyle(STT.amber)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        app.disconnect()
                    } label: {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc600)
                    }
                    .buttonStyle(.plain)
                    .help("Disconnect")
                }
            }
            .padding(12)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
        .frame(width: app.sidebarCollapsed ? 56 : 228)
        .background(STT.sidebar)
        .overlay(alignment: .trailing) { STT.border.frame(width: 1) }
    }

    private var navPages: [Page] {
        Page.allCases.filter {
            ($0 != .mongo || app.mongoAvailable) &&
            ($0 != .valkey || app.valkeyAvailable)
        }
    }

    private func navRow(_ page: Page) -> some View {
        let active = app.page == page
        return Button {
            if page != app.page {
                app.projectReturnPage = nil
            }
            app.page = page
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 16)
                if !app.sidebarCollapsed {
                    Text(page.title).font(.system(size: 13, weight: .medium))
                }
                if page == .docker, dockerTasks.hasRunning {
                    Circle()
                        .fill(STT.amber)
                        .frame(width: 6, height: 6)
                        .shadow(color: STT.amber.opacity(0.85), radius: 3)
                }
                if page == .sessions && !app.activeSessions.isEmpty {
                    HStack(spacing: 3) {
                        Circle().fill(STT.emerald).frame(width: 5, height: 5)
                        if !app.sidebarCollapsed {
                            Text("\(app.activeSessions.count)")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.emerald)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(STT.emerald.opacity(0.14))
                    .clipShape(Capsule())
                }
                if page == .tunnels && app.tunnelManager.activeCount > 0 {
                    HStack(spacing: 3) {
                        Circle().fill(STT.emerald).frame(width: 5, height: 5)
                        if !app.sidebarCollapsed {
                            Text("\(app.tunnelManager.activeCount)")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.emerald)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(STT.emerald.opacity(0.14))
                    .clipShape(Capsule())
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(active ? app.accent : STT.zinc500)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(active ? STT.zinc800 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(page.title)
    }
}
