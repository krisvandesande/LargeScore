import SwiftUI
import SwiftData
import PDFKit

/// The original PDF beside the music as Large Score shows it, to check a converted
/// piece bar by bar, with the bars the reader marked Wrong Note listed beside the PDF.
/// Side by side in landscape, one above the other upright.
struct CompareView: View {
    let score: Score
    /// Opens straight into fixing notes.
    var startFixing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(ScoreLoader.self) private var loader

    /// Read from the piece once and after each write: it may be deleted by sync while
    /// on screen, and the PDF is large.
    @State private var piece: Piece?
    @State private var title = ""
    @State private var pdf: Data?
    @State private var needsCheck = false

    @State private var music = FlaggedBars.Music()
    @State private var flags: [FlaggedBar] = []
    @State private var otherMarks: [Mark] = []

    @State private var laidOut: LaidOutPiece?
    /// Each page's bars and the notes placed on them, worked out when the layout or
    /// the notes change.
    @State private var geometries: [BarGeometry] = []
    @State private var placedMarks: [[PlacedMark]] = []

    @State private var session: FixSession?
    @State private var shownBar: String?
    @State private var scrollRequest: ScrollRequest?

    @State private var confirmingCancel = false
    @State private var confirmingChecked = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var gone = false
    @State private var failure: LocalizedStringResource?

