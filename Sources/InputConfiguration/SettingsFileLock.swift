import Darwin
import Foundation

/// CLI와 GUI의 읽기-수정-저장을 직렬화한다. 잠금 파일을 삭제하지 않는다.
public enum SettingsFileLock {
    public static func withExclusiveAccess<T>(to url: URL, _ body: () throws -> T) throws -> T {
        guard url.isFileURL else { throw InputConfigurationError.unsafeFile }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let lockURL = url.appendingPathExtension("lock")
        let fd = open(lockURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw InputConfigurationError.unsafeFile }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), fchmod(fd, 0o600) == 0 else {
            throw InputConfigurationError.unsafeFile
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, ProcessInfo.processInfo.systemUptime < deadline else { throw InputConfigurationError.settingsBusy }
            Thread.sleep(forTimeInterval: 0.01)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }
}
