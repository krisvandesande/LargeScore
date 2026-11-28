import SwiftUI

/// The detail pane for a piece that can't be shown as music yet: waiting, converting,
/// failed, stopped, or music that couldn't be shown. Each says where it stands and
/// gives the buttons for what can be done.
struct StatePage: View {
    let job: Job
    /// The music was converted but couldn't be read for the window.
    var unreadable = false
    @EnvironmentObject private var queue: ConversionQueue
    let remove: (Job) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(heading)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if job.state == .converting { ProgressView().controlSize(.large) }
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                buttons
                    .padding(.top, 6)
            }
            .frame(maxWidth: 520)
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(job.title)
    }

    private var heading: String {
        if unreadable { return String(localized: "This music couldn't be shown.") }
        switch job.state {
        case .waiting: return String(localized: "Waiting")
        case .converting: return String(localized: "Converting")
        case .failed: return String(localized: "Not converted")
        case .cancelled: return String(localized: "Converting was stopped.")
        case .ready, .sent: return String(localized: "This music couldn't be shown.")
        }
    }

    private var lines: [String] {
        if unreadable { return [String(localized: "Try Again converts the PDF again.")] }
        switch job.state {
        case .waiting:
            if let problem = queue.problem { return [problem.message] }
            let ahead = queue.waiting(before: job)
            if ahead.count == 1 { return [String(localized: "Waiting for \(ahead[0].title) to be converted first.")] }
            if ahead.count > 1 { return [String(localized: "Waiting for \(ahead.count) pieces to be converted first.")] }
            return [String(localized: "Waiting for the piece before it.")]
        case .converting:
            return [String(localized: "Converting. A long piece can take several minutes."),
                    String(localized: "This Mac stays awake until it's done.")]
        case .failed(let reason):
            var list = [reason]
            if job.failure == nil || job.failure == .noMusic {
                list.append(String(localized: "If it's a scan, scan it again with the page straight, at 300 dpi or more. A photo of a page seldom works."))
            }
            return list
        case .cancelled, .ready, .sent:
            return []
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 12) {
            switch job.state {
            case .converting:
                Button { queue.cancel(job) } label: { Text("Stop Converting").padding(.horizontal, 8) }
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop converting this PDF (⌘.)")
                removeButton
            case .waiting:
                if let problem = queue.problem {
                    Button { NSWorkspace.shared.open(problem.actionURL) } label: { Text(problem.actionTitle).padding(.horizontal, 8) }
                }
                removeButton
            case .failed, .cancelled, .ready, .sent:
                Button { queue.retry(job) } label: { Text("Try Again").padding(.horizontal, 8) }
                    .keyboardShortcut(.defaultAction)
                removeButton
                if case .failed = job.state {
                    Button { Support.sendLog(queue, job: job) } label: { Text("Send Log…").padding(.horizontal, 8) }
                        .help("Make a mail with the log and this PDF, to ask for help")
                }
            }
        }
        .controlSize(.large)
    }

    private var removeButton: some View {
        Button { remove(job) } label: { Text("Remove…").padding(.horizontal, 8) }
            .help("Remove this piece from this Mac")
    }
}

/// The reason nothing can be converted, with the one thing to do about it.
struct ProblemBanner: View {
    let problem: ReaderProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(problem.message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            }
            .font(.headline)
            Button(problem.actionTitle) { NSWorkspace.shared.open(problem.actionURL) }
        }
        .padding(.vertical, 6)
    }
}
