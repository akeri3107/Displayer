import DiagnosticsCore
import Foundation
import InputConfiguration
import InputSwitchCore
import Observation

@MainActor @Observable
public final class DisplayCoordinator {
    public private(set) var displays: [ConnectedDisplay] = []
    public private(set) var settings = InputSettings()
    public private(set) var appSettings = AppSettings()
    public private(set) var selectedDisplayID: String?
    public private(set) var liveInputs: [String: LiveInputState] = [:]
    public private(set) var isRefreshing = false
    public private(set) var isSwitching = false
    public private(set) var isSaving = false
    public private(set) var lastResult: GUIOperationResult?
    public private(set) var errorMessage: String?
    public private(set) var adjusting = false
    public private(set) var adjustmentMessage: String?
    public private(set) var hdrEnabled: Bool?
    @ObservationIgnored private var brightnessScale: SDRBrightnessScale?
    public private(set) var sliderPercent: Int?
    public private(set) var draggingBrightness = false
    @ObservationIgnored private var queuedBrightness: Int?
    public let readOnly: Bool
    @ObservationIgnored private let catalog: any DisplayCatalogService
    @ObservationIgnored private let backend: any GUIBackendService
    @ObservationIgnored private let store: InputSettingsStore
    @ObservationIgnored private let appStore: AppSettingsStore
    @ObservationIgnored private var refreshID = UUID()
    @ObservationIgnored private var operationID: UUID?
    @ObservationIgnored private var lastMenuRefresh: TimeInterval = 0

    public init(catalog: any DisplayCatalogService, backend: any GUIBackendService,
                store: InputSettingsStore = InputSettingsStore(), appStore: AppSettingsStore = AppSettingsStore(), readOnly: Bool = false) {
        self.catalog = catalog; self.backend = backend; self.store = store; self.appStore = appStore; self.readOnly = readOnly
    }
    public var selectedDisplay: ConnectedDisplay? { displays.first { $0.id == selectedDisplayID } }
    public var inputs: [InputEntry] { selectedDisplay?.key.flatMap { settings.inputs(for: $0) } ?? [] }
    public var selectedPreferences: DisplayPreferences { selectedDisplay?.key.map { appSettings.preferences(for: $0) } ?? DisplayPreferences() }
    public func displayName(_ display: ConnectedDisplay) -> String {
        let alias = display.key.map { appSettings.preferences(for: $0).name } ?? ""
        return alias.isEmpty ? display.name : alias
    }
    public func isMonitorSaved(_ key: DisplayKey) -> Bool {
        let prefs = appSettings.preferences(for: key)
        if let saved = prefs.savedMonitor { return saved.key == key }
        // 이전 버전에서 이름을 명시적으로 저장한 모니터도 목록에 보존한다.
        return !prefs.name.isEmpty && settings.inputs(for: key) != nil
    }
    public var monitorKeys: [DisplayKey] {
        let connected = displays.compactMap(\.key)
        let saved = settings.displays.map(\.display).filter(isMonitorSaved)
        let registered = appSettings.displays.values.compactMap { $0.savedMonitor?.key }
        var seen = Set(connected)
        return connected + (saved + registered.sorted { $0.uuid.uuidString < $1.uuid.uuidString }).filter { seen.insert($0).inserted }
    }
    public func monitorName(for key: DisplayKey) -> String {
        let prefs = appSettings.preferences(for: key)
        if !prefs.name.isEmpty { return prefs.name }
        return displays.first { $0.key == key }?.name ?? prefs.savedMonitor?.modelName ?? "저장된 모니터"
    }

