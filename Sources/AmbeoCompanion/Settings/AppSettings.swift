import Foundation

/// Where the volume OSD appears on the screen under the mouse pointer.
enum OverlayPosition: String, Codable, CaseIterable, Sendable {
  /// Screen center (the classic pre-Tahoe OSD spot).
  case center
  /// Below the menu bar, centered (where macOS shows brightness).
  case topCenter
  /// Below the menu bar, right-aligned (where macOS shows volume).
  case topRight

  var displayName: String {
    switch self {
    case .center: return L10n.OverlayPosition.center
    case .topCenter: return L10n.OverlayPosition.topCenter
    case .topRight: return L10n.OverlayPosition.topRight
    }
  }
}

/// UI language. `system` follows the macOS language order (including the per-app language set in
/// System Settings > General > Language & Region).
enum AppLanguage: String, Codable, CaseIterable, Sendable {
  case system
  case en
  case ja

  /// `.lproj` name, or `nil` to follow the system.
  var localization: String? { self == .system ? nil : rawValue }

  /// Language names are shown in their own language so they stay recognizable after switching.
  var displayName: String {
    switch self {
    case .system: return L10n.Settings.languageSystem
    case .en: return "English"
    case .ja: return "日本語"
    }
  }
}

/// Condition that automatically wakes the soundbar from network standby when Auto Standby is active.
enum AutoWakeTrigger: String, Codable, CaseIterable, Sendable {
  case none
  case audioPlayback
  case screenWake

  var displayName: String {
    switch self {
    case .none: return L10n.Settings.autoWakeNone
    case .audioPlayback: return L10n.Settings.autoWakeAudioPlayback
    case .screenWake: return L10n.Settings.autoWakeScreenWake
    }
  }
}

struct AppSettings: Codable, Equatable, Sendable {
  var ambeoUid: String = ""
  var audioDeviceUid: String = ""
  /// Stored as the format's `displayName` (which equals its `id`)
  var fallbackAudioFormatID: String = ""
  var mediaKeyEnabled: Bool = true
  var stealthRewindEnabled: Bool = false
  var stealthRewindDelayMs: Int = 250
  var atmosBoostAmount: Double = 0
  var autoWakeTrigger: AutoWakeTrigger = .none
  var syncPlayerStateForStandby: Bool = true
  var overlayPosition: OverlayPosition = .topCenter
  var language: AppLanguage = .system

  enum CodingKeys: String, CodingKey {
    case ambeoUid, audioDeviceUid, fallbackAudioFormatID, mediaKeyEnabled, stealthRewindEnabled,
      stealthRewindDelayMs, atmosBoostAmount, autoWakeTrigger, syncPlayerStateForStandby,
      overlayPosition, language
  }

  init() {}

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    ambeoUid = try container.decodeIfPresent(String.self, forKey: .ambeoUid) ?? ""
    audioDeviceUid = try container.decodeIfPresent(String.self, forKey: .audioDeviceUid) ?? ""
    fallbackAudioFormatID =
      try container.decodeIfPresent(String.self, forKey: .fallbackAudioFormatID) ?? ""
    mediaKeyEnabled = try container.decodeIfPresent(Bool.self, forKey: .mediaKeyEnabled) ?? true
    stealthRewindEnabled =
      try container.decodeIfPresent(Bool.self, forKey: .stealthRewindEnabled) ?? false
    stealthRewindDelayMs =
      try container.decodeIfPresent(Int.self, forKey: .stealthRewindDelayMs) ?? 250
    atmosBoostAmount = try container.decodeIfPresent(Double.self, forKey: .atmosBoostAmount) ?? 0
    autoWakeTrigger =
      (try? container.decodeIfPresent(AutoWakeTrigger.self, forKey: .autoWakeTrigger)) ?? .none
    syncPlayerStateForStandby =
      try container.decodeIfPresent(Bool.self, forKey: .syncPlayerStateForStandby) ?? true
    // `try?` so an unknown value from a newer build falls back instead of resetting everything.
    overlayPosition =
      (try? container.decodeIfPresent(OverlayPosition.self, forKey: .overlayPosition)) ?? .center
    language = (try? container.decodeIfPresent(AppLanguage.self, forKey: .language)) ?? .system
  }
}
