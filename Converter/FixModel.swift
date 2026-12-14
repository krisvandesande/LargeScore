import Foundation

/// Fixes being made to one converted piece: the iPad's Fix Notes (`FixSession`) for
/// macOS 12, where Observation isn't available. The edits themselves are the shared
/// `MusicXMLEdit`; keep the two in step when one gains a change.
@MainActor
final class FixModel: ObservableObject {
    @Published private(set) var edit: MusicXMLEdit
    @Published private(set) var version = Date()
    @Published private(set) var wrongBars: [String] = []
    /// Lines whose notes were read in another clef than the one written.
    @Published private(set) var linesInWrongClef: [MusicXMLEdit.LineInWrongClef] = []
    /// Of the wrong bars, those that hold too little: rests the conversion missed.
    @Published private(set) var shortBars: Set<String> = []
    @Published private(set) var barNumbers: [String: Int] = [:]
    @Published var selectedNote: String? { didSet { if selectedNote != oldValue { readSelection() } } }
    @Published var selectedBar: String? { didSet { if selectedBar != oldValue { readBar() } } }
    @Published private(set) var selectedXML: String?
    @Published var problem: String?
    private var undoStack: [String] = []
    /// Changes since the music was last saved.
    @Published private(set) var unsaved = false
    static let undoLimit = 100

    init(xml: String) {
        // Items passed with Looks Right are kept in the saved music, outside the edits.
        passed = Self.passed(in: xml)
        edit = MusicXMLEdit(xml: MusicXMLEdit.withIDs(Self.removingPassed(xml)))
        readMusic()
    }

    /// The music as it is kept between launches: with the items passed with Looks Right.
    var savedXML: String { Self.settingPassed(edit.xml, passed) }

    var xml: String { edit.xml }
    var canUndo: Bool { !undoStack.isEmpty }

    // MARK: Checking, one thing at a time

    /// Something to check against the PDF: what Audiveris often gets wrong.
    nonisolated enum CheckItem: Hashable, Sendable {
        case key, time
        /// A line read in another clef than the one written (its first bar).
        case line(String)
        case bar(String)
    }

    /// Items passed with Looks Right; saved with the music (`savedXML`), so they
    /// don't come back when the piece is opened again.
    @Published private(set) var passed: Set<CheckItem> = [] { didSet { readChecks() } }
    /// A bar the music pane should scroll to.
    @Published var revealBar: String?
    /// Whether the bar asked for goes to the middle (the proofreader), or is only
    /// brought into view (moving from note to note with the keyboard).
    private(set) var revealCentred = true

    /// What is left to check, in reading order: the key, the time, then each bar that
    /// doesn't add up. A fixed item drops off by itself. Worked out when the music
    /// or what was passed changes, never while drawing.
    @Published private(set) var checkItems: [CheckItem] = []

    private func readChecks() {
        var items: [CheckItem] = []
        if keyMissing { items.append(.key) }
        if timeMissing || suggestedTime != nil { items.append(.time) }
        items += linesInWrongClef.map { CheckItem.line($0.bar) }
        items += wrongBars.map(CheckItem.bar)
        let left = items.filter { !passed.contains($0) }
        if left != checkItems { checkItems = left }
    }

    /// The bar an item is about: the first bar for the key and time.
    func bar(of item: CheckItem) -> String? {
        if case .bar(let id) = item { return id }
        if case .line(let id) = item { return id }
        return firstBar
    }

    /// Shows an item: its bar selected and scrolled to.
    func show(_ item: CheckItem) {
        guard let bar = bar(of: item) else { return }
        if selectedBar != bar { selectedNote = nil }
        selectedBar = bar
        revealCentred = true
        revealBar = bar
    }

    func pass(_ item: CheckItem) {
        passed.insert(item)
    }

    func markSaved() { unsaved = false }

    func apply(_ change: MusicXMLEdit.NoteChange) {
        guard let id = selectedNote else { return }
        perform(problem: change == .toggleTie ? String(localized: "This note has no next note to tie to.") : String(localized: "This note can't be changed that way.")) {
            try $0.edit(note: id, change)
        }
    }

