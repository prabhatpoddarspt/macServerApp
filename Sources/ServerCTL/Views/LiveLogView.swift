import SwiftUI
import AppKit

enum LogLevel: String, CaseIterable {
    case error, warn, info, debug

    var color: Color {
        switch self {
        case .error: return STT.red
        case .warn: return STT.amber
        case .info: return STT.zinc300
        case .debug: return STT.zinc500
        }
    }

    static func classify(_ line: String) -> LogLevel {
        let l = line.lowercased()
        if l.contains("error") || l.contains("exception") || l.contains("fatal")
            || l.contains("panic") || l.contains("critical") || l.contains("failed") {
            return .error
        }
        if l.contains("warn") || l.contains("deprecated") {
            return .warn
        }
        if l.contains("debug") || l.contains("trace") || l.contains("verbose") {
            return .debug
        }
        return .info
    }
}

enum LogLevelFilter: String, CaseIterable, Identifiable {
    case all, error, warn, info, debug
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .error: return "Error"
        case .warn: return "Warn"
        case .info: return "Info"
        case .debug: return "Debug"
        }
    }
}

enum LogStreamFilter: String, CaseIterable, Identifiable {
    case all, out, err
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "stdout+err"
        case .out: return "stdout"
        case .err: return "stderr"
        }
    }
}

struct LogLine: Identifiable, Equatable {
    let id: UInt64
    let text: String
    let level: LogLevel
    let isErr: Bool
}

struct LogSource: Identifiable, Hashable {
    var id: String
    var label: String
}

private final class LogLineInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [(String, Bool)] = []
    private var flushQueued = false

    func enqueue(_ line: String, isErr: Bool) -> Bool {
        lock.lock()
        pending.append((line, isErr))
        let shouldFlush = !flushQueued
        if shouldFlush { flushQueued = true }
        lock.unlock()
        return shouldFlush
    }

    func drain() -> [(String, Bool)] {
        lock.lock()
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        flushQueued = false
        lock.unlock()
        return batch
    }
}

@MainActor
final class LogStreamController: ObservableObject {
    @Published var lines: [LogLine] = []
    @Published var filter = ""
    @Published var level: LogLevelFilter = .all
    @Published var stream: LogStreamFilter = .all
    @Published var follow = true
    @Published var running = false
    @Published var error: String?
    @Published var exitCode: Int32?
    @Published var cancelled = false

    var onLines: (([String]) -> Void)?
    var onFinish: ((Int32, Bool) -> Void)?

    private var handle: SSHStream?
    private var nextID: UInt64 = 0
    private var userStopped = false
    private var generation = 0
    private let inbox = LogLineInbox()
    private let maxLines = 5000

    var filtered: [LogLine] {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.filter { line in
            if stream == .out && line.isErr { return false }
            if stream == .err && !line.isErr { return false }
            if let want = level.asLevel, line.level != want { return false }
            if !needle.isEmpty && !line.text.localizedCaseInsensitiveContains(needle) { return false }
            return true
        }
    }

    var matchLabel: String {
        let shown = filtered.count
        if filter.isEmpty && level == .all && stream == .all {
            return "\(lines.count) lines"
        }
        return "\(shown) / \(lines.count) lines"
    }

    func start(session: SSHSession, command: String) {
        stop(user: false)
        generation += 1
        let gen = generation
        error = nil
        userStopped = false
        cancelled = false
        exitCode = nil
        running = true
        do {
            let inbox = self.inbox
            handle = try session.startStream(command, onLine: { [weak self] line, isErr in
                if inbox.enqueue(line, isErr: isErr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
                        guard let self, self.generation == gen else { return }
                        self.flush()
                    }
                }
            }, onExit: { [weak self] status in
                DispatchQueue.main.async {
                    self?.handleExit(status, generation: gen)
                }
            })
        } catch {
            running = false
            self.error = error.localizedDescription
            onFinish?(1, false)
        }
    }

    func appendAndExecute(session: SSHSession, workingDirectory: String?, command: String) {
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else { return }

        let fullCmd: String
        if let dir = workingDirectory, !dir.isEmpty {
            fullCmd = "cd \(dir) && \(trimmedCmd)"
        } else {
            fullCmd = trimmedCmd
        }

        stop(user: false)
        generation += 1
        let gen = generation
        error = nil
        userStopped = false
        cancelled = false
        exitCode = nil
        running = true

        nextID += 1
        lines.append(LogLine(id: nextID, text: "$ \(trimmedCmd)", level: .info, isErr: false))

        do {
            let inbox = self.inbox
            handle = try session.startStream(fullCmd, onLine: { [weak self] line, isErr in
                if inbox.enqueue(line, isErr: isErr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
                        guard let self, self.generation == gen else { return }
                        self.flush()
                    }
                }
            }, onExit: { [weak self] status in
                DispatchQueue.main.async {
                    self?.handleExit(status, generation: gen)
                }
            })
        } catch {
            running = false
            self.error = error.localizedDescription
            onFinish?(1, false)
        }
    }

    func stop(user: Bool = true) {
        if user && running {
            userStopped = true
            cancelled = true
        }
        handle?.stop()
        handle = nil
        running = false
    }

    func clear() {
        lines = []
        nextID = 0
    }

    private func flush() {
        let batch = inbox.drain()
        guard !batch.isEmpty else { return }

        var next = lines
        for (text, isErr) in batch {
            nextID += 1
            next.append(LogLine(id: nextID, text: text, level: LogLevel.classify(text), isErr: isErr))
        }
        if next.count > maxLines {
            next = Array(next.suffix(maxLines))
        }
        lines = next
        onLines?(batch.map(\.0))
    }

    private func handleExit(_ status: Int32, generation: Int) {
        guard generation == self.generation else { return }
        flush()
        running = false
        handle = nil
        exitCode = status
        onFinish?(status, userStopped || cancelled)
        if userStopped { return }
        if status == 0 || status == 15 || status == 143 { return }
        if lines.isEmpty {
            error = "Command failed (exit \(status))"
        }
    }
}

