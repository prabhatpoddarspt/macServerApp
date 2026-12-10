import Foundation

struct SystemOverview: Equatable {
    var osName: String = "—"
    var kernel: String = "—"
    var arch: String = "—"
    var publicIP: String = "—"
    var listeningPorts: [String] = []
    var nginxRunning: Bool = false
    var mongoRunning: Bool = false
    var dockerRunning: Bool = false
    var pm2Running: Bool = false
    var ufwActive: Bool = false
    var redisRunning: Bool = false

    // Hardware & Server Details
    var cpuCores: Int = 1
    var cpuModel: String = "—"
    var cpuMhz: String = "—"
    var serverType: String = "—"       // e.g. "t3.medium"
    var serverVendor: String = "—"     // e.g. "Amazon EC2"
    var virtualization: String = "—"   // e.g. "KVM"
    var cloudProvider: String = "—"    // e.g. "Amazon Web Services (AWS)"
}

struct ServerHealth: Equatable {
    var cpu: Double = 0
    var ram: Double = 0
    var disk: Double = 0
    var uptime: String = "—"
    var load: [Double] = [0, 0, 0]
    var connections: Int = 0
    var hostname: String = ""
    var overview: SystemOverview = SystemOverview()

    // Granular Memory & Swap Details (in Bytes)
    var ramTotalBytes: Int64 = 0
    var ramUsedBytes: Int64 = 0
    var ramAvailableBytes: Int64 = 0
    var ramFreeBytes: Int64 = 0
    var ramBuffersCachedBytes: Int64 = 0

    var swapTotalBytes: Int64 = 0
    var swapUsedBytes: Int64 = 0
    var swapFreeBytes: Int64 = 0
    var swapPercent: Double = 0

    // Performance & Health Metrics
    var iowait: Double = 0
    var cpuSteal: Double = 0
}

struct SystemCleanResult: Identifiable, Equatable {
    var id: UUID = UUID()
    var tempFreedBytes: Int64 = 0
    var ramFreedBytes: Int64 = 0
    var swapFreedBytes: Int64 = 0
    var zombiesReaped: Int = 0
    var statusMessage: String = ""
    var details: [String] = []
    var isSuccess: Bool = true
    var date: Date = Date()
}

struct PM2Process: Identifiable, Hashable {
    var id: Int
    var name: String
    var status: String
    var cpu: Double
    var memory: Int
    var uptime: TimeInterval
    var restarts: Int
    var pid: Int
    var cwd: String = ""
    var execMode: String = "fork"
    var instances: Int = 1
    var maxMemoryRestart: String = ""
    var startedAtMs: Double = 0
    var port: String = ""
    var branch: String = ""
    var storageBytes: Int64 = 0
    var logBytes: Int64 = 0

    var storageDisplay: String {
        guard storageBytes > 0 else { return "—" }
        return Formatters.bytes(storageBytes)
    }

    var storageTooltip: String {
        guard storageBytes > 0 else { return "No disk usage data" }
        let projBytes = max(0, storageBytes - logBytes)
        var parts: [String] = []
        if projBytes > 0 { parts.append("Project: \(Formatters.bytes(projBytes))") }
        if logBytes > 0 { parts.append("Logs: \(Formatters.bytes(logBytes))") }
        return parts.joined(separator: " • ")
    }

    var isRestartingLoop: Bool {
        let st = status.lowercased()
        return st.contains("errored") || st.contains("restarting")
    }
}

struct DiskUsageRow: Identifiable, Hashable {
    var id: String { type }
    var type: String
    var size: String
    var reclaimable: String
    var reclaimableBytes: Int64 = 0
    var kept: Bool = false
}

struct PM2DiskUsage: Equatable {
    var home: String = ""
    var totalBytes: Int64 = 0
    var logsBytes: Int64 = 0
    var extraBytes: Int64 = 0
    var raw: String = ""

    var junkBytes: Int64 { logsBytes + extraBytes }
}

struct DockerDiskUsage: Equatable {
    var raw: String = ""
    var junkBytes: Int64 = 0
    var volumeBytes: Int64 = 0
    var rows: [DiskUsageRow] = []
}

struct DockerImageInfo: Identifiable, Hashable {
    var id: String
    var imageID: String
    var repository: String
    var tag: String
    var size: String
    var created: String

    var ref: String {
        if repository.isEmpty || repository == "<none>" {
            return imageID
        }
        return "\(repository):\(tag.isEmpty ? "latest" : tag)"
    }

    var dangling: Bool {
        repository == "<none>" || tag == "<none>"
    }
}

struct DockerContainer: Identifiable, Hashable {
    var id: String
    var name: String
    var image: String
    var status: String
    var ports: [String]
    var cpu: Double
    var memory: Int
    var created: String
    var projectPath: String? = nil
    var branch: String? = nil
    var composeProject: String? = nil
    var composeService: String? = nil
    var labels: [String: String] = [:]
    var size: String = ""
    var sizeBytes: Int64 = 0
    var virtualSizeBytes: Int64 = 0

    var writableSize: String {
        if size.contains("(") {
            let parts = size.components(separatedBy: "(")
            return parts[0].trimmingCharacters(in: .whitespaces)
        }
        return size.isEmpty ? "—" : size
    }

