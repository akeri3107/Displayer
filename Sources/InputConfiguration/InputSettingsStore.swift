import CryptoKit
import Foundation

/// 디스플레이 API를 호출하지 않고 사용자 설정 JSON만 다룬다.
public struct InputSettingsStore: Sendable {
    public let fileURL: URL
    private static let maximumFileBytes = 2 * 1024 * 1024

    public init(fileURL: URL = InputSettingsStore.defaultFileURL) { self.fileURL = fileURL }
    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Displayer/inputs.json")
    }

    public func load() throws -> InputSettings {
        guard fileURL.isFileURL else { throw InputConfigurationError.unsafeFile }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            // 끊어진 심볼릭 링크도 '설정 없음'으로 취급하지 않는다.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path)) != nil {
                throw InputConfigurationError.unsafeFile
            }
            return InputSettings()
        }
        try checkExistingFile()
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch { throw InputConfigurationError.unreadableFile }
        guard data.count <= Self.maximumFileBytes else { throw InputConfigurationError.invalidDocument }
        do {
            var settings = try JSONDecoder().decode(InputSettings.self, from: data)
            settings.storageVersion = Data(SHA256.hash(data: data))
            return settings
        }
        catch let error as InputConfigurationError { throw error }
        catch { throw InputConfigurationError.invalidDocument }
    }

    public func save(_ settings: InputSettings) throws {
        try SettingsFileLock.withExclusiveAccess(to: fileURL) {
            let existing = try load()
            guard settings.storageVersion == existing.storageVersion else { throw InputConfigurationError.settingsConflict }
            try write(settings)
        }
    }

    /// 최신 파일에서 필요한 항목만 편집한다. 동시 CLI/GUI의 다른 변경을 보존한다.
    @discardableResult
    public func transaction(_ edit: (inout InputSettings) throws -> Void) throws -> InputSettings {
        try SettingsFileLock.withExclusiveAccess(to: fileURL) {
            var settings = try load()
            try edit(&settings)
            try write(settings)
            return try load()
        }
    }

    private func write(_ settings: InputSettings) throws {
        try settings.validate()
        // 손상되거나 알 수 없는 버전의 기존 설정을 초기값으로 덮어쓰지 않는다.
        _ = try load()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        guard data.count <= Self.maximumFileBytes else { throw InputConfigurationError.invalidDocument }
        do {
            let parent = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch { throw InputConfigurationError.saveFailed }
    }

    private func checkExistingFile() throws {
        let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else { throw InputConfigurationError.unsafeFile }
        guard (values.fileSize ?? 0) <= Self.maximumFileBytes else { throw InputConfigurationError.invalidDocument }
    }
}
