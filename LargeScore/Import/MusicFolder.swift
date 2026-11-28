import Foundation
import SwiftData
import UIKit

/// Where music arrives by itself: Large Score's own folder in iCloud Drive (shown as
/// "Large Score" on every device; the Converter on the Mac Pro puts music there), and
/// a folder the player may choose, which a notation program exports into. Whenever the
/// app comes to the front, and every few seconds while it's open on a Mac, new and
/// changed MusicXML files there are added to the library, or replace the music of the
/// piece they're a new version of.
@Observable
final class MusicFolder {
    /// Large Score's own folder in iCloud Drive: never "None" while it's being looked for.
    enum InboxState: Equatable { case looking, found, unavailable }

    /// The folder the player chose, if any; one that can't be reached is said so.
    enum Chosen: Equatable {
        case none
        case reachable(String)
        case missing(String)
    }

    /// Something that keeps music from arriving, shown as one line in the Library.
    enum Problem: Equatable {
        case iCloudOff
        case folderMissing(String)
        case waiting(Int)
    }

    private(set) var chosen: Chosen = .none
    private(set) var inboxState: InboxState = .looking
    /// Whether this device is signed in to iCloud (with iCloud Drive on).
    private(set) var iCloudOn = true
    /// What the last look that brought something in found ("Added: …").
    private(set) var lastResult: String?
    /// When music last arrived from either folder.
    private(set) var lastArrival: Date?
    /// Files that need a part chosen before they can be added.
    private(set) var waiting: [MusicFile] = []
    /// PDFs in a music folder without music beside them, by file name.
    private(set) var lonePDFs: [String] = []

    var folderName: String? {
        if case .reachable(let name) = chosen { return name }
        return nil
    }

    var isSet: Bool { chosen != .none }

    /// The library is only on this device: iCloud is off, or sync wouldn't start.
    var librarySyncOff: Bool {
        if LaunchOptions.simulatesICloudOff { return true }
        if LaunchOptions.isTesting { return false }
        return LaunchOptions.libraryIsLocalOnly || !iCloudOn
    }

    /// The one thing to say in the Library, most important first.
    var problem: Problem? {
        if librarySyncOff { return .iCloudOff }
        if case .missing(let name) = chosen { return .folderMissing(name) }
        if !waiting.isEmpty { return .waiting(waiting.count) }
        return nil
    }

    private let store: UserDefaults
    private var watching: Task<Void, Never>?
    private var looking = false

    private enum Key {
        static let bookmark = "musicFolderBookmark"
        static let folderName = "musicFolderName"
        static let seen = "musicFolderSeen"
        // A new name: build 11 marked files as seen before iCloud had downloaded them,
        // so they were never added. Starting afresh looks at everything there once more.
        static let inboxSeen = "iCloudFolderSeen-2"
        static let lastArrival = "musicLastArrival"
        static let lastResult = "musicLastResult"
        /// Names of files waiting for a part, looked at again at the next launch.
        static let waiting = "musicWaiting"
    }

    nonisolated static let container = "iCloud.com.kvds.LargeScore"

    /// Large Score's own folder in iCloud Drive, once iCloud has answered; nil with
    /// iCloud off. Asked for off the main thread, as Apple requires.
    private var inbox: URL?