    var virtualSize: String {
        if let start = size.range(of: "virtual "), let end = size.range(of: ")", range: start.upperBound..<size.endIndex) {
            return String(size[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if virtualSizeBytes > 0 {
            return Formatters.bytes(virtualSizeBytes)
        }
        return ""
    }

    var storageDisplay: String {
        if !virtualSize.isEmpty {
            return virtualSize
        }
        if !writableSize.isEmpty && writableSize != "—" {
            return writableSize
        }
        if virtualSizeBytes > 0 {
            return Formatters.bytes(virtualSizeBytes)
        }
        if sizeBytes > 0 {
            return Formatters.bytes(sizeBytes)
        }
        return "—"
    }

    var storageTooltip: String {
        var parts: [String] = []
        if !virtualSize.isEmpty {
            parts.append("Virtual Image Size: \(virtualSize)")
        }
        if !writableSize.isEmpty && writableSize != "—" {
            parts.append("Writable Layer: \(writableSize)")
        }
        return parts.isEmpty ? "No container storage data" : parts.joined(separator: " • ")
    }

    var isMongo: Bool {
        let hay = "\(name) \(image)".lowercased()
        guard hay.contains("mongo") else { return false }
        if hay.contains("express") || hay.contains("exporter") { return false }
        return true
    }

    var isValkey: Bool {
        let hay = "\(name) \(image)".lowercased()
        guard hay.contains("valkey") || hay.contains("redis") else { return false }
        if hay.contains("commander") || hay.contains("insight") || hay.contains("exporter") { return false }
        return true
    }

    var isRestartingLoop: Bool {
        let st = status.lowercased()
        return st.contains("restarting") || (st.contains("exited") && !st.contains("exited (0)"))
    }

    var isUtility: Bool {
        if isMongo || isValkey { return true }
        let lowerName = name.lowercased()
        let lowerImage = image.lowercased()

        let utilityTokens = [
            "mongo", "redis", "valkey", "postgres", "postgresql", "psql", "mysql", "mariadb",
            "rabbitmq", "memcache", "elastic", "kibana", "minio",
            "nginx", "traefik", "caddy", "portainer", "prometheus", "grafana",
            "cadvisor", "cockroach", "clickhouse", "vault", "consul", "etcd",
            "neo4j", "influxdb", "couchdb", "cassandra", "kafka", "zookeeper",
            "mailhog", "mailpit", "localstack", "adminer", "phpmyadmin", "pgadmin",
            "watchtower", "certbot", "jaeger", "loki", "promtail",
            "opensearch", "meilisearch", "typesense", "keydb", "scylladb",
            "haproxy", "envoy", "timescale"
        ]

        for token in utilityTokens {
            if lowerImage.contains(token) {
                return true
            }
        }

        let standaloneNames = [
            "mongo", "mongodb", "redis", "postgres", "postgresql", "mysql", "mariadb",
            "nginx", "traefik", "caddy", "portainer", "minio", "rabbitmq", "db", "database"
        ]
        for token in standaloneNames {
            if lowerName == token || lowerName.hasPrefix("\(token)-") || lowerName.hasPrefix("\(token)_") || lowerName.hasSuffix("-\(token)") || lowerName.hasSuffix("_\(token)") {
                return true
            }
        }

        return false
    }

    var isProject: Bool {
        !isUtility
    }

    var utilityType: String {
        let hay = "\(name) \(image)".lowercased()
        if hay.contains("mongo") { return "MongoDB" }
        if hay.contains("valkey") { return "Valkey" }
        if hay.contains("redis") { return "Redis" }
        if hay.contains("postgres") { return "PostgreSQL" }
        if hay.contains("mysql") || hay.contains("mariadb") { return "MySQL" }
        if hay.contains("nginx") { return "Nginx" }
        if hay.contains("traefik") { return "Traefik" }
        if hay.contains("caddy") { return "Caddy" }
        if hay.contains("rabbit") { return "RabbitMQ" }
        if hay.contains("kafka") { return "Kafka" }
        if hay.contains("elastic") || hay.contains("opensearch") { return "Elasticsearch" }
        if hay.contains("minio") { return "MinIO" }
        if hay.contains("portainer") { return "Portainer" }
        if hay.contains("prom") || hay.contains("grafana") { return "Monitoring" }
        return "Utility / Infra"
    }

    var utilityIcon: String {
        let hay = "\(name) \(image)".lowercased()
        if hay.contains("mongo") { return "cylinder.split.1x2" }
        if hay.contains("redis") || hay.contains("valkey") { return "bolt.horizontal.fill" }
        if hay.contains("postgres") || hay.contains("mysql") || hay.contains("mariadb") { return "cylinder.fill" }
        if hay.contains("nginx") || hay.contains("traefik") || hay.contains("caddy") { return "network" }
        if hay.contains("rabbit") || hay.contains("kafka") { return "tray.2.fill" }
        if hay.contains("minio") { return "externaldrive.fill" }
        if hay.contains("portainer") { return "shippingbox.fill" }
        return "wrench.and.screwdriver"
    }

    var primaryPort: String {
        guard let first = ports.first else { return "" }
        if let colon = first.firstIndex(of: ":") {
            return String(first[..<colon])
        }
        return first
    }

    var portsDisplay: String {
        if ports.isEmpty { return "—" }
        return ports.joined(separator: ", ")
    }
}

struct MongoInstance: Identifiable, Hashable {
    var id: String
    var name: String
    var image: String
    var status: String
    var ports: [String]
    var username: String
    var password: String
    var authDB: String
}

struct ValkeyInstance: Identifiable, Hashable {
    var id: String
    var name: String
    var image: String
    var status: String
    var ports: [String]
    var password: String
    var isDocker: Bool
}

// MARK: - Multi-window Helper

enum WindowOpener {
    static func token(for serverId: String) -> String {
        "\(serverId)::\(UUID().uuidString)"
    }
    static var newToken: String {
        "new::\(UUID().uuidString)"
    }
    static func resolveServerId(from token: String?) -> String? {
        guard let token = token else { return nil }
        if token == "new" || token.hasPrefix("new::") { return "new" }
        if let idx = token.range(of: "::") {
            return String(token[..<idx.lowerBound])
        }
        return token
    }
}

// MARK: - Valkey / Redis Password Utilities & Store

func parseRedisPassword(from raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
    guard !trimmed.isEmpty else { return "" }

    // Check if it's prefixed by an assignment, e.g. "VALKEY_URL=..." or "REDIS_PASSWORD=..."
    if trimmed.contains("=") && !trimmed.hasPrefix("redis://") && !trimmed.hasPrefix("valkey://") && !trimmed.hasPrefix("rediss://") {
        let parts = trimmed.split(separator: "=", maxSplits: 1)
        if parts.count == 2 {
            trimmed = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
        }
    }

    // Check if it's a URI like redis://:password@host:port or valkey://user:password@host:port
    if trimmed.contains("://") {
        if let atIdx = trimmed.range(of: "@") {
            let userPart = String(trimmed[..<atIdx.lowerBound])
            if let schemeIdx = userPart.range(of: "://") {
                let creds = String(userPart[schemeIdx.upperBound...])
                if let colonIdx = creds.firstIndex(of: ":") {
                    let pass = String(creds[creds.index(after: colonIdx)...])
                    if let decoded = pass.removingPercentEncoding, !decoded.isEmpty {
                        return decoded
                    }
                    return pass
                }
            }
        }
    }

    return trimmed
}

enum ValkeyPasswordStore {
    private static func storeKey(serverId: String, instanceId: String) -> String {
        "valkey_pass_\(serverId)_\(instanceId)"
    }

    private static func fallbackServerKey(serverId: String) -> String {
        "valkey_pass_\(serverId)_default"
    }

    static func get(serverId: String, instanceId: String) -> String? {
        if let pass = UserDefaults.standard.string(forKey: storeKey(serverId: serverId, instanceId: instanceId)), !pass.isEmpty {
            return pass
        }
        return UserDefaults.standard.string(forKey: fallbackServerKey(serverId: serverId))
    }

    static func save(password: String, serverId: String, instanceId: String) {
        UserDefaults.standard.set(password, forKey: storeKey(serverId: serverId, instanceId: instanceId))
        if !password.isEmpty {
            UserDefaults.standard.set(password, forKey: fallbackServerKey(serverId: serverId))
        }
    }

    static func remove(serverId: String, instanceId: String) {
        UserDefaults.standard.removeObject(forKey: storeKey(serverId: serverId, instanceId: instanceId))
        UserDefaults.standard.removeObject(forKey: fallbackServerKey(serverId: serverId))
    }
}

// MARK: - MongoDB Credential Store

struct MongoSavedCredentials: Codable {
    var username: String
    var password: String
    var authDB: String
}

enum MongoCredentialStore {
    private static func storeKey(serverId: String, instanceId: String) -> String {
        "mongo_creds_\(serverId)_\(instanceId)"
    }

    static func get(serverId: String, instanceId: String) -> MongoSavedCredentials? {
        guard let data = UserDefaults.standard.data(forKey: storeKey(serverId: serverId, instanceId: instanceId)),
              let creds = try? JSONDecoder().decode(MongoSavedCredentials.self, from: data) else {
            return nil
        }
        return creds
    }

    static func save(username: String, password: String, authDB: String, serverId: String, instanceId: String) {
        let creds = MongoSavedCredentials(username: username, password: password, authDB: authDB.isEmpty ? "admin" : authDB)
        if let data = try? JSONEncoder().encode(creds) {
            UserDefaults.standard.set(data, forKey: storeKey(serverId: serverId, instanceId: instanceId))
        }
    }

    static func remove(serverId: String, instanceId: String) {
        UserDefaults.standard.removeObject(forKey: storeKey(serverId: serverId, instanceId: instanceId))
    }
}

struct ValkeyDBInfo: Identifiable, Hashable {
    var id: Int { index }
    var index: Int
    var name: String
    var keysCount: Int
    var expiresCount: Int
    var avgTTL: Int
}

struct ValkeyKeyItem: Identifiable, Hashable {
    var id: String { key }
    var key: String
    var type: String
    var ttl: Int64
    var memoryUsage: Int64?
    var length: Int?
}

struct ValkeyHashEntry: Identifiable, Hashable {
    var id: String { field }
    var field: String
    var value: String
}

struct ValkeyListEntry: Identifiable, Hashable {
    var id: Int { index }
    var index: Int
    var value: String
}

struct ValkeyZSetEntry: Identifiable, Hashable {
    var id: String { member }
    var score: Double
    var member: String
}

struct ValkeyStreamEntry: Identifiable, Hashable {
    var id: String
    var fields: [ValkeyHashEntry]
}

struct ValkeyKeyDetail: Identifiable, Hashable {
    var id: String { key }
    var key: String
    var type: String
    var ttl: Int64
    var memoryUsage: Int64?
    var length: Int
    var stringValue: String?
    var hashFields: [ValkeyHashEntry]?
    var listItems: [ValkeyListEntry]?
    var setMembers: [String]?
    var zsetMembers: [ValkeyZSetEntry]?
    var streamEntries: [ValkeyStreamEntry]?
    var rawOutput: String?
}

struct ValkeyInfoEntry: Identifiable, Hashable {
    var id: String { key }
    var key: String
    var value: String
}

struct ValkeyServerInfo: Hashable {
    var version: String = ""
    var serverMode: String = ""
    var os: String = ""
    var uptimeDays: Int = 0
    var connectedClients: Int = 0
    var blockedClients: Int = 0
    var usedMemoryHuman: String = ""
    var peakMemoryHuman: String = ""
    var memFragmentationRatio: String = ""
    var totalCommands: Int64 = 0
    var opsPerSec: Int = 0
    var hitRatePercentage: Double? = nil
    var totalKeys: Int = 0
    var role: String = "master"
    var connectedSlaves: Int = 0
    var rawSections: [String: [ValkeyInfoEntry]] = [:]
}

struct ValkeyHistoryItem: Identifiable, Hashable {
    let id: UUID
    let command: String
    let db: Int
    let date: Date
    let isError: Bool

    init(command: String, db: Int, isError: Bool = false) {
        self.id = UUID()
        self.command = command
        self.db = db
        self.date = Date()
        self.isError = isError
    }
}

struct MongoDatabase: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var size: Int64
    var empty: Bool

    var isSystem: Bool {
        name == "admin" || name == "local" || name == "config"
    }
}

struct MongoCollection: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var count: Int
}

struct MongoDocument: Identifiable, Hashable {
    var id: String
    var objectID: String
    var pretty: String
}

struct MongoBackupItem: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var databaseName: String
    var sizeBytes: Int64
    var createdAt: String
    var fullPath: String
}

