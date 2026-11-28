import Testing
import Foundation
import SwiftData
@testable import LargeScore

/// Bars the reader marked Wrong Note: listed, counted and cleared for the helper, and
/// the Fix Notes selection read once rather than per redraw.
@MainActor
struct FlaggedBarsTests {
    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Score.self, Programme.self, ProgrammeEntry.self, Annotation.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
    }

    private func score(in context: ModelContext, xml: String = MusicXMLEdit.withIDs(FixNotesTests.piece)) throws -> Score {
        let file = try MusicFile.read(Data(xml.utf8), fileName: "flags.musicxml")
        let score = Score(file: file, parts: Array(file.parts.prefix(1)))
        context.insert(score)
        return score
    }

    private func flag(_ score: Score, bar: Int, id: String?, kind: MarkKind = .wrongNote) {
        let annotation = Annotation(mark: Mark(bar: bar, barID: id, kind: kind))
        annotation.score = score
        score.annotations = (score.annotations ?? []) + [annotation]
    }

    @Test func oneEntryPerBarInTheMusicsOrder() {
        let order = ["ls-m1", "ls-m2", "ls-m3"]
        let numbers = ["ls-m1": 0, "ls-m2": 1, "ls-m3": 2]
        let bars = FlaggedBars.bars(flags: [("ls-m3", 3), ("ls-m1", 1), ("ls-m3-rend2", 3), (nil, 2)],
                                    barNumbers: numbers, order: order)
        #expect(bars.map(\.barID) == ["ls-m1", "ls-m2", "ls-m3"])
        // Printed numbers: a pickup bar is bar 0.
        #expect(bars.map(\.number) == [0, 1, 2])
    }

    @Test func aBarNoLongerInTheMusicKeepsItsFlagWithoutANumber() {
        let bars = FlaggedBars.bars(flags: [("ls-m9", 9), (nil, 12)], barNumbers: ["ls-m1": 1], order: ["ls-m1"])
        #expect(bars.count == 2)
        #expect(bars.allSatisfy { $0.number == nil })
        #expect(bars.map(\.id) == ["ls-m9", "#12"])
    }

    @Test func barOrderReadsOnlyTheFirstPart() {
        let xml = #"<part-list><score-part id="P1"/></part-list><part id="P1"><measure id="a" number="1"></measure><measure id="b" number="2"></measure></part><part id="P2"><measure id="c" number="1"></measure></part>"#
        #expect(FlaggedBars.barOrder(in: xml) == ["a", "b"])
    }

    @Test func countsAndClearsFlags() throws {
        let context = try context()
        let piece = try score(in: context)
        flag(piece, bar: 1, id: "ls-m1")
        flag(piece, bar: 1, id: "ls-m1")
        flag(piece, bar: 2, id: nil)
        flag(piece, bar: 2, id: "ls-m2", kind: .circle)
        try context.save()
        #expect(FlaggedBars.count(for: piece) == 2)
        #expect(FlaggedBars.counts(in: context) == [piece.id: 2])

        let music = FlaggedBars.Music(xml: String(decoding: piece.musicXML!, as: UTF8.self), partIDs: piece.partIDs)
        let list = FlaggedBars.list(for: piece, music: music)
        #expect(list.map(\.number) == [1, 2])
        #expect(list.map(\.barID) == ["ls-m1", "ls-m2"])

        // An older note without an id is cleared through its bar's place in the music.
        FlaggedBars.clear(["ls-m2"], in: piece, order: music.order, context: context)
        try context.save()
        #expect(FlaggedBars.count(for: piece) == 1)
        // Other notes stay.
        #expect(FlaggedBars.otherMarks(for: piece).map(\.kind) == [.circle])

        FlaggedBars.clearAll(in: piece, context: context)
        try context.save()
        #expect(FlaggedBars.count(for: piece) == 0)
        #expect(FlaggedBars.counts(in: context).isEmpty)
    }

    @Test func titlesThatAreFileNamesAreNotShown() {
        #expect(PieceTitle.isFileName("converted-by-audiveris"))
        #expect(PieceTitle.isFileName("scan_004.pdf"))
        #expect(PieceTitle.isFileName(""))
        #expect(PieceTitle.isFileName("untitled score"))
        #expect(!PieceTitle.isFileName("The Entertainer"))
        #expect(!PieceTitle.isFileName("Jesu, Joy of Man's Desiring"))
        #expect(!PieceTitle.isFileName("Ave Maria"))
        #expect(PieceTitle.shown("Ave Maria") == "Ave Maria")
    }

    // MARK: Fix Notes

    @Test func onlyChangedBarsCountAsFixed() {
        let session = FixSession(xml: FixNotesTests.piece)
        #expect(session.changedBars(among: ["ls-m1", "ls-m2"]).isEmpty)
        session.selectedNote = "ls-n4"
        session.apply(.step(1))
        #expect(session.changedBars(among: ["ls-m1", "ls-m2", "ls-m9"]) == ["ls-m2"])
        // Undone, the bar is as it was again.
        session.undo()
        #expect(session.changedBars(among: ["ls-m2"]).isEmpty)
    }

    @Test func theSelectionIsReadOnceAndKeptUpToDate() {
        let rests = FixNotesTests.piece.replacingOccurrences(
            of: "<note><pitch><step>C</step><octave>5</octave></pitch><duration>4</duration><voice>1</voice><type>whole</type></note>",
            with: "<direction><direction-type><words>Lento</words></direction-type></direction><note><rest measure=\"yes\"></rest><duration>4</duration><voice>1</voice></note>")
        let session = FixSession(xml: rests)
        session.selectedBar = "ls-m2"
        #expect(session.selectedBarIsRest)
        #expect(session.selectedRestBars == 1)
        #expect(session.selectedWords.map(\.text) == ["Lento"])
        session.setRestBars(4)
        #expect(session.selectedRestBars == 4)
        session.selectedBar = "ls-m1"
        #expect(!session.selectedBarIsRest)
        #expect(session.selectedWords.isEmpty)
        session.selectedNote = "ls-n3"
        #expect(session.selectedLength == .half)
        #expect(session.selectedSummary != nil)
        session.selectedNote = nil
        #expect(session.selectedSummary == nil)
    }

    @Test func fixNotesNumbersBarsAsPrinted() {
        let pickup = FixNotesTests.piece.replacingOccurrences(of: #"<measure number="1">"#, with: #"<measure number="0" implicit="yes">"#)
        let session = FixSession(xml: pickup)
        #expect(session.barNumbers["ls-m1"] == 0)
        #expect(session.barNumbers["ls-m2"] == 1)
    }
}
