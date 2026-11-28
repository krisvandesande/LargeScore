import SwiftUI

/// The Converter's Settings window (⌘,): how notes are named in the inspector, the
/// proofreader and the drag label. The same setting as the iPad's Note Names.
struct ConverterSettings: View {
    @AppStorage(NoteNames.key) private var noteNames = NoteNames.standard

    var body: some View {
        Form {
            Picker("Note Names:", selection: $noteNames) {
                ForEach(NoteNames.allCases) { names in
                    Text(verbatim: names.title).tag(names)
                }
            }
            .pickerStyle(.radioGroup)
        }
        .font(.body)
        .padding(20)
        .frame(width: 320)
    }
}
