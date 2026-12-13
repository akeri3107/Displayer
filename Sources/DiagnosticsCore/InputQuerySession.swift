import Foundation

/// 설정 쓰기 인터페이스가 없는 고정 입력 조회용 전송 경계.
public protocol InputQueryTransport {
    mutating func validateBeforeRequest() -> String?
    mutating func identityIsCurrent() -> Bool
    mutating func sendInputQuery() -> Int32
    mutating func readInputReply() -> (result: Int32, bytes: [UInt8])
}

public protocol InputQueryClock {
    var nowMilliseconds: Double { get }
    mutating func sleep(milliseconds: Int)
}

public struct MonotonicQueryClock: InputQueryClock {
    public init() {}
    public var nowMilliseconds: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
    public mutating func sleep(milliseconds: Int) {
        Thread.sleep(forTimeInterval: Double(milliseconds) / 1000)
    }
}

/// 대기는 규격의 최대 허용값이 아니라 이 진단의 보수적 정책이다. 실기 효과는 별도 검증한다.
public enum InputQuerySession {
    public static let maximumRequests = 3
    public static let responseWaitMilliseconds = 100
    public static let initialQuietMilliseconds = 200
    public static let sampleGapMilliseconds = 250

    private static let retryable: Set<String> = [
        "empty_response", "null_reply", "malformed_reply", "truncated_reply", "invalid_checksum",
        "unexpected_reply", "send_error", "read_error",
    ]

    /// 성공 표본과 재시도가 같은 3회 예산을 사용한다. 중첩 재전송·응답 재읽기는 없다.
    @discardableResult
    public static func run<T: InputQueryTransport, C: InputQueryClock>(
        transport: inout T, clock: inout C, emit: (DDCAttempt) -> Void
    ) -> [DDCAttempt] {
        var attempts: [DDCAttempt] = []
        var consecutiveFailures = 0
        var previousEnd: Double?
        for number in 1 ... maximumRequests {
            if let failure = transport.validateBeforeRequest() {
                let attempt = DDCAttempt(number: number, status: failure)
                attempts.append(attempt); emit(attempt); break
            }
            let lastStatus = attempts.last?.status
            let pause: Int
            if lastStatus == nil { pause = initialQuietMilliseconds }
            else if lastStatus == "ok" { pause = sampleGapMilliseconds }
            else { pause = consecutiveFailures >= 2 ? 1000 : 500 }
            // EDID 재검증 등의 직전 작업 뒤에도 버스에 여유를 둔다.
            clock.sleep(milliseconds: pause)
            guard transport.identityIsCurrent() else {
                let attempt = DDCAttempt(number: number, status: "device_changed")
                attempts.append(attempt); emit(attempt); break
            }
            let start = clock.nowMilliseconds
            var attempt = DDCAttempt(number: number, status: "send_error")
            attempt.reason = lastStatus == nil ? "initial_sample" : (lastStatus == "ok" ? "repeat_sample" : "retry")
            attempt.quietWaitMilliseconds = pause
            attempt.sincePreviousAttemptMilliseconds = previousEnd.map { max(0, start - $0) }
            let sent = transport.sendInputQuery()
            attempt.sendIOReturn = DDCIOReturn.hex(sent)
            if sent != 0 {
                attempt.status = DDCIOReturn.classify(sent, fallback: "send_error")
            } else {
                attempt.responseWaitMilliseconds = responseWaitMilliseconds
                clock.sleep(milliseconds: responseWaitMilliseconds)
                if !transport.identityIsCurrent() {
                    attempt.status = "device_changed"
                } else {
                    let reply = transport.readInputReply()
                    attempt.readIOReturn = DDCIOReturn.hex(reply.result)
                    attempt.responseHex = DDCProtocol.hex(reply.bytes)
                    attempt.responseBufferLength = reply.bytes.count
                    if !transport.identityIsCurrent() { attempt.status = "device_changed" }
                    else if reply.result != 0 { attempt.status = DDCIOReturn.classify(reply.result, fallback: "read_error") }
                    else {
                        let inspection = DDCProtocol.inspectInputReply(reply.bytes)
                        attempt.declaredFrameLength = inspection.declaredFrameLength
                        attempt.checksumValid = inspection.checksumValid
                        attempt.validationDetail = inspection.detail
                        switch inspection.result {
                        case .value(let input):
                            attempt.status = "ok"; attempt.currentInput = input
                            attempt.inputName = DDCProtocol.inputName(input)
                        case .failure(let reason): attempt.status = reason
                        }
                    }
                }
            }
            attempt.elapsedMilliseconds = max(0, clock.nowMilliseconds - start)
            previousEnd = clock.nowMilliseconds
            attempts.append(attempt); emit(attempt)
            if attempt.status == "ok" { consecutiveFailures = 0 }
            else {
                consecutiveFailures += 1
                // 미지원·접근 거부·분리·알 수 없는 오류는 재시도하지 않는다.
                if !retryable.contains(attempt.status) { break }
            }
        }
        return attempts
    }
}

public enum DDCIOReturn {
    public static func hex(_ value: Int32) -> String { String(format: "0x%08X", UInt32(bitPattern: value)) }
    public static func classify(_ value: Int32, fallback: String) -> String {
        switch UInt32(bitPattern: value) {
        case 0xE00002C1, 0xE00002E2: "permission_denied"
        case 0xE00002C0, 0xE00002CD, 0xE00002D7: "device_unavailable"
        default: fallback
        }
    }
}
