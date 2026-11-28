import SwiftUI
import PDFKit

/// One converted piece: Large Score's engraving with the proofreader above it, beside
/// the PDF it came from, and the inspector (fixes, details, sending) that can be
/// hidden so the window fits a 1024-point screen. Send to Library puts it in iCloud
/// Drive for the iPad. What is typed here is kept with the piece at once.
struct PieceView: View {
    let job: Job
    @EnvironmentObject private var queue: ConversionQueue
    @StateObject private var model: FixModel
    @StateObject private var focus = MusicFocus()
    @StateObject private var pdfZoom = PDFZoom()
    @AppStorage("showInspector") private var showInspector = true
    @State private var details = Details()
    /// The details as last kept, so only a change is saved.
    @State private var savedDetails: Details?
    @State private var saving: Task<Void, Never>?
    @State private var message: String?
    @State private var transposing = false
    @State private var pdf: PDFDocument?
    @State private var staves: [PDFPlaces.Staff]?

    /// What is typed about the piece.
    struct Details: Equatable {
        var title = ""
        var composer = ""
        var arranger = ""
        var checked = false
    }

    /// The widths that let the sidebar and a piece fit a 1024-point wide screen.
    static let musicMinWidth: CGFloat = 300
    static let pdfMinWidth: CGFloat = 200
    static let inspectorMinWidth: CGFloat = 280

    init(job: Job, xml: String) {
        self.job = job
        _model = StateObject(wrappedValue: FixModel(xml: xml))
    }

    /// Sent before: the library has a copy, which sending replaces.
    private var sentBefore: Bool { (queue.jobs.first { $0.id == job.id } ?? job).state == .sent }

    /// The typed title, or the piece's own when the field is empty.
    private var title: String {
        let typed = details.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? job.title : typed
    }

    /// The details as kept with the job, else as read from the music.
    private func loadDetails() {
        let file = (job.composer == nil || job.arranger == nil)
            ? try? MusicFile.read(Data(model.xml.utf8), fileName: job.title + ".musicxml") : nil
        let loaded = Details(title: PartGrouping.tidy(job.title),
                             composer: job.composer ?? file?.composer ?? "",
                             arranger: job.arranger ?? file?.arranger ?? "",
                             checked: job.checked)
        details = loaded
        savedDetails = loaded
    }

    /// Keeps the music, with its details and what was passed, and the details with
    /// the job: quitting or reopening loses nothing.
    private func save() {
        saving?.cancel()
        saving = nil
        let current = details
        let name = title
        queue.saveFixes(MusicXMLEdit.settingDetails(model.savedXML, title: name, composer: current.composer,
                                                    arranger: current.arranger), for: job)
        guard current != savedDetails else { return }
        savedDetails = current
        queue.update(job.id) {
            if $0.title != name || ($0.composer ?? "") != current.composer || ($0.arranger ?? "") != current.arranger
                || $0.checked != current.checked {
                $0.markChanged()
            }
            $0.title = name
            $0.composer = current.composer
            $0.arranger = current.arranger
            $0.checked = current.checked
        }
    }

    /// Typing is kept half a second after the last key.
    private func saveSoon() {
        guard details != savedDetails else { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func send() {
        save()
        let name = title
        var sending = queue.jobs.first { $0.id == job.id } ?? job
        sending.title = name
        let xml = MusicXMLEdit.settingDetails(model.xml, title: name, composer: details.composer, arranger: details.arranger)
        if let problem = queue.send(sending, xml: xml, checked: details.checked) {
            message = problem
        } else {
            model.markSaved()
            message = String(localized: "\(name) is in the library.")
        }
    }

    private func detailField(_ name: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
                .font(.body)
                .foregroundColor(.primary)
                .accessibilityHidden(true)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(name))
        }
    }

