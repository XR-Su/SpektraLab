// MacRecent.swift — the branch's Recent list, separate from existing catalogs and frame edits.
import Foundation
import Observation

@MainActor @Observable
final class MacRecent {
    static let shared = MacRecent()

    private(set) var history = RecentHistory()
    private(set) var problem: String?
    private(set) var ready = false
    private(set) var busy = false
    private var picking = false
    private var sourceID: MacSource.ID?
    private var started = false
    private let folder = CatalogSourcesStore.root.appending(path: "Recent")
    private var historyURL: URL { folder.appending(path: "history.json") }
    private var catalogURL: URL { folder.appending(path: "Recent.spkcatalog") }

    /// Never replace an unreadable history with an empty one.
    func start(_ store: CatalogSourcesStore) async {
        guard !started else { return }
        started = true
        do {
            if FileManager.default.fileExists(atPath: historyURL.path) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .millisecondsSince1970
                history = try decoder.decode(RecentHistory.self, from: Data(contentsOf: historyURL))
            }
            let key = CatalogSourcesStore.key(catalogURL.path)
            let source: MacSource
            if let known = store.sources.first(where: { $0.path.map(CatalogSourcesStore.key) == key }) {
                source = known
                await store.select(source: known.id)
            } else if FileManager.default.fileExists(atPath: catalogURL.path) {
                source = try await store.open(catalogURL)
            } else {
                source = try await store.makeCatalog(at: catalogURL, select: true).source
            }
            sourceID = source.id
            if let problem = store.activity.problem { throw MacLibraryError.notSupported(problem) }
            if history.pendingRelink != nil {
                guard let model = store.model else { throw MacLibraryError.notSupported(L("Cannot recover the photo location yet.")) }
                try finishRelink(model)
            }
            var q = MacImageQuery()
            q.sort = .addedDate
            q.descending = true
            await store.apply(q)
            await store.loadAll()
            ready = true
        } catch {
            problem = error.localizedDescription
        }
    }

    private func save(_ next: RecentHistory) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder.encode(next).write(to: historyURL, options: .atomic)
        history = next
    }

    func setSort(_ sort: RecentHistory.Sort) {
        do { var next = history; next.sort = sort; try save(next) }
        catch { problem = error.localizedDescription }
    }

    func remove(_ rows: [MacImage]) {
        let ids = Set(rows.map(\.id.image))
        let paths = Set(rows.map { RecentHistory.key($0.url) })
        let urls = history.entries.filter { paths.contains($0.path) || $0.imageID.map(ids.contains) == true }
            .map { URL(fileURLWithPath: $0.path) }
        do { var next = history; next.remove(urls); try save(next) }
        catch { problem = error.localizedDescription }
    }

    func clear() {
        do { var next = history; next.clear(); try save(next) }
        catch { problem = error.localizedDescription }
    }

    func dismissProblem() { problem = nil }

    /// Catalog tools may temporarily select another source. Return the window to Recent afterwards.
    func activate(_ store: CatalogSourcesStore) async {
        guard ready, let sourceID, store.sources.contains(where: { $0.id == sourceID }) else { return }
        if store.selectedSourceID != sourceID { await store.select(source: sourceID) }
        if store.selectedSourceID == sourceID, store.selectedCollectionID != store.tree.defaultSelection {
            await store.select(collection: store.tree.defaultSelection)
        }
        await store.loadAll()
    }

    func owns(_ source: MacSource) -> Bool { source.id == sourceID }

    /// A journal is kept until the frame paths are verified on disk. An interrupted move can be retried at launch.
    private func finishRelink(_ model: AppServices) throws {
        guard let move = history.pendingRelink else { return }
        let url = URL(fileURLWithPath: move.newPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MacLibraryError.notSupported(L("The chosen original is no longer available; reconnect it to finish locating it."))
        }
        let library = model.library
        let persistence = library.persistence
        if !move.frames.isEmpty && persistence == nil {
            throw MacLibraryError.notSupported(L("The photo location cannot be saved in this session."))
        }
        for id in move.frames {
            guard let frame = library.frame(id), let old = frame.picture.fileURL else {
                throw MacLibraryError.notSupported(L("A saved edit could not be found while restoring the photo location."))
            }
            let path = RecentHistory.key(old)
            guard path == move.fromPath || path == move.newPath else {
                throw MacLibraryError.notSupported(L("The photo location changed again; its saved edit was left unchanged."))
            }
        }
        let importer = ImportService(model: model)
        for id in move.frames { importer.relink(id, to: url) }
        model.macLibrary.framesRepointed()
        if !move.frames.isEmpty {
            guard let persistence else { return }
            library.flush()
            guard let saved = persistence.load(), move.frames.allSatisfy({ id in
                saved.frames.first(where: { $0.id == id }).map { stored in
                    stored.frame.picture.fileURL.map(RecentHistory.key) == move.newPath
                } == true
            }) else { throw MacLibraryError.notSupported(L("The photo location could not be saved; it will be retried.")) }
        }
        var next = history
        guard next.finishRelink() else { throw MacLibraryError.notSupported(L("The Recent record could not be located.")) }
        try save(next)
    }

    /// Locate one missing original, keeping its frame IDs, edits and Recent import time.
    func locate(_ row: MacImage, model: AppServices) async {
        guard ready, !busy, !picking, row.isOffline, let sourceID,
              let source = model.macLibrary.sources.first(where: { $0.id == sourceID }) else { return }
        picking = true
        let answer = await MacOpenPanel.choosePhotos(multiple: false)
        picking = false
        guard let url = answer?.first?.resolvingSymlinksInPath().standardizedFileURL else { return }
        busy = true
        defer { busy = false }
        do {
            guard FileManager.default.fileExists(atPath: url.path), case .picture = MacImportScan.classify(url, type: nil) else {
                throw MacLibraryError.notSupported(L("Choose an existing picture file."))
            }
            let from = RecentHistory.key(row.url), to = RecentHistory.key(url)
            guard let entry = history.entries.first(where: { $0.imageID == row.id.image || $0.path == from }) else {
                throw MacLibraryError.notSupported(L("This photo is no longer in Recent."))
            }
            let frames = model.library.frames.filter { $0.picture.fileURL.map(RecentHistory.key) == from }.map(\.id)
            guard !model.exporter.isExporting, !MacExportRun.shared.isRunning, !MacBatchDevelop.shared.isRunning,
                  !frames.contains(where: { model.openSession($0) != nil }) else {
                throw MacLibraryError.notSupported(L("Close the photo and wait for active work before locating it."))
            }
            guard !model.library.frames.contains(where: { f in
                f.picture.fileURL.map(RecentHistory.key) == to && !frames.contains(f.id)
            }) else { throw MacLibraryError.notSupported(L("That file already has a different saved edit.")) }
            let handle = try await model.macLibrary.handle(source)
            let d = await Task.detached(priority: .userInitiated) { MacHeaders.read(url) }.value
            let item = LibraryClient.AddItem(url: url, capturedLocal: d.capturedLocal, width: d.width, height: d.height,
                                             cameraMake: d.cameraMake, cameraModel: d.cameraModel, lens: d.lens)
            let result = try await model.macLibrary.client.add(handle, [item], copy: false, recentImport: false)
            guard let added = result.results.first, added.error == nil, let imageID = added.image else {
                throw MacLibraryError.notSupported(result.results.first?.error ?? L("The chosen original could not be added."))
            }
            guard added.existing != true || imageID == row.id.image else {
                throw MacLibraryError.notSupported(L("That file already has a separate catalog record."))
            }
            if let variant = added.variant, let color = row.colorLabel {
                try await model.macLibrary.client.setMeta(handle, variants: [variant], colorTag: .some(color.rawValue))
            }
            var next = history
            guard next.prepareRelink(oldPath: entry.path, fromPath: from, newPath: to, imageID: imageID, frames: frames) else {
                throw MacLibraryError.notSupported(L("That file is already in Recent."))
            }
            try save(next)
            try finishRelink(model)
            await model.macLibrary.reload()
            await model.macLibrary.loadAll()
            if let found = model.macLibrary.images.first(where: { $0.id.image == imageID && $0.isPrimaryVariant }) {
                MacLibraryBrowser.shared.selection = [found.id]
                MacLibraryBrowser.shared.focus = found.id
                MacLibraryBrowser.shared.scrollTarget = found.id
            }
        } catch {
            if history.pendingRelink != nil { ready = false }
            problem = error.localizedDescription
        }
    }

    func rows(_ rows: [MacImage], library: FrameCatalog) -> [MacImage] {
        guard ready else { return [] }
        var byPath: [String: MacImage] = [:]
        var byID: [String: MacImage] = [:]
        var dates: [String: Date] = [:]
        for row in rows where row.id.source == sourceID && row.isPrimaryVariant {
            let key = RecentHistory.key(row.url)
            if byPath[key] == nil { byPath[key] = row }
            byID[row.id.image] = row
        }
        for entry in history.entries {
            let row = entry.imageID.flatMap { byID[$0] } ?? byPath[entry.path]
            if let id = row?.develop?.frameID, let date = library.frame(id)?.editedAt { dates[entry.path] = date }
        }
        return history.ordered(editDates: dates).compactMap { $0.imageID.flatMap { byID[$0] } ?? byPath[$0.path] }
    }

    func choose(_ store: CatalogSourcesStore) async {
        guard ready, !busy, !picking else { return }
        picking = true
        let answer = await MacOpenPanel.choosePhotos()
        picking = false
        guard let urls = answer, !urls.isEmpty else { return }
        await add(urls, store: store)
    }

    func add(_ urls: [URL], store: CatalogSourcesStore) async {
        guard ready, !busy, let sourceID, let source = store.sources.first(where: { $0.id == sourceID }) else { return }
        busy = true
        defer { busy = false }
        do {
            let files = urls.map { $0.resolvingSymlinksInPath().standardizedFileURL }.filter { url in
                guard url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true else { return false }
                if case .picture = MacImportScan.classify(url, type: nil) { return true }
                return false
            }
            guard !files.isEmpty else { throw MacLibraryError.notSupported(L("Choose picture files to open.")) }
            if store.selectedSourceID != sourceID { await store.select(source: sourceID) }
            let handle = try await store.handle(source)
            let items = await Task.detached(priority: .userInitiated) {
                files.map { url -> LibraryClient.AddItem in
                    let d = MacHeaders.read(url)
                    return LibraryClient.AddItem(url: url, capturedLocal: d.capturedLocal, width: d.width, height: d.height,
                                                 cameraMake: d.cameraMake, cameraModel: d.cameraModel, lens: d.lens)
                }
            }.value
            let result = try await store.client.add(handle, items, copy: false, recentImport: false)
            let accepted = result.results.filter { $0.error == nil && ($0.image != nil || $0.existing == true) }
                .compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
            var next = history
            let ids = Dictionary(result.results.compactMap { item -> (String, String)? in
                guard item.error == nil, let path = item.path, let id = item.image else { return nil }
                return (RecentHistory.key(URL(fileURLWithPath: path)), id)
            }, uniquingKeysWith: { first, _ in first })
            next.add(accepted, at: Date(), imageIDs: ids)
            try save(next)
            await store.reload()
            await store.loadAll()
            if let first = accepted.first, let row = store.images.first(where: { RecentHistory.key($0.url) == RecentHistory.key(first) && $0.isPrimaryVariant }) {
                MacLibraryBrowser.shared.selection = [row.id]
                MacLibraryBrowser.shared.focus = row.id
            }
            let failures = result.results.compactMap(\.error)
            if !failures.isEmpty { problem = failures.joined(separator: "\n") }
            else if files.count != urls.count { problem = L("Some items are not picture files.") }
        } catch { problem = error.localizedDescription }
    }
}
