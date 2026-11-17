import SwiftUI

struct HealthView: View {
    @EnvironmentObject var app: AppState
    @State private var newTargetName: String = ""
    @State private var newTargetUrl: String = ""
    @State private var showingAddTargetSheet: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: "heart.text.square")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(app.accent)
                        Text("Health & Uptime")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(STT.zinc100)
                    }
                    Text("Realtime server system stats, alert rules & HTTP endpoint checks")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                HStack(spacing: 8) {
                    STTButton(title: "Check Endpoints", symbol: "arrow.clockwise", kind: .normal) {
                        Task { await app.checkUptimeTargets() }
                    }
                    STTButton(title: "Add Uptime Target", symbol: "plus", kind: .primary) {
                        showingAddTargetSheet = true
                    }
                }
            }
            .padding(16)
            .background(STT.card)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                VStack(spacing: 16) {
                    // System Stat Summaries
                    HStack(spacing: 12) {
                        HealthMetricCard(title: "CPU Load", value: healthPercent(\.cpu), icon: "cpu", color: STT.cyan)
                        HealthMetricCard(title: "RAM Usage", value: healthPercent(\.ram), icon: "memorychip", color: STT.emerald)
                        HealthMetricCard(title: "Disk Usage", value: healthPercent(\.disk), icon: "internaldrive", color: STT.amber)
                        HealthMetricCard(title: "Active Connections", value: healthConnections, icon: "network", color: STT.violet)
                    }

                    // Alert Threshold Rules Section
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "bell.badge")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.amber)
                            Text("System Alert Rules & Thresholds")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.zinc200)
                            Spacer()
                        }

                        VStack(spacing: 8) {
                            ForEach($app.healthAlertRules) { $rule in
                                HStack {
                                    Toggle("", isOn: $rule.isEnabled)
                                        .labelsHidden()
                                        .toggleStyle(.checkbox)
                                    Text(rule.metricName)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(STT.zinc200)
                                    Spacer()
                                    Text("Alert when >")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                    Text(String(format: "%.0f%%", rule.thresholdPercent))
                                        .font(STT.monoXs)
                                        .fontWeight(.bold)
                                        .foregroundStyle(rule.isTriggered ? STT.red : STT.cyan)
                                    if rule.isTriggered {
                                        Text("TRIGGERED")
                                            .font(STT.monoXs)
                                            .fontWeight(.bold)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(STT.red.opacity(0.2))
                                            .foregroundStyle(STT.red)
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(10)
                                .background(STT.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                            }
                        }
                    }
                    .padding(16)
                    .background(STT.card)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

                    // HTTP Uptime Monitoring Targets Section
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "globe.americas.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.cyan)
                            Text("HTTP Endpoint Uptime Targets")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(STT.zinc200)
                            Spacer()
                            Text("\(app.uptimeTargets.filter { $0.isUp }.count)/\(app.uptimeTargets.count) UP")
                                .font(STT.monoXs)
                                .fontWeight(.bold)
                                .foregroundStyle(STT.emerald)
                        }

                        if app.uptimeTargets.isEmpty {
                            Text("No uptime target endpoints configured. Click 'Add Uptime Target' to add one.")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                                .padding(16)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(app.uptimeTargets) { target in
                                    HStack(spacing: 12) {
                                        Circle()
                                            .fill(target.isUp ? STT.emerald : STT.red)
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(target.name)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(STT.zinc100)
                                            Text(target.url)
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.zinc500)
                                        }
                                        Spacer()
                                        HStack(spacing: 16) {
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text("HTTP \(target.statusCode)")
                                                    .font(STT.monoXs)
                                                    .fontWeight(.bold)
                                                    .foregroundStyle(target.isUp ? STT.emerald : STT.red)
                                                Text("\(target.latencyMs) ms")
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.zinc400)
                                            }
                                            Button {
                                                app.uptimeTargets.removeAll(where: { $0.id == target.id })
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(STT.zinc500)
                                            }
                                            .buttonStyle(.plain)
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
                    // Gemini AI Health Diagnostics Section
                    AIHealthDiagnosticsCard()
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showingAddTargetSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Add HTTP Uptime Target")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.zinc100)
                STTField(label: "Target Name", text: $newTargetName, placeholder: "e.g., Node API Server")
                STTField(label: "Target URL", text: $newTargetUrl, placeholder: "e.g., http://localhost:3000/health")
                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { showingAddTargetSheet = false }
                    STTButton(title: "Add Target", kind: .primary) {
                        guard !newTargetName.isEmpty && !newTargetUrl.isEmpty else { return }
                        app.uptimeTargets.append(UptimeTarget(name: newTargetName, url: newTargetUrl))
                        newTargetName = ""
                        newTargetUrl = ""
                        showingAddTargetSheet = false
                        Task { await app.checkUptimeTargets() }
                    }
                }
            }
            .padding(20)
            .frame(width: 400)
            .background(STT.card)
        }
        .task {
            await app.checkUptimeTargets()
        }
    }

    private func healthPercent(_ key: KeyPath<HealthHistoryPoint, Double>) -> String {
        guard let sample = app.healthHistory.last else { return "—" }
        return String(format: "%.1f%%", sample[keyPath: key])
    }

    private var healthConnections: String {
        guard let sample = app.healthHistory.last else { return "—" }
        return Formatters.digits(sample.connections)
    }
}

