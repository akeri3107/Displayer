import CoreGraphics
import DiagnosticsCore

package enum HDRReader {
    package static func read(displayID: UInt32) -> HDRReport {
        let candidates = [
            (FrameworkPath.coreDisplay, "CoreDisplay", "CoreDisplay_Display_SupportsHDRMode", "CoreDisplay_Display_IsHDRModeEnabled"),
            (FrameworkPath.skyLight, "SkyLight", "SLSDisplaySupportsHDRMode", "SLSDisplayIsHDRModeEnabled"),
        ]
        for (path, name, supportName, enabledName) in candidates {
            guard let library = DynamicLibrary(path),
                  let support = library.function(supportName, as: HDRBooleanFunction.self),
                  let enabled = library.function(enabledName, as: HDRBooleanFunction.self) else { continue }
            let supportValue = support(displayID)
            let enabledValue = enabled(displayID)
            guard supportValue <= 1, enabledValue <= 1 else {
                return HDRReport(status: "invalid_private_result", backend: name)
            }
            return HDRReport(status: "private_read_value", backend: name,
                             supported: supportValue != 0, enabled: enabledValue != 0)
        }
        return HDRReport(status: "private_symbols_unavailable")
    }
}
