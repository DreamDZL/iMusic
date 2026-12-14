#if os(iOS)
import Foundation
import MetricKit

public final class PlaybackDiagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private static let shared = PlaybackDiagnostics()
    private static let eventsKey = "imusic.diagnostics.events"
    private static let crashesKey = "imusic.diagnostics.crashes"

    @MainActor public static func start() {
        LibraryRestore.applyPending()
        MXMetricManager.shared.add(shared)
        record(.launch)
    }

    enum Event: String {
        case launch, sourceUnavailable, resolutionFailed, mediaFailed, memoryWarning
        case home, new, radio, library, search, playerOpened, playerClosed
        case startRadio, next, pause, resolving, playing, backupFailed, downloadFailed
    }

    @MainActor static func record(_ event: Event, defaults: UserDefaults = .standard) {
        var events = defaults.stringArray(forKey: eventsKey) ?? []
        events.append("\(Date.now.ISO8601Format()) \(event.rawValue)")
        defaults.set(Array(events.suffix(50)), forKey: eventsKey)
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let reports = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).map { crash -> [String: String] in
                let stack = crash.callStackTree.jsonRepresentation()
                return ["periodEnd": payload.timeStampEnd.ISO8601Format(),
                        "version": crash.applicationVersion,
                        "signal": crash.signal?.stringValue ?? "",
                        "exception": crash.exceptionType?.stringValue ?? "",
                        "code": crash.exceptionCode?.stringValue ?? "",
                        "stack": stack.count <= 256_000 ? String(decoding: stack, as: UTF8.self) : "oversized"]
            }
        }
        guard !reports.isEmpty else { return }
        Task { @MainActor in
            let old = UserDefaults.standard.array(forKey: Self.crashesKey) as? [[String: String]] ?? []
            UserDefaults.standard.set(Array((old + reports).suffix(5)), forKey: Self.crashesKey)
        }
    }

    static func export(defaults: UserDefaults = .standard) throws -> Data {
        let bundle = Bundle.main
        let report: [String: Any] = [
            "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "system": ProcessInfo.processInfo.operatingSystemVersionString,
            "events": defaults.stringArray(forKey: eventsKey) ?? [],
            "crashes": defaults.array(forKey: crashesKey) as? [[String: String]] ?? []
        ]
        return try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    }
}
#endif
