import Foundation

public struct EDIDSummary: Codable, Equatable, Sendable {
    public var byteCount: Int
    public var headerValid: Bool
    public var complete: Bool
    public var checksumsValid: Bool
    public var manufacturerCode: String
    public var manufacturerID: UInt32
    public var productID: UInt32
    public var version: String
    public var digitalInput: Bool

    public init?(data: Data) {
        // Deliberately never expose serial fields, descriptor strings or raw EDID.
        guard data.count >= 128, data.count <= 4096 else { return nil }
        let bytes = [UInt8](data)
        byteCount = bytes.count
        headerValid = Array(bytes.prefix(8)) == [0, 255, 255, 255, 255, 255, 255, 0]
        let expected = 128 * (1 + Int(bytes[126]))
        complete = bytes.count >= expected && bytes.count % 128 == 0
        checksumsValid = (0 ..< bytes.count / 128).allSatisfy { block in
            bytes[(block * 128) ..< ((block + 1) * 128)].reduce(UInt8(0), &+) == 0
        }
        let maker = UInt32(bytes[8]) << 8 | UInt32(bytes[9])
        manufacturerID = maker
        manufacturerCode = [10, 5, 0].map { shift in
            let code = (maker >> shift) & 31
            return (1 ... 26).contains(code) ? String(UnicodeScalar(64 + code)!) : "?"
        }.joined()
        productID = UInt32(bytes[10]) | UInt32(bytes[11]) << 8
        version = "\(bytes[18]).\(bytes[19])"
        digitalInput = bytes[20] & 0x80 != 0
    }
}

public enum MatchPolicy {
    public static func rejection(builtIn: Bool, identityMatches: Bool, anchorValid: Bool,
                                 externalProxyCount: Int, edidMatches: Bool?) -> String? {
        if builtIn { return "skipped_builtin" }
        if !identityMatches { return "device_changed" }
        if !anchorValid { return "unmatched_service" }
        if edidMatches == false { return "identity_mismatch" }
        if externalProxyCount == 0 { return "no_external_service" }
        if externalProxyCount != 1 { return "ambiguous_service" }
        return nil
    }
}

public enum EDIDIdentity {
    // Internal comparison only. The token includes EDID identity bytes and must never be logged.
    public static func normalizedToken(_ string: String) -> String? {
        guard UUID(uuidString: string) != nil else { return nil }
        return string.replacingOccurrences(of: "-", with: "").uppercased()
    }
    public static func token(_ data: Data) -> String? {
        guard let summary = EDIDSummary(data: data), summary.headerValid,
              summary.complete, summary.checksumsValid else { return nil }
        return data.dropFirst(8).prefix(16).map { String(format: "%02X", $0) }.joined()
    }
    public static func unique(anchorMatches: Int, serviceMatches: Int) -> Bool {
        anchorMatches == 1 && serviceMatches == 1
    }
}
