import Foundation

/// 현재 연결 검증의 메모리 전용 결과. 런타임 서비스 ID는 사용자 설정에 저장하지 않는다.
public struct DisplayMatchSnapshot: Equatable, Sendable {
    public let target: DisplayTarget
    public let identityMatches: Bool
    public let registryStatus: String
    public let externalProxyCount: Int
    public let serviceRegistryID: UInt64?
    public let chipAddress: UInt32
    public let connectionGeneration: UInt64

    public init(target: DisplayTarget, identityMatches: Bool, registryStatus: String,
                externalProxyCount: Int, serviceRegistryID: UInt64?, chipAddress: UInt32 = 0x37,
                connectionGeneration: UInt64 = 0) {
        self.target = target; self.identityMatches = identityMatches; self.registryStatus = registryStatus
        self.externalProxyCount = externalProxyCount; self.serviceRegistryID = serviceRegistryID
        self.chipAddress = chipAddress
        self.connectionGeneration = connectionGeneration
    }

    public var rejectionReason: String? {
        guard target.id != 0, let string = target.uuid, UUID(uuidString: string) != nil else { return "invalid_display_identity" }
        if let reason = MatchPolicy.rejection(builtIn: target.builtIn, identityMatches: identityMatches,
            anchorValid: registryStatus == "matched", externalProxyCount: externalProxyCount, edidMatches: nil) { return reason }
        guard let serviceRegistryID, serviceRegistryID != 0 else { return "missing_service_identity" }
        return nil
    }
}
