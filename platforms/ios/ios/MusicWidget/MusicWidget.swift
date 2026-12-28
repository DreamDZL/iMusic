import ActivityKit
import SwiftUI
import WidgetKit

@main
struct MusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlayerShortcutWidget()
        PlaybackActivityWidget()
    }
}

private let playerLink = URL(string: "imusic://now-playing")

private struct ShortcutEntry: TimelineEntry {
    let date = Date.now
}

private struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry() }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        completion(ShortcutEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        completion(Timeline(entries: [ShortcutEntry()], policy: .never))
    }
}

private struct PlayerShortcutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "iMusicPlayer", provider: ShortcutProvider()) { _ in
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "waveform.circle.fill").font(.largeTitle)
                Text("iMusic").font(.headline)
                Text("正在播放").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(playerLink)
        }
        .configurationDisplayName("正在播放")
        .description("点按返回 iMusic 播放页。")
        .supportedFamilies([.systemSmall])
    }
}

private struct PlaybackActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MoumusicPlaybackActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "waveform").font(.title)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title).font(.headline).lineLimit(1)
                    Text(context.state.artist).foregroundStyle(.secondary).lineLimit(1)
                    if !context.isStale && context.state.duration > 0 {
                        ProgressView(timerInterval: context.state.playbackInterval, countsDown: false)
                            .labelsHidden()
                    }
                }
            }
            .padding()
            .widgetURL(playerLink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "waveform") }
                DynamicIslandExpandedRegion(.center) { Text(context.state.title).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "waveform")
            } compactTrailing: {
                Image(systemName: "music.note")
            } minimal: {
                Image(systemName: "music.note")
            }
            .widgetURL(playerLink)
        }
    }
}
