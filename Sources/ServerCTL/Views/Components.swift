import SwiftUI

struct STTCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct STTButton: View {
    enum Kind { case primary, normal, ghost, destructive, outline }
    var title: String
    var symbol: String? = nil
    var kind: Kind = .normal
    var enabled: Bool = true
    var loading: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if loading {
                    ProgressView().controlSize(.small)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                }
                if !title.isEmpty {
                    Text(title).font(.system(size: 12, weight: kind == .primary ? .semibold : .medium))
                }
            }
            .padding(.horizontal, title.isEmpty ? 8 : 10)
            .frame(height: 28)
            .foregroundStyle(fg)
            .background(bg)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || loading)
        .opacity(enabled ? 1 : 0.4)
    }

    private var fg: Color {
        switch kind {
        case .primary: return Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
        case .destructive: return STT.red
        case .ghost: return STT.zinc400
        default: return STT.zinc100
        }
    }

    private var bg: Color {
        switch kind {
        case .primary: return STT.cyan
        case .destructive: return Color(red: 69 / 255, green: 10 / 255, blue: 10 / 255)
        case .ghost: return .clear
        default: return STT.zinc800
        }
    }

    private var border: Color {
        switch kind {
        case .primary: return STT.cyan
        case .destructive: return Color(red: 153 / 255, green: 27 / 255, blue: 27 / 255)
        case .ghost: return .clear
        default: return STT.zinc700
        }
    }
}

struct STTField: View {
    var label: String
    @Binding var text: String
    var placeholder: String = ""
    var secure: Bool = false
    var hint: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(STT.zinc400)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(STT.mono)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(focused ? STT.cyan : STT.zinc800, lineWidth: 1))
            .focused($focused)
            if !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
            }
        }
    }
}

struct WizardStepper: View {
    var steps: [String]
    var current: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, title in
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(fill(i))
                            .frame(width: 22, height: 22)
                        Circle()
                            .stroke(stroke(i), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                        if i < current {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255))
                        } else {
                            Text("\(i + 1)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(i == current ? STT.zinc100 : STT.zinc500)
                        }
                    }
                    Text(title)
                        .font(.system(size: 12, weight: i == current ? .semibold : .medium))
                        .foregroundStyle(i == current ? STT.zinc100 : STT.zinc500)
                        .lineLimit(1)
                }
                if i < steps.count - 1 {
                    Rectangle()
                        .fill(i < current ? STT.cyan.opacity(0.55) : STT.zinc800)
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func fill(_ i: Int) -> Color {
        i < current ? STT.cyan : Color.clear
    }

    private func stroke(_ i: Int) -> Color {
        if i < current || i == current { return STT.cyan }
        return STT.zinc700
    }
}

struct StatusDot: View {
    var status: String
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .shadow(color: color.opacity(0.8), radius: status == "running" || status == "online" ? 3 : 0)
    }

    private var color: Color {
        switch status {
        case "running", "online": return STT.emerald
        case "errored", "error": return STT.red
        case "paused", "deploying": return STT.amber
        default: return STT.zinc600
        }
    }
}

struct Badge: View {
    var text: String
    var kind: Kind = .outline
    enum Kind { case outline, success, error, warning, info, muted }

    var body: some View {
        HStack(spacing: 4) {
            Text(text.uppercased())
                .font(STT.monoXs)
                .tracking(0.6)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(fg)
        .background(bg)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private var fg: Color {
        switch kind {
        case .success: return STT.emerald
        case .error: return STT.red
        case .warning: return STT.amber
        case .info: return STT.cyan
        default: return STT.zinc400
        }
    }

    private var bg: Color {
        switch kind {
        case .success: return Color(red: 2 / 255, green: 44 / 255, blue: 34 / 255)
        case .error: return Color(red: 69 / 255, green: 10 / 255, blue: 10 / 255)
        default: return .clear
        }
    }

    private var border: Color {
        switch kind {
        case .success: return Color(red: 6 / 255, green: 78 / 255, blue: 59 / 255).opacity(0.5)
        case .error: return Color(red: 153 / 255, green: 27 / 255, blue: 27 / 255).opacity(0.5)
        default: return STT.zinc700
        }
    }
}

struct ProgressBar: View {
    var value: Double
    var label: String = ""
    var tint: Color = STT.cyan
    var indeterminate: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if !label.isEmpty {
                    Text(label)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .lineLimit(1)
                }
                Spacer()
                if indeterminate {
                    Text("working")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                } else {
                    Text("\(Int((min(max(value, 0), 1) * 100).rounded()))%")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc300)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(STT.zinc800)
                    if indeterminate {
                        Capsule()
                            .fill(tint.opacity(0.7))
                            .frame(width: max(24, geo.size.width * 0.28))
                            .offset(x: geo.size.width * 0.08)
                    } else {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, geo.size.width * CGFloat(min(max(value, 0), 1))))
                    }
                }
            }
            .frame(height: 6)
        }
    }
}

