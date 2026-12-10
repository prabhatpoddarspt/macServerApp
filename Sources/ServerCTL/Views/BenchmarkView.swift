import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct BenchmarkView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var live = LogStreamController()
    @State private var processes: [PM2Process] = []
    @State private var target = ""
    @State private var sample = 4000
    @State private var hideOptions = false
    @State private var liveMode = true
    @State private var loading = false
    @State private var error: String?
    @State private var scanned = 0
    @State private var hits: [HTTPRequestHit] = []
    @State private var report = HTTPBenchmarkReport()
    @State private var catalog = HTTPBenchmarkReport()
    @State private var ready = false
    @State private var liveSeen: UInt64 = 0
    @State private var liveReady = false
    @State private var selectedMethod = ""
    @State private var selectedAPI = ""
    @State private var apiQuery = ""

    // Sub-Tab Navigation state
    // 0: Log Analytics, 1: Synthetic Load Test, 2: Snapshots & Diffs, 3: SLO & Insights
    @State private var subTab: Int = 0

    // Snapshot & Diff state
    @State private var snapshotTitleInput = ""
    @State private var selectedBaselineID: UUID?

    // Synthetic Load Runner state
    @State private var synthConfig = SyntheticLoadConfig()
    @State private var synthRunning = false
    @State private var synthProgress: Double = 0.0
    @State private var synthResult: SyntheticLoadResult?
    @State private var synthError: String?

    private var timingCol: CGFloat { 84 }

    private var processSources: [LogSource] {
        var items = [LogSource(id: "", label: "All processes")]
            + processes.map { LogSource(id: $0.name, label: $0.name) }
        if !target.isEmpty && !items.contains(where: { $0.id == target }) {
            items.append(LogSource(id: target, label: target))
        }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Benchmark",
                subtitle: subtitle,
                actions: AnyView(headerActions)
            )

            // Segmented Sub-Tab Bar
            subTabBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error {
                        ErrorBanner(text: error) { Task { await analyze() } }
                    }

                    switch subTab {
                    case 0:
                        analyticsSubView
                    case 1:
                        syntheticRunnerSubView
                    case 2:
                        snapshotsAndDiffsSubView
                    case 3:
                        sloAndInsightsSubView
                    default:
                        analyticsSubView
                    }
                }
                .padding(24)
            }
        }
        .task {
            target = app.benchmarkTarget
            await loadProcesses()
            if liveMode {
                startLiveCapture()
            } else {
                await analyze()
            }
            ready = true
        }
        .onChange(of: hideOptions) { _, _ in
            if hideOptions, selectedMethod == "OPTIONS" { selectedMethod = "" }
            if hideOptions, selectedAPI.hasPrefix("OPTIONS ") { selectedAPI = "" }
            rebuild()
        }
        .onChange(of: selectedMethod) { _, method in
            if !method.isEmpty, !selectedAPI.isEmpty, !selectedAPI.hasPrefix(method + " ") {
                selectedAPI = ""
            }
            rebuild()
        }
        .onChange(of: selectedAPI) { _, _ in rebuild() }
        .onChange(of: target) { _, new in
            app.benchmarkTarget = new
            selectedMethod = ""
            selectedAPI = ""
            apiQuery = ""
            guard ready else { return }
            Task { await analyze() }
        }
        .onChange(of: liveMode) { _, _ in
            guard ready else { return }
            Task { await analyze() }
        }
        .onChange(of: live.lines.last?.id) { _, id in
            guard liveMode, let id, id > liveSeen else { return }
            let fresh = live.lines.filter { $0.id > liveSeen }
            liveSeen = id
            consumeLive(fresh)
        }
        .onDisappear {
            live.stop()
        }
    }

    // MARK: - Navigation Header & Sub-Bar

    @ViewBuilder
    private var headerActions: some View {
        HStack(spacing: 8) {
            if subTab == 0 {
                Picker("Process", selection: $target) {
                    ForEach(processSources) { src in
                        Text(src.label).tag(src.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 160)

                Picker("Sample", selection: $sample) {
                    Text("1k lines").tag(1000)
                    Text("4k lines").tag(4000)
                    Text("8k lines").tag(8000)
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 110)
                .disabled(liveMode)
                .help(liveMode ? "Sample size applies to previous logs. Live mode ignores them." : "How many previous log lines to analyze")

                Toggle("Hide OPTIONS", isOn: $hideOptions)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc400)
                    .help("CORS preflight often dwarfs real API traffic")

                Toggle("Live", isOn: $liveMode)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, weight: liveMode ? .semibold : .regular))
                    .foregroundStyle(liveMode ? STT.emerald : STT.zinc400)
                    .help("Ignore previous logs and score only new requests as they arrive")

                STTButton(title: liveMode ? "Reset" : "Analyze", symbol: liveMode ? "dot.radiowaves.left.and.right" : "speedometer", kind: .primary, loading: loading) {
                    Task { await analyze() }
                }
            }

            STTButton(
                title: "Export HTML",
                symbol: "square.and.arrow.down",
                kind: .outline,
                enabled: report.requestCount > 0 && !loading
            ) {
                downloadReport()
            }
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            subTabItem("Log Analytics", symbol: "chart.bar.xaxis", index: 0)
            subTabItem("Synthetic Load Test", symbol: "bolt.fill", index: 1)
            subTabItem("Snapshots & Diffs", symbol: "doc.on.doc.fill", index: 2, badgeCount: app.benchmarkSnapshots.count)
            subTabItem("SLO & Insights", symbol: "target", index: 3, badgeCount: report.generateAdvisories().count)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(STT.zinc900.opacity(0.4))
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private func subTabItem(_ title: String, symbol: String, index: Int, badgeCount: Int = 0) -> some View {
        let active = subTab == index
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                subTab = index
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? app.accent : STT.zinc400)
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? STT.zinc100 : STT.zinc400)

                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(STT.monoXs)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(active ? app.accent.opacity(0.2) : STT.zinc800)
                        .foregroundStyle(active ? app.accent : STT.zinc400)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(active ? STT.zinc800 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(active ? STT.zinc700 : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        if loading && !liveMode { return "Reading PM2 HTTP logs…" }
        if liveMode && report.requestCount == 0 { return "Live mode · listening for incoming HTTP requests" }
        if report.requestCount == 0 { return "Parse HTTP timing lines from PM2 process logs" }
        let src = target.isEmpty ? "all processes" : target
        let focus = selectedAPI.isEmpty ? (selectedMethod.isEmpty ? "" : " · \(selectedMethod)") : " · \(selectedAPI)"
        let windowStr = liveMode ? " · live mode" : (report.window > 0 ? String(format: " · %.0fs window", report.window) : "")
        return "\(src)\(focus) · \(report.requestCount) requests scored\(windowStr)"
    }

    // MARK: - Sub-View 0: Log Analytics

    @ViewBuilder
    private var analyticsSubView: some View {
        if report.requestCount == 0 && catalog.requestCount == 0 && !loading {
            emptyState
        } else {
            heroGradeCard
            summaryGrid
            if !report.findings.isEmpty {
                findingsCard
            }
            tables
            resourceHotspots
            processResourceCard
            HStack(alignment: .top, spacing: 12) {
                latencyCard
                statusCard
                trafficCard
            }
            timelineCard
            histogramCard
        }
    }

    private var heroGradeCard: some View {
        let slo = report.evaluateSLO(targets: app.sloTargets)
        return STTCard {
            HStack(spacing: 20) {
                // Left Grade Badge
                VStack(spacing: 4) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(gradeColor.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(gradeColor.opacity(0.4), lineWidth: 1.5))
                        VStack(spacing: 2) {
                            Text(gradeLetter)
                                .font(.system(size: 28, weight: .bold, design: .monospaced))
                                .foregroundStyle(gradeColor)
                            Text(report.grade.title)
                                .font(STT.monoXs)
                                .foregroundStyle(gradeColor)
                        }
                    }
                    .frame(width: 80, height: 72)
                }

                // Middle Quick Insights
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("HTTP PERFORMANCE HEALTH")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc400)

                        Text("SLO Health \(String(format: "%.0f%%", slo.scorePct))")
                            .font(STT.monoXs)
                            .foregroundStyle(slo.overallPassed ? STT.emerald : STT.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((slo.overallPassed ? STT.emerald : STT.amber).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }

                    Text(report.grade.hint)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(STT.zinc100)

                    HStack(spacing: 16) {
                        HStack(spacing: 4) {
                            Circle().fill(STT.emerald).frame(width: 6, height: 6)
                            Text("Throughput: \(report.rps > 0 ? Formatters.rps(report.rps) : "—")")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                        }
                        HStack(spacing: 4) {
                            Circle().fill(report.p95Ms >= 300 ? STT.red : STT.cyan).frame(width: 6, height: 6)
                            Text("p95: \(Formatters.ms(report.p95Ms))")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                        }
                        HStack(spacing: 4) {
                            Circle().fill(report.errorRate > 1.0 ? STT.red : STT.emerald).frame(width: 6, height: 6)
                            Text("5xx Errors: \(String(format: "%.1f%%", report.errorRate))")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc300)
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer()

                // Save Snapshot Quick Action
                VStack(alignment: .trailing, spacing: 8) {
                    STTButton(title: "Save Snapshot", symbol: "camera.fill", kind: .outline) {
                        saveCurrentSnapshot()
                    }
                    Text("\(app.benchmarkSnapshots.count) snapshots saved")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
            }
            .padding(4)
        }
    }

    private var gradeLetter: String {
        switch report.grade {
        case .excellent: return "A+"
        case .good: return "B"
        case .degraded: return "C"
        case .poor: return "F"
        case .empty: return "—"
        }
    }

    // MARK: - Sub-View 1: Synthetic Load Test Runner

    @ViewBuilder
    private var syntheticRunnerSubView: some View {
        VStack(alignment: .leading, spacing: 16) {
            STTCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(app.accent)
                        Text("SYNTHETIC HTTP LOAD GENERATOR")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc200)
                        Spacer()
                        if synthRunning {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Running load test…")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.cyan)
                            }
                        }
                    }

                    Text("Generate synthetic HTTP load against target server endpoints to measure real-time throughput, latency distribution, and error handling.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc400)

                    Divider().background(STT.border)

                    // Target URL & Method Row
                    HStack(spacing: 12) {
                        Picker("Method", selection: $synthConfig.method) {
                            Text("GET").tag("GET")
                            Text("POST").tag("POST")
                            Text("PUT").tag("PUT")
                            Text("DELETE").tag("DELETE")
                        }
                        .pickerStyle(.menu)
                        .frame(width: 100)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Target Endpoint URL")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            TextField("http://localhost:3000/api/users", text: $synthConfig.targetUrl)
                                .textFieldStyle(.plain)
                                .font(STT.monoSm)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(STT.zinc900)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                        }
                    }

                    // Concurrency & Request Count Controls
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Concurrency (\(synthConfig.concurrency) connections)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            Picker("Concurrency", selection: $synthConfig.concurrency) {
                                Text("5 Workers").tag(5)
                                Text("10 Workers").tag(10)
                                Text("25 Workers").tag(25)
                                Text("50 Workers").tag(50)
                            }
                            .pickerStyle(.menu)
                            .frame(width: 140)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Total Requests")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            Picker("Total Requests", selection: $synthConfig.totalRequests) {
                                Text("50 Requests").tag(50)
                                Text("100 Requests").tag(100)
                                Text("250 Requests").tag(250)
                                Text("500 Requests").tag(500)
                            }
                            .pickerStyle(.menu)
                            .frame(width: 140)
                        }

                        Spacer()

                        STTButton(
                            title: synthRunning ? "Testing…" : "Run Load Test",
                            symbol: "flame.fill",
                            kind: .primary,
                            enabled: !synthConfig.targetUrl.isEmpty && !synthRunning,
                            loading: synthRunning
                        ) {
                            Task { await runSyntheticLoadTest() }
                        }
                    }

                    if (synthConfig.method == "POST" || synthConfig.method == "PUT") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("JSON Body Payload")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            CodeEditorView(
                                text: $synthConfig.bodyPayload,
                                language: .json,
                                fontSize: 11,
                                showLineNumbers: false
                            )
                            .frame(height: 60)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }

            if let err = synthError {
                ErrorBanner(text: err) { self.synthError = nil }
            }

            // Test Progress / Results Display
            if synthRunning {
                STTCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("LOAD TEST IN PROGRESS").font(STT.monoXs).tracking(1).foregroundStyle(STT.cyan)
                        ProgressView(value: synthProgress)
                            .tint(app.accent)
                        Text(String(format: "%.0f%% completed", synthProgress * 100))
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                    }
                }
            }

            if let result = synthResult {
                STTCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("SYNTHETIC BENCHMARK RESULTS")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.emerald)
                            Spacer()
                            Text(Formatters.uptime(result.totalDurationMs))
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                            stat("Completed", "\(result.completedRequests)", "checkmark.circle.fill", STT.emerald)
                            stat("Failed", "\(result.failedRequests)", "xmark.circle.fill", result.failedRequests > 0 ? STT.red : STT.zinc500)
                            stat("Throughput", Formatters.rps(result.rps), "bolt.fill", STT.amber)
                            stat("Avg Latency", Formatters.ms(result.avgMs), "clock", STT.cyan)
                            stat("p95 Latency", Formatters.ms(result.p95Ms), "timer", result.p95Ms >= 300 ? STT.red : STT.emerald)
                        }

                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Min Latency").font(STT.monoXs).foregroundStyle(STT.zinc500)
                                Text(Formatters.ms(result.minMs)).font(STT.monoSm).foregroundStyle(STT.zinc200)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("p99 Latency").font(STT.monoXs).foregroundStyle(STT.zinc500)
                                Text(Formatters.ms(result.p99Ms)).font(STT.monoSm).foregroundStyle(STT.zinc200)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Max Latency").font(STT.monoXs).foregroundStyle(STT.zinc500)
                                Text(Formatters.ms(result.maxMs)).font(STT.monoSm).foregroundStyle(result.maxMs >= 500 ? STT.red : STT.zinc200)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: - Sub-View 2: Snapshots & Diffs

    @ViewBuilder
    private var snapshotsAndDiffsSubView: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Save Baseline Snapshot Card
            STTCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "camera.fill")
                            .foregroundStyle(app.accent)
                        Text("SAVE PERFORMANCE BASELINE SNAPSHOT")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc200)
                    }

                    Text("Capture the current benchmark run parameters (p95, RPS, error rates) to compare future performance or deployment regressions.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc400)

                    HStack(spacing: 12) {
                        TextField("Snapshot label (e.g. v1.4.0 Release)", text: $snapshotTitleInput)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))

                        STTButton(
                            title: "Save Baseline",
                            symbol: "plus.circle.fill",
                            kind: .primary,
                            enabled: report.requestCount > 0
                        ) {
                            saveCurrentSnapshot()
                        }
                    }
                }
            }

            // Comparative Diff Matrix
            if app.benchmarkSnapshots.isEmpty {
                STTCard {
                    VStack(alignment: .center, spacing: 8) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 32))
                            .foregroundStyle(STT.zinc600)
                        Text("No Saved Baseline Snapshots")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(STT.zinc300)
                        Text("Click 'Save Baseline' above to save your first snapshot and enable visual before/after performance diffs.")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc500)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                }
            } else {
                STTCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("BASELINE COMPARISON (DIFF)")
                                .font(STT.monoXs)
                                .tracking(1)
                                .foregroundStyle(STT.zinc300)
                            Spacer()
                            Text("Select baseline to compare against current run")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }

                        Picker("Select Baseline", selection: $selectedBaselineID) {
                            Text("Select a baseline snapshot…").tag(nil as UUID?)
                            ForEach(app.benchmarkSnapshots) { snap in
                                Text("\(snap.title) (\(snap.target)) · \(Formatters.ms(snap.p95Ms)) p95").tag(snap.id as UUID?)
                            }
                        }
                        .pickerStyle(.menu)

                        if let selectedID = selectedBaselineID,
                           let baseline = app.benchmarkSnapshots.first(where: { $0.id == selectedID }) {
                            let diff = report.diff(from: baseline)
                            dividerLine

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                                diffStatCard(
                                    title: "Throughput (RPS)",
                                    baselineVal: Formatters.rps(baseline.rps),
                                    currentVal: Formatters.rps(report.rps),
                                    deltaText: String(format: "%+.1f%%", diff.rpsDeltaPct),
                                    isGood: diff.rpsImproved
                                )
                                diffStatCard(
                                    title: "p95 Latency",
                                    baselineVal: Formatters.ms(baseline.p95Ms),
                                    currentVal: Formatters.ms(report.p95Ms),
                                    deltaText: String(format: "%+.1f%%", diff.p95MsDeltaPct),
                                    isGood: diff.latencyImproved
                                )
                                diffStatCard(
                                    title: "Avg Latency",
                                    baselineVal: Formatters.ms(baseline.avgMs),
                                    currentVal: Formatters.ms(report.avgMs),
                                    deltaText: String(format: "%+.1f%%", diff.avgMsDeltaPct),
                                    isGood: diff.avgMsDeltaPct <= 0
                                )
                                diffStatCard(
                                    title: "5xx Error Rate",
                                    baselineVal: String(format: "%.1f%%", baseline.errorRate),
                                    currentVal: String(format: "%.1f%%", report.errorRate),
                                    deltaText: String(format: "%+.1f%%", diff.errorRateDelta),
                                    isGood: diff.errorsImproved
                                )
                            }
                        }
                    }
                }

                // Snapshots Manager Table
                STTCard(padding: 0) {
                    HStack {
                        Text("SAVED BASELINES").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                        Spacer()
                        Text("\(app.benchmarkSnapshots.count) saved")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc600)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                    ForEach(app.benchmarkSnapshots) { snap in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.title)
                                    .font(STT.monoSm)
                                    .foregroundStyle(STT.zinc100)
                                Text("\(snap.target) · \(snap.requestCount) requests")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                            }
                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("p95: \(Formatters.ms(snap.p95Ms))")
                                    .font(STT.monoSm)
                                    .foregroundStyle(snap.p95Ms >= 300 ? STT.red : STT.cyan)
                                Text("RPS: \(Formatters.rps(snap.rps))")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }

                            Button {
                                app.benchmarkSnapshots.removeAll { $0.id == snap.id }
                                if selectedBaselineID == snap.id { selectedBaselineID = nil }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(STT.zinc500)
                            }
                            .buttonStyle(.plain)
                            .help("Delete snapshot")
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                    }
                }
            }
        }
    }

    private func diffStatCard(title: String, baselineVal: String, currentVal: String, deltaText: String, isGood: Bool) -> some View {
        STTCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(STT.monoXs).foregroundStyle(STT.zinc500)
                HStack(alignment: .firstTextBaseline) {
                    Text(currentVal)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc100)
                    Spacer()
                    Text(deltaText)
                        .font(STT.monoSm)
                        .foregroundStyle(isGood ? STT.emerald : STT.red)
                }
                Text("Baseline: \(baselineVal)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
            }
        }
    }

    // MARK: - Sub-View 3: SLO & Insights

    @ViewBuilder
    private var sloAndInsightsSubView: some View {
        let slo = report.evaluateSLO(targets: app.sloTargets)
        let advisories = report.generateAdvisories()

        VStack(alignment: .leading, spacing: 16) {
            // SLO Target Configurator
            STTCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Image(systemName: "target")
                            .foregroundStyle(app.accent)
                        Text("SERVICE LEVEL OBJECTIVES (SLO / SLA TARGETS)")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc200)
                        Spacer()
                        Text("Compliance: \(String(format: "%.0f%%", slo.scorePct))")
                            .font(STT.monoSm)
                            .foregroundStyle(slo.overallPassed ? STT.emerald : STT.amber)
                    }

                    Text("Define performance compliance thresholds. ServerCTL automatically evaluates live HTTP benchmark metrics against these targets.")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc400)

                    dividerLine

                    HStack(spacing: 20) {
                        // Target p95 Latency
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Target p95 Latency").font(STT.monoXs).foregroundStyle(STT.zinc400)
                                Spacer()
                                Text(slo.p95Passed ? "PASS" : "FAIL")
                                    .font(STT.monoXs)
                                    .foregroundStyle(slo.p95Passed ? STT.emerald : STT.red)
                            }
                            HStack {
                                TextField("200", value: $app.sloTargets.targetP95Ms, formatter: NumberFormatter())
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                                Text("ms").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            }
                        }

                        // Target Max Error Rate
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Max 5xx Error Rate").font(STT.monoXs).foregroundStyle(STT.zinc400)
                                Spacer()
                                Text(slo.errorRatePassed ? "PASS" : "FAIL")
                                    .font(STT.monoXs)
                                    .foregroundStyle(slo.errorRatePassed ? STT.emerald : STT.red)
                            }
                            HStack {
                                TextField("0.5", value: $app.sloTargets.targetMaxErrorRatePct, formatter: NumberFormatter())
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                                Text("%").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            }
                        }

                        // Target Min RPS
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Min Throughput").font(STT.monoXs).foregroundStyle(STT.zinc400)
                                Spacer()
                                Text(slo.rpsPassed ? "PASS" : "FAIL")
                                    .font(STT.monoXs)
                                    .foregroundStyle(slo.rpsPassed ? STT.emerald : STT.amber)
                            }
                            HStack {
                                TextField("10", value: $app.sloTargets.targetMinRps, formatter: NumberFormatter())
                                    .textFieldStyle(.plain)
                                    .font(STT.monoSm)
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                                Text("rps").font(STT.monoXs).foregroundStyle(STT.zinc500)
                            }
                        }
                    }
                }
            }

            // Diagnostic Advisory Insights
            STTCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "lightbulb.fill")
                            .foregroundStyle(STT.amber)
                        Text("DIAGNOSTIC OPTIMIZATION ADVISORIES")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc200)
                        Spacer()
                        Text("\(advisories.count) insights")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }

                    if advisories.isEmpty {
                        Text("No performance warnings detected. Application is operating within optimal baseline parameters.")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc500)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(advisories) { adv in
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: adv.iconName)
                                        .font(.system(size: 16))
                                        .foregroundStyle(severityColor(adv.severity))
                                        .frame(width: 24)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(adv.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(STT.zinc100)
                                        Text(adv.message)
                                            .font(.system(size: 12))
                                            .foregroundStyle(STT.zinc300)

                                        if let hint = adv.actionHint {
                                            HStack(spacing: 4) {
                                                Image(systemName: "wrench.and.screwdriver.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(STT.cyan)
                                                Text(hint)
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.cyan)
                                            }
                                            .padding(.top, 2)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(STT.zinc900.opacity(0.6))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(severityColor(adv.severity).opacity(0.3), lineWidth: 1))
                            }
                        }
                    }
                }
            }

            // Gemini AI Benchmark Insights Card
            AIBenchmarkInsightCard(report: report)
        }
    }

    private func severityColor(_ severity: SmartAdvisory.Severity) -> Color {
        switch severity {
        case .critical: return STT.red
        case .warning: return STT.amber
        case .info: return STT.sky
        }
    }

    private var dividerLine: some View {
        STT.border.frame(height: 1)
    }

    // MARK: - Core Helper Views (Analytics Cards)

    private var emptyState: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(emptyTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(STT.zinc200)
                Text(emptyBody)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc400)
                if selectedAPI.isEmpty && selectedMethod.isEmpty {
                    Text("[2026-08-25T07:34:40.738Z] OPTIONS /applications/:id/master-data/getAll 204 0ms")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.cyan)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Text(emptyFooter)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                if !selectedAPI.isEmpty || !selectedMethod.isEmpty {
                    Button("Clear filter") {
                        selectedMethod = ""
                        selectedAPI = ""
                        apiQuery = ""
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.cyan)
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var emptyTitle: String {
        if !selectedAPI.isEmpty || !selectedMethod.isEmpty { return "No requests for this API" }
        if liveMode { return "Listening for live requests" }
        return "No HTTP timings in these logs"
    }

    private var emptyBody: String {
        if !selectedAPI.isEmpty || !selectedMethod.isEmpty {
            return "The current method/route filter has no matching log lines. Clear the endpoints filter, or wait for live traffic."
        }
        if liveMode {
            return "Previous logs are ignored. Hit the APIs you want to measure — only new Morgan-style request lines are scored. Expected format:"
        }
        return "Apps that log Morgan-style lines can be benchmarked, for example:"
    }

    private var emptyFooter: String {
        if !selectedAPI.isEmpty || !selectedMethod.isEmpty {
            return "Filter is active. Clear it on the endpoints table to see every route again."
        }
        if liveMode {
            return live.running
                ? "Live stream on · \(scanned) new lines since start · previous logs skipped."
                : "Live stream is starting. Previous logs will not be included."
        }
        return "\(scanned) lines scanned. Switch process or pull a larger sample if the app logs requests elsewhere."
    }

    private var summaryGrid: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 12) {
                stat("Grade", report.grade.title, "speedometer", gradeColor)
                stat("Requests", "\(report.requestCount)", "arrow.left.arrow.right", app.accent)
                stat("Throughput", report.rps > 0 ? Formatters.rps(report.rps) : "—", "bolt.fill", STT.amber)
                stat("p95", Formatters.ms(report.p95Ms), "timer", report.p95Ms >= 300 ? STT.red : STT.emerald)
                stat("Avg", Formatters.ms(report.avgMs), "clock", STT.violet)
                stat("5xx", String(format: "%.1f%%", report.errorRate), "exclamationmark.triangle", report.errorRate > 1 ? STT.red : STT.emerald)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                stat("CPU time", Formatters.ms(report.totalMs), "cpu", STT.amber)
                stat(
                    "Bandwidth",
                    report.bytesKnown ? Formatters.bytes(report.totalBytes) : "not in logs",
                    "network",
                    STT.cyan
                )
                stat(
                    "Heaviest RAM",
                    report.byProcess.first.map { "\($0.memoryMB) MB · \($0.name)" } ?? "—",
                    "memorychip",
                    STT.violet
                )
            }
        }
    }

    private var findingsCard: some View {
        STTCard {
            Text("FINDINGS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(report.findings.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(app.accent).frame(width: 5, height: 5).padding(.top, 5)
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc300)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 10)
        }
    }

    private var resourceHotspots: some View {
        HStack(alignment: .top, spacing: 12) {
            hotspotCard(
                title: "CPU-heavy APIs",
                hint: "p95 time · share of request-processing time",
                rows: Array(report.byCPU.prefix(6)),
                value: { Formatters.pct($0.cpuShare) },
                bar: { $0.cpuShare },
                color: STT.amber
            )
            hotspotCard(
                title: report.bytesKnown ? "Bandwidth-heavy APIs" : "Bandwidth",
                hint: report.bytesKnown ? "Logged response bytes" : "Add content-length to Morgan logs",
                rows: report.bytesKnown ? Array(report.byBandwidth.prefix(6)) : [],
                value: { Formatters.bytes($0.bytes) },
                bar: { row in
                    guard let top = report.byBandwidth.first, top.bytes > 0 else { return 0 }
                    return Double(row.bytes) / Double(top.bytes) * 100
                },
                color: STT.cyan
            )
            hotspotCard(
                title: "RAM-heavy APIs",
                hint: "Attributed from PM2 RSS × time share",
                rows: Array(report.byRAM.prefix(6)),
                value: { $0.attributedRamMB > 0 ? String(format: "%.0f MB", $0.attributedRamMB) : "—" },
                bar: { $0.ramShare },
                color: STT.violet
            )
        }
    }

    private var processResourceCard: some View {
        STTCard(padding: 0) {
            HStack {
                Text("PROCESS RESOURCES").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                Spacer()
                Text("Live PM2 CPU / RAM, ranked by load")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            HStack(spacing: 0) {
                headerCell("Process", nil)
                headerCell("Hits", 48)
                headerCell("Avg", timingCol, align: .trailing)
                headerCell("CPU time", timingCol, align: .trailing)
                headerCell("PM2 CPU", 70, align: .trailing)
                headerCell("PM2 RAM", 70, align: .trailing)
                headerCell("Bytes", 64, align: .trailing)
                headerCell("Heavy", 64)
            }
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(STT.zinc900.opacity(0.6))

            if report.byProcess.isEmpty {
                Text("No process attribution yet").font(STT.mono).foregroundStyle(STT.zinc600).padding(16)
            }
            ForEach(report.byProcess.prefix(8)) { row in
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Button {
                            if row.name != "(unknown)" {
                                target = target == row.name ? "" : row.name
                            }
                        } label: {
                            Text(row.name)
                                .font(STT.monoSm)
                                .foregroundStyle(target == row.name ? STT.cyan : STT.zinc200)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .disabled(row.name == "(unknown)")
                        Button {
                            if row.topEndpoint != "—" {
                                selectedAPI = selectedAPI == row.topEndpoint ? "" : row.topEndpoint
                            }
                        } label: {
                            Text(row.topEndpoint)
                                .font(STT.monoXs)
                                .foregroundStyle(selectedAPI == row.topEndpoint ? STT.cyan : STT.zinc600)
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }
                        .buttonStyle(.plain)
                        .disabled(row.topEndpoint == "—")
                        .help(row.topEndpoint == "—" ? "" : "Show only \(row.topEndpoint)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(row.hits)")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc300)
                        .frame(width: 48, alignment: .leading)
                    timingCell(row.hits > 0 ? row.totalMs / Double(row.hits) : 0, width: timingCol)
                    timingCell(row.totalMs, width: timingCol)
                    Text(Formatters.cpu(row.cpu))
                        .font(STT.monoSm)
                        .foregroundStyle(row.cpu >= 40 ? STT.red : (row.cpu >= 15 ? STT.amber : STT.zinc300))
                        .frame(width: 70, alignment: .trailing)
                    Text("\(row.memoryMB) MB")
                        .font(STT.monoSm)
                        .foregroundStyle(row.memoryMB >= 250 ? STT.red : STT.zinc300)
                        .frame(width: 70, alignment: .trailing)
                    Text(report.bytesKnown ? Formatters.bytes(row.bytes) : "—")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc400)
                        .frame(width: 64, alignment: .trailing)
                    Text(row.bottleneck.title)
                        .font(STT.monoXs)
                        .foregroundStyle(bottleneckColor(row.bottleneck))
                        .frame(width: 64, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .frame(height: 42)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            }
        }
    }

    private var latencyCard: some View {
        STTCard {
            Text("LATENCY").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            VStack(spacing: 8) {
                latRow("min", report.minMs)
                latRow("p50", report.p50Ms)
                latRow("avg", report.avgMs)
                latRow("p95", report.p95Ms)
                latRow("p99", report.p99Ms)
                latRow("max", report.maxMs)
            }
            .padding(.top, 10)
            Text(report.grade.hint)
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc500)
                .padding(.top, 10)
        }
    }

    private var statusCard: some View {
        STTCard {
            Text("STATUS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            VStack(spacing: 10) {
                statusBar("2xx", report.status["2xx"] ?? 0, STT.emerald)
                statusBar("3xx", report.status["3xx"] ?? 0, STT.sky)
                statusBar("4xx", report.status["4xx"] ?? 0, STT.amber)
                statusBar("5xx", report.status["5xx"] ?? 0, STT.red)
            }
            .padding(.top, 10)
            Text(String(format: "Client errors (4xx) %.1f%%", report.failRate - report.errorRate))
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc500)
                .padding(.top, 8)
        }
    }

    private var trafficCard: some View {
        STTCard {
            Text("METHODS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            VStack(spacing: 8) {
                ForEach(report.methods.keys.sorted(), id: \.self) { method in
                    Button {
                        selectedMethod = selectedMethod == method ? "" : method
                    } label: {
                        HStack {
                            Text(method).font(STT.monoSm).foregroundStyle(methodColor(method))
                            Spacer()
                            Text("\(report.methods[method] ?? 0)")
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc300)
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(selectedMethod == method ? STT.cyan.opacity(0.10) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show only \(method) requests")
                }
                if report.methods.isEmpty {
                    Text("—").font(STT.mono).foregroundStyle(STT.zinc600)
                }
            }
            .padding(.top, 10)
        }
    }

    private var timelineCard: some View {
        STTCard {
            HStack {
                Text("REQUESTS OVER TIME").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                Spacer()
                if liveMode {
                    HStack(spacing: 6) {
                        Circle().fill(live.running ? STT.emerald : STT.zinc600).frame(width: 6, height: 6)
                        Text(live.running ? "LIVE" : "PAUSED").font(STT.monoXs).foregroundStyle(live.running ? STT.emerald : STT.zinc500)
                    }
                }
            }
            if report.timeline.isEmpty {
                Text("Timestamps missing — throughput is from the sample, not a time window.")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
                    .padding(.top, 10)
            } else {
                Sparkline(buckets: report.timeline)
                    .frame(height: 64)
                    .padding(.top, 12)
            }
        }
    }

    private var histogramCard: some View {
        STTCard {
            Text("LATENCY DISTRIBUTION").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            HStack(alignment: .bottom, spacing: 8) {
                let maxCount = max(report.buckets.map(\.count).max() ?? 1, 1)
                ForEach(report.buckets) { bucket in
                    VStack(spacing: 6) {
                        Text("\(bucket.count)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(bucket.maxMs >= 500 ? STT.red : (bucket.maxMs >= 100 ? STT.amber : app.accent))
                            .frame(height: max(4, 90 * CGFloat(bucket.count) / CGFloat(maxCount)))
                        Text(bucket.label)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 130, alignment: .bottom)
            .padding(.top, 12)
        }
    }

    private var endpointRows: [HTTPEndpointStat] {
        var rows = catalog.byVolume
        if !selectedMethod.isEmpty {
            rows = rows.filter { $0.method == selectedMethod }
        }
        let q = apiQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            rows = rows.filter { $0.id.lowercased().contains(q) }
        }
        return rows
    }

    private var hasEndpointFilter: Bool {
        !selectedMethod.isEmpty || !selectedAPI.isEmpty || !apiQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var methodChoices: [String] {
        catalog.methods.keys.sorted()
    }

    private func methodChip(_ title: String, _ value: String) -> some View {
        let on = selectedMethod == value
        return Button {
            selectedMethod = selectedMethod == value ? "" : value
        } label: {
            Text(title)
                .font(STT.monoXs)
                .foregroundStyle(on ? STT.cyan : (value.isEmpty ? STT.zinc400 : methodColor(value)))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(on ? STT.cyan.opacity(0.12) : STT.zinc800)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? STT.cyan.opacity(0.4) : STT.zinc700, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private var tables: some View {
        STTCard(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("ENDPOINTS").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                    Spacer()
                    Text("\(endpointRows.count)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }

                TextField("Filter routes", text: $apiQuery)
                    .textFieldStyle(.plain)
                    .font(STT.monoSm)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(STT.zinc900)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        methodChip("All", "")
                        ForEach(methodChoices, id: \.self) { method in
                            methodChip(method, method)
                        }
                    }
                }

                if hasEndpointFilter {
                    HStack {
                        Text(selectedAPI.isEmpty ? (apiQuery.isEmpty ? selectedMethod : apiQuery) : selectedAPI)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.cyan)
                            .lineLimit(1)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Clear") {
                            selectedMethod = ""
                            selectedAPI = ""
                            apiQuery = ""
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(STT.zinc400)
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            HStack(spacing: 0) {
                headerCell("Method", 58)
                headerCell("Route", nil)
                headerCell("Hits", 44)
                headerCell("p95", timingCol, align: .trailing)
                headerCell("Avg", timingCol, align: .trailing)
                headerCell("Max", timingCol, align: .trailing)
                headerCell("5xx", 40, align: .trailing)
                headerCell("CPU", 52, align: .trailing)
                headerCell("Bytes", 64, align: .trailing)
                headerCell("RAM", 48, align: .trailing)
                headerCell("Note", 78)
            }
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(STT.zinc900.opacity(0.6))

            if endpointRows.isEmpty {
                Text(catalog.byVolume.isEmpty ? "Need more matching requests" : "No routes match")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc600)
                    .padding(16)
            }
            ForEach(endpointRows) { row in
                Button {
                    toggleAPI(row)
                } label: {
                    HStack(spacing: 0) {
                        Text(row.method)
                            .font(STT.monoXs)
                            .foregroundStyle(methodColor(row.method))
                            .frame(width: 58, alignment: .leading)
                        Text(row.route)
                            .font(STT.monoSm)
                            .foregroundStyle(isSelected(row) ? STT.cyan : STT.zinc200)
                            .lineLimit(1)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(0)
                        Text("\(row.count)")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc300)
                            .frame(width: 44, alignment: .leading)
                        timingCell(row.p95Ms, width: timingCol)
                        timingCell(row.avgMs, width: timingCol)
                        timingCell(row.maxMs, width: timingCol)
                        Text(row.errors == 0 ? "—" : "\(row.errors)")
                            .font(STT.monoSm)
                            .foregroundStyle(row.errors == 0 ? STT.zinc600 : STT.red)
                            .frame(width: 40, alignment: .trailing)
                        Text(Formatters.pct(row.cpuShare))
                            .font(STT.monoSm)
                            .foregroundStyle(row.cpuShare >= 20 ? STT.amber : STT.zinc400)
                            .frame(width: 52, alignment: .trailing)
                        Text(row.sizedCount > 0 ? Formatters.bytes(row.bytes) : "—")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                            .frame(width: 64, alignment: .trailing)
                        Text(row.attributedRamMB > 0 ? String(format: "%.0fM", row.attributedRamMB) : "—")
                            .font(STT.monoSm)
                            .foregroundStyle(row.attributedRamMB >= 80 ? STT.violet : STT.zinc400)
                            .frame(width: 48, alignment: .trailing)
                        endpointNote(row)
                            .frame(width: 78, alignment: .leading)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(isSelected(row) ? STT.cyan.opacity(0.10) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show only \(row.method) \(row.route)")
                .contextMenu {
                    Button("Copy route") { copyText(row.route) }
                    Button("Copy \(row.method) \(row.route)") { copyText(row.id) }
                }
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            }
        }
    }

    private func endpointNote(_ row: HTTPEndpointStat) -> some View {
        let busy = catalog.busyEndpointIds().contains(row.id)
        let slow = catalog.slowEndpointIds().contains(row.id)
        return HStack(spacing: 4) {
            if busy {
                Text("Busy")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)
            }
            if slow {
                Text("Slow")
                    .font(STT.monoXs)
                    .foregroundStyle(row.p95Ms >= 300 || row.maxMs >= 300 ? STT.red : STT.amber)
            }
            if !busy && !slow {
                Text(row.bottleneck.title)
                    .font(STT.monoXs)
                    .foregroundStyle(bottleneckColor(row.bottleneck))
            }
        }
    }

    private func headerCell(_ title: String, _ width: CGFloat?, align: Alignment = .leading) -> some View {
        Text(title)
            .font(STT.monoXs)
            .foregroundStyle(STT.zinc600)
            .frame(width: width, alignment: align)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func timingCell(_ ms: Double, width: CGFloat, compact: Bool = false, muted: Bool = false) -> some View {
        Text(Formatters.ms(ms))
            .font(compact ? STT.monoXs : STT.monoSm)
            .monospacedDigit()
            .foregroundStyle(
                muted ? STT.zinc500
                    : (ms >= 300 ? STT.red : (ms >= 100 ? STT.amber : STT.zinc100))
            )
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: width, alignment: .trailing)
            .layoutPriority(1)
    }

    private func stat(_ label: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
        STTCard {
            HStack {
                Text(label).font(STT.monoXs).foregroundStyle(STT.zinc500)
                Spacer()
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color)
            }
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(STT.zinc100)
                .padding(.top, 6)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func latRow(_ label: String, _ value: Double) -> some View {
        HStack {
            Text(label.uppercased()).font(STT.monoXs).foregroundStyle(STT.zinc500)
            Spacer()
            Text(Formatters.ms(value))
                .font(STT.mono)
                .foregroundStyle(value >= 300 ? STT.red : STT.zinc200)
        }
    }

    private func statusBar(_ label: String, _ count: Int, _ color: Color) -> some View {
        let total = max(report.requestCount, 1)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(STT.monoXs).foregroundStyle(color)
                Spacer()
                Text("\(count)").font(STT.monoXs).foregroundStyle(STT.zinc300)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(STT.zinc800)
                    Capsule()
                        .fill(color)
                        .frame(width: max(count == 0 ? 0 : 4, geo.size.width * CGFloat(count) / CGFloat(total)))
                }
            }
            .frame(height: 6)
        }
    }

    private var gradeColor: Color {
        switch report.grade {
        case .excellent: return STT.emerald
        case .good: return app.accent
        case .degraded: return STT.amber
        case .poor: return STT.red
        case .empty: return STT.zinc500
        }
    }

    private func methodColor(_ method: String) -> Color {
        switch method {
        case "GET": return STT.sky
        case "POST": return STT.emerald
        case "PUT", "PATCH": return STT.amber
        case "DELETE": return STT.red
        case "OPTIONS", "HEAD": return STT.zinc400
        default: return STT.violet
        }
    }

    private func hotspotCard(
        title: String,
        hint: String,
        rows: [HTTPEndpointStat],
        value: @escaping (HTTPEndpointStat) -> String,
        bar: @escaping (HTTPEndpointStat) -> Double,
        color: Color
    ) -> some View {
        STTCard {
            Text(title.uppercased()).font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc600)
                .padding(.top, 4)
            if rows.isEmpty {
                Text("No data in this sample")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc600)
                    .padding(.top, 12)
            } else {
                VStack(spacing: 8) {
                    ForEach(rows) { row in
                        Button {
                            toggleAPI(row)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(row.method)
                                        .font(STT.monoXs)
                                        .foregroundStyle(methodColor(row.method))
                                        .frame(width: 44, alignment: .leading)
                                    Text(row.route)
                                        .font(STT.monoSm)
                                        .foregroundStyle(isSelected(row) ? STT.cyan : STT.zinc200)
                                        .lineLimit(1)
                                        .textSelection(.enabled)
                                        .layoutPriority(0)
                                    Spacer(minLength: 8)
                                    timingCell(row.p95Ms, width: 72)
                                    Text(value(row))
                                        .font(STT.monoXs)
                                        .foregroundStyle(color)
                                        .frame(minWidth: 48, alignment: .trailing)
                                        .lineLimit(1)
                                        .layoutPriority(1)
                                }
                                HStack {
                                    Text("avg \(Formatters.ms(row.avgMs))")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc600)
                                    Spacer()
                                }
                                GeometryReader { geo in
                                    let peak = max(rows.map(bar).max() ?? 1, 1)
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(STT.zinc800)
                                        Capsule()
                                            .fill(color.opacity(0.85))
                                            .frame(width: max(4, geo.size.width * CGFloat(bar(row) / peak)))
                                    }
                                }
                                .frame(height: 4)
                            }
                            .padding(6)
                            .background(isSelected(row) ? STT.cyan.opacity(0.08) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show only \(row.method) \(row.route)")
                        .contextMenu {
                            Button("Copy route") { copyText(row.route) }
                            Button("Copy \(row.method) \(row.route)") { copyText(row.id) }
                        }
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    private func bottleneckColor(_ kind: HTTPResourceKind) -> Color {
        switch kind {
        case .cpu: return STT.amber
        case .bandwidth: return STT.cyan
        case .ram: return STT.violet
        case .latency: return STT.red
        case .mixed: return STT.zinc500
        }
    }

    // MARK: - Core Logic Methods

    private func saveCurrentSnapshot() {
        let label = snapshotTitleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Run \(Date().formatted(date: .abbreviated, time: .shortened))"
            : snapshotTitleInput
        let snapshot = report.toSnapshot(title: label, target: target)
        app.benchmarkSnapshots.insert(snapshot, at: 0)
        selectedBaselineID = snapshot.id
        snapshotTitleInput = ""
        app.showToast("Saved baseline snapshot '\(label)'")
    }

    private func runSyntheticLoadTest() async {
        synthRunning = true
        synthError = nil
        synthProgress = 0.0

        var completed = 0
        var failed = 0
        var latencies: [Double] = []
        var statusMap: [String: Int] = [:]

        let startTime = Date()
        let config = synthConfig

        let totalReqs = config.totalRequests
        guard let url = URL(string: config.targetUrl) else {
            synthError = "Invalid target URL"
            synthRunning = false
            return
        }

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 10.0
        let session = URLSession(configuration: sessionConfig)

        await withTaskGroup(of: (Int, Double, String).self) { group in
            var launched = 0
            let concurrency = min(max(config.concurrency, 1), 50)

            for _ in 0..<concurrency {
                if launched < totalReqs {
                    launched += 1
                    group.addTask {
                        let reqStart = Date()
                        var req = URLRequest(url: url)
                        req.httpMethod = config.method
                        if !config.bodyPayload.isEmpty && (config.method == "POST" || config.method == "PUT" || config.method == "PATCH") {
                            req.httpBody = config.bodyPayload.data(using: .utf8)
                            req.addValue("application/json", forHTTPHeaderField: "Content-Type")
                        }
                        do {
                            let (_, response) = try await session.data(for: req)
                            let ms = Date().timeIntervalSince(reqStart) * 1000.0
                            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                            return (code, ms, "")
                        } catch {
                            let ms = Date().timeIntervalSince(reqStart) * 1000.0
                            return (500, ms, error.localizedDescription)
                        }
                    }
                }
            }

            for await (code, ms, _) in group {
                completed += 1
                latencies.append(ms)
                if code >= 400 { failed += 1 }
                let key = "\(code / 100)xx"
                statusMap[key, default: 0] += 1
                synthProgress = Double(completed) / Double(max(totalReqs, 1))

                if launched < totalReqs && synthRunning {
                    launched += 1
                    group.addTask {
                        let reqStart = Date()
                        var req = URLRequest(url: url)
                        req.httpMethod = config.method
                        if !config.bodyPayload.isEmpty && (config.method == "POST" || config.method == "PUT" || config.method == "PATCH") {
                            req.httpBody = config.bodyPayload.data(using: .utf8)
                            req.addValue("application/json", forHTTPHeaderField: "Content-Type")
                        }
                        do {
                            let (_, response) = try await session.data(for: req)
                            let ms = Date().timeIntervalSince(reqStart) * 1000.0
                            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                            return (code, ms, "")
                        } catch {
                            let ms = Date().timeIntervalSince(reqStart) * 1000.0
                            return (500, ms, error.localizedDescription)
                        }
                    }
                }
            }
        }

        let totalDurationMs = Date().timeIntervalSince(startTime) * 1000.0
        let durationSec = max(totalDurationMs / 1000.0, 0.001)
        let rps = Double(completed) / durationSec
        let sortedLatencies = latencies.sorted()
        let avg = sortedLatencies.isEmpty ? 0.0 : sortedLatencies.reduce(0, +) / Double(sortedLatencies.count)
        let minMs = sortedLatencies.first ?? 0.0
        let maxMs = sortedLatencies.last ?? 0.0
        let p95Idx = min(max(Int(Double(sortedLatencies.count) * 0.95), 0), max(sortedLatencies.count - 1, 0))
        let p99Idx = min(max(Int(Double(sortedLatencies.count) * 0.99), 0), max(sortedLatencies.count - 1, 0))
        let p95Ms = sortedLatencies.isEmpty ? 0.0 : sortedLatencies[p95Idx]
        let p99Ms = sortedLatencies.isEmpty ? 0.0 : sortedLatencies[p99Idx]

        synthResult = SyntheticLoadResult(
            config: config,
            completedRequests: completed,
            failedRequests: failed,
            totalDurationMs: totalDurationMs,
            rps: rps,
            avgMs: avg,
            minMs: minMs,
            maxMs: maxMs,
            p95Ms: p95Ms,
            p99Ms: p99Ms,
            statusCounts: statusMap
        )
        synthRunning = false
    }

    private func rebuild() {
        let pool = hideOptions ? hits.filter { !$0.isPreflight } : hits
        catalog = HTTPLogParser.report(hits: pool, scanned: scanned, hideOptions: false, processes: processes)
        let filtered = pool.filter { hit in
            if !selectedMethod.isEmpty && hit.method != selectedMethod { return false }
            if !selectedAPI.isEmpty && "\(hit.method) \(hit.route)" != selectedAPI { return false }
            return true
        }
        report = HTTPLogParser.report(hits: filtered, scanned: scanned, hideOptions: false, processes: processes)
    }

    private func isSelected(_ row: HTTPEndpointStat) -> Bool {
        selectedAPI == row.id
    }

    private func toggleAPI(_ row: HTTPEndpointStat) {
        selectedAPI = selectedAPI == row.id ? "" : row.id
    }

    private func copyText(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        app.showToast("Copied \(value)")
    }

    private func loadProcesses() async {
        processes = (try? await app.session.fetchPM2()) ?? []
    }

    private func analyze() async {
        if liveMode {
            await beginLive()
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        live.stop()
        do {
            async let snapshot = app.session.fetchPM2LogSnapshot(target: target.isEmpty ? nil : target, lines: sample)
            async let livePM2 = app.session.fetchPM2()
            let dump = try await snapshot
            processes = (try? await livePM2) ?? processes
            let parsed = HTTPLogParser.parseDump(dump)
            hits = parsed.hits
            scanned = parsed.scanned
            rebuild()
            if report.requestCount == 0 && dump.contains("SCTL_EMPTY=1") {
                error = "No PM2 log files found"
            }
            app.log("Benchmark \(target.isEmpty ? "all" : target)")
        } catch {
            self.error = error.localizedDescription
            app.log("Benchmark \(target.isEmpty ? "all" : target)", status: .failure)
        }
    }

    private func beginLive() async {
        loading = true
        error = nil
        defer { loading = false }
        resetCapture()
        processes = (try? await app.session.fetchPM2()) ?? processes
        startLiveCapture()
        app.log("Benchmark live \(target.isEmpty ? "all" : target)")
    }

    private func resetCapture() {
        hits = []
        scanned = 0
        liveReady = false
        liveSeen = 0
        rebuild()
    }

    private func consumeLive(_ lines: [LogLine]) {
        if !liveReady {
            liveReady = true
            return
        }
        ingest(lines.map(\.text))
    }

    private func ingest(_ lines: [String]) {
        var extra: [HTTPRequestHit] = []
        var added = 0
        for line in lines {
            added += 1
            if let hit = HTTPLogParser.parse(line, process: target) {
                extra.append(hit)
            }
        }
        scanned += added
        guard !extra.isEmpty else { return }
        hits.append(contentsOf: extra)
        if hits.count > 12_000 {
            hits = Array(hits.suffix(12_000))
        }
        rebuild()
        if liveMode, report.requestCount > 0 {
            error = nil
        }
    }

    private func downloadReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.nameFieldStringValue = HTTPBenchmarkExport.filename(
            host: app.host,
            target: target,
            api: selectedAPI.isEmpty ? selectedMethod : selectedAPI
        )
        panel.title = "Save benchmark report"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let html = HTTPBenchmarkExport.html(
            report: report,
            host: app.host,
            user: app.username,
            target: target,
            sample: sample,
            api: selectedAPI.isEmpty ? selectedMethod : selectedAPI
        )
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            app.log("Download benchmark report")
            app.showToast("Saved \(url.lastPathComponent)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func startLiveCapture() {
        live.stop()
        live.clear()
        liveSeen = 0
        liveReady = false
        live.start(
            session: app.session,
            command: app.session.pm2LogsCommand(target: target.isEmpty ? nil : target, lines: 0)
        )
    }
}

private struct Sparkline: View {
    var buckets: [HTTPTimeBucket]

    var body: some View {
        let maxCount = max(buckets.map(\.count).max() ?? 1, 1)
        GeometryReader { geo in
            let w = max(2, geo.size.width / CGFloat(max(buckets.count, 1)) - 1)
            HStack(alignment: .bottom, spacing: 1) {
                ForEach(buckets) { bucket in
                    VStack(spacing: 0) {
                        if bucket.errorCount > 0 {
                            Rectangle()
                                .fill(STT.red.opacity(0.85))
                                .frame(height: max(2, geo.size.height * CGFloat(bucket.errorCount) / CGFloat(maxCount)))
                        }
                        Rectangle()
                            .fill(STT.cyan.opacity(0.75))
                            .frame(height: max(2, geo.size.height * CGFloat(bucket.count - bucket.errorCount) / CGFloat(maxCount)))
                    }
                    .frame(width: w, alignment: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct AIBenchmarkInsightCard: View {
    @EnvironmentObject var app: AppState
    var report: HTTPBenchmarkReport
    @State private var isAnalyzing = false
    @State private var insight: GeminiInsightResponse? = nil
    @State private var errorMessage: String? = nil
    @State private var executingAction: String? = nil

    var body: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundStyle(STT.cyan)
                    Text("GEMINI AI PERFORMANCE & TUNING INSIGHTS")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc200)
                    Spacer()
                    STTButton(
                        title: isAnalyzing ? "Analyzing..." : "Analyze with Gemini",
                        symbol: "sparkles",
                        kind: .primary,
                        enabled: !isAnalyzing && app.hasGeminiApiKey,
                        loading: isAnalyzing
                    ) {
                        runAIBenchmarkAnalysis()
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

                        Text(res.detailedAnalysis)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc300)

                        if !res.recommendedActions.isEmpty {
                            Text("Recommended Kernel & Server Adjustments:")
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
                                                    title: executingAction == cmd ? "Applying..." : "Apply Tuning",
                                                    symbol: "bolt.fill",
                                                    kind: .primary,
                                                    loading: executingAction == cmd
                                                ) {
                                                    executeCommand(cmd)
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
                }
            }
        }
    }

    private func runAIBenchmarkAnalysis() {
        guard app.hasGeminiApiKey else { return }
        isAnalyzing = true
        errorMessage = nil

        let slow = report.slowest.prefix(5).map { "\($0.path): \($0.ms)ms" }.joined(separator: ", ")
        let err5xx = report.status.filter { $0.key.hasPrefix("5") }.values.reduce(0, +)

        let context = """
        Total Hits: \(report.requestCount)
        Requests Per Second (RPS): \(String(format: "%.1f", report.rps))
        p95 Latency: \(String(format: "%.1f", report.p95Ms)) ms
        p99 Latency: \(String(format: "%.1f", report.p99Ms)) ms
        5xx Error Count: \(err5xx)
        Slowest Endpoints: \(slow)
        """

        Task {
            do {
                let res = try await GeminiService.shared.analyzeBenchmarkOrHealth(
                    contextText: context,
                    analysisType: "Benchmark Performance",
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

    private func executeCommand(_ command: String) {
        executingAction = command
        Task {
            do {
                let _ = try await app.session.exec(command)
                await MainActor.run {
                    self.executingAction = nil
                    app.showToast("Tuning command executed successfully!")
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

