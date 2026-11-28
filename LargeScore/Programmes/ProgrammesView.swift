import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Every programme; one can be Today's, and the app opens on it.
struct ProgrammesView: View {
    @Query(sort: \Programme.createdAt, order: .reverse) private var programmes: [Programme]
    @Environment(\.modelContext) private var context
    @Environment(ImportCoordinator.self) private var commands
    @State private var naming = false
    @State private var newName = ""
    @State private var deleting: Programme?
    @State private var path: [Programme] = []
    @MainActor private static var openedToday = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if programmes.isEmpty {
                    VStack(spacing: 20) {
                        Text("No programmes yet")
                            .font(.title.weight(.semibold))
                        Text("A programme lists the pieces for a rehearsal or concert, in the order you play them.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Button("New Programme") { naming = true }
                            .buttonStyle(.largeProminent)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 640)
                    .air(.all, 48)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(programmes) { programme in
                            NavigationLink(value: programme) {
                                ProgrammeRow(programme: programme)
                            }
                            .contextMenu {
                                if !programme.isToday {
                                    Button("Use Today", systemImage: "star") {
                                        programme.makeToday(in: context)
                                        try? context.save()
                                    }
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = programme }
                            }
                            .accessibilityAction(named: Text("Delete")) { deleting = programme }
                        }
                        .onDelete { offsets in deleting = offsets.first.map { programmes[$0] } }
                    }
                    .font(.title3)
                }
            }
            .background(Palette.ground)
            .navigationTitle("Programmes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Programme") { naming = true }
                }
            }
            .navigationDestination(for: Programme.self) { programme in
                ProgrammeDetail(programme: programme)
            }
            .task {
                // At launch, straight into Today's programme; only once, so coming
                // back to this tab later shows the list.
                guard !Self.openedToday, path.isEmpty else { return }
                Self.openedToday = true
                // Pinned on two devices at once, two can be Today: the oldest wins everywhere.
                if let today = programmes.filter(\.isToday).min(by: { ($0.createdAt, $0.name) < ($1.createdAt, $1.name) }) {
                    path = [today]
                }
            }
            .onChange(of: commands.namingProgramme, initial: true) { _, asked in
                if asked { naming = true; commands.namingProgramme = false }
            }
            .alert("New Programme", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) { newName = "" }
                Button("Create") { create() }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .confirmationDialog(Text("Delete \(deleting?.name ?? "")?"), isPresented: present($deleting), titleVisibility: .visible) {
                Button("Delete Programme", role: .destructive) {
                    if let deleting { context.delete(deleting); try? context.save() }
                }
            } message: {
                Text("The pieces stay in the library.")
            }
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !name.isEmpty else { return }
        let programme = Programme(name: name)
        context.insert(programme)
        try? context.save()
        path = [programme]
    }
}

private struct ProgrammeRow: View {
    let programme: Programme

    var body: some View {
        // Counted, not sorted: the row needs only how many.
        let count = (programme.entries ?? []).filter { $0.score != nil }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(programme.name)
                    .font(.title2.weight(.semibold))
                if programme.isToday {
                    Text("Today")
                        .font(.headline)
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 12 + PillShape.roundEnd(14))
                        .air(.vertical, 4)
                        .background(Palette.accent, in: PillShape(radius: 14))
                }
            }
            Text("^[\(count) piece](inflect: true)")
                .foregroundStyle(.secondary)
        }
        .air(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

func present<T>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
}

/// A programme's pieces in order: open one to play from there, or reorder, remove
/// and add pieces.
struct ProgrammeDetail: View {
    @Bindable var programme: Programme
    @Environment(\.modelContext) private var context
    @State private var adding = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        ProgrammePieces(programme: programme, backTitle: LocalizedStringResource(stringLiteral: programme.name),
                        addPieces: { adding = true })
            .navigationTitle(programme.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Rename") {
                        newName = programme.name
                        renaming = true
                    }
                }
            }
            .sheet(isPresented: $adding) { AddPiecesSheet(programme: programme) }
            .alert("Rename Programme", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { programme.name = name; try? context.save() }
                }
            }
    }
}

/// A programme's pieces, numbered in playing order. A piece moves
/// by touching and dragging it; VoiceOver has Move Up and Move Down.
struct ProgrammePieces: View {
    let programme: Programme
    var backTitle: LocalizedStringResource
    /// Shown as a large button after the last piece, where it's always in sight.
    var addPieces: (() -> Void)? = nil
    @Environment(\.modelContext) private var context
    @Environment(ReaderSettings.self) private var settings
    @Environment(ScoreLoader.self) private var loader
    @State private var openAt: OpenAt?
    /// The pieces in playing order, worked out when the programme changes.
    @State private var rows: [Row] = []
    /// Titles of pieces deleted from the library, said once.
    @State private var removed: [String] = []

