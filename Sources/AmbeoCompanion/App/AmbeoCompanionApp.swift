import AmbeoCore
import Logging
import SwiftUI

@main struct AmbeoCompanionApp: App {
  @NSApplicationDelegateAdaptor(CompanionAppDelegate.self) private var delegate
  @State private var appModel: AppModel
  @State private var didOfferDeviceSetup = false
  @State private var didOfferPermissionSetup = false
  @State private var didOfferLocalNetworkHint = false
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openURL) private var openURL

  init() {
    LogManager.setup(bid: Bundle.id)
    Logger.lifecycle.debug("Start with Bundle ID: \(Bundle.id)")
    _appModel = State(initialValue: AppModel())
  }

  private func openPermissionWindow() {
    NSApp.setActivationPolicy(.regular)
    openWindow(id: "permissions-window")
    DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
  }

  private func openSettingsWindow() {
    NSApp.setActivationPolicy(.regular)
    openWindow(id: "settings-window")
    DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
  }

  private static let managedWindowIDs = ["settings-window", "permissions-window"]

  private static func isManagedWindow(_ window: NSWindow) -> Bool {
    guard let id = window.identifier?.rawValue else { return false }
    return managedWindowIDs.contains(where: { id.hasPrefix($0) })
  }

  /// Returns to `.accessory` (no Dock icon / Cmd+Tab entry) once no managed window remains.
  /// While `willClose` / `onDisappear` fire, the closing window still reports `isVisible == true`,
  /// so the closing window is excluded and the check is deferred to the next run loop turn.
  private func revertToAccessory(closing: NSWindow? = nil) {
    DispatchQueue.main.async {
      guard
        !NSApp.windows.contains(where: {
          $0 !== closing && $0.isVisible && Self.isManagedWindow($0)
        })
      else { return }
      guard NSApp.activationPolicy() != .accessory else { return }
      let success = NSApp.setActivationPolicy(.accessory)
      Logger.lifecycle.debug("Reverted activation policy to .accessory: \(success)")
    }
  }

  private static let windowWillClose = NotificationCenter.default.publisher(
    for: NSWindow.willCloseNotification
  )

  private func handleWillClose(_ notif: Notification) {
    guard let win = notif.object as? NSWindow, Self.isManagedWindow(win) else { return }
    revertToAccessory(closing: win)
  }

  private static func presetIcon(_ preset: String) -> String {
    switch preset {
    case "adaptive": return "wand.and.stars"
    case "music": return "music.note"
    case "movie": return "film"
    case "news": return "newspaper"
    case "sports": return "sportscourt"
    default: return "slider.horizontal.3"  // neutral
    }
  }

  private static func ambeoLevelIcon(_ level: String) -> String {
    switch level {
    case "light": return "speaker.wave.1"
    case "boost": return "speaker.wave.3"
    default: return "speaker.wave.2"  // standard
    }
  }

  var body: some Scene {
    MenuBarExtra(L10n.App.menuBarTitle, systemImage: "waveform.circle.fill") {
      VStack {
        if let state = appModel.soundbarState {
          Section(L10n.Menu.preset) {
            Picker(
              L10n.Menu.preset,
              selection: Binding(
                get: { state.preset.lowercased() },
                set: { preset in Task { await appModel.setPreset(preset) } }
              )
            ) {
              ForEach(AmbeoEndpoint.Audio.Preset.allPresets, id: \.self) { preset in
                Label(L10n.Soundbar.presetName(preset), systemImage: Self.presetIcon(preset)).tag(
                  preset
                )
              }
            }.pickerStyle(.inline).labelsHidden()
          }

          Section(L10n.Menu.ambeoSection(preset: L10n.Soundbar.presetName(state.preset))) {
            Toggle(
              isOn: Binding(
                get: { state.isAmbeoMode },
                set: { _ in Task { await appModel.toggleAmbeoMode() } }
              )
            ) { Label(L10n.Menu.ambeoMode, systemImage: "waveform") }

            Picker(
              L10n.Menu.ambeoLevel,
              selection: Binding(
                get: { state.ambeoLevel.lowercased() },
                set: { level in Task { await appModel.setAmbeoLevel(level) } }
              )
            ) {
              ForEach(AmbeoEndpoint.Audio.AmbeoLevel.allLevels, id: \.self) { level in
                Label(L10n.Soundbar.ambeoLevelName(level), systemImage: Self.ambeoLevelIcon(level))
                  .tag(level)
              }
            }.pickerStyle(.inline).labelsHidden().disabled(!state.isAmbeoMode)
          }

          Section {
            Toggle(
              isOn: Binding(
                get: { state.isNightMode },
                set: { _ in Task { await appModel.toggleNightMode() } }
              )
            ) { Label(L10n.Menu.nightMode, systemImage: "moon.fill") }

            Toggle(
              isOn: Binding(
                get: { state.isVoiceEnhancement },
                set: { _ in Task { await appModel.toggleVoiceEnhancement() } }
              )
            ) { Label(L10n.Menu.voiceEnhancement, systemImage: "waveform.and.person.filled") }
          }

          Divider()
        }

        Button(L10n.Menu.smartControl, systemImage: "network") {
          if let device = appModel.networkDevices.first(where: {
            $0.uuid == appModel.settings.ambeoUid
          }), let url = URL(string: "http://\(device.ip)") {
            openURL(url)
          }
        }.disabled(
          appModel.settings.ambeoUid.isEmpty
            || !appModel.networkDevices.contains(where: { $0.uuid == appModel.settings.ambeoUid })
        )

        Button(L10n.Menu.wakeUpSoundbar, systemImage: "bolt.fill") {
          Task { await appModel.wakeUpSoundbar() }
        }.disabled(appModel.ambeoClient == nil)

        // Discovery is silent when macOS blocks local-network access (the browser reports no
        // results and every LAN request fails as "offline"), so name the cause in the menu.
        if appModel.localNetworkStatus == .nothingFound {
          Button(L10n.Menu.openLocalNetworkSettings, systemImage: "exclamationmark.triangle") {
            MediaKeyPermission.openPrivacyPane(anchor: "Privacy_LocalNetwork")
          }
        }

        Button(L10n.Menu.permissions, systemImage: "lock.shield") { openPermissionWindow() }

        Button(L10n.Menu.settings, systemImage: "gearshape") { openSettingsWindow() }
          .keyboardShortcut(",", modifiers: .command)

        Divider()

        Button(L10n.Menu.quit, systemImage: "xmark.rectangle") {
          NSApplication.shared.terminate(nil)
        }.keyboardShortcut("q")
      }
    }.menuBarExtraStyle(.menu)
      // Offer once per launch. The Music.app Automation status flips with Music.app launching and
      // quitting, so re-arming on every change would reopen the window each time Music.app starts.
      .onChange(of: appModel.needsPermissionOnboarding, initial: true) { _, needed in
        guard needed, !didOfferPermissionSetup else { return }
        didOfferPermissionSetup = true
        openPermissionWindow()
      }.onChange(of: appModel.localNetworkStatus, initial: true) { _, status in
        // Discovery went silent past the grace window. The usual cause is the Local Network
        // permission, which shows no prompt for an accessory (LSUIElement) app, so open the
        // window that explains it and links to the pane. Once per launch.
        guard status == .nothingFound, !didOfferLocalNetworkHint else { return }
        didOfferLocalNetworkHint = true
        Logger.network.warning(
          "mDNS discovery produced no soundbar after the grace window; opening the Permissions window (Local Network is the usual cause)."
        )
        openPermissionWindow()
      }.onChange(of: appModel.networkDevices) { _, devices in
        guard appModel.settings.ambeoUid.isEmpty, !devices.isEmpty, !didOfferDeviceSetup else {
          return
        }
        didOfferDeviceSetup = true
        openSettingsWindow()
      }

    Window(L10n.App.settingsWindowTitle, id: "settings-window") {
      SettingsView().environment(appModel).onReceive(Self.windowWillClose, perform: handleWillClose)
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 450, height: 500)

    Window(L10n.App.permissionsWindowTitle, id: "permissions-window") {
      PermissionOnboardingView().environment(appModel).onReceive(
        Self.windowWillClose,
        perform: handleWillClose
      )
    }.windowResizability(.contentSize)
  }
}
