import SwiftUI

struct FileEditorSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss
    let file: RemoteFile
    
    @State private var content: String = ""
    @State private var originalContent: String = ""
    @State private var loading: Bool = true
    @State private var saving: Bool = false
    @State private var createBackup: Bool = false
    @State private var error: String?
    
    var hasChanges: Bool {
        content != originalContent
    }
    
    private var detectedLanguage: CodeLanguage {
        CodeLanguage.detect(filename: file.name, path: file.path)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(app.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc100)
                    Text(file.path)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                        .lineLimit(1)
                }
                Spacer()
                
                FileConnectionsMenu()
                
                Toggle("Create .bak", isOn: $createBackup)
                    .toggleStyle(.checkbox)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
                    .padding(.trailing, 8)
                
                STTButton(title: "Reload", symbol: "arrow.clockwise", kind: .ghost, enabled: !saving && !loading) {
                    Task { await loadFile() }
                }
                
                STTButton(title: saving ? "Saving..." : "Save", symbol: "square.and.arrow.down", kind: .primary, enabled: hasChanges && !saving && !loading) {
                    Task { await saveFile() }
                }
                
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(STT.zinc400)
                        .padding(6)
                        .background(STT.zinc800)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(STT.zinc900)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
            
            if let error {
                ErrorBanner(text: error) { Task { await loadFile() } }
                    .padding(12)
            }
            
            // Main Editor Area
            ZStack {
                STT.zinc950.ignoresSafeArea()
                
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Reading file from server...")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc500)
                    }
                } else {
                    CodeEditorView(
                        text: $content,
                        language: detectedLanguage,
                        fontSize: 12,
                        showLineNumbers: true,
                        backgroundColor: NSColor(red: 12 / 255, green: 12 / 255, blue: 14 / 255, alpha: 1),
                        onSave: {
                            if hasChanges && !saving && !loading {
                                Task { await saveFile() }
                            }
                        }
                    )
                }
            }
            
            // Footer status bar
            HStack(spacing: 12) {
                Text(detectedLanguage.displayName)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.cyan)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.cyan.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text("\(content.components(separatedBy: .newlines).count) lines")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text("⌘/ Comment · ⌘S Save · ⌘F Find")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                Spacer()
                Text(Formatters.bytes(Int64(content.utf8.count)))
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                if hasChanges {
                    Text("• Modified")
                        .font(STT.monoXs)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(STT.zinc900)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
        .frame(minWidth: 680, minHeight: 480)
        .task {
            await loadFile()
        }
    }
    
    private func loadFile() async {
        loading = true
        error = nil
        do {
            let res = try await app.session.readTextFile(path: file.path)
            content = res
            originalContent = res
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
    
    private func saveFile() async {
        saving = true
        error = nil
        do {
            try await app.session.writeTextFile(path: file.path, content: content, createBackup: createBackup)
            originalContent = content
            app.log("Saved remote file \(file.name)")
            app.showToast("Saved \(file.name)" + (createBackup ? " (backup created)" : ""))
        } catch {
            self.error = error.localizedDescription
            app.showToast(error.localizedDescription, isError: true)
        }
        saving = false
    }
}
