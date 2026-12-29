import AmbeoCore
import Foundation
import Testing

@testable import AmbeoCompanion

@MainActor @Suite("Auto Wake & Power Status") struct AutoWakeTests {
  @Test("PowerTarget decodes online and standby payloads") func powerTargetDecoding() throws {
    let onlineJSON = #"""
      {"value":{"type":"powerTarget","powerTarget":{"nextReason":"none","nextTarget":"none","reason":"userActivity","target":"online"}}}
      """#
    let onlineEntry = try JSONDecoder().decode(
      AmbeoEntry<AmbeoEndpoint.System.PowerTarget>.self,
      from: Data(onlineJSON.utf8)
    )
    #expect(onlineEntry.value?.target == "online")
    #expect(onlineEntry.value?.isStandby == false)

    let standbyJSON = #"""
      {"value":{"type":"powerTarget","powerTarget":{"nextReason":"none","nextTarget":"none","target":"networkStandby"}}}
      """#
    let standbyEntry = try JSONDecoder().decode(
      AmbeoEntry<AmbeoEndpoint.System.PowerTarget>.self,
      from: Data(standbyJSON.utf8)
    )
    #expect(standbyEntry.value?.target == "networkStandby")
    #expect(standbyEntry.value?.isStandby == true)

    var state = AmbeoState()
    #expect(state.isStandby == false)
    AmbeoEndpoint.System.PowerTarget().apply(try #require(standbyEntry.value), to: &state)
    #expect(state.isStandby == true)
    AmbeoEndpoint.System.PowerTarget().apply(try #require(onlineEntry.value), to: &state)
    #expect(state.isStandby == false)
  }

  @Test("powermanager:target changes are OSD eligible") func powerTargetOSDEligible() {
    #expect(
      SoundbarCommandController.isOSDEligible(
        path: AmbeoEndpoint.System.PowerTarget().path,
        currentPreset: "adaptive"
      )
    )
    #expect(
      !SoundbarCommandController.isOSDEligible(
        path: AmbeoEndpoint.Player.PlayerData().path,
        currentPreset: "adaptive"
      )
    )
  }

  @Test("PlayerData decodes direct value payload without type wrapper") func playerDataDecoding()
    throws
  {
    let json = #"""
      {"type":"value","path":"player:player/data","value":{"state":"playing","mediaRoles":{"title":"HDMI TV","mediaData":{"metaData":{"serviceID":"HDMI"}}}}}
      """#
    let entry = try JSONDecoder().decode(
      AmbeoEntry<AmbeoEndpoint.Player.PlayerData>.self,
      from: Data(json.utf8)
    )
    #expect(entry.value?.state == "playing")
    #expect(entry.value?.serviceID == "HDMI")
    #expect(entry.value?.isHDMI == true)

    let airplayJSON = #"""
      {"state":"playing","mediaRoles":{"mediaData":{"metaData":{"serviceID":"AirPlay"}}}}
      """#
    let airplayContainer = try JSONDecoder().decode(
      AmbeoValueContainer<AmbeoPlayerData>.self,
      from: Data(airplayJSON.utf8)
    )
    #expect(airplayContainer.decodedValue.serviceID == "AirPlay")
    #expect(airplayContainer.decodedValue.isHDMI == false)

    let pollItemJSON = #"""
      {"state":"transitioning","mediaRoles":{"mediaData":{"metaData":{"serviceID":"HDMI"}}}}
      """#
    let container = try JSONDecoder().decode(
      AmbeoValueContainer<AmbeoPlayerData>.self,
      from: Data(pollItemJSON.utf8)
    )
    #expect(container.decodedValue.state == "transitioning")

    var state = AmbeoState()
    AmbeoEndpoint.Player.PlayerData().apply(container.decodedValue, to: &state)
    #expect(state.playerState == "transitioning")
    #expect(state.isHDMIPlayer == true)
  }

  @Test("AutoWakeTrigger defaults to none and survives unknown values")
  func autoWakeTriggerDecoding() throws {
    func decode(_ json: String) throws -> AutoWakeTrigger {
      try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).autoWakeTrigger
    }
    #expect(try decode("{}") == .none)
    #expect(try decode(#"{"autoWakeTrigger":"audioPlayback"}"#) == .audioPlayback)
    #expect(try decode(#"{"autoWakeTrigger":"screenWake"}"#) == .screenWake)
    #expect(try decode(#"{"autoWakeTrigger":"futureTrigger"}"#) == .none)
  }

  @Test("Audio playback wake requires false->true transition and survives debounce")
  func audioPlaybackWakeDebounce() async throws {
    var wakeCount = 0
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(30),
      cooldown: 10.0,
      onWake: { wakeCount += 1 }
    )
    let ctx = AutoWakeCoordinator.Context(
      trigger: .audioPlayback,
      maxIdleTime: 300,
      isStandby: true,
      isTargetDeviceDefault: true
    )

    // Initial snapshot being true must not trigger wake
    coordinator.handleAudioRunningChange(true) { ctx }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 0)

    // Brief notification (drops back to false before debounce) must not trigger wake
    coordinator.handleAudioRunningChange(false) { ctx }
    coordinator.handleAudioRunningChange(true) { ctx }
    try await Task.sleep(for: .milliseconds(10))
    coordinator.handleAudioRunningChange(false) { ctx }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 0)

    // Sustained playback triggers wake once
    coordinator.handleAudioRunningChange(true) { ctx }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 1)
  }

  @Test(
    "Audio playback wake still fires if another write flips powerTarget to online during debounce"
  ) func audioPlaybackWakeSurvivesHalfAwakeDuringDebounce() async throws {
    @MainActor final class StateBox {
      var wakeCount = 0
      var isStandby = true
    }
    let box = StateBox()
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(40),
      cooldown: 10.0,
      onWake: { box.wakeCount += 1 }
    )
    let provider: @MainActor () -> AutoWakeCoordinator.Context = {
      AutoWakeCoordinator.Context(
        trigger: .audioPlayback,
        maxIdleTime: 300,
        isStandby: box.isStandby,
        isTargetDeviceDefault: true
      )
    }

    coordinator.handleAudioRunningChange(false, contextProvider: provider)
    coordinator.handleAudioRunningChange(true, contextProvider: provider)
    // Simulate Stealth Rewind's mute write waking powermanager:target to online mid-debounce
    try await Task.sleep(for: .milliseconds(15))
    box.isStandby = false
    try await Task.sleep(for: .milliseconds(55))
    #expect(box.wakeCount == 1)
  }

  @Test("Audio playback wake is blocked when Auto Standby is off, online, or non-default device")
  func audioPlaybackWakeGuards() async throws {
    var wakeCount = 0
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(20),
      cooldown: 10.0,
      onWake: { wakeCount += 1 }
    )

    let blockedContexts = [
      AutoWakeCoordinator.Context(
        trigger: .none,
        maxIdleTime: 300,
        isStandby: true,
        isTargetDeviceDefault: true
      ),
      AutoWakeCoordinator.Context(
        trigger: .audioPlayback,
        maxIdleTime: 0,
        isStandby: true,
        isTargetDeviceDefault: true
      ),
      AutoWakeCoordinator.Context(
        trigger: .audioPlayback,
        maxIdleTime: 300,
        isStandby: false,
        isTargetDeviceDefault: true
      ),
      AutoWakeCoordinator.Context(
        trigger: .audioPlayback,
        maxIdleTime: 300,
        isStandby: true,
        isTargetDeviceDefault: false
      ),
    ]

    for ctx in blockedContexts {
      coordinator.resetObservedRunning()
      coordinator.handleAudioRunningChange(false) { ctx }
      coordinator.handleAudioRunningChange(true) { ctx }
      try await Task.sleep(for: .milliseconds(45))
    }
    #expect(wakeCount == 0)
  }

  @Test("Screen wake fires when configured and respects cooldown") func screenWakeAndCooldown()
    async throws
  {
    var wakeCount = 0
    var currentTime = Date(timeIntervalSince1970: 1000)
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(20),
      cooldown: 15.0,
      now: { currentTime },
      onWake: { wakeCount += 1 }
    )
    let ctx = AutoWakeCoordinator.Context(
      trigger: .screenWake,
      maxIdleTime: 300,
      isStandby: true,
      isTargetDeviceDefault: true
    )

    coordinator.handleScreenWake(context: ctx)
    try await Task.sleep(for: .milliseconds(20))
    #expect(wakeCount == 1)

    // Within cooldown -> ignored
    currentTime = currentTime.addingTimeInterval(5)
    coordinator.handleScreenWake(context: ctx)
    try await Task.sleep(for: .milliseconds(20))
    #expect(wakeCount == 1)

    // After cooldown -> wakes again
    currentTime = currentTime.addingTimeInterval(20)
    coordinator.handleScreenWake(context: ctx)
    try await Task.sleep(for: .milliseconds(20))
    #expect(wakeCount == 2)
  }

  @Test("syncPlayerStateForStandby defaults to true and decodes false")
  func syncPlayerStateSettingDecoding() throws {
    let defaultSettings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(defaultSettings.syncPlayerStateForStandby == true)

    let disabledSettings = try JSONDecoder().decode(
      AppSettings.self,
      from: Data(#"{"syncPlayerStateForStandby":false}"#.utf8)
    )
    #expect(disabledSettings.syncPlayerStateForStandby == false)
  }

  @Test("Idle HDMI player stops after idle delay and cancels if audio resumes")
  func idleHDMIStopAndCancel() async throws {
    var stopCount = 0
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(20),
      idleStopDelay: .milliseconds(50),
      cooldown: 15.0,
      onWake: {},
      onStopPlayer: { stopCount += 1 }
    )
    let hdmiPlaying = AutoWakeCoordinator.Context(
      trigger: .audioPlayback,
      maxIdleTime: 300,
      isStandby: false,
      isTargetDeviceDefault: true,
      syncPlayerStateForStandby: true,
      playerState: "playing",
      isHDMIPlayer: true
    )

    // Silence -> audio resumes before idleStopDelay -> must cancel
    coordinator.handleAudioRunningChange(true) { hdmiPlaying }
    coordinator.handleAudioRunningChange(false) { hdmiPlaying }
    try await Task.sleep(for: .milliseconds(20))
    coordinator.handleAudioRunningChange(true) { hdmiPlaying }
    try await Task.sleep(for: .milliseconds(60))
    #expect(stopCount == 0)

    // Sustained silence -> stops HDMI player once
    coordinator.handleAudioRunningChange(false) { hdmiPlaying }
    try await Task.sleep(for: .milliseconds(90))
    #expect(stopCount == 1)

    // AirPlay (non-HDMI) or disabled sync must never stop
    let airplayCtx = AutoWakeCoordinator.Context(
      trigger: .audioPlayback,
      maxIdleTime: 300,
      isStandby: false,
      isTargetDeviceDefault: true,
      syncPlayerStateForStandby: true,
      playerState: "playing",
      isHDMIPlayer: false
    )
    coordinator.resetObservedRunning()
    coordinator.handleAudioRunningChange(false) { airplayCtx }
    try await Task.sleep(for: .milliseconds(80))
    #expect(stopCount == 1)

    var disabledCtx = hdmiPlaying
    disabledCtx.syncPlayerStateForStandby = false
    coordinator.resetObservedRunning()
    coordinator.handleAudioRunningChange(false) { disabledCtx }
    try await Task.sleep(for: .milliseconds(80))
    #expect(stopCount == 1)
  }

  @Test("Audio playback wakes online soundbar from stopped or HDMI transitioning when sync is on")
  func audioPlaybackWakesStoppedAndTransitioning() async throws {
    var wakeCount = 0
    var currentTime = Date(timeIntervalSince1970: 2000)
    let coordinator = AutoWakeCoordinator(
      debounceDelay: .milliseconds(20),
      idleStopDelay: .seconds(30),
      cooldown: 15.0,
      now: { currentTime },
      onWake: { wakeCount += 1 }
    )

    let stoppedCtx = AutoWakeCoordinator.Context(
      trigger: .audioPlayback,
      maxIdleTime: 300,
      isStandby: false,
      isTargetDeviceDefault: true,
      syncPlayerStateForStandby: true,
      playerState: "stopped",
      isHDMIPlayer: false
    )
    coordinator.handleAudioRunningChange(false) { stoppedCtx }
    coordinator.handleAudioRunningChange(true) { stoppedCtx }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 1)

    currentTime = currentTime.addingTimeInterval(20)
    let transitioningCtx = AutoWakeCoordinator.Context(
      trigger: .audioPlayback,
      maxIdleTime: 300,
      isStandby: false,
      isTargetDeviceDefault: true,
      syncPlayerStateForStandby: true,
      playerState: "transitioning",
      isHDMIPlayer: true
    )
    coordinator.handleAudioRunningChange(false) { transitioningCtx }
    coordinator.handleAudioRunningChange(true) { transitioningCtx }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 2)

    // With sync disabled, online stopped/transitioning should not trigger wake
    currentTime = currentTime.addingTimeInterval(20)
    var disabledStopped = stoppedCtx
    disabledStopped.syncPlayerStateForStandby = false
    coordinator.handleAudioRunningChange(false) { disabledStopped }
    coordinator.handleAudioRunningChange(true) { disabledStopped }
    try await Task.sleep(for: .milliseconds(60))
    #expect(wakeCount == 2)
  }
}
