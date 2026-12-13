import DiagnosticsCore
import Foundation
import InputConfiguration

public struct InputAcknowledgement: Codable, Equatable, Sendable {
    public let code: InputCode?
    public let codeRevision: UInt64
    public let mappingRevision: UInt64
    public init(_ input: InputEntry) { code = input.code; codeRevision = input.codeRevision; mappingRevision = input.mappingRevision }
}

public struct SavedMonitor: Codable, Equatable, Sendable {
    public let key: DisplayKey
    public let modelName: String
}

public struct DisplayPreferences: Codable, Equatable, Sendable {
    public var savedMonitor: SavedMonitor?
    public var name = ""
    public var hdrProfile: URL?
    public var sdrProfile: URL?
    public var recoveryMethod = ""
    public var setupAcknowledged = false
    public var inputWarnings: [String: InputAcknowledgement] = [:]
    public init() {}
    public func warningAcknowledged(for input: InputEntry) -> Bool { inputWarnings[input.id.uuidString] == InputAcknowledgement(input) }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public var hideWithoutExternalDisplay: Bool?
    public var hidesMenuWhenDisconnected: Bool { hideWithoutExternalDisplay ?? true }
    var pendingMonitorReset: MonitorReset?
    public var preferredDisplay: UUID?
    public var displays: [String: DisplayPreferences]
    public init() { schemaVersion = 1; displays = [:] }
    public func preferences(for display: DisplayKey) -> DisplayPreferences { displays[display.uuid.uuidString] ?? DisplayPreferences() }
    public mutating func edit(_ display: DisplayKey, _ edit: (inout DisplayPreferences) -> Void) {
        var value = preferences(for: display); edit(&value); displays[display.uuid.uuidString] = value
    }
    func validate() throws {
        guard schemaVersion == 1, displays.count <= 64 else { throw InputConfigurationError.unsupportedSchema }
        for (key, value) in displays {
            if let monitor = value.savedMonitor {
                guard monitor.key.uuid == UUID(uuidString: key), monitor.modelName.count <= 160,
                      SafeText.display(monitor.modelName) == monitor.modelName else { throw InputConfigurationError.invalidDocument }
            }
            guard UUID(uuidString: key) != nil, value.inputWarnings.count <= 256,
                  value.name.count <= 160, value.recoveryMethod.count <= 160,
                  SafeText.display(value.name) == value.name,
                  SafeText.display(value.recoveryMethod) == value.recoveryMethod,
                  !value.setupAcknowledged || !value.recoveryMethod.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw InputConfigurationError.invalidDocument
            }
        }
    }
}

public struct AppSettingsStore: Sendable {
    public let fileURL: URL
    public static var defaultURL: URL { InputSettingsStore.defaultFileURL.deletingLastPathComponent().appendingPathComponent("app-settings.json") }
    public init(fileURL: URL = AppSettingsStore.defaultURL) { self.fileURL = fileURL }
    public func load() throws -> AppSettings {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path)) == nil else { throw InputConfigurationError.unsafeFile }
            return AppSettings()
        }
        let info = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 262_144 else { throw InputConfigurationError.unsafeFile }
        let settings: AppSettings
        do { settings = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: fileURL)) }
        catch { throw InputConfigurationError.invalidDocument }
        try settings.validate(); return settings
    }
    @discardableResult
    public func transaction(_ edit: (inout AppSettings) throws -> Void) throws -> AppSettings {
        try SettingsFileLock.withExclusiveAccess(to: fileURL) {
            var settings = try load(); try edit(&settings); try settings.validate()
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            guard data.count <= 262_144 else { throw InputConfigurationError.invalidDocument }
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return settings
        }
    }
}
