@preconcurrency import ColorSync
import PrivateDisplayBackend
import CoreGraphics
import DiagnosticsCore
import Foundation

package enum DisplayModeControl {
    package static func apply(target: DisplayTarget, hdr: Bool, profile: URL?) -> String {
        func connected() -> Bool { !target.builtIn && RegistryMatcher.identityMatches(target) }
        func state() -> Bool? { connected() ? HDRReader.read(displayID: target.id).enabled : nil }
        guard connected(), let initial = state() else { return "현재 HDR 상태를 확인할 수 없습니다." }
        if let profile {
            guard profile.isFileURL, let color = ColorSyncProfileCreateWithURL(profile as CFURL, nil)?.takeRetainedValue(),
                  ColorSyncProfileVerify(color, nil, nil) else { return "선택한 색상 프로필을 읽거나 검증할 수 없습니다." }
        }
        if initial != hdr {
            guard HDRReader.read(displayID: target.id).supported == true,
                  let framework = Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework"),
                  framework.load(), let type = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return "이 환경에서 HDR 전환을 사용할 수 없습니다." }
            let manager = type.init()
            guard manager.responds(to: NSSelectorFromString("displays")),
                  let panels = manager.value(forKey: "displays") as? [NSObject] else { return "모니터 목록을 확인할 수 없습니다." }
            let matches = panels.filter {
                $0.responds(to: NSSelectorFromString("displayID")) && ($0.value(forKey: "displayID") as? NSNumber)?.uint32Value == target.id
            }
            let selector = NSSelectorFromString("setPreferHDRModes:")
            guard matches.count == 1, let panel = matches.first,
                  panel.responds(to: NSSelectorFromString("hasHDRModes")), panel.value(forKey: "hasHDRModes") as? Bool == true,
                  panel.responds(to: selector), connected() else { return "이 모니터에서 HDR 전환을 사용할 수 없습니다." }
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(panel.method(for: selector), to: Setter.self)(panel, selector, hdr)
            for _ in 0..<20 {
                guard connected() else { return "전환 중 모니터 연결이 바뀌었습니다." }
                if state() == hdr { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
        }
        let mode = hdr ? "HDR" : "SDR"
        guard state() == hdr else { return "요청한 모드로 전환됐는지 확인할 수 없습니다." }
        guard let profile else { return mode + " 모드를 확인했습니다." }
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(target.id)?.takeRetainedValue(), state() == hdr else { return "프로필 적용 전 연결 또는 모드가 바뀌었습니다." }
        let info = [kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String: profile] as CFDictionary
        return ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid, info)
            ? mode + " 모드에 " + profile.lastPathComponent + " 프로필을 적용했습니다." : mode + " 모드를 확인했지만 프로필 적용에 실패했습니다."
    }
}
