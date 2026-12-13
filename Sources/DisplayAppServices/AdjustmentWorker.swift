import Darwin
import DiagnosticsCore
import DisplayAppCore
import Foundation
import InputConfiguration
import InputSwitchCore
import PrivateDisplayBackend
import PrivateInputSwitchBackend

extension AppWorkerHost {
    public static func adjust(nonce: UUID) {
        guard parentIsSameApplication(), isatty(STDIN_FILENO) == 0 else { exit(77) }
        signal(SIGALRM, SIG_DFL); alarm(15)
        let reader = WorkerLineReader(STDIN_FILENO)
        guard let request = try? reader.read(AdjustmentRequest.self, seconds: 3), request.nonce == nonce,
              let key = request.display.key else { return }
        let target = request.display.target
        var mode: Bool?
        var scale: SDRBrightnessScale?
        func reply(_ kind: String, _ message: String? = nil, observed: Int? = nil) throws {
            try WorkerIPC.write(AppWorkerReply(requestID: request.id, kind: kind, reason: message, brightnessPercent: observed, hdr: mode, scale: scale), to: .standardOutput)
        }
        func allowed() -> Bool {
            parentIsSameApplication() && (!request.adjustment.isWrite || ProcessInfo.processInfo.environment["DISPLAYER_DISABLE_WRITES"] != "1")
        }
        do {
            guard allowed(), RegistryMatcher.identityMatches(target) else { try reply("failed", "연결 또는 실행 모드를 확인해 주세요."); return }
            let lease = try SwitchLease()
            defer { withExtendedLifetime(lease) {} }
            let backend = AVInputSwitchBackend(target: target)
            let identity: DisplayMatchSnapshot?
            let hdr: Bool?
            switch request.adjustment {
            case .brightness, .readBrightness:
                hdr = HDRReader.read(displayID: target.id).enabled
                mode = hdr
                guard let hdr else { try reply("failed", "화면의 HDR 상태를 확인할 수 없습니다."); return }
                identity = hdr ? nil : backend.currentIdentity()
                guard hdr || identity != nil else { try reply("failed", "이 연결에서 DDC 서비스를 식별할 수 없습니다."); return }
            case .mode: identity = nil; hdr = nil
            }
            try reply("prepared")
            let decision = try reader.read(AppWorkerDecision.self, seconds: 5, pumpRunLoop: true)
            guard decision.nonce == nonce, decision.requestID == request.id, decision.authorized, allowed(),
                  RegistryMatcher.identityMatches(target) else { return }
            let message: String
            var observed: Int?
            switch request.adjustment {
            case .brightness, .readBrightness:
                let percent: Int?
                if case .brightness(let value) = request.adjustment {
                    guard (0...100).contains(value) else { return }
                    percent = value
                } else { percent = nil }
                guard let hdr, HDRReader.read(displayID: target.id).enabled == hdr else {
                    try reply("finished", "화면 모드가 바뀌었습니다."); return
                }
                if hdr {
                    message = SystemHDRBrightness.adjust(target: target, percent: percent, observed: &observed)
                } else if let identity {
                    scale = request.scale
                    message = backend.brightness(target: target, expected: identity, percent: percent, observed: &observed, scale: &scale)
                } else { return }
            case .mode(let hdr, let url):
                let store = AppSettingsStore()
                message = try SettingsFileLock.withExclusiveAccess(to: store.fileURL) {
                    let prefs = try store.load().preferences(for: key)
                    guard (hdr ? prefs.hdrProfile : prefs.sdrProfile) == url else { return "프로필 설정이 바뀌었습니다. 새로고침해 주세요." }
                    return DisplayModeControl.apply(target: target, hdr: hdr, profile: url)
                }
                mode = RegistryMatcher.identityMatches(target) ? HDRReader.read(displayID: target.id).enabled : nil
            }
            try reply("finished", message, observed: observed)
        } catch SwitchLease.Failure.alreadyRunning { try? reply("failed", "다른 모니터 작업이 진행 중입니다.") }
        catch { try? reply("finished", "작업 결과를 확인할 수 없습니다.") }
    }
}
