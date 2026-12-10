import SwiftUI

struct MongoView: View {
    @EnvironmentObject var app: AppState
    @State private var instances: [MongoInstance] = []
    @State private var selectedID = ""
    @State private var username = ""
    @State private var password = ""
    @State private var authDB = "admin"
    @State private var databases: [MongoDatabase] = []
    @State private var collections: [MongoCollection] = []
    @State private var documents: [MongoDocument] = []
    @State private var selectedDB: String?
    @State private var selectedCol: String?
    @State private var query = "{}"
    @State private var textFilter = ""
    @State private var skip = 0
    @State private var limit = 50
    @State private var total = 0
    @State private var showSystem = false
    @State private var expandedDocs: Set<String> = []
    @State private var showSuggestions = false
    @FocusState private var isQueryFocused: Bool
    @State private var loadingList = true
    @State private var loadingDBs = false
    @State private var loadingCols = false
    @State private var loadingDocs = false
    @State private var error: String?

    @State private var pane: Pane = .browse
    @State private var browseMode: MongoCommandKind = .find
    @State private var stages: [MongoAggStage] = [MongoAggStage(op: "$match", json: "{}")]

    @State private var showCreateDB = false
    @State private var showCreateCol = false
    @State private var newDBName = ""
    @State private var newDBCollection = ""
    @State private var newColName = ""
    @State private var creating = false

    @State private var shellInput = ""
    @State private var shellOutput = ""
    @State private var shellDB = "admin"
    @State private var shellBusy = false
    @State private var shellCursor: Int?
    @FocusState private var shellFocused: Bool

    @State private var history: [MongoHistoryItem] = []
    @State private var saved: [MongoSavedCommand] = []
    @State private var showHistory = false
    @State private var saveDraft: SaveDraft?
    @State private var saveTitle = ""

    // Backup & Restore State
    @State private var backups: [MongoBackupItem] = []
    @State private var loadingBackups = false
    @State private var creatingBackup = false
    @State private var restoringBackup = false
    @State private var selectedBackupTargetDB = "__all__"
    @State private var backupStatusMessage: String?

    // Performance State
    @State private var perfStats: MongoPerformanceStats = MongoPerformanceStats()
    @State private var loadingPerf = false
    @State private var settingProfiling = false
    @State private var perfTargetDB = "admin"

    // Collection Sub-Tab State
    @State private var colTab: CollectionTab = .documents
    @State private var docViewMode: DocViewMode = .json

    // Document CRUD State
    @State private var showInsertDoc = false
    @State private var insertDocJSON = "{\n  \"field\": \"value\"\n}"
    @State private var editingDoc: MongoDocument?
    @State private var editDocJSON = ""
    @State private var insertingDoc = false
    @State private var savingDoc = false

    // Explain Plan & Query Advisor State
    @State private var explainQuery = "{}"
    @State private var explainSort = "{}"
    @State private var explainResult: MongoExplainResult?
    @State private var runningExplain = false
    @State private var applyingSuggestedIndex: String?

    // Indexes Management State
    @State private var collectionIndexes: [MongoIndexDetail] = []
    @State private var loadingIndexes = false
    @State private var showCreateIndex = false
    @State private var newIndexKeys = "{ \"field\": 1 }"
    @State private var newIndexUnique = false
    @State private var newIndexSparse = false
    @State private var newIndexTTL = ""
    @State private var creatingIndex = false

    // Schema Analysis State
    @State private var schemaFields: [MongoSchemaField] = []
    @State private var schemaTotalSampled: Int = 0
    @State private var schemaSampleSize: Int = 100
    @State private var loadingSchema = false

    // Collection Storage & Health State
    @State private var colStats: MongoCollectionStats?
    @State private var loadingColStats = false
    @State private var runningMaintenance: String?
    @State private var maintenanceResult: String?

    // Slow Query Advisor State
    @State private var slowQueryForAdvisor: MongoSlowQueryItem?
    @State private var slowQueryExplain: MongoExplainResult?
    @State private var loadingSlowAdvisor = false

    // Container Logs State
    @State private var mongoLogs: [MongoLogItem] = []
    @State private var loadingLogs = false
    @State private var logsFilter = ""
    @State private var logsSeverity = "ALL"

    // User Management State
    @State private var mongoUsers: [MongoUser] = []
    @State private var loadingUsers = false
    @State private var showAddUserSheet = false
    @State private var editingUser: MongoUser? = nil
    @State private var deletingUser: MongoUser? = nil
    @State private var viewingLogsUser: MongoUser? = nil
    @State private var userLogs: [MongoLogItem] = []
    @State private var loadingUserLogs = false
    @State private var connectionModalUser: MongoUser? = nil

    private enum CollectionTab: String, CaseIterable, Identifiable {
        case documents = "Documents"
        case explain = "Explain & Advisor"
        case indexes = "Indexes"
        case schema = "Schema"
        case maintenance = "Storage & Health"
        var id: String { rawValue }
    }

    private enum DocViewMode: String, CaseIterable, Identifiable {
        case json = "JSON"
        case table = "Table"
        var id: String { rawValue }
    }

    private enum Pane: String, CaseIterable, Identifiable {
        case browse, shell, saved, backup, performance, users
        var id: String { rawValue }
        var title: String {
            switch self {
            case .browse: return "Browse"
            case .shell: return "Shell"
            case .saved: return "Saved"
            case .backup: return "Backup & Restore"
            case .performance: return "Performance"
            case .users: return "Users & Access"
            }
        }
    }


    private struct SaveDraft: Identifiable {
        let id = UUID()
        var kind: MongoCommandKind
        var command: String
        var database: String
        var collection: String
    }

    private var selected: MongoInstance? {
        instances.first(where: { $0.id == selectedID })
    }

    private var visibleDatabases: [MongoDatabase] {
        showSystem ? databases : databases.filter { !$0.isSystem }
    }

    private var visibleDocuments: [MongoDocument] {
        let needle = textFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard browseMode == .find, !needle.isEmpty else { return documents }
        return documents.filter { $0.pretty.localizedCaseInsensitiveContains(needle) }
    }

