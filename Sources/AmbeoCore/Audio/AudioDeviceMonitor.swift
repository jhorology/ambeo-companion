import CoreAudio
import Foundation
import Logging
import Observation

public struct AudioDevice: Sendable, Identifiable, Hashable {
  public let id: AudioDeviceID
  public let uid: String
  public let name: String
  public var transportType: UInt32 = kAudioDeviceTransportTypeUnknown
}

public enum AudioDeviceSelection {
  /// Prefer the exact UID. Some display outputs acquire an eight-digit hex suffix when
  /// CoreAudio re-creates them. Recover only this observed UUID form, on HDMI/DisplayPort,
  /// and only when it identifies a single output. Other drivers' UIDs remain opaque.
  public static func resolve(uid: String, in devices: [AudioDevice]) -> AudioDevice? {
    guard !uid.isEmpty else { return nil }
    if let exact = devices.first(where: { $0.uid == uid }) { return exact }
    guard let identity = displayIdentity(uid) else { return nil }
    let matches = devices.filter {
      ($0.transportType == kAudioDeviceTransportTypeHDMI
        || $0.transportType == kAudioDeviceTransportTypeDisplayPort)
        && displayIdentity($0.uid) == identity
    }
    return matches.count == 1 ? matches.first : nil
  }

  private static func displayIdentity(_ uid: String) -> UUID? {
    let parts = uid.split(separator: "_", omittingEmptySubsequences: false)
    guard parts.count == 1 || parts.count == 2 else { return nil }
    if parts.count == 2 {
      guard parts[1].utf8.count == 8,
        parts[1].utf8.allSatisfy({
          (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        })
      else { return nil }
    }
    return UUID(uuidString: String(parts[0]))
  }
}

public struct AudioPhysicalFormat: Sendable, Identifiable, Hashable, Codable {
  public var id: String { displayName }
  public let channels: UInt32
  public let bitDepth: UInt32
  public let sampleRate: Double
  public let formatID: UInt32

  public init(
    channels: UInt32,
    bitDepth: UInt32,
    sampleRate: Double,
    formatID: UInt32 = kAudioFormatLinearPCM
  ) {
    self.channels = channels
    self.bitDepth = bitDepth
    self.sampleRate = sampleRate
    self.formatID = formatID
  }

  enum CodingKeys: String, CodingKey { case channels, bitDepth, sampleRate, formatID }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.channels = try container.decode(UInt32.self, forKey: .channels)
    self.bitDepth = try container.decode(UInt32.self, forKey: .bitDepth)
    self.sampleRate = try container.decode(Double.self, forKey: .sampleRate)
    self.formatID =
      try container.decodeIfPresent(UInt32.self, forKey: .formatID) ?? kAudioFormatLinearPCM
  }

  public var fourCCString: String {
    let bytes: [UInt8] = [
      UInt8((formatID >> 24) & 0xFF), UInt8((formatID >> 16) & 0xFF), UInt8((formatID >> 8) & 0xFF),
      UInt8(formatID & 0xFF),
    ]
    return bytes.map { b in
      (b >= 32 && b <= 126) ? String(UnicodeScalar(b)) : String(format: "\\x%02x", b)
    }.joined()
  }

  public var displayName: String {
    let hz = sampleRate / 1000.0
    let hzString =
      hz.truncatingRemainder(dividingBy: 1) == 0
      ? String(format: "%.0f", hz) : String(format: "%.1f", hz)
    if formatID == kAudioFormatLinearPCM {
      return "\(channels)ch \(bitDepth)-bit \(hzString)kHz"
    } else {
      return "\(channels)ch \(bitDepth)-bit \(hzString)kHz ['\(fourCCString)']"
    }
  }

  public var distanceFrom48kHz: Double { abs(sampleRate - 48000.0) }

  public var isAtmosOrMultichannel: Bool {
    channels > 2 || EncodedAudioFormatID.isEncodedSurround(formatID: formatID)
  }
}

private enum EncodedAudioFormatID {
  // Apple / CoreAudio 内部ビットストリーム識別子 (HDMI / eARC で実測・ネゴシエーションされる識別子)
  // 1_667_443_507 (実機ログで実測: 2ch 16-bit 192kHz ['cc+3'])
  static let dolbyEAC3CCPlus3 = fourCC("cc+3")
  static let dolbyEAC3CDPlus3 = fourCC("cd+3")  // 1_667_509_043
  static let enhancedAC3Internal = fourCC("cec3")  // 1_667_588_915
  static let dolbyMATInternalA = fourCC("mtat")
  static let dolbyMATInternalB = fourCC("mtbt")
  static let dolbyMATInternalC = fourCC("mtct")  // 1_836_344_180 (Dolby MAT)
  static let dolbyMATPlusInternalB = fourCC("mtb+")
  static let dolbyMATPlusInternalC = fourCC("mtc+")  // 1_836_344_107 (Dolby MAT + Atmos)

