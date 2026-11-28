import Foundation

/// A key signature as a player names it: "2 flats (B♭ major)", in Dutch
/// "2 mollen (Bes groot)", or with do re mi "2 flats (Si♭ major)".
enum KeyName {
    /// The major key with this signature, by the chosen note names.
    static func major(_ fifths: Int) -> String { NoteNames.current.majorKey(fifths) }

    static func signature(_ fifths: Int) -> String {
        switch fifths {
        case 0: String(localized: "No sharps or flats")
        case 1: String(localized: "1 sharp")
        case -1: String(localized: "1 flat")
        case let n where n > 1: String(localized: "\(n) sharps")
        default: String(localized: "\(-fifths) flats")
        }
    }

    static func name(_ fifths: Int) -> String { "\(signature(fifths)) (\(major(fifths)))" }
}

extension MusicXMLEdit.Clef {
    /// As players name it: in Dutch, by the note the clef shows (sol, fa, do).
    var name: String {
        switch self {
        case .treble: String(localized: "Treble Clef")
        case .bass: String(localized: "Bass Clef")
        case .alto: String(localized: "Alto Clef")
        case .tenor: String(localized: "Tenor Clef")
        }
    }
}

