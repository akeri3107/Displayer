import DiagnosticsCore
import Foundation

public struct DisplayKey: Hashable, Codable, Sendable {
    public let uuid: UUID
    public let vendorID: UInt32
    public let productID: UInt32
    public init(uuid: UUID, vendorID: UInt32, productID: UInt32) {
        self.uuid = uuid; self.vendorID = vendorID; self.productID = productID
    }
    public init(target: DisplayTarget) throws {
        guard !target.builtIn, let string = target.uuid, let uuid = UUID(uuidString: string) else {
            throw InputConfigurationError.invalidDisplay
        }
        self.init(uuid: uuid, vendorID: target.vendorID, productID: target.productID)
    }
}

public enum InputPortKind: String, Codable, CaseIterable, Sendable {
    case usbC = "usb-c", hdmi, displayPort = "displayport", other, unknown
}
public enum InputMenuPlacement: String, Codable, CaseIterable, Sendable {
    case hidden = "숨김", first = "블록 1"
    public var label: String { self == .hidden ? "숨김" : "표시" }
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if value == "블록 2" { self = .first }
        else if let placement = Self(rawValue: value) { self = placement }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "알 수 없는 메뉴 표시 설정") }
    }
}
public enum InputIcon: String, Codable, CaseIterable, Sendable {
    case display = "display", hdmi = "cable.connector", usb = "cable.connector.horizontal",
         computer = "desktopcomputer", laptop = "laptopcomputer", game = "gamecontroller"
}

public enum CodeVerification: String, Codable, Sendable { case unverified, readObserved, switchConfirmed }
public enum PortMappingVerification: String, Codable, Sendable { case unverified, userOSDConfirmed, switchConfirmed }
public enum EvidenceKind: String, Codable, Sendable {
    case userReportedRead, validatedQuery, userOSDConfirmation, userSwitchConfirmation
}

public struct InputEvidence: Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: EvidenceKind
    public let recordedAt: Date
    public let codeRevision: UInt64
    public let mappingRevision: UInt64
    public let value: InputCode
    public let portKind: InputPortKind
    public let portLabel: String
    public let source: String
}

public struct InputEntry: Codable, Equatable, Sendable {
    public let id: UUID
    public private(set) var displayName: String
    public private(set) var portKind: InputPortKind
    public private(set) var portLabel: String
    public private(set) var code: InputCode?
    public private(set) var lgAlt = false
    public private(set) var icon: InputIcon = .display
    public private(set) var placement: InputMenuPlacement = .first

    public mutating func customize(lgAlt: Bool, icon: InputIcon, placement: InputMenuPlacement) throws {
        guard self.lgAlt != lgAlt || self.icon != icon || self.placement != placement else { return }
        try bump(code: self.lgAlt != lgAlt, mapping: self.lgAlt != lgAlt)
        self.lgAlt = lgAlt
        self.icon = icon
        self.placement = placement
    }
    public private(set) var revision: UInt64 = 0
    public private(set) var codeRevision: UInt64 = 0
    public private(set) var mappingRevision: UInt64 = 0
    public private(set) var evidence: [InputEvidence] = []

    public init(id: UUID = UUID(), displayName: String, portKind: InputPortKind,
                portLabel: String = "", code: InputCode? = nil) throws {
        self.id = id; self.displayName = displayName; self.portKind = portKind
        self.portLabel = portLabel; self.code = code
        try validate()
    }

    private var currentCodeEvidence: [InputEvidence] {
        evidence.filter { $0.codeRevision == codeRevision && $0.value == code }
    }
    private var currentMappingEvidence: [InputEvidence] {
        currentCodeEvidence.filter { $0.mappingRevision == mappingRevision && $0.portKind == portKind && $0.portLabel == portLabel }
    }
    public var codeVerification: CodeVerification {
        if currentCodeEvidence.contains(where: { $0.kind == .userSwitchConfirmation }) { return .switchConfirmed }
        if currentCodeEvidence.contains(where: { [.userReportedRead, .validatedQuery].contains($0.kind) }) { return .readObserved }
        return .unverified
    }
    public var portMappingVerification: PortMappingVerification {
        if currentMappingEvidence.contains(where: { $0.kind == .userSwitchConfirmation }) { return .switchConfirmed }
        if currentMappingEvidence.contains(where: { $0.kind == .userOSDConfirmation }) { return .userOSDConfirmed }
        return .unverified
    }
    public var provisional: Bool { code == nil || portMappingVerification == .unverified }

    public mutating func rename(_ name: String) throws {
        try ConfigurationText.check(name)
        guard name != displayName else { return }
        try bump(code: false, mapping: false); displayName = name
    }
    public mutating func setPort(kind: InputPortKind, label: String) throws {
        try ConfigurationText.check(label, allowEmpty: true)
        guard kind != portKind || label != portLabel else { return }
        try bump(code: false, mapping: true); portKind = kind; portLabel = label
    }
    public mutating func setCode(_ newCode: InputCode?) throws {
        guard newCode != code else { return }
        try bump(code: true, mapping: true); code = newCode
    }
    public mutating func setHexCode(_ hex: String) throws { try setCode(InputCode(hex: hex)) }