struct MongoSlowQueryItem: Identifiable, Hashable {
    var id: String { "\(timestamp)-\(op)-\(ns)" }
    var op: String
    var ns: String
    var command: String
    var millis: Int
    var docsExamined: Int
    var keysExamined: Int
    var planSummary: String
    var timestamp: String
}

struct MongoIndexInfo: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var keyPattern: String
    var sizeBytes: Int64
    var accesses: Int
}

struct MongoPerformanceStats: Hashable {
    var currentConnections: Int = 0
    var availableConnections: Int = 0
    var totalOps: Int = 0
    var memoryResidentMB: Int = 0
    var memoryVirtualMB: Int = 0
    var profilingLevel: Int = 0
    var slowms: Int = 100
    var slowQueries: [MongoSlowQueryItem] = []
    var indexes: [MongoIndexInfo] = []
}

struct MongoQuerySuggestion: Identifiable, Hashable {
    var id = UUID()
    enum Kind: String, Hashable {
        case warning, recommendation, info
    }
    var kind: Kind
    var title: String
    var message: String
    var suggestedIndexKeys: String? // e.g. "{\"status\": 1, \"createdAt\": -1}"
}

struct MongoExplainResult: Hashable {
    var executionTimeMillis: Int = 0
    var totalDocsExamined: Int = 0
    var nReturned: Int = 0
    var totalKeysExamined: Int = 0
    var stage: String = "" // "COLLSCAN", "IXSCAN", "FETCH", "SORT", etc.
    var indexName: String? = nil
    var indexBounds: String? = nil
    var sortStage: String? = nil
    var suggestions: [MongoQuerySuggestion] = []
    var rawPlanJSON: String = ""
    var isCollectionScan: Bool { stage.contains("COLLSCAN") }
}

struct MongoIndexDetail: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var keyPattern: String
    var isUnique: Bool
    var isSparse: Bool
    var isTTL: Bool
    var ttlSeconds: Int?
    var sizeBytes: Int64
    var accesses: Int
}

struct MongoSchemaFieldType: Hashable {
    var type: String
    var percentage: Double
    var count: Int
}

struct MongoSchemaField: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var types: [MongoSchemaFieldType]
    var presencePercentage: Double
    var totalCount: Int
    var sampleValues: [String]
}

struct MongoCollectionStats: Hashable {
    var count: Int = 0
    var sizeBytes: Int64 = 0
    var storageSizeBytes: Int64 = 0
    var avgObjSizeBytes: Int = 0
    var totalIndexSizeBytes: Int64 = 0
    var indexCount: Int = 0
    var wastedBytes: Int64 = 0
    var fragmentationRatio: Double = 0.0
}

struct MongoLogItem: Identifiable, Hashable {
    var id = UUID()
    var timestamp: String
    var severity: String
    var component: String
    var message: String
    var raw: String
}