private extension LogLevelFilter {
    var asLevel: LogLevel? {
        switch self {
        case .all: return nil
        case .error: return .error
        case .warn: return .warn
        case .info: return .info
        case .debug: return .debug
        }
    }
}

struct SelectableLogView: NSViewRepresentable {
    var lines: [LogLine]
    var follow: Bool
    var selectedText: Binding<String>? = nil
    var showPromptPrefix: Bool = false

    static let errColor = NSColor(red: 248 / 255, green: 113 / 255, blue: 113 / 255, alpha: 1.0)
    static let warnColor = NSColor(red: 251 / 255, green: 191 / 255, blue: 36 / 255, alpha: 1.0)
    static let infoColor = NSColor(red: 212 / 255, green: 212 / 255, blue: 216 / 255, alpha: 1.0)
    static let debugColor = NSColor(red: 113 / 255, green: 113 / 255, blue: 122 / 255, alpha: 1.0)
    static let promptColor = NSColor(red: 6 / 255, green: 182 / 255, blue: 212 / 255, alpha: 0.75)

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SelectableLogView
        weak var textView: NSTextView?
        var lastRenderedLineCount: Int = 0
        var lastFirstLineId: UInt64? = nil
        var lastLastLineId: UInt64? = nil

        init(_ parent: SelectableLogView) {
            self.parent = parent
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            let range = tv.selectedRange()
            let text: String
            if range.length > 0 {
                text = (tv.string as NSString).substring(with: range)
            } else {
                text = ""
            }
            if parent.selectedText?.wrappedValue != text {
                DispatchQueue.main.async {
                    self.parent.selectedText?.wrappedValue = text
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(red: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1.0)

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.autoresizingMask = [.width]
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainerInset = NSSize(width: 8, height: 8)

        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false

        textView.delegate = context.coordinator
        context.coordinator.textView = textView
        scrollView.documentView = textView

        if !lines.isEmpty {
            let attr = Self.buildAttributedString(for: lines, showPrompt: showPromptPrefix)
            textView.textStorage?.setAttributedString(attr)
            context.coordinator.lastRenderedLineCount = lines.count
            context.coordinator.lastFirstLineId = lines.first?.id
            context.coordinator.lastLastLineId = lines.last?.id
            if follow {
                textView.scrollToEndOfDocument(nil)
            }
        }

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self

        let currentCount = lines.count
        let firstId = lines.first?.id
        let lastId = lines.last?.id

        if currentCount == 0 {
            if coordinator.lastRenderedLineCount != 0 {
                textView.textStorage?.setAttributedString(NSAttributedString())
                coordinator.lastRenderedLineCount = 0
                coordinator.lastFirstLineId = nil
                coordinator.lastLastLineId = nil
            }
            return
        }

        let prevCount = coordinator.lastRenderedLineCount
        if prevCount > 0 && currentCount > prevCount && coordinator.lastFirstLineId == firstId && lines[prevCount - 1].id == coordinator.lastLastLineId {
            let appended = Array(lines[prevCount..<currentCount])
            let newAttr = Self.buildAttributedString(for: appended, showPrompt: showPromptPrefix)
            textView.textStorage?.append(newAttr)
        } else if prevCount != currentCount || coordinator.lastFirstLineId != firstId || coordinator.lastLastLineId != lastId {
            let fullAttr = Self.buildAttributedString(for: lines, showPrompt: showPromptPrefix)
            textView.textStorage?.setAttributedString(fullAttr)
        }

        coordinator.lastRenderedLineCount = currentCount
        coordinator.lastFirstLineId = firstId
        coordinator.lastLastLineId = lastId

        if follow && textView.selectedRange().length == 0 {
            textView.scrollToEndOfDocument(nil)
        }
    }

    static func buildAttributedString(for lines: [LogLine], showPrompt: Bool = false) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let monoFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let boldMonoFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        let promptFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 2.0
        paragraphStyle.lineBreakMode = .byCharWrapping

        let defaultAttrs: [NSAttributedString.Key: Any] = [
            .font: monoFont,
            .paragraphStyle: paragraphStyle
        ]

        for line in lines {
            let lineAttr = NSMutableAttributedString()

            if showPrompt {
                let pColor = line.isErr ? errColor.withAlphaComponent(0.8) : promptColor
                let pAttrs: [NSAttributedString.Key: Any] = [
                    .font: promptFont,
                    .foregroundColor: pColor,
                    .paragraphStyle: paragraphStyle
                ]
                lineAttr.append(NSAttributedString(string: "›  ", attributes: pAttrs))
            }

            if line.isErr {
                let badgeAttrs: [NSAttributedString.Key: Any] = [
                    .font: boldMonoFont,
                    .foregroundColor: errColor,
                    .paragraphStyle: paragraphStyle
                ]
                lineAttr.append(NSAttributedString(string: "[ERR] ", attributes: badgeAttrs))
            }

            let textColor: NSColor
            if line.isErr {
                textColor = errColor
            } else {
                switch line.level {
                case .error: textColor = errColor
                case .warn: textColor = warnColor
                case .info: textColor = infoColor
                case .debug: textColor = debugColor
                }
            }

            var textAttrs = defaultAttrs
            textAttrs[.foregroundColor] = textColor
            lineAttr.append(NSAttributedString(string: line.text, attributes: textAttrs))
            lineAttr.append(NSAttributedString(string: "\n", attributes: defaultAttrs))

            result.append(lineAttr)
        }

        return result
    }
}

struct LiveLogPane: View {
    @ObservedObject var controller: LogStreamController
    var sources: [LogSource]
    @Binding var selected: String
    var allowsEmptySelection: Bool = false
    var emptyHint: String = "Select a source to stream logs"
    var onStart: (String) -> Void

