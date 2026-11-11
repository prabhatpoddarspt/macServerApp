import Foundation
import Network
import AppKit
import CryptoKit
import Security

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

    // Keychain account keys
    private static let tokenAccount = "google-drive-access-token"
    private static let refreshAccount = "google-drive-refresh-token"
    private static let emailAccount = "google-drive-user-email"
    private static let nameAccount = "google-drive-user-name"
    private static let clientSecretAccount = "google-drive-client-secret"
    private static let clientIdKey = "stt.googleDriveClientId"
    private static let folderName = "OpsDeck Server Backups"

    // Default OAuth desktop client ID (standard OAuth client for local desktop apps)
    // Users can override this with their own Google Cloud Client ID if desired
    static let defaultClientId = ""

    private var activeListener: NWListener? = nil
    private var cachedFolderId: String? = nil

    private init() {
        self.customClientId = UserDefaults.standard.string(forKey: Self.clientIdKey) ?? ""
        self.customClientSecret = Keychain.password(account: Self.clientSecretAccount) ?? ""
        loadSavedCredentials()
    }

    var hasConfiguredClientId: Bool {
        !customClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var activeClientId: String {
        customClientId.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func loadSavedCredentials() {
        if let email = Keychain.password(account: Self.emailAccount), !email.isEmpty,
           let token = Keychain.password(account: Self.tokenAccount), !token.isEmpty {
            self.isConnected = true
            self.userEmail = email
            self.userName = Keychain.password(account: Self.nameAccount) ?? email
            Task {
                await self.refreshRemoteBackups()
            }
        }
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
                    authCode = String(sub[..<end])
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
                self.stopLoopbackServer()
            }

            if let code = authCode {
                Task { @MainActor in
                    do {
                        let redirectURI = "http://127.0.0.1:\(self.activeListener?.port?.rawValue ?? 0)/oauth2callback"
                        try await self.exchangeCodeForTokens(code: code, verifier: verifier, redirectURI: redirectURI)
                    } catch {
                        self.statusMessage = "Authentication failed: \(error.localizedDescription)"
                        self.isAuthenticating = false
                    }
                }
            } else {
                Task { @MainActor in
                    self.statusMessage = "Failed to extract authorization code from redirect"
                    self.isAuthenticating = false
                }
            }
        }
    }

    private func stopLoopbackServer() {
        activeListener?.cancel()
        activeListener = nil
    }

    // MARK: - Token Exchange & User Profile

    private func exchangeCodeForTokens(code: String, verifier: String, redirectURI: String) async throws {
        self.statusMessage = "Exchanging code for Google Drive tokens..."

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyParams = [
            "client_id": activeClientId,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        let secret = customClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            bodyParams["client_secret"] = secret
        }

        req.httpBody = bodyParams.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)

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
        self.isAuthenticating = false
        self.statusMessage = "Connected as \(self.userEmail ?? "User")"

        await refreshRemoteBackups()
    }

    func connectWithManualToken(accessToken: String, userEmail: String) async throws {
        Keychain.save(password: accessToken, account: Self.tokenAccount)
        Keychain.save(password: userEmail, account: Self.emailAccount)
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
            self.userEmail = email
            self.userName = name
            if let pic = info.picture, let u = URL(string: pic) {
                self.userAvatarURL = u
            }
        }
    }

    private func validAccessToken() async throws -> String {
        guard let token = Keychain.password(account: Self.tokenAccount), !token.isEmpty else {
            throw NSError(domain: "GoogleDriveService", code: 401, userInfo: [NSLocalizedDescriptionKey: "Not connected to Google Drive."])
        }
        return token
    }

    // MARK: - Drive API Operations

    private func getOrCreateBackupFolder(token: String) async throws -> String {
        if let cached = cachedFolderId { return cached }

        // 1. Search for existing folder
        let query = "name = '\(Self.folderName)' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let searchURL = URL(string: "https://www.googleapis.com/drive/v3/files?q=\(encodedQuery)&fields=files(id,name)")!

        var req = URLRequest(url: searchURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, _) = try await URLSession.shared.data(for: req)
        struct FolderSearch: Codable {
            struct FileItem: Codable { let id: String; let name: String }
            let files: [FileItem]
        }

        if let search = try? JSONDecoder().decode(FolderSearch.self, from: data), let first = search.files.first {
            self.cachedFolderId = first.id
            return first.id
        }

        // 2. Create folder if not found
        let createURL = URL(string: "https://www.googleapis.com/drive/v3/files")!
        var createReq = URLRequest(url: createURL)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let meta: [String: Any] = [
            "name": Self.folderName,
            "mimeType": "application/vnd.google-apps.folder"
        ]
        createReq.httpBody = try JSONSerialization.data(withJSONObject: meta)

        let (createData, _) = try await URLSession.shared.data(for: createReq)
        struct FolderCreate: Codable { let id: String }
        let created = try JSONDecoder().decode(FolderCreate.self, from: createData)
        self.cachedFolderId = created.id
        return created.id
    }

    func uploadBackup(filename: String, data: Data, summaryText: String) async throws -> GoogleDriveBackupFile {
        self.isLoading = true
        defer { self.isLoading = false }

        let token = try await validAccessToken()
        let folderId = try await getOrCreateBackupFolder(token: token)

        let boundary = "OpsDeckVault_\(UUID().uuidString)"
        let uploadURL = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart")!

        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        // Metadata Part
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)
        let metadata: [String: Any] = [
            "name": filename,
            "parents": [folderId],
            "description": summaryText,
            "mimeType": "application/octet-stream"
        ]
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
            let errorText = String(data: respData, encoding: .utf8) ?? "Unknown upload error"
            throw NSError(domain: "GoogleDriveService", code: 3, userInfo: [NSLocalizedDescriptionKey: "Upload to Google Drive failed: \(errorText)"])
        }

        struct UploadResponse: Codable {
            let id: String
            let name: String
        }

        let uploaded = try JSONDecoder().decode(UploadResponse.self, from: respData)
        await refreshRemoteBackups()

        return GoogleDriveBackupFile(
            id: uploaded.id,
            name: uploaded.name,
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
            let folderId = try await getOrCreateBackupFolder(token: token)

            let query = "'\(folderId)' in parents and trashed = false"
            let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let listURL = URL(string: "https://www.googleapis.com/drive/v3/files?q=\(encodedQuery)&fields=files(id,name,size,createdTime,modifiedTime,description)&orderBy=createdTime%20desc")!

            var req = URLRequest(url: listURL)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, _) = try await URLSession.shared.data(for: req)
            struct RemoteListResponse: Codable {
                struct RemoteItem: Codable {
                    let id: String
                    let name: String
                    let size: String?
                    let createdTime: String?
                    let description: String?
                }
                let files: [RemoteItem]
            }

            let resp = try JSONDecoder().decode(RemoteListResponse.self, from: data)
            let isoFormatter = ISO8601DateFormatter()

            self.remoteBackups = resp.files.map { item in
                let sz = Int64(item.size ?? "0") ?? 0
                let date = item.createdTime.flatMap { isoFormatter.date(from: $0) } ?? Date()
                let desc = item.description ?? "Encrypted ServerCTL Backup"
                return GoogleDriveBackupFile(
                    id: item.id,
                    name: item.name,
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
            throw NSError(domain: "GoogleDriveService", code: 4, userInfo: [NSLocalizedDescriptionKey: "Download failed with HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
        }

        return data
    }

    func deleteBackup(fileId: String) async throws {
        let token = try await validAccessToken()
        let deleteURL = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)")!

        var req = URLRequest(url: deleteURL)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        _ = try await URLSession.shared.data(for: req)
        await refreshRemoteBackups()
    }

    func disconnect() {
        Keychain.delete(account: Self.tokenAccount)
        Keychain.delete(account: Self.refreshAccount)
        Keychain.delete(account: Self.emailAccount)
        Keychain.delete(account: Self.nameAccount)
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
