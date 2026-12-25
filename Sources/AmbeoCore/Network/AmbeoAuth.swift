import CryptoKit
import Foundation
import Security

/// Errors returned by authenticated or strict `AmbeoClient` writes.
public enum AmbeoClientError: Error, Equatable, Sendable {
  /// The soundbar rejected the request with HTTP 401 or 403.
  case authenticationRequired
  /// The soundbar returned another non-2xx HTTP status code.
  case httpError(statusCode: Int)
}

/// Implements the StreamSDK Webclient HMAC-SHA256 authentication scheme required by AMBEO firmware
/// (e.g. 1.0.138+) when writing protected `settings:/system/*` endpoints under `authMode = setData`.
public enum AmbeoAuth {
  public static let defaultUser = "user"
  public static let defaultSaltLength = 16

  /// Generates cryptographically random salt bytes.
  public static func randomSalt(length: Int = defaultSaltLength) -> Data {
    var bytes = [UInt8](repeating: 0, count: length)
    let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
    if status == errSecSuccess { return Data(bytes) }
    var rng = SystemRandomNumberGenerator()
    for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max, using: &rng) }
    return Data(bytes)
  }

  /// Builds the `Authorization` header value:
  /// `HMAC_SHA256 <base64(user)>.<base64(salt)>.<timestampMs>.<base64(hmac)>`
  ///
  /// Matches the AMBEO Webclient (`index.1.1.118.js`):
  /// - `hashedPassword = SHA256(saltBytes || UTF8(password))`
  /// - `dataToSign = "<user>.<saltB64>.<timestampMs>.<uri>[.<payload>]"`
  /// - `signature = HMAC-SHA256(key: hashedPassword, message: UTF8(dataToSign))`
  public static func authorizationHeader(
    uri: String,
    payload: String? = nil,
    user: String = defaultUser,
    password: String,
    salt: Data = randomSalt(),
    timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
  ) -> String {
    let saltB64 = salt.base64EncodedString()
    var saltedPassword = Data()
    saltedPassword.reserveCapacity(salt.count + password.utf8.count)
    saltedPassword.append(salt)
    saltedPassword.append(Data(password.utf8))
    let hashedPassword = Data(SHA256.hash(data: saltedPassword))

    let dataToSign: String
    if let payload, !payload.isEmpty {
      dataToSign = "\(user).\(saltB64).\(timestampMs).\(uri).\(payload)"
    } else {
      dataToSign = "\(user).\(saltB64).\(timestampMs).\(uri)"
    }

    let mac = HMAC<SHA256>.authenticationCode(
      for: Data(dataToSign.utf8),
      using: SymmetricKey(data: hashedPassword)
    )
    let sigB64 = Data(mac).base64EncodedString()
    let userB64 = Data(user.utf8).base64EncodedString()
    return "HMAC_SHA256 \(userB64).\(saltB64).\(timestampMs).\(sigB64)"
  }

  /// Serializes the JSON POST body expected by `/api/setData` for authenticated writes.
  public static func setDataPostBody(
    path: String,
    role: String = "value",
    valueJSON: String,
    platform: String = "browser"
  ) throws -> String {
    let valueObject = try JSONSerialization.jsonObject(with: Data(valueJSON.utf8))
    let body: [String: Any] = [
      "path": path, "platform": platform, "role": role, "value": valueObject,
    ]
    let data = try JSONSerialization.data(
      withJSONObject: body,
      options: [.sortedKeys, .withoutEscapingSlashes]
    )
    guard let string = String(data: data, encoding: .utf8) else {
      throw URLError(.cannotParseResponse)
    }
    return string
  }
}
