import AppKit
import SwiftUI

// MARK: - Observable state shared with the SwiftUI view

@Observable @MainActor final class VolumeOverlayState {
  var volume: Double = 0
  var isMuted: Bool = false
  var isAmbeoMode: Bool = true
  var ambeoLevel: String = "standard"  // "light", "standard", "boost"
  var isNightMode: Bool = false
  var isVoiceEnhancement: Bool = false
  var isEcoMode: Bool = false
  var isStandby: Bool = false
  var audioPreset: String? = nil  // "adaptive", "music", "movie", etc.
  var isAtmos: Bool = false
  var ledOverlay: LedOverlayInfo? = nil
}

// MARK: - Manager (MainActor)

@MainActor final class VolumeOverlayManager {
  private var panel: NSPanel?
  let state = VolumeOverlayState()
  var position: OverlayPosition = .topCenter

  static let shadowMargin: CGFloat = 40
  static let cardSize = CGSize(width: 380, height: 66)
  private var dismissTask: Task<Void, Never>?
  private var presentation = 0

  func show(_ update: (VolumeOverlayState) -> Void = { _ in }) {
    update(state)
    if panel == nil { createPanel() }
    guard let panel else { return }

    dismissTask?.cancel()
    presentation += 1
    let current = presentation
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let origin = panelOrigin(for: panel)
    let entering = !panel.isVisible
    if entering {
      panel.alphaValue = reduceMotion ? 1 : 0
      panel.setFrameOrigin(
        CGPoint(x: origin.x, y: origin.y + (reduceMotion || position == .center ? 0 : 6))
      )
      panel.orderFront(nil)
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = reduceMotion ? 0 : (entering ? 0.18 : 0.08)
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      if entering {
        panel.animator().setFrame(NSRect(origin: origin, size: panel.frame.size), display: true)
      } else {
        panel.setFrameOrigin(origin)
      }
      panel.animator().alphaValue = 1
    }

    dismissTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
      guard let self, let panel = self.panel else { return }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
        context.timingFunction = CAMediaTimingFunction(name: .easeIn)
        panel.animator().alphaValue = 0
      } completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          // A key repeat during the fade starts a new presentation.
          guard self?.presentation == current else { return }
          self?.panel?.orderOut(nil)
        }
      }
    }
  }

  private func panelOrigin(for panel: NSPanel) -> NSPoint {
    let mouse = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
    else { return panel.frame.origin }
    var visible = screen.visibleFrame
    visible.size.height =
      min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - visible.minY
    return Self.origin(
      for: position,
      in: visible,
      screenTop: screen.frame.maxY,
      panelSize: panel.frame.size
    )
  }

  static func origin(
    for position: OverlayPosition,
    in visible: CGRect,
    screenTop: CGFloat,
    panelSize: CGSize
  ) -> CGPoint {
    // Anchor the visible glass edge, leaving space inside the window for its shadow.
    let inset: CGFloat = 10
    let centerX = visible.midX - panelSize.width / 2
    // Keep the same distance from the display edge when the menu bar auto-hides.
    let topEdge = min(screenTop - 40, visible.maxY - inset)
    let top = topEdge - panelSize.height + shadowMargin
    switch position {
    case .center: return CGPoint(x: centerX, y: visible.midY - panelSize.height / 2)
    case .topCenter: return CGPoint(x: centerX, y: top)
    case .topRight: return CGPoint(x: visible.maxX - inset - panelSize.width + shadowMargin, y: top)
    }
  }

  private func createPanel() {
    let hosting = NSHostingView(rootView: VolumeOverlayView(state: state))
    hosting.sizingOptions = [.intrinsicContentSize]
    let initialSize = hosting.fittingSize

    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: initialSize),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.level = .popUpMenu
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.hasShadow = false
    panel.animationBehavior = .none
    panel.ignoresMouseEvents = true
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = hosting

    self.panel = panel
  }
}

extension VolumeOverlayState {
  /// The front LED flashes once per illuminated level bar.
  var ambeoLevelCount: Int {
    guard isAmbeoMode else { return 0 }
    switch ambeoLevel.lowercased() {
    case "light": return 1
    case "boost": return 3
    default: return 2
    }
  }

