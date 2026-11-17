import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ConnectView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow
    @FocusState private var focused: Field?
    @State private var isDraggingKey: Bool = false
    @State private var copiedSsh: Bool = false
    @State private var copiedResetTask: Task<Void, Never>? = nil
    @State private var pendingRemove: SavedServer? = nil

    enum Field { case name, host, port, user, password, sudoPassword, keyPath }

    var body: some View {
        ZStack {
            SceneBackdrop(dim: 0.42, vignette: true)
            VStack(spacing: 20) {
                header
                panel
            }
            .frame(width: 860)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            focused = .name
            if app.selectedServerID == nil, let first = app.savedServers.first {
                app.apply(server: first)
            }
        }
        .onSubmit {
            Task { await app.connect() }
        }
        .onChange(of: app.host) { _, _ in app.connectError = "" }
        .onChange(of: app.port) { _, _ in app.connectError = "" }
        .onChange(of: app.username) { _, _ in app.connectError = "" }
        .confirmationDialog(
            "Remove saved server?",
            isPresented: Binding(
                get: { pendingRemove != nil },
                set: { if !$0 { pendingRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let server = pendingRemove {
                    app.removeServer(server)
                }
                pendingRemove = nil
            }
            Button("Cancel", role: .cancel) { pendingRemove = nil }
        } message: {
            if let server = pendingRemove {
                Text("\(server.displayName) will be removed from this Mac. The server itself is not changed.")
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(STT.cyan).frame(width: 34, height: 34)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("OpsDeck")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 8, y: 1)
                Text("SSH into your servers")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .shadow(color: .black.opacity(0.6), radius: 8, y: 1)
            }
            Spacer()
        }
    }

    private var panel: some View {
        HStack(spacing: 0) {
            savedColumn
                .frame(width: 300)
            Rectangle().fill(STT.border).frame(width: 1)
            formColumn
                .frame(maxWidth: .infinity)
        }
        .frame(height: 630)
        .background(STT.card.opacity(0.92))
        .background(.ultraThinMaterial)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.45), radius: 30, y: 12)
    }

    private var savedColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Saved servers")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STT.zinc300)
                Spacer()
                Button {
                    app.clearForm()
                    focused = .name
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("New")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.cyan)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if app.savedServers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 22))
                        .foregroundStyle(STT.zinc700)
                    Text("No saved logins yet")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc400)
                    Text("Connect once and the server will appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc600)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(app.savedServers) { server in
                            savedRow(server)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(STT.zinc900.opacity(0.45))
    }

    private var cleanSshCommand: String {
        let u = app.username.trimmingCharacters(in: .whitespacesAndNewlines)
        var h = app.host.trimmingCharacters(in: .whitespacesAndNewlines)
        var finalUser = u.isEmpty ? "user" : u
        if h.contains("@") {
            let parts = h.split(separator: "@", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                if u.isEmpty { finalUser = parts[0] }
                h = parts[1]
            }
        }
        let targetHost = h.isEmpty ? "host" : h
        let p = app.port.trimmingCharacters(in: .whitespacesAndNewlines)
        let portFlag = (!p.isEmpty && p != "22") ? "-p \(p) " : ""
        let target = "\(finalUser)@\(targetHost)"
        if app.authMethod == .pemKey && !app.keyPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let key = app.keyPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let formattedKey = key.contains(" ") ? "\"\(key)\"" : key
            return "ssh -i \(formattedKey) \(portFlag)\(target)"
        }
        return "ssh \(portFlag)\(target)"
    }

    private func copySshCommand(_ cmd: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedSsh = true
        }
        copiedResetTask?.cancel()
        copiedResetTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.15)) {
                    copiedSsh = false
                }
            }
        }
        app.showToast("Copied: \(cmd)")
    }

    private var formColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SSH connect").font(.system(size: 15, weight: .semibold)).foregroundStyle(STT.zinc100)
                    Text(cleanSshCommand)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    copySshCommand(cleanSshCommand)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedSsh ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text(copiedSsh ? "Copied!" : "Copy SSH")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(copiedSsh ? STT.emerald.opacity(0.18) : STT.zinc800)
                    .foregroundStyle(copiedSsh ? STT.emerald : STT.zinc200)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(copiedSsh ? STT.emerald.opacity(0.4) : STT.zinc700, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Copy '\(cleanSshCommand)' to clipboard")
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    STTField(label: "Server name", text: $app.serverName, placeholder: "RnD / Production")
                        .focused($focused, equals: .name)
                    HStack(spacing: 10) {
                        STTField(label: "Host", text: $app.host, placeholder: "010-p")
                            .focused($focused, equals: .host)
                        STTField(label: "Port", text: $app.port, placeholder: "49779")
                            .frame(width: 110)
                            .focused($focused, equals: .port)
                    }
                    STTField(label: "Username", text: $app.username, placeholder: "prabhat_stt")
                        .focused($focused, equals: .user)

                    serverColorSelector

                    authSelector

                    if app.authMethod == .password {
                        STTField(label: "Password", text: $app.password, placeholder: "leave blank for SSH key / agent", secure: true)
                            .focused($focused, equals: .password)
                    } else {
                        pemKeySection
                    }

                    Toggle(isOn: $app.useSudo) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Become sudo user").font(.system(size: 12, weight: .medium)).foregroundStyle(STT.zinc200)
                            Text("Run dashboard, files, and terminal as root")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                    .toggleStyle(.checkbox)

                    if app.useSudo {
                        STTField(
                            label: "Sudo password",
                            text: $app.sudoPassword,
                            placeholder: "blank = SSH password / NOPASSWD",
                            secure: true
                        )
                        .focused($focused, equals: .sudoPassword)
                    }

                    Toggle(isOn: $app.rememberPassword) {
                        Text("Save credentials in Keychain").font(.system(size: 11)).foregroundStyle(STT.zinc400)
                    }
                    .toggleStyle(.checkbox)
                }
                .padding(.bottom, 4)
            }

            if !app.connectError.isEmpty {
                ErrorBanner(text: app.connectError)
            }

            Button {
                Task { await app.connect() }
            } label: {
                HStack(spacing: 8) {
                    if app.connecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 12, weight: .semibold))
                    }
                    Text(app.connecting ? "Connecting…" : "Connect")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .foregroundStyle(Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255))
                .background(STT.cyan)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(app.connecting)
            .opacity(app.connecting ? 0.7 : 1)
        }
        .padding(24)
    }

    private var authSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Authentication")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(STT.zinc400)

            HStack(spacing: 4) {
                ForEach(SSHAuthMethod.allCases) { method in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            app.authMethod = method
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: method.icon)
                                .font(.system(size: 11))
                            Text(method.label)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(app.authMethod == method ? STT.zinc800 : Color.clear)
                        .foregroundStyle(app.authMethod == method ? STT.zinc100 : STT.zinc400)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(app.authMethod == method ? STT.cyan.opacity(0.6) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var serverColorSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Environment / Tab Color")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.zinc400)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(app.serverColor.color)
                        .frame(width: 8, height: 8)
                    Text(app.serverColor.label)
                        .font(STT.monoXs)
                        .fontWeight(.semibold)
                        .foregroundStyle(app.serverColor.color)
                }
            }

            HStack(spacing: 6) {
                ForEach(ServerColor.allCases) { sc in
                    Button {
                        withAnimation(.easeInOut(duration: 0.12)) {
                            app.serverColor = sc
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(sc.color)
                                .frame(width: 20, height: 20)
                            if app.serverColor == sc {
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: 2)
                                    .frame(width: 22, height: 22)
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(sc.label)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var pemKeySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Private Key (.pem)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                    if !app.keyPath.isEmpty {
                        Text("chmod 600 enforced")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: app.keyPath.isEmpty ? "doc.text" : "doc.text.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(app.keyPath.isEmpty ? STT.zinc500 : STT.cyan)
                        .frame(width: 18)

                    if app.keyPath.isEmpty {
                        Text("Select or drop a .pem private key file…")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc600)
                            .lineLimit(1)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: app.keyPath).lastPathComponent)
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc100)
                                .lineLimit(1)
                            Text(app.keyPath)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)

                    if !app.keyPath.isEmpty {
                        Button {
                            app.keyPath = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(STT.zinc500)
                        }
                        .buttonStyle(.plain)
                        .help("Clear selected key")
                    }

                    Button {
                        choosePemFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 10))
                            Text(app.keyPath.isEmpty ? "Browse…" : "Change…")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(STT.zinc800)
                        .foregroundStyle(STT.zinc200)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(isDraggingKey ? STT.cyan.opacity(0.12) : STT.zinc900)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(
                            isDraggingKey ? STT.cyan : (app.keyPath.isEmpty ? STT.zinc800 : STT.cyan.opacity(0.5)),
                            lineWidth: 1
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $isDraggingKey) { providers in
                    guard let provider = providers.first else { return false }
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url = url {
                            DispatchQueue.main.async {
                                app.keyPath = url.path
                            }
                        }
                    }
                    return true
                }
            }

            STTField(
                label: "Key Passphrase (optional)",
                text: $app.password,
                placeholder: "leave blank if key has no passphrase",
                secure: true
            )
            .focused($focused, equals: .password)
        }
    }

    private func choosePemFile() {
        let panel = NSOpenPanel()
        panel.title = "Select Private Key (.pem)"
        panel.prompt = "Choose Key"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "pem") ?? .data,
            UTType(filenameExtension: "key") ?? .data,
            UTType(filenameExtension: "cer") ?? .data,
            UTType(filenameExtension: "id_rsa") ?? .data,
            .data,
            .item
        ]
        if panel.runModal() == .OK, let url = panel.url {
            app.keyPath = url.path
        }
    }

    private func savedRow(_ server: SavedServer) -> some View {
        let selected = app.selectedServerID == server.id
        let iconName: String
        if server.useSudo {
            iconName = "bolt.shield.fill"
        } else if server.authMethod == .pemKey {
            iconName = "key.horizontal.fill"
        } else {
            iconName = "server.rack"
        }

        let accentColor = server.color != .slate ? server.color.color : STT.cyan

        return HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 12))
                .foregroundStyle(selected ? accentColor : (server.color != .slate ? server.color.color : STT.zinc500))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(server.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                    if server.color != .slate && !server.color.envTag.isEmpty {
                        Text(server.color.envTag)
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(server.color.color.opacity(0.25))
                            .foregroundStyle(server.color.color)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                Text(verbatim: server.subtitle)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(Formatters.relative(server.lastConnected))
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
            Spacer(minLength: 0)
            Button {
                copySshCommand(server.sshCommand)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc400)
            }
            .buttonStyle(.plain)
            .help("Copy SSH Command: \(server.sshCommand)")
            Button {
                openWindow(value: WindowOpener.token(for: server.id))
            } label: {
                Image(systemName: "square.on.square")
                    .font(.system(size: 13))
                    .foregroundStyle(STT.zinc400)
            }
            .buttonStyle(.plain)
            .help("Open in New Window (Multiwindow)")
            Button {
                Task { await app.connect(to: server) }
            } label: {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .help("Connect")
            .disabled(app.connecting)
            Button {
                pendingRemove = server
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(STT.zinc500)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove")
        }
        .padding(.horizontal, 10)
        .frame(height: 58)
        .background(selected ? STT.zinc800 : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? accentColor.opacity(0.65) : Color.clear, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { app.apply(server: server) }
        .contextMenu {
            Button("Fill details") { app.apply(server: server) }
            Button("Copy SSH Command") { copySshCommand(server.sshCommand) }
            Button("Connect") { Task { await app.connect(to: server) } }
            Button("Connect in New Window") { openWindow(value: WindowOpener.token(for: server.id)) }
            Divider()
            Button("Remove", role: .destructive) { pendingRemove = server }
        }
    }
}
