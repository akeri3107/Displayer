import Foundation
import DiagnosticsCore

public enum DisplayAdjustment: Codable, Equatable, Sendable {
    case brightness(percent: Int)
    case readBrightness
    case mode(hdr: Bool, profile: URL?)
    public var isWrite: Bool { self != .readBrightness }
}

public struct AdjustmentRequest: Codable, Sendable {
    public let nonce: UUID
    public let id: UUID
    public let display: ConnectedDisplay
    public let adjustment: DisplayAdjustment
    public let scale: SDRBrightnessScale?
    public init(display: ConnectedDisplay, adjustment: DisplayAdjustment, scale: SDRBrightnessScale? = nil) {
        self.scale = scale
        nonce = UUID(); id = UUID(); self.display = display; self.adjustment = adjustment
    }
}

public struct AdjustmentFeedback: Sendable {
    public let message: String
    public let brightnessPercent: Int?
    public let hdr: Bool?
    public let scale: SDRBrightnessScale?
    public init(_ message: String, brightnessPercent: Int? = nil, hdr: Bool? = nil, scale: SDRBrightnessScale? = nil) {
        self.hdr = hdr; self.scale = scale
        self.message = message; self.brightnessPercent = brightnessPercent
    }
}

public protocol DisplayAdjustmentService: Sendable {
    func adjust(_ request: AdjustmentRequest, authorize: @escaping @Sendable () async -> Bool) async -> AdjustmentFeedback
}
