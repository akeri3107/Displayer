import Foundation

public enum InputConfigurationError: Error, Hashable, Sendable {
    case invalidHex, invalidText, invalidDisplay, duplicateDisplay, duplicateInput, displayNotFound, inputNotFound
    case invalidObservation, invalidEvidence, unsupportedSchema, invalidDocument, revisionOverflow
    case unreadableFile, unsafeFile, saveFailed
    case settingsConflict, settingsBusy
}

public struct InputCode: Hashable, Sendable, Codable {
    public let rawValue: UInt16
    public init(_ value: UInt16) { rawValue = value }
    public init(hex: String) throws {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("0x") || value.hasPrefix("0X") { value.removeFirst(2) }
        guard (1 ... 4).contains(value.utf8.count), value.utf8.allSatisfy({
            (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0)
        }), let parsed = UInt16(value, radix: 16) else { throw InputConfigurationError.invalidHex }
        rawValue = parsed
    }
    public var hex: String { String(format: "0x%04X", rawValue) }
    public init(from decoder: Decoder) throws { try self.init(hex: decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer(); try container.encode(hex)
    }
}

enum ConfigurationText {
    static func check(_ value: String, allowEmpty: Bool = false) throws {
        guard value.count <= 160, (allowEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || (0x202A ... 0x202E).contains($0.value) ||
                    (0x2066 ... 0x2069).contains($0.value)
              }) else { throw InputConfigurationError.invalidText }
    }
}
