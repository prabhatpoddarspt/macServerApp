import Foundation
import CryptoKit
import Security
import AppKit
import UniformTypeIdentifiers

// MARK: - Backup Models

struct BackupPEMFile: Codable {
    var filename: String
    var originalPath: String
    var content: String

    init(filename: String, originalPath: String, content: String) {
        self.filename = filename
        self.originalPath = originalPath
        self.content = content
    }
}

struct BackupServerItem: Codable {
    var server: SavedServer
    var sshPassword: String?
    var sudoPassword: String?
    var pemKeyFilename: String?
    var pemKeyContent: String?

    init(server: SavedServer, sshPassword: String? = nil, sudoPassword: String? = nil, pemKeyFilename: String? = nil, pemKeyContent: String? = nil) {
        self.server = server
        self.sshPassword = sshPassword
        self.sudoPassword = sudoPassword
        self.pemKeyFilename = pemKeyFilename
        self.pemKeyContent = pemKeyContent
    }
}

struct BackupPreferences: Codable {
    var projectsRoot: String
    var terminalFontSize: Double
    var refreshInterval: Int
    var defaultShell: String
    var autoScrollTerminal: Bool
    var host: String
    var port: String
    var username: String
    var serverName: String
    var authMethod: String
    var keyPath: String
    var useSudo: Bool

    init(
        projectsRoot: String = "/var/www",
        terminalFontSize: Double = 13.0,
        refreshInterval: Int = 5,
        defaultShell: String = "/bin/bash",
        autoScrollTerminal: Bool = true,
        host: String = "",
        port: String = "22",
        username: String = "",
        serverName: String = "",
        authMethod: String = "password",
        keyPath: String = "",
        useSudo: Bool = false
    ) {
        self.projectsRoot = projectsRoot
        self.terminalFontSize = terminalFontSize
        self.refreshInterval = refreshInterval
        self.defaultShell = defaultShell
        self.autoScrollTerminal = autoScrollTerminal
        self.host = host
        self.port = port
        self.username = username
        self.serverName = serverName
        self.authMethod = authMethod
        self.keyPath = keyPath
        self.useSudo = useSudo
    }
}

struct BackupPayload: Codable {
    var version: Int = 2
    var createdAt: Date
    var appVersion: String
    var deviceName: String
    var isPasswordProtected: Bool
    var servers: [BackupServerItem]
    var keychainItems: [String: String]
    var gitTokens: [GitToken]
    var geminiApiKey: String?
    var tunnels: [SSHTunnel]
    var mongoCredentials: [String: MongoSavedCredentials]
    var valkeyPasswords: [String: String]
    var userDefaultsItems: [String: String]
    var pemFiles: [BackupPEMFile]
    var preferences: BackupPreferences

    init(
        version: Int = 2,
        createdAt: Date = Date(),
        appVersion: String = "1.2.0",
        deviceName: String = Host.current().localizedName ?? "Mac",
        isPasswordProtected: Bool = false,
        servers: [BackupServerItem] = [],
        keychainItems: [String: String] = [:],
        gitTokens: [GitToken] = [],
        geminiApiKey: String? = nil,
        tunnels: [SSHTunnel] = [],
        mongoCredentials: [String: MongoSavedCredentials] = [:],
        valkeyPasswords: [String: String] = [:],
        userDefaultsItems: [String: String] = [:],
        pemFiles: [BackupPEMFile] = [],
        preferences: BackupPreferences = BackupPreferences()
    ) {
        self.version = version
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.deviceName = deviceName
        self.isPasswordProtected = isPasswordProtected
        self.servers = servers
        self.keychainItems = keychainItems
        self.gitTokens = gitTokens
        self.geminiApiKey = geminiApiKey
        self.tunnels = tunnels
        self.mongoCredentials = mongoCredentials
        self.valkeyPasswords = valkeyPasswords
        self.userDefaultsItems = userDefaultsItems
        self.pemFiles = pemFiles
        self.preferences = preferences
    }
}

