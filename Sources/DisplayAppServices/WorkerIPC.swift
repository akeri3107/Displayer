import Darwin
import Foundation

enum WorkerIPCError: Error { case invalid, ended, timedOut }

/// 길이가 제한된 JSON Lines. stdin은 앱이 만든 비공개 pipe이고 터미널 확인 경로와 분리한다.
final class WorkerLineReader {
    let descriptor: Int32
    private var buffer = Data()
    init(_ descriptor: Int32) { self.descriptor = descriptor }
    func read<T: Decodable>(_ type: T.Type, seconds: TimeInterval, pumpRunLoop: Bool = false) throws -> T {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let index = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: index); buffer.removeSubrange(...index)
                return try JSONDecoder().decode(type, from: Data(line))
            }
            if pumpRunLoop { _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001)) }
            var pollFD = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollFD, 1, 25)
            if ready < 0 { if errno == EINTR { continue }; throw WorkerIPCError.ended }
            if ready == 0 { continue }
            if pollFD.revents & Int16(POLLNVAL) != 0 { throw WorkerIPCError.ended }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = Darwin.read(descriptor, &bytes, bytes.count)
            guard count > 0 else { throw WorkerIPCError.ended }
            buffer.append(contentsOf: bytes.prefix(count))
            guard buffer.count <= 2 * 1024 * 1024 else { throw WorkerIPCError.invalid }
        }
        throw WorkerIPCError.timedOut
    }
}

enum WorkerIPC {
    static func write<T: Encodable>(_ value: T, to handle: FileHandle) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 2 * 1024 * 1024 else { throw WorkerIPCError.invalid }
        try handle.write(contentsOf: data + Data([10]))
    }
}
