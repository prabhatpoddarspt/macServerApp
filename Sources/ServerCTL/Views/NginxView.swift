import SwiftUI

struct NginxView: View {
    @EnvironmentObject var app: AppState
    @State private var status: NginxStatus?
    @State private var sites: [NginxSite] = []
    @State private var selected: String?
    @State private var editor = ""
    @State private var saved = ""
    @State private var filePath = ""
    @State private var error: String?
    @State private var loading = true
    @State private var testing = false
    @State private var reloading = false
    @State private var saving = false
    @State private var activeTab: NginxSubTab = .editor

    // New Site Sheet
    @State private var showNewSiteSheet = false
    @State private var newSiteName = ""
    @State private var newSiteTemplate: SiteTemplate = .reverseProxy
    @State private var newDomain = "example.com"
    @State private var newPort = "3000"
    @State private var newWebRoot = "/var/www/html"

    // SSL Sheet / Action
    @State private var showSSLSheet = false
    @State private var sslDomain = ""
    @State private var sslEmail = ""
    @State private var sslLoading = false

    // Logs
    @State private var accessLog = ""
    @State private var errorLog = ""
    @State private var loadingLogs = false
    @State private var logType: LogType = .access

    enum NginxSubTab: String, CaseIterable {
        case editor = "Config Editor"
        case ssl = "SSL / Certbot"
        case logs = "Server Logs"
    }

    enum LogType: String, CaseIterable {
        case access = "Access Log"
        case error = "Error Log"
    }

    enum SiteTemplate: String, CaseIterable, Identifiable {
        case reverseProxy = "Reverse Proxy (Node/Python/Go)"
        case staticSPA = "Static Web App (HTML/React)"
        case phpFpm = "PHP-FPM (WordPress/Laravel)"
        case custom = "Custom / Blank"

        var id: String { rawValue }
    }

    // AI Nginx Wizard State
    @State private var showAISheet = false
    @State private var aiTabMode: AINginxTabMode = .generate
    @State private var aiPrompt = ""
    @State private var isAIProcessing = false
    @State private var aiResponse: GeminiNginxResponse? = nil
    @State private var aiError: String? = nil

    enum AINginxTabMode: String, CaseIterable {
        case generate = "Generate Config"
        case audit = "Audit Active Config"
    }

    var dirty: Bool { editor != saved }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Nginx",
                subtitle: "Web server & reverse proxy management",
                actions: AnyView(
                    HStack(spacing: 8) {
                        STTButton(title: "AI Wizard", symbol: "sparkles", kind: .outline) {
                            showAISheet = true
                        }
                        STTButton(title: "New Site", symbol: "plus", kind: .primary) {
                            showNewSiteSheet = true
                        }
                        STTButton(title: "Test Config", symbol: "checkmark.circle", kind: .outline, loading: testing) {
                            Task { await test() }
                        }
                        STTButton(title: "Reload", symbol: "arrow.clockwise", kind: .outline, enabled: status?.running == true, loading: reloading) {
                            Task { await reload() }
                        }
                    }
                )
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error { ErrorBanner(text: error) }
                    if let status {
                        HStack(spacing: 12) {
                            pill("Installed", status.installed ? "yes" : "no", status.installed)
                            pill("Running", status.running ? "yes" : "no", status.running)
                            pill("Version", status.version ?? "—", true)
                            pill("Workers", "\(status.workers)", true)
                            pill("Config Test", status.configOk == true ? "OK" : (status.configOk == false ? "Fail" : "—"), status.configOk == true)
                        }
                    }

