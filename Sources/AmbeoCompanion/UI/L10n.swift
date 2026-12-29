import Foundation
import Observation
import os

/// UI strings backed by `Localization/<language>.lproj/Localizable.strings`.
///
/// Resolved from the SwiftPM resource bundle rather than `Bundle.main`: a `swift run` binary has no
/// app bundle, and SwiftUI's implicit `LocalizedStringKey` lookup only ever searches `Bundle.main`.
/// Pass these `String`s to SwiftUI so they render verbatim instead of being looked up again.
enum L10n {
  enum App {
    static var menuBarTitle: String { tr("app.menuBarTitle") }
    static var settingsWindowTitle: String { tr("app.settingsWindowTitle") }
    static var permissionsWindowTitle: String { tr("app.permissionsWindowTitle") }
  }

  enum Menu {
    static var statusOnline: String { tr("menu.status.online") }
    static var statusStandby: String { tr("menu.status.standby") }
    static var preset: String { tr("menu.preset") }
    static func ambeoSection(preset: String) -> String { tr("menu.ambeoSection", preset) }
    static var ambeoMode: String { tr("menu.ambeoMode") }
    static var ambeoLevel: String { tr("menu.ambeoLevel") }
    static var nightMode: String { tr("menu.nightMode") }
    static var voiceEnhancement: String { tr("menu.voiceEnhancement") }
    static var smartControl: String { tr("menu.smartControl") }
    static var wakeUpSoundbar: String { tr("menu.wakeUpSoundbar") }
    static var openLocalNetworkSettings: String { tr("menu.openLocalNetworkSettings") }
    static var permissions: String { tr("menu.permissions") }
    static var settings: String { tr("menu.settings") }
    static var quit: String { tr("menu.quit") }
  }

  /// Soundbar values (`AmbeoEndpoint.Audio.Preset.allPresets`, `AmbeoLevel.allLevels`) are API
  /// identifiers; unknown ones fall back to their capitalized form.
  enum Soundbar {
    static func presetName(_ preset: String) -> String {
      let key = "preset.\(preset.lowercased())"
      return lookup(key, fallback: preset.capitalized)
    }

    static func ambeoLevelName(_ level: String) -> String {
      let key = "ambeoLevel.\(level.lowercased())"
      return lookup(key, fallback: level.capitalized)
    }
  }

  enum Settings {
    static var networkDeviceHeader: String { tr("settings.networkDevice.header") }
    static var soundbarTitle: String { tr("settings.soundbar.title") }
    static var soundbarSubtitle: String { tr("settings.soundbar.subtitle") }
    static var devicePasswordTitle: String { tr("settings.devicePassword.title") }
    static var devicePasswordSubtitle: String { tr("settings.devicePassword.subtitle") }
    static var devicePasswordChange: String { tr("settings.devicePassword.change") }
    static var devicePasswordSheetTitle: String { tr("settings.devicePassword.sheet.title") }
    static var devicePasswordSheetMessage: String { tr("settings.devicePassword.sheet.message") }
    static var devicePasswordCurrentPlaceholder: String {
      tr("settings.devicePassword.currentPlaceholder")
    }
    static var devicePasswordNewPlaceholder: String { tr("settings.devicePassword.newPlaceholder") }
    static var devicePasswordConfirmPlaceholder: String {
      tr("settings.devicePassword.confirmPlaceholder")
    }
    static func devicePasswordTooShort(_ minLength: Int) -> String {
      tr("settings.devicePassword.tooShort", minLength)
    }
    static func devicePasswordTooLong(_ maxLength: Int) -> String {
      tr("settings.devicePassword.tooLong", maxLength)
    }
    static var devicePasswordMismatch: String { tr("settings.devicePassword.mismatch") }
    static var devicePasswordInvalidCurrent: String { tr("settings.devicePassword.invalidCurrent") }
    static var devicePasswordChangeFailed: String { tr("settings.devicePassword.failed") }
    static var searching: String { tr("settings.searching") }
    static var selectDevice: String { tr("settings.selectDevice") }
    static var notConnected: String { tr("settings.notConnected") }

    static var audioDeviceHeader: String { tr("settings.audioDevice.header") }
    static var soundOutputTitle: String { tr("settings.soundOutput.title") }
    static var soundOutputSubtitle: String { tr("settings.soundOutput.subtitle") }
    static var fallbackFormatTitle: String { tr("settings.fallbackFormat.title") }
    static var fallbackFormatSubtitle: String { tr("settings.fallbackFormat.subtitle") }
    static var fallbackTestTitle: String { tr("settings.fallbackTest.title") }
    static var fallbackTestExecute: String { tr("settings.fallbackTest.execute") }

