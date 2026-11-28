import SwiftUI
import UIKit

/// Pairing a page-turn pedal and trying it: a page here turns when the pedal's key
/// arrives, the same keys the reader takes (`KeyCatcherView`). In setup, and in
/// Settings as Turn Pages with a Pedal.
struct PedalPage: View {
    /// In Settings the screen has its own title and scrolls by itself.
    var inSettings = false
    /// Set once a pedal key has arrived.
    var pressed: Binding<Bool>? = nil
    @State private var page = 1
    @State private var heard = false

    var body: some View {
        if inSettings {
            ScrollView {
                content
                    .air(.horizontal, 48)
                    .air(.vertical, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.ground)
            .navigationTitle("Turn Pages with a Pedal")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 28) {
            if !inSettings {
                ScreenTitle(text: "Turn pages with a pedal")
            }
            VStack(alignment: .leading, spacing: 16) {
                Text(ThisDevice.isMac ? "Pair the pedal in System Settings, under Bluetooth." : "Pair the pedal in the iPad’s Settings, under Bluetooth.")
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
                if !ThisDevice.isMac {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.large)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                Text("Press the pedal")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                trial
                if heard {
                    Text("The pedal turns pages.")
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .background { PedalTrialKeys(forward: { turn(by: 1) }, back: { turn(by: -1) }) }
    }

    /// A page that turns when the pedal's key arrives.
    private var trial: some View {
        Text("Page \(page)")
            .font(.system(size: 64, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 200)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 26))
            .contentTransition(.numericText())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Trial page"))
            .accessibilityValue(Text("Page \(page)"))
    }

    private func turn(by step: Int) {
        let next = max(1, page + step)
        withAnimation(.snappy) { page = next }
        if !heard { heard = true }
        pressed?.wrappedValue = true
        // Out of sight for VoiceOver: say the page once.
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Page \(next)"))
    }
}

/// The reader's key catcher, here to try the pedal.
private struct PedalTrialKeys: UIViewRepresentable {
    let forward: () -> Void
    let back: () -> Void

    func makeUIView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: KeyCatcherView, context: Context) {
        view.forward = forward
        view.back = back
        view.close = {}
        view.claimKeys()
    }
}