enum MongoCommandKind: String, Codable, CaseIterable, Identifiable {
    case find, aggregate, shell
    var id: String { rawValue }

    var title: String {
        switch self {
        case .find: return "Find"
        case .aggregate: return "Aggregate"
        case .shell: return "Shell"
        }
    }
}

struct MongoAggStage: Identifiable, Hashable {
    var id = UUID()
    var op: String
    var json: String

    static let operators = [
        "$match", "$project", "$group", "$sort", "$limit", "$skip",
        "$unwind", "$lookup", "$addFields", "$count", "$sample"
    ]

    static func template(for op: String) -> String {
        switch op {
        case "$match", "$project", "$addFields": return "{}"
        case "$group": return "{ \"_id\": null, \"count\": { \"$sum\": 1 } }"
        case "$sort": return "{ \"_id\": -1 }"
        case "$limit": return "20"
        case "$skip": return "0"
        case "$unwind": return "\"$field\""
        case "$lookup": return "{ \"from\": \"\", \"localField\": \"\", \"foreignField\": \"\", \"as\": \"\" }"
        case "$count": return "\"count\""
        case "$sample": return "{ \"size\": 10 }"
        default: return "{}"
        }
    }
}

struct MongoHistoryItem: Codable, Identifiable, Hashable {
    var id: String
    var kind: MongoCommandKind
    var command: String
    var database: String
    var collection: String
    var createdAt: Date

    var mongosh: String {
        MongoCommandStore.mongosh(kind: kind, collection: collection, payload: command)
    }
}

struct MongoUserRole: Identifiable, Hashable, Codable {
    var id: String { "\(role)@\(db)" }
    var role: String
    var db: String
}

struct MongoActiveConnection: Identifiable, Hashable {
    var id: String
    var client: String
    var appName: String
    var active: Bool
    var secsRunning: Double
    var currentOp: String
    var ns: String
}

struct MongoUser: Identifiable, Hashable {
    var id: String { "\(db).\(user)" }
    var user: String
    var db: String // authSource
    var roles: [MongoUserRole] = []
    var customData: [String: String] = [:]
    var activeConnections: [MongoActiveConnection] = []

    var isSystem: Bool {
        user.hasPrefix("__system") || user == "system"
    }

    var isActive: Bool {
        !activeConnections.isEmpty
    }

    var assignedDatabasesSummary: String {
        let dbs = Array(Set(roles.map { $0.db })).sorted()
        if dbs.isEmpty { return "None" }
        return dbs.joined(separator: ", ")
    }

    var rolesSummary: String {
        if roles.isEmpty { return "No roles" }
        return roles.map { "\($0.role) (\($0.db))" }.joined(separator: ", ")
    }
}

struct MongoSavedCommand: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var kind: MongoCommandKind
    var command: String
    var database: String
    var collection: String
    var createdAt: Date

    var mongosh: String {
        MongoCommandStore.mongosh(kind: kind, collection: collection, payload: command)
    }
}

enum MongoCommandStore {
    static func historyKey(_ server: String) -> String { "stt.mongo.history.\(server)" }
    static func savedKey(_ server: String) -> String { "stt.mongo.saved.\(server)" }

    static func mongosh(kind: MongoCommandKind, collection: String, payload: String) -> String {
        let body = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .find:
            let col = collection.isEmpty ? "collection" : collection
            return "db.\(col).find(\(body.isEmpty ? "{}" : body))"
        case .aggregate:
            let col = collection.isEmpty ? "collection" : collection
            return "db.\(col).aggregate(\(body.isEmpty ? "[]" : body))"
        case .shell:
            return body
        }
    }

    static func loadHistory(_ key: String) -> [MongoHistoryItem] {
        decode([MongoHistoryItem].self, key: key) ?? []
    }

    static func loadSaved(_ key: String) -> [MongoSavedCommand] {
        decode([MongoSavedCommand].self, key: key) ?? []
    }

    static func saveHistory(_ items: [MongoHistoryItem], key: String) {
        encode(items, key: key)
    }

    static func saveSaved(_ items: [MongoSavedCommand], key: String) {
        encode(items, key: key)
    }

    static func pushHistory(
        kind: MongoCommandKind,
        command: String,
        database: String,
        collection: String,
        onto items: inout [MongoHistoryItem],
        key: String
    ) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        items.removeAll { $0.kind == kind && $0.command == cmd && $0.database == database && $0.collection == collection }
        items.insert(
            MongoHistoryItem(
                id: UUID().uuidString,
                kind: kind,
                command: cmd,
                database: database,
                collection: collection,
                createdAt: Date()
            ),
            at: 0
        )
        if items.count > 200 { items = Array(items.prefix(200)) }
        saveHistory(items, key: key)
    }

    static func upsertSaved(_ item: MongoSavedCommand, onto items: inout [MongoSavedCommand], key: String) {
        items.removeAll { $0.id == item.id }
        items.removeAll {
            $0.title.caseInsensitiveCompare(item.title) == .orderedSame
                && $0.kind == item.kind
                && $0.command == item.command
        }
        items.insert(item, at: 0)
        if items.count > 80 { items = Array(items.prefix(80)) }
        saveSaved(items, key: key)
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct NginxStatus: Equatable {
    var installed = false
    var running = false
    var version: String?
    var workers = 0
    var configOk: Bool?
    var configOutput: String?
    var message: String?
    var activeConnections: Int?
}

struct NginxSite: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var enabled: Bool
    var path: String
    var serverNames: [String] = []
    var sslActive: Bool = false
    var port: String = "80"
}

struct ProjectEntry: Identifiable, Hashable {
    var id: String
    var name: String
    var kind: String
    var type: String
    var path: String
    var relativePath: String
    var branch: String?
    var remote: String?
    var status: String
    var childCount: Int = 0
    var stack: String = "unknown"
    var pm2Target: String?
    var pm2Name: String?
    var dockerName: String?
    var updatedAt: String?
    var pm2Uptime: TimeInterval?
    var pm2Restarts: Int?
    var pm2StartedAt: Date?
    var memory: Int? = nil
    var storageBytes: Int64? = nil

    var memoryDisplay: String {
        guard let m = memory, m > 0 else { return "—" }
        return "\(m) MB"
    }

    var storageDisplay: String {
        guard let s = storageBytes, s > 0 else { return "—" }
        return Formatters.bytes(s)
    }

    var lastRestartText: String? {
        guard let started = pm2StartedAt else {
            if let up = pm2Uptime, up > 0 {
                return "\(Formatters.uptime(up)) ago"
            }
            return nil
        }
        let elapsed = max(0, Date().timeIntervalSince(started))
        if elapsed < 45 {
            return "just now"
        }
        return Formatters.relative(started)
    }

