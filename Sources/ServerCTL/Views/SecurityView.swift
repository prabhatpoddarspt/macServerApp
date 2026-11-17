import SwiftUI

struct SecurityView: View {
    @EnvironmentObject var app: AppState
    @State private var newPortToOpen: String = ""
    @State private var newAction: String = "ALLOW"
    @State private var selectedSecTab: SecuritySubTab = .ports

    enum SecuritySubTab: String, CaseIterable, Identifiable {
        case ports = "Listening Ports"
        case ufw = "UFW Firewall"
        case ssl = "SSL Certificates"
        case aiAudit = "AI Security Advisor"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .ports: return "network"
            case .ufw: return "shield.fill"
            case .ssl: return "lock.shield.fill"
            case .aiAudit: return "sparkles"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: "shield.checkerboard")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(app.accent)
                        Text("Security & Network")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text("Audit active listening ports, UFW firewall rules & SSL/TLS certificate health")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(title: "Audit & Refresh", symbol: "arrow.clockwise", kind: .normal, loading: app.loadingSecurity) {
                    Task { await app.fetchSecurityData() }
                }
            }
            .padding(16)
            .background(STT.card)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            // Sub tab selector
            HStack(spacing: 12) {
                ForEach(SecuritySubTab.allCases) { subTab in
                    Button {
                        selectedSecTab = subTab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: subTab.symbol)
                                .font(.system(size: 12))
                            Text(subTab.rawValue)
                                .font(.system(size: 12, weight: selectedSecTab == subTab ? .semibold : .medium))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(selectedSecTab == subTab ? STT.zinc100 : STT.zinc500)
                        .background(selectedSecTab == subTab ? STT.zinc800 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(STT.sidebar)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                VStack(spacing: 16) {
                    switch selectedSecTab {
                    case .ports:
                        ListeningPortsSection()
                    case .ufw:
                        UFWFirewallSection(newPortToOpen: $newPortToOpen, newAction: $newAction)
                    case .ssl:
                        SSLCertificatesSection()
                    case .aiAudit:
                        AISecurityAuditSection()
                    }
                }
                .padding(16)
            }
        }
        .task {
            await app.fetchSecurityData()
        }
    }
}

struct ListeningPortsSection: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Active Server Listening Ports (\(app.listeningPorts.count))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.zinc200)
                Spacer()
            }

            if app.listeningPorts.isEmpty {
                Text("No listening ports detected or fetch in progress...")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .padding(16)
            } else {
                VStack(spacing: 6) {
                    ForEach(app.listeningPorts) { portInfo in
                        HStack(spacing: 12) {
                            Text(verbatim: ":\(Formatters.digits(portInfo.port))")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.cyan)
                                .frame(width: 60, alignment: .leading)
                            Text(portInfo.protocolType)
                                .font(STT.monoXs)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(STT.zinc800)
                                .foregroundStyle(STT.zinc300)
                                .clipShape(Capsule())
                            Text(portInfo.bindAddress)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                                .frame(width: 100, alignment: .leading)
                            Text(portInfo.processName)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc200)
                            Spacer()
                            STTButton(title: "Tunnel to PC", symbol: "arrow.triangle.swap", kind: .ghost) {
                                app.openTunnelForPort(portInfo.port, name: "\(portInfo.processName) (:\(portInfo.port))")
                            }
                        }
                        .padding(10)
                        .background(STT.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }
}

