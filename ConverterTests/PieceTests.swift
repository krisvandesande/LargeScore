import XCTest
import SwiftUI
import AppKit
import PDFKit

/// The piece window: what is kept with a piece, choosing notes with the keyboard,
/// the proofreader's reasons and end, and how long the work on a long piece takes.
nonisolated final class PieceTests: XCTestCase, @unchecked Sendable {
    static let repo = ConverterTests.repo
    static let samples = ConverterTests.samples
    static let pictures = ConverterTests.pictures
    nonisolated(unsafe) var temp: URL!

    override func setUp() async throws {
        // Never the real Application Support or iCloud Drive.
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("piece-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("cloud"), withIntermediateDirectories: true)
        setenv("LARGESCORE_CONVERTER_HOME", temp.appendingPathComponent("home").path, 1)
        setenv("LARGESCORE_LIBRARY_FOLDER", temp.appendingPathComponent("cloud/Large Score").path, 1)
        try FileManager.default.createDirectory(at: Self.pictures, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: temp)
    }

    // MARK: Passed items

    @MainActor func testPassedItemsAreKeptWithTheMusic() throws {
        let model = FixModel(xml: KeyTests.bar.replacingOccurrences(of: "<key><fifths>0</fifths></key>", with: ""))
        XCTAssertEqual(model.checkItems.first, .key)
        model.pass(.key)
        model.pass(.bar("m2"))
        XCTAssertFalse(model.checkItems.contains(.key))
        XCTAssertFalse(model.xml.contains(FixModel.passedField), "the edits never see the field")
        let saved = model.savedXML
        XCTAssertTrue(saved.contains(FixModel.passedField))
        XCTAssertEqual(FixModel.passed(in: saved), [.key, .bar("m2")])

        // Opened again: still passed, and the music itself is as it was.
        let again = FixModel(xml: saved)
        XCTAssertEqual(again.passed, [.key, .bar("m2")])
        XCTAssertFalse(again.checkItems.contains(.key))
        XCTAssertFalse(again.xml.contains(FixModel.passedField))
        XCTAssertEqual(FixModel.settingPassed(saved, [.time]).components(separatedBy: FixModel.passedField).count, 2,
                       "set again, the field is replaced, not added")
        XCTAssertFalse(FixModel.removingPassed(saved).contains("<miscellaneous>"), "an emptied miscellaneous goes too")
    }

    /// The details typed and the passed items, saved as the piece window saves them,
    /// come back when the piece is opened again; the library id is untouched.
    @MainActor func testDetailsComeBackOnReopen() throws {
        let model = FixModel(xml: KeyTests.bar)
        model.pass(.time)
        let kept = MusicXMLEdit.settingDetails(model.savedXML, title: "Alte Kameraden", composer: "C. Teike", arranger: "")
        let file = try MusicFile.read(Data(kept.utf8), fileName: "music.musicxml")
        XCTAssertEqual(file.title, "Alte Kameraden")
        XCTAssertEqual(file.composer, "C. Teike")
        XCTAssertEqual(FixModel(xml: kept).passed, [.time])
        let sent = MusicXMLEdit.settingLibraryID(kept, id: "abc")
        XCTAssertEqual(MusicXMLEdit.libraryID(in: sent), "abc")
        XCTAssertEqual(FixModel.passed(in: sent), [.time])
    }

    // MARK: The keyboard

    @MainActor func testChoosingNotesAndBarsWithTheKeyboard() throws {
        let model = FixModel(xml: KeyTests.bar)
        XCTAssertEqual(model.order.bars, ["m1", "m2"])
        XCTAssertEqual(model.order.notes, ["n1", "n2", "n3", "n4", "n5", "n6", "n7"])

        XCTAssertTrue(model.moveNote(by: 1))
        XCTAssertEqual(model.selectedNote, "n1")
        XCTAssertEqual(model.selectedBar, "m1")
        XCTAssertFalse(model.moveNote(by: -1), "nothing before the first note")
        for _ in 0..<4 { model.moveNote(by: 1) }
        XCTAssertEqual(model.selectedNote, "n5")
        XCTAssertEqual(model.selectedBar, "m2", "the bar follows the note")
        XCTAssertEqual(model.revealBar, "m2")

        XCTAssertTrue(model.moveBar(by: -1))
        XCTAssertEqual(model.selectedBar, "m1")
        XCTAssertNil(model.selectedNote)
        XCTAssertEqual(model.selectionDescription, String(localized: "Bar \(1)"))
        XCTAssertFalse(model.moveBar(by: -1))
        // From a bar: its first note, or the last note before it.
        XCTAssertTrue(model.moveBar(by: 1))
        model.moveNote(by: 1)
        XCTAssertEqual(model.selectedNote, "n5")
        model.moveBar(by: 0)
        model.selectedNote = nil
        model.moveNote(by: -1)
        XCTAssertEqual(model.selectedNote, "n4")

        // What VoiceOver hears: the bar, the note and its length.
        let summary = try XCTUnwrap(model.selectedSummary)
        XCTAssertEqual(model.selectionDescription, String(localized: "Bar \(1), \(summary)"))
        XCTAssertTrue(summary.hasSuffix(FixModel.name(.quarter)))
    }

    @MainActor func testMusicKeys() throws {
        XCTAssertEqual(MusicKeyNSView.action(for: 123, option: false), .previousNote)
        XCTAssertEqual(MusicKeyNSView.action(for: 124, option: true), .nextBar)
        XCTAssertEqual(MusicKeyNSView.action(for: 126, option: false), .higher)
        XCTAssertEqual(MusicKeyNSView.action(for: 51, option: false), .delete)
        XCTAssertNil(MusicKeyNSView.action(for: 0, option: false), "letters go on to the window")

        let model = FixModel(xml: KeyTests.bar)
        let view = MusicKeyNSView()
        view.model = model
        XCTAssertFalse(view.perform(.higher), "nothing chosen: nothing to move")
        XCTAssertTrue(view.perform(.nextNote))
        XCTAssertTrue(view.perform(.higher))
        let n1Range = try XCTUnwrap(model.edit.elementRange("note", id: "n1"))
        let n1 = String(model.xml[n1Range])
        XCTAssertEqual(n1.firstMatch(#"<step>([A-G])</step>"#), "C", "B a step higher is C")
        XCTAssertEqual(view.accessibilityValue() as? String, model.selectionDescription)
        XCTAssertEqual(view.accessibilityCustomActions()?.count, 7)
        XCTAssertTrue(view.perform(.delete))
        XCTAssertEqual(model.order.notes.count, 6)
        XCTAssertTrue(view.perform(.letGo))
        XCTAssertNil(model.selectedBar)
    }

    @MainActor func testMusicZoom() {
        let focus = MusicFocus()
        XCTAssertEqual(focus.staffHeight, 56)
        focus.zoomIn()
        XCTAssertGreaterThan(focus.staffHeight, 56)
        for _ in 0..<20 { focus.zoomOut() }
        XCTAssertFalse(focus.canZoomOut)
        focus.actualSize()
        XCTAssertEqual(focus.staffHeight, 56)
    }

    func testBarsOfRestMustBeAWholeNumber() {
        XCTAssertEqual(FixPanel.restBars(" 12 "), 12)
        XCTAssertNil(FixPanel.restBars("twelve"))
        XCTAssertNil(FixPanel.restBars("2.5"))
        XCTAssertNil(FixPanel.restBars("0"))
    }

    // MARK: The PDF

    /// A part laid on a full score's PDF: more staves than lines, said as such.
    func testPDFWithMoreStavesThanThePart() {
        let staves = (0..<6).map { PDFPlaces.Staff(page: 0, rect: CGRect(x: 0.1, y: 0.1 + Double($0) * 0.12, width: 0.8, height: 0.05)) }
        let part = MusicXMLEdit.withIDs(KeyTests.bar)
        let layout = PDFPlaces.layout(in: part, staves: staves)
        XCTAssertTrue(layout.places.isEmpty)
        XCTAssertTrue(layout.pdfHasMoreStaves)
        XCTAssertFalse(PDFPlaces.layout(in: part, staves: []).pdfHasMoreStaves)
        XCTAssertEqual(PDFPlaces.layout(in: part, staves: [staves[0]]).places.count, 2)
    }

    // MARK: Speed

    /// What the piece window works out for a long real piece, in milliseconds: each
    /// must stay far under a frame. Uses a conversion from build/omr when there is one.
    @MainActor func testSpeedOnALongPiece() throws {
        let folder = Self.repo.appendingPathComponent("build/omr/out/Leland")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mxl") }) ?? []
        // The longest piece there.
        let pieces = names.compactMap { name -> String? in
            (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? MusicFile.text(of: $0) }
        }
        guard let xml = pieces.max(by: { $0.count < $1.count }) else { throw XCTSkip("No conversions in build/omr") }
        func ms(_ start: Date) -> String { String(format: "%.1f ms", Date().timeIntervalSince(start) * 1000) }

        var start = Date()
        let model = FixModel(xml: xml)
        print("speed: open \(xml.count / 1000) kB, \(model.order.bars.count) bars, \(model.order.notes.count) notes:", ms(start))
        let middle = model.order.notes[model.order.notes.count / 2]
        let bar = model.order.barOfNote[middle]!
        let edit = model.edit
        for (name, work) in [("elementRange note", { _ = edit.elementRange("note", id: middle) }),
                             ("elementRange bar", { _ = edit.elementRange("measure", id: bar) }),
                             ("clef", { _ = edit.clef(atBar: bar) }), ("key", { _ = edit.key(atBar: bar) }),
                             ("time", { _ = edit.time(atBar: bar) }), ("words", { _ = edit.words(inBar: bar) }),
                             ("wrong", { _ = edit.barsThatDontAddUp() }), ("numbers", { _ = edit.barNumbers() }),
                             ("order", { _ = FixModel.order(of: edit.xml) })] as [(String, () -> Void)] {
            let t = Date(); work(); print("speed: part", name, ms(t))
        }
        // The one pass gives what the bar-by-bar questions give.
        let contexts = FixModel.contexts(of: model.xml)
        for bar in model.order.bars.prefix(40) {
            let context = try XCTUnwrap(contexts[bar])
            XCTAssertEqual(context.fifths, model.edit.key(atBar: bar), bar)
            XCTAssertEqual(context.beats, model.edit.time(atBar: bar).beats, bar)
            XCTAssertEqual(context.beatType, model.edit.time(atBar: bar).beatType, bar)
            XCTAssertEqual(context.clef, model.edit.clef(atBar: bar), bar)
        }
        start = Date()
        model.selectedNote = middle
        model.selectedBar = model.order.barOfNote[middle]
        print("speed: choose a note:", ms(start))
        start = Date()
        for _ in 0..<100 {
            _ = (model.checkItems, model.keyMissing, model.timeMissing, model.firstBar, model.selectedBarIsRest,
                 model.selectedRestBars, model.selectedWords, model.currentKey, model.currentClef)
        }
        let reads = Date().timeIntervalSince(start) * 1000
        print("speed: 100 redraws' reads:", String(format: "%.2f ms", reads))
        XCTAssertLessThan(reads, 5, "the views read stored values, never the music")
        start = Date()
        model.moveNote(by: 1)
        print("speed: next note:", ms(start))
        start = Date()
        model.apply(.step(1))
        print("speed: a step higher, everything worked out again:", ms(start))
        let staves = (0..<40).map { PDFPlaces.Staff(page: $0 / 10, rect: CGRect(x: 0.1, y: 0.05 + Double($0 % 10) * 0.09, width: 0.8, height: 0.04)) }
        start = Date()
        _ = PDFPlaces.layout(in: model.xml, staves: staves)
        print("speed: bars on the PDF:", ms(start))
        start = Date()
        _ = model.savedXML
        print("speed: music to save:", ms(start))
    }

    // MARK: Pictures

    /// The piece window at the width left beside the sidebar on a 1024-point screen,
    /// with and without the inspector, and the proofreader's end.
    @MainActor func testNarrowWindowPictures() async throws {
        let xml = try String(contentsOf: Self.samples.appendingPathComponent("evening-air.musicxml"), encoding: .utf8)
        let job = Job(title: "Evening Air", state: .ready)
        let queue = ConversionQueue()
        UserDefaults.standard.set(true, forKey: "showInspector")
        let width = 1024 - 220.0
        let shown = host(PieceView(job: job, xml: xml).environmentObject(queue), size: CGSize(width: width, height: 760))
        try await Task.sleep(nanoseconds: 3_000_000_000)
        save(shown, name: "window-1024-inspector")
        UserDefaults.standard.set(false, forKey: "showInspector")
        let hidden = host(PieceView(job: job, xml: xml).environmentObject(queue), size: CGSize(width: width, height: 760))
        try await Task.sleep(nanoseconds: 3_000_000_000)
        save(hidden, name: "window-1024")
        UserDefaults.standard.set(true, forKey: "showInspector")

        // The note bar and the music focused, drawn larger.
        let model = FixModel(xml: xml)
        let focus = MusicFocus()
        focus.zoomIn()
        model.moveNote(by: 1)
        model.moveNote(by: 1)
        let pane = host(MusicPane(model: model, focus: focus).frame(width: 520, height: 500), size: CGSize(width: 520, height: 500))
        try await Task.sleep(nanoseconds: 3_000_000_000)
        save(pane, name: "music-zoomed")

        let checked = host(Proofreader(model: FixModel(xml: xml), pdf: nil, staves: nil, checked: .constant(true), send: {})
            .frame(width: 330), size: CGSize(width: 330, height: 110))
        save(checked, name: "proofreader-all-checked")
    }

    @MainActor private func host<V: View>(_ view: V, size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor private func save(_ window: NSWindow, name: String) {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.pictures.appendingPathComponent(name + ".png"))
    }
}
