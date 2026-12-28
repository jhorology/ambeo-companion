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
}
