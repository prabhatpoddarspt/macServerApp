import SwiftUI
import AppKit

@main
struct ServerCTLApp: App {
    var body: some Scene {
        WindowGroup(for: String.self) { $serverId in
            RootView(targetServerId: serverId)
                .preferredColorScheme(.dark)
                .background(STT.bg)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandMenu("File") {
                FileMenuCommands()
            }
        }
    }
}

struct FileMenuCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Connection Window") {
            openWindow(value: WindowOpener.newToken)
        }
        .keyboardShortcut("n", modifiers: [.command])

        Divider()

        Menu("Saved Networks") {
            let servers = ServerStore.load()
            if servers.isEmpty {
                Button("No Saved Networks") {}.disabled(true)
            } else {
                ForEach(servers) { server in
                    Button("\(server.displayName) (\(server.username)@\(server.host))") {
                        openWindow(value: WindowOpener.token(for: server.id))
                    }
                }
            }
        }

        Divider()

        Button("Backup & Restore Cloud Vault...") {
            NotificationCenter.default.post(name: NSNotification.Name("OpenBackupSheet"), object: nil)
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
    }
}

struct RootThemeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isRootTheme: Bool {
        get { self[RootThemeKey.self] }
        set { self[RootThemeKey.self] = newValue }
    }
}

struct RootView: View {
    let targetServerId: String?
    @StateObject private var app = AppState()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @State private var showOnboardingSheet: Bool = false

    init(targetServerId: String? = nil) {
        self.targetServerId = targetServerId
    }

    private var resolvedServerId: String? {
        WindowOpener.resolveServerId(from: targetServerId)
    }

    private var currentWindowTitle: String {
        if app.isConnected || app.connecting {
            return app.serverTitle
        }
        if let serverId = resolvedServerId, serverId != "new",
           let server = app.savedServers.first(where: { $0.id == serverId }) {
            return server.displayName
        }
        return "OpsDeck"
    }

    private var currentServerColor: ServerColor {
        if app.isConnected || app.connecting {
            return app.serverColor
        }
        if let serverId = resolvedServerId, serverId != "new",
           let server = app.savedServers.first(where: { $0.id == serverId }) {
            return server.color
        }
        return app.serverColor
    }