struct MetricBar: View {
    var value: Double
    var label: String
    var detail: String? = nil
    var icon: String? = nil
    var tint: Color = STT.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10))
                        .foregroundStyle(tint)
                }
                Text(label).font(STT.monoXs).foregroundStyle(STT.zinc400)
                if let detail {
                    Text("· \(detail)").font(.system(size: 10, design: .monospaced)).foregroundStyle(STT.zinc500)
                }
                Spacer()
                Text(String(format: "%.1f%%", value)).font(STT.monoXs).fontWeight(.semibold).foregroundStyle(barColor)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(STT.zinc800)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * CGFloat(min(max(value, 0), 100) / 100)))
                }
            }
            .frame(height: 6)
        }
    }

    private var barColor: Color {
        if value > 85 { return STT.red }
        if value > 65 { return STT.amber }
        return tint
    }
}

struct FileConnectionsMenu: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            Button(action: {
                openWindow(value: WindowOpener.newToken)
            }) {
                Label("New Connection Window", systemImage: "plus.square.on.square")
            }

            Divider()

            Menu("Saved Networks (\(app.savedServers.count))") {
                if app.savedServers.isEmpty {
                    Button("No Saved Networks") {}.disabled(true)
                } else {
                    ForEach(app.savedServers) { server in
                        Button(action: {
                            openWindow(value: WindowOpener.token(for: server.id))
                        }) {
                            Label(
                                "\(server.displayName) (\(server.username)@\(server.host):\(server.port))",
                                systemImage: server.useSudo ? "bolt.shield.fill" : "server.rack"
                            )
                        }
                    }
                }
            }

            Divider()

            ForEach(app.savedServers) { server in
                Button(action: {
                    openWindow(value: WindowOpener.token(for: server.id))
                }) {
                    HStack {
                        Image(systemName: server.useSudo ? "bolt.shield.fill" : "server.rack")
                        Text(server.displayName)
                        Spacer()
                        Text("(\(server.username)@\(server.host))")
                            .font(.caption)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(STT.cyan)
                Text("File")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(STT.zinc400)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(STT.zinc800)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(STT.border, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("File options & multiwindow connections")
    }
}

struct PageHeader: View {
    var title: String
    var subtitle: String
    var actions: AnyView? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(STT.zinc100)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(STT.zinc500)
            }
            Spacer()
            if let actions { actions }
            FileConnectionsMenu()
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1).allowsHitTesting(false) }
    }
}

struct STTCopyButton: View {
    let text: String
    var label: String = "Copy"
    var copiedLabel: String = "Copied"
    var onCopied: (() -> Void)? = nil

    @State private var copied = false

    var body: some View {
        Button {
            copyToClipboard()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                Text(copied ? copiedLabel : label)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(copied ? STT.emerald : Color.white.opacity(0.92))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("Copy exact error to clipboard")
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.easeInOut(duration: 0.15)) {
            copied = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.15)) {
                    copied = false
                }
            }
        }
        onCopied?()
    }
}