    static var preferencesHeader: String { tr("settings.preferences.header") }
    static var launchAtLoginTitle: String { tr("settings.launchAtLogin.title") }
    static var launchAtLoginSubtitle: String { tr("settings.launchAtLogin.subtitle") }
    static var osdPositionTitle: String { tr("settings.osdPosition.title") }
    static var osdPositionSubtitle: String { tr("settings.osdPosition.subtitle") }
    static var stealthRewindTitle: String { tr("settings.stealthRewind.title") }
    static var stealthRewindSubtitle: String { tr("settings.stealthRewind.subtitle") }
    static var stealthRewindDelayTitle: String { tr("settings.stealthRewindDelay.title") }
    static var stealthRewindDelaySubtitle: String { tr("settings.stealthRewindDelay.subtitle") }
    static var atmosBoostTitle: String { tr("settings.atmosBoost.title") }
    static var atmosBoostSubtitle: String { tr("settings.atmosBoost.subtitle") }
    static var autoStandbyTitle: String { tr("settings.autoStandby.title") }
    static var autoStandbySubtitle: String { tr("settings.autoStandby.subtitle") }
    static var autoStandbyOff: String { tr("settings.autoStandby.off") }
    static func autoStandbyMinutes(_ minutes: Int) -> String {
      tr("settings.autoStandby.minutes", minutes)
    }
    static var autoStandbyPasswordTitle: String { tr("settings.autoStandby.password.title") }
    static var autoStandbyPasswordMessage: String { tr("settings.autoStandby.password.message") }
    static var autoStandbyPasswordPlaceholder: String {
      tr("settings.autoStandby.password.placeholder")
    }
    static var autoStandbyPasswordCancel: String { tr("settings.autoStandby.password.cancel") }
    static var autoStandbyPasswordApply: String { tr("settings.autoStandby.password.apply") }
    static var autoStandbyInvalidPassword: String { tr("settings.autoStandby.password.invalid") }
    static var autoStandbyUpdateFailed: String { tr("settings.autoStandby.password.failed") }
    static var autoWakeTitle: String { tr("settings.autoWake.title") }
    static var autoWakeSubtitle: String { tr("settings.autoWake.subtitle") }
    static var autoWakeNone: String { tr("settings.autoWake.none") }
    static var autoWakeAudioPlayback: String { tr("settings.autoWake.audioPlayback") }
    static var autoWakeScreenWake: String { tr("settings.autoWake.screenWake") }
    static var syncPlayerStateTitle: String { tr("settings.syncPlayerState.title") }
    static var syncPlayerStateSubtitle: String { tr("settings.syncPlayerState.subtitle") }
    static var languageTitle: String { tr("settings.language.title") }
    static var languageSubtitle: String { tr("settings.language.subtitle") }
    static var languageSystem: String { tr("settings.language.system") }

    static var shortcutsHeader: String { tr("settings.shortcuts.header") }
    static var keyboardShortcutsTitle: String { tr("settings.keyboardShortcuts.title") }
    static var keyboardShortcutsSubtitle: String { tr("settings.keyboardShortcuts.subtitle") }
    static var configure: String { tr("settings.configure") }
  }

  enum OverlayPosition {
    static var center: String { tr("overlayPosition.center") }
    static var topCenter: String { tr("overlayPosition.topCenter") }
    static var topRight: String { tr("overlayPosition.topRight") }
  }

  enum Shortcuts {
    static var volumeHeader: String { tr("shortcuts.volume.header") }
    static var mediaKeyTitle: String { tr("shortcuts.mediaKey.title") }
    static var mediaKeySubtitle: String { tr("shortcuts.mediaKey.subtitle") }
    static var volumeUpTitle: String { tr("shortcuts.volumeUp.title") }
    static var volumeUpSubtitle: String { tr("shortcuts.volumeUp.subtitle") }
    static var volumeDownTitle: String { tr("shortcuts.volumeDown.title") }
    static var volumeDownSubtitle: String { tr("shortcuts.volumeDown.subtitle") }
    static var muteTitle: String { tr("shortcuts.mute.title") }
    static var muteSubtitle: String { tr("shortcuts.mute.subtitle") }

    static var soundbarHeader: String { tr("shortcuts.soundbar.header") }
    static var wakeUpTitle: String { tr("shortcuts.wakeUp.title") }
    static var wakeUpSubtitle: String { tr("shortcuts.wakeUp.subtitle") }
    static var ambeoModeTitle: String { tr("shortcuts.ambeoMode.title") }
    static var ambeoModeSubtitle: String { tr("shortcuts.ambeoMode.subtitle") }
    static var ambeoLevelTitle: String { tr("shortcuts.ambeoLevel.title") }
    static var ambeoLevelSubtitle: String { tr("shortcuts.ambeoLevel.subtitle") }
    static var presetTitle: String { tr("shortcuts.preset.title") }
    static var presetSubtitle: String { tr("shortcuts.preset.subtitle") }
    static var nightModeTitle: String { tr("shortcuts.nightMode.title") }
    static var nightModeSubtitle: String { tr("shortcuts.nightMode.subtitle") }
    static var voiceEnhancementTitle: String { tr("shortcuts.voiceEnhancement.title") }
    static var voiceEnhancementSubtitle: String { tr("shortcuts.voiceEnhancement.subtitle") }