    struct Row: Identifiable {
        var id: UUID
        var entry: ProgrammeEntry
        var score: Score
        var title: String
        var composer: String?
    }

    /// What the rows are built from: entries, their order and their pieces' titles.
    private struct RowsKey: Hashable {
        struct Item: Hashable {
            var id: UUID
            var order: Int
            var score: UUID?
            var title: String?
            var composer: String?
            var changedAt: Date?
        }
        var items: [Item]
    }

    private var rowsKey: RowsKey {
        RowsKey(items: (programme.entries ?? []).map {
            RowsKey.Item(id: $0.id, order: $0.order, score: $0.score?.id, title: $0.score?.title,
                         composer: $0.score?.composer, changedAt: $0.score?.changedAt)
        })
    }

    var body: some View {
        content
            .task(id: rowsKey) {
                guard !programme.isDeleted else { return }
                rows = programme.orderedEntries.compactMap { entry in
                    entry.score.map { Row(id: entry.id, entry: entry, score: $0, title: PartGrouping.parse($0.shownTitle).name, composer: $0.composer) }
                }
            }
            .task(id: programme.removedTitles) {
                // Said once: read, then forgotten, here and on every device.
                let list = programme.removedList
                guard !list.isEmpty else { return }
                removed = list
                programme.removedTitles = ""
                try? context.save()
                UIAccessibility.post(notification: .announcement, argument: list.map { String(localized: "\($0) was removed from the library") }.joined(separator: ". "))
            }
            // Today's pieces laid out ahead at the reader's size, so none waits to appear.
            .task(id: TodayKey(rows: programme.isToday ? rowsKey : nil, area: loader.readerArea)) {
                guard programme.isToday, let area = loader.readerArea, !programme.isDeleted else { return }
                let settings = settings
                await loader.layOutAhead(programme.scores.map(\.piece)) {
                    settings.layoutRequest(for: area, centred: true, piece: $0.id)
                }
            }
    }

    private struct TodayKey: Hashable {
        var rows: RowsKey?
        var area: CGSize?
    }

