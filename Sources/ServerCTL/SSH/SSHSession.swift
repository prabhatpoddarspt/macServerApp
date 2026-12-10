import Foundation
import Darwin

enum SSHError: LocalizedError {
    case connectFailed(String)
    case notConnected
    case commandFailed(String, Int32)
    case timeout

    var errorDescription: String? {
        switch self {
        case .connectFailed(let m): return m
        case .notConnected: return "SSH is not connected"
        case .commandFailed(let m, let code):
            let trimmed = m.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "Remote command failed (exit \(code))" }
            return trimmed
        case .timeout: return "SSH command timed out"
        }
    }
}

final class SSHSession: @unchecked Sendable {
    private let lock = NSLock()
    private var controlPath: String?
    private var host = ""
    private var port = 22
    private var username = ""
    private var keyPath: String?
    private var passwordFile: URL?
    private var askPass: URL?
    private var useSudo = false
    private var sudoPassword = ""

    var isConnected: Bool {
        lock.lock(); defer { lock.unlock() }
        return controlPath != nil
    }

    var activeControlPath: String? {
        lock.lock(); defer { lock.unlock() }
        return controlPath
    }

    var sessionKeyPath: String? {
        lock.lock(); defer { lock.unlock() }
        return keyPath
    }

    var isSudo: Bool {
        lock.lock(); defer { lock.unlock() }
        return useSudo
    }

    var sshUser: String {
        lock.lock(); defer { lock.unlock() }
        return username
    }

    var target: String { "\(username)@\(host)" }

    func connect(
        host: String,
        port: Int,
        username: String,
        password: String,
        keyPath: String? = nil,
        useSudo: Bool = false,
        sudoPassword: String = ""
    ) async throws {
        disconnect()

        let socket = FileManager.default.temporaryDirectory
            .appendingPathComponent("sctl-\(UUID().uuidString.prefix(8)).sock")
        let ask = try Self.writeAskPass()
        var passFile: URL?
        var env = ProcessInfo.processInfo.environment
        env["DISPLAY"] = env["DISPLAY"] ?? ":0"

        var resolvedKeyPath: String?
        if let kp = keyPath?.trimmingCharacters(in: .whitespacesAndNewlines), !kp.isEmpty {
            let expanded = (kp as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), !isDir.boolValue else {
                throw SSHError.connectFailed("Private key file not found: \(kp)")
            }
            // Ensure permissions are strictly private (0600) so OpenSSH won't abort
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: expanded)
            resolvedKeyPath = expanded
        }

        if !password.isEmpty {
            let pf = FileManager.default.temporaryDirectory.appendingPathComponent("sctl-pw-\(UUID().uuidString.prefix(8))")
            try password.write(to: pf, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pf.path)
            passFile = pf
            env["SSH_ASKPASS"] = ask.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["SSH_ASKPASS_PASSWORD_FILE"] = pf.path
        }

        var args = optionArgs(controlPath: socket.path, master: true, port: port)
        if let key = resolvedKeyPath {
            args += [
                "-i", key,
                "-o", "IdentitiesOnly=yes"
            ]
        }
        args += [
            "-o", "ConnectTimeout=15",
            "-o", "NumberOfPasswordPrompts=1",
            "-o", "BatchMode=no",
            "-o", password.isEmpty
                ? "PreferredAuthentications=publickey,keyboard-interactive"
                : "PreferredAuthentications=publickey,password,keyboard-interactive",
            "\(username)@\(host)",
            "true"
        ]

        do {
            let result = try await ProcessRunner.run(
                "/usr/bin/ssh",
                arguments: args,
                environment: env,
                timeout: 25
            )
            if result.status != 0 {
                let msg = [result.stderr, result.stdout].joined(separator: "\n")
                throw SSHError.connectFailed(Self.cleanConnectError(msg, status: result.status))
            }
        } catch {
            try? FileManager.default.removeItem(at: socket)
            if let passFile { try? FileManager.default.removeItem(at: passFile) }
            throw error
        }

        if let passFile { try? FileManager.default.removeItem(at: passFile) }
        storeConnection(path: socket.path, host: host, port: port, username: username, keyPath: resolvedKeyPath, ask: ask)

