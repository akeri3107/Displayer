import Darwin
import DiagnosticsCore
import DisplayAppCore
import Foundation
import InputConfiguration
import InputSwitchCore
import PrivateInputSwitchBackend

public enum AppWorkerHost {
    /// 같은 앱 실행 파일이 실제 부모인 경우에만 허용한다. 셸/CLI에서 직접 호출하면 거부한다.
    public static func parentIsSameApplication() -> Bool {
        guard getppid() > 1, let own = Bundle.main.executableURL else { return false }
        var path = [UInt8](repeating: 0, count: 4096)
        let size = proc_pidpath(getppid(), &path, UInt32(path.count))
        guard size > 0, let parent = String(bytes: path.prefix(while: { $0 != 0 }), encoding: .utf8) else { return false }
        return URL(fileURLWithPath: parent).resolvingSymlinksInPath() == own.resolvingSymlinksInPath()
    }

    public static func run(nonce: UUID) {
        guard parentIsSameApplication(), isatty(STDIN_FILENO) == 0 else { exit(77) }
        _ = dup2(FileHandle.nullDevice.fileDescriptor, STDERR_FILENO)
        signal(SIGALRM, SIG_DFL); alarm(15)
        let reader = WorkerLineReader(STDIN_FILENO)
        guard let request = try? reader.read(AppWorkerRequest.self, seconds: 3), request.nonce == nonce else { exit(64) }
        let selection = request.selection
        func emit(_ kind: String, reason: String? = nil, value: InputCode? = nil, result: InputSwitchResult? = nil) {
            try? WorkerIPC.write(AppWorkerReply(requestID: selection.id, kind: kind, value: value, reason: reason, result: result), to: .standardOutput)
        }
        do {
            let target = selection.display.target
            guard !target.builtIn, let key = selection.display.key else { emit("failed", reason: "invalid_display"); return }
            let lease = try SwitchLease()
            defer { withExtendedLifetime(lease) {} }
            let backend = AVInputSwitchBackend(target: target)
            if request.action == .inspect {
                guard let identity = backend.currentIdentity(), identity.rejectionReason == nil else { emit("inspected", reason: "matching_unavailable"); return }
                switch backend.readInputOnce(expected: identity) {
                case .value(let code): emit("inspected", value: code)
                case .disconnected: emit("inspected", reason: "connection_changed")
                case .unavailable(let reason): emit("inspected", reason: reason)
                }
                return
            }
            guard ProcessInfo.processInfo.environment["DISPLAYER_DISABLE_WRITES"] != "1" else { emit("failed", reason: "read_only"); return }
            let store = InputSettingsStore()
            let settings = try store.load()
            guard settings.input(display: key, id: selection.input.id) == selection.input else { emit("failed", reason: "settings_changed"); return }
            let controller = InputSwitchController(backend: backend)
            let plan = try controller.prepare(display: key, inputID: selection.input.id, settings: settings, recoveryLabel: "모니터 OSD")
            emit("prepared")
            let decision = try reader.read(AppWorkerDecision.self, seconds: 5, pumpRunLoop: true)
            guard decision.nonce == nonce, decision.requestID == selection.id, decision.authorized else { emit("failed", reason: "cancelled"); return }
            alarm(15)
            guard ProcessInfo.processInfo.environment["DISPLAYER_DISABLE_WRITES"] != "1" else { emit("failed", reason: "read_only"); return }
            // 최신 설정을 고정한 채 한 번만 전송한다. 설정 변경과 전송의 경합도 차단한다.
            let result = try SettingsFileLock.withExclusiveAccess(to: store.fileURL) {
                let latest = try store.load()
                let refreshed = try controller.refreshBeforeConfirmation(plan, settings: latest)
                guard let code = selection.input.code else { throw InputConfigurationError.invalidHex }
                let consent = GUIInputConsent(display: key, inputID: selection.input.id, code: code)
                return controller.executeGUI(refreshed, settings: latest, consent: consent)
            }
            emit("result", result: result)
        } catch SwitchLease.Failure.alreadyRunning { emit("failed", reason: "busy") }
        catch { emit("failed", reason: "connection_or_settings_unavailable") }
    }
}
