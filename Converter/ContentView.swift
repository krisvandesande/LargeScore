import SwiftUI
import UniformTypeIdentifiers

/// The pieces on the left, newest last; the chosen one on the right. PDFs dropped
/// anywhere on the window are added.
struct ContentView: View {
    @EnvironmentObject private var queue: ConversionQueue
    @State private var selection: UUID?
    @State private var dropping = false
    @State private var confirmingAll = false
    @State private var removing: Job?
    @State private var message: String?

    private func title(_ group: JobGroup) -> Text {
        switch group {
        case .new: Text("New")
        case .toCheck: Text("To Check")
        case .inLibrary: Text("In the Library")
        }
    }

    var body: some View {
        // Worked out once per change of the list, not per redraw.
        let sections = queue.sections
        let readyCount = sections.first { $0.group == .toCheck }?.jobs.count ?? 0
        NavigationView {
            List(selection: $selection) {
                if let problem = queue.problem {
                    ProblemBanner(problem: problem)
                }
                // Where each piece is: being converted, waiting to be checked, or sent.
                ForEach(sections, id: \.group) { section in
                    Section {
                        ForEach(section.jobs) { job in
                            JobRow(job: job)
                                .tag(job.id)
                                .contextMenu {
                                    switch job.state {
                                    case .failed, .cancelled:
                                        Button("Try Again") { queue.retry(job) }
                                    case .converting:
                                        Button("Stop Converting") { queue.cancel(job) }
                                    default:
                                        EmptyView()
                                    }
                                    if job.changedSinceSent {
                                        Button("Send Again") { sendAgain(job) }
                                    }
                                    Button("Remove…") { removing = job }
                                }
                        }
                    } header: {
                        HStack {
                            title(section.group)
                            Spacer()
                            Text(verbatim: "\(section.jobs.count)").monospacedDigit()
                                // As far in from the right as the title is from the left (14 pt).
                                .padding(.trailing, 11)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(title(section.group))
                        .accessibilityValue(Text(verbatim: "\(section.jobs.count)"))
                        .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 220)
            .onDeleteCommand {
                if let job = queue.job(selection) { removing = job }
            }
            .toolbar {
                ToolbarItem {
                    Button { queue.choosePDFs() } label: {
                        Label("Add PDFs", systemImage: "plus")
                    }
                    .help("Add PDFs to convert (⌘O)")
                }
                ToolbarItem {
                    Button("Add All to Library") { confirmingAll = true }
                        .disabled(readyCount == 0)
                        .help("Send every piece under To Check to the library as it is")
                }
            }

            detail
        }
        .onChange(of: selection) { queue.selectedID = $0 }
        .confirmationDialog(Text(readyCount == 1 ? "Add 1 piece to the library?" : "Add \(readyCount) pieces to the library?"),
                            isPresented: $confirmingAll) {
            Button("Add All to Library") {
                let result = queue.sendAllReady()
                message = result.problem ?? (result.sent == 1
                    ? String(localized: "1 piece is in the library.")
                    : String(localized: "\(result.sent) pieces are in the library."))
            }
        } message: {
            if ConversionQueue.sendsToOwnFolder {
                Text("They go as they are, named after their PDFs. The iPad marks them to check against the PDF.")
            } else {
                Text("They go as they are, named after their PDFs. The iPad marks them to check against the PDF. The music goes to the Large Score folder in iCloud Drive. To see it on the iPad, choose that folder in Large Score's Settings.")
            }
        }
        .confirmationDialog(Text("Remove \(removing?.title ?? "")?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { job in
            Button("Remove", role: .destructive) {
                if selection == job.id { selection = nil }
                queue.remove(job)
                removing = nil
            }
        } message: { job in
            Text(job.removalMessage)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
        // Files from Finder, and PDFs another app promises (a Mail attachment).
        .onDrop(of: [.fileURL, .pdf], isTargeted: $dropping) { providers in
            let taken = Drop.mayHold(providers.map(\.registeredTypeIdentifiers))
            Task {
                let found = await Drop.load(providers)
                if taken { queue.add(found.pdfs) }
                if let refused = Drop.message(rejected: found.others) {
                    message = refused
                }
            }
            return taken
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor, lineWidth: 4)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    private func sendAgain(_ job: Job) {
        message = queue.sendAgain(job) ?? String(localized: "\(job.title) is in the library.")
    }

    @ViewBuilder
    private var detail: some View {
        if let job = queue.job(selection) {
            if job.isConverted {
                if let xml = queue.musicXML(of: job) {
                    PieceView(job: job, xml: xml)
                        .id(job.id)
                        .toolbar {
                            // A toolbar can't hold an `if` before macOS 13: the item is always there, its button only when needed.
                            ToolbarItem {
                                if job.changedSinceSent {
                                    Button("Send Again") { sendAgain(job) }
                                        .help("Send the changed music to the library again")
                                }
                            }
                        }
                } else {
                    StatePage(job: job, unreadable: true) { removing = $0 }
                }
            } else {
                StatePage(job: job) { removing = $0 }
            }
        } else if queue.jobs.isEmpty {
            VStack(spacing: 20) {
                Text("Drag PDFs here")
                    .font(.largeTitle.weight(.semibold))
                Text("Each one is converted to music you can check against the PDF, fix, and send to the library on the iPad.")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                Button { queue.choosePDFs() } label: {
                    Text("Add PDFs…").font(.body).padding(.horizontal, 8)
                }
                .controlSize(.large)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("Choose a piece on the left.")
                .font(.body)
                .foregroundColor(.secondary)
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct JobRow: View {
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.title)
                .font(.headline)
                .lineLimit(2)
            // The section already says "To Check" or "In the Library"; new ones say how far along.
            if let status {
                HStack(spacing: 6) {
                    if job.state == .converting { ProgressView().controlSize(.small) }
                    Text(status)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var status: String? {
        switch job.state {
        case .waiting: String(localized: "Waiting")
        case .converting: String(localized: "Converting")
        case .failed: String(localized: "Not converted")
        case .cancelled: String(localized: "Stopped")
        case .sent: job.changedSinceSent ? String(localized: "Changed since sent") : nil
        case .ready: nil
        }
    }
}
