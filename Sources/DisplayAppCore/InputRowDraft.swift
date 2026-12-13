import Foundation
import InputConfiguration

public struct InputRowDraft: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var code: String
    public var alt: Bool
    public var placement: InputMenuPlacement
    public var kind: InputPortKind
    public var label: String

    public init(_ entry: InputEntry? = nil) {
        id = entry?.id ?? UUID()
        name = entry?.displayName ?? ""
        code = entry?.code.map { String($0.rawValue) } ?? ""
        alt = entry?.lgAlt ?? false
        placement = entry?.placement ?? .first
        kind = entry?.portKind ?? .unknown
        label = entry?.portLabel ?? ""
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (code.isEmpty || UInt16(code) != nil)
    }

    func entry(from original: InputEntry?) throws -> InputEntry {
        guard isValid else { throw InputConfigurationError.invalidDocument }
        let value = UInt16(code).map(InputCode.init)
        var result = try original ?? InputEntry(id: id, displayName: name, portKind: kind, portLabel: label, code: value)
        try result.rename(name)
        try result.setPort(kind: kind, label: label)
        try result.setCode(value)
        try result.customize(lgAlt: alt, icon: result.icon, placement: placement)
        return result
    }
}
