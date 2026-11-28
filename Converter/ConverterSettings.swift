import SwiftUI

/// The Converter's Settings window (⌘,): how notes are named in the inspector, the
/// proofreader and the drag label (the same setting as the iPad's Note Names), and
/// whether PDFs put in the PDF In folder are added.
struct ConverterSettings: View {
    @AppStorage(NoteNames.key) private var noteNames = NoteNames.standard
    @AppStorage(Inbox.settingKey) private var watchInbox = true

    var body: some View {
        Form {
            Picker("Note Names:", selection: $noteNames) {
                ForEach(NoteNames.allCases) { names in
                    Text(verbatim: names.title).tag(names)
                }
            }
            .pickerStyle(.radioGroup)

            Divider()
                .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Add PDFs from the PDF In folder", isOn: $watchInbox)
                Text("PDF In is in the Large Score folder in iCloud Drive. Added PDFs move to PDF In, Added.")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.body)
        .padding(20)
        .frame(width: 380)
    }
}