    public func currentInputID() -> UUID? {
        guard let display = selectedDisplay, case .value(let code) = liveInputs[display.id] else { return nil }
        let candidates = inputs.filter { !$0.lgAlt && $0.code == code }
        guard candidates.count == 1, let input = candidates.first, input.codeVerification != .unverified else { return nil }
        return input.id
    }
    public var switchDestinations: [InputEntry] {
        let current: InputCode?
        if let display = selectedDisplay, case .value(let code) = liveInputs[display.id] { current = code } else { current = nil }
        let other = inputs.filter { entry in
            entry.code != nil && (entry.lgAlt || entry.code != current)
        }
        return other.filter { $0.placement != .hidden }
    }
    public func menuOpened() async {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastMenuRefresh > 0.5 else { return }
        lastMenuRefresh = now; await refreshMenu()
    }
    public func refreshMenu() async {
        await refresh()
        if !draggingBrightness { await adjust(.readBrightness) }
    }
    public func refresh(queryInputs: Bool = true) async {
        guard !isSwitching, !isRefreshing else { return }
        isRefreshing = true; errorMessage = nil
        let id = UUID(); refreshID = id; let generation = catalog.generation
        liveInputs = [:] // 이전 관찰값을 현재 입력으로 재사용하지 않는다.
        defer { if refreshID == id { isRefreshing = false } }
        do {
            let store = store; let appStore = appStore
            let connected = try await catalog.connectedDisplays().filter { !$0.target.builtIn }
            guard generation == catalog.generation, refreshID == id else { return }
            displays = connected
            let keys = connected.compactMap(\.key)
            let preview = readOnly
            let loaded = try await Task.detached {
                var preferences = try appStore.load()
                if !preview, preferences.pendingMonitorReset != nil {
                    preferences = try appStore.finishMonitorReset(inputs: store)
                }
                var inputs = try store.load()
                if keys.contains(where: inputs.needsStandardInputs) {
                    if preview {
                        for key in keys { try inputs.includeStandardInputs(for: key) }
                    } else {
                        inputs = try store.transaction { latest in
                            for key in keys { try latest.includeStandardInputs(for: key) }
                        }
                    }
                }
                return (inputs, preferences)
            }.value
            guard generation == catalog.generation, refreshID == id else { return }
            settings = loaded.0; appSettings = loaded.1
            if !connected.contains(where: { $0.id == selectedDisplayID }) {
                selectedDisplayID = connected.first(where: { $0.key?.uuid == appSettings.preferredDisplay })?.id ?? connected.first?.id
            }
            if queryInputs {
                for display in connected {
                    liveInputs[display.id] = .loading
                    let observation = await backend.inspect(display)
                    guard generation == catalog.generation, refreshID == id else { return }
                    liveInputs[display.id] = observation
                }
            }
        } catch { errorMessage = "설정을 읽지 못했습니다. 기존 파일을 유지합니다. 다른 프로그램의 편집이 끝난 뒤 새로고침해 주세요." }
    }
    public func connectionDidChange() {
        brightnessScale = nil; hdrEnabled = nil
        queuedBrightness = nil; sliderPercent = nil
        refreshID = UUID(); isRefreshing = false; liveInputs = [:]
        backend.cancelAll()
        if isSwitching { lastResult = operationID == nil ? .notSent("connection_changed") : .outcomeUnknown }
        // 연결/깨우기는 공개 목록만 갱신한다. DDC 조회나 Set을 자동 실행하지 않는다.
        Task { await refresh(queryInputs: false) }
    }
    public func selectDisplay(_ id: String) {
        guard !adjusting, !isSwitching, displays.contains(where: { $0.id == id }) else { return }
        brightnessScale = nil; hdrEnabled = nil
        sliderPercent = nil; adjustmentMessage = nil
        selectedDisplayID = id
        Task { if selectedDisplayID == id { await adjust(.readBrightness) } }
    }
    public func selectInput(_ inputID: UUID) async {
        guard !adjusting, !isSwitching, !isRefreshing, !isSaving else { return }
        guard !readOnly else { lastResult = .notSent("read_only"); return }
        guard errorMessage == nil, let display = selectedDisplay, let key = display.key,
              let entry = settings.input(display: key, id: inputID), entry.code != nil else { return }
        isSwitching = true; lastResult = nil; liveInputs[display.id] = .unknown
        let request = GUIInputRequest(display: display, input: entry)
        let generation = catalog.generation
        operationID = request.id
        let result = await backend.switchInput(request) { [weak self] in
            guard let self else { return false }
            return await self.authorize(request, generation: generation)
        }
        guard operationID == request.id else { return }
        operationID = nil; isSwitching = false
        liveInputs[request.display.id] = .unknown
        lastResult = result
        if generation != catalog.generation { await refresh(queryInputs: false) }
    }
    private func authorize(_ request: GUIInputRequest, generation: UInt64) async -> Bool {
        guard isSwitching, operationID == request.id, generation == catalog.generation, !readOnly,
              displays.contains(request.display), let key = request.display.key else { return false }
        do {
            let store = store
            let latest = try await Task.detached { try store.load() }.value
            return generation == catalog.generation && latest.input(display: key, id: request.input.id) == request.input
        } catch { return false }
    }
    public func slideBrightness(to percent: Int) {
        guard (0...100).contains(percent), !readOnly, !isRefreshing, !isSaving, !isSwitching,
              let display = selectedDisplay, display.key != nil, draggingBrightness || !adjusting else { return }
        sliderPercent = percent
        queuedBrightness = percent
        guard !draggingBrightness else { return }
        draggingBrightness = true
        let generation = catalog.generation
        Task {
            defer { queuedBrightness = nil; draggingBrightness = false }
            while generation == catalog.generation, display == selectedDisplay, let next = queuedBrightness {
                queuedBrightness = nil
                await adjust(.brightness(percent: next))
            }
        }
    }
    public func adjust(_ adjustment: DisplayAdjustment) async {
        guard !adjusting, !isSwitching, !isSaving, !isRefreshing,
              !readOnly || !adjustment.isWrite, let display = selectedDisplay, display.key != nil,
              let service = backend as? any DisplayAdjustmentService else { return }
        let generation = catalog.generation
        let request = AdjustmentRequest(display: display, adjustment: adjustment, scale: brightnessScale)
        adjusting = true
        adjustmentMessage = nil
        let message = await service.adjust(request) { [weak self] in
            await self?.mayAdjust(display, generation: generation) == true
        }
        adjusting = false
        if selectedDisplay == display && generation == catalog.generation {
            hdrEnabled = message.hdr; brightnessScale = message.scale
            adjustmentMessage = message.message
            if let observed = message.brightnessPercent, !draggingBrightness || queuedBrightness == nil { sliderPercent = observed }
        }
        if case .mode = adjustment, generation != catalog.generation, selectedDisplay == display {
            await adjust(.readBrightness)
        }
    }
    private func mayAdjust(_ display: ConnectedDisplay, generation: UInt64) -> Bool {
        adjusting && selectedDisplay == display && generation == catalog.generation
    }
    public var showsMenuIcon: Bool { !displays.isEmpty || !appSettings.hidesMenuWhenDisconnected }
    public func setHideWithoutDisplay(_ value: Bool) async {
        await editAppSettings { $0.hideWithoutExternalDisplay = value }
    }
    public func saveProfile(display: DisplayKey, hdr: Bool, original: URL?, url: URL?) async {
        await editAppSettings { settings in
            let prefs = settings.preferences(for: display)
            guard (hdr ? prefs.hdrProfile : prefs.sdrProfile) == original else { throw InputConfigurationError.settingsConflict }
            settings.edit(display) { if hdr { $0.hdrProfile = url } else { $0.sdrProfile = url } }
        }
    }
    public func saveName(display: DisplayKey, name: String, original: String) async {
        let modelName = displays.first { $0.key == display }?.name ?? appSettings.preferences(for: display).savedMonitor?.modelName ?? "저장된 모니터"
        await editAppSettings { settings in
            guard settings.preferences(for: display).name == original else { throw InputConfigurationError.settingsConflict }
            settings.edit(display) {
                $0.name = name
                $0.savedMonitor = SavedMonitor(key: display, modelName: modelName)
            }
            settings.preferredDisplay = display.uuid
        }
    }
    public func resetMonitor(_ key: DisplayKey) async {
        guard !readOnly, !isSaving, !isRefreshing, !isSwitching, !adjusting else { return }
        isSaving = true
        let expected = settings.inputs(for: key)
        let preferences = appSettings.preferences(for: key)
        do {
            let store = store, appStore = appStore
            appSettings = try await Task.detached {
                try appStore.resetMonitor(key, expected: expected, preferences: preferences, inputs: store)
            }.value
            isSaving = false
            await refresh(queryInputs: false)
        } catch {
            isSaving = false
            errorMessage = "초기화를 마치지 못했습니다. 새로고침해 최신 설정을 확인해 주세요."
        }
    }
    private func editAppSettings(_ edit: @escaping @Sendable (inout AppSettings) throws -> Void) async {
        guard !readOnly else { errorMessage = "읽기 전용 점검 모드에서는 설정을 저장하지 않습니다."; return }
        guard !isSaving, !isSwitching, !isRefreshing else { return }; isSaving = true; errorMessage = nil
        defer { isSaving = false }
        do { let appStore = appStore; appSettings = try await Task.detached { try appStore.transaction(edit) }.value }
        catch InputConfigurationError.settingsConflict { errorMessage = "다른 곳에서 같은 설정을 변경했습니다. 새로고침해 주세요." }
        catch { errorMessage = "설정을 저장하지 못했습니다. 기존 파일을 유지합니다." }
    }
    public func addDisplay(_ display: ConnectedDisplay) async {
        guard let key = display.key else { return }
        await editInputs { try $0.addDisplay(key) }
    }
    public func saveInput(display: DisplayKey, original: InputEntry?, name: String, kind: InputPortKind, label: String, code: String,
                          lgAlt: Bool? = nil, icon: InputIcon? = nil, placement: InputMenuPlacement? = nil) async {
        await editInputs { settings in
            let value = code.trimmingCharacters(in: .whitespaces).isEmpty ? nil : try InputCode(hex: code)
            if let original {
                guard settings.input(display: display, id: original.id) == original else { throw InputConfigurationError.settingsConflict }
                try settings.editInput(display: display, id: original.id) { try $0.rename(name); try $0.setPort(kind: kind, label: label); try $0.setCode(value)
                    try $0.customize(lgAlt: lgAlt ?? $0.lgAlt, icon: icon ?? $0.icon, placement: placement ?? $0.placement)
                }
            } else {
                var entry = try InputEntry(displayName: name, portKind: kind, portLabel: label, code: value)
                try entry.customize(lgAlt: lgAlt ?? false, icon: icon ?? .display, placement: placement ?? .first)
                try settings.addInput(display: display, entry: entry)
            }
        }
    }
    public func saveInputList(display: DisplayKey, original: [InputEntry], rows: [InputRowDraft]) async -> Bool {
        await editInputs { settings in
            guard let latest = settings.inputs(for: display) else { throw InputConfigurationError.displayNotFound }
            let ids = rows.map(\.id)
            let retained = Set(ids)
            guard retained.count == rows.count else { throw InputConfigurationError.duplicateInput }
            let originalIDs = original.map(\.id)
            let previous = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0) })
            let naturalOrder = originalIDs.filter(retained.contains) + ids.filter { previous[$0] == nil }
            let reordered = ids != naturalOrder
            if reordered && latest.map(\.id) != originalIDs { throw InputConfigurationError.settingsConflict }
            for entry in original where !retained.contains(entry.id) {
                guard settings.input(display: display, id: entry.id) == entry else { throw InputConfigurationError.settingsConflict }
                try settings.removeInput(display: display, id: entry.id)
            }
            for row in rows {
                if let old = previous[row.id] {
                    guard InputRowDraft(old) != row else { continue }
                    guard settings.input(display: display, id: row.id) == old else { throw InputConfigurationError.settingsConflict }
                    try settings.editInput(display: display, id: row.id) { $0 = try row.entry(from: old) }
                } else {
                    try settings.addInput(display: display, entry: row.entry(from: nil))
                }
            }
            if reordered {
                for (index, id) in ids.enumerated() { try settings.moveInput(display: display, id: id, to: index) }
            }
        }
    }
    public func removeInput(display: DisplayKey, original: InputEntry) async {
        await editInputs {
            guard $0.input(display: display, id: original.id) == original else { throw InputConfigurationError.settingsConflict }
            try $0.removeInput(display: display, id: original.id)
        }
    }
    public func moveInput(display: DisplayKey, originalOrder: [UUID], id: UUID, to index: Int) async {
        await editInputs {
            guard $0.inputs(for: display)?.map(\.id) == originalOrder else { throw InputConfigurationError.settingsConflict }
            try $0.moveInput(display: display, id: id, to: index)
        }
    }
    @discardableResult
    private func editInputs(_ edit: @escaping @Sendable (inout InputSettings) throws -> Void) async -> Bool {
        guard !readOnly else { errorMessage = "읽기 전용 점검 모드에서는 설정을 저장하지 않습니다."; return false }
        guard !isSaving, !isSwitching, !isRefreshing else { return false }; isSaving = true; errorMessage = nil
        defer { isSaving = false }
        do { let store = store; settings = try await Task.detached { try store.transaction(edit) }.value; liveInputs = [:]; return true }
        catch let error as InputConfigurationError {
            errorMessage = error == .settingsConflict ? "다른 프로그램에서 이 항목을 수정했습니다. 새로고침 후 다시 편집해 주세요." : "입력 코드와 이름을 확인해 주세요. 기존 설정은 유지했습니다."
        } catch { errorMessage = "설정을 저장하지 못했습니다. 기존 파일을 유지합니다." }
        return false
    }
}
