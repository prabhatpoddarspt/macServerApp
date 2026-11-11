import Foundation
import SwiftUI
import Combine

enum SSHTunnelType: String, Codable, CaseIterable, Identifiable {
    case local = "local"
    case remote = "remote"
    case dynamic = "dynamic"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .local: return "Local Forward (PC ➔ Server)"
        case .remote: return "Remote Forward (Server ➔ PC)"
        case .dynamic: return "Dynamic (SOCKS5 Proxy)"
        }
    }

    var shortTitle: String {
        switch self {
        case .local: return "Local Forward"
        case .remote: return "Remote (Reverse)"
        case .dynamic: return "SOCKS5 Proxy"
        }
    }

    var badgeText: String {
        switch self {
        case .local: return "PC ➔ Server"
        case .remote: return "Server ➔ PC"
        case .dynamic: return "SOCKS5"
        }
    }

    var flag: String {
        switch self {
        case .local: return "-L"
        case .remote: return "-R"
        case .dynamic: return "-D"
        }
    }

    var symbol: String {
        switch self {
        case .local: return "arrow.right"
        case .remote: return "arrow.left"
        case .dynamic: return "globe"
        }
    }

    var summary: String {
        switch self {
        case .local:
            return "Exposes a remote server service (e.g. MongoDB, Redis, Postgres, internal web API) on your local Mac."
        case .remote:
            return "Exposes a local development service running on your Mac to the remote server."
        case .dynamic:
            return "Turns your Mac into a SOCKS5 proxy routed through the remote server to browse or connect securely."
        }
    }
}

enum SSHTunnelStatus: Equatable {
    case stopped
    case starting
    case active(startedAt: Date)
    case error(String)

    var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Starting…"
        case .active: return "Connected"
        case .error: return "Error"
        }
    }
}

struct SSHTunnel: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var type: SSHTunnelType
    var localHost: String = "127.0.0.1"
    var localPort: Int
    var remoteHost: String = "localhost"
    var remotePort: Int
    var autoConnect: Bool = false
    var serverId: String = "" // username@host:port, or empty for all servers
    var notes: String = ""
    var createdAt: Date = Date()

    var forwardFlag: String {
        type.flag
    }

    var forwardSpec: String {
        let lHost = localHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "127.0.0.1" : localHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let rHost = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "localhost" : remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)

        switch type {
        case .local:
            return "\(lHost):\(localPort):\(rHost):\(remotePort)"
        case .remote:
            return "\(rHost):\(remotePort):\(lHost):\(localPort)"
        case .dynamic:
            return "\(lHost):\(localPort)"
        }
    }

    var routeDisplay: String {
        let lHost = localHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "127.0.0.1" : localHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let rHost = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "localhost" : remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)

        switch type {
        case .local:
            return "\(lHost):\(localPort) ➔ \(rHost):\(remotePort)"
        case .remote:
            return "\(rHost):\(remotePort) ➔ \(lHost):\(localPort)"
        case .dynamic:
            return "127.0.0.1:\(localPort) ➔ SOCKS5 (Remote Internet/VPC)"
        }
    }

    var isWebPort: Bool {
        let p = type == .local ? localPort : remotePort
        return [80, 443, 3000, 3001, 4000, 5000, 5173, 8000, 8080, 8081, 8888, 9000].contains(p)
    }

    var webURL: URL? {
        guard isWebPort, type == .local else { return nil }
        let proto = localPort == 443 ? "https" : "http"
        return URL(string: "\(proto)://localhost:\(localPort)")
    }

    var connectionURI: String? {
        switch type {
        case .local:
            switch remotePort {
            case 27017:
                return "mongodb://127.0.0.1:\(localPort)"
            case 6379:
                return "redis://127.0.0.1:\(localPort)"
            case 5432:
                return "postgresql://postgres@127.0.0.1:\(localPort)"
            case 3306:
                return "mysql://root@127.0.0.1:\(localPort)"
            case 80, 8080, 3000, 5000, 5173, 8000:
                return "http://localhost:\(localPort)"
            case 443:
                return "https://localhost:\(localPort)"
            default:
                return "127.0.0.1:\(localPort)"
            }
        case .remote:
            return "Remote port \(remotePort) ➔ Local \(localPort)"
        case .dynamic:
            return "socks5://127.0.0.1:\(localPort)"
        }
    }

    var serviceIcon: String {
        switch type {
        case .dynamic:
            return "globe"
        case .remote:
            return "arrow.triangle.swap"
        case .local:
            switch remotePort {
            case 27017:
                return "cylinder.split.1x2"
            case 6379:
                return "bolt.horizontal.fill"
            case 5432:
                return "server.rack"
            case 3306:
                return "cylinder"
            case 80, 443, 3000, 5000, 5173, 8000, 8080:
                return "network"
            default:
                return "arrow.left.arrow.right"
            }
        }
    }

    var serviceColor: Color {
        switch type {
        case .dynamic:
            return STT.violet
        case .remote:
            return STT.amber
        case .local:
            switch remotePort {
            case 27017:
                return STT.emerald
            case 6379:
                return STT.red
            case 5432:
                return STT.sky
            case 3306:
                return STT.amber
            case 3000, 5000, 5173:
                return STT.cyan
            default:
                return STT.cyan
            }
        }
    }

    func cliCommand(username: String, host: String, port: String, keyPath: String?) -> String {
        let p = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let portArg = (!p.isEmpty && p != "22") ? "-p \(p) " : ""
        let keyArg: String
        if let kp = keyPath?.trimmingCharacters(in: .whitespacesAndNewlines), !kp.isEmpty {
            keyArg = "-i \"\(kp)\" "
        } else {
            keyArg = ""
        }
        let target = "\(username)@\(host)"
        return "ssh -N \(forwardFlag) \(forwardSpec) \(keyArg)\(portArg)\(target)"
    }
}

