import SwiftUI
import SwiftData

/// How music reaches the library, and what's in the way: iCloud, the Large Score
/// folder the Converter sends to, a folder chosen here, files waiting for a part and
/// PDFs without music. Each state has one plain next step.
struct GettingMusicView: View {
    @Environment(MusicFolder.self) private var folder
    @Environment(ReaderSettings.self) private var settings
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var context
    @State private var choosingFolder = false

    var body: some View {
        Form {
            if folder.librarySyncOff {
                Section {
                    Text(verbatim: MusicFolder.Problem.iCloudOff.line(mac: ThisDevice.isMac))
                        .fixedSize(horizontal: false, vertical: true)
                        .air(.vertical, 4)
                }
            }
            Section {
                StatusRow(name: String(localized: "iCloud"), value: folder.iCloudOn ? String(localized: "On") : String(localized: "Off"))
                StatusRow(name: String(localized: "Large Score Folder"), value: inboxValue)
                StatusRow(name: String(localized: "Last Arrival"),
                          value: folder.lastArrival.map { $0.formatted(date: .long, time: .shortened) } ?? String(localized: "Nothing yet"))
            } header: {
                Text("iCloud Drive").formHeading()
            } footer: {
                if folder.iCloudOn {
                    Text("Large Score Converter on a Mac puts music in the Large Score folder in iCloud Drive, and it is added here by itself.")
                        .formNote()
                } else {
                    Text("Music from Large Score Converter arrives only while iCloud Drive is on. Turn it on in Settings, under your name, with the same Apple Account as the Mac.")
                        .formNote()
                }
            }
            chosenFolder
            if !folder.waiting.isEmpty {
                Section {
                    ForEach(folder.waiting) { file in
                        Text(verbatim: PieceTitle.shown(file.title))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(folder.waiting.count == 1 ? "Choose Part" : "Choose Parts") {
                        folder.chooseParts(instruments: settings.instruments, myPart: settings.myPart, context: context, importer: importer)
                    }
                } header: {
                    Text("Waiting for a Part").formHeading()
                }
            }
            if !folder.lonePDFs.isEmpty {
                Section {
                    ForEach(folder.lonePDFs, id: \.self) { name in
                        Text("\(name) has no music beside it. Convert it with Large Score Converter on the Mac.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("PDFs Without Music").formHeading()
                }
            }
            if let result = folder.lastResult {
                Section {
                    Text(verbatim: result)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Added Last").formHeading()
                }
            }
        }
        .font(.title3)
        .navigationTitle("Getting Music")
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            folder.choose(url)
            Task { await look() }
        }
        .task { await look() }
        .refreshable { await look() }
    }

    private func look() async {
        await folder.look(instruments: settings.instruments, myPart: settings.myPart, context: context, importer: importer)
    }

    /// Never "None" while the folder is still being looked for.
    private var inboxValue: String {
        switch folder.inboxState {
        case .looking: String(localized: "Looking…")
        case .found: String(localized: "Found")
        case .unavailable: String(localized: "Not available")
        }
    }

    @ViewBuilder
    private var chosenFolder: some View {
        Section {
            switch folder.chosen {
            case .none:
                Button("Choose Folder") { choosingFolder = true }
            case .reachable(let name):
                StatusRow(name: String(localized: "Folder"), value: name)
                Button("Choose Another Folder") { choosingFolder = true }
                Button("Stop Using This Folder", role: .destructive) { folder.forget() }
            case .missing(let name):
                // Its name isn't shown as if all were well.
                Text("The folder \(name) can't be found. It may have been moved, renamed or deleted.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Choose Again") { choosingFolder = true }
                Button("Stop Using This Folder", role: .destructive) { folder.forget() }
            }
        } header: {
            Text("Your Own Folder").formHeading()
        } footer: {
            Text("Choose a folder your notation program saves into. New and changed music there is added whenever Large Score comes to the front, and a new version replaces the music of the piece and keeps your notes.")
                .formNote()
        }
    }
}

/// A name and its value: on one line while both fit, the value under the name at the
/// accessibility sizes. Heard as one element.
struct StatusRow: View {
    let name: String
    let value: String
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name)
                    Text(verbatim: value).foregroundStyle(Palette.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent {
                    Text(verbatim: value).foregroundStyle(Palette.quiet)
                } label: {
                    Text(verbatim: name)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: value))
    }
}
