import Foundation

/// Small corrections to a MusicXML file, for what music recognition gets wrong: a
/// note's pitch, accidental, length, dot, tie or rest, and a rehearsal mark, tempo
/// word or fermata on a bar. Notes and bars are found by their `id`, which
/// `withIDs` gives every one and which Verovio keeps on what it draws, so a tap on
/// the page finds exactly the note in the file.
///
/// Works on the file as `PartSplitter`'s echo writes it: every element with an
/// opening and closing tag, attributes in order.
nonisolated struct MusicXMLEdit {
    enum Failure: Error, Equatable {
        case notFound
        case cannot
    }

    enum Accidental: String, CaseIterable { case sharp, flat, natural }
    enum Length: String, CaseIterable {
        case whole, half, quarter, eighth, sixteenth = "16th"
        /// In quarter notes.
        var quarters: Double {
            switch self {
            case .whole: 4
            case .half: 2
            case .quarter: 1
            case .eighth: 0.5
            case .sixteenth: 0.25
            }
        }
    }

    enum NoteChange: Equatable {
        case step(Int)
        case accidental(Accidental)
        case length(Length)
        case toggleDot
        case toggleTie
        case toggleRest
    }

    enum BarAddition: Equatable {
        case rehearsal(String)
        case tempo(String)
        case fermata
    }

    var xml: String
    /// How much the last edit multiplied the part's divisions by.
    private var scaled = 1

    init(xml: String) { self.xml = xml }

    // MARK: Ids

    /// The file with an `id` on every note and bar that has none ("ls-n12",
    /// "ls-m3"). Ids already there are kept.
    static func withIDs(_ xml: String) -> String {
        // Numbers go on from the highest already used, so partly marked files keep unique ids.
        let existing = MusicXMLEdit(xml: xml)
        let writer = IDWriter(notes: Int(existing.nextID("ls-n").dropFirst(4))! - 1,
                              bars: Int(existing.nextID("ls-m").dropFirst(4))! - 1)
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = writer
        return parser.parse() ? writer.output : xml
    }

    // MARK: Notes

    mutating func edit(note id: String, _ change: NoteChange) throws {
        guard let range = elementRange("note", id: id) else { throw Failure.notFound }
        var note = String(xml[range])
        let staff = note.firstMatch(#"<staff>(\d+)</staff>"#).flatMap(Int.init) ?? 1
        let context = Context(xml: xml, upTo: range.lowerBound, staff: staff)
        let oldDuration = Int(note.firstMatch(#"<duration>(\d+)</duration>"#) ?? "") ?? 0
        let inChord = note.contains("<chord")
        let chordMates = chordGroup(of: range).filter { $0 != id }
        scaled = 1
        switch change {
        case .step(let steps):
            guard let pitch = Pitch(note) else { throw Failure.cannot }
            let moved = pitch.moved(steps, fifths: context.fifths)
            note = note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: moved.xml)
            note = note.removingAll(#"<accidental[^>]*>[\s\S]*?</accidental>"#)
        case .accidental(let accidental):
            guard var pitch = Pitch(note) else { throw Failure.cannot }
            pitch.alter = accidental == .sharp ? 1 : accidental == .flat ? -1 : 0
            note = note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: pitch.xml)
            note = note.removingAll(#"<accidental[^>]*>[\s\S]*?</accidental>"#)
            note = note.inserting("<accidental>\(accidental.rawValue)</accidental>", after: ["</dot>", "</type>", "</voice>", "</duration>"])
        case .length(let length):
            guard !note.contains("<grace") else { throw Failure.cannot }
            let dots = note.components(separatedBy: "<dot>").count - 1
            note = note.replacingFirst(#"<type>[^<]*</type>"#, with: "<type>\(length.rawValue)</type>")
            if !note.contains("<type>") {
                note = note.inserting("<type>\(length.rawValue)</type>", after: ["</voice>", "</duration>"])
            }
            note = note.removingAll(#"\smeasure="yes""#)
            try setDuration(&note, quarters: length.quarters * Self.dotted(dots) * Self.tuplet(note), at: range.lowerBound)
        case .toggleDot:
            // A note with no written length (a whole-bar rest) has nothing to dot.
            guard !note.contains("<grace"),
                  let quarters = note.firstMatch(#"<type>([^<]*)</type>"#).flatMap({ Length(rawValue: $0)?.quarters }) else { throw Failure.cannot }
            if note.contains("<dot>") {
                note = note.removingAll(#"<dot>\s*</dot>"#)
                try setDuration(&note, quarters: quarters * Self.tuplet(note), at: range.lowerBound)
            } else {
                note = note.inserting("<dot></dot>", after: ["</type>"])
                try setDuration(&note, quarters: quarters * 1.5 * Self.tuplet(note), at: range.lowerBound)
            }
        case .toggleTie:
            guard !note.contains("<grace"), !note.contains("<rest") else { throw Failure.cannot }
            try toggleTie(from: range)
            return
        case .toggleRest:
            if note.contains("<rest") {
                let pitch = Pitch.middleLine(clef: context.clef)
                note = note.replacingFirst(#"<rest[^>]*>[\s\S]*?</rest>"#, with: pitch.xml)
                // A whole-bar rest has no written length: the note gets one from its duration.
                if !note.contains("<type>") {
                    guard let length = Length.allCases.first(where: { Double(oldDuration) == $0.quarters * Double(context.divisions) }) else { throw Failure.cannot }
                    note = note.inserting("<type>\(length.rawValue)</type>", after: ["</voice>", "</duration>"])
                }
            } else {
                note = note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: "<rest></rest>")
                note = note.removingAll(#"<accidental[^>]*>[\s\S]*?</accidental>"#)
                note = note.removingAll(#"<tie [^>]*>\s*</tie>"#)
                note = note.removingAll(#"<tied [^>]*>\s*</tied>"#)
            }
        }
        // Lengths may have rescaled the part's durations: find the note again.
        guard let current = elementRange("note", id: id) else { throw Failure.notFound }
        xml.replaceSubrange(current, with: note)
        guard change == .toggleDot || { if case .length = change { true } else { false } }() else { return }
        // Every note of a chord has one length.
        let type = note.firstMatch(#"<type>([^<]*)</type>"#)
        let dots = note.components(separatedBy: "<dot>").count - 1
        let duration = note.firstMatch(#"<duration>(\d+)</duration>"#)
        for mate in chordMates {
            guard let r = elementRange("note", id: mate), let type, let duration else { continue }
            var other = String(xml[r]).removingAll(#"<dot>\s*</dot>"#)
            other = other.replacingFirst(#"<type>[^<]*</type>"#, with: "<type>\(type)</type>")
            other = other.replacingFirst(#"<duration>[^<]*</duration>"#, with: "<duration>\(duration)</duration>")
            if dots > 0 { other = other.inserting(String(repeating: "<dot></dot>", count: dots), after: ["</type>"]) }
            xml.replaceSubrange(r, with: other)
        }
        // Other voices start again from a backup: it moves by as much as this voice did.
        _ = inChord
        if let newDuration = Int(duration ?? ""), let r = elementRange("note", id: chordMates.last ?? id) {
            adjustBackup(after: r.upperBound, by: newDuration - oldDuration * scaled)
        }
    }

    /// How much a tuplet shortens the note: 2/3 for a triplet.
    private static func tuplet(_ note: String) -> Double {
        guard let actual = note.firstMatch(#"<actual-notes>(\d+)</actual-notes>"#).flatMap(Double.init),
              let normal = note.firstMatch(#"<normal-notes>(\d+)</normal-notes>"#).flatMap(Double.init), actual > 0 else { return 1 }
        return normal / actual
    }

    /// The ids of a note's chord, the note included, in file order.
    private func chordGroup(of range: Range<String.Index>) -> [String] {
        var head = range
        // Back to the chord's first note.
        while String(xml[head]).contains("<chord"),
              let previous = xml.range(of: "<note", options: .backwards, range: xml.startIndex..<head.lowerBound),
              let end = xml.range(of: "</note>", range: previous.upperBound..<head.lowerBound),
              xml[end.upperBound..<head.lowerBound].allSatisfy(\.isWhitespace) {
            head = previous.lowerBound..<end.upperBound
        }
        var ranges = [head]
        var end = head.upperBound
        while let next = followingNote(end), String(xml[next]).contains("<chord") {
            ranges.append(next)
            end = next.upperBound
        }
        return ranges.compactMap { String(xml[$0]).firstMatch(#"<note\b[^>]*\bid="([^"]+)""#) }
    }

    /// Adds `delta` to the next `<backup>` in the bar, if any.
    private mutating func adjustBackup(after position: String.Index, by delta: Int) {
        guard delta != 0, position <= xml.endIndex,
              let barEnd = xml.range(of: "</measure>", range: position..<xml.endIndex),
              let backup = xml.range(of: "<backup>", range: position..<barEnd.lowerBound),
              let close = xml.range(of: "</backup>", range: backup.upperBound..<barEnd.lowerBound) else { return }
        let inside = String(xml[backup.upperBound..<close.lowerBound])
        guard let old = inside.firstMatch(#"<duration>(\d+)</duration>"#).flatMap(Int.init) else { return }
        let fixed = inside.replacingFirst(#"<duration>\d+</duration>"#, with: "<duration>\(max(old + delta, 0))</duration>")
        xml.replaceSubrange(backup.upperBound..<close.lowerBound, with: fixed)
    }

    /// Sets a note's duration in divisions, doubling the part's divisions first when
    /// the length needs finer steps (a sixteenth where a quarter was 1).
    private mutating func setDuration(_ note: inout String, quarters: Double, at position: String.Index) throws {
        var divisions = Context(xml: xml, upTo: position).divisions
        var value = quarters * Double(divisions)
        var factor = 1
        while value != value.rounded() && factor < 64 {
            factor *= 2
            value *= 2
        }
        if factor > 1 {
            scaleDivisions(of: position, by: factor, in: &note)
            divisions *= factor
            scaled = factor
        }
        let duration = Int(quarters * Double(divisions))
        if note.contains("<duration>") {
            note = note.replacingFirst(#"<duration>[^<]*</duration>"#, with: "<duration>\(duration)</duration>")
        }
    }

    /// Multiplies every duration in the part holding `position` (and the note being
    /// edited) so a finer length fits in whole divisions.
    private mutating func scaleDivisions(of position: String.Index, by factor: Int, in note: inout String) {
        guard let partStart = xml.range(of: "<part ", options: .backwards, range: xml.startIndex..<position)?.lowerBound,
              let partEnd = xml.range(of: "</part>", range: position..<xml.endIndex)?.upperBound else { return }
        var part = String(xml[partStart..<partEnd])
        for tag in ["divisions", "duration"] {
            part = part.replacingMatches(of: "<\(tag)>(\\d+)</\(tag)>") { "<\(tag)>\(Int($0)! * factor)</\(tag)>" }
        }
        xml.replaceSubrange(partStart..<partEnd, with: part)
        note = note.replacingMatches(of: "<duration>(\\d+)</duration>") { "<duration>\(Int($0)! * factor)</duration>" }
    }

    /// Ties the note to the next note of the same voice, or unties it.
    private mutating func toggleTie(from range: Range<String.Index>) throws {
        var note = String(xml[range])
        let voice = note.firstMatch(#"<voice>([^<]*)</voice>"#) ?? "1"
        // Past this note's own chord, then the note of the next chord at the same pitch.
        var after = range.upperBound
        while let mate = followingNote(after), String(xml[mate]).contains("<chord") { after = mate.upperBound }
        guard let first = nextNote(after: after, voice: voice) else { throw Failure.cannot }
        var next = first
        if let pitch = Pitch(note) {
            var candidate = first
            while true {
                if let other = Pitch(String(xml[candidate])), other.step == pitch.step, other.octave == pitch.octave { next = candidate; break }
                guard let mate = followingNote(candidate.upperBound), String(xml[mate]).contains("<chord") else { break }
                candidate = mate
            }
        }
        var following = String(xml[next])
        if note.contains(#"<tie type="start">"#) {
            note = note.removingAll(#"<tie type="start">\s*</tie>"#).removingAll(#"<tied type="start">\s*</tied>"#)
            following = following.removingAll(#"<tie type="stop">\s*</tie>"#).removingAll(#"<tied type="stop">\s*</tied>"#)
        } else {
            note = note.inserting(#"<tie type="start"></tie>"#, after: ["</duration>"])
            note = Self.addNotation(#"<tied type="start"></tied>"#, to: note)
            following = following.inserting(#"<tie type="stop"></tie>"#, after: ["</duration>"])
            following = Self.addNotation(#"<tied type="stop"></tied>"#, to: following)
        }
        // Replace the later one first, so the earlier range stays valid.
        xml.replaceSubrange(next, with: following)
        xml.replaceSubrange(range, with: note)
    }

    private func nextNote(after position: String.Index, voice: String) -> Range<String.Index>? {
        var search = position
        while let start = xml.range(of: "<note", range: search..<xml.endIndex),
              let end = xml.range(of: "</note>", range: start.upperBound..<xml.endIndex) {
            if let partEnd = xml.range(of: "</part>", range: position..<xml.endIndex), partEnd.lowerBound < start.lowerBound { return nil }
            let candidate = String(xml[start.lowerBound..<end.upperBound])
            let candidateVoice = candidate.firstMatch(#"<voice>([^<]*)</voice>"#) ?? "1"
            if candidateVoice == voice, !candidate.contains("<chord"), !candidate.contains("<grace"), !candidate.contains("<rest") {
                return start.lowerBound..<end.upperBound
            }
            search = end.upperBound
        }
        return nil
    }

    // MARK: Bars

    mutating func add(_ addition: BarAddition, toBar id: String) throws {
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        var bar = String(xml[range])
        switch addition {
        case .rehearsal(let text):
            bar = Self.insertDirection("<rehearsal>\(Self.escape(text))</rehearsal>", into: bar)
        case .tempo(let text):
            bar = Self.insertDirection(#"<words font-weight="bold">"# + Self.escape(text) + "</words>", into: bar)
        case .fermata:
            guard let last = bar.range(of: "<note", options: .backwards),
                  let end = bar.range(of: "</note>", range: last.upperBound..<bar.endIndex) else { throw Failure.cannot }
            let note = Self.addNotation(#"<fermata type="upright"></fermata>"#, to: String(bar[last.lowerBound..<end.upperBound]))
            bar.replaceSubrange(last.lowerBound..<end.upperBound, with: note)
        }
        xml.replaceSubrange(range, with: bar)
    }

    /// Dynamics a part can carry, as MusicXML names them.
    static let dynamics = ["ppp", "pp", "p", "mp", "mf", "f", "ff", "fff", "fp", "sf", "sfz", "fz"]

    /// A dynamic under the music, at the given note or else at the bar's start.
    mutating func addDynamic(_ mark: String, bar id: String, at note: String?) throws {
        guard Self.dynamics.contains(mark) else { throw Failure.cannot }
        let direction = #"<direction placement="below"><direction-type><dynamics><"# + mark + "></" + mark + "></dynamics></direction-type></direction>"
        if let note, let range = elementRange("note", id: note) {
            guard !String(xml[range]).contains("<chord") else { throw Failure.cannot }
            xml.insert(contentsOf: direction, at: range.lowerBound)
            return
        }
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        var bar = String(xml[range])
        if let first = bar.range(of: #"<note[\s>]"#, options: .regularExpression) {
            bar.insert(contentsOf: direction, at: first.lowerBound)
        } else if let end = bar.range(of: "</measure>", options: .backwards) {
            bar.insert(contentsOf: direction, at: end.lowerBound)
        }
        xml.replaceSubrange(range, with: bar)
    }

    /// Bars whose notes don't add up to the time signature, by id: a pickup bar
    /// (`implicit="yes"`) and the last bar of a part may be short.
    func barsThatDontAddUp() -> [String] { barSurvey().wrong }

    /// What one pass over the bars finds: the bars whose notes don't add up to the time
    /// in force, and each full bar's length in quarter notes with the time it was
    /// measured against (the first and last bars of a part and pickups left out).
    struct BarSurvey: Equatable {
        var wrong: [String] = []
        /// Of the wrong bars, those that hold too little (rests missing), not too much.
        var short: Set<String> = []
        var lengths: [(quarters: Double, beats: Int, beatType: Int)] = []
        static func == (a: BarSurvey, b: BarSurvey) -> Bool {
            a.wrong == b.wrong && a.lengths.map(\.quarters) == b.lengths.map(\.quarters)
        }

        /// The time the bars hold when it isn't the time they were written in: a
        /// recognition program that read no time signature (or none was printed, as in
        /// an old march book) guesses one, and then every bar looks wrong. Rests it
        /// missed only ever make a bar shorter, so this is the longest length that at
        /// least a quarter of the bars share (three at least), when no more than a fifth
        /// are longer.
        var suggestedTime: (beats: Int, beatType: Int)? {
            guard lengths.count >= 4 else { return nil }
            var counts: [Double: Int] = [:]
            for l in lengths where l.quarters > 0 { counts[l.quarters, default: 0] += 1 }
            guard let common = counts.filter({ $0.value * 4 >= lengths.count && $0.value >= 3 }).keys.max() else { return nil }
            let longer = lengths.filter { $0.quarters > common + 0.001 }.count
            guard longer * 5 <= lengths.count else { return nil }
            let time: (Int, Int)
            if common == common.rounded(), (1...6).contains(Int(common)) {
                time = (Int(common), 4)
            } else if (common * 2) == (common * 2).rounded(), [3, 5, 7, 9].contains(Int(common * 2)) {
                time = (Int(common * 2), 8)
            } else { return nil }
            // Already right for most bars: nothing to suggest.
            let agreeing = lengths.filter { Double($0.beats) * 4 / Double($0.beatType) == common }.count
            guard agreeing * 2 < lengths.count else { return nil }
            return time
        }
    }

    func barSurvey() -> BarSurvey {
        // One pass through the file, carrying divisions and time from bar to bar: a
        // context worked out afresh for each bar made a long piece take minutes.
        var survey = BarSurvey()
        var result: [String] = []
        var firstInPart = true
        var search = xml.startIndex
        var divisions = 1, beats = 4, beatType = 4
        while let start = xml.range(of: "<measure", range: search..<xml.endIndex),
              let end = xml.range(of: "</measure>", range: start.upperBound..<xml.endIndex) {
            if xml.range(of: "<part ", range: search..<start.lowerBound) != nil || xml.range(of: "<part>", range: search..<start.lowerBound) != nil {
                divisions = 1; beats = 4; beatType = 4
                firstInPart = true
            }
            let bar = String(xml[start.lowerBound..<end.upperBound])
            search = end.upperBound
            if let d = bar.lastMatch(#"<divisions>(\d+)</divisions>"#).flatMap(Int.init), d > 0 { divisions = d }
            if let b = bar.lastMatch(#"<beats>(\d+)</beats>"#).flatMap(Int.init), b > 0 { beats = b }
            if let t = bar.lastMatch(#"<beat-type>(\d+)</beat-type>"#).flatMap(Int.init), t > 0 { beatType = t }
            let expected = Double(divisions) * 4 * Double(beats) / Double(beatType)
            var sums: [String: Double] = [:]
            var position = bar.startIndex
            while let noteStart = bar.range(of: "<note", range: position..<bar.endIndex),
                  let noteEnd = bar.range(of: "</note>", range: noteStart.upperBound..<bar.endIndex) {
                let note = String(bar[noteStart.lowerBound..<noteEnd.upperBound])
                position = noteEnd.upperBound
                if note.contains("<chord") || note.contains("<grace") || note.contains("<cue") { continue }
                let voice = note.firstMatch(#"<voice>([^<]*)</voice>"#) ?? "1"
                sums[voice, default: 0] += Double(note.firstMatch(#"<duration>([^<]*)</duration>"#) ?? "0") ?? 0
            }
            let implicit = bar.prefix(200).contains(#"implicit="yes""#)
            let lastInPart = xml[end.upperBound...].trimmingPrefixWhitespace().hasPrefix("</part>")
            let wholeBarRest = sums.count == 1 && bar.contains(#"<rest measure="yes""#)
            let wrong = sums.values.contains { $0 > expected + 0.001 || (!implicit && !lastInPart && !wholeBarRest && $0 < expected - 0.001) }
            if wrong, let id = bar.firstMatch(#"<measure[^>]*\bid="([^"]+)""#) {
                result.append(id)
                if !sums.values.contains(where: { $0 > expected + 0.001 }) { survey.short.insert(id) }
            }
            if !implicit, !firstInPart, !lastInPart, !wholeBarRest, let longest = sums.values.max() {
                survey.lengths.append((quarters: (longest / Double(divisions) * 8).rounded() / 8, beats: beats, beatType: beatType))
            }
            firstInPart = false
        }
        survey.wrong = result
        return survey
    }

    // MARK: Filling a short bar

    /// Rests added at the end of a bar of one voice that holds less than its time: for
    /// rests the conversion missed (an old print's quarter rests often are). The
    /// largest plain rests that fit, longest first.
    mutating func fillBar(_ id: String) throws {
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        let bar = String(xml[range])
        guard !bar.contains("<backup>"), !bar.contains("<forward>") else { throw Failure.cannot }
        // The divisions and time in force: the last written before this bar's end, in its part.
        let partStart = xml.range(of: "<part ", options: .backwards, range: xml.startIndex..<range.lowerBound)?.lowerBound ?? xml.startIndex
        let before = String(xml[partStart..<range.upperBound])
        let divisions = before.lastMatch(#"<divisions>(\d+)</divisions>"#).flatMap(Int.init) ?? 1
        let time = (beats: before.lastMatch(#"<beats>(\d+)</beats>"#).flatMap(Int.init) ?? 4,
                    beatType: before.lastMatch(#"<beat-type>(\d+)</beat-type>"#).flatMap(Int.init) ?? 4)
        var held = 0.0
        var position = bar.startIndex
        while let start = bar.range(of: "<note", range: position..<bar.endIndex),
              let end = bar.range(of: "</note>", range: start.upperBound..<bar.endIndex) {
            let note = bar[start.lowerBound..<end.upperBound]
            position = end.upperBound
            if note.contains("<chord") || note.contains("<grace") { continue }
            held += Double(String(note).firstMatch(#"<duration>([^<]*)</duration>"#) ?? "0") ?? 0
        }
        var missing = Double(divisions) * 4 * Double(time.beats) / Double(time.beatType) - held
        guard missing > 0.001 else { throw Failure.cannot }
        var next = Int(nextID("ls-n").dropFirst(4)) ?? 1
        var rests = ""
        for length in [Length.whole, .half, .quarter, .eighth, .sixteenth] {
            let duration = length.quarters * Double(divisions)
            guard duration == duration.rounded(), duration > 0 else { continue }
            while missing >= duration - 0.001 {
                rests += "\n        <note id=\"ls-n\(next)\"><rest></rest><duration>\(Int(duration))</duration><voice>1</voice><type>\(length.rawValue)</type></note>"
                next += 1
                missing -= duration
            }
        }
        guard !rests.isEmpty, let fresh = elementRange("measure", id: id) else { throw Failure.cannot }
        var newBar = String(xml[fresh])
        // Before a closing barline (a repeat sign) if the bar has one, else at the end.
        if let barline = newBar.range(of: #"<barline location="right""#, options: .regularExpression) {
            newBar.insert(contentsOf: rests + "\n        ", at: barline.lowerBound)
        } else if let close = newBar.range(of: "</measure>", options: .backwards) {
            newBar.insert(contentsOf: rests + "\n      ", at: close.lowerBound)
        }
        xml.replaceSubrange(fresh, with: newBar)
    }

    /// One time signature for the whole piece: set at the first bar, every other one
    /// taken out. For a time the conversion guessed, and put in again further on where
    /// the PDF has none (a key change read as one).
    mutating func setTimeThroughout(beats: Int, beatType: Int, firstBar id: String) throws {
        guard beats > 0, beatType > 0, let range = elementRange("measure", id: id) else { throw Failure.notFound }
        let partEnd = xml.range(of: "</part>", range: range.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let after = String(xml[range.upperBound..<partEnd])
            .removingAll(#"<time(?:\s[^>]*)?>[\s\S]*?</time>"#)
        xml.replaceSubrange(range.upperBound..<partEnd, with: after)
        try setTime(beats: beats, beatType: beatType, bar: id)
    }

    /// Whether the first bar of the first part says its time: when it doesn't, the
    /// engraving falls back to 4/4 there, whatever a later bar says.
    var firstBarHasTime: Bool {
        guard let start = xml.range(of: "<measure"),
              let end = xml.range(of: "</measure>", range: start.upperBound..<xml.endIndex) else { return false }
        let bar = xml[start.lowerBound..<end.upperBound]
        let firstNote = bar.range(of: "<note")?.lowerBound ?? bar.endIndex
        return bar[bar.startIndex..<firstNote].contains("<beats>")
    }

    // MARK: Splitting and joining bars

    /// Ends the bar after this note (and any chord on it): the notes after it start a new
    /// bar. For a barline the recognition missed, which leaves several bars in one.
    /// Bars of one voice only; the bars after it are numbered one higher.
    mutating func splitBar(after id: String) throws {
        guard let noteRange = elementRange("note", id: id),
              let open = xml.range(of: "<measure", options: .backwards, range: xml.startIndex..<noteRange.lowerBound),
              let close = xml.range(of: "</measure>", range: noteRange.upperBound..<xml.endIndex) else { throw Failure.notFound }
        let bar = xml[open.lowerBound..<close.upperBound]
        guard !bar.contains("<backup>"), !bar.contains("<forward>") else { throw Failure.cannot }
        var cut = noteRange.upperBound
        while let next = followingNote(cut), xml[next].contains("<chord") { cut = next.upperBound }
        guard xml[cut..<close.lowerBound].contains("<note") else { throw Failure.cannot }
        guard let tagEnd = xml.range(of: ">", range: open.lowerBound..<close.lowerBound) else { throw Failure.cannot }
        let tag = String(xml[open.lowerBound..<tagEnd.upperBound])
        let number = tag.firstMatch(#"\bnumber="(\d+)""#).flatMap(Int.init)
        let newID = nextID("ls-m")
        let newTag = number.map { "<measure number=\"\($0 + 1)\" id=\"\(newID)\">" } ?? "<measure id=\"\(newID)\">"
        let partEnd = xml.range(of: "</part>", range: close.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        var after = String(xml[close.upperBound..<partEnd])
        after = Self.renumbered(after, by: 1)
        let firstHalf = String(xml[open.lowerBound..<cut])
        let secondHalf = String(xml[cut..<close.upperBound])
        xml.replaceSubrange(open.lowerBound..<partEnd, with: firstHalf + "\n      </measure>\n      " + newTag + secondHalf + after)
    }

    /// Joins this bar with the next one: for a barline the recognition read where the
    /// music has none. Bars of one voice only, and not across a repeat; the bars after it
    /// are numbered one lower.
    mutating func joinBar(withNext id: String) throws {
        guard let range = elementRange("measure", id: id),
              let close = xml.range(of: "</measure>", range: range.lowerBound..<xml.endIndex) else { throw Failure.notFound }
        let rest = xml[close.upperBound...]
        let trimmed = rest.drop { $0.isWhitespace }
        guard trimmed.hasPrefix("<measure"),
              let nextTagEnd = xml.range(of: ">", range: trimmed.startIndex..<xml.endIndex),
              let nextClose = xml.range(of: "</measure>", range: nextTagEnd.upperBound..<xml.endIndex) else { throw Failure.cannot }
        let first = xml[range.lowerBound..<close.upperBound]
        let second = xml[trimmed.startIndex..<nextClose.upperBound]
        if [first, second].contains(where: { $0.contains("<backup>") || $0.contains("<forward>") || $0.contains("<repeat ") }) {
            throw Failure.cannot
        }
        let partEnd = xml.range(of: "</part>", range: nextClose.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let after = Self.renumbered(String(xml[nextClose.upperBound..<partEnd]), by: -1)
        // The first bar's own closing barline goes: the two are one bar now.
        var firstBody = String(xml[range.lowerBound..<close.lowerBound])
        firstBody = firstBody.removingAll(#"<barline location="right">[\s\S]*?</barline>"#)
        let secondBody = String(xml[nextTagEnd.upperBound..<nextClose.upperBound])
            .removingAll(#"<barline location="left">[\s\S]*?</barline>"#)
        xml.replaceSubrange(range.lowerBound..<partEnd, with: firstBody + secondBody + after)
    }

    /// The bar numbers in this stretch of a part moved by `by`.
    static func renumbered(_ text: String, by: Int) -> String {
        text.replacingMatches(of: #"(<measure\b[^>]*>)"#) { tag in
            guard let n = tag.firstMatch(#"\bnumber="(\d+)""#).flatMap(Int.init) else { return tag }
            return tag.replacingFirst(#"\bnumber="\d+""#, with: "number=\"\(n + by)\"")
        }
    }

    // MARK: Adding and deleting notes

    /// Removes a note or rest. A chord's lowest note hands the chord on to the next one.
    mutating func delete(note id: String) throws {
        guard let range = elementRange("note", id: id) else { throw Failure.notFound }
        let note = String(xml[range])
        if !note.contains("<chord"), let next = followingNote(range.upperBound), String(xml[next]).contains("<chord") {
            let promoted = String(xml[next]).removingAll(#"<chord>\s*</chord>"#)
            xml.replaceSubrange(next, with: promoted)
        } else if !note.contains("<chord"), !note.contains("<grace"),
                  let duration = note.firstMatch(#"<duration>(\d+)</duration>"#).flatMap(Int.init) {
            // The voice is shorter now: a later voice's backup goes back less far.
            let offset = xml.distance(from: xml.startIndex, to: range.lowerBound)
            xml.removeSubrange(range)
            adjustBackup(after: xml.index(xml.startIndex, offsetBy: offset), by: -duration)
            return
        }
        xml.removeSubrange(range)
    }

    /// A copy of the note (or rest) after it and its chord, without ties, slurs,
    /// marks or words, for a note the recognition missed. Returns the new note's id.
    @discardableResult
    mutating func addNote(after id: String) throws -> String {
        guard let range = elementRange("note", id: id) else { throw Failure.notFound }
        var end = range.upperBound
        while let next = followingNote(end), String(xml[next]).contains("<chord") { end = next.upperBound }
        let newID = nextID("ls-n")
        var copy = String(xml[range])
            .removingAll(#"<chord>\s*</chord>"#)
            .removingAll(#"<tie [^>]*>\s*</tie>"#)
            .removingAll(#"<notations>[\s\S]*?</notations>"#)
            .removingAll(#"<lyric\b[^>]*>[\s\S]*?</lyric>"#)
            .removingAll(#"<beam\b[^>]*>[^<]*</beam>"#)
            .removingAll(#"<accidental[^>]*>[\s\S]*?</accidental>"#)
        copy = copy.replacingFirst(#"\bid="[^"]*""#, with: "id=\"\(newID)\"")
        copy = copy.replacingFirst(#"\s(default-x|relative-x)="[^"]*""#, with: "")
        xml.insert(contentsOf: copy, at: end)
        if !copy.contains("<grace"), let duration = copy.firstMatch(#"<duration>(\d+)</duration>"#).flatMap(Int.init),
           let added = elementRange("note", id: newID) {
            adjustBackup(after: added.upperBound, by: duration)
        }
        return newID
    }

    /// A quarter note on the staff's middle line, for a bar the recognition left
    /// empty. Returns its id.
    @discardableResult
    mutating func addNote(toBar id: String) throws -> String {
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        let context = Context(xml: xml, upTo: range.upperBound)
        let newID = nextID("ls-n")
        let note = "<note id=\"\(newID)\">" + Pitch.middleLine(clef: context.clef).xml
            + "<duration>\(context.divisions)</duration><voice>1</voice><type>quarter</type></note>"
        var bar = String(xml[range])
        if let backup = bar.range(of: "<backup") {
            bar.insert(contentsOf: note, at: backup.lowerBound)
        } else if let end = bar.range(of: "</measure>", options: .backwards) {
            bar.insert(contentsOf: note, at: end.lowerBound)
        }
        xml.replaceSubrange(range, with: bar)
        return newID
    }

    private func followingNote(_ position: String.Index) -> Range<String.Index>? {
        let rest = xml[position...]
        let trimmed = rest.drop { $0.isWhitespace }
        guard trimmed.hasPrefix("<note"), let end = xml.range(of: "</note>", range: trimmed.startIndex..<xml.endIndex) else { return nil }
        return trimmed.startIndex..<end.upperBound
    }

    /// An id not yet in the file: the prefix and one more than the highest number used with it.
    func nextID(_ prefix: String) -> String {
        var highest = 0
        let pattern = "id=\"" + NSRegularExpression.escapedPattern(for: prefix) + "(\\d+)\""
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
                if let r = Range(match.range(at: 1), in: xml), let n = Int(xml[r]) { highest = max(highest, n) }
            }
        }
        return "\(prefix)\(highest + 1)"
    }

    // MARK: Words

    struct Words: Equatable, Identifiable {
        var index: Int
        var text: String
        var id: Int { index }
    }

    /// Words written in a bar, in file order: directions, rehearsal marks and lyrics.
    func words(inBar id: String) -> [Words] {
        guard let range = elementRange("measure", id: id) else { return [] }
        let bar = String(xml[range])
        return Self.wordRanges(in: bar).enumerated().map { index, item in
            Words(index: index, text: Self.unescape(String(bar[item.text])))
        }
    }

    /// Changes words in a bar; empty text removes them (and a direction left with nothing).
    mutating func setWords(inBar id: String, at index: Int, to text: String) throws {
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        var bar = String(xml[range])
        let items = Self.wordRanges(in: bar)
        guard items.indices.contains(index) else { throw Failure.notFound }
        let item = items[index]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            bar.replaceSubrange(item.text, with: Self.escape(trimmed))
        } else if item.lyric {
            bar.removeSubrange(item.whole)
        } else {
            bar.removeSubrange(item.whole)
            bar = bar.removingAll(#"<direction-type>\s*</direction-type>"#)
            // A direction with no direction-type left is gone too (sound and offset with it).
            bar = bar.replacingMatches(of: #"(<direction(?:\s[^>]*)?>(?:(?!<direction-type)[\s\S])*?</direction>)"#) { _ in "" }
        }
        xml.replaceSubrange(range, with: bar)
    }

    private struct WordRange {
        var whole: Range<String.Index>
        var text: Range<String.Index>
        var lyric: Bool
    }

    private static func wordRanges(in bar: String) -> [WordRange] {
        let pattern = #"<(words|rehearsal)\b[^>]*>([^<]*)</\1>|<lyric\b[^>]*>(?:(?!</lyric>)[\s\S])*?<text\b[^>]*>([^<]*)</text>[\s\S]*?</lyric>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: bar, range: NSRange(bar.startIndex..., in: bar)).compactMap { match in
            guard let whole = Range(match.range, in: bar) else { return nil }
            if let text = Range(match.range(at: 2), in: bar) { return WordRange(whole: whole, text: text, lyric: false) }
            if let text = Range(match.range(at: 3), in: bar) { return WordRange(whole: whole, text: text, lyric: true) }
            return nil
        }.filter { !bar[$0.text].trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Words a recognition program made of marks it misread (".> . .", "§", a row
    /// of dashes): words with no letter or digit in them, removed.
    static func withoutSymbolWords(_ xml: String) -> String {
        func noLettersOrDigits(_ text: String) -> Bool {
            !unescape(text).contains { $0.isLetter || $0.isNumber }
        }
        var result = xml.replacingMatches(of: #"(<lyric\b[^>]*>(?:(?!</lyric>)[\s\S])*?</lyric>)"#) { lyric in
            let text = lyric.firstMatch(#"<text\b[^>]*>([^<]*)</text>"#) ?? ""
            return noLettersOrDigits(text) ? "" : lyric
        }
        result = result.replacingMatches(of: #"(<words\b[^>]*>[^<]*</words>)"#) { words in
            let text = words.firstMatch(#"<words\b[^>]*>([^<]*)</words>"#) ?? ""
            return noLettersOrDigits(text) ? "" : words
        }
        result = result.removingAll(#"<direction-type>\s*</direction-type>"#)
        return result.replacingMatches(of: #"(<direction(?:\s[^>]*)?>(?:(?!<direction-type)[\s\S])*?</direction>)"#) { _ in "" }
    }

    // MARK: Time signatures and rests

    /// Sets the time signature from this bar on.
    mutating func setTime(beats: Int, beatType: Int, bar id: String) throws {
        guard let range = elementRange("measure", id: id) else { throw Failure.notFound }
        var bar = String(xml[range])
        let time = "<time><beats>\(beats)</beats><beat-type>\(beatType)</beat-type></time>"
        guard beats > 0, beatType > 0 else { throw Failure.cannot }
        // `<time>` itself, not `<time-modification>` (a triplet's).
        let pattern = #"<time(?:\s[^>]*)?>[\s\S]*?</time>"#
        if bar.range(of: pattern, options: .regularExpression) != nil {
            bar = bar.replacingFirst(pattern, with: time)
        } else {
            bar = Self.addAttribute(time, before: ["<staves", "<part-symbol", "<instruments", "<clef", "<staff-details", "<transpose", "<directive", "<measure-style"], to: bar)
        }
        xml.replaceSubrange(range, with: bar)
    }

    /// How many bars of rest start at this bar (a multi-bar rest such as "7"): adds
    /// or removes empty bars after it to match. Only for bars holding nothing but rests.
    mutating func setRestBars(_ count: Int, bar id: String) throws {
        guard count >= 1, count <= 999, let range = elementRange("measure", id: id) else { throw Failure.notFound }
        var bar = String(xml[range])
        guard Self.onlyRests(bar) else { throw Failure.cannot }
        let current = bar.firstMatch(#"<multiple-rest\b[^>]*>(\d+)</multiple-rest>"#).flatMap(Int.init) ?? 1

        // The bars after this one that belong to it now.
        var group: [Range<String.Index>] = []
        var position = range.upperBound
        while group.count < current - 1, let next = nextMeasure(after: position) {
            guard Self.onlyRests(String(xml[next])) else { break }
            group.append(next)
            position = next.upperBound
        }
        let insertAt = group.last?.upperBound ?? range.upperBound
        let delta = count - 1 - group.count
        // Bars that carry a key or time change, or words, aren't taken away.
        if delta < 0, group.suffix(-delta).contains(where: { String(xml[$0]).contains("<attributes") || String(xml[$0]).contains("<direction") }) {
            throw Failure.cannot
        }
        var duration = 0
        if delta > 0 {
            let context = Context(xml: xml, upTo: range.upperBound)
            let whole = context.divisions * 4 * context.beats
            // A bar's length must come out in whole divisions.
            guard context.beatType > 0, whole % context.beatType == 0 else { throw Failure.cannot }
            duration = whole / context.beatType
        }

        // Shift later bar numbers first, while the ranges still hold.
        if delta != 0 { renumber(after: insertAt, by: delta) }
        if delta > 0 {
            let lastNumber = Int(String(xml[group.last ?? range]).firstMatch(#"<measure\b[^>]*\bnumber="(\d+)""#) ?? "") ?? 0
            var added = ""
            var ids = self
            for n in 1...delta {
                let newID = ids.nextID("ls-m")
                let noteID = ids.nextID("ls-n")
                let measure = "<measure id=\"\(newID)\" number=\"\(lastNumber + n)\"><note id=\"\(noteID)\"><rest measure=\"yes\"></rest><duration>\(duration)</duration><voice>1</voice></note></measure>"
                ids.xml += measure // reserve the id
                added += measure
            }
            xml.insert(contentsOf: added, at: insertAt)
        } else if delta < 0 {
            for removed in group.suffix(-delta).reversed() { xml.removeSubrange(removed) }
        }

        // The first bar says how many.
        guard let start = elementRange("measure", id: id) else { throw Failure.notFound }
        bar = String(xml[start])
        bar = bar.removingAll(#"<measure-style>\s*<multiple-rest\b[^>]*>\d+</multiple-rest>\s*</measure-style>"#)
        bar = bar.removingAll(#"<attributes>\s*</attributes>"#)
        if count > 1 {
            bar = Self.addAttribute("<measure-style><multiple-rest>\(count)</multiple-rest></measure-style>", before: [], to: bar)
        }
        xml.replaceSubrange(start, with: bar)
    }

    private static func onlyRests(_ bar: String) -> Bool {
        bar.count(of: #"<note[\s>]"#) == bar.count(of: #"<rest[\s>/]"#)
    }

    private func nextMeasure(after position: String.Index) -> Range<String.Index>? {
        guard let start = xml.range(of: "<measure", range: position..<xml.endIndex),
              let partEnd = xml.range(of: "</part>", range: position..<xml.endIndex),
              start.lowerBound < partEnd.lowerBound,
              let end = xml.range(of: "</measure>", range: start.upperBound..<xml.endIndex) else { return nil }
        return start.lowerBound..<end.upperBound
    }

    private mutating func renumber(after position: String.Index, by delta: Int) {
        let partEnd = xml.range(of: "</part>", range: position..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let tail = String(xml[position..<partEnd]).replacingMatches(of: #"(<measure\b[^>]*\bnumber="\d+")"#) { tag in
            tag.replacingMatches(of: #"number="(\d+)""#) { "number=\"\(Int($0)! + delta)\"" }
        }
        xml.replaceSubrange(position..<partEnd, with: tail)
    }

    /// Puts an element in the bar's attributes before the first of the given tags
    /// (MusicXML's order), making the attributes if the bar has none.
    private static func addAttribute(_ element: String, before tags: [String], to bar: String) -> String {
        var bar = bar
        // The bar's opening attributes only: a later one is a change mid-bar.
        let firstNote = bar.range(of: #"<note[\s>]"#, options: .regularExpression)?.lowerBound ?? bar.endIndex
        if let open = bar.range(of: "<attributes>"), open.lowerBound < firstNote,
           let close = bar.range(of: "</attributes>", range: open.upperBound..<bar.endIndex) {
            let inside = open.upperBound..<close.lowerBound
            for tag in tags {
                if let at = bar.range(of: tag, range: inside) {
                    bar.insert(contentsOf: element, at: at.lowerBound)
                    return bar
                }
            }
            bar.insert(contentsOf: element, at: close.lowerBound)
            return bar
        }
        let attributes = "<attributes>\(element)</attributes>"
        if let print = bar.range(of: "</print>") {
            bar.insert(contentsOf: attributes, at: print.upperBound)
        } else if let open = bar.range(of: ">") {
            bar.insert(contentsOf: attributes, at: open.upperBound)
        }
        return bar
    }

    /// Each bar's number counted from 1 within its part (a pickup bar is 0), the way
    /// parts number them; every bar of a multi-bar rest counts.
    func barNumbers() -> [String: Int] {
        var result: [String: Int] = [:]
        var search = xml.startIndex
        var count = 0
        var first = true
        while let start = xml.range(of: #"<(measure|part)(?:\s[^>]*)?>"#, options: .regularExpression, range: search..<xml.endIndex) {
            let tag = String(xml[start])
            search = start.upperBound
            if tag.hasPrefix("<part ") || tag == "<part>" { count = 0; first = true; continue }
            guard tag.hasPrefix("<measure") else { continue }
            if first && tag.contains(#"implicit="yes""#) { count = -1 }
            first = false
            count += 1
            if let id = tag.firstMatch(#"\bid="([^"]+)""#) { result[id] = count }
        }
        return result
    }

    // MARK: Helpers

    func elementRange(_ element: String, id: String) -> Range<String.Index>? {
        let pattern = "<\(element)\\b[^>]*\\bid=\"\(NSRegularExpression.escapedPattern(for: id))\""
        guard let start = xml.range(of: pattern, options: .regularExpression),
              let end = xml.range(of: "</\(element)>", range: start.upperBound..<xml.endIndex) else { return nil }
        return start.lowerBound..<end.upperBound
    }

    private static func dotted(_ dots: Int) -> Double {
        dots == 0 ? 1 : dots == 1 ? 1.5 : 1.75
    }

    private static func insertDirection(_ content: String, into bar: String) -> String {
        let direction = #"<direction placement="above"><direction-type>"# + content + "</direction-type></direction>"
        var bar = bar
        if let firstNote = bar.range(of: "<note") {
            bar.insert(contentsOf: direction, at: firstNote.lowerBound)
        } else if let end = bar.range(of: "</measure>", options: .backwards) {
            bar.insert(contentsOf: direction, at: end.lowerBound)
        }
        return bar
    }

    private static func addNotation(_ element: String, to note: String) -> String {
        var note = note
        if let end = note.range(of: "</notations>") {
            note.insert(contentsOf: element, at: end.lowerBound)
        } else if let end = note.range(of: "</note>", options: .backwards) {
            note.insert(contentsOf: "<notations>\(element)</notations>", at: end.lowerBound)
        }
        return note
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// What's in force at a place in the file: the last divisions, key, time and clef
/// before it, within its part.
nonisolated private struct Context {
    var divisions = 1
    var fifths = 0
    var beats = 4
    var beatType = 4
    var clef = "G"

    /// Searched backwards from the place, without copying the part: an edit near the
    /// end of a long file stays quick. `staff` picks the clef of a piano part's staff.
    init(xml: String, upTo position: String.Index, staff: Int = 1) {
        let partStart = xml.range(of: "<part ", options: .backwards, range: xml.startIndex..<position)?.lowerBound ?? xml.startIndex
        let before = partStart..<position
        func last(_ tag: String) -> String? {
            guard let open = xml.range(of: "<\(tag)>", options: .backwards, range: before),
                  let close = xml.range(of: "</\(tag)>", range: open.upperBound..<position) else { return nil }
            return String(xml[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if let d = last("divisions").flatMap(Int.init), d > 0 { divisions = d }
        if let f = last("fifths").flatMap(Int.init) { fifths = f }
        if let b = last("beats").flatMap(Int.init), b > 0 { beats = b }
        if let t = last("beat-type").flatMap(Int.init), t > 0 { beatType = t }
        // The last clef for this staff: `<clef number="2">` for a piano's lower staff,
        // a clef with no number for the first.
        var search = before
        while let open = xml.range(of: "<clef", options: .backwards, range: search) {
            search = partStart..<open.lowerBound
            guard let tagEnd = xml.range(of: ">", range: open.upperBound..<position),
                  let close = xml.range(of: "</clef>", range: tagEnd.upperBound..<position) else { continue }
            let tag = String(xml[open.lowerBound..<tagEnd.upperBound])
            guard tag == "<clef>" || tag.hasPrefix("<clef ") else { continue }
            let number = tag.firstMatch(#"number="(\d+)""#).flatMap(Int.init) ?? 1
            guard number == staff else { continue }
            if let sign = String(xml[tagEnd.upperBound..<close.lowerBound]).firstMatch(#"<sign>([A-Z]+)</sign>"#) { clef = sign }
            break
        }
    }
}

nonisolated private struct Pitch {
    var step: Character
    var alter: Int
    var octave: Int

    static let steps: [Character] = ["C", "D", "E", "F", "G", "A", "B"]

    init?(_ note: String) {
        guard let s = note.firstMatch(#"<step>([A-G])</step>"#)?.first,
              let o = note.firstMatch(#"<octave>(-?\d+)</octave>"#).flatMap(Int.init) else { return nil }
        step = s
        octave = o
        alter = note.firstMatch(#"<alter>(-?\d+(?:\.\d+)?)</alter>"#).flatMap(Double.init).map { Int($0.rounded()) } ?? 0
    }

    init(step: Character, alter: Int, octave: Int) {
        self.step = step
        self.alter = alter
        self.octave = octave
    }

    /// The line in the middle of the staff, for a rest turned into a note.
    static func middleLine(clef: String) -> Pitch {
        switch clef {
        case "F": Pitch(step: "D", alter: 0, octave: 3)
        case "C": Pitch(step: "C", alter: 0, octave: 4)
        default: Pitch(step: "B", alter: 0, octave: 4)
        }
    }

    /// Moved by scale steps, taking the key's sharp or flat for the new step.
    func moved(_ by: Int, fifths: Int) -> Pitch {
        let index = Pitch.steps.firstIndex(of: step)! + by
        let octaveShift = Int((Double(index) / 7).rounded(.down))
        let newStep = Pitch.steps[((index % 7) + 7) % 7]
        return Pitch(step: newStep, alter: Pitch.keyAlter(newStep, fifths: fifths), octave: min(max(octave + octaveShift, 0), 9))
    }

    static func keyAlter(_ step: Character, fifths: Int) -> Int {
        let sharps: [Character] = ["F", "C", "G", "D", "A", "E", "B"]
        if fifths > 0 { return sharps.prefix(fifths).contains(step) ? 1 : 0 }
        if fifths < 0 { return sharps.reversed().prefix(-fifths).contains(step) ? -1 : 0 }
        return 0
    }

    var xml: String {
        "<pitch><step>\(step)</step>" + (alter != 0 ? "<alter>\(alter)</alter>" : "") + "<octave>\(octave)</octave></pitch>"
    }
}

/// Echoes the document, giving notes and bars without an id one of their own.
nonisolated private final class IDWriter: NSObject, XMLParserDelegate {
    var output = #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n"
    private var notes: Int
    private var bars: Int

    init(notes: Int, bars: Int) {
        self.notes = notes
        self.bars = bars
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        var attributes = attributes
        if element == "note", attributes["id"] == nil { notes += 1; attributes["id"] = "ls-n\(notes)" }
        if element == "measure", attributes["id"] == nil { bars += 1; attributes["id"] = "ls-m\(bars)" }
        output += "<" + element
        for (key, value) in attributes.sorted(by: { $0.key < $1.key }) {
            output += " \(key)=\"\(MusicXMLEdit.escape(value).replacingOccurrences(of: "\"", with: "&quot;"))\""
        }
        output += ">"
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        output += MusicXMLEdit.escape(string)
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        output += MusicXMLEdit.escape(String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        output += "</\(element)>"
    }
}

nonisolated extension String {
    func count(of pattern: String) -> Int {
        (try? NSRegularExpression(pattern: pattern))?.numberOfMatches(in: self, range: NSRange(startIndex..., in: self)) ?? 0
    }

    func firstMatch(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: 1), in: self) else { return nil }
        return String(self[range])
    }

    func lastMatch(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: self, range: NSRange(startIndex..., in: self)).last,
              let range = Range(match.range(at: 1), in: self) else { return nil }
        return String(self[range])
    }

    func replacingFirst(_ pattern: String, with replacement: String) -> String {
        guard let range = range(of: pattern, options: .regularExpression) else { return self }
        var copy = self
        copy.replaceSubrange(range, with: replacement)
        return copy
    }

    /// Every whole match of the pattern.
    func allMatches(_ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap { Range($0.range, in: self).map { String(self[$0]) } }
    }

    func removingAll(_ pattern: String) -> String {
        replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }

    func replacingMatches(of pattern: String, with transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return self }
        var result = self
        for match in regex.matches(in: self, range: NSRange(startIndex..., in: self)).reversed() {
            guard let whole = Range(match.range, in: result), let group = Range(match.range(at: 1), in: self) else { continue }
            result.replaceSubrange(whole, with: transform(String(self[group])))
        }
        return result
    }

    /// Inserts after the first of the given closing tags that occurs.
    func inserting(_ text: String, after tags: [String]) -> String {
        var copy = self
        for tag in tags {
            if let range = copy.range(of: tag, options: .backwards) {
                copy.insert(contentsOf: text, at: range.upperBound)
                return copy
            }
        }
        if let open = copy.range(of: ">") { copy.insert(contentsOf: text, at: open.upperBound) }
        return copy
    }

    func trimmingPrefixWhitespace() -> Substring {
        self.drop { $0.isWhitespace }
    }
}

nonisolated extension Substring {
    func trimmingPrefixWhitespace() -> Substring { self.drop { $0.isWhitespace } }
}

extension MusicXMLEdit {
    /// The piece's title, composer and arranger written where Large Score reads them
    /// first (`work-title`; `creator` in `identification`), replacing what was there.
    /// An empty composer or arranger removes it.
    nonisolated static func settingDetails(_ xml: String, title: String, composer: String, arranger: String) -> String {
        func escaped(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        func removing(_ pattern: String, from text: String) -> String {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return text }
            return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        var out = xml
        // The title: a fresh <work>, first in the score as MusicXML requires.
        out = removing(#"\s*<work>.*?</work>"#, from: out)
        if let open = out.range(of: #"<score-partwise\b[^>]*>"#, options: .regularExpression) {
            out.insert(contentsOf: "\n  <work>\n    <work-title>\(escaped(title))</work-title>\n  </work>", at: open.upperBound)
        }
        // The people: replaced inside <identification>, which is made when missing.
        out = removing(#"\s*<creator type="(composer|arranger)">.*?</creator>"#, from: out)
        var creators = ""
        if !escaped(composer).isEmpty { creators += "\n    <creator type=\"composer\">\(escaped(composer))</creator>" }
        if !escaped(arranger).isEmpty { creators += "\n    <creator type=\"arranger\">\(escaped(arranger))</creator>" }
        if let identification = out.range(of: #"<identification\b[^>]*>"#, options: .regularExpression) {
            out.insert(contentsOf: creators, at: identification.upperBound)
        } else if !creators.isEmpty,
                  let next = out.range(of: #"<(defaults|credit|part-list)\b"#, options: .regularExpression) {
            out.insert(contentsOf: "<identification>\(creators)\n  </identification>\n  ", at: next.lowerBound)
        }
        return out
    }
}

extension MusicXMLEdit {
    /// The field the Converter writes its own id for a piece into, so a new version
    /// finds its piece on the iPad even when the title has changed on either side.
    nonisolated static let libraryIDField = "large-score-id"

    /// The id written by `settingLibraryID`, if the file has one.
    nonisolated static func libraryID(in xml: String) -> String? {
        let pattern = #"<miscellaneous-field name="large-score-id">([^<]+)</miscellaneous-field>"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else { return nil }
        let id = xml[range].trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    /// The file with `id` as its Large Score id, replacing any id it had. Kept in
    /// `identification`'s `miscellaneous`, its last element as MusicXML orders them.
    nonisolated static func settingLibraryID(_ xml: String, id: String) -> String {
        let field = "<miscellaneous-field name=\"\(libraryIDField)\">\(id)</miscellaneous-field>"
        var out = xml
        if let old = out.range(of: #"<miscellaneous-field name="large-score-id">[^<]*</miscellaneous-field>"#, options: .regularExpression) {
            out.replaceSubrange(old, with: field)
            return out
        }
        if let misc = out.range(of: #"<miscellaneous\b[^>]*>"#, options: .regularExpression) {
            out.insert(contentsOf: "\n      " + field, at: misc.upperBound)
        } else if let end = out.range(of: "</identification>") {
            out.insert(contentsOf: "  <miscellaneous>\n      \(field)\n    </miscellaneous>\n  ", at: end.lowerBound)
        } else if let next = out.range(of: #"<(defaults|credit|part-list)\b"#, options: .regularExpression) {
            out.insert(contentsOf: "<identification>\n    <miscellaneous>\n      \(field)\n    </miscellaneous>\n  </identification>\n  ", at: next.lowerBound)
        }
        return out
    }
}

// MARK: - Keys and transposing

extension MusicXMLEdit {
    /// Key signatures from seven flats to seven sharps, as `fifths`.
    nonisolated static let keys = Array(-7...7)

    /// The key written at the start of the music (sharps positive, flats negative).
    var firstKey: Int { xml.firstMatch(#"<fifths>\s*(-?\d+)\s*</fifths>"#).flatMap(Int.init) ?? 0 }

    /// The key in force at the start of this bar.
    func key(atBar id: String) -> Int {
        guard let range = elementRange("measure", id: id) else { return firstKey }
        let firstNote = xml.range(of: #"<note[\s>]"#, options: .regularExpression, range: range)?.lowerBound ?? range.upperBound
        return Context(xml: xml, upTo: firstNote).fifths
    }

    /// The time signature in force at the start of this bar, as beats and beat type.
    func time(atBar id: String) -> (beats: Int, beatType: Int) {
        guard let range = elementRange("measure", id: id) else { return (4, 4) }
        let firstNote = xml.range(of: #"<note[\s>]"#, options: .regularExpression, range: range)?.lowerBound ?? range.upperBound
        let context = Context(xml: xml, upTo: firstNote)
        return (context.beats, context.beatType)
    }

    /// Sets the key signature from this bar on, up to the next bar that changes to a
    /// different key, and spells the notes again by it: a note with no accidental of
    /// its own takes the key's sharp or flat (or the one printed earlier in its bar),
    /// so music read with the wrong key sounds right once the key is.
    mutating func setKey(_ fifths: Int, fromBar id: String) throws {
        guard Self.keys.contains(fifths), let start = elementRange("measure", id: id) else { throw Failure.notFound }
        let old = key(atBar: id)
        let partEnd = xml.range(of: "</part>", range: start.lowerBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let tail = String(xml[start.lowerBound..<partEnd])
        var out = ""
        var cursor = tail.startIndex
        var first = true
        var stopped = false
        let keyElement = "<key><fifths>\(fifths)</fifths></key>"
        while !stopped, let open = tail.range(of: "<measure", range: cursor..<tail.endIndex),
              let close = tail.range(of: "</measure>", range: open.upperBound..<tail.endIndex) {
            out += tail[cursor..<open.lowerBound]
            var bar = String(tail[open.lowerBound..<close.upperBound])
            let written = bar.firstMatch(#"<fifths>\s*(-?\d+)\s*</fifths>"#).flatMap(Int.init)
            if !first, let written, written != old {
                // A real change of key further on: it and what follows stay.
                stopped = true
                cursor = open.lowerBound
                break
            }
            if written != nil {
                bar = bar.replacingFirst(#"<fifths>\s*-?\d+\s*</fifths>"#, with: "<fifths>\(fifths)</fifths>")
            } else if first {
                bar = Self.addAttribute(keyElement, before: ["<time", "<staves", "<part-symbol", "<instruments", "<clef", "<staff-details", "<transpose", "<directive", "<measure-style"], to: bar)
            }
            bar = Self.spelled(bar, fifths: fifths)
            out += bar
            first = false
            cursor = close.upperBound
        }
        out += tail[cursor..<tail.endIndex]
        xml.replaceSubrange(start.lowerBound..<partEnd, with: out)
    }

    /// Each note without a printed accidental takes its alteration from the key, or
    /// from an accidental printed earlier in the bar on the same line or space. A note
    /// tied from the bar before keeps its own.
    private static func spelled(_ bar: String, fifths: Int) -> String {
        // In reading order: an accidental carries to the notes after it, not before.
        var carried: [String: Int] = [:]
        var out = ""
        var cursor = bar.startIndex
        while let open = bar.range(of: #"<note[\s>]"#, options: .regularExpression, range: cursor..<bar.endIndex),
              let close = bar.range(of: "</note>", range: open.upperBound..<bar.endIndex) {
            out += bar[cursor..<open.lowerBound]
            var note = String(bar[open.lowerBound..<close.upperBound])
            cursor = close.upperBound
            if var pitch = Pitch(note) {
                let place = "\(pitch.step)\(pitch.octave)"
                if note.contains("<accidental") {
                    carried[place] = pitch.alter
                } else if !note.contains(#"<tie type="stop""#) {
                    pitch.alter = carried[place] ?? Pitch.keyAlter(pitch.step, fifths: fifths)
                    note = note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: pitch.xml)
                }
            }
            out += note
        }
        out += bar[cursor..<bar.endIndex]
        return out
    }

    /// The interval from one key to another, up or down: scale steps and semitones.
    /// From C to D up is a second (1 step, 2 semitones); down, a seventh lower.
    nonisolated static func interval(from: Int, to: Int, up: Bool) -> (steps: Int, semitones: Int) {
        let change = to - from
        var semitones = ((change * 7) % 12 + 12) % 12
        var steps = ((change * 4) % 7 + 7) % 7
        if !up, semitones != 0 || steps != 0 {
            semitones -= 12
            steps -= 7
        }
        return (steps, semitones)
    }

    /// Moves all the music to the key `to`, up or down: every note, every key
    /// signature and every chord name, with printed accidentals spelled for the new
    /// notes. A key change further on moves by the same interval.
    mutating func transpose(toKey to: Int, up: Bool) {
        let (steps, semitones) = Self.interval(from: firstKey, to: to, up: up)
        transpose(steps: steps, semitones: semitones, keyChange: to - firstKey)
    }

    /// How many fifths a key moves when the music moves this many semitones.
    nonisolated static func keyChange(semitones s: Int) -> Int {
        var change = ((s * 7) % 12 + 12) % 12
        if change > 6 { change -= 12 }
        return change
    }

    /// Up when the nearer way from one key to the other is up.
    nonisolated static func nearerIsUp(from: Int, to: Int) -> Bool {
        interval(from: from, to: to, up: true).semitones <= 6
    }

    /// Moves all the music for another instrument: the interval between them, the key
    /// with it, and the clef between bass and treble where the two read different
    /// clefs (the notes keep their pitch in the new clef).
    mutating func transpose(for transposition: Transposition) {
        let s = transposition.semitones
        if s != 0 {
            let size = abs(s)
            let numbers = [1, 2, 2, 3, 3, 4, 4, 5, 6, 6, 7, 7]
            let steps = (numbers[size % 12] - 1 + 7 * (size / 12)) * (s < 0 ? -1 : 1)
            // The key moves by the interval's fifths: up a second is two sharps more.
            transpose(steps: steps, semitones: s, keyChange: Self.keyChange(semitones: s))
        }
        xml = transposition.clefs(in: xml)
    }

    private mutating func transpose(steps: Int, semitones: Int, keyChange change: Int) {
        guard steps != 0 || semitones != 0 else { return }
        var out = xml.replacingMatches(of: #"(<note\b[\s\S]*?</note>)"#) { note in
            guard let pitch = Pitch(note) else { return note }
            let moved = pitch.transposed(steps: steps, semitones: semitones)
            var result = note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: moved.xml)
            if let name = Self.accidentalNames[moved.alter],
               let open = result.range(of: #"<accidental\b[^>]*>"#, options: .regularExpression),
               let close = result.range(of: "</accidental>", range: open.upperBound..<result.endIndex) {
                result.replaceSubrange(open.upperBound..<close.lowerBound, with: name)
            }
            return result
        }
        out = out.replacingMatches(of: #"(<fifths>\s*-?\d+\s*</fifths>)"#) { element in
            let value = element.firstMatch(#"(-?\d+)"#).flatMap(Int.init) ?? 0
            return "<fifths>\(value + change)</fifths>"
        }
        // Chord names: the root and the bass.
        for part in ["root", "bass"] {
            out = out.replacingMatches(of: "(<\(part)>[\\s\\S]*?</\(part)>)") { element in
                guard let step = element.firstMatch("<\(part)-step>\\s*([A-G])\\s*</\(part)-step>")?.first else { return element }
                let alter = element.firstMatch("<\(part)-alter>\\s*(-?\\d+(?:\\.\\d+)?)\\s*</\(part)-alter>").flatMap(Double.init).map { Int($0.rounded()) } ?? 0
                let moved = Pitch(step: step, alter: alter, octave: 4).transposed(steps: steps, semitones: semitones)
                let alterXML = moved.alter != 0 ? "<\(part)-alter>\(moved.alter)</\(part)-alter>" : ""
                // Anything else in it (text shown for the chord) stays.
                let rest = element
                    .replacingFirst("<\(part)-step\\b[^>]*>[\\s\\S]*?</\(part)-step>", with: "")
                    .replacingFirst("<\(part)-alter\\b[^>]*>[\\s\\S]*?</\(part)-alter>", with: "")
                    .replacingFirst("^<\(part)>", with: "")
                    .replacingFirst("</\(part)>$", with: "")
                return "<\(part)><\(part)-step>\(moved.step)</\(part)-step>\(alterXML)\(rest)</\(part)>"
            }
        }
        xml = out
    }

    private static let accidentalNames: [Int: String] = [-2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp"]
}

extension Pitch {
    /// Moved by `steps` letter names and `semitones` together: a transposition that
    /// keeps each note spelled as the new key spells it.
    func transposed(steps: Int, semitones: Int) -> Pitch {
        let classes = [0, 2, 4, 5, 7, 9, 11]
        let index = Pitch.steps.firstIndex(of: step)!
        let sounding = octave * 12 + classes[index] + alter + semitones
        let line = octave * 7 + index + steps
        let newOctave = Int((Double(line) / 7).rounded(.down))
        let newIndex = ((line % 7) + 7) % 7
        let newAlter = sounding - (newOctave * 12 + classes[newIndex])
        return Pitch(step: Pitch.steps[newIndex], alter: newAlter, octave: newOctave)
    }
}

// MARK: - Clefs

extension MusicXMLEdit {
    /// The clefs a part can be read in.
    enum Clef: String, CaseIterable, Identifiable {
        case treble, bass, alto, tenor
        var id: String { rawValue }
        var sign: String { switch self { case .treble: "G"; case .bass: "F"; case .alto, .tenor: "C" } }
        var line: Int { switch self { case .treble: 2; case .bass: 4; case .alto: 3; case .tenor: 4 } }

        init?(sign: String, line: Int?) {
            switch (sign, line) {
            case ("G", _): self = .treble
            case ("F", _): self = .bass
            case ("C", 4): self = .tenor
            case ("C", _): self = .alto
            default: return nil
            }
        }

        /// The middle line of the staff as a letter-name count from C0 (C0 = 0, D0 = 1…).
        var middleLine: Int {
            let signNote: Int = switch sign { case "G": 4 * 7 + 4; case "F": 3 * 7 + 3; default: 4 * 7 }
            return signNote + (3 - line) * 2
        }

        var xml: String { "<clef><sign>\(sign)</sign><line>\(line)</line></clef>" }
    }

    /// The clef in force at the start of this bar.
    func clef(atBar id: String) -> Clef {
        guard let range = elementRange("measure", id: id) else { return .treble }
        let firstNote = xml.range(of: #"<note[\s>]"#, options: .regularExpression, range: range)?.lowerBound ?? range.upperBound
        let partStart = xml.range(of: "<part ", options: .backwards, range: xml.startIndex..<range.lowerBound)?.lowerBound ?? xml.startIndex
        let before = String(xml[partStart..<firstNote])
        guard let regex = try? NSRegularExpression(pattern: #"<clef(?:\s[^>]*)?>[\s\S]*?</clef>"#),
              let match = regex.matches(in: before, range: NSRange(before.startIndex..., in: before)).last,
              let range = Range(match.range, in: before) else { return .treble }
        let last = String(before[range])
        guard let sign = last.firstMatch(#"<sign>\s*([A-Z]+)\s*</sign>"#) else { return .treble }
        return Clef(sign: sign, line: last.firstMatch(#"<line>\s*(\d)\s*</line>"#).flatMap(Int.init)) ?? .treble
    }

    /// Sets the clef from this bar on, up to the next bar that changes to another
    /// clef, keeping every note on its line or space: for a clef that was read wrong,
    /// the notes then sound as they're written on the PDF. Each note takes the key's
    /// sharp or flat on its new line, or the one printed before it in its bar.
    mutating func setClef(_ clef: Clef, fromBar id: String) throws {
        guard let start = elementRange("measure", id: id) else { throw Failure.notFound }
        let old = self.clef(atBar: id)
        let shift = clef.middleLine - old.middleLine
        // Lines whose notes were read in another clef than the one written (none found
        // at their start) aren't moved: they get their own clef, keeping their pitches.
        let wrongLines = Set(linesInTheWrongClef().map(\.bar))
        var fifths = key(atBar: id)
        let partEnd = xml.range(of: "</part>", range: start.lowerBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let tail = String(xml[start.lowerBound..<partEnd])
        var out = ""
        var cursor = tail.startIndex
        var first = true
        while let open = tail.range(of: "<measure", range: cursor..<tail.endIndex),
              let close = tail.range(of: "</measure>", range: open.upperBound..<tail.endIndex) {
            var bar = String(tail[open.lowerBound..<close.upperBound])
            let written = bar.firstMatch(#"(<clef(?:\s[^>]*)?>[\s\S]*?</clef>)"#)
            if !first, let barID = bar.firstMatch(#"<measure[^>]*\bid="([^"]+)""#), wrongLines.contains(barID) {
                break    // A line read in another clef: the proofreader asks about it.
            }
            if !first, let written,
               let sign = written.firstMatch(#"<sign>\s*([A-Z]+)\s*</sign>"#),
               Clef(sign: sign, line: written.firstMatch(#"<line>\s*(\d)\s*</line>"#).flatMap(Int.init)) != old {
                break    // A real change of clef further on: it and what follows stay.
            }
            out += tail[cursor..<open.lowerBound]
            if let f = bar.firstMatch(#"<fifths>\s*(-?\d+)\s*</fifths>"#).flatMap(Int.init) { fifths = f }
            if written != nil {
                bar = bar.replacingFirst(#"<clef(?:\s[^>]*)?>[\s\S]*?</clef>"#, with: clef.xml)
            } else if first {
                bar = Self.addAttribute(clef.xml, before: ["<staff-details", "<transpose", "<directive", "<measure-style"], to: bar)
            }
            if shift != 0 {
                bar = bar.replacingMatches(of: #"(<note\b[\s\S]*?</note>)"#) { note in
                    guard let pitch = Pitch(note) else { return note }
                    var moved = pitch.moved(shift, fifths: fifths)
                    // A printed accidental stays the one printed.
                    if let name = note.firstMatch(#"<accidental\b[^>]*>\s*([a-z-]+)\s*</accidental>"#),
                       let alter = Self.accidentalNames.first(where: { $0.value == name })?.key {
                        moved.alter = alter
                    }
                    return note.replacingFirst(#"<pitch>[\s\S]*?</pitch>"#, with: moved.xml)
                }
                // A rest placed at a height (display-step and -octave) keeps its place on
                // the staff too: left as it was, a rest read in the wrong clef floated
                // far above or below the staff in the right one.
                bar = bar.replacingMatches(of: #"(<rest\b[^>]*>[\s\S]*?</rest>)"#) { rest in
                    Self.restMoved(rest, by: shift)
                }
                bar = Self.spelled(bar, fifths: fifths)
            }
            out += bar
            first = false
            cursor = close.upperBound
        }
        out += tail[cursor..<tail.endIndex]
        xml.replaceSubrange(start.lowerBound..<partEnd, with: out)
    }

    /// A line of music whose notes sit far outside the staff in the clef written for it
    /// but on the staff in another: the recognition found no clef at the start of the
    /// line, read its pitches in one clef and wrote the clef of the line before.
    struct LineInWrongClef: Equatable {
        /// The line's first and last bars.
        var bar: String
        var lastBar: String
        var written: Clef
        var fits: Clef
    }

    /// The lines (systems, as the PDF has them) of the first part whose notes don't fit
    /// their written clef but fit another, at least four notes each.
    func linesInTheWrongClef() -> [LineInWrongClef] {
        // Each line: its bars, the clef in force at its start, and its notes' places
        // counted in letter names from C0.
        struct Line { var bars: [String] = []; var clef = Clef.treble; var places: [Int] = [] }
        var lines: [Line] = []
        var clef = Clef.treble
        var search = xml.startIndex
        let partEnd = xml.range(of: "</part>")?.lowerBound ?? xml.endIndex
        while let open = xml.range(of: "<measure", range: search..<partEnd),
              let close = xml.range(of: "</measure>", range: open.upperBound..<partEnd) {
            search = close.upperBound
            let bar = String(xml[open.lowerBound..<close.upperBound])
            guard let id = bar.firstMatch(#"<measure[^>]*\bid="([^"]+)""#) else { continue }
            let firstNote = bar.range(of: "<note")?.lowerBound ?? bar.endIndex
            let head = String(bar[bar.startIndex..<firstNote])
            if let written = head.firstMatch(#"(<clef(?:\s[^>]*)?>[\s\S]*?</clef>)"#),
               let sign = written.firstMatch(#"<sign>\s*([A-Z]+)\s*</sign>"#),
               let c = Clef(sign: sign, line: written.firstMatch(#"<line>\s*(\d)\s*</line>"#).flatMap(Int.init)) { clef = c }
            if lines.isEmpty || head.contains(#"new-system="yes""#) || head.contains(#"new-page="yes""#) {
                lines.append(Line(clef: clef))
            }
            lines[lines.count - 1].bars.append(id)
            for note in bar.allMatches(#"<note\b[\s\S]*?</note>"#) where !note.contains("<rest") {
                if let pitch = Pitch(note), let index = Pitch.steps.firstIndex(of: pitch.step) {
                    lines[lines.count - 1].places.append(pitch.octave * 7 + index)
                }
            }
            // A clef later in the bar is in force from the next bar on.
            if let written = bar.lastMatch(#"(<clef(?:\s[^>]*)?>[\s\S]*?</clef>)"#),
               let sign = written.firstMatch(#"<sign>\s*([A-Z]+)\s*</sign>"#),
               let c = Clef(sign: sign, line: written.firstMatch(#"<line>\s*(\d)\s*</line>"#).flatMap(Int.init)) { clef = c }
        }
        return lines.compactMap { line in
            guard line.places.count >= 4, let first = line.bars.first, let last = line.bars.last else { return nil }
            let sorted = line.places.sorted()
            let median = sorted[sorted.count / 2]
            // The staff spans four letter names either side of its middle line; low or
            // high brass parts sit a ledger line or two off it, so only a line whose
            // middle note is more than two ledger lines off counts, and another clef
            // must put it on the staff, well nearer the middle.
            let off = abs(median - line.clef.middleLine)
            guard off > 8 else { return nil }
            let fitting = Clef.allCases.filter { $0 != line.clef && abs(median - $0.middleLine) <= 4 && off - abs(median - $0.middleLine) >= 6 }
            guard let best = fitting.min(by: { abs(median - $0.middleLine) < abs(median - $1.middleLine) }) else { return nil }
            return LineInWrongClef(bar: first, lastBar: last, written: line.clef, fits: best)
        }
    }

    /// Writes this clef at the start of a line without moving its notes (they were read
    /// in this clef), and the clef that was in force again after the line, so what
    /// follows stays as it was.
    mutating func setLineClef(_ line: LineInWrongClef) throws {
        guard let start = elementRange("measure", id: line.bar) else { throw Failure.notFound }
        var bar = String(xml[start])
        bar = Self.writingClef(line.fits, in: bar)
        xml.replaceSubrange(start, with: bar)
        guard let last = elementRange("measure", id: line.lastBar),
              let nextOpen = xml.range(of: "<measure", range: last.upperBound..<xml.endIndex),
              !xml[last.upperBound..<nextOpen.lowerBound].contains("</part>"),
              let nextClose = xml.range(of: "</measure>", range: nextOpen.upperBound..<xml.endIndex) else { return }
        var next = String(xml[nextOpen.lowerBound..<nextClose.upperBound])
        let firstNote = next.range(of: "<note")?.lowerBound ?? next.endIndex
        guard !next[next.startIndex..<firstNote].contains("<clef") else { return }
        next = Self.writingClef(line.written, in: next)
        xml.replaceSubrange(nextOpen.lowerBound..<nextClose.upperBound, with: next)
    }

    /// The bar with this clef before its first note: an existing one replaced, else
    /// added to its attributes.
    static func writingClef(_ clef: Clef, in bar: String) -> String {
        let firstNote = bar.range(of: "<note")?.lowerBound ?? bar.endIndex
        if let existing = bar.range(of: #"<clef(?:\s[^>]*)?>[\s\S]*?</clef>"#, options: .regularExpression),
           existing.upperBound <= firstNote {
            var copy = bar
            copy.replaceSubrange(existing, with: clef.xml)
            return copy
        }
        return addAttribute(clef.xml, before: ["<staff-details", "<transpose", "<directive", "<measure-style"], to: bar)
    }

    /// A rest's display position moved by this many lines and spaces (letter names).
    static func restMoved(_ rest: String, by shift: Int) -> String {
        guard shift != 0,
              let step = rest.firstMatch(#"<display-step>\s*([A-G])\s*</display-step>"#)?.first,
              let octave = rest.firstMatch(#"<display-octave>\s*(-?\d+)\s*</display-octave>"#).flatMap(Int.init),
              let index = Pitch.steps.firstIndex(of: step) else { return rest }
        let moved = octave * 7 + index + shift
        let newOctave = Int((Double(moved) / 7).rounded(.down))
        let newStep = Pitch.steps[moved - newOctave * 7]
        return rest
            .replacingFirst(#"<display-step>\s*[A-G]\s*</display-step>"#, with: "<display-step>\(newStep)</display-step>")
            .replacingFirst(#"<display-octave>\s*-?\d+\s*</display-octave>"#, with: "<display-octave>\(newOctave)</display-octave>")
    }
}