struct BackupSummary: Identifiable, Equatable {
    var id: String { createdAt.description }
    var createdAt: Date
    var deviceName: String
    var appVersion: String
    var isPasswordProtected: Bool
    var serverCount: Int
    var serverNames: [String]
    var gitTokenCount: Int
    var gitTokenNames: [String]
    var hasGeminiKey: Bool
    var tunnelCount: Int
    var pemKeyCount: Int
    var databaseCredCount: Int
    var totalKeychainAccounts: Int
    var fileSizeBytes: Int

    var formattedDate: String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: createdAt)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSizeBytes), countStyle: .file)
    }
}

struct LocalCloudLocation: Identifiable, Hashable {
    var id: String { folderURL.path }
    var name: String
    var icon: String
    var folderURL: URL
    var isGoogleDrive: Bool
    var isICloud: Bool

    var exists: Bool {
        FileManager.default.fileExists(atPath: folderURL.path)
    }
}

struct LocalBackupFile: Identifiable, Hashable {
    var id: String { fileURL.path }
    var name: String
    var fileURL: URL
    var fileSizeBytes: Int64
    var createdAt: Date
    var summaryText: String

    var formattedDate: String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: createdAt)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

// MARK: - Cryptographic Vault (AES-GCM 256 + HKDF-SHA256)

enum BackupCrypto {
    private static let magicHeader = "STTVAULT2".data(using: .utf8)!
    private static let saltLength = 16
    private static let defaultSecret = "serverctl_opsdeck_secure_vault_v2_bundle".data(using: .utf8)!

    enum CryptoError: LocalizedError {
        case invalidHeader
        case payloadTooShort
        case authenticationFailure
        case passwordRequired
        case decodingFailed

        var errorDescription: String? {
            switch self {
            case .invalidHeader:
                return "The backup file format is invalid or corrupted (missing STT header)."
            case .payloadTooShort:
                return "Backup file is incomplete or truncated."
            case .authenticationFailure:
                return "Decryption failed. Incorrect password or modified vault contents."
            case .passwordRequired:
                return "This backup vault is password-protected. Please enter your password."
            case .decodingFailed:
                return "Failed to parse decrypted backup payload."
            }
        }
    }

    static func seal(data: Data, password: String?) throws -> Data {
        var salt = Data(count: saltLength)
        let status = salt.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, saltLength, $0.baseAddress!)
        }
        if status != errSecSuccess {
            // Fallback random generation
            salt = (0..<saltLength).reduce(into: Data()) { d, _ in d.append(UInt8.random(in: 0...255)) }
        }

        let keyMaterial: Data
        if let password = password?.trimmingCharacters(in: .whitespacesAndNewlines), !password.isEmpty {
            keyMaterial = password.data(using: .utf8)!
        } else {
            keyMaterial = defaultSecret
        }

        let symmetricKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: keyMaterial),
            salt: salt,
            outputByteCount: 32
        )

        let sealed = try AES.GCM.seal(data, using: symmetricKey)
        guard let combined = sealed.combined else {
            throw CryptoError.decodingFailed
        }

        var result = Data()
        result.append(magicHeader)
        result.append(salt)
        result.append(combined)
        return result
    }

    static func open(data: Data, password: String?) throws -> Data {
        guard data.count > magicHeader.count + saltLength + 28 else {
            throw CryptoError.payloadTooShort
        }

        let header = data.prefix(magicHeader.count)
        guard header == magicHeader else {
            throw CryptoError.invalidHeader
        }

        let saltStart = magicHeader.count
        let saltEnd = saltStart + saltLength
        let salt = data.subdata(in: saltStart..<saltEnd)
        let combined = data.subdata(in: saltEnd..<data.count)

        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(combined: combined)
        } catch {
            throw CryptoError.payloadTooShort
        }

        // 1. Try provided password if available
        if let password = password?.trimmingCharacters(in: .whitespacesAndNewlines), !password.isEmpty {
            let key = HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: password.data(using: .utf8)!),
                salt: salt,
                outputByteCount: 32
            )
            do {
                return try AES.GCM.open(sealedBox, using: key)
            } catch {
                throw CryptoError.authenticationFailure
            }
        }

        // 2. Try default internal secret
        let defaultKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: defaultSecret),
            salt: salt,
            outputByteCount: 32
        )

        do {
            return try AES.GCM.open(sealedBox, using: defaultKey)
        } catch {
            // Decryption with default key failed -> password required
            throw CryptoError.passwordRequired
        }
    }
}

