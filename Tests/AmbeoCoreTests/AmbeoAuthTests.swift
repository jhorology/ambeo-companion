import CryptoKit
import Foundation
import Testing

@testable import AmbeoCore

private final class AuthenticatedSoundbarProtocol: URLProtocol, @unchecked Sendable {
  final class State: @unchecked Sendable {
    private let lock = NSLock()
    var requiredPassword: String? = "secret-pass"
    var maxIdleTime: Int = 900
    var receivedAuthHeaders: [String?] = []
    var receivedMethods: [String] = []

    func record(method: String, authHeader: String?) {
      lock.lock()
      receivedMethods.append(method)
      receivedAuthHeaders.append(authHeader)
      lock.unlock()
    }
  }

  private final class Registry: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String: State] = [:]

    func install(_ state: State, forHost host: String) {
      lock.lock()
      states[host] = state
      lock.unlock()
    }

    func state(forHost host: String?) -> State? {
      lock.lock()
      defer { lock.unlock() }
      guard let host else { return nil }
      return states[host]
    }
  }

  private static let registry = Registry()

  static func install(_ state: State, forHost host: String) {
    registry.install(state, forHost: host)
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let state = Self.registry.state(forHost: url.host) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }

    let method = request.httpMethod ?? "GET"
    let authHeader = request.value(forHTTPHeaderField: "Authorization")
    state.record(method: method, authHeader: authHeader)

    if url.path == "/api/getData" {
      respond(
        statusCode: 200,
        json: #"{"value":{"type":"i32_","i32_":\#(state.maxIdleTime)}}"#,
        url: url
      )
      return
    }

    if url.path == "/api/setData" {
      let bodyData = readBody(from: request)
      let bodyString = bodyData.flatMap { String(data: $0, encoding: .utf8) }

      if let requiredPassword = state.requiredPassword {
        guard let authHeader,
          Self.verify(
            header: authHeader,
            uri: url.absoluteString,
            payload: bodyString,
            password: requiredPassword
          )
        else {
          respond(statusCode: 401, json: #"{"error":"Unauthorized"}"#, url: url)
          return
        }
      }

      if let bodyData,
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let value = json["value"] as? [String: Any], let seconds = value["i32_"] as? Int
      {
        state.maxIdleTime = seconds
      } else if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        let rawVal = components.queryItems?.first(where: { $0.name == "value" })?.value,
        let json = try? JSONSerialization.jsonObject(with: Data(rawVal.utf8)) as? [String: Any],
        let seconds = json["i32_"] as? Int
      {
        state.maxIdleTime = seconds
      }

      respond(
        statusCode: 200,
        json: #"{"value":{"type":"i32_","i32_":\#(state.maxIdleTime)}}"#,
        url: url
      )
      return
    }

    respond(statusCode: 404, json: "{}", url: url)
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

  private static func verify(
    header: String,
    uri: String,
    payload: String?,
    password: String
  ) -> Bool {
    let parts = header.split(separator: " ", maxSplits: 1)
    guard parts.count == 2, parts[0] == "HMAC_SHA256" else { return false }
    let fields = parts[1].split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 4, let userData = Data(base64Encoded: String(fields[0])),
      let user = String(data: userData, encoding: .utf8),
      let salt = Data(base64Encoded: String(fields[1])), let ts = Int64(fields[2])
    else { return false }

    let expected = AmbeoAuth.authorizationHeader(
      uri: uri,
      payload: payload,
      user: user,
      password: password,
      salt: salt,
      timestampMs: ts
    )
    return expected == header
  }

  private func respond(statusCode: Int, json: String, url: URL) {
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: nil,
        headerFields: nil
      )!,
      cacheStoragePolicy: .notAllowed
    )
    client?.urlProtocol(self, didLoad: Data(json.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite("AmbeoAuth & Authenticated setData Tests") struct AmbeoAuthTests {
  @Test("authorizationHeader matches StreamSDK HMAC_SHA256 format and digest")
  func authorizationHeaderVector() throws {
    let salt = Data((0..<16).map(UInt8.init))
    let uri = "http://192.168.0.20/api/setData"
    let payload =
      #"{"path":"settings:/system/maxIdleTime","platform":"browser","role":"value","value":{"i32_":0,"type":"i32_"}}"#
    let timestamp: Int64 = 1_798_202_500_000

    let header = AmbeoAuth.authorizationHeader(
      uri: uri,
      payload: payload,
      user: "user",
      password: "test-password",
      salt: salt,
      timestampMs: timestamp
    )

    let expectedHash = Data(SHA256.hash(data: salt + Data("test-password".utf8)))
    let saltB64 = salt.base64EncodedString()
    let dataToSign = "user.\(saltB64).\(timestamp).\(uri).\(payload)"
    let expectedSig = Data(
      HMAC<SHA256>.authenticationCode(
        for: Data(dataToSign.utf8),
        using: SymmetricKey(data: expectedHash)
      )
    ).base64EncodedString()
    let userB64 = Data("user".utf8).base64EncodedString()

    #expect(header == "HMAC_SHA256 \(userB64).\(saltB64).\(timestamp).\(expectedSig)")
  }

  @Test("setDataPostBody serializes compact JSON without escaping slashes")
  func setDataPostBodyFormat() throws {
    let body = try AmbeoAuth.setDataPostBody(
      path: "settings:/system/maxIdleTime",
      valueJSON: #"{"type":"i32_","i32_":0}"#
    )
    #expect(
      body
        == #"{"path":"settings:/system/maxIdleTime","platform":"browser","role":"value","value":{"i32_":0,"type":"i32_"}}"#
    )
  }

  @Test(
    "setAuthenticated rejects unauthenticated write with authenticationRequired and succeeds with password"
  ) func authenticatedWriteFlow() async throws {
    let host = "auth-\(UUID().uuidString).local"
    let state = AuthenticatedSoundbarProtocol.State()
    AuthenticatedSoundbarProtocol.install(state, forHost: host)

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AuthenticatedSoundbarProtocol.self]
    let client = AmbeoClient(host: host, configuration: config)
    defer { Task { await client.shutdown() } }

    await client.register(AmbeoEndpoint.System.MaxIdleTime())
    #expect(await client.state.maxIdleTime == 900)

    // Unauthenticated attempt -> 401 -> authenticationRequired
    do {
      try await client.setAuthenticated(
        AmbeoEndpoint.System.MaxIdleTime(),
        valueJSON: #"{"type":"i32_","i32_":0}"#
      )
      Issue.record("expected authenticationRequired")
    } catch let error as AmbeoClientError { #expect(error == .authenticationRequired) }
    #expect(await client.state.maxIdleTime == 900)

    // Wrong password -> 401 -> authenticationRequired
    do {
      try await client.setAuthenticated(
        AmbeoEndpoint.System.MaxIdleTime(),
        valueJSON: #"{"type":"i32_","i32_":0}"#,
        password: "wrong-password"
      )
      Issue.record("expected authenticationRequired for wrong password")
    } catch let error as AmbeoClientError { #expect(error == .authenticationRequired) }

    // Correct password -> 200 and local state updated
    try await client.setAuthenticated(
      AmbeoEndpoint.System.MaxIdleTime(),
      valueJSON: #"{"type":"i32_","i32_":0}"#,
      password: "secret-pass"
    )
    #expect(await client.state.maxIdleTime == 0)
    #expect(state.maxIdleTime == 0)
  }

  @Test("setAuthenticated works without a password on firmware that does not enforce auth")
  func unauthenticatedLegacyFirmware() async throws {
    let host = "legacy-\(UUID().uuidString).local"
    let state = AuthenticatedSoundbarProtocol.State()
    state.requiredPassword = nil
    AuthenticatedSoundbarProtocol.install(state, forHost: host)

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AuthenticatedSoundbarProtocol.self]
    let client = AmbeoClient(host: host, configuration: config)
    defer { Task { await client.shutdown() } }

    await client.register(AmbeoEndpoint.System.MaxIdleTime())
    try await client.setAuthenticated(
      AmbeoEndpoint.System.MaxIdleTime(),
      valueJSON: #"{"type":"i32_","i32_":1800}"#
    )
    #expect(await client.state.maxIdleTime == 1800)
    #expect(state.receivedMethods.last == "GET")
  }
}
