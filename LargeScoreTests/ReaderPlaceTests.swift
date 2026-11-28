import Testing
import Foundation
import CoreGraphics
import SwiftData
import UIKit
@testable import LargeScore

/// Notes tied to their bar's id, printed bar numbers, Go To's places, the kept page,
/// the battery line and the speed of placing notes.
@MainActor
struct ReaderPlaceTests {
    private static let note = "<note><pitch><step>C</step><octave>5</octave></pitch><duration>4</duration><voice>1</voice><type>whole</type></note>"
    private static let attributes = "<attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>"

    /// `bars` bars of whole notes with ids ls-m1…; `extra` adds a bar (id ls-m100)
    /// before bar 3. A pickup bar 0 comes first when `pickup` is set.
    static func music(bars: Int, extraBefore3: Bool = false, pickup: Bool = false, landmarks: Bool = false) -> String {
        var measures = ""
        if pickup {
            measures += #"<measure number="0" implicit="yes" id="ls-m0">\#(attributes)<note><rest></rest><duration>1</duration><voice>1</voice><type>quarter</type></note></measure>"#
        }
        for n in 1...bars {
            if n == 3, extraBefore3 {
                measures += #"<measure number="99" id="ls-m100">\#(note)</measure>"#
            }
            var inside = n == 1 && !pickup ? attributes : ""
            if landmarks {
                if n == 3 { inside += #"<direction placement="above"><direction-type><rehearsal>A</rehearsal></direction-type></direction>"# }
                if n == 5 { inside += #"<barline location="left"><repeat direction="forward"></repeat></barline>"# }
                if n == 6 { inside += #"<direction><direction-type><segno></segno></direction-type></direction>"# }
                if n == 7 { inside += #"<direction><direction-type><rehearsal>B &amp; C</rehearsal></direction-type></direction><direction><direction-type><coda></coda></direction-type></direction>"# }
            }
            measures += #"<measure number="\#(n)" id="ls-m\#(n)">\#(inside)\#(note)</measure>"#
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="4.0"><part-list><score-part id="P1"><part-name>Flute</part-name></score-part></part-list>
        <part id="P1">\(measures)</part></score-partwise>
        """
    }

    private func layOut(_ xml: String, id: String = UUID().uuidString) async throws -> LaidOutPiece {
        let piece = Piece(id: id, title: "Bars", source: .stored(Data(xml.utf8)))
        return try await ScoreLoader().layOut(piece, request: LayoutRequest(pageSize: CGSize(width: 900, height: 1200), staffHeight: 48))
    }

    private func geometry(_ laidOut: LaidOutPiece, page: Int = 0) -> BarGeometry {
        BarGeometry(page: laidOut.pages[page], numbers: laidOut.pageBars[page], request: laidOut.request)
    }

    @Test func noteStaysOnItsMusicWhenABarIsInsertedBefore() async throws {
        let before = try await layOut(Self.music(bars: 8))
        let a = geometry(before)
        let bar5 = try #require(a.bars.first { $0.number == 5 })
        #expect(bar5.id == "ls-m5")
        let mark = try #require(a.mark(.breath, at: CGPoint(x: bar5.box.midX, y: bar5.box.minY - 10)))
        #expect(mark.barID == "ls-m5")

        let after = try await layOut(Self.music(bars: 8, extraBefore3: true))
        let b = geometry(after)
        let moved = try #require(b.bars.first { $0.id == "ls-m5" })
        // Counted, the bar is now the sixth; the note follows the music, not the count.
        #expect(moved.number == 6)
        #expect(b.boxes(for: mark) == [moved.box])
        #expect(b.boxes(for: mark) != b.boxes(of: 5))
    }

    @Test func olderNotesAreTiedToTheirBarOnce() throws {
        let context = ModelContext(try ModelContainer(for: Score.self, Programme.self, ProgrammeEntry.self, Annotation.self,
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
        let file = try MusicFile.read(Data(Self.music(bars: 8).utf8), fileName: "bars.musicxml")
        let score = Score(file: file, parts: file.parts)
        context.insert(score)
        let store = NotesStore(pieceID: score.id.uuidString, context: context)
        store.add(Mark(bar: 5, kind: .fermata))
        store.add(Mark(bar: 2, barID: "ls-m-gone", kind: .breath))
        let gone = store.tieToBars(idsByCount: [5: "ls-m5", 2: "ls-m2"], known: ["ls-m2", "ls-m5"])
        #expect(gone == 1)
        #expect(score.annotations?.first { $0.bar == 5 }?.barID == "ls-m5")
        // Kept, not deleted.
        #expect(score.annotations?.count == 2)
        #expect(NotesStore(pieceID: score.id.uuidString, context: context).marks.contains { $0.barID == "ls-m5" })
    }

    @Test func barsAreNumberedAsPrinted() async throws {
        let laidOut = try await layOut(Self.music(bars: 8, pickup: true))
        #expect(laidOut.printed["ls-m0"] == 0)
        #expect(laidOut.printed["ls-m8"] == 8)
        #expect(laidOut.printedBars(onPage: 0)?.lowerBound == 0)
        #expect(laidOut.barID(printed: 4) == "ls-m4")
        #expect(laidOut.barID(printed: 40) == nil)
        #expect(laidOut.printedRange == 0...8)
    }

    @Test func goToFindsLettersRepeatsSegnoAndCoda() async throws {
        let xml = Self.music(bars: 8, landmarks: true)
        let found = Landmark.find(in: xml, printed: MusicXMLEdit(xml: xml).barNumbers())
        #expect(found.map(\.kind) == [.rehearsal, .repeatStart, .segno, .coda, .rehearsal])
        #expect(found.first?.text == "A")
        #expect(found.first?.bar == 3)
        #expect(found.last?.text == "B & C")
        let laidOut = try await layOut(xml)
        #expect(laidOut.landmarks == found)
        #expect(laidOut.page(holding: "ls-m7") != nil)
    }

    @Test func aBarIsFoundOnItsPageAfterALayoutChange() async throws {
        let xml = Self.music(bars: 60)
        let small = try await layOut(xml)
        let large = try await ScoreLoader().layOut(Piece(id: "big", title: "Bars", source: .stored(Data(xml.utf8))),
                                                   request: LayoutRequest(pageSize: CGSize(width: 900, height: 1200), staffHeight: 96))
        #expect(large.pages.count > small.pages.count)
        let lastPage = small.pages.count - 1
        let id = try #require(small.firstDrawnID(onPage: lastPage))
        let page = try #require(large.page(holding: id))
        #expect(large.pages[page].measureIDs.contains(id))
    }

    @Test func placesAreKeptPerPiece() {
        ReaderPlaces.forget("test-piece")
        #expect(ReaderPlaces.place(of: "test-piece") == nil)
        ReaderPlaces.keep("ls-m33", for: "test-piece")
        #expect(ReaderPlaces.place(of: "test-piece") == "ls-m33")
        ReaderPlaces.forget("test-piece")
        #expect(ReaderPlaces.place(of: "test-piece") == nil)
    }

    @Test func batteryWarnsOnlyWhenLowAndNotCharging() {
        #expect(ReaderNotices.batteryWarning(level: 0.15, state: .unplugged) == Double(Float(0.15)))
        #expect(ReaderNotices.batteryWarning(level: 0.15, state: .charging) == nil)
        #expect(ReaderNotices.batteryWarning(level: 0.5, state: .unplugged) == nil)
        #expect(ReaderNotices.batteryWarning(level: -1, state: .unknown) == nil)
        var notices = ReaderNotices()
        #expect(notices.isEmpty)
        notices.continuedFrom = 33
        #expect(!notices.isEmpty)
        #expect(notices.spoken.contains("33"))
    }

    @Test func wrongNoteIsAWholeBarMark() {
        #expect(MarkKind.wrongNote.isWholeBar)
        #expect(MarkKind(rawValue: "wrongNote") == .wrongNote)
        #expect(NotesTool.all.firstIndex(of: .mark(.wrongNote)) == NotesTool.all.firstIndex(of: .mark(.watch)).map { $0 + 1 })
    }

    /// Placing a page's notes looks bars up by id and number: 2000 notes on a page of
    /// 40 bars well under a frame.
    @Test func placingNotesIsQuick() throws {
        var geometry = BarGeometry(page: try #require(SVGScene(svg: #"<svg viewBox="0 0 1000 1000"></svg>"#)), firstBar: 1,
                                   request: LayoutRequest(pageSize: CGSize(width: 1000, height: 1000), staffHeight: 40))
        geometry.bars = (1...40).map { .init(number: $0, id: "ls-m\($0)", box: CGRect(x: CGFloat($0 % 4) * 250, y: CGFloat($0 / 4) * 90, width: 250, height: 40)) }
        let marks = (0..<2000).map { Mark(bar: $0 % 80 + 1, barID: "ls-m\($0 % 80 + 1)", kind: .breath) }
        let start = Date()
        let placed = geometry.placed(marks)
        let seconds = Date().timeIntervalSince(start)
        print("SPEED placing 2000 notes: \(String(format: "%.2f", seconds * 1000)) ms")
        #expect(placed.count == 1000)
        #expect(seconds < 0.01)
    }
}
