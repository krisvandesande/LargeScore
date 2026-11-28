import Foundation

/// How notes are named on screen and to VoiceOver: by letter (C D E) or by syllable
/// (do re mi, fixed do, as players in Belgium, France and southern Europe name them).
/// Kept in UserDefaults under `key`; without a choice, Dutch uses do re mi and other
/// languages letters. Shared by the iPad app and the Converter (macOS 12).
nonisolated enum NoteNames: String, CaseIterable, Identifiable, Sendable {
    case letters, syllables

    var id: String { rawValue }

    static let key = "noteNames"

    static var current: NoteNames {
        UserDefaults.standard.string(forKey: key).flatMap(NoteNames.init) ?? standard
    }

    static var standard: NoteNames { isDutch ? .syllables : .letters }

    static var isDutch: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("nl") == true }

    /// The choice as Settings shows it.
    var title: String {
        switch self {
        case .letters: "C D E"
        case .syllables: "Do Re Mi"
        }
    }

    /// A MusicXML step ("A" to "G") by this naming: "B" or "Si".
    func name(_ step: Character) -> String {
        guard self == .syllables else { return String(step) }
        switch step {
        case "C": return "Do"
        case "D": return "Re"
        case "E": return "Mi"
        case "F": return "Fa"
        case "G": return "Sol"
        case "A": return "La"
        default: return "Si"
        }
    }

    /// With its sign: "B♭", "Si♭", "F♯", "Fa♯".
    func name(_ step: Character, alter: Int) -> String {
        name(step) + (alter > 0 ? "♯" : alter < 0 ? "♭" : "")
    }

    /// In words, as said aloud: "B flat", "Si flat" (in Dutch "Si mol").
    func words(_ step: Character, alter: Int) -> String {
        let name = name(step)
        switch alter {
        case 1: return String(localized: "\(name) sharp")
        case -1: return String(localized: "\(name) flat")
        default: return name
        }
    }

    /// The major key with this many sharps (or flats, below zero): "B♭ major",
    /// "Si♭ major"; in Dutch "Bes groot" with letters, as Dutch players say it,
    /// and "Si♭ groot" with syllables.
    func majorKey(_ fifths: Int) -> String {
        let index = min(max(fifths + 7, 0), 14)
        if self == .letters && Self.isDutch {
            return "\(Self.dutchLetters[index]) groot"
        }
        let (step, alter) = Self.majorKeys[index]
        let tonic = name(step, alter: alter)
        return String(localized: "\(tonic) major")
    }

    /// The major keys from seven flats to seven sharps.
    private static let majorKeys: [(Character, Int)] = [
        ("C", -1), ("G", -1), ("D", -1), ("A", -1), ("E", -1), ("B", -1), ("F", 0),
        ("C", 0), ("G", 0), ("D", 0), ("A", 0), ("E", 0), ("B", 0), ("F", 1), ("C", 1),
    ]
    private static let dutchLetters = ["Ces", "Ges", "Des", "As", "Es", "Bes", "F", "C", "G", "D", "A", "E", "B", "Fis", "Cis"]
}
