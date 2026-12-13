import Foundation
import AppIntents

/// Holds a "start playing" request from Shortcuts or the musicapp://play link
/// until the page has loaded, then hands it to the web view.
final class AutoPlay {
    static let shared = AutoPlay()
    private(set) var pending = false
    weak var controller: WebViewController?

    func request() {
        pending = true
        controller?.runAutoplayIfReady()
    }

    func take() -> Bool {
        let p = pending
        pending = false
        return p
    }
}

@available(iOS 16.0, *)
struct PlayMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Music"
    static var description = IntentDescription("Opens Music and carries on with the last song, or plays Made for you if nothing is queued.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AutoPlay.shared.request()
        return .result()
    }
}

@available(iOS 16.0, *)
struct MusicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayMusicIntent(), phrases: [
            "Play \(.applicationName)",
            "Main \(.applicationName)",
        ])
    }
}
