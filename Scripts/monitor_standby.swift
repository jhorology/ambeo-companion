#!/usr/bin/env swift
import CoreAudio
import Foundation
import IOKit

// MARK: - CLI Options

struct Options {
  var host: String = "192.168.0.20"
  var intervalSeconds: TimeInterval = 10.0
  var once: Bool = false
  var cecMode: String = "full"  // full | poll | off
  var audioDeviceName: String = "AW3225QF"
}

func parseArgs() -> Options {
  var opts = Options()
  var i = 1
  let args = CommandLine.arguments
  while i < args.count {
    switch args[i] {
    case "--host":
      i += 1
      if i < args.count { opts.host = args[i] }
    case "--interval":
      i += 1
      if i < args.count, let v = Double(args[i]), v >= 1 { opts.intervalSeconds = v }
    case "--once": opts.once = true
    case "--cec-mode":
      i += 1
      if i < args.count { opts.cecMode = args[i] }
    case "--audio-device":
      i += 1
      if i < args.count { opts.audioDeviceName = args[i] }
    case "-h", "--help":
      print(
        """
        Usage: swift Scripts/monitor_standby.swift [options]
          --host <ip/hostname>     AMBEO host (default: 192.168.0.20)
          --interval <sec>         Polling interval in seconds (default: 10)
          --cec-mode <mode>        full | poll | off (default: full)
          --audio-device <name>    CoreAudio device name to inspect (default: AW3225QF)
          --once                   Run a single snapshot and exit
        """
      )
      exit(0)
    default: break
    }
    i += 1
  }
  return opts
}

// MARK: - Timestamp Helper

let timeFormatter: DateFormatter = {
  let f = DateFormatter()
  f.dateFormat = "HH:mm:ss"
  return f
}()

func nowStr() -> String { timeFormatter.string(from: Date()) }

// MARK: - Network Monitor (AMBEO HTTP API)

func fetchPath(host: String, path: String, timeout: TimeInterval = 2.0) -> (String, Int?) {
  var comps = URLComponents()
  comps.scheme = "http"
  comps.host = host
  comps.path = "/api/getData"
  comps.queryItems = [
    URLQueryItem(name: "path", value: path), URLQueryItem(name: "roles", value: "@all"),
    URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
  ]
  guard let url = comps.url else { return ("invalid-url", nil) }

  let cfg = URLSessionConfiguration.ephemeral
  cfg.timeoutIntervalForRequest = timeout
  cfg.timeoutIntervalForResource = timeout
  let session = URLSession(configuration: cfg)
  defer { session.invalidateAndCancel() }

  let sem = DispatchSemaphore(value: 0)
  var resultText = "timeout"
  var httpCode: Int? = nil

  let task = session.dataTask(with: url) { data, resp, err in
    defer { sem.signal() }
    if let err {
      resultText = "ERR(\(err.localizedDescription))"
      return
    }
    httpCode = (resp as? HTTPURLResponse)?.statusCode
    guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      resultText = "invalid-json"
      return
    }
    if let errorObj = obj["error"] as? [String: Any] {
      let name = errorObj["name"] as? String ?? "error"
      resultText = "API_ERR(\(name))"
      return
    }
    resultText = summarizeAmbeoValue(path: path, obj: obj)
  }
  task.resume()
  _ = sem.wait(timeout: .now() + timeout + 0.5)
  return (resultText, httpCode)
}

func summarizeAmbeoValue(path: String, obj: [String: Any]) -> String {
  guard let val = obj["value"] as? [String: Any] else { return "no-value" }

  if path == "powermanager:target", let pt = val["powerTarget"] as? [String: Any] {
    let target = pt["target"] as? String ?? "?"
    let reason = pt["reason"] as? String ?? "?"
    let nextT = pt["nextTarget"] as? String ?? "?"
    return "target=\(target) reason=\(reason) next=\(nextT)"
  }
  if let b = val["bool_"] as? Bool { return b ? "true" : "false" }
  if let i = val["i32_"] as? Int { return "\(i)" }
  if path == "imx8af:decoderAudioFormat" {
    if let s = val["string_"] as? String { return s }
    if let dict = val["decoderAudioFormat"] as? [String: Any] {
      let codec = dict["codec"] as? String ?? "-"
      let ch = dict["channels"].map { "\($0)" } ?? "-"
      let sr = dict["sampleRate"].map { "\($0)" } ?? "-"
      return "codec=\(codec) ch=\(ch) sr=\(sr)"
    }
    if let raw = try? JSONSerialization.data(withJSONObject: val),
      let str = String(data: raw, encoding: .utf8)
    {
      return str
    }
  }
  if path == "player:player/data" {
    let state = val["state"] as? String ?? "-"
    let mediaRoles = val["mediaRoles"] as? [String: Any]
    let mediaData = mediaRoles?["mediaData"] as? [String: Any]
    let meta = mediaData?["metaData"] as? [String: Any]
    let serviceID = meta?["serviceID"] as? String ?? "-"
    let live = meta?["live"].map { "\($0)" } ?? "-"
    let title = mediaRoles?["title"] as? String ?? "-"
    return "state=\(state) service=\(serviceID) live=\(live) title=\(title)"
  }
  if let raw = try? JSONSerialization.data(withJSONObject: val),
    let str = String(data: raw, encoding: .utf8)
  {
    return String(str.prefix(120))
  }
  return "unknown"
}

