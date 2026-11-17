import SwiftUI

struct TunnelsView: View {
    @EnvironmentObject var app: AppState
    @State private var showAddSheet = false
    @State private var tunnelToEdit: SSHTunnel? = nil
    @State private var tunnelToDelete: SSHTunnel? = nil
    @State private var testingTunnelId: UUID? = nil
    @State private var testResult: (id: UUID, success: Bool, message: String)? = nil
    @State private var togglingTunnelId: UUID? = nil
    @State private var filterType: SSHTunnelType? = nil
    @State private var searchText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            filterBar

            ScrollView {
                VStack(spacing: 16) {
                    quickPresetsSection
                    detectedPortsSection

                    if filteredTunnels.isEmpty {
                        emptyState
                    } else {
                        tunnelsListSection
                    }
                }
                .padding(16)
            }
        }
        .background(STT.bg)
        .sheet(isPresented: $showAddSheet) {
            TunnelEditSheet(
                tunnel: nil,
                serverKey: app.currentServerKey,
                onSave: { newTunnel, startImmediately in
                    app.tunnelManager.addOrUpdateTunnel(newTunnel)
                    if startImmediately && app.isConnected {
                        Task {
                            do {
                                try await app.tunnelManager.startTunnel(newTunnel, session: app.session)
                                app.showToast("Tunnel started")
                            } catch {
                                app.showToast("Failed to start tunnel: \(error.localizedDescription)", isError: true)
                            }
                        }
                    }
                }
            )
        }
        .sheet(item: $tunnelToEdit) { tunnel in
            TunnelEditSheet(
                tunnel: tunnel,
                serverKey: app.currentServerKey,
                onSave: { updatedTunnel, startImmediately in
                    app.tunnelManager.addOrUpdateTunnel(updatedTunnel)
                    if startImmediately && app.isConnected && !app.tunnelManager.status(for: updatedTunnel.id).isActive {
                        Task {
                            do {
                                try await app.tunnelManager.startTunnel(updatedTunnel, session: app.session)
                                app.showToast("Tunnel updated & started")
                            } catch {
                                app.showToast("Failed to start tunnel: \(error.localizedDescription)", isError: true)
                            }
                        }
                    } else {
                        app.showToast("Tunnel saved")
                    }
                }
            )
        }
        .confirmationDialog(
            "Delete Tunnel",
            isPresented: Binding(
                get: { tunnelToDelete != nil },
                set: { if !$0 { tunnelToDelete = nil } }
            ),
            titleVisibility: .visible,
            actions: {
                if let t = tunnelToDelete {
                    Button("Delete \(t.name)", role: .destructive) {
                        Task {
                            await app.tunnelManager.deleteTunnel(id: t.id, session: app.session)
                            app.showToast("Tunnel deleted")
                            tunnelToDelete = nil
                        }
                    }
                    Button("Cancel", role: .cancel) { tunnelToDelete = nil }
                }
            },
            message: {
                if let t = tunnelToDelete {
                    Text("Are you sure you want to delete '\(t.name)'? If it is currently running, it will be stopped immediately.")
                }
            }
        )
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(app.accent.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(app.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("SSH Tunnels & Port Forwarding")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(STT.zinc100)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(app.tunnelManager.activeCount > 0 ? STT.emerald : STT.zinc500)
                            .frame(width: 6, height: 6)
                        Text("\(app.tunnelManager.activeCount) ACTIVE")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(app.tunnelManager.activeCount > 0 ? STT.emerald : STT.zinc400)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((app.tunnelManager.activeCount > 0 ? STT.emerald : STT.zinc700).opacity(0.14))
                    .clipShape(Capsule())

                    Text("\(app.tunnelManager.tunnels.count) CONFIGURED")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }

                Text("Securely forward local Mac ports to remote databases, web services & internal VPC networks without firewall exposure")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
            }

            Spacer()

            if app.tunnelManager.activeCount > 0 {
                STTButton(title: "Stop All", symbol: "stop.fill", kind: .destructive) {
                    Task {
                        await app.tunnelManager.stopAll(session: app.session)
                        app.showToast("All active tunnels stopped")
                    }
                }
            }

            STTButton(title: "New Tunnel", symbol: "plus", kind: .primary) {
                showAddSheet = true
            }
        }
        .padding(16)
        .background(STT.card)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                TextField("Search tunnels by name, port, or host...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc100)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.border, lineWidth: 1))
            .frame(maxWidth: 320)

            Spacer()

            HStack(spacing: 4) {
                filterButton(title: "All", type: nil)
                ForEach(SSHTunnelType.allCases) { type in
                    filterButton(title: type.badgeText, type: type)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(STT.sidebar)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private func filterButton(title: String, type: SSHTunnelType?) -> some View {
        let isSelected = filterType == type
        return Button {
            filterType = type
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isSelected ? STT.zinc800 : Color.clear)
                .foregroundStyle(isSelected ? STT.zinc100 : STT.zinc400)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private var filteredTunnels: [SSHTunnel] {
        app.tunnelManager.tunnels.filter { t in
            if let f = filterType, t.type != f { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let matchesName = t.name.lowercased().contains(q)
                let matchesLocalPort = "\(t.localPort)".contains(q)
                let matchesRemotePort = "\(t.remotePort)".contains(q)
                let matchesRemoteHost = t.remoteHost.lowercased().contains(q)
                return matchesName || matchesLocalPort || matchesRemotePort || matchesRemoteHost
            }
            return true
        }
    }

    // MARK: - Quick Presets Section

    private var quickPresetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("1-CLICK PRESETS")
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .foregroundStyle(STT.zinc400)
                Spacer()
                Text("Preconfigured for common tools & databases")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(SSHTunnelPreset.allPresets) { preset in
                        presetCard(preset)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    private func presetCard(_ preset: SSHTunnelPreset) -> some View {
        Button {
            applyPreset(preset)
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(preset.color.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: preset.icon)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(preset.color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(STT.zinc200)
                    Text(verbatim: preset.type == .dynamic ? ":\(Formatters.digits(preset.localPort)) SOCKS5" : (preset.type == .local ? ":\(Formatters.digits(preset.localPort)) ➔ :\(Formatters.digits(preset.remotePort))" : ":\(Formatters.digits(preset.remotePort)) ➔ :\(Formatters.digits(preset.localPort))"))
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }

                Image(systemName: "plus.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(STT.bg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(preset.hint)
    }

    private func applyPreset(_ preset: SSHTunnelPreset) {
        // If tunnel with same port already exists, start it or notify
        if let existing = app.tunnelManager.tunnels.first(where: { $0.remotePort == preset.remotePort && $0.type == preset.type }) {
            if !app.tunnelManager.status(for: existing.id).isActive && app.isConnected {
                Task {
                    try? await app.tunnelManager.startTunnel(existing, session: app.session)
                    app.showToast("Started existing tunnel for \(preset.name)")
                }
            } else {
                app.showToast("Tunnel for \(preset.name) is already configured")
            }
            return
        }

        let newTunnel = SSHTunnel(
            name: preset.name,
            type: preset.type,
            localHost: "127.0.0.1",
            localPort: preset.localPort,
            remoteHost: preset.remoteHost.isEmpty ? "localhost" : preset.remoteHost,
            remotePort: preset.remotePort,
            autoConnect: false,
            serverId: app.currentServerKey,
            notes: preset.hint
        )
        app.tunnelManager.addOrUpdateTunnel(newTunnel)

        if app.isConnected {
            Task {
                do {
                    try await app.tunnelManager.startTunnel(newTunnel, session: app.session)
                    app.showToast("Added and connected \(preset.name) tunnel!")
                } catch {
                    app.showToast("Added \(preset.name) (stopped: \(error.localizedDescription))", isError: true)
                }
            }
        } else {
            app.showToast("Added \(preset.name) preset. Connect SSH to start.")
        }
    }

    // MARK: - Detected Ports Section

    @ViewBuilder
    private var detectedPortsSection: some View {
        if !app.listeningPorts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.cyan)
                    Text("DETECTED ON SERVER (\(app.listeningPorts.count) ACTIVE PORTS)")
                        .font(STT.monoXs)
                        .fontWeight(.bold)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                    Text("Click any port to create an instant local tunnel")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(app.listeningPorts) { p in
                            detectedPortChip(p)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(14)
            .background(STT.card)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        }
    }

    private func detectedPortChip(_ p: ListeningPortInfo) -> some View {
        let isConfigured = app.tunnelManager.tunnels.contains(where: { $0.remotePort == p.port && $0.type == .local })
        return Button {
            app.openTunnelForPort(p.port, name: "\(p.processName) (:\(p.port))")
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(isConfigured ? STT.emerald : STT.cyan)
                    .frame(width: 5, height: 5)
                Text(verbatim: ":\(Formatters.digits(p.port))")
                    .font(STT.monoSmBold)
                    .foregroundStyle(STT.zinc100)
                Text(p.processName)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
                Image(systemName: isConfigured ? "checkmark" : "arrow.triangle.swap")
                    .font(.system(size: 9))
                    .foregroundStyle(isConfigured ? STT.emerald : STT.cyan)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(STT.bg)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(isConfigured ? STT.emerald.opacity(0.4) : STT.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Forward remote port \(p.port) (\(p.processName)) to local Mac port \(p.port)")
    }

    // MARK: - Tunnels List Section

    private var tunnelsListSection: some View {
        VStack(spacing: 12) {
            ForEach(filteredTunnels) { tunnel in
                tunnelCard(tunnel)
            }
        }
    }

    private func tunnelCard(_ tunnel: SSHTunnel) -> some View {
        let status = app.tunnelManager.status(for: tunnel.id)
        let isToggling = togglingTunnelId == tunnel.id
        let isTesting = testingTunnelId == tunnel.id

        return VStack(alignment: .leading, spacing: 12) {
            // Top Row
            HStack(spacing: 10) {
                // Type badge
                HStack(spacing: 4) {
                    Image(systemName: tunnel.type.symbol)
                        .font(.system(size: 10, weight: .bold))
                    Text(tunnel.type.badgeText)
                        .font(STT.monoXs)
                        .fontWeight(.bold)
                }
                .foregroundStyle(tunnel.serviceColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(tunnel.serviceColor.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(tunnel.serviceColor.opacity(0.3), lineWidth: 1))

                Text(tunnel.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(STT.zinc100)

                if tunnel.autoConnect {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").font(.system(size: 8))
                        Text("AUTO-START").font(STT.monoXs).fontWeight(.semibold)
                    }
                    .foregroundStyle(STT.amber)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(STT.amber.opacity(0.1))
                    .clipShape(Capsule())
                }

                Spacer()

                // Status Pill
                statusBadge(status)
            }

            // Route Diagram Row
            routeDiagram(tunnel, status: status)

            // Connection Details & Helpers Row
            HStack(spacing: 12) {
                if let uri = tunnel.connectionURI {
                    HStack(spacing: 4) {
                        Text("Connect URI:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                        Text(uri)
                            .font(STT.monoXs)
                            .fontWeight(.semibold)
                            .foregroundStyle(STT.zinc300)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(uri, forType: .string)
                            app.showToast("Copied URI: \(uri)")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundStyle(STT.zinc500)
                        }
                        .buttonStyle(.plain)
                        .help("Copy connection URI")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                if let url = tunnel.webURL, status.isActive {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "safari")
                                .font(.system(size: 11))
                            Text("Open in Browser")
                                .font(STT.monoXs)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(STT.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(STT.cyan.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }

                if let test = testResult, test.id == tunnel.id {
                    HStack(spacing: 4) {
                        Image(systemName: test.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(test.success ? STT.emerald : STT.red)
                        Text(test.message)
                            .font(STT.monoXs)
                            .foregroundStyle(test.success ? STT.emerald : STT.red)
                    }
                }

                Spacer()

                // Action Buttons
                HStack(spacing: 6) {
                    // Test button
                    if tunnel.type == .local && status.isActive {
                        STTButton(
                            title: "Test",
                            symbol: "waveform.path.ecg",
                            kind: .ghost,
                            loading: isTesting
                        ) {
                            runConnectivityTest(tunnel)
                        }
                        .help("Test if local port responds")
                    }

                    // Copy CLI Command
                    STTButton(title: "Copy CLI", symbol: "terminal", kind: .ghost) {
                        let cmd = tunnel.cliCommand(
                            username: app.username,
                            host: app.host,
                            port: app.port,
                            keyPath: app.authMethod == .pemKey ? app.keyPath : nil
                        )
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        app.showToast("Copied CLI command: \(cmd)")
                    }
                    .help("Copy equivalent OpenSSH terminal command")

                    // Edit
                    STTButton(title: "", symbol: "pencil", kind: .ghost) {
                        tunnelToEdit = tunnel
                    }
                    .help("Edit tunnel configuration")

                    // Delete
                    STTButton(title: "", symbol: "trash", kind: .ghost) {
                        tunnelToDelete = tunnel
                    }
                    .help("Delete tunnel")

                    // Connect / Disconnect Toggle
                    STTButton(
                        title: status.isActive ? "Stop" : "Connect",
                        symbol: status.isActive ? "stop.fill" : "play.fill",
                        kind: status.isActive ? .destructive : .primary,
                        loading: isToggling
                    ) {
                        toggleTunnel(tunnel)
                    }
                }
            }

            // Error display if present
            if case .error(let msg) = status {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.red)
                    Text(msg)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.red)
                        .lineLimit(2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(STT.red.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(14)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(status.isActive ? tunnel.serviceColor.opacity(0.4) : STT.border, lineWidth: 1)
        )
    }

    private func routeDiagram(_ tunnel: SSHTunnel, status: SSHTunnelStatus) -> some View {
        HStack(spacing: 12) {
            // Source Card
            HStack(spacing: 6) {
                Image(systemName: tunnel.type == .remote ? "server.rack" : "laptopcomputer")
                    .font(.system(size: 12))
                    .foregroundStyle(status.isActive ? tunnel.serviceColor : STT.zinc400)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tunnel.type == .remote ? "Remote Server" : "My Mac (Local)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(STT.zinc400)
                    Text(verbatim: tunnel.type == .remote ? ":\(Formatters.digits(tunnel.remotePort))" : "\(tunnel.localHost):\(Formatters.digits(tunnel.localPort))")
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc100)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(STT.bg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

            // Arrow with encrypted SSH label
            HStack(spacing: 4) {
                Rectangle()
                    .fill(status.isActive ? tunnel.serviceColor : STT.zinc700)
                    .frame(height: 1.5)

                HStack(spacing: 3) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 9))
                    Text(tunnel.type == .dynamic ? "SOCKS5 PROXY" : "SSH TUNNEL")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(status.isActive ? tunnel.serviceColor : STT.zinc500)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(STT.bg)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(status.isActive ? tunnel.serviceColor.opacity(0.4) : STT.border, lineWidth: 1))

                Rectangle()
                    .fill(status.isActive ? tunnel.serviceColor : STT.zinc700)
                    .frame(height: 1.5)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(status.isActive ? tunnel.serviceColor : STT.zinc600)
            }
            .frame(maxWidth: .infinity)

            // Destination Card
            HStack(spacing: 6) {
                Image(systemName: tunnel.type == .dynamic ? "globe" : (tunnel.type == .remote ? "laptopcomputer" : "server.rack"))
                    .font(.system(size: 12))
                    .foregroundStyle(status.isActive ? tunnel.serviceColor : STT.zinc400)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tunnel.type == .dynamic ? "Remote VPC / Internet" : (tunnel.type == .remote ? "My Mac (Local)" : "Remote Server"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(STT.zinc400)
                    Text(verbatim: tunnel.type == .dynamic ? "Dynamic Route" : (tunnel.type == .remote ? "\(tunnel.localHost):\(Formatters.digits(tunnel.localPort))" : "\(tunnel.remoteHost):\(Formatters.digits(tunnel.remotePort))"))
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc100)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(STT.bg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        }
    }

    private func statusBadge(_ status: SSHTunnelStatus) -> some View {
        HStack(spacing: 5) {
            switch status {
            case .active(let startedAt):
                Circle()
                    .fill(STT.emerald)
                    .frame(width: 7, height: 7)
                    .shadow(color: STT.emerald.opacity(0.8), radius: 3)
                Text("CONNECTED")
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .foregroundStyle(STT.emerald)
                Text("· \(timeElapsed(from: startedAt))")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
            case .starting:
                ProgressView().controlSize(.small)
                Text("STARTING…")
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .foregroundStyle(STT.amber)
            case .stopped:
                Circle().fill(STT.zinc600).frame(width: 7, height: 7)
                Text("STOPPED")
                    .font(STT.monoXs)
                    .fontWeight(.semibold)
                    .foregroundStyle(STT.zinc500)
            case .error:
                Circle().fill(STT.red).frame(width: 7, height: 7)
                Text("ERROR")
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .foregroundStyle(STT.red)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(STT.bg)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(STT.border, lineWidth: 1))
    }

    private func timeElapsed(from date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return "\(diff)s" }
        let mins = diff / 60
        let secs = diff % 60
        return "\(mins)m \(secs)s"
    }

    // MARK: - Actions

    private func toggleTunnel(_ tunnel: SSHTunnel) {
        guard app.isConnected else {
            app.showToast("Cannot toggle tunnel: SSH is not connected", isError: true)
            return
        }
        togglingTunnelId = tunnel.id
        Task {
            do {
                try await app.tunnelManager.toggleTunnel(tunnel, session: app.session)
                let active = app.tunnelManager.status(for: tunnel.id).isActive
                app.showToast(active ? "Connected \(tunnel.name) on port \(tunnel.localPort)" : "Stopped \(tunnel.name)")
            } catch {
                app.showToast("Tunnel error: \(error.localizedDescription)", isError: true)
            }
            togglingTunnelId = nil
        }
    }

    private func runConnectivityTest(_ tunnel: SSHTunnel) {
        testingTunnelId = tunnel.id
        Task {
            let ok = await app.tunnelManager.testConnectivity(tunnel: tunnel)
            testResult = (
                id: tunnel.id,
                success: ok,
                message: ok ? "Local port \(tunnel.localPort) responds" : "Port \(tunnel.localPort) did not answer"
            )
            testingTunnelId = nil
            // Clear message after 4s
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if testResult?.id == tunnel.id { testResult = nil }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(app.accent.opacity(0.1))
                    .frame(width: 64, height: 64)
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(app.accent)
            }

            VStack(spacing: 4) {
                Text(searchText.isEmpty ? "No SSH Tunnels Configured" : "No Tunnels Match Query")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.zinc200)
                Text(searchText.isEmpty ? "Create a tunnel to securely connect local tools (MongoDB Compass, RedisInsight, DBeaver, Web Browser) to private ports on your server." : "Try clearing your search term or filter.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if searchText.isEmpty {
                STTButton(title: "Create Tunnel", symbol: "plus", kind: .primary) {
                    showAddSheet = true
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
    }
}

// MARK: - Add / Edit Sheet Modal

struct TunnelEditSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var app: AppState

    var tunnel: SSHTunnel?
    var serverKey: String
    var onSave: (SSHTunnel, Bool) -> Void

    @State private var name: String = ""
    @State private var type: SSHTunnelType = .local
    @State private var localHost: String = "127.0.0.1"
    @State private var localPortText: String = "3000"
    @State private var remoteHost: String = "localhost"
    @State private var remotePortText: String = "3000"
    @State private var autoConnect: Bool = false
    @State private var notes: String = ""
    @State private var portConflict: PortConflictInfo? = nil
    @State private var checkingPort: Bool = false

    init(tunnel: SSHTunnel?, serverKey: String, onSave: @escaping (SSHTunnel, Bool) -> Void) {
        self.tunnel = tunnel
        self.serverKey = serverKey
        self.onSave = onSave

        if let t = tunnel {
            _name = State(initialValue: t.name)
            _type = State(initialValue: t.type)
            _localHost = State(initialValue: t.localHost)
            _localPortText = State(initialValue: "\(t.localPort)")
            _remoteHost = State(initialValue: t.remoteHost)
            _remotePortText = State(initialValue: "\(t.remotePort)")
            _autoConnect = State(initialValue: t.autoConnect)
            _notes = State(initialValue: t.notes)
        }
    }

    var localPort: Int { Int(localPortText) ?? 0 }
    var remotePort: Int { Int(remotePortText) ?? 0 }

    var previewTunnel: SSHTunnel {
        SSHTunnel(
            id: tunnel?.id ?? UUID(),
            name: name.isEmpty ? "New Tunnel" : name,
            type: type,
            localHost: localHost.isEmpty ? "127.0.0.1" : localHost,
            localPort: localPort,
            remoteHost: remoteHost.isEmpty ? "localhost" : remoteHost,
            remotePort: remotePort,
            autoConnect: autoConnect,
            serverId: serverKey,
            notes: notes
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tunnel == nil ? "Create SSH Tunnel" : "Edit SSH Tunnel")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                    Text("Configure port forwarding parameters and behavior")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc400)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(STT.card)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Forwarding Mode Picker
                    VStack(alignment: .leading, spacing: 8) {
                        Text("FORWARDING MODE")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.zinc400)

                        HStack(spacing: 8) {
                            ForEach(SSHTunnelType.allCases) { t in
                                modeOption(t)
                            }
                        }

                        Text(type.summary)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                            .padding(.top, 2)
                    }

                    // Name
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TUNNEL NAME")
                            .font(STT.monoXs)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.zinc400)
                        TextField("e.g. MongoDB Compass, Redis Cache, PM2 Web", text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(8)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }

                    // Ports row
                    HStack(spacing: 12) {
                        // Local Port
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(type == .remote ? "MAC LOCAL PORT (SOURCE)" : "MAC LOCAL PORT (BIND)")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .foregroundStyle(STT.zinc400)
                                Spacer()
                                if let conflict = portConflict, conflict.inUse && (type == .local || type == .dynamic) {
                                    Text("Occupied by '\(conflict.processName ?? "app")'")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.amber)
                                }
                            }

                            TextField("e.g. 27017, 3000, 1080", text: $localPortText)
                                .textFieldStyle(.plain)
                                .font(STT.monoSm)
                                .padding(8)
                                .background(STT.zinc900)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(portConflict?.inUse == true ? STT.amber : STT.border, lineWidth: 1)
                                )
                                .onChange(of: localPortText) { _, newV in
                                    checkPortConflict(Int(newV) ?? 0)
                                }
                        }

                        if type != .dynamic {
                            // Remote Port
                            VStack(alignment: .leading, spacing: 6) {
                                Text(type == .remote ? "SERVER PORT (BIND)" : "REMOTE SERVER PORT")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .foregroundStyle(STT.zinc400)

                                TextField("e.g. 27017, 6379, 80", text: $remotePortText)
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(8)
                                    .background(STT.zinc900)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                            }
                        }
                    }

                    // Advanced Bind Hosts (if not dynamic)
                    if type != .dynamic {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("LOCAL BIND HOST")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .foregroundStyle(STT.zinc400)
                                TextField("127.0.0.1", text: $localHost)
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(8)
                                    .background(STT.zinc900)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("REMOTE TARGET HOST")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .foregroundStyle(STT.zinc400)
                                TextField("localhost", text: $remoteHost)
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(8)
                                    .background(STT.zinc900)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                            }
                        }
                    }

                    // Auto connect toggle
                    Toggle(isOn: $autoConnect) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-start when connecting to server")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(STT.zinc200)
                            Text("Whenever SSH connection is established, this tunnel is automatically forwarded")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(STT.cyan)

                    // Generated CLI command preview
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("EQUIVALENT OPENSSH COMMAND")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.zinc400)
                            Spacer()
                            Button {
                                let cmd = previewTunnel.cliCommand(
                                    username: app.username,
                                    host: app.host,
                                    port: app.port,
                                    keyPath: app.authMethod == .pemKey ? app.keyPath : nil
                                )
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(cmd, forType: .string)
                                app.showToast("Copied command")
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "doc.on.doc").font(.system(size: 10))
                                    Text("Copy").font(STT.monoXs)
                                }
                                .foregroundStyle(STT.cyan)
                            }
                            .buttonStyle(.plain)
                        }

                        Text(previewTunnel.cliCommand(
                            username: app.username,
                            host: app.host,
                            port: app.port,
                            keyPath: app.authMethod == .pemKey ? app.keyPath : nil
                        ))
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc950)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
                .padding(16)
            }

            // Bottom Buttons
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc400)

                Spacer()

                STTButton(title: "Save Only", kind: .normal) {
                    save(startImmediately: false)
                }

                STTButton(title: "Save & Connect Now", kind: .primary) {
                    save(startImmediately: true)
                }
            }
            .padding(16)
            .background(STT.card)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
        .frame(width: 540, height: 580)
        .background(STT.bg)
        .onAppear {
            checkPortConflict(localPort)
        }
    }

    private func modeOption(_ optionType: SSHTunnelType) -> some View {
        let isSelected = type == optionType
        return Button {
            type = optionType
        } label: {
            HStack(spacing: 6) {
                Image(systemName: optionType.symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(optionType.shortTitle)
                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(isSelected ? STT.cyan.opacity(0.18) : STT.zinc900)
            .foregroundStyle(isSelected ? STT.cyan : STT.zinc400)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSelected ? STT.cyan : STT.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func checkPortConflict(_ port: Int) {
        guard port > 0 else {
            portConflict = nil
            return
        }
        let res = SSHTunnelManager.checkLocalPort(port)
        portConflict = res
    }

    private func save(startImmediately: Bool) {
        guard localPort > 0 && localPort <= 65535 else {
            app.showToast("Please enter a valid local port (1-65535)", isError: true)
            return
        }
        if type != .dynamic && (remotePort <= 0 || remotePort > 65535) {
            app.showToast("Please enter a valid remote port (1-65535)", isError: true)
            return
        }

        let tunnelName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (type == .dynamic ? "SOCKS5 Proxy" : ":\(remotePort) ➔ :\(localPort)") : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let newTunnel = SSHTunnel(
            id: tunnel?.id ?? UUID(),
            name: tunnelName,
            type: type,
            localHost: localHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "127.0.0.1" : localHost.trimmingCharacters(in: .whitespacesAndNewlines),
            localPort: localPort,
            remoteHost: remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "localhost" : remoteHost.trimmingCharacters(in: .whitespacesAndNewlines),
            remotePort: remotePort,
            autoConnect: autoConnect,
            serverId: serverKey,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        onSave(newTunnel, startImmediately)
        dismiss()
    }
}

