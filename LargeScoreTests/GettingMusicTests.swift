import Testing
import Foundation
import SwiftData
@testable import LargeScore

private func file(_ name: String = "evening-air-quartet.musicxml") throws -> MusicFile {
    let url = try #require(Bundle.main.url(forResource: name, withExtension: nil))
    return try MusicFile.read(try Data(contentsOf: url), fileName: "q.musicxml")
}

private func part(_ id: String, _ name: String) -> ScorePart {
    ScorePart(id: id, name: name)
}

@MainActor
struct PartChoiceTests {
    @Test func oneMatchSaysTheInstrument() throws {
        let quartet = try file()
        let pick = try #require(PartChoice.suggest(quartet.parts, instruments: [.bassoon], myPart: 3))
        #expect(pick.part.id == "P3")
        #expect(pick.reason == .instrument(.bassoon))
        #expect(pick.reason?.text == "Chosen for your bassoon")
    }

    @Test func severalMatchesFollowMyPart() {
        let parts = [part("P1", "Trombone 1"), part("P2", "Trombone 2"), part("P3", "Trombone 3"), part("P4", "Tuba")]
        let second = PartChoice.suggest(parts, instruments: [.trombone], myPart: 2)
        #expect(second?.part.id == "P2")
        #expect(second?.reason == .numbered(2, of: 3))
        #expect(second?.reason?.text == "Part 2 of 3")
        // My Part past the parts there are: the last of them.
        #expect(PartChoice.suggest(parts, instruments: [.trombone], myPart: 4)?.part.id == "P3")
    }

    @Test func onlyPartHasNoReason() {
        let pick = PartChoice.suggest([part("P1", "Voice")], instruments: [.trombone], myPart: 1)
        #expect(pick?.part.id == "P1")
        #expect(pick?.reason == nil)
        #expect(PartChoice.suggest([part("P1", "Flute"), part("P2", "Oboe")], instruments: [.trombone], myPart: 1) == nil)
    }

    @Test func sessionSaysWhatWillHappen() throws {
        let quartet = try file()
        let fresh = ImportSession(files: [quartet], failures: [], instruments: [.bassoon], library: [])
        #expect(fresh.candidates[0].outcome == .new)
        #expect(fresh.candidates[0].pick == .instrument(.bassoon))
        #expect(fresh.origin == .picked)

        let waiting = ImportSession(files: [quartet], failures: [], instruments: [.violin], library: [], origin: .largeScoreFolder)
        #expect(waiting.candidates[0].outcome == .choosePart)
        #expect(waiting.origin == .largeScoreFolder)

        let existing = Score(file: quartet, parts: [quartet.parts[0]])
        let again = ImportSession(files: [quartet], failures: [], instruments: [.bassoon], library: [existing])
        #expect(again.candidates[0].outcome == .replaces("Evening Air for Four"))
        #expect(again.candidates[0].pick == nil) // the piece's own part was kept
        again.candidates[0].replace = false
        #expect(again.candidates[0].outcome == .new)
    }

    @Test func everyFileFailedIsDone() {
        let session = ImportSession(files: [], failures: [ImportSession.Failure(fileName: "Song.pdf", reason: .pdf)],
                                    instruments: [.bassoon], library: [])
        #expect(session.onlyFailures)
        #expect(!session.isReady)
    }

    @Test func failureMessagesSayWhatToDo() {
        for failure in [MusicFile.Failure.notMusicXML, .timewise, .damaged, .pdf, .unreadable, .noParts] {
            let text = String(localized: failure.message)
            #expect(!text.contains("MusicXML file"))
            #expect(!text.contains("Audiveris"))
            #expect(!text.isEmpty)
        }
        #expect(String(localized: MusicFile.Failure.pdf.message) == "This is a PDF. Convert it with Large Score Converter on a Mac first.")
    }
}