struct ErrorBanner: View {
    var text: String
    var retry: (() -> Void)? = nil

    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.red)
                    .padding(.top, 1)

                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.red)
                    .lineLimit(showDetails ? nil : 4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    if text.contains("\n") || text.count > 100 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showDetails.toggle()
                            }
                        } label: {
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.8))
                                .padding(4)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help(showDetails ? "Collapse error" : "Expand error details")
                    }

                    STTCopyButton(text: text)

                    if let retry {
                        Button(action: retry) {
                            Text("Retry")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(Color(red: 69 / 255, green: 10 / 255, blue: 10 / 255))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 153 / 255, green: 27 / 255, blue: 27 / 255), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct STTModal<Content: View>: View {
    var title: String
    var subtitle: String = ""
    var width: CGFloat = 640
    var height: CGFloat = 520
    var closeTooltip: String = "Close"
    var onMinimize: (() -> Void)? = nil
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var backdropArmed = false
    @State private var isCloseHovered = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .allowsHitTesting(backdropArmed)
                .onTapGesture {
                    if backdropArmed {
                        onClose()
                    }
                }

            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(STT.zinc100)
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                        }
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(isCloseHovered ? STT.zinc100 : STT.zinc400)
                            .frame(width: 28, height: 28)
                            .background(isCloseHovered ? STT.zinc700 : STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help(closeTooltip)
                    .onHover { isCloseHovered = $0 }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1).allowsHitTesting(false) }

                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: width, height: height)
            .background(STT.card)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(STT.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.55), radius: 28, y: 10)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                backdropArmed = true
            }
        }
    }
}

struct GitHubTokenEditor: View {
    @EnvironmentObject var app: AppState

    @State private var newTokenName = ""
    @State private var newTokenValue = ""
    @State private var newSetAsDefault = false
    @State private var showAddForm = false
    @State private var testingTokenId: String? = nil
    @State private var tokenTestResults: [String: (valid: Bool, message: String)] = [:]
    @State private var testingNewToken = false
    @State private var newTokenTestResult: (valid: Bool, message: String)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header info
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GIT TOKENS")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Text("OpsDeck always tries your default token first. If it fails, you can retry with another token.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                if !showAddForm {
                    STTButton(title: "Add token", symbol: "plus", kind: .outline) {
                        showAddForm = true
                    }
                }
            }

            // Saved Tokens List
            if !app.gitTokens.isEmpty {
                VStack(spacing: 8) {
                    ForEach(app.gitTokens) { token in
                        tokenRow(token)
                    }
                }
            } else if !showAddForm {
                VStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(STT.zinc600)
                    Text("No Git tokens configured yet")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc400)
                    STTButton(title: "Add your first token", symbol: "plus", kind: .primary) {
                        showAddForm = true
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(STT.card)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            }

            // Add Token Form
            if showAddForm || app.gitTokens.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(app.gitTokens.isEmpty ? "ADD FIRST GIT TOKEN" : "ADD NEW GIT TOKEN")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.cyan)
                        Spacer()
                        if !app.gitTokens.isEmpty {
                            Button {
                                showAddForm = false
                                newTokenName = ""
                                newTokenValue = ""
                                newTokenTestResult = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(STT.zinc400)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 10) {
                        STTField(
                            label: "Token label / name",
                            text: $newTokenName,
                            placeholder: "e.g. Work, Personal, Ops"
                        )
                        .frame(maxWidth: .infinity)

                        Toggle("Set as default", isOn: $newSetAsDefault)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc300)
                            .padding(.top, 14)
                    }

                    STTField(
                        label: "Personal access token",
                        text: $newTokenValue,
                        placeholder: "ghp_… or github_pat_…",
                        secure: true
                    )

                    HStack(spacing: 8) {
                        STTButton(
                            title: "Save token",
                            symbol: "checkmark",
                            kind: .primary,
                            enabled: !newTokenValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            app.addGitToken(name: newTokenName, token: newTokenValue, setAsDefault: newSetAsDefault)
                            newTokenName = ""
                            newTokenValue = ""
                            newTokenTestResult = nil
                            if !app.gitTokens.isEmpty {
                                showAddForm = false
                            }
                        }

                        STTButton(
                            title: testingNewToken ? "Testing…" : "Test via API",
                            symbol: "paperplane",
                            kind: .outline,
                            enabled: !newTokenValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            loading: testingNewToken
                        ) {
                            testNewToken()
                        }

                        Spacer()
                    }

                    if let res = newTokenTestResult {
                        HStack(spacing: 6) {
                            Image(systemName: res.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(res.valid ? STT.emerald : STT.red)
                            Text(res.message)
                                .font(STT.monoXs)
                                .foregroundStyle(res.valid ? STT.emerald : STT.red)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.cyan.opacity(0.3), lineWidth: 1))
            }
        }
    }

    private func tokenRow(_ token: GitToken) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(token.isDefault ? STT.emerald : STT.zinc400)

                Text(token.name)
                    .font(STT.monoSm)
                    .fontWeight(.semibold)
                    .foregroundStyle(STT.zinc100)

                Text(token.masked)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)

                if token.isDefault {
                    Badge(text: "Default", kind: .success)
                }

                Spacer()

                if !token.isDefault {
                    STTButton(title: "Set default", symbol: "star", kind: .ghost) {
                        app.setDefaultGitToken(id: token.id)
                    }
                }

                STTButton(
                    title: testingTokenId == token.id ? "Testing…" : "Test",
                    symbol: "paperplane",
                    kind: .ghost,
                    loading: testingTokenId == token.id
                ) {
                    testExistingToken(token)
                }

                STTButton(title: "", symbol: "trash", kind: .destructive) {
                    app.removeGitToken(id: token.id)
                }
            }

            if let result = tokenTestResults[token.id] {
                HStack(spacing: 5) {
                    Image(systemName: result.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(result.valid ? STT.emerald : STT.red)
                    Text(result.message)
                        .font(STT.monoXs)
                        .foregroundStyle(result.valid ? STT.emerald : STT.red)
                }
                .padding(.leading, 20)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(token.isDefault ? STT.zinc800.opacity(0.7) : STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(token.isDefault ? STT.emerald.opacity(0.3) : STT.border, lineWidth: 1))
    }

    private func testExistingToken(_ token: GitToken) {
        testingTokenId = token.id
        Task {
            let res = await app.testGitToken(token.token)
            await MainActor.run {
                tokenTestResults[token.id] = res
                testingTokenId = nil
            }
        }
    }

    private func testNewToken() {
        testingNewToken = true
        newTokenTestResult = nil
        Task {
            let res = await app.testGitToken(newTokenValue)
            await MainActor.run {
                newTokenTestResult = res
                testingNewToken = false
            }
        }
    }
}

