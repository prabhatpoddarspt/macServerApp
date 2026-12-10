import SwiftUI

// MARK: - Swap Memory Management Card

struct SwapMemoryCard: View {
    @EnvironmentObject var app: AppState
    var onChanged: (() -> Void)? = nil

    @State private var selectedPresetMB: Int = 2048
    @State private var isCustomSize: Bool = false
    @State private var customSizeGBText: String = "4"
    @State private var swapFilePath: String = "/swapfile"
    @State private var persistFstab: Bool = true
    @State private var configureSwappiness: Bool = true
    @State private var targetSwappiness: Int = 10
    @State private var replaceExisting: Bool = false

    @State private var isWorking: Bool = false
    @State private var removingPath: String? = nil
    @State private var pathToConfirmRemove: String? = nil
    @State private var lastLogs: [String] = []
    @State private var lastResult: SwapOperationResult? = nil

    private let presets: [(label: String, mb: Int)] = [
        ("1 GB", 1024),
        ("2 GB", 2048),
        ("4 GB", 4096),
        ("8 GB", 8192)
    ]

    private var effectiveSizeMB: Int {
        if isCustomSize {
            let cleaned = customSizeGBText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let gb = Double(cleaned), gb > 0 {
                return Int((gb * 1024.0).rounded())
            }
            return 0
        }
        return selectedPresetMB
    }

    var body: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                summaryTiles

                if let overview = app.swapOverview, !overview.entries.isEmpty {
                    activeSwapEntriesList(overview.entries)
                }

                Divider().background(STT.border)

                addSwapForm

