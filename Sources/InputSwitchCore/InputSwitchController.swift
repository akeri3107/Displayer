import DiagnosticsCore
import Foundation
import InputConfiguration

public enum InputSwitchState: String, Codable, Sendable {
    case notSent, transportFailure, sentUnconfirmed, connectionLost, readbackMatched, userConfirmed
}

public struct InputSwitchResult: Codable, Equatable, Sendable {
    public let requestID: UUID
    public let state: InputSwitchState
    public let detail: String
    public let transportIOReturn: Int32?
    public let observedCode: InputCode?
}

public enum InputTransmission: Equatable, Sendable {
    case notSent(String), transportFailure(Int32), sent
}
public enum InputReadback: Equatable, Sendable {
    case disconnected, unavailable(String), value(InputCode)
}

/// 생성 권한은 확인을 마친 제어기에만 있다. 임의 바이트·feature를 받지 않는다.
public struct InputWritePermit: Sendable {
    public let requestID: UUID
    public let identity: DisplayMatchSnapshot
    public let packet: SetInputSourcePacket
    fileprivate init(requestID: UUID, identity: DisplayMatchSnapshot, code: InputCode, lgAlt: Bool) {
        self.requestID = requestID; self.identity = identity; self.packet = SetInputSourcePacket(input: code, lgAlt: lgAlt)
    }
}

public protocol InputSwitchBackend: AnyObject, Sendable {
    func currentIdentity() -> DisplayMatchSnapshot?
    func transmitOnce(_ permit: InputWritePermit) -> InputTransmission
    func readInputOnce(expected: DisplayMatchSnapshot) -> InputReadback
}

public struct SwitchExecutionContext: Sendable {
    public let interactive: Bool
    public let automation: Bool
    public init(interactive: Bool, automation: Bool) { self.interactive = interactive; self.automation = automation }
    public static func automationDetected(in environment: [String: String]) -> Bool {
        ["CI", "CONTINUOUS_INTEGRATION", "GITHUB_ACTIONS", "TF_BUILD", "BUILD_NUMBER"].contains {
            guard let value = environment[$0] else { return false }
            return !value.isEmpty && !["false", "0"].contains(value.lowercased())
        }
    }
}

public enum SwitchPreparationError: Error, Equatable {
    case inputNotFound, codeNotConfigured, uncertainDisplay, wrongDisplay, unsupportedRoute, invalidRecoveryLabel
    case inputChangedBeforeConfirmation, connectionChangedBeforeConfirmation, requestUnavailable
}

public struct InputSwitchPlan: Sendable {
    public let requestID: UUID
    public let display: DisplayKey
    public let input: InputEntry
    public let recoveryLabel: String
    public var code: InputCode { input.code! } // 준비 시 nil을 거부하며 입력은 불변이다.
    public var confirmationText: String {
        "SEND \(display.uuid.uuidString) \(input.id.uuidString) \(code.hex)" + (input.provisional ? " UNVERIFIED" : "")
    }
    public var observationText: String { "OBSERVED \(requestID.uuidString)" }
    fileprivate let owner: UUID
    fileprivate let identity: DisplayMatchSnapshot
    fileprivate let preparedAt: UInt64
}

public final class InputSwitchController: @unchecked Sendable {
    private let lock = NSLock()
    private let executionLock = NSLock()
    private let owner = UUID()
    private let backend: any InputSwitchBackend
    private var used = Set<UUID>()
    public init(backend: any InputSwitchBackend) { self.backend = backend }

    public func prepare(display: DisplayKey, inputID: UUID, settings: InputSettings, recoveryLabel: String,
                        now: UInt64 = DispatchTime.now().uptimeNanoseconds) throws -> InputSwitchPlan {
        guard !recoveryLabel.trimmingCharacters(in: .whitespaces).isEmpty,
              recoveryLabel.count <= 160, SafeText.display(recoveryLabel) == recoveryLabel else {
            throw SwitchPreparationError.invalidRecoveryLabel
        }
        guard let input = settings.input(display: display, id: inputID) else { throw SwitchPreparationError.inputNotFound }
        guard input.code != nil else { throw SwitchPreparationError.codeNotConfigured }
        guard let identity = backend.currentIdentity(), identity.rejectionReason == nil else { throw SwitchPreparationError.uncertainDisplay }
        guard (try? DisplayKey(target: identity.target)) == display else { throw SwitchPreparationError.wrongDisplay }
        guard identity.chipAddress == 0x37 else { throw SwitchPreparationError.unsupportedRoute }
        return InputSwitchPlan(requestID: UUID(), display: display, input: input, recoveryLabel: recoveryLabel,
                               owner: owner, identity: identity, preparedAt: now)
    }

