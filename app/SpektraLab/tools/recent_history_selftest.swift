import Foundation

@main
struct RecentHistorySelfTest {
    static func main() throws {
        let one = URL(fileURLWithPath: "/tmp/recent-a.raw")
        let two = URL(fileURLWithPath: "/tmp/recent-b.raw")
        let moved = URL(fileURLWithPath: "/tmp/recent-moved.raw")
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 200)
        var h = RecentHistory()
        h.add([one, two, one], at: t1)
        h.add([one], at: t2)
        precondition(h.entries.count == 2 && h.entries[0].importedAt == t1, "reopening must not refresh import time")
        h.sort = .edited
        precondition(h.ordered(editDates: [RecentHistory.key(two): t2]).first?.path == RecentHistory.key(two),
                     "an edited picture sorts ahead of unknown edit times")
        precondition(h.relink(one, to: moved), "relink succeeds")
        precondition(!h.relink(two, to: moved), "relink must not duplicate an existing entry")
        h.remove([moved])
        h.add([one], at: t2)
        precondition(h.entries.first(where: { $0.path == RecentHistory.key(one) })?.importedAt == t2,
                     "a removed and re-added picture gets a new import time")
        let decoded = try JSONDecoder().decode(RecentHistory.self, from: JSONEncoder().encode(h))
        precondition(decoded == h, "recent history survives serialization")
        h.clear()
        precondition(h.entries.isEmpty, "clear removes membership")
        h.add([one], at: t1, imageIDs: [RecentHistory.key(one): "image-1"])
        h.add([moved], at: t2, imageIDs: [RecentHistory.key(moved): "image-1"])
        precondition(h.entries.count == 1 && h.entries[0].importedAt == t1 && h.entries[0].path == RecentHistory.key(moved),
                     "a relinked image retains its membership and original import time")
        let frameID = UUID()
        precondition(h.prepareRelink(oldPath: RecentHistory.key(moved), fromPath: RecentHistory.key(moved),
                                    newPath: RecentHistory.key(one), imageID: "image-2", frames: [frameID]), "prepare relink")
        var recovered = try JSONDecoder().decode(RecentHistory.self, from: JSONEncoder().encode(h))
        precondition(recovered.pendingRelink?.frames == [frameID], "an interrupted relink keeps its frame IDs")
        precondition(recovered.finishRelink() && recovered.pendingRelink == nil, "a relink can complete after restart")
        precondition(recovered.entries[0].importedAt == t1 && recovered.entries[0].imageID == "image-2",
                     "relink preserves the import time and updates the image identity")
        print("recent history checks passed")
    }
}