                if let result = lastResult {
                    operationLogsBox(
                        isSuccess: result.success,
                        message: result.message,
                        logs: lastLogs
                    )
                }
            }
        }
        .task {
            if app.swapOverview == nil && app.isConnected {
                await app.refreshSwapOverview()
                suggestNextSwapPath()
            }
        }
        .confirmationDialog(
            "Remove Swap Space?",
            isPresented: Binding(
                get: { pathToConfirmRemove != nil },
                set: { if !$0 { pathToConfirmRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Disable & Remove Swap", role: .destructive) {
                if let p = pathToConfirmRemove {
                    pathToConfirmRemove = nil
                    executeRemoveSwap(path: p)
                }
            }
            Button("Cancel", role: .cancel) {
                pathToConfirmRemove = nil
            }
        } message: {
            if let p = pathToConfirmRemove {
                Text("This will run swapoff on \(p), remove its /etc/fstab entry, and delete the file (if it is a swap file).")
            }
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SWAP MEMORY MANAGER")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc300)
                    Text("Add, resize, persist (/etc/fstab), or remove Linux swap memory")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
            }
            Spacer()
            STTButton(
                title: app.loadingSwapOverview ? "Refreshing…" : "Refresh",
                symbol: "arrow.clockwise",
                kind: .outline,
                loading: app.loadingSwapOverview
            ) {
                Task {
                    await app.refreshSwapOverview()
                    suggestNextSwapPath()
                }
            }
        }
    }

    private var summaryTiles: some View {
        let ov = app.swapOverview
        let total = ov?.totalBytes ?? 0
        let used = ov?.usedBytes ?? 0
        let free = ov?.freeBytes ?? 0
        let diskFree = ov?.rootAvailableBytes ?? 0
        let swappiness = ov?.swappiness ?? 60

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            statTile(
                title: "TOTAL SWAP",
                value: total > 0 ? Formatters.bytes(total) : "None Configured",
                subtitle: total > 0 ? "\(Formatters.bytes(used)) used · \(Formatters.bytes(free)) free" : "Click below to add swap",
                tint: total > 0 ? STT.emerald : STT.amber
            )
            statTile(
                title: "ROOT FREE SPACE",
                value: diskFree > 0 ? Formatters.bytes(diskFree) : "—",
                subtitle: "Available on / for swapfile",
                tint: STT.cyan
            )
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("VM.SWAPPINESS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc500)
                    Text("\(swappiness)")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(STT.zinc100)
                    Text(swappiness <= 20 ? "Server-optimized" : "Default kernel policy")
                        .font(.system(size: 10))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                Menu {
                    Button("10 (Recommended for Servers)") { applySwappiness(10) }
                    Button("20 (Balanced)") { applySwappiness(20) }
                    Button("30 (Moderate)") { applySwappiness(30) }
                    Button("60 (Linux Default)") { applySwappiness(60) }
                } label: {
                    Text("Tune")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(STT.cyan.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.35), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .disabled(isWorking)
            }
            .padding(10)
            .background(STT.zinc900)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
        }
    }

    private func statTile(title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(STT.zinc500)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(STT.zinc500)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(STT.zinc900)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
    }

    private func activeSwapEntriesList(_ entries: [SwapDeviceEntry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ACTIVE SWAP DEVICES")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(STT.zinc500)

            ForEach(entries) { entry in
                HStack(spacing: 10) {
                    Image(systemName: entry.type == "file" ? "doc.fill" : "internaldrive.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.amber)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(STT.monoSm)
                                .foregroundStyle(STT.zinc100)
                            Badge(text: entry.type, kind: .muted)
                            if entry.isPersistedInFstab {
                                Badge(text: "fstab", kind: .success)
                            }
                        }
                        Text("\(Formatters.bytes(entry.usedBytes)) used of \(Formatters.bytes(entry.sizeBytes)) · Priority \(entry.priority)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(STT.zinc400)
                    }
                    Spacer()
                    STTButton(
                        title: removingPath == entry.name ? "Removing…" : "Remove",
                        symbol: "trash",
                        kind: .destructive,
                        enabled: !isWorking && removingPath == nil,
                        loading: removingPath == entry.name
                    ) {
                        pathToConfirmRemove = entry.name
                    }
                }
                .padding(10)
                .background(STT.zinc900.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.zinc800, lineWidth: 1))
            }
        }
    }

    private var addSwapForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ADD NEW SWAP MEMORY")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(STT.zinc300)

            // Size presets + custom GB
            VStack(alignment: .leading, spacing: 6) {
                Text("Swap Size")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(STT.zinc400)

                HStack(spacing: 8) {
                    ForEach(presets, id: \.mb) { preset in
                        let selected = !isCustomSize && selectedPresetMB == preset.mb
                        Button {
                            isCustomSize = false
                            selectedPresetMB = preset.mb
                        } label: {
                            Text(preset.label)
                                .font(STT.monoSm)
                                .fontWeight(selected ? .bold : .medium)
                                .foregroundStyle(selected ? STT.zinc900 : STT.zinc200)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? STT.cyan : STT.zinc800)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? STT.cyan : STT.zinc700, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                    }

                    Button {
                        isCustomSize = true
                    } label: {
                        Text("Custom (GB)")
                            .font(STT.monoSm)
                            .fontWeight(isCustomSize ? .bold : .medium)
                            .foregroundStyle(isCustomSize ? STT.zinc900 : STT.zinc200)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(isCustomSize ? STT.cyan : STT.zinc800)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(isCustomSize ? STT.cyan : STT.zinc700, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)

                    if isCustomSize {
                        TextField("GB", text: $customSizeGBText)
                            .textFieldStyle(.plain)
                            .font(STT.mono)
                            .padding(.horizontal, 8)
                            .frame(width: 72, height: 28)
                            .background(STT.zinc900)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(STT.cyan.opacity(0.6), lineWidth: 1))
                        Text("GB")
                            .font(STT.monoXs)
                            .foregroundStyle(STT.zinc400)
                    }
                    Spacer()
                }
            }

            HStack(alignment: .top, spacing: 12) {
                STTField(
                    label: "Swap File Path",
                    text: $swapFilePath,
                    placeholder: "/swapfile",
                    hint: "Creates swapfile, sets chmod 600, runs mkswap & swapon"
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Persist across reboots (append to /etc/fstab)", isOn: $persistFstab)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(STT.zinc300)
                    .disabled(isWorking)

                HStack(spacing: 10) {
                    Toggle("Set vm.swappiness to", isOn: $configureSwappiness)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc300)
                        .disabled(isWorking)

                    Picker("", selection: $targetSwappiness) {
                        Text("10 (Server Recommended)").tag(10)
                        Text("20 (Balanced)").tag(20)
                        Text("30 (Moderate)").tag(30)
                        Text("60 (Default)").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .disabled(!configureSwappiness || isWorking)
                }

                if app.swapOverview?.entries.contains(where: { $0.name == swapFilePath.trimmingCharacters(in: .whitespacesAndNewlines) }) == true {
                    Toggle("Replace / resize existing swap file at \(swapFilePath)", isOn: $replaceExisting)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(STT.amber)
                        .disabled(isWorking)
                }
            }

            HStack {
                if effectiveSizeMB > 0 {
                    Text("Will allocate \(Formatters.bytes(Int64(effectiveSizeMB) * 1024 * 1024)) automatically")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.zinc500)
                } else {
                    Text("Enter a valid positive GB amount")
                        .font(STT.monoXs)
                        .foregroundStyle(STT.red)
                }
                Spacer()
                STTButton(
                    title: isWorking ? "Creating Swap…" : "Add Swap Memory",
                    symbol: "plus.circle.fill",
                    kind: .primary,
                    enabled: !isWorking && effectiveSizeMB >= 128 && !swapFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    loading: isWorking
                ) {
                    executeAddSwap()
                }
            }
        }
    }

    private func suggestNextSwapPath() {
        let existingNames = Set((app.swapOverview?.entries ?? []).map(\.name))
        if !existingNames.contains("/swapfile") {
            swapFilePath = "/swapfile"
            replaceExisting = false
        } else if swapFilePath == "/swapfile" && !replaceExisting {
            var idx = 2
            while existingNames.contains("/swapfile\(idx)") { idx += 1 }
            swapFilePath = "/swapfile\(idx)"
        }
    }

    private func executeAddSwap() {
        let sizeMB = effectiveSizeMB
        let path = swapFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sizeMB >= 128, !path.isEmpty else { return }

        isWorking = true
        lastResult = nil
        lastLogs = []
        Task {
            defer { isWorking = false }
            let res = await app.addSwapMemory(
                sizeMB: sizeMB,
                path: path,
                persistFstab: persistFstab,
                swappiness: configureSwappiness ? targetSwappiness : nil,
                replaceExisting: replaceExisting
            )
            lastResult = res
            lastLogs = res.logs
            if res.success {
                suggestNextSwapPath()
                onChanged?()
            }
        }
    }

    private func executeRemoveSwap(path: String) {
        removingPath = path
        isWorking = true
        lastResult = nil
        lastLogs = []
        Task {
            defer {
                removingPath = nil
                isWorking = false
            }
            let res = await app.removeSwapMemory(path: path)
            lastResult = res
            lastLogs = res.logs
            if res.success {
                suggestNextSwapPath()
                onChanged?()
            }
        }
    }

    private func applySwappiness(_ value: Int) {
        isWorking = true
        Task {
            defer { isWorking = false }
            let res = await app.updateSwappiness(value)
            lastResult = res
            lastLogs = res.logs
        }
    }
}