    @ViewBuilder
    private var content: some View {
        List {
            if !removed.isEmpty {
                Section {
                    ForEach(removed, id: \.self) { title in
                        Text("\(title) was removed from the library")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("OK") { withAnimation { removed = [] } }
                }
                .font(.title3)
            }
            Section {
                Toggle("Today’s Programme", isOn: Binding(
                    get: { programme.isToday },
                    set: { on in
                        if on { programme.makeToday(in: context) } else { programme.isToday = false }
                        try? context.save()
                    }))
                    .font(.title3)
                    .air(.vertical, 6)
            } footer: {
                Text("Today’s programme is what Large Score opens on.").formNote()
            }
            Section {
                if rows.isEmpty {
                    Text("No pieces yet")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .air(.vertical, 8)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Button {
                        openAt = OpenAt(index: index, pieces: rows.filter { !$0.score.isDeleted }.map(\.score.piece))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 20) {
                            // Shows that a row can be held and dragged to a new place;
                            // VoiceOver has Move Up and Move Down instead.
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.title2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text("\(index + 1)")
                                    .font(.title2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 28, alignment: .trailing)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title)
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let composer = row.composer, !composer.isEmpty {
                                    Text(composer)
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            ForwardChevron()
                        }
                        .air(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(index + 1), \(row.title)"))
                    .accessibilityAction(named: Text("Move Up")) { move(index, by: -1, count: rows.count) }
                    .accessibilityAction(named: Text("Move Down")) { move(index, by: 1, count: rows.count) }
                }
                .onMove { source, destination in
                    programme.move(from: source, to: destination)
                    try? context.save()
                }
                .onDelete { offsets in
                    programme.remove(at: offsets, in: context)
                    try? context.save()
                }
            }
            if let addPieces {
                Section {
                    Button(action: addPieces) {
                        Label("Add Pieces", systemImage: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .air(.vertical, 8)
                    }
                }
            }
        }
        .fullScreenCover(item: $openAt) { open in
            // The pieces as they were when it opened: a change synced from another
            // device mid-concert doesn't move the place or swap the piece.
            ReaderView(pieces: open.pieces, start: open.index, backTitle: backTitle) { piece in
                guard !programme.isDeleted, programme.modelContext != nil else { return }
                programme.scores.first { $0.id.uuidString == piece.id }?.lastOpenedAt = .now
                try? context.save()
            }
        }
    }

    private func move(_ index: Int, by offset: Int, count: Int) {
        let target = index + offset
        guard (0..<count).contains(target) else { return }
        programme.move(from: [index], to: offset > 0 ? target + 1 : target)
        try? context.save()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Moved to \(target + 1)"))
    }

    private struct OpenAt: Identifiable {
        var index: Int
        var pieces: [Piece]
        var id: Int { index }
    }
}

/// Library pieces to add, ticked and added in one go, grouped as the library groups
/// them (other parts apart), with search.
private struct AddPiecesSheet: View {
    let programme: Programme
    @Query(sort: [SortDescriptor(\Score.title, comparator: .localizedStandard)]) private var scores: [Score]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettings.self) private var settings
    @Environment(ImportCoordinator.self) private var importer
    @State private var chosen: Set<UUID> = []
    @State private var search = ""
    @State private var showOthers = false
    @State private var choosingFiles = false
    /// Worked out when the library, the part or the search changes.
    @State private var grouping = LibraryGrouping()
    @State private var byID: [UUID: Score] = [:]

    private struct Key: Hashable {
        var items: [String]
        var ids: [UUID]
        var myPart: Int
        var search: String
    }

    var body: some View {
        NavigationStack {
            Group {
                if scores.isEmpty {
                    VStack(spacing: 20) {
                        Text("The library is empty")
                            .font(.title.weight(.semibold))
                        Button("Add Music") { choosingFiles = true }
                            .buttonStyle(.largeProminent)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .air(.all, 48)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                        .searchable(text: $search, prompt: Text("Title or Composer"))
                }
            }
            .font(.title3)
            .background(Palette.ground)
            .navigationTitle("Add Pieces")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.count > 1 ? "Add \(chosen.count) Pieces" : "Add") {
                        programme.append(scores.filter { chosen.contains($0.id) })
                        try? context.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .presentationSizing(.page)
        .task(id: Key(items: scores.map { $0.title + "|" + ($0.composer ?? "") }, ids: scores.map(\.id),
                      myPart: settings.myPart, search: search)) {
            let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = scores.filter { score in
                !score.isDeleted && (words.isEmpty || score.shownTitle.localizedStandardContains(words)
                    || (score.composer?.localizedStandardContains(words) ?? false))
            }
            grouping = LibraryGrouping(shown.map { (id: $0.id, title: $0.shownTitle, composer: $0.composer) },
                                       myPart: settings.myPart, sort: .title)
            byID = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        // The sheet closes first: the music's own sheet opens over the app.
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: UTType.musicFiles, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            dismiss()
            let settings = settings
            Task { await importer.receive(urls, instruments: settings.instruments, myPart: settings.myPart, context: context) }
        }
    }

    private var list: some View {
        List {
            if grouping.sections.isEmpty && grouping.others.isEmpty {
                Text("Nothing found")
                    .foregroundStyle(Palette.quiet)
                    .air(.vertical, 8)
            }
            ForEach(grouping.sections, id: \.key) { section in
                Section {
                    ForEach(section.rows) { row in
                        if let score = byID[row.id] { pieceRow(row, score: score) }
                    }
                } header: {
                    if !section.key.isEmpty {
                        Text(verbatim: section.key)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Color(uiColor: .label))
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            if !grouping.others.isEmpty {
                Section {
                    if showOthers {
                        ForEach(grouping.others) { row in
                            if let score = byID[row.id] { pieceRow(row, score: score) }
                        }
                    }
                } header: {
                    Button {
                        withAnimation { showOthers.toggle() }
                    } label: {
                        HStack(spacing: 12) {
                            // Opens in place: a filled triangle, pointing in, down when open.
                            DisclosureTriangle(expanded: showOthers)
                            Text("Other Parts")
                            Text(verbatim: "\(grouping.others.count)").foregroundStyle(.secondary)
                        }
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color(uiColor: .label))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: String(AttributedString(localized: "Other Parts, ^[\(grouping.others.count) piece](inflect: true)").characters)))
                    .accessibilityValue(Text(showOthers ? "Shown" : "Hidden"))
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func pieceRow(_ row: LibraryGrouping.Row, score: Score) -> some View {
        let selected = chosen.contains(score.id)
        return Button {
            if selected { chosen.remove(score.id) } else { chosen.insert(score.id) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name).font(.title3.weight(.semibold))
                    if let composer = score.composer, !composer.isEmpty {
                        Text(composer).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let part = row.part {
                    Text("Part \(part)").foregroundStyle(.secondary)
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .accessibilityHidden(true)
                }
            }
            .air(.vertical, 6)
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
