import SwiftUI
import AppKit

struct BackupView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var backupManager = BackupManager.shared
    @StateObject private var driveService = GoogleDriveService.shared

    @State private var exportPassword = ""
    @State private var showExportPassword = false
    @State private var restorePassword = ""
    @State private var pendingRestoreData: Data? = nil
    @State private var pendingRestoreSummary: BackupSummary? = nil
    @State private var showRestoreConfirmation = false
    @State private var showPasswordPrompt = false
    @State private var showManualTokenModal = false
    @State private var manualToken = ""
    @State private var manualEmail = ""
    @State private var customClientIdInput = ""
    @State private var customClientSecretInput = ""
    @State private var isBackingUpToFolder = false
    @State private var isBackingUpToDrive = false

    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            statusOverviewCard
            googleDriveCard
            localCloudCard
            manualExportImportCard
        }
        .sheet(isPresented: $showRestoreConfirmation) {
            if let sum = pendingRestoreSummary, let data = pendingRestoreData {
                RestoreConfirmationSheet(
                    summary: sum,
                    data: data,
                    password: restorePassword.isEmpty ? nil : restorePassword,
                    onDismiss: {
                        showRestoreConfirmation = false
                        pendingRestoreData = nil
                        pendingRestoreSummary = nil
                        restorePassword = ""
                    }
                )
                .environmentObject(app)
            }
        }
        .sheet(isPresented: $showPasswordPrompt) {
            PasswordPromptSheet(
                onConfirm: { pwd in
                    showPasswordPrompt = false
                    restorePassword = pwd
                    if let data = pendingRestoreData {
                        do {
                            let summary = try backupManager.inspectBackup(data: data, password: pwd)
                            pendingRestoreSummary = summary
                            showRestoreConfirmation = true
                        } catch {
                            app.showToast("Incorrect password: \(error.localizedDescription)", isError: true)
                        }
                    }
                },
                onCancel: {
                    showPasswordPrompt = false
                    pendingRestoreData = nil
                    restorePassword = ""
                }
            )
        }
        .sheet(isPresented: $showManualTokenModal) {
            ManualGoogleAuthSheet(
                clientId: $customClientIdInput,
                clientSecret: $customClientSecretInput,
                token: $manualToken,
                email: $manualEmail,
                onSaveCredentials: { cid, sec in
                    driveService.saveCredentials(clientId: cid, clientSecret: sec)
                    showManualTokenModal = false
                    Task {
                        do {
                            try await driveService.startGoogleSignIn(clientId: cid, clientSecret: sec)
                        } catch {
                            app.showToast("Google sign in error: \(error.localizedDescription)", isError: true)
                        }
                    }
                },
                onConnectToken: { tok, em in
                    showManualTokenModal = false
                    Task {
                        try? await driveService.connectWithManualToken(accessToken: tok, userEmail: em)
                        app.showToast("Connected to Google Drive as \(em)")
                    }
                },
                onCancel: { showManualTokenModal = false }
            )
        }
    }

    // MARK: - Header
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.icloud.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(app.accent)
                Text("Cloud Backup & Disaster Recovery")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(STT.zinc100)
            }
            Text("Safeguard all saved servers, SSH passwords, Git personal access tokens, Gemini API keys, and settings. If you uninstall this app or switch Macs, you can restore everything seamlessly.")
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
                .lineLimit(2)
        }
    }

    // MARK: - Status Overview Card
    private var statusOverviewCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("ACTIVE VAULT INVENTORY")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                    if let last = backupManager.lastBackupDate {
                        HStack(spacing: 5) {
                            Circle().fill(STT.emerald).frame(width: 7, height: 7)
                            Text("Last Backed Up: \(formattedDate(last))")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                        }
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(STT.amber).frame(width: 7, height: 7)
                            Text("No recent backups recorded")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                }

                // Grid of inventory items
                HStack(spacing: 12) {
                    inventoryBadge(
                        icon: "server.rack",
                        count: "\(app.savedServers.count)",
                        label: "Servers",
                        tint: STT.cyan
                    )
                    inventoryBadge(
                        icon: "key.fill",
                        count: "\(Keychain.allAccounts().count)",
                        label: "Keychain Creds",
                        tint: STT.amber
                    )
                    inventoryBadge(
                        icon: "chevron.left.forwardslash.chevron.right",
                        count: "\(app.gitTokens.count)",
                        label: "Git Tokens",
                        tint: STT.violet
                    )
                    inventoryBadge(
                        icon: "sparkles",
                        count: app.hasGeminiApiKey ? "Active" : "None",
                        label: "Gemini Key",
                        tint: app.hasGeminiApiKey ? STT.emerald : STT.zinc500
                    )
                    inventoryBadge(
                        icon: "point.3.connected.trianglepath.dotted",
                        count: "\(app.tunnelManager.tunnels.count)",
                        label: "Tunnels",
                        tint: STT.cyan
                    )
                }
            }
        }
    }

    private func inventoryBadge(icon: String, count: String, label: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(count)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.zinc100)
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(STT.zinc500)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(STT.zinc800.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    // MARK: - Google Drive Cloud Card
    private var googleDriveCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.icloud")
                        .font(.system(size: 16))
                        .foregroundStyle(Color(red: 66/255, green: 133/255, blue: 244/255))
                    Text("GOOGLE DRIVE CLOUD SYNC")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)

                    Spacer()

                    if driveService.isConnected {
                        HStack(spacing: 6) {
                            Circle().fill(STT.emerald).frame(width: 7, height: 7)
                            Text(driveService.userEmail ?? "Connected")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.emerald)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(STT.emerald.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                    }
                }

                if !driveService.isConnected {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Connect your Google Drive account to store encrypted disaster recovery backups directly in your private cloud. Backups are encrypted with AES-256-GCM before uploading, so no one can read your passwords, tokens, or server credentials.")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.zinc300)
                            .lineSpacing(2)

                        HStack(spacing: 12) {
                            STTButton(
                                title: driveService.isAuthenticating ? "Connecting to Google..." : "Sign In with Google Drive",
                                symbol: driveService.isAuthenticating ? "arrow.triangle.2.circlepath" : "arrow.up.right.square",
                                kind: .primary
                            ) {
                                Task {
                                    do {
                                        try await driveService.startGoogleSignIn()
                                    } catch {
                                        app.showToast("Google sign in failed: \(error.localizedDescription)", isError: true)
                                    }
                                }
                            }
                            .disabled(driveService.isAuthenticating)

                            STTButton(
                                title: "Custom Credentials...",
                                symbol: "slider.horizontal.2.square",
                                kind: .ghost
                            ) {
                                customClientIdInput = driveService.customClientId
                                customClientSecretInput = driveService.customClientSecret
                                showManualTokenModal = true
                            }
                        }

                        if let status = driveService.statusMessage {
                            Text(status)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc500)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        // Action row: Sync Now + Frequency Selector + Refresh + Disconnect
                        HStack(spacing: 12) {
                            STTButton(
                                title: isBackingUpToDrive ? "Syncing..." : "Sync Now",
                                symbol: isBackingUpToDrive ? "arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath.icloud.fill",
                                kind: .primary
                            ) {
                                backupToGoogleDrive()
                            }
                            .disabled(isBackingUpToDrive || driveService.isLoading)

                            Divider().frame(height: 20).background(STT.border)

                            HStack(spacing: 8) {
                                Text("Frequency:")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)

                                Picker("", selection: $driveService.backupFrequency) {
                                    ForEach(BackupFrequency.allCases) { freq in
                                        Text(freq.rawValue).tag(freq)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 210)
                            }

                            Spacer()

                            STTButton(
                                title: "Refresh",
                                symbol: "arrow.clockwise",
                                kind: .ghost
                            ) {
                                Task { await driveService.refreshRemoteBackups() }
                            }
                            .disabled(driveService.isLoading)

                            STTButton(
                                title: "Disconnect",
                                symbol: "xmark.circle",
                                kind: .destructive
                            ) {
                                driveService.disconnect()
                                app.showToast("Disconnected from Google Drive")
                            }
                        }

                        // Status info bar
                        HStack(spacing: 16) {
                            if let last = driveService.lastSyncDate ?? backupManager.lastBackupDate {
                                HStack(spacing: 5) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc400)
                                    Text("Last Synced: \(formattedDate(last))")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc400)
                                }
                            } else {
                                HStack(spacing: 5) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc500)
                                    Text("Not yet synced to Google Drive")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                }
                            }

                            HStack(spacing: 5) {
                                Image(systemName: "repeat")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc400)
                                Text("Auto-sync: \(driveService.backupFrequency.subtitle)")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }

                            HStack(spacing: 5) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.zinc400)
                                Text("Folder: OpsDeck Server Backups")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(STT.zinc900.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                        // Remote backups table
                        if driveService.remoteBackups.isEmpty {
                            Text(driveService.isLoading ? "Loading backups from Google Drive..." : "No backups found in Google Drive folder 'OpsDeck Server Backups'. Click 'Sync Now' to create your first cloud backup.")
                                .font(.system(size: 11))
                                .foregroundStyle(STT.zinc500)
                                .padding(.vertical, 8)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("CLOUD RECOVERY BACKUPS (\(driveService.remoteBackups.count))")
                                        .font(STT.monoXs)
                                        .foregroundStyle(STT.zinc500)
                                    Spacer()
                                }

                                ForEach(driveService.remoteBackups) { file in
                                    remoteBackupRow(file: file)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func remoteBackupRow(file: GoogleDriveBackupFile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 13))
                .foregroundStyle(STT.cyan)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(STT.zinc200)
                HStack(spacing: 8) {
                    Text(file.formattedDate)
                    Text("·")
                    Text(file.formattedSize)
                    if !file.summaryText.isEmpty {
                        Text("·")
                        Text(file.summaryText)
                    }
                }
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)
            }

            Spacer()

            STTButton(title: "Restore", symbol: "arrow.counterclockwise", kind: .ghost) {
                restoreFromGoogleDrive(file: file)
            }

            Button {
                deleteFromGoogleDrive(file: file)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
            }
            .buttonStyle(.plain)
            .help("Delete backup from Google Drive")
        }
        .padding(8)
        .background(STT.zinc800.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    // MARK: - Local Cloud Folder (Google Drive Desktop / iCloud)
    private var localCloudCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.system(size: 16))
                            .foregroundStyle(STT.emerald)
                        Text("GOOGLE DRIVE DESKTOP & CLOUD STORAGE FOLDERS")
                            .font(STT.monoXs)
                            .tracking(1)
                            .foregroundStyle(STT.zinc400)
                    }
                    Spacer()
                    if backupManager.autoBackupEnabled {
                        Badge(text: "Auto-Sync Active", kind: .success)
                    }
                }

                Text("Syncs backups directly to your local Google Drive for Desktop or iCloud Drive directory. Any file saved here is synced automatically to Google Cloud by macOS.")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                // Location selector
                if backupManager.detectedLocations.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(STT.amber)
                        Text("No default Google Drive or iCloud sync folder detected. You can export manually below or connect Google Drive cloud directly above.")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc400)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            ForEach(backupManager.detectedLocations) { loc in
                                Button {
                                    backupManager.selectedLocation = loc
                                    backupManager.autoBackupFolder = loc.folderURL.path
                                    backupManager.refreshFolderBackups(folderURL: loc.folderURL)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: loc.icon)
                                            .foregroundStyle(backupManager.selectedLocation?.id == loc.id ? STT.cyan : STT.zinc400)
                                        Text(loc.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(backupManager.selectedLocation?.id == loc.id ? STT.zinc100 : STT.zinc400)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(backupManager.selectedLocation?.id == loc.id ? STT.cyan.opacity(0.15) : STT.zinc800)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(backupManager.selectedLocation?.id == loc.id ? STT.cyan.opacity(0.6) : STT.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let sel = backupManager.selectedLocation {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(STT.emerald)
                                Text("Destination: \(sel.folderURL.path)/ServerCTL Backups")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                    .lineLimit(1)
                            }

                            HStack(spacing: 16) {
                                STTButton(
                                    title: isBackingUpToFolder ? "Saving..." : "Save Backup to Folder Now",
                                    symbol: "arrow.down.doc.fill",
                                    kind: .primary
                                ) {
                                    backupToLocalFolder(folder: sel.folderURL)
                                }
                                .disabled(isBackingUpToFolder)

                                Toggle(isOn: Binding(
                                    get: { backupManager.autoBackupEnabled },
                                    set: { val in
                                        backupManager.autoBackupEnabled = val
                                        if val {
                                            backupManager.autoBackupFolder = sel.folderURL.path
                                            app.showToast("Auto-backup enabled for \(sel.name)")
                                        } else {
                                            app.showToast("Auto-backup disabled")
                                        }
                                    }
                                )) {
                                    Text("Auto-backup whenever servers or tokens are saved")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc300)
                                }
                                .toggleStyle(.checkbox)
                            }
                            .padding(.top, 4)

                            // Existing backups in folder
                            if !backupManager.folderBackups.isEmpty {
                                Text("Backups in folder (\(backupManager.folderBackups.count)):")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                                    .padding(.top, 6)

                                VStack(spacing: 6) {
                                    ForEach(backupManager.folderBackups.prefix(5)) { f in
                                        localBackupRow(file: f)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func localBackupRow(file: LocalBackupFile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.zipper")
                .font(.system(size: 12))
                .foregroundStyle(STT.emerald)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.zinc200)
                HStack(spacing: 8) {
                    Text(file.formattedDate)
                    Text("·")
                    Text(file.formattedSize)
                    Text("·")
                    Text(file.summaryText)
                }
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc500)
            }

            Spacer()

            STTButton(title: "Restore", symbol: "arrow.counterclockwise", kind: .ghost) {
                restoreFromLocalFile(fileURL: file.fileURL)
            }

            Button {
                backupManager.deleteLocalBackup(fileURL: file.fileURL)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc500)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(STT.zinc800.opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
    }

    // MARK: - Manual Export / Import Card
    private var manualExportImportCard: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(STT.violet)
                    Text("MANUAL ENCRYPTED VAULT FILE (EXPORT / IMPORT)")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc400)
                }

                Text("Export an encrypted standalone .vault file that you can save to a USB drive, upload to any cloud service, or keep as cold storage.")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if showExportPassword {
                            TextField("Optional Master Password (leave empty for automatic key)", text: $exportPassword)
                                .textFieldStyle(.plain)
                                .font(STT.monoSm)
                        } else {
                            SecureField("Optional Master Password (leave empty for automatic key)", text: $exportPassword)
                                .textFieldStyle(.plain)
                                .font(STT.monoSm)
                        }

                        Button {
                            showExportPassword.toggle()
                        } label: {
                            Image(systemName: showExportPassword ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundStyle(STT.zinc500)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

                    Text("If you set a password, you will be prompted for it when restoring this file.")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }

                HStack(spacing: 12) {
                    STTButton(title: "Export Vault File...", symbol: "square.and.arrow.up", kind: .primary) {
                        backupManager.exportToFile(
                            window: NSApp.keyWindow,
                            password: exportPassword.isEmpty ? nil : exportPassword
                        ) { result in
                            switch result {
                            case .success(let url):
                                app.showToast("Exported backup to \(url.lastPathComponent)")
                            case .failure(let err):
                                app.showToast("Export failed: \(err.localizedDescription)", isError: true)
                            }
                        }
                    }

                    STTButton(title: "Import & Restore from File...", symbol: "square.and.arrow.down", kind: .ghost) {
                        backupManager.importFromFile(window: NSApp.keyWindow) { result in
                            switch result {
                            case .success(let (data, summary)):
                                self.pendingRestoreData = data
                                self.pendingRestoreSummary = summary
                                self.showRestoreConfirmation = true
                            case .failure(BackupCrypto.CryptoError.passwordRequired):
                                // Password required
                                self.showPasswordPrompt = true
                            case .failure(let err):
                                app.showToast("Import failed: \(err.localizedDescription)", isError: true)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func backupToGoogleDrive() {
        isBackingUpToDrive = true
        Task {
            do {
                _ = try await driveService.syncNow()
                app.showToast("Successfully synced backup to Google Drive!")
            } catch {
                app.showToast("Google Drive sync failed: \(error.localizedDescription)", isError: true)
            }
            isBackingUpToDrive = false
        }
    }

    private func restoreFromGoogleDrive(file: GoogleDriveBackupFile) {
        Task {
            do {
                let data = try await driveService.downloadBackup(fileId: file.id)
                do {
                    let summary = try backupManager.inspectBackup(data: data, password: nil)
                    self.pendingRestoreData = data
                    self.pendingRestoreSummary = summary
                    self.showRestoreConfirmation = true
                } catch BackupCrypto.CryptoError.passwordRequired {
                    self.pendingRestoreData = data
                    self.showPasswordPrompt = true
                }
            } catch {
                app.showToast("Failed to download backup: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func deleteFromGoogleDrive(file: GoogleDriveBackupFile) {
        Task {
            do {
                try await driveService.deleteBackup(fileId: file.id)
                app.showToast("Deleted \(file.name) from Google Drive")
            } catch {
                app.showToast("Delete failed: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func backupToLocalFolder(folder: URL) {
        isBackingUpToFolder = true
        do {
            let (_, summary) = try backupManager.saveBackupToFolder(folderURL: folder, password: nil)
            app.showToast("Saved backup to \(folder.lastPathComponent) (\(summary.serverCount) servers)")
        } catch {
            app.showToast("Save failed: \(error.localizedDescription)", isError: true)
        }
        isBackingUpToFolder = false
    }

    private func restoreFromLocalFile(fileURL: URL) {
        do {
            let data = try Data(contentsOf: fileURL)
            do {
                let summary = try backupManager.inspectBackup(data: data, password: nil)
                self.pendingRestoreData = data
                self.pendingRestoreSummary = summary
                self.showRestoreConfirmation = true
            } catch BackupCrypto.CryptoError.passwordRequired {
                self.pendingRestoreData = data
                self.showPasswordPrompt = true
            }
        } catch {
            app.showToast("Could not read file: \(error.localizedDescription)", isError: true)
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: date)
    }
}

// MARK: - Restore Confirmation Sheet

struct RestoreConfirmationSheet: View {
    @EnvironmentObject var app: AppState
    let summary: BackupSummary
    let data: Data
    let password: String?
    let onDismiss: () -> Void

    @State private var isRestoring = false

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(STT.cyan)
                    Text("Restore Backup Vault")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                }
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc500)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("This backup was created on \(summary.formattedDate) from '\(summary.deviceName)' (v\(summary.appVersion)).")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                VStack(spacing: 8) {
                    summaryItem(icon: "server.rack", title: "Saved Servers", desc: "\(summary.serverCount) host(s): \(summary.serverNames.prefix(3).joined(separator: ", "))\(summary.serverNames.count > 3 ? "..." : "")", tint: STT.cyan)
                    summaryItem(icon: "key.fill", title: "Credentials & Passwords", desc: "\(summary.totalKeychainAccounts) credentials to be stored into macOS Keychain", tint: STT.amber)
                    summaryItem(icon: "chevron.left.forwardslash.chevron.right", title: "Git Tokens", desc: "\(summary.gitTokenCount) token(s): \(summary.gitTokenNames.prefix(2).joined(separator: ", "))", tint: STT.violet)
                    summaryItem(icon: "sparkles", title: "Gemini AI API Key", desc: summary.hasGeminiKey ? "Saved and ready" : "Not in backup", tint: summary.hasGeminiKey ? STT.emerald : STT.zinc500)
                    summaryItem(icon: "point.3.connected.trianglepath.dotted", title: "SSH Tunnels", desc: "\(summary.tunnelCount) configured tunnels", tint: STT.cyan)
                    summaryItem(icon: "doc.text.fill", title: "SSH PEM Keys", desc: "\(summary.pemKeyCount) private key file(s) restored into ~/.ssh/serverctl_keys", tint: STT.emerald)
                }
                .padding(12)
                .background(STT.zinc900)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(STT.border, lineWidth: 1))
            }

            HStack {
                STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                    onDismiss()
                }
                Spacer()
                STTButton(
                    title: isRestoring ? "Restoring..." : "Confirm & Restore All Data",
                    symbol: "checkmark.circle.fill",
                    kind: .primary
                ) {
                    isRestoring = true
                    do {
                        _ = try BackupManager.shared.restoreBackup(from: data, password: password, app: app)
                        onDismiss()
                    } catch {
                        app.showToast("Restore failed: \(error.localizedDescription)", isError: true)
                        isRestoring = false
                    }
                }
                .disabled(isRestoring)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(STT.zinc950)
    }

    private func summaryItem(icon: String, title: String, desc: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(STT.zinc200)
                Text(desc)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
            }
            Spacer()
        }
    }
}

// MARK: - Password Prompt Sheet

struct PasswordPromptSheet: View {
    let onConfirm: (String) -> Void
    let onCancel: () -> Void

    @State private var password = ""
    @State private var showPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(STT.amber)
                Text("Password Required")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.zinc100)
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(STT.zinc500)
                }.buttonStyle(.plain)
            }

            Text("This backup vault is protected with a custom master password. Enter your password to decrypt and restore.")
                .font(.system(size: 12))
                .foregroundStyle(STT.zinc300)

            HStack {
                if showPassword {
                    TextField("Master Password", text: $password)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                } else {
                    SecureField("Master Password", text: $password)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                }
                Button { showPassword.toggle() } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                        .foregroundStyle(STT.zinc500)
                }.buttonStyle(.plain)
            }
            .padding(8)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

            HStack {
                STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) {
                    onCancel()
                }
                Spacer()
                STTButton(title: "Unlock & Inspect", symbol: "key.fill", kind: .primary) {
                    onConfirm(password)
                }
                .disabled(password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(STT.zinc950)
    }
}

