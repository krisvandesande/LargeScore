import SwiftUI
import AppKit

/// Whether the music has the keyboard, and how large it is drawn. Keys that act on the
/// music (arrows, Delete, Return for Looks Right, zoom) work only while it has the
/// keyboard, never while a text field is being typed in.
@MainActor
final class MusicFocus: ObservableObject {
    @Published fileprivate(set) var focused = false
    /// The staff height is 56 points times this.
    @Published private(set) var zoom: Double = 1
    fileprivate weak var view: MusicKeyNSView?

    static let zooms: [Double] = [0.6, 0.7, 0.8, 0.9, 1, 1.15, 1.3, 1.5, 1.75, 2, 2.5]
    static let standardStaff: CGFloat = 56

    var staffHeight: CGFloat { Self.standardStaff * zoom }
    var canZoomIn: Bool { zoom < Self.zooms.last! }
    var canZoomOut: Bool { zoom > Self.zooms.first! }

    func zoomIn() { zoom = Self.zooms.first { $0 > zoom + 0.001 } ?? zoom }
    func zoomOut() { zoom = Self.zooms.last { $0 < zoom - 0.001 } ?? zoom }
    func actualSize() { zoom = 1 }

    /// Gives the music the keyboard: after a click on it.
    func take() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
}

extension View {
    /// A keyboard shortcut only while `active`: keys shared by the music and the PDF,
    /// or bare keys that must not act while a text field is being typed in.
    @ViewBuilder
    func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command, when active: Bool) -> some View {
        if active { keyboardShortcut(key, modifiers: modifiers) } else { self }
    }
}

/// Buttons over the music for its size: ⌘+, ⌘− and ⌘0 while the music has the keyboard.
struct MusicZoomBar: View {
    @ObservedObject var focus: MusicFocus

    var body: some View {
        HStack(spacing: 4) {
            Spacer()
            Button(action: focus.zoomOut) {
                Label("Zoom Out Music", systemImage: "minus.magnifyingglass")
            }
            .disabled(!focus.canZoomOut)
            .shortcut("-", when: focus.focused)
            .help("Make the music smaller (⌘− in the music)")
            Button(action: focus.actualSize) {
                Label("Actual Size", systemImage: "1.magnifyingglass")
            }
            .disabled(focus.zoom == 1)
            .shortcut("0", when: focus.focused)
            .help("The music at its usual size (⌘0 in the music)")
            Button(action: focus.zoomIn) {
                Label("Zoom In Music", systemImage: "plus.magnifyingglass")
            }
            .disabled(!focus.canZoomIn)
            .shortcut("=", when: focus.focused)
            .help("Make the music larger (⌘+ in the music)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .font(.title2)
        .frame(minHeight: 32)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// An invisible view over the music that takes the keyboard: Tab moves into it, a
/// click on the music gives it the keyboard. ← → choose the note before or after,
/// ⌥← ⌥→ the bar, ↑ ↓ move the note a step, Delete removes it, Escape lets go.
/// VoiceOver finds the music here: the chosen note is its value, the moves its actions.
struct MusicKeyView: NSViewRepresentable {
    @ObservedObject var model: FixModel
    let focus: MusicFocus

    func makeNSView(context: Context) -> MusicKeyNSView {
        let view = MusicKeyNSView()
        view.model = model
        view.focus = focus
        focus.view = view
        return view
    }

    func updateNSView(_ view: MusicKeyNSView, context: Context) {
        view.model = model
        view.focus = focus
        focus.view = view
        view.setAccessibilityValue(model.selectionDescription)
    }
}

final class MusicKeyNSView: NSView {
    weak var model: FixModel?
    weak var focus: MusicFocus?

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    // Clicks and scrolling go through to the music under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func becomeFirstResponder() -> Bool {
        focus?.focused = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        focus?.focused = false
        return true
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let option = flags.contains(.option)
        let other = !flags.intersection([.command, .control, .shift]).isEmpty
        guard !other, let action = Self.action(for: event.keyCode, option: option) else {
            super.keyDown(with: event)
            return
        }
        if !perform(action) { NSSound.beep() }
    }

    enum Action: CaseIterable {
        case previousNote, nextNote, previousBar, nextBar, higher, lower, delete, letGo
    }

    static func action(for keyCode: UInt16, option: Bool) -> Action? {
        switch keyCode {
        case 123: option ? .previousBar : .previousNote
        case 124: option ? .nextBar : .nextNote
        case 126: option ? nil : .higher
        case 125: option ? nil : .lower
        case 51, 117: option ? nil : .delete
        case 53: .letGo
        default: nil
        }
    }

    /// Does one thing to the music; false when it can't (at the end, nothing chosen).
    @discardableResult
    func perform(_ action: Action) -> Bool {
        guard let model else { return false }
        let done: Bool
        var said: String?
        switch action {
        case .previousNote: done = model.moveNote(by: -1)
        case .nextNote: done = model.moveNote(by: 1)
        case .previousBar: done = model.moveBar(by: -1)
        case .nextBar: done = model.moveBar(by: 1)
        case .higher, .lower:
            guard model.selectedNote != nil, !model.selectedIsRest else { return false }
            let before = model.version
            model.apply(.step(action == .higher ? 1 : -1))
            done = model.version != before
        case .delete:
            guard model.selectedNote != nil else { return false }
            let before = model.version
            model.deleteNote()
            done = model.version != before
            if done { said = String(localized: "Note deleted. \(model.selectionDescription)") }
        case .letGo:
            done = model.selectedNote != nil || model.selectedBar != nil
            model.selectedNote = nil
            model.selectedBar = nil
        }
        if done {
            let text = said ?? model.selectionDescription
            setAccessibilityValue(text)
            // Once per key press: what is chosen now, or what the note has become.
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        } else if let problem = model.problem {
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
                .announcement: problem,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        return done
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { String(localized: "Music") }
    override func accessibilityHelp() -> String? {
        String(localized: "Left and right arrows choose a note, with Option a bar. Up and down arrows change its pitch.")
    }
    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { window?.makeFirstResponder(self) }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let actions: [(Action, String)] = [
            (.nextNote, String(localized: "Next Note")),
            (.previousNote, String(localized: "Previous Note")),
            (.nextBar, String(localized: "Next Bar")),
            (.previousBar, String(localized: "Previous Bar")),
            (.higher, String(localized: "A Step Higher")),
            (.lower, String(localized: "A Step Lower")),
            (.delete, String(localized: "Delete Note")),
        ]
        return actions.map { action, name in
            NSAccessibilityCustomAction(name: name) { [weak self] in self?.perform(action) ?? false }
        }
    }
}

/// One spoken line for a change that happens out of sight.
enum Announce {
    static func say(_ text: String) {
        guard let element = NSApp?.keyWindow ?? NSApp?.mainWindow else { return }
        NSAccessibility.post(element: element, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}
