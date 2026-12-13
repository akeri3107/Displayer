import DiagnosticsCore
import Foundation
import PrivateDisplayBackend

/// macOS 디스플레이 설정의 사용자 밝기 슬라이더와 같은 DisplayServices 경로.
package enum SystemHDRBrightness {
    private typealias CanChange = @convention(c) (UInt32) -> Bool
    private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetUserBrightness = @convention(c) (UInt32, Float, UInt32) -> Int32

    package static func adjust(target: DisplayTarget, percent: Int?, observed: inout Int?) -> String {
        func available() -> Bool {
            !target.builtIn && RegistryMatcher.identityMatches(target) && HDRReader.read(displayID: target.id).enabled == true
        }
        guard available(), let library = DynamicLibrary("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"),
              let canChange = library.function("DisplayServicesCanChangeBrightness", as: CanChange.self),
              let get = library.function("DisplayServicesGetBrightness", as: Read.self),
              canChange(target.id) else { return "이 화면에서 macOS HDR 밝기 슬라이더를 사용할 수 없습니다." }
        return withExtendedLifetime(library) {
            if let percent {
                guard (0...100).contains(percent),
                      let set = library.function("DisplayServicesSetBrightnessWithType", as: SetUserBrightness.self),
                      available(), set(target.id, Float(percent) / 100, 1) == 0 else { return "macOS HDR 밝기를 변경하지 못했습니다." }
            }
            var value: Float = 0
            guard available(), get(target.id, &value) == 0, value.isFinite, (0...1).contains(value) else {
                return "현재 macOS HDR 밝기를 확인할 수 없습니다."
            }
            let result = Int((value * 100).rounded())
            observed = result
            return "현재 HDR 밝기 " + String(result) + "%"
        }
    }
}