    @concurrent
    nonisolated static func findInbox() async -> URL? {
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: container) else { return nil }
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        return documents
    }

    init(store: UserDefaults = .standard) {
        self.store = store
        lastArrival = store.object(forKey: Key.lastArrival) as? Date
        lastResult = store.string(forKey: Key.lastResult)
        // Files left waiting for a part last time are looked at again: forget that
        // they were seen, so this launch's first look offers them once more.
        if let names = store.stringArray(forKey: Key.waiting), !names.isEmpty {
            for key in [Key.seen, Key.inboxSeen] {
                var seen = store.dictionary(forKey: key) as? [String: Double] ?? [:]
                for name in names { seen.removeValue(forKey: name) }
                store.set(seen, forKey: key)
            }
        }
        refreshChosen()
        iCloudOn = FileManager.default.ubiquityIdentityToken != nil
    }

    /// Whether the chosen folder can still be reached, by its bookmark.
    private func refreshChosen() {
        let now = currentChosen()
        if now != chosen { chosen = now }
    }

    private func currentChosen() -> Chosen {
        guard store.data(forKey: Key.bookmark) != nil else { return .none }
        let stored = store.string(forKey: Key.folderName) ?? ""
        guard let url = resolve() else { return .missing(stored) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            return .reachable(url.lastPathComponent)
        }
        return .missing(stored.isEmpty ? url.lastPathComponent : stored)
    }

    func choose(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if targetEnvironment(macCatalyst)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        guard let bookmark = try? url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        store.set(bookmark, forKey: Key.bookmark)
        store.set(url.lastPathComponent, forKey: Key.folderName)
        // Files already there count as new: the first look adds them.
        store.removeObject(forKey: Key.seen)
        chosen = .reachable(url.lastPathComponent)
    }

    func forget() {
        store.removeObject(forKey: Key.bookmark)
        store.removeObject(forKey: Key.folderName)
        store.removeObject(forKey: Key.seen)
        chosen = .none
    }

    /// Files added through the sheet are no longer waiting.
    func settled(_ fileNames: [String]) {
        let done = Set(fileNames)
        guard waiting.contains(where: { done.contains($0.fileName) }) else { return }
        waiting.removeAll { done.contains($0.fileName) }
        store.set(waiting.map(\.fileName), forKey: Key.waiting)
    }

    /// The sheet for the files waiting for a part.
    func chooseParts(instruments: [Instrument], myPart: Int, context: ModelContext, importer: ImportCoordinator) {
        guard !waiting.isEmpty else { return }
        let library = (try? context.fetch(FetchDescriptor<Score>())) ?? []
        let session = ImportSession(files: waiting, failures: [], instruments: instruments, library: library, myPart: myPart)
        if let open = importer.session { open.add(session) } else { importer.session = session }
    }

    /// Music arrives while the app is open (sent from the Converter, saved by a
    /// notation program, still downloading from iCloud): look every few seconds while
    /// it's in front, on iPad as on the Mac. A look lists one small folder.
    func startWatching(_ look: @escaping @MainActor () -> Void) {
        stopWatching()
        watching = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { look() }
            }
        }
    }

    func stopWatching() {
        watching?.cancel()
        watching = nil
    }

    /// Looks for new and changed files and brings them in. Pieces it can't place
    /// (no part to choose by the player's instruments) go to the import sheet.
    func look(instruments: [Instrument], myPart: Int = 1, context: ModelContext, importer: ImportCoordinator) async {
        guard !looking else { return }
        looking = true
        defer { looking = false }
        let signedIn = FileManager.default.ubiquityIdentityToken != nil
        if signedIn != iCloudOn { iCloudOn = signedIn }
        // Asked again while it isn't there: iCloud may have been turned on meanwhile.
        if inbox == nil, iCloudOn || inboxState == .looking {
            inbox = await Self.findInbox()
        }
        let state: InboxState = inbox == nil ? .unavailable : .found
        if state != inboxState { inboxState = state }
        refreshChosen()
        var lone: [String] = []
        if let inbox {
            lone += await bringIn(from: inbox, origin: .largeScoreFolder, seenKey: Key.inboxSeen,
                                  instruments: instruments, myPart: myPart, context: context, importer: importer)
        }
        if case .reachable = chosen, let folder = resolve() {
            lone += await bringIn(from: folder, origin: .folder(folder.lastPathComponent), seenKey: Key.seen,
                                  instruments: instruments, myPart: myPart, context: context, importer: importer)
        }
        if lone != lonePDFs { lonePDFs = lone }
    }

    /// Brings in what changed in one folder; returns the PDFs there without music.
    private func bringIn(from folder: URL, origin: ImportSession.Origin, seenKey: String, instruments: [Instrument], myPart: Int,
                         context: ModelContext, importer: ImportCoordinator) async -> [String] {
        let seen = store.dictionary(forKey: seenKey) as? [String: Double] ?? [:]
        let scan = await Self.scan(folder, seen: seen)
        var stamps = scan.stamps
        let changed = scan.changed
        store.set(stamps, forKey: seenKey)
        guard !changed.isEmpty else { return scan.lonePDFs }
        defer { store.set(stamps, forKey: seenKey) }

        // The files are read through the folder's access, kept open meanwhile.
        let scoped = folder.startAccessingSecurityScopedResource()
        let (files, read) = await ImportSession.read(changed)
        if scoped { folder.stopAccessingSecurityScopedResource() }
        // A file whose contents couldn't be had (still on its way from iCloud) is tried
        // again at the next look, not counted as seen; one that isn't music is reported.
        var failures: [ImportSession.Failure] = []
        for failure in read {
            if failure.reason == .unreadable { stamps.removeValue(forKey: failure.fileName) } else { failures.append(failure) }
        }
        let library = (try? context.fetch(FetchDescriptor<Score>())) ?? []
        var updated: [String] = [], added: [String] = []
        var unplaced: [MusicFile] = []
        for file in files {
            // Replaced without asking only when exactly one piece has that title and
            // composer: two "Ave Maria"s or two untitled scores go to the sheet instead.
            // Music sent from the Converter carries the piece's id: that finds it even
            // when its title was changed on the Mac or here. Otherwise title and composer.
            let byID = MusicXMLEdit.libraryID(in: file.xml).map { id in library.filter { $0.hasLibraryID(id) } } ?? []
            let matches = byID.count == 1 ? byID : library.filter { $0.isSamePiece(as: file) }
            if matches.count == 1, let existing = matches.first {
                existing.replaceMusic(with: file, parts: [])
                // Renamed on the Mac: the piece takes the name it was sent under.
                if byID.count == 1, !file.title.isEmpty { existing.title = file.title }
                updated.append(PieceTitle.shown(existing.title))
            } else if matches.count > 1 {
                unplaced.append(file)
            } else if let pick = PartChoice.suggest(file.parts, instruments: instruments, myPart: myPart) {
                // The same choice Add Music makes: the player's instrument, then My Part.
                context.insert(Score(file: file, parts: [pick.part]))
                added.append(PieceTitle.shown(file.title))
            } else {
                unplaced.append(file)
            }
        }
        try? context.save()
        if !unplaced.isEmpty {
            let names = Set(unplaced.map(\.fileName))
            waiting.removeAll { names.contains($0.fileName) }
            waiting += unplaced
            store.set(waiting.map(\.fileName), forKey: Key.waiting)
        }
        if !unplaced.isEmpty || !failures.isEmpty {
            let arriving = ImportSession(files: unplaced, failures: failures, instruments: instruments, library: library,
                                         myPart: myPart, origin: origin)
            // A sheet already open keeps what was typed and chosen.
            if let open = importer.session { open.add(arriving) } else { importer.session = arriving }
        }
        if !added.isEmpty || !updated.isEmpty {
            lastArrival = .now
            store.set(lastArrival, forKey: Key.lastArrival)
        }
        if let result = Self.describe(added: added, updated: updated) {
            lastResult = result
            store.set(result, forKey: Key.lastResult)
            UIAccessibility.post(notification: .announcement, argument: result)
        }
        return scan.lonePDFs
    }

    static func describe(added: [String], updated: [String]) -> String? {
        var parts: [String] = []
        if !added.isEmpty { parts.append(String(localized: "Added: \(added.joined(separator: ", "))")) }
        if !updated.isEmpty { parts.append(String(localized: "Updated: \(updated.joined(separator: ", "))")) }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    private func resolve() -> URL? {
        guard let bookmark = store.data(forKey: Key.bookmark) else { return nil }
        var stale = false
        #if targetEnvironment(macCatalyst)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale {
            // Made again the way it was first made: on the Mac a plain bookmark would
            // lose the folder's access from the next launch.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            #if targetEnvironment(macCatalyst)
            let creation: URL.BookmarkCreationOptions = [.withSecurityScope]
            #else
            let creation: URL.BookmarkCreationOptions = []
            #endif
            if let fresh = try? url.bookmarkData(options: creation, includingResourceValuesForKeys: nil, relativeTo: nil) {
                store.set(fresh, forKey: Key.bookmark)
            }
        }
        return url
    }

    /// What one look at a folder found.
    nonisolated struct Scan: Sendable {
        var changed: [URL] = []
        var stamps: [String: Double] = [:]
        var lonePDFs: [String] = []
    }

    /// MusicXML files whose modification date differs from the last look, and the
    /// dates now. Files in iCloud Drive that aren't on the device yet are asked for
    /// and picked up next time.
    @concurrent
    nonisolated static func changedFiles(in folder: URL, seen: [String: Double]) async -> ([URL], [String: Double]) {
        let scan = await scan(folder, seen: seen)
        return (scan.changed, scan.stamps)
    }

    @concurrent
    nonisolated static func scan(_ folder: URL, seen: [String: Double]) async -> Scan {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var urls: [URL] = []
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .withoutChanges, error: &coordinationError) { readURL in
            urls = (try? FileManager.default.contentsOfDirectory(at: readURL, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: [])) ?? []
        }
        var result = Scan()
        result.lonePDFs = lonePDFs(among: urls.map(\.lastPathComponent))
        let kinds = musicKinds
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                // ".Piece.mxl.icloud": not downloaded yet (older systems).
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                continue
            }
            // Current systems list a file iCloud hasn't downloaded under its own name:
            // ask for it, and leave it unseen until its contents are here.
            let status = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
            if status?.isUbiquitousItem == true, status?.ubiquitousItemDownloadingStatus != .current {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                continue
            }
            let kind = url.pathExtension.lowercased()
            guard kinds.contains(kind) || kind == "pdf" else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            result.stamps[name] = date
            guard seen[name] != date else { continue }
            if kind == "pdf" {
                // A PDF that arrives after its MusicXML: bring that file in again with it.
                let base = url.deletingPathExtension()
                if let music = urls.first(where: { kinds.contains($0.pathExtension.lowercased()) && $0.deletingPathExtension() == base }),
                   !result.changed.contains(music) {
                    result.changed.append(music)
                }
            } else if !result.changed.contains(url) {
                result.changed.append(url)
            }
        }
        return result
    }

    nonisolated static let musicKinds: Set<String> = ["musicxml", "mxl", "xml"]

    /// PDFs with no music file of the same name beside them, in name order. Files
    /// iCloud hasn't downloaded yet (".Song.pdf.icloud") count under their real names.
    nonisolated static func lonePDFs(among names: [String]) -> [String] {
        let real = names.map { name -> String in
            guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
            return String(name.dropFirst().dropLast(".icloud".count))
        }
        let base = { (name: String) in (name as NSString).deletingPathExtension }
        let music = Set(real.filter { musicKinds.contains(($0 as NSString).pathExtension.lowercased()) }.map(base))
        return real.filter { ($0 as NSString).pathExtension.lowercased() == "pdf" && !music.contains(base($0)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
