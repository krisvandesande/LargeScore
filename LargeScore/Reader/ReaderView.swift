import SwiftUI
import UIKit

/// A piece, full screen: the music fills the page, a strip at the foot holds the way
/// back, the title, the page and the size. Pages turn by a tap (left third back, the
/// rest forward), a swipe, the strip's Previous Page and Next Page, or a pedal's keys.
/// Opened from a programme, turning past the last page goes on to the next piece, and
/// back past the first to the one before.
struct ReaderView: View {
    /// Kept as they were when the reader opened: a programme changed on another device
    /// mid-concert must not swap the piece on the stand or run the place off the end.
    @State private var pieces: [Piece]
    /// The list as the caller has it now. Taken over only while it holds the same
    /// pieces in the same order: a new version or music that finished downloading.
    private let incoming: [Piece]
    var backTitle: LocalizedStringResource = "Library"
    /// Called whenever a piece comes up, to note when it was last played.
    var onShow: (Piece) -> Void = { _ in }
    /// The piece the reader opens on returns to the page it was left on (by its first
    /// bar), with "Continued from bar 33" and From the Start in the strip. False opens
    /// it at its start (a programme started from the top). Pieces reached by turning
    /// always start at their start.
    private let resume: Bool

    init(piece: Piece, backTitle: LocalizedStringResource = "Library", resume: Bool = true, onShow: @escaping (Piece) -> Void = { _ in }) {
        self.init(pieces: [piece], start: 0, backTitle: backTitle, resume: resume, onShow: onShow)
    }

    init(pieces: [Piece], start: Int, backTitle: LocalizedStringResource, resume: Bool = true, onShow: @escaping (Piece) -> Void = { _ in }) {
        _pieces = State(initialValue: pieces)
        incoming = pieces
        self.backTitle = backTitle
        self.resume = resume
        self.onShow = onShow
        _place = State(initialValue: ProgrammePlace(count: pieces.count, index: min(max(start, 0), max(pieces.count - 1, 0))))
    }

    @Environment(\.modelContext) private var context
    /// Each piece's notes, kept until the reader closes, so the eraser's undo lasts
    /// across page turns and across the pieces of a programme.
    @State private var notesByPiece: [String: NotesStore] = [:]
    @State private var annotating = false
    @State private var tool: NotesTool = .pen
    /// True while a line of handwriting is being drawn: the pedal waits for it.
    @State private var drawing = false
    @State private var writingNote = false
    @State private var goingTo = false
    @State private var restoring = false

    @State private var place: ProgrammePlace
    /// Which way the last turn went, so a scrolled page comes from below or above.
    @State private var turnedForward = true
    /// Set when going back into the previous piece: it opens on its last page.
    @State private var startAtEnd = false
    /// The page after the last: says the piece has ended and, in a programme, which
    /// piece comes next, before the next turn opens it.
    @State private var showingEnd = false
    /// Which piece the end page is for: it stays up, saying what comes next, while
    /// that piece is laid out, and the first page then scrolls in like any page.
    @State private var endedIndex = 0
    /// Set from the end page's turn until the next piece's first page is ready.
    @State private var advancing = false
    @State private var laidOutPieceID: String?
    /// Goes up with each new layout, for the page cache.
    @State private var layoutVersion = 0
    /// Only the first piece laid out may return to where it was left.
    @State private var resumeChecked = false
    /// Lines in the strip until the next turn: battery, where the piece continued from,
    /// notes on bars that are gone, key reminders.
    @State private var notices = ReaderNotices()
    /// Pieces already told about gone notes and key reminders while the reader is open.
    @State private var toldPieces: Set<String> = []
    @State private var cache = PageCache()

    private var piece: Piece { pieces[min(place.index, pieces.count - 1)] }
    private var nextPiece: Piece? { place.hasNext ? pieces[place.index + 1] : nil }
    private var notes: NotesStore? { notesByPiece[piece.id] }

    @Environment(ReaderSettings.self) private var settings
    @Environment(ScoreLoader.self) private var loader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A bar is tinted for a moment: the first after a turn forward, or the one Go To chose.
    @State private var tinting = false
    /// The bar Go To chose (written id); nil tints the page's first bar.
    @State private var tintBar: String?
    @State private var tintTask: Task<Void, Never>?
    @State private var aheadTask: Task<Void, Never>?
    @State private var laidOut: LaidOutPiece?
    @State private var turner = PageTurner(pageCount: 0, halfPageTurns: false)
    @State private var failed = false

    /// Even and small at the sides: the staff runs from one margin to the other, so
    /// the music gets every point of the width the eye can use.
    private let margins = EdgeInsets(top: 16, leading: 12, bottom: 12, trailing: 12)

    /// The page in view with its notes placed and its words: worked out once per
    /// layout, page and change to the notes, never again on a redraw.
    private var info: PageInfo {
        let key = PageInfo.Key(layout: layoutVersion, piece: laidOutPieceID, page: turner.page, halfway: turner.halfway,
                               notes: notes?.version ?? -1)
        return cache.info(for: key) { makeInfo() }
    }

