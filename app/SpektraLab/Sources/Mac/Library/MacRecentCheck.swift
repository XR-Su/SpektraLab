// In-app Recent check. The runner uses a private app copy, defaults suite and scratch home.
#if DEBUG
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

@MainActor
enum MacRecentCheck {
    private static var started = false

    static func startIfAsked(model: AppServices, arguments: [String] = CommandLine.arguments) {
        guard !started, let i = arguments.firstIndex(of: "--recent-check"), i + 1 < arguments.count else { return }
        started = true
        let out = URL(fileURLWithPath: arguments[i + 1])
        func arg(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let phase = arg("--recent-check-phase") ?? "one"
        let fixture = arg("--recent-check-photo").map { URL(fileURLWithPath: $0) }
        let rawFixture = arg("--recent-check-raw").map { URL(fileURLWithPath: $0) }
        Task {
            var failures: [String] = []
            var checks: [[String: Any]] = []
            func check(_ ok: Bool, _ name: String) {
                checks.append(["name": name, "passed": ok])
                if !ok { failures.append(name) }
                print("recent-check: \(ok ? "PASS" : "FAIL") \(name)")
            }
            func wait(_ seconds: Double, until condition: () -> Bool) async -> Bool {
                let end = Date().addingTimeInterval(seconds)
                while Date() < end {
                    if condition() { return true }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return condition()
            }
            do {
                guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil,
                      arguments.contains("--defaults-suite") else {
                    throw MacLibraryError.notSupported("A scratch home and defaults suite are required.")
                }
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                let recent = MacRecent.shared, store = model.macLibrary
                guard await wait(60, until: { recent.ready || recent.problem != nil }), recent.ready else {
                    throw MacLibraryError.notSupported(recent.problem ?? "Recent did not start.")
                }
                let originals = out.deletingLastPathComponent().appending(path: "originals")
                let one = originals.appending(path: "one.jpg"), two = originals.appending(path: "two.jpg")
                let moved = originals.appending(path: "moved.jpg")
                if phase == "one" {
                    guard let fixture else { throw MacLibraryError.notSupported("A copied fixture is required.") }
                    try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: fixture, to: one)
                    try FileManager.default.copyItem(at: fixture, to: two)
                    MacOpenPanel.debugAnswer = .some(.some([one]))
                    await recent.choose(store)
                    check(recent.history.entries.count == 1, "the open-photo picker adds its chosen original")
                    let typeOnly = NSItemProvider()
                    typeOnly.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier,
                                                        fileOptions: [.openInPlace], visibility: .all) { done in
                        done(two, true, nil)
                        return nil
                    }
                    let verdict = MacDropOffer.verdict(local: false, items: [typeOnly.registeredTypeIdentifiers])
                    let candidate = await MacImportDrop.read([typeOnly], allowCopies: false)
                    check(verdict == .files && candidate.urls.map(RecentHistory.key) == [RecentHistory.key(two)] && !candidate.copies,
                          "an image-type-only provider resolves its original in place without a copy")
                    if let rawFixture {
                        let raw = originals.appending(path: "sample.ORF")
                        try FileManager.default.copyItem(at: rawFixture, to: raw)
                        let rawProvider = NSItemProvider()
                        rawProvider.registerFileRepresentation(forTypeIdentifier: "com.olympus.raw-image",
                                                               fileOptions: [.openInPlace], visibility: .all) { done in
                            done(raw, true, nil)
                            return nil
                        }
                        let rawPick = await MacImportDrop.read([rawProvider], allowCopies: false)
                        check(rawPick.urls.map(RecentHistory.key) == [RecentHistory.key(raw)] && !rawPick.copies,
                              "an ORF provider resolves its original in place without a copy")
                    }
                    let unspecified = NSItemProvider()
                    unspecified.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier,
                                                           fileOptions: [], visibility: .all) { done in
                        done(two, false, nil)
                        return nil
                    }
                    let unspecifiedPick = await MacImportDrop.read([unspecified], allowCopies: false)
                    check(unspecifiedPick.urls.isEmpty && !unspecifiedPick.copies,
                          "a temporary-only image provider is not copied or treated as an original")
                    let accepted = MacImportDrop.perform([typeOnly], router: model.router)
                    let dropped = await wait(60) { recent.history.entries.count == 2 }
                    check(accepted && dropped, "a dropped photo reaches Recent")
                    let openedDrop = await wait(10) {
                        guard let id = MacShellBar.shared.develop?.frameID,
                              let url = model.library.frame(id)?.picture.fileURL else { return false }
                        return RecentHistory.key(url) == RecentHistory.key(two)
                    }
                    check(openedDrop, "a dropped photo opens in Develop")
                    var rows = recent.rows(store.images, library: model.library)
                    check(rows.count == 2 && recent.history.entries.count == 2, "opening multiple originals lists each once")
                    check(FileManager.default.fileExists(atPath: one.path) && FileManager.default.fileExists(atPath: two.path),
                          "originals remain in their chosen locations")
                    guard let secondFrame = MacShellBar.shared.develop?.frameID else {
                        throw MacLibraryError.notSupported("The dropped photo did not open.")
                    }
                    model.change(secondFrame, as: .elsewhere, .agent) { $0.adjustments.brightness = 0.33 }
                    let originalGeometry = model.library.frame(secondFrame)?.edit.geometry
                    model.router.inlineCrop = InlineCrop(frameID: secondFrame, target: .source)
                    _ = MacImportDrop.perform([NSItemProvider(object: one as NSURL)], router: model.router)
                    let switched = await wait(60) {
                        guard let id = MacShellBar.shared.develop?.frameID,
                              let url = model.library.frame(id)?.picture.fileURL else { return false }
                        return RecentHistory.key(url) == RecentHistory.key(one)
                    }
                    check(switched && model.router.inlineCrop == nil &&
                          model.library.frame(secondFrame)?.edit.geometry == originalGeometry,
                          "a drop discards the crop draft and opens the next photo")
                    check(model.library.persistence?.load()?.frames.first(where: { $0.id == secondFrame })?.edit.adjustments.brightness == 0.33,
                          "the old photo's edit is saved before switching")
                    _ = MacImportDrop.perform([NSItemProvider(object: two as NSURL)], router: model.router)
                    check(await wait(60) { MacShellBar.shared.develop?.frameID == secondFrame } &&
                          model.library.frame(secondFrame)?.edit.adjustments.brightness == 0.33 && recent.history.entries.count == 2,
                          "dropping an existing photo reopens its saved edit without a duplicate")
                    let blocked = out.appending(path: "blocked")
                    try Data("file".utf8).write(to: blocked)
                    let persistence = model.library.persistence
                    model.library.persistence = LibraryPersistence(url: blocked.appending(path: "library.json"))
                    model.router.inlineCrop = InlineCrop(frameID: secondFrame, target: .source)
                    _ = MacImportDrop.perform([NSItemProvider(object: one as NSURL)], router: model.router)
                    let failedSave = await wait(60) { recent.problem != nil }
                    check(failedSave && MacShellBar.shared.develop?.frameID == secondFrame && model.router.inlineCrop != nil,
                          "a failed save leaves the current photo and crop draft in place")
                    model.library.persistence = persistence
                    recent.dismissProblem()
                    model.router.inlineCrop = nil
                    model.library.flush()
                    let temporary = NSItemProvider()
                    temporary.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier, fileOptions: [], visibility: .all) { done in
                        done(two, false, nil)
                        return nil
                    }
                    let before = Set((try? FileManager.default.contentsOfDirectory(atPath: MacImportDrop.tempRoot.path)) ?? [])
                    let offered = await MacImportDrop.read([temporary, NSItemProvider(object: one as NSURL)], allowCopies: false)
                    let after = Set((try? FileManager.default.contentsOfDirectory(atPath: MacImportDrop.tempRoot.path)) ?? [])
                    check(offered.urls == [one.standardizedFileURL] && offered.unavailable == 1 && !offered.copies && before == after,
                          "temporary-only photos are refused without a copy while original files remain usable")
                    MacShellBar.shared.develop?.chooseSurface(.edit)
                    check(await wait(10) { MacShellBar.shared.develop?.surface == .edit }, "the current photo is in Edit")
                    let invalid = originals.appending(path: "not-a-photo.txt")
                    try Data("not a photo".utf8).write(to: invalid)
                    _ = MacImportDrop.perform([invalid, one, two].map { NSItemProvider(object: $0 as NSURL) }, router: model.router)
                    _ = await wait(60) { MacLibraryBrowser.shared.dropReading == nil }
                    await recent.waitForDrops()
                    let mixedOpened = await wait(60) {
                        guard let id = MacShellBar.shared.develop?.frameID,
                              let url = model.library.frame(id)?.picture.fileURL else { return false }
                        return RecentHistory.key(url) == RecentHistory.key(one) && MacShellBar.shared.develop?.surface == .develop
                    }
                    check(mixedOpened && recent.problem != nil,
                          "a mixed drop from Edit opens its first valid photo in Develop and reports invalid items")
                    recent.dismissProblem()
                    _ = MacImportDrop.perform([NSItemProvider(object: one as NSURL)], router: model.router)
                    _ = MacImportDrop.perform([NSItemProvider(object: two as NSURL)], router: model.router)
                    _ = await wait(60) { MacLibraryBrowser.shared.dropReading == nil }
                    await recent.waitForDrops()
                    let latestOpened = await wait(60) {
                        guard let id = MacShellBar.shared.develop?.frameID,
                              let url = model.library.frame(id)?.picture.fileURL else { return false }
                        return RecentHistory.key(url) == RecentHistory.key(two)
                    }
                    check(latestOpened && recent.history.entries.count == 2,
                          "the latest of two rapid drops controls the open photo")
                    MacLibraryActions.shared.confirmingRemoval = true
                    let refusedModal = !MacImportDrop.perform([NSItemProvider(object: one as NSURL)], router: model.router)
                    MacLibraryActions.shared.confirmingRemoval = false
                    check(refusedModal, "a modal confirmation refuses a photo drop")
                    model.router.toLibrary()
                    _ = await wait(30) { MacShellBar.shared.develop == nil }
                    model.library.update(secondFrame) { $0.editedAt = nil }
                    guard let first = rows.first(where: { $0.url.standardizedFileURL == one.standardizedFileURL }) else {
                        throw MacLibraryError.notSupported("The first photo did not appear.")
                    }
                    let imported = recent.history.entries.first { $0.path == RecentHistory.key(one) }?.importedAt
                    await recent.add([one], store: store)
                    check(recent.history.entries.count == 2 && recent.history.entries.first { $0.path == RecentHistory.key(one) }?.importedAt == imported,
                          "reopening a photo does not duplicate it or change its import time")
                    rows = recent.rows(store.images, library: model.library)
                    let batch = try await MacExportPage.resolve(rows, in: store)
                    check(batch.count == 2 && batch.allSatisfy { $0.frameID != nil }, "batch export resolves all selected photos")
                    let exportFolder = out.appending(path: "exports")
                    try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
                    let recipe = ExportRecipe(format: .jpeg, size: .longEdge(320), colour: .sRGB, destination: .files)
                    let export = MacExportRun.shared
                    let began = export.start(batch.compactMap(\.frameID), recipe: recipe, folder: exportFolder, exporter: model.exporter)
                    let refusedExport = !MacImportDrop.perform([NSItemProvider(object: one as NSURL)], router: model.router)
                    check(began && refusedExport, "an active export refuses a photo drop")
                    let finished = await wait(120) { !export.isRunning }
                    let exported = (try? FileManager.default.contentsOfDirectory(at: exportFolder, includingPropertiesForKeys: nil)) ?? []
                    check(began && finished && export.saved == 2 && exported.count == 2 && exported.allSatisfy {
                        CGImageSourceCreateWithURL($0 as CFURL, nil).map { CGImageSourceGetCount($0) > 0 } == true
                    }, "batch export writes two readable JPEGs")
                    model.settings.agentAccess = true
                    let agent = AgentExecutor(model: model)
                    let madeCatalog = await agent.reply("create_catalog", ["name": "Agent Scratch", "folder": .string(originals.path)])
                    let agentSource = madeCatalog["result"]?["source"]?["id"]?.string
                    check(madeCatalog["ok"]?.bool == true && agentSource != nil && recent.rows(store.images, library: model.library).count == 2,
                          "creating an agent catalog returns the window to Recent")
                    let listed = await agent.reply("list_images", [:])
                    check(listed["ok"]?.bool == true && listed["result"]?["source"]?.string == agentSource &&
                          recent.rows(store.images, library: model.library).count == 2,
                          "the agent keeps its selected source while Recent stays visible")
                    if let agentSource, let id = UUID(uuidString: agentSource) {
                        await store.select(source: id)
                        await recent.activate(store)
                        check(recent.rows(store.images, library: model.library).count == 2,
                              "returning from source settings restores Recent")
                    } else { check(false, "a scratch source exists for the settings return") }
                    model.settings.agentAccess = false
                    guard let frame = batch.first(where: { $0.image.url.standardizedFileURL == one.standardizedFileURL })?.frameID else {
                        throw MacLibraryError.notSupported("The first photo has no frame.")
                    }
                    check(await wait(30) { model.openSession(frame) == nil }, "the old photo is closed before locating it")
                    check(model.library.frame(frame)?.editedAt == nil, "opening and creating a frame do not set edit time")
                    model.library.now = { Date(timeIntervalSince1970: 1_000) }
                    model.change(frame, as: .elsewhere, .agent) { $0.adjustments.brightness = 0.2 }
                    check(model.library.frame(frame)?.editedAt == Date(timeIntervalSince1970: 1_000), "a real edit records its time")
                    model.library.now = { Date(timeIntervalSince1970: 2_000) }
                    model.change(frame, as: .elsewhere, .agent) { $0.adjustments.brightness = 0.2 }
                    check(model.library.frame(frame)?.editedAt == Date(timeIntervalSince1970: 1_000), "a no-op does not refresh edit time")
                    store.refreshDevelopInfo()
                    recent.setSort(.edited)
                    check(recent.rows(store.images, library: model.library).first?.url.standardizedFileURL == one.standardizedFileURL,
                          "last-edited order puts the edited photo before unknown dates")
                    if let row = store.images.first(where: { $0.id.image == first.id.image && $0.isPrimaryVariant }) {
                        try await store.setColorLabel(.green, for: [row.id])
                    }
                    try FileManager.default.moveItem(at: one, to: moved)
                    await store.reload()
                    await store.loadAll()
                    guard let missing = store.images.first(where: { $0.id.image == first.id.image && $0.isPrimaryVariant }) else {
                        throw MacLibraryError.notSupported("The missing photo record disappeared.")
                    }
                    check(missing.isOffline, "a moved original is marked unavailable")
                    MacOpenPanel.debugAnswer = .some(.some([moved]))
                    await recent.locate(missing, model: model)
                    check(recent.problem == nil && recent.history.pendingRelink == nil, "locating a moved original completes its journal")
                    check(model.library.frame(frame)?.picture.fileURL?.standardizedFileURL == moved.standardizedFileURL &&
                          model.library.frame(frame)?.edit.adjustments.brightness == 0.2 &&
                          model.library.frame(frame)?.editedAt == Date(timeIntervalSince1970: 1_000),
                          "relocating preserves the frame, edit and edit time")
                    rows = recent.rows(store.images, library: model.library)
                    check(rows.count == 2 && rows.contains { $0.url.standardizedFileURL == moved.standardizedFileURL && $0.colorLabel == .green },
                          "the relocated row retains its colour label")
                    MacWindowCapture.capture(named: "recent")
                    if let current = rows.first(where: { $0.url.standardizedFileURL == moved.standardizedFileURL }) {
                        MacLibraryGo.open(current, model: model)
                        check(await wait(60, until: { MacShellPath.develop(model.router.path) != nil && MacShellBar.shared.develop != nil }),
                              "a Recent photo opens in Develop")
                        try? await Task.sleep(for: .seconds(2))
                        MacWindowCapture.capture(named: "develop")
                    }
                    model.settleForQuit()
                } else {
                    let rows = recent.rows(store.images, library: model.library)
                    check(rows.count == 2 && recent.history.sort == .edited, "recent photos and sort survive relaunch")
                    guard let row = rows.first(where: { $0.url.standardizedFileURL == moved.standardizedFileURL }),
                          let id = row.develop?.frameID else { throw MacLibraryError.notSupported("The relocated frame did not survive relaunch.") }
                    check(model.library.frame(id)?.edit.adjustments.brightness == 0.2 &&
                          model.library.frame(id)?.editedAt == Date(timeIntervalSince1970: 1_000), "the edit and time survive relaunch")
                    recent.remove([row])
                    check(FileManager.default.fileExists(atPath: moved.path) && model.library.frame(id) != nil,
                          "removing a Recent record keeps its original and edit")
                    recent.clear()
                    check(recent.history.entries.isEmpty && FileManager.default.fileExists(atPath: two.path) && model.library.frame(id) != nil,
                          "clearing Recent keeps original files and edits")
                    MacWindowCapture.capture(named: "empty")
                    model.settleForQuit()
                }
            } catch { check(false, error.localizedDescription) }
            let report: [String: Any] = ["passed": failures.isEmpty, "checks": checks, "failures": failures]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: out.appending(path: "report.json"), options: .atomic)
            }
            await model.macLibrary.host.shutdown()
            exit(failures.isEmpty ? 0 : 1)
        }
    }
}
#endif