struct STTStatCard: View {
    var title: String
    var value: String
    var symbol: String
    var subtitle: String? = nil
    var accentColor: Color = STT.cyan
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(accentColor.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(STT.monoXs)
                    .tracking(0.6)
                    .foregroundStyle(STT.zinc500)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value)
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc100)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { action?() }
    }
}

struct STTSearchField: View {
    @Binding var text: String
    var placeholder: String = "Search…"
    var width: CGFloat? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc500)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc200)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc500)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(width: width)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

struct StackBadge: View {
    var stack: String

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(displayName)
                .font(STT.monoXs)
                .tracking(0.4)
                .foregroundStyle(STT.zinc200)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var displayName: String {
        switch stack.lowercased() {
        case "next": return "Next.js"
        case "react": return "React"
        case "node": return "Node.js"
        case "nestjs": return "NestJS"
        case "docker": return "Docker"
        case "python": return "Python"
        default: return stack.capitalized
        }
    }

    private var color: Color {
        switch stack.lowercased() {
        case "next": return Color(red: 244 / 255, green: 244 / 255, blue: 245 / 255)
        case "react": return STT.cyan
        case "node": return STT.emerald
        case "nestjs": return STT.red
        case "docker": return Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
        case "python": return STT.amber
        default: return STT.zinc400
        }
    }
}

struct MiniMetricBar: View {
    var label: String
    var value: String
    var percentage: Double
    var tint: Color = STT.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Spacer()
                Text(value)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc300)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(STT.zinc800)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(3, geo.size.width * CGFloat(min(max(percentage, 0), 100) / 100)))
                }
            }
            .frame(height: 4)
        }
    }

    private var barColor: Color {
        if percentage > 85 { return STT.red }
        if percentage > 65 { return STT.amber }
        return tint
    }
}

struct SyncingPill: View {
    var text: String = "Updating…"

    var body: some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.mini)
            Text(text)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