    var lastRestartTooltip: String? {
        guard let started = pm2StartedAt else {
            if let up = pm2Uptime, up > 0 {
                return "PM2 Uptime: \(Formatters.uptime(up))"
            }
            return nil
        }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        var tip = "Last PM2 Restart: \(f.string(from: started))"
        if let up = pm2Uptime, up > 0 {
            tip += " • Uptime: \(Formatters.uptime(up))"
        }
        if let r = pm2Restarts, r > 0 {
            tip += " • \(r) restart\(r == 1 ? "" : "s")"
        }
        return tip
    }

    var lastRestartFullText: String? {
        guard let started = pm2StartedAt else {
            if let up = pm2Uptime, up > 0 {
                return "\(Formatters.uptime(up)) ago"
            }
            return nil
        }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return "\(f.string(from: started)) (\(Formatters.relative(started)))"
    }

    var needsPm2: Bool {
        if type == "static" || type == "docker" { return false }
        let s = stack.lowercased()
        return s == "next" || s == "node" || s == "nestjs" || type == "pm2"
    }

    var deployLabel: String {
        if type == "static" { return "Deploy (pull → build)" }
        if type == "docker" { return "Deploy (pull)" }
        switch stack.lowercased() {
        case "react": return "Deploy (pull → build)"
        case "next": return "Deploy (pull → build → pm2)"
        case "nestjs", "node": return "Deploy (pull → pm2 restart)"
        default: return "Deploy"
        }
    }

    var pipelineHint: String {
        if type == "static" { return "Pipeline: git pull → npm i (if deps change) → npm run build" }
        if type == "docker" { return "Pipeline: git pull (containers managed separately)" }
        switch stack.lowercased() {
        case "react": return "Pipeline: git pull → npm i (if deps change) → npm run build"
        case "next": return "Pipeline: git pull → npm i (if deps change) → npm run build → pm2 restart"
        case "node", "nestjs": return "Pipeline: git pull → npm i (if deps change) → build (if present) → pm2 restart"
        case "docker": return "Pipeline: git pull (containers managed separately)"
        default: return "Pipeline: git pull"
        }
    }

    var isGit: Bool {
        branch != nil || (remote != nil && !remote!.isEmpty)
    }

    var isGitHub: Bool {
        (remote ?? "").localizedCaseInsensitiveContains("github.com")
    }

    var shortRemote: String? {
        guard let remote, !remote.isEmpty else { return nil }
        var s = remote
        if let at = s.firstIndex(of: "@"), s.lowercased().contains("github.com") || s.contains("://") {
            let rest = String(s[s.index(after: at)...])
            if rest.contains("github.com") || rest.contains("/") { s = rest }
        }
        for prefix in ["git@github.com:", "ssh://git@github.com/", "https://github.com/", "http://github.com/"] {
            if let range = s.range(of: prefix, options: .caseInsensitive) {
                s.replaceSubrange(s.startIndex..<range.upperBound, with: "github.com/")
                break
            }
        }
        if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
        return s
    }

    mutating func applyRuntime(pm2: [PM2Process], docker: [DockerContainer]) {
        guard kind == "project" else { return }
        let pname = name.lowercased()
        let pathNorm = path.hasSuffix("/") ? String(path.dropLast()) : path

        // 1. If explicit pm2Target is configured, find that exact process and do not fall through to fuzzy matches
        if let t = pm2Target?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            if let hit = pm2.first(where: { String($0.id) == t || $0.name.lowercased() == t.lowercased() }) {
                pm2Name = hit.name
                pm2Target = hit.name
                status = (hit.status == "online") ? "running" : hit.status
                pm2Uptime = hit.uptime
                pm2Restarts = hit.restarts
                memory = hit.memory
                if (storageBytes == nil || storageBytes == 0) && hit.storageBytes > 0 {
                    storageBytes = hit.storageBytes
                }
                if hit.startedAtMs > 0 {
                    pm2StartedAt = Date(timeIntervalSince1970: hit.startedAtMs / 1000)
                } else if hit.uptime > 0 {
                    pm2StartedAt = Date().addingTimeInterval(-hit.uptime / 1000)
                }
                if type != "docker" && type != "static" { type = "pm2" }
                return
            } else {
                // Target is configured but process is not running or not in pm2 list
                pm2Name = t
                if type != "docker" && type != "static" { type = "pm2" }
                if status == "unknown" { status = "stopped" }
                return
            }
        }

        // Static sites do not use PM2/Docker runtime matching
        if type == "static" {
            if status == "unknown" { status = "running" }
            return
        }

        // 2. Auto-detect PM2 process by exact cwd or matching name only if no pm2Target was assigned
        if let hit = pm2.first(where: { p in
            let cwd = p.cwd.hasSuffix("/") ? String(p.cwd.dropLast()) : p.cwd
            if !cwd.isEmpty && (cwd == pathNorm || cwd.hasPrefix(pathNorm + "/")) { return true }
            let n = p.name.lowercased()
            return n == pname || n.contains(pname) || pname.contains(n)
        }) {
            pm2Name = hit.name
            if pm2Target == nil || pm2Target?.isEmpty == true { pm2Target = hit.name }
            status = (hit.status == "online") ? "running" : hit.status
            pm2Uptime = hit.uptime
            pm2Restarts = hit.restarts
            memory = hit.memory
            if (storageBytes == nil || storageBytes == 0) && hit.storageBytes > 0 {
                storageBytes = hit.storageBytes
            }
            if hit.startedAtMs > 0 {
                pm2StartedAt = Date(timeIntervalSince1970: hit.startedAtMs / 1000)
            } else if hit.uptime > 0 {
                pm2StartedAt = Date().addingTimeInterval(-hit.uptime / 1000)
            }
            if type != "docker" { type = "pm2" }
            return
        }

        if let hit = docker.first(where: { c in
            "\(c.name) \(c.image)".lowercased().contains(pname)
        }) {
            dockerName = hit.name
            type = "docker"
            if stack == "unknown" || stack.isEmpty { stack = "docker" }
            let st = hit.status.lowercased()
            status = (st.contains("up") || st == "running") ? "running" : hit.status
            memory = hit.memory
            if storageBytes == nil || storageBytes == 0 {
                if hit.virtualSizeBytes > 0 {
                    storageBytes = hit.virtualSizeBytes
                } else if hit.sizeBytes > 0 {
                    storageBytes = hit.sizeBytes
                }
            }
        }
    }
}

struct ProjectScript: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var command: String
}

struct ProjectShellScript: Identifiable, Hashable, Codable {
    var id: String { relativePath }
    var name: String
    var relativePath: String
    var fullPath: String
    
    var commandPreview: String {
        "bash \(relativePath)"
    }
}

struct GitToken: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var token: String
    var isDefault: Bool
    var createdAt: Date

    init(
        id: String = UUID().uuidString,
        name: String,
        token: String,
        isDefault: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.token = token
        self.isDefault = isDefault
        self.createdAt = createdAt
    }

    var masked: String {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 8 else { return "••••••••" }
        return "\(t.prefix(4))…\(t.suffix(4))"
    }
}

