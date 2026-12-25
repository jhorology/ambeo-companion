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
      if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        components.queryItems?.first(where: { $0.name == "path" })?.value
          == "webserver:changePassword"
      {
        if let requiredPassword = state.requiredPassword {
          guard let authHeader,
            Self.verify(
              header: authHeader,
              uri: url.absoluteString,
              payload: nil,
              password: requiredPassword
            )
          else {
            respond(statusCode: 401, json: #"{"error":"Unauthorized"}"#, url: url)
            return
          }
        }
        respond(statusCode: 200, json: "[null]", url: url)
        return
      }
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
        let path = json["path"] as? String, path == "webserver:changePassword"
      {
        guard let authHeader, let encryptedValue = json["value"] as? String,
          let salt = Self.extractSalt(from: authHeader),
          let requiredPassword = state.requiredPassword
        else {
          respond(statusCode: 400, json: #"{"error":"Bad request"}"#, url: url)
          return
        }
        let key = AmbeoAuth.hashedPassword(password: requiredPassword, salt: salt)
        guard
          let decrypted = try? AmbeoAuth.decryptAES256CBC(
            ciphertextBase64: encryptedValue,
            key: key
          ),
          let payloadObj = try? JSONSerialization.jsonObject(with: Data(decrypted.utf8))
            as? [String: String], payloadObj["oldPassword"] == requiredPassword,
          let newPassword = payloadObj["newPassword"]
        else {
          respond(statusCode: 401, json: #"{"error":"Unauthorized"}"#, url: url)
          return
        }
        state.requiredPassword = newPassword
        respond(statusCode: 200, json: "null", url: url)
        return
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

  private static func extractSalt(from header: String) -> Data? {
    let parts = header.split(separator: " ", maxSplits: 1)
    guard parts.count == 2 else { return nil }
    let fields = parts[1].split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 4 else { return nil }
    return Data(base64Encoded: String(fields[1]))
  }

  private static func verify(
    header: String,
    uri: String,
    payload: String?,
    password: String
  ) -> Bool {
    let parts = header.split(separator: " ", maxSplits: 1)
    guard parts.count == 2, parts[0] == "HMAC_SHA256" || parts[0] == "HMAC_SHA256_AES256" else {
      return false
    }
    let encrypted = parts[0] == "HMAC_SHA256_AES256"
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
      timestampMs: ts,
      encrypted: encrypted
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

  @Test("AES-256-CBC round-trips encrypted JSON payloads and prepends the 16-byte IV")
  func aes256CBCRoundTrip() throws {
    let salt = Data((0..<16).map(UInt8.init))
    let iv = Data((16..<32).map(UInt8.init))
    let key = AmbeoAuth.hashedPassword(password: "current-pass", salt: salt)
    let plaintext = try AmbeoAuth.changePasswordValueJSON(
      oldPassword: "current-pass",
      newPassword: "NewStrongPassword!123"
    )
    let encrypted = try AmbeoAuth.encryptAES256CBC(plaintext: plaintext, key: key, iv: iv)
    let decoded = try #require(Data(base64Encoded: encrypted))
    #expect(decoded.prefix(16) == iv)
    let decrypted = try AmbeoAuth.decryptAES256CBC(ciphertextBase64: encrypted, key: key)
    #expect(decrypted == plaintext)
  }

  @Test("changePassword sends HMAC_SHA256_AES256 encrypted payload and verifies the new password")
  func changePasswordFlow() async throws {
    let host = "pwchange-\(UUID().uuidString).local"
    let state = AuthenticatedSoundbarProtocol.State()
    state.requiredPassword = "old-password-1"
    AuthenticatedSoundbarProtocol.install(state, forHost: host)

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AuthenticatedSoundbarProtocol.self]
    let client = AmbeoClient(host: host, configuration: config)
    defer { Task { await client.shutdown() } }

    await client.register(AmbeoEndpoint.System.MaxIdleTime())

    // Wrong current password -> authenticationRequired
    do {
      try await client.changePassword(oldPassword: "wrong-password", newPassword: "NewPassword123!")
      Issue.record("expected authenticationRequired")
    } catch let error as AmbeoClientError { #expect(error == .authenticationRequired) }
    #expect(state.requiredPassword == "old-password-1")

    // Correct current password -> succeeds and new password is verified
    try await client.changePassword(oldPassword: "old-password-1", newPassword: "NewPassword123!")
    #expect(state.requiredPassword == "NewPassword123!")

    // Subsequent authenticated write works with the new password
    try await client.setAuthenticated(
      AmbeoEndpoint.System.MaxIdleTime(),
      valueJSON: #"{"type":"i32_","i32_":0}"#,
      password: "NewPassword123!"
    )
    #expect(await client.state.maxIdleTime == 0)
  }
}