        if useSudo {
            let pw = sudoPassword.isEmpty ? password : sudoPassword
            do {
                try await activateSudo(password: pw)
            } catch {
                disconnect()
                throw error
            }
        }
    }

    func disconnect() {
        lock.lock()
        let path = controlPath
        let host = self.host
        let port = self.port
        let user = username
        controlPath = nil
        keyPath = nil
        useSudo = false
        sudoPassword = ""
        lock.unlock()

        if let path {
            _ = try? ProcessRunner.runSync(
                "/usr/bin/ssh",
                arguments: [
                    "-o", "ControlPath=\(path)",
                    "-O", "exit",
                    "-p", "\(port)",
                    "\(user)@\(host)"
                ],
                timeout: 4
            )
            try? FileManager.default.removeItem(atPath: path)
        }
        if let askPass { try? FileManager.default.removeItem(at: askPass) }
        if let passwordFile { try? FileManager.default.removeItem(at: passwordFile) }
    }

    func isAlive() async -> Bool {
        let snap = snapshot()
        guard let path = snap.path else { return false }
        let result = try? await ProcessRunner.run(
            "/usr/bin/ssh",
            arguments: ["-o", "ControlPath=\(path)", "-O", "check", "-p", "\(snap.port)", "\(snap.user)@\(snap.host)"],
            timeout: 6
        )
        return result?.status == 0
    }

    func exec(_ command: String, timeout: TimeInterval = 30) async throws -> String {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }

        let remote = wrapRemote(command)
        var args = optionArgs(controlPath: path, master: false, port: port)
        args += ["-o", "ConnectTimeout=10", "-o", "BatchMode=yes", "\(user)@\(host)", remote]
        let result = try await ProcessRunner.run("/usr/bin/ssh", arguments: args, timeout: timeout)
        let output = [result.stdout, result.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if result.status != 0 {
            throw SSHError.commandFailed(output.isEmpty ? command : output, result.status)
        }
        return result.stdout
    }

    func execAllowFail(_ command: String, timeout: TimeInterval = 30) async -> (stdout: String, stderr: String, status: Int32) {
        do {
            let (path, host, port, user) = connection()
            guard let path else { return ("", "not connected", 1) }
            let remote = wrapRemote(command)
            var args = optionArgs(controlPath: path, master: false, port: port)
            args += ["-o", "ConnectTimeout=10", "-o", "BatchMode=yes", "\(user)@\(host)", remote]
            let result = try await ProcessRunner.run("/usr/bin/ssh", arguments: args, timeout: timeout)
            return (result.stdout, result.stderr, result.status)
        } catch {
            return ("", error.localizedDescription, 1)
        }
    }

    func startStream(
        _ command: String,
        onLine: @escaping @Sendable (String, Bool) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> SSHStream {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let remote = wrapRemote(command)
        var args = optionArgs(controlPath: path, master: false, port: port)
        args += ["-o", "ConnectTimeout=10", "-o", "BatchMode=yes", "\(user)@\(host)", remote]
        return try SSHStream(
            executable: "/usr/bin/ssh",
            arguments: args,
            onLine: onLine,
            onExit: onExit
        )
    }

    func forwardPort(argFlag: String, spec: String) async throws {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let args = [
            "-o", "ControlPath=\(path)",
            "-O", "forward",
            argFlag, spec,
            "-p", "\(port)",
            "\(user)@\(host)"
        ]
        let result = try await ProcessRunner.run("/usr/bin/ssh", arguments: args, timeout: 10)
        if result.status != 0 {
            let msg = [result.stderr, result.stdout].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            throw SSHError.commandFailed(msg.isEmpty ? "Failed to forward port" : msg, result.status)
        }
    }

    func cancelForwardPort(argFlag: String, spec: String) async throws {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let args = [
            "-o", "ControlPath=\(path)",
            "-O", "cancel",
            argFlag, spec,
            "-p", "\(port)",
            "\(user)@\(host)"
        ]
        let result = try await ProcessRunner.run("/usr/bin/ssh", arguments: args, timeout: 10)
        if result.status != 0 {
            let msg = [result.stderr, result.stdout].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            throw SSHError.commandFailed(msg.isEmpty ? "Failed to cancel forwarded port" : msg, result.status)
        }
    }

    func sshArgumentsForShell(workingDirectory: String? = nil) throws -> [String] {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        var args = [
            "-tt",
            "-o", "RequestTTY=force",
            "-o", "ControlMaster=no",
            "-o", "ControlPath=\(path)",
            "-o", "ControlPersist=yes",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "BatchMode=yes",
            "-p", "\(port)",
            "\(user)@\(host)"
        ]
        let dir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !dir.isEmpty {
            let safe = dir.replacingOccurrences(of: "'", with: "'\\''")
            if isSudo {
                let pw = sudoPassword
                let inner = "cd '\(safe)' 2>/dev/null || true; exec \"${SHELL:-/bin/bash}\" -i"
                let innerSafe = inner.replacingOccurrences(of: "'", with: "'\\''")
                if !pw.isEmpty {
                    let pwSafe = pw.replacingOccurrences(of: "'", with: "'\\''")
                    let remote = "echo '\(pwSafe)' | sudo -S -v 2>/dev/null; exec sudo -E /bin/bash -c '\(innerSafe)'"
                    args += [remote]
                } else {
                    let remote = "exec sudo -E /bin/bash -c '\(innerSafe)'"
                    args += [remote]
                }
            } else {
                let remote = "cd '\(safe)' 2>/dev/null || true; exec \"${SHELL:-/bin/bash}\" -i"
                args += [remote]
            }
        } else if isSudo {
            args += ["sudo", "-i"]
        }
        return args
    }

    func terminalSudoPassword() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard useSudo else { return nil }
        return sudoPassword.isEmpty ? nil : sudoPassword
    }

    private func storeConnection(path: String, host: String, port: Int, username: String, keyPath: String?, ask: URL) {
        lock.lock()
        self.controlPath = path
        self.host = host
        self.port = port
        self.username = username
        self.keyPath = keyPath
        self.askPass = ask
        self.passwordFile = nil
        lock.unlock()
    }

    private func snapshot() -> (path: String?, host: String, port: Int, user: String) {
        lock.lock(); defer { lock.unlock() }
        return (controlPath, host, port, username)
    }

    private func connection() -> (String?, String, Int, String) {
        let s = snapshot()
        return (s.path, s.host, s.port, s.user)
    }

    private func optionArgs(controlPath: String, master: Bool, port: Int) -> [String] {
        [
            "-o", master ? "ControlMaster=yes" : "ControlMaster=no",
            "-o", "ControlPath=\(controlPath)",
            "-o", "ControlPersist=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-p", "\(port)"
        ]
    }

    func execToFile(_ command: String, local: URL, timeout: TimeInterval = 180) async throws {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let remote = wrapRemote(command)
        var args = optionArgs(controlPath: path, master: false, port: port)
        args += ["-o", "ConnectTimeout=15", "-o", "BatchMode=yes", "\(user)@\(host)", remote]
        let result = try await ProcessRunner.run("/usr/bin/ssh", arguments: args, timeout: timeout, stdoutFile: local)
        if result.status != 0 {
            throw SSHError.commandFailed(result.stderr.isEmpty ? "Download failed" : result.stderr, result.status)
        }
    }

    func scpDownload(remotePath: String, local: URL) async throws {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let result = try await ProcessRunner.run(
            "/usr/bin/scp",
            arguments: [
                "-o", "ControlMaster=no",
                "-o", "ControlPath=\(path)",
                "-o", "BatchMode=yes",
                "-P", "\(port)",
                "\(user)@\(host):\(remotePath)",
                local.path
            ],
            timeout: 180
        )
        if result.status != 0 {
            throw SSHError.commandFailed(result.stderr.isEmpty ? "scp download failed" : result.stderr, result.status)
        }
    }

    func scpUpload(local: URL, remotePath: String) async throws {
        let (path, host, port, user) = connection()
        guard let path else { throw SSHError.notConnected }
        let result = try await ProcessRunner.run(
            "/usr/bin/scp",
            arguments: [
                "-o", "ControlMaster=no",
                "-o", "ControlPath=\(path)",
                "-o", "BatchMode=yes",
                "-P", "\(port)",
                local.path,
                "\(user)@\(host):\(remotePath)"
            ],
            timeout: 180
        )
        if result.status != 0 {
            throw SSHError.commandFailed(result.stderr.isEmpty ? "scp upload failed" : result.stderr, result.status)
        }
    }

    private func wrapRemote(_ command: String) -> String {
        let cmdB64 = Data(command.utf8).base64EncodedString()
        lock.lock()
        let sudo = useSudo
        let pw = sudoPassword
        lock.unlock()

        if !sudo {
            return "echo \(cmdB64) | base64 -d | bash"
        }
        if pw.isEmpty {
            return "echo \(cmdB64) | base64 -d | sudo -n bash"
        }
        let pwB64 = Data((pw + "\n").utf8).base64EncodedString()
        return "echo \(pwB64) | base64 -d | sudo -S -p '' bash -c 'echo \(cmdB64) | base64 -d | bash'"
    }

    private func activateSudo(password: String) async throws {
        setSudoState(enabled: true, password: password)

        let result = await execAllowFail("id -u; id -un", timeout: 20)
        let uid = result.stdout.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if result.status != 0 || uid != "0" {
            setSudoState(enabled: false, password: "")
            let raw = [result.stderr, result.stdout].joined(separator: "\n")
            throw SSHError.connectFailed(Self.cleanSudoError(raw, status: result.status))
        }
    }

    private func setSudoState(enabled: Bool, password: String) {
        lock.lock()
        useSudo = enabled
        sudoPassword = password
        lock.unlock()
    }

    private static func writeAskPass() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sctl-askpass.sh")
        let script = """
        #!/bin/sh
        if [ -n "$SSH_ASKPASS_PASSWORD_FILE" ] && [ -f "$SSH_ASKPASS_PASSWORD_FILE" ]; then
          cat "$SSH_ASKPASS_PASSWORD_FILE"
          exit 0
        fi
        exit 1
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    private static func cleanConnectError(_ raw: String, status: Int32) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.localizedCaseInsensitiveContains("bad permissions") || text.localizedCaseInsensitiveContains("unprotected private key") {
            return "Private key has unsafe permissions — it must be readable only by you (chmod 600)"
        }
        if text.localizedCaseInsensitiveContains("no such identity") || text.localizedCaseInsensitiveContains("cannot read") {
            return "Private key file could not be read"
        }
        if text.localizedCaseInsensitiveContains("permission denied") {
            return "Permission denied — check username, password, or key"
        }
        if text.localizedCaseInsensitiveContains("could not resolve") || text.localizedCaseInsensitiveContains("nodename") {
            return "Could not resolve host — check the hostname or ~/.ssh/config alias"
        }
        if text.localizedCaseInsensitiveContains("connection refused") {
            return "Connection refused — check host and port"
        }
        if text.localizedCaseInsensitiveContains("timed out") || text.localizedCaseInsensitiveContains("timeout") {
            return "Connection timed out"
        }
        if text.isEmpty { return "SSH connect failed (exit \(status))" }
        return text
    }

    private static func cleanSudoError(_ raw: String, status: Int32) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.localizedCaseInsensitiveContains("not in the sudoers") {
            return "This user is not allowed to sudo"
        }
        if text.localizedCaseInsensitiveContains("sorry") || text.localizedCaseInsensitiveContains("incorrect password") {
            return "Sudo password was rejected"
        }
        if text.localizedCaseInsensitiveContains("a password is required") || text.localizedCaseInsensitiveContains("password is required") {
            return "Sudo needs a password — enter it in Sudo password, or leave it blank to reuse the SSH password"
        }
        if text.isEmpty { return "Could not become sudo user (exit \(status))" }
        return "Sudo failed: \(text)"
    }
}

enum ProcessRunner {
    struct Result {
        let stdout: String
        let stderr: String
        let status: Int32
    }

    static func run(
        _ executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval,
        stdoutFile: URL? = nil
    ) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try runSync(executable, arguments: arguments, environment: environment, timeout: timeout, stdoutFile: stdoutFile)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    @discardableResult
    static func runSync(
        _ executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval,
        stdoutFile: URL? = nil
    ) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        try process.run()

        let stdoutBox = PipeBuffer()
        let stderrBox = PipeBuffer()
        let pipes = DispatchGroup()
        pipes.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutBox.set(out.fileHandleForReading.readDataToEndOfFile())
            pipes.leave()
        }
        pipes.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrBox.set(err.fileHandleForReading.readDataToEndOfFile())
            pipes.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }

        _ = pipes.wait(timeout: .now() + 3)
        let stdoutData = stdoutBox.get()
        let stderrData = stderrBox.get()
        if let stdoutFile {
            try stdoutData.write(to: stdoutFile, options: .atomic)
        }
        let stdout = String(data: stdoutData, encoding: .utf8)
            ?? String(decoding: stdoutData, as: UTF8.self)
        let stderr = String(data: stderrData, encoding: .utf8)
            ?? String(decoding: stderrData, as: UTF8.self)

        if timedOut && stdout.isEmpty && stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SSHError.timeout
        }
        if timedOut {
            return Result(
                stdout: stdout,
                stderr: stderr.isEmpty ? "SSH command timed out" : stderr,
                status: 124
            )
        }
        return Result(stdout: stdout, stderr: stderr, status: process.terminationStatus)
    }
}

/// Collects pipe output on a background thread so a large SSH dump cannot fill the OS pipe and hang.
private final class PipeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) {
        lock.lock()
        data = value
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