    private struct ScrollRequest: Equatable {
        var page: Int
        var anchor: UnitPoint
        var token = UUID()
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let showsPDF = pdf != nil
                let wide = proxy.size.width > proxy.size.height
                let layout = wide ? AnyLayout(HStackLayout(spacing: 1)) : AnyLayout(VStackLayout(spacing: 1))
                let half = !showsPDF ? proxy.size
                    : wide ? CGSize(width: proxy.size.width / 2, height: proxy.size.height)
                    : CGSize(width: proxy.size.width, height: proxy.size.height / 2)
                let pdfHeight = !wide && session != nil ? proxy.size.height * 0.3 : half.height
                layout {
                    if let pdf {
                        // Upright while fixing, the music and its buttons get two thirds.
                        pane(title: "PDF") {
                            VStack(spacing: 0) {
                                flagList(maxHeight: pdfHeight * 0.4)
                                PDFPane(data: pdf)
                            }
                        }
                        .frame(height: !wide && session != nil ? pdfHeight : nil)
                    }
                    pane(title: "Large print") {
                        VStack(alignment: .leading, spacing: 0) {
                            if !showsPDF {
                                noPDF
                                flagList(maxHeight: proxy.size.height * 0.25)
                            }
                            engraving
                                .safeAreaInset(edge: .bottom, spacing: 0) {
                                    if let session {
                                        FixBar(session: session, barNumber: session.selectedBar.flatMap(printedNumber),
                                               maxHeight: (wide || !showsPDF ? proxy.size.height : proxy.size.height * 0.7) * 0.5)
                                    }
                                }
                        }
                    }
                }
                .background(Color(.separator))
                .task(id: EngraveKey(width: showsPDF ? half.width : min(half.width, 900),
                                     piece: piece?.version, version: session?.version)) {
                    await engrave(width: showsPDF ? half.width : min(half.width, 900))
                }
            }
            .navigationTitle(PieceTitle.shown(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .confirmationDialog("Discard your fixes?", isPresented: $confirmingCancel, titleVisibility: .visible) {
                Button("Discard Fixes", role: .destructive) { stopFixing() }
            }
            .alert("Mark as Checked", isPresented: $confirmingChecked) {
                Button("Mark as Checked") { markChecked() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(checkedMessage)
            }
            .alert("Rename Piece", isPresented: $renaming) {
                TextField(String(), text: $newTitle)
                    .accessibilityLabel(Text("Title"))
                Button("Rename") { rename() }
                Button("Cancel", role: .cancel) {}
            }
            .alert(Text(failure.map { String(localized: $0) } ?? String()), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) { failure = nil }
            }
            .alert("This piece was deleted on another device.", isPresented: $gone) {
                Button("Close") { dismiss() }
            }
        }
        .onAppear {
            guard read() else { return }
            if startFixing, session == nil { startSession() }
        }
        .task(id: piece?.version) { await readFlags() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let session {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if session.hasChanges { confirmingCancel = true } else { stopFixing() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Undo") { session.undo() }
                    .disabled(!session.hasChanges)
                    .keyboardShortcut("z", modifiers: .command)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save Fixes") { save(session) }
                    .fontWeight(.semibold)
                    .disabled(!session.hasChanges)
                    .keyboardShortcut("s", modifiers: .command)
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            if PieceTitle.isFileName(title) {
                ToolbarItem(placement: .primaryAction) {
                    Button("Rename") { newTitle = ""; renaming = true }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Fix Notes") { startSession() }
            }
            if needsCheck || !flags.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Mark as Checked") { confirmingChecked = true }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: Flags and the PDF

    private var noPDF: some View {
        Text("There's no PDF for this piece. Send it again from Large Score Converter with its PDF, or check it against the paper copy.")
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The flagged bars, each one a button that shows it in the music.
    @ViewBuilder
    private func flagList(maxHeight: CGFloat) -> some View {
        if !flags.isEmpty {
            let rows = VStack(alignment: .leading, spacing: 8) {
                ForEach(flags) { bar in
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        Button { show(bar) } label: { Text(flagTitle(bar)) }
                            .buttonStyle(.large)
                            .disabled(bar.barID == nil)
                            .accessibilityShowsLargeContentViewer()
                            .accessibilityInputLabels([Text(barTitle(bar)), Text(flagTitle(bar))])
                        Button { clear(bar) } label: { Text("Clear Flag") }
                            .buttonStyle(.large)
                            .accessibilityShowsLargeContentViewer()
                            .accessibilityLabel(Text("Clear Flag, \(barTitle(bar))"))
                            .accessibilityInputLabels([Text("Clear Flag"), Text("Clear Flag, \(barTitle(bar))")])
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: maxHeight)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private func barTitle(_ bar: FlaggedBar) -> String {
        guard let id = bar.barID, let number = printedNumber(id) ?? bar.number else {
            return String(localized: "A removed bar")
        }
        return String(localized: "Bar \(number)")
    }

    private func flagTitle(_ bar: FlaggedBar) -> String {
        String(localized: "\(barTitle(bar)), marked Wrong Note")
    }

    private var checkedMessage: String {
        let first = pdf != nil
            ? String(localized: "The piece is marked as checked against the PDF.")
            : String(localized: "The piece is marked as checked.")
        return flags.isEmpty ? first : first + " " + String(localized: "Its flags are cleared.")
    }

    // MARK: The music

    private var engraving: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let session, !session.wrongBars.isEmpty {
                        Text(wrongBarsText(session.wrongBars))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Palette.notes)
                    }
                    if let laidOut {
                        ForEach(laidOut.pages.indices, id: \.self) { index in
                            pageView(laidOut.pages[index], index: index)
                                .id(index)
                        }
                    }
                }
                .padding(12)
            }
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                withAnimation { reader.scrollTo(request.page, anchor: request.anchor) }
            }
        }
        .accessibilityLabel("The music as Large Score shows it")
    }

    private func pageView(_ page: SVGScene, index: Int) -> some View {
        let geometry: BarGeometry? = geometries.indices.contains(index) ? geometries[index] : nil
        let shown: String? = session == nil ? shownBar : nil
        let ratio: CGFloat = page.viewBox.width / page.viewBox.height
        let marks: [PlacedMark] = placedMarks.indices.contains(index) ? placedMarks[index] : []
        return ScoreCanvas(scene: page, ink: .black, marks: marks, geometry: geometry, notesInk: Self.notesOnPage)
            .aspectRatio(ratio, contentMode: .fit)
            .background(Color.white)
            .overlay { FlagOverlay(page: page, flagged: flaggedIDs, shown: shown) }
            .overlay { if let session { FixOverlay(page: page, session: session) } }
    }

    /// The notes' red on the white page in either appearance: 6.4:1 on white.
    static let notesOnPage = Color(red: 0xB3 / 255, green: 0x26 / 255, blue: 0x1E / 255)

    private var flaggedIDs: Set<String> { Set(flags.compactMap(\.barID)) }

    private func pane<Content: View>(title: LocalizedStringResource, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .formHeading()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemBackground))
    }

    private struct EngraveKey: Hashable {
        var width: CGFloat
        var piece: Date?
        var version: Date?
    }

    /// The engraving at print-like size for the pane's width, so bars line up with the
    /// PDF's as closely as the layout allows. While fixing, the music being fixed.
    private func engrave(width: CGFloat) async {
        guard width > 100, var piece else { return }
        let area = CGSize(width: width - 24, height: (width - 24) * 1.414)
        let request = LayoutRequest(pageSize: area, staffHeight: max(width / 22, 24), bold: false, lineGap: 1)
        // As written, so it matches the PDF and the notes being fixed.
        piece.transposition = nil
        if let session {
            piece.source = .stored(Data(session.xml.utf8))
            piece.version = session.version
        }
        do {
            let result = try await loader.layOut(piece, request: request)
            guard !Task.isCancelled, piece.version == (session?.version ?? piece.version) else { return }
            laidOut = result
            placeMarks()
        } catch is CancellationError {
            return
        } catch {
            // An edit the engraver can't read is never saved: take it back.
            guard !Task.isCancelled, let session, session.version == piece.version else { return }
            session.rejectLastChange()
        }
    }

    /// Each page's bars, and the notes placed on them (by the bar's id where they have one).
    private func placeMarks() {
        guard let laidOut else { geometries = []; placedMarks = []; return }
        geometries = laidOut.pages.indices.map {
            BarGeometry(page: laidOut.pages[$0], numbers: laidOut.pageBars[$0], request: laidOut.request)
        }
        placedMarks = geometries.map { $0.placed(otherMarks) }
    }

    // MARK: Reading the piece

    /// The piece is still in the library; if not, says so and offers Close.
    private func alive() -> Bool {
        let here = !score.isDeleted && score.modelContext != nil
        if !here { gone = true }
        return here
    }

    @discardableResult
    private func read() -> Bool {
        guard alive() else { return false }
        piece = score.piece
        title = score.title
        pdf = score.pdf
        needsCheck = score.needsCheck
        return true
    }

    /// The flags and printed bar numbers, read once per version of the music.
    private func readFlags() async {
        guard let piece, alive(), let data = score.musicXML else { return }
        let xml = String(decoding: data, as: UTF8.self)
        let parts = piece.partIDs
        let read = await Task.detached { FlaggedBars.Music(xml: xml, partIDs: parts) }.value
        guard !Task.isCancelled, alive() else { return }
        music = read
        readNotes()
    }

    private func readNotes() {
        guard alive() else { return }
        flags = FlaggedBars.list(for: score, music: music)
        otherMarks = FlaggedBars.otherMarks(for: score)
        placeMarks()
    }

    /// A bar's number as printed, the same as the reader's.
    private func printedNumber(_ id: String) -> Int? {
        let written = ScoreLoader.writtenID(id)
        return session?.barNumbers[written] ?? music.barNumbers[written]
    }

    private func wrongBarsText(_ ids: [String]) -> String {
        let numbers = ids.compactMap(printedNumber).map(String.init)
        guard !numbers.isEmpty else { return "" }
        if numbers.count > 5 {
            return String(localized: "The notes in \(numbers.count) bars don't add up to the time signature, from bar \(numbers[0]).")
        }
        let list = numbers.formatted(.list(type: .and))
        return numbers.count == 1
            ? String(localized: "The notes in bar \(list) don't add up to the time signature.")
            : String(localized: "The notes in bars \(list) don't add up to the time signature.")
    }

    // MARK: Actions

    /// Scrolls the music to a flagged bar and outlines it; while fixing, selects it.
    private func show(_ bar: FlaggedBar) {
        guard let id = bar.barID, let laidOut else { return }
        for (index, page) in laidOut.pages.enumerated() {
            guard let at = page.measureIDs.firstIndex(where: { $0.map(ScoreLoader.writtenID) == id }) else { continue }
            let box = page.measures[at]
            let y = page.viewBox.height > 0 ? (box.midY - page.viewBox.minY) / page.viewBox.height : 0
            scrollRequest = ScrollRequest(page: index, anchor: UnitPoint(x: 0.5, y: min(max(y, 0), 1)))
            shownBar = id
            if let session, let drawn = page.measureIDs[at] {
                session.selectedNote = nil
                session.selectedBar = drawn
            }
            UIAccessibility.post(notification: .announcement, argument: barTitle(bar))
            return
        }
    }

    private func clear(_ bar: FlaggedBar) {
        guard alive() else { return }
        FlaggedBars.clear([bar.id], in: score, order: music.order, context: context)
        guard write("This change couldn't be saved. Try again.") else { return }
        if shownBar == bar.barID { shownBar = nil }
        readNotes()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Flag cleared"))
    }

    private func markChecked() {
        guard alive() else { return }
        score.needsCheck = false
        FlaggedBars.clearAll(in: score, context: context)
        guard write("This change couldn't be saved. Try again.") else { return }
        dismiss()
    }

    private func rename() {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, alive() else { return }
        score.title = clean
        guard write("This change couldn't be saved. Try again.") else { return }
        title = clean
    }

    /// Saves, or takes the changes back and says they weren't saved.
    private func write(_ message: LocalizedStringResource) -> Bool {
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            failure = message
            return false
        }
    }