  // Apple 公式オーディオトラック / CoreAudio 標準定義
  static let enhancedAC3 = fourCC("ec-3")  // kAudioFormatEnhancedAC3
  static let enhancedAC3JOC = fourCC("ec+3")  // Enhanced AC-3 with JOC (Dolby Atmos)
  static let dolbyDigital = fourCC("ac-3")  // kAudioFormatAC3
  static let dolbyDigital60958 = fourCC("cac3")  // kAudioFormat60958AC3

  // 一般的な FourCC 定義
  static let dolbyMATStandard = fourCC("mat$")
  static let dolbyMATPlusStandard = fourCC("mat+")
  static let trueHD = fourCC("cmlp")
  static let legacyCEA3 = fourCC("cea3")

  static func isEncodedSurround(formatID: UInt32) -> Bool {
    switch formatID {
    case dolbyEAC3CCPlus3, dolbyEAC3CDPlus3, enhancedAC3Internal, dolbyMATInternalA,
      dolbyMATInternalB, dolbyMATInternalC, dolbyMATPlusInternalB, dolbyMATPlusInternalC,
      enhancedAC3, enhancedAC3JOC, dolbyDigital, dolbyDigital60958, dolbyMATStandard,
      dolbyMATPlusStandard, trueHD, legacyCEA3:
      return true
    default: return false
    }
  }

  private static func fourCC(_ code: String) -> UInt32 {
    code.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
  }
}

// extension Notification.Name {
//   static let audioDeviceChanged = Notification.Name(
//     "io.github.jhorology.AmbeoCompanion.audioDeviceChanged"
//   )
// }

public final class AudioDeviceMonitor: Sendable {
  public static let shared = AudioDeviceMonitor()
  /// Serial queue for removing CoreAudio property listeners outside `Task.cancel()`.
  private static let listenerTeardownQueue = DispatchQueue(
    label: "AudioDeviceMonitor.listenerTeardown"
  )

  private init() {}

