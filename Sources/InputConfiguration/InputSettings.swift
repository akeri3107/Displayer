import DiagnosticsCore
import Foundation

public struct DisplayInputs: Codable, Equatable, Sendable {
    public let display: DisplayKey
    fileprivate var standardInputsAdded: Bool?
    public private(set) var inputs: [InputEntry]
    init(display: DisplayKey, inputs: [InputEntry]) { self.display = display; self.inputs = inputs }
    mutating func append(_ input: InputEntry) { inputs.append(input) }
    mutating func remove(id: UUID) { inputs.removeAll { $0.id == id } }
    mutating func replace(index: Int, entry: InputEntry) { inputs[index] = entry }
    mutating func move(id: UUID, to destination: Int) throws {
        guard let index = inputs.firstIndex(where: { $0.id == id }), inputs.indices.contains(destination) else { throw InputConfigurationError.inputNotFound }
        let entry = inputs.remove(at: index); inputs.insert(entry, at: destination)
    }
}

public struct InputSettings: Codable, Equatable, Sendable {
    public private(set) var schemaVersion: Int
    public private(set) var displays: [DisplayInputs]
    // 파일에서 읽은 시점의 토큰. JSON·논리적 동등성에는 포함하지 않는다.
    var storageVersion: Data?
    private enum CodingKeys: String, CodingKey { case schemaVersion, displays }
    public init() { schemaVersion = 1; displays = [] }

    public func inputs(for key: DisplayKey) -> [InputEntry]? { displays.first { $0.display == key }?.inputs }
    public func input(display: DisplayKey, id: UUID) -> InputEntry? { inputs(for: display)?.first { $0.id == id } }
    public static func == (lhs: InputSettings, rhs: InputSettings) -> Bool {
        lhs.schemaVersion == rhs.schemaVersion && lhs.displays == rhs.displays
    }

    public mutating func moveInput(display: DisplayKey, id: UUID, to destination: Int) throws {
        guard let index = displays.firstIndex(where: { $0.display == display }) else { throw InputConfigurationError.displayNotFound }
        try displays[index].move(id: id, to: destination)
    }

    public mutating func addDisplay(_ key: DisplayKey) throws {
        guard !displays.contains(where: { $0.display == key }) else { throw InputConfigurationError.duplicateDisplay }
        guard displays.count < 64 else { throw InputConfigurationError.invalidDocument }
        displays.append(DisplayInputs(display: key, inputs: []))
    }

    public mutating func removeDisplay(_ key: DisplayKey) {
        displays.removeAll { $0.display == key }
    }

    public func needsStandardInputs(_ key: DisplayKey) -> Bool {
        displays.first { $0.display == key }?.standardInputsAdded != true
    }

    public mutating func includeStandardInputs(for key: DisplayKey) throws {
        if inputs(for: key) == nil { try addDisplay(key) }
        guard let index = displays.firstIndex(where: { $0.display == key }), needsStandardInputs(key) else { return }
        let defaults: [(String, UInt16, InputPortKind)] = [
            ("DP 1", 15, .displayPort), ("DP 2", 16, .displayPort), ("HDMI 1", 17, .hdmi), ("HDMI 2", 18, .hdmi)
        ]
        for (name, value, kind) in defaults where !displays[index].inputs.contains(where: { !$0.lgAlt && $0.code == InputCode(value) }) {
            guard displays[index].inputs.count < 256 else { break }
            var entry = try InputEntry(displayName: name, portKind: kind, portLabel: name, code: InputCode(value))
            try entry.customize(lgAlt: false, icon: kind == .hdmi ? .hdmi : .display, placement: .first)
            try addInput(display: key, entry: entry)
        }
        displays[index].standardInputsAdded = true
        schemaVersion = 2
    }

    public mutating func addInput(display: DisplayKey, entry: InputEntry) throws {
        guard let index = displays.firstIndex(where: { $0.display == display }) else { throw InputConfigurationError.displayNotFound }
        try entry.validate()
        guard !displays.flatMap(\.inputs).contains(where: { $0.id == entry.id }) else { throw InputConfigurationError.duplicateInput }
        guard displays[index].inputs.count < 256 else { throw InputConfigurationError.invalidDocument }
        upgradeIfCustomized(entry)
        displays[index].append(entry)
    }

    public mutating func removeInput(display: DisplayKey, id: UUID) throws {
        guard let index = displays.firstIndex(where: { $0.display == display }) else { throw InputConfigurationError.displayNotFound }
        guard input(display: display, id: id) != nil else { throw InputConfigurationError.inputNotFound }
        displays[index].remove(id: id)
    }

    public mutating func editInput(display: DisplayKey, id: UUID, edit: (inout InputEntry) throws -> Void) throws {
        guard let index = displays.firstIndex(where: { $0.display == display }) else { throw InputConfigurationError.displayNotFound }
        guard let entryIndex = displays[index].inputs.firstIndex(where: { $0.id == id }) else { throw InputConfigurationError.inputNotFound }
        var entry = displays[index].inputs[entryIndex]
        try edit(&entry); try entry.validate()
        upgradeIfCustomized(entry)
        displays[index].replace(index: entryIndex, entry: entry)
    }

    /// 명시적으로 선택한 진단 표본을 등록한다. 자동 조회·장치 접근은 하지 않는다.
    @discardableResult
    public mutating func registerQueryCandidate(display: DisplayKey, target: DisplayTarget, attempt: DDCAttempt,
        name: String, port: InputPortKind = .unknown, source: String) throws -> UUID {
        guard try DisplayKey(target: target) == display, let value = attempt.currentInput else {
            throw InputConfigurationError.invalidObservation
        }
        var entry = try InputEntry(displayName: name, portKind: port, code: InputCode(value))
        try entry.recordQuery(attempt, source: source)
        try addInput(display: display, entry: entry)
        return entry.id
    }

    private mutating func upgradeIfCustomized(_ entry: InputEntry) {
        if entry.lgAlt || entry.icon != .display || entry.placement != .first { schemaVersion = 2 }
    }

    public func validate() throws {
        guard (1...2).contains(schemaVersion) else { throw InputConfigurationError.unsupportedSchema }
        guard displays.count <= 64, Set(displays.map(\.display)).count == displays.count else {
            throw InputConfigurationError.invalidDocument
        }
        let entries = displays.flatMap(\.inputs)
        if schemaVersion == 1 && entries.contains(where: { $0.lgAlt || $0.icon != .display || $0.placement != .first }) {
            throw InputConfigurationError.invalidDocument
        }
        guard Set(entries.map(\.id)).count == entries.count else { throw InputConfigurationError.duplicateInput }
        for display in displays {
            guard display.inputs.count <= 256 else { throw InputConfigurationError.invalidDocument }
            for input in display.inputs { try input.validate() }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard (1...2).contains(schemaVersion) else { throw InputConfigurationError.unsupportedSchema }
        displays = try c.decode([DisplayInputs].self, forKey: .displays)
        try validate()
    }
}
