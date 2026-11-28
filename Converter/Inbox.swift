import Foundation
import AppKit

/// The folder "PDF In" inside the Large Score folder in iCloud Drive: PDFs put there
/// (from any device, a mailed one saved from an iPhone) are added as pieces and moved
/// to "PDF In/Added". On by default; Settings turns it off.
@MainActor
final class Inbox {
    nonisolated static let folderName = "PDF In"
    nonisolated static let addedName = "Added"
    nonisolated static let settingKey = "watchInbox"
    /// A PDF still being written isn't taken in: it must be this many seconds old.
    nonisolated static let settle: TimeInterval = 3

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    /// "PDF In" beside the music sent, and the old Mac Pro script's "PDF in" in
    /// iCloud Drive's own Large Score folder when that's somewhere else.
    nonisolated static var folders: [URL] {
        let main = ConversionQueue.libraryFolder.appendingPathComponent(folderName, isDirectory: true)
        var list = [main]
        if ProcessInfo.processInfo.environment["LARGESCORE_LIBRARY_FOLDER"] == nil {
            let old = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Large Score/PDF in", isDirectory: true)
            if old.standardizedFileURL.path.lowercased() != main.standardizedFileURL.path.lowercased(),
               FileManager.default.fileExists(atPath: old.path) {
                list.append(old)
            }
        }
        return list
    }

    private weak var queue: ConversionQueue?
    private var timer: Timer?
    private var watchers: [DispatchSourceFileSystemObject] = []

    init(queue: ConversionQueue) { self.queue = queue }

    /// Watches the folders (made when missing, while iCloud Drive is on), and looks
    /// every 30 seconds too: iCloud brings files in without always telling the folder.
    func start() {
        stop()
        guard Self.isOn else { return }
        for folder in Self.folders {
            let cloud = folder.deletingLastPathComponent().deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: cloud.path) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .main)
            source.setEventHandler { [weak self] in
                // A moment for the writer to finish.
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle + 0.5) { MainActor.assumeIsolated { self?.look() } }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watchers.append(source)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        look()
    }

    func stop() {
        watchers.forEach { $0.cancel() }
        watchers = []
        timer?.invalidate()
        timer = nil
    }

    func look() {
        guard Self.isOn, let queue else { return }
        var titles: [String] = []
        for folder in Self.folders { titles += Self.takeIn(from: folder, into: queue) }
        guard !titles.isEmpty else { return }
        ConversionQueue.announce(titles.count == 1
            ? String(localized: "\(titles[0]) was added from PDF In.")
            : String(localized: "\(titles.count) PDFs were added from PDF In."))
    }

    /// Adds every settled PDF in the folder and moves it to "Added". Returns the
    /// titles added.
    @discardableResult
    static func takeIn(from folder: URL, into queue: ConversionQueue, now: Date = Date()) -> [String] {
        var titles: [String] = []
        for pdf in ready(in: folder, now: now) {
            guard !queue.add([pdf]).isEmpty else { continue }
            titles.append(pdf.deletingPathExtension().lastPathComponent)
            _ = try? moveToAdded(pdf, in: folder)
        }
        return titles
    }

    /// The PDFs at the top of the folder that are here in full: downloaded from
    /// iCloud, and not written to for a moment. Ones still in iCloud are asked for.
    nonisolated static func ready(in folder: URL, now: Date = Date()) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .attributeModificationDateKey, .isUbiquitousItemKey,
                                      .ubiquitousItemDownloadingStatusKey]
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: []) else { return [] }
        var found: [URL] = []
        for item in items {
            let name = item.lastPathComponent
            // macOS 12 shows a file iCloud hasn't brought here as ".Name.pdf.icloud".
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = folder.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                if Drop.isPDF(real) { try? fm.startDownloadingUbiquitousItem(at: real) }
                continue
            }
            guard !name.hasPrefix("."), Drop.isPDF(item) else { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus != .current {
                try? fm.startDownloadingUbiquitousItem(at: item)
                continue
            }
            // A copy keeps the original's date of change; its attributes' date is when it arrived.
            let changed = [values?.contentModificationDate, values?.attributeModificationDate].compactMap { $0 }.max()
            if let changed, now.timeIntervalSince(changed) < settle { continue }
            found.append(item)
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Moves a PDF taken in to "Added", as "Name 2.pdf" when the name is taken.
    nonisolated static func moveToAdded(_ pdf: URL, in folder: URL) throws -> URL {
        let fm = FileManager.default
        let added = folder.appendingPathComponent(addedName, isDirectory: true)
        try fm.createDirectory(at: added, withIntermediateDirectories: true)
        let base = pdf.deletingPathExtension().lastPathComponent
        var target = added.appendingPathComponent(pdf.lastPathComponent)
        var number = 2
        while fm.fileExists(atPath: target.path) {
            target = added.appendingPathComponent("\(base) \(number).pdf")
            number += 1
        }
        try fm.moveItem(at: pdf, to: target)
        return target
    }
}
