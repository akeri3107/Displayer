import Foundation

public enum DDCParseResult: Equatable, Sendable {
    case value(UInt16)
    case failure(String)
}

public struct DDCReplyInspection: Sendable {
    public let result: DDCParseResult
    public let declaredFrameLength: Int?
    public let checksumValid: Bool?
    public let detail: String
}

public enum DDCProtocol {
    // The ONLY outbound packet this program can construct: Get VCP Feature, Input Source.
    // IOAV offset is the DDC host address 0x51; no Set VCP opcode is implemented.
    public static let inputQuery: [UInt8] = [0x82, 0x01, 0x60, 0xDC]

    public static func parseInputReply(_ bytes: [UInt8]) -> DDCParseResult {
        inspectInputReply(bytes).result
    }

    public static func inspectInputReply(_ bytes: [UInt8]) -> DDCReplyInspection {
        var declaredLength: Int?
        var checksum: Bool?
        func failure(_ status: String, _ detail: String) -> DDCReplyInspection {
            DDCReplyInspection(result: .failure(status), declaredFrameLength: declaredLength,
                               checksumValid: checksum, detail: detail)
        }
        guard !bytes.isEmpty, bytes.contains(where: { $0 != 0 }) else {
            return failure("empty_response", "수신 버퍼가 비었거나 모두 0. 입력값·미지원으로 해석하지 않음.")
        }
        guard bytes.count >= 3, bytes[0] == 0x6E, bytes[1] & 0x80 != 0 else {
            return failure("malformed_reply", "최소 3바이트·응답 주소 0x6E·길이 상위 비트 조건을 만족하지 않음.")
        }
        let payloadLength = Int(bytes[1] & 0x7F)
        let frameLength = payloadLength + 3
        declaredLength = frameLength
        guard frameLength <= bytes.count else { return failure("truncated_reply", "선언 프레임 길이가 수신 버퍼보다 큼.") }
        // 프레임 밖 패딩·이전 응답 잔여 바이트는 체크섬·입력 해석에서 제외한다.
        checksum = bytes.prefix(frameLength).reduce(UInt8(0x50), ^) == 0
        guard checksum == true else { return failure("invalid_checksum", "선언 프레임에 대한 가상 호스트 주소 0x50 XOR 체크섬 불일치.") }
        if payloadLength == 0 { return failure("null_reply", "체크섬이 유효한 3바이트 null 프레임. 뒤의 바이트는 입력값이 아님.") }
        guard payloadLength == 8, bytes[2] == 0x02, bytes[4] == 0x60 else {
            return failure("unexpected_reply", "Get VCP 응답의 길이 8·opcode 0x02·VCP 0x60과 일치하지 않음.")
        }
        if bytes[3] == 1 { return failure("unsupported_vcp", "유효한 VCP 0x60 응답이 미지원 결과 코드 0x01을 반환함.") }
        guard bytes[3] == 0, bytes[5] <= 1 else { return failure("malformed_reply", "알 수 없는 결과 코드 또는 VCP 형식 값.") }
        return DDCReplyInspection(result: .value(UInt16(bytes[8]) << 8 | UInt16(bytes[9])),
            declaredFrameLength: frameLength, checksumValid: checksum, detail: "유효한 11바이트 Get VCP 0x60 응답.")
    }

    public static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public static func sampleStatus(_ statuses: [String]) -> String {
        if statuses.count == 3 && statuses.allSatisfy({ $0 == "ok" }) { return "ok" }
        if statuses.contains("ok") { return "partial" }
        return statuses.last ?? "not_run"
    }

    public static func inputName(_ value: UInt16) -> String {
        switch value {
        case 0x0F: "DisplayPort-1 (표준값 해석·포트 대응 미검증)"
        case 0x10: "DisplayPort-2 (표준값 해석·포트 대응 미검증)"
        case 0x11: "HDMI-1 (표준값 해석·포트 대응 미검증)"
        case 0x12: "HDMI-2 (표준값 해석·포트 대응 미검증)"
        default: "알 수 없음·제조사별 값일 수 있음"
        }
    }

    public static func possibleCauses(for status: String) -> [String] {
        switch status {
        case "permission_denied": ["실행 환경 또는 IOKit 접근 정책의 제한. 관리자 권한이나 SIP 변경을 요구하지 않음."]
        case "unsupported_vcp": ["모니터가 입력 소스 조회 미지원을 명시적으로 응답함. 입력 전환 쓰기 지원 여부와는 별개."]
        case "device_changed": ["연결 해제·잠자기·Display ID 또는 서비스 변경으로 조회를 중단함."]
        case "empty_response", "null_reply", "read_error", "send_error", "transport_error":
            ["모니터 OSD의 PC 통신/DDC 설정", "케이블·어댑터·도크의 DDC 전달 제한", "모니터 응답 지연·잠자기 또는 지원하지 않는 포트", "비공개 API·드라이버 호환성. 무응답만으로 VCP 미지원을 확정할 수 없음."]
        case "invalid_checksum", "truncated_reply", "unexpected_reply", "malformed_reply":
            ["전송 오류·응답 지연·비표준 모니터 응답. 입력값으로 해석하지 않음."]
        case "timeout", "worker_failed": ["비공개 호출 작업의 시간 초과 또는 비정상 종료. 완료된 조회만 기록함."]
        case "partial": ["일부 조회만 유효한 입력값을 반환함. 각 시도의 오류·응답을 함께 확인해야 하며 반복 조회 안정성은 미검증."]
        case "ok", "skipped_builtin", "skipped_public_only": []
        default: ["서비스 매칭·심볼·플랫폼 조건을 확인하지 못해 통신하지 않음. 미지원 확정이 아님."]
        }
    }
}