                    HStack(alignment: .top, spacing: 14) {
                        // SITES LIST SIDEBAR
                        STTCard(padding: 0) {
                            HStack {
                                Text("SITES (\(sites.count))").font(STT.monoXs).tracking(1).foregroundStyle(STT.zinc300)
                                Spacer()
                                Button {
                                    Task { await load() }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                        .foregroundStyle(STT.zinc400)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)

                            Divider().background(STT.zinc800)

                            ForEach(sites) { site in
                                HStack {
                                    Button {
                                        Task { await open(site.name, path: site.path) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            StatusDot(status: site.enabled ? "running" : "stopped")
                                            Text(site.name)
                                                .font(STT.monoSm)
                                                .foregroundStyle(selected == site.name ? STT.cyan : STT.zinc200)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if site.name != "nginx.conf" {
                                        // Toggle Enable/Disable
                                        Toggle("", isOn: Binding(
                                            get: { site.enabled },
                                            set: { newValue in
                                                Task { await toggleSite(site, enable: newValue) }
                                            }
                                        ))
                                        .toggleStyle(SwitchToggleStyle(tint: STT.cyan))
                                        .labelsHidden()
                                        .scaleEffect(0.7)

                                        // Context menu for Delete/SSL
                                        Menu {
                                            Button("Request SSL (Certbot)") {
                                                sslDomain = site.name
                                                showSSLSheet = true
                                            }
                                            Button("Duplicate Site") {
                                                duplicateSite(site)
                                            }
                                            Divider()
                                            Button("Delete Site", role: .destructive) {
                                                Task { await deleteSite(site) }
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 12))
                                                .foregroundStyle(STT.zinc400)
                                                .frame(width: 20, height: 20)
                                        }
                                        .menuStyle(.borderlessButton)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selected == site.name ? STT.zinc800.opacity(0.8) : Color.clear)
                            }

                            if sites.isEmpty && !loading {
                                Text("No site configs found").font(STT.monoSm).foregroundStyle(STT.zinc600).padding(12)
                            }
                        }
                        .frame(width: 260)

                        // MAIN WORKSPACE VIEW
                        STTCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(selected ?? "Select a site").font(.system(size: 14, weight: .semibold)).foregroundStyle(STT.zinc100)
                                            if dirty {
                                                Text("• Modified")
                                                    .font(STT.monoXs)
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                        Text(filePath.isEmpty ? "/etc/nginx/sites-available" : filePath)
                                            .font(STT.monoXs).foregroundStyle(STT.zinc500)
                                    }

                                    Spacer()

                                    // Sub-tab selection
                                    HStack(spacing: 4) {
                                        ForEach(NginxSubTab.allCases, id: \.self) { subTab in
                                            Button {
                                                activeTab = subTab
                                                if subTab == .logs && accessLog.isEmpty {
                                                    Task { await loadLogs() }
                                                }
                                            } label: {
                                                Text(subTab.rawValue)
                                                    .font(STT.monoXs)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(activeTab == subTab ? STT.cyan.opacity(0.15) : Color.clear)
                                                    .foregroundStyle(activeTab == subTab ? STT.cyan : STT.zinc400)
                                                    .cornerRadius(4)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(3)
                                    .background(STT.zinc900)
                                    .cornerRadius(6)

                                    if activeTab == .editor {
                                        STTButton(title: dirty ? "Save" : "Saved", symbol: "square.and.arrow.down", kind: .primary, enabled: dirty && selected != nil, loading: saving) {
                                            Task { await save(false) }
                                        }
                                        STTButton(title: "Save + Reload", kind: .outline, enabled: dirty && selected != nil, loading: saving) {
                                            Task { await save(true) }
                                        }
                                    }
                                }

                                Divider().background(STT.zinc800)

                                switch activeTab {
                                case .editor:
                                    CodeEditorView(
                                        text: $editor,
                                        language: .nginx,
                                        fontSize: 12,
                                        showLineNumbers: true,
                                        onSave: {
                                            if dirty && selected != nil && !saving {
                                                Task { await save(false) }
                                            }
                                        }
                                    )
                                    .frame(minHeight: 400)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))

                                case .ssl:
                                    sslManagementView

                                case .logs:
                                    logsView
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
        }
        .task { await load() }
        .sheet(isPresented: $showNewSiteSheet) { newSiteSheet }
        .sheet(isPresented: $showSSLSheet) { sslSheet }
        .sheet(isPresented: $showAISheet) { aiNginxWizardSheet }
    }

    private var sslManagementView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("SSL / Let's Encrypt Management").font(.system(size: 13, weight: .semibold)).foregroundStyle(STT.zinc200)
            Text("Easily issue Let's Encrypt SSL certificates using Certbot for your domains.").font(STT.monoXs).foregroundStyle(STT.zinc500)

            STTCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Active Site Domain: \(selected ?? "None")").font(.system(size: 13, weight: .medium)).foregroundStyle(STT.zinc100)
                            Text("Auto-configures HTTPS listen 443 & Let's Encrypt certificates").font(STT.monoXs).foregroundStyle(STT.zinc400)
                        }
                        Spacer()
                        STTButton(title: "Issue Certificate", symbol: "lock.shield", kind: .primary) {
                            sslDomain = selected ?? ""
                            showSSLSheet = true
                        }
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var logsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Log Type", selection: $logType) {
                    ForEach(LogType.allCases, id: \.self) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)

                Spacer()

                STTButton(title: "Refresh Logs", symbol: "arrow.clockwise", kind: .outline, loading: loadingLogs) {
                    Task { await loadLogs() }
                }
            }

