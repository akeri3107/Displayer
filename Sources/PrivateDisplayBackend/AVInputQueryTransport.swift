import DiagnosticsCore
import Foundation
import IOKit

/// 사용자 VCP·패킷·설정값을 받지 않는 읽기 전용 어댑터.
package struct AVInputQueryTransport: InputQueryTransport {
    let target: DisplayTarget
    let match: RegistryMatch
    let service: CFTypeRef
    let sendQuery: AVI2CFunction
    let receive: AVI2CFunction

    package init(target: DisplayTarget, match: RegistryMatch, service: CFTypeRef, sendQuery: AVI2CFunction, receive: AVI2CFunction) {
        self.target = target; self.match = match; self.service = service; self.sendQuery = sendQuery; self.receive = receive
    }

    package mutating func validateBeforeRequest() -> String? {
        let current = RegistryMatcher.resolve(target)
        guard current.report.status == "matched", current.proxyID == match.proxyID,
              current.anchorPath == match.anchorPath, current.chipAddress == match.chipAddress,
              current.readOffset == match.readOffset else { return "device_changed" }
        return nil
    }

    package mutating func identityIsCurrent() -> Bool { RegistryMatcher.identityMatches(target) }

    package mutating func sendInputQuery() -> Int32 {
        // I²C write는 고정 Get 요청 전송에만 사용한다. Set VCP 경로는 없다.
        var request = DDCProtocol.inputQuery
        return request.withUnsafeMutableBytes {
            sendQuery(service, match.chipAddress, 0x51, $0.baseAddress, UInt32($0.count))
        }
    }

    package mutating func readInputReply() -> (result: Int32, bytes: [UInt8]) {
        // Get VCP는 11바이트. 임의 버퍼 스캔·오프셋 보정은 하지 않는다.
        // IOAV는 실제 반환 길이가 없어 버퍼 길이와 선언 길이를 따로 보고한다.
        var bytes = [UInt8](repeating: 0, count: 11)
        let result = bytes.withUnsafeMutableBytes {
            receive(service, match.chipAddress, match.readOffset, $0.baseAddress, UInt32($0.count))
        }
        return (result, bytes)
    }
}
