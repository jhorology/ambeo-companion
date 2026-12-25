import AmbeoCore
import Foundation
import Testing

@testable import AmbeoCompanion

private final class StandbyAuthProtocol: URLProtocol, @unchecked Sendable {
  final class Device: @unchecked Sendable {
    private let lock = NSLock()
    private var _password: String? = "pw-initial"
    private var _maxIdleTime: Int = 900

    var password: String? {
      get { lock.withLock { _password } }
      set { lock.withLock { _password = newValue } }
    }

    var maxIdleTime: Int {
      get { lock.withLock { _maxIdleTime } }
      set { lock.withLock { _maxIdleTime = newValue } }
    }
  }

  private final class Registry: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [String: Device] = [:]

    func install(_ device: Device, forHost host: String) {
      lock.withLock { devices[host] = device }
    }

    func device(forHost host: String?) -> Device? {
      guard let host else { return nil }
      return lock.withLock { devices[host] }
    }
  }

  private static let registry = Registry()

  static func install(_ device: Device, forHost host: String) {
    registry.install(device, forHost: host)
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let device = Self.registry.device(forHost: url.host) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }

    if url.path == "/api/getData" {
      respond(200, #"{"value":{"type":"i32_","i32_":\#(device.maxIdleTime)}}"#, url)
      return
    }

    if url.path == "/api/setData" {
      let bodyData = readBody(from: request)
      let bodyString = bodyData.flatMap { String(data: $0, encoding: .utf8) }

      if let required = device.password {
        guard let header = request.value(forHTTPHeaderField: "Authorization"),
          verify(header: header, uri: url.absoluteString, payload: bodyString, password: required)
        else {
          respond(401, #"{"error":"Unauthorized"}"#, url)
          return
        }
      }

      if let bodyData,
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let value = json["value"] as? [String: Any], let seconds = value["i32_"] as? Int
      {
        device.maxIdleTime = seconds
      }
      respond(200, #"{"value":{"type":"i32_","i32_":\#(device.maxIdleTime)}}"#, url)
      return
    }

    respond(404, "{}", url)
  }

  override func stopLoading() {}

  private func readBody(from request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count <= 0 { break }
      data.append(buffer, count: count)
    }
    return data
  }

  private func verify(header: String, uri: String, payload: String?, password: String) -> Bool {
    let parts = header.split(separator: " ", maxSplits: 1)
    guard parts.count == 2, parts[0] == "HMAC_SHA256" else { return false }
    let fields = parts[1].split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 4, let userData = Data(base64Encoded: String(fields[0])),
      let user = String(data: userData, encoding: .utf8),
      let salt = Data(base64Encoded: String(fields[1])), let ts = Int64(fields[2])
    else { return false }
    return AmbeoAuth.authorizationHeader(
      uri: uri,
      payload: payload,
      user: user,
      password: password,
      salt: salt,
      timestampMs: ts
    ) == header
  }

  private func respond(_ status: Int, _ json: String, _ url: URL) {
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: nil,
        headerFields: nil
      )!,
      cacheStoragePolicy: .notAllowed
    )
    client?.urlProtocol(self, didLoad: Data(json.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

@MainActor @Suite("Auto Standby Authenticated Flow") struct AutoStandbyTests {
  private func makeModel(device: StandbyAuthProtocol.Device) async -> (AppModel, AmbeoClient) {
    let host = "standby-\(UUID().uuidString).local"
    StandbyAuthProtocol.install(device, forHost: host)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StandbyAuthProtocol.self]
    let client = AmbeoClient(host: host, configuration: config)
    await client.register(AmbeoEndpoint.System.MaxIdleTime())

    var settings = AppSettings()
    settings.ambeoUid = "ambeo-\(host)"
    let model = AppModel(
      settings: settings,
      autostart: false,
      volumeOverlay: RecordingOverlay(),
      musicPlayer: StubMusicPlayer()
    )
    model.ambeoClient = client
    await model.session.refreshSoundbarState(from: client)
    return (model, client)
  }

  @Test("Caches password in memory for the session and clears it if the device rejects it later")
  func sessionPasswordCachingAndInvalidation() async {
    let device = StandbyAuthProtocol.Device()
    let (model, client) = await makeModel(device: device)
    defer { Task { await client.shutdown() } }

    #expect(model.maxIdleTime == 900)

    // First attempt without password -> prompts user
    let first = await model.setAutoStandby(0)
    #expect(first == .authenticationRequired)
    #expect(model.maxIdleTime == 900)

    // Wrong password -> rejected, state unchanged
    let wrong = await model.setAutoStandby(0, password: "wrong")
    #expect(wrong == .authenticationRequired)
    #expect(model.maxIdleTime == 900)

    // Correct password -> succeeds and caches in memory
    let ok = await model.setAutoStandby(0, password: "pw-initial")
    #expect(ok == .succeeded)
    #expect(model.maxIdleTime == 0)

    // Subsequent change without passing password reuses the in-memory session password
    let second = await model.setAutoStandby(1800)
    #expect(second == .succeeded)
    #expect(model.maxIdleTime == 1800)

    // Device password rotates -> cached password fails and is evicted
    device.password = "pw-rotated"
    let afterRotation = await model.setAutoStandby(0)
    #expect(afterRotation == .authenticationRequired)
    #expect(model.maxIdleTime == 1800)

    // Providing the new password succeeds
    let unlockedAgain = await model.setAutoStandby(0, password: "pw-rotated")
    #expect(unlockedAgain == .succeeded)
    #expect(model.maxIdleTime == 0)
  }
}
