import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject var app: AppState
    @State private var path = "/"
    @State private var pathField = "/"
    @State private var entries: [RemoteFile] = []
    @State private var error: String?
    @State private var loading = true
    @State private var selected: Set<String> = []
    @State private var clipboard: FileClip?
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var busy = false
    
    // Enhanced state
    @State private var showHidden = true
    @State private var filterText = ""
    @State private var editingFile: RemoteFile?
    @State private var permissionsFile: RemoteFile?
    @State private var customShortcuts: [(String, String)] = []
    
    private let defaultShortcuts = [
        ("/", "/"),
        ("Home", "/home"),
        ("www", "/var/www"),
        ("nginx", "/etc/nginx"),
        ("ssl", "/etc/nginx/ssl"),
        ("tmp", "/tmp")
    ]
    
    var allShortcuts: [(String, String)] {
        defaultShortcuts + customShortcuts
    }
    
    var filteredEntries: [RemoteFile] {
        entries.filter { item in
            if !showHidden && item.name.hasPrefix(".") { return false }
            if filterText.isEmpty { return true }
            return item.name.localizedCaseInsensitiveContains(filterText)
        }
    }
    
    var breadcrumbs: [(name: String, path: String)] {
        let parts = path.split(separator: "/").map(String.init)
        var result: [(name: String, path: String)] = [("root", "/")]
        var current = ""
        for p in parts {
            current += "/" + p
            result.append((p, current))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Files",
                subtitle: path,
                actions: AnyView(toolbar)
            )
            breadcrumbsBar
            shortcutsBar
            if let error { ErrorBanner(text: error) { Task { await go(path) } }.padding(.horizontal, 24).padding(.top, 12) }
            list
        }
        .task { await go(app.sudoActive ? "/" : "/home") }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers)
            return true
        }
        .sheet(item: $editingFile) { file in
            FileEditorSheet(file: file)
        }
        .sheet(item: $permissionsFile) { file in
            FilePermissionsSheet(file: file) {
                Task { await go(path) }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            STTButton(title: "", symbol: "chevron.left", kind: .ghost, enabled: path != "/") {
                Task { await go(parentPath) }
            }
            if let f = selectedFile, !f.isDirectory {
                STTButton(title: "Edit", symbol: "pencil.line", kind: .outline) {
                    editingFile = f
                }
            }
            if let f = selectedFile {
                STTButton(title: "Permissions", symbol: "lock.shield", kind: .ghost) {
                    permissionsFile = f
                }
            }
            STTButton(title: "Upload", symbol: "arrow.up", kind: .outline, enabled: !busy) {
                upload()
            }
            STTButton(title: "Download", symbol: "arrow.down", kind: .outline, enabled: selectedFile != nil && !busy) {
                Task { await downloadSelected() }
            }
            STTButton(title: "Copy", symbol: "doc.on.doc", kind: .ghost, enabled: selectedPath != nil) {
                if let p = selectedPath { clipboard = .copy(p) }
            }
            STTButton(title: "Move", symbol: "arrow.right.doc.on.clipboard", kind: .ghost, enabled: selectedPath != nil) {
                if let p = selectedPath { clipboard = .cut(p) }
            }
            STTButton(title: "Paste", symbol: "doc.on.clipboard", kind: .ghost, enabled: clipboard != nil && !busy) {
                Task { await paste() }
            }
            STTButton(title: "New folder", symbol: "folder.badge.plus", kind: .ghost) {
                newFolderName = "New Folder"
                showNewFolder = true
            }
            STTButton(title: "Delete", symbol: "trash", kind: .destructive, enabled: selectedPath != nil && !busy) {
                Task { await deleteSelected() }
            }
        }
    }

    private var breadcrumbsBar: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, bc in
                        if idx > 0 {
                            Text("/")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc600)
                        }
                        Button(action: { Task { await go(bc.path) } }) {
                            Text(bc.name)
                                .font(STT.monoSm)
                                .foregroundStyle(bc.path == path ? app.accent : STT.zinc300)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .background(bc.path == path ? app.accent.opacity(0.12) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            Spacer()

            Button {
                app.openTerminal(workingDirectory: path)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "terminal")
                    Text("Open Terminal")
                }
                .font(STT.monoXs)
                .foregroundStyle(app.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(app.accent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(app.accent.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Open in-app Terminal at \(path)")

            Button {
                app.openNativeTerminal(workingDirectory: path)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up.forward")
                    Text("Terminal.app")
                }
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc300)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Open macOS Terminal.app at \(path)")

            // Show/Hide dotfiles toggle
            Button(action: { showHidden.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: showHidden ? "eye.fill" : "eye.slash")
                    Text(showHidden ? "Dotfiles Visible" : "Dotfiles Hidden")
                }
                .font(STT.monoXs)
                .foregroundStyle(showHidden ? app.accent : STT.zinc500)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var shortcutsBar: some View {
        HStack(spacing: 8) {
            TextField("Jump to Path", text: $pathField)
                .textFieldStyle(.plain)
                .font(STT.mono)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .onSubmit { Task { await go(pathField) } }
            STTButton(title: "Go", kind: .primary) { Task { await go(pathField) } }
            
            // Search filter field
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                TextField("Filter...", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(STT.monoXs)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(width: 140)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(allShortcuts, id: \.0) { item in
                        Button(item.0) { Task { await go(item.1) } }
                            .buttonStyle(.plain)
                            .font(STT.monoXs)
                            .foregroundStyle(path == item.1 ? app.accent : STT.zinc500)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(path == item.1 ? STT.zinc800 : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            
            // Pin shortcut button
            STTButton(title: "+ Pin", kind: .ghost) {
                let name = (path as NSString).lastPathComponent
                let pinName = name.isEmpty ? "root" : name
                if !customShortcuts.contains(where: { $0.1 == path }) {
                    customShortcuts.append((pinName, path))
                    app.showToast("Pinned shortcut \(pinName)")
                }
            }
            
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                col("Name", 1)
                col("Size", 0.22)
                col("Modified", 0.28)
                col("Mode", 0.12)
            }
            .padding(.horizontal, 24)
            .frame(height: 28)
            .background(STT.zinc900.opacity(0.6))

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEntries.isEmpty {
                Text(entries.isEmpty ? "Empty folder" : "No matching files").font(STT.mono).foregroundStyle(STT.zinc600).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredEntries, selection: $selected) { item in
                    HStack {
                        Image(systemName: item.isDirectory ? "folder.fill" : (item.linkTarget.isEmpty ? fileIcon(item.name) : "link"))
                            .foregroundStyle(item.isDirectory ? app.accent : STT.zinc400)
                            .frame(width: 16)
                        Text(verbatim: item.name).font(STT.mono).foregroundStyle(STT.zinc200).lineLimit(1)
                        if !item.linkTarget.isEmpty {
                            Text(verbatim: "→ \(item.linkTarget)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(item.isDirectory ? "—" : Formatters.bytes(item.size))
                            .font(STT.monoSm).foregroundStyle(STT.zinc500)
                            .frame(width: 90, alignment: .trailing)
                        Text(item.modified.map { Formatters.relative($0) } ?? "—")
                            .font(STT.monoSm).foregroundStyle(STT.zinc500)
                            .frame(width: 120, alignment: .trailing)
                        Text(item.mode)
                            .font(STT.monoSm).foregroundStyle(STT.zinc600)
                            .frame(width: 50, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        Task { await open(item) }
                    }
                    .contextMenu {
                        if item.isDirectory {
                            Button("Open Directory") { Task { await go(item.path) } }
                            Button("Open Terminal Here") { app.openTerminal(workingDirectory: item.path) }
                            Button("Open in Terminal.app") { app.openNativeTerminal(workingDirectory: item.path) }
                        } else {
                            Button("Edit File") { editingFile = item }
                            Button("Open Terminal in Folder") { app.openTerminal(workingDirectory: path) }
                            Button("Open Folder in Terminal.app") { app.openNativeTerminal(workingDirectory: path) }
                        }
                        Button("Permissions & Ownership") { permissionsFile = item }
                        Divider()
                        Button("Download") { Task { await download(item) } }
                        Button("Copy") { clipboard = .copy(item.path) }
                        Button("Move") { clipboard = .cut(item.path) }
                        Button("Copy path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.path, forType: .string)
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            selected = [item.path]
                            Task { await deleteSelected() }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .alert("New folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { Task { await createFolder() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func col(_ title: String, _ flex: CGFloat) -> some View {
        Text(title).font(STT.monoXs).tracking(0.5).foregroundStyle(STT.zinc600)
            .frame(maxWidth: flex == 1 ? .infinity : nil, alignment: .leading)
    }

    private var parentPath: String {
        if path == "/" { return "/" }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let idx = trimmed.lastIndex(of: "/") else { return "/" }
        let parent = String(trimmed[..<idx])
        return parent.isEmpty ? "/" : parent
    }

    private var selectedPath: String? { selected.first }
    private var selectedFile: RemoteFile? { entries.first(where: { selected.contains($0.path) }) }

    private func go(_ next: String) async {
        var dest = next.trimmingCharacters(in: .whitespacesAndNewlines)
        if dest.isEmpty { dest = "/" }
        if !dest.hasPrefix("/") { dest = "/" + dest }
        if dest.count > 1, dest.hasSuffix("/") { dest.removeLast() }
        loading = true
        error = nil
        do {
            entries = try await app.session.listFiles(path: dest)
            path = dest
            pathField = dest
            selected = []
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func open(_ item: RemoteFile) async {
        if item.isDirectory {
            await go(item.path)
        } else {
            editingFile = item
        }
    }

    private func downloadSelected() async {
        guard let item = selectedFile else { return }
        await download(item)
    }

    private func download(_ item: RemoteFile) async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        defer { busy = false }
        do {
            if item.isDirectory {
                throw RemoteError.failed("Download a file, not a folder")
            }
            try await app.session.downloadFile(remote: item.path, local: url)
            app.log("Download \(item.name)")
            app.showToast("Downloaded \(item.name)")
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func upload() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        Task { await upload(urls: panel.urls) }
    }

    private func upload(urls: [URL]) async {
        busy = true
        defer { busy = false }
        for url in urls {
            let dest = path == "/" ? "/\(url.lastPathComponent)" : "\(path)/\(url.lastPathComponent)"
            do {
                try await app.session.uploadFile(local: url, remote: dest)
                app.log("Upload \(url.lastPathComponent)")
            } catch {
                app.showToast(error.localizedDescription, isError: true)
                return
            }
        }
        app.showToast("Uploaded \(urls.count) file\(urls.count == 1 ? "" : "s")")
        await go(path)
    }

    private func paste() async {
        guard let clip = clipboard else { return }
        let source: String
        let cut: Bool
        switch clip {
        case .copy(let p): source = p; cut = false
        case .cut(let p): source = p; cut = true
        }
        let name = (source as NSString).lastPathComponent
        let dest = path == "/" ? "/\(name)" : "\(path)/\(name)"
        busy = true
        defer { busy = false }
        do {
            if cut {
                try await app.session.moveFile(from: source, to: dest)
                clipboard = nil
                app.log("Move \(name)")
            } else {
                try await app.session.copyFile(from: source, to: dest)
                app.log("Copy \(name)")
            }
            await go(path)
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteSelected() async {
        guard let item = selectedFile else { return }
        busy = true
        defer { busy = false }
        do {
            try await app.session.removeFile(path: item.path)
            app.log("Delete \(item.name)")
            await go(path)
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let dest = path == "/" ? "/\(name)" : "\(path)/\(name)"
        do {
            try await app.session.makeDirectory(path: dest)
            await go(path)
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                }
                if let url {
                    DispatchQueue.main.async {
                        Task { await upload(urls: [url]) }
                    }
                }
            }
        }
    }

    private func fileIcon(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "key", "crt", "pem", "cert": return "lock.fill"
        case "conf", "yml", "yaml", "json", "env": return "doc.text"
        case "log": return "doc.plaintext"
        default: return "doc"
        }
    }
}

enum FileClip {
    case copy(String)
    case cut(String)
}
