import Darwin
import Foundation

/// 모든 설정 경로·화면에 공통인 사용자별 배타 잠금. 파일은 삭제하지 않는다.
public final class SwitchLease {
    public enum Failure: Error { case unavailable, alreadyRunning }
    private let descriptor: Int32
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Displayer/.input-switch.lock")
    }
    public init(url: URL = SwitchLease.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.unavailable }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), fchmod(fd, 0o600) == 0 else {
            close(fd); throw Failure.unavailable
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw Failure.alreadyRunning }
        descriptor = fd
    }
    deinit { _ = flock(descriptor, LOCK_UN); close(descriptor) }
}
