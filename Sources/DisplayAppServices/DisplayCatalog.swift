import AppKit
import ColorSync
import CoreGraphics
import DiagnosticsCore
import DisplayAppCore
import Foundation

private let catalogChanged: CGDisplayReconfigurationCallBack = { _, _, context in
    guard let context else { return }
    Unmanaged<DisplayCatalog>.fromOpaque(context).takeUnretainedValue().invalidate()
}

public final class DisplayCatalog: DisplayCatalogService, @unchecked Sendable {
    private let lock = NSLock()
    private var counter: UInt64 = 0
    private var callback: (@Sendable () -> Void)?
    private var registered = false
    public var generation: UInt64 { lock.withLock { counter } }
    public init() { registered = CGDisplayRegisterReconfigurationCallback(catalogChanged, Unmanaged.passUnretained(self).toOpaque()) == .success }
    deinit { if registered { CGDisplayRemoveReconfigurationCallback(catalogChanged, Unmanaged.passUnretained(self).toOpaque()) } }
    public func onChange(_ callback: @escaping @Sendable () -> Void) { lock.withLock { self.callback = callback } }
    public func invalidate() {
        let notify = lock.withLock { if counter < .max { counter += 1 }; return callback }
        notify?()
    }
    public func connectedDisplays() async throws -> [ConnectedDisplay] {
        try await MainActor.run {
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(0, nil, &count) == .success, count <= 32 else { throw InputConfigurationFailure.enumeration }
            if count == 0 { return [] }
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count)); let capacity = count
            guard CGGetOnlineDisplayList(capacity, &ids, &count) == .success, count <= capacity else { throw InputConfigurationFailure.enumeration }
            return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.map { id in
                let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
                let target = DisplayTarget(id: id, uuid: uuid.map { CFUUIDCreateString(nil, $0) as String },
                    vendorID: CGDisplayVendorNumber(id), productID: CGDisplayModelNumber(id), builtIn: false)
                let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
                return ConnectedDisplay(target: target, name: SafeText.display(screen?.localizedName ?? "외부 디스플레이"))
            }
        }
    }
    private enum InputConfigurationFailure: Error { case enumeration }
}
