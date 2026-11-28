import SwiftUI
import SwiftData
import UIKit

/// The notes of the piece in the reader: read once into values, written straight
/// to the store, with an undo that lasts until the reader closes (page turns keep it).
@Observable
final class NotesStore {
    private(set) var marks: [Mark] = [] { didSet { version &+= 1 } }
    /// Goes up with every change to `marks`, so the reader works out a page's notes
    /// again only when they change.
    private(set) var version = 0
    private let stored: Score?
    /// The piece while it still exists: deleted on another device while open, reading
    /// it would stop the app.
    private var score: Score? {
        guard let stored, !stored.isDeleted, stored.modelContext != nil else { return nil }
        return stored
    }
    private let context: ModelContext

    private enum Change {
        case added(Mark)
        case removed([Mark])
    }
    private var changes: [Change] = []

    init(pieceID: String, context: ModelContext) {
        self.context = context
        let id = UUID(uuidString: pieceID)
        stored = id.flatMap { id in
            try? context.fetch(FetchDescriptor<Score>(predicate: #Predicate { $0.id == id })).first
        }
        marks = stored?.annotations?.map(\.mark) ?? []
    }

    /// The piece in the library, while it exists.
    var libraryScore: Score? { score }

    /// Only pieces in the library take notes; the bundled sample doesn't.
    var canAnnotate: Bool { score != nil }
    var canUndo: Bool { !changes.isEmpty }

    var note: String {
        get { score?.note ?? "" }
        set {
            score?.note = newValue
            try? context.save()
        }
    }

    func add(_ mark: Mark) {
        insert(mark)
        changes.append(.added(mark))
        save()
    }

    func remove(_ removed: [Mark]) {
        guard !removed.isEmpty else { return }
        delete(removed)
        changes.append(.removed(removed))
        save()
    }

    /// Ties notes made before bars had ids to their bar's id, once, by their count in
    /// the music as it is now, and saves. Returns how many notes are on bars no longer
    /// in the music: they are kept, in case the bars come back.
    @discardableResult
    func tieToBars(idsByCount: [Int: String], known: Set<String>) -> Int {
        guard let score, !known.isEmpty else { return 0 }
        var changed = false
        for annotation in score.annotations ?? [] where annotation.barID == nil {
            if let id = idsByCount[annotation.bar] {
                annotation.barID = id
                changed = true
            }
        }
        if changed {
            marks = Self.tied(marks, idsByCount: idsByCount)
            save()
        }
        return Self.gone(marks, known: known)
    }

    /// The same, on values: a note without a bar id gets the id of the bar at its count.
    static func tied(_ marks: [Mark], idsByCount: [Int: String]) -> [Mark] {
        marks.map { mark in
            guard mark.barID == nil, let id = idsByCount[mark.bar] else { return mark }
            var tied = mark
            tied.barID = id
            return tied
        }
    }

    /// Notes whose bar id isn't in the music.
    static func gone(_ marks: [Mark], known: Set<String>) -> Int {
        marks.filter { $0.barID.map { !known.contains($0) } ?? false }.count
    }

    func undo() {
        guard let last = changes.popLast() else { return }
        switch last {
        case .added(let mark): delete([mark])
        case .removed(let marks): marks.forEach(insert)
        }
        save()
    }

    private func insert(_ mark: Mark) {
        guard let score else { return }
        let annotation = Annotation(mark: mark)
        annotation.score = score
        score.annotations = (score.annotations ?? []) + [annotation]
        marks.append(mark)
    }

    private func delete(_ gone: [Mark]) {
        let ids = Set(gone.map(\.id))
        for annotation in score?.annotations ?? [] where ids.contains(annotation.id) {
            score?.annotations?.removeAll { $0 === annotation }
            context.delete(annotation)
        }
        marks.removeAll { ids.contains($0.id) }
    }

    private func save() { try? context.save() }
}

enum NotesTool: Hashable {
    case pen, eraser
    case mark(MarkKind)

    var title: LocalizedStringResource {
        switch self {
        case .pen: "Pen"
        case .eraser: "Eraser"
        case .mark(let kind):
            switch kind {
            case .breath: "Breath"
            case .fermata: "Fermata"
            case .finger1: "1"
            case .finger2: "2"
            case .finger3: "3"
            case .finger4: "4"
            case .finger5: "5"
            case .watch: "Watch"
            case .circle: "Circle Bar"
            case .highlight: "Highlight Bar"
            case .wrongNote: "Wrong Note"
            case .ink: "Pen"
            }
        }
    }

    /// What VoiceOver and Voice Control call it, where the shown word is a digit.
    var spokenTitle: LocalizedStringResource {
        switch self {
        case .mark(.finger1): "Finger 1"
        case .mark(.finger2): "Finger 2"
        case .mark(.finger3): "Finger 3"
        case .mark(.finger4): "Finger 4"
        case .mark(.finger5): "Finger 5"
        default: title
        }
    }

    static let all: [NotesTool] = [.pen, .eraser, .mark(.breath), .mark(.fermata),
                                   .mark(.finger1), .mark(.finger2), .mark(.finger3), .mark(.finger4), .mark(.finger5),
                                   .mark(.watch), .mark(.wrongNote), .mark(.circle), .mark(.highlight)]
}

/// The strip while writing notes: "Writing Notes" and Done, the tools, then undo, the
/// written note and the page buttons. Wraps onto more rows when the words are large.
struct NotesPalette: View {
    @Binding var tool: NotesTool
    let canUndo: Bool
    let pageText: Text?
    let undo: () -> Void
    let writtenNote: () -> Void
    let previousPage: () -> Void
    let nextPage: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Clearly in notes mode: a tap on the music writes here rather than turning.
            HStack(spacing: 16) {
                Text("Writing Notes")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Done", action: done)
                    .buttonStyle(.largeProminent)
                    .accessibilityShowsLargeContentViewer()
                    .accessibilityLabel("Done Writing Notes")
                    .accessibilityInputLabels([Text("Done"), Text("Done Writing Notes")])
            }
            FlowLayout(spacing: 10, lineSpacing: 10) {
                ForEach(NotesTool.all, id: \.self) { item in
                    let selected = tool == item
                    Button { tool = item } label: {
                        HStack(spacing: 8) {
                            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                            Text(item.title)
                        }
                    }
                    .buttonStyle(LargeButtonStyle(prominent: selected))
                    .accessibilityShowsLargeContentViewer()
                    .accessibilityLabel(Text(item.spokenTitle))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            FlowLayout(spacing: 10, lineSpacing: 10) {
                Button("Undo", action: undo)
                    .buttonStyle(.large)
                    .accessibilityShowsLargeContentViewer()
                    .disabled(!canUndo)
                Button("Written Note", action: writtenNote)
                    .buttonStyle(.large)
                    .accessibilityShowsLargeContentViewer()
                Button("Previous Page", action: previousPage)
                    .buttonStyle(.large)
                    .accessibilityShowsLargeContentViewer()
                Button("Next Page", action: nextPage)
                    .buttonStyle(.large)
                    .accessibilityShowsLargeContentViewer()
                if let pageText {
                    pageText
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .frame(minHeight: 64)
                }
            }
        }
        .air(.horizontal, 24)
        .air(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Capped like the reader's strip, so the music keeps the screen; every button
        // shows large in the Large Content Viewer (touch and hold).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
    }
}

/// The note in words about the whole piece.
struct WrittenNoteSheet: View {
    let store: NotesStore
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private func save() {
        let kept = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if kept != store.note { store.note = kept }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Note on This Piece")
                    .font(.headline)
                    .foregroundStyle(Palette.quiet)
                    .accessibilityHidden(true)
                TextEditor(text: $text)
                    .font(.title2)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("Note on This Piece")
                    .focused($focused)
            }
            .air(.all, 24)
            .background(Palette.ground)
            .navigationTitle("Written Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear { text = store.note }
        // Swiped down, the words are kept as written, the same as Done.
        .onDisappear(perform: save)
        .task {
            // Ready to type at once, once the sheet has finished coming up.
            try? await Task.sleep(for: .milliseconds(400))
            focused = true
        }
    }
}

extension Palette {
    /// Text on the notes colour: white on the red (6.5:1), black on the light red (9.2:1).
    static let onNotes = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    })

    /// Notes in a colour of their own, apart from the printed music: 6.4:1 on white,
    /// 8:1 on black.
    static let notes = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0x8A / 255, blue: 0x80 / 255, alpha: 1)
            : UIColor(red: 0xB3 / 255, green: 0x26 / 255, blue: 0x1E / 255, alpha: 1)
    })
}
