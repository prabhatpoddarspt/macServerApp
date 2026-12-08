import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AddProjectPlan: Equatable {
    enum Runtime: String, CaseIterable, Identifiable {
        case pm2
        case docker
        case staticBuild = "static"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .pm2: return "PM2"
            case .docker: return "Docker"
            case .staticBuild: return "Static Build"
            }
        }
    }

    enum SSLMode: String, CaseIterable, Identifiable {
        case none
        case letsEncrypt
        case attachExisting
        case customPaste
        var id: String { rawValue }

        var label: String {
            switch self {
            case .none: return "HTTP Only"
            case .letsEncrypt: return "Free SSL (Certbot)"
            case .attachExisting: return "Attach Existing"
            case .customPaste: return "Paste / Upload"
            }
        }
    }

    // 1. Source & Auth
    var parent: String
    var folder: String
    var url: String
    var branch: String = ""
    var token: String = ""
    var projectId: String

    // 2. Environment
    var envText: String = ""
    var copyEnvExampleIfEmpty: Bool = true

    // 3. Runtime & Build
    var runtime: Runtime = .pm2
    var pm2Name: String = ""
    var pm2Start: String = ""
    var pm2RunBuild: Bool = true

    var dockerName: String = ""
    var dockerPortMapping: String = ""

    var staticBuildCommand: String = ""
    var staticOutputDir: String = "auto"

    // 4. Nginx
    var configureNginx: Bool = false
    var domain: String = ""
    var proxyPort: String = "3000"
    var enableWebSockets: Bool = true
    var isSPA: Bool = true

    // 5. SSL
    var sslMode: SSLMode = .none
    var sslEmail: String = ""
    var sslRedirectHTTPS: Bool = true
    var autoInstallCertbot: Bool = true
    var existingCertPath: String = ""
    var existingKeyPath: String = ""
    var customCertPEM: String = ""
    var customKeyPEM: String = ""
}

struct AddProjectWizard: View {
    @EnvironmentObject var app: AppState
    var destRoot: String
    var projectsRoot: String
    var onClose: () -> Void
    var onCreate: (AddProjectPlan) -> Void

