import XCTest

/// What an old part (a march book) does to the conversion: the treble clef read as a
/// bass clef, no time signature printed so a wrong one is guessed, barlines missed or
/// read where there are none. Each fix keeps the music as the PDF has it.
nonisolated final class BarFixTests: XCTestCase {
    /// Bass clef where the PDF has treble, 2/2 guessed where the bars hold 2/4: four
    /// bars of eighth, rest (placed on the staff's top line), eighth, rest; the second
    /// bar holds two bars (a barline missed).
    static let piece: String = {
        let rest = "<note><rest><display-step>F</display-step><display-octave>3</display-octave></rest><duration>1</duration><voice>1</voice><type>eighth</type></note>"
        func eighth(_ step: String) -> String {
            "<note><pitch><step>\(step)</step><octave>3</octave></pitch><duration>1</duration><voice>1</voice><type>eighth</type></note>"
        }
        let pattern = eighth("C") + rest + eighth("E") + rest
        var bars = "<measure number=\"1\"><attributes><divisions>2</divisions><time><beats>2</beats><beat-type>2</beat-type></time><clef><sign>F</sign><line>4</line></clef></attributes>" + pattern + "</measure>"
        bars += "<measure number=\"2\">" + pattern + pattern + "</measure>"
        for n in 3...6 { bars += "<measure number=\"\(n)\">" + pattern + "</measure>" }
        bars += "<measure number=\"7\">" + pattern + "</measure>"
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="4.0"><part-list><score-part id="P1"><part-name>Baritone</part-name></score-part></part-list>
        <part id="P1">\(bars)</part></score-partwise>
        """
        return MusicXMLEdit.withIDs(xml)
    }()

    private func ids(_ xml: String, _ element: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "<\(element)\\b[^>]*\\bid=\"([^\"]+)\"")
        return regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).compactMap { Range($0.range(at: 1), in: xml).map { String(xml[$0]) } }
    }

    @MainActor func testRestsKeepTheirPlaceWhenTheClefChanges() throws {
        var edit = MusicXMLEdit(xml: Self.piece)
        try edit.setClef(.treble, fromBar: ids(edit.xml, "measure")[0])
        // The bass clef's fourth line (F3) is the treble clef's fourth line (D5), as the notes move.
        XCTAssertFalse(edit.xml.contains("<display-step>F</display-step><display-octave>3</display-octave>"))
        XCTAssertTrue(edit.xml.contains("<display-step>D</display-step><display-octave>5</display-octave>"))
        XCTAssertTrue(edit.xml.contains("<step>A</step><octave>4</octave>"), "C3 in the bass clef's place is A4 in the treble clef")
    }

    @MainActor func testRestMovedAcrossOctaves() {
        let rest = "<rest><display-step>B</display-step><display-octave>3</display-octave></rest>"
        XCTAssertEqual(MusicXMLEdit.restMoved(rest, by: 1), "<rest><display-step>C</display-step><display-octave>4</display-octave></rest>")
        XCTAssertEqual(MusicXMLEdit.restMoved(rest, by: -8), "<rest><display-step>A</display-step><display-octave>2</display-octave></rest>")
        XCTAssertEqual(MusicXMLEdit.restMoved("<rest></rest>", by: 12), "<rest></rest>", "a rest without a place stays centred")
    }

    @MainActor func testTheTimeMostBarsHoldIsSuggested() throws {
        let survey = MusicXMLEdit(xml: Self.piece).barSurvey()
        XCTAssertEqual(survey.suggestedTime?.beats, 2)
        XCTAssertEqual(survey.suggestedTime?.beatType, 4)
        var edit = MusicXMLEdit(xml: Self.piece)
        try edit.setTime(beats: 2, beatType: 4, bar: ids(edit.xml, "measure")[0])
        XCTAssertNil(edit.barSurvey().suggestedTime, "once set, nothing more to suggest")
        XCTAssertEqual(edit.barsThatDontAddUp(), [ids(edit.xml, "measure")[1]], "only the bar holding two bars is left")
    }

    @MainActor func testSplittingABarWhereABarlineWasMissed() throws {
        var edit = MusicXMLEdit(xml: Self.piece)
        try edit.setTime(beats: 2, beatType: 4, bar: ids(edit.xml, "measure")[0])
        let bars = ids(edit.xml, "measure")
        // Bar 2's fourth note is the last of its first half.
        let noteInBar2 = ids(edit.xml, "note")[4 + 3]
        try edit.splitBar(after: noteInBar2)
        XCTAssertEqual(ids(edit.xml, "measure").count, bars.count + 1)
        XCTAssertTrue(edit.barsThatDontAddUp().isEmpty)
        let numbers = try NSRegularExpression(pattern: #"<measure\b[^>]*\bnumber="(\d+)""#)
            .matches(in: edit.xml, range: NSRange(edit.xml.startIndex..., in: edit.xml))
            .map { Int(edit.xml[Range($0.range(at: 1), in: edit.xml)!])! }
        XCTAssertEqual(numbers, Array(1...8), "the bars after it are numbered on")
        XCTAssertNoThrow(try MusicFile.read(Data(edit.xml.utf8), fileName: "split.musicxml"), "still a file that reads")
    }

    @MainActor func testJoiningBarsWhereABarlineWasReadWrongly() throws {
        var edit = MusicXMLEdit(xml: Self.piece)
        try edit.setTime(beats: 4, beatType: 4, bar: ids(edit.xml, "measure")[0])
        let bars = ids(edit.xml, "measure")
        try edit.joinBar(withNext: bars[2])
        XCTAssertEqual(ids(edit.xml, "measure").count, bars.count - 1)
        XCTAssertFalse(edit.barsThatDontAddUp().contains(bars[2]), "bars 3 and 4 together hold 4/4")
        XCTAssertNoThrow(try MusicFile.read(Data(edit.xml.utf8), fileName: "joined.musicxml"))
    }

    @MainActor func testABarOfTwoVoicesIsNotSplit() throws {
        var edit = MusicXMLEdit(xml: Self.piece)
        let bar3 = ids(edit.xml, "measure")[2]
        let range = try XCTUnwrap(edit.elementRange("measure", id: bar3))
        var bar = String(edit.xml[range])
        bar = bar.replacingOccurrences(of: "</measure>", with: "<backup><duration>4</duration></backup></measure>")
        edit.xml.replaceSubrange(range, with: bar)
        let firstNote = try XCTUnwrap(ids(String(edit.xml[edit.elementRange("measure", id: bar3)!]), "note").first)
        XCTAssertThrowsError(try edit.splitBar(after: firstNote))
    }

    /// An old print's quarter rests are often not recognised, so many bars come out
    /// short; the time is still the longest length many bars share. These are piece
    /// 57's bar lengths as converted (in quarters), read against a guessed 2/2.
    @MainActor func testTheTimeIsFoundWhenRestsAreMissing() {
        let quarters: [Double] = [5.5, 2, 1, 1.5, 2, 1, 1, 1.5, 2.5, 2, 1, 4, 2, 1, 2, 1, 1.5, 1, 2.5, 2, 2.5, 2, 1, 2, 1.5, 2,
                                  2.5, 1, 1.5, 1, 1, 2, 1, 1.5, 1, 1, 2, 2, 0.5, 1.25]
        var survey = MusicXMLEdit.BarSurvey()
        survey.lengths = quarters.map { (quarters: $0, beats: 2, beatType: 2) }
        XCTAssertEqual(survey.suggestedTime?.beats, 2)
        XCTAssertEqual(survey.suggestedTime?.beatType, 4)
        // Bars of a piece in 4/4 that is right, a few short: nothing to suggest.
        survey.lengths = (Array(repeating: 4.0, count: 20) + [3, 2, 3.5]).map { (quarters: $0, beats: 4, beatType: 4) }
        XCTAssertNil(survey.suggestedTime)
    }

    @MainActor func testFillingAShortBarWithRests() throws {
        var edit = MusicXMLEdit(xml: Self.piece)
        try edit.setTime(beats: 3, beatType: 4, bar: ids(edit.xml, "measure")[0])
        let bar3 = ids(edit.xml, "measure")[2]
        let survey = edit.barSurvey()
        XCTAssertTrue(survey.short.contains(bar3))
        XCTAssertFalse(survey.short.contains(ids(edit.xml, "measure")[1]), "bar 2 holds too much, not too little")
        let notesBefore = ids(edit.xml, "note").count
        try edit.fillBar(bar3)
        XCTAssertEqual(ids(edit.xml, "note").count, notesBefore + 1, "one quarter rest")
        XCTAssertFalse(edit.barsThatDontAddUp().contains(bar3))
        XCTAssertEqual(Set(ids(edit.xml, "note")).count, ids(edit.xml, "note").count, "every id still unique")
        XCTAssertThrowsError(try edit.fillBar(bar3), "a full bar has nothing to fill")
    }

    /// A line read in the treble clef under the bass clef written for the line before:
    /// found, set with its pitches kept, and not moved by a clef change from the start.
    @MainActor func testALineReadInAnotherClef() throws {
        func bar(_ n: Int, _ octave: Int, newLine: Bool = false, attributes: String = "") -> String {
            let note = "<note><pitch><step>G</step><octave>\(octave)</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>"
            let print = newLine ? "<print new-system=\"yes\"></print>" : ""
            return "<measure number=\"\(n)\">\(print)\(attributes)" + String(repeating: note, count: 2) + "</measure>"
        }
        let head = "<attributes><divisions>1</divisions><time><beats>2</beats><beat-type>4</beat-type></time><clef><sign>F</sign><line>4</line></clef></attributes>"
        // Line one in the bass clef (G2, on the staff), line two read in the treble clef (G4).
        let bars = bar(1, 2, attributes: head) + bar(2, 2) + bar(3, 4, newLine: true) + bar(4, 4) + bar(5, 2, newLine: true) + bar(6, 2)
        let xml = MusicXMLEdit.withIDs("""
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="4.0"><part-list><score-part id="P1"><part-name>Baritone</part-name></score-part></part-list>
        <part id="P1">\(bars)</part></score-partwise>
        """)
        var edit = MusicXMLEdit(xml: xml)
        let lines = edit.linesInTheWrongClef()
        let barIDs = ids(edit.xml, "measure")
        XCTAssertEqual(lines.map(\.bar), [barIDs[2]])
        XCTAssertEqual(lines.first?.lastBar, barIDs[3])
        XCTAssertEqual(lines.first?.fits, .treble)
        try edit.setLineClef(try XCTUnwrap(lines.first))
        XCTAssertTrue(edit.linesInTheWrongClef().isEmpty)
        XCTAssertEqual(edit.clef(atBar: barIDs[2]), .treble)
        XCTAssertEqual(edit.clef(atBar: barIDs[4]), .bass, "the clef after the line is as it was")
        XCTAssertEqual(edit.xml.components(separatedBy: "<octave>4</octave>").count - 1, 4, "the line's notes kept their pitches")

        // Set from the start before the line was fixed, the clef change stops at it.
        var other = MusicXMLEdit(xml: xml)
        try other.setClef(.treble, fromBar: barIDs[0])
        XCTAssertEqual(other.xml.components(separatedBy: "<octave>4</octave>").count - 1, 4 + 4,
                       "line one moved up to the treble clef's place, line two left as read")
    }
}
