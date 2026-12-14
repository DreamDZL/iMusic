#if os(iOS)
import Foundation
import XCTest
@testable import KumoneCore

final class DownloadResponseTests: XCTestCase {
    @MainActor
    func testDownloadedRowsUsePlaylistMarginsWithoutExtraVerticalSpace() {
        let insets = TrackRow.playlistInsets
        XCTAssertEqual(insets.top, 0)
        XCTAssertEqual(insets.bottom, 0)
        XCTAssertEqual(insets.leading + 10, Theme.Layout.contentInset)
        XCTAssertEqual(insets.trailing, insets.leading)
    }

    private let url = URL(string: "https://fixture.invalid/track")!

    func testAcceptsCompleteAudioAndUsesServerFormat() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200,
            httpVersion: nil, headerFields: ["Content-Type": "audio/flac"]))
        try DownloadManager.validate(response: response, bytes: 4096)
        XCTAssertEqual(DownloadManager.fileExtension(for: response, fallback: url), "flac")
    }

    func testRejectsPreviewAudioForAKnownFullLengthTrack() {
        XCTAssertFalse(DownloadManager.isCompleteAudio(length: 30, expected: 240))
        XCTAssertFalse(DownloadManager.isCompleteAudio(length: .nan, expected: 240))
        XCTAssertTrue(DownloadManager.isCompleteAudio(length: 239, expected: 240))
        XCTAssertTrue(DownloadManager.isCompleteAudio(length: 30, expected: 0))
    }

    func testPlaylistProgressCountsExistingDownloadsFailuresAndCancellation() {
        let batch = DownloadManager.Batch(id: "local:1", title: "Playlist", coverURL: nil,
                                          trackKeys: ["saved", "active", "failed", "cancelled"])
        let progress = batch.progress(saved: ["saved", "outside"], active: ["active", "saved"], failed: ["failed", "active"])
        XCTAssertEqual(progress.completed, 1)
        XCTAssertEqual(progress.active, 1)
        XCTAssertEqual(progress.failed, 1)
        XCTAssertEqual(progress.incomplete, 1)
    }

    func testPlaylistMembershipRoundTripsInOrderAndKeepsSingleDownloads() throws {
        let batch = DownloadManager.Batch(id: "local:1", title: "Playlist", coverURL: nil,
                                          trackKeys: ["second", "first"])
        let saved = DownloadManager.Collections(playlists: [batch], singles: ["second"])
        let restored = try JSONDecoder().decode(DownloadManager.Collections.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(restored.playlists.first?.trackKeys, ["second", "first"])
        XCTAssertTrue(restored.includesAsSingle("second", grouped: batch.keys))
        XCTAssertFalse(restored.includesAsSingle("first", grouped: batch.keys))
        XCTAssertTrue(restored.includesAsSingle("preexisting", grouped: batch.keys))
    }

    func testRejectsPartialErrorAndOversizedDownloads() throws {
        for (status, mime, size) in [(206, "audio/mp4", 4096), (200, "application/json", 4096),
                                     (200, "audio/mpeg", Int(DownloadManager.maximumFileSize) + 1),
                                     (200, "audio/mpeg", 0)] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status,
                httpVersion: nil, headerFields: ["Content-Type": mime]))
            XCTAssertThrowsError(try DownloadManager.validate(response: response, bytes: Int64(size)))
        }
    }
}
#endif