    private enum Step: Int, CaseIterable, Identifiable {
        case source, env, runtime, nginxSsl, review
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .source: return "Source"
            case .env: return "Env"
            case .runtime: return "Runtime"
            case .nginxSsl: return "Nginx & SSL"
            case .review: return "Review"
            }
        }
    }

    @State private var step: Step = .source

    // Source & Auth
    @State private var gitURL = ""
    @State private var branch = ""
    @State private var folder = ""
    @State private var token = ""
    @State private var selectedTokenId = ""
    @State private var useCustomToken = false

    // Env
    @State private var envText = ""
    @State private var copyEnvExampleIfEmpty = true

    // Runtime
    @State private var runtime: AddProjectPlan.Runtime = .pm2
    @State private var pm2Name = ""
    @State private var pm2Start = ""
    @State private var pm2RunBuild = true
    @State private var dockerName = ""
    @State private var dockerPortMapping = ""
    @State private var staticBuildCommand = ""
    @State private var staticOutputDir = "auto"
    @State private var customStaticDir = ""

    // Nginx & SSL
    @State private var configureNginx = false
    @State private var domain = ""
    @State private var proxyPort = "3000"
    @State private var didUserEditPort = false
    @State private var enableWebSockets = true
    @State private var isSPA = true

    @State private var sslMode: AddProjectPlan.SSLMode = .none
    @State private var sslEmail = ""
    @State private var sslRedirectHTTPS = true
    @State private var autoInstallCertbot = true
    @State private var existingCertPath = ""
    @State private var existingKeyPath = ""
    @State private var customCertPEM = ""
    @State private var customKeyPEM = ""

    // Server inspection state for Nginx/SSL step
    @State private var webStackStatus: (nginxInstalled: Bool, nginxRunning: Bool, certbotInstalled: Bool)?
    @State private var serverCerts: [ServerSSLCertPair] = []
    @State private var loadingServerMeta = false
    @State private var selectedServerCertId = ""

    private let staticOutputPresets = ["auto", "dist", "build", "out", ".", "custom"]

    var body: some View {
        VStack(spacing: 0) {
            WizardStepper(steps: Step.allCases.map(\.title), current: step.rawValue)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                Group {
                    switch step {
                    case .source: sourceStep
                    case .env: envStep
                    case .runtime: runtimeStep
                    case .nginxSsl: nginxSslStep
                    case .review: reviewStep
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Button(step == .source ? "Cancel" : "Back") {
                    if step == .source { onClose() }
                    else if let prev = Step(rawValue: step.rawValue - 1) { step = prev }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(STT.zinc400)

                Spacer()

                if let hint = validationHint, !canContinue {
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.amber)
                        .padding(.trailing, 8)
                }

                STTButton(
                    title: step == .review ? "Create & Deploy" : "Continue",
                    symbol: step == .review ? "bolt.fill" : nil,
                    kind: .primary,
                    enabled: canContinue
                ) {
                    advance()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
        .onAppear {
            if let def = app.defaultGitToken {
                selectedTokenId = def.id
                token = def.token
            } else if !app.githubToken.isEmpty {
                token = app.githubToken
            }
        }
        .onChange(of: envText) { _, newValue in
            if !didUserEditPort, let detected = Self.detectPortFromEnv(newValue) {
                proxyPort = detected
            }
        }
    }

    // MARK: - Step 1: Source & Auth

    private var sourceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            STTField(
                label: "Git repository URL",
                text: $gitURL,
                placeholder: "https://github.com/org/repo.git",
                hint: "HTTPS or SSH clone URL · deploys into \(destRoot)/\(resolvedFolder.isEmpty ? "<repo>" : resolvedFolder)"
            )

            HStack(spacing: 10) {
                STTField(
                    label: "Folder name (optional)",
                    text: $folder,
                    placeholder: resolvedFolder.isEmpty ? "auto from repo" : resolvedFolder
                )
                STTField(
                    label: "Branch (optional)",
                    text: $branch,
                    placeholder: "default branch (e.g. main)"
                )
            }

            Divider().background(STT.zinc800)

            VStack(alignment: .leading, spacing: 10) {
                Text("Repository Authentication (optional for public repos)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.zinc300)

                if !app.gitTokens.isEmpty && !useCustomToken {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("", selection: $selectedTokenId) {
                            ForEach(app.gitTokens) { tok in
                                Text("\(tok.name) (\(tok.masked))\(tok.isDefault ? " [Default]" : "")")
                                    .tag(tok.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: selectedTokenId) { _, newId in
                            if let found = app.gitTokens.first(where: { $0.id == newId }) {
                                token = found.token
                            }
                        }

                        HStack {
                            Badge(text: "Keychain Secured", kind: .success)
                            Spacer()
                            Button("+ Enter a different token") {
                                useCustomToken = true
                                token = ""
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.cyan)
                        }
                    }
                } else {
                    STTField(
                        label: "Personal access token",
                        text: $token,
                        placeholder: "ghp_… or github_pat_…",
                        secure: true,
                        hint: "Needed for private GitHub repos. Saved in macOS Keychain — never stored in git remotes."
                    )
                    HStack(spacing: 8) {
                        if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Badge(text: "Will save to Keychain", kind: .success)
                        }
                        Spacer()
                        if !app.gitTokens.isEmpty {
                            Button("Use saved token instead") {
                                useCustomToken = false
                                if let def = app.defaultGitToken {
                                    selectedTokenId = def.id
                                    token = def.token
                                }
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 2: Environment

    private var envStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(".env configuration (optional)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(STT.zinc200)
                    Text("Written to \(resolvedFolder.isEmpty ? "project" : resolvedFolder)/.env right after clone.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(title: "Import .env…", symbol: "doc.badge.plus", kind: .outline) {
                    if let imported = Self.pickTextFile(allowedExtensions: ["env", "txt", "example"]) {
                        envText = imported
                    }
                }
                if !envText.isEmpty {
                    STTButton(title: "Clear", kind: .ghost) {
                        envText = ""
                    }
                }
            }

            TextEditor(text: $envText)
                .font(STT.mono)
                .foregroundStyle(STT.zinc200)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(minHeight: 220)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 12) {
                Toggle("Fallback to .env.example if .env is left blank", isOn: $copyEnvExampleIfEmpty)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc300)

                Spacer()

                if let port = Self.detectPortFromEnv(envText) {
                    Badge(text: "PORT=\(port) detected", kind: .info)
                }
            }
        }
    }

    // MARK: - Step 3: Runtime & Build

    private var runtimeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Select how this application should build and run")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(STT.zinc200)

            HStack(spacing: 10) {
                runtimeCard(
                    .pm2,
                    title: "PM2",
                    subtitle: "Node / Next / API server",
                    symbol: "terminal"
                )
                runtimeCard(
                    .docker,
                    title: "Docker",
                    subtitle: "Compose or Dockerfile",
                    symbol: "shippingbox"
                )
                runtimeCard(
                    .staticBuild,
                    title: "Static Build",
                    subtitle: "React / Vite / HTML dist",
                    symbol: "globe"
                )
            }

            STTCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    switch runtime {
                    case .pm2:
                        HStack(spacing: 10) {
                            STTField(
                                label: "PM2 process name",
                                text: $pm2Name,
                                placeholder: resolvedFolder
                            )
                            STTField(
                                label: "Start command (optional)",
                                text: $pm2Start,
                                placeholder: "auto (ecosystem / npm start / index.js)"
                            )
                        }
                        Toggle("Run build script (`npm run build`) if present in package.json", isOn: $pm2RunBuild)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc300)

                    case .docker:
                        HStack(spacing: 10) {
                            STTField(
                                label: "Container / Compose project name",
                                text: $dockerName,
                                placeholder: Self.sanitizeDockerName(resolvedFolder)
                            )
                            STTField(
                                label: "Port mapping (Dockerfile only)",
                                text: $dockerPortMapping,
                                placeholder: "e.g. \(proxyPort):\(proxyPort)"
                            )
                        }
                        Text("Uses docker compose if a compose file exists, otherwise builds the Dockerfile and passes .env.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)

                    case .staticBuild:
                        STTField(
                            label: "Build command (optional)",
                            text: $staticBuildCommand,
                            placeholder: "auto (`npm run build` if package.json exists)",
                            hint: "Dependencies are installed automatically before building."
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Build output directory")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(STT.zinc400)
                            HStack(spacing: 6) {
                                ForEach(staticOutputPresets, id: \.self) { preset in
                                    Button {
                                        staticOutputDir = preset
                                    } label: {
                                        Text(preset == "auto" ? "Auto-detect" : (preset == "." ? "Repo root (.)" : preset))
                                            .font(STT.monoXs)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(staticOutputDir == preset ? STT.cyan.opacity(0.18) : STT.zinc800)
                                            .foregroundStyle(staticOutputDir == preset ? STT.cyan : STT.zinc300)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4)
                                                    .stroke(staticOutputDir == preset ? STT.cyan : STT.zinc700, lineWidth: 1)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if staticOutputDir == "custom" {
                                STTField(
                                    label: "Custom output folder relative to repo",
                                    text: $customStaticDir,
                                    placeholder: "e.g. apps/web/dist"
                                )
                            } else {
                                Text("Auto-detect checks dist/ → build/ → out/ → public/ → repo root.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc500)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 4: Nginx & SSL

    private var nginxSslStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle("Configure Nginx domain & reverse proxy / static hosting", isOn: $configureNginx)
                    .toggleStyle(.switch)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Spacer()
                if loadingServerMeta {
                    ProgressView().controlSize(.small)
                } else if let st = webStackStatus {
                    HStack(spacing: 6) {
                        Badge(text: st.nginxInstalled ? (st.nginxRunning ? "Nginx Active" : "Nginx Stopped") : "Nginx Missing", kind: st.nginxInstalled ? (st.nginxRunning ? .success : .warning) : .warning)
                        Badge(text: st.certbotInstalled ? "Certbot Ready" : "No Certbot", kind: st.certbotInstalled ? .success : .muted)
                    }
                }
            }

            if !configureNginx {
                STTCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nginx & SSL skipped")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(STT.zinc200)
                        Text("Your project will be cloned, configured, and started without creating an Nginx site. You can attach a domain & SSL anytime from the Nginx tab.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                }
            } else {
                STTCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            STTField(
                                label: "Domain name(s)",
                                text: $domain,
                                placeholder: "app.example.com (or space/comma separated)",
                                hint: "Point your DNS A record to this server IP before issuing Free SSL."
                            )
                            if runtime != .staticBuild {
                                STTField(
                                    label: "App upstream port",
                                    text: Binding(
                                        get: { proxyPort },
                                        set: { newVal in
                                            didUserEditPort = true
                                            proxyPort = newVal.filter(\.isNumber)
                                        }
                                    ),
                                    placeholder: "3000",
                                    hint: "127.0.0.1:\(proxyPort.isEmpty ? "3000" : proxyPort)"
                                )
                                .frame(width: 150)
                            }
                        }

                        if runtime == .staticBuild {
                            Toggle("Single-Page App routing (try_files $uri $uri/ /index.html)", isOn: $isSPA)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc300)
                        } else {
                            Toggle("Enable WebSocket upgrade headers", isOn: $enableWebSockets)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc300)
                        }
                    }
                }

                // SSL Section
                STTCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("SSL / HTTPS Certificate")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(STT.zinc200)

                        HStack(spacing: 6) {
                            ForEach(AddProjectPlan.SSLMode.allCases) { mode in
                                Button {
                                    sslMode = mode
                                } label: {
                                    Text(mode.label)
                                        .font(STT.monoXs)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity)
                                        .background(sslMode == mode ? STT.cyan.opacity(0.18) : STT.zinc800)
                                        .foregroundStyle(sslMode == mode ? STT.cyan : STT.zinc300)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4)
                                                .stroke(sslMode == mode ? STT.cyan : STT.zinc700, lineWidth: 1)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        switch sslMode {
                        case .none:
                            Text("Configures HTTP on port 80 only. You can issue or attach SSL later.")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)

                        case .letsEncrypt:
                            VStack(alignment: .leading, spacing: 10) {
                                STTField(
                                    label: "Admin email (for Let's Encrypt renewal notices)",
                                    text: $sslEmail,
                                    placeholder: "admin@example.com (optional)"
                                )
                                Toggle("Redirect all HTTP traffic to HTTPS", isOn: $sslRedirectHTTPS)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc300)
                                Toggle("Auto-install Certbot if missing on server (Debian/Ubuntu)", isOn: $autoInstallCertbot)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc300)
                            }

                        case .attachExisting:
                            VStack(alignment: .leading, spacing: 10) {
                                if !serverCerts.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Detected server certificates")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(STT.zinc400)
                                        Picker("Existing certificate", selection: $selectedServerCertId) {
                                            Text("Select a certificate…").tag("")
                                            ForEach(serverCerts) { cert in
                                                Text("\(cert.domain) (\(cert.source))").tag(cert.id)
                                            }
                                        }
                                        .labelsHidden()
                                        .onChange(of: selectedServerCertId) { _, newId in
                                            if let found = serverCerts.first(where: { $0.id == newId }) {
                                                existingCertPath = found.certPath
                                                existingKeyPath = found.keyPath
                                            }
                                        }
                                    }
                                } else {
                                    Text("No pre-existing certificates detected in /etc/letsencrypt/live or /etc/nginx/ssl — enter server paths manually:")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc500)
                                }

                                HStack(spacing: 10) {
                                    STTField(
                                        label: "SSL certificate path on server",
                                        text: $existingCertPath,
                                        placeholder: "/etc/letsencrypt/live/domain.com/fullchain.pem"
                                    )
                                    STTField(
                                        label: "SSL private key path on server",
                                        text: $existingKeyPath,
                                        placeholder: "/etc/letsencrypt/live/domain.com/privkey.pem"
                                    )
                                }

                                Toggle("Redirect HTTP (80) to HTTPS (443)", isOn: $sslRedirectHTTPS)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc300)
                            }

                        case .customPaste:
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Certificates will be written to /etc/nginx/ssl/\(primaryDomain.isEmpty ? "<domain>" : primaryDomain)/ with 0600 key permissions.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc500)

                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text("Certificate / Fullchain (.pem / .crt)")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(STT.zinc400)
                                            Spacer()
                                            Button("Import…") {
                                                if let txt = Self.pickTextFile(allowedExtensions: ["pem", "crt", "cer"]) {
                                                    customCertPEM = txt
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)
                                        }
                                        TextEditor(text: $customCertPEM)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc200)
                                            .scrollContentBackground(.hidden)
                                            .padding(6)
                                            .frame(height: 110)
                                            .background(STT.zinc900)
                                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                                    }

                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text("Private Key (.key / .pem)")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(STT.zinc400)
                                            Spacer()
                                            Button("Import…") {
                                                if let txt = Self.pickTextFile(allowedExtensions: ["key", "pem"]) {
                                                    customKeyPEM = txt
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.cyan)
                                        }
                                        TextEditor(text: $customKeyPEM)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc200)
                                            .scrollContentBackground(.hidden)
                                            .padding(6)
                                            .frame(height: 110)
                                            .background(STT.zinc900)
                                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                                    }
                                }

                                Toggle("Redirect HTTP (80) to HTTPS (443)", isOn: $sslRedirectHTTPS)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc300)
                            }
                        }
                    }
                }
            }
        }
        .task {
            await loadServerNginxAndCerts()
        }
    }

    // MARK: - Step 5: Review

    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review Deployment Pipeline")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(STT.zinc100)

            STTCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    reviewRow("1. Git Clone", "\(gitURL.trimmingCharacters(in: .whitespacesAndNewlines))\(branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " (branch: \(branch.trimmingCharacters(in: .whitespacesAndNewlines)))")")
                    reviewRow("Destination", "\(destRoot)/\(resolvedFolder)")
                    reviewRow("Auth Token", token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "None (public repo / SSH key)" : "Provided (redacted in logs)")
                    Divider().background(STT.zinc800)

                    let envLines = envText.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.count
                    reviewRow("2. Environment", envLines > 0 ? "\(envLines) key/value line(s) → .env" : (copyEnvExampleIfEmpty ? "Copy .env.example if present" : "Skipped"))
                    Divider().background(STT.zinc800)

                    reviewRow("3. Runtime", runtimeSummaryText)
                    Divider().background(STT.zinc800)

                    if configureNginx {
                        reviewRow("4. Nginx", "\(Self.parseDomains(domain).joined(separator: ", ")) → \(runtime == .staticBuild ? "Static root (\(resolvedStaticDirLabel))" : "Proxy 127.0.0.1:\(proxyPort.isEmpty ? "3000" : proxyPort)")")
                        reviewRow("5. SSL", sslSummaryText)
                    } else {
                        reviewRow("4. Nginx & SSL", "Skipped")
                    }
                }
            }

            Text("All steps run sequentially in a live streamed terminal job so you can monitor clone, install, build, Nginx test, and SSL issuance in real time.")
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc500)
        }
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
                .frame(width: 115, alignment: .leading)
            Text(value)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc100)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var runtimeSummaryText: String {
        switch runtime {
        case .pm2:
            let name = pm2Name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? resolvedFolder : pm2Name.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = pm2Start.trimmingCharacters(in: .whitespacesAndNewlines)
            return "PM2 '\(name)'\(start.isEmpty ? " (auto-detect start)" : " (\(start))")\(pm2RunBuild ? " + build" : "")"
        case .docker:
            let name = dockerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.sanitizeDockerName(resolvedFolder) : dockerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let port = dockerPortMapping.trimmingCharacters(in: .whitespacesAndNewlines)
            return "Docker '\(name)'\(port.isEmpty ? "" : " (-p \(port))")"
        case .staticBuild:
            let cmd = staticBuildCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            return "Static Build (\(cmd.isEmpty ? "auto npm run build" : cmd) → \(resolvedStaticDirLabel))"
        }
    }

    private var sslSummaryText: String {
        switch sslMode {
        case .none: return "HTTP only (port 80)"
        case .letsEncrypt: return "Free Let's Encrypt via Certbot\(sslRedirectHTTPS ? " + HTTPS redirect" : "")"
        case .attachExisting: return "Attach existing server cert (\(existingCertPath))"
        case .customPaste: return "Custom uploaded PEM/Key → /etc/nginx/ssl/\(primaryDomain)"
        }
    }

    private var resolvedStaticDirLabel: String {
        if staticOutputDir == "custom" {
            let trimmed = customStaticDir.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "auto" : trimmed
        }
        return staticOutputDir
    }

    // MARK: - Helpers & Validation

    private func runtimeCard(_ value: AddProjectPlan.Runtime, title: String, subtitle: String, symbol: String) -> some View {
        Button {
            runtime = value
            if value == .docker && dockerPortMapping.isEmpty && !proxyPort.isEmpty {
                dockerPortMapping = "\(proxyPort):\(proxyPort)"
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(runtime == value ? STT.cyan : STT.zinc500)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(STT.zinc900)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(runtime == value ? STT.cyan : STT.zinc800, lineWidth: runtime == value ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private var canContinue: Bool {
        switch step {
        case .source:
            return Self.isGitURL(gitURL) && !resolvedFolder.isEmpty
        case .env, .runtime, .review:
            return true
        case .nginxSsl:
            guard configureNginx else { return true }
            let domains = Self.parseDomains(domain)
            if domains.isEmpty { return false }
            if runtime != .staticBuild {
                let p = Int(proxyPort) ?? 0
                if p < 1 || p > 65535 { return false }
            }
            switch sslMode {
            case .none, .letsEncrypt:
                return true
            case .attachExisting:
                return !existingCertPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !existingKeyPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .customPaste:
                return !customCertPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !customKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    private var validationHint: String? {
        switch step {
        case .source:
            if !Self.isGitURL(gitURL) { return "Enter a valid git URL" }
            if resolvedFolder.isEmpty { return "Enter a valid folder name" }
            return nil
        case .nginxSsl:
            guard configureNginx else { return nil }
            if Self.parseDomains(domain).isEmpty { return "Enter at least one domain" }
            if runtime != .staticBuild, (Int(proxyPort) ?? 0) < 1 { return "Enter valid port (1-65535)" }
            if sslMode == .attachExisting && (existingCertPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || existingKeyPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                return "Provide cert and key paths"
            }
            if sslMode == .customPaste && (customCertPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || customKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                return "Paste or import cert & key"
            }
            return nil
        default:
            return nil
        }
    }

    private var resolvedFolder: String {
        let typed = Self.sanitizeFolder(folder)
        if !typed.isEmpty { return typed }
        return Self.folderFromGitURL(gitURL)
    }

    private var primaryDomain: String {
        Self.parseDomains(domain).first ?? ""
    }

    private func loadServerNginxAndCerts() async {
        guard webStackStatus == nil && !loadingServerMeta else { return }
        loadingServerMeta = true
        defer { loadingServerMeta = false }
        async let statusTask = app.session.fetchWebStackStatus()
        async let certsTask = app.session.fetchServerSSLCerts()
        let (st, certs) = await (statusTask, certsTask)
        webStackStatus = st
        serverCerts = certs
    }

    private func advance() {
        guard canContinue else { return }
        if step != .review, let next = Step(rawValue: step.rawValue + 1) {
            if step == .source {
                let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if useCustomToken && !t.isEmpty {
                    app.addGitToken(name: "Token for \(resolvedFolder)", token: t, setAsDefault: app.gitTokens.isEmpty)
                }
                if pm2Name.isEmpty { pm2Name = resolvedFolder }
                if dockerName.isEmpty { dockerName = Self.sanitizeDockerName(resolvedFolder) }
            }
            step = next
            return
        }
        submit()
    }

    private func submit() {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if useCustomToken && !t.isEmpty {
            app.addGitToken(name: "Token for \(resolvedFolder)", token: t, setAsDefault: app.gitTokens.isEmpty)
        }
        let pm2Trimmed = pm2Name.trimmingCharacters(in: .whitespacesAndNewlines)
        let dockerTrimmed = dockerName.trimmingCharacters(in: .whitespacesAndNewlines)

        let rel: String
        if destRoot == projectsRoot || destRoot == projectsRoot + "/" {
            rel = resolvedFolder
        } else {
            let prefix = projectsRoot.hasSuffix("/") ? projectsRoot : projectsRoot + "/"
            if destRoot.hasPrefix(prefix) {
                let rest = String(destRoot.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                rel = rest.isEmpty ? resolvedFolder : "\(rest)/\(resolvedFolder)"
            } else {
                rel = resolvedFolder
            }
        }

        let resolvedOutDir: String
        if staticOutputDir == "custom" {
            let custom = customStaticDir.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedOutDir = custom.isEmpty ? "auto" : custom
        } else {
            resolvedOutDir = staticOutputDir
        }

        onCreate(
            AddProjectPlan(
                parent: destRoot,
                folder: resolvedFolder,
                url: gitURL.trimmingCharacters(in: .whitespacesAndNewlines),
                branch: branch.trimmingCharacters(in: .whitespacesAndNewlines),
                token: t.isEmpty ? app.githubToken : t,
                projectId: rel.replacingOccurrences(of: "/", with: "--"),
                envText: envText,
                copyEnvExampleIfEmpty: copyEnvExampleIfEmpty,
                runtime: runtime,
                pm2Name: pm2Trimmed.isEmpty ? resolvedFolder : pm2Trimmed,
                pm2Start: pm2Start.trimmingCharacters(in: .whitespacesAndNewlines),
                pm2RunBuild: pm2RunBuild,
                dockerName: dockerTrimmed.isEmpty ? Self.sanitizeDockerName(resolvedFolder) : dockerTrimmed,
                dockerPortMapping: dockerPortMapping.trimmingCharacters(in: .whitespacesAndNewlines),
                staticBuildCommand: staticBuildCommand.trimmingCharacters(in: .whitespacesAndNewlines),
                staticOutputDir: resolvedOutDir,
                configureNginx: configureNginx,
                domain: Self.parseDomains(domain).joined(separator: " "),
                proxyPort: proxyPort.isEmpty ? "3000" : proxyPort,
                enableWebSockets: enableWebSockets,
                isSPA: isSPA,
                sslMode: configureNginx ? sslMode : .none,
                sslEmail: sslEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                sslRedirectHTTPS: sslRedirectHTTPS,
                autoInstallCertbot: autoInstallCertbot,
                existingCertPath: existingCertPath.trimmingCharacters(in: .whitespacesAndNewlines),
                existingKeyPath: existingKeyPath.trimmingCharacters(in: .whitespacesAndNewlines),
                customCertPEM: customCertPEM,
                customKeyPEM: customKeyPEM
            )
        )
    }

    // MARK: - Static Utilities

    static func isGitURL(_ url: String) -> Bool {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 400, !s.contains("\n"), !s.contains("..") else { return false }
        let lower = s.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("git@") || lower.hasPrefix("ssh://")
    }

    static func folderFromGitURL(_ url: String) -> String {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix(".git") { s = String(s.dropLast(4)) }
        if let slash = s.lastIndex(of: "/") {
            s = String(s[s.index(after: slash)...])
        } else if let colon = s.lastIndex(of: ":") {
            s = String(s[s.index(after: colon)...])
            if let slash = s.lastIndex(of: "/") {
                s = String(s[s.index(after: slash)...])
            }
        }
        return sanitizeFolder(s)
    }

    static func sanitizeFolder(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let filtered = String(trimmed.unicodeScalars.filter { allowed.contains($0) })
        if filtered.isEmpty || filtered == "." || filtered == ".." { return "" }
        return filtered
    }

    static func sanitizeDockerName(_ name: String) -> String {
        let lower = name.lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._-")
        let filtered = String(lower.unicodeScalars.filter { allowed.contains($0) })
        return filtered.isEmpty ? "app" : filtered
    }

    static func parseDomains(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ", \n\t")
        let tokens = raw.components(separatedBy: separators)
            .map { item -> String in
                var s = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if s.hasPrefix("https://") { s = String(s.dropFirst(8)) }
                if s.hasPrefix("http://") { s = String(s.dropFirst(7)) }
                if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
                return s
            }
            .filter { !$0.isEmpty }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.*-")
        var unique: [String] = []
        for t in tokens {
            guard t.contains("."), t.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { continue }
            if !unique.contains(t) { unique.append(t) }
        }
        return unique
    }

    static func detectPortFromEnv(_ env: String) -> String? {
        for rawLine in env.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let key = parts[0].uppercased()
            if key == "PORT" || key == "APP_PORT" || key == "SERVER_PORT" {
                let val = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if let n = Int(val), (1...65535).contains(n) {
                    return String(n)
                }
            }
        }
        return nil
    }

    private static func pickTextFile(allowedExtensions: [String]) -> String? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        if !allowedExtensions.isEmpty {
            panel.allowedContentTypes = [.data, .plainText, .item]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