    private var collectionFieldNames: [String] {
        var set = Set<String>()
        for sf in schemaFields {
            set.insert(sf.name)
        }
        for doc in documents {
            if let data = doc.pretty.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for k in obj.keys {
                    set.insert(k)
                }
            }
        }
        var list = Array(set).filter { $0 != "_id" }.sorted()
        if set.contains("_id") || !documents.isEmpty {
            list.insert("_id", at: 0)
        }
        return list
    }

    private func applySuggestion(_ item: MongoSuggestionItem) {
        let trimmedQ = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQ == "{}" || trimmedQ.isEmpty {
            query = item.insertText
            showSuggestions = false
            return
        }

        let activeWord = MongoQuerySuggestionsDropdown.extractActiveWord(from: query)
        if !activeWord.isEmpty, let range = query.range(of: activeWord, options: .backwards) {
            query.replaceSubrange(range, with: item.insertText)
            showSuggestions = false
            return
        }

        if query.hasSuffix("}") {
            var q = query
            q.removeLast()
            let sep = q.contains(":") ? ", " : " "
            query = q + sep + item.insertText + " }"
        } else {
            query += " " + item.insertText
        }
        showSuggestions = false
    }

    private var serverKey: String {
        "\(app.username)@\(app.host):\(app.port)"
    }

    private var isAuthError: Bool {
        guard let err = error else { return false }
        let lower = err.lowercased()
        return lower.contains("requires authentication") ||
               lower.contains("authentication failed") ||
               lower.contains("not authorized") ||
               lower.contains("unauthorized")
    }

    private func friendlyErrorMessage(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("requires authentication") {
            return "Authentication Required: Access control is enabled on this MongoDB instance. Please enter your database username and password above and click Connect."
        }
        if lower.contains("authentication failed") {
            return "Authentication Failed: Check that the username, password, and authentication database ('\(authDB)') are correct."
        }
        return raw
    }

    private var canRunBrowse: Bool {
        selectedCol != nil && !selectedID.isEmpty && !loadingDocs
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                PageHeader(
                    title: "MongoDB",
                    subtitle: selected.map { "\($0.name) · \($0.image)" } ?? "Browse data in Docker MongoDB",
                    actions: AnyView(
                        HStack(spacing: 8) {
                            STTButton(title: "SSH Tunnel", symbol: "arrow.triangle.swap", kind: .outline) {
                                app.openTunnelForPort(27017, name: "MongoDB Compass")
                            }
                            STTButton(title: "History", symbol: "clock.arrow.circlepath", kind: .outline) {
                                showHistory = true
                            }
                            STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loadingList || loadingDBs) {
                                Task { await reloadAll() }
                            }
                        }
                    )
                )
                VStack(alignment: .leading, spacing: 10) {
                    if isAuthError && username.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(STT.amber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Authentication Required")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(STT.amber)
                                Text("Access control is enabled on this MongoDB instance. Please enter your database username and password below, then click Connect.")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc300)
                            }
                            Spacer()
                            STTButton(title: "Connect", symbol: "bolt.fill", kind: .primary, enabled: !selectedID.isEmpty, loading: loadingDBs) {
                                Task { await connect() }
                            }
                        }
                        .padding(10)
                        .background(Color(red: 45 / 255, green: 30 / 255, blue: 10 / 255))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.amber.opacity(0.4), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else if let error {
                        ErrorBanner(text: friendlyErrorMessage(error)) {
                            Task { await connect() }
                        }
                    }
                    toolbar
                    tabs
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)

                Group {
                    switch pane {
                    case .browse:
                        HSplitView {
                            sidebar
                                .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
                            collectionWorkbench
                                .frame(minWidth: 420)
                        }
                    case .shell:
                        shellPane
                    case .saved:
                        savedPane
                    case .backup:
                        backupPane
                    case .performance:
                        performancePane
                    case .users:
                        MongoUsersPane(
                            instance: selected,
                            databases: databases,
                            users: mongoUsers,
                            loading: loadingUsers,
                            isAuthError: isAuthError,
                            username: $username,
                            password: $password,
                            authDB: $authDB,
                            onAuthenticate: {
                                Task {
                                    await connect()
                                    if !isAuthError {
                                        await reloadUsers()
                                    }
                                }
                            },
                            onRefresh: { Task { await reloadUsers() } },
                            onAddUser: { showAddUserSheet = true },
                            onEditUser: { u in editingUser = u },
                            onDeleteUser: { u in deletingUser = u },
                            onViewLogs: { u in
                                viewingLogsUser = u
                                Task { await loadUserLogs(for: u.user) }
                            },
                            onShowConnection: { u in connectionModalUser = u }
                        )
                    }
                }
                .padding(16)
            }


            if showCreateDB { createDBModal }
            if showCreateCol { createColModal }
            if showHistory { historyModal }
            if saveDraft != nil { saveModal }
            if showInsertDoc { insertDocModal }
            if editingDoc != nil { editDocModal }
            if showCreateIndex { createIndexModal }
            if let q = slowQueryForAdvisor { slowQueryAdvisorModal(q) }

            if showAddUserSheet {
                MongoAddUserSheet(databases: databases) { user, pwd, authDB, roles, custom in
                    Task { await createUser(user: user, pwd: pwd, authDB: authDB, roles: roles, custom: custom) }
                }
            }

            if let u = editingUser {
                MongoEditUserSheet(user: u, databases: databases) { newPass, roles, custom in
                    Task { await updateUser(user: u.user, newPass: newPass, authDB: u.db, roles: roles, custom: custom) }
                }
            }

            if let u = connectionModalUser {
                MongoConnectionStringsModal(user: u, instance: selected, databases: databases)
            }

            if let u = viewingLogsUser {
                MongoUserLogsSheet(user: u, logs: userLogs, loading: loadingUserLogs) {
                    Task { await loadUserLogs(for: u.user) }
                }
            }

            if let u = deletingUser {
                deleteUserConfirmation(u)
            }
        }
        .task { await bootstrap() }
        .onAppear { loadStores() }
        .onChange(of: serverKey) { _, _ in loadStores() }
        .onChange(of: app.mongoContainerID) { _, id in
            if let id { Task { await selectContainer(id) } }
        }
        .onChange(of: pane) { _, new in
            if new == .shell {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { shellFocused = true }
            } else if new == .users {
                Task { await reloadUsers() }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("Container", selection: $selectedID) {
                if instances.isEmpty {
                    Text("No running MongoDB").tag("")
                }
                ForEach(instances) { inst in
                    Text(inst.name).tag(inst.id)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 240)
            .onChange(of: selectedID) { _, _ in
                applyInstanceDefaults()
                Task { await connect() }
            }

            if !selectedID.isEmpty {
                if !databases.isEmpty {
                    HStack(spacing: 4) {
                        Circle().fill(STT.emerald).frame(width: 6, height: 6)
                        Text("Connected")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(STT.emerald.opacity(0.12))
                    .clipShape(Capsule())
                } else if isAuthError {
                    HStack(spacing: 4) {
                        Circle().fill(STT.amber).frame(width: 6, height: 6)
                        Text("Auth Required")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.amber)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(STT.amber.opacity(0.12))
                    .clipShape(Capsule())
                }
            }

            field("User", text: $username, width: 120, placeholder: "Username", isHighlighted: isAuthError && username.isEmpty)
            secureField("Password", text: $password, width: 140, placeholder: "Password", isHighlighted: isAuthError && password.isEmpty)
            field("Auth DB", text: $authDB, width: 90, placeholder: "admin")

            STTButton(title: "Connect", symbol: "bolt.fill", kind: .primary, enabled: !selectedID.isEmpty, loading: loadingDBs) {
                Task { await connect() }
            }
            Spacer()
            Toggle("System DBs", isOn: $showSystem)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .foregroundStyle(STT.zinc400)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Pane.allCases) { item in
                Button {
                    pane = item
                } label: {
                    VStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 12, weight: pane == item ? .semibold : .medium))
                            .foregroundStyle(pane == item ? app.accent : STT.zinc500)
                        (pane == item ? app.accent : Color.clear).frame(height: 2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if pane == .browse, let db = selectedDB {
                Text(selectedCol.map { "\(db).\($0)" } ?? db)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            } else if pane == .shell {
                Text("\(shellDB)>")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
        }
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var sidebar: some View {
        STTCard(padding: 0) {
            HStack {
                Text("DATABASES").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc400)
                Spacer()
                if loadingDBs { ProgressView().controlSize(.mini) }
                plusButton(help: "Create database", enabled: !selectedID.isEmpty) {
                    newDBName = ""
                    newDBCollection = ""
                    showCreateDB = true
                }
            }
            .padding(12)
            if visibleDatabases.isEmpty && !loadingDBs {
                Text(isAuthError ? "Authentication required" : (selectedID.isEmpty ? "Select a running MongoDB container" : "No databases"))
                    .font(STT.monoSm)
                    .foregroundStyle(isAuthError ? STT.amber : STT.zinc600)
                    .padding(12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(visibleDatabases) { db in
                        Button {
                            Task { await openDB(db.name) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selectedDB == db.name ? "cylinder.split.1x2.fill" : "cylinder.split.1x2")
                                    .font(.system(size: 11))
                                    .foregroundStyle(selectedDB == db.name ? app.accent : STT.zinc500)
                                Text(db.name)
                                    .font(STT.monoSm)
                                    .foregroundStyle(selectedDB == db.name ? STT.zinc100 : STT.zinc300)
                                    .lineLimit(1)
                                Spacer()
                                Text(Formatters.bytes(db.size))
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc600)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(selectedDB == db.name ? STT.zinc800 : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if selectedDB == db.name {
                            collectionList
                        }
                    }
                }
            }
        }
    }

    private var collectionList: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("COLLECTIONS").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc600)
                Spacer()
                plusButton(help: "Create collection", enabled: selectedDB != nil) {
                    newColName = ""
                    showCreateCol = true
                }
            }
            .padding(.leading, 28)
            .padding(.trailing, 12)
            .padding(.top, 4)

            if loadingCols {
                HStack {
                    ProgressView().controlSize(.mini)
                    Text("Collections…").font(STT.monoXs).foregroundStyle(STT.zinc500)
                }
                .padding(.leading, 32)
                .padding(.vertical, 6)
            } else if collections.isEmpty {
                Text("No collections")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                    .padding(.leading, 32)
                    .padding(.vertical, 6)
            } else {
                ForEach(collections) { col in
                    Button {
                        Task { await openCol(col.name) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "tablecells")
                                .font(.system(size: 10))
                                .foregroundStyle(selectedCol == col.name ? app.accent : STT.zinc600)
                            Text(col.name)
                                .font(STT.monoSm)
                                .foregroundStyle(selectedCol == col.name ? STT.zinc100 : STT.zinc400)
                                .lineLimit(1)
                            Spacer()
                            Text("\(col.count)")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc600)
                        }
                        .padding(.leading, 28)
                        .padding(.trailing, 12)
                        .padding(.vertical, 5)
                        .background(selectedCol == col.name ? STT.zinc800.opacity(0.8) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var collectionWorkbench: some View {
        STTCard(padding: 0) {
            VStack(spacing: 0) {
                if isAuthError && databases.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(STT.amber)
                        VStack(spacing: 6) {
                            Text("MongoDB Authentication Required")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(STT.zinc100)
                            Text("This MongoDB instance has access control enabled (`--auth`). Provide your database credentials to explore databases and collections.")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 420)
                        }
                        VStack(spacing: 10) {
                            HStack(spacing: 10) {
                                field("User", text: $username, width: 140, placeholder: "Username", isHighlighted: username.isEmpty)
                                secureField("Password", text: $password, width: 140, placeholder: "Password", isHighlighted: password.isEmpty)
                            }
                            HStack(spacing: 10) {
                                field("Auth DB", text: $authDB, width: 90, placeholder: "admin")
                                STTButton(title: "Connect & Authenticate", symbol: "bolt.fill", kind: .primary, loading: loadingDBs) {
                                    Task { await connect() }
                                }
                            }
                        }
                        .padding(16)
                        .background(STT.zinc900)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                } else if selectedCol == nil {
                    VStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 36))
                            .foregroundStyle(STT.zinc600)
                        Text("Select a collection to explore")
                            .font(STT.mono)
                            .foregroundStyle(STT.zinc400)
                        Text("Browse documents, run Compass-grade performance explain, manage indexes, inspect schema, and defragment storage.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc600)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                } else {
                    collectionSubTabsBar

                    switch colTab {
                    case .documents:
                        documentsPane
                    case .explain:
                        explainAdvisorPane
                    case .indexes:
                        indexesPane
                    case .schema:
                        schemaPane
                    case .maintenance:
                        maintenancePane
                    }
                }
            }
        }
    }

    private var collectionSubTabsBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Image(systemName: "tablecells.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(app.accent)
                Text("\(selectedDB ?? "").\(selectedCol ?? "")")
                    .font(STT.monoSm)
                    .fontWeight(.semibold)
                    .foregroundStyle(STT.zinc100)
            }
            .padding(.leading, 12)

            Spacer()

            HStack(spacing: 2) {
                ForEach(CollectionTab.allCases) { tab in
                    Button {
                        colTab = tab
                        onColTabChanged(tab)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: iconFor(tab))
                                .font(.system(size: 10))
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: colTab == tab ? .semibold : .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(colTab == tab ? STT.zinc800 : Color.clear)
                        .foregroundStyle(colTab == tab ? app.accent : STT.zinc400)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.trailing, 12)
        }
        .frame(height: 38)
        .background(STT.zinc900)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private func iconFor(_ tab: CollectionTab) -> String {
        switch tab {
        case .documents: return "doc.text.magnifyingglass"
        case .explain: return "bolt.badge.clock.fill"
        case .indexes: return "key.fill"
        case .schema: return "chart.pie.fill"
        case .maintenance: return "wrench.and.screwdriver.fill"
        }
    }

    private func onColTabChanged(_ tab: CollectionTab) {
        switch tab {
        case .documents:
            break
        case .explain:
            if explainResult == nil {
                explainQuery = query.isEmpty ? "{}" : query
                Task { await runExplain() }
            }
        case .indexes:
            Task { await loadIndexes() }
        case .schema:
            if schemaFields.isEmpty {
                Task { await loadSchema() }
            }
        case .maintenance:
            Task { await loadColStats() }
        }
    }

    private var documentsPane: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                documentsSubHeader

                if browseMode == .find {
                    compassFindBar
                } else {
                    aggregateBar
                }

                if visibleDocuments.isEmpty && !loadingDocs {
                    Text(browseMode == .find && !textFilter.isEmpty ? "No documents match the filter" : "No documents in collection")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc600)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if docViewMode == .table {
                    documentsTableView
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(visibleDocuments) { doc in
                                CompassDocumentCard(
                                    doc: doc,
                                    isExpanded: expandedDocs.contains(doc.id),
                                    onToggle: {
                                        if expandedDocs.contains(doc.id) {
                                            expandedDocs.remove(doc.id)
                                        } else {
                                            expandedDocs.insert(doc.id)
                                        }
                                    },
                                    onCopy: {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(doc.pretty, forType: .string)
                                        app.showToast("Copied JSON to clipboard")
                                    },
                                    onEdit: {
                                        editingDoc = doc
                                        editDocJSON = doc.pretty
                                    },
                                    onClone: {
                                        Task { await runCloneDoc(doc) }
                                    },
                                    onDelete: {
                                        Task { await runDeleteDoc(doc) }
                                    }
                                )
                            }
                        }
                        .padding(12)
                    }
                }
            }

            if showSuggestions {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { showSuggestions = false }

                MongoQuerySuggestionsDropdown(
                    currentQuery: query,
                    collectionFields: collectionFieldNames,
                    history: history,
                    onSelect: { item in
                        applySuggestion(item)
                    },
                    onDismiss: {
                        showSuggestions = false
                    }
                )
                .padding(.top, 76)
                .padding(.leading, 50)
                .zIndex(100)
            }
        }
    }

    private var documentsSubHeader: some View {
        HStack(spacing: 12) {
            Text(docCountLabel)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)

            Button(expandedDocs.count >= visibleDocuments.count && !visibleDocuments.isEmpty ? "Collapse All" : "Expand All") {
                if expandedDocs.count >= visibleDocuments.count {
                    expandedDocs.removeAll()
                } else {
                    expandedDocs = Set(visibleDocuments.map { $0.id })
                }
            }
            .font(STT.monoXs)
            .foregroundStyle(STT.zinc500)
            .buttonStyle(.plain)

            Spacer()

            Picker("View", selection: $docViewMode) {
                Text("JSON").tag(DocViewMode.json)
                Text("Table").tag(DocViewMode.table)
            }
            .pickerStyle(.segmented)
            .frame(width: 120)

            Picker("Mode", selection: $browseMode) {
                Text("Find").tag(MongoCommandKind.find)
                Text("Aggregate").tag(MongoCommandKind.aggregate)
            }
            .pickerStyle(.segmented)
            .frame(width: 160)

            if loadingDocs { ProgressView().controlSize(.mini) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var documentsTableView: some View {
        let docs = visibleDocuments
        let sampleDicts: [[String: Any]] = docs.compactMap { d in
            if let data = d.pretty.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj
            }
            return nil
        }
        var columnsSet = Set<String>()
        for s in sampleDicts {
            for k in s.keys { columnsSet.insert(k) }
        }
        var cols = Array(columnsSet).filter { $0 != "_id" }.sorted()
        cols.insert("_id", at: 0)
        let displayCols = Array(cols.prefix(8))

        return ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                tableHeader(columns: displayCols)

                ForEach(Array(docs.enumerated()), id: \.element.id) { idx, doc in
                    let dict = idx < sampleDicts.count ? sampleDicts[idx] : [:]
                    tableRow(doc: doc, dict: dict, columns: displayCols, isEven: idx % 2 == 0)
                }
            }
            .padding(12)
        }
    }

    private func tableHeader(columns: [String]) -> some View {
        HStack(spacing: 0) {
            ForEach(columns, id: \.self) { c in
                Text(c)
                    .font(STT.monoXs)
                    .fontWeight(.semibold)
                    .foregroundStyle(STT.zinc300)
                    .frame(width: c == "_id" ? 180 : 150, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(STT.zinc800)
                    .border(STT.border, width: 0.5)
            }
            Text("Actions")
                .font(STT.monoXs)
                .fontWeight(.semibold)
                .foregroundStyle(STT.zinc300)
                .frame(width: 80, alignment: .center)
                .padding(.vertical, 8)
                .background(STT.zinc800)
                .border(STT.border, width: 0.5)
        }
    }

    private func tableRow(doc: MongoDocument, dict: [String: Any], columns: [String], isEven: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(columns, id: \.self) { c in
                tableCell(val: dict[c], isId: c == "_id")
            }

            HStack(spacing: 6) {
                Button {
                    editingDoc = doc
                    editDocJSON = doc.pretty
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(STT.cyan)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await runDeleteDoc(doc) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(STT.red.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
            .frame(width: 80, alignment: .center)
            .padding(.vertical, 6)
            .border(STT.border.opacity(0.6), width: 0.5)
        }
        .background(isEven ? STT.zinc900 : STT.zinc950)
    }

    private func tableCell(val: Any?, isId: Bool) -> some View {
        let text: String
        if let s = val as? String {
            text = s
        } else if let r = val {
            text = String(describing: r)
        } else {
            text = "—"
        }
        return Text(text)
            .font(STT.monoSm)
            .foregroundStyle(val == nil ? STT.zinc600 : STT.zinc200)
            .lineLimit(1)
            .frame(width: isId ? 180 : 150, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .border(STT.border.opacity(0.6), width: 0.5)
    }

    private var compassFindBar: some View {
        HStack(spacing: 8) {
            Text("Query")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(STT.zinc400)

            HStack(spacing: 4) {
                TextField("{ }", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(STT.zinc100)
                    .focused($isQueryFocused)
                    .onChange(of: query) { _, newQ in
                        let active = MongoQuerySuggestionsDropdown.extractActiveWord(from: newQ)
                        if !active.isEmpty && !showSuggestions {
                            showSuggestions = true
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showSuggestions.toggle()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                        .foregroundStyle(showSuggestions ? Color(red: 0.0, green: 0.75, blue: 0.65) : STT.zinc500)
                }
                .buttonStyle(.plain)
                .help("Show MongoDB query suggestions & operators")
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 160, idealWidth: 220, maxWidth: 320)
            .frame(height: 30)
            .background(Color(red: 16/255, green: 18/255, blue: 23/255))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isQueryFocused ? Color(red: 0.0, green: 0.70, blue: 0.60) : STT.zinc800, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5))

            Text("Filter")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(STT.zinc400)

            HStack(spacing: 4) {
                TextField("Contains...", text: $textFilter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(STT.zinc100)

                if !textFilter.isEmpty {
                    Button {
                        textFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc500)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 140, height: 30)
            .background(Color(red: 16/255, green: 18/255, blue: 23/255))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 5))

            Text("Limit")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(STT.zinc400)

            Menu {
                Button("20") { limit = 20; Task { await loadDocs() } }
                Button("50") { limit = 50; Task { await loadDocs() } }
                Button("100") { limit = 100; Task { await loadDocs() } }
                Button("200") { limit = 200; Task { await loadDocs() } }
            } label: {
                HStack(spacing: 4) {
                    Text("\(limit)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(STT.zinc200)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(STT.cyan)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(Color(red: 16/255, green: 18/255, blue: 23/255))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            HStack(spacing: 3) {
                Button {
                    skip = max(0, skip - limit)
                    Task { await loadDocs() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(skip > 0 && !loadingDocs ? STT.zinc300 : STT.zinc600)
                        .frame(width: 26, height: 30)
                        .background(Color(red: 22/255, green: 25/255, blue: 31/255))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(skip <= 0 || loadingDocs)

                Button {
                    skip += limit
                    Task { await loadDocs() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(skip + limit < total && !loadingDocs ? STT.zinc300 : STT.zinc600)
                        .frame(width: 26, height: 30)
                        .background(Color(red: 22/255, green: 25/255, blue: 31/255))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc800, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(skip + limit >= total || loadingDocs)
            }

            Button {
                skip = 0
                Task { await loadDocs(record: true) }
            } label: {
                HStack(spacing: 6) {
                    if loadingDocs {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text("Run")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .foregroundStyle(.white)
                .background(Color(red: 0/255, green: 163/255, blue: 137/255))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(!canRunBrowse || loadingDocs)
            .opacity(canRunBrowse ? 1.0 : 0.45)

            Button {
                explainQuery = query.isEmpty ? "{}" : query
                colTab = .explain
                Task { await runExplain() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(STT.zinc200)
                    Text("Explain")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc200)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color(red: 28/255, green: 32/255, blue: 38/255))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc700.opacity(0.8), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(!canRunBrowse)

            Button {
                insertDocJSON = "{\n  \n}"
                showInsertDoc = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(STT.zinc200)
                    Text("Insert")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc200)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color(red: 28/255, green: 32/255, blue: 38/255))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc700.opacity(0.8), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(selectedCol == nil)

            Button {
                beginSave(kind: .find, command: query.isEmpty ? "{}" : query)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(STT.zinc200)
                    Text("Save")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(STT.zinc200)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color(red: 28/255, green: 32/255, blue: 38/255))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(STT.zinc700.opacity(0.8), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(selectedCol == nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var explainAdvisorPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                labeled("Filter") {
                    TextField("{ }", text: $explainQuery)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                }
                labeled("Sort") {
                    TextField("{ }", text: $explainSort)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                        .frame(width: 140)
                }
                STTButton(title: "Explain Plan", symbol: "bolt.fill", kind: .primary, enabled: !selectedID.isEmpty && selectedCol != nil, loading: runningExplain) {
                    Task { await runExplain() }
                }
                Spacer()
            }
            .padding(12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if runningExplain {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Executing query explain with executionStats...")
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc500)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let res = explainResult {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            perfStatCard(
                                title: "Execution Time",
                                value: "\(res.executionTimeMillis) ms",
                                icon: "stopwatch",
                                color: res.executionTimeMillis < 20 ? STT.emerald : (res.executionTimeMillis < 100 ? STT.amber : STT.red)
                            )
                            perfStatCard(
                                title: "Docs Examined",
                                value: "\(res.totalDocsExamined)",
                                icon: "doc.text",
                                color: res.isCollectionScan ? STT.red : STT.zinc100
                            )
                            perfStatCard(
                                title: "Docs Returned",
                                value: "\(res.nReturned)",
                                icon: "checkmark.circle",
                                color: STT.zinc100
                            )
                            perfStatCard(
                                title: "Keys Examined",
                                value: "\(res.totalKeysExamined)",
                                icon: "key.fill",
                                color: STT.zinc100
                            )
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("EXECUTION STAGE")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                HStack(spacing: 6) {
                                    Badge(
                                        text: res.stage.isEmpty ? "UNKNOWN" : res.stage,
                                        kind: res.isCollectionScan ? .warning : .success
                                    )
                                    if let sort = res.sortStage {
                                        Badge(text: sort, kind: .warning)
                                    }
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("INDEX USED")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                Text(res.indexName ?? "None (Full Collection Scan)")
                                    .font(STT.monoSm)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(res.indexName != nil ? STT.cyan : STT.red)
                            }
                        }
                        .padding(12)
                        .background(STT.zinc900)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(app.accent)
                                Text("PERFORMANCE ADVISOR & QUERY SUGGESTIONS")
                                    .font(STT.monoXs)
                                    .tracking(0.6)
                                    .foregroundStyle(STT.zinc200)
                            }

                            if res.suggestions.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .foregroundStyle(STT.emerald)
                                    Text("Query is optimal! Covered by index with no detected bottlenecks.")
                                        .font(STT.monoSm)
                                        .foregroundStyle(STT.zinc300)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(STT.zinc900)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.3), lineWidth: 1))
                            } else {
                                ForEach(res.suggestions) { sug in
                                    suggestionCard(sug)
                                }
                            }
                        }

                        DisclosureGroup("View Raw Explain JSON") {
                            Text(res.rawPlanJSON)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(STT.zinc950)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                        }
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                    }
                    .padding(14)
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "bolt.badge.clock")
                        .font(.system(size: 32))
                        .foregroundStyle(STT.zinc600)
                    Text("No Explain Plan Generated")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc400)
                    Text("Enter query parameters above and click 'Explain Plan' to inspect execution stages and get Compass-grade index recommendations.")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
        }
    }

    private func suggestionCard(_ sug: MongoQuerySuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: sug.kind == .warning ? "exclamationmark.triangle.fill" : (sug.kind == .recommendation ? "lightbulb.fill" : "info.circle.fill"))
                    .foregroundStyle(sug.kind == .warning ? STT.amber : (sug.kind == .recommendation ? STT.cyan : STT.emerald))
                Text(sug.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Spacer()
                Badge(text: sug.kind.rawValue.uppercased(), kind: sug.kind == .warning ? .warning : .info)
            }
            Text(sug.message)
                .font(STT.monoSm)
                .foregroundStyle(STT.zinc400)

            if let keys = sug.suggestedIndexKeys {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Suggested Index:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                        Text("db.\(selectedCol ?? "col").createIndex(\(keys))")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.emerald)
                        Spacer()
                        STTButton(
                            title: "Create Suggested Index",
                            symbol: "bolt.fill",
                            kind: .primary,
                            loading: applyingSuggestedIndex == keys
                        ) {
                            Task { await createSuggestedIndex(keys: keys) }
                        }
                    }
                }
                .padding(10)
                .background(STT.zinc950)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.4), lineWidth: 1))
            }
        }
        .padding(12)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(sug.kind == .warning ? STT.amber.opacity(0.3) : STT.zinc800, lineWidth: 1))
    }

    private var indexesPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("COLLECTION INDEXES")
                    .font(STT.monoXs)
                    .tracking(0.6)
                    .foregroundStyle(STT.zinc400)
                Text("\(collectionIndexes.count) indexes")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                Spacer()
                STTButton(title: "Create Index", symbol: "plus", kind: .primary, enabled: !selectedID.isEmpty && selectedCol != nil) {
                    newIndexKeys = "{ \"field\": 1 }"
                    newIndexUnique = false
                    newIndexSparse = false
                    newIndexTTL = ""
                    showCreateIndex = true
                }
                STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .ghost, loading: loadingIndexes) {
                    Task { await loadIndexes() }
                }
            }
            .padding(12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if loadingIndexes {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Loading collection indexes…").font(STT.monoSm).foregroundStyle(STT.zinc500)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if collectionIndexes.isEmpty {
                Text("No indexes found on this collection")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc600)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(collectionIndexes) { idx in
                            indexRow(idx)
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func indexRow(_ idx: MongoIndexDetail) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "key.fill")
                .font(.system(size: 14))
                .foregroundStyle(idx.name == "_id_" ? STT.zinc500 : STT.cyan)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(idx.name)
                        .font(STT.monoSm)
                        .fontWeight(.semibold)
                        .foregroundStyle(STT.zinc100)
                    if idx.isUnique { Badge(text: "UNIQUE", kind: .info) }
                    if idx.isSparse { Badge(text: "SPARSE", kind: .outline) }
                    if idx.isTTL {
                        Badge(text: "TTL: \(idx.ttlSeconds ?? 0)s", kind: .warning)
                    }
                }
                Text(idx.keyPattern)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(idx.sizeBytes > 0 ? formatBytes(idx.sizeBytes) : "—")
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc300)
                Text("\(idx.accesses) access ops")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
            }

            if idx.name != "_id_" {
                Button {
                    Task { await runDropIndex(idx.name) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.red.opacity(0.85))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Drop this index")
            }
        }
        .padding(10)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    private var schemaPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("SCHEMA ANALYSIS")
                    .font(STT.monoXs)
                    .tracking(0.6)
                    .foregroundStyle(STT.zinc400)
                if schemaTotalSampled > 0 {
                    Text("\(schemaTotalSampled) sampled · \(schemaFields.count) fields")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
                Spacer()
                Picker("Sample", selection: $schemaSampleSize) {
                    Text("50 docs").tag(50)
                    Text("100 docs").tag(100)
                    Text("200 docs").tag(200)
                }
                .pickerStyle(.menu)
                .frame(width: 100)

                STTButton(title: "Analyze Schema", symbol: "chart.pie.fill", kind: .primary, enabled: !selectedID.isEmpty && selectedCol != nil, loading: loadingSchema) {
                    Task { await loadSchema() }
                }
            }
            .padding(12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            if loadingSchema {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Sampling collection documents and inferring schema...").font(STT.monoSm).foregroundStyle(STT.zinc500)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if schemaFields.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.pie")
                        .font(.system(size: 32))
                        .foregroundStyle(STT.zinc600)
                    Text("No Schema Analyzed Yet")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc400)
                    Text("Click 'Analyze Schema' to sample documents and inspect field types, occurrence frequencies, and values like Compass.")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(schemaFields) { field in
                            schemaFieldRow(field)
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func schemaFieldRow(_ f: MongoSchemaField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(f.name)
                    .font(STT.monoSm)
                    .fontWeight(.semibold)
                    .foregroundStyle(STT.zinc100)

                Spacer()

                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2).fill(STT.zinc800)
                            RoundedRectangle(cornerRadius: 2).fill(f.presencePercentage > 80 ? STT.emerald : STT.amber)
                                .frame(width: max(2, geo.size.width * CGFloat(min(100, f.presencePercentage) / 100)))
                        }
                    }
                    .frame(width: 60, height: 6)

                    Text("\(Int(f.presencePercentage))%")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                        .frame(width: 32, alignment: .trailing)
                }
            }

            HStack(spacing: 6) {
                ForEach(f.types, id: \.type) { t in
                    HStack(spacing: 3) {
                        Text(t.type)
                            .font(STT.monoXs)
                            .foregroundStyle(colorForType(t.type))
                        Text("(\(Int(t.percentage))%)")
                            .font(.system(size: 10))
                            .foregroundStyle(STT.zinc500)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(STT.zinc950)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }

            if !f.sampleValues.isEmpty {
                HStack(spacing: 6) {
                    Text("Samples:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                    ForEach(f.sampleValues, id: \.self) { s in
                        Text(s)
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc300)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(10)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    private func colorForType(_ t: String) -> Color {
        switch t {
        case "String": return STT.cyan
        case "Int32", "Double", "Number": return STT.amber
        case "ObjectId": return STT.emerald
        case "Date": return Color.purple
        case "Boolean": return Color.orange
        case "Array": return Color.pink
        case "Object": return Color.blue
        default: return STT.zinc400
        }
    }

    private var maintenancePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("STORAGE & HEALTH MAINTENANCE")
                    .font(STT.monoXs)
                    .tracking(0.6)
                    .foregroundStyle(STT.zinc400)
                Spacer()
                STTButton(title: "Refresh Stats", symbol: "arrow.clockwise", kind: .ghost, loading: loadingColStats) {
                    Task { await loadColStats() }
                }
            }
            .padding(12)
            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let st = colStats {
                        HStack(spacing: 10) {
                            perfStatCard(title: "Document Count", value: "\(st.count)", icon: "doc.text", color: STT.zinc100)
                            perfStatCard(title: "Data Size (Uncompressed)", value: formatBytes(st.sizeBytes), icon: "internaldrive", color: STT.zinc100)
                            perfStatCard(title: "Storage Size (On-Disk)", value: formatBytes(st.storageSizeBytes), icon: "externaldrive", color: STT.zinc100)
                            perfStatCard(title: "Free / Wasted Space", value: formatBytes(st.wastedBytes), icon: "trash.circle", color: st.wastedBytes > 10_000_000 ? STT.amber : STT.zinc100)
                        }

                        HStack(spacing: 10) {
                            perfStatCard(title: "Avg Document Size", value: "\(st.avgObjSizeBytes) bytes", icon: "scalemass", color: STT.zinc100)
                            perfStatCard(title: "Total Index Size", value: formatBytes(st.totalIndexSizeBytes), icon: "key.fill", color: STT.zinc100)
                            perfStatCard(title: "Index Count", value: "\(st.indexCount)", icon: "list.number", color: STT.zinc100)
                            perfStatCard(title: "Fragmentation Ratio", value: "\(String(format: "%.1f", st.fragmentationRatio * 100))%", icon: "gauge.with.needle", color: st.fragmentationRatio > 0.3 ? STT.amber : STT.emerald)
                        }
                    } else if loadingColStats {
                        HStack {
                            ProgressView().controlSize(.mini)
                            Text("Loading collection storage statistics...").font(STT.monoSm).foregroundStyle(STT.zinc500)
                        }
                        .padding(12)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("DEFRAGMENTATION & REPAIR ACTIONS")
                            .font(STT.monoXs)
                            .tracking(0.6)
                            .foregroundStyle(STT.zinc400)

                        maintenanceActionCard(
                            title: "Compact Collection",
                            icon: "arrow.down.right.and.arrow.up.left",
                            desc: "Rewrites collection data files and indexes in WiredTiger to release unused storage space back to the operating system.",
                            actionName: "compact"
                        )

                        maintenanceActionCard(
                            title: "Rebuild Indexes (reIndex)",
                            icon: "arrow.clockwise.circle",
                            desc: "Drops and recreates all indexes on this collection to eliminate B-tree fragmentation and optimize query speeds.",
                            actionName: "reindex"
                        )

                        maintenanceActionCard(
                            title: "Validate Collection BSON",
                            icon: "checkmark.shield",
                            desc: "Performs an in-depth scan of collection namespaces, document records, and index entries to verify BSON data consistency.",
                            actionName: "validate"
                        )
                    }

                    if let out = maintenanceResult {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Maintenance Result:")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                            Text(out)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc200)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(STT.zinc950)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private func maintenanceActionCard(title: String, icon: String, desc: String, actionName: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(app.accent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(STT.zinc100)
                Text(desc)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
            }
            Spacer()
            STTButton(
                title: "Run \(title.components(separatedBy: " ").first ?? "")",
                kind: .primary,
                enabled: !selectedID.isEmpty && selectedCol != nil,
                loading: runningMaintenance == actionName
            ) {
                Task { await runMaintenance(actionName) }
            }
        }
        .padding(12)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    private var aggregateBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("PIPELINE").font(STT.monoXs).tracking(0.6).foregroundStyle(STT.zinc500)
                Text("Stages run on the server, then skip/limit")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
                Spacer()
                Menu {
                    ForEach(MongoAggStage.operators, id: \.self) { op in
                        Button(op) {
                            stages.append(MongoAggStage(op: op, json: MongoAggStage.template(for: op)))
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                        Text("Add stage").font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .foregroundStyle(STT.zinc100)
                    .background(STT.zinc800)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc700, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                limitPager
                    STTButton(title: "Run", symbol: "play.fill", kind: .primary, enabled: canRunBrowse, loading: loadingDocs) {
                        skip = 0
                        Task { await loadDocs(record: true) }
                    }
                STTButton(title: "Save", symbol: "bookmark", kind: .outline, enabled: selectedCol != nil) {
                    if let json = try? pipelineJSON() {
                        beginSave(kind: .aggregate, command: json)
                    }
                }
            }
            ForEach($stages) { $stage in
                HStack(spacing: 8) {
                    Picker("", selection: $stage.op) {
                        ForEach(MongoAggStage.operators, id: \.self) { op in
                            Text(op).tag(op)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 130)
                    TextField("{ }", text: $stage.json)
                        .textFieldStyle(.plain)
                        .font(STT.monoSm)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(STT.zinc900)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                    Button {
                        if stages.count > 1 {
                            stages.removeAll { $0.id == stage.id }
                        } else {
                            stage.json = MongoAggStage.template(for: stage.op)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(STT.red.opacity(0.85))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Remove stage")
                }
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var limitPager: some View {
        HStack(spacing: 8) {
            Picker("Limit", selection: $limit) {
                Text("20").tag(20)
                Text("50").tag(50)
                Text("100").tag(100)
            }
            .pickerStyle(.menu)
            .frame(width: 70)
            STTButton(title: "", symbol: "chevron.left", kind: .ghost, enabled: skip > 0 && !loadingDocs) {
                skip = max(0, skip - limit)
                Task { await loadDocs() }
            }
            STTButton(title: "", symbol: "chevron.right", kind: .ghost, enabled: skip + limit < total && !loadingDocs) {
                skip += limit
                Task { await loadDocs() }
            }
        }
    }

    private var shellPane: some View {
        STTCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("MONGOSH")
                        .font(STT.monoXs)
                        .tracking(0.6)
                        .foregroundStyle(STT.zinc400)
                    Text("\(shellDB) · show dbs · use <db> · db.col.find({})")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                    Spacer()
                    if shellBusy { ProgressView().controlSize(.mini) }
                    STTButton(title: "Save", symbol: "bookmark", kind: .outline, enabled: !shellInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        beginSave(kind: .shell, command: shellInput, database: shellDB, collection: "")
                    }
                    Button("Clear") { shellOutput = "" }
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(STT.zinc500)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)

                ScrollViewReader { proxy in
                    ScrollView {
                        Text(shellOutput.isEmpty ? "Connected. Type a mongosh command below." : shellOutput)
                            .font(STT.mono)
                            .foregroundStyle(STT.zinc200)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .id("mongo-shell-end")
                    }
                    .background(STT.zinc900)
                    .onChange(of: shellOutput) { _, _ in
                        proxy.scrollTo("mongo-shell-end", anchor: .bottom)
                    }
                }

                HStack(spacing: 8) {
                    Text("\(shellDB)>")
                        .font(STT.mono)
                        .foregroundStyle(app.accent)
                        .lineLimit(1)
                        .frame(minWidth: 40, alignment: .leading)

                    TextField("db.users.find({})  ·  Tab complete, ↑ history", text: $shellInput)
                        .textFieldStyle(.plain)
                        .font(STT.mono)
                        .focused($shellFocused)
                        .onSubmit { Task { await runShell() } }
                        .onKeyPress(.upArrow) {
                            recallShell(older: true)
                            return .handled
                        }
                        .onKeyPress(.downArrow) {
                            recallShell(older: false)
                            return .handled
                        }

                    STTButton(
                        title: "Run",
                        symbol: "return",
                        kind: .primary,
                        enabled: !selectedID.isEmpty && !shellInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        loading: shellBusy
                    ) {
                        Task { await runShell() }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .overlay(alignment: .top) { STT.border.frame(height: 1) }
            }
        }
    }

    private var savedPane: some View {
        STTCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("SAVED COMMANDS")
                        .font(STT.monoXs)
                        .tracking(0.6)
                        .foregroundStyle(STT.zinc400)
                    Spacer()
                    Text("\(saved.count)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc600)
                }
                .padding(12)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                if saved.isEmpty {
                    Text("Save a find, aggregation, or shell command with a title to rerun it later")
                        .font(STT.mono)
                        .foregroundStyle(STT.zinc600)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(24)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(saved) { item in
                                savedRow(item)
                            }
                        }
                    }
                }
            }
        }
    }

    private var backupPane: some View {
        STTCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("DATABASE BACKUP & RESTORE")
                        .font(STT.monoXs)
                        .tracking(0.6)
                        .foregroundStyle(STT.zinc400)
                    Spacer()

                    Picker("Target DB", selection: $selectedBackupTargetDB) {
                        Text("All Databases").tag("__all__")
                        ForEach(visibleDatabases) { db in
                            Text(db.name).tag(db.name)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 160)

                    if let backupStatusMessage {
                        let isErr = backupStatusMessage.localizedCaseInsensitiveContains("error") || backupStatusMessage.localizedCaseInsensitiveContains("failed")
                        HStack(spacing: 4) {
                            Text(backupStatusMessage)
                                .font(STT.monoXs)
                                .foregroundStyle(isErr ? STT.red : app.accent)
                                .textSelection(.enabled)
                            if isErr {
                                STTCopyButton(text: backupStatusMessage)
                            }
                        }
                    }
                    STTButton(title: "Create Backup", symbol: "arrow.down.doc.fill", kind: .primary, enabled: !selectedID.isEmpty, loading: creatingBackup) {
                        Task { await runCreateBackup() }
                    }
                    STTButton(title: "Refresh", symbol: "arrow.clockwise", kind: .outline, loading: loadingBackups) {
                        Task { await loadBackups() }
                    }
                }
                .padding(12)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                if backups.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 32))
                            .foregroundStyle(STT.zinc600)
                        Text("No backup archives created yet")
                            .font(STT.mono)
                            .foregroundStyle(STT.zinc400)
                        Text("Click 'Create Backup' to generate a full dump of your MongoDB instance")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc600)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(backups) { item in
                                backupRow(item)
                            }
                        }
                    }
                }
            }
        }
        .task { await loadBackups() }
    }

    private func backupRow(_ item: MongoBackupItem) -> some View {
        let isEmptyArchive = item.sizeBytes <= 100
        return HStack(spacing: 12) {
            Image(systemName: "doc.zipper")
                .font(.system(size: 16))
                .foregroundStyle(isEmptyArchive ? STT.amber : STT.cyan)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc100)
                    if isEmptyArchive {
                        Badge(text: "Empty Archive", kind: .warning)
                    }
                }
                HStack(spacing: 8) {
                    Text(item.databaseName)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Text("·")
                        .foregroundStyle(STT.zinc600)
                    Text(formatBytes(item.sizeBytes))
                        .font(STT.monoXs)
                        .foregroundStyle(isEmptyArchive ? STT.amber : STT.zinc400)
                    Text("·")
                        .foregroundStyle(STT.zinc600)
                    Text(item.createdAt)
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                }
            }
            Spacer()
            STTButton(title: "Restore", symbol: "arrow.clockwise.circle", kind: .outline, enabled: !selectedID.isEmpty && !isEmptyArchive, loading: restoringBackup) {
                Task { await runRestoreBackup(item) }
            }
            .help(isEmptyArchive ? "Cannot restore: this backup archive is empty (failed dump)" : "Restore this backup")
            STTButton(title: "Delete", symbol: "trash", kind: .ghost) {
                Task { await runDeleteBackup(item) }
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var performancePane: some View {
        STTCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("PERFORMANCE & DIAGNOSTICS")
                        .font(STT.monoXs)
                        .tracking(0.6)
                        .foregroundStyle(STT.zinc400)
                    Spacer()

                    Picker("Database", selection: $perfTargetDB) {
                        if databases.isEmpty {
                            Text("admin").tag("admin")
                        }
                        ForEach(visibleDatabases) { db in
                            Text(db.name).tag(db.name)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 160)
                    .onChange(of: perfTargetDB) { _, _ in
                        Task { await loadPerformanceStats() }
                    }

                    STTButton(title: "Refresh Stats", symbol: "arrow.clockwise", kind: .ghost, loading: loadingPerf) {
                        Task { await loadPerformanceStats() }
                    }
                }
                .padding(12)
                .overlay(alignment: .bottom) { STT.border.frame(height: 1) }

                if isAuthError && databases.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(STT.amber)
                        VStack(spacing: 6) {
                            Text("Authentication Required for Diagnostics")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(STT.zinc100)
                            Text("Accessing MongoDB serverStatus, operations profiler, and slow query diagnostics requires administrative privileges. Enter your credentials in the toolbar above and click Connect.")
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc400)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 440)
                        }
                        STTButton(title: "Connect & Refresh", symbol: "bolt.fill", kind: .primary, loading: loadingPerf) {
                            Task {
                                await connect()
                                await loadPerformanceStats()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                } else {
                    ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Stat Cards Grid
                        HStack(spacing: 12) {
                            perfStatCard(title: "Active Connections", value: "\(perfStats.currentConnections) / \(perfStats.availableConnections)", icon: "network")
                            perfStatCard(title: "Total Operations", value: "\(perfStats.totalOps)", icon: "bolt.fill")
                            perfStatCard(title: "Resident Memory", value: "\(perfStats.memoryResidentMB) MB", icon: "memorychip")
                            perfStatCard(title: "Virtual Memory", value: "\(perfStats.memoryVirtualMB) MB", icon: "square.stack.3d.up")
                        }

                        // Profiler Controls
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Profiling Level Configuration (\(perfTargetDB))")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(STT.zinc200)
                            HStack(spacing: 12) {
                                Text("Mode:")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                                Button(perfStats.profilingLevel == 0 ? "[0] Off" : "0 - Off") {
                                    Task { await applyProfiling(level: 0, slowms: perfStats.slowms) }
                                }
                                .buttonStyle(.plain)
                                .font(STT.monoSm)
                                .foregroundStyle(perfStats.profilingLevel == 0 ? app.accent : STT.zinc400)

                                Button(perfStats.profilingLevel == 1 ? "[1] Slow Ops" : "1 - Slow Ops") {
                                    Task { await applyProfiling(level: 1, slowms: perfStats.slowms) }
                                }
                                .buttonStyle(.plain)
                                .font(STT.monoSm)
                                .foregroundStyle(perfStats.profilingLevel == 1 ? app.accent : STT.zinc400)

                                Button(perfStats.profilingLevel == 2 ? "[2] All Ops" : "2 - All Ops") {
                                    Task { await applyProfiling(level: 2, slowms: perfStats.slowms) }
                                }
                                .buttonStyle(.plain)
                                .font(STT.monoSm)
                                .foregroundStyle(perfStats.profilingLevel == 2 ? app.accent : STT.zinc400)

                                Spacer()
                                Text("Slow Threshold: \(perfStats.slowms) ms")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)
                            }
                            .padding(12)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                        }

                        // Slow Query Log with Advisor Trigger
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Slow Queries & Query Analysis")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(STT.zinc200)
                                Spacer()
                                Text("\(perfStats.slowQueries.count) queries recorded in \(perfTargetDB)")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                            }

                            if perfStats.slowQueries.isEmpty {
                                Text(perfStats.profilingLevel == 0 ? "Profiling is currently off. Enable Level 1 or 2 to log slow queries into system.profile." : "No slow queries recorded.")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(perfStats.slowQueries) { q in
                                        slowQueryRow(q)
                                    }
                                }
                            }
                        }

                        // Index Usage Stats
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Index Usage & Access Statistics")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(STT.zinc200)

                            if perfStats.indexes.isEmpty {
                                Text("No index usage statistics available")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(perfStats.indexes) { idx in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(idx.name)
                                                    .font(STT.monoSm)
                                                    .foregroundStyle(STT.zinc100)
                                                Text(idx.keyPattern)
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.zinc400)
                                            }
                                            Spacer()
                                            Text("\(idx.accesses) ops")
                                                .font(STT.monoSm)
                                                .foregroundStyle(idx.accesses > 0 ? STT.emerald : STT.amber)
                                        }
                                        .padding(10)
                                        .background(STT.zinc900)
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                                    }
                                }
                            }
                        }

                        // Live MongoDB Container Logs Section
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Live MongoDB Container Logs")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(STT.zinc200)
                                Spacer()
                                HStack(spacing: 8) {
                                    TextField("Filter logs...", text: $logsFilter)
                                        .textFieldStyle(.plain)
                                        .font(STT.monoSm)
                                        .padding(.horizontal, 8)
                                        .frame(width: 160, height: 26)
                                        .background(STT.zinc900)
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))

                                    Picker("Severity", selection: $logsSeverity) {
                                        Text("ALL").tag("ALL")
                                        Text("INFO").tag("I")
                                        Text("WARNING").tag("W")
                                        Text("ERROR").tag("E")
                                    }
                                    .pickerStyle(.menu)
                                    .frame(width: 90)

                                    STTButton(title: "Fetch Logs", symbol: "arrow.clockwise", kind: .ghost, loading: loadingLogs) {
                                        Task { await loadLogs() }
                                    }
                                }
                            }

                            if mongoLogs.isEmpty && !loadingLogs {
                                Text("No container logs fetched yet. Click 'Fetch Logs' to stream recent MongoDB logs.")
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc500)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(STT.zinc900)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            } else {
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 4) {
                                        ForEach(filteredLogs) { log in
                                            HStack(alignment: .top, spacing: 8) {
                                                Text(log.timestamp.prefix(19))
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.zinc600)
                                                Badge(
                                                    text: log.severity,
                                                    kind: log.severity == "E" ? .warning : (log.severity == "W" ? .warning : .outline)
                                                )
                                                Text(log.component)
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(app.accent)
                                                Text(log.message)
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(STT.zinc200)
                                                    .lineLimit(2)
                                                    .textSelection(.enabled)
                                            }
                                            .padding(.vertical, 3)
                                        }
                                    }
                                    .padding(10)
                                }
                                .frame(maxHeight: 240)
                                .background(STT.zinc900)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                            }
                        }
                    }
                    .padding(16)
                }
                }
            }
        }
        .task { await loadPerformanceStats() }
    }

    private func perfStatCard(title: String, value: String, icon: String, color: Color = STT.zinc100) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(app.accent)
            }
            Text(value)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(color)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    private func slowQueryRow(_ q: MongoSlowQueryItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Badge(text: q.op.uppercased(), kind: q.millis > 500 ? .warning : .outline)
                Text(q.ns)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc100)
                Spacer()
                Text("\(q.millis) ms")
                    .font(STT.monoSm)
                    .fontWeight(.bold)
                    .foregroundStyle(q.millis > 500 ? STT.red : STT.amber)
            }
            Text(q.command)
                .font(STT.monoXs)
                .foregroundStyle(STT.zinc400)
                .lineLimit(2)
            HStack(spacing: 12) {
                Text("Docs Examined: \(q.docsExamined)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                Text("Keys Examined: \(q.keysExamined)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc500)
                if !q.planSummary.isEmpty {
                    Text("Plan: \(q.planSummary)")
                        .font(STT.monoXs)
                        .foregroundStyle(q.planSummary.contains("COLLSCAN") ? STT.red : STT.zinc500)
                }
                Spacer()
                STTButton(title: "Optimize & Suggest Index", symbol: "lightbulb.fill", kind: .outline) {
                    slowQueryForAdvisor = q
                    Task { await runSlowAdvisor(q) }
                }
            }
        }
        .padding(10)
        .background(STT.zinc900)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func loadBackups() async {
        loadingBackups = true
        do {
            backups = try await app.session.listMongoBackups()
        } catch {
            backupStatusMessage = "Failed to list backups: \(error.localizedDescription)"
        }
        loadingBackups = false
    }

    private func runCreateBackup() async {
        guard !selectedID.isEmpty else { return }
        creatingBackup = true
        backupStatusMessage = "Creating backup..."
        do {
            let targetDB = (selectedBackupTargetDB == "__all__" || selectedBackupTargetDB.isEmpty) ? "" : selectedBackupTargetDB
            let path = try await app.session.backupMongoDatabase(containerID: selectedID, dbName: targetDB, username: username, password: password, authDB: authDB)
            backupStatusMessage = "Backup saved to \(path)"
            await loadBackups()
        } catch {
            backupStatusMessage = "Backup error: \(error.localizedDescription)"
        }
        creatingBackup = false
    }

    private func runRestoreBackup(_ item: MongoBackupItem) async {
        guard !selectedID.isEmpty else { return }
        restoringBackup = true
        backupStatusMessage = "Restoring backup \(item.name)..."
        do {
            let res = try await app.session.restoreMongoDatabase(containerID: selectedID, backupPath: item.fullPath, targetDB: item.databaseName == "All Databases" ? "" : item.databaseName, username: username, password: password, authDB: authDB)
            backupStatusMessage = res
            await reloadAll()
        } catch {
            backupStatusMessage = "Restore error: \(error.localizedDescription)"
        }
        restoringBackup = false
    }

    private func runDeleteBackup(_ item: MongoBackupItem) async {
        do {
            try await app.session.deleteMongoBackup(filePath: item.fullPath)
            await loadBackups()
        } catch {
            backupStatusMessage = "Delete error: \(error.localizedDescription)"
        }
    }

    private func loadPerformanceStats() async {
        guard !selectedID.isEmpty else { return }
        loadingPerf = true
        do {
            perfStats = try await app.session.fetchMongoPerformanceStats(containerID: selectedID, dbName: perfTargetDB, username: username, password: password, authDB: authDB)
            error = nil
        } catch {
            self.error = "Performance stats error: \(error.localizedDescription)"
        }
        loadingPerf = false
    }

    private func applyProfiling(level: Int, slowms: Int) async {
        guard !selectedID.isEmpty else { return }
        settingProfiling = true
        do {
            _ = try await app.session.setMongoProfiling(containerID: selectedID, dbName: perfTargetDB, level: level, slowms: slowms, username: username, password: password, authDB: authDB)
            await loadPerformanceStats()
        } catch {
            self.error = "Profiling error: \(error.localizedDescription)"
        }
        settingProfiling = false
    }

    private func savedRow(_ item: MongoSavedCommand) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(STT.zinc100)
                    Badge(text: item.kind.title, kind: item.kind == .aggregate ? .info : .outline)
                    if !item.database.isEmpty {
                        Text(item.collection.isEmpty ? item.database : "\(item.database).\(item.collection)")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc500)
                    }
                }
                Text(item.mongosh)
                    .font(STT.monoSm)
                    .foregroundStyle(STT.zinc400)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            STTButton(title: "Run", symbol: "play.fill", kind: .primary, enabled: !selectedID.isEmpty, loading: loadingDocs || shellBusy) {
                Task { await executeSaved(item) }
            }
            Button {
                saved.removeAll { $0.id == item.id }
                MongoCommandStore.saveSaved(saved, key: MongoCommandStore.savedKey(serverKey))
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(STT.red.opacity(0.85))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Delete saved command")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
    }

    private var createDBModal: some View {
        STTModal(
            title: "Create database",
            subtitle: "MongoDB creates a database when you add the first collection",
            width: 480,
            height: 280,
            onClose: { showCreateDB = false }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                STTField(label: "Database name", text: $newDBName, placeholder: "myapp")
                STTField(label: "First collection (table)", text: $newDBCollection, placeholder: "users")
                Spacer()
                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { showCreateDB = false }
                    STTButton(
                        title: "Create",
                        symbol: "plus",
                        kind: .primary,
                        enabled: !newDBName.trimmingCharacters(in: .whitespaces).isEmpty
                            && !newDBCollection.trimmingCharacters(in: .whitespaces).isEmpty,
                        loading: creating
                    ) {
                        Task { await createDatabase() }
                    }
                }
            }
            .padding(16)
        }
        .zIndex(20)
    }

    private var createColModal: some View {
        STTModal(
            title: "Create collection",
            subtitle: selectedDB.map { "In database \($0)" } ?? "Select a database first",
            width: 440,
            height: 220,
            onClose: { showCreateCol = false }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                STTField(label: "Collection name (table)", text: $newColName, placeholder: "orders")
                Spacer()
                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { showCreateCol = false }
                    STTButton(
                        title: "Create",
                        symbol: "plus",
                        kind: .primary,
                        enabled: selectedDB != nil && !newColName.trimmingCharacters(in: .whitespaces).isEmpty,
                        loading: creating
                    ) {
                        Task { await createCollection() }
                    }
                }
            }
            .padding(16)
        }
        .zIndex(20)
    }

    private var historyModal: some View {
        STTModal(
            title: "MongoDB history",
            subtitle: "Find, aggregation, and shell commands from this server",
            width: 720,
            height: 540,
            onClose: { showHistory = false }
        ) {
            MongoHistoryPanel(
                items: history,
                onRun: { item in
                    showHistory = false
                    Task { await executeHistory(item) }
                },
                onSave: { item in
                    showHistory = false
                    beginSave(kind: item.kind, command: item.command, database: item.database, collection: item.collection)
                },
                onClear: {
                    history = []
                    MongoCommandStore.saveHistory(history, key: MongoCommandStore.historyKey(serverKey))
                }
            )
        }
        .zIndex(20)
    }

    private var saveModal: some View {
        STTModal(
            title: "Save command",
            subtitle: "Give it a title so you can run it anytime",
            width: 520,
            height: 300,
            onClose: { saveDraft = nil; saveTitle = "" }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                STTField(label: "Title", text: $saveTitle, placeholder: "Active users in India")
                if let draft = saveDraft {
                    Text(MongoCommandStore.mongosh(kind: draft.kind, collection: draft.collection, payload: draft.command))
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc400)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc900)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                }
                Spacer()
                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { saveDraft = nil; saveTitle = "" }
                    STTButton(
                        title: "Save",
                        symbol: "bookmark.fill",
                        kind: .primary,
                        enabled: !saveTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        commitSave()
                    }
                }
            }
            .padding(16)
        }
        .zIndex(30)
    }

    private var insertDocModal: some View {
        STTModal(
            title: "Insert Document",
            subtitle: "Into \(selectedDB ?? "").\(selectedCol ?? "")",
            width: 560,
            height: 440,
            onClose: { showInsertDoc = false }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("JSON Document (or array of documents):")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)

                CodeEditorView(
                    text: $insertDocJSON,
                    language: .json,
                    fontSize: 11.5,
                    showLineNumbers: true
                )
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                Spacer()

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { showInsertDoc = false }
                    STTButton(
                        title: "Insert Document",
                        symbol: "plus.circle.fill",
                        kind: .primary,
                        enabled: !insertDocJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        loading: insertingDoc
                    ) {
                        Task { await runInsertDoc() }
                    }
                }
            }
            .padding(16)
        }
        .zIndex(25)
    }

    private var editDocModal: some View {
        STTModal(
            title: "Edit Document",
            subtitle: "ID: \(editingDoc?.objectID ?? "")",
            width: 580,
            height: 480,
            onClose: { editingDoc = nil }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Update document content:")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc400)

                CodeEditorView(
                    text: $editDocJSON,
                    language: .json,
                    fontSize: 11.5,
                    showLineNumbers: true
                )
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                Spacer()

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { editingDoc = nil }
                    STTButton(
                        title: "Save Changes",
                        symbol: "checkmark.circle.fill",
                        kind: .primary,
                        enabled: !editDocJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        loading: savingDoc
                    ) {
                        Task { await runUpdateDoc() }
                    }
                }
            }
            .padding(16)
        }
        .zIndex(25)
    }

    private var createIndexModal: some View {
        STTModal(
            title: "Create Index",
            subtitle: "On collection \(selectedDB ?? "").\(selectedCol ?? "")",
            width: 500,
            height: 380,
            onClose: { showCreateIndex = false }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                STTField(label: "Index Keys (JSON)", text: $newIndexKeys, placeholder: "{ \"email\": 1, \"status\": 1 }")

                Toggle("Unique Index", isOn: $newIndexUnique)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                Toggle("Sparse Index", isOn: $newIndexSparse)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc300)

                STTField(label: "TTL Expiration (seconds, optional)", text: $newIndexTTL, placeholder: "e.g. 3600")

                Spacer()

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { showCreateIndex = false }
                    STTButton(
                        title: "Create Index",
                        symbol: "plus",
                        kind: .primary,
                        enabled: !newIndexKeys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        loading: creatingIndex
                    ) {
                        Task { await runCreateIndex() }
                    }
                }
            }
            .padding(16)
        }
        .zIndex(25)
    }

    private func slowQueryAdvisorModal(_ q: MongoSlowQueryItem) -> some View {
        STTModal(
            title: "Slow Query Optimization Advisor",
            subtitle: "\(q.ns) · Execution time: \(q.millis) ms",
            width: 620,
            height: 480,
            onClose: { slowQueryForAdvisor = nil; slowQueryExplain = nil }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Command:")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Text(q.command)
                        .font(STT.monoSm)
                        .foregroundStyle(STT.zinc200)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(STT.zinc900)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                }

                HStack(spacing: 12) {
                    Text("Docs Examined: \(q.docsExamined)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Text("Keys Examined: \(q.keysExamined)")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc400)
                    Text("Plan: \(q.planSummary)")
                        .font(STT.monoXs)
                        .foregroundStyle(q.planSummary.contains("COLLSCAN") ? STT.red : STT.zinc400)
                }

                if loadingSlowAdvisor {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("Analyzing query execution and generating index recommendations...")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                    }
                    .padding(16)
                } else if let exp = slowQueryExplain {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ADVISOR RECOMMENDATIONS")
                            .font(STT.monoXs)
                            .tracking(0.6)
                            .foregroundStyle(app.accent)

                        ForEach(exp.suggestions) { sug in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: sug.kind == .warning ? "exclamationmark.triangle.fill" : "lightbulb.fill")
                                        .foregroundStyle(sug.kind == .warning ? STT.amber : STT.cyan)
                                    Text(sug.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(STT.zinc100)
                                }
                                Text(sug.message)
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.zinc400)

                                if let keys = sug.suggestedIndexKeys {
                                    HStack {
                                        Text("Index keys: \(keys)")
                                            .font(STT.monoSm)
                                            .foregroundStyle(STT.emerald)
                                        Spacer()
                                        STTButton(
                                            title: "Create Index",
                                            symbol: "bolt.fill",
                                            kind: .primary,
                                            loading: applyingSuggestedIndex == keys
                                        ) {
                                            Task { await applyIndexFromAdvisor(ns: q.ns, keys: keys) }
                                        }
                                    }
                                    .padding(8)
                                    .background(STT.zinc950)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.emerald.opacity(0.4), lineWidth: 1))
                                }
                            }
                            .padding(10)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                        }
                    }
                }

                Spacer()
                HStack {
                    Spacer()
                    STTButton(title: "Close", kind: .ghost) {
                        slowQueryForAdvisor = nil
                        slowQueryExplain = nil
                    }
                }
            }
            .padding(16)
        }
        .zIndex(30)
    }


    private var docCountLabel: String {
        if total <= 0 { return "\(visibleDocuments.count) shown" }
        let start = skip + 1
        let end = min(skip + documents.count, total)
        if browseMode == .find && !textFilter.isEmpty {
            return "\(visibleDocuments.count) / \(documents.count) on this page · \(total) total"
        }
        return "\(start)–\(end) of \(total)"
    }

    private func plusButton(help: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(enabled ? app.accent : STT.zinc600)
                .frame(width: 22, height: 22)
                .background(STT.zinc800)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private func field(_ label: String, text: Binding<String>, width: CGFloat, placeholder: String = "", isHighlighted: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(label).font(STT.monoXs).foregroundStyle(isHighlighted ? STT.amber : STT.zinc500)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(STT.monoSm)
                .padding(.horizontal, 8)
                .frame(width: width, height: 28)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(isHighlighted ? STT.amber.opacity(0.85) : STT.zinc800, lineWidth: 1))
                .onSubmit { Task { await connect() } }
        }
    }

    private func secureField(_ label: String, text: Binding<String>, width: CGFloat, placeholder: String = "", isHighlighted: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(label).font(STT.monoXs).foregroundStyle(isHighlighted ? STT.amber : STT.zinc500)
            SecureField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(STT.monoSm)
                .padding(.horizontal, 8)
                .frame(width: width, height: 28)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(isHighlighted ? STT.amber.opacity(0.85) : STT.zinc800, lineWidth: 1))
                .onSubmit { Task { await connect() } }
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).font(STT.monoXs).foregroundStyle(STT.zinc500)
            content()
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(STT.zinc900)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
        }
    }

    private func preview(_ text: String) -> String {
        let line = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        if line.count <= 180 { return line }
        return String(line.prefix(180)) + "…"
    }

    private func loadStores() {
        history = MongoCommandStore.loadHistory(MongoCommandStore.historyKey(serverKey))
        saved = MongoCommandStore.loadSaved(MongoCommandStore.savedKey(serverKey))
    }

    private func recordHistory(kind: MongoCommandKind, command: String, database: String? = nil, collection: String? = nil) {
        MongoCommandStore.pushHistory(
            kind: kind,
            command: command,
            database: database ?? selectedDB ?? shellDB,
            collection: collection ?? selectedCol ?? "",
            onto: &history,
            key: MongoCommandStore.historyKey(serverKey)
        )
    }

    private func beginSave(kind: MongoCommandKind, command: String, database: String? = nil, collection: String? = nil) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        saveTitle = ""
        saveDraft = SaveDraft(
            kind: kind,
            command: cmd,
            database: database ?? selectedDB ?? shellDB,
            collection: collection ?? (kind == .shell ? "" : selectedCol ?? "")
        )
    }

    private func commitSave() {
        guard let draft = saveDraft else { return }
        let title = saveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let item = MongoSavedCommand(
            id: UUID().uuidString,
            title: title,
            kind: draft.kind,
            command: draft.command,
            database: draft.database,
            collection: draft.collection,
            createdAt: Date()
        )
        MongoCommandStore.upsertSaved(item, onto: &saved, key: MongoCommandStore.savedKey(serverKey))
        saveDraft = nil
        saveTitle = ""
        app.showToast("Saved “\(title)”")
    }

    private func pipelineJSON() throws -> String {
        var arr: [[String: Any]] = []
        for stage in stages {
            let json = stage.json.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !json.isEmpty else { continue }
            arr.append([stage.op: try parseJSONValue(json)])
        }
        let data = try JSONSerialization.data(withJSONObject: arr, options: [.sortedKeys])
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func parseJSONValue(_ text: String) throws -> Any {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(t) { return n }
        if t == "true" { return true }
        if t == "false" { return false }
        if t == "null" { return NSNull() }
        guard let data = t.data(using: .utf8) else {
            throw RemoteError.failed("Invalid JSON in pipeline stage")
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw RemoteError.failed("Invalid JSON in pipeline stage: \(t)")
        }
    }

    private func applyStages(from pipeline: String) {
        guard let data = pipeline.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !arr.isEmpty else {
            stages = [MongoAggStage(op: "$match", json: "{}")]
            return
        }
        stages = arr.compactMap { row in
            guard let op = row.keys.first, let value = row[op] else { return nil }
            let json: String
            if let encoded = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]),
               let text = String(data: encoded, encoding: .utf8) {
                json = text
            } else {
                json = "{}"
            }
            return MongoAggStage(op: op, json: json)
        }
        if stages.isEmpty {
            stages = [MongoAggStage(op: "$match", json: "{}")]
        }
    }

    private func bootstrap() async {
        await reloadAll()
        if let id = app.mongoContainerID {
            await selectContainer(id)
        }
    }

    private func reloadAll() async {
        loadingList = true
        defer { loadingList = false }
        do {
            instances = try await app.session.fetchMongoInstances()
            error = nil
            app.setMongoRunning(!instances.isEmpty)
            if selectedID.isEmpty {
                if let preferred = instances.first(where: { $0.id == app.mongoContainerID })
                    ?? instances.first {
                    selectedID = preferred.id
                    applyInstanceDefaults()
                    await connect()
                }
            } else if instances.contains(where: { $0.id == selectedID }) {
                applyInstanceDefaults(keepCreds: true)
                await connect()
            } else {
                selectedID = instances.first?.id ?? ""
                if !selectedID.isEmpty {
                    applyInstanceDefaults()
                    await connect()
                }
            }
        } catch {
            self.error = error.localizedDescription
            instances = []
        }
    }

    private func selectContainer(_ id: String) async {
        if instances.isEmpty {
            await reloadAll()
        }
        guard instances.contains(where: { $0.id == id }) else { return }
        selectedID = id
        applyInstanceDefaults()
        await connect()
    }

    private func applyInstanceDefaults(keepCreds: Bool = false) {
        guard let inst = selected else { return }
        let srvKey = app.currentServerKey
        if let saved = MongoCredentialStore.get(serverId: srvKey, instanceId: inst.id) {
            username = saved.username
            password = saved.password
            authDB = saved.authDB.isEmpty ? (inst.authDB.isEmpty ? "admin" : inst.authDB) : saved.authDB
        } else if !inst.username.isEmpty {
            username = inst.username
            password = inst.password
            authDB = inst.authDB.isEmpty ? "admin" : inst.authDB
            MongoCredentialStore.save(username: username, password: password, authDB: authDB, serverId: srvKey, instanceId: inst.id)
        } else if !keepCreds {
            username = ""
            password = ""
            authDB = inst.authDB.isEmpty ? "admin" : inst.authDB
        }
    }

    private func connect() async {
        guard !selectedID.isEmpty else { return }
        loadingDBs = true
        collections = []
        documents = []
        selectedDB = nil
        selectedCol = nil
        skip = 0
        defer { loadingDBs = false }
        do {
            databases = try await app.session.mongoListDatabases(
                container: selectedID,
                username: username,
                password: password,
                authDB: authDB
            )
            error = nil
            if !username.isEmpty || !password.isEmpty {
                MongoCredentialStore.save(
                    username: username,
                    password: password,
                    authDB: authDB,
                    serverId: app.currentServerKey,
                    instanceId: selectedID
                )
            }
            app.log("Mongo connected \(selected?.name ?? selectedID)")
            if let first = visibleDatabases.first {
                await openDB(first.name)
            } else {
                shellDB = authDB.isEmpty ? "admin" : authDB
            }
            if pane == .users {
                await reloadUsers()
            } else if pane == .performance {
                await loadPerformanceStats()
            }
        } catch {
            databases = []
            self.error = error.localizedDescription
        }
    }

    private func openDB(_ name: String, autoOpen: Bool = true) async {
        selectedDB = name
        shellDB = name
        selectedCol = nil
        documents = []
        collections = []
        loadingCols = true
        defer { loadingCols = false }
        do {
            collections = try await app.session.mongoListCollections(
                container: selectedID,
                database: name,
                username: username,
                password: password,
                authDB: authDB
            )
            error = nil
            if autoOpen, let first = collections.first {
                await openCol(first.name)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openCol(_ name: String, record: Bool = false) async {
        selectedCol = name
        colTab = .documents
        explainResult = nil
        schemaFields = []
        colStats = nil
        skip = 0
        await loadDocs(record: record)
    }

    private func loadDocs(record: Bool = false) async {
        guard let db = selectedDB, let col = selectedCol else { return }
        loadingDocs = true
        defer { loadingDocs = false }
        do {
            let result: (total: Int, docs: [MongoDocument])
            if browseMode == .aggregate {
                let pipeline = try pipelineJSON()
                result = try await app.session.mongoAggregate(
                    container: selectedID,
                    database: db,
                    collection: col,
                    pipeline: pipeline,
                    skip: skip,
                    limit: limit,
                    username: username,
                    password: password,
                    authDB: authDB
                )
                if record {
                    recordHistory(kind: .aggregate, command: pipeline, database: db, collection: col)
                }
            } else {
                result = try await app.session.mongoFind(
                    container: selectedID,
                    database: db,
                    collection: col,
                    query: query,
                    skip: skip,
                    limit: limit,
                    username: username,
                    password: password,
                    authDB: authDB
                )
                if record {
                    recordHistory(kind: .find, command: query.isEmpty ? "{}" : query, database: db, collection: col)
                }
            }
            total = result.total
            documents = result.docs
            if let firstID = result.docs.first?.id {
                expandedDocs = [firstID]
            } else {
                expandedDocs = []
            }
            error = nil
        } catch {
            documents = []
            total = 0
            self.error = error.localizedDescription
        }
    }

    private func createDatabase() async {
        let db = newDBName.trimmingCharacters(in: .whitespacesAndNewlines)
        let col = newDBCollection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selectedID.isEmpty, !db.isEmpty, !col.isEmpty else { return }
        creating = true
        defer { creating = false }
        do {
            try await app.session.mongoCreateDatabase(
                container: selectedID,
                name: db,
                collection: col,
                username: username,
                password: password,
                authDB: authDB
            )
            showCreateDB = false
            app.showToast("Created \(db).\(col)")
            app.log("Mongo create db \(db)")
            databases = try await app.session.mongoListDatabases(
                container: selectedID,
                username: username,
                password: password,
                authDB: authDB
            )
            error = nil
            await openDB(db)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func createCollection() async {
        let col = newColName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selectedID.isEmpty, let db = selectedDB, !col.isEmpty else { return }
        creating = true
        defer { creating = false }
        do {
            try await app.session.mongoCreateCollection(
                container: selectedID,
                database: db,
                name: col,
                username: username,
                password: password,
                authDB: authDB
            )
            showCreateCol = false
            app.showToast("Created collection \(col)")
            app.log("Mongo create collection \(db).\(col)")
            collections = try await app.session.mongoListCollections(
                container: selectedID,
                database: db,
                username: username,
                password: password,
                authDB: authDB
            )
            error = nil
            await openCol(col)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runShell(command: String? = nil) async {
        let cmd = (command ?? shellInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !selectedID.isEmpty, !shellBusy else { return }
        if command == nil { shellInput = "" }
        shellCursor = nil
        recordHistory(kind: .shell, command: cmd, database: shellDB, collection: "")
        appendShell("\(shellDB)> \(cmd)\n")

        let lower = cmd.lowercased()
        if lower == "clear" || lower == "cls" {
            shellOutput = ""
            return
        }
        if lower == "help" {
            appendShell(Self.shellHelp)
            return
        }
        if lower == "show dbs" || lower == "show databases" {
            await shellShowDBs()
            return
        }
        if lower == "show collections" || lower == "show tables" {
            await shellShowCollections()
            return
        }
        if let db = Self.parseUse(cmd) {
            shellDB = db
            appendShell("switched to db \(db)\n")
            return
        }

        shellBusy = true
        defer { shellBusy = false }
        do {
            let out = try await app.session.mongoShellEval(
                container: selectedID,
                database: shellDB,
                code: cmd,
                username: username,
                password: password,
                authDB: authDB
            )
            appendShell((out.isEmpty ? "ok" : out) + "\n")
            error = nil
        } catch {
            appendShell(error.localizedDescription + "\n")
        }
        shellFocused = true
    }

    private func shellShowDBs() async {
        shellBusy = true
        defer { shellBusy = false }
        do {
            let list = try await app.session.mongoListDatabases(
                container: selectedID,
                username: username,
                password: password,
                authDB: authDB
            )
            let lines = list.map { "\($0.name)\t\(Formatters.bytes($0.size))" }.joined(separator: "\n")
            appendShell((lines.isEmpty ? "(none)" : lines) + "\n")
            databases = list
            error = nil
        } catch {
            appendShell(error.localizedDescription + "\n")
        }
    }

    private func shellShowCollections() async {
        shellBusy = true
        defer { shellBusy = false }
        do {
            let list = try await app.session.mongoListCollections(
                container: selectedID,
                database: shellDB,
                username: username,
                password: password,
                authDB: authDB
            )
            let lines = list.map { "\($0.name)\t\($0.count)" }.joined(separator: "\n")
            appendShell((lines.isEmpty ? "(none)" : lines) + "\n")
            if selectedDB == shellDB { collections = list }
            error = nil
        } catch {
            appendShell(error.localizedDescription + "\n")
        }
    }

    private func appendShell(_ text: String) {
        shellOutput += text
        if shellOutput.count > 180_000 {
            shellOutput = String(shellOutput.suffix(140_000))
        }
    }

    private func recallShell(older: Bool) {
        let cmds = history.filter { $0.kind == .shell }.map(\.command)
        guard !cmds.isEmpty else { return }
        if older {
            let next = min((shellCursor ?? -1) + 1, cmds.count - 1)
            shellCursor = next
            shellInput = cmds[next]
        } else if let cursor = shellCursor {
            if cursor == 0 {
                shellCursor = nil
                shellInput = ""
            } else {
                shellCursor = cursor - 1
                shellInput = cmds[cursor - 1]
            }
        }
    }

    private func executeHistory(_ item: MongoHistoryItem) async {
        await execute(kind: item.kind, command: item.command, database: item.database, collection: item.collection)
    }

    private func executeSaved(_ item: MongoSavedCommand) async {
        await execute(kind: item.kind, command: item.command, database: item.database, collection: item.collection)
    }

    private func execute(kind: MongoCommandKind, command: String, database: String, collection: String) async {
        switch kind {
        case .shell:
            pane = .shell
            if !database.isEmpty { shellDB = database }
            await runShell(command: command)
        case .find:
            pane = .browse
            browseMode = .find
            query = command
            await focusBrowse(database: database, collection: collection)
        case .aggregate:
            pane = .browse
            browseMode = .aggregate
            applyStages(from: command)
            await focusBrowse(database: database, collection: collection)
        }
    }

    private func focusBrowse(database: String, collection: String) async {
        if !database.isEmpty, selectedDB != database {
            await openDB(database, autoOpen: collection.isEmpty)
        }
        if !collection.isEmpty, selectedCol != collection {
            await openCol(collection, record: true)
        } else {
            skip = 0
            await loadDocs(record: true)
        }
    }

    private static func parseUse(_ cmd: String) -> String? {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "use" else { return nil }
        var name = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("(") && name.hasSuffix(")") {
            name = String(name.dropFirst().dropLast())
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return name.isEmpty ? nil : name
    }

    private static let shellHelp = """
    show dbs                  list databases
    show collections          list collections in the current db
    use <db>                  switch database
    db.users.find({})         query a collection
    db.users.aggregate([...]) run a pipeline
    db.createCollection("x")  create a collection
    clear                     clear this output
    Save a command with a title from Save — rerun it anytime from Saved.
    """

    private func runExplain() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        runningExplain = true
        defer { runningExplain = false }
        do {
            explainResult = try await app.session.mongoExplain(
                container: selectedID,
                database: db,
                collection: col,
                query: explainQuery,
                sort: explainSort,
                username: username,
                password: password,
                authDB: authDB
            )
        } catch {
            self.error = "Explain error: \(error.localizedDescription)"
        }
    }

    private func createSuggestedIndex(keys: String) async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        applyingSuggestedIndex = keys
        defer { applyingSuggestedIndex = nil }
        do {
            let res = try await app.session.mongoCreateIndex(
                container: selectedID,
                database: db,
                collection: col,
                keysJSON: keys,
                username: username,
                password: password,
                authDB: authDB
            )
            app.showToast("Created index \(res)")
            await loadIndexes()
            await runExplain()
        } catch {
            self.error = "Create index error: \(error.localizedDescription)"
        }
    }

    private func loadIndexes() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        loadingIndexes = true
        defer { loadingIndexes = false }
        do {
            collectionIndexes = try await app.session.mongoListCollectionIndexes(
                container: selectedID,
                database: db,
                collection: col,
                username: username,
                password: password,
                authDB: authDB
            )
        } catch {
            self.error = "List indexes error: \(error.localizedDescription)"
        }
    }

    private func runCreateIndex() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        creatingIndex = true
        defer { creatingIndex = false }
        do {
            let ttlVal = Int(newIndexTTL.trimmingCharacters(in: .whitespaces))
            let name = try await app.session.mongoCreateIndex(
                container: selectedID,
                database: db,
                collection: col,
                keysJSON: newIndexKeys,
                unique: newIndexUnique,
                sparse: newIndexSparse,
                ttlSeconds: ttlVal,
                username: username,
                password: password,
                authDB: authDB
            )
            showCreateIndex = false
            app.showToast("Created index \(name)")
            await loadIndexes()
        } catch {
            self.error = "Create index error: \(error.localizedDescription)"
        }
    }

    private func runDropIndex(_ name: String) async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        do {
            _ = try await app.session.mongoDropIndex(
                container: selectedID,
                database: db,
                collection: col,
                indexName: name,
                username: username,
                password: password,
                authDB: authDB
            )
            app.showToast("Dropped index \(name)")
            await loadIndexes()
        } catch {
            self.error = "Drop index error: \(error.localizedDescription)"
        }
    }

    private func loadSchema() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        loadingSchema = true
        defer { loadingSchema = false }
        do {
            let res = try await app.session.mongoAnalyzeSchema(
                container: selectedID,
                database: db,
                collection: col,
                sampleSize: schemaSampleSize,
                username: username,
                password: password,
                authDB: authDB
            )
            schemaTotalSampled = res.totalSampled
            schemaFields = res.fields
        } catch {
            self.error = "Schema analysis error: \(error.localizedDescription)"
        }
    }

    private func loadColStats() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        loadingColStats = true
        defer { loadingColStats = false }
        do {
            colStats = try await app.session.mongoCollectionStats(
                container: selectedID,
                database: db,
                collection: col,
                username: username,
                password: password,
                authDB: authDB
            )
        } catch {
            self.error = "Collection stats error: \(error.localizedDescription)"
        }
    }

    private func runMaintenance(_ action: String) async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        runningMaintenance = action
        defer { runningMaintenance = nil }
        do {
            let res = try await app.session.mongoCollectionMaintenance(
                container: selectedID,
                database: db,
                collection: col,
                action: action,
                username: username,
                password: password,
                authDB: authDB
            )
            maintenanceResult = res
            app.showToast("\(action.capitalized) finished successfully")
            await loadColStats()
        } catch {
            self.error = "\(action.capitalized) failed: \(error.localizedDescription)"
        }
    }

    private func runInsertDoc() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        insertingDoc = true
        defer { insertingDoc = false }
        do {
            _ = try await app.session.mongoInsertDocument(
                container: selectedID,
                database: db,
                collection: col,
                docJSON: insertDocJSON,
                username: username,
                password: password,
                authDB: authDB
            )
            showInsertDoc = false
            app.showToast("Document inserted")
            await loadDocs(record: false)
        } catch {
            self.error = "Insert error: \(error.localizedDescription)"
        }
    }

    private func runUpdateDoc() async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty, let doc = editingDoc else { return }
        savingDoc = true
        defer { savingDoc = false }
        do {
            _ = try await app.session.mongoUpdateDocument(
                container: selectedID,
                database: db,
                collection: col,
                idString: doc.objectID,
                docJSON: editDocJSON,
                username: username,
                password: password,
                authDB: authDB
            )
            editingDoc = nil
            app.showToast("Document updated")
            await loadDocs(record: false)
        } catch {
            self.error = "Update error: \(error.localizedDescription)"
        }
    }

    private func runDeleteDoc(_ doc: MongoDocument) async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        do {
            _ = try await app.session.mongoDeleteDocument(
                container: selectedID,
                database: db,
                collection: col,
                idString: doc.objectID,
                username: username,
                password: password,
                authDB: authDB
            )
            app.showToast("Document deleted")
            await loadDocs(record: false)
        } catch {
            self.error = "Delete error: \(error.localizedDescription)"
        }
    }

    private func runCloneDoc(_ doc: MongoDocument) async {
        guard let db = selectedDB, let col = selectedCol, !selectedID.isEmpty else { return }
        var json = doc.pretty
        if let data = json.data(using: .utf8),
           var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            dict.removeValue(forKey: "_id")
            if let enc = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
               let encStr = String(data: enc, encoding: .utf8) {
                json = encStr
            }
        }
        do {
            _ = try await app.session.mongoInsertDocument(
                container: selectedID,
                database: db,
                collection: col,
                docJSON: json,
                username: username,
                password: password,
                authDB: authDB
            )
            app.showToast("Document cloned")
            await loadDocs(record: false)
        } catch {
            self.error = "Clone error: \(error.localizedDescription)"
        }
    }

    private func runSlowAdvisor(_ q: MongoSlowQueryItem) async {
        guard !selectedID.isEmpty else { return }
        loadingSlowAdvisor = true
        defer { loadingSlowAdvisor = false }
        let db = q.ns.components(separatedBy: ".").first ?? "admin"
        let col = q.ns.components(separatedBy: ".").dropFirst().joined(separator: ".")
        do {
            slowQueryExplain = try await app.session.mongoExplain(
                container: selectedID,
                database: db,
                collection: col.isEmpty ? "default" : col,
                query: q.command,
                sort: "{}",
                username: username,
                password: password,
                authDB: authDB
            )
        } catch {
            var fallback = MongoExplainResult()
            fallback.stage = q.planSummary
            fallback.totalDocsExamined = q.docsExamined
            fallback.totalKeysExamined = q.keysExamined
            fallback.executionTimeMillis = q.millis
            if q.docsExamined > 50 || q.planSummary.contains("COLLSCAN") {
                fallback.suggestions.append(MongoQuerySuggestion(
                    kind: .warning,
                    title: "Slow Collection Scan (\(q.millis) ms)",
                    message: "Query on \(q.ns) scanned \(q.docsExamined) documents sequentially taking \(q.millis)ms.",
                    suggestedIndexKeys: nil
                ))
            }
            slowQueryExplain = fallback
        }
    }

    private func applyIndexFromAdvisor(ns: String, keys: String) async {
        let db = ns.components(separatedBy: ".").first ?? "admin"
        let col = ns.components(separatedBy: ".").dropFirst().joined(separator: ".")
        guard !col.isEmpty, !selectedID.isEmpty else { return }
        applyingSuggestedIndex = keys
        defer { applyingSuggestedIndex = nil }
        do {
            let res = try await app.session.mongoCreateIndex(
                container: selectedID,
                database: db,
                collection: col,
                keysJSON: keys,
                username: username,
                password: password,
                authDB: authDB
            )
            app.showToast("Created index \(res)")
            slowQueryForAdvisor = nil
            slowQueryExplain = nil
            await loadPerformanceStats()
        } catch {
            self.error = "Failed to create index: \(error.localizedDescription)"
        }
    }

    private func loadLogs() async {
        guard !selectedID.isEmpty else { return }
        loadingLogs = true
        defer { loadingLogs = false }
        do {
            mongoLogs = try await app.session.mongoFetchLogs(
                containerID: selectedID,
                lines: 120,
                filter: logsFilter
            )
        } catch {
            self.error = "Failed to fetch logs: \(error.localizedDescription)"
        }
    }

    private var filteredLogs: [MongoLogItem] {
        if logsSeverity == "ALL" { return mongoLogs }
        return mongoLogs.filter { $0.severity == logsSeverity }
    }

    // MARK: - User Management Actions

    private func reloadUsers() async {
        guard !selectedID.isEmpty else { return }
        loadingUsers = true
        defer { loadingUsers = false }
        do {
            mongoUsers = try await app.session.mongoListUsers(
                container: selectedID,
                username: username,
                password: password,
                authDB: authDB
            )
            error = nil
        } catch {
            self.error = error.localizedDescription
            if !username.isEmpty {
                app.showToast("Failed to fetch users: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func createUser(user: String, pwd: String, authDB: String, roles: [MongoUserRole], custom: [String: String]) async {
        guard !selectedID.isEmpty else { return }
        do {
            try await app.session.mongoCreateUser(
                container: selectedID,
                user: user,
                userPassword: pwd,
                authDB: authDB,
                roles: roles,
                customData: custom,
                adminUser: username,
                adminPassword: password,
                adminAuthDB: self.authDB
            )
            app.showToast("Created MongoDB user '\(user)' successfully!")
            showAddUserSheet = false
            await reloadUsers()
        } catch {
            app.showToast("Failed to create user: \(error.localizedDescription)", isError: true)
        }
    }

    private func updateUser(user: String, newPass: String?, authDB: String, roles: [MongoUserRole], custom: [String: String]) async {
        guard !selectedID.isEmpty else { return }
        do {
            try await app.session.mongoUpdateUser(
                container: selectedID,
                user: user,
                newPassword: newPass,
                authDB: authDB,
                roles: roles,
                customData: custom,
                adminUser: username,
                adminPassword: password,
                adminAuthDB: self.authDB
            )
            app.showToast("Updated user '\(user)' successfully!")
            editingUser = nil
            await reloadUsers()
        } catch {
            app.showToast("Failed to update user: \(error.localizedDescription)", isError: true)
        }
    }

    private func deleteUser(_ user: MongoUser) async {
        guard !selectedID.isEmpty else { return }
        do {
            try await app.session.mongoDropUser(
                container: selectedID,
                user: user.user,
                authDB: user.db,
                adminUser: username,
                adminPassword: password,
                adminAuthDB: authDB
            )
            app.showToast("Deleted user '\(user.user)'")
            deletingUser = nil
            await reloadUsers()
        } catch {
            app.showToast("Failed to delete user: \(error.localizedDescription)", isError: true)
        }
    }

    private func loadUserLogs(for user: String) async {
        guard !selectedID.isEmpty else { return }
        loadingUserLogs = true
        defer { loadingUserLogs = false }
        do {
            userLogs = try await app.session.mongoFetchLogs(containerID: selectedID, lines: 300, filter: user)
        } catch {
            userLogs = []
        }
    }

    private func deleteUserConfirmation(_ user: MongoUser) -> some View {
        STTModal(
            title: "Delete User",
            subtitle: "Confirm removal of database user",
            width: 440,
            height: 220,
            onClose: { deletingUser = nil }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Are you sure you want to drop MongoDB user '\(user.user)' from authentication database '\(user.db)'?")
                    .font(.system(size: 13))
                    .foregroundStyle(STT.zinc200)

                Text("Any application using this credential will immediately fail authentication.")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.red)

                Spacer()

                HStack {
                    Spacer()
                    STTButton(title: "Cancel", kind: .ghost) { deletingUser = nil }
                    STTButton(title: "Delete User", symbol: "trash", kind: .destructive) {
                        Task { await deleteUser(user) }
                    }
                }
            }
        }
    }
}

