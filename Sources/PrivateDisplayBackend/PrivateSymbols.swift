import CoreFoundation
import Darwin

// All undocumented ABI declarations live in this target, never in the public collector.
// See THIRD_PARTY_NOTICES.md for the primary source references for these signatures.
package final class DynamicLibrary {
    private let handle: UnsafeMutableRawPointer
    package init?(_ path: String) {
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        self.handle = handle
    }
    deinit { dlclose(handle) }
    package func function<T>(_ name: String, as type: T.Type) -> T? {
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
}

typealias DisplayInfoFunction = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
typealias HDRBooleanFunction = @convention(c) (UInt32) -> UInt8
package typealias AVCreateFunction = @convention(c) (CFAllocator?, UInt32) -> Unmanaged<CFTypeRef>?
typealias AVCopyEDIDFunction = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> Int32
package typealias AVI2CFunction = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer?, UInt32) -> Int32

package enum FrameworkPath {
    static let coreDisplay = "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay"
    static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    package static let ioKit = "/System/Library/Frameworks/IOKit.framework/IOKit"
}