    static var ledHeader: String { tr("shortcuts.led.header") }
    static var allLedsTitle: String { tr("shortcuts.allLeds.title") }
    static var allLedsSubtitle: String { tr("shortcuts.allLeds.subtitle") }
    static var ledBarTitle: String { tr("shortcuts.ledBar.title") }
    static var ledBarSubtitle: String { tr("shortcuts.ledBar.subtitle") }
    static var ambeoLogoTitle: String { tr("shortcuts.ambeoLogo.title") }
    static var ambeoLogoSubtitle: String { tr("shortcuts.ambeoLogo.subtitle") }
    static var codecLedTitle: String { tr("shortcuts.codecLed.title") }
    static var codecLedSubtitle: String { tr("shortcuts.codecLed.subtitle") }

    static var done: String { tr("shortcuts.done") }
  }

  enum Permissions {
    static var title: String { tr("permissions.title") }
    static var intro: String { tr("permissions.intro") }
    /// From macOS 27.3 the + button offers "Choose Apps" or "Override System Protections", and
    /// only the latter lets the media key tap work.
    static func systemSettingsHint(bundlePath: String) -> String {
      if #available(macOS 27.3, *) {
        return tr("permissions.systemSettingsHint.override", bundlePath)
      }
      return tr("permissions.systemSettingsHint", bundlePath)
    }
    static var relaunchHint: String { tr("permissions.relaunchHint") }
    static var checkAgain: String { tr("permissions.checkAgain") }
    static var continueButton: String { tr("permissions.continue") }
    static var setUpLater: String { tr("permissions.setUpLater") }
    static var openSettings: String { tr("permissions.openSettings") }
    static var allowAccess: String { tr("permissions.allowAccess") }
    static var allowed: String { tr("permissions.allowed") }
    static var permissionNeeded: String { tr("permissions.permissionNeeded") }
    static var musicNotRunning: String { tr("permissions.musicNotRunning") }

    static var accessibilityTitle: String { tr("permissions.accessibility.title") }
    static var deviceControlTitle: String { tr("permissions.deviceControl.title") }
    static var systemControlTitle: String { tr("permissions.systemControl.title") }
    static var systemControlLimited: String { tr("permissions.systemControl.limited") }
    static var systemControlNeedsOverride: String { tr("permissions.systemControl.needsOverride") }
    static var mediaKeyTapFailed: String { tr("permissions.mediaKeyTap.failed") }
    static var accessibilityExplanation: String { tr("permissions.accessibility.explanation") }
    static var musicAutomationTitle: String { tr("permissions.musicAutomation.title") }
    static var musicAutomationExplanation: String { tr("permissions.musicAutomation.explanation") }

    static var localNetworkTitle: String { tr("permissions.localNetwork.title") }
    static var localNetworkExplanation: String { tr("permissions.localNetwork.explanation") }
    static var localNetworkChecking: String { tr("permissions.localNetwork.checking") }
    static var localNetworkNothingFound: String { tr("permissions.localNetwork.nothingFound") }
  }

  enum Overlay {
    static var night: String { tr("overlay.night") }
    static var voice: String { tr("overlay.voice") }
    static var eco: String { tr("overlay.eco") }
    static var online: String { tr("overlay.online") }
    static var standby: String { tr("overlay.standby") }
    static var on: String { tr("overlay.on") }
    static var off: String { tr("overlay.off") }
    static var muted: String { tr("overlay.muted") }
    static var allLeds: String { tr("overlay.allLeds") }
    static var ledBar: String { tr("overlay.ledBar") }
    static var logoLed: String { tr("overlay.logoLed") }
    static var codecLed: String { tr("overlay.codecLed") }
  }
}

/// The `.lproj` that `L10n` reads from. Observable, so any SwiftUI body that reads an `L10n` string
/// re-renders when the language setting changes.
final class Localization: Observable, @unchecked Sendable {
  static let shared = Localization()

  private let registrar = ObservationRegistrar()
  private let current = OSAllocatedUnfairLock(initialState: Localization.bundle(for: .system))

  var bundle: Bundle {
    registrar.access(self, keyPath: \.bundle)
    return current.withLock { $0 }
  }

  func apply(_ language: AppLanguage) {
    let bundle = Self.bundle(for: language)
    registrar.withMutation(of: self, keyPath: \.bundle) { current.withLock { $0 = bundle } }
  }

  /// Picks the `.lproj` directly: `Bundle.module.preferredLocalizations` is capped by the main
  /// bundle's localizations, which a `swift run` binary does not have.
  static func bundle(for language: AppLanguage) -> Bundle {
    let module = Bundle.module
    guard
      let localization = language.localization
        ?? Bundle.preferredLocalizations(from: module.localizations, forPreferences: nil).first,
      let path = module.path(forResource: localization, ofType: "lproj"),
      let bundle = Bundle(path: path)
    else { return module }
    return bundle
  }
}

private func tr(_ key: String, _ args: CVarArg...) -> String {
  let format = Localization.shared.bundle.localizedString(forKey: key, value: nil, table: nil)
  return args.isEmpty ? format : String(format: format, locale: .current, arguments: args)
}

private func lookup(_ key: String, fallback: String) -> String {
  Localization.shared.bundle.localizedString(forKey: key, value: fallback, table: nil)
}
