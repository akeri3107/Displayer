import DiagnosticsCore
import Foundation
import InputConfiguration
import InputSwitchCore

public struct ConnectedDisplay: Identifiable, Codable, Equatable, Sendable {
    public let target: DisplayTarget
    public let name: String
    public var id: String { "\(target.uuid ?? "unknown")-\(target.id)" }
    public var key: DisplayKey? { try? DisplayKey(target: target) }
    public init(target: DisplayTarget, name: String) { self.target = target; self.name = name }
}

public enum LiveInputState: Equatable, Sendable {
    case unknown, loading, value(InputCode), unavailable(String)
}

public struct GUIInputRequest: Codable, Sendable {
    public let id: UUID
    public let display: ConnectedDisplay
    public let input: InputEntry
    public init(id: UUID = UUID(), display: ConnectedDisplay, input: InputEntry) { self.id = id; self.display = display; self.input = input }
}

public enum GUIOperationResult: Equatable, Sendable {
    case notSent(String), completed(InputSwitchResult), outcomeUnknown
    public var message: String {
        switch self {
        case .notSent(let reason):
            switch reason {
            case "busy": return "다른 입력 전환이 진행 중입니다."
            case "setup_required": return "첫 입력 전환 안내를 확인해 주세요."
            case "read_only": return "읽기 전용 점검 모드입니다. 입력은 바뀌지 않습니다."
            case "settings_changed": return "입력 설정이 바뀌었습니다. 새로고침 후 다시 선택해 주세요."
            case "connection_changed": return "모니터 연결이 바뀌어 전송하지 않았습니다."
            default: return "전송하지 못했습니다. 연결과 설정을 확인해 주세요."
            }
        case .outcomeUnknown: return "작업이 중단돼 전송 여부를 확인할 수 없습니다. 복귀 방법으로 화면을 확인해 주세요."
        case .completed(let result):
            switch result.state {
            case .notSent: return "연결 또는 설정이 바뀌어 전송하지 않았습니다."
            case .transportFailure: return "모니터 전송 중 오류가 발생했습니다. 실제 화면을 확인해 주세요."
            case .connectionLost: return "전송 후 연결이 바뀌어 화면 전환을 확인할 수 없습니다."
            case .sentUnconfirmed: return "전송했습니다. 실제 화면 전환 여부는 확인되지 않았습니다."
            case .readbackMatched: return "입력 보고값이 일치합니다. 실제 화면은 직접 확인해 주세요."
            case .userConfirmed: return "사용자가 실제 화면 전환을 확인했습니다."
            }
        }
    }
}

public protocol DisplayCatalogService: Sendable {
    var generation: UInt64 { get }
    func connectedDisplays() async throws -> [ConnectedDisplay]
}

public protocol GUIBackendService: Sendable {
    func inspect(_ display: ConnectedDisplay) async -> LiveInputState
    func switchInput(_ request: GUIInputRequest, authorize: @escaping @Sendable () async -> Bool) async -> GUIOperationResult
    func cancelAll()
}

// Phase 3에는 변경 메서드 자체를 제공하지 않는다. 향후 구현도 독립 서비스에 둔다.
public protocol HDRService: Sendable { func readState(for target: DisplayTarget) async -> HDRReport }
public protocol ColorProfileService: Sendable { func readCurrentProfile(for target: DisplayTarget) async -> ICCReport }

public enum AppWorkerAction: String, Codable, Sendable { case inspect, prepareSwitch }
public struct AppWorkerRequest: Codable, Sendable {
    public let nonce: UUID
    public let action: AppWorkerAction
    public let selection: GUIInputRequest
    public init(nonce: UUID, action: AppWorkerAction, selection: GUIInputRequest) { self.nonce = nonce; self.action = action; self.selection = selection }
}
public struct AppWorkerReply: Codable, Sendable {
    public let requestID: UUID
    public let kind: String
    public let value: InputCode?
    public let reason: String?
    public let hdr: Bool?
    public let scale: SDRBrightnessScale?
    public let brightnessPercent: Int?
    public let result: InputSwitchResult?
    public init(requestID: UUID, kind: String, value: InputCode? = nil, reason: String? = nil, result: InputSwitchResult? = nil, brightnessPercent: Int? = nil, hdr: Bool? = nil, scale: SDRBrightnessScale? = nil) {
        self.hdr = hdr; self.scale = scale
        self.brightnessPercent = brightnessPercent
        self.requestID = requestID; self.kind = kind; self.value = value; self.reason = reason; self.result = result
    }
}
public struct AppWorkerDecision: Codable, Sendable {
    public let nonce: UUID
    public let requestID: UUID
    public let authorized: Bool
    public init(nonce: UUID, requestID: UUID, authorized: Bool) { self.nonce = nonce; self.requestID = requestID; self.authorized = authorized }
}
