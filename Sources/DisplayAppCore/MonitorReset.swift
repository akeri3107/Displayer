import CryptoKit
import Foundation
import InputConfiguration

/// 두 설정 파일 사이에서 앱이 종료돼도 사용자가 확인한 대상만 초기화한다.
struct MonitorReset: Codable, Equatable, Sendable {
    let key: DisplayKey
    let inputsDigest: Data
    let preferencesDigest: Data

    static func digest<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: try encoder.encode(value)))
    }
}

extension AppSettingsStore {
    func resetMonitor(_ key: DisplayKey, expected: [InputEntry]?, preferences: DisplayPreferences, inputs: InputSettingsStore) throws -> AppSettings {
        let intent = try MonitorReset(key: key, inputsDigest: MonitorReset.digest(expected), preferencesDigest: MonitorReset.digest(preferences))
        try transaction { latest in
            guard latest.pendingMonitorReset == nil, latest.preferences(for: key) == preferences,
                  try inputs.load().inputs(for: key) == expected else { throw InputConfigurationError.settingsConflict }
            latest.pendingMonitorReset = intent
        }
        return try finishMonitorReset(inputs: inputs)
    }

    func finishMonitorReset(inputs: InputSettingsStore) throws -> AppSettings {
        var conflict = false
        let result = try transaction { latest in
            guard let intent = latest.pendingMonitorReset else { return }
            let key = intent.key
            do {
                guard try MonitorReset.digest(latest.preferences(for: key)) == intent.preferencesDigest else {
                    throw InputConfigurationError.settingsConflict
                }
                try inputs.transaction { settings in
                    if let entries = settings.inputs(for: key) {
                        guard try MonitorReset.digest(Optional(entries)) == intent.inputsDigest else {
                            throw InputConfigurationError.settingsConflict
                        }
                        settings.removeDisplay(key)
                    }
                }
                latest.displays.removeValue(forKey: key.uuid.uuidString)
                if latest.preferredDisplay == key.uuid { latest.preferredDisplay = nil }
            } catch InputConfigurationError.settingsConflict { conflict = true }
            latest.pendingMonitorReset = nil
        }
        if conflict { throw InputConfigurationError.settingsConflict }
        return result
    }
}