    var body: some View {
        let scheme = settings.pageScheme(system: systemScheme, piece: piece.id)
        let info = self.info
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let area = CGSize(width: max(proxy.size.width - margins.leading - margins.trailing, 1),
                                  height: max(proxy.size.height - margins.top - margins.bottom, 1))
                // Each page its own view, so a turn can slide the next one in.
                ZStack {
                    page(area: area, scheme: scheme, info: info)
                        .id(PageKey(piece: showingEnd ? pieces[safe: endedIndex]?.id : laidOutPieceID, page: turner.page, halfway: turner.halfway, end: showingEnd))
                        .transition(.asymmetric(insertion: .move(edge: turnedForward ? .bottom : .top),
                                                removal: .move(edge: turnedForward ? .top : .bottom)))
                }
                    .padding(margins)
                    .clipped()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard !annotating else { return }
                        location.x < proxy.size.width / 3 ? turn(forward: false) : turn(forward: true)
                    }
                    .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                        guard !annotating else { return }
                        if value.translation.width < -40 { turn(forward: true) }
                        else if value.translation.width > 40 { turn(forward: false) }
                    })
                    .task(id: ReaderKey(request: settings.layoutRequest(for: area, centred: true, piece: piece.id), piece: piece, index: place.index)) {
                        await layOut(area: area)
                    }
            }
            .background(scheme == .dark ? Color.black : Color.white)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(piece.title))
            .accessibilityValue(pageValue(info))
            .accessibilityAdjustableAction { direction in
                turn(forward: direction == .increment)
            }
            .accessibilityIdentifier("page")

            let restore: (() -> Void)? = failed && !piece.isMissing && laidOut == nil && canRestore && !showingEnd ? { restoring = true } : nil
            if (!notices.isEmpty || restore != nil), !annotating {
                NoticeLines(notices: notices, fromStart: { fromStart() }, restore: restore)
            }
            if annotating, let notes {
                NotesPalette(tool: $tool, canUndo: notes.canUndo, pageText: info.pageText,
                             undo: { notes.undo() }, writtenNote: { writingNote = true },
                             previousPage: { turn(forward: false) }, nextPage: { turn(forward: true) },
                             done: { annotating = false })
            } else {
                ReaderStrip(title: piece.title, backTitle: backTitle,
                            pageText: showingEnd ? Text("End") : info.pageText,
                            barsText: showingEnd ? nil : info.barsText,
                            nextTitle: nextPiece?.title,
                            back: { dismiss() }, next: { goToNextPiece() },
                            previousPage: { turn(forward: false) }, nextPage: { turn(forward: true) },
                            goTo: laidOut != nil ? { goingTo = true } : nil,
                            notes: notes?.canAnnotate == true && !showingEnd && laidOut != nil ? { startAnnotating() } : nil,
                            pieceID: piece.id)
            }
        }
        .environment(\.colorScheme, scheme)
        // The pedal's keys, except while a sheet over the reader needs the keyboard.
        // Not while a line is being drawn either: the page under the pen must stay.
        .background { PedalKeys(active: !writingNote && !goingTo && !drawing,
                                forward: { turn(forward: true) }, back: { turn(forward: false) }, close: { dismiss() },
                                goTo: { if laidOut != nil { goingTo = true } }) }
        .onAppear {
            AwakeReaders.opened()
            openNotes()
            onShow(piece)
            notices.battery = ReaderNotices.batteryWarning()
        }
        .sheet(isPresented: $writingNote) {
            if let notes { WrittenNoteSheet(store: notes) }
        }
        .sheet(isPresented: $goingTo) {
            if let laidOut {
                GoToSheet(landmarks: laidOut.landmarks, bars: laidOut.printedRange,
                          barID: { laidOut.barID(printed: $0) },
                          fromStart: { fromStart() }, choose: { go(to: $0) })
            }
        }
        .confirmationDialog(Text("Restore the previous version of \(piece.title)?"), isPresented: $restoring, titleVisibility: .visible) {
            Button("Restore Previous Version") { restorePrevious() }
        } message: {
            Text("The music you added last is replaced by the version before it.")
        }
        .onDisappear {
            AwakeReaders.closed()
            aheadTask?.cancel()
        }
        .onChange(of: settings.bool(.halfPageTurns, for: piece.id)) { _, half in
            turner.update(pageCount: turner.pageCount, halfPageTurns: half && laidOut?.request.oneLine != true)
        }
        .onChange(of: SavedPlaceKey(piece: laidOutPieceID, page: turner.page, end: showingEnd)) { _, _ in savePlace() }
        .onChange(of: incoming) { _, now in
            if now.map(\.id) == pieces.map(\.id) { pieces = now }
        }
        // Music still downloading opens by itself once it has arrived.
        .task(id: piece.isMissing ? piece.id : nil) {
            guard piece.isMissing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let fresh = notes?.libraryScore?.piece, fresh.id == piece.id, !fresh.isMissing else { continue }
                pieces[place.index] = fresh
                return
            }
        }
        .persistentSystemOverlays(.hidden)
    }

    @ViewBuilder
    private func page(area: CGSize, scheme: ColorScheme, info: PageInfo) -> some View {
        let ink = settings.pageInk(system: systemScheme, piece: piece.id)
        if showingEnd {
            EndOfPiece(title: PartGrouping.parse((pieces[safe: endedIndex] ?? piece).title).name,
                       next: pieces[safe: endedIndex + 1], inProgramme: pieces.count > 1)
                .frame(width: area.width, height: area.height)
        } else if let laidOut, laidOut.pages.indices.contains(turner.page) {
            let current = laidOut.pages[turner.page]
            if let split = info.split, laidOut.pages.indices.contains(turner.page + 1) {
                ScoreCanvas(scene: current, upper: laidOut.pages[turner.page + 1], split: split, ink: ink, glyphWeight: settings.glyphWeight(for: piece.id),
                            marks: info.placed, geometry: info.geometry, upperMarks: info.upperPlaced,
                            upperGeometry: info.upperGeometry)
                    .frame(width: area.width, height: area.height)
            } else {
                ScoreCanvas(scene: current, ink: ink, glyphWeight: settings.glyphWeight(for: piece.id), marks: info.placed, geometry: info.geometry)
                    .frame(width: area.width, height: area.height)
                    .overlay(alignment: .topLeading) {
                        if tinting, !annotating,
                           let box = tintBar.flatMap({ id in info.geometry?.bars.first { $0.id == id }?.box })
                            ?? current.measures.first(where: { !$0.isNull }) {
                            let scale = ScoreCanvas.scale(of: current, in: area)
                            let space = (info.geometry?.space ?? 0) * scale
                            RoundedRectangle(cornerRadius: space)
                                .fill(Palette.accent.opacity(0.22))
                                .frame(width: box.width * scale + space, height: box.height * scale + space * 4)
                                .offset(x: (box.minX - current.viewBox.minX) * scale - space / 2,
                                        y: (box.minY - current.viewBox.minY) * scale - space * 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .transition(.opacity)
                        }
                    }
                    .overlay {
                        if annotating, let geometry = info.geometry, let notes {
                            InkLayer(geometry: geometry, scale: ScoreCanvas.scale(of: current, in: area),
                                     origin: current.viewBox.origin, tool: tool, notes: notes, drawing: $drawing)
                        }
                    }
            }
        } else if failed {
            if piece.isMissing {
                ReaderState(waiting: true, lines: [Text("This music hasn't finished downloading."),
                                                   Text("It opens here by itself when it arrives.")])
                    .frame(width: area.width, height: area.height)
            } else {
                ReaderState(waiting: false, lines: failureLines)
                    .frame(width: area.width, height: area.height)
            }
        } else {
            ReaderState(waiting: true, lines: [Text("Laying out the music")], delayed: true)
                .frame(width: area.width, height: area.height)
        }
    }

    private var canRestore: Bool { notes?.libraryScore?.previousMusicXML != nil }

    private var failureLines: [Text] {
        canRestore
            ? [Text("This music could not be read."), Text("The version before it may still open.")]
            : [Text("This music could not be read."), Text("Add the music again from the Library, or export it again from the program it was written in.")]
    }

    private func restorePrevious() {
        guard let score = notes?.libraryScore else { return }
        score.restorePrevious()
        try? context.save()
        let fresh = score.piece
        guard fresh.id == piece.id else { return }
        failed = false
        pieces[place.index] = fresh
    }

    private func openNotes() {
        if notesByPiece[piece.id] == nil {
            notesByPiece[piece.id] = NotesStore(pieceID: piece.id, context: context)
        }
    }

    private func barGeometry(_ laidOut: LaidOutPiece, page: Int) -> BarGeometry? {
        guard laidOut.pages.indices.contains(page) else { return nil }
        return BarGeometry(page: laidOut.pages[page], numbers: laidOut.pageBars[page],
                           request: laidOut.request)
    }

    private func makeInfo() -> PageInfo {
        var info = PageInfo()
        guard let laidOut, laidOutPieceID != nil, laidOut.pages.indices.contains(turner.page) else { return info }
        let index = turner.page
        let marks = notes?.marks ?? []
        info.geometry = barGeometry(laidOut, page: index)
        info.placed = info.geometry?.placed(marks) ?? []
        if turner.halfway, laidOut.pages.indices.contains(index + 1) {
            info.split = HalfPageSplit.split(current: laidOut.pages[index].systems, next: laidOut.pages[index + 1].systems,
                                             pageHeight: laidOut.pages[index].viewBox.height)
            if info.split != nil {
                info.upperGeometry = barGeometry(laidOut, page: index + 1)
                info.upperPlaced = info.upperGeometry?.placed(marks) ?? []
            }
        }
        let page = Text("Page \(index + 1) of \(laidOut.pages.count)")
        info.pageText = page
        guard let bars = laidOut.printedBars(onPage: index) else {
            info.description = page
            return info
        }
        info.barsText = bars.lowerBound == bars.upperBound ? Text("Bar \(bars.lowerBound)") : Text("Bars \(bars.lowerBound) to \(bars.upperBound)")
        let barText = bars.lowerBound == bars.upperBound
            ? Text("bar \(bars.lowerBound)")
            : Text("bars \(bars.lowerBound) to \(bars.upperBound)")
        let top = info.split != nil ? Text(", top shows page \(index + 2)") : Text("")
        let count = info.placed.count
        let noted = count > 0 ? Text(", ^[\(count) note](inflect: true)") : Text("")
        info.description = Text("\(page), \(barText)\(top)\(noted)")
        return info
    }

    private func pageValue(_ info: PageInfo) -> Text {
        if showingEnd { return endDescription }
        if laidOut != nil { return info.description }
        if failed { return piece.isMissing ? Text("This music hasn't finished downloading.") : Text("This music could not be read.") }
        return Text("Laying out the music")
    }

    /// Tints a bar (the first, or Go To's), then lets it fade (or go at once with
    /// Reduce Motion). Go To tints whatever the Mark the First Bar setting.
    private func showFirstBar(always: Bool = false) {
        guard always || settings.bool(.markFirstBar, for: piece.id) else { return }
        tintTask?.cancel()
        tinting = false
        // After a scrolled turn the page arrives first: a tint drawn sooner lands on the
        // page sliding away.
        let scrolling = settings.bool(.scrollTurns, for: piece.id) && !reduceMotion && !always
        tintTask = Task {
            if scrolling {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
            }
            tinting = true
            try? await Task.sleep(for: .seconds(always ? 2.4 : 1.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { tinting = false }
        }
    }

    private func startAnnotating() {
        // Notes go on one whole page at a time.
        if turner.halfway { turner.back() }
        annotating = true
    }

    private var endDescription: Text {
        if let nextPiece { return Text("End of \(piece.title). Next: \(nextPiece.title)") }
        if pieces.count > 1 { return Text("End of \(piece.title). End of the programme") }
        return Text("End of \(piece.title)")
    }

    private func turn(forward: Bool) {
        // A slow scroll, which reads best for the player it was made for; at once with Reduce Motion, or when chosen.
        let scroll = settings.bool(.scrollTurns, for: piece.id) && !reduceMotion
        let animation: Animation? = scroll ? .easeInOut(duration: 0.8) : nil
        if !notices.isEmpty { notices = ReaderNotices() }
        if showingEnd {
            // The next piece is on its way: a second press must not skip it.
            guard !advancing else { return }
            turnedForward = forward
            if forward {
                // Past the end of the last piece there is nothing more: say so again,
                // so a press isn't met with silence.
                guard place.next() else {
                    UIAccessibility.post(notification: .announcement, argument: endAnnouncement)
                    return
                }
                // The end page stays until the first page is ready, then scrolls away.
                advancing = true
                startAtEnd = false
                showPiece()
            } else {
                withAnimation(animation) { showingEnd = false }
            }
            return
        }
        // Until the piece is laid out its pages aren't known: a second press of the
        // pedal while the next piece comes up must not skip it.
        guard laidOut != nil || failed else { return }
        turnedForward = forward
        var turned = false
        withAnimation(animation) {
            turned = forward ? turner.forward() : turner.back()
        }
        if forward {
            if turned {
                tintBar = nil
                showFirstBar()
            } else {
                endedIndex = place.index
                withAnimation(animation) { showingEnd = true }
                UIAccessibility.post(notification: .announcement, argument: endAnnouncement)
            }
        } else if !turned, place.previous() {
            // Back from a first page: the end of the piece before, then its last page.
            startAtEnd = true
            endedIndex = place.index
            showPiece(announce: false)
            withAnimation(animation) { showingEnd = true }
            UIAccessibility.post(notification: .announcement, argument: endAnnouncement)
        }
    }

    private var endAnnouncement: String {
        if let nextPiece { return String(localized: "End of \(piece.title). Next: \(nextPiece.title)") }
        if pieces.count > 1 { return String(localized: "End of \(piece.title). End of the programme") }
        return String(localized: "End of \(piece.title)")
    }

    /// Go To: the page holding the bar, with the bar tinted for a moment.
    private func go(to id: String) {
        guard let laidOut, let target = laidOut.page(holding: id) else { return }
        notices = ReaderNotices()
        showingEnd = false
        turnedForward = target >= turner.page
        turner = PageTurner(pageCount: laidOut.pages.count, halfPageTurns: turner.halfPageTurns, page: target)
        tintBar = ScoreLoader.writtenID(id)
        showFirstBar(always: true)
        let number = laidOut.printed[ScoreLoader.writtenID(id)] ?? laidOut.counts[ScoreLoader.writtenID(id)] ?? 0
        UIAccessibility.post(notification: .announcement,
                             argument: String(localized: "Bar \(number), page \(target + 1) of \(laidOut.pages.count)"))
    }

    /// Back to the first page, from Go To or the "Continued from" line.
    private func fromStart() {
        guard let laidOut else { return }
        notices.continuedFrom = nil
        showingEnd = false
        turnedForward = false
        turner = PageTurner(pageCount: laidOut.pages.count, halfPageTurns: turner.halfPageTurns, page: 0)
        tintBar = nil
        showFirstBar(always: true)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Page \(1) of \(laidOut.pages.count)"))
    }

    /// The page in view, kept by its first bar, so the piece opens there next time.
    /// The first page or the end of the piece forgets it.
    private func savePlace() {
        guard let id = laidOutPieceID, id == piece.id, let laidOut else { return }
        if showingEnd || turner.page == 0 {
            ReaderPlaces.forget(id)
        } else if let bar = laidOut.firstDrawnID(onPage: turner.page) {
            ReaderPlaces.keep(bar, for: id)
        }
    }

    private struct PageKey: Hashable {
        var piece: String?
        var page: Int
        var halfway: Bool
        var end: Bool
    }

    private struct SavedPlaceKey: Equatable {
        var piece: String?
        var page: Int
        var end: Bool
    }

    private func goToNextPiece() {
        guard place.next() else { return }
        if !notices.isEmpty { notices = ReaderNotices() }
        startAtEnd = false
        showingEnd = false
        advancing = false
        showPiece()
    }

    /// A new piece came up without the person looking at the strip: say which.
    private func showPiece(announce: Bool = true) {
        // Never show the old piece's page under the new title.
        laidOut = nil
        laidOutPieceID = nil
        layoutVersion += 1
        failed = false
        drawing = false
        openNotes()
        onShow(piece)
        if announce { UIAccessibility.post(notification: .announcement, argument: piece.title) }
    }

    private func layOut(area: CGSize) async {
        guard area.width > 100, area.height > 100 else { return }
        let shown = piece
        let index = place.index
        // Music still on its way isn't engraved: the reader waits for it to arrive.
        guard !shown.isMissing else {
            failed = true
            if advancing {
                advancing = false
                showingEnd = false
            }
            return
        }
        do {
            let result = try await loader.layOut(shown, request: settings.layoutRequest(for: area, centred: true, piece: shown.id))
            // A layout for a size or piece that has since gone is dropped.
            guard !Task.isCancelled, place.index == index, piece == shown else { return }
            var page: Int
            var continuedFrom: Int?
            let newPiece = laidOutPieceID != shown.id
            if !newPiece, let old = laidOut {
                // Same piece, new size, orientation or setting: keep the bar at the top
                // of the page on screen, by its id (a bar played twice by its drawn id).
                if let id = old.firstDrawnID(onPage: turner.page), let found = result.page(holding: id) {
                    page = found
                } else if old.request.playingOrder || result.request.playingOrder {
                    let through = old.pages.count > 1 ? Double(turner.page) / Double(old.pages.count - 1) : 0
                    page = Int((through * Double(max(result.pages.count - 1, 0))).rounded())
                } else {
                    let firstBar = old.firstBars[safe: turner.page] ?? 1
                    page = result.firstBars.lastIndex(where: { $0 <= firstBar }) ?? 0
                }
            } else {
                page = startAtEnd ? result.pages.count - 1 : 0
                if resume, !resumeChecked, !startAtEnd, let kept = ReaderPlaces.place(of: shown.id),
                   let found = result.page(holding: kept), found > 0 {
                    page = found
                    let written = ScoreLoader.writtenID(kept)
                    continuedFrom = result.printed[written] ?? result.counts[written]
                }
                resumeChecked = true
            }
            let turnerNow = PageTurner(pageCount: result.pages.count, halfPageTurns: settings.bool(.halfPageTurns, for: shown.id) && !result.request.oneLine, page: page)
            if advancing {
                // From the end page: the first page scrolls in, as a turn does.
                let scroll = settings.bool(.scrollTurns, for: shown.id) && !reduceMotion
                withAnimation(scroll ? .easeInOut(duration: 0.8) : nil) {
                    laidOut = result
                    laidOutPieceID = shown.id
                    layoutVersion += 1
                    turner = turnerNow
                    showingEnd = false
                }
                advancing = false
                tintBar = nil
                showFirstBar()
            } else {
                laidOut = result
                laidOutPieceID = shown.id
                layoutVersion += 1
            }
            loader.readerArea = area
            if place.hasNext {
                // The rest of the programme laid out ahead, the next piece first, so
                // turning into any of them is immediate.
                let rest = Array(pieces[(place.index + 1)...])
                let settings = settings
                aheadTask?.cancel()
                aheadTask = Task(priority: .utility) {
                    await loader.layOutAhead(rest) { settings.layoutRequest(for: area, centred: true, piece: $0.id) }
                }
            }
            turner = turnerNow
            failed = false
            if newPiece { tell(about: shown, result, continuedFrom: continuedFrom) }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            if advancing {
                advancing = false
                showingEnd = false
            }
        }
    }

    /// Once a piece is laid out: older notes tied to their bars, and the strip's lines
    /// for it, said in one announcement.
    private func tell(about shown: Piece, _ result: LaidOutPiece, continuedFrom: Int?) {
        let gone = notesByPiece[shown.id]?.tieToBars(idsByCount: result.idsByCount, known: result.knownIDs) ?? 0
        var next = notices
        next.continuedFrom = continuedFrom
        if !toldPieces.contains(shown.id) {
            toldPieces.insert(shown.id)
            next.goneNotes = gone > 0 ? gone : nil
            next.keyReminders = settings.bool(.keyReminders, for: shown.id)
        }
        guard next != notices else { return }
        notices = next
        let spoken = next.spoken
        if !spoken.isEmpty {
            // After the piece's title, which a programme announces as it comes up.
            Task {
                try? await Task.sleep(for: .seconds(1))
                UIAccessibility.post(notification: .announcement, argument: spoken)
            }
        }
    }
}

/// The page in view, worked out once: its bars' places, its notes placed on them, and
/// what the strip and VoiceOver say about it.
private struct PageInfo {
    struct Key: Hashable {
        var layout: Int
        var piece: String?
        var page: Int
        var halfway: Bool
        var notes: Int
    }

    var geometry: BarGeometry?
    var upperGeometry: BarGeometry?
    var placed: [PlacedMark] = []
    var upperPlaced: [PlacedMark] = []
    var split: CGFloat?
    var description = Text("")
    var pageText: Text?
    var barsText: Text?
}

/// Keeps the last page's `PageInfo`; a plain class, so storing it doesn't redraw.
private final class PageCache {
    private var key: PageInfo.Key?
    private var value = PageInfo()

    func info(for key: PageInfo.Key, make: () -> PageInfo) -> PageInfo {
        if key != self.key {
            value = make()
            self.key = key
        }
        return value
    }
}

/// The line of handwriting while it's drawn, in a view of its own, so each point of
/// the pen redraws only this and not the whole reader. Touches are in points; the
/// page is drawn at `scale` points a page unit, from `origin` (a screen of one long
/// line starts partway along it).
private struct InkLayer: View {
    let geometry: BarGeometry
    let scale: CGFloat
    let origin: CGPoint
    let tool: NotesTool
    let notes: NotesStore
    @Binding var drawing: Bool
    @State private var line: [CGPoint] = []

    private func toPage(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x / scale, y: origin.y + p.y / scale) }

    var body: some View {
        ZStack {
            Path { path in
                guard let first = line.first else { return }
                path.move(to: first)
                for point in line.dropFirst() { path.addLine(to: point) }
            }
            .stroke(Palette.notes, style: StrokeStyle(lineWidth: geometry.space * scale * 0.22, lineCap: .round, lineJoin: .round))
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    switch tool {
                    case .pen:
                        if !drawing { drawing = true }
                        line.append(value.location)
                    case .eraser:
                        notes.remove(geometry.marks(notes.marks, near: toPage(value.location), radius: geometry.space * 1.5))
                    case .mark: break
                    }
                }.onEnded { value in
                    switch tool {
                    case .pen:
                        // A tap with the pen (often a habit of turning the page) leaves
                        // nothing: only a line that moves is kept.
                        if InkLayer.isLine(line), let mark = geometry.mark(ink: line.map(toPage)) { notes.add(mark) }
                        line = []
                        drawing = false
                    case .mark(let kind):
                        if hypot(value.translation.width, value.translation.height) < 20,
                           let mark = geometry.mark(kind, at: toPage(value.location)) {
                            notes.add(mark)
                        }
                    case .eraser: break
                    }
                })
                .accessibilityLabel("Music")
                .accessibilityHint("Draw or place the chosen mark here.")
        }
    }

    /// More than a tap: the pen travelled at least 6 points.
    static func isLine(_ points: [CGPoint]) -> Bool {
        var travel: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            travel += hypot(b.x - a.x, b.y - a.y)
            if travel >= 6 { return true }
        }
        return false
    }
}

