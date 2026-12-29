#!/usr/bin/env swift
import CoreAudio
import Foundation
import IOKit

// MARK: - CLI Options

struct Options {
  var host: String = "192.168.0.20"
  var intervalSeconds: TimeInterval = 10.0
  var once: Bool = false
  var cecMode: String = "full"  // full | poll | listen | off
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
          --cec-mode <mode>        full | poll | listen | off (default: full)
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
    if let raw = try? JSONSerialization.data(withJSONObject: val, options: [.sortedKeys]),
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
  if let raw = try? JSONSerialization.data(withJSONObject: val, options: [.sortedKeys]),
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
    if key == "player" {
      if let token = summary.split(separator: " ").first(where: { $0.hasPrefix("state=") }) {
        out["player.state"] = String(token.dropFirst("state=".count))
      }
    }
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

  func logicalAddressName(_ addr: UInt8) -> String {
    switch addr {
    case 0: return "0(TV)"
    case 1: return "1(Rec1)"
    case 2: return "2(Rec2)"
    case 3: return "3(Tuner1)"
    case 4: return "4(Play1)"
    case 5: return "5(Audio)"
    case 6: return "6(Tuner2)"
    case 7: return "7(Tuner3)"
    case 8: return "8(Play2)"
    case 9: return "9(Rec3)"
    case 10: return "10(Tuner4)"
    case 11: return "11(Play3)"
    case 14: return "14(Free)"
    case 15: return "15(Bcast)"
    default: return "\(addr)"
    }
  }

  func decodeCECOpcode(_ bytes: [UInt8]) -> String {
    if bytes.count == 1 { return "Polling" }
    let op = bytes[1]
    let p = Array(bytes.dropFirst(2))
    let pHex = p.map { String(format: "%02x", $0) }.joined(separator: " ")

    func paStr(_ a: UInt8, _ b: UInt8) -> String { "\(a >> 4).\(a & 0xF).\(b >> 4).\(b & 0xF)" }

    switch op {
    case 0x00:
      if p.count >= 2 {
        let reasons = [
          0: "UnrecognizedOpcode", 1: "NotInCorrectMode", 2: "CannotProvideSource",
          3: "InvalidOperand", 4: "Refused", 5: "UnableToDetermine",
        ]
        return String(format: "Feature Abort(op=0x%02x, %@)", p[0], reasons[Int(p[1])] ?? "\(p[1])")
      }
      return "Feature Abort(\(pHex))"
    case 0x04: return "Image View On"
    case 0x0D: return "Text View On"
    case 0x32:
      if let s = String(bytes: p, encoding: .ascii) { return "Set Menu Language(\(s))" }
      return "Set Menu Language(\(pHex))"
    case 0x36: return "Standby"
    case 0x44:
      let keys: [UInt8: String] = [
        0x40: "Power", 0x41: "Vol+", 0x42: "Vol-", 0x43: "Mute", 0x6C: "PowerOff", 0x6D: "PowerOn",
      ]
      let name = p.first.map { keys[$0] ?? String(format: "0x%02x", $0) } ?? "-"
      return "User Control Pressed(\(name))"
    case 0x45: return "User Control Released"
    case 0x46: return "Give OSD Name"
    case 0x47:
      let s = String(bytes: p, encoding: .ascii) ?? pHex
      return "Set OSD Name(\(s))"
    case 0x70:
      if p.count >= 2 { return "System Audio Mode Request(\(paStr(p[0], p[1])))" }
      return "System Audio Mode Request(Off)"
    case 0x71: return "Give Audio Status"
    case 0x72: return "Set System Audio Mode(\(p.first == 1 ? "On" : "Off"))"
    case 0x7A:
      if let v = p.first {
        let mute = (v & 0x80) != 0 ? "on" : "off"
        let vol = v & 0x7F
        return "Report Audio Status(vol=\(vol) mute=\(mute))"
      }
      return "Report Audio Status(\(pHex))"
    case 0x7D: return "Give System Audio Mode Status"
    case 0x7E: return "System Audio Mode Status(\(p.first == 1 ? "On" : "Off"))"
    case 0x80:
      if p.count >= 4 { return "Routing Change(\(paStr(p[0], p[1]))->\(paStr(p[2], p[3])))" }
      return "Routing Change(\(pHex))"
    case 0x81:
      if p.count >= 2 { return "Routing Information(\(paStr(p[0], p[1])))" }
      return "Routing Information(\(pHex))"
    case 0x82:
      if p.count >= 2 { return "Active Source(\(paStr(p[0], p[1])))" }
      return "Active Source(\(pHex))"
    case 0x83: return "Give Physical Address"
    case 0x84:
      if p.count >= 3 { return "Report Physical Address(\(paStr(p[0], p[1])) type=\(p[2]))" }
      return "Report Physical Address(\(pHex))"
    case 0x85: return "Request Active Source"
    case 0x86:
      if p.count >= 2 { return "Set Stream Path(\(paStr(p[0], p[1])))" }
      return "Set Stream Path(\(pHex))"
    case 0x87: return "Device Vendor ID(\(pHex))"
    case 0x8C: return "Give Device Vendor ID"
    case 0x8F: return "Give Device Power Status"
    case 0x90:
      let states: [UInt8: String] = [
        0: "On", 1: "Standby", 2: "Transition(Standby->On)", 3: "Transition(On->Standby)",
      ]
      let st = p.first.map { states[$0] ?? String(format: "0x%02x", $0) } ?? "-"
      return "Report Power Status(\(st))"
    case 0x9D:
      if p.count >= 2 { return "Inactive Source(\(paStr(p[0], p[1])))" }
      return "Inactive Source(\(pHex))"
    case 0x9E: return "CEC Version(\(pHex))"
    case 0x9F: return "Get CEC Version"
    case 0xA0: return "Vendor Command With ID(\(pHex))"
    case 0xC0: return "Initiate ARC"
    case 0xC1: return "Report ARC Initiated"
    case 0xC2: return "Report ARC Terminated"
    case 0xC3: return "Request ARC Initiation"
    case 0xC4: return "Request ARC Termination"
    case 0xC5: return "Terminate ARC"
    default: return String(format: "Opcode 0x%02x(%@)", op, pHex)
    }
  }