struct UFWFirewallSection: View {
    @EnvironmentObject var app: AppState
    @Binding var newPortToOpen: String
    @Binding var newAction: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("UFW Firewall Rules")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.zinc200)
                Spacer()
                Text(app.ufwStatusText)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.amber)
            }

            // Quick Add Rule Controls
            HStack(spacing: 8) {
                STTField(label: "", text: $newPortToOpen, placeholder: "Port (e.g. 80, 443, 3000)")
                    .frame(width: 220)
                Picker("", selection: $newAction) {
                    Text("ALLOW").tag("ALLOW")
                    Text("DENY").tag("DENY")
                }
                .pickerStyle(.segmented)
                .frame(width: 150)

                STTButton(title: "Apply Rule", symbol: "plus.shield", kind: .primary) {
                    guard !newPortToOpen.isEmpty else { return }
                    Task {
                        await app.toggleUFWRule(addPort: newPortToOpen, action: newAction)
                        newPortToOpen = ""
                    }
                }
            }
            .padding(12)
            .background(STT.bg)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            if app.ufwRules.isEmpty {
                Text("No custom UFW firewall rules returned.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .padding(16)
            } else {
                VStack(spacing: 6) {
                    ForEach(app.ufwRules) { rule in
                        HStack(spacing: 12) {
                            Text("#\(rule.ruleNumber)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                            Text(rule.toPort)
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.zinc100)
                            Text(rule.action)
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(rule.action == "ALLOW" ? STT.emerald.opacity(0.2) : STT.red.opacity(0.2))
                                .foregroundStyle(rule.action == "ALLOW" ? STT.emerald : STT.red)
                                .clipShape(Capsule())
                            Text("from \(rule.fromIP)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            Spacer()
                        }
                        .padding(10)
                        .background(STT.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }
}

struct SSLCertificatesSection: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SSL / TLS Certificates Tracker")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.zinc200)
                Spacer()
            }

            if app.sslCerts.isEmpty {
                Text("No active Certbot SSL certificates found.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                    .padding(16)
            } else {
                VStack(spacing: 8) {
                    ForEach(app.sslCerts) { cert in
                        HStack(spacing: 12) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(cert.isExpired ? STT.red : (cert.isWarning ? STT.amber : STT.emerald))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cert.domain)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(STT.zinc100)
                                Text("Issuer: \(cert.issuer)")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(cert.isExpired ? "EXPIRED" : "Valid (\(cert.daysRemaining) days left)")
                                    .font(STT.monoXs)
                                    .fontWeight(.bold)
                                    .foregroundStyle(cert.isExpired ? STT.red : (cert.isWarning ? STT.amber : STT.emerald))
                                Text(cert.certPath)
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                            }
                        }
                        .padding(12)
                        .background(STT.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }
                }
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }
}

struct AISecurityAuditSection: View {
    @EnvironmentObject var app: AppState
    @State private var isRunning = false
    @State private var auditResult: GeminiSecurityAuditResponse? = nil
    @State private var auditError: String? = nil
    @State private var executingCommand: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(STT.cyan)
                        Text("Gemini AI Cyber Hardening Audit")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text("Automated security vulnerability scan based on listening ports, UFW firewall rules, and SSL configuration.")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                }
                Spacer()
                STTButton(
                    title: isRunning ? "Auditing Server..." : "Run AI Security Audit",
                    symbol: "shield.checkerboard",
                    kind: .primary,
                    enabled: !isRunning && app.hasGeminiApiKey,
                    loading: isRunning
                ) {
                    runAudit()
                }
            }

            if !app.hasGeminiApiKey {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(STT.amber)
                    Text("Gemini API key missing. Please add your key in Settings > Gemini AI.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.amber)
                }
                .padding(12)
                .background(STT.amber.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            if let err = auditError {
                ErrorBanner(text: err)
            }

            if let res = auditResult {
                VStack(alignment: .leading, spacing: 16) {
                    // Scorecard Header
                    HStack(spacing: 16) {
                        VStack(spacing: 4) {
                            Text("\(res.securityScore)")
                                .font(.system(size: 32, weight: .black, design: .monospaced))
                                .foregroundStyle(scoreColor(res.securityScore))
                            Text("SECURITY SCORE")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                        .padding(16)
                        .background(STT.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Executive Summary")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(STT.zinc200)
                            Text(res.summary)
                                .font(.system(size: 12))
                                .foregroundStyle(STT.zinc300)
                        }
                    }

                    Divider()

                    Text("Identified Risks & Remediation Steps (\(res.items.count)):")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc200)

                    VStack(spacing: 10) {
                        ForEach(res.items) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    severityBadge(item.severity)
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(STT.zinc100)
                                    Spacer()
                                }

                                Text(item.explanation)
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc300)

                                if let cmd = item.remediationCommand, !cmd.isEmpty {
                                    HStack {
                                        Text(cmd)
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.amber)
                                            .padding(6)
                                            .background(STT.zinc950)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                        Spacer()
                                        STTButton(
                                            title: executingCommand == cmd ? "Executing..." : "Apply Fix",
                                            symbol: "bolt.fill",
                                            kind: .primary,
                                            loading: executingCommand == cmd
                                        ) {
                                            executeFix(cmd)
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .background(STT.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 85 { return STT.emerald }
        if score >= 60 { return STT.amber }
        return STT.rose
    }

    @ViewBuilder
    private func severityBadge(_ severity: String) -> some View {
        let s = severity.uppercased()
        let color: Color = s == "HIGH" ? STT.rose : (s == "MEDIUM" ? STT.amber : STT.cyan)
        Text(s)
            .font(STT.monoXs)
            .fontWeight(.bold)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func runAudit() {
        guard app.hasGeminiApiKey else { return }
        isRunning = true
        auditError = nil
        
        let portsSummary = app.listeningPorts.map { ":\($0.port) (\($0.processName) on \($0.bindAddress))" }.joined(separator: ", ")
        let ufwSummary = app.ufwRules.map { "\($0.toPort) -> \($0.action)" }.joined(separator: ", ")
        let sslSummary = app.sslCerts.map { "\($0.domain) (Days left: \($0.daysRemaining))" }.joined(separator: ", ")
        
        let context = """
        Listening Ports: \(portsSummary)
        UFW Firewall Rules: \(ufwSummary)
        SSL Certificates: \(sslSummary)
        """
        
        Task {
            do {
                let res = try await GeminiService.shared.auditServerSecurity(securityContext: context, apiKey: app.geminiApiKey)
                await MainActor.run {
                    self.auditResult = res
                    self.isRunning = false
                }
            } catch {
                await MainActor.run {
                    self.auditError = error.localizedDescription
                    self.isRunning = false
                }
            }
        }
    }

    private func executeFix(_ command: String) {
        executingCommand = command
        Task {
            do {
                let _ = try await app.session.exec(command)
                await MainActor.run {
                    self.executingCommand = nil
                    app.showToast("Executed remediation command successfully!")
                }
            } catch {
                await MainActor.run {
                    self.executingCommand = nil
                    app.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }
}

