import InputConfiguration

/// Phase 2A에서 검증한 생성기. 장치 핸들·임의 opcode·전송 기능이 없다.
public struct SetInputSourcePacket: Equatable, Sendable {
    public let input: InputCode
    private let lgAlt: Bool
    public init(input: InputCode, lgAlt: Bool = false) { self.input = input; self.lgAlt = lgAlt }
    public var bytes: [UInt8] {
        let payload: [UInt8] = [0x84, 0x03, feature, UInt8(input.rawValue >> 8), UInt8(input.rawValue & 0xFF)]
        return payload + [payload.reduce(UInt8(0x6E ^ hostOffset), ^)]
    }
    public var feature: UInt8 { lgAlt ? 0xF4 : 0x60 }
    public var hostOffset: UInt32 { lgAlt ? 0x50 : 0x51 }
}
