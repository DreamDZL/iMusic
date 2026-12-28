import AppIntents
import KumoneIOSFeature

struct OpenPlayerIntent: AppIntent {
    static var title: LocalizedStringResource = "打开正在播放"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        MusicShortcut.openPlayer()
        return .result()
    }
}

struct OpenRadioIntent: AppIntent {
    static var title: LocalizedStringResource = "打开私人漫游"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        MusicShortcut.openRadio()
        return .result()
    }
}

struct MusicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenPlayerIntent(), phrases: ["打开 \(.applicationName) 播放页"],
                    shortTitle: "正在播放", systemImageName: "play.circle")
        AppShortcut(intent: OpenRadioIntent(), phrases: ["打开 \(.applicationName) 私人漫游"],
                    shortTitle: "私人漫游", systemImageName: "radio")
    }
}
