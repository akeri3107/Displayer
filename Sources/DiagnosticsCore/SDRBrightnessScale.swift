import Foundation

/// 같은 연결의 같은 IOAV 서비스에서 읽은 밝기 최댓값. 디스크에는 저장하지 않는다.
public struct SDRBrightnessScale: Codable, Equatable, Sendable {
    public let serviceID: UInt64
    public let maximum: UInt16
    public init(serviceID: UInt64, maximum: UInt16) {
        self.serviceID = serviceID
        self.maximum = maximum
    }
    public func maximum(for service: UInt64?) -> UInt16? {
        serviceID == service && maximum > 0 ? maximum : nil
    }
}
