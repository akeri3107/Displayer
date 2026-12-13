import CoreGraphics
import DiagnosticsCore
import Foundation
import InputConfiguration
import InputSwitchCore
import IOKit
import PrivateDisplayBackend

/// 재구성 알림은 보조 경계다. 직전 CG/registry 검사를 대신하지 않는다.
private final class ConnectionGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    var current: UInt64 { lock.withLock { value } }
    func changed() { lock.withLock { if value < .max { value += 1 } } }
}

private let displayChanged: CGDisplayReconfigurationCallBack = { _, _, context in
    guard let context else { return }
    Unmanaged<ConnectionGeneration>.fromOpaque(context).takeUnretainedValue().changed()
}

/// 실제 Set 경로는 이 대상에만 있다. 진단/로컬 설정 실행 파일은 이 모듈을 의존하지 않는다.
public final class AVInputSwitchBackend: InputSwitchBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let target: DisplayTarget
    private let generation = ConnectionGeneration()
    private var callbackRegistered = false
    private var anchorPath: String?
    private var consumed = Set<UUID>()

    public init(target: DisplayTarget) {
        self.target = target
        callbackRegistered = CGDisplayRegisterReconfigurationCallback(displayChanged,
            Unmanaged.passUnretained(generation).toOpaque()) == .success
    }
    deinit {
        if callbackRegistered { CGDisplayRemoveReconfigurationCallback(displayChanged, Unmanaged.passUnretained(generation).toOpaque()) }
    }

    public func currentIdentity() -> DisplayMatchSnapshot? { lock.withLock { resolveIdentity() } }

    private func resolveIdentity() -> DisplayMatchSnapshot? {
        guard callbackRegistered else { return nil }
        let before = generation.current
        guard before != .max else { return nil }
        let match = RegistryMatcher.resolve(target)
        guard generation.current == before else { return nil }
        if let anchorPath, anchorPath != match.anchorPath { return nil }
        let snapshot = DisplayMatchSnapshot(target: target, identityMatches: RegistryMatcher.identityMatches(target),
            registryStatus: match.report.status, externalProxyCount: match.report.externalProxyCount,
            serviceRegistryID: match.proxyID, chipAddress: match.chipAddress, connectionGeneration: before)
        guard snapshot.rejectionReason == nil, snapshot.chipAddress == 0x37, let path = match.anchorPath else { return nil }
        anchorPath = path
        return snapshot
    }

    public func transmitOnce(_ permit: InputWritePermit) -> InputTransmission {
        lock.withLock {
            guard consumed.insert(permit.requestID).inserted else { return .notSent("backend_request_already_used") }
            #if !arch(arm64)
            return .notSent("unsupported_architecture")
            #else
            guard resolveIdentity() == permit.identity else { return .notSent("connection_changed_before_open") }
            let match = RegistryMatcher.resolve(target)
            guard match.report.status == "matched", match.chipAddress == 0x37,
                  match.proxyID == permit.identity.serviceRegistryID, match.anchorPath == anchorPath,
                  let proxy = match.proxy else { return .notSent("ambiguous_or_changed_service") }
            guard let library = DynamicLibrary(FrameworkPath.ioKit),
                  let create = library.function("IOAVServiceCreateWithService", as: AVCreateFunction.self),
                  let send = library.function("IOAVServiceWriteI2C", as: AVI2CFunction.self) else {
                return .notSent("private_symbols_unavailable")
            }
            guard let service = create(kCFAllocatorDefault, proxy.value)?.takeRetainedValue() else { return .notSent("service_open_failed") }
            return withExtendedLifetime(library) {
                Thread.sleep(forTimeInterval: 0.2)
                // 서비스 생성·대기 뒤, 실제 호출 직전 전체 신원/연결 세대를 재확인한다.
                guard resolveIdentity() == permit.identity else { return .notSent("connection_changed_before_send") }
                var bytes = permit.packet.bytes
                let result = bytes.withUnsafeMutableBytes {
                    send(service, 0x37, permit.packet.hostOffset, $0.baseAddress, UInt32($0.count))
                }
                return result == 0 ? .sent : .transportFailure(result)
            }
            #endif
        }
    }

    /// 사용자가 --verify-read를 선택했을 때만 고정 Get을 1회 전송한다. 재시도하지 않는다.
    public func readInputOnce(expected: DisplayMatchSnapshot) -> InputReadback {
        lock.withLock {
            guard resolveIdentity() == expected else { return .disconnected }
            let match = RegistryMatcher.resolve(target)
            guard match.report.status == "matched", match.proxyID == expected.serviceRegistryID,
                  match.chipAddress == 0x37, let proxy = match.proxy else { return .disconnected }
            guard let library = DynamicLibrary(FrameworkPath.ioKit),
                  let create = library.function("IOAVServiceCreateWithService", as: AVCreateFunction.self),
                  let send = library.function("IOAVServiceWriteI2C", as: AVI2CFunction.self),
                  let receive = library.function("IOAVServiceReadI2C", as: AVI2CFunction.self),
                  let service = create(kCFAllocatorDefault, proxy.value)?.takeRetainedValue() else {
                return .unavailable("readback_service_unavailable")
            }
            return withExtendedLifetime(library) {
                var transport = AVInputQueryTransport(target: target, match: match, service: service, sendQuery: send, receive: receive)
                Thread.sleep(forTimeInterval: 0.25)
                guard resolveIdentity() == expected, transport.validateBeforeRequest() == nil else { return .disconnected }
                let sent = transport.sendInputQuery()
                guard sent == 0 else { return .unavailable("readback_send_failed") }
                Thread.sleep(forTimeInterval: 0.1)
                guard resolveIdentity() == expected else { return .disconnected }
                let reply = transport.readInputReply()
                guard resolveIdentity() == expected else { return .disconnected }
                guard reply.result == 0 else { return .unavailable("readback_receive_failed") }
                switch DDCProtocol.parseInputReply(reply.bytes) {
                case .value(let value): return .value(InputCode(value))
                case .failure(let reason): return .unavailable(reason)
                }
            }
        }
    }
}