            ScrollView {
                Text(logType == .access ? (accessLog.isEmpty ? "No log entries found." : accessLog) : (errorLog.isEmpty ? "No error entries found." : errorLog))
                    .font(STT.monoXs)
                    .foregroundStyle(logType == .access ? STT.zinc300 : STT.red.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(height: 380)
            .background(STT.zinc900)
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
        }
    }

    private var newSiteSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create New Nginx Site").font(.system(size: 15, weight: .bold)).foregroundStyle(STT.zinc100)

            VStack(alignment: .leading, spacing: 6) {
                Text("Config Filename / Domain").font(STT.monoXs).foregroundStyle(STT.zinc400)
                TextField("e.g. app.example.com", text: $newSiteName)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(STT.zinc900)
                    .cornerRadius(4)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.zinc800, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Template Presets").font(STT.monoXs).foregroundStyle(STT.zinc400)
                Picker("Template", selection: $newSiteTemplate) {
                    ForEach(SiteTemplate.allCases) { template in
                        Text(template.rawValue).tag(template)
                    }
                }
                .pickerStyle(.menu)
            }

            if newSiteTemplate == .reverseProxy {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Backend Target Port").font(STT.monoXs).foregroundStyle(STT.zinc400)
                    TextField("3000", text: $newPort)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .background(STT.zinc900)
                        .cornerRadius(4)
                }
            } else if newSiteTemplate == .staticSPA || newSiteTemplate == .phpFpm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Web Root Directory").font(STT.monoXs).foregroundStyle(STT.zinc400)
                    TextField("/var/www/html", text: $newWebRoot)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .background(STT.zinc900)
                        .cornerRadius(4)
                }
            }

            HStack {
                Spacer()
                STTButton(title: "Cancel", kind: .outline) {
                    showNewSiteSheet = false
                }
                STTButton(title: "Create & Enable", kind: .primary, enabled: !newSiteName.isEmpty) {
                    Task { await createSite() }
                }
            }
            .padding(.top, 12)
        }
        .padding(24)
        .frame(width: 440)
        .background(STT.zinc950)
    }

    private var sslSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Issue Let's Encrypt SSL").font(.system(size: 15, weight: .bold)).foregroundStyle(STT.zinc100)

            VStack(alignment: .leading, spacing: 6) {
                Text("Domain Name").font(STT.monoXs).foregroundStyle(STT.zinc400)
                TextField("domain.com", text: $sslDomain)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(STT.zinc900)
                    .cornerRadius(4)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Admin Email (Optional)").font(STT.monoXs).foregroundStyle(STT.zinc400)
                TextField("admin@domain.com", text: $sslEmail)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(STT.zinc900)
                    .cornerRadius(4)
            }

            HStack {
                Spacer()
                STTButton(title: "Cancel", kind: .outline) {
                    showSSLSheet = false
                }
                STTButton(title: "Issue SSL", symbol: "lock.shield", kind: .primary, enabled: !sslDomain.isEmpty, loading: sslLoading) {
                    Task { await runCertbot() }
                }
            }
            .padding(.top, 12)
        }
        .padding(24)
        .frame(width: 420)
        .background(STT.zinc950)
    }

    private func pill(_ label: String, _ value: String, _ ok: Bool) -> some View {
        STTCard {
            Text(label).font(STT.monoXs).foregroundStyle(STT.zinc500)
            Text(value).font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundStyle(ok ? STT.zinc100 : STT.red)
                .padding(.top, 4)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            status = try await app.session.fetchNginx()
            sites = try await app.session.fetchNginxSites()
            error = nil
            if selected == nil, let first = sites.first {
                await open(first.name, path: first.path)
            } else if let selected, let current = sites.first(where: { $0.name == selected }) {
                if filePath.isEmpty { filePath = current.path }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open(_ name: String, path: String? = nil) async {
        do {
            let file = try await app.session.readNginxSite(name: name, path: path)
            selected = name
            editor = file.content
            saved = file.content
            filePath = file.path
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleSite(_ site: NginxSite, enable: Bool) async {
        do {
            let msg = try await app.session.toggleNginxSite(name: site.name, enable: enable)
            app.showToast(msg)
            await load()
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteSite(_ site: NginxSite) async {
        do {
            let msg = try await app.session.deleteNginxSite(name: site.name)
            app.showToast(msg)
            if selected == site.name { selected = nil }
            await load()
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func duplicateSite(_ site: NginxSite) {
        newSiteName = "\(site.name)-copy"
        newSiteTemplate = .custom
        editor = editor
        showNewSiteSheet = true
    }

    private func createSite() async {
        let domain = newSiteName.trimmingCharacters(in: .whitespaces)
        let templateContent: String
        switch newSiteTemplate {
        case .reverseProxy:
            templateContent = """
            server {
                listen 80;
                server_name \(domain);

                location / {
                    proxy_pass http://127.0.0.1:\(newPort.isEmpty ? "3000" : newPort);
                    proxy_http_version 1.1;
                    proxy_set_header Upgrade $http_upgrade;
                    proxy_set_header Connection 'upgrade';
                    proxy_set_header Host $host;
                    proxy_cache_bypass $http_upgrade;
                }
            }
            """
        case .staticSPA:
            templateContent = """
            server {
                listen 80;
                server_name \(domain);
                root \(newWebRoot.isEmpty ? "/var/www/html" : newWebRoot);
                index index.html index.htm;

                location / {
                    try_files $uri $uri/ /index.html;
                }
            }
            """
        case .phpFpm:
            templateContent = """
            server {
                listen 80;
                server_name \(domain);
                root \(newWebRoot.isEmpty ? "/var/www/html" : newWebRoot);
                index index.php index.html;

                location / {
                    try_files $uri $uri/ /index.php?$args;
                }

                location ~ \\.php$ {
                    include fastcgi_params;
                    fastcgi_pass unix:/run/php/php-fpm.sock;
                    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
                }
            }
            """
        case .custom:
            templateContent = editor.isEmpty ? "# Nginx config for \(domain)\nserver {\n    listen 80;\n    server_name \(domain);\n}\n" : editor
        }

        showNewSiteSheet = false
        do {
            let msg = try await app.session.saveNginxSite(name: domain, path: nil, content: templateContent, reload: true)
            _ = try? await app.session.toggleNginxSite(name: domain, enable: true)
            app.showToast(msg.isEmpty ? "Created & enabled \(domain)" : msg)
            await load()
            if let created = sites.first(where: { $0.name == domain }) {
                await open(created.name, path: created.path)
            } else {
                await open(domain)
            }
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runCertbot() async {
        sslLoading = true
        defer { sslLoading = false }
        do {
            let msg = try await app.session.issueNginxSSL(domain: sslDomain, email: sslEmail)
            app.showToast("SSL Issued successfully!")
            app.log("Certbot SSL \(sslDomain): \(msg)")
            showSSLSheet = false
            await load()
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadLogs() async {
        loadingLogs = true
        defer { loadingLogs = false }
        do {
            let logs = try await app.session.fetchNginxLogs(lines: 100)
            accessLog = logs.access
            errorLog = logs.error
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            let res = try await app.session.nginxTest()
            app.log("Nginx test config", status: res.ok ? .success : .failure)
            app.showToast(res.ok ? "Nginx config OK" : res.message, isError: !res.ok)
        } catch {
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func reload() async {
        reloading = true
        defer { reloading = false }
        do {
            let msg = try await app.session.nginxReload()
            app.log("Nginx reload")
            app.showToast(msg)
            await load()
        } catch {
            app.log("Nginx reload", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private func save(_ alsoReload: Bool) async {
        guard let selected else { return }
        saving = true
        defer { saving = false }
        do {
            let msg = try await app.session.saveNginxSite(name: selected, path: filePath, content: editor, reload: alsoReload)
            saved = editor
            app.log("Nginx save \(selected)")
            app.showToast(msg)
            await load()
        } catch {
            app.log("Nginx save \(selected)", status: .failure)
            app.showToast(error.localizedDescription, isError: true)
        }
    }

    private var aiNginxWizardSheet: some View {
        STTModal(
            title: "Gemini AI Nginx Wizard & Auditor",
            subtitle: "Generate production configs or audit active setup with Gemini AI",
            width: 680,
            height: 560,
            onClose: { showAISheet = false }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Mode", selection: $aiTabMode) {
                    ForEach(AINginxTabMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if !app.hasGeminiApiKey {
                    HStack(spacing: 8) {
                        Image(systemName: "key.fill").foregroundStyle(STT.amber)
                        Text("Gemini API key is required. Please set it in Settings > Gemini AI.")
                            .font(.system(size: 12))
                            .foregroundStyle(STT.amber)
                    }
                    .padding(10)
                    .background(STT.amber.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                if aiTabMode == .generate {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Describe your web application layout / requirements:")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(STT.zinc200)

                        TextField("e.g. Reverse proxy for Node.js app on port 3000 with SSL, gzip compression, and rate limiting", text: $aiPrompt)
                            .textFieldStyle(.plain)
                            .font(STT.monoSm)
                            .padding(10)
                            .background(STT.zinc900)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))

                        HStack {
                            Spacer()
                            STTButton(
                                title: isAIProcessing ? "Generating..." : "Generate Nginx Config",
                                symbol: "sparkles",
                                kind: .primary,
                                enabled: !aiPrompt.isEmpty && !isAIProcessing && app.hasGeminiApiKey
                            ) {
                                runAIGenerate()
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Audit active configuration editor content:")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(STT.zinc200)
                        Text("Gemini will scan the currently open Nginx config (\(selected ?? "Active")) for security vulnerabilities and performance tweaks.")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)

                        HStack {
                            Spacer()
                            STTButton(
                                title: isAIProcessing ? "Auditing..." : "Audit Current Config",
                                symbol: "shield.checkerboard",
                                kind: .primary,
                                enabled: !editor.isEmpty && !isAIProcessing && app.hasGeminiApiKey
                            ) {
                                runAIAudit()
                            }
                        }
                    }
                }

                if let err = aiError {
                    ErrorBanner(text: err)
                }

                if let resp = aiResponse {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Explanation & Improvements:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.emerald)
                        Text(resp.explanation)
                            .font(.system(size: 11))
                            .foregroundStyle(STT.zinc200)

                        if !resp.recommendations.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(resp.recommendations, id: \.self) { item in
                                    HStack(spacing: 6) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(STT.emerald).font(.system(size: 10))
                                        Text(item).font(.system(size: 11)).foregroundStyle(STT.zinc300)
                                    }
                                }
                            }
                        }

                        Text("Generated Nginx Configuration:")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.cyan)

                        ScrollView {
                            Text(resp.configText)
                                .font(STT.monoXs)
                                .foregroundStyle(STT.zinc200)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(STT.zinc950)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }

                        HStack {
                            Spacer()
                            STTButton(title: "Apply to Editor", symbol: "square.and.arrow.down", kind: .primary) {
                                editor = resp.configText
                                showAISheet = false
                                app.showToast("Applied AI Nginx config to editor")
                            }
                        }
                    }
                    .padding(12)
                    .background(STT.card)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.border, lineWidth: 1))
                }
            }
            .padding(16)
        }
    }

    private func runAIGenerate() {
        guard app.hasGeminiApiKey else { return }
        isAIProcessing = true
        aiError = nil
        Task {
            do {
                let res = try await GeminiService.shared.generateNginxConfig(
                    userPrompt: aiPrompt,
                    existingConfig: editor.isEmpty ? nil : editor,
                    apiKey: app.geminiApiKey
                )
                await MainActor.run {
                    self.aiResponse = res
                    self.isAIProcessing = false
                }
            } catch {
                await MainActor.run {
                    self.aiError = error.localizedDescription
                    self.isAIProcessing = false
                }
            }
        }
    }

    private func runAIAudit() {
        guard app.hasGeminiApiKey else { return }
        isAIProcessing = true
        aiError = nil
        Task {
            do {
                let res = try await GeminiService.shared.auditNginxConfig(
                    configText: editor,
                    apiKey: app.geminiApiKey
                )
                await MainActor.run {
                    self.aiResponse = res
                    self.isAIProcessing = false
                }
            } catch {
                await MainActor.run {
                    self.aiError = error.localizedDescription
                    self.isAIProcessing = false
                }
            }
        }
    }
}