    /// 모든 경로에서 소비된 요청의 재전송을 막는다. 재시도·코드 탐색·자동 복귀는 없다.
    public func execute(_ plan: InputSwitchPlan, settings: InputSettings, context: SwitchExecutionContext,
                        confirmation: String?, verifyRead: Bool = false,
                        now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> InputSwitchResult {
        execute(plan, settings: settings, context: context,
            confirmationInput: confirmation.map(ConfirmationInput.line) ?? .userCancelled, verifyRead: verifyRead, now: now)
    }

    /// 최종 문구 표시 직전 최신 레코드와 같은 연결인지 재확인하고 입력 대기 기준 시각을 갱신한다.
    public func refreshBeforeConfirmation(_ plan: InputSwitchPlan, settings: InputSettings,
                                          now: UInt64 = DispatchTime.now().uptimeNanoseconds) throws -> InputSwitchPlan {
        guard plan.owner == owner, !lock.withLock({ used.contains(plan.requestID) }) else { throw SwitchPreparationError.requestUnavailable }
        guard settings.input(display: plan.display, id: plan.input.id) == plan.input else { throw SwitchPreparationError.inputChangedBeforeConfirmation }
        guard let current = backend.currentIdentity(), current.rejectionReason == nil, current == plan.identity else {
            throw SwitchPreparationError.connectionChangedBeforeConfirmation
        }
        return InputSwitchPlan(requestID: plan.requestID, display: plan.display, input: plan.input, recoveryLabel: plan.recoveryLabel,
                               owner: owner, identity: plan.identity, preparedAt: now)
    }

    public func execute(_ plan: InputSwitchPlan, settings: InputSettings, context: SwitchExecutionContext,
                        confirmationInput: ConfirmationInput, verifyRead: Bool = false,
                        now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> InputSwitchResult {
        executeOnce(plan, settings: settings, verifyRead: verifyRead, now: now) {
            guard context.interactive, !context.automation else { return "interactive_terminal_required" }
            return confirmationInput.rejectionDetail(expected: plan.confirmationText)
        }
    }

    /// GUI 전용 명시 클릭 경로. CLI 인자/TTY 확인에는 연결하지 않는다.
    public func executeGUI(_ plan: InputSwitchPlan, settings: InputSettings, consent: GUIInputConsent,
                           now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> InputSwitchResult {
        executeOnce(plan, settings: settings, verifyRead: false, now: now) {
            guard consent.display == plan.display, consent.inputID == plan.input.id, consent.code == plan.code else { return "gui_selection_changed" }
            return nil
        }
    }

    private func executeOnce(_ plan: InputSwitchPlan, settings: InputSettings, verifyRead: Bool, now: UInt64,
                             authorizationFailure: () -> String?) -> InputSwitchResult {
        func result(_ state: InputSwitchState, _ detail: String, code: Int32? = nil, observed: InputCode? = nil) -> InputSwitchResult {
            InputSwitchResult(requestID: plan.requestID, state: state, detail: detail, transportIOReturn: code, observedCode: observed)
        }
        guard plan.owner == owner else { return result(.notSent, "foreign_request") }
        guard lock.withLock({ used.insert(plan.requestID).inserted }) else { return result(.notSent, "request_already_used") }
        guard executionLock.try() else { return result(.notSent, "another_request_running") }
        defer { executionLock.unlock() }
        if let detail = authorizationFailure() { return result(.notSent, detail) }
        guard now >= plan.preparedAt, now - plan.preparedAt <= 120_000_000_000 else { return result(.notSent, "plan_expired") }
        guard settings.input(display: plan.display, id: plan.input.id) == plan.input else { return result(.notSent, "input_changed") }
        guard let current = backend.currentIdentity(), current.rejectionReason == nil,
              current == plan.identity else { return result(.notSent, "connection_changed") }
        let permit = InputWritePermit(requestID: plan.requestID, identity: current, code: plan.code, lgAlt: plan.input.lgAlt)
        switch backend.transmitOnce(permit) {
        case .notSent(let detail): return result(.notSent, detail)
        case .transportFailure(let code): return result(.transportFailure, "ioav_error_no_retry", code: code)
        case .sent: break
        }
        guard backend.currentIdentity() == current else { return result(.connectionLost, "connection_changed_after_send", code: 0) }
        guard verifyRead, !plan.input.lgAlt else { return result(.sentUnconfirmed, "readback_not_requested", code: 0) }
        switch backend.readInputOnce(expected: current) {
        case .disconnected: return result(.connectionLost, "connection_lost_during_readback", code: 0)
        case .unavailable(let detail): return result(.sentUnconfirmed, detail, code: 0)
        case .value(let observed):
            return result(observed == plan.code ? .readbackMatched : .sentUnconfirmed,
                observed == plan.code ? "readback_matches_not_physical_confirmation" : "readback_differs_no_retry", code: 0, observed: observed)
        }
    }

    public func acknowledgeObservation(_ result: InputSwitchResult, plan: InputSwitchPlan, text: String?) -> InputSwitchResult {
        lock.withLock {
            guard plan.owner == owner, result.requestID == plan.requestID, used.contains(plan.requestID),
                  [.sentUnconfirmed, .connectionLost, .readbackMatched].contains(result.state),
                  text == plan.observationText else { return result }
            // 설정이나 검증 근거는 자동 저장하지 않는다.
            return InputSwitchResult(requestID: result.requestID, state: .userConfirmed, detail: result.detail,
                transportIOReturn: result.transportIOReturn, observedCode: result.observedCode)
        }
    }

    public static func selectTarget(display: DisplayKey, online: [DisplayTarget]) throws -> DisplayTarget {
        let candidates = online.filter { $0.uuid.flatMap(UUID.init(uuidString:)) == display.uuid }
        guard candidates.count == 1, let target = candidates.first, (try? DisplayKey(target: target)) == display else {
            throw SwitchPreparationError.uncertainDisplay
        }
        return target
    }
}

/// 승인된 UI 동작에만 생성한다. 실기 작업자는 부모 앱·개별 요청 nonce를 먼저 확인한다.
public struct GUIInputConsent: Sendable {
    public let display: DisplayKey
    public let inputID: UUID
    public let code: InputCode
    public init(display: DisplayKey, inputID: UUID, code: InputCode) {
        self.display = display; self.inputID = inputID; self.code = code
    }
}
