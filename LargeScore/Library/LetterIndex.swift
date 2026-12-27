import SwiftUI

/// The letters down the right edge, as in Apple Music: A to Z and # always shown, a tap
/// or a finger sliding along them jumps to the first piece at that letter (or the next
/// letter that has one). VoiceOver hears one adjustable control: swipe up or down to
/// move a letter.
struct LetterIndex: View {
    /// The letters that have pieces, in the order they appear.
    let available: [String]
    let jump: (String) -> Void

    @State private var current: String?
    @ScaledMetric(relativeTo: .title3) private var letterSize: CGFloat = 20

    /// # last, for titles without a letter (numbers in front of a title are passed over).
    static let all = (UnicodeScalar("A").value...UnicodeScalar("Z").value).map { String(UnicodeScalar($0)!) } + ["#"]

    /// Where a letter takes you: itself if it has pieces, else the next letter that does,
    /// else the last one before it.
    nonisolated static func target(for letter: String, available: [String]) -> String? {
        let have = Set(available)
        guard let start = all.firstIndex(of: letter) else { return nil }
        if let next = all[start...].first(where: have.contains) { return next }
        return all[..<start].last(where: have.contains)
    }

    var body: some View {
        GeometryReader { geometry in
            let rowHeight = min(44, max(1, (geometry.size.height - 16) / CGFloat(Self.all.count)))
            let top = (geometry.size.height - rowHeight * CGFloat(Self.all.count)) / 2
            VStack(spacing: 0) {
                ForEach(Self.all, id: \.self) { letter in
                    Text(verbatim: letter)
                        // Grows with the text size until the rows can't hold it.
                        .font(.system(size: min(letterSize, rowHeight * 0.8), weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .opacity(available.contains(letter) ? 1 : 0.4)
                        .frame(width: 44, height: rowHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let row = Int(((value.location.y - top) / rowHeight).rounded(.down))
                        let letter = Self.all[min(max(row, 0), Self.all.count - 1)]
                        go(to: letter)
                    }
            )
        }
        .frame(width: 48)
        .padding(.trailing, 4)
        .sensoryFeedback(.selection, trigger: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Jump to Letter"))
        .accessibilityValue(Text(verbatim: current ?? available.first ?? ""))
        .accessibilityAdjustableAction { direction in
            let now = current ?? available.first
            guard let index = now.flatMap(available.firstIndex(of:)) else { return }
            switch direction {
            case .increment: if index + 1 < available.count { go(to: available[index + 1]) }
            case .decrement: if index > 0 { go(to: available[index - 1]) }
            @unknown default: break
            }
        }
    }

    private func go(to letter: String) {
        guard let target = Self.target(for: letter, available: available), target != current else { return }
        current = target
        jump(target)
    }
}