struct HealthMetricCard: View {
    var title: String
    var value: String
    var icon: String
    var color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text(value)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(STT.zinc100)
            }
            Spacer()
        }
        .padding(12)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }
}

struct AIHealthDiagnosticsCard: View {
    @EnvironmentObject var app: AppState
    @State private var isAnalyzing = false
    @State private var insight: GeminiInsightResponse? = nil
    @State private var errorMessage: String? = nil
    @State private var executingAction: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(STT.cyan)
                        Text("Gemini AI Health & Anomaly Diagnostics")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(STT.zinc200)
                    }
                    Text("Deep-dive AI analysis on live CPU, Memory, Disk thresholds, and uptime target health.")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                }
                Spacer()
                STTButton(
                    title: isAnalyzing ? "Diagnosing..." : "Analyze Health & Anomalies",
                    symbol: "sparkles",
                    kind: .primary,
                    enabled: !isAnalyzing && app.hasGeminiApiKey,
                    loading: isAnalyzing
                ) {
                    runDiagnostics()
                }
            }

            if !app.hasGeminiApiKey {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(STT.amber)
                    Text("Gemini API key missing. Please configure key in Settings > Gemini AI.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.amber)
                }
                .padding(10)
                .background(STT.amber.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            if let err = errorMessage {
                ErrorBanner(text: err)
            }

            if let res = insight {
                VStack(alignment: .leading, spacing: 12) {
                    Text(res.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(STT.emerald)

                    Text(res.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc200)

                    Divider()

                    Text("Technical Breakdown:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)

                    Text(res.detailedAnalysis)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc300)

                    if !res.recommendedActions.isEmpty {
                        Text("Recommended Remediation Steps:")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(STT.amber)

                        VStack(spacing: 8) {
                            ForEach(res.recommendedActions) { action in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(action.actionTitle)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(STT.zinc100)
                                    Text(action.reasoning)
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc400)

                                    if let cmd = action.command, !cmd.isEmpty {
                                        HStack {
                                            Text(cmd)
                                                .font(STT.monoXs)
                                                .foregroundStyle(STT.cyan)
                                                .padding(6)
                                                .background(STT.zinc950)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                            Spacer()
                                            STTButton(
                                                title: executingAction == cmd ? "Executing..." : "Execute Command",
                                                symbol: "bolt.fill",
                                                kind: .primary,
                                                loading: executingAction == cmd
                                            ) {
                                                executeRemediation(cmd)
                                            }
                                        }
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
                .padding(12)
                .background(STT.bg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
            }
        }
        .padding(16)
        .background(STT.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    private func runDiagnostics() {
        guard app.hasGeminiApiKey else { return }
        isAnalyzing = true
        errorMessage = nil

        let lastStat = app.healthHistory.last
        let cpu = String(format: "%.1f%%", lastStat?.cpu ?? 0.0)
        let ram = String(format: "%.1f%%", lastStat?.ram ?? 0.0)
        let disk = String(format: "%.1f%%", lastStat?.disk ?? 0.0)
        let alerts = app.healthAlertRules.filter { $0.isTriggered }.map { "\($0.metricName) triggered (\($0.thresholdPercent)%)" }.joined(separator: ", ")
        let uptimeDown = app.uptimeTargets.filter { !$0.isUp }.map { "\($0.name) (\($0.url)) down" }.joined(separator: ", ")

        let context = """
        CPU Usage: \(cpu)
        Memory Usage: \(ram)
        Disk Usage: \(disk)
        Triggered Alerts: \(alerts.isEmpty ? "None" : alerts)
        Down Endpoints: \(uptimeDown.isEmpty ? "None" : uptimeDown)
        """

        Task {
            do {
                let res = try await GeminiService.shared.analyzeBenchmarkOrHealth(
                    contextText: context,
                    analysisType: "Server Health Anomaly",
                    apiKey: app.geminiApiKey
                )
                await MainActor.run {
                    self.insight = res
                    self.isAnalyzing = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isAnalyzing = false
                }
            }
        }
    }

    private func executeRemediation(_ command: String) {
        executingAction = command
        Task {
            do {
                let _ = try await app.session.exec(command)
                await MainActor.run {
                    self.executingAction = nil
                    app.showToast("Remediation command executed successfully!")
                }
            } catch {
                await MainActor.run {
                    self.executingAction = nil
                    app.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }
}