// MARK: - Automatic Disk & Storage Expansion Card

struct StorageExpansionCard: View {
    @EnvironmentObject var app: AppState
    var onExpanded: (() -> Void)? = nil

    @State private var expandingMount: String? = nil
    @State private var rescanning: Bool = false
    @State private var lastResult: StorageExpandResult? = nil
    @State private var confirmMountToExpand: String? = nil

    var body: some View {
        STTCard {
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                autoPipelineBanner

                if let ov = app.storageOverview {
                    if !ov.physicalDisks.isEmpty {
                        physicalDisksRow(ov.physicalDisks)
                    }
                    partitionsList(ov.partitions)
                } else if app.loadingStorageOverview {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Inspecting disks, partitions, LVM & filesystems…")
                            .font(STT.monoSm)
                            .foregroundStyle(STT.zinc400)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                } else {
                    Text("Click 'Rescan Disks' to inspect block devices and expandable space.")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                        .padding(.vertical, 8)
                }

                if let result = lastResult {
                    operationLogsBox(
                        isSuccess: result.success,
                        message: result.message,
                        logs: result.logs
                    )
                }
            }
        }
        .task {
            if app.storageOverview == nil && app.isConnected {
                await app.refreshStorageOverview(rescan: false)
            }
        }
        .confirmationDialog(
            "Auto-Expand Storage?",
            isPresented: Binding(
                get: { confirmMountToExpand != nil },
                set: { if !$0 { confirmMountToExpand = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Run Automatic Expansion") {
                if let mnt = confirmMountToExpand {
                    confirmMountToExpand = nil
                    executeExpand(mountPoint: mnt)
                }
            }
            Button("Cancel", role: .cancel) {
                confirmMountToExpand = nil
            }
        } message: {
            if let mnt = confirmMountToExpand {
                Text("This will automatically rescan block devices, run growpart (or parted), resize LVM physical/logical volumes if present, and grow the live filesystem on '\(mnt)' online.")
            }
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(STT.emerald)
                VStack(alignment: .leading, spacing: 2) {
                    Text("STORAGE & AUTOMATIC DISK EXPANSION")
                        .font(STT.monoXs)
                        .tracking(1)
                        .foregroundStyle(STT.zinc300)
                    Text("Automatically grow partitions, LVM & filesystems after increasing server volume size")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                STTButton(
                    title: rescanning || app.loadingStorageOverview ? "Scanning…" : "Rescan Disks",
                    symbol: "arrow.clockwise",
                    kind: .outline,
                    enabled: expandingMount == nil,
                    loading: rescanning || app.loadingStorageOverview
                ) {
                    rescanning = true
                    Task {
                        defer { rescanning = false }
                        await app.refreshStorageOverview(rescan: true)
                    }
                }

                STTButton(
                    title: expandingMount == "/" ? "Expanding…" : "Auto-Expand Root (/)",
                    symbol: "arrow.up.left.and.arrow.down.right",
                    kind: .primary,
                    enabled: expandingMount == nil && !rescanning,
                    loading: expandingMount == "/"
                ) {
                    confirmMountToExpand = "/"
                }
            }
        }
    }

    private var autoPipelineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(STT.cyan)
            Text("Auto-Expand runs: block rescan → partprobe → growpart → pvresize & lvextend (if LVM) → resize2fs / xfs_growfs / btrfs resize")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(STT.zinc400)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(STT.cyan.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(STT.cyan.opacity(0.25), lineWidth: 1))
    }