    func add(_ addition: MusicXMLEdit.BarAddition) {
        guard let id = selectedBar else { return }
        perform(problem: String(localized: "This bar has no note to put a fermata on.")) { try $0.add(addition, toBar: id) }
    }

    func deleteNote() {
        guard let id = selectedNote else { return }
        perform(problem: String(localized: "This note can't be changed that way.")) { try $0.delete(note: id) }
    }

    /// Ends the bar after the selected note: for a barline the PDF has and the
    /// conversion missed.
    func splitBar() {
        guard let id = selectedNote else { return }
        perform(problem: String(localized: "This bar can't be split here: it has more than one voice, or no note after this one.")) { try $0.splitBar(after: id) }
    }

    /// Joins the selected bar with the next: for a barline the conversion read where
    /// the PDF has none.
    func joinBar() {
        guard let bar = selectedBar else { return }
        perform(problem: String(localized: "These bars can't be joined: one has more than one voice, or a repeat sign between them.")) { try $0.joinBar(withNext: bar) }
    }

    /// Writes the clef a line was read in at its start, keeping its notes.
    func setLineClef(_ bar: String) {
        guard let line = linesInWrongClef.first(where: { $0.bar == bar }) else { return }
        perform(problem: String(localized: "The clef couldn't be set here.")) { try $0.setLineClef(line) }
    }

    /// Adds rests at the end of a bar that holds too little.
    func fillBar(_ id: String? = nil) {
        guard let bar = id ?? selectedBar else { return }
        perform(problem: String(localized: "This bar can't be filled with rests: it has more than one voice.")) { try $0.fillBar(bar) }
    }

    /// Sets the time most bars hold for the whole piece, taking out any other time the
    /// conversion guessed further on.
    func setSuggestedTime() {
        guard let time = suggestedTime else { return }
        setTimeThroughout(beats: time.beats, beatType: time.beatType)
    }

    /// One time signature for the whole piece (the proofreader's time item).
    func setTimeThroughout(beats: Int, beatType: Int) {
        guard let first = firstBar else { return }
        perform(problem: String(localized: "This bar can't be changed that way.")) { try $0.setTimeThroughout(beats: beats, beatType: beatType, firstBar: first) }
    }

    func addNote() {
        var added: String?
        if let id = selectedNote {
            perform(problem: String(localized: "This note can't be changed that way.")) { added = try $0.addNote(after: id) }
        } else if let bar = selectedBar {
            perform(problem: String(localized: "This note can't be changed that way.")) { added = try $0.addNote(toBar: bar) }
        }
        if let added { selectedNote = added }
    }

    @Published private(set) var selectedWords: [MusicXMLEdit.Words] = []

    func setWords(at index: Int, to text: String) {
        guard let bar = selectedBar else { return }
        perform(problem: String(localized: "These words can't be changed.")) { try $0.setWords(inBar: bar, at: index, to: text) }
    }

    func addDynamic(_ mark: String) {
        guard let bar = selectedBar else { return }
        let note = selectedNote
        perform(problem: String(localized: "This bar can't be changed that way.")) { try $0.addDynamic(mark, bar: bar, at: note) }
    }

    func setTime(beats: Int, beatType: Int) {
        guard let bar = selectedBar else { return }
        perform(problem: String(localized: "This bar can't be changed that way.")) { try $0.setTime(beats: beats, beatType: beatType, bar: bar) }
    }

    /// The time signature at the selected bar, written "3/4".
    @Published private(set) var currentTime = ""

    /// The selected note's sharp, flat or natural, as it sounds.
    var selectedAccidental: MusicXMLEdit.Accidental? {
        guard let note = selectedXML, !note.contains("<rest") else { return nil }
        switch note.firstMatch(#"<alter>(-?\d+)</alter>"#).flatMap(Int.init) ?? 0 {
        case 1: return .sharp
        case -1: return .flat
        default: return .natural
        }
    }

    /// No key signature was read: about a quarter of Audiveris's conversions, and
    /// the notes then lack the key's sharps or flats until it is set.
    @Published private(set) var keyMissing = false
    /// No time signature was read.
    @Published private(set) var timeMissing = false
    /// The time most bars hold when it isn't the one written: no time signature is
    /// printed on many old parts, and the conversion then guesses one.
    @Published private(set) var suggestedTime: (beats: Int, beatType: Int)?

