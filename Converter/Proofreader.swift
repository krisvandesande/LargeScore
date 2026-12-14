import SwiftUI
import PDFKit

/// Goes through what Audiveris often gets wrong, one thing at a time: the bar as the
/// PDF has it, above the music where it is fixed (drag the notes, or the inspector).
/// A fixed item drops off by itself; Looks Right passes one that was read right.
struct Proofreader: View {
    @ObservedObject var model: FixModel
    /// Where each bar is on the PDF, once the PDF's staves have been found.
    let pdf: PDFDocument?
    let staves: [PDFPlaces.Staff]?
    /// Return passes an item only while the music has the keyboard.
    @ObservedObject var focus = MusicFocus()
    /// The Checked Against the PDF tick, set when the last item is done.
    var checked: Binding<Bool> = .constant(false)
    /// Sends the piece to the library, offered once everything is checked.
    var send: (() -> Void)?
    /// "Send Again" once the library has a copy.
    var sendTitle: LocalizedStringKey = "Send to Library"
    @State private var index = 0
    @State private var picture: NSImage?
    /// Why the PDF's bar can't be shown, when it can't.
    @State private var noPicture: String?
    /// Each bar's place on the PDF, worked out once per version of the music.
    @State private var layout: (version: Date, layout: PDFPlaces.Layout)?
    /// Whether there was something to check while the piece was open, so that
    /// finishing the last one sets the tick.
    @State private var hadItems = false

    private var items: [FixModel.CheckItem] { model.checkItems }
    private var current: FixModel.CheckItem? {
        let items = items
        return items.isEmpty ? nil : items[min(index, items.count - 1)]
    }

