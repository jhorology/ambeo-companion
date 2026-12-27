import Foundation
import Testing

@testable import AmbeoCompanion

@MainActor @Suite("Volume overlay") struct VolumeOverlayTests {
  @Test func logoFlashesFollowTheActiveLevel() {
    let state = VolumeOverlayState()
    for (level, count) in [("Light", 1), ("standard", 2), ("BOOST", 3)] {
      state.isAmbeoMode = false
      state.ambeoLevel = level
      #expect(state.ambeoLevelCount == 0)
      state.isAmbeoMode = true
      #expect(state.ambeoLevelCount == count)
      state.volume += 0.1
      state.isMuted.toggle()
      #expect(state.ambeoLevelCount == count)
    }
  }

  @Test func gaugeTracksMuteAndLEDOverride() {
    let state = VolumeOverlayState()
    state.volume = 0.29
    #expect(state.gaugeValueText == "29%")
    state.isMuted = true
    #expect(state.gaugeValueText == L10n.Overlay.muted)
    #expect(state.gaugeProgress == 0)
    state.ledOverlay = LedOverlayInfo(title: "LED", brightness: 74)
    #expect(state.gaugeProgress == 0.74)
    #expect(state.gaugeValueText == "74%")
    state.ledOverlay?.brightness = -1
    #expect(state.gaugeValueText == L10n.Overlay.off)
    #expect(state.gaugeProgress == 0)
    state.ledOverlay = nil
    #expect(state.gaugeValueText == L10n.Overlay.muted)
    state.isMuted = false
    #expect(state.gaugeProgress == 0.29)
    state.volume = 1.1
    #expect(state.gaugeValueText == "100%")
    #expect(state.gaugeProgress == 1)
  }

  @Test func placementExcludesShadowOnSecondaryScreen() {
    #expect(AppSettings().overlayPosition == .topCenter)
    let visible = CGRect(x: -2560, y: 40, width: 2560, height: 1376)
    let margin = VolumeOverlayManager.shadowMargin
    let cardSize = VolumeOverlayManager.cardSize
    let size = CGSize(width: cardSize.width + 2 * margin, height: cardSize.height + 2 * margin)
    for position in OverlayPosition.allCases {
      let origin = VolumeOverlayManager.origin(
        for: position,
        in: visible,
        screenTop: 1440,
        panelSize: size
      )
      let card = CGRect(origin: origin, size: size).insetBy(dx: margin, dy: margin)
      if position == .center {
        #expect(card.midY == visible.midY)
      } else {
        #expect(card.maxY == 1400)
      }
      if position == .topRight {
        #expect(card.maxX == visible.maxX - 10)
      } else {
        #expect(card.midX == visible.midX)
      }
    }
  }

  @Test("The top edge stays stable and clears a tall menu bar", arguments: [0, 24, 30, 48])
  func topInset(menuHeight: Int) {
    let screenTop: CGFloat = 1440
    let visible = CGRect(x: 0, y: 0, width: 2560, height: screenTop - CGFloat(menuHeight))
    let margin = VolumeOverlayManager.shadowMargin
    let card = VolumeOverlayManager.cardSize
    let size = CGSize(width: card.width + 2 * margin, height: card.height + 2 * margin)
    let origin = VolumeOverlayManager.origin(
      for: .topCenter,
      in: visible,
      screenTop: screenTop,
      panelSize: size
    )
    let top = origin.y + size.height - margin
    #expect(screenTop - top == (menuHeight == 48 ? 58 : 40))
  }
}
