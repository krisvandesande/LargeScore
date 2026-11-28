import SwiftUI
import Sparkle

@main
struct ConverterApp: App {
    @StateObject private var queue = ConversionQueue()
    @NSApplicationDelegateAdaptor(ConverterAppDelegate.self) private var delegate
    /// Sparkle: checks daily and installs new versions by itself (Info.plist).
    private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(queue)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { delegate.start(queue) }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add PDFs…") { queue.choosePDFs() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
            }
            CommandGroup(replacing: .help) {
                Button("Large Score Converter Help") { Support.openHelp() }
                    .keyboardShortcut("?", modifiers: .command)
                Button("Send Log…") { Support.sendLog(queue, job: queue.job(queue.selectedID)) }
            }
        }
        Settings {
            ConverterSettings()
        }
    }
}
