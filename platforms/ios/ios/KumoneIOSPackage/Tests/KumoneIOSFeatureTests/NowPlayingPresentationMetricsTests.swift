import XCTest
@testable import KumoneCore

#if os(iOS)
final class NowPlayingPresentationMetricsTests: XCTestCase {
    private let uiTesting = "-imusic-ui-testing"
    private let playerFixture = "-imusic-ui-player-fixture"
    private let extendedLyricsControls = "-imusic-ui-extended-lyrics-controls"

    func testLandscapeKeepsArtworkSquareAndReservesTheWiderControlColumn() {
        for size in [CGSize(width: 610, height: 280), CGSize(width: 820, height: 380)] {
            let layout = NowPlayingPresentationMetrics.landscape(size: size)
            let controls = size.width - layout.horizontalInset * 2 - layout.columnSpacing - layout.artwork
            XCTAssertGreaterThan(layout.artwork, 200)
            XCTAssertGreaterThan(controls, layout.artwork)
            XCTAssertLessThanOrEqual(layout.artwork + layout.topInset + 8, size.height)
        }
    }

    func testLyricsControlsAutoHideDefaultTimingIsThreeSeconds() {
        XCTAssertEqual(
            NowPlayingPresentationMetrics.lyricsControlsAutoHideDelay,
            .seconds(3)
        )
    }

    func testLyricsControlsAutoHideRequiresEveryDebugFixtureArgument() {
        let required = [uiTesting, playerFixture, extendedLyricsControls]

        for mask in 0..<(1 << required.count) {
            let arguments = required.enumerated().compactMap { index, argument in
                mask & (1 << index) == 0 ? nil : argument
            }
            let expected: Duration
            #if DEBUG
            expected = mask == (1 << required.count) - 1 ? .seconds(180) : .seconds(3)
            #else
            expected = .seconds(3)
            #endif

            XCTAssertEqual(
                NowPlayingPresentationMetrics.lyricsControlsAutoHideDelay(arguments: arguments),
                expected,
                "Unexpected auto-hide delay for argument combination mask \(mask)"
            )
        }
    }

    /// The pulled-down player is a rounded card; at rest it is square.
    func testDismissCardShape() {
        XCTAssertEqual(NowPlayingPresentationMetrics.dismissCornerRadius(progress: 0), 0)
        XCTAssertEqual(NowPlayingPresentationMetrics.dismissCornerRadius(progress: 1), 40)
        XCTAssertEqual(NowPlayingPresentationMetrics.dismissProgress(dragOffset: 0, height: 900), 0)
        XCTAssertEqual(NowPlayingPresentationMetrics.dismissProgress(dragOffset: 600, height: 900), 1)
    }

    func testLiftCanBeReversedAndStaysWithinUnitInterval() {
        typealias Metrics = NowPlayingPresentationMetrics
        XCTAssertEqual(Metrics.liftProgress(translation: 12, height: 800), 0)
        XCTAssertEqual(Metrics.liftProgress(translation: -224, height: 800), 0.5, accuracy: 0.001)
        XCTAssertEqual(Metrics.liftProgress(translation: -900, height: 800), 1)
        XCTAssertEqual(Metrics.liftProgress(translation: -.infinity, height: 800), 0)
        XCTAssertFalse(Metrics.shouldExpandFromMiniPlayer(translation: -80, predictedTranslation: 52))
        XCTAssertTrue(Metrics.shouldExpandFromMiniPlayer(translation: -20, predictedTranslation: -90))
        XCTAssertFalse(Metrics.shouldExpandFromMiniPlayer(translation: -12, predictedTranslation: -15))
    }

    func testCoverCornersAndLibraryGrouping() {
        XCTAssertLessThan(PlayerCorners.artwork(36), PlayerCorners.artwork(300))
        XCTAssertEqual(PlayerCorners.surface(CGSize(width: 400, height: 830)),
                       PlayerCorners.surface(CGSize(width: 830, height: 400)))
        let track = Track(id: 1, name: "Test", artists: [ArtistRef(id: 2, name: "Artist")],
                          album: AlbumRef(id: 1, name: "Album", picUrl: nil), durationMS: 60000, source: "wy")
        let saved = [track, track, track.withSource("tx")]
        XCTAssertEqual(LibraryCategory.songs.collections(saved).first?.tracks.count, 2)
        XCTAssertEqual(LibraryCategory.artists.collections(saved).count, 1)
        XCTAssertEqual(LibraryCategory.albums.collections(saved).count, 2)
    }

