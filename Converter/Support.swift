import Foundation
import AppKit
import UniformTypeIdentifiers

/// Help and the log: where help is, and a log with the piece's PDF sent by mail.
enum Support {
    nonisolated static let helpURL = URL(string: "https://largescore.kvds.media/help")!
    /// Where Send Log addresses its mail; empty until a contact address is chosen.
    nonisolated static let recipient: String? = nil
    nonisolated static let downloadURL = URL(string: "https://github.com/krisvandesande/LargeScore/releases/latest")!
    /// Apple's page "If you need to install Rosetta on your Mac".
    nonisolated static let rosettaURL = URL(string: "https://support.apple.com/102527")!
    /// The log is cut to its last part: enough for the last conversions.
    nonisolated static let logLimit = 5_000_000

    static func openHelp() { NSWorkspace.shared.open(helpURL) }

    /// A zip in a new temporary folder holding the log, a note of this Mac and app,
    /// and the piece's PDF when there is one.
    nonisolated static func makeLogArchive(log: URL, pdf: URL?, pdfName: String?, in base: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let fm = FileManager.default
        let work = base.appendingPathComponent("Log-\(UUID().uuidString)", isDirectory: true)
        let folder = work.appendingPathComponent("Large Score Converter Log", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var text = Data()
        if let handle = try? FileHandle(forReadingFrom: log) {
            let size = handle.seekToEndOfFile()
            handle.seek(toFileOffset: size > UInt64(logLimit) ? size - UInt64(logLimit) : 0)
            text = handle.readDataToEndOfFile()
            try? handle.close()
        }
        try text.write(to: folder.appendingPathComponent("audiveris.log"))
        let info = Bundle.main.infoDictionary
        let about = """
        Large Score Converter \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        \(ConversionQueue.isAppleSilicon ? "Apple silicon" : "Intel")\(ConversionQueue.isAppleSilicon ? (ConversionQueue.rosettaInstalled ? ", Rosetta installed" : ", no Rosetta") : "")
        Reader: \(ConversionQueue.audiveris.path)
        Word data: \(ConversionQueue.tessdataFolder()?.path ?? "none")

        """
        try Data(about.utf8).write(to: folder.appendingPathComponent("about.txt"))
        if let pdf, fm.fileExists(atPath: pdf.path) {
            let name = ConversionQueue.fileName(pdfName ?? "Piece") + ".pdf"
            try fm.copyItem(at: pdf, to: folder.appendingPathComponent(name))
        }
        let zip = work.appendingPathComponent("Large Score Converter Log.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", folder.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0, fm.fileExists(atPath: zip.path) else { throw CocoaError(.fileWriteUnknown) }
        return zip
    }

    /// Opens a new mail with the log attached (the chosen piece's PDF in it too); if
    /// there's no mail account, shows the zip in Finder to send another way.
    static func sendLog(_ queue: ConversionQueue, job: Job?) {
        let pdf = job.map { queue.pdf(of: $0) }
        guard let zip = try? makeLogArchive(log: ConversionQueue.home.appendingPathComponent("audiveris.log"),
                                            pdf: pdf, pdfName: job?.title) else {
            NSSound.beep()
            return
        }
        if let mail = NSSharingService(named: .composeEmail), mail.canPerform(withItems: [zip]) {
            mail.recipients = recipient.map { [$0] } ?? []
            mail.subject = String(localized: "Large Score Converter log")
            mail.perform(withItems: [zip])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([zip])
        }
    }
}

/// What can be dropped on the window or taken in: PDFs only.
enum Drop {
    nonisolated static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// The PDFs, and the names of everything else.
    nonisolated static func split(_ urls: [URL]) -> (pdfs: [URL], others: [String]) {
        var pdfs: [URL] = []
        var others: [String] = []
        for url in urls {
            if isPDF(url) { pdfs.append(url) } else { others.append(url.lastPathComponent) }
        }
        return (pdfs, others)
    }

    /// Whether a drop may hold a PDF, judged from the kinds each item says it has
    /// (before anything is read). A file whose kind is named and isn't a PDF is
    /// refused at once; a plain file reference is looked at once it's read.
    nonisolated static func mayHold(_ typeLists: [[String]]) -> Bool {
        typeLists.contains { types in
            let kinds = types.compactMap { UTType($0) }
            if kinds.contains(where: { $0.conforms(to: .pdf) }) { return true }
            let concrete = kinds.filter { !$0.conforms(to: .url) && $0 != .data && $0 != .item && $0 != .content }
            return concrete.isEmpty && kinds.contains { $0.conforms(to: .fileURL) || $0.identifier == "com.apple.NSFilePromiseItemMetaData" }
        }
    }

    /// "Only PDFs can be converted. Photo.heic wasn't added."
    nonisolated static func message(rejected: [String]) -> String? {
        guard !rejected.isEmpty else { return nil }
        let named = rejected.filter { !$0.isEmpty }
        guard !named.isEmpty else { return String(localized: "Only PDFs can be converted.") }
        let list = ListFormatter.localizedString(byJoining: named)
        return named.count == 1
            ? String(localized: "Only PDFs can be converted. \(list) wasn't added.")
            : String(localized: "Only PDFs can be converted. \(list) weren't added.")
    }

    /// Reads dropped items: files from Finder, and PDFs promised by another app (a
    /// Mail attachment), copied to a temporary folder before the drop ends.
    nonisolated static func load(_ providers: [NSItemProvider]) async -> (pdfs: [URL], others: [String]) {
        var pdfs: [URL] = []
        var others: [String] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                let url: URL? = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                }
                if let url, isPDF(url) { pdfs.append(url); continue }
                if let url { others.append(url.lastPathComponent); continue }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                let name = ConversionQueue.fileName(provider.suggestedName ?? String(localized: "Document"))
                let copy: URL? = await withCheckedContinuation { done in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                        guard let url else { done.resume(returning: nil); return }
                        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                        let target = folder.appendingPathComponent(name.lowercased().hasSuffix(".pdf") ? name : name + ".pdf")
                        do {
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            try FileManager.default.copyItem(at: url, to: target)
                            done.resume(returning: target)
                        } catch {
                            done.resume(returning: nil)
                        }
                    }
                }
                if let copy { pdfs.append(copy); continue }
            }
            others.append(provider.suggestedName ?? "")
        }
        return (pdfs, others)
    }
}