    @State private var selectedLogText: String = ""
    @State private var copyFeedback = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if let error = controller.error {
                ErrorBanner(text: error) {
                    onStart(selected)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            logBody
        }
        .background(STT.card)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onAppear { kickoff() }
        .onDisappear { controller.stop() }
        .onChange(of: selected) { _, _ in
            controller.clear()
            kickoff()
        }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(controller.running ? STT.emerald : STT.zinc600)
                        .frame(width: 7, height: 7)
                        .shadow(color: controller.running ? STT.emerald.opacity(0.8) : .clear, radius: 3)
                    Text("LIVE LOGS")
                        .font(STT.monoXs)
                        .tracking(0.8)
                        .foregroundStyle(STT.zinc400)
                    Text(controller.matchLabel)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
                Spacer()
                if sources.count > 1 {
                    Picker("Source", selection: $selected) {
                        ForEach(sources) { src in
                            Text(src.label).tag(src.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220)
                } else if let only = sources.first {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 9))
                            .foregroundStyle(STT.emerald)
                        Text("pm2: \(only.label)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(STT.emerald.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                STTButton(
                    title: controller.running ? "Pause" : "Resume",
                    symbol: controller.running ? "pause.fill" : "play.fill",
                    kind: .ghost
                ) {
                    if controller.running {
                        controller.stop()
                    } else {
                        kickoff()
                    }
                }
                STTButton(
                    title: copyFeedback ? "Copied!" : (selectedLogText.isEmpty ? "Copy Logs" : "Copy Selection"),
                    symbol: copyFeedback ? "checkmark" : "doc.on.doc",
                    kind: .ghost,
                    enabled: !controller.filtered.isEmpty
                ) {
                    copyLogs()
                }
                STTButton(title: "Clear", symbol: "trash", kind: .ghost) {
                    controller.clear()
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc500)
                    TextField("Filter logs…", text: $controller.filter)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                    if !controller.filter.isEmpty {
                        Button {
                            controller.filter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc600)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                Picker("Level", selection: $controller.level) {
                    ForEach(LogLevelFilter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)

                Picker("Stream", selection: $controller.stream) {
                    ForEach(LogStreamFilter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 120)

                Toggle("Follow", isOn: $controller.follow)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc400)
            }
        }
        .padding(10)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    @ViewBuilder
    private var logBody: some View {
        let rows = controller.filtered
        if selected.isEmpty && !allowsEmptySelection {
            Text(emptyHint)
                .font(STT.mono)
                .foregroundStyle(STT.zinc600)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            Text(emptyMessage)
                .font(STT.mono)
                .foregroundStyle(STT.zinc600)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            SelectableLogView(
                lines: rows,
                follow: controller.follow,
                selectedText: $selectedLogText
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func copyLogs() {
        let textToCopy: String
        if !selectedLogText.isEmpty {
            textToCopy = selectedLogText
        } else {
            textToCopy = controller.filtered.map { line in
                if line.isErr {
                    return "[ERR] \(line.text)"
                }
                return line.text
            }.joined(separator: "\n")
        }
        guard !textToCopy.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textToCopy, forType: .string)
        withAnimation(.easeInOut(duration: 0.15)) {
            copyFeedback = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeInOut(duration: 0.15)) {
                copyFeedback = false
            }
        }
    }

    private var emptyMessage: String {
        if controller.running {
            if !controller.filter.isEmpty || controller.level != .all || controller.stream != .all {
                return "No lines match the current filters"
            }
            return "Waiting for logs…"
        }
        return "Stream paused"
    }

    private func kickoff() {
        if selected.isEmpty && !allowsEmptySelection {
            controller.stop()
            return
        }
        onStart(selected)
    }
}

struct JobTerminalPane: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var controller: LogStreamController
    var projectPath: String? = nil
    var projectName: String? = nil
    var pm2Target: String? = nil
    var jobKind: String? = nil
    var initialCommand: String? = nil
    var onCancel: () -> Void
    var onDismiss: (() -> Void)? = nil
    var onMinimize: (() -> Void)? = nil

    enum ResolutionMode: String, CaseIterable, Identifiable {
        case manual = "Terminal"
        case pm2Logs = "PM2 Logs"
        case ai = "Solve with AI ✨"
        var id: String { rawValue }
    }

    @State private var resolutionMode: ResolutionMode = .manual
    @State private var manualCommandInput = ""
    @State private var isAnalyzingAI = false
    @State private var aiSuggestion: GeminiFixSuggestion? = nil
    @State private var aiError: String? = nil
    @State private var inlineApiKeyInput = ""
    @State private var hasExecutedManual = false

    // Git Token Retry State
    @State private var retryTokenId: String = ""
    @State private var showCustomRetryToken = false
    @State private var retryCustomToken = ""
    @State private var retryCustomName = ""
    @State private var retrySetAsDefault = false
    @State private var isRetryingToken = false

    // PM2 Logs streaming state
    @StateObject private var pm2LogsController = LogStreamController()
    @State private var pm2LogMode: String = "all"
    @State private var selectedLogTarget = ""
    @State private var hasAutoOpenedPm2Logs = false
    @State private var copyFeedbackPm2 = false
    @State private var copyFeedbackTerminal = false

    private var resolvedPm2Target: String? {
        if let target = pm2Target?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty {
            return target
        }
        for line in controller.lines.reversed() {
            // e.g. "== pm2 restart devserver =="
            if let range = line.text.range(of: "== pm2 restart ") {
                let sub = line.text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                let name = sub.trimmingCharacters(in: CharacterSet(charactersIn: " ='\";"))
                if !name.isEmpty { return name }
            }
            // e.g. "pm2 restart 'devserver'"
            if let range = line.text.range(of: "pm2 restart ") {
                let sub = line.text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                let firstWord = sub.components(separatedBy: .whitespaces).first ?? ""
                let name = firstWord.trimmingCharacters(in: CharacterSet(charactersIn: " ='\";"))
                if !name.isEmpty && !name.hasPrefix("-") { return name }
            }
            // e.g. "[PM2] Applying action restartProcessId on app [devserver]"
            if let range = line.text.range(of: "on app [") {
                let sub = line.text[range.upperBound...]
                if let end = sub.firstIndex(of: "]") {
                    let name = String(sub[..<end]).trimmingCharacters(in: CharacterSet(charactersIn: " '\"[]"))
                    if !name.isEmpty { return name }
                }
            }
            // e.g. "[PM2] [devserver](2) ✓"
            if line.text.hasPrefix("[PM2] [") {
                let sub = line.text.dropFirst(7)
                if let end = sub.firstIndex(of: "]") {
                    let name = String(sub[..<end]).trimmingCharacters(in: CharacterSet(charactersIn: " '\"[]"))
                    if !name.isEmpty { return name }
                }
            }
        }
        return nil
    }

    private var availableModes: [ResolutionMode] {
        if resolvedPm2Target != nil {
            return [.manual, .pm2Logs, .ai]
        }
        return [.manual, .ai]
    }

    private var statusText: String {
        if resolutionMode == .pm2Logs {
            return pm2LogsController.running ? "Streaming PM2 Logs" : (pm2LogsController.cancelled ? "Logs Paused" : "PM2 Logs")
        }
        if controller.running { return "Running" }
        if controller.cancelled { return "Cancelled" }
        if let code = controller.exitCode {
            return code == 0 ? "Succeeded" : "Failed · exit \(code)"
        }
        return "Interactive"
    }

    private var statusColor: Color {
        if resolutionMode == .pm2Logs {
            return pm2LogsController.running ? STT.emerald : STT.zinc400
        }
        if controller.running { return STT.amber }
        if controller.cancelled { return STT.zinc400 }
        if controller.exitCode == 0 { return STT.emerald }
        if controller.exitCode != nil { return STT.red }
        return STT.cyan
    }

    private var currentLinesCount: Int {
        resolutionMode == .pm2Logs ? pm2LogsController.lines.count : controller.lines.count
    }

    private var workingDirPrompt: String {
        if let path = projectPath, !path.isEmpty {
            let folder = (path as NSString).lastPathComponent
            return "Type SSH command in \(folder)… (e.g. npm install, git status)"
        }
        return "Type SSH command to run… (e.g. ls -la, git status)"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header Bar
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: (resolutionMode == .pm2Logs ? pm2LogsController.running : controller.running) ? statusColor.opacity(0.85) : .clear, radius: 4)

                Text(statusText.uppercased())
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .tracking(0.8)
                    .foregroundStyle(statusColor)

                Text("·")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)

                Text("\(currentLinesCount) lines")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)

