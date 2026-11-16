import Foundation
import Network
import AppKit
import CryptoKit
import Security

enum BackupFrequency: String, CaseIterable, Identifiable, Codable {
    case hourly = "Hourly"
    case daily = "Daily"
    case weekly = "Weekly"

    var id: String { rawValue }

    var intervalSeconds: TimeInterval {
        switch self {
        case .hourly: return 3600
        case .daily: return 86400
        case .weekly: return 604800
        }
    }

    var subtitle: String {
        switch self {
        case .hourly: return "Every hour"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        }
    }
}

struct GoogleDriveBackupFile: Identifiable, Hashable {
    var id: String
    var name: String
    var sizeBytes: Int64
    var createdAt: Date
    var summaryText: String

    var formattedDate: String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: createdAt)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

@MainActor
final class GoogleDriveService: ObservableObject {
    static let shared = GoogleDriveService()

    @Published var isConnected: Bool = false
    @Published var userEmail: String? = nil
    @Published var userName: String? = nil
    @Published var userAvatarURL: URL? = nil
    @Published var remoteBackups: [GoogleDriveBackupFile] = []
    @Published var isLoading: Bool = false
    @Published var isAuthenticating: Bool = false
    @Published var statusMessage: String? = nil
    @Published var customClientId: String = ""
    @Published var customClientSecret: String = ""

    @Published var backupFrequency: BackupFrequency = {
        if let raw = UserDefaults.standard.string(forKey: "stt.googleDriveBackupFrequency"),
           let freq = BackupFrequency(rawValue: raw) {
            return freq
        }
        return .daily
    }() {
        didSet {
            UserDefaults.standard.set(backupFrequency.rawValue, forKey: "stt.googleDriveBackupFrequency")
        }
    }

    var lastSyncDate: Date? {
        UserDefaults.standard.object(forKey: "stt.lastDriveSyncDate") as? Date
    }

    // Keychain account keys
    private static let tokenAccount = "google-drive-access-token"
    private static let refreshAccount = "google-drive-refresh-token"
    private static let emailAccount = "google-drive-user-email"
    private static let nameAccount = "google-drive-user-name"
    private static let clientSecretAccount = "google-drive-client-secret"
    private static let clientIdKey = "stt.googleDriveClientId"
    private static let folderName = "OpsDeck Server Backups"

    // Built-in Google OAuth Desktop Client Credentials provided for seamless sign-in:
    static let defaultClientId = "267136559909-svak8mb25gnquas5vd5653e9ulcvsmri.apps.googleusercontent.com"
    static let defaultClientSecret = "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"

    private var activeListener: NWListener? = nil
    private var cachedFolderId: String? = nil
    private var activeRedirectURI: String? = nil

