import Foundation
import AppKit

/// One PDF (or one piece of a PDF) on its way to the library.
nonisolated struct Job: Identifiable, Codable, Equatable, Sendable {
    enum State: Codable, Equatable, Sendable {
        case waiting
        case converting
        case ready
        case failed(String)
        case sent
        /// Stopped with Stop Converting; Try Again starts it afresh.
        case cancelled
    }

    /// Why a conversion failed, for what the state page suggests.
    enum Failure: String, Codable, Sendable {
        case unreadablePDF, notStarted, noMusic, notSaved
    }

    var id = UUID()
    var title: String
    var state: State = .waiting
    var added = Date()
    /// The file name it was last sent under, so a send under a new title takes the
    /// old files away instead of leaving a second copy for the iPad.
    var sentName: String?
    /// Typed in the piece window; nil until typed (the music's own is used then).
    var composer: String?
    var arranger: String?
    /// "Checked Against the PDF", kept with the piece.
    var checked: Bool = false
    /// When it was last sent.
    var sentVersion: Date?
    /// When the music or its details last changed.
    var changedAt: Date?
    var failure: Failure?

    init(id: UUID = UUID(), title: String, state: State = .waiting) {
        self.id = id
        self.title = title
        self.state = state
    }

    var isConverted: Bool { state == .ready || state == .sent }

    /// Fixed after it was sent: the library has the older version.
    var changedSinceSent: Bool {
        guard state == .sent, let changedAt else { return false }
        return changedAt > (sentVersion ?? .distantPast)
    }

    mutating func markChanged(at date: Date = Date()) { changedAt = date }

    /// What Remove says before it removes the piece.
    var removalMessage: String {
        switch state {
        case .sent: String(localized: "Your fixes are removed from this Mac. The copy in the library stays.")
        case .ready: String(localized: "Your fixes are removed from this Mac.")
        case .converting: String(localized: "Converting stops, and the PDF is removed from this Mac.")
        case .waiting, .failed, .cancelled: String(localized: "The PDF is removed from this Mac.")
        }
    }

    // Every field but the first ones may be missing in a list saved by an older version.
    private enum CodingKeys: String, CodingKey {
        case id, title, state, added, sentName, composer, arranger, checked, sentVersion, changedAt, failure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        state = (try? c.decode(State.self, forKey: .state)) ?? .waiting
        added = try c.decodeIfPresent(Date.self, forKey: .added) ?? Date()
        sentName = try c.decodeIfPresent(String.self, forKey: .sentName)
        composer = try c.decodeIfPresent(String.self, forKey: .composer)
        arranger = try c.decodeIfPresent(String.self, forKey: .arranger)
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        sentVersion = try c.decodeIfPresent(Date.self, forKey: .sentVersion)
        changedAt = try c.decodeIfPresent(Date.self, forKey: .changedAt)
        failure = try? c.decodeIfPresent(Failure.self, forKey: .failure)
    }
}

/// The sidebar's groups.
nonisolated enum JobGroup: CaseIterable, Sendable {
    case new, toCheck, inLibrary

    static func of(_ job: Job) -> JobGroup {
        switch job.state {
        case .waiting, .converting, .failed, .cancelled: .new
        case .ready: .toCheck
        // Fixed after sending: to check and send again.
        case .sent: job.changedSinceSent ? .toCheck : .inLibrary
        }
    }

    /// The groups with pieces in them, in order, each in the list's order.
    static func sections(of jobs: [Job]) -> [(group: JobGroup, jobs: [Job])] {
        var members: [JobGroup: [Job]] = [:]
        for job in jobs { members[of(job), default: []].append(job) }
        return allCases.compactMap { group in members[group].map { (group, $0) } }
    }
}

/// Why nothing can be converted at all, shown above the list with what to do.
enum ReaderProblem: Equatable, Sendable {
    case readerMissing, needsRosetta

    var message: String {
        switch self {
        case .readerMissing: String(localized: "The music reader is missing from this copy of Large Score Converter. Download it again.")
        case .needsRosetta: String(localized: "Converting needs Rosetta, which isn't installed on this Mac. Install Rosetta, then come back to this window.")
        }
    }

    var actionTitle: String {
        switch self {
        case .readerMissing: String(localized: "Download")
        case .needsRosetta: String(localized: "Install Rosetta")
        }
    }

    var actionURL: URL {
        switch self {
        case .readerMissing: Support.downloadURL
        case .needsRosetta: Support.rosettaURL
        }
    }
}

