import KeyboardShortcuts
import SwiftUI

struct ShortcutsSettingsView: View {
  @Environment(AppModel.self) private var appModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    @Bindable var model = appModel

    VStack(spacing: 0) {
      Form {
        // --- Section 1: Volume & Media Keys ---
        Section {
          LabeledDescription(
            title: L10n.Shortcuts.mediaKeyTitle,
            subtitle: L10n.Shortcuts.mediaKeySubtitle
          ) {
            Toggle("", isOn: $model.settings.mediaKeyEnabled).labelsHidden().toggleStyle(.switch)
          }

          if !model.settings.mediaKeyEnabled {
            LabeledDescription(
              title: L10n.Shortcuts.volumeUpTitle,
              subtitle: L10n.Shortcuts.volumeUpSubtitle
            ) { KeyboardShortcuts.Recorder(for: .volumeUp) }

            LabeledDescription(
              title: L10n.Shortcuts.volumeDownTitle,
              subtitle: L10n.Shortcuts.volumeDownSubtitle
            ) { KeyboardShortcuts.Recorder(for: .volumeDown) }

            LabeledDescription(
              title: L10n.Shortcuts.muteTitle,
              subtitle: L10n.Shortcuts.muteSubtitle
            ) { KeyboardShortcuts.Recorder(for: .toggleMute) }
          }
        } header: {
          Text(L10n.Shortcuts.volumeHeader)
        }

        // --- Section 2: Soundbar & Audio ---
        Section {
          LabeledDescription(
            title: L10n.Shortcuts.wakeUpTitle,
            subtitle: L10n.Shortcuts.wakeUpSubtitle
          ) { KeyboardShortcuts.Recorder(for: .wakeUpSoundbar) }

          LabeledDescription(
            title: L10n.Shortcuts.ambeoModeTitle,
            subtitle: L10n.Shortcuts.ambeoModeSubtitle
          ) { KeyboardShortcuts.Recorder(for: .toggleAmbeoMode) }

          LabeledDescription(
            title: L10n.Shortcuts.ambeoLevelTitle,
            subtitle: L10n.Shortcuts.ambeoLevelSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cycleAmbeoLevel) }

          LabeledDescription(
            title: L10n.Shortcuts.presetTitle,
            subtitle: L10n.Shortcuts.presetSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cyclePreset) }

          LabeledDescription(
            title: L10n.Shortcuts.nightModeTitle,
            subtitle: L10n.Shortcuts.nightModeSubtitle
          ) { KeyboardShortcuts.Recorder(for: .toggleNightMode) }

          LabeledDescription(
            title: L10n.Shortcuts.voiceEnhancementTitle,
            subtitle: L10n.Shortcuts.voiceEnhancementSubtitle
          ) { KeyboardShortcuts.Recorder(for: .toggleVoiceEnhancement) }
        } header: {
          Text(L10n.Shortcuts.soundbarHeader)
        }

        // --- Section 3: LED Brightness ---
        Section {
          LabeledDescription(
            title: L10n.Shortcuts.allLedsTitle,
            subtitle: L10n.Shortcuts.allLedsSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cycleAllLedsBrightness) }

          LabeledDescription(
            title: L10n.Shortcuts.ledBarTitle,
            subtitle: L10n.Shortcuts.ledBarSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cycleLedBarBrightness) }

          LabeledDescription(
            title: L10n.Shortcuts.ambeoLogoTitle,
            subtitle: L10n.Shortcuts.ambeoLogoSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cycleAmbeoLogoBrightness) }

          LabeledDescription(
            title: L10n.Shortcuts.codecLedTitle,
            subtitle: L10n.Shortcuts.codecLedSubtitle
          ) { KeyboardShortcuts.Recorder(for: .cycleCodecLedBrightness) }
        } header: {
          Text(L10n.Shortcuts.ledHeader)
        }
      }.formStyle(.grouped)

      Divider()

      HStack {
        Spacer()
        Button(L10n.Shortcuts.done) { dismiss() }.keyboardShortcut(.defaultAction)
      }.padding(.horizontal, 20).padding(.vertical, 12)
    }.frame(width: 450, height: 480)
  }
}
