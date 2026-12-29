import AmbeoCore
import Foundation
import Logging

/// Coordinates automatic soundbar wake-up from network standby based on the user's configured
/// `AutoWakeTrigger`, with debouncing for audio playback starts, cooldown between wake calls, and
/// optional HDMI player state synchronization so AMBEO's Auto Standby timer runs when Mac audio is
/// idle.
@MainActor final class AutoWakeCoordinator {
  struct Context: Sendable, Equatable {
    var trigger: AutoWakeTrigger
    var maxIdleTime: Int?
    var isStandby: Bool
    var isTargetDeviceDefault: Bool
    var syncPlayerStateForStandby: Bool = true
    var playerState: String? = nil
    var isHDMIPlayer: Bool = false
  }

  private let debounceDelay: Duration
  private let idleStopDelay: Duration
  private let cooldown: TimeInterval
  private let now: () -> Date
  private let onWake: @MainActor () async -> Void
  private let onStopPlayer: @MainActor () async -> Void

  private var pendingAudioWakeTask: Task<Void, Never>?
  private var pendingIdleStopTask: Task<Void, Never>?
  private var lastWakeAttempt: Date?
  private(set) var lastObservedRunning: Bool?

  init(
    debounceDelay: Duration = .milliseconds(600),
    idleStopDelay: Duration = .seconds(30),
    cooldown: TimeInterval = 15.0,
    now: @escaping () -> Date = Date.init,
    onWake: @escaping @MainActor () async -> Void,
    onStopPlayer: @escaping @MainActor () async -> Void = {}
  ) {
    self.debounceDelay = debounceDelay
    self.idleStopDelay = idleStopDelay
    self.cooldown = cooldown
    self.now = now
    self.onWake = onWake
    self.onStopPlayer = onStopPlayer
  }

  func resetObservedRunning() {
    cancelPending()
    lastObservedRunning = nil
  }

  func cancelPending() {
    pendingAudioWakeTask?.cancel()
    pendingAudioWakeTask = nil
    pendingIdleStopTask?.cancel()
    pendingIdleStopTask = nil
  }

  func handleAudioRunningChange(
    _ isRunning: Bool,
    contextProvider: @escaping @MainActor () -> Context
  ) {
    let previous = lastObservedRunning
    lastObservedRunning = isRunning

    if previous != isRunning {
      let ctx = contextProvider()
      Logger.audio.info(
        "Target audio running: \(isRunning) (standby=\(ctx.isStandby), player=\(ctx.playerState ?? "unknown"), trigger=\(ctx.trigger.rawValue), targetActive=\(ctx.isTargetDeviceDefault), maxIdle=\(ctx.maxIdleTime.map(String.init) ?? "nil"))"
      )
    }

    guard isRunning else {
      pendingAudioWakeTask?.cancel()
      pendingAudioWakeTask = nil
      scheduleIdleStopIfNeeded(contextProvider: contextProvider)
      return
    }

    // Audio started: cancel any pending idle stop immediately.
    pendingIdleStopTask?.cancel()
    pendingIdleStopTask = nil

    // Only react to an idle -> active transition; ignore the initial snapshot when subscribing.
    guard previous == false else { return }

    let context = contextProvider()
    guard shouldAttemptWake(for: .audioPlayback, context: context, requireInactive: true) else {
      return
    }

    pendingAudioWakeTask?.cancel()
    let delay = debounceDelay
    pendingAudioWakeTask = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.pendingAudioWakeTask = nil
      let latest = contextProvider()
      // Do not re-require `isStandby` / inactive player here: another write during the debounce
      // window (e.g. Stealth Rewind muting the soundbar) flips `powermanager:target` to `online`
      // without activating `ui:/inputs/hdmiTv`, leaving HDMI audio stopped unless wakeUp still runs.
      guard self.lastObservedRunning == true,
        self.shouldAttemptWake(for: .audioPlayback, context: latest, requireInactive: false)
      else { return }
      self.recordWakeAttempt()
      Logger.lifecycle.info("Auto Wake: triggering soundbar wake on audio playback start.")
      await self.onWake()
    }
  }

  /// Re-evaluates whether the idle-stop timer should be scheduled or cancelled after soundbar
  /// state or settings change (e.g. AirPlay ending and AMBEO falling back to HDMI `playing`).
  func evaluateIdleStop(contextProvider: @escaping @MainActor () -> Context) {
    guard lastObservedRunning == false else {
      pendingIdleStopTask?.cancel()
      pendingIdleStopTask = nil
      return
    }
    scheduleIdleStopIfNeeded(contextProvider: contextProvider)
  }

  func handleScreenWake(context: Context) {
    guard shouldAttemptWake(for: .screenWake, context: context, requireInactive: true) else {
      return
    }
    recordWakeAttempt()
    Logger.lifecycle.info("Auto Wake: triggering soundbar wake on screen wake.")
    Task { [weak self] in await self?.onWake() }
  }

  private func scheduleIdleStopIfNeeded(contextProvider: @escaping @MainActor () -> Context) {
    let context = contextProvider()
    guard shouldStopHDMIPlayer(context: context) else {
      pendingIdleStopTask?.cancel()
      pendingIdleStopTask = nil
      return
    }
    guard pendingIdleStopTask == nil else { return }

    let delay = idleStopDelay
    pendingIdleStopTask = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.pendingIdleStopTask = nil
      let latest = contextProvider()
      guard self.lastObservedRunning == false, self.shouldStopHDMIPlayer(context: latest) else {
        return
      }
      Logger.lifecycle.info(
        "Auto Standby sync: Mac audio idle for \(delay); stopping AMBEO HDMI player."
      )
      await self.onStopPlayer()
    }
  }

  private func shouldStopHDMIPlayer(context: Context) -> Bool {
    guard context.trigger == .audioPlayback else { return false }
    guard context.syncPlayerStateForStandby else { return false }
    guard let idle = context.maxIdleTime, idle > 0 else { return false }
    guard !context.isStandby else { return false }
    guard context.isTargetDeviceDefault else { return false }
    guard context.isHDMIPlayer else { return false }
    return context.playerState == "playing"
  }

  private func needsWake(for expectedTrigger: AutoWakeTrigger, context: Context) -> Bool {
    if context.isStandby { return true }
    guard expectedTrigger == .audioPlayback, context.syncPlayerStateForStandby else { return false }
    if context.playerState == "stopped" { return true }
    if context.playerState == "transitioning", context.isHDMIPlayer { return true }
    return false
  }

  private func shouldAttemptWake(
    for expectedTrigger: AutoWakeTrigger,
    context: Context,
    requireInactive: Bool
  ) -> Bool {
    guard context.trigger == expectedTrigger else { return false }
    // Auto Wake is only active when Auto Standby is enabled (non-zero).
    guard let idle = context.maxIdleTime, idle > 0 else { return false }
    if requireInactive {
      guard needsWake(for: expectedTrigger, context: context) else { return false }
    }
    guard context.isTargetDeviceDefault else { return false }
    if let lastWakeAttempt, now().timeIntervalSince(lastWakeAttempt) < cooldown { return false }
    return true
  }

  private func recordWakeAttempt() { lastWakeAttempt = now() }
}