    /// The key at the selected bar, or at the start when no bar is selected.
    @Published private(set) var currentKey = 0

    /// Sets the key from the selected bar on (from the start when none is selected),
    /// spelling the notes by it: for music Audiveris read with the wrong key or none.
    func setKey(_ fifths: Int, fromStart: Bool = false) {
        let bar = fromStart ? nil : selectedBar
        guard let id = bar ?? firstBar else { return }
        perform(problem: String(localized: "The key couldn't be set here.")) { try $0.setKey(fifths, fromBar: id) }
    }

    /// The clef at the selected bar, or at the start.
    @Published private(set) var currentClef = MusicXMLEdit.Clef.treble
    /// The clef the piece starts in.
    @Published private(set) var firstClef = MusicXMLEdit.Clef.treble

    /// The first bar of the music.
    @Published private(set) var firstBar: String?

    /// Sets the clef from the selected bar (or the start), the notes staying on their lines.
    func setClef(_ clef: MusicXMLEdit.Clef, fromStart: Bool = false) {
        guard let id = (fromStart ? nil : selectedBar) ?? firstBar else { return }
        perform(problem: String(localized: "The clef couldn't be set here.")) { try $0.setClef(clef, fromBar: id) }
    }

    /// Transpose as one change (one Undo): the key it's in set first if it was read
    /// wrongly, then moved for the other instrument, then on to the chosen key.
    func transpose(nowKey: Int, transposition: Transposition, toKey: Int) {
        let first = firstBar
        perform(problem: String(localized: "The music couldn't be transposed.")) { edit in
            if nowKey != edit.firstKey, let first { try edit.setKey(nowKey, fromBar: first) }
            if !transposition.isNothing { edit.transpose(for: transposition) }
            let reached = edit.firstKey
            if toKey != reached {
                edit.transpose(toKey: toKey, up: MusicXMLEdit.nearerIsUp(from: reached, to: toKey))
            }
        }
    }

    /// Rewrites the part for another instrument: interval, key and clef.
    func transpose(for transposition: Transposition) {
        perform(problem: String(localized: "The music couldn't be transposed.")) { $0.transpose(for: transposition) }
    }

    /// Moves all the music to another key.
    func transpose(toKey fifths: Int, up: Bool) {
        perform(problem: String(localized: "The music couldn't be transposed.")) { $0.transpose(toKey: fifths, up: up) }
    }

    @Published private(set) var selectedBarIsRest = false
    @Published private(set) var selectedRestBars = 1

    func setRestBars(_ count: Int) {
        guard let bar = selectedBar else { return }
        perform(problem: String(localized: "Only a bar of rests can become a rest of several bars.")) { try $0.setRestBars(count, bar: bar) }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        edit = MusicXMLEdit(xml: last)
        changed()
    }

    /// The last change gave music the engraver can't read: it is taken back.
    func rejectLastChange() {
        guard let last = undoStack.popLast() else { return }
        edit = MusicXMLEdit(xml: last)
        changed()
        problem = String(localized: "That change couldn't be shown, so it was undone.")
    }

    private func perform(problem message: String, _ body: (inout MusicXMLEdit) throws -> Void) {
        var copy = edit
        do {
            try body(&copy)
            guard copy.xml != edit.xml else { problem = nil; return }
            undoStack.append(edit.xml)
            if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
            edit = copy
            problem = nil
            changed()
        } catch {
            problem = message
        }
    }

    private func changed() {
        version = Date()
        unsaved = true
        readMusic()
    }