  public var defaultDeviceStream: AsyncStream<AudioDevice?> {
    AsyncStream { continuation in
      class StreamContext: @unchecked Sendable {
        weak var monitor: AudioDeviceMonitor?
        let continuation: AsyncStream<AudioDevice?>.Continuation

        init(monitor: AudioDeviceMonitor, continuation: AsyncStream<AudioDevice?>.Continuation) {
          self.monitor = monitor
          self.continuation = continuation
        }
      }

      let context = StreamContext(monitor: self, continuation: continuation)
      let bridge = Unmanaged.passRetained(context).toOpaque()

      // --- Sendableエラー対策 ---
      nonisolated(unsafe) let safeBridge = bridge

      let listener: AudioObjectPropertyListenerProc = { _, _, _, refcon in
        guard let refcon = refcon else { return noErr }
        let ctx = Unmanaged<StreamContext>.fromOpaque(refcon).takeUnretainedValue()
        ctx.continuation.yield(ctx.monitor?.currentDefaultDevice)
        return noErr
      }

      let address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )

      var mutableAddress = address
      AudioObjectAddPropertyListener(
        AudioObjectID(kAudioObjectSystemObject),
        &mutableAddress,
        listener,
        safeBridge  // safeBridgeを使用
      )

      continuation.yield(currentDefaultDevice)

      continuation.onTermination = { @Sendable _ in
        // Termination runs inside Task.cancel() while the task's status lock is held.
        // RemovePropertyListener waits for an in-flight listener, whose yield needs that
        // same lock, so removing here deadlocks. Remove off the cancelling thread instead.
        Self.listenerTeardownQueue.async {
          var addr = address
          AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            listener,
            safeBridge  // safeBridgeを使用
          )
          Unmanaged<StreamContext>.fromOpaque(safeBridge).release()
        }
      }
    }
  }

  /// Emits the current output-device list, then again whenever CoreAudio's device list changes.
  public var outputDevicesStream: AsyncStream<[AudioDevice]> {
    AsyncStream { continuation in
      class StreamContext: @unchecked Sendable {
        weak var monitor: AudioDeviceMonitor?
        let continuation: AsyncStream<[AudioDevice]>.Continuation

        init(monitor: AudioDeviceMonitor, continuation: AsyncStream<[AudioDevice]>.Continuation) {
          self.monitor = monitor
          self.continuation = continuation
        }
      }

      let context = StreamContext(monitor: self, continuation: continuation)
      let bridge = Unmanaged.passRetained(context).toOpaque()
      nonisolated(unsafe) let safeBridge = bridge

      let listener: AudioObjectPropertyListenerProc = { _, _, _, refcon in
        guard let refcon else { return noErr }
        let ctx = Unmanaged<StreamContext>.fromOpaque(refcon).takeUnretainedValue()
        ctx.continuation.yield(ctx.monitor?.allOutputDevices ?? [])
        return noErr
      }

      let address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )

      var mutableAddress = address
      AudioObjectAddPropertyListener(
        AudioObjectID(kAudioObjectSystemObject),
        &mutableAddress,
        listener,
        safeBridge
      )

      continuation.yield(allOutputDevices)

      continuation.onTermination = { @Sendable _ in
        // Termination runs inside Task.cancel() while the task's status lock is held.
        // RemovePropertyListener waits for an in-flight listener, whose yield needs that
        // same lock, so removing here deadlocks. Remove off the cancelling thread instead.
        Self.listenerTeardownQueue.async {
          var addr = address
          AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            listener,
            safeBridge
          )
          Unmanaged<StreamContext>.fromOpaque(safeBridge).release()
        }
      }
    }
  }

  public var allOutputDevices: [AudioDevice] {
    let deviceIDs = systemProperty(
      selector: kAudioHardwarePropertyDevices,
      type: AudioDeviceID.self
    )
    return deviceIDs.compactMap { id in
      if !hasOutput(for: id) { return nil }
      guard let uid = uid(for: id) else { return nil }
      return AudioDevice(
        id: id,
        uid: uid,
        name: name(for: id) ?? "Unknown",
        transportType: transportType(for: id)
      )
    }
  }

  public var currentDefaultDevice: AudioDevice? {
    let ids = systemProperty(
      selector: kAudioHardwarePropertyDefaultOutputDevice,
      type: AudioDeviceID.self
    )
    guard let id = ids.first, id != kAudioObjectUnknown else { return nil }
    guard let uid = uid(for: id) else { return nil }
    return AudioDevice(
      id: id,
      uid: uid,
      name: name(for: id) ?? "Unknown",
      transportType: transportType(for: id)
    )
  }

  public func audioDevice(withUid uid: String) -> AudioDevice? {
    allOutputDevices.first { $0.uid == uid }
  }

  public func checkHogged(for id: AudioDeviceID) -> Bool {
    let isHogged =
      property(for: id, selector: kAudioDevicePropertyHogMode, type: pid_t.self).first ?? -1 != -1
    return isHogged
  }

  public func supportedFormats(for id: AudioDeviceID) -> [AudioPhysicalFormat] {
    let streamIds = property(
      for: id,
      selector: kAudioDevicePropertyStreams,
      scope: kAudioDevicePropertyScopeOutput,
      type: AudioStreamID.self
    )
    guard let streamId = streamIds.first else { return [] }

    let ranges = property(
      for: streamId,
      selector: kAudioStreamPropertyAvailablePhysicalFormats,
      type: AudioStreamRangedDescription.self
    )

    let formats = ranges.compactMap { range -> AudioPhysicalFormat? in
      let asbd = range.mFormat

      // exclude non LPCM format
      guard asbd.mFormatID == kAudioFormatLinearPCM else { return nil }

      return AudioPhysicalFormat(
        channels: asbd.mChannelsPerFrame,
        bitDepth: asbd.mBitsPerChannel,
        sampleRate: asbd.mSampleRate,
        formatID: asbd.mFormatID
      )
    }

    // sort order by sampleRate, channnels, bitDepth
    return Array(Set(formats)).sorted {
      if $0.sampleRate != $1.sampleRate { return $0.sampleRate < $1.sampleRate }
      if $0.channels != $1.channels { return $0.channels < $1.channels }
      return $0.bitDepth < $1.bitDepth
    }
  }

  public func currentPhysicalFormat(for id: AudioDeviceID) -> AudioPhysicalFormat? {
    let streamIds = property(
      for: id,
      selector: kAudioDevicePropertyStreams,
      scope: kAudioDevicePropertyScopeOutput,
      type: AudioStreamID.self
    )
    guard let streamId = streamIds.first else { return nil }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioStreamPropertyPhysicalFormat,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var asbd = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    let getStatus = AudioObjectGetPropertyData(streamId, &address, 0, nil, &size, &asbd)
    guard getStatus == noErr else { return nil }

    return AudioPhysicalFormat(
      channels: asbd.mChannelsPerFrame,
      bitDepth: asbd.mBitsPerChannel,
      sampleRate: asbd.mSampleRate,
      formatID: asbd.mFormatID
    )
  }

  /// The output stream that `formatStream(for:)` observes. It changes when the device is re-created
  /// (e.g. unplugged and reconnected), even if the device ID stays the same.
  public func outputStreamID(for id: AudioDeviceID) -> AudioStreamID? {
    property(
      for: id,
      selector: kAudioDevicePropertyStreams,
      scope: kAudioDevicePropertyScopeOutput,
      type: AudioStreamID.self
    ).first
  }

  public func formatStream(for id: AudioDeviceID) -> AsyncStream<AudioPhysicalFormat?> {
    AsyncStream { continuation in
      let streamIds = self.property(
        for: id,
        selector: kAudioDevicePropertyStreams,
        scope: kAudioDevicePropertyScopeOutput,
        type: AudioStreamID.self
      )
      guard let streamId = streamIds.first else {
        continuation.yield(nil)
        continuation.finish()
        return
      }

      final class StreamContext: @unchecked Sendable {
        weak var monitor: AudioDeviceMonitor?
        let deviceId: AudioDeviceID
        let continuation: AsyncStream<AudioPhysicalFormat?>.Continuation

        init(
          monitor: AudioDeviceMonitor,
          deviceId: AudioDeviceID,
          continuation: AsyncStream<AudioPhysicalFormat?>.Continuation
        ) {
          self.monitor = monitor
          self.deviceId = deviceId
          self.continuation = continuation
        }
      }

      let context = StreamContext(monitor: self, deviceId: id, continuation: continuation)
      let bridge = Unmanaged.passRetained(context).toOpaque()
      nonisolated(unsafe) let safeBridge = bridge

      let listener: AudioObjectPropertyListenerProc = { _, _, _, refcon in
        guard let refcon else { return noErr }
        let ctx = Unmanaged<StreamContext>.fromOpaque(refcon).takeUnretainedValue()
        let format = ctx.monitor?.currentPhysicalFormat(for: ctx.deviceId)
        ctx.continuation.yield(format)
        return noErr
      }

      let address = AudioObjectPropertyAddress(
        mSelector: kAudioStreamPropertyPhysicalFormat,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )

      var mutableAddress = address
      AudioObjectAddPropertyListener(streamId, &mutableAddress, listener, safeBridge)

      continuation.yield(self.currentPhysicalFormat(for: id))

      continuation.onTermination = { @Sendable _ in
        // Termination runs inside Task.cancel() while the task's status lock is held.
        // RemovePropertyListener waits for an in-flight listener, whose yield needs that
        // same lock, so removing here deadlocks. Remove off the cancelling thread instead.
        Self.listenerTeardownQueue.async {
          var addr = address
          AudioObjectRemovePropertyListener(streamId, &addr, listener, safeBridge)
          Unmanaged<StreamContext>.fromOpaque(safeBridge).release()
        }
      }
    }
  }

  public func isRunning(for id: AudioDeviceID) -> Bool {
    (property(for: id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere, type: UInt32.self)
      .first ?? 0) != 0
  }

  /// Emits the current running state of the device, then again whenever audio starts or stops.
  public func isRunningStream(for id: AudioDeviceID) -> AsyncStream<Bool> {
    AsyncStream { continuation in
      final class StreamContext: @unchecked Sendable {
        weak var monitor: AudioDeviceMonitor?
        let deviceId: AudioDeviceID
        let continuation: AsyncStream<Bool>.Continuation

        init(
          monitor: AudioDeviceMonitor,
          deviceId: AudioDeviceID,
          continuation: AsyncStream<Bool>.Continuation
        ) {
          self.monitor = monitor
          self.deviceId = deviceId
          self.continuation = continuation
        }
      }

      let context = StreamContext(monitor: self, deviceId: id, continuation: continuation)
      let bridge = Unmanaged.passRetained(context).toOpaque()
      nonisolated(unsafe) let safeBridge = bridge

      let listener: AudioObjectPropertyListenerProc = { _, _, _, refcon in
        guard let refcon else { return noErr }
        let ctx = Unmanaged<StreamContext>.fromOpaque(refcon).takeUnretainedValue()
        ctx.continuation.yield(ctx.monitor?.isRunning(for: ctx.deviceId) ?? false)
        return noErr
      }

      let address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )

      var mutableAddress = address
      AudioObjectAddPropertyListener(id, &mutableAddress, listener, safeBridge)

      continuation.yield(self.isRunning(for: id))

      continuation.onTermination = { @Sendable _ in
        Self.listenerTeardownQueue.async {
          var addr = address
          AudioObjectRemovePropertyListener(id, &addr, listener, safeBridge)
          Unmanaged<StreamContext>.fromOpaque(safeBridge).release()
        }
      }
    }
  }

  public func fallback(format: AudioPhysicalFormat, for id: AudioDeviceID) {
    let streamIds = property(
      for: id,
      selector: kAudioDevicePropertyStreams,
      scope: kAudioDevicePropertyScopeOutput,
      type: AudioStreamID.self
    )
    guard let streamId = streamIds.first else { return }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioStreamPropertyPhysicalFormat,  // 💡 物理フォーマットを直接指定
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var asbd = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)

    // Prefer the device's own description of the target format: it carries the matching
    // format ID and flags. Copying only rate/channels/bits onto the current ASBD would keep
    // an encoded format ID (e.g. 'cc+3' right after Atmos playback) or the wrong LPCM flags.
    let available = property(
      for: streamId,
      selector: kAudioStreamPropertyAvailablePhysicalFormats,
      type: AudioStreamRangedDescription.self
    ).map(\.mFormat)
    if let match = available.first(where: {
      $0.mFormatID == format.formatID && $0.mChannelsPerFrame == format.channels
        && $0.mBitsPerChannel == format.bitDepth && $0.mSampleRate == format.sampleRate
    }) {
      asbd = match
    } else {
      let getStatus = AudioObjectGetPropertyData(streamId, &address, 0, nil, &size, &asbd)
      guard getStatus == noErr else { return }

      asbd.mFormatID = format.formatID
      asbd.mSampleRate = format.sampleRate
      asbd.mChannelsPerFrame = format.channels
      asbd.mBitsPerChannel = format.bitDepth

      let bytesPerSample = format.bitDepth / 8
      asbd.mBytesPerFrame = bytesPerSample * format.channels
      asbd.mBytesPerPacket = asbd.mBytesPerFrame * asbd.mFramesPerPacket
    }

    let setStatus = AudioObjectSetPropertyData(streamId, &address, 0, nil, size, &asbd)

    if setStatus == noErr {
      Logger.audio.info("Successfully forced fallback: \(format.displayName)")
    } else {
      Logger.audio.error("Failed to set fallback format: \(setStatus)")
    }
  }

  // --- Private Helpers for C language world ---

  private func name(for id: AudioDeviceID) -> String? {
    let names = property(
      for: id,
      selector: kAudioDevicePropertyDeviceNameCFString,
      type: CFString.self
    )
    return names.first as String?
  }

  private func uid(for id: AudioDeviceID) -> String? {
    let uids = property(for: id, selector: kAudioDevicePropertyDeviceUID, type: CFString.self)
    return uids.first as String?
  }

  private func transportType(for id: AudioDeviceID) -> UInt32 {
    property(for: id, selector: kAudioDevicePropertyTransportType, type: UInt32.self).first
      ?? kAudioDeviceTransportTypeUnknown
  }

  private func hasOutput(for id: AudioDeviceID) -> Bool {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreams,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
    return size > 0
  }

  private func systemProperty<T>(selector: AudioObjectPropertySelector, type: T.Type) -> [T] {
    property(for: AudioObjectID(kAudioObjectSystemObject), selector: selector, type: type)
  }

  private func property<T>(
    for id: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    type: T.Type
  ) -> [T] {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: scope,
      mElement: kAudioObjectPropertyElementMain
    )

    var size: UInt32 = 0
    let sizeStatus = AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
    guard sizeStatus == noErr, size > 0 else { return [] }

    let count = Int(size) / MemoryLayout<T>.size

    return [T](unsafeUninitializedCapacity: count) { buffer, initializedCount in
      // `size` is in/out: the property can shrink between the two calls (e.g. a device is
      // unplugged), so count only what was actually written.
      let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, buffer.baseAddress!)
      if status == noErr {
        initializedCount = min(count, Int(size) / MemoryLayout<T>.size)
      } else {
        initializedCount = 0
      }
    }
  }
}
