import Foundation

/// Where people find help, and the app's source.
nonisolated enum Support {
    /// The help pages on the website.
    static let helpURL = URL(string: "https://largescore.kvds.media/help")!
    static let sourceURL = URL(string: "https://github.com/krisvandesande/LargeScore")!
}

/// The device the app runs on, for words that name it ("this iPad", "this Mac").
enum ThisDevice {
    static var isMac: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        false
        #endif
    }
}