                Spacer()

                Picker("", selection: $resolutionMode) {
                    ForEach(availableModes) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: availableModes.count >= 3 ? 310 : 210)
                .onChange(of: resolutionMode) { _, newMode in
                    if newMode == .pm2Logs, let target = resolvedPm2Target {
                        selectedLogTarget = target
                        if !pm2LogsController.running && pm2LogsController.lines.isEmpty {
                            startPm2Logs(target: target)
                        }
                    }
                }

                if resolutionMode != .pm2Logs {
                    Toggle("Follow", isOn: $controller.follow)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc400)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(STT.zinc950)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            // Content Area
            if resolutionMode == .pm2Logs, let target = resolvedPm2Target {
                pm2LogsView(target: target)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // AI Resolution Drawer (when AI mode selected)
                if resolutionMode == .ai {
                    aiAssistantDrawer
                }

                // Main Live Interactive Terminal
                terminal
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if isGitFailure {
                gitTokenRetryBanner
            }

            // Footer Bar
            HStack(spacing: 12) {
                // Left: Status details & summary
                HStack(spacing: 8) {
                    if controller.running {
                        ProgressView().controlSize(.small)
                        Text("Task running…")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.amber)
                    } else if resolutionMode == .pm2Logs {
                        Circle()
                            .fill(pm2LogsController.running ? STT.emerald : STT.zinc500)
                            .frame(width: 7, height: 7)
                        Text(pm2LogsController.running ? "Streaming PM2 logs" : "PM2 logs paused")
                            .font(STT.monoSm)
                            .foregroundStyle(pm2LogsController.running ? STT.emerald : STT.zinc400)
                    } else if controller.exitCode == 0 && !hasExecutedManual {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(STT.emerald)
                        Text("Completed successfully")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.emerald)
                    } else if let code = controller.exitCode, code != 0 {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(STT.red)
                        Text(code == 79 ? "Merge conflict detected" : "Failed with exit code \(code)")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.red)
                    } else {
                        Text("Press Esc or ✕ to minimize")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                }

