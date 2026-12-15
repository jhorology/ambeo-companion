import AmbeoCore
import AppKit
@preconcurrency import ApplicationServices

/// UI names change in macOS 27 and 27.3; the underlying Accessibility API and the
/// `Privacy_Accessibility` pane anchor do not. On 27.3 that anchor opens "System & App Protection
/// Override"; the new assistive-only "Accessibility" list is `Privacy_AccessibilityApps`.
enum MediaKeyPermission: CaseIterable, Identifiable {
  case accessibility
  case musicAutomation

  var id: Self { self }

  var title: String {
    switch self {
    case .accessibility:
      if #available(macOS 27.3, *) { return L10n.Permissions.systemControlTitle }
      if #available(macOS 27, *) { return L10n.Permissions.deviceControlTitle }
      return L10n.Permissions.accessibilityTitle
    case .musicAutomation: return L10n.Permissions.musicAutomationTitle
    }
  }

  var explanation: String {
    switch self {
    case .accessibility: return L10n.Permissions.accessibilityExplanation
    case .musicAutomation: return L10n.Permissions.musicAutomationExplanation
    }
  }

  var isGranted: Bool {
    switch self {
    case .accessibility: return SystemControlAccess.current() != .none
    case .musicAutomation:
      return MusicPlayerController.shared.permissionStatus(askUserIfNeeded: false).isGranted
    }
  }

  @MainActor func requestAndOpenSettings(onComplete: (@MainActor @Sendable () async -> Void)? = nil)
  {
    switch self {
    case .accessibility:
      // macOS 27.3 can ask for control of all apps directly. Whether the prompt appears is up to
      // macOS, so System Settings is opened as well.
      if SystemControlAccess.supportsPerAppAccess { SystemControlAccess.requestFullAccess() }
      Self.openPrivacyPane(anchor: "Privacy_Accessibility")

    case .musicAutomation:
      Task { @MainActor in
        let wasAlreadyGranted = isGranted
        let launched = await MusicPlayerController.shared.ensureMusicRunningForPermissionPrompt()
        if launched {
          let status = await MusicPlayerController.shared.requestPermission()
          await onComplete?()
          if wasAlreadyGranted || status != .granted {
            Self.openPrivacyPane(anchor: "Privacy_Automation")
          }
        } else {
          Self.openPrivacyPane(anchor: "Privacy_Automation")
        }
      }
    }
  }

  /// Shared by the media-key rows and the Local Network row in the Permissions window.
  @MainActor static func openPrivacyPane(anchor: String) {
    for pane in ["com.apple.settings.PrivacySecurity.extension", "com.apple.preference.security"] {
      if let url = URL(string: "x-apple.systempreferences:\(pane)?\(anchor)"),
        NSWorkspace.shared.open(url)
      {
        return
      }
    }
  }
}

/// Whether the media key event tap could be installed, as reported by `SystemEventMonitor`.
enum MediaKeyTapState: Equatable {
  /// Not tried since the last access change, or media keys are turned off.
  case unknown
  case installed
  /// macOS refused the tap although control access looked granted.
  case failed
}

struct MediaKeyPermissions: Equatable {
  var systemControl: SystemControlAccess
  var musicAutomation: MusicAutomationPermissionStatus
  /// Owned by `AppModel`; `current()` always reports `.unknown`.
  var mediaKeyTap: MediaKeyTapState = .unknown

  /// Whether the event tap is worth trying. A macOS 27.3 "Choose Apps" grant is tried too:
  /// if macOS accepts the tap, the keys work.
  var mediaKeysGranted: Bool { systemControl != .none }

  /// Media keys cannot work until the user changes something in System Settings.
  var mediaKeysNeedAttention: Bool { systemControl == .none || mediaKeyTap == .failed }

  private var mediaKeysWorking: Bool {
    switch systemControl {
    case .none: return false
    case .full: return mediaKeyTap != .failed
    case .limited: return mediaKeyTap == .installed
    }
  }

  func isGranted(_ permission: MediaKeyPermission) -> Bool {
    switch permission {
    case .accessibility: return mediaKeysWorking
    case .musicAutomation: return musicAutomation == .granted
    }
  }

  func statusLabel(for permission: MediaKeyPermission) -> String {
    switch permission {
    case .accessibility:
      switch (systemControl, mediaKeyTap) {
      case (.none, _): return L10n.Permissions.permissionNeeded
      case (.limited, .failed): return L10n.Permissions.systemControlNeedsOverride
      case (.limited, .unknown): return L10n.Permissions.systemControlLimited
      case (.full, .failed): return L10n.Permissions.mediaKeyTapFailed
      case (.limited, .installed), (.full, _): return L10n.Permissions.allowed
      }
    case .musicAutomation:
      switch musicAutomation {
      case .granted: return L10n.Permissions.allowed
      case .musicNotRunning: return L10n.Permissions.musicNotRunning
      case .notDetermined, .denied: return L10n.Permissions.permissionNeeded
      }
    }
  }

  func statusSymbol(for permission: MediaKeyPermission) -> String {
    switch permission {
    case .accessibility:
      if isGranted(permission) { return "checkmark.circle.fill" }
      return mediaKeyTap == .failed ? "exclamationmark.triangle.fill" : "exclamationmark.circle"
    case .musicAutomation:
      switch musicAutomation {
      case .granted: return "checkmark.circle.fill"
      case .musicNotRunning: return "music.note"
      case .notDetermined, .denied: return "exclamationmark.circle"
      }
    }
  }

  /// Granted but not working: shown in orange rather than the neutral "needed" color.
  func isWarning(_ permission: MediaKeyPermission) -> Bool {
    permission == .accessibility && systemControl != .none && !mediaKeysWorking
  }

  func actionTitle(for permission: MediaKeyPermission) -> String {
    switch permission {
    case .accessibility: return L10n.Permissions.openSettings
    case .musicAutomation:
      switch musicAutomation {
      case .granted, .denied: return L10n.Permissions.openSettings
      case .notDetermined, .musicNotRunning: return L10n.Permissions.allowAccess
      }
    }
  }

  static func current(
    musicPlayer: any MusicPlayerControlling = MusicPlayerController.shared
  ) -> Self {
    Self(
      systemControl: SystemControlAccess.current(),
      musicAutomation: musicPlayer.permissionStatus(askUserIfNeeded: false)
    )
  }
}