    /// Everything the views show that comes from the whole music, worked out once
    /// per change: what to check, the first bar and clef, and the order of the notes.
    private func readMusic() {
        let survey = edit.barSurvey()
        wrongBars = survey.wrong
        shortBars = survey.short
        let lines = edit.linesInTheWrongClef()
        if lines != linesInWrongClef { linesInWrongClef = lines }
        let suggestion = survey.suggestedTime
        if suggestion?.beats != suggestedTime?.beats || suggestion?.beatType != suggestedTime?.beatType { suggestedTime = suggestion }
        barNumbers = edit.barNumbers()
        keyMissing = !edit.xml.contains("<fifths>")
        timeMissing = !edit.firstBarHasTime
        order = Self.order(of: edit.xml)
        contexts = Self.contexts(of: edit.xml)
        firstBar = order.bars.first
        firstClef = firstBar.flatMap { contexts[$0]?.clef } ?? .treble
        readChecks()
        if let note = selectedNote, order.barOfNote[note] == nil { selectedNote = nil }
        if let bar = selectedBar, order.barIndex[bar] == nil { selectedBar = nil }
        readSelection()
        readBar()
    }

    private func readSelection() {
        guard let id = selectedNote, let range = edit.elementRange("note", id: id) else { selectedXML = nil; return }
        selectedXML = String(edit.xml[range])
    }

