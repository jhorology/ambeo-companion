import AmbeoCore
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var appModel

  /// Dynamic lists that are not persisted
  private var availableAudioDevices: [AudioDevice] { appModel.availableAudioDevices }
  @State private var supportedFormats: [AudioPhysicalFormat] = []
  @State private var isShortcutsPresented = false
  @State private var pendingAutoStandby: Int? = nil
  @State private var isUpdatingAutoStandby = false
  @State private var isPasswordPromptPresented = false
  @State private var passwordPromptError: String? = nil
  @State private var isChangePasswordPresented = false
  @State private var isChangingPassword = false
  @State private var changePasswordError: String? = nil

  private var displayedAutoStandby: Int? { pendingAutoStandby ?? appModel.maxIdleTime }

  private var autoStandbySelection: Binding<Int?> {
    Binding(
      get: { displayedAutoStandby },
      set: { newValue in
        guard let seconds = newValue, seconds != appModel.maxIdleTime else { return }
        requestAutoStandbyChange(to: seconds)
      }
    )
  }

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

        LabeledDescription(
          title: L10n.Settings.devicePasswordTitle,
          subtitle: L10n.Settings.devicePasswordSubtitle
        ) {
          Button(L10n.Settings.devicePasswordChange) {
            changePasswordError = nil
            isChangePasswordPresented = true
          }.disabled(appModel.ambeoClient == nil)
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
          Picker("", selection: autoStandbySelection) {
            if displayedAutoStandby == nil {
              Text(L10n.Settings.notConnected).tag(Int?.none)
            } else if let current = displayedAutoStandby,
              !AmbeoEndpoint.System.MaxIdleTime.supportedValues.contains(current)
            {
              Text(L10n.Settings.autoStandbyMinutes(max(1, current / 60))).tag(Optional(current))
            }
            Text(L10n.Settings.autoStandbyOff).tag(Optional(0))
            ForEach([5, 10, 15, 30], id: \.self) { minutes in
              Text(L10n.Settings.autoStandbyMinutes(minutes)).tag(Optional(minutes * 60))
            }
          }.labelsHidden().disabled(appModel.maxIdleTime == nil || isUpdatingAutoStandby)
        }

        if let idle = displayedAutoStandby, idle > 0 {
          LabeledDescription(
            title: L10n.Settings.autoWakeTitle,
            subtitle: L10n.Settings.autoWakeSubtitle
          ) {
            Picker("", selection: $model.settings.autoWakeTrigger) {
              ForEach(AutoWakeTrigger.allCases, id: \.self) { trigger in
                Text(trigger.displayName).tag(trigger)
              }
            }.labelsHidden()
          }

          if model.settings.autoWakeTrigger == .audioPlayback {
            LabeledDescription(
              title: L10n.Settings.syncPlayerStateTitle,
              subtitle: L10n.Settings.syncPlayerStateSubtitle
            ) {
              Toggle("", isOn: $model.settings.syncPlayerStateForStandby).labelsHidden()
                .toggleStyle(.switch)
            }
          }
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
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.37"
          Text(verbatim: "Ambeo Companion v\(version)").font(.footnote).foregroundStyle(.tertiary)
          Spacer()
        }
      }.listRowBackground(Color.clear)
    }.formStyle(.grouped).onChange(of: availableAudioDevices, initial: true) { _, _ in
      refreshFormats(
        for: appModel.settings.audioDeviceUid,
        current: appModel.settings.fallbackAudioFormatID
      )
    }.onChange(of: appModel.settings.ambeoUid) { _, _ in
      pendingAutoStandby = nil
      isUpdatingAutoStandby = false
      isPasswordPromptPresented = false
      passwordPromptError = nil
      isChangePasswordPresented = false
      isChangingPassword = false
      changePasswordError = nil
    }.sheet(isPresented: $isShortcutsPresented) { ShortcutsSettingsView().environment(appModel) }
      .sheet(isPresented: $isChangePasswordPresented, onDismiss: { changePasswordError = nil }) {
        ChangeSoundbarPasswordSheet(
          errorMessage: $changePasswordError,
          isSubmitting: $isChangingPassword,
          onCancel: {
            changePasswordError = nil
            isChangePasswordPresented = false
          },
          onSubmit: { oldPassword, newPassword in
            submitPasswordChange(oldPassword: oldPassword, newPassword: newPassword)
          }
        )
      }.sheet(
        isPresented: $isPasswordPromptPresented,
        onDismiss: {
          if !isUpdatingAutoStandby { pendingAutoStandby = nil }
          passwordPromptError = nil
        }
      ) {
        if let targetSeconds = pendingAutoStandby {
          SoundbarPasswordSheet(
            errorMessage: $passwordPromptError,
            isSubmitting: $isUpdatingAutoStandby,
            onCancel: {
              pendingAutoStandby = nil
              passwordPromptError = nil
              isPasswordPromptPresented = false
            },
            onSubmit: { password in
              submitAuthenticatedAutoStandby(targetSeconds, password: password)
            }
          )
        }
      }
  }

  // MARK: - Helpers

  private func requestAutoStandbyChange(to seconds: Int) {
    pendingAutoStandby = seconds
    isUpdatingAutoStandby = true
    passwordPromptError = nil
    Task { @MainActor in
      let result = await appModel.setAutoStandby(seconds)
      isUpdatingAutoStandby = false
      switch result {
      case .succeeded: pendingAutoStandby = nil
      case .authenticationRequired: isPasswordPromptPresented = true
      case .failed: pendingAutoStandby = nil
      }
    }
  }

  private func submitAuthenticatedAutoStandby(_ seconds: Int, password: String) {
    isUpdatingAutoStandby = true
    passwordPromptError = nil
    Task { @MainActor in
      let result = await appModel.setAutoStandby(seconds, password: password)
      isUpdatingAutoStandby = false
      switch result {
      case .succeeded:
        pendingAutoStandby = nil
        passwordPromptError = nil
        isPasswordPromptPresented = false
      case .authenticationRequired: passwordPromptError = L10n.Settings.autoStandbyInvalidPassword
      case .failed: passwordPromptError = L10n.Settings.autoStandbyUpdateFailed
      }
    }
  }

  private func submitPasswordChange(oldPassword: String, newPassword: String) {
    isChangingPassword = true
    changePasswordError = nil
    Task { @MainActor in
      let result = await appModel.changeSoundbarPassword(
        oldPassword: oldPassword,
        newPassword: newPassword
      )
      isChangingPassword = false
      switch result {
      case .succeeded:
        changePasswordError = nil
        isChangePasswordPresented = false
      case .authenticationRequired: changePasswordError = L10n.Settings.devicePasswordInvalidCurrent
      case .failed: changePasswordError = L10n.Settings.devicePasswordChangeFailed
      }
    }
  }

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