                Spacer()

                // Right: Essential actions only
                HStack(spacing: 8) {
                    if controller.running {
                        if let onMinimize {
                            STTButton(title: "Minimize", symbol: "arrow.down.right.and.arrow.up.left", kind: .outline, action: onMinimize)
                                .help("Minimize to floating dock (continues running)")
                        }
                        STTButton(title: "Cancel", symbol: "stop.fill", kind: .destructive, action: onCancel)
                    } else {
                        if resolutionMode == .manual {
                            STTButton(
                                title: copyFeedbackTerminal ? "Copied!" : "Copy log",
                                symbol: copyFeedbackTerminal ? "checkmark" : "doc.on.doc",
                                kind: .ghost,
                                enabled: !controller.lines.isEmpty
                            ) {
                                copyLog()
                            }
                        }

                        STTButton(title: "Redeploy", symbol: "bolt.fill", kind: .primary) {
                            redeployCurrentProject()
                        }

                        if let onDismiss {
                            STTButton(title: "Dismiss", symbol: "xmark", kind: .ghost, action: onDismiss)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(STT.zinc950)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
        .background(STT.zinc900)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
        .onAppear {
            if retryTokenId.isEmpty {
                if app.gitTokens.count > 1, let def = app.defaultGitToken {
                    retryTokenId = app.gitTokens.first(where: { $0.id != def.id })?.id ?? def.id
                } else if let def = app.defaultGitToken {
                    retryTokenId = def.id
                }
            }
            if let code = controller.exitCode {
                if code != 0 {
                    resolutionMode = .ai
                    if app.hasGeminiApiKey && aiSuggestion == nil {
                        executeAIAnalysis()
                    }
                } else if !hasAutoOpenedPm2Logs, let target = resolvedPm2Target {
                    hasAutoOpenedPm2Logs = true
                    selectedLogTarget = target
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        if resolutionMode == .manual && !hasExecutedManual {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                resolutionMode = .pm2Logs
                            }
                            startPm2Logs(target: target)
                        }
                    }
                }
            }
        }
        .onDisappear {
            pm2LogsController.stop()
        }
        .onChange(of: controller.exitCode) { _, code in
            if code == 0, !hasAutoOpenedPm2Logs, let target = resolvedPm2Target {
                hasAutoOpenedPm2Logs = true
                selectedLogTarget = target
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if resolutionMode == .manual && !hasExecutedManual {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            resolutionMode = .pm2Logs
                        }
                        startPm2Logs(target: target)
                    }
                }
            } else if let code, code != 0 {
                withAnimation(.easeInOut(duration: 0.2)) {
                    resolutionMode = .ai
                }
                if app.hasGeminiApiKey && aiSuggestion == nil {
                    executeAIAnalysis()
                }
            }
        }
    }

    private func pm2LogsView(target: String) -> some View {
        LiveLogPane(
            controller: pm2LogsController,
            sources: [LogSource(id: target, label: target)],
            selected: $selectedLogTarget,
            allowsEmptySelection: false
        ) { _ in
            startPm2Logs(target: target)
        }
    }

    private func startPm2Logs(target: String) {
        selectedLogTarget = target
        pm2LogsController.start(session: app.session, command: app.session.pm2LogsCommand(target: target, lines: 100, mode: pm2LogMode))
    }

    private func copyPm2Log() {
        let text = pm2LogsController.lines.map(\.text).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.easeInOut(duration: 0.15)) { copyFeedbackPm2 = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeInOut(duration: 0.15)) { copyFeedbackPm2 = false }
        }
    }

    private var aiAssistantDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !app.hasGeminiApiKey {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(STT.amber)
                        Text("Gemini API key is required to analyze errors with AI.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(STT.amber)
                    }

                    HStack(spacing: 8) {
                        SecureField("Paste Gemini API Key...", text: $inlineApiKeyInput)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))

                        STTButton(title: "Save & Analyze", symbol: "sparkles", kind: .primary) {
                            if !inlineApiKeyInput.isEmpty {
                                app.saveGeminiApiKey(inlineApiKeyInput)
                                executeAIAnalysis()
                            }
                        }
                    }
                }
                .padding(10)
                .background(STT.amber.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            } else if isAnalyzingAI {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Gemini AI is inspecting deployment failure log...")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.cyan)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(STT.zinc950)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            } else if let suggestion = aiSuggestion {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14))
                            .foregroundStyle(STT.cyan)
                        Text(suggestion.summary.uppercased())
                            .font(STT.monoSm)
                            .fontWeight(.bold)
                            .foregroundStyle(STT.cyan)
                        Spacer()
                        STTButton(title: "Redeploy", symbol: "bolt.fill", kind: .primary) {
                            redeployCurrentProject()
                        }
                        STTButton(title: "Re-analyze", symbol: "arrow.clockwise", kind: .ghost) {
                            executeAIAnalysis()
                        }
                    }

                    if !suggestion.explanation.isEmpty {
                        Text(suggestion.explanation)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc300)
                            .padding(.bottom, 2)
                    }

                    if !suggestion.options.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("SELECT AN ACTION OPTION TO SOLVE THIS:")
                                    .font(STT.monoXs)
                                    .tracking(0.8)
                                    .foregroundStyle(STT.zinc400)
                                Spacer()
                                Text("\(suggestion.options.count) ACTIONABLE OPTIONS")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.cyan.opacity(0.8))
                            }

                            ForEach(suggestion.options) { option in
                                optionCard(option: option)
                            }
                        }
                    }
                }
                .padding(12)
                .background(STT.cyan.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.cyan.opacity(0.25), lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = aiError {
                        ErrorBanner(text: error)
                    }
                    HStack(spacing: 10) {
                        Text(aiError == nil ? "Ready to analyze deployment failure log with Gemini AI." : "Retry AI analysis:")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc400)
                        Spacer()
                        STTButton(title: "Analyze Error with AI", symbol: "sparkles", kind: .primary) {
                            executeAIAnalysis()
                        }
                    }
                }
                .padding(8)
                .background(STT.zinc950)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(10)
        .background(STT.zinc950)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var terminal: some View {
        let rows = controller.lines
        return VStack(spacing: 0) {
            if rows.isEmpty {
                Text(controller.running ? "Waiting for remote output…" : "No output")
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc600)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SelectableLogView(
                    lines: rows,
                    follow: controller.follow,
                    showPromptPrefix: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if controller.running {
                HStack(spacing: 8) {
                    Text(prompt)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.cyan.opacity(0.55))
                    ProgressView().controlSize(.small)
                    Text("Executing remote command…")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.95))
                .overlay(alignment: .top) { STT.border.frame(height: 1) }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(prompt)
                        .font(STT.monoSm)
                        .fontWeight(.bold)
                        .foregroundStyle(STT.cyan)

                    TextField(workingDirPrompt, text: $manualCommandInput)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc100)
                        .onSubmit {
                            executeManualCommand()
                        }

                    if !manualCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            executeManualCommand()
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(STT.cyan)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.95))
                .overlay(alignment: .top) { STT.border.frame(height: 1) }
            }
        }
        .background(Color.black.opacity(0.85))
    }

    private var prompt: String { "›" }

    private func executeManualCommand() {
        let cmd = manualCommandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        manualCommandInput = ""
        hasExecutedManual = true
        controller.appendAndExecute(session: app.session, workingDirectory: projectPath, command: cmd)
    }

    private func runSuggestedCommand(_ command: String) {
        hasExecutedManual = true
        resolutionMode = .manual
        aiSuggestion = nil
        controller.appendAndExecute(session: app.session, workingDirectory: projectPath, command: command)
    }

    private func redeployCurrentProject() {
        hasExecutedManual = true
        pm2LogsController.stop()
        pm2LogsController.clear()
        hasAutoOpenedPm2Logs = false
        resolutionMode = .manual
        aiSuggestion = nil
        
        let path = projectPath ?? app.projectsRoot
        let target = resolvedPm2Target
        let cmd = app.session.deployCommand(path: path, stack: "node", pm2Target: target, githubToken: app.githubToken)
        controller.appendAndExecute(session: app.session, workingDirectory: path, command: cmd)
    }

    private func executeAIAnalysis() {
        let logText = controller.lines.map(\.text).joined(separator: "\n")
        let trimmedLog = logText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLog.isEmpty else {
            self.aiError = "No log output available to analyze."
            self.isAnalyzingAI = false
            return
        }

        isAnalyzingAI = true
        aiError = nil

        Task {
            defer {
                Task { @MainActor in
                    self.isAnalyzingAI = false
                }
            }
            do {
                let suggestion = try await GeminiService.shared.analyzeDeploymentError(
                    logText: trimmedLog,
                    projectName: projectName ?? "Project",
                    projectPath: projectPath ?? app.projectsRoot,
                    apiKey: app.geminiApiKey
                )
                await MainActor.run {
                    self.aiSuggestion = suggestion
                }
            } catch {
                await MainActor.run {
                    self.aiError = error.localizedDescription
                }
            }
        }
    }

    private func optionCard(option: GeminiFixOption) -> some View {
        let badgeColor: Color = {
            switch option.badgeText?.uppercased() {
            case "RECOMMENDED": return STT.emerald
            case "ALTERNATIVE": return STT.amber
            default: return STT.cyan
            }
        }()
        
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("OPTION \(option.optionNumber)")
                    .font(STT.monoXs)
                    .fontWeight(.bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.zinc800)
                    .foregroundStyle(STT.zinc200)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                
                Text(option.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                
                Spacer()
                
                if let badge = option.badgeText {
                    Text(badge.uppercased())
                        .font(STT.monoXs)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.15))
                        .foregroundStyle(badgeColor)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(badgeColor.opacity(0.3), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            
            Text(option.explanation)
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc400)
                .fixedSize(horizontal: false, vertical: true)
            
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    Text("$")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.cyan)
                    Text(option.command)
                        .font(STT.monoSm)
                        .foregroundStyle(STT.emerald)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(STT.zinc950)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                
                STTButton(title: "Insert", symbol: "square.and.pencil", kind: .ghost) {
                    manualCommandInput = option.command
                    resolutionMode = .manual
                }
                
                STTButton(title: "Run Option \(option.optionNumber)", symbol: "play.fill", kind: .primary) {
                    runSuggestedCommand(option.command)
                }
            }
        }
        .padding(10)
        .background(STT.zinc900)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(badgeColor.opacity(0.3), lineWidth: 1))
    }

    private func copyLog() {
        let text = controller.lines.map(\.text).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.easeInOut(duration: 0.15)) { copyFeedbackTerminal = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeInOut(duration: 0.15)) { copyFeedbackTerminal = false }
        }
    }

    private var isGitFailure: Bool {
        guard let code = controller.exitCode, code != 0 else { return false }
        let kind = (jobKind ?? "").lowercased()
        let isGitKind = kind == "pull" || kind == "push" || kind == "deploy" || kind == "create"
        let full = controller.lines.map(\.text).joined(separator: "\n").lowercased()
        let hasGitErr = full.contains("git pull failed") ||
                        full.contains("git push failed") ||
                        full.contains("authentication failed") ||
                        full.contains("invalid username or token") ||
                        full.contains("bad credentials") ||
                        full.contains("private repo") ||
                        full.contains("fatal: repository") ||
                        full.contains("permission to") ||
                        full.contains("could not read username") ||
                        full.contains("403") ||
                        full.contains("401")
        return isGitKind || hasGitErr
    }

    private var gitTokenRetryBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.amber)

                Text("Git Operation Failed · Retry with Alternate Token?")
                    .font(STT.monoSm)
                    .fontWeight(.bold)
                    .foregroundStyle(STT.zinc100)

                Spacer()

                Badge(text: "Auth / Token", kind: .warning)
            }

            Text("Attempted with default token (\(app.defaultGitToken?.name ?? "Default")). If this repository requires different permissions or access, select another token or add one below to retry.")
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc400)

            HStack(spacing: 10) {
                if !app.gitTokens.isEmpty && !showCustomRetryToken {
                    Picker("", selection: $retryTokenId) {
                        ForEach(app.gitTokens) { tok in
                            Text("\(tok.name) (\(tok.masked))\(tok.isDefault ? " [Default]" : "")")
                                .tag(tok.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)

                    Button("+ New Token") {
                        showCustomRetryToken = true
                    }
                    .buttonStyle(.plain)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)
                } else {
                    HStack(spacing: 6) {
                        STTField(label: "", text: $retryCustomName, placeholder: "Label (e.g. Work Org)")
                            .frame(width: 130)
                        STTField(label: "", text: $retryCustomToken, placeholder: "ghp_… or github_pat_…", secure: true)
                            .frame(width: 200)
                        if !app.gitTokens.isEmpty {
                            Button("Cancel") {
                                showCustomRetryToken = false
                            }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        }
                    }
                }

                Toggle("Set as default", isOn: $retrySetAsDefault)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc300)

                STTButton(
                    title: isRetryingToken ? "Retrying…" : "Retry with Token",
                    symbol: "arrow.clockwise",
                    kind: .primary,
                    loading: isRetryingToken
                ) {
                    retryWithSelectedToken()
                }
            }
        }
        .padding(10)
        .background(Color(red: 45 / 255, green: 25 / 255, blue: 5 / 255).opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.4), lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    private func retryWithSelectedToken() {
        let chosenTokenString: String

        if showCustomRetryToken || app.gitTokens.isEmpty {
            let custom = retryCustomToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.isEmpty else { return }
            let name = retryCustomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Token \(app.gitTokens.count + 1)" : retryCustomName
            app.addGitToken(name: name, token: custom, setAsDefault: retrySetAsDefault)
            chosenTokenString = custom
            showCustomRetryToken = false
            retryCustomToken = ""
            retryCustomName = ""
        } else {
            let targetId = retryTokenId.isEmpty ? (app.defaultGitToken?.id ?? "") : retryTokenId
            guard let selected = app.gitTokens.first(where: { $0.id == targetId }) ?? app.gitTokens.first else { return }
            chosenTokenString = selected.token
            if retrySetAsDefault {
                app.setDefaultGitToken(id: selected.id)
            }
        }

        let targetPath = projectPath ?? app.projectsRoot
        let targetPm2 = resolvedPm2Target ?? pm2Target
        let kind = (jobKind ?? "").lowercased()

        let cmd: String
        if kind == "pull" {
            cmd = app.session.gitPullCommand(path: targetPath, githubToken: chosenTokenString)
        } else if kind == "push" {
            cmd = app.session.gitPushCommand(path: targetPath, githubToken: chosenTokenString)
        } else if kind == "deploy" {
            cmd = app.session.deployCommand(path: targetPath, stack: "node", pm2Target: targetPm2, githubToken: chosenTokenString)
        } else if let initCmd = initialCommand, !initCmd.isEmpty {
            if initCmd.contains("export GH_TOKEN=") {
                let safe = chosenTokenString.replacingOccurrences(of: "'", with: "'\\''")
                cmd = initCmd.replacingOccurrences(of: #"export GH_TOKEN='[^']*'"#, with: "export GH_TOKEN='\(safe)'", options: .regularExpression)
            } else {
                cmd = "\(SSHSession.gitPrelude(token: chosenTokenString))\n\(initCmd)"
            }
        } else {
            cmd = app.session.gitPullCommand(path: targetPath, githubToken: chosenTokenString)
        }

        hasExecutedManual = true
        resolutionMode = .manual
        aiSuggestion = nil
        controller.exitCode = nil
        controller.appendAndExecute(session: app.session, workingDirectory: targetPath, command: cmd)
    }
}