    /// What the inspector shows of the selected bar (or the start).
    private func readBar() {
        currentClef = (selectedBar ?? firstBar).flatMap { contexts[$0]?.clef } ?? .treble
        currentKey = selectedBar.flatMap { contexts[$0]?.fifths } ?? edit.firstKey
        guard let bar = selectedBar, let range = edit.elementRange("measure", id: bar) else {
            selectedWords = []; selectedBarIsRest = false; selectedRestBars = 1; currentTime = ""
            return
        }
        let xml = String(edit.xml[range])
        selectedWords = edit.words(inBar: bar)
        selectedBarIsRest = xml.count(of: #"<note[\s>]"#) == xml.count(of: #"<rest[\s>/]"#)
        selectedRestBars = xml.firstMatch(#"<multiple-rest\b[^>]*>(\d+)</multiple-rest>"#).flatMap(Int.init) ?? 1
        let context = contexts[bar] ?? BarContext()
        currentTime = "\(context.beats)/\(context.beatType)"
    }

    /// The key, time and clef in force at the start of each bar (before its first
    /// note), as `MusicXMLEdit`'s `key(atBar:)`, `time(atBar:)` and `clef(atBar:)`
    /// give them, for every bar in one pass: asked bar by bar they took a tenth of a
    /// second on a long part each time a bar was chosen.
    nonisolated struct BarContext: Equatable, Sendable {
        var fifths = 0
        var beats = 4
        var beatType = 4
        var clef = MusicXMLEdit.Clef.treble
    }

    private var contexts: [String: BarContext] = [:]

    /// The time signature in force at a bar, from the pass over the music.
    func time(atBar id: String) -> (beats: Int, beatType: Int) {
        let context = contexts[id] ?? BarContext()
        return (context.beats, context.beatType)
    }

    private nonisolated static let contextPattern = try! NSRegularExpression(pattern:
        #"<part[\s>]|<measure\b[^>]*\bid="([^"]+)"|<note[\s>]|<fifths>\s*(-?\d+)\s*</fifths>|<beats>\s*(\d+)\s*</beats>|<beat-type>\s*(\d+)\s*</beat-type>|<clef(\s[^>]*)?>([\s\S]*?)</clef>"#)

    static func contexts(of xml: String) -> [String: BarContext] {
        var result: [String: BarContext] = [:]
        var current = BarContext()
        var pending: String?
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            Range(match.range(at: index), in: xml).map { String(xml[$0]) }
        }
        func settle() {
            if let bar = pending { result[bar] = current }
            pending = nil
        }
        for match in contextPattern.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let whole = Range(match.range, in: xml) else { continue }
            let token = xml[whole]
            if token.hasPrefix("<part") && !token.hasPrefix("<part-") {
                settle()
                current = BarContext()
            } else if let bar = group(match, 1) {
                settle()
                pending = bar
            } else if token.hasPrefix("<note") {
                settle()
            } else if let fifths = group(match, 2).flatMap(Int.init) {
                current.fifths = fifths
            } else if let beats = group(match, 3).flatMap(Int.init), beats > 0 {
                current.beats = beats
            } else if let type = group(match, 4).flatMap(Int.init), type > 0 {
                current.beatType = type
            } else if let body = group(match, 6) {
                // The first staff's clef: no number, or number 1.
                let number = group(match, 5)?.firstMatch(#"number="(\d+)""#).flatMap(Int.init) ?? 1
                guard number == 1, let sign = body.firstMatch(#"<sign>\s*([A-Z]+)\s*</sign>"#) else { continue }
                current.clef = MusicXMLEdit.Clef(sign: sign, line: body.firstMatch(#"<line>\s*(\d)\s*</line>"#).flatMap(Int.init)) ?? current.clef
            }
        }
        settle()
        return result
    }

    // MARK: The selected note

    var selectedIsRest: Bool { selectedXML?.contains("<rest") ?? false }
    var selectedHasDot: Bool { selectedXML?.contains("<dot>") ?? false }
    var selectedIsTied: Bool { selectedXML?.contains(#"<tie type="start">"#) ?? false }
    var selectedLength: MusicXMLEdit.Length? {
        selectedXML?.firstMatch(#"<type>([^<]*)</type>"#).flatMap(MusicXMLEdit.Length.init)
    }

    /// The selected note as a musician would say it ("B flat, quarter"), or "Rest, half".
    var selectedSummary: String? { selectedXML.flatMap { Self.summary(of: $0) } }

    /// What the selected note would become with a change, said as `selectedSummary`
    /// says it: shown while a note is dragged, before the change is made.
    func preview(_ change: MusicXMLEdit.NoteChange) -> String? {
        guard let id = selectedNote else { return nil }
        var copy = edit
        guard (try? copy.edit(note: id, change)) != nil, let range = copy.elementRange("note", id: id) else { return nil }
        return Self.summary(of: String(copy.xml[range]))
    }

    static func summary(of note: String) -> String? {
        let length = note.firstMatch(#"<type>([^<]*)</type>"#).flatMap(MusicXMLEdit.Length.init).map(Self.name)
        if note.contains("<rest") {
            return [String(localized: "Rest"), length].compactMap { $0 }.joined(separator: ", ")
        }
        guard let step = note.firstMatch(#"<step>([A-G])</step>"#)?.first else { return length }
        let alter = note.firstMatch(#"<alter>(-?\d+)</alter>"#).flatMap(Int.init) ?? 0
        let name = NoteNames.current.words(step, alter: alter)
        return [name, length].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Choosing with the keyboard

    /// The bars and notes in file order, and which bar each note is in.
    nonisolated struct Order: Equatable, Sendable {
        var bars: [String] = []
        var notes: [String] = []
        var barOfNote: [String: String] = [:]
        var barIndex: [String: Int] = [:]
        var noteIndex: [String: Int] = [:]
        /// The index in `notes` of each bar's first note (`notes.count` for an empty bar).
        var firstNoteOfBar: [String: Int] = [:]
    }

    @Published private(set) var order = Order()

    private nonisolated static let orderPattern = try! NSRegularExpression(pattern: #"<(measure|note)\b[^>]*\bid="([^"]+)""#)

    /// One pass over the music for the order of its bars and notes.
    nonisolated static func order(of xml: String) -> Order {
        var order = Order()
        var bar: String?
        for match in orderPattern.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let kind = Range(match.range(at: 1), in: xml), let id = Range(match.range(at: 2), in: xml) else { continue }
            let name = String(xml[id])
            if xml[kind] == "measure" {
                bar = name
                order.barIndex[name] = order.bars.count
                order.firstNoteOfBar[name] = order.notes.count
                order.bars.append(name)
            } else {
                order.noteIndex[name] = order.notes.count
                order.notes.append(name)
                if let bar { order.barOfNote[name] = bar }
            }
        }
        return order
    }

    /// Chooses the next note (`by` 1) or the one before (−1). With only a bar chosen,
    /// its first note (or the last note before it). False at either end.
    @discardableResult
    func moveNote(by step: Int) -> Bool {
        let notes = order.notes
        guard !notes.isEmpty else { return false }
        let target: Int
        if let note = selectedNote, let index = order.noteIndex[note] {
            target = index + step
        } else if let bar = selectedBar, let first = order.firstNoteOfBar[bar] {
            target = step > 0 ? first : first - 1
        } else {
            target = step > 0 ? 0 : notes.count - 1
        }
        guard notes.indices.contains(target) else { return false }
        choose(note: notes[target])
        return true
    }

    /// Chooses the next bar or the one before, with no note chosen in it.
    @discardableResult
    func moveBar(by step: Int) -> Bool {
        let bars = order.bars
        guard !bars.isEmpty else { return false }
        let target: Int
        if let bar = selectedBar, let index = order.barIndex[bar] {
            target = index + step
        } else {
            target = step > 0 ? 0 : bars.count - 1
        }
        guard bars.indices.contains(target) else { return false }
        selectedNote = nil
        selectedBar = bars[target]
        revealCentred = false
        revealBar = bars[target]
        return true
    }

    private func choose(note: String) {
        let bar = order.barOfNote[note]
        selectedNote = note
        selectedBar = bar
        if let bar, revealBar != bar {
            revealCentred = false
            revealBar = bar
        }
    }

    /// The choice as VoiceOver says it: "Bar 7, Si flat, Quarter", or "Bar 7".
    var selectionDescription: String {
        let bar = selectedBar.flatMap { barNumbers[$0] }
        let note = selectedSummary
        switch (bar, note) {
        case let (bar?, note?): return String(localized: "Bar \(bar), \(note)")
        case let (bar?, nil): return String(localized: "Bar \(bar)")
        case let (nil, note?): return note
        default: return String(localized: "Nothing chosen")
        }
    }

    // MARK: Passed items, kept with the music

    nonisolated static let passedField = "large-score-passed"
    private nonisolated static let passedPattern = #"\s*<miscellaneous-field name="large-score-passed">[^<]*</miscellaneous-field>"#

    nonisolated static func passed(in xml: String) -> Set<CheckItem> {
        guard let list = xml.firstMatch(#"<miscellaneous-field name="large-score-passed">([^<]*)</miscellaneous-field>"#) else { return [] }
        return Set(list.split(separator: " ").compactMap { word -> CheckItem? in
            switch word {
            case "key": return .key
            case "time": return .time
            default:
                if word.hasPrefix("line:") { return .line(String(word.dropFirst(5))) }
                return word.hasPrefix("bar:") ? .bar(String(word.dropFirst(4))) : nil
            }
        })
    }

    nonisolated static func removingPassed(_ xml: String) -> String {
        guard xml.contains(passedField) else { return xml }
        var out = xml.replacingOccurrences(of: passedPattern, with: "", options: .regularExpression)
        // A <miscellaneous> left empty goes too.
        out = out.replacingOccurrences(of: #"\s*<miscellaneous>\s*</miscellaneous>"#, with: "", options: .regularExpression)
        return out
    }

    /// The music with the passed items in `identification`'s `miscellaneous`.
    nonisolated static func settingPassed(_ xml: String, _ passed: Set<CheckItem>) -> String {
        let out = removingPassed(xml)
        guard !passed.isEmpty else { return out }
        let words = passed.map { item -> String in
            switch item {
            case .key: "key"
            case .time: "time"
            case .line(let id): "line:" + id
            case .bar(let id): "bar:" + id
            }
        }.sorted().joined(separator: " ")
        let field = "<miscellaneous-field name=\"\(passedField)\">\(words)</miscellaneous-field>"
        var result = out
        if let misc = result.range(of: #"<miscellaneous\b[^>]*>"#, options: .regularExpression) {
            result.insert(contentsOf: "\n      " + field, at: misc.upperBound)
        } else if let end = result.range(of: "</identification>") {
            result.insert(contentsOf: "  <miscellaneous>\n      \(field)\n    </miscellaneous>\n  ", at: end.lowerBound)
        } else if let next = result.range(of: #"<(defaults|credit|part-list)\b"#, options: .regularExpression) {
            result.insert(contentsOf: "<identification>\n    <miscellaneous>\n      \(field)\n    </miscellaneous>\n  </identification>\n  ", at: next.lowerBound)
        }
        return result
    }

    nonisolated static func name(_ length: MusicXMLEdit.Length) -> String {
        switch length {
        case .whole: String(localized: "Whole")
        case .half: String(localized: "Half")
        case .quarter: String(localized: "Quarter")
        case .eighth: String(localized: "Eighth")
        case .sixteenth: String(localized: "Sixteenth")
        }
    }
}