// MARK: - Soundbar Password Sheet

private struct SoundbarPasswordSheet: View {
  @Binding var errorMessage: String?
  @Binding var isSubmitting: Bool
  let onCancel: () -> Void
  let onSubmit: (String) -> Void

  @State private var password = ""
  @FocusState private var isPasswordFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(L10n.Settings.autoStandbyPasswordTitle).font(.headline)

      Text(L10n.Settings.autoStandbyPasswordMessage).font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      SecureField(L10n.Settings.autoStandbyPasswordPlaceholder, text: $password).textFieldStyle(
        .roundedBorder
      ).focused($isPasswordFocused).disabled(isSubmitting).onSubmit { submit() }

      if let errorMessage {
        Text(errorMessage).font(.caption).foregroundStyle(.red).fixedSize(
          horizontal: false,
          vertical: true
        )
      }

      HStack {
        if isSubmitting { ProgressView().controlSize(.small) }
        Spacer()
        Button(L10n.Settings.autoStandbyPasswordCancel) {
          password = ""
          onCancel()
        }.keyboardShortcut(.cancelAction).disabled(isSubmitting)
        Button(L10n.Settings.autoStandbyPasswordApply) { submit() }.keyboardShortcut(.defaultAction)
          .disabled(isSubmitting)
      }
    }.padding(20).frame(width: 360).onAppear { isPasswordFocused = true }
  }

  private func submit() {
    guard !isSubmitting else { return }
    onSubmit(password)
  }
}

// MARK: - Change Soundbar Password Sheet

private struct ChangeSoundbarPasswordSheet: View {
  @Binding var errorMessage: String?
  @Binding var isSubmitting: Bool
  let onCancel: () -> Void
  let onSubmit: (String, String) -> Void

  @State private var currentPassword = ""
  @State private var newPassword = ""
  @State private var confirmPassword = ""
  @FocusState private var focusedField: Field?

  private enum Field {
    case current
    case new
    case confirm
  }

  private var validationError: String? {
    guard !newPassword.isEmpty || !confirmPassword.isEmpty else { return nil }
    if newPassword.count < AmbeoAuth.minPasswordLength {
      return L10n.Settings.devicePasswordTooShort(AmbeoAuth.minPasswordLength)
    }
    if newPassword.count > AmbeoAuth.maxPasswordLength {
      return L10n.Settings.devicePasswordTooLong(AmbeoAuth.maxPasswordLength)
    }
    if !confirmPassword.isEmpty, newPassword != confirmPassword {
      return L10n.Settings.devicePasswordMismatch
    }
    return nil
  }

  private var canSubmit: Bool {
    !isSubmitting && newPassword.count >= AmbeoAuth.minPasswordLength
      && newPassword.count <= AmbeoAuth.maxPasswordLength && newPassword == confirmPassword
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(L10n.Settings.devicePasswordSheetTitle).font(.headline)

      Text(L10n.Settings.devicePasswordSheetMessage).font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      VStack(alignment: .leading, spacing: 8) {
        SecureField(L10n.Settings.devicePasswordCurrentPlaceholder, text: $currentPassword)
          .textFieldStyle(.roundedBorder).focused($focusedField, equals: .current).disabled(
            isSubmitting
          ).onSubmit { focusedField = .new }

        SecureField(L10n.Settings.devicePasswordNewPlaceholder, text: $newPassword).textFieldStyle(
          .roundedBorder
        ).focused($focusedField, equals: .new).disabled(isSubmitting).onSubmit {
          focusedField = .confirm
        }

        SecureField(L10n.Settings.devicePasswordConfirmPlaceholder, text: $confirmPassword)
          .textFieldStyle(.roundedBorder).focused($focusedField, equals: .confirm).disabled(
            isSubmitting
          ).onSubmit { submit() }
      }

      if let message = errorMessage ?? validationError {
        Text(message).font(.caption).foregroundStyle(.red).fixedSize(
          horizontal: false,
          vertical: true
        )
      }

      HStack {
        if isSubmitting { ProgressView().controlSize(.small) }
        Spacer()
        Button(L10n.Settings.autoStandbyPasswordCancel) {
          clearFields()
          onCancel()
        }.keyboardShortcut(.cancelAction).disabled(isSubmitting)
        Button(L10n.Settings.autoStandbyPasswordApply) { submit() }.keyboardShortcut(.defaultAction)
          .disabled(!canSubmit)
      }
    }.padding(20).frame(width: 380).onAppear { focusedField = .current }
  }

  private func submit() {
    guard canSubmit else { return }
    onSubmit(currentPassword, newPassword)
  }

  private func clearFields() {
    currentPassword = ""
    newPassword = ""
    confirmPassword = ""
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