/// A running conversion, so it can be stopped from the main thread.
nonisolated final class Conversion: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// False when it was cancelled before the process started.
    func started(_ process: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return false }
        self.process = process
        return true
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = process
        lock.unlock()
        guard let process, process.isRunning else { return }
        process.terminate()
        // Java may take its time over a polite request.
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

/// The PDFs dropped on the window, converted one at a time with Audiveris. Each job
/// keeps its files in its own folder under Application Support:
/// `original.pdf`, then `music.musicxml` once converted (and fixed).
@MainActor
final class ConversionQueue: ObservableObject {
    @Published private(set) var jobs: [Job] = [] {
        didSet { rebuild() }
    }
    /// Why nothing can be converted at all, shown above the list.
    @Published private(set) var problem: ReaderProblem?
    /// The groups of the sidebar and where each job is, worked out once per change.
    private(set) var sections: [(group: JobGroup, jobs: [Job])] = []
    private var index: [UUID: Int] = [:]
    /// The piece chosen in the window, for Help › Send Log.
    var selectedID: UUID?
    private var current: (id: UUID, run: Conversion)?
    /// The last music read for the window, so a redraw doesn't read the file again.
    private var musicCache: (id: UUID, xml: String?)?

    /// The Audiveris inside this app (release builds carry one in Contents/Helpers),
    /// else one in Applications. `AUDIVERIS` names another, which the tests use for a
    /// stand-in.
    nonisolated static var audiveris: URL {
        if let other = ProcessInfo.processInfo.environment["AUDIVERIS"] { return URL(fileURLWithPath: other) }
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Audiveris.app/Contents/MacOS/Audiveris")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        return URL(fileURLWithPath: "/Applications/Audiveris.app/Contents/MacOS/Audiveris")
    }

    /// Application Support's "Large Score Converter"; `LARGESCORE_CONVERTER_HOME`
    /// names another, for the tests.
    nonisolated static var home: URL {
        if let other = ProcessInfo.processInfo.environment["LARGESCORE_CONVERTER_HOME"] {
            return URL(fileURLWithPath: other, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Large Score Converter", isDirectory: true)
    }

    /// The folder in iCloud Drive the iPad reads.
    /// Large Score's own folder in iCloud Drive ("Large Score", read by every Large
    /// Score app by itself), once iCloud has brought it to this Mac; until then the
    /// "Large Score" folder made in iCloud Drive itself, which the apps read when it's
    /// chosen in their Settings. `LARGESCORE_LIBRARY_FOLDER` names another, for the tests.
    nonisolated static var libraryFolder: URL {
        if let other = ProcessInfo.processInfo.environment["LARGESCORE_LIBRARY_FOLDER"] {
            return URL(fileURLWithPath: other, isDirectory: true)
        }
        let mobile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents", isDirectory: true)
        let own = mobile.appendingPathComponent("iCloud~com~kvds~LargeScore/Documents", isDirectory: true)
        if FileManager.default.fileExists(atPath: own.path) { return own }
        return mobile.appendingPathComponent("com~apple~CloudDocs/Large Score", isDirectory: true)
    }

    /// Whether music sent now reaches the apps without a folder being chosen.
    nonisolated static var sendsToOwnFolder: Bool { libraryFolder.path.contains("iCloud~com~kvds~LargeScore") }

    /// Tesseract's English data, which Audiveris needs to read words: the copy inside
    /// this app first, then the one the old Mac Pro script downloaded.
    nonisolated static func tessdataFolder(resources: URL? = Bundle.main.resourceURL,
                                           home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let candidates = [resources?.appendingPathComponent("tessdata", isDirectory: true),
                          home.appendingPathComponent("Library/Application Support/LargeScoreConverter/tessdata", isDirectory: true)]
        return candidates.compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("eng.traineddata").path)
        }
    }

    private static var listURL: URL { home.appendingPathComponent("pieces.json") }

    init() {
        load()
        // A conversion cut off by quitting starts again.
        for index in jobs.indices where jobs[index].state == .converting { jobs[index].state = .waiting }
        runNext()
    }

    func folder(of job: Job) -> URL { Self.home.appendingPathComponent(job.id.uuidString, isDirectory: true) }
    func pdf(of job: Job) -> URL { folder(of: job).appendingPathComponent("original.pdf") }
    func music(of job: Job) -> URL { folder(of: job).appendingPathComponent("music.musicxml") }

