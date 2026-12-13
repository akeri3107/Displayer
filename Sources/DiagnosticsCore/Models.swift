import Foundation

public struct DisplayTarget: Codable, Equatable, Sendable {
    public var id: UInt32
    public var uuid: String?
    public var vendorID: UInt32
    public var productID: UInt32
    public var builtIn: Bool

    public init(id: UInt32, uuid: String?, vendorID: UInt32, productID: UInt32, builtIn: Bool) {
        self.id = id; self.uuid = uuid; self.vendorID = vendorID
        self.productID = productID; self.builtIn = builtIn
    }
}

public struct EDRReport: Codable, Sendable {
    public var current: Double
    public var potential: Double
    public var reference: Double
    public init(current: Double, potential: Double, reference: Double) {
        self.current = current; self.potential = potential; self.reference = reference
    }
}

public struct ICCReport: Codable, Sendable {
    public var status: String
    public var name: String?
    public var md5: String?
    public var profileClass: String?
    public var colorSpace: String?
    public init(status: String, name: String? = nil, md5: String? = nil,
                profileClass: String? = nil, colorSpace: String? = nil) {
        self.status = status; self.name = name; self.md5 = md5
        self.profileClass = profileClass; self.colorSpace = colorSpace
    }
}

public struct HDRReport: Codable, Sendable {
    public var status: String
    public var backend: String?
    public var supported: Bool?
    public var enabled: Bool?
    public let liveSystemSettingComparisonPerformed: Bool
    public init(status: String, backend: String? = nil, supported: Bool? = nil, enabled: Bool? = nil) {
        self.status = status; self.backend = backend; self.supported = supported; self.enabled = enabled
        self.liveSystemSettingComparisonPerformed = false
    }
}

public struct RegistryReport: Codable, Sendable {
    public var status: String
    public var evidence: [String]
    public var externalProxyCount: Int
    public var connection: [String]
    public var edid: EDIDSummary?
    public init(status: String, evidence: [String] = [], externalProxyCount: Int = 0,
                connection: [String] = [], edid: EDIDSummary? = nil) {
        self.status = status; self.evidence = evidence; self.externalProxyCount = externalProxyCount
        self.connection = connection; self.edid = edid
    }
}

public struct Inspection: Codable, Sendable {
    public var hdr: HDRReport
    public var registry: RegistryReport
    public init(hdr: HDRReport, registry: RegistryReport) { self.hdr = hdr; self.registry = registry }
}

public struct DDCAttempt: Codable, Sendable {
    public var number: Int
    public var elapsedMilliseconds: Double
    public var requestHex: String
    public var responseHex: String?
    public var sendIOReturn: String?
    public var readIOReturn: String?
    public var status: String
    public var currentInput: UInt16?
    public var inputName: String?
    public var reason: String?
    public var quietWaitMilliseconds: Int?
    public var sincePreviousAttemptMilliseconds: Double?
    public var responseWaitMilliseconds: Int?
    public var responseBufferLength: Int?
    public var declaredFrameLength: Int?
    public var checksumValid: Bool?
    public var validationDetail: String?
    public init(number: Int, elapsedMilliseconds: Double = 0, responseHex: String? = nil,
                sendIOReturn: String? = nil, readIOReturn: String? = nil,
                status: String, currentInput: UInt16? = nil) {
        self.number = number; self.elapsedMilliseconds = elapsedMilliseconds
        requestHex = DDCProtocol.hex(DDCProtocol.inputQuery)
        self.responseHex = responseHex; self.sendIOReturn = sendIOReturn; self.readIOReturn = readIOReturn
        self.status = status; self.currentInput = currentInput
        inputName = currentInput.map(DDCProtocol.inputName)
    }
}

// Worker emits one JSON line per event so completed samples survive a later crash/timeout.
public struct ProbeEvent: Codable, Sendable {
    public var kind: String
    public var inspection: Inspection?
    public var attempt: DDCAttempt?
    public var message: String?
    public init(kind: String, inspection: Inspection? = nil, attempt: DDCAttempt? = nil, message: String? = nil) {
        self.kind = kind; self.inspection = inspection; self.attempt = attempt; self.message = message
    }
}

public struct DDCReport: Codable, Sendable {
    public var status: String
    public var attempts: [DDCAttempt]
    public var successfulSamples: Int
    public var lastAttemptStatus: String?
    public var possibleCauses: [String]
    public init(status: String, attempts: [DDCAttempt] = [], possibleCauses: [String] = []) {
        self.status = status; self.attempts = attempts
        self.successfulSamples = attempts.filter { $0.status == "ok" }.count
        self.lastAttemptStatus = attempts.last?.status
        self.possibleCauses = possibleCauses
    }
}

public struct DisplayReport: Codable, Sendable {
    public var target: DisplayTarget
    public var name: String?
    public var edr: EDRReport?
    public var icc: ICCReport
    public var inspection: Inspection?
    public var privateProbeStatus: String
    public var ddc: DDCReport
    public init(target: DisplayTarget, name: String?, edr: EDRReport?, icc: ICCReport,
                inspection: Inspection? = nil, privateProbeStatus: String = "not_run",
                ddc: DDCReport = .init(status: "not_run")) {
        self.target = target; self.name = name; self.edr = edr; self.icc = icc
        self.inspection = inspection; self.privateProbeStatus = privateProbeStatus; self.ddc = ddc
    }
}

public struct DiagnosticReport: Codable, Sendable {
    public let schemaVersion: Int
    public var osVersion: String
    public var architecture: String
    public var enumerationStatus: String
    public var displays: [DisplayReport]
    public var notes: [String]
    public init(osVersion: String, architecture: String, enumerationStatus: String,
                displays: [DisplayReport], notes: [String]) {
        self.schemaVersion = 2
        self.osVersion = osVersion; self.architecture = architecture
        self.enumerationStatus = enumerationStatus; self.displays = displays; self.notes = notes
    }
}

public enum SafeText {
    // Strip terminal control characters, bidi controls and bound OS-provided descriptions.
    public static func display(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet(charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}").contains($0)
        }).prefix(160))
    }
}