private struct MongoHistoryPanel: View {
    var items: [MongoHistoryItem]
    var onRun: (MongoHistoryItem) -> Void
    var onSave: (MongoHistoryItem) -> Void
    var onClear: () -> Void
    @State private var query = ""

    private var filtered: [MongoHistoryItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return items }
        return items.filter {
            $0.command.localizedCaseInsensitiveContains(q)
                || $0.kind.title.localizedCaseInsensitiveContains(q)
                || $0.database.localizedCaseInsensitiveContains(q)
                || $0.collection.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(STT.zinc500)
                TextField("Search history…", text: $query)
                    .textFieldStyle(.plain)
                    .font(STT.mono)
                Text("\(filtered.count)")
                    .font(STT.monoXs)
                    .foregroundStyle(STT.zinc600)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(STT.zinc900)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            .padding(12)

            if filtered.isEmpty {
                Text(items.isEmpty ? "No commands yet — run a find, pipeline, or shell command" : "No matches")
                    .font(STT.mono)
                    .foregroundStyle(STT.zinc600)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered) { item in
                            HStack(spacing: 8) {
                                Badge(text: item.kind.title, kind: item.kind == .aggregate ? .info : .outline)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.mongosh)
                                        .font(STT.monoSm)
                                        .foregroundStyle(STT.zinc200)
                                        .lineLimit(2)
                                    if !item.database.isEmpty {
                                        Text(item.collection.isEmpty ? item.database : "\(item.database).\(item.collection)")
                                            .font(STT.monoXs)
                                            .foregroundStyle(STT.zinc600)
                                    }
                                }
                                Spacer()
                                Button("Save") { onSave(item) }
                                    .font(.system(size: 11, weight: .medium))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(STT.zinc400)
                                Button("Run") { onRun(item) }
                                    .font(.system(size: 11, weight: .semibold))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(STT.cyan)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) { STT.border.frame(height: 1) }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                STTButton(title: "Clear history", symbol: "trash", kind: .ghost, enabled: !items.isEmpty, action: onClear)
            }
            .padding(12)
            .overlay(alignment: .top) { STT.border.frame(height: 1) }
        }
    }
}