// MARK: - Manual Google Auth Sheet

struct ManualGoogleAuthSheet: View {
    @Binding var clientId: String
    @Binding var clientSecret: String
    @Binding var token: String
    @Binding var email: String
    let onSaveCredentials: (String, String?) -> Void
    let onConnectToken: (String, String) -> Void
    let onCancel: () -> Void

    @State private var selectedTab: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "slider.horizontal.2.square")
                    .font(.system(size: 18))
                    .foregroundStyle(STT.cyan)
                Text("Google Drive Integration Setup")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.zinc100)
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(STT.zinc500)
                }.buttonStyle(.plain)
            }

            Picker("", selection: $selectedTab) {
                Text("Google Cloud OAuth Client ID").tag(0)
                Text("Direct Access Token").tag(1)
            }
            .pickerStyle(.segmented)

            if selectedTab == 0 {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Why do you need a Client ID?")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(STT.zinc200)
                        Text("Google requires an OAuth 2.0 Client ID to authorize apps with Google Drive. Error 401 'invalid_client' happens when using a placeholder ID. You can create a free Client ID in 2 minutes:")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc400)
                            .lineSpacing(2)
                    }

                    // Instructions Box
                    VStack(alignment: .leading, spacing: 4) {
                        instructionRow(num: "1", text: "Open Google Cloud Console (APIs & Services → Credentials).")
                        instructionRow(num: "2", text: "Click '+ Create Credentials' → select 'OAuth client ID'.")
                        instructionRow(num: "3", text: "Choose Application type: 'Desktop app' (name it 'OpsDeck').")
                        instructionRow(num: "4", text: "Ensure 'Google Drive API' is enabled in APIs & Services → Library.")
                        instructionRow(num: "5", text: "Copy your Client ID (ends with .apps.googleusercontent.com) and paste below.")
                    }
                    .padding(10)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))

                    HStack {
                        STTButton(title: "Open Google Cloud Console", symbol: "arrow.up.right", kind: .ghost) {
                            if let url = URL(string: "https://console.cloud.google.com/apis/credentials") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("OAuth Client ID *")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        TextField("e.g. 123456789-abcdef.apps.googleusercontent.com", text: $clientId)
                            .textFieldStyle(.plain)
                            .font(STT.monoXs)
                            .padding(8)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Client Secret (Optional)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        SecureField("Optional Client Secret (leave empty for public PKCE clients)", text: $clientSecret)
                            .textFieldStyle(.plain)
                            .font(STT.monoXs)
                            .padding(8)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }

                    HStack {
                        STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) { onCancel() }
                        Spacer()
                        STTButton(title: "Save & Sign In", symbol: "arrow.right", kind: .primary) {
                            onSaveCredentials(clientId, clientSecret.isEmpty ? nil : clientSecret)
                        }
                        .disabled(clientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("If you already generated an OAuth access token (or service token), paste it here for instant connection:")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc300)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Access Token *")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        TextField("ya29.a0A...", text: $token)
                            .textFieldStyle(.plain)
                            .font(STT.monoXs)
                            .padding(8)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Google Account Email *")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                        TextField("e.g. user@gmail.com", text: $email)
                            .textFieldStyle(.plain)
                            .font(STT.monoXs)
                            .padding(8)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                    }

                    HStack {
                        STTButton(title: "Cancel", symbol: "xmark", kind: .ghost) { onCancel() }
                        Spacer()
                        STTButton(title: "Connect Token", symbol: "checkmark", kind: .primary) {
                            onConnectToken(token, email)
                        }
                        .disabled(token.isEmpty || email.isEmpty)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(STT.zinc950)
    }

    private func instructionRow(num: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(STT.cyan)
                .frame(width: 14, height: 14)
                .background(STT.cyan.opacity(0.15))
                .clipShape(Circle())
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc300)
        }
    }
}

// MARK: - Backup & Restore Full Sheet (Accessible from ConnectView & Menu)

struct BackupRestoreSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    init() {}

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.icloud.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(app.accent)
                    Text("Disaster Recovery: Backup & Restore")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(STT.zinc100)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(STT.zinc500)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(STT.zinc900)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(STT.border), alignment: .bottom)

            // Content
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    BackupView()
                        .environmentObject(app)
                }
                .padding(24)
            }
        }
        .frame(width: 820, height: 680)
        .background(STT.zinc950)
    }
}

