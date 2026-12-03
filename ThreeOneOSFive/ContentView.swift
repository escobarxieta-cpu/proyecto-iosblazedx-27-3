import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var tabNavigation: AppTabNavigationState

    init() {
        _tabNavigation = State(initialValue: AppTabNavigationState())
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .tint(AppTheme.accent)
        .imageScale(.small)
        .onAppear {
            tabNavigation.reconcileSelection(with: featureVisibility)
        }
    }

    private var compactLayout: some View {
        TabView(selection: tabSelection) {
            ForEach(featureVisibility.visibleSections) { section in
                sectionContent(section)
                    .tabItem {
                        CompactTabLabel(
                            title: language.text(section.titleKey),
                            systemImage: section.systemImage
                        )
                    }
                    .tag(section.rawValue)
            }
        }
    }

    private var regularLayout: some View {
        NavigationSplitView {
            List {
                ForEach(featureVisibility.visibleSections) { section in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            tabNavigation.select(section.rawValue)
                        }
                    } label: {
                        Label(language.text(section.titleKey), systemImage: section.systemImage)
                            .fontWeight(section.rawValue == tabNavigation.selectedTab ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        section.rawValue == tabNavigation.selectedTab
                            ? AppTheme.accent.opacity(0.14)
                            : Color.clear
                    )
                    .accessibilityAddTraits(
                        section.rawValue == tabNavigation.selectedTab ? .isSelected : []
                    )
                }
            }
            .navigationTitle("Support Patch")
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            sectionContent(selectedVisibleSection)
                .id(selectedVisibleSection.rawValue)
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sectionContent(_ section: AppSection) -> some View {
        switch section {
        case .home:
            DashboardView()
        case .settings:
            SettingsView()
        }
    }

    private var tabSelection: Binding<Int> {
        Binding(
            get: { tabNavigation.selectedTab },
            set: { tabNavigation.select($0) }
        )
    }

    private var featureVisibility: FeatureVisibility {
        FeatureVisibility()
    }

    private var selectedVisibleSection: AppSection {
        guard let section = AppSection(rawValue: tabNavigation.selectedTab),
              featureVisibility.isVisible(section) else {
            return .home
        }
        return section
    }
}

private struct CompactTabLabel: View {
    let title: String
    let systemImage: String

    @ViewBuilder
    var body: some View {
        if let image = UIImage(
            systemName: systemImage,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )?.withRenderingMode(.alwaysTemplate) {
            Image(uiImage: image)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
        }
        Text(title)
    }
}

private extension AppSection {
    var titleKey: String {
        switch self {
        case .home: return "tab.home"
        case .settings: return "settings.title"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .settings: return "gearshape.2.fill"
        }
    }
}

// MARK: - DashboardView
private struct DashboardView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    BrandHeaderView(logoSize: 54)
                        .padding(.horizontal, AppTheme.pageInset)
                        .padding(.top, 4)
                    deviceSection
                    VStack(spacing: 12) {
                        FreeFireGameEntryView(game: .max)
                        FreeFireGameEntryView(game: .regular)
                        FreeFireGameEntryView(game: .capCut)
                    }
                }
                .padding(.vertical, 8)
            }
            .background {
                ZStack {
                    NeonBackdrop()
                    FallingRedParticlesBackdrop()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
        }
    }

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(language.text("dashboard.device_status"))
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.accentSoft)
                .textCase(.uppercase)

            DashboardStatusRow(
                title: language.text("dashboard.hardware_model"),
                value: AppInfo.displayMachineName,
                systemImage: "iphone",
                tint: AppTheme.accent
            )
            DashboardStatusRow(
                title: language.text("settings.ios_version"),
                value: "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))",
                systemImage: "info.circle.fill",
                tint: AppTheme.accent
            )
            DashboardStatusRow(
                title: language.text("settings.exploit_compatibility"),
                value: language.text(appState.isSupported ? "settings.supported" : "settings.exploit_unverified"),
                systemImage: appState.isSupported ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                tint: appState.isSupported ? .green : .orange
            )

            if appState.kernelExploitApplicable && AppInfo.versionTuple.major < 26 {
                DashboardStatusRow(
                    title: language.text("dashboard.kernel_status"),
                    value: language.text(appState.kernelExploitRunning
                        ? "dashboard.kernel_running"
                        : (appState.exploitStatus.isSuccess ? "dashboard.kernel_active" : "dashboard.kernel_inactive")),
                    systemImage: appState.exploitStatus.isSuccess ? "bolt.fill" : "bolt.slash.fill",
                    tint: appState.exploitStatus.isSuccess ? .green : .secondary
                )
            }
        }
        .padding(.horizontal, AppTheme.pageInset)
    }
}

