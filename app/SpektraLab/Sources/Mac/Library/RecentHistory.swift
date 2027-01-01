// RecentHistory.swift — durable membership and import times; originals and edits live elsewhere.
import Foundation

struct RecentHistory: Codable, Equatable {
    enum Sort: String, Codable, CaseIterable { case imported, edited }
    struct Entry: Codable, Equatable {
        enum CodingKeys: String, CodingKey { case path, importedAt, imageID }
        var path: String
        var importedAt: Date
        /// The helper's stable image ID survives a folder relink.
        var imageID: String? = nil
    }

    struct PendingRelink: Codable, Equatable {
        enum CodingKeys: String, CodingKey { case oldPath, fromPath, newPath, newImageID, frames }
        var oldPath: String
        var fromPath: String
        var newPath: String
        var newImageID: String
        var frames: [UUID]
    }

    enum CodingKeys: String, CodingKey { case entries, sort, pendingRelink }

    private(set) var entries: [Entry] = []
    var sort: Sort = .imported
    private(set) var pendingRelink: PendingRelink? = nil

    static func key(_ url: URL) -> String {
        (url.resolvingSymlinksInPath().standardizedFileURL.path as NSString).precomposedStringWithCanonicalMapping
    }

    /// Reopening a member does not change its import date.
    mutating func add(_ urls: [URL], at date: Date, imageIDs: [String: String] = [:]) {
        var known = Set(entries.map(\.path))
        for url in urls {
            let path = Self.key(url)
            let id = imageIDs[path]
            if let id, let index = entries.firstIndex(where: { $0.imageID == id }) {
                known.remove(entries[index].path)
                entries[index].path = path
                known.insert(path)
            } else if known.insert(path).inserted {
                entries.append(Entry(path: path, importedAt: date, imageID: id))
            } else if let id, let index = entries.firstIndex(where: { $0.path == path }), entries[index].imageID == nil {
                entries[index].imageID = id
            }
        }
    }

    mutating func remove(_ urls: [URL]) {
        let paths = Set(urls.map(Self.key))
        entries.removeAll { paths.contains($0.path) }
    }

    mutating func clear() { entries.removeAll() }

    /// Write the pending operation before changing any frame's path.
    mutating func prepareRelink(oldPath: String, fromPath: String, newPath: String, imageID: String, frames: [UUID]) -> Bool {
        guard pendingRelink == nil, entries.contains(where: { $0.path == oldPath }),
              !entries.contains(where: { $0.path != oldPath && ($0.path == newPath || $0.imageID == imageID) }) else { return false }
        pendingRelink = PendingRelink(oldPath: oldPath, fromPath: fromPath, newPath: newPath, newImageID: imageID, frames: frames)
        return true
    }

    mutating func finishRelink() -> Bool {
        guard let move = pendingRelink, let index = entries.firstIndex(where: { $0.path == move.oldPath }) else { return false }
        entries[index].path = move.newPath
        entries[index].imageID = move.newImageID
        pendingRelink = nil
        return true
    }

    /// Unknown edit dates follow dated edits; ties use import time and path deterministically.
    func ordered(editDates: [String: Date] = [:]) -> [Entry] {
        entries.sorted { a, b in
            if sort == .edited {
                let x = editDates[a.path], y = editDates[b.path]
                if let x, let y, x != y { return x > y }
                if (x == nil) != (y == nil) { return x != nil }
            }
            if a.importedAt != b.importedAt { return a.importedAt > b.importedAt }
            return a.path < b.path
        }
    }

    /// A successful relink keeps the original import time and refuses a duplicate destination.
    mutating func relink(_ old: URL, to new: URL) -> Bool {
        let oldKey = Self.key(old), newKey = Self.key(new)
        guard let i = entries.firstIndex(where: { $0.path == oldKey }),
              oldKey == newKey || !entries.contains(where: { $0.path == newKey }) else { return false }
        entries[i].path = newKey
        return true
    }
}