    var body: some View {
        Group {
            if let current {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(heading(current))
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 12)
                        Text(items.count == 1 ? String(localized: "1 to check") : String(localized: "\(items.count) to check"))
                            .foregroundColor(.secondary)
                    }
                    Label {
                        Text(reason(current)).foregroundColor(.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if let noPicture {
                        Text(noPicture)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let picture {
                        Image(nsImage: picture)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 140)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                            .accessibilityLabel(Text("The line on the PDF"))
                    }
                    HStack(spacing: 8) {
                        fix(current)
                        Spacer(minLength: 8)
                        if items.count > 1 {
                            Button("Next") { index = (min(index, items.count - 1) + 1) % items.count }
                                .help("Leave this for now and go to the next one")
                                .accessibilityLabel(Text("Next to Check"))
                        }
                        Button("Looks Right") { passRight(current) }
                            .shortcut(.return, modifiers: [], when: focus.focused)
                            .help(current == .key ? "The PDF has no sharps or flats either (Return in the music)" : "The PDF has it like this (Return in the music)")
                    }
                    .controlSize(.large)
                }
                .font(.body)
                .padding(FixPanel.inset)
                .task(id: Shown(item: current, version: model.version, found: staves != nil)) {
                    model.show(current)
                    showPicture(for: current)
                }
            } else {
                allChecked
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { hadItems = !items.isEmpty }
        .onChange(of: items.isEmpty) { empty in
            if !empty { hadItems = true; return }
            guard hadItems else { return }
            // The last one done: the piece is checked, and sending is the next step.
            hadItems = false
            checked.wrappedValue = true
            Announce.say(String(localized: "All checked"))
        }
    }

    /// Nothing left: the tick, and Send to Library.
    private var allChecked: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("All checked").foregroundColor(.primary)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            }
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            Toggle("Checked Against the PDF", isOn: checked)
                .toggleStyle(.checkbox)
                .fixedSize()
            if let send {
                Button(sendTitle, action: send)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .help("Put the music and the PDF in iCloud Drive for the iPad (⌘Return)")
            }
        }
        .controlSize(.large)
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, FixPanel.inset)
        .padding(.vertical, 12)
    }

    private struct Shown: Hashable {
        var item: FixModel.CheckItem
        var version: Date
        var found: Bool
    }

    private func heading(_ item: FixModel.CheckItem) -> String {
        switch item {
        case .key: String(localized: "Key")
        case .time: String(localized: "Time Signature")
        case .line(let id):
            if let line = model.linesInWrongClef.first(where: { $0.bar == id }),
               let first = model.barNumbers[line.bar], let last = model.barNumbers[line.lastBar] {
                String(localized: "Bars \(first) to \(last)")
            } else {
                String(localized: "Clef")
            }
        case .bar(let id): model.barNumbers[id].map { String(localized: "Bar \($0)") } ?? String(localized: "Bar")
        }
    }

    private func reason(_ item: FixModel.CheckItem) -> String {
        switch item {
        case .key: return String(localized: "No key was read.")
        case .time:
            guard let suggested = model.suggestedTime else { return String(localized: "No time signature was read.") }
            if model.timeMissing { return String(localized: "No time signature was read. Most bars hold \(suggested.beats)/\(suggested.beatType).") }
            let written = model.firstBar.map { model.time(atBar: $0) } ?? (beats: 4, beatType: 4)
            return String(localized: "Most bars hold \(suggested.beats)/\(suggested.beatType), not \(written.beats)/\(written.beatType).")
        case .line(let id):
            guard let line = model.linesInWrongClef.first(where: { $0.bar == id }) else { return "" }
            return String(localized: "These notes sit far off the staff in the \(line.written.name.lowercased()). They fit the \(line.fits.name.lowercased()).")
        case .bar(let id):
            let time = model.time(atBar: id)
            return String(localized: "The notes don't add up to \(time.beats)/\(time.beatType).")
        }
    }

    @ViewBuilder
    private func fix(_ item: FixModel.CheckItem) -> some View {
        switch item {
        case .key:
            Menu {
                ForEach(MusicXMLEdit.keys.reversed(), id: \.self) { fifths in
                    Button(KeyName.name(fifths)) { model.setKey(fifths, fromStart: true) }
                }
            } label: {
                Text("Set Key")
            }
            .fixedSize()
        case .time:
            if let suggested = model.suggestedTime {
                Button("Set \(suggested.beats)/\(suggested.beatType)") { model.setSuggestedTime() }
                    .fixedSize()
            }
            Menu {
                ForEach(0..<FixPanel.times.count, id: \.self) { index in
                    let time = FixPanel.times[index]
                    Button("\(time.0)/\(time.1)") { model.setTimeThroughout(beats: time.0, beatType: time.1) }
                }
            } label: {
                Text("Set Time")
            }
            .fixedSize()
        case .line(let id):
            if let line = model.linesInWrongClef.first(where: { $0.bar == id }) {
                Button("Use \(line.fits.name) Here") { model.setLineClef(id) }
                    .help("Write this clef at the start of the line, keeping the notes as they are")
                    .fixedSize()
            }
        case .bar(let id):
            if model.shortBars.contains(id) {
                Button("Fill with Rests") { model.fillBar(id) }
                    .help("Add rests at the end of this bar until it adds up")
                    .fixedSize()
            }
        }
    }

    private func passRight(_ item: FixModel.CheckItem) {
        // No key on the PDF either: written down as no sharps or flats, so the piece
        // isn't flagged again.
        if item == .key { model.setKey(0, fromStart: true) } else { model.pass(item) }
    }

    /// The PDF's line for an item, or one line saying why it can't be shown. Nothing
    /// is said while the PDF's staves are still being found.
    private func showPicture(for item: FixModel.CheckItem) {
        guard let pdf, let staves, let bar = model.bar(of: item) else {
            picture = nil
            noPicture = nil
            return
        }
        let places: PDFPlaces.Layout
        if let layout, layout.version == model.version {
            places = layout.layout
        } else {
            places = PDFPlaces.layout(in: model.xml, staves: staves)
            layout = (model.version, places)
        }
        guard let place = places.places[bar] else {
            picture = nil
            noPicture = places.pdfHasMoreStaves
                ? String(localized: "The PDF has more staves than this part.")
                : String(localized: "This bar couldn't be found on the PDF.")
            return
        }
        let mark: Bool
        if case .bar = item { mark = true } else { mark = false }
        picture = PDFPlaces.picture(of: place, in: pdf, mark: mark)
        noPicture = picture == nil ? String(localized: "This bar couldn't be found on the PDF.") : nil
    }
}