struct MusicFolderStatusTests {
    @Test func lonePDFsAreThoseWithoutMusic() {
        let names = ["Song.pdf", "Song.musicxml", "Alone.pdf", ".Later.pdf.icloud", "Later.mxl", "Waltz.PDF", "notes.txt"]
        #expect(MusicFolder.lonePDFs(among: names) == ["Alone.pdf", "Waltz.PDF"])
        #expect(MusicFolder.lonePDFs(among: [".Cloud.pdf.icloud"]) == ["Cloud.pdf"])
        #expect(MusicFolder.lonePDFs(among: []) == [])
    }

    @Test func scanFindsLonePDFs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("%PDF".utf8).write(to: folder.appendingPathComponent("Song.pdf"))
        try Data("<score-partwise/>".utf8).write(to: folder.appendingPathComponent("Waltz.musicxml"))
        try Data("%PDF".utf8).write(to: folder.appendingPathComponent("Waltz.pdf"))
        let scan = await MusicFolder.scan(folder, seen: [:])
        #expect(scan.lonePDFs == ["Song.pdf"])
        #expect(scan.changed.map(\.lastPathComponent) == ["Waltz.musicxml"])
    }

    @MainActor
    @Test func problemLinesNameTheDevice() {
        #expect(MusicFolder.Problem.iCloudOff.line(mac: false).contains("only on this iPad"))
        #expect(MusicFolder.Problem.iCloudOff.line(mac: true).contains("only on this Mac"))
        #expect(MusicFolder.Problem.waiting(1).line(mac: false).hasPrefix("1 file"))
        #expect(MusicFolder.Problem.waiting(3).line(mac: false).hasPrefix("3 files"))
    }
}

struct DeletePromiseTests {
    @Test func onePromiseForHowTheLibraryIsKept() {
        #expect(DeletePromise.text(pieces: 1, leaving: [], syncing: true, mac: false)
                == "The piece and your notes on it are removed from your library on every device.")
        #expect(DeletePromise.text(pieces: 1, leaving: [], syncing: false, mac: false).hasSuffix("from this iPad."))
        #expect(DeletePromise.text(pieces: 1, leaving: [], syncing: false, mac: true).hasSuffix("from this Mac."))
        #expect(!DeletePromise.text(pieces: 2, leaving: [], syncing: false, mac: true).contains("iPad"))
    }

    @Test func namesTheProgrammesItLeaves() {
        let one = DeletePromise.text(pieces: 1, leaving: ["Thursday Rehearsal"], syncing: true, mac: false)
        #expect(one.hasSuffix("It also leaves Thursday Rehearsal."))
        let many = DeletePromise.text(pieces: 2, leaving: ["Concert", "Thursday Rehearsal"], syncing: true, mac: false)
        #expect(many.hasSuffix("They also leave Concert and Thursday Rehearsal."))
    }
}

@MainActor
struct RemovedFromProgrammeTests {
    @Test func deletedPieceIsNotedOnceInEachProgramme() throws {
        let container = try ModelContainer(for: Score.self, Programme.self, ProgrammeEntry.self, Annotation.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        var named = try file()
        named.title = "Nimrod"
        let score = Score(file: named, parts: [named.parts[2]])
        context.insert(score)
        let thursday = Programme(name: "Thursday")
        let concert = Programme(name: "Concert")
        context.insert(thursday)
        context.insert(concert)
        thursday.append([score, score])   // an encore
        concert.append([score])
        try context.save()
        #expect(score.programmeNames == ["Concert", "Thursday"])

        score.leaveProgrammes()
        context.delete(score)
        try context.save()
        #expect(thursday.removedList == ["Nimrod"])
        #expect(concert.removedList == ["Nimrod"])
        #expect(thursday.orderedEntries.isEmpty)
    }

    @Test func fileNamesReadAsUntitled() {
        #expect(PieceTitle.shown("converted-by-audiveris") == "Untitled piece")
        #expect(PieceTitle.shown("Evening Air for Four") == "Evening Air for Four")
    }
}

struct RoundEndTests {
    @Test func roundEndAddsAFifthOfTheRadius() {
        #expect(abs(PillShape.roundEnd(14) - 14 * (1 - Double.pi / 4)) < 0.0001)
        #expect(abs(PillShape.roundEnd(32) - 6.867) < 0.01)
        #expect(PillShape.roundEnd(0) == 0)
    }
}
