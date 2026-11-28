import SwiftUI

/// A place in the music people name in rehearsal: a rehearsal mark ("from letter C"),
/// the start of a repeat, the segno or the coda. Found once per layout, in the first
/// part (Verovio draws each bar with the first part's id).
nonisolated struct Landmark: Hashable, Sendable, Identifiable {
    enum Kind: Hashable, Sendable { case rehearsal, repeatStart, segno, coda }

    var kind: Kind
    /// The rehearsal mark's words; empty for the others.
    var text: String = ""
    /// The bar's written id (`ls-m…`).
    var barID: String
    /// The bar's number as printed.
    var bar: Int

    var id: String { "\(kind)-\(barID)-\(text)" }

    private static let rehearsal = try! NSRegularExpression(pattern: #"<rehearsal\b[^>]*>([^<]*)</rehearsal>"#)
    private static let repeatStart = try! NSRegularExpression(pattern: #"<repeat\b[^>]*direction="forward""#)
    private static let segno = try! NSRegularExpression(pattern: #"<segno[\s/>]"#)
    private static let coda = try! NSRegularExpression(pattern: #"<coda[\s/>]"#)

    /// Every landmark in the first part, in the order of the music. `printed` gives each
    /// bar's printed number by id (`MusicXMLEdit.barNumbers`); bars without one are skipped.
    static func find(in xml: String, printed: [String: Int]) -> [Landmark] {
        guard let partOpen = xml.range(of: #"<part(\s[^>]*)?>"#, options: .regularExpression) else { return [] }
        let partEnd = xml.range(of: "</part>", range: partOpen.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        var result: [Landmark] = []
        var search = partOpen.upperBound
        while let open = xml.range(of: #"<measure(\s[^>]*)?>"#, options: .regularExpression, range: search..<partEnd) {
            let close = xml.range(of: "</measure>", range: open.upperBound..<partEnd)?.upperBound ?? partEnd
            search = close
            guard let id = String(xml[open]).firstMatch(#"\bid="([^"]+)""#), let number = printed[id] else { continue }
            let bar = String(xml[open.upperBound..<close])
            let whole = NSRange(bar.startIndex..., in: bar)
            if repeatStart.firstMatch(in: bar, range: whole) != nil {
                result.append(Landmark(kind: .repeatStart, barID: id, bar: number))
            }
            if segno.firstMatch(in: bar, range: whole) != nil {
                result.append(Landmark(kind: .segno, barID: id, bar: number))
            }
            if coda.firstMatch(in: bar, range: whole) != nil {
                result.append(Landmark(kind: .coda, barID: id, bar: number))
            }
            for match in rehearsal.matches(in: bar, range: whole) {
                guard let range = Range(match.range(at: 1), in: bar) else { continue }
                let text = MusicXMLEdit.unescape(String(bar[range])).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result.append(Landmark(kind: .rehearsal, text: text, barID: id, bar: number)) }
            }
        }
        return result
    }

    /// What the button shows in large type.
    var title: Text {
        switch kind {
        case .rehearsal: Text(verbatim: text)
        case .repeatStart: Text("Repeat")
        case .segno: Text("Segno")
        case .coda: Text("Coda")
        }
    }

    /// What VoiceOver says: the kind as well as the bar.
    var spokenTitle: Text {
        switch kind {
        case .rehearsal: Text("Rehearsal mark \(text), bar \(bar)")
        case .repeatStart: Text("Repeat, bar \(bar)")
        case .segno: Text("Segno, bar \(bar)")
        case .coda: Text("Coda, bar \(bar)")
        }
    }
}

/// Go To: large buttons for the start, each rehearsal mark, repeat start, segno and
/// coda, and a number pad for a bar. Choosing one turns to the page that holds it.
struct GoToSheet: View {
    let landmarks: [Landmark]
    /// The printed bar numbers the music has.
    let bars: ClosedRange<Int>?
    /// The bar id for a printed number, nil when there is no such bar.
    let barID: (Int) -> String?
    let fromStart: () -> Void
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var digits = ""

    private var typed: Int? { Int(digits) }
    private var typedID: String? { typed.flatMap(barID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    FlowLayout(spacing: 12, lineSpacing: 12) {
                        Button {
                            dismiss()
                            fromStart()
                        } label: {
                            Text("From the Start")
                        }
                        .buttonStyle(.large)
                        .accessibilityShowsLargeContentViewer()
                        ForEach(landmarks) { landmark in
                            Button {
                                dismiss()
                                choose(landmark.barID)
                            } label: {
                                VStack(spacing: 2) {
                                    landmark.title.font(.title2.weight(.bold))
                                    Text("Bar \(landmark.bar)").font(.body)
                                }
                            }
                            .buttonStyle(.large)
                            .accessibilityLabel(landmark.spokenTitle)
                            .accessibilityInputLabels(landmark.kind == .rehearsal
                                                      ? [landmark.title, Text("Letter \(landmark.text)")]
                                                      : [landmark.title])
                            .accessibilityShowsLargeContentViewer()
                        }
                    }
                    numberPad
                }
                .air(.all, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.ground)
            .navigationTitle("Go To")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private var numberPad: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bar")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(digits.isEmpty ? " " : digits)
                .font(.system(size: 56, weight: .bold).monospacedDigit())
                .frame(minWidth: 200, minHeight: 72, alignment: .leading)
                .padding(.horizontal, 20)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Bar Number")
                .accessibilityValue(digits.isEmpty ? Text("None") : Text(digits))
            if let typed, typedID == nil, let bars {
                Text("There is no bar \(typed). The music has bars \(bars.lowerBound) to \(bars.upperBound).")
                    .font(.body)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in key(digit) }
                    }
                }
                GridRow {
                    Button {
                        if !digits.isEmpty { digits.removeLast() }
                    } label: {
                        Text("Delete").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.large)
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(digits.isEmpty)
                    .accessibilityLabel("Delete Digit")
                    .accessibilityInputLabels([Text("Delete"), Text("Delete Digit")])
                    key(0)
                    Color.clear.frame(height: 1)
                }
            }
            .frame(maxWidth: 420)
            Button {
                guard let typedID else { return }
                dismiss()
                choose(typedID)
            } label: {
                if let typed {
                    Text("Go to Bar \(typed)")
                } else {
                    Text("Go to Bar")
                }
            }
            .buttonStyle(.largeProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(typedID == nil)
            .accessibilityShowsLargeContentViewer()
        }
    }

    private func key(_ digit: Int) -> some View {
        Button {
            if digits.count < 4 { digits.append(String(digit)) }
        } label: {
            Text(digit, format: .number)
                .font(.title.weight(.semibold).monospacedDigit())
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.large)
        .keyboardShortcut(KeyEquivalent(Character(String(digit))), modifiers: [])
        .accessibilityShowsLargeContentViewer()
    }
}