struct SSHTunnelPreset: Identifiable {
    var id: String
    var name: String
    var type: SSHTunnelType
    var localPort: Int
    var remoteHost: String
    var remotePort: Int
    var icon: String
    var color: Color
    var hint: String

    static let allPresets: [SSHTunnelPreset] = [
        SSHTunnelPreset(
            id: "mongodb",
            name: "MongoDB",
            type: .local,
            localPort: 27017,
            remoteHost: "localhost",
            remotePort: 27017,
            icon: "cylinder.split.1x2",
            color: STT.emerald,
            hint: "Connect Compass to mongodb://localhost:27017"
        ),
        SSHTunnelPreset(
            id: "redis",
            name: "Redis / Valkey",
            type: .local,
            localPort: 6379,
            remoteHost: "localhost",
            remotePort: 6379,
            icon: "bolt.horizontal.fill",
            color: STT.red,
            hint: "Connect RedisInsight or redis-cli to 127.0.0.1:6379"
        ),
        SSHTunnelPreset(
            id: "postgres",
            name: "PostgreSQL",
            type: .local,
            localPort: 5432,
            remoteHost: "localhost",
            remotePort: 5432,
            icon: "server.rack",
            color: STT.sky,
            hint: "Connect DBeaver/TablePlus to localhost:5432"
        ),
        SSHTunnelPreset(
            id: "mysql",
            name: "MySQL / MariaDB",
            type: .local,
            localPort: 3306,
            remoteHost: "localhost",
            remotePort: 3306,
            icon: "cylinder",
            color: STT.amber,
            hint: "Connect Sequel Ace/Workbench to 127.0.0.1:3306"
        ),
        SSHTunnelPreset(
            id: "node",
            name: "Node / PM2 Web",
            type: .local,
            localPort: 3000,
            remoteHost: "localhost",
            remotePort: 3000,
            icon: "globe",
            color: STT.cyan,
            hint: "Browse remote app at http://localhost:3000"
        ),
        SSHTunnelPreset(
            id: "vite",
            name: "Vite / Next.js",
            type: .local,
            localPort: 5173,
            remoteHost: "localhost",
            remotePort: 5173,
            icon: "sparkles",
            color: STT.violet,
            hint: "Browse dev frontend at http://localhost:5173"
        ),
        SSHTunnelPreset(
            id: "socks5",
            name: "SOCKS5 Proxy",
            type: .dynamic,
            localPort: 1080,
            remoteHost: "",
            remotePort: 0,
            icon: "network",
            color: STT.violet,
            hint: "Route PC traffic through server via port 1080"
        ),
        SSHTunnelPreset(
            id: "reverse_dev",
            name: "Expose Local Mac Port",
            type: .remote,
            localPort: 3000,
            remoteHost: "localhost",
            remotePort: 8080,
            icon: "arrow.triangle.swap",
            color: STT.amber,
            hint: "Server port 8080 forwards to Mac port 3000"
        )
    ]
}