struct GitTokenMeta: Codable, Equatable {
    var id: String
    var name: String
    var isDefault: Bool
    var createdAt: Date
}

struct GitCommitItem: Identifiable, Hashable {
    var id: String { hash }
    var hash: String
    var shortHash: String { String(hash.prefix(7)) }
    var author: String
    var dateString: String
    var message: String
}

struct ProjectHealthResult: Hashable {
    var statusCode: Int
    var responseTimeMs: Int
    var isUp: Bool
    var statusText: String
}


struct RemoteFile: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
    var size: Int64
    var modified: Date?
    var mode: String
    var linkTarget: String = ""
}

enum RemoteError: LocalizedError {
    case notConnected
    case failed(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected"
        case .failed(let m), .parse(let m): return m
        }
    }
}

enum Formatters {
    static func uptime(_ ms: TimeInterval) -> String {
        if ms <= 0 { return "—" }
        let s = Int(ms / 1000)
        let m = s / 60
        let h = m / 60
        let d = h / 24
        if d > 0 { return "\(d)d \(h % 24)h" }
        if h > 0 { return "\(h)h \(m % 60)m" }
        return "\(m)m \(s % 60)s"
    }

    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }

    /// Decimal digits with no grouping. SwiftUI `Text` formats interpolated ints for the current locale, which turns ports and PIDs into values like 27,017.
    static func digits(_ n: Int) -> String { String(n) }

    static func bytes(_ n: Int64) -> String {
        if n < 1024 { return "\(n) B" }
        let kb = Double(n) / 1024
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.1f GB", mb / 1024)
    }

    static func parseBytes(_ raw: String) -> Int64 {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        guard !trimmed.isEmpty else { return 0 }
        let upper = trimmed.uppercased()
        var numStr = ""
        var unitStr = ""
        for ch in upper {
            if ch.isNumber || ch == "." {
                numStr.append(ch)
            } else {
                unitStr.append(ch)
            }
        }
        guard let num = Double(numStr) else { return 0 }
        if unitStr.hasPrefix("T") { return Int64(num * 1024 * 1024 * 1024 * 1024) }
        if unitStr.hasPrefix("G") { return Int64(num * 1024 * 1024 * 1024) }
        if unitStr.hasPrefix("M") { return Int64(num * 1024 * 1024) }
        if unitStr.hasPrefix("K") { return Int64(num * 1024) }
        return Int64(num)
    }
}

struct DockerHubImage: Hashable {
    var name: String
    var description: String
    var stars: Int
    var official: Bool
}

struct DockerImageSuggestion: Identifiable, Hashable {
    var name: String
    var hint: String
    var source: Source = .catalog
    enum Source: String, Hashable { case catalog, local, hub }
    var id: String { source.rawValue + ":" + name }
}

enum DockerImageCatalog {
    static let popular: [DockerImageSuggestion] = {
        var rows: [DockerImageSuggestion] = []
        func add(_ name: String, _ hint: String) {
            rows.append(.init(name: name, hint: hint))
        }
        func tagged(_ base: String, tags: [String], hint: String) {
            add(base, hint)
            for tag in tags {
                add("\(base):\(tag)", "\(hint) \(tag)")
            }
        }

        tagged("mongo", tags: ["latest", "7", "7.0", "6", "6.0", "5", "4.4"], hint: "Official MongoDB")
        add("mongo-express", "MongoDB web UI")
        add("mongo-express:latest", "MongoDB web UI")
        add("mongodb/mongodb-community-server", "MongoDB Community")
        add("mongodb/mongodb-community-server:latest", "MongoDB Community")
        add("mongodb/mongodb-community-server:7.0-ubi8", "MongoDB Community 7")
        add("bitnami/mongodb", "Bitnami MongoDB")

        tagged("nginx", tags: ["latest", "alpine", "stable"], hint: "Official Nginx")
        tagged("postgres", tags: ["latest", "16", "15", "14", "alpine"], hint: "Official PostgreSQL")
        tagged("redis", tags: ["latest", "7", "alpine"], hint: "Official Redis")
        tagged("mysql", tags: ["latest", "8", "8.0"], hint: "Official MySQL")
        tagged("mariadb", tags: ["latest", "11"], hint: "Official MariaDB")
        tagged("node", tags: ["latest", "22", "20", "lts", "alpine"], hint: "Official Node.js")
        tagged("python", tags: ["latest", "3.12", "3.11", "alpine"], hint: "Official Python")
        tagged("php", tags: ["latest", "8.3-fpm", "8.2-fpm", "apache"], hint: "Official PHP")
        tagged("golang", tags: ["latest", "1.22", "alpine"], hint: "Official Go")
        tagged("rabbitmq", tags: ["latest", "3-management"], hint: "Official RabbitMQ")
        tagged("httpd", tags: ["latest", "alpine"], hint: "Official Apache")
        tagged("ubuntu", tags: ["latest", "24.04", "22.04"], hint: "Official Ubuntu")
        tagged("debian", tags: ["latest", "bookworm", "slim"], hint: "Official Debian")
        tagged("alpine", tags: ["latest", "3.20"], hint: "Official Alpine")
        add("adminer", "Database admin UI")
        add("memcached", "Official Memcached")
        add("traefik", "Cloud native proxy")
        add("caddy", "HTTP server")
        add("portainer/portainer-ce", "Portainer CE")
        add("minio/minio", "S3-compatible storage")
        add("elasticsearch", "Elasticsearch")
        add("kibana", "Kibana")
        return rows
    }()

    static func matches(
        _ query: String,
        local: [String] = [],
        hub: [DockerHubImage] = []
    ) -> [DockerImageSuggestion] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var seen = Set<String>()
        var rows: [DockerImageSuggestion] = []

        func add(_ name: String, hint: String, source: DockerImageSuggestion.Source) {
            let key = name.lowercased()
            guard seen.insert(key).inserted else { return }
            rows.append(.init(name: name, hint: hint, source: source))
        }

        for img in local where img.lowercased().contains(q) {
            add(img, hint: "On this host", source: .local)
        }
        for item in popular {
            let n = item.name.lowercased()
            if n.hasPrefix(q) || n.contains(q) || item.hint.lowercased().contains(q) {
                add(item.name, hint: item.hint, source: .catalog)
            }
        }
        for hit in hub {
            let hint: String
            if hit.official {
                hint = hit.stars > 0 ? "Official · \(hit.stars)★" : "Official"
            } else if !hit.description.isEmpty {
                hint = String(hit.description.prefix(42))
            } else {
                hint = hit.stars > 0 ? "Docker Hub · \(hit.stars)★" : "Docker Hub"
            }
            add(hit.name, hint: hint, source: .hub)
        }

