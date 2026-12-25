import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Errors returned by authenticated or strict `AmbeoClient` writes.
public enum AmbeoClientError: Error, Equatable, Sendable {
  /// The soundbar rejected the request with HTTP 401 or 403.
  case authenticationRequired
  /// The soundbar returned another non-2xx HTTP status code.
  case httpError(statusCode: Int)
  /// Local AES-256-CBC encryption failed.
  case encryptionFailed
}

/// Implements the StreamSDK Webclient `HMAC_SHA256` / `HMAC_SHA256_AES256` authentication scheme
/// required by AMBEO firmware (e.g. 1.0.138+) when accessing protected endpoints under
/// `settings:/webserver/authMode = setData`.
public enum AmbeoAuth {
  public static let defaultUser = "user"
  public static let defaultSaltLength = 16
  public static let minPasswordLength = 8
  public static let maxPasswordLength = 128

  /// Generates cryptographically random bytes (used for salts and AES-CBC IVs).
  public static func randomSalt(length: Int = defaultSaltLength) -> Data {
    var bytes = [UInt8](repeating: 0, count: length)
    let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
    if status == errSecSuccess { return Data(bytes) }
    var rng = SystemRandomNumberGenerator()
    for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max, using: &rng) }
    return Data(bytes)
  }

  /// Derives the 32-byte key used for both HMAC-SHA256 signing and AES-256-CBC payload encryption:
  /// `SHA256(saltBytes || UTF8(password))`.
  public static func hashedPassword(password: String, salt: Data) -> Data {
    var saltedPassword = Data()
    saltedPassword.reserveCapacity(salt.count + password.utf8.count)
    saltedPassword.append(salt)
    saltedPassword.append(Data(password.utf8))
    return Data(SHA256.hash(data: saltedPassword))
  }

  /// Encrypts `plaintext` with AES-256-CBC (PKCS#7 padding) and returns `base64(iv || ciphertext)`,
  /// matching the AMBEO Webclient's `EncryptAesCbc`.
  public static func encryptAES256CBC(
    plaintext: String,
    key: Data,
    iv: Data = randomSalt(length: kCCBlockSizeAES128)
  ) throws -> String {
    guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else {
      throw AmbeoClientError.encryptionFailed
    }
    let input = Data(plaintext.utf8)
    let outCapacity = input.count + kCCBlockSizeAES128
    var outBytes = [UInt8](repeating: 0, count: outCapacity)
    var numBytesEncrypted = 0

    let status = key.withUnsafeBytes { keyBuf in
      iv.withUnsafeBytes { ivBuf in
        input.withUnsafeBytes { inBuf in
          CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            keyBuf.baseAddress,
            key.count,
            ivBuf.baseAddress,
            inBuf.baseAddress,
            input.count,
            &outBytes,
            outCapacity,
            &numBytesEncrypted
          )
        }
      }
    }

    guard status == kCCSuccess else { throw AmbeoClientError.encryptionFailed }

    var combined = Data()
    combined.reserveCapacity(iv.count + numBytesEncrypted)
    combined.append(iv)
    combined.append(contentsOf: outBytes.prefix(numBytesEncrypted))
    return combined.base64EncodedString()
  }

  /// Decrypts a `base64(iv || ciphertext)` payload produced by `encryptAES256CBC`.
  public static func decryptAES256CBC(ciphertextBase64: String, key: Data) throws -> String {
    guard key.count == kCCKeySizeAES256, let combined = Data(base64Encoded: ciphertextBase64),
      combined.count > kCCBlockSizeAES128
    else { throw AmbeoClientError.encryptionFailed }

    let iv = combined.prefix(kCCBlockSizeAES128)
    let ciphertext = combined.dropFirst(kCCBlockSizeAES128)
    let outCapacity = ciphertext.count + kCCBlockSizeAES128
    var outBytes = [UInt8](repeating: 0, count: outCapacity)
    var numBytesDecrypted = 0

    let status = key.withUnsafeBytes { keyBuf in
      iv.withUnsafeBytes { ivBuf in
        ciphertext.withUnsafeBytes { inBuf in
          CCCrypt(
            CCOperation(kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            keyBuf.baseAddress,
            key.count,
            ivBuf.baseAddress,
            inBuf.baseAddress,
            ciphertext.count,
            &outBytes,
            outCapacity,
            &numBytesDecrypted
          )
        }
      }
    }

    guard status == kCCSuccess,
      let text = String(data: Data(outBytes.prefix(numBytesDecrypted)), encoding: .utf8)
    else { throw AmbeoClientError.encryptionFailed }
    return text
  }

  /// Builds the `Authorization` header value:
  /// `<HMAC_SHA256 | HMAC_SHA256_AES256> <base64(user)>.<base64(salt)>.<timestampMs>.<base64(hmac)>`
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
    timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
    encrypted: Bool = false
  ) -> String {
    let saltB64 = salt.base64EncodedString()
    let key = hashedPassword(password: password, salt: salt)

    let dataToSign: String
    if let payload, !payload.isEmpty {
      dataToSign = "\(user).\(saltB64).\(timestampMs).\(uri).\(payload)"
    } else {
      dataToSign = "\(user).\(saltB64).\(timestampMs).\(uri)"
    }

    let mac = HMAC<SHA256>.authenticationCode(
      for: Data(dataToSign.utf8),
      using: SymmetricKey(data: key)
    )
    let sigB64 = Data(mac).base64EncodedString()
    let userB64 = Data(user.utf8).base64EncodedString()
    let scheme = encrypted ? "HMAC_SHA256_AES256" : "HMAC_SHA256"
    return "\(scheme) \(userB64).\(saltB64).\(timestampMs).\(sigB64)"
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

  /// Serializes the JSON POST body for `/api/setData` with `value` encrypted via AES-256-CBC
  /// (`HMAC_SHA256_AES256`), as required by protected endpoints like `webserver:changePassword`.
  public static func setDataEncryptedPostBody(
    path: String,
    role: String = "value",
    valueJSON: String,
    key: Data,
    iv: Data = randomSalt(length: kCCBlockSizeAES128),
    platform: String = "browser"
  ) throws -> String {
    let encryptedValue = try encryptAES256CBC(plaintext: valueJSON, key: key, iv: iv)
    let body: [String: Any] = [
      "path": path, "platform": platform, "role": role, "value": encryptedValue,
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

  /// Serializes the `webserver:changePassword` action payload JSON.
  public static func changePasswordValueJSON(
    user: String = defaultUser,
    oldPassword: String,
    newPassword: String
  ) throws -> String {
    let payload: [String: String] = [
      "name": user, "newPassword": newPassword, "oldPassword": oldPassword,
    ]
    let data = try JSONSerialization.data(
      withJSONObject: payload,
      options: [.sortedKeys, .withoutEscapingSlashes]
    )
    guard let string = String(data: data, encoding: .utf8) else {
      throw URLError(.cannotParseResponse)
    }
    return string
  }
}