    var body: some View {
        HSplitView {
            // The music the full height with the proofreader over it, the PDF beside
            // it, then the inspector when it is shown.
            VStack(spacing: 0) {
                Proofreader(model: model, pdf: pdf, staves: staves, focus: focus, checked: $details.checked, send: send,
                            sendTitle: sentBefore ? "Send Again" : "Send to Library")
                Divider()
                MusicZoomBar(focus: focus)
                Divider()
                MusicPane(model: model, focus: focus) { queue.retry(job) }
            }
            .frame(minWidth: Self.musicMinWidth, idealWidth: 520)
            .task {
                // The PDF's staves, found once, away from the main thread: about a
                // quarter of a second a page.
                let url = queue.pdf(of: job)
                pdf = PDFDocument(url: url)
                staves = await Task.detached(priority: .userInitiated) {
                    PDFDocument(url: url).map(PDFPlaces.staves(in:)) ?? []
                }.value
            }
            VStack(spacing: 0) {
                PDFZoomBar(zoom: pdfZoom, shortcuts: !focus.focused)
                Divider()
                PDFPane(url: queue.pdf(of: job), zoom: pdfZoom)
            }
            .frame(minWidth: Self.pdfMinWidth, idealWidth: 400)
            if showInspector {
                inspector
                    .frame(minWidth: Self.inspectorMinWidth, idealWidth: 290, maxWidth: 340)
            }
        }
        .toolbar { toolbar }
        .navigationTitle(job.title)
        .onAppear(perform: loadDetails)
        .onDisappear { if saving != nil { save() } }
        .onChange(of: details) { _ in saveSoon() }
        .onChange(of: model.version) { _ in
            // Every fix is kept at once, so quitting loses nothing.
            save()
        }
        .onChange(of: model.passed) { _ in save() }
        .onChange(of: model.problem) { problem in
            if let problem { Announce.say(problem) }
        }
        .sheet(isPresented: $transposing) {
            TransposeSheet(from: model.edit.firstKey, bassClef: model.firstClef == .bass) { nowKey, transposition, toKey in
                model.transpose(nowKey: nowKey, transposition: transposition, toKey: toKey)
                transposing = false
            } cancel: {
                transposing = false
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    /// The fixes for what is chosen, then the piece's details and sending.
    private var inspector: some View {
        VStack(spacing: 0) {
            FixPanel(model: model)
            Divider()
            // The last step for a piece, at the foot: its name, then sending.
            VStack(alignment: .leading, spacing: 12) {
                detailField("Title", text: $details.title)
                detailField("Composer", text: $details.composer)
                detailField("Arranger", text: $details.arranger)
                Toggle("Checked Against the PDF", isOn: $details.checked)
                    .toggleStyle(.checkbox)
                    .help("Ticked, the iPad no longer marks the piece Check Against the PDF")
                if !ConversionQueue.sendsToOwnFolder {
                    Text("The music goes to the Large Score folder in iCloud Drive. To see it on the iPad, choose that folder in Large Score's Settings.")
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: send) {
                    Text(sentBefore ? "Send Again" : "Send to Library").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .help("Put the music and the PDF in iCloud Drive for the iPad (⌘Return)")
            }
            .font(.body)
            .padding(FixPanel.inset)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            // The key of the whole piece: Audiveris often misses it, and the notes
            // then lack its sharps or flats. Setting it spells them again.
            Menu {
                ForEach(MusicXMLEdit.keys.reversed(), id: \.self) { fifths in
                    Button {
                        model.setKey(fifths, fromStart: true)
                    } label: {
                        if fifths == model.edit.firstKey {
                            Label(KeyName.name(fifths), systemImage: "checkmark")
                        } else {
                            Text(KeyName.name(fifths))
                        }
                    }
                }
            } label: {
                Text("Key: \(KeyName.signature(model.edit.firstKey))")
            }
            .help("Set the key of the piece. Notes without their own sharp or flat follow it.")
        }
        ToolbarItem(placement: .primaryAction) {
            // A clef read wrongly: the notes stay where they are on the staff.
            Menu {
                ForEach(MusicXMLEdit.Clef.allCases) { clef in
                    Button { model.setClef(clef, fromStart: true) } label: {
                        if clef == model.firstClef { Label(clef.name, systemImage: "checkmark") } else { Text(clef.name) }
                    }
                }
            } label: {
                Text(model.firstClef.name)
            }
            .help("Set the clef of the piece. The notes stay on their lines, as on the PDF.")
            .accessibilityLabel(Text("Clef"))
            .accessibilityValue(Text(model.firstClef.name))
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Transpose…") { transposing = true }
                .help("Move all the music to another key")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.undo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            .keyboardShortcut("z")
            .help("Undo the last fix (⌘Z)")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                showInspector.toggle()
            } label: {
                Label(showInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(showInspector ? "Hide the fixes and details (⌥⌘I)" : "Show the fixes and details (⌥⌘I)")
        }
    }
}

/// Zoom for the PDF beside the music: buttons over it, ⌘+ and ⌘− from the View menu,
/// and the trackpad's pinch. Fit Width goes back to the whole width of the pane.
final class PDFZoom: ObservableObject {
    weak var view: PDFView?

    func zoomIn() { view?.zoomIn(nil) }
    func zoomOut() { view?.zoomOut(nil) }
    func fitWidth() { view?.autoScales = true }
}

struct PDFZoomBar: View {
    @ObservedObject var zoom: PDFZoom
    /// ⌘+, ⌘− and ⌘0 act on the PDF unless the music has the keyboard.
    var shortcuts = true

    var body: some View {
        HStack(spacing: 4) {
            Spacer()
            Button(action: zoom.zoomOut) {
                Label("Zoom Out PDF", systemImage: "minus.magnifyingglass")
            }
            .shortcut("-", when: shortcuts)
            .help("Zoom out on the PDF (⌘−)")
            Button(action: zoom.fitWidth) {
                Label("Fit Width", systemImage: "arrow.left.and.right")
            }
            .shortcut("0", when: shortcuts)
            .help("Fit the PDF to the width of the pane (⌘0)")
            Button(action: zoom.zoomIn) {
                Label("Zoom In PDF", systemImage: "plus.magnifyingglass")
            }
            .shortcut("=", when: shortcuts)
            .help("Zoom in on the PDF (⌘+)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .font(.title2)
        .frame(minHeight: 32)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// The original PDF, fitted to the pane's width until zoomed.
struct PDFPane: NSViewRepresentable {
    let url: URL
    var zoom: PDFZoom? = nil

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.minScaleFactor = 0.25
        view.maxScaleFactor = 8
        view.document = PDFDocument(url: url)
        zoom?.view = view
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
        zoom?.view = view
    }
}

/// Moves all the music: from the key and instrument it's in now (either can be put
/// right first) to another instrument and key. The new key follows the instruments
/// until it is chosen by hand.
struct TransposeSheet: View {
    let from: Int
    var bassClef = false
    let done: (_ nowKey: Int, _ transposition: Transposition, _ toKey: Int) -> Void
    let cancel: () -> Void
    @State private var nowKey: Int
    @State private var writtenFor: WrittenFor
    @State private var readBy: WrittenFor
    @State private var octaves = 0
    @State private var chosenKey: Int?

    init(from: Int, bassClef: Bool = false, readBy: WrittenFor? = nil,
         done: @escaping (_ nowKey: Int, _ transposition: Transposition, _ toKey: Int) -> Void, cancel: @escaping () -> Void) {
        self.from = from
        self.bassClef = bassClef
        self.done = done
        self.cancel = cancel
        let written: WrittenFor = bassClef ? .cBass : .bFlat
        _nowKey = State(initialValue: from)
        _writtenFor = State(initialValue: written)
        _readBy = State(initialValue: readBy ?? written)
    }

    private var defaultInstrument: WrittenFor { bassClef ? .cBass : .bFlat }

    /// Why the instrument starts where it does.
    private var defaultReason: String {
        let names = NoteNames.current
        return bassClef
            ? String(localized: "Bass clef parts are most often for instruments in \(names.name("C")).")
            : String(localized: "Treble clef parts are most often for \(names.name("B", alter: -1)) instruments.")
    }

    private var transposition: Transposition { Transposition(from: writtenFor, to: readBy, octaves: octaves) }

    /// Where the instruments take the key; the new key unless one is chosen.
    private var keyForInstrument: Int {
        let key = nowKey + MusicXMLEdit.keyChange(semitones: transposition.semitones)
        return key > 7 ? key - 12 : key < -7 ? key + 12 : key
    }

    private var toKey: Int { chosenKey ?? keyForInstrument }

    /// The whole move in semitones: the instruments', then on to the chosen key.
    private var totalSemitones: Int {
        let extra = toKey == keyForInstrument ? 0 : {
            let up = MusicXMLEdit.nearerIsUp(from: keyForInstrument, to: toKey)
            return MusicXMLEdit.interval(from: keyForInstrument, to: toKey, up: up).semitones
        }()
        return transposition.semitones + extra
    }

    private var changesNothing: Bool { nowKey == from && totalSemitones == 0 && !transposition.changesClef }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Transpose").font(.title3.weight(.semibold))
            // A Form lines the names up on the Mac.
            Form {
                Section {
                    keyPicker("Key", selection: $nowKey)
                    instrumentPicker("Instrument", selection: $writtenFor)
                    if writtenFor == defaultInstrument {
                        Text(defaultReason)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("Now").font(.headline)
                }
                Section {
                    instrumentPicker("Instrument", selection: $readBy)
                    keyPicker("Key", selection: Binding(get: { toKey }, set: { chosenKey = $0 }))
                    Stepper(value: $octaves, in: -2...2) {
                        Text(octaveText)
                    }
                    .accessibilityLabel(Text("Octave"))
                    .accessibilityValue(Text(octaveText))
                } header: {
                    Text("To").font(.headline).padding(.top, 8)
                }
            }
            Text(resultText)
                .font(.body.weight(.semibold))
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Transpose") { done(nowKey, transposition, toKey) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(changesNothing)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 560)
    }

    private func keyPicker(_ title: LocalizedStringKey, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(MusicXMLEdit.keys.reversed(), id: \.self) { fifths in
                Text(KeyName.name(fifths)).tag(fifths)
            }
        }
    }

    private func instrumentPicker(_ title: LocalizedStringKey, selection: Binding<WrittenFor>) -> some View {
        Picker(title, selection: selection) {
            ForEach(WrittenFor.allCases) { Text(verbatim: $0.name).tag($0) }
        }
    }

    private var octaveText: String {
        switch octaves {
        case 0: String(localized: "No octave added")
        case 1: String(localized: "An octave higher")
        case -1: String(localized: "An octave lower")
        case let n where n > 0: String(localized: "\(n) octaves higher")
        default: String(localized: "\(-octaves) octaves lower")
        }
    }

    /// "Up a ninth, treble clef": what will happen, in words.
    private var resultText: String {
        var parts: [String] = []
        if nowKey != from { parts.append(String(localized: "Key set to \(KeyName.signature(nowKey))")) }
        if totalSemitones != 0 { parts.append(Transposition.words(totalSemitones)) }
        if transposition.changesClef {
            parts.append(readBy.bassClef ? String(localized: "bass clef") : String(localized: "treble clef"))
        }
        return parts.isEmpty ? String(localized: "As written") : parts.joined(separator: ", ")
    }
}
