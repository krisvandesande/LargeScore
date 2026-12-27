import Foundation
import Testing
@testable import LargeScore

/// Real titles from the first player's folder of parts.
struct PartGroupingTests {
    @Test(arguments: [
        ("Alexander_s Ragtime Band-Trombone_2", "Alexander's Ragtime Band", 2),
        ("Besame Mucho-(Trombone_1_Bb)", "Besame Mucho", 1),
        ("Besame Mucho-(Trombone_2Bb)", "Besame Mucho", 2),
        ("Final -countdown-(Trbn2_Bariton)", "Final -countdown", 2),
        ("English style-Trombone-Bariton_II", "English style", 2),
        ("Alaaf 1- (Trombone 1 in Bb)", "Alaaf 1", 1),
        ("Alaaf 1-(Trombone 2 in Bb)", "Alaaf 1", 2),
        ("Als de nacht verdwijnt (verkorte versie)-Trombone_Bb_(Trb._2)", "Als de nacht verdwijnt (verkorte versie)", 2),
        ("Ameezing Medley 4 Trombone in Bb 2(1)", "Ameezing Medley 4", 2),
        ("Funiculi Funicula-(Tbn.1-Barit.)", "Funiculi Funicula", 1),
        ("Carnaval de Paris-(Trbn2)", "Carnaval de Paris", 2),
        ("Cherie-(Trbn)", "Cherie", nil),
        ("Feest vieren 1-(Trbn)", "Feest vieren 1", nil),
        ("64 Gloria", "64 Gloria", nil),
        ("Böhmische Mädchen", "Böhmische Mädchen", nil),
        ("CHINDLER_S KIST- (Tromboon-Trompet)", "CHINDLER'S KIST", nil),
    ] as [(String, String, Int?)])
    func parses(title: String, name: String, part: Int?) {
        let parsed = PartGrouping.parse(title)
        #expect(parsed.name == name)
        #expect(parsed.part == part)
    }

    @Test func keysStayApart() {
        #expect(PartGrouping.parse("Ameezing Medley 4 Trombone in C 1").key == "c")
        #expect(PartGrouping.parse("Ameezing Medley 4 Trombone in Bb 1").key == "bb")
    }

    /// Every part under its own letter, the parts of a piece together, the player's first.
    @Test func partsStandTogetherUnderTheirLetter() {
        let titles = ["Copacabana-(Trombone 2)", "Cherie-(Trbn)", "Copacabana-(Trombone 1)",
                      "Borsicka-Polka-Trombone", "Copacabana-(Trombone 3)", "Alaaf 1-(Trombone 2 in Bb)",
                      "49. Reiter-Marsch", "64 Gloria", "25 OR 6 TO 4", "1812"]
        let ids = titles.map { _ in UUID() }
        let items = zip(ids, titles).map { (id: $0, title: $1, composer: String?.none) }
        let grouping = LibraryGrouping(items, myPart: 2, sort: .title)
        // Numbers in front are passed over; a title with no letter goes under #, last.
        #expect(grouping.sections.map(\.key) == ["A", "B", "C", "G", "O", "R", "#"])
        let names = { (key: String) in grouping.sections.first { $0.key == key }!.rows.map { titles[ids.firstIndex(of: $0.id)!] } }
        #expect(names("C") == ["Cherie-(Trbn)", "Copacabana-(Trombone 2)", "Copacabana-(Trombone 1)", "Copacabana-(Trombone 3)"])
        #expect(names("R") == ["49. Reiter-Marsch"])
        // A part that isn't the player's still has its letter.
        #expect(names("A") == ["Alaaf 1-(Trombone 2 in Bb)"])
    }

    /// The letter strip, as in Apple Music: every letter shown, an empty one goes on to
    /// the next letter with pieces, past the end back to the last.
    @Test func letterIndexJumpsToTheNearestLetterWithPieces() {
        let have = ["B", "D", "M", "#"]
        #expect(LetterIndex.all.count == 27)
        #expect(LetterIndex.target(for: "A", available: have) == "B")
        #expect(LetterIndex.target(for: "D", available: have) == "D")
        #expect(LetterIndex.target(for: "E", available: have) == "M")
        #expect(LetterIndex.all.last == "#")
        #expect(LetterIndex.target(for: "Z", available: have) == "#")
        #expect(LetterIndex.target(for: "#", available: ["B"]) == "B")
        #expect(LetterIndex.target(for: "Z", available: ["B", "D"]) == "D")
        #expect(LetterIndex.target(for: "A", available: []) == nil)
    }
}
