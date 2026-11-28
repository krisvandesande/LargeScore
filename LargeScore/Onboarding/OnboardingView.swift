import SwiftUI
import UniformTypeIdentifiers

/// First launch: the instrument (for the clef of the sample and the part to choose),
/// then the size and line thickness, chosen by looking at real music; then where music
/// comes from, and the pedal, tried here.
struct OnboardingView: View {
    enum Step: Int { case instrument, size, lines, music, pedal }

    @Environment(ReaderSettings.self) private var settings
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var context
    @State private var step = Step.instrument
    @State private var choosingFiles = false
    @State private var pedalPressed = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if step != .instrument {
                        Button {
                            step = Step(rawValue: step.rawValue - 1) ?? .instrument
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                        .buttonStyle(.large)
                    }
                    content(viewport: proxy.size)
                    // The sample fills the room above the button; the other steps
                    // leave it empty.
                    if step != .size && step != .lines { Spacer(minLength: 0) }
                    footer
                }
                .air(.horizontal, 48)
                .air(.vertical, 40)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Content stops at the status bar instead of scrolling under it.
            .clipped()
        }
        .background(Palette.ground)
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: UTType.musicFiles, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await importer.receive(urls, instruments: settings.instruments, myPart: settings.myPart, context: context) }
        }
    }

    @ViewBuilder
    private func content(viewport: CGSize) -> some View {
        switch step {
        case .instrument:
            VStack(alignment: .leading, spacing: 12) {
                ScreenTitle(text: "Which instruments do you play?")
                Text("Large Score picks your part from each piece.")
                    .font(.title3)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InstrumentGrid()
        case .size:
            VStack(alignment: .leading, spacing: 12) {
                ScreenTitle(text: "Choose the music size")
                Text("Put the iPad on your stand and pick the size you read without effort.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MusicSizePreview(card: SampleCard(piece: .sample(for: settings.instrument), description: "Sample music", fills: true))
                .frame(minHeight: 380)
        case .lines:
            ScreenTitle(text: "Choose the line thickness")
            SampleCard(piece: .sample(for: settings.instrument), description: "Sample music", fills: true)
                .frame(minHeight: 320)
            MusicSizePanel(rows: [.lines])
        case .music:
            ScreenTitle(text: "Where your music comes from")
            VStack(alignment: .leading, spacing: 24) {
                route("From a Mac", "Large Score Converter turns PDFs into music and puts it in the Large Score folder in iCloud Drive. It appears here by itself.")
                route("From Files or AirDrop", "Music saved from a notation program can be added from Files, or sent here with AirDrop.")
            }
            Button("Choose Files") { choosingFiles = true }
                .buttonStyle(.large)
        case .pedal:
            PedalPage(pressed: $pedalPressed)
        }
    }

    private func route(_ heading: LocalizedStringResource, _ text: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading)
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.title3)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The last step's button: Skip until the pedal has turned the page, then Start.
    private var footerTitle: LocalizedStringResource {
        switch step {
        case .pedal: pedalPressed ? "Start" : "Skip"
        default: "Continue"
        }
    }

    private var footer: some View {
        Button {
            if let next = Step(rawValue: step.rawValue + 1) {
                step = next
            } else {
                settings.onboardingDone = true
            }
        } label: {
            Text(footerTitle)
                .frame(minWidth: 360)
        }
        .buttonStyle(.largeProminent)
        .disabled(step == .instrument && settings.instruments.isEmpty)
        .frame(maxWidth: .infinity)
    }
}

/// Every instrument as a large button; the chosen one filled and ticked.
struct InstrumentGrid: View {
    @Environment(ReaderSettings.self) private var settings
    @ScaledMetric(relativeTo: .title3) private var minWidth: CGFloat = 220

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 16)], spacing: 16) {
            ForEach(Instrument.allCases) { instrument in
                let selected = settings.instruments.contains(instrument)
                Button {
                    if selected {
                        settings.instruments.removeAll { $0 == instrument }
                    } else {
                        settings.instruments.append(instrument)
                    }
                } label: {
                    HStack(spacing: 12) {
                        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        Text(instrument.title)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LargeButtonStyle(prominent: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