        rows.sort { a, b in
            let sa = rank(a.name, hint: a.hint, query: q, source: a.source)
            let sb = rank(b.name, hint: b.hint, query: q, source: b.source)
            if sa != sb { return sa < sb }
            return a.name.count < b.name.count
        }
        return Array(rows.prefix(8))
    }

    private static func rank(
        _ name: String,
        hint: String,
        query: String,
        source: DockerImageSuggestion.Source
    ) -> (Int, Int) {
        let n = name.lowercased()
        let sourceBoost = source == .local ? 0 : (source == .catalog ? 1 : 2)
        if n == query { return (0, sourceBoost) }
        if n.hasPrefix(query) { return (1, sourceBoost) }
        if n.contains(query) { return (2, sourceBoost) }
        if hint.lowercased().contains(query) { return (3, sourceBoost) }
        return (4, sourceBoost)
    }
}

struct ServerProcess: Identifiable, Hashable {
    var pid: Int
    var ppid: Int
    var user: String
    var stat: String
    var cpu: Double
    var memoryPercent: Double
    var rssBytes: Int64
    var vszBytes: Int64
    var threads: Int
    var name: String
    var command: String
    var readBytes: Int64 = 0
    var writeBytes: Int64 = 0
    var netSockets: Int = 0

    var id: Int { pid }

    var isZombie: Bool {
        let st = stat.uppercased()
        let cmd = command.lowercased()
        let n = name.lowercased()
        return st.contains("Z") || cmd.contains("<defunct>") || cmd.contains("(defunct)") || n.contains("defunct")
    }

    var memoryMB: Double {
        Double(rssBytes) / (1024.0 * 1024.0)
    }

    var statusDisplay: String {
        if isZombie { return "Zombie (Defunct)" }
        let s = stat.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("R") { return "Running" }
        if s.hasPrefix("S") { return "Sleeping" }
        if s.hasPrefix("D") { return "Disk Wait" }
        if s.hasPrefix("T") { return "Stopped" }
        if s.hasPrefix("I") { return "Idle" }
        return s.isEmpty ? "Active" : s
    }
}

struct TaskManagerSnapshot: Equatable {
    var processes: [ServerProcess] = []
    var totalCpu: Double = 0
    var totalRamPercent: Double = 0
    var ramUsedBytes: Int64 = 0
    var ramTotalBytes: Int64 = 0
    var diskReadBytesPerSec: Double = 0
    var diskWriteBytesPerSec: Double = 0
    var netRxBytesPerSec: Double = 0
    var netTxBytesPerSec: Double = 0
    var totalProcessesCount: Int = 0
    var zombieCount: Int = 0
    var timestamp: Date = Date()
}

struct GitCommit: Identifiable, Hashable {
    var id: String { hash }
    var hash: String
    var shortHash: String
    var author: String
    var date: String
    var message: String
    var isHEAD: Bool = false
}

struct MergeConflictInfo: Equatable {
    var hasConflicts: Bool
    var conflictedFiles: [String]
    var rawOutput: String
}

enum ConflictStrategy: String, CaseIterable, Identifiable {
    case acceptTheirs = "Accept Remote (Theirs)"
    case acceptOurs = "Accept Local (Ours)"
    case stashAndPull = "Stash Local & Pull"
    case abort = "Abort Merge"

    var id: String { rawValue }
    var description: String {
        switch self {
        case .acceptTheirs: return "Overwrites local files with remote changes from origin"
        case .acceptOurs: return "Keeps local files and completes merge commit"
        case .stashAndPull: return "Stashes uncommitted changes, pulls remote, then reapplies stash"
        case .abort: return "Cancels current merge state and reverts to pre-merge commit"
        }
    }
}

enum FixAction: Equatable {
    case installPackage(String)
    case increaseNodeMemory
    case cleanCacheAndReinstall
    case editEnv
    case none
}

struct BuildDiagnosticIssue: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var description: String
    var suggestedFix: String
    var fixAction: FixAction
    var snippet: String
}

struct ContainerCrashDiagnostic: Identifiable, Equatable {
    var id: String
    var name: String
    var type: String // "docker" or "pm2"
    var status: String
    var restarts: Int
    var exitCode: String
    var lastLogTail: String
    var possibleCause: String
    var recommendedFix: String
}

struct IdentifiableString: Identifiable, Hashable {
    var id: String { value }
    var value: String
}

struct CronJob: Identifiable, Hashable, Codable {
    var id: String
    var schedule: String
    var command: String
    var comment: String
    var isEnabled: Bool
    var rawLine: String
    var isEnvVar: Bool

    init(id: String = UUID().uuidString, schedule: String, command: String, comment: String = "", isEnabled: Bool = true, rawLine: String = "", isEnvVar: Bool = false) {
        self.id = id
        self.schedule = schedule
        self.command = command
        self.comment = comment
        self.isEnabled = isEnabled
        self.rawLine = rawLine
        self.isEnvVar = isEnvVar
    }

    var humanSchedule: String {
        let trimmed = schedule.trimmingCharacters(in: .whitespaces)
        switch trimmed {
        case "* * * * *": return "Every minute"
        case "*/2 * * * *": return "Every 2 minutes"
        case "*/5 * * * *": return "Every 5 minutes"
        case "*/10 * * * *": return "Every 10 minutes"
        case "*/15 * * * *": return "Every 15 minutes"
        case "*/30 * * * *": return "Every 30 minutes"
        case "0 * * * *": return "Every hour (at :00)"
        case "0 0 * * *", "@daily", "@midnight": return "Every day at 00:00 (midnight)"
        case "0 12 * * *": return "Every day at 12:00 (noon)"
        case "0 0 * * 0", "@weekly": return "Every Sunday at 00:00"
        case "0 0 1 * *", "@monthly": return "1st of every month at 00:00"
        case "@reboot": return "On system reboot"
        case "@hourly": return "Every hour"
        case "@yearly", "@annually": return "Every year on Jan 1st"
        default:
            let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            if parts.count == 5 {
                let min = parts[0], hr = parts[1], dom = parts[2], mon = parts[3], dow = parts[4]
                var desc = ""
                if hr != "*" { desc += "At \(hr):\(min.count == 1 ? "0" + min : min)" }
                else if min != "*" { desc += "At minute \(min)" }
                else { desc += "Every minute" }
                if dom != "*" { desc += " on day \(dom)" }
                if mon != "*" { desc += " of month \(mon)" }
                if dow != "*" { desc += " (day-of-week \(dow))" }
                return desc
            }
            return schedule
        }
    }
}

struct CronRunResult: Identifiable {
    let id = UUID()
    let command: String
    let durationMs: Int
    let exitCode: Int
    let output: String
    let timestamp: Date
}

// MARK: - Health & Uptime Monitoring Models
struct HealthAlertRule: Identifiable, Hashable, Codable {
    var id: String
    var metricName: String // "CPU Usage", "Memory Usage", "Disk Usage"
    var thresholdPercent: Double
    var isEnabled: Bool
    var isTriggered: Bool = false
    var lastTriggeredAt: Date? = nil