struct PortConflictInfo {
    var inUse: Bool
    var processName: String?
    var pid: Int?
}

@MainActor
final class SSHTunnelManager: ObservableObject {
    @Published var tunnels: [SSHTunnel] = []
    @Published var statuses: [UUID: SSHTunnelStatus] = [:]
    @Published var activeSpecs: [UUID: String] = [:]

    static let storageKey = "stt.ssh_tunnels_v1"

    init() {
        loadTunnels()
    }

    var activeCount: Int {
        statuses.values.filter { $0.isActive }.count
    }

    func status(for tunnelId: UUID) -> SSHTunnelStatus {
        statuses[tunnelId] ?? .stopped
    }

    // MARK: - Persistence

    func loadTunnels() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey) else {
            // Seed default popular presets for a fantastic out-of-the-box experience
            let defaults: [SSHTunnel] = [
                SSHTunnel(name: "MongoDB Compass", type: .local, localHost: "127.0.0.1", localPort: 27017, remoteHost: "localhost", remotePort: 27017, autoConnect: false, notes: "Connect MongoDB Compass locally"),
                SSHTunnel(name: "Redis Cache", type: .local, localHost: "127.0.0.1", localPort: 6379, remoteHost: "localhost", remotePort: 6379, autoConnect: false, notes: "Redis / Valkey port 6379"),
                SSHTunnel(name: "Node API Web", type: .local, localHost: "127.0.0.1", localPort: 3000, remoteHost: "localhost", remotePort: 3000, autoConnect: false, notes: "PM2 or Node internal web app")
            ]
            self.tunnels = defaults
            saveTunnels()
            return
        }

        do {
            self.tunnels = try JSONDecoder().decode([SSHTunnel].self, from: data)
        } catch {
            self.tunnels = []
        }
    }

    func saveTunnels() {
        do {
            let data = try JSONEncoder().encode(tunnels)
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        } catch {
            // failed to save
        }
    }

    func addOrUpdateTunnel(_ tunnel: SSHTunnel) {
        if let idx = tunnels.firstIndex(where: { $0.id == tunnel.id }) {
            tunnels[idx] = tunnel
        } else {
            tunnels.append(tunnel)
        }
        saveTunnels()
    }

    func deleteTunnel(id: UUID, session: SSHSession) async {
        if status(for: id).isActive {
            if let tunnel = tunnels.first(where: { $0.id == id }) {
                await stopTunnel(tunnel, session: session)
            }
        }
        tunnels.removeAll(where: { $0.id == id })
        statuses.removeValue(forKey: id)
        activeSpecs.removeValue(forKey: id)
        saveTunnels()
    }

    // MARK: - Port Availability Check

    static func checkLocalPort(_ port: Int) -> PortConflictInfo {
        guard port > 0 && port <= 65535 else {
            return PortConflictInfo(inUse: false, processName: nil, pid: nil)
        }
        let result = try? ProcessRunner.runSync(
            "/usr/sbin/lsof",
            arguments: ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"],
            timeout: 2
        )
        guard let stdout = result?.stdout else {
            return PortConflictInfo(inUse: false, processName: nil, pid: nil)
        }
        let lines = stdout.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.count > 1 {
            let row = lines[1].trimmingCharacters(in: .whitespaces)
            let cols = row.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            let cmd = cols.first
            let pid = cols.count > 1 ? Int(cols[1]) : nil
            return PortConflictInfo(inUse: true, processName: cmd, pid: pid)
        }
        return PortConflictInfo(inUse: false, processName: nil, pid: nil)
    }

    // MARK: - Starting & Stopping Tunnels

    func startTunnel(_ tunnel: SSHTunnel, session: SSHSession) async throws {
        guard session.isConnected else {
            let err = "SSH is not connected. Connect to your server first to open a tunnel."
            statuses[tunnel.id] = .error(err)
            throw SSHError.notConnected
        }

        // Check if local port is already occupied (for local or dynamic)
        if tunnel.type == .local || tunnel.type == .dynamic {
            let check = Self.checkLocalPort(tunnel.localPort)
            if check.inUse {
                // If it's already used by an ssh process and our status was active, ignore
                if let proc = check.processName, !proc.lowercased().contains("ssh") {
                    let errMsg = "Local port \(tunnel.localPort) is already in use by '\(proc)' (PID \(check.pid ?? 0)). Choose a different local port."
                    statuses[tunnel.id] = .error(errMsg)
                    throw SSHError.connectFailed(errMsg)
                }
            }
        }

        statuses[tunnel.id] = .starting
        let spec = tunnel.forwardSpec
        let flag = tunnel.forwardFlag

        do {
            try await session.forwardPort(argFlag: flag, spec: spec)
            activeSpecs[tunnel.id] = spec
            statuses[tunnel.id] = .active(startedAt: Date())

            NotificationManager.shared.sendNotification(
                title: "🚇 SSH Tunnel Connected",
                body: "\(tunnel.name): \(tunnel.routeDisplay) is now active."
            )
        } catch {
            statuses[tunnel.id] = .error(error.localizedDescription)
            throw error
        }
    }

    func stopTunnel(_ tunnel: SSHTunnel, session: SSHSession) async {
        guard statuses[tunnel.id]?.isActive == true else {
            statuses[tunnel.id] = .stopped
            return
        }

        let spec = activeSpecs[tunnel.id] ?? tunnel.forwardSpec
        let flag = tunnel.forwardFlag

        if session.isConnected {
            try? await session.cancelForwardPort(argFlag: flag, spec: spec)
        }

        activeSpecs.removeValue(forKey: tunnel.id)
        statuses[tunnel.id] = .stopped
    }

    func toggleTunnel(_ tunnel: SSHTunnel, session: SSHSession) async throws {
        if status(for: tunnel.id).isActive {
            await stopTunnel(tunnel, session: session)
        } else {
            try await startTunnel(tunnel, session: session)
        }
    }

    func stopAll(session: SSHSession) async {
        for tunnel in tunnels {
            if statuses[tunnel.id]?.isActive == true {
                await stopTunnel(tunnel, session: session)
            }
        }
    }

    func markAllStopped() {
        for key in statuses.keys {
            statuses[key] = .stopped
        }
        activeSpecs.removeAll()
    }

    func autoConnectTunnels(forServerKey serverKey: String, session: SSHSession) async {
        for tunnel in tunnels where tunnel.autoConnect {
            if tunnel.serverId.isEmpty || tunnel.serverId == serverKey {
                try? await startTunnel(tunnel, session: session)
            }
        }
    }

    func testConnectivity(tunnel: SSHTunnel) async -> Bool {
        guard tunnel.type == .local else { return false }
        let result = try? await ProcessRunner.run(
            "/usr/bin/nc",
            arguments: ["-z", "-w", "2", "127.0.0.1", "\(tunnel.localPort)"],
            timeout: 3
        )
        return result?.status == 0
    }
}

