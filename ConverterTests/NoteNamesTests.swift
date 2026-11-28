import XCTest

/// Letters or do re mi: notes, keys and instruments are named the way the player
/// chose in Settings, on the Mac and the iPad alike.
nonisolated final class NoteNamesTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: NoteNames.key)
        super.tearDown()
    }

    func testLetters() {
        let names = NoteNames.letters
        XCTAssertEqual(names.name("B", alter: -1), "B♭")
        XCTAssertEqual(names.words("F", alter: 1), "F sharp")
        XCTAssertEqual(names.majorKey(-2), "B♭ major")
        XCTAssertEqual(names.majorKey(7), "C♯ major")
    }

    func testSyllables() {
        let names = NoteNames.syllables
        XCTAssertEqual(["C", "D", "E", "F", "G", "A", "B"].map { names.name(Character($0)) },
                       ["Do", "Re", "Mi", "Fa", "Sol", "La", "Si"])
        XCTAssertEqual(names.name("B", alter: -1), "Si♭")
        XCTAssertEqual(names.words("B", alter: -1), "Si flat")
        XCTAssertEqual(names.majorKey(-3), "Mi♭ major")
        XCTAssertEqual(names.majorKey(1), "Sol major")
    }

    /// The setting reaches the inspector's note summary, the key menus and the
    /// transpose sheet's instruments.
    @MainActor func testTheSettingIsUsed() {
        UserDefaults.standard.set(NoteNames.syllables.rawValue, forKey: NoteNames.key)
        XCTAssertEqual(KeyName.name(-1), "1 flat (Fa major)")
        XCTAssertEqual(WrittenFor.bFlat.name, "Si♭ (clarinet, trumpet, tenor sax, baritone)")
        XCTAssertEqual(WrittenFor.eFlat.name, "Mi♭ (alto and baritone sax, Mi♭ horn)")
        let note = #"<note><pitch><step>B</step><alter>-1</alter><octave>4</octave></pitch><type>quarter</type></note>"#
        XCTAssertEqual(FixModel.summary(of: note), "Si flat, Quarter")
        UserDefaults.standard.set(NoteNames.letters.rawValue, forKey: NoteNames.key)
        XCTAssertEqual(FixModel.summary(of: note), "B flat, Quarter")
        XCTAssertEqual(WrittenFor.f.name, "F (horn)")
    }
}