    private func startSession() {
        guard alive(), let data = score.musicXML else { return }
        session = FixSession(xml: String(decoding: data, as: UTF8.self))
    }

    private func stopFixing() {
        session = nil
        if startFixing { dismiss() }
    }

    /// Saves the fixes; a flagged bar whose notes were changed loses its flag.
    private func save(_ session: FixSession) {
        guard alive() else { return }
        let fixed = session.changedBars(among: flags.compactMap(\.barID))
        score.saveFixes(session.xml)
        FlaggedBars.clear(Set(fixed), in: score, order: music.order, context: context)
        guard write("Your fixes couldn't be saved. Try again.") else { return }
        if !fixed.isEmpty {
            UIAccessibility.post(notification: .announcement, argument: fixed.count == 1
                ? String(localized: "Fixes saved. The flag on the fixed bar is cleared.")
                : String(localized: "Fixes saved. The flags on the fixed bars are cleared."))
        }
        read()
        stopFixing()
    }
}

/// The bars the reader flagged, outlined with the words "Wrong Note" above them, and
/// the bar last shown from the list.
private struct FlagOverlay: View {
    let page: SVGScene
    let flagged: Set<String>
    let shown: String?

    var body: some View {
        GeometryReader { proxy in
            let scale = ScoreCanvas.scale(of: page, in: proxy.size)
            let box = page.viewBox
            let toView = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.minX, y: -box.minY)
            let boxes: [(id: String, rect: CGRect)] = page.measureIDs.enumerated().compactMap { index, id in
                guard let id = id.map(ScoreLoader.writtenID), flagged.contains(id) || id == shown,
                      page.measures.indices.contains(index), !page.measures[index].isNull else { return nil }
                return (id, page.measures[index].applying(toView))
            }
            ZStack(alignment: .topLeading) {
                ForEach(boxes.indices, id: \.self) { i in
                    let item = boxes[i]
                    let isFlag = flagged.contains(item.id)
                    Rectangle()
                        .fill(isFlag ? CompareView.notesOnPage.opacity(0.08) : .clear)
                        .overlay {
                            Rectangle().stroke(item.id == shown ? Palette.accentOnPage : CompareView.notesOnPage,
                                               lineWidth: item.id == shown ? 4 : 2)
                        }
                        .frame(width: item.rect.width + 8, height: item.rect.height + 16)
                        .offset(x: item.rect.minX - 4, y: item.rect.minY - 8)
                    if isFlag {
                        Text("Wrong Note")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CompareView.notesOnPage)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .fixedSize()
                            .offset(x: item.rect.minX - 4, y: max(item.rect.minY - 30, 0))
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension Palette {
    /// The accent on the white page in either appearance: 9.5:1 on white.
    static let accentOnPage = Color(red: 0x00 / 255, green: 0x40 / 255, blue: 0xA0 / 255)
}

/// Taps on a page while fixing: a note selects the note and its bar, elsewhere in a
/// bar selects the bar. The selection and the bars that don't add up are outlined.
private struct FixOverlay: View {
    let page: SVGScene
    @Bindable var session: FixSession

    var body: some View {
        GeometryReader { proxy in
            let scale = ScoreCanvas.scale(of: page, in: proxy.size)
            let box = page.viewBox
            let toView = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.minX, y: -box.minY)
            let ink = CompareView.notesOnPage
            ZStack {
                Path { path in
                    for (index, id) in page.measureIDs.enumerated() where id.map(session.wrongBars.contains) == true {
                        path.addRect(page.measures[index].applying(toView).insetBy(dx: 0, dy: -6))
                    }
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                Path { path in
                    if let bar = session.selectedBar, let index = page.measureIDs.firstIndex(of: bar) {
                        path.addRect(page.measures[index].applying(toView).insetBy(dx: 0, dy: -10))
                    }
                }
                .stroke(Palette.accentOnPage, lineWidth: 3)
                Path { path in
                    if let note = session.selectedNote, let rect = page.noteBoxes[note] {
                        path.addRoundedRect(in: rect.applying(toView).insetBy(dx: -5, dy: -5), cornerSize: CGSize(width: 6, height: 6))
                    }
                }
                .stroke(ink, lineWidth: 3)
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let point = location.applying(toView.inverted())
                let reach = 22 / scale
                session.problem = nil
                if let note = page.note(at: point, reach: reach) {
                    session.selectedNote = note
                    let box = page.noteBoxes[note] ?? .null
                    session.selectedBar = page.measure(at: CGPoint(x: box.midX, y: box.midY), reach: box.height)
                        ?? page.measure(at: point, reach: reach * 4)
                } else {
                    session.selectedNote = nil
                    session.selectedBar = page.measure(at: point, reach: reach * 2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Music to fix")
            .accessibilityAddTraits(.allowsDirectInteraction)
        }
    }
}

/// PDFKit's own viewer, pages one under the other, fitted to the width.
private struct PDFPane: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(data: data)
        view.accessibilityLabel = String(localized: "The original PDF")
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
