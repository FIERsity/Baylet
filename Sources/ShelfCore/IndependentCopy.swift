import Darwin
import Foundation

/// A user-requested copy in a chosen folder, never a cache managed by Baylet.
/// No destination name is published until the complete file is ready.
public enum IndependentCopy {
    public enum Failure: LocalizedError {
        case notAFile, changed, nameUnavailable
        public var errorDescription: String? {
            switch self {
            case .notAFile: "请选择一个可用的普通文件。文件夹、替身和符号链接仍可直接暂存。"
            case .changed: "复制期间原件发生了变化，请稍后重试。"
            case .nameUnavailable: "无法为副本找到可用的文件名，请选择另一个文件夹。"
            }
        }
    }

    public static func supports(_ url: URL) -> Bool {
        guard Entry.isLocal(url),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true else { return false }
        return true
    }

    /// Run on a worker. An open source descriptor cannot switch to a file with
    /// the same name halfway through a copy. All writes are relative to the
    /// selected directory descriptor, even if that directory is moved.
    public static func create(from source: URL, in directory: URL, progress: Progress) throws -> URL {
        try check(progress)
        guard supports(source), Entry.isLocal(directory) else { throw Failure.notAFile }
        let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard input >= 0 else { throw systemError() }
        defer { close(input) }
        var before = stat()
        guard fstat(input, &before) == 0 else { throw systemError() }
        guard before.st_mode & S_IFMT == S_IFREG else { throw Failure.notAFile }
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw systemError() }
        defer { close(folder) }
        let temporary = ".Baylet-" + UUID().uuidString + ".partial"
        let output = openat(folder, temporary, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw systemError() }
        var published = false
        defer {
            if !published, pointsTo(output, in: folder, name: temporary) {
                _ = unlinkat(folder, temporary, 0)
            }
            close(output)
        }

        progress.totalUnitCount = max(1, before.st_size)
        try transfer(from: input, to: output, progress: progress)
        try check(progress)
        var after = stat(), written = stat(), current = stat(), location = stat(), destination = stat()
        guard fstat(input, &after) == 0, fstat(output, &written) == 0,
              lstat(source.path, &current) == 0, stat(directory.path, &location) == 0,
              fstat(folder, &destination) == 0,
              sameFile(before, current), sameFile(location, destination),
              before.st_size == after.st_size, after.st_size == written.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              pointsTo(output, in: folder, name: temporary) else { throw Failure.changed }
        guard fsync(output) == 0 else { throw systemError() }

        for serial in 1...10_000 {
            try check(progress)
            let name = try copyName(for: source, serial: serial)
            // The kernel checks the target and renames in one operation. A
            // competing save, folder or symlink with this name is left alone.
            if renameatx_np(folder, temporary, folder, name, UInt32(RENAME_EXCL)) == 0 {
                published = true
                progress.completedUnitCount = progress.totalUnitCount
                return directory.appendingPathComponent(name, isDirectory: false)
            }
            if errno != EEXIST { throw systemError() }
        }
        throw Failure.nameUnavailable
    }

    static func copyName(for url: URL, serial: Int) throws -> String {
        let ext = url.pathExtension
        let suffix = (serial == 1 ? " 副本" : " 副本 \(serial)") + (ext.isEmpty ? "" : "." + ext)
        var stem = url.deletingPathExtension().lastPathComponent
        while !stem.isEmpty, stem.utf8.count + suffix.utf8.count > 255 { stem.removeLast() }
        guard !stem.isEmpty else { throw Failure.nameUnavailable }
        return stem + suffix
    }

    private static func transfer(from input: Int32, to output: Int32, progress: Progress) throws {
        guard let state = copyfile_state_alloc() else { throw POSIXError(.ENOMEM) }
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            guard let context else { return COPYFILE_QUIT }
            let progress = Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue()
            if progress.isCancelled || stage == COPYFILE_ERR { return COPYFILE_QUIT }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var bytes: off_t = 0
                if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &bytes) == 0 {
                    progress.completedUnitCount = min(bytes, progress.totalUnitCount - 1)
                }
            }
            return COPYFILE_CONTINUE
        }
        // The Darwin callback and context are used only during synchronous
        // fcopyfile. Preserve data and extended attributes, including quarantine,
        // leaving the new file private and writable by its owner.
        let context = Unmanaged.passUnretained(progress).toOpaque()
        guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), context) == 0,
              copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0
        else { throw systemError() }
        let rc = withExtendedLifetime(progress) {
            fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR))
        }
        if rc != 0 {
            let error = systemError()
            try check(progress)
            throw error
        }
    }

    private static func check(_ progress: Progress) throws {
        if progress.isCancelled || Task.isCancelled { throw CancellationError() }
    }

    private static func sameFile(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    private static func pointsTo(_ file: Int32, in folder: Int32, name: String) -> Bool {
        var original = stat(), current = stat()
        return fstat(file, &original) == 0 && fstatat(folder, name, &current, AT_SYMLINK_NOFOLLOW) == 0
            && sameFile(original, current)
    }

    private static func systemError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