// MARK: - Backup Manager

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    @Published var detectedLocations: [LocalCloudLocation] = []
    @Published var selectedLocation: LocalCloudLocation? = nil
    @Published var folderBackups: [LocalBackupFile] = []
    @Published var isProcessing: Bool = false
    @Published var statusMessage: String? = nil
    @Published var lastBackupDate: Date? = nil
    @Published var lastBackupSummary: String? = nil

    private let autoBackupEnabledKey = "stt.autoBackupEnabled"
    private let autoBackupFolderKey = "stt.autoBackupFolder"
    private let lastBackupDateKey = "stt.lastBackupDate"
    private let lastBackupSummaryKey = "stt.lastBackupSummary"

    var autoBackupEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: autoBackupEnabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: autoBackupEnabledKey)
            objectWillChange.send()
        }
    }

    var autoBackupFolder: String? {
        get { UserDefaults.standard.string(forKey: autoBackupFolderKey) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: autoBackupFolderKey)
            } else {
                UserDefaults.standard.removeObject(forKey: autoBackupFolderKey)
            }
            objectWillChange.send()
        }
    }

    private init() {
        if let ts = UserDefaults.standard.object(forKey: lastBackupDateKey) as? Date {
            self.lastBackupDate = ts
        }
        self.lastBackupSummary = UserDefaults.standard.string(forKey: lastBackupSummaryKey)
        scanLocalCloudLocations()
    }

    // MARK: - Local Cloud Folder Detection

    func scanLocalCloudLocations() {
        var locations: [LocalCloudLocation] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // 1. Google Drive for Desktop in ~/Library/CloudStorage/
        let cloudStorage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: cloudStorage, includingPropertiesForKeys: nil) {
            for entry in entries {
                let name = entry.lastPathComponent
                if name.hasPrefix("GoogleDrive-") || name.localizedCaseInsensitiveContains("Google Drive") {
                    let userPart = name.replacingOccurrences(of: "GoogleDrive-", with: "")
                    let myDrive = entry.appendingPathComponent("My Drive", isDirectory: true)
                    let target = fm.fileExists(atPath: myDrive.path) ? myDrive : entry
                    locations.append(
                        LocalCloudLocation(
                            name: "Google Drive (\(userPart.isEmpty ? "Desktop" : userPart))",
                            icon: "externaldrive.badge.icloud",
                            folderURL: target,
                            isGoogleDrive: true,
                            isICloud: false
                        )
                    )
                }
            }
        }

        // 2. Direct ~/Google Drive folder
        let directGDrive = home.appendingPathComponent("Google Drive", isDirectory: true)
        if fm.fileExists(atPath: directGDrive.path) {
            let myDrive = directGDrive.appendingPathComponent("My Drive", isDirectory: true)
            let target = fm.fileExists(atPath: myDrive.path) ? myDrive : directGDrive
            if !locations.contains(where: { $0.folderURL.path == target.path }) {
                locations.append(
                    LocalCloudLocation(
                        name: "Google Drive (Local Folder)",
                        icon: "externaldrive.badge.icloud",
                        folderURL: target,
                        isGoogleDrive: true,
                        isICloud: false
                    )
                )
            }
        }

        // 3. iCloud Drive
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if fm.fileExists(atPath: iCloud.path) {
            locations.append(
                LocalCloudLocation(
                    name: "iCloud Drive",
                    icon: "icloud.fill",
                    folderURL: iCloud,
                    isGoogleDrive: false,
                    isICloud: true
                )
            )
        }

        self.detectedLocations = locations

        // Select previously saved auto backup location or first Google Drive location
        if let savedPath = autoBackupFolder,
           let loc = locations.first(where: { $0.folderURL.path == savedPath }) {
            self.selectedLocation = loc
            refreshFolderBackups(folderURL: loc.folderURL)
        } else if let firstGDrive = locations.first(where: { $0.isGoogleDrive }) {
            self.selectedLocation = firstGDrive
            refreshFolderBackups(folderURL: firstGDrive.folderURL)
        } else if let first = locations.first {
            self.selectedLocation = first
            refreshFolderBackups(folderURL: first.folderURL)
        }
    }

    func refreshFolderBackups(folderURL: URL) {
        let fm = FileManager.default
        let backupSubdir = folderURL.appendingPathComponent("ServerCTL Backups", isDirectory: true)
        guard fm.fileExists(atPath: backupSubdir.path) else {
            self.folderBackups = []
            return
        }

        guard let items = try? fm.contentsOfDirectory(at: backupSubdir, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey]) else {
            self.folderBackups = []
            return
        }

        var files: [LocalBackupFile] = []
        for file in items where file.pathExtension == "vault" || file.pathExtension == "serverctl-backup" {
            let res = try? file.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
            let size = Int64(res?.fileSize ?? 0)
            let date = res?.contentModificationDate ?? res?.creationDate ?? Date()

            var summary = "Encrypted Vault Archive"
            if let data = try? Data(contentsOf: file, options: .mappedIfSafe),
               let sum = try? inspectBackup(data: data, password: nil) {
                summary = "\(sum.serverCount) servers · \(sum.gitTokenCount) Git tokens · \(sum.tunnelCount) tunnels"
            }

            files.append(
                LocalBackupFile(
                    name: file.lastPathComponent,
                    fileURL: file,
                    fileSizeBytes: size,
                    createdAt: date,
                    summaryText: summary
                )
            )
        }

        self.folderBackups = files.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Backup Creation & Export

    func createBackup(password: String?) throws -> (data: Data, summary: BackupSummary) {
        let hasPassword = !(password?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        // 1. Gather Saved Servers
        let servers = ServerStore.load()
        var serverItems: [BackupServerItem] = []
        var pemFiles: [BackupPEMFile] = []

        for server in servers {
            let sshPass = Keychain.password(account: server.account)
            let sudoPass = Keychain.password(account: "sudo:\(server.account)")
            var pemFilename: String? = nil
            var pemContent: String? = nil

            if server.authMethod == .pemKey, let kp = server.keyPath, !kp.isEmpty {
                let expanded = NSString(string: kp).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded)
                if let content = try? String(contentsOf: url, encoding: .utf8), !content.isEmpty {
                    pemFilename = url.lastPathComponent
                    pemContent = content
                    if !pemFiles.contains(where: { $0.filename == url.lastPathComponent }) {
                        pemFiles.append(BackupPEMFile(filename: url.lastPathComponent, originalPath: kp, content: content))
                    }
                }
            }

            serverItems.append(
                BackupServerItem(
                    server: server,
                    sshPassword: sshPass,
                    sudoPassword: sudoPass,
                    pemKeyFilename: pemFilename,
                    pemKeyContent: pemContent
                )
            )
        }

        // 2. Gather All Keychain Items for dev.spacetotech.serverctl
        let keychainDict = Keychain.allCredentials()

        // 3. Gather Git Tokens
        var tokens: [GitToken] = []
        if let metaData = UserDefaults.standard.data(forKey: AppState.gitTokensMetaKey),
           let metas = try? JSONDecoder().decode([GitTokenMeta].self, from: metaData) {
            for m in metas {
                let secret = Keychain.password(account: "github-token-\(m.id)") ?? ""
                tokens.append(GitToken(id: m.id, name: m.name, token: secret, isDefault: m.isDefault, createdAt: m.createdAt))
            }
        }
        if tokens.isEmpty, let leg = Keychain.password(account: AppState.githubKeychainAccount), !leg.isEmpty {
            tokens.append(GitToken(name: "Default Token", token: leg, isDefault: true))
        }

        // 4. Gemini Key
        let geminiKey = Keychain.password(account: AppState.geminiKeychainAccount)

        // 5. Tunnels
        var tunnels: [SSHTunnel] = []
        if let tData = UserDefaults.standard.data(forKey: SSHTunnelManager.storageKey),
           let list = try? JSONDecoder().decode([SSHTunnel].self, from: tData) {
            tunnels = list
        }

        // 6. Database Passwords
        var mongoCreds: [String: MongoSavedCredentials] = [:]
        var valkeyPass: [String: String] = [:]
        var sttDefaults: [String: String] = [:]

        for (k, v) in UserDefaults.standard.dictionaryRepresentation() {
            if k.hasPrefix("mongo_creds_"), let data = v as? Data,
               let cred = try? JSONDecoder().decode(MongoSavedCredentials.self, from: data) {
                mongoCreds[k] = cred
            } else if k.hasPrefix("valkey_pass_"), let s = v as? String {
                valkeyPass[k] = s
            } else if k.hasPrefix("stt.") {
                if let s = v as? String { sttDefaults[k] = s }
                else if let b = v as? Bool { sttDefaults[k] = b ? "true" : "false" }
                else if let i = v as? Int { sttDefaults[k] = "\(i)" }
                else if let d = v as? Double { sttDefaults[k] = "\(d)" }
            }
        }

        // 7. Preferences
        let prefs = BackupPreferences(
            projectsRoot: UserDefaults.standard.string(forKey: "stt.projectsRoot") ?? "/var/www",
            terminalFontSize: UserDefaults.standard.double(forKey: "stt.terminalFontSize") == 0 ? 13.0 : UserDefaults.standard.double(forKey: "stt.terminalFontSize"),
            refreshInterval: UserDefaults.standard.integer(forKey: "stt.refreshInterval") == 0 ? 5 : UserDefaults.standard.integer(forKey: "stt.refreshInterval"),
            defaultShell: UserDefaults.standard.string(forKey: "stt.defaultShell") ?? "/bin/bash",
            autoScrollTerminal: UserDefaults.standard.object(forKey: "stt.autoScrollTerminal") == nil ? true : UserDefaults.standard.bool(forKey: "stt.autoScrollTerminal"),
            host: UserDefaults.standard.string(forKey: "stt.host") ?? "",
            port: UserDefaults.standard.string(forKey: "stt.port") ?? "22",
            username: UserDefaults.standard.string(forKey: "stt.user") ?? "",
            serverName: UserDefaults.standard.string(forKey: "stt.serverName") ?? "",
            authMethod: UserDefaults.standard.string(forKey: "stt.authMethod") ?? "password",
            keyPath: UserDefaults.standard.string(forKey: "stt.keyPath") ?? "",
            useSudo: UserDefaults.standard.bool(forKey: "stt.sudo")
        )

        let payload = BackupPayload(
            version: 2,
            createdAt: Date(),
            appVersion: "1.2.0",
            deviceName: Host.current().localizedName ?? "Mac",
            isPasswordProtected: hasPassword,
            servers: serverItems,
            keychainItems: keychainDict,
            gitTokens: tokens,
            geminiApiKey: geminiKey,
            tunnels: tunnels,
            mongoCredentials: mongoCreds,
            valkeyPasswords: valkeyPass,
            userDefaultsItems: sttDefaults,
            pemFiles: pemFiles,
            preferences: prefs
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let jsonData = try encoder.encode(payload)

        // Seal with AES-GCM
        let encryptedData = try BackupCrypto.seal(data: jsonData, password: password)

        let summary = BackupSummary(
            createdAt: payload.createdAt,
            deviceName: payload.deviceName,
            appVersion: payload.appVersion,
            isPasswordProtected: hasPassword,
            serverCount: payload.servers.count,
            serverNames: payload.servers.map { $0.server.displayName },
            gitTokenCount: payload.gitTokens.count,
            gitTokenNames: payload.gitTokens.map { $0.name },
            hasGeminiKey: payload.geminiApiKey != nil && !(payload.geminiApiKey?.isEmpty ?? true),
            tunnelCount: payload.tunnels.count,
            pemKeyCount: payload.pemFiles.count,
            databaseCredCount: payload.mongoCredentials.count + payload.valkeyPasswords.count,
            totalKeychainAccounts: payload.keychainItems.count,
            fileSizeBytes: encryptedData.count
        )

        return (encryptedData, summary)
    }

    // MARK: - Inspect Backup (Extract Summary Without Restoring)

    func inspectBackup(data: Data, password: String?) throws -> BackupSummary {
        let decryptedData = try BackupCrypto.open(data: data, password: password)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(BackupPayload.self, from: decryptedData)

        return BackupSummary(
            createdAt: payload.createdAt,
            deviceName: payload.deviceName,
            appVersion: payload.appVersion,
            isPasswordProtected: payload.isPasswordProtected,
            serverCount: payload.servers.count,
            serverNames: payload.servers.map { $0.server.displayName },
            gitTokenCount: payload.gitTokens.count,
            gitTokenNames: payload.gitTokens.map { $0.name },
            hasGeminiKey: payload.geminiApiKey != nil && !(payload.geminiApiKey?.isEmpty ?? true),
            tunnelCount: payload.tunnels.count,
            pemKeyCount: payload.pemFiles.count,
            databaseCredCount: payload.mongoCredentials.count + payload.valkeyPasswords.count,
            totalKeychainAccounts: payload.keychainItems.count,
            fileSizeBytes: data.count
        )
    }

    // MARK: - Restore Execution

    func restoreBackup(from data: Data, password: String?, app: AppState?) throws -> BackupSummary {
        let decryptedData = try BackupCrypto.open(data: data, password: password)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(BackupPayload.self, from: decryptedData)

        // 1. Restore PEM key files on disk if needed
        let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/serverctl_keys", isDirectory: true)
        try? FileManager.default.createDirectory(at: sshDir, withIntermediateDirectories: true)

        var restoredKeyPaths: [String: String] = [:] // filename -> localPath
        for pem in payload.pemFiles {
            let fileURL = sshDir.appendingPathComponent(pem.filename)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                try? pem.content.write(to: fileURL, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            }
            restoredKeyPaths[pem.filename] = fileURL.path
        }

        // 2. Restore Saved Servers
        var serversToSave: [SavedServer] = []
        for item in payload.servers {
            var s = item.server
            // Check if keyPath needs updating to local restored key
            if s.authMethod == .pemKey, let kp = s.keyPath {
                let fname = URL(fileURLWithPath: kp).lastPathComponent
                if !FileManager.default.fileExists(atPath: NSString(string: kp).expandingTildeInPath),
                   let newPath = restoredKeyPaths[fname] {
                    s.keyPath = newPath
                }
            }
            serversToSave.append(s)

            // Passwords
            if let pass = item.sshPassword, !pass.isEmpty {
                Keychain.save(password: pass, account: s.account)
            }
            if let sudoPass = item.sudoPassword, !sudoPass.isEmpty {
                Keychain.save(password: sudoPass, account: "sudo:\(s.account)")
            }
        }
        ServerStore.save(serversToSave)

        // 3. Restore all Keychain items
        for (account, secret) in payload.keychainItems {
            Keychain.save(password: secret, account: account)
        }

        // 4. Restore Git Tokens
        if !payload.gitTokens.isEmpty {
            let metas = payload.gitTokens.map { GitTokenMeta(id: $0.id, name: $0.name, isDefault: $0.isDefault, createdAt: $0.createdAt) }
            if let data = try? JSONEncoder().encode(metas) {
                UserDefaults.standard.set(data, forKey: AppState.gitTokensMetaKey)
            }
            for token in payload.gitTokens {
                Keychain.save(password: token.token, account: "github-token-\(token.id)")
                if token.isDefault {
                    Keychain.save(password: token.token, account: AppState.githubKeychainAccount)
                }
            }
        }

        // 5. Restore Gemini AI API Key
        if let gKey = payload.geminiApiKey, !gKey.isEmpty {
            Keychain.save(password: gKey, account: AppState.geminiKeychainAccount)
        }

        // 6. Restore SSH Tunnels
        if !payload.tunnels.isEmpty {
            if let tData = try? JSONEncoder().encode(payload.tunnels) {
                UserDefaults.standard.set(tData, forKey: SSHTunnelManager.storageKey)
            }
        }

        // 7. Restore Database Credentials
        for (k, v) in payload.mongoCredentials {
            if let d = try? JSONEncoder().encode(v) {
                UserDefaults.standard.set(d, forKey: k)
            }
        }
        for (k, v) in payload.valkeyPasswords {
            UserDefaults.standard.set(v, forKey: k)
        }

        // 8. Restore UserDefaults Items
        for (k, v) in payload.userDefaultsItems {
            if v == "true" { UserDefaults.standard.set(true, forKey: k) }
            else if v == "false" { UserDefaults.standard.set(false, forKey: k) }
            else if let i = Int(v) { UserDefaults.standard.set(i, forKey: k) }
            else if let d = Double(v) { UserDefaults.standard.set(d, forKey: k) }
            else { UserDefaults.standard.set(v, forKey: k) }
        }

        // 9. Restore Preferences
        UserDefaults.standard.set(payload.preferences.projectsRoot, forKey: "stt.projectsRoot")
        UserDefaults.standard.set(payload.preferences.terminalFontSize, forKey: "stt.terminalFontSize")
        UserDefaults.standard.set(payload.preferences.refreshInterval, forKey: "stt.refreshInterval")
        UserDefaults.standard.set(payload.preferences.defaultShell, forKey: "stt.defaultShell")
        UserDefaults.standard.set(payload.preferences.autoScrollTerminal, forKey: "stt.autoScrollTerminal")
        if !payload.preferences.host.isEmpty {
            UserDefaults.standard.set(payload.preferences.host, forKey: "stt.host")
            UserDefaults.standard.set(payload.preferences.port, forKey: "stt.port")
            UserDefaults.standard.set(payload.preferences.username, forKey: "stt.user")
            UserDefaults.standard.set(payload.preferences.serverName, forKey: "stt.serverName")
            UserDefaults.standard.set(payload.preferences.authMethod, forKey: "stt.authMethod")
            UserDefaults.standard.set(payload.preferences.keyPath, forKey: "stt.keyPath")
            UserDefaults.standard.set(payload.preferences.useSudo, forKey: "stt.sudo")
        }

        // 10. Reload UI State in AppState if provided
        app?.reloadStateAfterRestore()

        let summary = BackupSummary(
            createdAt: payload.createdAt,
            deviceName: payload.deviceName,
            appVersion: payload.appVersion,
            isPasswordProtected: payload.isPasswordProtected,
            serverCount: payload.servers.count,
            serverNames: payload.servers.map { $0.server.displayName },
            gitTokenCount: payload.gitTokens.count,
            gitTokenNames: payload.gitTokens.map { $0.name },
            hasGeminiKey: payload.geminiApiKey != nil && !(payload.geminiApiKey?.isEmpty ?? true),
            tunnelCount: payload.tunnels.count,
            pemKeyCount: payload.pemFiles.count,
            databaseCredCount: payload.mongoCredentials.count + payload.valkeyPasswords.count,
            totalKeychainAccounts: payload.keychainItems.count,
            fileSizeBytes: data.count
        )

        return summary
    }

    // MARK: - Save to Cloud / Desktop Folder

    @discardableResult
    func saveBackupToFolder(folderURL: URL, password: String?) throws -> (fileURL: URL, summary: BackupSummary) {
        let (data, summary) = try createBackup(password: password)

        let targetDir = folderURL.appendingPathComponent("ServerCTL Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmmss"
        let timestamp = df.string(from: Date())
        let filename = "ServerCTL_Backup_\(timestamp).vault"
        let fileURL = targetDir.appendingPathComponent(filename)

        try data.write(to: fileURL, options: .atomic)

        // Rotate backups if more than 15
        rotateBackupsInFolder(targetDir, maxCount: 15)

        // Update state
        self.lastBackupDate = Date()
        self.lastBackupSummary = "\(summary.serverCount) servers, \(summary.gitTokenCount) Git tokens, \(summary.tunnelCount) tunnels"
        UserDefaults.standard.set(self.lastBackupDate, forKey: lastBackupDateKey)
        UserDefaults.standard.set(self.lastBackupSummary, forKey: lastBackupSummaryKey)

        refreshFolderBackups(folderURL: folderURL)
        return (fileURL, summary)
    }

    private func rotateBackupsInFolder(_ dir: URL, maxCount: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let vaultFiles = files.filter { $0.pathExtension == "vault" || $0.pathExtension == "serverctl-backup" }
        guard vaultFiles.count > maxCount else { return }

        let sorted = vaultFiles.sorted {
            let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
            return d1 < d2
        }

        let toDelete = sorted.prefix(vaultFiles.count - maxCount)
        for f in toDelete {
            try? fm.removeItem(at: f)
        }
    }

    func deleteLocalBackup(fileURL: URL) {
        try? FileManager.default.removeItem(at: fileURL)
        if let sel = selectedLocation {
            refreshFolderBackups(folderURL: sel.folderURL)
        }
    }

    // MARK: - Auto-Backup Trigger

    func triggerAutoBackupIfEnabled(app: AppState) {
        guard autoBackupEnabled else { return }
        guard let loc = selectedLocation ?? detectedLocations.first else { return }

        Task { @MainActor in
            do {
                _ = try self.saveBackupToFolder(folderURL: loc.folderURL, password: nil)
            } catch {
                // silent failure for background auto-backup
            }
        }
    }

    // MARK: - File Panels (Save / Open)

    func exportToFile(window: NSWindow?, password: String?, completion: @escaping (Result<URL, Error>) -> Void) {
        do {
            let (data, summary) = try createBackup(password: password)

            let panel = NSSavePanel()
            panel.title = "Export Encrypted ServerCTL Vault"
            panel.prompt = "Export"
            if let vaultType = UTType(filenameExtension: "vault") {
                panel.allowedContentTypes = [vaultType]
            }
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            panel.nameFieldStringValue = "ServerCTL_Backup_\(df.string(from: Date())).vault"

            let block = { (response: NSApplication.ModalResponse) in
                if response == .OK, let targetURL = panel.url {
                    do {
                        try data.write(to: targetURL, options: .atomic)
                        self.lastBackupDate = Date()
                        self.lastBackupSummary = "\(summary.serverCount) servers, \(summary.gitTokenCount) Git tokens"
                        UserDefaults.standard.set(self.lastBackupDate, forKey: self.lastBackupDateKey)
                        UserDefaults.standard.set(self.lastBackupSummary, forKey: self.lastBackupSummaryKey)
                        completion(.success(targetURL))
                    } catch {
                        completion(.failure(error))
                    }
                }
            }

            if let window {
                panel.beginSheetModal(for: window, completionHandler: block)
            } else {
                let res = panel.runModal()
                block(res)
            }
        } catch {
            completion(.failure(error))
        }
    }

    func importFromFile(window: NSWindow?, completion: @escaping (Result<(data: Data, summary: BackupSummary), Error>) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Select ServerCTL Backup Vault"
        panel.prompt = "Choose Vault"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        var types: [UTType] = []
        if let t1 = UTType(filenameExtension: "vault") { types.append(t1) }
        if let t2 = UTType(filenameExtension: "serverctl-backup") { types.append(t2) }
        types.append(.json)
        types.append(.data)
        panel.allowedContentTypes = types

        let block = { (response: NSApplication.ModalResponse) in
            if response == .OK, let url = panel.url {
                do {
                    let data = try Data(contentsOf: url)
                    let summary = try self.inspectBackup(data: data, password: nil)
                    completion(.success((data, summary)))
                } catch BackupCrypto.CryptoError.passwordRequired {
                    completion(.failure(BackupCrypto.CryptoError.passwordRequired))
                } catch {
                    completion(.failure(error))
                }
            }
        }

        if let window {
            panel.beginSheetModal(for: window, completionHandler: block)
        } else {
            let res = panel.runModal()
            block(res)
        }
    }
}

