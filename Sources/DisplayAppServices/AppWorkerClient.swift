import Darwin
import DisplayAppCore
import Foundation
import InputConfiguration

private final class WorkerConnection: @unchecked Sendable {
    let input = Pipe(); let output = Pipe()
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    var cancelled: Bool { lock.withLock { stopped } }
    lazy var reader = WorkerLineReader(output.fileHandleForReading.fileDescriptor)

    func start(executable: URL, nonce: UUID, adjustment: Bool = false) throws {
        let child = Process(); child.executableURL = executable; child.arguments = [adjustment ? "--display-worker" : "--app-worker", nonce.uuidString]
        child.standardInput = input; child.standardOutput = output; child.standardError = FileHandle.nullDevice
        try lock.withLock { guard !stopped else { throw WorkerIPCError.ended }; process = child }
        try child.run()
        if cancelled { child.terminate(); throw WorkerIPCError.ended }
        try? output.fileHandleForWriting.close(); try? input.fileHandleForReading.close()
    }

    func cancel() {
        let child = lock.withLock { stopped = true; return process }
        if let child, child.isRunning { child.terminate() }
    }
    func close() {
        cancel()
        try? input.fileHandleForWriting.close(); try? output.fileHandleForReading.close()
    }
}

public final class AppWorkerClient: GUIBackendService, @unchecked Sendable {
    private let executable: URL
    private let lock = NSLock()
    private var active: [UUID: WorkerConnection] = [:]
    public init(executable: URL) { self.executable = executable }
    private func trace(_ message: String) {
        if ProcessInfo.processInfo.environment["DISPLAYER_DIAGNOSTICS"] == "1" {
            FileHandle.standardOutput.write(Data(("Displayer 작업 상태: " + message + "\n").utf8))
        }
    }
    public func cancelAll() { let values = lock.withLock { Array(active.values) }; values.forEach { $0.cancel() } }
    private func register(_ id: UUID) -> WorkerConnection {
        let connection = WorkerConnection(); lock.withLock { active[id] = connection }; return connection
    }
    private func finish(_ id: UUID) { let connection = lock.withLock { active.removeValue(forKey: id) }; connection?.close() }

    public func inspect(_ display: ConnectedDisplay) async -> LiveInputState {
        do {
            let entry = try InputEntry(displayName: "상태 조회", portKind: .unknown)
            let selection = GUIInputRequest(display: display, input: entry); let nonce = UUID()
            let connection = register(selection.id); defer { finish(selection.id) }
            let executable = executable
            let reply = try await Task.detached {
                try connection.start(executable: executable, nonce: nonce)
                try WorkerIPC.write(AppWorkerRequest(nonce: nonce, action: .inspect, selection: selection), to: connection.input.fileHandleForWriting)
                return try connection.reader.read(AppWorkerReply.self, seconds: 13)
            }.value
            trace("\(reply.kind)/\(reply.reason ?? "reply_received")")
            guard reply.requestID == selection.id, !connection.cancelled, reply.kind == "inspected" else { return .unavailable(reply.reason ?? "inspection_unavailable") }
            if let value = reply.value { return .value(value) }
            return .unavailable(reply.reason ?? "input_unavailable")
        } catch { trace(error is WorkerIPCError ? "inspection_ipc_failed" : "inspection_launch_or_decode_failed"); return .unavailable("inspection_failed") }
    }

    public func switchInput(_ request: GUIInputRequest, authorize: @escaping @Sendable () async -> Bool) async -> GUIOperationResult {
        let nonce = UUID(); let connection = register(request.id); defer { finish(request.id) }
        let executable = executable
        do {
            let prepared = try await Task.detached {
                try connection.start(executable: executable, nonce: nonce)
                try WorkerIPC.write(AppWorkerRequest(nonce: nonce, action: .prepareSwitch, selection: request), to: connection.input.fileHandleForWriting)
                return try connection.reader.read(AppWorkerReply.self, seconds: 13)
            }.value
            guard prepared.requestID == request.id, prepared.kind == "prepared" else { return .notSent(prepared.reason ?? "prepare_failed") }
            guard !connection.cancelled, await authorize(), !connection.cancelled else { return .notSent("connection_changed") }
            // 승인된 이 요청에 대한 결정은 한 번만 쓴다. 실패 뒤 재시도하지 않는다.
            do {
                let reply = try await Task.detached {
                    guard !connection.cancelled else { throw WorkerIPCError.ended }
                    try WorkerIPC.write(AppWorkerDecision(nonce: nonce, requestID: request.id, authorized: true), to: connection.input.fileHandleForWriting)
                    return try connection.reader.read(AppWorkerReply.self, seconds: 16)
                }.value
                guard reply.requestID == request.id else { return .outcomeUnknown }
                if let result = reply.result { return .completed(result) }
                return .notSent(reply.reason ?? "write_refused")
            } catch { return .outcomeUnknown }
        } catch { return .notSent("prepare_failed") }
    }
}

extension AppWorkerClient: DisplayAdjustmentService {
    public func adjust(_ request: AdjustmentRequest, authorize: @escaping @Sendable () async -> Bool) async -> AdjustmentFeedback {
        // HDR 전환 자체가 디스플레이 재구성 알림을 일으킨다. 승인 후의 대상 검사는 작업자가 수행한다.
        let connection = WorkerConnection()
        defer { connection.close() }
        do {
            let executable = executable
            let prepared = try await Task.detached {
                try connection.start(executable: executable, nonce: request.nonce, adjustment: true)
                try WorkerIPC.write(request, to: connection.input.fileHandleForWriting)
                return try connection.reader.read(AppWorkerReply.self, seconds: 8)
            }.value
            guard prepared.requestID == request.id else { return AdjustmentFeedback("잘못된 작업 응답입니다.") }
            guard prepared.kind == "prepared" else { return AdjustmentFeedback(prepared.reason ?? "작업을 준비하지 못했습니다.", hdr: prepared.hdr) }
            guard await authorize() else { return AdjustmentFeedback("모니터 연결 또는 선택이 바뀌었습니다.") }
            let reply = try await Task.detached {
                try WorkerIPC.write(AppWorkerDecision(nonce: request.nonce, requestID: request.id, authorized: true), to: connection.input.fileHandleForWriting)
                return try connection.reader.read(AppWorkerReply.self, seconds: 12)
            }.value
            guard reply.requestID == request.id, reply.kind == "finished", let message = reply.reason else { return AdjustmentFeedback("작업 결과를 확인할 수 없습니다.") }
            return AdjustmentFeedback(message, brightnessPercent: reply.brightnessPercent, hdr: reply.hdr, scale: reply.scale)
        } catch { return AdjustmentFeedback("작업이 중단되어 결과를 확인할 수 없습니다.") }
    }
}
