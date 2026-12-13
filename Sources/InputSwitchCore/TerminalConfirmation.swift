import Darwin
import Foundation

public enum TerminalInputProblem: String, Sendable {
    case stdinNotTTY, stdoutNotTTY, stdinNotReadable, stdoutNotWritable
    case attributesUnavailable, canonicalModeRequired, foregroundRequired
}

public enum ConfirmationInput: Equatable, Sendable {
    case line(String), timedOut, endOfFile, userCancelled, tooLong
    case unavailable(TerminalInputProblem), readError(Int32)

    public func rejectionDetail(expected: String) -> String? {
        switch self {
        case .line(let text):
            if text.isEmpty || text == "CANCEL" { return "confirmation_user_cancelled" }
            return text == expected ? nil : "confirmation_mismatch"
        case .timedOut: return "confirmation_timeout"
        case .endOfFile: return "confirmation_eof"
        case .userCancelled: return "confirmation_user_cancelled"
        case .tooLong: return "confirmation_input_too_long"
        case .unavailable: return "confirmation_tty_unavailable"
        case .readError: return "confirmation_read_error"
        }
    }
}

public enum TerminalEnvironment {
    public static func problem(input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO,
                               requireForeground: Bool = true) -> TerminalInputProblem? {
        guard isatty(input) == 1 else { return .stdinNotTTY }
        guard isatty(output) == 1 else { return .stdoutNotTTY }
        let inputFlags = fcntl(input, F_GETFL)
        guard inputFlags >= 0, inputFlags & O_ACCMODE != O_WRONLY else { return .stdinNotReadable }
        let outputFlags = fcntl(output, F_GETFL)
        guard outputFlags >= 0, outputFlags & O_ACCMODE != O_RDONLY else { return .stdoutNotWritable }
        var attributes = termios()
        guard tcgetattr(input, &attributes) == 0 else { return .attributesUnavailable }
        guard attributes.c_lflag & tcflag_t(ICANON) != 0 else { return .canonicalModeRequired }
        if requireForeground && tcgetpgrp(input) != getpgrp() { return .foregroundRequired }
        return nil
    }

    /// 부모의 전경 권한 인계와 자식 시작 사이의 짧은 경합만 기다린다. 입력은 읽지 않는다.
    public static func awaitForeground(seconds: TimeInterval = 2) -> Bool {
        guard problem(requireForeground: false) == nil else { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + min(2, max(0, seconds))
        repeat {
            if tcgetpgrp(STDIN_FILENO) == getpgrp() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }
}

private final class ConfirmationInterrupt: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var cancelled: Bool { lock.withLock { value } }
    func cancel() { lock.withLock { value = true } }
}

public struct TerminalConfirmationRead: Sendable {
    public let input: ConfirmationInput
    public let elapsedMilliseconds: Int
}

public enum TerminalConfirmationReader {
    public static let maximumWaitSeconds: TimeInterval = 120

    /// poll과 read의 실제 반환값으로 EOF와 오류를 구분한다. 별도 읽기 스레드를 남기지 않는다.
    public static func read(timeout: TimeInterval = maximumWaitSeconds, onTick: () -> Void = {}) -> TerminalConfirmationRead {
        let start = ProcessInfo.processInfo.systemUptime
        func finish(_ input: ConfirmationInput) -> TerminalConfirmationRead {
            TerminalConfirmationRead(input: input, elapsedMilliseconds: Int(max(0, ProcessInfo.processInfo.systemUptime - start) * 1000))
        }
        if let problem = TerminalEnvironment.problem() { return finish(.unavailable(problem)) }
        let limit = timeout.isFinite ? min(maximumWaitSeconds, max(0, timeout)) : maximumWaitSeconds
        let deadline = start + limit
        let interrupt = ConfirmationInterrupt()
        let original = signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .userInitiated))
        source.setEventHandler { interrupt.cancel() }; source.resume()
        defer { source.cancel(); _ = signal(SIGINT, original) }
        var data = Data()
        while true {
            onTick()
            if interrupt.cancelled { return finish(.userCancelled) }
            if let problem = TerminalEnvironment.problem() { return finish(.unavailable(problem)) }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return finish(.timedOut) }
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let status = poll(&descriptor, 1, Int32(max(1, min(50, ceil(remaining * 1000)))))
            if interrupt.cancelled { return finish(.userCancelled) }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return finish(.timedOut) }
            if status < 0 {
                let code = errno
                if code == EINTR { continue }
                return finish(.readError(code))
            }
            if status == 0 { continue }
            if descriptor.revents & Int16(POLLNVAL) != 0 { return finish(.readError(EBADF)) }
            guard descriptor.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: 1024)
            let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
            if count == 0 { return finish(.endOfFile) }
            if count < 0 {
                let code = errno
                if code == EINTR || code == EAGAIN { continue }
                return finish(.readError(code))
            }
            data.append(contentsOf: bytes.prefix(count))
            guard data.count <= 512 else { return finish(.tooLong) }
            if data.last == 10 {
                data.removeLast()
                if data.last == 13 { data.removeLast() }
                guard let text = String(data: data, encoding: .utf8) else { return finish(.line("<invalid-utf8>")) }
                return finish(.line(text))
            }
        }
    }
}