    func testMiniPlayerExpandAndCollapseUseStaggeredSpringCrossfade() {
        XCTAssertLessThan(NowPlayingPresentationMetrics.reboundDuration(pull: 8),
                          NowPlayingPresentationMetrics.reboundDuration(pull: 90))
        XCTAssertEqual(NowPlayingPresentationMetrics.reboundDuration(pull: 900), 0.38, accuracy: 0.001)
        XCTAssertGreaterThan(
            NowPlayingPresentationMetrics.expandTransitionDuration,
            NowPlayingPresentationMetrics.dismissTransitionDuration
        )
        XCTAssertGreaterThan(NowPlayingPresentationMetrics.transitionSpringDamping, 0.7)
        XCTAssertLessThan(NowPlayingPresentationMetrics.transitionSpringDamping, 1)
        XCTAssertLessThan(
            NowPlayingPresentationMetrics.expandFadeDelay,
            NowPlayingPresentationMetrics.dismissFadeDelay
        )
        XCTAssertEqual(NowPlayingPresentationMetrics.dismissDistance, 110,
                       "Keep the existing swipe-down dismissal threshold unchanged.")
    }

    /// Hidden lyric controls come back only from a tap in the lower band;
    /// taps higher up stay available for seeking to a line.
    func testLyricsRevealTapOnlyInLowerBandWhileHidden() {
        let page: CGFloat = 800, band: CGFloat = 228
        XCTAssertTrue(NowPlayingPresentationMetrics.isLyricsControlsRevealTap(
            locationY: 700, pageHeight: page, revealRegionHeight: band, controlsVisible: false))
        XCTAssertTrue(NowPlayingPresentationMetrics.isLyricsControlsRevealTap(
            locationY: 572, pageHeight: page, revealRegionHeight: band, controlsVisible: false))
        XCTAssertFalse(NowPlayingPresentationMetrics.isLyricsControlsRevealTap(
            locationY: 400, pageHeight: page, revealRegionHeight: band, controlsVisible: false))
        XCTAssertFalse(NowPlayingPresentationMetrics.isLyricsControlsRevealTap(
            locationY: 700, pageHeight: page, revealRegionHeight: band, controlsVisible: true))
    }

    /// The cursor switches slightly before the timestamp so the line is in
    /// place when it is sung, but never more than a fraction of a second.
    func testLyricLeadTimeIsShortAndPositive() {
        XCTAssertGreaterThan(PlayerService.lyricLeadTime, 0)
        XCTAssertLessThanOrEqual(PlayerService.lyricLeadTime, 0.25)
        let lyrics = ParsedLyrics(lines: [
            LyricLine(id: 0, time: 1, text: "a"),
            LyricLine(id: 1, time: 3, text: "b"),
        ])
        XCTAssertEqual(lyrics.activeIndex(at: 2.9 + PlayerService.lyricLeadTime), 1)
        XCTAssertEqual(lyrics.activeIndex(at: 2.5 + PlayerService.lyricLeadTime), 0)
    }

    /// The timeline badge must stay short; full wording belongs to the
    /// accessibility label and the quality sheet.
    func testQualityBadgeNamesAreShort() {
        for quality in AudioQuality.allCases {
            XCTAssertLessThanOrEqual(quality.badgeName.count, 11, "\(quality) badge is too long")
            XCTAssertFalse(quality.badgeName.contains("/"), "\(quality) badge should be a single label")
        }
        XCTAssertEqual(AudioQuality(lxType: "320k")?.badgeName, "320K")
        XCTAssertEqual(AudioQuality(lxType: "flac")?.badgeName, "无损")
    }

    func testMiniPlayerSwipeRequiresHorizontalIntent() {
        XCTAssertEqual(
            MiniPlayerSwipePolicy.trackDirection(
                translation: CGSize(width: -80, height: 8),
                predictedTranslation: CGSize(width: -100, height: 10)
            ),
            -1
        )
        XCTAssertNil(
            MiniPlayerSwipePolicy.trackDirection(
                translation: CGSize(width: -30, height: -40),
                predictedTranslation: CGSize(width: -120, height: -100)
            )
        )
    }
}
#endif