private struct DashboardStatusRow: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            AppRowIcon(systemName: systemImage, tint: tint, symbolSize: 15, frameSize: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint == AppTheme.accent ? Color.primary : tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .settingsOptionCardContent()
    }
}

private extension FreeFireGame {
    var scheme: String {
        switch self {
        case .max: return "freefiremax"
        case .regular: return "freefire"
        case .capCut: return "com.googleusercontent.apps.753696289953-c71g0mbsqjtrtdgf1ov874fpru7f22g6"
        }
    }

    var titleKey: String {
        switch self {
        case .max: return "freefire.title"
        case .regular: return "freefire.title_regular"
        case .capCut: return "capcut.title"
        }
    }

    var artworkName: String {
        switch self {
        case .max: return "FreeFireMax"
        case .regular: return "FreeFire"
        case .capCut: return ""
        }
    }

    var logoURL: String {
        "https://play-lh.googleusercontent.com/M78HyakHaxKrjoeqYx41E9DXfVYYtx67nvc7Ks4G4zFQeaAJdGCi8gzzGSrHIwlrmnJS6zD9S4fAXqdEwfuHQAQ=w480-h960"
    }

    var aimProjectNames: [String] {
        switch self {
        case .max: return ["Aim Neck", "Aim Chest", "Aim Drag", "Aim Đầu"]
        case .regular: return ["Aim Body Free Fire", "Aim Drag Free Fire", "Aim Neck Free Fire", "Aim Head Free Fire", "Unlock FPS 144"]
        case .capCut: return ["CapCut Pro"]
        }
    }

    var locationProjectNames: [String] {
        switch self {
        case .max: return ["Súng Trắng", "Chạm Đỏ"]
        case .regular: return [
                "Chams + Holo tím",
                "Chams Không màu",
                "ChamsKhongMau",
                "Định vị blue",
                "DinhViBlue",
                "Định Vị"
            ]
        case .capCut: return []
        }
    }

    var skinProjectNames: [String] {
        switch self {
        case .max: return []
        case .regular: return ["Mod Skin Gojo"]
        case .capCut: return []
        }
    }

    var openGameKey: String {
        switch self {
        case .max: return "freefire.open_game"
        case .regular: return "freefire.open_game_regular"
        case .capCut: return "capcut.open"
        }
    }

    func canOpen() -> Bool {
        guard let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
}

// MARK: - FreeFireGameEntryView
private struct FreeFireGameEntryView: View {
    @Environment(\.appLanguage) private var language
    let game: FreeFireGame
    @State private var isAvailable: Bool
    @State private var showNotice = false
    @State private var navigateToPatch = false

    init(game: FreeFireGame) {
        self.game = game
        _isAvailable = State(initialValue: game.canOpen())
    }