    init(id: String = UUID().uuidString, metricName: String, thresholdPercent: Double, isEnabled: Bool = true) {
        self.id = id
        self.metricName = metricName
        self.thresholdPercent = thresholdPercent
        self.isEnabled = isEnabled
    }
}

struct UptimeTarget: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var url: String
    var intervalSeconds: Int
    var isUp: Bool = true
    var statusCode: Int = 200
    var latencyMs: Int = 0
    var lastChecked: Date? = nil
    var sslValid: Bool = true
    var errorMessage: String = ""

    init(id: String = UUID().uuidString, name: String, url: String, intervalSeconds: Int = 30) {
        self.id = id
        self.name = name
        self.url = url
        self.intervalSeconds = intervalSeconds
    }
}

struct HealthHistoryPoint: Identifiable, Hashable {
    var id = UUID()
    var timestamp: Date
    var cpu: Double
    var ram: Double
    var disk: Double
    var connections: Int = 0
}

// MARK: - Security, Firewall & SSL Models
struct ListeningPortInfo: Identifiable, Hashable {
    var id: String { "\(protocolType):\(port):\(pid)" }
    var port: Int
    var protocolType: String
    var processName: String
    var pid: Int
    var user: String
    var bindAddress: String
}

struct UFWRuleInfo: Identifiable, Hashable {
    var id: String { "\(ruleNumber)_\(toPort)_\(action)" }
    var ruleNumber: Int
    var toPort: String
    var action: String // "ALLOW", "DENY", "REJECT", "LIMIT"
    var fromIP: String
    var v6: Bool
}

struct SSLCertInfo: Identifiable, Hashable {
    var id: String { domain }
    var domain: String
    var issuer: String
    var expiryDate: Date
    var daysRemaining: Int
    var certPath: String

    var isExpired: Bool { daysRemaining <= 0 }
    var isWarning: Bool { daysRemaining > 0 && daysRemaining <= 14 }
}

struct ServerSSLCertPair: Identifiable, Hashable {
    var id: String { "\(domain)|\(certPath)" }
    var domain: String
    var source: String // "letsencrypt" | "nginx"
    var certPath: String
    var keyPath: String
}

// MARK: - Active Sessions & Login Audit Models

struct ActiveUserSession: Identifiable, Equatable, Hashable {
    var id: String {
        let pidPart = pid.isEmpty ? "\(tty)_\(loginTime)" : pid
        let sessPart = sessionId.isEmpty ? "" : "_\(sessionId)"
        return "\(user)@\(tty):\(loginTime):\(pidPart)\(sessPart)"
    }
    var user: String
    var tty: String               // e.g. "pts/0", "tty1", "notty"
    var fromHost: String          // e.g. "192.168.1.10" or "local"
    var loginTime: String         // e.g. "17:35" or "2026-10-07 17:35"
    var idleTime: String          // e.g. "0.00s", "14m", "."
    var what: String              // e.g. "zsh", "htop", "bash"
    var pid: String               // process ID of the login shell
    var isCurrentAppSession: Bool = false
    var sessionId: String = ""

    var isNoTTY: Bool {
        let t = tty.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t == "notty" || t == "-" || t.isEmpty || t == "none"
    }

    var isRoot: Bool { user.lowercased() == "root" }
    var isIdle: Bool {
        let trimmed = idleTime.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == "." || trimmed.contains("s") || trimmed == "0" || trimmed == "0.00s" {
            return false
        }
        return true
    }
}

struct LoginAuditEntry: Identifiable, Equatable, Hashable {
    var id: String { "\(user)_\(tty)_\(loginTime)_\(logoutTime)" }
    var user: String
    var tty: String
    var fromHost: String
    var loginTime: String
    var logoutTime: String        // "still logged in", "crash", "down", or logout time
    var duration: String          // "(01:30)" or ""
    var isStillLoggedIn: Bool { logoutTime.lowercased().contains("still logged in") }
    var isSystemReboot: Bool { user.lowercased().contains("reboot") || user.lowercased().contains("shutdown") }
}

struct FailedLoginEntry: Identifiable, Equatable, Hashable {
    var id: String { "\(user)_\(source)_\(timestamp)" }
    var user: String
    var source: String
    var timestamp: String
    var message: String
}

// MARK: - Server Setup & Package Models
enum SetupCategory: String, CaseIterable, Identifiable, Codable {
    case all = "All Items"
    case maintenance = "System Maintenance"
    case devtools = "Core Dev Tools"
    case web = "Web & Reverse Proxy"
    case runtimes = "Runtimes & Containers"
    case databases = "Databases & Caching"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .maintenance: return "arrow.triangle.2.circlepath.circle"
        case .devtools: return "hammer"
        case .web: return "network"
        case .runtimes: return "cpu"
        case .databases: return "cylinder.split.1x2"
        }
    }
}

struct ServerSetupItem: Identifiable, Equatable {
    let id: String
    var name: String
    var category: SetupCategory
    var summary: String
    var icon: String
    var isInstalled: Bool = false
    var versionString: String = ""
    var serviceStatus: String? = nil // "active", "inactive", nil
    var installCommand: String
    var updateCommand: String? = nil
    var isChecking: Bool = false
}

// MARK: - Swap & Storage Expansion Models

struct SwapDeviceEntry: Identifiable, Equatable, Hashable {
    var id: String { name }
    var name: String
    var type: String
    var sizeBytes: Int64
    var usedBytes: Int64
    var priority: Int
    var isPersistedInFstab: Bool
}

struct SwapOverview: Equatable {
    var totalBytes: Int64 = 0
    var usedBytes: Int64 = 0
    var freeBytes: Int64 = 0
    var swappiness: Int = 60
    var rootAvailableBytes: Int64 = 0
    var entries: [SwapDeviceEntry] = []
}

struct SwapOperationResult: Equatable {
    var success: Bool
    var message: String
    var logs: [String] = []
}

struct DiskPartitionInfo: Identifiable, Equatable, Hashable {
    var id: String { "\(mountPoint)_\(device)" }
    var mountPoint: String
    var device: String
    var parentDisk: String
    var fsType: String
    var totalBytes: Int64
    var usedBytes: Int64
    var availBytes: Int64
    var usePercent: Double
    var diskSizeBytes: Int64
    var partSizeBytes: Int64
    var unallocatedBytes: Int64
    var isLVM: Bool
    var canExpand: Bool
}

struct PhysicalDiskInfo: Identifiable, Equatable, Hashable {
    var id: String { name }
    var name: String
    var sizeBytes: Int64
    var model: String
    var partitionsCount: Int
    var unallocatedBytes: Int64
}

struct StorageOverview: Equatable {
    var partitions: [DiskPartitionInfo] = []
    var physicalDisks: [PhysicalDiskInfo] = []
    var hasLVM: Bool = false
    var hasGrowpart: Bool = false
}

struct StorageExpandResult: Equatable {
    var success: Bool
    var message: String
    var beforeBytes: Int64 = 0
    var afterBytes: Int64 = 0
    var logs: [String] = []
}