  var gaugeProgress: Double {
    if let ledOverlay { return Double(min(100, max(0, ledOverlay.brightness))) / 100 }
    return isMuted ? 0 : min(1, max(0, volume))
  }

  var gaugeValueText: String {
    if let ledOverlay, ledOverlay.brightness <= 0 { return L10n.Overlay.off }
    if ledOverlay == nil && isMuted { return L10n.Overlay.muted }
    return "\(Int((gaugeProgress * 100).rounded()))%"
  }
}

struct VolumeOverlayView: View {
  var state: VolumeOverlayState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityDimFlashingLights) private var dimFlashingLights
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  private var highContrast: Bool { contrast == .increased }

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: gaugeSymbol).font(.system(size: 21, weight: .medium)).frame(width: 34)
        .accessibilityHidden(true)
      VStack(spacing: 6) {
        header
        gauge
        indicators
      }.frame(width: 286)
    }.padding(.trailing, 12).frame(
      width: VolumeOverlayManager.cardSize.width,
      height: VolumeOverlayManager.cardSize.height
    ).foregroundStyle(.white).shadow(
      color: .black.opacity(highContrast ? 0 : 0.2),
      radius: 1.5,
      y: 0.5
    ).background { backdrop }.environment(\.appearsActive, true).padding(
      VolumeOverlayManager.shadowMargin
    ).environment(\.colorScheme, .dark).accessibilityElement(children: .combine)
  }

  @ViewBuilder private var backdrop: some View {
    let shape = Capsule()
    if reduceTransparency || highContrast {
      shape.fill(Color(white: 0.13)).overlay(
        shape.strokeBorder(.white.opacity(highContrast ? 0.8 : 0.24), lineWidth: 1)
      ).shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    } else if #available(macOS 26, *) {
      // Keep the glass face unobstructed. The non-key panel needs edge light and
      // an exterior shadow, but a filled shadow caster also dims the backdrop.
      Color.clear.glassEffect(.regular, in: shape).overlay {
        // Bright grazing reflections taper off at the ends of the capsule.
        // Keep the soft inner reflection separate from the hairline rim.
        let light = LinearGradient(
          colors: [.white, .white.opacity(0.08), .clear, .white.opacity(0.08), .white],
          startPoint: .top,
          endPoint: .bottom
        )
        ZStack {
          shape.strokeBorder(light, lineWidth: 0.75).opacity(0.4)
          shape.strokeBorder(light, lineWidth: 3).blur(radius: 2).opacity(0.12)
        }.blendMode(.plusLighter)
      }.background {
        shape.fill(.black).shadow(color: .black.opacity(0.06), radius: 10, y: 4).padding(
          VolumeOverlayManager.shadowMargin
        ).mask {
          Rectangle().overlay {
            shape.padding(VolumeOverlayManager.shadowMargin).blendMode(.destinationOut)
          }.compositingGroup()
        }.padding(-VolumeOverlayManager.shadowMargin)
      }
    } else {
      shape.fill(.ultraThinMaterial).overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
  }

  private var header: some View {
    HStack(spacing: 6) {
      if let led = state.ledOverlay {
        Text(led.title)
      } else {
        ambeoTitle
        if let preset = state.audioPreset {
          HStack(spacing: 3) {
            Image(systemName: PresetIcon.systemName(for: preset)).accessibilityHidden(true)
            Text(L10n.Soundbar.presetName(preset)).fontWeight(.regular).minimumScaleFactor(0.85)
          }
        }
      }
      Spacer(minLength: 0)
      Text(state.gaugeValueText).monospacedDigit().fixedSize()
    }.font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(height: 16)
  }

  private var indicators: some View {
    HStack(spacing: 4) {
      indicator("ATMOS", active: state.isAtmos, tint: .orange) { dolbyDoubleDIcon }
      indicator(
        L10n.Overlay.night,
        active: state.isNightMode,
        tint: Color(red: 0.86, green: 0.67, blue: 1)
      ) { Image(systemName: "moon.fill") }
      indicator(L10n.Overlay.voice, active: state.isVoiceEnhancement, tint: .cyan) {
        Image(systemName: "waveform.and.person.filled")
      }
      indicator(L10n.Overlay.eco, active: state.isEcoMode, tint: .green) {
        Image(systemName: "leaf.fill")
      }
      indicator(
        state.isStandby ? L10n.Overlay.standby : L10n.Overlay.online,
        active: !state.isStandby,
        tint: .mint
      ) { Image(systemName: "power") }
    }.frame(height: 16)
  }

  private var dolbyDoubleDIcon: some View {
    let half = UnevenRoundedRectangle(bottomTrailingRadius: 3.5, topTrailingRadius: 3.5).frame(
      width: 5,
      height: 8
    )
    return HStack(spacing: 1) {
      half
      half.scaleEffect(x: -1, y: 1)
    }
  }

  private func indicator(
    _ title: String,
    active: Bool,
    tint: Color,
    @ViewBuilder icon: () -> some View
  ) -> some View {
    HStack(spacing: 3) {
      icon()
      Text(title)
    }.font(.system(size: 9, weight: .bold)).fixedSize().padding(.horizontal, 5).frame(height: 16)
      .foregroundStyle(active ? Color.black : .white).background {
        if active {
          Capsule().fill(highContrast ? Color.white : tint)
        } else {
          Capsule().strokeBorder(
            .white.opacity(highContrast ? 1 : 0.78),
            lineWidth: highContrast ? 1 : 0.75
          )
        }
      }.accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(
        active ? L10n.Overlay.on : L10n.Overlay.off
      )
  }

  @KeyframeTrackContentBuilder<Double> nonisolated private static var logoFlash:
    some KeyframeTrackContent<Double>
  {
    LinearKeyframe(0.45, duration: 0.10, timingCurve: .easeOut)
    LinearKeyframe(0.45, duration: 0.01)
    LinearKeyframe(1.0, duration: 0.12, timingCurve: .easeIn)
    LinearKeyframe(1.0, duration: 0.01)
  }

  private var ambeoTitle: some View {
    let level = state.ambeoLevel.lowercased()
    let count = state.ambeoLevelCount
    let suppressFlashes = reduceMotion || dimFlashingLights
    return HStack(spacing: 3) {
      Text(verbatim: "AMBΞO").keyframeAnimator(initialValue: 1.0, trigger: count) {
        logo,
        intensity in
        logo.opacity(suppressFlashes ? 1 : intensity)
      } keyframes: { _ in
        MoveKeyframe(1.0)
        if count > 0 { Self.logoFlash } else { MoveKeyframe(1.0) }
        if count > 1 { Self.logoFlash } else { MoveKeyframe(1.0) }
        if count > 2 { Self.logoFlash } else { MoveKeyframe(1.0) }
      }
      HStack(alignment: .bottom, spacing: 1.5) {
        ForEach(1...3, id: \.self) { index in
          Capsule().frame(width: 2, height: CGFloat(2 + index * 3)).opacity(
            index <= count ? 1 : highContrast ? 0 : 0.28
          )
        }
      }
    }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("AMBEO")
      .accessibilityValue(
        state.isAmbeoMode ? L10n.Soundbar.ambeoLevelName(level) : L10n.Overlay.off
      )
  }

  private var gaugeSymbol: String {
    if let led = state.ledOverlay { return led.brightness <= 0 ? "sun.min.fill" : "sun.max.fill" }
    if state.isMuted || state.gaugeProgress == 0 { return "speaker.slash.fill" }
    if state.gaugeProgress < 0.34 { return "speaker.wave.1.fill" }
    if state.gaugeProgress < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }

  private var gauge: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Color.white.opacity(highContrast ? 0.38 : 0.2)
        Color.white.frame(width: proxy.size.width * state.gaugeProgress).animation(
          reduceMotion ? nil : .smooth(duration: 0.12),
          value: state.gaugeProgress
        )
      }.mask { HStack(spacing: 1) { ForEach(0..<16, id: \.self) { _ in Rectangle() } } }.clipShape(
        Capsule()
      )
    }.frame(height: 4).accessibilityHidden(true)
  }
}