/// Where each piece was left, by the drawn id of the first bar on its page, in this
/// device's settings (not synced: another iPad has its own place).
enum ReaderPlaces {
    private static let key = "readerPlaces"

    static func place(of piece: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[piece]
    }

    static func keep(_ bar: String, for piece: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        guard all[piece] != bar else { return }
        all[piece] = bar
        UserDefaults.standard.set(all, forKey: key)
    }

    static func forget(_ piece: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        guard all.removeValue(forKey: piece) != nil else { return }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// The strip's lines until the next turn.
nonisolated struct ReaderNotices: Equatable {
    /// The battery's level, 0 to 1, when it's low and not charging.
    var battery: Double?
    /// The printed bar the piece opened at, when it returned to where it was left.
    var continuedFrom: Int?
    /// Notes kept on bars no longer in the music.
    var goneNotes: Int?
    var keyReminders = false

    var isEmpty: Bool { battery == nil && continuedFrom == nil && goneNotes == nil && !keyReminders }

    /// A warning at 20% or less while not charging; nothing where the level isn't known.
    static func batteryWarning(level: Float, state: UIDevice.BatteryState) -> Double? {
        guard level >= 0, level <= 0.2, state == .unplugged else { return nil }
        return Double(level)
    }

    @MainActor
    static func batteryWarning() -> Double? {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        return batteryWarning(level: device.batteryLevel, state: device.batteryState)
    }

    var batteryText: String? {
        battery.map { String(localized: "Battery \($0.formatted(.percent.precision(.fractionLength(0)))). Charge before playing.") }
    }

    var continuedText: String? { continuedFrom.map { String(localized: "Continued from bar \($0)") } }

    var goneText: String? {
        goneNotes.map { $0 == 1 ? String(localized: "1 note was on a bar that is gone.") : String(localized: "\($0) notes were on bars that are gone.") }
    }

    var keyRemindersText: String? {
        keyReminders ? String(localized: "Sharps and flats from the key are printed on the notes.") : nil
    }

    /// All of them, for one announcement.
    var spoken: String {
        [batteryText, continuedText, goneText, keyRemindersText].compactMap { $0 }.joined(separator: " ")
    }
}

/// The notices above the strip, one line each; "Continued from bar 33" offers From the
/// Start beside it, or under it where there's no room.
private struct NoticeLines: View {
    let notices: ReaderNotices
    let fromStart: () -> Void
    /// For music that can't be read but has a version before it.
    var restore: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let restore {
                Button("Restore Previous Version", action: restore)
                    .buttonStyle(.largeProminent)
                    .accessibilityShowsLargeContentViewer()
            }
            if let battery = notices.batteryText {
                Label { Text(battery) } icon: { Image(systemName: "battery.25percent") }
                    .accessibilityElement(children: .combine)
            }
            if let continued = notices.continuedText {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { Text(continued); fromStartButton }
                    VStack(alignment: .leading, spacing: 10) { Text(continued); fromStartButton }
                }
            }
            if let gone = notices.goneText { Text(gone) }
            if let key = notices.keyRemindersText { Text(key) }
        }
        .font(.title3.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .air(.horizontal, 32)
        .air(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private var fromStartButton: some View {
        Button("From the Start", action: fromStart)
            .buttonStyle(.large)
            .accessibilityShowsLargeContentViewer()
            .fixedSize()
    }
}

/// The page while there's no music to show: laying out, waiting for it to download,
/// or unreadable with what to do next.
private struct ReaderState: View {
    let waiting: Bool
    let lines: [Text]
    /// Shown after a moment only, so a quick layout doesn't flash it.
    var delayed = false
    @State private var shown = false

    var body: some View {
        VStack(spacing: 20) {
            if shown || !delayed {
                if waiting {
                    ProgressView()
                        .controlSize(.large)
                        .accessibilityHidden(true)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    line
                        .font(index == 0 ? .title.weight(.semibold) : .title2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(32)
        .frame(maxWidth: 640)
        .task {
            guard delayed else { return }
            try? await Task.sleep(for: .milliseconds(400))
            shown = true
        }
    }
}

/// The page after a piece's last: which piece ended and, in a programme, which comes
/// next, in type big enough to read from the stand. The next turn opens that piece.
private struct EndOfPiece: View {
    var title: String
    var next: Piece?
    var inProgramme: Bool

    @ScaledMetric(relativeTo: .largeTitle) private var label: CGFloat = 32
    @ScaledMetric(relativeTo: .largeTitle) private var ended: CGFloat = 48
    @ScaledMetric(relativeTo: .largeTitle) private var coming: CGFloat = 72

    var body: some View {
        VStack(spacing: 0) {
                Text("End of")
                    .font(.system(size: label))
                Text(title)
                    .font(.system(size: ended, weight: .semibold))
                    .padding(.top, label * 0.25)
                if next != nil || inProgramme {
                    Rectangle()
                        .fill(.primary.opacity(0.35))
                        .frame(width: 160, height: 2)
                        .padding(.vertical, label * 1.25)
                }
                if let next {
                    Text("Next")
                        .font(.system(size: label))
                    Text(PartGrouping.parse(next.title).name)
                        .font(.system(size: coming, weight: .bold))
                        .padding(.top, label * 0.25)
                    if let composer = next.composer, !composer.isEmpty {
                        Text(composer)
                            .font(.system(size: label))
                            .padding(.top, label * 0.5)
                    }
                } else if inProgramme {
                    Text("End of the programme")
                        .font(.system(size: ended, weight: .semibold))
                }
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.5)
            .foregroundStyle(.primary)
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The page's own taps and swipes turn: the words only show.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The keys page-turn pedals send (arrows, Page Up and Down, Space), taken by a
/// first-responder view as key commands: they work wherever the reader is, and the
/// titles show in the iPad's shortcut overlay.
private struct PedalKeys: UIViewRepresentable {
    /// False while something else (the written note's field) must keep the keyboard.
    let active: Bool
    let forward: () -> Void
    let back: () -> Void
    let close: () -> Void
    let goTo: () -> Void

    func makeUIView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: KeyCatcherView, context: Context) {
        view.forward = forward
        view.back = back
        view.close = close
        view.goTo = goTo
        view.active = active
        if active { view.claimKeys() } else if view.isFirstResponder { view.resignFirstResponder() }
    }
}

final class KeyCatcherView: UIView {
    var forward: () -> Void = {}
    var back: () -> Void = {}
    var close: () -> Void = {}
    var goTo: () -> Void = {}
    var active = true

    override var canBecomeFirstResponder: Bool { active }

    private var activation: NSObjectProtocol?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        claimKeys()
        // Coming back to the front can leave no first responder: take the keys again.
        if window != nil, activation == nil {
            activation = NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.claimKeys() }
            }
        } else if window == nil, let activation {
            NotificationCenter.default.removeObserver(activation)
            self.activation = nil
        }
    }

    func claimKeys() {
        guard active, window != nil, !isFirstResponder else { return }
        DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let next = String(localized: "Next Page"), previous = String(localized: "Previous Page")
        func command(_ input: String, _ title: String?, _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
            if let title { command.discoverabilityTitle = title } else { command.attributes = .hidden }
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return [
            command(UIKeyCommand.inputRightArrow, next, #selector(nextPage)),
            command(UIKeyCommand.inputDownArrow, nil, #selector(nextPage)),
            command(" ", nil, #selector(nextPage)),
            command(UIKeyCommand.inputLeftArrow, previous, #selector(previousPage)),
            command(UIKeyCommand.inputUpArrow, nil, #selector(previousPage)),
            command(UIKeyCommand.inputEscape, String(localized: "Close"), #selector(closeReader)),
            {
                let goTo = UIKeyCommand(input: "g", modifierFlags: .command, action: #selector(openGoTo))
                goTo.discoverabilityTitle = String(localized: "Go To")
                goTo.wantsPriorityOverSystemBehavior = true
                return goTo
            }(),
        ]
    }

    /// Page Up and Page Down arrive as presses rather than key commands.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            switch press.key?.keyCode {
            case .keyboardPageDown?: forward(); handled = true
            case .keyboardPageUp?: back(); handled = true
            default: break
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    @objc private func nextPage() { forward() }
    @objc private func previousPage() { back() }
    @objc private func closeReader() { close() }
    @objc private func openGoTo() { goTo() }
}

private struct ReaderKey: Hashable {
    var request: LayoutRequest
    var piece: Piece
    /// The same piece twice in a programme (an encore) is laid out again.
    var index: Int
}

/// Layout B's strip: back, title, the bars and page, Go To, Previous Page and Next
/// Page, the next piece in a programme, notes and size. Where the row doesn't fit,
/// the title goes first, since the person chose the piece and the page number
/// matters more; then the page buttons keep their arrows and lose their words.
struct ReaderStrip: View {
    let title: String
    let backTitle: LocalizedStringResource
    let pageText: Text?
    var barsText: Text? = nil
    var nextTitle: String? = nil
    let back: () -> Void
    var next: () -> Void = {}
    var previousPage: () -> Void = {}
    var nextPage: () -> Void = {}
    var goTo: (() -> Void)? = nil
    var notes: (() -> Void)? = nil
    /// The piece read, for the quick settings' size; none, no settings button.
    var pieceID: String? = nil
    @State private var showingSettings = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showTitle: true, words: true)
            row(showTitle: false, words: true)
            row(showTitle: false, words: false)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) { backButton; Spacer(minLength: 0); notesButton; settingsButton }
                HStack(spacing: 16) { pageLabel; Spacer(minLength: 0); goToButton; turnButtons(words: false); nextButton }
            }
        }
        .air(.horizontal, 32)
        .air(.vertical, 18)
        .frame(maxWidth: .infinity)
        // The music is what is read here, at its own size; past the largest standard
        // text size the strip stops growing, or it would leave one line of music. Its
        // controls show large in the Large Content Viewer (touch and hold).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private func row(showTitle: Bool, words: Bool) -> some View {
        HStack(spacing: 20) {
            backButton
            if showTitle {
                // Always there while a programme moves from piece to piece: on two
                // lines, a little smaller, before it would be dropped.
                Text(PartGrouping.parse(title).name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(minWidth: 160, alignment: .leading)
                    .accessibilityLabel(Text(title))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            pageLabel
            goToButton
            notesButton
            settingsButton
            // At the right edge, the way the pages turn.
            turnButtons(words: words)
            nextButton
        }
    }

    @ViewBuilder
    private var goToButton: some View {
        if let goTo {
            Button("Go To", action: goTo)
                .buttonStyle(.large)
                .accessibilityShowsLargeContentViewer()
                .fixedSize()
        }
    }

    /// Previous Page and Next Page, for a finger or Voice Control, beside the taps on
    /// the page itself.
    private func turnButtons(words: Bool) -> some View {
        HStack(spacing: 12) {
            turnButton("Previous Page", systemImage: "arrow.backward", words: words, action: previousPage)
            turnButton("Next Page", systemImage: "arrow.forward", words: words, action: nextPage)
        }
    }

    private func turnButton(_ name: LocalizedStringResource, systemImage: String, words: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if words {
                Text(name).lineLimit(1).fixedSize()
            } else {
                Label { Text(name) } icon: { Image(systemName: systemImage) }
                    .labelStyle(.iconOnly)
                    .font(.title2.weight(.semibold))
            }
        }
        .buttonStyle(LargeButtonStyle(round: !words))
        .accessibilityLabel(Text(name))
        .accessibilityShowsLargeContentViewer {
            Label { Text(name) } icon: { Image(systemName: systemImage) }
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if let pieceID {
            Button { showingSettings = true } label: {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
                    .font(.title2.weight(.semibold))
            }
            .buttonStyle(.largeRound)
            .accessibilityLabel("Settings")
            .accessibilityShowsLargeContentViewer {
                Label("Settings", systemImage: "gearshape")
            }
            .popover(isPresented: $showingSettings) {
                QuickSettings(pieceID: pieceID)
            }
        }
    }

    @ViewBuilder
    private var notesButton: some View {
        if let notes {
            Button("Notes", action: notes)
                .buttonStyle(.large)
                .accessibilityShowsLargeContentViewer()
                .fixedSize()
        }
    }

    @ViewBuilder
    private var nextButton: some View {
        if let nextTitle {
            Button(action: next) {
                Label { Text("Next Piece").lineLimit(1).fixedSize() } icon: { Image(systemName: "chevron.forward") }
                    .labelStyle(TrailingIcon())
            }
            .buttonStyle(.large)
            .accessibilityLabel(Text("Next piece: \(nextTitle)"))
            .accessibilityShowsLargeContentViewer()
            .accessibilityInputLabels([Text("Next Piece")])
        }
    }

    private var backButton: some View {
        Button(action: back) {
            Label { Text(backTitle) } icon: { Image(systemName: "chevron.backward") }
                .fixedSize()
        }
        .buttonStyle(.large)
        .accessibilityLabel(Text("Back to \(Text(backTitle))"))
        .accessibilityShowsLargeContentViewer()
        .accessibilityInputLabels([Text(backTitle), Text("Back")])
    }

    /// The bars as printed, the page under them.
    @ViewBuilder
    private var pageLabel: some View {
        if pageText != nil || barsText != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let barsText {
                    barsText.font(.title3.weight(.semibold))
                }
                if let pageText {
                    pageText.font(barsText == nil ? .title3.weight(.semibold) : .body)
                }
            }
            .monospacedDigit()
            .fixedSize()
            // Changes at once: a fade during a scroll showed "End" and "Page 1" together.
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Words first, the icon after them: a button that goes forward.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.title
            configuration.icon
        }
    }
}

/// The screen stays awake while any reader is open: on the Mac there can be two.
@MainActor
enum AwakeReaders {
    private static var open = 0

    static func opened() {
        open += 1
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func closed() {
        open = max(open - 1, 0)
        if open == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