    /// 사용자의 관찰 기록만 받는다. 모의 송신 결과를 이 API에 자동 전달하지 않는다.
    public mutating func recordUserEvidence(kind: EvidenceKind, source: String, recordedAt: Date = Date()) throws {
        guard kind != .validatedQuery else { throw InputConfigurationError.invalidEvidence }
        try appendEvidence(kind: kind, source: source, recordedAt: recordedAt)
    }

    public mutating func recordQuery(_ attempt: DDCAttempt, source: String, recordedAt: Date = Date()) throws {
        guard !lgAlt, attempt.status == "ok", attempt.sendIOReturn == "0x00000000", attempt.readIOReturn == "0x00000000",
              let input = attempt.currentInput, code?.rawValue == input,
              let raw = attempt.responseHex else { throw InputConfigurationError.invalidObservation }
        let fields = raw.split(separator: " ")
        guard fields.allSatisfy({ $0.utf8.count == 2 }), fields.count <= 16 else { throw InputConfigurationError.invalidObservation }
        let bytes = fields.compactMap { UInt8($0, radix: 16) }
        guard bytes.count == fields.count, DDCProtocol.parseInputReply(bytes) == .value(input) else {
            throw InputConfigurationError.invalidObservation
        }
        try appendEvidence(kind: .validatedQuery, source: source, recordedAt: recordedAt)
    }

    private mutating func appendEvidence(kind: EvidenceKind, source: String, recordedAt: Date) throws {
        try ConfigurationText.check(source)
        guard let code, recordedAt.timeIntervalSinceReferenceDate.isFinite else { throw InputConfigurationError.invalidEvidence }
        if kind == .userOSDConfirmation || kind == .userSwitchConfirmation {
            guard portKind != .unknown, !portLabel.isEmpty else { throw InputConfigurationError.invalidEvidence }
        }
        guard evidence.count < 1000 else { throw InputConfigurationError.invalidEvidence }
        try bump(code: false, mapping: false)
        evidence.append(InputEvidence(id: UUID(), kind: kind, recordedAt: recordedAt, codeRevision: codeRevision,
            mappingRevision: mappingRevision, value: code, portKind: portKind, portLabel: portLabel, source: source))
    }

    private mutating func bump(code: Bool, mapping: Bool) throws {
        guard revision < .max, (!code || codeRevision < .max), (!mapping || mappingRevision < .max) else {
            throw InputConfigurationError.revisionOverflow
        }
        revision += 1
        if code { codeRevision += 1 }; if mapping { mappingRevision += 1 }
    }

    func validate() throws {
        try ConfigurationText.check(displayName); try ConfigurationText.check(portLabel, allowEmpty: true)
        guard evidence.count <= 1000, Set(evidence.map(\.id)).count == evidence.count,
              codeRevision <= revision, mappingRevision <= revision else { throw InputConfigurationError.invalidDocument }
        for record in evidence {
            try ConfigurationText.check(record.source); try ConfigurationText.check(record.portLabel, allowEmpty: true)
            if record.kind == .userOSDConfirmation || record.kind == .userSwitchConfirmation {
                guard record.portKind != .unknown, !record.portLabel.isEmpty else { throw InputConfigurationError.invalidDocument }
            }
            guard record.recordedAt.timeIntervalSinceReferenceDate.isFinite,
                  record.codeRevision <= codeRevision, record.mappingRevision <= mappingRevision else {
                throw InputConfigurationError.invalidDocument
            }
            if record.codeRevision == codeRevision && record.value != code { throw InputConfigurationError.invalidDocument }
            if record.mappingRevision == mappingRevision && (record.portKind != portKind || record.portLabel != portLabel) {
                throw InputConfigurationError.invalidDocument
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        portKind = try c.decode(InputPortKind.self, forKey: .portKind)
        portLabel = try c.decode(String.self, forKey: .portLabel)
        code = try c.decodeIfPresent(InputCode.self, forKey: .code)
        lgAlt = try c.decodeIfPresent(Bool.self, forKey: .lgAlt) ?? false
        icon = try c.decodeIfPresent(InputIcon.self, forKey: .icon) ?? .display
        placement = try c.decodeIfPresent(InputMenuPlacement.self, forKey: .placement) ?? .first
        revision = try c.decode(UInt64.self, forKey: .revision)
        codeRevision = try c.decode(UInt64.self, forKey: .codeRevision)
        mappingRevision = try c.decode(UInt64.self, forKey: .mappingRevision)
        evidence = try c.decode([InputEvidence].self, forKey: .evidence)
        try validate()
    }
}
