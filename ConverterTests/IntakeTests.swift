import XCTest
import AppKit
import UniformTypeIdentifiers

/// How pieces come in and go out: several pieces in one PDF, sending that writes
/// before it removes, Remove and Stop Converting, what a drop takes, the watched
/// PDF In folder, the log, and old saved lists. Folders in the temporary directory,
/// a stand-in Audiveris, no window.
nonisolated final class IntakeTests: XCTestCase, @unchecked Sendable {
    static let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LargeScore/Resources/Samples")
    static var pdf: URL { samples.appendingPathComponent("converted-by-audiveris.pdf") }
    static var mxl: URL { samples.appendingPathComponent("converted-by-audiveris.mxl") }
    nonisolated(unsafe) var temp: URL!

    override func setUp() async throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("intake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("cloud"), withIntermediateDirectories: true)
        setenv("LARGESCORE_CONVERTER_HOME", temp.appendingPathComponent("home").path, 1)
        setenv("LARGESCORE_LIBRARY_FOLDER", temp.appendingPathComponent("cloud/Large Score").path, 1)
        try standIn("cp \"\(Self.mxl.path)\" \"$out/piece.mxl\"")
    }

    override func tearDown() async throws {
        if let temp { try? FileManager.default.removeItem(at: temp) }
    }

    /// A stand-in Audiveris running these lines, with `$out` its output folder.
    private func standIn(_ lines: String, name: String = "audiveris.sh") throws {
        let script = temp.appendingPathComponent(name)
        try """
        #!/bin/bash
        out=""
        while [ $# -gt 0 ]; do [ "$1" = "-output" ] && out="$2"; shift; done
        \(lines)
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        setenv("AUDIVERIS", script.path, 1)
    }

    @MainActor private func waitFor(_ condition: () -> Bool, seconds: Double = 20) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end { XCTFail("Timed out"); return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    // MARK: 1. Several pieces in one PDF

    func testTitlesOfSeveralPieces() {
        XCTAssertEqual(ConversionQueue.pieceTitles(pdfName: "Suite", read: ["Anything"]), ["Suite"])
        XCTAssertEqual(ConversionQueue.pieceTitles(pdfName: "Suite", read: ["March", nil, "suite.mvt3", "  "]),
                       ["March", "Suite, 2", "Suite, 3", "Suite, 4"])
        XCTAssertEqual(ConversionQueue.pieceTitles(pdfName: "Suite", read: [nil, "Waltz"]), ["Suite", "Waltz"])
    }

    @MainActor func testEveryPieceOfAPDFBecomesAJob() async throws {
        try standIn("""
        cp "\(Self.mxl.path)" "$out/book.mvt1.mxl"
        cp "\(Self.mxl.path)" "$out/book.mvt2.mxl"
        cp "\(Self.mxl.path)" "$out/book.mvt10.mxl"
        """)
        let queue = ConversionQueue()
        let first = try XCTUnwrap(queue.add([Self.pdf]).first)
        try await waitFor { queue.jobs.count == 3 && queue.jobs.allSatisfy { $0.state == .ready } }
        XCTAssertEqual(queue.jobs.first?.id, first)
        // Each its own music and its own copy of the PDF.
        for job in queue.jobs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: queue.music(of: job).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: queue.pdf(of: job).path))
        }
        XCTAssertEqual(Set(queue.jobs.map(\.id)).count, 3)
        XCTAssertEqual(queue.sections.map(\.group), [.toCheck])
    }

    // MARK: 3. Sending

    @MainActor func testSendWritesBeforeRemovingTheOldName() async throws {
        let queue = ConversionQueue()
        queue.add([Self.pdf])
        try await waitFor { queue.jobs.first?.state == .ready }
        var job = try XCTUnwrap(queue.jobs.first)
        let xml = try XCTUnwrap(queue.musicXML(of: job))
        let folder = ConversionQueue.libraryFolder
        XCTAssertNil(queue.send(job, xml: xml, checked: true))
        job = try XCTUnwrap(queue.jobs.first)
        XCTAssertEqual(job.sentName, "converted-by-audiveris")
        XCTAssertNotNil(job.sentVersion)
        XCTAssertTrue(job.checked)
        XCTAssertFalse(job.changedSinceSent)

        // A new title whose files can't be written: the old ones stay, and the message says why.
        queue.update(job.id) { $0.title = "March" }
        try FileManager.default.removeItem(at: queue.pdf(of: job))
        let problem = try XCTUnwrap(queue.send(try XCTUnwrap(queue.jobs.first), xml: xml, checked: false))
        XCTAssertTrue(problem.contains(String(localized: "the piece's PDF is missing on this Mac")), problem)
        XCTAssertFalse(problem.contains("Audiveris"))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["converted-by-audiveris.musicxml", "converted-by-audiveris.pdf"])
        XCTAssertEqual(queue.jobs.first?.sentName, "converted-by-audiveris")

        // With the PDF back, the new name arrives and only then the old one goes.
        try FileManager.default.copyItem(at: Self.pdf, to: queue.pdf(of: job))
        XCTAssertNil(queue.send(try XCTUnwrap(queue.jobs.first), xml: xml, checked: false))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["March.musicxml", "March.pdf"])
    }

    func testPlainReasons() {
        XCTAssertEqual(ConversionQueue.plainReason(CocoaError(.fileWriteOutOfSpace)), String(localized: "there isn't enough free space"))
        XCTAssertEqual(ConversionQueue.plainReason(CocoaError(.fileWriteNoPermission)), String(localized: "this Mac didn't allow it to be written"))
        XCTAssertEqual(ConversionQueue.plainReason(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), String(localized: "there isn't enough free space"))
        XCTAssertEqual(ConversionQueue.plainReason(URLError(.badURL)), String(localized: "the file couldn't be written"))
    }

    /// A fix after sending shows as changed, under To Check, and Send Again clears it.
    @MainActor func testChangedSinceSent() async throws {
        let queue = ConversionQueue()
        queue.add([Self.pdf])
        try await waitFor { queue.jobs.first?.state == .ready }
        let job = try XCTUnwrap(queue.jobs.first)
        let xml = try XCTUnwrap(queue.musicXML(of: job))
        XCTAssertNil(queue.send(job, xml: xml, checked: false))
        XCTAssertEqual(queue.sections.map(\.group), [.inLibrary])
        queue.saveFixes(xml, for: job)  // unchanged: nothing to send again
        XCTAssertFalse(try XCTUnwrap(queue.jobs.first).changedSinceSent)
        // Looks Right marks alone aren't a change, and never reach the library.
        let marked = FixModel.settingPassed(xml, [.key, .time])
        XCTAssertNotEqual(marked, xml)
        queue.saveFixes(marked, for: job)
        XCTAssertFalse(try XCTUnwrap(queue.jobs.first).changedSinceSent)
        try await Task.sleep(nanoseconds: 10_000_000)
        queue.saveFixes(xml.replacingOccurrences(of: "<score-partwise", with: "<!-- fixed --><score-partwise"), for: job)
        XCTAssertTrue(try XCTUnwrap(queue.jobs.first).changedSinceSent)
        XCTAssertEqual(queue.sections.map(\.group), [.toCheck])
        XCTAssertNil(queue.sendAgain(try XCTUnwrap(queue.jobs.first)))
        XCTAssertFalse(try XCTUnwrap(queue.jobs.first).changedSinceSent)
        let sent = try String(contentsOf: ConversionQueue.libraryFolder.appendingPathComponent("converted-by-audiveris.musicxml"), encoding: .utf8)
        XCTAssertTrue(sent.contains("<!-- fixed -->"))
        XCTAssertFalse(sent.contains(FixModel.passedField))
    }

    // MARK: 4, 5. Remove and Stop Converting

    func testRemovalMessages() {
        var job = Job(title: "March")
        XCTAssertEqual(job.removalMessage, String(localized: "The PDF is removed from this Mac."))
        job.state = .ready
        XCTAssertEqual(job.removalMessage, String(localized: "Your fixes are removed from this Mac."))
        job.state = .sent
        XCTAssertEqual(job.removalMessage, String(localized: "Your fixes are removed from this Mac. The copy in the library stays."))
    }

    @MainActor func testRemoveAndCancelStopTheReader() async throws {
        let pids = temp.appendingPathComponent("pids")
        try standIn("echo $$ >> \"\(pids.path)\"\nexec sleep 60")
        let queue = ConversionQueue()
        let ids = queue.add([Self.pdf, Self.pdf])
        try await waitFor { queue.jobs.first?.state == .converting && FileManager.default.fileExists(atPath: pids.path) }
        let first = try XCTUnwrap(queue.job(ids[0]))
        queue.cancel(first)
        XCTAssertEqual(queue.job(ids[0])?.state, .cancelled)
        // The second starts once the first has stopped.
        try await waitFor { queue.job(ids[1])?.state == .converting }
        try await waitFor { ((try? String(contentsOf: pids, encoding: .utf8)) ?? "").split(separator: "\n").count == 2 }
        let started = try String(contentsOf: pids, encoding: .utf8).split(separator: "\n").compactMap { Int32($0) }
        XCTAssertNotEqual(kill(started[0], 0), 0, "the stopped reader still runs")

        queue.remove(try XCTUnwrap(queue.job(ids[1])))
        XCTAssertNil(queue.job(ids[1]))
        try await waitFor { kill(started[1], 0) != 0 }
        XCTAssertEqual(queue.jobs.map(\.id), [ids[0]])
        XCTAssertEqual(queue.job(ids[0])?.state, .cancelled)
    }

    // MARK: 6. The reader

    func testRosettaAndTheWordData() throws {
        let arm = NSBundleExecutableArchitectureARM64, intel = NSBundleExecutableArchitectureX86_64
        XCTAssertTrue(ConversionQueue.needsRosetta(appleSilicon: true, rosettaInstalled: false, architectures: [intel]))
        XCTAssertFalse(ConversionQueue.needsRosetta(appleSilicon: true, rosettaInstalled: true, architectures: [intel]))
        XCTAssertFalse(ConversionQueue.needsRosetta(appleSilicon: true, rosettaInstalled: false, architectures: [intel, arm]))
        XCTAssertFalse(ConversionQueue.needsRosetta(appleSilicon: false, rosettaInstalled: false, architectures: [intel]))
        XCTAssertFalse(ConversionQueue.needsRosetta(appleSilicon: true, rosettaInstalled: false, architectures: nil))

        // The app's own copy of Tesseract's English data first, then the old script's.
        let resources = temp.appendingPathComponent("Resources")
        let home = temp.appendingPathComponent("user")
        let old = home.appendingPathComponent("Library/Application Support/LargeScoreConverter/tessdata")
        XCTAssertNil(ConversionQueue.tessdataFolder(resources: resources, home: home))
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data().write(to: old.appendingPathComponent("eng.traineddata"))
        XCTAssertEqual(ConversionQueue.tessdataFolder(resources: resources, home: home)?.lastPathComponent, "tessdata")
        XCTAssertTrue(try XCTUnwrap(ConversionQueue.tessdataFolder(resources: resources, home: home)).path.contains("Application Support"))
        try FileManager.default.createDirectory(at: resources.appendingPathComponent("tessdata"), withIntermediateDirectories: true)
        try Data().write(to: resources.appendingPathComponent("tessdata/eng.traineddata"))
        XCTAssertEqual(ConversionQueue.tessdataFolder(resources: resources, home: home)?.standardizedFileURL,
                       resources.appendingPathComponent("tessdata").standardizedFileURL)
    }

    @MainActor func testMissingReaderSaysWhatToDo() throws {
        setenv("AUDIVERIS", temp.appendingPathComponent("none").path, 1)
        let queue = ConversionQueue()
        queue.add([Self.pdf])
        XCTAssertEqual(queue.problem, .readerMissing)
        XCTAssertFalse(queue.problem?.message.contains("Audiveris") ?? true)
        XCTAssertEqual(queue.problem?.actionURL, Support.downloadURL)
        XCTAssertEqual(queue.jobs.first?.state, .waiting)
    }

    @MainActor func testNoMusicSaysSo() async throws {
        try standIn("exit 1")
        let queue = ConversionQueue()
        queue.add([Self.pdf])
        try await waitFor { if case .failed = queue.jobs.first?.state { true } else { false } }
        XCTAssertEqual(queue.jobs.first?.failure, .noMusic)
        XCTAssertEqual(queue.jobs.first?.state, .failed(String(localized: "No music could be read in this PDF.")))
    }

    // MARK: 7. Drops

    func testOnlyPDFsAreTaken() {
        let split = Drop.split([URL(fileURLWithPath: "/a/March.pdf"), URL(fileURLWithPath: "/a/Photo.heic"),
                                URL(fileURLWithPath: "/a/Waltz.PDF")])
        XCTAssertEqual(split.pdfs.map(\.lastPathComponent), ["March.pdf", "Waltz.PDF"])
        XCTAssertEqual(split.others, ["Photo.heic"])
        XCTAssertTrue(Drop.mayHold([[UTType.fileURL.identifier]]))
        XCTAssertTrue(Drop.mayHold([[UTType.pdf.identifier]]))
        XCTAssertTrue(Drop.mayHold([["public.heic", UTType.fileURL.identifier], [UTType.pdf.identifier, UTType.fileURL.identifier]]))
        XCTAssertFalse(Drop.mayHold([["public.heic", UTType.fileURL.identifier]]))
        XCTAssertFalse(Drop.mayHold([[UTType.plainText.identifier]]))
        XCTAssertFalse(Drop.mayHold([]))
        XCTAssertNil(Drop.message(rejected: []))
        XCTAssertEqual(Drop.message(rejected: ["Photo.heic"]), String(localized: "Only PDFs can be converted. Photo.heic wasn't added."))
        XCTAssertEqual(Drop.message(rejected: [""]), String(localized: "Only PDFs can be converted."))
        XCTAssertTrue(Drop.message(rejected: ["Photo.heic", "Notes.txt"])?.contains("Notes.txt") ?? false)
    }

    @MainActor func testAddLeavesOutWhatIsntAPDF() throws {
        setenv("AUDIVERIS", temp.appendingPathComponent("none").path, 1)
        let queue = ConversionQueue()
        let text = temp.appendingPathComponent("Notes.txt")
        try Data("x".utf8).write(to: text)
        XCTAssertTrue(queue.add([text]).isEmpty)
        XCTAssertTrue(queue.jobs.isEmpty)
    }

    // MARK: 9. The PDF In folder

    @MainActor func testPDFInFolder() throws {
        setenv("AUDIVERIS", temp.appendingPathComponent("none").path, 1)
        let queue = ConversionQueue()
        let inbox = ConversionQueue.libraryFolder.appendingPathComponent(Inbox.folderName)
        XCTAssertEqual(Inbox.folders.map(\.standardizedFileURL.path), [inbox.standardizedFileURL.path])
        let fm = FileManager.default
        try fm.createDirectory(at: inbox.appendingPathComponent(Inbox.addedName), withIntermediateDirectories: true)
        try fm.copyItem(at: Self.pdf, to: inbox.appendingPathComponent("March.pdf"))
        try fm.copyItem(at: Self.pdf, to: inbox.appendingPathComponent(Inbox.addedName + "/March.pdf"))
        try Data("x".utf8).write(to: inbox.appendingPathComponent("Notes.txt"))
        try Data().write(to: inbox.appendingPathComponent(".Waltz.pdf.icloud"))

        // Just written: left until it has settled.
        XCTAssertEqual(Inbox.takeIn(from: inbox, into: queue), [])
        let titles = Inbox.takeIn(from: inbox, into: queue, now: Date().addingTimeInterval(60))
        XCTAssertEqual(titles, ["March"])
        XCTAssertEqual(queue.jobs.map(\.title), ["March"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: inbox.path).sorted(), [".Waltz.pdf.icloud", "Added", "Notes.txt"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: inbox.appendingPathComponent("Added").path).sorted(),
                       ["March 2.pdf", "March.pdf"])
        // Nothing twice.
        XCTAssertEqual(Inbox.takeIn(from: inbox, into: queue, now: Date().addingTimeInterval(60)), [])
        XCTAssertEqual(queue.jobs.count, 1)
    }

    // MARK: 10. The log

    func testLogArchive() throws {
        let log = temp.appendingPathComponent("audiveris.log")
        try Data("INFO done\n".utf8).write(to: log)
        let zip = try Support.makeLogArchive(log: log, pdf: Self.pdf, pdfName: "March / Trio", in: temp)
        let names = try ZipReader.entries(in: Data(contentsOf: zip)).map(\.name)
        XCTAssertTrue(names.contains("Large Score Converter Log/audiveris.log"), "\(names)")
        XCTAssertTrue(names.contains("Large Score Converter Log/about.txt"))
        XCTAssertTrue(names.contains("Large Score Converter Log/March - Trio.pdf"))
    }

    // MARK: Saved lists

    /// A list saved before the new fields still loads, with their defaults.
    func testOldSavedJobLoads() throws {
        let old = #"[{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","title":"March","state":{"sent":{}},"added":700000000,"sentName":"March"}]"#
        let jobs = try JSONDecoder().decode([Job].self, from: Data(old.utf8))
        XCTAssertEqual(jobs.first?.title, "March")
        XCTAssertEqual(jobs.first?.state, .sent)
        XCTAssertEqual(jobs.first?.checked, false)
        XCTAssertNil(jobs.first?.composer)
        XCTAssertFalse(jobs.first?.changedSinceSent ?? true)
        var job = try XCTUnwrap(jobs.first)
        job.composer = "Teike"
        job.markChanged()
        let again = try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(job))
        XCTAssertEqual(again, job)
        XCTAssertTrue(again.changedSinceSent)
    }
}
