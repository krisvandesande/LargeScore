import AppKit

/// What the app does beyond its window: the watched PDF In folder, File › Import
/// from iPhone or iPad (Continuity Camera's Scan Documents), and a new look for the
/// music reader when the app comes back to the front (Rosetta may be installed now).
final class ConverterAppDelegate: NSObject, NSApplicationDelegate, NSServicesMenuRequestor {
    private(set) var queue: ConversionQueue?
    private var inbox: Inbox?
    private var observers: [NSObjectProtocol] = []

    /// Called once the window is up, with the app's queue.
    func start(_ queue: ConversionQueue) {
        guard self.queue == nil else { return }
        self.queue = queue
        inbox = Inbox(queue: queue)
        inbox?.start()
        // The menu item asks AppKit for the iPhone's Scan Documents; a scan comes back as a PDF.
        NSApp.registerServicesMenuSendTypes([], returnTypes: [.pdf])
        addImportItem()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.queue?.recheck()
                self?.inbox?.look()
            }
        })
        // SwiftUI may build the menu bar again; the item is put back when it's gone.
        observers.append(center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.addImportItem() }
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.inboxSettingChanged() }
        })
    }

    private var inboxWasOn = Inbox.isOn

    private func inboxSettingChanged() {
        guard Inbox.isOn != inboxWasOn else { return }
        inboxWasOn = Inbox.isOn
        if inboxWasOn { inbox?.start() } else { inbox?.stop() }
    }

    /// File › Import from iPhone or iPad, after Add PDFs…; AppKit fills its menu with
    /// the nearby iPhones and iPads.
    func addImportItem() {
        guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { menu in
            menu.items.contains { $0.keyEquivalent == "o" && $0.keyEquivalentModifierMask == .command }
        }) else { return }
        guard !menu.items.contains(where: { $0.identifier == NSMenuItem.importFromDeviceIdentifier }) else { return }
        let item = NSMenuItem(title: String(localized: "Import from iPhone or iPad"), action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        let position = (menu.items.firstIndex { $0.keyEquivalent == "o" } ?? (menu.items.count - 1)) + 1
        menu.insertItem(item, at: min(position, menu.items.count))
    }

    // MARK: Continuity Camera

    @objc func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == nil, returnType == .pdf { return self }
        return nil
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard let data = pasteboard.data(forType: .pdf), let queue else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
        let name = ConversionQueue.fileName(String(localized: "Scan \(stamp)"))
        let url = folder.appendingPathComponent(name + ".pdf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            return false
        }
        let added = queue.add([url])
        if !added.isEmpty { ConversionQueue.announce(String(localized: "\(name) was added.")) }
        return !added.isEmpty
    }

    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
}