    var body: some View {
        Button {
            if game == .max || game == .regular {
                showNotice = true
            } else {
                navigateToPatch = true
            }
        } label: {
            VStack(spacing: 10) {
                FreeFireArtwork(game: game, size: 68)
                Text(language.text(game.titleKey))
                    .font(.headline)
                    .foregroundStyle(isAvailable ? .primary : .secondary)
                if !isAvailable {
                    Text(language.text("dashboard.unavailable"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .redGlassPanel(radius: 18)
            .opacity(isAvailable ? 1 : 0.7)
        }
        .buttonStyle(RedPulseButtonStyle(cornerRadius: 18))
        .navigationDestination(isPresented: $navigateToPatch) {
            FreeFirePatchView(game: game)
        }
        .alert(language.text("freefire.notice_title"), isPresented: $showNotice) {
            Button(language.text("freefire.notice_confirm")) {
                navigateToPatch = true
            }
        } message: {
            Text(language.text("freefire.notice_message"))
        }
        .tint(AppTheme.accent)
        .padding(.horizontal, 16)
        .padding(.top, 0)
        .onAppear {
            isAvailable = game.canOpen()
        }
    }
}

// MARK: - FreeFirePatchView
private struct FreeFirePatchView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    let game: FreeFireGame
    @StateObject private var store: PatchProjectStore
    @State private var selectedSegment = 0
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var isGameAvailable: Bool

    init(game: FreeFireGame) {
        self.game = game
        _store = StateObject(wrappedValue: PatchProjectStore(game: game))
        _isGameAvailable = State(initialValue: game.canOpen())
    }

    // MARK: - Hàm lấy danh sách item
    private var aimItems: [PatchLibraryItem] {
        var matchedIDs = Set<UUID>()
        return game.aimProjectNames.compactMap { name in
            let acceptedNames = aimNameAliases(for: name)
            guard let item = store.items.first(where: { item in
                let itemName = item.project?.name
                    ?? item.packageURL.deletingPathExtension().lastPathComponent
                return acceptedNames.contains(normalizedPatchName(itemName))
            }), matchedIDs.insert(item.id).inserted else {
                return nil
            }
            return item
        }
    }

    private func normalizedPatchName(_ name: String) -> String {
        name.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .filter { $0.isLetter || $0.isNumber }
    }

    private func aimNameAliases(for name: String) -> Set<String> {
        let normalized = normalizedPatchName(name)
        var aliases: Set<String> = [normalized]
        if normalized == "aimdau" { aliases.insert("aimhead") }
        if normalized == "aimhead" { aliases.insert("aimdau") }
        return aliases
    }

    private var aimToggleGroup: PatchToggleGroup {
        game == .max ? .aimMax : .aimFreeFire
    }

    private var locationItems: [PatchLibraryItem] {
        let names = game.locationProjectNames
        var seen: Set<UUID> = []
        return names.compactMap { name in
            guard let match = store.items.first(where: { item in
                let currentName = item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent
                let normalizedName = currentName.lowercased()
                let aliasSet = [name.lowercased(), name.replacingOccurrences(of: " ", with: "").lowercased()]
                return aliasSet.contains(normalizedName)
                    || normalizedName == name.lowercased().replacingOccurrences(of: " ", with: "")
                    || normalizedName == "chamskhongmau"
                    || normalizedName == "dinhviblue"
            }) else { return nil }
            if seen.insert(match.id).inserted { return match }
            return nil
        }
    }

    // MARK: - Display Name
    private func aimDisplayName(for item: PatchLibraryItem) -> String {
        let name = item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent
        switch normalizedPatchName(name) {
        case "aimneck", "aimneckfreefire": return language.text("freefire.aim_neck")
        case "aimchest": return language.text("freefire.aim_chest")
        case "aimdrag", "aimdragfreefire": return language.text("freefire.aim_drag")
        case "aimdau", "aimhead": return language.text("freefire.aim_head")
        case "aimbodyfreefire": return language.text("freefire.aim_body")
        case "aimheadfreefire": return language.text("freefire.aim_head")
        case "unlockfps144": return language.text("freefire.unlock_fps_144")
        default: return item.project?.name ?? language.text("freefire.aim_file")
        }
    }

    private func locationDisplayName(for item: PatchLibraryItem) -> String {
        switch item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent {
        case "Súng Trắng": return language.text("freefire.white_gun")
        case "Chạm Đỏ": return language.text("freefire.red_touch")
        case "Chams + Holo tím": return language.text("freefire.chams_holo")
        case "Chams Không màu", "ChamsKhongMau": return language.text("freefire.chams_no_color")
        case "Định vị blue", "DinhViBlue": return language.text("freefire.blue_location")
        case "Định Vị": return language.text("freefire.location_main")
        default: return item.project?.name ?? language.text("freefire.location")
        }
    }

    private var skinItems: [PatchLibraryItem] {
        game.skinProjectNames.compactMap { name in
            store.items.first { $0.project?.name == name }
        }
    }

    private func skinDisplayName(for item: PatchLibraryItem) -> String {
        switch item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent {
        case "Mod Skin Gojo": return language.text("freefire.gojo")
        default: return item.project?.name ?? language.text("freefire.mod_skin")
        }
    }

    // MARK: - Body
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(language.text(game.titleKey))
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: .infinity)
                FreeFireArtwork(game: game, size: 112)
                Text(language.text(game.titleKey))
                    .font(.headline)

                if isLoading {
                    ProgressView(language.text("freefire.loading"))
                        .padding(.vertical, 40)
                } else if let error = loadError {
                    Text(error)
                        .foregroundColor(.red)
                        .padding()
                } else {
                    // Nội dung chính
                    if let project = aimItems.first?.project {
                        Text(project.allBundleIdentifiers.joined(separator: ", "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if game != .capCut {
                        Picker(language.text("freefire.patch_type"), selection: $selectedSegment) {
                            Label(language.text("freefire.aim_file"), systemImage: "scope").tag(0)
                            Label(language.text("freefire.location"), systemImage: "location.fill").tag(1)
                            Label(language.text("freefire.mod_skin"), systemImage: "paintbrush.fill").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .redGlassPanel(radius: 16)
                    }

                    if store.isBusy {
                        ProgressView(language.text("patch.operation_in_progress"))
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                    }

                    if game == .capCut {
                        if let item = aimItems.first {
                            PatchToggleCard(title: language.text("capcut.activate_pro"), systemImage: "crown.fill", isOn: Binding(
                                get: { DevicePatchService.latestReceipt(projectID: item.id) != nil },
                                set: { store.setEnabled($0, for: item, group: .capCut) }
                            ), disabled: store.isBusy)
                        }
                    } else if selectedSegment == 0 {
                        if aimItems.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(AppTheme.accent)
                                Text(language.text("patch.empty_title"))
                                    .font(.headline)
                                Text(language.text("patch.empty_message"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(16)
                            .redGlassPanel(radius: 15)
                        } else {
                            ForEach(aimItems) { item in
                                if item.isLocked {
                                    Button {
                                        store.requestUnlock(for: item)
                                    } label: {
                                        LockedAimPatchCard(title: aimDisplayName(for: item))
                                    }
                                    .buttonStyle(RedPulseButtonStyle(cornerRadius: 15))
                                    .disabled(store.isBusy)
                                } else {
                                    PatchToggleCard(title: aimDisplayName(for: item), systemImage: "scope", isOn: Binding(
                                        get: { DevicePatchService.latestReceipt(projectID: item.id) != nil },
                                        set: { store.setEnabled($0, for: item, group: aimToggleGroup) }
                                    ), disabled: store.isBusy)
                                }
                            }
                        }
                    } else if selectedSegment == 1 {
                        ForEach(locationItems) { item in
                            PatchToggleCard(title: locationDisplayName(for: item), systemImage: "location.fill", isOn: Binding(
                                get: { DevicePatchService.latestReceipt(projectID: item.id) != nil },
                                set: { store.setEnabled($0, for: item, group: .location) }
                            ), disabled: store.isBusy)
                        }
                    } else {
                        ForEach(skinItems) { item in
                            PatchToggleCard(title: skinDisplayName(for: item), systemImage: "tshirt.fill", isOn: Binding(
                                get: { DevicePatchService.latestReceipt(projectID: item.id) != nil },
                                set: { store.setEnabled($0, for: item, group: .skin) }
                            ), disabled: store.isBusy)
                        }
                    }

                    Button {
                        guard let url = URL(string: "\(game.scheme)://") else { return }
                        if isGameAvailable {
                            openURL(url)
                        }
                    } label: {
                        Label(
                            isGameAvailable ? language.text(game.openGameKey) : language.text("dashboard.unavailable"),
                            systemImage: isGameAvailable ? "gamecontroller.fill" : "gamecontroller"
                        )
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .disabled(!isGameAvailable)
                    .background(
                        isGameAvailable ? AppTheme.accent : Color(uiColor: .systemGray4),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .buttonStyle(RedPulseButtonStyle(cornerRadius: 12))
                }
            }
            .padding(16)
        }
        .background {
            ZStack {
                NeonBackdrop()
                FallingRedParticlesBackdrop()
            }
        }
        .tint(AppTheme.accent)
        .navigationTitle(language.text(game.titleKey))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            isGameAvailable = game.canOpen()
        }
        .task {
            await loadPatchLibrary()
        }
        .overlay {
            if let alert = store.alert {
                PatchOperationDialog(alert: alert) {
                    store.alert = nil
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(10)
            }
        }
    }

    // MARK: - Hàm tải patch (chạy background)
    private func loadPatchLibrary() async {
        // Chỉ tải một lần (dùng static flag)
        guard !Self.loadedGames.contains(game) else {
            // Nếu đã tải, chỉ cần reload store và tắt loading
            await MainActor.run {
                store.reload()
                isLoading = false
            }
            return
        }

        // Bắt đầu loading
        await MainActor.run {
            isLoading = true
            loadError = nil
        }

        // Chạy tác vụ nặng trong background
        await Task.detached(priority: .userInitiated) {
            do {
                // Gọi các hàm install (có thể là đồng bộ, nhưng chạy ở background)
                // Nếu các hàm này throw, catch sẽ bắt
                try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        // Thực hiện cài đặt
                        for patch in game.bundledPatches {
                            if patch.resourceName.hasSuffix(".3105") {
                                PatchProjectLibrary.installBundledFileIfNeeded(
                                    filename: patch.resourceName,
                                    projectName: patch.projectName,
                                    password: patch.password
                                )
                            } else {
                                PatchProjectLibrary.installBundledPackageIfNeeded(
                                    resourceName: patch.resourceName,
                                    projectName: patch.projectName,
                                    password: patch.password
                                )
                            }
                        }

                        // Sau khi cài xong, reload store
                        DispatchQueue.main.async {
                            store.reload()
                            // Đánh dấu đã load
                            Self.loadedGames.insert(game)
                            continuation.resume()
                        }
                    }
                }
                // Cập nhật UI: tắt loading
                await MainActor.run {
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    loadError = "Failed to load patches: \(error.localizedDescription)"
                    isLoading = false
                }
            }
        }.value // chờ task hoàn thành
    }

    // Static flag để chỉ load một lần
    private static var loadedGames: Set<FreeFireGame> = []
}

struct PatchOperationDialog: View {
    @Environment(\.appLanguage) private var language
    let alert: PatchStoreAlert
    let onDismiss: () -> Void

    private var isSuccess: Bool { alert.titleKey == "common.done" }

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
            VStack(spacing: 15) {
                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .shadow(color: AppTheme.glow, radius: 12)
                Text(language.text(alert.titleKey))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(alert.message(language: language))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                Button(action: onDismiss) {
                    Text(language.text("common.ok"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.accent.opacity(0.86), in: Capsule())
                }
                .buttonStyle(RedPulseButtonStyle(cornerRadius: 24))
            }
            .padding(22)
            .frame(maxWidth: 340)
            .redGlassPanel(radius: 22)
            .padding(.horizontal, 28)
        }
        .animation(.easeOut(duration: 0.18), value: alert.id)
        .accessibilityAddTraits(.isModal)
    }
}

private struct LockedAimPatchCard: View {
    @Environment(\.appLanguage) private var language
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .foregroundStyle(AppTheme.accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(language.text("patch.tap_to_unlock"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.accent)
        }
        .padding(14)
        .redGlassPanel(radius: 15)
    }
}

private struct PatchToggleCard: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
        }
        .tint(AppTheme.accent)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .redGlassPanel(radius: 15)
        .shadow(color: isOn ? AppTheme.accent.opacity(0.38) : .clear, radius: 16)
        .animation(.spring(response: 0.30, dampingFraction: 0.70), value: isOn)
        .disabled(disabled)
    }
}

// MARK: - FreeFireArtwork
private struct FreeFireArtwork: View {
    let game: FreeFireGame
    let size: CGFloat

    var body: some View {
        Group {
            if game == .capCut, let logoURL = URL(string: game.logoURL) {
                AsyncImage(url: logoURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        fallbackArtwork
                    }
                }
            } else if let image = UIImage(named: game.artworkName) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackArtwork
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }

    private var fallbackArtwork: some View {
        Image(systemName: game == .capCut ? "crown.fill" : "gamecontroller.fill")
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.accent)
    }
}
