import AmbeoCore
import SwiftUI

struct PermissionOnboardingView: View {
  @Environment(AppModel.self) private var appModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Label(L10n.Permissions.title, systemImage: "lock.shield").font(.title2.bold())
      Text(L10n.Permissions.intro).foregroundStyle(.secondary).fixedSize(
        horizontal: false,
        vertical: true
      )
      PermissionSettingsView()
      LocalNetworkSection()
      Text(L10n.Permissions.systemSettingsHint(bundlePath: Bundle.main.bundlePath)).font(.callout)
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Text(L10n.Permissions.relaunchHint).font(.caption).foregroundStyle(.secondary).fixedSize(
        horizontal: false,
        vertical: true
      )
      HStack {
        Button(L10n.Permissions.checkAgain) { Task { await appModel.refreshMediaKeyPermissions() } }
        Spacer()
        Button(
          !appModel.needsPermissionOnboarding
            ? L10n.Permissions.continueButton : L10n.Permissions.setUpLater
        ) { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 510)
  }
}

// MARK: - Local Network

private struct LocalNetworkSection: View {
  @Environment(AppModel.self) private var appModel

  private var status: LocalNetworkPermissionStatus { appModel.localNetworkStatus }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text(L10n.Permissions.localNetworkTitle).font(.body.weight(.medium)).layoutPriority(1)
        Spacer()
        Label(status.label, systemImage: status.symbol).font(.caption).foregroundStyle(
          status.isWarning ? Color.orange : Color.green
        ).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
      }
      HStack(alignment: .center, spacing: 16) {
        Text(L10n.Permissions.localNetworkExplanation).font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Button(L10n.Permissions.openSettings) {
          MediaKeyPermission.openPrivacyPane(anchor: "Privacy_LocalNetwork")
        }
      }
    }
  }
}

struct PermissionSettingsView: View {
  @Environment(AppModel.self) private var appModel

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(MediaKeyPermission.allCases) { permission in
        let granted = appModel.mediaKeyPermissions.isGranted(permission)
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline) {
            Text(permission.title).font(.body.weight(.medium)).layoutPriority(1)
            Spacer()
            Label(
              appModel.mediaKeyPermissions.statusLabel(for: permission),
              systemImage: appModel.mediaKeyPermissions.statusSymbol(for: permission)
            ).font(.caption).foregroundStyle(
              granted
                ? Color.green
                : appModel.mediaKeyPermissions.isWarning(permission)
                  ? Color.orange : Color.secondary
            ).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
          }
          HStack(alignment: .center, spacing: 16) {
            Text(permission.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(
              horizontal: false,
              vertical: true
            )
            Spacer(minLength: 8)
            Button(appModel.mediaKeyPermissions.actionTitle(for: permission)) {
              permission.requestAndOpenSettings { await appModel.refreshMediaKeyPermissions() }
            }
          }
        }
      }
    }
  }
}