    var body: some View {
        ZStack {
            STT.bg.ignoresSafeArea()
            if app.isConnected {
                MainShell()
                    .environment(\.isRootTheme, app.sudoActive)
                    .environmentObject(app.dockerTasks)
                    .environmentObject(app.terminalJobs)
            } else {
                ConnectView()
            }
        }
        .environmentObject(app)
        .background(
            WindowTitleAccessor(
                title: currentWindowTitle,
                tooltip: app.isConnected ? app.connectionLabel : nil,
                color: currentServerColor
            )
        )
        .navigationTitle(currentWindowTitle)
        .overlay(alignment: .top) {
            if let toast = app.toast {
                ToastBanner(
                    text: toast.message,
                    isError: toast.isError,
                    onDismiss: {
                        withAnimation {
                            app.toast = nil
                        }
                    }
                )
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.toast?.message)
        .onAppear {
            if !hasCompletedOnboarding {
                showOnboardingSheet = true
            }
        }
        .sheet(isPresented: $showOnboardingSheet) {
            OnboardingView(isPresented: $showOnboardingSheet)
        }
        .sheet(isPresented: $app.showBackupSheet) {
            BackupRestoreSheet()
                .environmentObject(app)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenBackupSheet"))) { _ in
            app.showBackupSheet = true
        }
        .task {
            if let serverId = resolvedServerId {
                if serverId == "new" {
                    app.clearForm()
                } else if let server = app.savedServers.first(where: { $0.id == serverId }) {
                    app.apply(server: server)
                    await app.connect()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            app.disconnect(quiet: true)
        }
    }
}

// MARK: - Native macOS Window & Tab Title Synchronization

final class WindowTitleNSView: NSView {
    var title: String = "" {
        didSet {
            applyTitle()
        }
    }
    var tooltip: String? = nil {
        didSet {
            applyTitle()
        }
    }
    var color: ServerColor = .slate {
        didSet {
            applyTitle()
        }
    }

    private var observers: [NSObjectProtocol] = []

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setupWindowObservers()
        applyTitle()
    }

    private func setupWindowObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()

        guard let window = self.window else { return }

        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.applyTitle()
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didBecomeMainNotification, object: window, queue: .main) { [weak self] _ in
                self?.applyTitle()
            }
        )
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func applyTitle() {
        guard let window = self.window else { return }
        let effectiveTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "OpsDeck" : title
        if window.title != effectiveTitle {
            window.title = effectiveTitle
        }

        // Native tab title with environment emoji and tag (e.g. "🔴 PROD · markflow_prod")
        let tabTitle: String
        if color != .slate && !color.envTag.isEmpty {
            tabTitle = "\(color.emoji) \(color.envTag) · \(effectiveTitle)"
        } else if color != .slate && !color.emoji.isEmpty {
            tabTitle = "\(color.emoji) \(effectiveTitle)"
        } else {
            tabTitle = effectiveTitle
        }

        if window.tab.title != tabTitle {
            window.tab.title = tabTitle
        }
        if let tip = tooltip, !tip.isEmpty {
            window.tab.toolTip = tip
        } else {
            window.tab.toolTip = nil
        }

        // Clear accessoryView and attributedTitle to prevent stretching / box-highlight artifacts
        window.tab.accessoryView = nil
        window.tab.attributedTitle = nil

        // Clean dark window background without harsh colored border lines
        window.backgroundColor = NSColor(red: 9 / 255, green: 9 / 255, blue: 11 / 255, alpha: 1)

        tintTabButton()
    }

    private func tintTabButton() {
        guard let window = self.window else { return }
        guard let rootContainer = window.standardWindowButton(.closeButton)?.superview?.superview else {
            return
        }
        let tabButtons = findSubviews(in: rootContainer) { view in
            NSStringFromClass(type(of: view)).contains("TabButton")
        }

        for button in tabButtons {
            let isCurrentTab: Bool
            if let btnWindow = button.value(forKey: "window") as? NSWindow {
                isCurrentTab = (btnWindow == window)
            } else if let btnTitle = (button as? NSButton)?.title {
                isCurrentTab = btnTitle.contains(self.title)
            } else {
                isCurrentTab = (button.value(forKey: "isSelected") as? Bool ?? false)
            }

            if isCurrentTab {
                button.wantsLayer = true
                if color == .slate {
                    button.layer?.backgroundColor = nil
                    button.layer?.borderWidth = 0
                } else {
                    button.layer?.backgroundColor = color.nsColor.withAlphaComponent(0.18).cgColor
                    button.layer?.cornerRadius = 5
                    button.layer?.borderWidth = 0
                }
            }
        }
    }

    private func findSubviews(in root: NSView, matching: (NSView) -> Bool) -> [NSView] {
        var results: [NSView] = []
        if matching(root) { results.append(root) }
        for sub in root.subviews {
            results.append(contentsOf: findSubviews(in: sub, matching: matching))
        }
        return results
    }
}

struct WindowTitleAccessor: NSViewRepresentable {
    let title: String
    var tooltip: String? = nil
    var color: ServerColor = .slate

    func makeNSView(context: Context) -> WindowTitleNSView {
        let view = WindowTitleNSView()
        view.title = title
        view.tooltip = tooltip
        view.color = color
        return view
    }

    func updateNSView(_ nsView: WindowTitleNSView, context: Context) {
        nsView.title = title
        nsView.tooltip = tooltip
        nsView.color = color
        nsView.applyTitle()
    }
}

struct SceneBackdrop: View {
    var dim: Double = 0.42
    var vignette: Bool = true

