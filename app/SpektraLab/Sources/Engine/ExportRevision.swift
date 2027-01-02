//  ExportRevision.swift — identity of a readable local original for RAW probes.

import Darwin
import Foundation

struct ExportRevision: Equatable, Sendable {
    let url: URL
    let stamp: String
    private let generation: UInt32

    static func isResident(_ s: stat) -> Bool {
        s.st_mode & S_IFMT == S_IFREG && s.st_size > 0 && s.st_flags & UInt32(SF_DATALESS) == 0
    }

    /// Speculative reads must not bring down a placeholder. Check the mount
    /// before opening the file. The initializer checks the open file again.
    static func availableForDraft(_ source: URL) -> Bool {
        var s = stat(), fs = statfs()
        guard source.isFileURL, lstat(source.path, &s) == 0, isResident(s),
              statfs(source.path, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0 else { return false }
        return withUnsafeBytes(of: &fs.f_fstypename) { $0.starts(with: "apfs\0".utf8) }
    }

    private static func word(_ s: stat) -> String {
        let m = s.st_mtimespec, c = s.st_ctimespec
        return "\(s.st_dev).\(s.st_ino).\(s.st_size).\(m.tv_sec).\(m.tv_nsec).\(c.tv_sec).\(c.tv_nsec)"
    }

    /// Reopen at every use. A missing original, revoked access or a symlink
    /// cannot be rescued by an old descriptor. Do not trust modification dates
    /// alone (software can restore them), or network filesystem attributes.
    init?(_ source: URL) {
        let fd = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s = stat(), fs = statfs()
        guard fstat(fd, &s) == 0, Self.isResident(s),
              fstatfs(fd, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0,
              withUnsafeBytes(of: &fs.f_fstypename, { $0.starts(with: "apfs\0".utf8) }) else { return nil }

        // getattrlist returns a byte count, the five returned bitmaps, then
        // the generation. A filesystem unable to supply it cannot opt in.
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = ATTR_CMN_RETURNED_ATTRS | UInt32(ATTR_CMN_GEN_COUNT)
        var values = [UInt32](repeating: 0, count: 7)
        guard fgetattrlist(fd, &attributes, &values, 28, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0,
              values[0] == 28, values[1] & UInt32(ATTR_CMN_GEN_COUNT) != 0 else { return nil }
        url = source
        stamp = Self.word(s)
        generation = values[6]
    }

    var current: Bool { ExportRevision(url) == self }
}

