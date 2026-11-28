import Foundation
import SwiftData

/// A bar the reader marked Wrong Note, for the helper to check and fix.
nonisolated struct FlaggedBar: Identifiable, Hashable, Sendable {
    /// The bar's written id (`ls-m…`), when it can be found.
    var barID: String?
    /// The bar counted from 1 in engraved order, as older notes store it.
    var engravedBar: Int
    /// The bar's number as printed (a pickup bar is 0); nil when the bar isn't in the music.
    var number: Int?

    var id: String { barID ?? "#\(engravedBar)" }
}

/// The Wrong Note marks of a piece as bars: listed in order, counted, cleared.
enum FlaggedBars {
    nonisolated static let kind = MarkKind.wrongNote.rawValue

    // MARK: Pure

    /// The flagged bars, one per bar however many marks it has, in the music's order.
    /// `order` is the shown part's bar ids in engraved order, to place notes made
    /// before bars had ids.
    nonisolated static func bars(flags: [(barID: String?, bar: Int)], barNumbers: [String: Int], order: [String]) -> [FlaggedBar] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var result: [FlaggedBar] = []
        for flag in flags {
            let id = resolved(barID: flag.barID, bar: flag.bar, order: order)
            let bar = FlaggedBar(barID: id, engravedBar: flag.bar, number: id.flatMap { barNumbers[$0] })
            guard seen.insert(bar.id).inserted else { continue }
            result.append(bar)
        }
        return result.sorted { a, b in
            let pa = a.barID.flatMap { position[$0] } ?? (a.engravedBar - 1)
            let pb = b.barID.flatMap { position[$0] } ?? (b.engravedBar - 1)
            return pa != pb ? pa < pb : (a.number ?? a.engravedBar) < (b.number ?? b.engravedBar)
        }
    }

    /// A mark's bar id: its own, else the bar at its engraved count.
    nonisolated static func resolved(barID: String?, bar: Int, order: [String]) -> String? {
        if let barID { return ScoreLoader.writtenID(barID) }
        return order.indices.contains(bar - 1) ? order[bar - 1] : nil
    }

    /// The bar ids of the first part in `xml`, in the order they're written.
    nonisolated static func barOrder(in xml: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"<(?:measure\b[^>]*|/part\s*)>"#) else { return [] }
        var ids: [String] = []
        for match in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let range = Range(match.range, in: xml) else { continue }
            let tag = xml[range]
            if tag.hasPrefix("</part") { break }
            if let id = String(tag).firstMatch(#"\bid="([^"]+)""#) { ids.append(id) }
        }
        return ids
    }

    /// The music's printed numbers and the shown part's order, read once per version.
    nonisolated struct Music: Sendable {
        var barNumbers: [String: Int] = [:]
        var order: [String] = []

        init() {}

        init(xml: String, partIDs: [String]) {
            barNumbers = MusicXMLEdit(xml: xml).barNumbers()
            let shown = partIDs.isEmpty ? xml : PartSplitter.keeping(partIDs: partIDs, in: xml) ?? xml
            order = FlaggedBars.barOrder(in: shown)
        }
    }

    // MARK: The store

    private static func flags(of score: Score) -> [Annotation] {
        guard !score.isDeleted, score.modelContext != nil else { return [] }
        return (score.annotations ?? []).filter { $0.kind == kind }
    }

    /// How many bars of the piece are flagged. Reads only its notes, not its music.
    static func count(for score: Score) -> Int {
        Set(flags(of: score).map { $0.barID.map(ScoreLoader.writtenID) ?? "#\($0.bar)" }).count
    }

    /// Flagged bars for every piece in the library, in one fetch: for a list of pieces,
    /// work this out once when the notes change rather than per piece per redraw.
    static func counts(in context: ModelContext) -> [UUID: Int] {
        let kind = Self.kind
        let found = (try? context.fetch(FetchDescriptor<Annotation>(predicate: #Predicate { $0.kind == kind }))) ?? []
        var bars: [UUID: Set<String>] = [:]
        for annotation in found {
            guard let score = annotation.score, !score.isDeleted else { continue }
            bars[score.id, default: []].insert(annotation.barID.map(ScoreLoader.writtenID) ?? "#\(annotation.bar)")
        }
        return bars.mapValues(\.count)
    }

    /// The piece's flagged bars, in order, numbered as printed.
    static func list(for score: Score, music: Music) -> [FlaggedBar] {
        bars(flags: flags(of: score).map { ($0.barID, $0.bar) }, barNumbers: music.barNumbers, order: music.order)
    }

    /// The piece's other notes (handwriting and marks), to draw on the music beside
    /// the flags.
    static func otherMarks(for score: Score) -> [Mark] {
        guard !score.isDeleted, score.modelContext != nil else { return [] }
        return (score.annotations ?? []).filter { $0.kind != kind }.map(\.mark)
    }

    /// Removes the flags on these bars (by id, or for older notes by engraved count).
    /// The caller saves.
    static func clear(_ ids: Set<String>, in score: Score, order: [String], context: ModelContext) {
        for annotation in flags(of: score) {
            let key = resolved(barID: annotation.barID, bar: annotation.bar, order: order) ?? "#\(annotation.bar)"
            guard ids.contains(key) else { continue }
            score.annotations?.removeAll { $0 === annotation }
            context.delete(annotation)
        }
    }

    /// Removes every flag on the piece. The caller saves.
    static func clearAll(in score: Score, context: ModelContext) {
        for annotation in flags(of: score) {
            score.annotations?.removeAll { $0 === annotation }
            context.delete(annotation)
        }
    }
}

/// A piece's title as people should see it: never a file name a program made up.
nonisolated enum PieceTitle {
    /// True for titles that are really file names ("converted-by-audiveris", "scan_004.pdf").
    static func isFileName(_ title: String) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return true }
        let lower = clean.lowercased()
        if lower.contains("converted-by") || lower.contains("audiveris") { return true }
        if ["untitled", "untitled score", "title"].contains(lower) { return true }
        for ext in [".mxl", ".musicxml", ".xml", ".pdf", ".mscz", ".png", ".jpg", ".jpeg", ".tif", ".tiff"] where lower.hasSuffix(ext) {
            return true
        }
        // One run of lower-case letters and digits joined by "-" or "_", like a file's name.
        let joined = !clean.contains(" ") && (clean.contains("-") || clean.contains("_"))
        return joined && clean == lower
    }

    /// The title to show: "Untitled piece" when the title is a file name.
    static func shown(_ title: String) -> String {
        isFileName(title) ? String(localized: "Untitled piece") : title
    }
}