func pollNetwork(host: String) -> [String: String] {
  let paths = [
    ("power", "powermanager:target"), ("eco", "uipopcorn:ecoModeState"),
    ("idle", "settings:/system/maxIdleTime"), ("fmt", "imx8af:decoderAudioFormat"),
    ("player", "player:player/data"), ("vol", "player:volume"),
    ("mute", "settings:/mediaPlayer/mute"),
  ]
  var out: [String: String] = [:]
  for (key, path) in paths {
    let (summary, _) = fetchPath(host: host, path: path)
    out[key] = summary
  }
  return out
}

// MARK: - CEC Monitor (IOAVCECService via IOKit)

final class CECMonitor {
  private var conn: io_connect_t = 0
  private var rxQueuePtr: UnsafeMutablePointer<IODataQueueMemory>? = nil
  private var rxPort: mach_port_t = 0

  var isConnected: Bool { conn != 0 }

  init() { open() }

  deinit { close() }

  private func open() {
    let matching = IOServiceMatching("IOAVCECService")
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
      return
    }
    defer { IOObjectRelease(iter) }
    let svc = IOIteratorNext(iter)
    guard svc != 0 else { return }
    defer { IOObjectRelease(svc) }

    var c: io_connect_t = 0
    guard IOServiceOpen(svc, mach_task_self_, 0, &c) == KERN_SUCCESS else { return }
    conn = c

    // Try mapping RX queue in case frames are delivered
    var args2: [UInt64] = [0, 16]
    _ = IOConnectCallMethod(conn, 2, &args2, 2, nil, 0, nil, nil, nil, nil)
    rxPort = IODataQueueAllocateNotificationPort()
    if rxPort != 0 { _ = IOConnectSetNotificationPort(conn, 1, rxPort, 0) }
    var addr: mach_vm_address_t = 0
    var size: mach_vm_size_t = 0
    if IOConnectMapMemory64(conn, 1, mach_task_self_, &addr, &size, IOOptionBits(kIOMapAnywhere))
      == KERN_SUCCESS, addr != 0
    {
      rxQueuePtr = UnsafeMutablePointer<IODataQueueMemory>(bitPattern: UInt(addr))
    }
  }

  func close() {
    if rxPort != 0 {
      mach_port_deallocate(mach_task_self_, rxPort)
      rxPort = 0
    }
    if conn != 0 {
      IOServiceClose(conn)
      conn = 0
    }
    rxQueuePtr = nil
  }

  func sendFrame(_ bytes: [UInt8], flags: UInt64 = 0) -> kern_return_t {
    guard conn != 0, !bytes.isEmpty else { return kIOReturnNotOpen }
    var buf = [UInt8](repeating: 0, count: 17)
    for (i, b) in bytes.prefix(16).enumerated() { buf[i] = b }
    buf[16] = UInt8((bytes.count - 1) & 0x0F)
    var scalar: [UInt64] = [flags]
    return IOConnectCallMethod(conn, 5, &scalar, 1, &buf, 17, nil, nil, nil, nil)
  }

  func formatKR(_ kr: kern_return_t) -> String {
    let u = UInt32(bitPattern: kr)
    switch u {
    case 0x0000_0000: return "ACK"
    case 0xe011_8000: return "NACK"
    default: return String(format: "0x%08x", u)
    }
  }

  func drainRxFrames() -> [String] {
    guard let q = rxQueuePtr else { return [] }
    var frames: [String] = []
    while let entry = IODataQueuePeek(q) {
      let sz = Int(entry.pointee.size)
      let ptr = withUnsafePointer(to: &entry.pointee.data) {
        UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self)
      }
      let hex = (0..<sz).map { String(format: "%02x", ptr[$0]) }.joined(separator: " ")
      frames.append(hex)
      var dummySize = UInt32(sz)
      var tmp = [UInt8](repeating: 0, count: max(sz, 1))
      IODataQueueDequeue(q, &tmp, &dummySize)
    }
    return frames
  }

  func poll(mode: String) -> [String: String] {
    guard mode != "off" else { return ["cec": "off"] }
    guard isConnected else { return ["cec": "no-IOAVCECService"] }

    var out: [String: String] = [:]
    out["poll_tv(0)"] = formatKR(sendFrame([0x40]))
    out["poll_audio(5)"] = formatKR(sendFrame([0x45]))
    if mode == "full" {
      out["req_pwr(5)"] = formatKR(sendFrame([0x45, 0x8F]))
      out["req_sam(5)"] = formatKR(sendFrame([0x45, 0x7D]))
      out["req_aud(5)"] = formatKR(sendFrame([0x45, 0x71]))
    }
    usleep(150_000)
    let rx = drainRxFrames()
    if !rx.isEmpty { out["rx"] = rx.joined(separator: " | ") }
    return out
  }
}

