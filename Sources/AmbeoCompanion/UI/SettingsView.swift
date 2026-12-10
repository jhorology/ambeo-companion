import AmbeoCore
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var appModel

  /// Dynamic lists that are not persisted
  private var availableAudioDevices: [AudioDevice] { appModel.availableAudioDevices }
  @State private var supportedFormats: [AudioPhysicalFormat] = []
  @State private var isShortcutsPresented = false

  /// Picker writes `""` when the saved UID is missing from its tags (first frame, or the
  /// output dropped out of CoreAudio's list). Ignore that write so the setting stays put.
  private var soundOutputSelection: Binding<String> {
    Binding(
      get: { appModel.settings.audioDeviceUid },
      set: { newValue in
        if newValue.isEmpty, !appModel.settings.audioDeviceUid.isEmpty { return }
        appModel.settings.audioDeviceUid = newValue
      }
    )
  }

  var body: some View {
    @Bindable var model = appModel

    Form {
      // --- Section 1: Network Device ---
      Section {
        LabeledDescription(
          title: L10n.Settings.soundbarTitle,
          subtitle: L10n.Settings.soundbarSubtitle
        ) {
          Picker("", selection: $model.settings.ambeoUid) {
            if model.settings.ambeoUid.isEmpty {
              Text(
                appModel.networkDevices.isEmpty
                  ? L10n.Settings.searching : L10n.Settings.selectDevice
              ).tag("")
            } else if !appModel.networkDevices.contains(where: {
              $0.uuid == model.settings.ambeoUid
            }) {
              // Selected device is temporarily missing from mDNS results
              Text(L10n.Settings.searching).tag(model.settings.ambeoUid)
            }
            ForEach(appModel.networkDevices) { device in Text(device.name).tag(device.uuid) }
          }.labelsHidden()
        }
      } header: {
        Text(L10n.Settings.networkDeviceHeader)
      }

      // --- Section 2: Audio Device ---
      Section {
        LabeledDescription(
          title: L10n.Settings.soundOutputTitle,
          subtitle: L10n.Settings.soundOutputSubtitle
        ) {
          Picker("", selection: soundOutputSelection) {
            if model.settings.audioDeviceUid.isEmpty {
              Text(L10n.Settings.selectDevice).tag("")
            } else if !availableAudioDevices.contains(where: {
              $0.uid == model.settings.audioDeviceUid
            }) {
              Text(L10n.Settings.notConnected).tag(model.settings.audioDeviceUid)
            }
            ForEach(availableAudioDevices) { device in Text(device.name).tag(device.uid) }
          }.onChange(of: model.settings.audioDeviceUid) { _, newUID in
            refreshFormats(for: newUID, current: model.settings.fallbackAudioFormatID)
          }.labelsHidden()
        }

        LabeledDescription(
          title: L10n.Settings.fallbackFormatTitle,
          subtitle: L10n.Settings.fallbackFormatSubtitle
        ) {
          Picker("", selection: $model.settings.fallbackAudioFormatID) {
            if !model.settings.fallbackAudioFormatID.isEmpty,
              !supportedFormats.contains(where: { $0.id == model.settings.fallbackAudioFormatID })
            {
              // Same as Sound Output: keep the stored format tagged until the device's
              // format list is available again, so the Picker cannot clear it.
              Text(model.settings.fallbackAudioFormatID).tag(model.settings.fallbackAudioFormatID)
            }
            ForEach(supportedFormats) { format in Text(format.displayName).tag(format.id) }
          }.disabled(supportedFormats.isEmpty).labelsHidden()
        }

        #if DEBUG
        LabeledDescription(title: L10n.Settings.fallbackTestTitle, subtitle: "") {
          Button(L10n.Settings.fallbackTestExecute, systemImage: "ladybug.circle") {
            applyFallbackNow(
              formatID: model.settings.fallbackAudioFormatID,
              deviceUID: model.settings.audioDeviceUid
            )
          }.disabled(
            model.settings.fallbackAudioFormatID.isEmpty || model.settings.audioDeviceUid.isEmpty
          )
        }
        #endif
      } header: {
        Text(L10n.Settings.audioDeviceHeader)
      }

      // --- Section 3: Behavior ---
      Section {
        LabeledDescription(
          title: L10n.Settings.languageTitle,
          subtitle: L10n.Settings.languageSubtitle
        ) {
          Picker("", selection: $model.settings.language) {
            ForEach(AppLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
          }.labelsHidden()
        }

        LabeledDescription(
          title: L10n.Settings.launchAtLoginTitle,
          subtitle: L10n.Settings.launchAtLoginSubtitle
        ) { Toggle("", isOn: $model.isLaunchAtLoginEnabled).labelsHidden().toggleStyle(.switch) }

        LabeledDescription(
          title: L10n.Settings.osdPositionTitle,
          subtitle: L10n.Settings.osdPositionSubtitle
        ) {
          Picker("", selection: $model.settings.overlayPosition) {
            ForEach(OverlayPosition.allCases, id: \.self) { Text($0.displayName).tag($0) }
          }.labelsHidden()
        }

        LabeledDescription(
          title: L10n.Settings.stealthRewindTitle,
          subtitle: L10n.Settings.stealthRewindSubtitle
        ) {
          Toggle("", isOn: $model.settings.stealthRewindEnabled).labelsHidden().toggleStyle(.switch)
        }

        LabeledDescription(
          title: L10n.Settings.stealthRewindDelayTitle,
          subtitle: L10n.Settings.stealthRewindDelaySubtitle
        ) {
          HStack {
            Slider(
              value: Binding(
                get: { Double(model.settings.stealthRewindDelayMs) },
                set: { model.settings.stealthRewindDelayMs = Int($0.rounded()) }
              ),
              in: 0...600
            ).frame(width: 150)
            Text(verbatim: "\(model.settings.stealthRewindDelayMs) ms").monospacedDigit().frame(
              width: 46,
              alignment: .trailing
            )
          }.disabled(!model.settings.stealthRewindEnabled)
        }

        LabeledDescription(
          title: L10n.Settings.atmosBoostTitle,
          subtitle: L10n.Settings.atmosBoostSubtitle
        ) {
          HStack {
            Slider(value: $model.settings.atmosBoostAmount, in: 0...40, ).frame(width: 150)
            Text(verbatim: "\(Int(model.settings.atmosBoostAmount))%").monospacedDigit().frame(
              width: 46,
              alignment: .trailing
            )
          }
        }

        LabeledDescription(
          title: L10n.Settings.autoStandbyTitle,
          subtitle: L10n.Settings.autoStandbySubtitle
        ) {
          Picker("", selection: $model.settings.autoStandbySeconds) {
            Text(L10n.Settings.autoStandbyOff).tag(0)
            ForEach([5, 10, 15, 30], id: \.self) { minutes in
              Text(L10n.Settings.autoStandbyMinutes(minutes)).tag(minutes * 60)
            }
          }.labelsHidden().disabled(appModel.ambeoClient == nil)
        }

      } header: {
        Text(L10n.Settings.preferencesHeader)
      }

      // --- Section 4: Shortcuts ---
      Section {
        LabeledDescription(
          title: L10n.Settings.keyboardShortcutsTitle,
          subtitle: L10n.Settings.keyboardShortcutsSubtitle
        ) { Button(L10n.Settings.configure) { isShortcutsPresented = true } }
      } header: {
        Text(L10n.Settings.shortcutsHeader)
      }

      // --- Footer: Version ---
      Section {
        HStack {
          Spacer()
          let version =
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.32"
          Text(verbatim: "Ambeo Companion v\(version)").font(.footnote).foregroundStyle(.tertiary)
          Spacer()
        }
      }.listRowBackground(Color.clear)
    }.formStyle(.grouped).onChange(of: availableAudioDevices, initial: true) { _, _ in
      refreshFormats(
        for: appModel.settings.audioDeviceUid,
        current: appModel.settings.fallbackAudioFormatID
      )
    }.sheet(isPresented: $isShortcutsPresented) { ShortcutsSettingsView().environment(appModel) }
  }

  // MARK: - Helpers

  private func refreshFormats(for deviceUID: String, current currentID: String) {
    guard let device = availableAudioDevices.first(where: { $0.uid == deviceUID }) else {
      supportedFormats = []
      return
    }
    supportedFormats = AudioDeviceMonitor.shared.supportedFormats(for: device.id)

    // Auto-select best 2ch format near 48 kHz if current selection is gone
    guard currentID.isEmpty || !supportedFormats.contains(where: { $0.id == currentID }) else {
      return
    }
    if let best = AudioFormatCoordinator.bestFallbackFormat(from: supportedFormats) {
      appModel.settings.fallbackAudioFormatID = best.id
    }
  }

  private func applyFallbackNow(formatID: String, deviceUID: String) {
    guard let device = availableAudioDevices.first(where: { $0.uid == deviceUID }),
      let format = supportedFormats.first(where: { $0.id == formatID })
    else { return }
    AudioDeviceMonitor.shared.fallback(format: format, for: device.id)
  }
}

// MARK: - Reusable label+description row

struct LabeledDescription<Content: View>: View {
  let title: String
  let subtitle: String
  @ViewBuilder let content: Content

  var body: some View {
    LabeledContent {
      content
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        if !subtitle.isEmpty {
          Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false,
            vertical: true
          )
        }
      }
    }
  }
}
