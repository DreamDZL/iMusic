"""Source regression guards; rendering/performance still require iOS testing."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
PLAYER = ROOT / "platforms/ios/Sources/Kumone/Features/Player/NowPlayingView.swift"


class PlayerPageTransitionGuards(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = PLAYER.read_text(encoding="utf-8")

    def section(self, start, end):
        source = self.source[self.source.index(start):]
        return source[:source.index(end)]

    def test_artwork_does_not_share_geometry_between_two_page_branches(self):
        for token in ("matchedGeometryEffect", "MatchedArtwork", "playerPageNamespace", "matched: true"):
            self.assertNotIn(token, self.source)
        artwork = self.section("private func artworkView(", "private static func makeUITestArtwork")
        self.assertIn(".clipped()", artwork)
        self.assertIn(".frame(width: size, height: size)", artwork)

    def test_portrait_has_one_persistent_artwork_owner_and_identity_page_replacement(self):
        layout = self.section("private func appleMusicCompactLayout", "private func artworkPlaceholder")
        pages, overlay = layout.split(".overlayPreferenceValue(PlayerArtworkAnchorKey.self)", 1)
        self.assertEqual(pages.count(".transition(.identity)"), 2)
        self.assertNotIn("Self.playerPageTransition", pages)
        self.assertNotIn("artworkView(", pages)
        self.assertIn("artworkPlaceholder(size: artworkSize)", pages)
        self.assertIn("usesSharedArtwork: true", pages)
        self.assertEqual(overlay.count("artworkView("), 1)
        self.assertIn("let resolvedRect = anchor.map { proxy[$0] }", overlay)
        self.assertIn("let rect = resolvedRect ?? portraitArtworkRect", overlay)
        self.assertNotIn("if let anchor", overlay)
        self.assertIn(".position(x: rect.midX, y: rect.midY)", overlay)
        self.assertEqual(layout.count(".modifier(trackSwipe)"), 1)
        self.assertGreater(overlay.index(".modifier(trackSwipe)"), overlay.index(".position("))
        self.assertLess(overlay.index(".modifier(trackSwipe)"), overlay.index("appleMusicPlaybackControls("))
        self.assertIn(".animation(portraitArtworkRect == .zero ? nil : pageAnimation, value: rect)", overlay)
        self.assertIn('(showLyricsOnMobile || queuePageVisible) ? "lyricsHeaderArtwork" : "nowPlayingArtworkImage"', overlay)
        self.assertEqual(layout.count(".scaleEffect("), 1)
        self.assertIn("rect.width > 120 && !player.isPlaying ? 0.80 : 1", overlay)
        for token in (".offset(", "NowPlayingMotion.page"):
            self.assertNotIn(token, layout)

    def test_swipe_changes_tracks_only_on_the_song_page(self):
        swipe = self.section("private var trackSwipe:", "private var swipePreviewTrack:")
        self.assertIn("enabled: !showLyricsOnMobile && !queuePageVisible", swipe)
        self.assertIn("movesContent: false", swipe)
        self.assertIn("player.next()", swipe)
        self.assertIn("player.skipToPreviousTrack()", swipe)
        self.assertNotIn("setLyricsPage(", swipe)

    def test_lyrics_button_closes_queue_and_updates_page_atomically(self):
        setter = self.section("private func setLyricsPage(", "private static let deckAccessoryHeight")
        self.assertIn("resumeTask?.cancel()", setter)
        self.assertIn("isUserScrolling = false", setter)
        self.assertIn("isLyricsDragActive = false", setter)
        self.assertNotIn("withAnimation(", setter)
        self.assertIn("withTransaction(Transaction(animation: nil))", setter)
        self.assertIn("showQueueOnMobile = false", setter)
        accessory = self.section("private var songPageAccessoryControls", "private func accessoryGlyph")
        self.assertIn("setLyricsPage(queuePageVisible || !showLyricsOnMobile)", accessory)
        self.assertIn("reduceMotion ? nil : NowPlayingMotion.page", self.source)

    def test_anchor_handoff_retains_owner_without_storing_stale_anchor(self):
        overlay = self.section(".overlayPreferenceValue(PlayerArtworkAnchorKey.self)", "private func artworkPlaceholder")
        self.assertIn("@State private var portraitArtworkRect: CGRect = .zero", self.source)
        self.assertIn(".onChange(of: resolvedRect, initial: true)", overlay)
        self.assertIn("guard let next else { return }", overlay)
        self.assertIn("portraitArtworkRect = next", overlay)
        self.assertNotIn(".id(", overlay)
        self.assertNotIn("Task", overlay)

    def test_superseded_drag_is_rejected_even_after_aba_page_reversal(self):
        setter = self.section("private func setLyricsPage(", "private static let deckAccessoryHeight")
        self.assertIn("guard showLyricsOnMobile != showLyrics || queuePageVisible else { return }", setter)
        self.assertIn("pageRevision &+= 1", setter)
        self.assertIn("revision: pageRevision", setter)
        reset = self.section(".onChange(of: player.currentTrack?.playbackKey)", ".onChange(of: showLyricsOnMobile)")
        self.assertIn("pageRevision &+= 1", reset)
        swipe = (PLAYER.parent / "PlayerTrackSwipe.swift").read_text(encoding="utf-8")
        self.assertIn("!isInvalidated, revision == currentRevision, isHorizontal == true", swipe)
        self.assertIn("currentRevision: revision", swipe)
        self.assertIn(".onChange(of: revision)", swipe)
        self.assertIn("commitTask?.cancel()", swipe)

    def test_new_page_cancels_old_hide_task_before_atomic_state_change(self):
        setter = self.section("private func setLyricsPage(", "private var trackSwipe:")
        self.assertLess(setter.index("lyricsControlsTask?.cancel()"), setter.index("withTransaction("))
        self.assertLess(setter.index("lyricsControlsVisible = true"), setter.index("showLyricsOnMobile = showLyrics"))

    def test_deck_uses_native_opacity_and_keeps_accessible_auto_hide(self):
        layout = self.section("private func appleMusicCompactLayout", "private static let playerPageTransition")
        self.assertIn("!showLyricsOnMobile || lyricsControlsVisible", layout)
        self.assertIn(".transition(.opacity)", layout)
        hide = self.section("private func scheduleLyricsControlsAutoHide", "private var songPageAccessoryControls")
        self.assertIn("lyricsControlsTask?.cancel()", hide)
        self.assertIn("NowPlayingPresentationMetrics.lyricsControlsAutoHideDelay(", hide)
        self.assertIn("!Task.isCancelled, showLyricsOnMobile, !queuePageVisible, !isLyricsDragActive", hide)
        self.assertIn("!UIAccessibility.isVoiceOverRunning", hide)
        self.assertNotIn(".spring(", hide)

    def test_background_motion_respects_scene_and_energy_budget(self):
        backdrop = self.section("private var artworkBackdrop", "private func artworkGradient")
        self.assertIn("!reduceMotion && renderingBudget.isSceneActive && renderingBudget.allowsContinuousEffects", backdrop)
        self.assertIn("canMove && player.isPlaying && !showLyricsOnMobile && !queuePageVisible", backdrop)
        self.assertIn("!artworkPalette.isTransitioning && !drifts", backdrop)
        self.assertNotIn(".blur(", backdrop)
        layout = self.section("private func appleMusicCompactLayout", "private func artworkPlaceholder")
        self.assertNotIn("player.playbackFailure", layout)

    def test_skip_feedback_is_system_symbol_effect_not_custom_animator(self):
        self.assertNotIn("keyframeAnimator", self.source)
        self.assertNotIn("SkipNudge", self.source)
        self.assertIn(".symbolEffect(.bounce, value: reduceMotion ? 0 : skipBackTrigger)", self.source)
        self.assertIn(".symbolEffect(.bounce, value: reduceMotion ? 0 : skipForwardTrigger)", self.source)

    def test_anchors_are_layout_derived_and_header_uses_a_placeholder_only_in_portrait(self):
        placeholder = self.section("private func artworkPlaceholder", "private static let playerPageTransition")
        self.assertIn(".anchorPreference(key: PlayerArtworkAnchorKey.self, value: .bounds)", placeholder)
        self.assertIn(".accessibilityHidden(true)", placeholder)
        self.assertIn(".allowsHitTesting(false)", placeholder)
        header = self.section("private func appleMusicLyricsPage(", "private func revealLyricsControls")
        self.assertIn("usesSharedArtwork: Bool = false", header)
        self.assertIn("if usesSharedArtwork {", header)
        self.assertIn("artworkPlaceholder(size: 56)", header)
        self.assertIn('artworkView(size: 56, identifier: "lyricsHeaderArtwork", anchorsCollapse: true)', header)
        key = self.section("private struct PlayerArtworkAnchorKey:", "private final class LyricLineFrameStore")
        self.assertIn("static var defaultValue: Anchor<CGRect>? { nil }", key)
        self.assertNotIn("@State", key)

    def test_landscape_uses_local_artwork_and_ipad_reuses_compact_layout(self):
        layouts = self.section("private func phoneLandscapeLayout", "private func compactLayout")
        self.assertIn("artworkView(size: metrics.artwork, anchorsCollapse: true)", layouts)
        self.assertIn("return appleMusicCompactLayout(size:", layouts)
        self.assertIn("leftColumn(artworkSize: artworkSize)", layouts)
        self.assertNotIn("usesSharedArtwork: true", layouts)
        self.assertNotIn(".overlayPreferenceValue(PlayerArtworkAnchorKey.self)", layouts)

    def test_sync_navigation_and_stale_artwork_guards_remain(self):
        lyrics = self.section("private var lyricsColumn:", "private func lyricBlurRadius")
        self.assertIn(".onChange(of: lyricsCursor.activeIndex)", lyrics)
        self.assertIn("guard !isUserScrolling, let index", lyrics)
        self.assertIn("adoptCursor(proxy: proxy)", lyrics)
        self.assertIn("AppRouter.shared.openArtist(named: artist.name, avatarURL: artist.picUrl)", self.source)
        artwork = self.section("private func loadArtwork()", "private func setArtwork(")
        self.assertIn("!Task.isCancelled, player.currentTrack?.playbackKey == playbackKey", artwork)


if __name__ == "__main__":
    unittest.main()