    private func physicalDisksRow(_ disks: [PhysicalDiskInfo]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PHYSICAL BLOCK DEVICES")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(STT.zinc500)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 8) {
                ForEach(disks) { d in
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(d.unallocatedBytes >= 52_428_800 ? STT.amber : STT.zinc400)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("/dev/\(d.name)")
                                    .font(STT.monoSm)
                                    .foregroundStyle(STT.zinc100)
                                Text(Formatters.bytes(d.sizeBytes))
                                    .font(STT.monoXs)
                                    .foregroundStyle(STT.cyan)
                            }
                            Text(d.model)
                                .font(.system(size: 10))
                                .foregroundStyle(STT.zinc500)
                                .lineLimit(1)
                        }
                        Spacer()
                        if d.unallocatedBytes >= 52_428_800 {
                            Badge(text: "+\(Formatters.bytes(d.unallocatedBytes)) free", kind: .warning)
                        }
                    }
                    .padding(10)
                    .background(STT.zinc900)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(d.unallocatedBytes >= 52_428_800 ? STT.amber.opacity(0.4) : STT.zinc800, lineWidth: 1))
                }
            }
        }
    }

    private func partitionsList(_ parts: [DiskPartitionInfo]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MOUNTED FILESYSTEMS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(STT.zinc500)

            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(part.mountPoint)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(STT.zinc100)
                                Badge(text: part.fsType, kind: .info)
                                if part.isLVM {
                                    Badge(text: "LVM", kind: .muted)
                                }
                                if part.canExpand {
                                    Badge(text: "+\(Formatters.bytes(part.unallocatedBytes)) Expandable", kind: .warning)
                                }
                            }
                            Text("\(part.device) · \(Formatters.bytes(part.usedBytes)) used / \(Formatters.bytes(part.totalBytes)) total (\(Formatters.bytes(part.availBytes)) free)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(STT.zinc400)
                        }
                        Spacer()
                        STTButton(
                            title: expandingMount == part.mountPoint ? "Expanding…" : (part.canExpand ? "Expand Now" : "Auto-Expand"),
                            symbol: "arrow.up.left.and.arrow.down.right",
                            kind: part.canExpand ? .primary : .outline,
                            enabled: expandingMount == nil && !rescanning,
                            loading: expandingMount == part.mountPoint
                        ) {
                            confirmMountToExpand = part.mountPoint
                        }
                    }

                    ProgressBar(
                        value: part.usePercent / 100.0,
                        label: part.diskSizeBytes > 0 ? "Physical Disk: \(Formatters.bytes(part.diskSizeBytes))" : "Filesystem Usage",
                        tint: part.usePercent > 85 ? STT.red : (part.canExpand ? STT.amber : STT.emerald)
                    )
                }
                .padding(10)
                .background(STT.zinc900.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(part.canExpand ? STT.amber.opacity(0.45) : STT.zinc800, lineWidth: 1))
            }
        }
    }

    private func executeExpand(mountPoint: String) {
        expandingMount = mountPoint
        lastResult = nil
        Task {
            defer { expandingMount = nil }
            let res = await app.autoExpandStorage(mountPoint: mountPoint)
            lastResult = res
            if res.success {
                onExpanded?()
            }
        }
    }
}