    private static func loadEnvFile() {
        let candidates = [
            FileManager.default.currentDirectoryPath + "/.env",
            Bundle.main.bundlePath + "/.env",
            Bundle.main.resourcePath.map { $0 + "/.env" },
            FileManager.default.homeDirectoryForCurrentUser.path + "/.opsdeck.env"
        ].compactMap { $0 }

        for path in candidates {
            guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for line in content.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let eqIdx = trimmed.firstIndex(of: "=") else { continue }
                let key = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                let val = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if getenv(key) == nil {
                    setenv(key, val, 1)
                }
            }
            break
        }
    }

    private init() {
        Self.loadEnvFile()
        self.customClientId = UserDefaults.standard.string(forKey: Self.clientIdKey) ?? ""
        self.customClientSecret = Keychain.password(account: Self.clientSecretAccount) ?? ""
        loadSavedCredentials()
        startScheduledSyncTimer()
    }

    var hasConfiguredClientId: Bool {
        return true
    }

    var activeClientId: String {
        let trimmed = customClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let env = ProcessInfo.processInfo.environment["GOOGLE_CLIENT_ID"], !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Self.defaultClientId
    }

    var activeClientSecret: String {
        let trimmed = customClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let env = ProcessInfo.processInfo.environment["GOOGLE_CLIENT_SECRET"], !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Self.defaultClientSecret
    }

    func saveCredentials(clientId: String, clientSecret: String? = nil) {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customClientId = trimmed
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.clientIdKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: Self.clientIdKey)
        }

        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines) {
            self.customClientSecret = secret
            if secret.isEmpty {
                Keychain.delete(account: Self.clientSecretAccount)
            } else {
                Keychain.save(password: secret, account: Self.clientSecretAccount)
            }
        }
    }

    func saveCustomClientId(_ id: String) {
        saveCredentials(clientId: id)
    }

    func loadSavedCredentials() {
        let isConnectedFlag = UserDefaults.standard.bool(forKey: "stt.googleDriveConnected")
        let savedEmail = UserDefaults.standard.string(forKey: "stt.googleDriveEmail") ?? Keychain.password(account: Self.emailAccount)
        let token = Keychain.password(account: Self.tokenAccount)
        let refreshToken = Keychain.password(account: Self.refreshAccount)

        if isConnectedFlag || token != nil || refreshToken != nil {
            self.isConnected = true
            self.userEmail = savedEmail ?? "Google Drive Account"
            self.userName = UserDefaults.standard.string(forKey: "stt.googleDriveName") ?? Keychain.password(account: Self.nameAccount) ?? self.userEmail
            Task {
                await self.refreshRemoteBackups()
            }
        }
    }

    private func startScheduledSyncTimer() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 600_000_000_000) // check every 10 minutes
                await self?.checkAndPerformScheduledSync()
            }
        }
    }

    func syncNow() async throws -> GoogleDriveBackupFile {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmmss"
        let timestamp = df.string(from: Date())
        let filename = "ServerCTL_Backup_\(timestamp).vault"

        let (data, summary) = try BackupManager.shared.createBackup(password: nil)
        let summaryText = "\(summary.serverCount) servers, \(summary.gitTokenCount) Git tokens, \(summary.tunnelCount) tunnels"

        let uploaded = try await uploadBackup(filename: filename, data: data, summaryText: summaryText)

        BackupManager.shared.lastBackupDate = Date()
        BackupManager.shared.lastBackupSummary = summaryText
        UserDefaults.standard.set(Date(), forKey: "stt.lastBackupDate")
        UserDefaults.standard.set(summaryText, forKey: "stt.lastBackupSummary")
        UserDefaults.standard.set(Date(), forKey: "stt.lastDriveSyncDate")

        return uploaded
    }

    func checkAndPerformScheduledSync() async {
        guard isConnected else { return }
        let now = Date()
        if let last = lastSyncDate {
            let elapsed = now.timeIntervalSince(last)
            guard elapsed >= backupFrequency.intervalSeconds else { return }
        }
        _ = try? await syncNow()
    }

    // MARK: - OAuth 2.0 PKCE Flow

    func startGoogleSignIn(clientId: String? = nil, clientSecret: String? = nil) async throws {
        if let cid = clientId, !cid.isEmpty {
            saveCredentials(clientId: cid, clientSecret: clientSecret)
        }

        guard hasConfiguredClientId else {
            throw NSError(domain: "GoogleDriveService", code: 400, userInfo: [NSLocalizedDescriptionKey: "Google Cloud Client ID is missing. Please configure your OAuth Client ID first."])
        }

        self.isAuthenticating = true
        self.statusMessage = "Starting local authentication listener..."

        // 1. Generate PKCE code verifier and challenge
        let verifier = generatePKCECodeVerifier()
        let challenge = generatePKCECodeChallenge(verifier: verifier)

        // 2. Start local HTTP loopback server on dynamic port
        let port = try await startLoopbackServer(verifier: verifier)
        let redirectURI = "http://127.0.0.1:\(port)/oauth2callback"
        self.activeRedirectURI = redirectURI

        // 3. Construct Google authorization URL
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: activeClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]

        guard let authURL = components.url else {
            self.isAuthenticating = false
            throw NSError(domain: "GoogleDriveService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid OAuth URL"])
        }

        self.statusMessage = "Opening browser for Google authorization..."
        NSWorkspace.shared.open(authURL)
    }

    private final class ResumeBox: @unchecked Sendable {
        var hasResumed = false
    }

    private func startLoopbackServer(verifier: String) async throws -> UInt16 {
        return try await withCheckedThrowingContinuation { continuation in
            do {
                let params = NWParameters.tcp
                let listener = try NWListener(using: params, on: .any)
                self.activeListener = listener

                let box = ResumeBox()

                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        if let port = listener.port?.rawValue, !box.hasResumed {
                            box.hasResumed = true
                            continuation.resume(returning: port)
                        }
                    case .failed(let err):
                        if !box.hasResumed {
                            box.hasResumed = true
                            continuation.resume(throwing: err)
                        }
                        Task { @MainActor in
                            self?.stopLoopbackServer()
                        }
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { [weak self] connection in
                    connection.start(queue: .main)
                    Task { @MainActor in
                        self?.handleIncomingCallback(connection: connection, verifier: verifier)
                    }
                }

                listener.start(queue: .main)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func handleIncomingCallback(connection: NWConnection, verifier: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, error in
            guard let self = self else { return }
            guard let data = data, let req = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            // Parse authorization code
            var authCode: String? = nil
            if let range = req.range(of: "code=") {
                let sub = req[range.upperBound...]
                if let end = sub.firstIndex(where: { $0 == "&" || $0 == " " || $0 == "\r" || $0 == "\n" }) {
                    let raw = String(sub[..<end])
                    authCode = raw.removingPercentEncoding ?? raw
                }
            }

            let htmlResponse = """
            HTTP/1.1 200 OK\r
            Content-Type: text/html; charset=UTF-8\r
            Connection: close\r
            \r
            <!DOCTYPE html>
            <html>
            <head>
              <meta charset="utf-8">
              <title>OpsDeck Connected</title>
              <style>
                body { background: #09090b; color: #f4f4f5; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
                .card { background: #18181b; padding: 40px 48px; border-radius: 14px; border: 1px solid #27272a; text-align: center; box-shadow: 0 20px 40px rgba(0,0,0,0.5); max-width: 440px; }
                .icon { font-size: 40px; margin-bottom: 12px; }
                h1 { color: #22d3ee; margin: 0 0 8px 0; font-size: 22px; font-weight: 700; }
                p { color: #a1a1aa; font-size: 14px; line-height: 1.5; margin: 0; }
              </style>
            </head>
            <body>
              <div class="card">
                <div class="icon">☁️</div>
                <h1>Google Drive Connected!</h1>
                <p>Authentication was successful. You can safely close this browser window and return to OpsDeck.</p>
              </div>
            </body>
            </html>
            """

            if let respData = htmlResponse.data(using: .utf8) {
                connection.send(content: respData, completion: .contentProcessed({ _ in
                    connection.cancel()
                }))
            } else {
                connection.cancel()
            }

            Task { @MainActor in
                defer { self.stopLoopbackServer() }
                guard let code = authCode, let redirectURI = self.activeRedirectURI else {
                    self.statusMessage = "Failed to extract authorization code from redirect"
                    self.isAuthenticating = false
                    return
                }

                do {
                    try await self.exchangeCodeForTokens(code: code, verifier: verifier, redirectURI: redirectURI)
                } catch {
                    self.statusMessage = "Authentication failed: \(error.localizedDescription)"
                    self.isAuthenticating = false
                }
            }
        }
    }

    private func stopLoopbackServer() {
        activeListener?.cancel()
        activeListener = nil
        activeRedirectURI = nil
    }

    // MARK: - Token Exchange & User Profile

    private func exchangeCodeForTokens(code: String, verifier: String, redirectURI: String) async throws {
        self.statusMessage = "Exchanging code for Google Drive tokens..."

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyParams: [String: String] = [
            "client_id": activeClientId,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        let secret = activeClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            bodyParams["client_secret"] = secret
        }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")

        let bodyString = bodyParams.compactMap { key, value in
            guard let encKey = key.addingPercentEncoding(withAllowedCharacters: allowed),
                  let encVal = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
                return nil
            }
            return "\(encKey)=\(encVal)"
        }.joined(separator: "&")

        req.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let errorText = String(data: data, encoding: .utf8) ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw NSError(domain: "GoogleDriveService", code: 2, userInfo: [NSLocalizedDescriptionKey: "Token exchange failed: \(errorText)"])
        }

        struct TokenResponse: Codable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Int?
        }

        let tokenObj = try JSONDecoder().decode(TokenResponse.self, from: data)
        Keychain.save(password: tokenObj.access_token, account: Self.tokenAccount)
        if let refresh = tokenObj.refresh_token {
            Keychain.save(password: refresh, account: Self.refreshAccount)
        }

        // Fetch User Info
        try await fetchUserInfo(token: tokenObj.access_token)

        self.isConnected = true
        UserDefaults.standard.set(true, forKey: "stt.googleDriveConnected")
        UserDefaults.standard.set(self.userEmail, forKey: "stt.googleDriveEmail")
        UserDefaults.standard.set(self.userName, forKey: "stt.googleDriveName")
        self.isAuthenticating = false
        self.statusMessage = "Connected as \(self.userEmail ?? "User")"

        await refreshRemoteBackups()
    }

    func connectWithManualToken(accessToken: String, userEmail: String) async throws {
        Keychain.save(password: accessToken, account: Self.tokenAccount)
        Keychain.save(password: userEmail, account: Self.emailAccount)
        UserDefaults.standard.set(true, forKey: "stt.googleDriveConnected")
        UserDefaults.standard.set(userEmail, forKey: "stt.googleDriveEmail")
        self.isConnected = true
        self.userEmail = userEmail
        self.userName = userEmail
        await refreshRemoteBackups()
    }

    private func fetchUserInfo(token: String) async throws {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, _) = try await URLSession.shared.data(for: req)
        struct UserInfo: Codable {
            let email: String?
            let name: String?
            let picture: String?
        }

        if let info = try? JSONDecoder().decode(UserInfo.self, from: data) {
            let email = info.email ?? "Google User"
            let name = info.name ?? email
            Keychain.save(password: email, account: Self.emailAccount)
            Keychain.save(password: name, account: Self.nameAccount)
            UserDefaults.standard.set(email, forKey: "stt.googleDriveEmail")
            UserDefaults.standard.set(name, forKey: "stt.googleDriveName")
            self.userEmail = email
            self.userName = name
            if let pic = info.picture, let u = URL(string: pic) {
                self.userAvatarURL = u
            }
        }
    }

    func refreshAccessToken() async throws -> String {
        guard let refreshToken = Keychain.password(account: Self.refreshAccount), !refreshToken.isEmpty else {
            throw NSError(domain: "GoogleDriveService", code: 401, userInfo: [NSLocalizedDescriptionKey: "No refresh token available. Please sign in again."])
        }

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyParams: [String: String] = [
            "client_id": activeClientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        let secret = activeClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            bodyParams["client_secret"] = secret
        }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let bodyString = bodyParams.compactMap { key, value in
            guard let encKey = key.addingPercentEncoding(withAllowedCharacters: allowed),
                  let encVal = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
                return nil
            }
            return "\(encKey)=\(encVal)"
        }.joined(separator: "&")

        req.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let errorText = String(data: data, encoding: .utf8) ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw NSError(domain: "GoogleDriveService", code: 401, userInfo: [NSLocalizedDescriptionKey: "Token refresh failed: \(errorText)"])
        }

        struct RefreshResponse: Codable {
            let access_token: String
            let expires_in: Int?
        }
        let tokenObj = try JSONDecoder().decode(RefreshResponse.self, from: data)
        Keychain.save(password: tokenObj.access_token, account: Self.tokenAccount)
        return tokenObj.access_token
    }

    private func validAccessToken() async throws -> String {
        guard let token = Keychain.password(account: Self.tokenAccount), !token.isEmpty else {
            if Keychain.password(account: Self.refreshAccount) != nil {
                return try await refreshAccessToken()
            }
            throw NSError(domain: "GoogleDriveService", code: 401, userInfo: [NSLocalizedDescriptionKey: "Not connected to Google Drive."])
        }
        return token
    }

    // MARK: - Drive API Operations

    private func parseGoogleError(data: Data, statusCode: Int) -> String {
        struct GoogleApiError: Codable {
            struct ErrorBody: Codable {
                let code: Int?
                let message: String?
                struct Detail: Codable {
                    let message: String?
                    let reason: String?
                }
                let errors: [Detail]?
            }
            let error: ErrorBody?
        }

        if let parsed = try? JSONDecoder().decode(GoogleApiError.self, from: data),
           let msg = parsed.error?.message, !msg.isEmpty {
            return msg
        }
        if let str = String(data: data, encoding: .utf8), !str.isEmpty {
            return str
        }
        return "HTTP \(statusCode)"
    }

    private func getOrCreateBackupFolder(token: String) async throws -> String {
        if let cached = cachedFolderId, !cached.isEmpty { return cached }

        // 1. Search for existing folder
        let query = "name = '\(Self.folderName)' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let searchURL = URL(string: "https://www.googleapis.com/drive/v3/files?q=\(encodedQuery)&fields=files(id,name)&spaces=drive")!

        var searchReq = URLRequest(url: searchURL)
        searchReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (searchData, searchResp) = try await URLSession.shared.data(for: searchReq)
        if let http = searchResp as? HTTPURLResponse {
            if http.statusCode == 401 && Keychain.password(account: Self.refreshAccount) != nil {
                let newToken = try await refreshAccessToken()
                return try await getOrCreateBackupFolder(token: newToken)
            }
            if !(200...299).contains(http.statusCode) {
                let errMsg = parseGoogleError(data: searchData, statusCode: http.statusCode)
                throw NSError(domain: "GoogleDriveService", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Drive search failed: \(errMsg)"])
            }
        }

        struct FolderSearch: Codable {
            struct FileItem: Codable {
                let id: String?
                let name: String?
            }
            let files: [FileItem]?
        }

        if let search = try? JSONDecoder().decode(FolderSearch.self, from: searchData),
           let firstId = search.files?.first?.id, !firstId.isEmpty {
            self.cachedFolderId = firstId
            return firstId
        }

        // 2. Create folder if not found
        let createURL = URL(string: "https://www.googleapis.com/drive/v3/files?fields=id,name")!
        var createReq = URLRequest(url: createURL)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let meta: [String: Any] = [
            "name": Self.folderName,
            "mimeType": "application/vnd.google-apps.folder"
        ]
        createReq.httpBody = try JSONSerialization.data(withJSONObject: meta)

        let (createData, createResp) = try await URLSession.shared.data(for: createReq)
        guard let http = createResp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (createResp as? HTTPURLResponse)?.statusCode ?? 0
            let errMsg = parseGoogleError(data: createData, statusCode: status)
            throw NSError(domain: "GoogleDriveService", code: status, userInfo: [NSLocalizedDescriptionKey: "Failed to create folder '\(Self.folderName)': \(errMsg)"])
        }

        struct FolderCreate: Codable {
            let id: String?
            let name: String?
        }

        let created = try? JSONDecoder().decode(FolderCreate.self, from: createData)
        if let folderId = created?.id, !folderId.isEmpty {
            self.cachedFolderId = folderId
            return folderId
        }

        throw NSError(domain: "GoogleDriveService", code: 3, userInfo: [NSLocalizedDescriptionKey: "Google Drive returned folder without an ID."])
    }

    func uploadBackup(filename: String, data: Data, summaryText: String) async throws -> GoogleDriveBackupFile {
        self.isLoading = true
        defer { self.isLoading = false }

        let token = try await validAccessToken()

        // Try getting or creating the folder, fall back to root if folder creation isn't allowed
        var parents: [String] = []
        if let folderId = try? await getOrCreateBackupFolder(token: token), !folderId.isEmpty {
            parents.append(folderId)
        }

        let boundary = "OpsDeckVault_\(UUID().uuidString)"
        let uploadURL = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name")!

        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        // Metadata Part
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)

        var metadata: [String: Any] = [
            "name": filename,
            "description": summaryText,
            "mimeType": "application/octet-stream"
        ]
        if !parents.isEmpty {
            metadata["parents"] = parents
        }

        body.append(try JSONSerialization.data(withJSONObject: metadata))
        body.append("\r\n".data(using: .utf8)!)

        // File Media Part
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        req.httpBody = body

        let (respData, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errMsg = parseGoogleError(data: respData, statusCode: status)
            throw NSError(domain: "GoogleDriveService", code: status, userInfo: [NSLocalizedDescriptionKey: "Upload to Google Drive failed (\(status)): \(errMsg)"])
        }

        struct UploadResponse: Codable {
            let id: String?
            let name: String?
        }

        let uploaded = try? JSONDecoder().decode(UploadResponse.self, from: respData)
        let fileId = uploaded?.id ?? UUID().uuidString
        let returnedName = uploaded?.name ?? filename

        await refreshRemoteBackups()

        return GoogleDriveBackupFile(
            id: fileId,
            name: returnedName,
            sizeBytes: Int64(data.count),
            createdAt: Date(),
            summaryText: summaryText
        )
    }

    func refreshRemoteBackups() async {
        guard isConnected else { return }
        self.isLoading = true
        defer { self.isLoading = false }

        do {
            let token = try await validAccessToken()
            let folderId = try? await getOrCreateBackupFolder(token: token)

            let query: String
            if let fid = folderId, !fid.isEmpty {
                query = "('\(fid)' in parents or name contains 'ServerCTL_Backup_') and trashed = false"
            } else {
                query = "name contains 'ServerCTL_Backup_' and trashed = false"
            }

            let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let listURL = URL(string: "https://www.googleapis.com/drive/v3/files?q=\(encodedQuery)&fields=files(id,name,size,createdTime,modifiedTime,description)&orderBy=createdTime%20desc")!

            var req = URLRequest(url: listURL)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let errMsg = parseGoogleError(data: data, statusCode: status)
                self.statusMessage = "Could not list remote backups: \(errMsg)"
                return
            }

            struct RemoteListResponse: Codable {
                struct RemoteItem: Codable {
                    let id: String?
                    let name: String?
                    let size: String?
                    let createdTime: String?
                    let description: String?
                }
                let files: [RemoteItem]?
            }

            let resp = try? JSONDecoder().decode(RemoteListResponse.self, from: data)
            let isoFormatter = ISO8601DateFormatter()

            self.remoteBackups = (resp?.files ?? []).compactMap { item in
                guard let id = item.id, !id.isEmpty else { return nil }
                let name = item.name ?? "Backup.vault"
                let sz = Int64(item.size ?? "0") ?? 0
                let date = item.createdTime.flatMap { isoFormatter.date(from: $0) } ?? Date()
                let desc = item.description ?? "Encrypted ServerCTL Backup"
                return GoogleDriveBackupFile(
                    id: id,
                    name: name,
                    sizeBytes: sz,
                    createdAt: date,
                    summaryText: desc
                )
            }
        } catch {
            self.statusMessage = "Could not list remote backups: \(error.localizedDescription)"
        }
    }

    func downloadBackup(fileId: String) async throws -> Data {
        self.isLoading = true
        defer { self.isLoading = false }

        let token = try await validAccessToken()
        let downloadURL = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?alt=media")!

        var req = URLRequest(url: downloadURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errMsg = parseGoogleError(data: data, statusCode: status)
            throw NSError(domain: "GoogleDriveService", code: status, userInfo: [NSLocalizedDescriptionKey: "Download failed (\(status)): \(errMsg)"])
        }

        return data
    }

    func deleteBackup(fileId: String) async throws {
        let token = try await validAccessToken()
        let deleteURL = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)")!

        var req = URLRequest(url: deleteURL)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errMsg = parseGoogleError(data: data, statusCode: status)
            throw NSError(domain: "GoogleDriveService", code: status, userInfo: [NSLocalizedDescriptionKey: "Delete failed (\(status)): \(errMsg)"])
        }

        await refreshRemoteBackups()
    }

    func disconnect() {
        Keychain.delete(account: Self.tokenAccount)
        Keychain.delete(account: Self.refreshAccount)
        Keychain.delete(account: Self.emailAccount)
        Keychain.delete(account: Self.nameAccount)
        UserDefaults.standard.removeObject(forKey: "stt.googleDriveConnected")
        UserDefaults.standard.removeObject(forKey: "stt.googleDriveEmail")
        UserDefaults.standard.removeObject(forKey: "stt.googleDriveName")
        self.isConnected = false
        self.userEmail = nil
        self.userName = nil
        self.remoteBackups = []
        self.cachedFolderId = nil
        self.statusMessage = "Disconnected from Google Drive."
    }

    // MARK: - PKCE Helpers

    private func generatePKCECodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private func generatePKCECodeChallenge(verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }
}

// MARK: - Data Extension for Base64URL

extension Data {
    func base64URLEncodedString() -> String {
        let base64 = self.base64EncodedString()
        return base64
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