    func job(_ id: UUID?) -> Job? {
        guard let id, let position = index[id] else { return nil }
        return jobs[position]
    }

    /// The music for the window, read once per piece and version.
    func musicXML(of job: Job) -> String? {
        // A miss is kept too: an unreadable file isn't read again on every redraw
        // (Try Again and a new conversion clear it).
        if let cached = musicCache, cached.id == job.id { return cached.xml }
        let xml = (try? Data(contentsOf: music(of: job))).map { String(decoding: $0, as: UTF8.self) }
        musicCache = (job.id, xml)
        return xml
    }

    /// The pieces converted before this one.
    func waiting(before job: Job) -> [Job] {
        guard let position = index[job.id] else { return [] }
        return jobs[..<position].filter { $0.state == .waiting || $0.state == .converting }
    }

    private func rebuild() {
        sections = JobGroup.sections(of: jobs)
        index = Dictionary(uniqueKeysWithValues: jobs.enumerated().map { ($1.id, $0) })
    }

    // MARK: Adding

    func choosePDFs() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.message = String(localized: "Choose the PDFs to convert.")
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    /// Copies the PDFs in, so the originals can be moved or deleted. Returns the new
    /// jobs' ids; anything that isn't a PDF is left out.
    @discardableResult
    func add(_ urls: [URL]) -> [UUID] {
        var added: [UUID] = []
        for url in Drop.split(urls).pdfs {
            var job = Job(title: url.deletingPathExtension().lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder(of: job), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: pdf(of: job))
            } catch {
                job.state = .failed(String(localized: "The PDF couldn't be read."))
                job.failure = .unreadablePDF
            }
            jobs.append(job)
            added.append(job.id)
        }
        save()
        runNext()
        return added
    }

    /// Removes the piece and its fixes from this Mac, stopping it first if it's
    /// being converted. What was sent stays in the library.
    func remove(_ job: Job) {
        if current?.id == job.id { current?.run.cancel() }
        if musicCache?.id == job.id { musicCache = nil }
        try? FileManager.default.removeItem(at: folder(of: job))
        jobs.removeAll { $0.id == job.id }
        save()
    }

    func retry(_ job: Job) {
        if musicCache?.id == job.id { musicCache = nil }
        update(job.id) { $0.state = .waiting; $0.failure = nil }
        runNext()
    }

    /// Stops the conversion of this piece.
    func cancel(_ job: Job) {
        guard current?.id == job.id else { return }
        current?.run.cancel()
        update(job.id) { $0.state = .cancelled }
    }

    /// Tries again after something outside the app changed (Rosetta installed, the
    /// app downloaded again): called when the app comes to the front.
    func recheck() {
        if problem != nil { runNext() }
    }

    // MARK: Converting

    /// One piece Audiveris wrote: its music, and the title read from it, if any.
    nonisolated struct Converted: Sendable {
        var xml: String
        var title: String?
    }

    nonisolated enum Outcome: Sendable {
        case pieces([Converted])
        case failed(Job.Failure)
        case needsRosetta
    }

    private func runNext() {
        guard current == nil, let job = jobs.first(where: { $0.state == .waiting }) else { return }
        if let problem = Self.readerProblem() {
            self.problem = problem
            return
        }
        problem = nil
        let run = Conversion()
        current = (job.id, run)
        update(job.id) { $0.state = .converting }
        // Converting a long piece on the Mac Pro takes many minutes: the Mac stays
        // awake until it's done.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Converting a PDF to music")
        let pdf = pdf(of: job)
        Task {
            let outcome = await Self.convert(pdf, run: run)
            ProcessInfo.processInfo.endActivity(activity)
            current = nil
            finish(job.id, outcome, cancelled: run.isCancelled)
            runNext()
        }
    }

    private func finish(_ id: UUID, _ outcome: Outcome, cancelled: Bool) {
        guard let job = job(id) else { return }  // removed meanwhile
        if musicCache?.id == id { musicCache = nil }
        if cancelled {
            update(id) { $0.state = .cancelled }
            return
        }
        switch outcome {
        case .needsRosetta:
            update(id) { $0.state = .waiting }
            problem = .needsRosetta
        case .failed(let failure):
            update(id) { $0.state = .failed(Self.message(failure)); $0.failure = failure }
            Self.announce(String(localized: "\(job.title) couldn't be converted."))
        case .pieces(let pieces):
            let titles = Self.pieceTitles(pdfName: job.title, read: pieces.map(\.title))
            do {
                try Data(pieces[0].xml.utf8).write(to: music(of: job), options: .atomic)
            } catch {
                update(id) { $0.state = .failed(Self.message(.notSaved)); $0.failure = .notSaved }
                return
            }
            update(id) { $0.state = .ready; $0.title = titles[0] }
            // A PDF with several pieces or movements: each its own piece, after the first.
            var position = (index[id] ?? jobs.count - 1) + 1
            for (piece, title) in zip(pieces.dropFirst(), titles.dropFirst()) {
                var other = Job(title: title, state: .ready)
                do {
                    try FileManager.default.createDirectory(at: folder(of: other), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: pdf(of: job), to: pdf(of: other))
                    try Data(piece.xml.utf8).write(to: music(of: other), options: .atomic)
                } catch {
                    other.state = .failed(Self.message(.notSaved))
                    other.failure = .notSaved
                }
                jobs.insert(other, at: min(position, jobs.count))
                position += 1
            }
            save()
            _ = NSApp?.requestUserAttention(.informationalRequest)
            Self.announce(pieces.count == 1
                ? String(localized: "\(titles[0]) is ready to check.")
                : String(localized: "\(job.title): \(pieces.count) pieces are ready to check."))
        }
    }

    nonisolated static func message(_ failure: Job.Failure) -> String {
        switch failure {
        case .unreadablePDF: String(localized: "The PDF couldn't be read.")
        case .notStarted: String(localized: "The music reader didn't start. Quit Large Score Converter, open it again, then Try Again.")
        case .noMusic: String(localized: "No music could be read in this PDF.")
        case .notSaved: String(localized: "The music couldn't be saved on this Mac.")
        }
    }

    /// The titles of the pieces one PDF gave: the PDF's name when there is one piece;
    /// otherwise each piece's own title, else "PDF name, 2", "PDF name, 3"…
    nonisolated static func pieceTitles(pdfName: String, read: [String?]) -> [String] {
        guard read.count > 1 else { return [pdfName] }
        return read.enumerated().map { number, title in
            let own = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Audiveris often names a movement after the PDF ("Name.mvt2"): no title of its own.
            if !own.isEmpty, !own.lowercased().hasPrefix(pdfName.lowercased()) { return own }
            return number == 0 ? pdfName : String(localized: "\(pdfName), \(number + 1)")
        }
    }

    /// Audiveris can't run at all: missing, or an Intel program on Apple silicon
    /// without Rosetta.
    nonisolated static func readerProblem() -> ReaderProblem? {
        let reader = audiveris
        guard FileManager.default.isExecutableFile(atPath: reader.path) else { return .readerMissing }
        let app = reader.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let architectures = app.pathExtension == "app" ? Bundle(url: app)?.executableArchitectures?.map(\.intValue) : nil
        if needsRosetta(appleSilicon: isAppleSilicon, rosettaInstalled: rosettaInstalled, architectures: architectures) {
            return .needsRosetta
        }
        return nil
    }

    /// Whether a program of these architectures (nil: unknown, a script) needs Rosetta here.
    nonisolated static func needsRosetta(appleSilicon: Bool, rosettaInstalled: Bool, architectures: [Int]?) -> Bool {
        guard appleSilicon, !rosettaInstalled, let architectures else { return false }
        return !architectures.contains(NSBundleExecutableArchitectureARM64)
    }

    nonisolated static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    nonisolated static var rosettaInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }

    /// Runs Audiveris on one PDF, off the main thread: every piece it wrote, in order,
    /// or why there are none.
    nonisolated static func convert(_ pdf: URL, run: Conversion = Conversion()) async -> Outcome {
        await Task.detached(priority: .utility) { () -> Outcome in
            let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let process = Process()
            process.executableURL = audiveris
            // As the Mac Pro's converter script: Leland, MuseScore's music font, reads
            // MuseScore parts (Bravura missed every whole note), and a busy page on a
            // slow Mac needs up to 20 minutes a step.
            process.arguments = ["-batch", "-export",
                                 "-option", "org.audiveris.omr.ui.symbol.MusicFont.defaultMusicFamily=Leland",
                                 "-option", "org.audiveris.omr.Main.sheetStepTimeOut=1200",
                                 "-output", work.path, "--", pdf.path]
            var environment = ProcessInfo.processInfo.environment
            if environment["TESSDATA_PREFIX"] == nil, let tessdata = tessdataFolder() {
                environment["TESSDATA_PREFIX"] = tessdata.path
            }
            // A background tool: no Dock icon, no window, never taking focus. Without
            // this every conversion made Java a front app, and Finder came forward.
            let quiet = "-Djava.awt.headless=true -Dapple.awt.UIElement=true"
            environment["JAVA_TOOL_OPTIONS"] = [environment["JAVA_TOOL_OPTIONS"], quiet].compactMap { $0 }.joined(separator: " ")
            process.environment = environment
            let log = home.appendingPathComponent("audiveris.log")
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
            if let handle = try? FileHandle(forWritingTo: log) {
                handle.seekToEndOfFile()
                process.standardOutput = handle
                process.standardError = handle
            }
            guard run.started(process) else { return .failed(.notStarted) }
            do {
                try process.run()
                if run.isCancelled { process.terminate() }
                process.waitUntilExit()
            } catch {
                if needsRosetta(appleSilicon: isAppleSilicon, rosettaInstalled: rosettaInstalled, architectures: []) {
                    return .needsRosetta
                }
                return .failed(.notStarted)
            }
            if run.isCancelled { return .failed(.notStarted) }
            // Audiveris names its output after the PDF, but may tidy the name; a PDF of
            // several pieces or movements gives one file each ("name.mvt1.mxl", …).
            let made = (FileManager.default.enumerator(at: work, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL } ?? [])
                .filter { $0.pathExtension.lowercased() == "mxl" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let pieces: [Converted] = made.compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let file = try? MusicFile.read(data, fileName: "") else { return nil }
                return Converted(xml: file.xml, title: file.title.isEmpty ? nil : file.title)
            }
            return pieces.isEmpty ? .failed(.noMusic) : .pieces(pieces)
        }.value
    }

    static func announce(_ text: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(element: app.mainWindow ?? app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Fixes and sending

    /// Keeps a fix at once. A change after sending shows as "Changed since sent".
    func saveFixes(_ xml: String, for job: Job) {
        let url = music(of: job)
        let known = musicCache?.id == job.id ? musicCache?.xml ?? nil : (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
        guard known != xml else { return }
        try? Data(xml.utf8).write(to: url, options: .atomic)
        musicCache = (job.id, xml)
        // Bars marked Looks Right are the checker's own notes, not a change to the music.
        if let known, FixModel.removingPassed(known) == FixModel.removingPassed(xml) { return }
        update(job.id) { $0.markChanged() }
    }

    func markChanged(_ id: UUID) {
        update(id) { $0.markChanged() }
    }

    /// Puts the music and its PDF in the Large Score folder in iCloud Drive, where the
    /// iPad picks them up. Checked music says so, and the iPad drops its "Check against
    /// the PDF" mark. The new files are written before the old name's are taken away.
    /// Nil when it worked, otherwise what went wrong and what to do.
    func send(_ job: Job, xml: String, checked: Bool) -> String? {
        let fm = FileManager.default
        let folder = Self.libraryFolder
        let cloud = folder.deletingLastPathComponent()
        guard fm.fileExists(atPath: cloud.path) else {
            return String(localized: "iCloud Drive is off on this Mac. Turn it on in System Preferences, Apple ID, iCloud.")
        }
        let name = Self.freeName(for: job, in: folder)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // The job's id goes with the music: the iPad finds the piece by it, whatever
            // the title has become on either side.
            let marked = MusicXMLEdit.settingLibraryID(xml, id: job.id.uuidString)
            let text = checked ? Self.markChecked(marked) : marked
            // The PDF first: the iPad pairs a PDF that arrives with music already there.
            try Self.place(copyOf: pdf(of: job), at: folder.appendingPathComponent(name + ".pdf"))
            try Data(text.utf8).write(to: folder.appendingPathComponent(name + ".musicxml"), options: .atomic)
        } catch {
            return String(localized: "The music couldn't be saved to iCloud Drive: \(Self.plainReason(error)). Check that iCloud Drive is on in System Preferences, then Send Again.")
        }
        // Only now, with the new files there, the old name's go.
        if let old = job.sentName, old != name {
            for kind in ["musicxml", "pdf"] {
                let url = folder.appendingPathComponent(old + "." + kind)
                if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
            }
        }
        update(job.id) {
            $0.state = .sent
            $0.sentName = name
            $0.sentVersion = Date()
            $0.checked = checked
        }
        return nil
    }

    /// Copies a file over another without a moment where neither is there.
    nonisolated static func place(copyOf source: URL, at target: URL) throws {
        let fm = FileManager.default
        let part = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
        try fm.copyItem(at: source, to: part)
        do {
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: part)
            } else {
                try fm.moveItem(at: part, to: target)
            }
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
    }

    /// Why a file couldn't be written, in words for the person sending.
    nonisolated static func plainReason(_ error: Error) -> String {
        let code = (error as? CocoaError)?.code
        switch code {
        case .fileWriteOutOfSpace?:
            return String(localized: "there isn't enough free space")
        case .fileWriteNoPermission?, .fileReadNoPermission?:
            return String(localized: "this Mac didn't allow it to be written")
        case .fileWriteVolumeReadOnly?:
            return String(localized: "the folder can't be written to")
        case .fileNoSuchFile?, .fileReadNoSuchFile?:
            return String(localized: "the piece's PDF is missing on this Mac")
        default:
            if (error as NSError).domain == NSPOSIXErrorDomain, (error as NSError).code == Int(ENOSPC) {
                return String(localized: "there isn't enough free space")
            }
            return String(localized: "the file couldn't be written")
        }
    }

    /// Sends the piece again as it is now, with the details kept with it.
    func sendAgain(_ job: Job) -> String? {
        guard let stored = musicXML(of: job) ?? (try? Data(contentsOf: music(of: job))).map({ String(decoding: $0, as: UTF8.self) }) else {
            return String(localized: "The music couldn't be read.")
        }
        // The library gets the music without the Looks Right marks.
        let xml = FixModel.removingPassed(stored)
        let file = try? MusicFile.read(Data(xml.utf8), fileName: job.title + ".musicxml")
        let details = MusicXMLEdit.settingDetails(xml, title: job.title, composer: job.composer ?? file?.composer ?? "",
                                                  arranger: job.arranger ?? file?.arranger ?? "")
        return send(job, xml: details, checked: job.checked)
    }

    /// The title's file name, unless another piece was sent under it: then "Title 2",
    /// "Title 3"… Two pieces of the same name never overwrite each other.
    nonisolated static func freeName(for job: Job, in folder: URL) -> String {
        let base = fileName(job.title)
        var name = base
        var number = 2
        while true {
            let url = folder.appendingPathComponent(name + ".musicxml")
            guard let data = FileManager.default.contents(atPath: url.path) else { return name }
            let owner = MusicXMLEdit.libraryID(in: String(decoding: data, as: UTF8.self))
            // Ours, or a file from before ids were written (sent by this Mac as before).
            if owner == nil || owner == job.id.uuidString { return name }
            name = "\(base) \(number)"
            number += 1
        }
    }

    /// Every piece under To Check, sent as it is: titled by its PDF's name (or its
    /// typed title), with the composer and arranger typed or read. Unchecked ones
    /// arrive on the iPad marked to check against the PDF. Returns how many went, and
    /// the first problem.
    func sendAllReady() -> (sent: Int, problem: String?) {
        var sent = 0
        for job in jobs where JobGroup.of(job) == .toCheck {
            guard musicXML(of: job) != nil || FileManager.default.fileExists(atPath: music(of: job).path) else { continue }
            var sending = job
            if job.state == .ready {
                sending.title = PartGrouping.tidy(job.title)
                update(job.id) { $0.title = sending.title }
            }
            if let problem = sendAgain(sending) { return (sent, problem) }
            sent += 1
        }
        return (sent, nil)
    }

    /// The file's own name for the piece: no characters iCloud Drive refuses.
    nonisolated static func fileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Piece" : cleaned
    }

    /// Music checked against its PDF names this app as the program that wrote it, so
    /// it no longer counts as a recognition program's work.
    nonisolated static func markChecked(_ xml: String) -> String {
        xml.replacingOccurrences(of: #"<software>[^<]*</software>"#, with: "<software>Large Score Converter</software>",
                                 options: .regularExpression)
    }

    // MARK: Keeping the list

    func update(_ id: UUID, _ change: (inout Job) -> Void) {
        guard let position = index[id], position < jobs.count, jobs[position].id == id else { return }
        change(&jobs[position])
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.listURL),
              let list = try? JSONDecoder().decode([Job].self, from: data) else { return }
        jobs = list.filter { FileManager.default.fileExists(atPath: pdf(of: $0).path) }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(jobs) { try? data.write(to: Self.listURL, options: .atomic) }
    }
}
