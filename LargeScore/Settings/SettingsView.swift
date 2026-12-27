import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(ReaderSettings.self) private var settings
    @Environment(MusicFolder.self) private var folder
    @AppStorage(NoteNames.key) private var noteNames = NoteNames.standard

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        SizeSettingsView()
                    } label: {
                        LabeledContent("Music Size") {
                            Text("Size \(settings.sizeStep + 1) of \(ReaderSettings.staffHeights.count)")
                        }
                    }
                    FittingPicker(String(localized: "Lines"), value: settings.boldLines ? String(localized: "Bold") : String(localized: "Thin"), selection: $settings.boldLines) {
                        Text("Thin").tag(false)
                        Text("Bold").tag(true)
                    }
                    FittingPicker(String(localized: "Colour"), value: String(localized: settings.pageColour.title), selection: $settings.pageColour) {
                        ForEach(ReaderSettings.PageColour.allCases) { colour in
                            Text(colour.title).tag(colour)
                        }
                    }
                    FittingPicker(String(localized: "Page Turns"), value: settings.scrollTurns ? String(localized: "Scroll") : String(localized: "Jump"),
                                  selection: $settings.scrollTurns) {
                        Text("Scroll").tag(true)
                        Text("Jump").tag(false)
                    }
                    Toggle("Half-Page Turns", isOn: $settings.halfPageTurns)
                    Toggle("Mark the First Bar", isOn: $settings.markFirstBar)
                } footer: {
                    Text("A half-page turn shows the top of the next page first, so you can read ahead while you finish the bottom. Marking the first bar tints it for a moment after each turn, to show where to start.")
                        .formNote()
                }
                Section {
                    Toggle("Repeats in Playing Order", isOn: $settings.playingOrder)
                    Toggle("Key Reminders", isOn: $settings.keyReminders)
                } footer: {
                    Text("Repeated bars are printed again where they're played, with D.C., D.S. and Coda followed, so pages only turn forward. Key reminders print the key's sharp or flat on every note it applies to.")
                        .formNote()
                }
                Section {
                    NavigationLink {
                        InstrumentSettingsView()
                    } label: {
                        LabeledContent("Instruments") {
                            Text(settings.instruments.map { String(localized: $0.title) }.joined(separator: ", "))
                        }
                    }
                    FittingPicker(String(localized: "My Part"), value: String(localized: "Part \(settings.myPart)"), selection: $settings.myPart) {
                        ForEach(1...4, id: \.self) { Text("Part \($0)").tag($0) }
                    }
                    FittingPicker(String(localized: "Note Names"), value: noteNames.title, selection: $noteNames) {
                        ForEach(NoteNames.allCases) { names in
                            Text(verbatim: names.title).tag(names)
                        }
                    }
                    // A row like the others: it goes to Large Score's page in the
                    // Settings app, where the language is chosen.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            Text("Language")
                            Spacer(minLength: 16)
                            Text(Self.languageName).foregroundStyle(.secondary)
                            // Placed where the system draws the chevrons of the rows above
                            // (measured on the iPad: 2 pt further from the value, 1.5 pt in).
                            ForwardChevron()
                                .padding(.leading, 2)
                                .padding(.trailing, 1.5)
                        }
                        .foregroundStyle(Color(uiColor: .label))
                        .contentShape(Rectangle())
                    }
                    .accessibilityValue(Text(Self.languageName))
                    .accessibilityHint("Opens Large Score in the Settings app, where the language is chosen.")
                } footer: {
                    Text("New music opens on this part, and the Library lists it first among the parts of a piece.")
                        .formNote()
                }
                Section {
                    NavigationLink {
                        GettingMusicView()
                    } label: {
                        HStack(spacing: 12) {
                            Text("Getting Music")
                            if folder.problem != nil {
                                Spacer(minLength: 8)
                                // Words, not only a colour or a symbol.
                                Text("Needs Attention").foregroundStyle(Palette.quiet)
                            }
                        }
                    }
                    NavigationLink("Turn Pages with a Pedal") {
                        PedalPage(inSettings: true)
                    }
                }
                Section {
                    NavigationLink("About") { AboutView() }
                }
            }
            .font(.title3)
            .navigationTitle("Settings")
        }
    }
}

struct SizeSettingsView: View {
    @Environment(ReaderSettings.self) private var settings

    var body: some View {
        // The music at its real size, as wide as the reader's page, so the lines
        // break where they will when reading.
        MusicSizePreview(card: SampleCard(piece: .sample(for: settings.instrument), description: "Sample music",
                                          fills: true, asPage: true), floating: true)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Music Size")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct InstrumentSettingsView: View {
    var body: some View {
        ScrollView {
            InstrumentGrid()
                .air(.all, 32)
        }
        .background(Palette.ground)
        .navigationTitle("Instruments")
    }
}

struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: version)
                Link("Help", destination: Support.helpURL)
                Link("Source Code", destination: Support.sourceURL)
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Large Score").font(.headline)
                    Text("MIT License")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Verovio").font(.headline)
                    Text("GNU Lesser General Public License 3.0. Large Score uses Verovio unchanged; its source and Large Score's own let you build the app with another version.")
                    Link(destination: URL(string: "https://github.com/rism-digital/verovio")!) {
                        Text(verbatim: "github.com/rism-digital/verovio")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Leipzig, Bravura").font(.headline)
                    Text("SIL Open Font License 1.1")
                }
            } header: {
                Text("Licences").formHeading()
            }
        }
        .font(.title3)
        .navigationTitle("About")
    }
}

extension SettingsView {
    /// The language the app shows itself in, named in that language ("English", "Nederlands").
    static var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = Locale(identifier: code)
        return locale.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code
    }
}
