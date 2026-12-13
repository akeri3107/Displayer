import DiagnosticsCore
import Foundation
import PrivateDisplayBackend

/// 밝기 전용 VCP 0x10. 모니터가 보고한 최댓값을 기준으로 백분율을 환산한다.
package struct BrightnessRange: Equatable {
    let current: UInt16
    let maximum: UInt16
    init?(reply: [UInt8]) {
        guard reply.count == 11, reply.prefix(6).elementsEqual([0x6E, 0x88, 0x02, 0, 0x10, 0]),
              reply.reduce(UInt8(0x50), ^) == 0 else { return nil }
        maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
        current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        guard maximum > 0, current <= maximum else { return nil }
    }
    func packet(percent: Int) -> [UInt8]? {
        Self.packet(percent: percent, maximum: maximum)
    }
    static func packet(percent: Int, maximum: UInt16) -> [UInt8]? {
        guard maximum > 0, (0...100).contains(percent) else { return nil }
        let value = (Int(maximum) * percent + 50) / 100
        let body: [UInt8] = [0x84, 3, 0x10, UInt8(value >> 8), UInt8(value & 255)]
        return body + [body.reduce(0x6E ^ 0x51, ^)]
    }
}

extension AVInputSwitchBackend {
    package func brightness(target: DisplayTarget, expected: DisplayMatchSnapshot, percent: Int?, observed: inout Int?, scale: inout SDRBrightnessScale?) -> String {
        guard currentIdentity() == expected, expected.target == target else { return "모니터 연결이 바뀌었습니다." }
        let match = RegistryMatcher.resolve(target)
        guard match.report.status == "matched", match.proxyID == expected.serviceRegistryID, match.chipAddress == 0x37,
              let proxy = match.proxy, let library = DynamicLibrary(FrameworkPath.ioKit),
              let create = library.function("IOAVServiceCreateWithService", as: AVCreateFunction.self),
              let send = library.function("IOAVServiceWriteI2C", as: AVI2CFunction.self),
              let receive = library.function("IOAVServiceReadI2C", as: AVI2CFunction.self),
              let service = create(kCFAllocatorDefault, proxy.value)?.takeRetainedValue() else { return "밝기 제어 서비스를 열 수 없습니다." }
        return withExtendedLifetime(library) {
            func sendPercent(_ percent: Int, maximum: UInt16) -> String {
                guard var packet = BrightnessRange.packet(percent: percent, maximum: maximum), currentIdentity() == expected,
                      HDRReader.read(displayID: target.id).enabled == false else { return "밝기 요청 또는 연결 상태를 확인해 주세요." }
                guard packet.withUnsafeMutableBytes({ send(service, 0x37, 0x51, $0.baseAddress, UInt32($0.count)) }) == 0 else {
                    scale = nil
                    return "밝기 전송에 실패했습니다."
                }
                return "밝기 " + String(percent) + "%를 전송했습니다."
            }
            if let percent, let maximum = scale?.maximum(for: expected.serviceRegistryID) {
                return sendPercent(percent, maximum: maximum)
            }
            scale = nil
            Thread.sleep(forTimeInterval: 0.2)
            guard currentIdentity() == expected else { return "모니터 연결이 바뀌었습니다." }
            var query: [UInt8] = [0x82, 1, 0x10, 0xAC]
            guard query.withUnsafeMutableBytes({ send(service, 0x37, 0x51, $0.baseAddress, 4) }) == 0 else { return "밝기 조회에 실패했습니다." }
            Thread.sleep(forTimeInterval: 0.1)
            var bytes = [UInt8](repeating: 0, count: 11)
            guard currentIdentity() == expected, bytes.withUnsafeMutableBytes({ receive(service, 0x37, match.readOffset, $0.baseAddress, 11) }) == 0,
                  let range = BrightnessRange(reply: bytes) else { return "모니터에서 유효한 밝기 범위를 읽지 못했습니다." }
            if let id = expected.serviceRegistryID { scale = SDRBrightnessScale(serviceID: id, maximum: range.maximum) }
            guard let percent else {
                let result = (Int(range.current) * 100 + Int(range.maximum) / 2) / Int(range.maximum)
                observed = result
                return "현재 밝기 " + String(result) + "%"
            }
            Thread.sleep(forTimeInterval: 0.05)
            return sendPercent(percent, maximum: range.maximum)
        }
    }
}
