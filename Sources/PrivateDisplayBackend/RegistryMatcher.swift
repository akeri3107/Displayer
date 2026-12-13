import ColorSync
import CoreGraphics
import DiagnosticsCore
import Foundation
import IOKit

package final class RegistryObject {
    package let value: io_object_t
    package init(_ value: io_object_t) { self.value = value }
    deinit { IOObjectRelease(value) }
}

package struct RegistryMatch {
    package var report: RegistryReport
    package var proxy: RegistryObject?
    var anchor: RegistryObject?
    package var anchorPath: String?
    package var chipAddress: UInt32 = 0x37
    package var readOffset: UInt32 = 0
    package var proxyID: UInt64?
}

package enum RegistryMatcher {
    package static func identityMatches(_ target: DisplayTarget) -> Bool {
        guard CGDisplayIsOnline(target.id) != 0,
              (CGDisplayIsBuiltin(target.id) != 0) == target.builtIn,
              CGDisplayVendorNumber(target.id) == target.vendorID,
              CGDisplayModelNumber(target.id) == target.productID,
              let expected = target.uuid,
              let uuid = CGDisplayCreateUUIDFromDisplayID(target.id)?.takeRetainedValue() else { return false }
        return (CFUUIDCreateString(nil, uuid) as String).caseInsensitiveCompare(expected) == .orderedSame
    }

    static func info(_ displayID: UInt32) -> NSDictionary? {
        guard let library = DynamicLibrary(FrameworkPath.coreDisplay),
              let copyInfo = library.function("CoreDisplay_DisplayCreateInfoDictionary", as: DisplayInfoFunction.self),
              let dictionary = copyInfo(displayID)?.takeRetainedValue() else { return nil }
        return dictionary as NSDictionary
    }

    static func property(_ entry: io_registry_entry_t, _ key: String, recursive: Bool = false) -> Any? {
        if recursive {
            // This API is ARC-managed in the current SDK, unlike CreateCFProperty below.
            return IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString,
                kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively))
        } else {
            return IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
    }

    package static func resolve(_ target: DisplayTarget) -> RegistryMatch {
        func failure(_ status: String) -> RegistryMatch {
            RegistryMatch(report: RegistryReport(status: status))
        }
        guard !target.builtIn else { return failure("skipped_builtin") }
        guard identityMatches(target) else { return failure("device_changed") }
        guard let dictionary = info(target.id) else { return failure("display_info_unavailable") }
        // The registry anchor must come from this exact CG display, never a global first-match search.
        guard let path = dictionary["IODisplayLocation"] as? String, path.hasPrefix("IOService:"),
              path.utf8.count < 4096 else { return failure("registry_path_unavailable") }
        for (key, expected) in [("DisplayVendorID", target.vendorID), ("DisplayProductID", target.productID)] {
            if let number = dictionary[key] as? NSNumber, number.uint32Value != expected {
                return failure("identity_mismatch")
            }
        }
        let anchorValue = path.withCString { IORegistryEntryFromPath(kIOMainPortDefault, $0) }
        guard anchorValue != 0 else { return failure("registry_anchor_unavailable") }
        let anchor = RegistryObject(anchorValue)
        guard IOObjectConformsTo(anchor.value, "IOMobileFramebuffer") != 0 else {
            return failure("unsupported_registry_topology")
        }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(anchor.value, kIOServicePlane,
                IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return failure("registry_iteration_failed")
        }
        let iteratorObject = RegistryObject(iterator)
        var proxies: [RegistryObject] = []
        var visited = 0
        while true {
            let entry = IOIteratorNext(iteratorObject.value)
            if entry == 0 { break }
            let object = RegistryObject(entry)
            visited += 1
            guard visited <= 512 else { return failure("registry_traversal_limit") }
            var name = [CChar](repeating: 0, count: 128)
            let result = IORegistryEntryGetName(object.value, &name)
            guard result == KERN_SUCCESS,
                  String(decoding: name.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self) == "DCPAVServiceProxy",
                  property(object.value, "Location") as? String == "External" else { continue }
            proxies.append(object)
        }
        guard IOIteratorIsValid(iteratorObject.value) != 0 else { return failure("device_changed") }
        // M1 can expose the AV proxy on a different controller branch, not below AppleCLCD2.
        // In that topology require an exact EDID identity match unique among BOTH framebuffers
        // and external AV services. No adjacency/order/name heuristic is used.
        var serviceEDID: Data?
        var usedEDIDMatch = false
        if proxies.isEmpty {
            guard let tokenString = property(anchor.value, "EDID UUID") as? String,
                  let token = EDIDIdentity.normalizedToken(tokenString) else {
                return failure("no_external_service")
            }
            let fallback = exactEDIDServices(anchor: anchor, expectedToken: token)
            guard fallback.status == "ok" else { return failure(fallback.status) }
            proxies = fallback.proxies
            serviceEDID = fallback.edid
            usedEDIDMatch = true
        }
        var edid: EDIDSummary?
        if let serviceEDID { edid = EDIDSummary(data: serviceEDID) }
        for key in ["IODisplayEDID", "EDID"] {
            if edid != nil { break }
            if let data = property(anchor.value, key, recursive: true) as? Data {
                edid = EDIDSummary(data: data)
                if edid != nil { break }
            }
        }
        let edidMatches: Bool? = edid.map {
            $0.headerValid && $0.complete && $0.checksumsValid &&
                $0.manufacturerID == target.vendorID && $0.productID == target.productID
        }
        let rejection = MatchPolicy.rejection(builtIn: target.builtIn, identityMatches: identityMatches(target),
            anchorValid: true, externalProxyCount: proxies.count, edidMatches: edidMatches)
        var report = RegistryReport(status: rejection ?? "matched", evidence: [
            usedEDIDMatch ? "CG 화면의 IOMobileFramebuffer와 AV 서비스의 EDID 식별 16바이트 정확히 일치" :
                "CG display의 IODisplayLocation에서 얻은 IOMobileFramebuffer 하위 트리",
            "현재 Display ID·UUID·제조사·제품 ID 재확인",
        ], externalProxyCount: proxies.count, edid: edid)
        if usedEDIDMatch { report.evidence.append("동일 EDID 식별값을 가진 framebuffer 1개·외부 AV 서비스 1개만 존재") }
        if edidMatches == true { report.evidence.append("EDID 제조사·제품·체크섬 일치") }
        if edid == nil { report.evidence.append("EDID 조회 불가: 경로 기반 매칭만 사용") }
        if let transport = property(anchor.value, "Transport", recursive: true) as? NSDictionary {
            let allowed = Set(["DisplayPort", "DP", "HDMI", "USB-C", "USB", "Thunderbolt", "DVI", "eDP", "DP Alt Mode"])
            for key in ["Upstream", "Downstream"] {
                if let value = transport[key] as? String, allowed.contains(value) {
                    report.connection.append("\(key): \(value)")
                }
            }
        }
        guard rejection == nil, let proxy = proxies.first else { return RegistryMatch(report: report) }
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(proxy.value, &entryID) == KERN_SUCCESS else {
            return failure("registry_id_unavailable")
        }
        // Recognize only the specific bridge described by current m1ddc, never scan I2C addresses.
        var parent: io_registry_entry_t = 0
        var isMCDP = false
        if IORegistryEntryGetParentEntry(proxy.value, kIOServicePlane, &parent) == KERN_SUCCESS {
            let parentObject = RegistryObject(parent)
            isMCDP = property(parentObject.value, "EPICProviderClass") as? String == "AppleDCPMCDP29XX"
        }
        report.evidence.append(isMCDP ? "MCDP29xx 경로: 주소 0xB7·읽기 오프셋 0x51 (개별 응답·호환성 별도 확인)" :
            "일반 IOAV 경로: 주소 0x37·읽기 오프셋 0 (개별 응답 참조)")
        return RegistryMatch(report: report, proxy: proxy, anchor: anchor, anchorPath: path,
                             chipAddress: isMCDP ? 0xB7 : 0x37, readOffset: isMCDP ? 0x51 : 0, proxyID: entryID)
    }

    private static func exactEDIDServices(anchor: RegistryObject, expectedToken: String)
        -> (status: String, proxies: [RegistryObject], edid: Data?) {
        func objects(_ className: String) -> [RegistryObject]? {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return nil }
            let owner = RegistryObject(iterator)
            var result: [RegistryObject] = []
            while true {
                let entry = IOIteratorNext(owner.value)
                if entry == 0 { break }
                result.append(RegistryObject(entry))
                if result.count > 32 { return nil }
            }
            return IOIteratorIsValid(owner.value) != 0 ? result : nil
        }
        guard let framebuffers = objects("IOMobileFramebuffer"),
              let services = objects("DCPAVServiceProxy") else { return ("registry_iteration_failed", [], nil) }
        let matchingAnchors = framebuffers.filter {
            guard let value = property($0.value, "EDID UUID") as? String else { return false }
            return EDIDIdentity.normalizedToken(value) == expectedToken
        }
        guard matchingAnchors.count == 1 else { return ("ambiguous_edid_identity", [], nil) }
        var expectedID: UInt64 = 0
        var actualID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(anchor.value, &expectedID) == KERN_SUCCESS,
              IORegistryEntryGetRegistryEntryID(matchingAnchors[0].value, &actualID) == KERN_SUCCESS,
              expectedID == actualID else { return ("identity_mismatch", [], nil) }
        guard let library = DynamicLibrary(FrameworkPath.ioKit),
              let create = library.function("IOAVServiceCreateWithService", as: AVCreateFunction.self),
              let copyEDID = library.function("IOAVServiceCopyEDID", as: AVCopyEDIDFunction.self) else {
            return ("edid_copy_unavailable", [], nil)
        }
        var matches: [RegistryObject] = []
        var matchedEDID: Data?
        for candidate in services {
            guard property(candidate.value, "Location") as? String == "External" else { continue }
            // CopyEDID reads identity only. Never send a VCP to a candidate before matching it.
            guard let service = create(kCFAllocatorDefault, candidate.value)?.takeRetainedValue() else {
                return ("service_identity_unavailable", [], nil)
            }
            var raw: Unmanaged<CFData>?
            let result = copyEDID(service, &raw)
            let data = raw?.takeRetainedValue() as Data?
            guard result == KERN_SUCCESS, let data, let token = EDIDIdentity.token(data) else {
                return ("service_identity_unavailable", [], nil)
            }
            if token == expectedToken { matches.append(candidate); matchedEDID = data }
        }
        guard EDIDIdentity.unique(anchorMatches: matchingAnchors.count, serviceMatches: matches.count) else {
            return (matches.isEmpty ? "no_matching_edid_service" : "ambiguous_edid_identity", [], nil)
        }
        return ("ok", matches, matchedEDID)
    }
}
