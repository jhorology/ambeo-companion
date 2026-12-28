import AmbeoCore
import Foundation
import Logging

/// Coordinates automatic soundbar wake-up from network standby based on the user's configured
/// `AutoWakeTrigger`, with debouncing for audio playback starts and a cooldown between wake calls.
@MainActor final class AutoWakeCoordinator {
  struct Context: Sendable, Equatable {
    var trigger: AutoWakeTrigger
    var maxIdleTime: Int?
    var isStandby: Bool
    var isTargetDeviceDefault: Bool
  }

  private let debounceDelay: Duration
  private let cooldown: TimeInterval
  private let now: () -> Date
  private let onWake: @MainActor () async -> Void

  private var pendingAudioWakeTask: Task<Void, Never>?
  private var lastWakeAttempt: Date?
  private(set) var lastObservedRunning: Bool?

  init(
    debounceDelay: Duration = .milliseconds(600),
    cooldown: TimeInterval = 15.0,
    now: @escaping () -> Date = Date.init,
    onWake: @escaping @MainActor () async -> Void
  ) {
    self.debounceDelay = debounceDelay
    self.cooldown = cooldown
    self.now = now
    self.onWake = onWake
  }

  func resetObservedRunning() {
    pendingAudioWakeTask?.cancel()
    pendingAudioWakeTask = nil
    lastObservedRunning = nil
  }

  func cancelPending() {
    pendingAudioWakeTask?.cancel()
    pendingAudioWakeTask = nil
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
        "Target audio running: \(isRunning) (standby=\(ctx.isStandby), trigger=\(ctx.trigger.rawValue), targetActive=\(ctx.isTargetDeviceDefault), maxIdle=\(ctx.maxIdleTime.map(String.init) ?? "nil"))"
      )
    }

    guard isRunning else {
      cancelPending()
      return
    }

    // Only react to an idle -> active transition; ignore the initial snapshot when subscribing.
    guard previous == false else { return }

    let context = contextProvider()
    guard shouldAttemptWake(for: .audioPlayback, context: context, requireStandby: true) else {
      return
    }

    pendingAudioWakeTask?.cancel()
    let delay = debounceDelay
    pendingAudioWakeTask = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.pendingAudioWakeTask = nil
      let latest = contextProvider()
      // Do not re-require `isStandby` here: another write during the debounce window (e.g.
      // Stealth Rewind muting the soundbar) flips `powermanager:target` to `online` without
      // activating `ui:/inputs/hdmiTv`, leaving HDMI audio stopped unless wakeUp still runs.
      guard self.lastObservedRunning == true,
        self.shouldAttemptWake(for: .audioPlayback, context: latest, requireStandby: false)
      else { return }
      self.recordWakeAttempt()
      Logger.lifecycle.info("Auto Wake: triggering soundbar wake on audio playback start.")
      await self.onWake()
    }
  }

  func handleScreenWake(context: Context) {
    guard shouldAttemptWake(for: .screenWake, context: context, requireStandby: true) else {
      return
    }
    recordWakeAttempt()
    Logger.lifecycle.info("Auto Wake: triggering soundbar wake on screen wake.")
    Task { [weak self] in await self?.onWake() }
  }

  private func shouldAttemptWake(
    for expectedTrigger: AutoWakeTrigger,
    context: Context,
    requireStandby: Bool
  ) -> Bool {
    guard context.trigger == expectedTrigger else { return false }
    // Auto Wake is only active when Auto Standby is enabled (non-zero).
    guard let idle = context.maxIdleTime, idle > 0 else { return false }
    if requireStandby { guard context.isStandby else { return false } }
    guard context.isTargetDeviceDefault else { return false }
    if let lastWakeAttempt, now().timeIntervalSince(lastWakeAttempt) < cooldown { return false }
    return true
  }

  private func recordWakeAttempt() { lastWakeAttempt = now() }
}