    var body: some View {
        GeometryReader { geo in
            ZStack {
                STT.bg
                if let image = NSImage.sceneBackground {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .overlay(Color.black.opacity(dim))
                        .overlay(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(vignette ? 0.62 : 0.55),
                                    Color.black.opacity(vignette ? 0.18 : 0.22),
                                    Color.black.opacity(vignette ? 0.72 : 0.6)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

extension NSImage {
    static var sceneBackground: NSImage? {
        if let url = Bundle.main.url(forResource: "LoginBackground", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        let fallback = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/LoginBackground.png")
        return NSImage(contentsOf: fallback)
    }
}

enum STT {
    static let bg = Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
    static let card = Color(red: 24 / 255, green: 24 / 255, blue: 27 / 255)
    static let sidebar = Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
    static let border = Color(red: 39 / 255, green: 39 / 255, blue: 42 / 255)
    static let cyan = Color(red: 6 / 255, green: 182 / 255, blue: 212 / 255)
    static let cyanDim = Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)
    static let zinc100 = Color(red: 244 / 255, green: 244 / 255, blue: 245 / 255)
    static let zinc200 = Color(red: 228 / 255, green: 228 / 255, blue: 231 / 255)
    static let zinc300 = Color(red: 212 / 255, green: 212 / 255, blue: 216 / 255)
    static let zinc400 = Color(red: 161 / 255, green: 161 / 255, blue: 170 / 255)
    static let zinc500 = Color(red: 113 / 255, green: 113 / 255, blue: 122 / 255)
    static let zinc600 = Color(red: 82 / 255, green: 82 / 255, blue: 91 / 255)
    static let zinc700 = Color(red: 63 / 255, green: 63 / 255, blue: 70 / 255)
    static let zinc800 = Color(red: 39 / 255, green: 39 / 255, blue: 42 / 255)
    static let zinc900 = Color(red: 24 / 255, green: 24 / 255, blue: 27 / 255)
    static let zinc950 = Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
    static let emerald = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
    static let red = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)
    static let rose = Color(red: 244 / 255, green: 63 / 255, blue: 94 / 255)
    static let amber = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
    static let violet = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
    static let sky = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    static let rootAccent = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
    static let rootBg = Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
    static let rootSidebar = Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
    static let rootCard = Color(red: 24 / 255, green: 24 / 255, blue: 27 / 255)
    static let rootBorder = Color(red: 39 / 255, green: 39 / 255, blue: 42 / 255)
    static let mono: Font = .system(size: 12, weight: .regular, design: .monospaced)
    static let monoSm: Font = .system(size: 11, weight: .regular, design: .monospaced)
    static let monoSmBold: Font = .system(size: 11, weight: .bold, design: .monospaced)
    static let monoXs: Font = .system(size: 10, weight: .medium, design: .monospaced)
}

struct ToastBanner: View {
    let text: String
    let isError: Bool
    var onCopy: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @State private var copied = false
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(showDetails ? nil : 3)
                    .textSelection(.enabled)

                Spacer(minLength: 4)

                if isError {
                    if text.contains("\n") || text.count > 80 {
                        Button(action: { withAnimation { showDetails.toggle() } }) {
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help(showDetails ? "Collapse error" : "Expand error details")
                    }

                    Button {
                        copyToClipboard()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                            Text(copied ? "Copied" : "Copy")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("Copy full error message to clipboard")
                }

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .opacity(0.8)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss notification")
                }
            }
        }
        .foregroundStyle(isError ? STT.red : STT.emerald)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 680, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isError ? Color(red: 35 / 255, green: 10 / 255, blue: 10 / 255) : Color(red: 2 / 255, green: 44 / 255, blue: 34 / 255))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isError ? Color(red: 185 / 255, green: 28 / 255, blue: 28 / 255) : Color(red: 6 / 255, green: 78 / 255, blue: 59 / 255), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 6, x: 0, y: 3)
    }

    @MainActor
    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation {
            copied = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                withAnimation {
                    copied = false
                }
            }
        }
        onCopy?()
    }
}