// MARK: - CoreAudio Monitor

func fourCCStr(_ v: UInt32) -> String {
  let bytes: [UInt8] = [
    UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff),
  ]
  if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
    return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08x", v)
  }
  return String(format: "0x%08x", v)
}

func pollCoreAudio(targetName: String) -> String {
  var addr = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
  )
  var propSize: UInt32 = 0
  guard
    AudioObjectGetPropertyDataSize(
      AudioObjectID(kAudioObjectSystemObject),
      &addr,
      0,
      nil,
      &propSize
    ) == noErr
  else { return "err" }

  let count = Int(propSize) / MemoryLayout<AudioDeviceID>.size
  var devices = [AudioDeviceID](repeating: 0, count: count)
  guard
    AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &addr,
      0,
      nil,
      &propSize,
      &devices
    ) == noErr
  else { return "err" }

  // Default output device
  var defAddr = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
  )
  var defDev: AudioDeviceID = 0
  var defSize = UInt32(MemoryLayout<AudioDeviceID>.size)
  AudioObjectGetPropertyData(
    AudioObjectID(kAudioObjectSystemObject),
    &defAddr,
    0,
    nil,
    &defSize,
    &defDev
  )

  for dev in devices {
    var nameAddr = AudioObjectPropertyAddress(
      mSelector: kAudioObjectPropertyName,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var cfName: Unmanaged<CFString>?
    var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(dev, &nameAddr, 0, nil, &nameSize, &cfName) == noErr,
      let name = cfName?.takeRetainedValue() as String?,
      name.localizedCaseInsensitiveContains(targetName)
    else { continue }

    var runAddr = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var running: UInt32 = 0
    var runSize = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(dev, &runAddr, 0, nil, &runSize, &running)

    var streamAddr = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreams,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )
    var sSize: UInt32 = 0
    var fmtStr = "-"
    if AudioObjectGetPropertyDataSize(dev, &streamAddr, 0, nil, &sSize) == noErr, sSize > 0 {
      var streams = [AudioStreamID](
        repeating: 0,
        count: Int(sSize) / MemoryLayout<AudioStreamID>.size
      )
      if AudioObjectGetPropertyData(dev, &streamAddr, 0, nil, &sSize, &streams) == noErr,
        let st = streams.first
      {
        var pAddr = AudioObjectPropertyAddress(
          mSelector: kAudioStreamPropertyPhysicalFormat,
          mScope: kAudioObjectPropertyScopeGlobal,
          mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(st, &pAddr, 0, nil, &asbdSize, &asbd) == noErr {
          fmtStr =
            "\(fourCCStr(asbd.mFormatID))/\(Int(asbd.mSampleRate))Hz/\(asbd.mChannelsPerFrame)ch"
        }
      }
    }

    let isDef = (dev == defDev) ? "default" : "non-default"
    return "\(name)(\(isDef) running=\(running) fmt=\(fmtStr))"
  }
  return "not-found(\(targetName))"
}

// MARK: - Main Loop

let opts = parseArgs()
let cec = CECMonitor()

print("============================================================")
print("AMBEO Standby Monitor (Network + HDMI-CEC + CoreAudio)")
print(
  "  host=\(opts.host)  interval=\(Int(opts.intervalSeconds))s  cecMode=\(opts.cecMode)  audio=\(opts.audioDeviceName)"
)
print("  IOAVCECService connected: \(cec.isConnected)")
print("============================================================")
fflush(stdout)

var prevState: [String: String] = [:]
var tick = 0

while true {
  tick += 1
  var cur: [String: String] = [:]

  let net = pollNetwork(host: opts.host)
  for (k, v) in net { cur["net.\(k)"] = v }

  let cecRes = cec.poll(mode: opts.cecMode)
  for (k, v) in cecRes { cur["cec.\(k)"] = v }

  cur["audio"] = pollCoreAudio(targetName: opts.audioDeviceName)

  let ts = nowStr()
  if tick == 1 {
    print("[\(ts)] INITIAL SNAPSHOT:")
    for k in cur.keys.sorted() { print("  \(k): \(cur[k] ?? "")") }
  } else {
    var diffs: [String] = []
    for k in Set(cur.keys).union(prevState.keys).sorted() {
      let oldV = prevState[k] ?? "<nil>"
      let newV = cur[k] ?? "<nil>"
      if oldV != newV { diffs.append("  CHANGE \(k): \(oldV)  ==>  \(newV)") }
    }
    if !diffs.isEmpty {
      print("[\(ts)] *** CHANGE DETECTED (tick \(tick)) ***")
      for d in diffs { print(d) }
    } else if tick % 6 == 0 {
      print(
        "[\(ts)] heartbeat (tick \(tick)) | net.power=\(cur["net.power"] ?? "-") | cec.poll_audio=\(cur["cec.poll_audio(5)"] ?? "-") | \(cur["audio"] ?? "-")"
      )
    }
  }
  fflush(stdout)

  prevState = cur
  if opts.once { break }
  Thread.sleep(forTimeInterval: opts.intervalSeconds)
}