// MARK: - Shared Operation Logs Box

private func operationLogsBox(isSuccess: Bool, message: String, logs: [String]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isSuccess ? STT.emerald : STT.red)
            Text(message)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSuccess ? STT.emerald : STT.red)
            Spacer()
        }

        if !logs.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(logs, id: \.self) { line in
                    Text("• \(line)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(STT.zinc300)
                        .textSelection(.enabled)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
    .padding(10)
    .background((isSuccess ? STT.emerald : STT.red).opacity(0.1))
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6).stroke((isSuccess ? STT.emerald : STT.red).opacity(0.35), lineWidth: 1))
}

// MARK: - Modal Sheets for Quick Dashboard Access

struct SwapManagerSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Swap Memory Manager")
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc100)
                    Text("Create, resize, or manage Linux swap memory")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(title: "Storage Settings", symbol: "gearshape", kind: .ghost) {
                    dismiss()
                    app.openStorage()
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(STT.zinc400)
                        .padding(6)
                        .background(STT.zinc800)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().background(STT.border)

            ScrollView {
                SwapMemoryCard(onChanged: onComplete)
                    .padding(20)
            }
        }
        .frame(width: 660, height: 620)
        .background(STT.zinc900)
    }
}

struct DiskExpandSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(STT.emerald)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic Storage Expansion")
                        .font(STT.monoSmBold)
                        .foregroundStyle(STT.zinc100)
                    Text("Rescan disks, expand partitions / LVM, and resize live filesystems")
                        .font(.system(size: 11))
                        .foregroundStyle(STT.zinc500)
                }
                Spacer()
                STTButton(title: "Storage Settings", symbol: "gearshape", kind: .ghost) {
                    dismiss()
                    app.openStorage()
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(STT.zinc400)
                        .padding(6)
                        .background(STT.zinc800)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().background(STT.border)

            ScrollView {
                StorageExpansionCard(onExpanded: onComplete)
                    .padding(20)
            }
        }
        .frame(width: 680, height: 580)
        .background(STT.zinc900)
    }
}
