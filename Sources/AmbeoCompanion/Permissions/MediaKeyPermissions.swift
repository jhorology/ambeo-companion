import AmbeoCore
import AppKit
@preconcurrency import ApplicationServices

/// UI names change in macOS 27; the underlying Accessibility API and pane anchor do not.
enum MediaKeyPermission: CaseIterable, Identifiable {
  case accessibility
  case musicAutomation

  var id: Self { self }

  var title: String {
    switch self {
    case .accessibility:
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
    case .accessibility: return AXIsProcessTrusted()
    case .musicAutomation:
      return MusicPlayerController.shared.permissionStatus(askUserIfNeeded: false).isGranted
    }
  }

  @MainActor func requestAndOpenSettings(onComplete: (@MainActor @Sendable () async -> Void)? = nil)
  {
    switch self {
    case .accessibility: Self.openPrivacyPane(anchor: "Privacy_Accessibility")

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

struct MediaKeyPermissions: Equatable {
  var accessibility: Bool
  var musicAutomation: MusicAutomationPermissionStatus

  var mediaKeysGranted: Bool { accessibility }

  var allGranted: Bool { accessibility && musicAutomation == .granted }

  func isGranted(_ permission: MediaKeyPermission) -> Bool {
    switch permission {
    case .accessibility: return accessibility
    case .musicAutomation: return musicAutomation == .granted
    }
  }

  func statusLabel(for permission: MediaKeyPermission) -> String {
    switch permission {
    case .accessibility:
      return isGranted(permission) ? L10n.Permissions.allowed : L10n.Permissions.permissionNeeded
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
      return isGranted(permission) ? "checkmark.circle.fill" : "exclamationmark.circle"
    case .musicAutomation:
      switch musicAutomation {
      case .granted: return "checkmark.circle.fill"
      case .musicNotRunning: return "music.note"
      case .notDetermined, .denied: return "exclamationmark.circle"
      }
    }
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
      accessibility: MediaKeyPermission.accessibility.isGranted,
      musicAutomation: musicPlayer.permissionStatus(askUserIfNeeded: false)
    )
  }
}