  func decodeRxEntry(_ raw: [UInt8]) -> String {
    // IOAVCECService RX queue entry layout:
    //   byte[0]      : event type (0x01 = received CEC frame)
    //   byte[1..16]  : CEC frame payload (max 16 bytes)
    //   byte[17]     : frame length - 1 (low 4 bits)
    if raw.count >= 18, raw[0] == 0x01 {
      let frameLen = Int(raw[17] & 0x0F) + 1
      let frame = Array(raw[1..<min(1 + frameLen, 17)])
      if let hdr = frame.first {
        let src = (hdr >> 4) & 0x0F
        let dst = hdr & 0x0F
        let hex = frame.map { String(format: "%02x", $0) }.joined(separator: " ")
        let desc = decodeCECOpcode(frame)
        return "\(logicalAddressName(src))->\(logicalAddressName(dst)) [\(hex)] \(desc)"
      }
    }
    return "raw(" + raw.prefix(20).map { String(format: "%02x", $0) }.joined(separator: " ") + ")"
  }

  func drainRxFrames() -> [String] {
    guard let q = rxQueuePtr else { return [] }
    var frames: [String] = []
    while let entry = IODataQueuePeek(q) {
      let sz = Int(entry.pointee.size)
      let ptr = withUnsafePointer(to: &entry.pointee.data) {
        UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self)
      }
      let raw = Array(UnsafeBufferPointer(start: ptr, count: sz))
      frames.append(decodeRxEntry(raw))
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
    if mode != "listen" {
      out["poll_tv(0)"] = formatKR(sendFrame([0x40]))
      out["poll_audio(5)"] = formatKR(sendFrame([0x45]))
      if mode == "full" {
        out["req_pwr(5)"] = formatKR(sendFrame([0x45, 0x8F]))
        out["req_sam(5)"] = formatKR(sendFrame([0x45, 0x7D]))
        out["req_aud(5)"] = formatKR(sendFrame([0x45, 0x71]))
      }
      usleep(150_000)
    }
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
        "[\(ts)] heartbeat (tick \(tick)) | power=\(cur["net.power"] ?? "-") | player.state=\(cur["net.player.state"] ?? "-") | eco=\(cur["net.eco"] ?? "-") | cec.poll_audio=\(cur["cec.poll_audio(5)"] ?? "-") | \(cur["audio"] ?? "-")"
      )
    }
  }
  fflush(stdout)

  prevState = cur
  if opts.once { break }
  Thread.sleep(forTimeInterval: opts.intervalSeconds)
}
