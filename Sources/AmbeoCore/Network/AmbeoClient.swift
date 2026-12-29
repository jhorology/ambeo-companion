import Foundation
import Logging

extension Notification.Name {
  public static let ambeoStatusDidChange = Notification.Name("ambeoStatusDidChange")
}

public actor AmbeoClient {
  /// Per-request timeout for calls that gate user-visible safety behaviour: mute / unmute, and the
  /// volume writes that apply or revert Atmos Boost. The session-wide `timeoutIntervalForRequest`
  /// is 10 s, which would let the soundbar stay muted well past the Stealth Rewind safety window,
  /// and would stretch app termination by tens of seconds when the device is unresponsive.
  public static let interactiveTimeout: TimeInterval = 2.0

  public let host: String
  private let session: URLSession
  private let decoder = JSONDecoder()

  public private(set) var state = AmbeoState()
  public private(set) var isInitialSyncCompleted = false

  /// Heterogeneous endpoint entries, keyed by path. Each path is registered once
  /// with a single payload type; mismatched reads are logged in `getValue` / `getEntry`.
  private var stateCache: [String: Any] = [:]
  /// Tracks the most-recently-observed value for each registered path.
  private var latestValues: [String: Any] = [:]
  private var registeredPaths: Set<String> = []
  private var stateUpdaters: [String: @Sendable (Any, inout AmbeoState) -> Void] = [:]
  /// Tracks values set locally by this client to suppress echo notifications from the pollQueue.
  private var expectedEchoValues: [String: Set<String>] = [:]

  private var updateHandlers: [String: (Data?) async throws -> Void] = [:]

  private var isObserving = false
  private var pollTask: Task<Void, Never>?
  private var isShutDown = false

  public func stopObserving() {
    isObserving = false
    pollTask?.cancel()
    pollTask = nil
  }

  /// Stops observing **and releases the session's resources**. A client that has been shut down is
  /// finished with: requests fail fast instead of reaching the network, and it must not be reused.
  /// Callers use this when they drop a client (reconnect, sleep, termination); `stopObserving()`
  /// alone stays available for callers that intend to keep the client alive.
  public func shutdown() {
    stopObserving()
    guard !isShutDown else { return }
    isShutDown = true
    // Without this, every reconnect leaves a URLSession and its connection pool behind.
    session.finishTasksAndInvalidate()
    Logger.network.info("AmbeoClient session invalidated for \(host).")
  }

  public init(host: String, configuration: URLSessionConfiguration = .default) {
    self.host = host
    let config = configuration
    config.timeoutIntervalForRequest = 10.0
    self.session = URLSession(configuration: config)
  }

  public func markInitialSyncCompleted() {
    isInitialSyncCompleted = true
    Logger.network.debug(
      "AmbeoClient initial sync marked as complete. Remote updates will trigger OSD."
    )
  }

  public func register<E: AmbeoEndpointProtocol>(_ endpoint: E) async {
    guard !registeredPaths.contains(endpoint.path) else { return }
    registeredPaths.insert(endpoint.path)
    stateUpdaters[endpoint.path] = { value, state in
      if let v = value as? E.Payload { endpoint.apply(v, to: &state) }
    }

    do {
      var components = URLComponents()
      components.scheme = "http"
      components.host = host
      components.path = "/api/getData"
      components.queryItems = [
        URLQueryItem(name: "path", value: endpoint.path),
        URLQueryItem(name: "roles", value: "@all"),
        URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
      ]

      guard let url = components.url else { return }
      let (data, _) = try await session.data(from: url)

      // Hardware returns single descriptor dictionary for roles=@all, but try both single & array
      let entry: AmbeoEntry<E>?
      if let single = try? decoder.decode(AmbeoEntry<E>.self, from: data) {
        entry = single
      } else if let arr = try? decoder.decode([AmbeoEntry<E>].self, from: data),
        let first = arr.first
      {
        entry = first
      } else {
        entry = nil
      }

      if let entry {
        stateCache[endpoint.path] = entry
        if let v = entry.value {
          latestValues[endpoint.path] = v
          updateState(path: endpoint.path, newValue: v)
        }
        Logger.network.debug(
          "Registered endpoint [\(endpoint.path)]: value=\(String(describing: entry.value))"
        )
      } else {
        let text = String(data: data, encoding: .utf8) ?? ""
        Logger.network.warning("Could not decode AmbeoEntry for [\(endpoint.path)]: \(text)")
      }
    } catch {
      Logger.network.error(
        "Initial fetch failed for \(endpoint.path): \(error.localizedDescription)"
      )
    }

    updateHandlers[endpoint.path] = { [weak self] itemValueData in
      await self?.applyPollUpdate(itemValueData, for: endpoint)
    }
  }

  private func applyPollUpdate<E: AmbeoEndpointProtocol>(
    _ itemValueData: Data?,
    for endpoint: E
  ) async {
    if let itemValueData {
      do {
        let container = try decoder.decode(AmbeoValueContainer<E.Payload>.self, from: itemValueData)
        notifyUpdate(path: endpoint.path, newValue: container.decodedValue)
        return
      } catch {
        Logger.network.warning(
          "Poll value decode failed for [\(endpoint.path)]: \(error.localizedDescription). Refetching."
        )
      }
    }
    // Fallback: re-fetch if itemValue is absent or decode failed
    if let refetched = await fetchDirectValue(for: endpoint) {
      notifyUpdate(path: endpoint.path, newValue: refetched)
    } else if itemValueData != nil {
      Logger.network.warning(
        "Poll update for [\(endpoint.path)] could not be decoded or refetched."
      )
    }
  }

  private func fetchDirectValue<E: AmbeoEndpointProtocol>(
    for endpoint: E,
    timeout: TimeInterval? = nil
  ) async -> E.Payload? {
    guard !isShutDown else { return nil }
    var components = URLComponents()
    components.scheme = "http"
    components.host = host
    components.path = "/api/getData"
    components.queryItems = [
      URLQueryItem(name: "path", value: endpoint.path), URLQueryItem(name: "roles", value: "@all"),
      URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
    ]
    guard let url = components.url else { return nil }
    var request = URLRequest(url: url)
    if let timeout { request.timeoutInterval = timeout }
    guard let (data, _) = try? await session.data(for: request) else { return nil }
    if let single = try? decoder.decode(AmbeoEntry<E>.self, from: data) {
      stateCache[endpoint.path] = single
      return single.value
    }
    if let entries = try? decoder.decode([AmbeoEntry<E>].self, from: data),
      let entry = entries.first
    {
      stateCache[endpoint.path] = entry
      return entry.value
    }
    return nil
  }

  private func updateState<V>(path: String, newValue: V) {
    latestValues[path] = newValue
    if let updater = stateUpdaters[path] { updater(newValue, &state) }
  }

  /// Distinguishes values whose descriptions collide across types, such as `Int(1)` and `"1"`.
  private func echoToken<V>(_ value: V) -> String { "\(type(of: value)):\(value)" }

  private func notifyUpdate<V>(path: String, newValue: V) {
    updateState(path: path, newValue: newValue)

    let notifPath = path
    let valStr = echoToken(newValue)
    let isEcho = expectedEchoValues[path]?.contains(valStr) == true
    if isEcho {
      expectedEchoValues[path]?.remove(valStr)
      if expectedEchoValues[path]?.isEmpty == true { expectedEchoValues.removeValue(forKey: path) }
    }
    let isExternal = isInitialSyncCompleted && !isEcho
    DispatchQueue.main.async {
      NotificationCenter.default.post(
        name: .ambeoStatusDidChange,
        object: nil,
        userInfo: ["path": notifPath, "isExternal": isExternal]
      )
    }
  }

  // MARK: - Polling Loop

  public func startObserving() async {
    // A shut-down client must never re-arm: its session is invalidated.
    guard !isShutDown, !isObserving, !registeredPaths.isEmpty else { return }
    isObserving = true

    pollTask?.cancel()
    pollTask = Task {
      Logger.network.info(
        "AMBEO event observation loop started for \(self.registeredPaths.count) paths."
      )
      var retryDelaySeconds: UInt64 = 3
      while isObserving, !self.isShutDown {
        guard let qId = await setupAmbeoSubscription() else {
          Logger.network.warning("Subscription failed. Retrying in \(retryDelaySeconds)s...")
          try? await Task.sleep(nanoseconds: retryDelaySeconds * 1_000_000_000)
          retryDelaySeconds = min(retryDelaySeconds * 2, 60)
          continue
        }

        while isObserving {
          var components = URLComponents()
          components.scheme = "http"
          components.host = host
          components.path = "/api/event/pollQueue"
          components.queryItems = [
            URLQueryItem(name: "queueId", value: qId), URLQueryItem(name: "timeout", value: "2000"),
            URLQueryItem(
              name: "_nocache",
              value: String(Int64(Date().timeIntervalSince1970 * 1000))
            ),
          ]

          guard let pollUrl = components.url else { break }

          var request = URLRequest(url: pollUrl)
          request.timeoutInterval = 30.0

          do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (400...599).contains(http.statusCode) {
              Logger.network.warning(
                "pollQueue failed with HTTP \(http.statusCode). Re-establishing queue in \(retryDelaySeconds)s..."
              )
              try? await Task.sleep(nanoseconds: retryDelaySeconds * 1_000_000_000)
              retryDelaySeconds = min(retryDelaySeconds * 2, 60)
              break
            }
            try await processPollResponse(data)
            retryDelaySeconds = 3
          } catch let error as URLError where error.code == .timedOut {
            // Long-poll timed out normally on server side; continue polling on existing queue
            continue
          } catch {
            Logger.network.notice(
              "Polling connection interrupted: \(error.localizedDescription). Reconnecting in \(retryDelaySeconds)s..."
            )
            try? await Task.sleep(nanoseconds: retryDelaySeconds * 1_000_000_000)
            retryDelaySeconds = min(retryDelaySeconds * 2, 60)
            break
          }
        }
      }
    }
  }

  // MARK: - Queue Setup

  private func setupAmbeoSubscription() async -> String? {
    do {
      let nocache = String(Int64(Date().timeIntervalSince1970 * 1000))

      var initComponents = URLComponents()
      initComponents.scheme = "http"
      initComponents.host = host
      initComponents.path = "/api/event/modifyQueue"
      initComponents.queryItems = [
        URLQueryItem(name: "queueId", value: ""), URLQueryItem(name: "subscribe", value: "[]"),
        URLQueryItem(name: "unsubscribe", value: "[]"),
        URLQueryItem(name: "_nocache", value: nocache),
      ]

      guard let initUrl = initComponents.url else { return nil }
      let (initData, _) = try await session.data(from: initUrl)

      let trimChars = CharacterSet(charactersIn: "\"").union(.whitespacesAndNewlines)
      guard let rawQId = String(data: initData, encoding: .utf8)?.trimmingCharacters(in: trimChars),
        !rawQId.isEmpty
      else { return nil }

      let pathsToSubscribe = Array(registeredPaths)
      let subscribeArray = pathsToSubscribe.map { ["path": $0, "type": "itemWithValue"] }
      let subscribeData = try JSONSerialization.data(withJSONObject: subscribeArray)
      let subscribeString = String(data: subscribeData, encoding: .utf8) ?? ""

      var regComponents = URLComponents()
      regComponents.scheme = "http"
      regComponents.host = host
      regComponents.path = "/api/event/modifyQueue"
      regComponents.queryItems = [
        URLQueryItem(name: "queueId", value: rawQId),
        URLQueryItem(name: "subscribe", value: subscribeString),
        URLQueryItem(name: "unsubscribe", value: "[]"),
        URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
      ]

      guard let regUrl = regComponents.url else { return nil }
      _ = try await session.data(from: regUrl)

      // Echoes of earlier sets will not arrive on a new queue. Stale tokens would hide a later
      // remote-control change to the same value, so drop them.
      expectedEchoValues.removeAll()
      Logger.network.info("Subscribed queue [\(rawQId)] to \(pathsToSubscribe.count) paths.")
      return rawQId

    } catch {
      Logger.network.error("setupAmbeoSubscription error: \(error.localizedDescription)")
      return nil
    }
  }

  private func processPollResponse(_ data: Data) async throws {
    if data.isEmpty || data == Data("[]".utf8) { return }
    guard let jsonArray = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
      !jsonArray.isEmpty
    else { return }

    for json in jsonArray {
      guard let path = json["path"] as? String,
        json["itemType"] == nil || json["itemType"] as? String == "update"
          || json["rowsType"] as? String == "update", let handler = updateHandlers[path]
      else { continue }

      let itemValueData: Data?
      if let itemValueDict = json["itemValue"] as? [String: Any] {
        do { itemValueData = try JSONSerialization.data(withJSONObject: itemValueDict) } catch {
          Logger.network.warning(
            "Failed to serialize itemValue for [\(path)]: \(error.localizedDescription)"
          )
          itemValueData = nil
        }
      } else {
        itemValueData = nil
      }
      do { try await handler(itemValueData) } catch {
        Logger.network.warning("Poll handler failed for [\(path)]: \(error.localizedDescription)")
      }
    }
  }

  public func getValue<E: AmbeoEndpointProtocol>(
    for endpoint: E,
    timeout: TimeInterval? = nil
  ) async -> E.Payload? {
    if let stored = latestValues[endpoint.path] {
      guard let latest = stored as? E.Payload else {
        Logger.network.error(
          "Cached value type mismatch for [\(endpoint.path)]: stored \(type(of: stored)), expected \(E.Payload.self)"
        )
        return nil
      }
      return latest
    }
    return await getEntry(for: endpoint, timeout: timeout)?.value
  }

  public func getEntry<E: AmbeoEndpointProtocol>(
    for endpoint: E,
    timeout: TimeInterval? = nil
  ) async -> AmbeoEntry<E>? {
    if stateCache[endpoint.path] == nil {
      if let value = await fetchDirectValue(for: endpoint, timeout: timeout) {
        updateState(path: endpoint.path, newValue: value)
      }
    }
    guard let cached = stateCache[endpoint.path] else { return nil }
    guard let entry = cached as? AmbeoEntry<E> else {
      Logger.network.error(
        "Cached entry type mismatch for [\(endpoint.path)]: stored \(type(of: cached))"
      )
      return nil
    }
    return entry
  }

  /// Sets a value on a device path. Automatically includes required `role=value` parameter and cache buster.
  public func set<E: AmbeoEndpointProtocol>(
    _ endpoint: E,
    valueJSON: String,
    role: String = "value",
    timeout: TimeInterval? = nil
  ) async throws {
    guard !isShutDown else { throw URLError(.cancelled) }
    var components = URLComponents()
    components.scheme = "http"
    components.host = host
    components.path = "/api/setData"
    components.queryItems = [
      URLQueryItem(name: "path", value: endpoint.path), URLQueryItem(name: "role", value: role),
      URLQueryItem(name: "value", value: valueJSON),
      URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
    ]

    guard let url = components.url else { return }
    var request = URLRequest(url: url)
    // AMBEO `/api/setData` takes the new value in the query string and expects GET.
    request.httpMethod = "GET"
    if let timeout { request.timeoutInterval = timeout }

    let (data, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      let body = String(data: data, encoding: .utf8) ?? ""
      Logger.network.error("setData error: HTTP \(http.statusCode): \(body)")
      throw URLError(.badServerResponse)
    } else {
      applyLocalWrite(endpoint, responseData: data, valueJSON: valueJSON)
    }
  }

  /// Sets a value on a potentially auth-protected endpoint (e.g. `settings:/system/maxIdleTime`).
  ///
  /// - When `password` is `nil`, sends an unauthenticated GET `/api/setData` so older firmware
  ///   without `authMode = setData` succeeds without prompting.
  /// - When `password` is provided, sends a POST `/api/setData` signed with the Webclient's
  ///   `HMAC_SHA256` `Authorization` header.
  /// - Throws `AmbeoClientError.authenticationRequired` when the device replies with HTTP 401/403.
  public func setAuthenticated<E: AmbeoEndpointProtocol>(
    _ endpoint: E,
    valueJSON: String,
    role: String = "value",
    password: String? = nil,
    timeout: TimeInterval? = nil
  ) async throws {
    guard !isShutDown else { throw URLError(.cancelled) }

    var request: URLRequest
    if let password {
      var components = URLComponents()
      components.scheme = "http"
      components.host = host
      components.path = "/api/setData"
      guard let url = components.url else { return }

      let payload = try AmbeoAuth.setDataPostBody(
        path: endpoint.path,
        role: role,
        valueJSON: valueJSON
      )
      let authHeader = AmbeoAuth.authorizationHeader(
        uri: url.absoluteString,
        payload: payload,
        password: password
      )
      request = URLRequest(url: url)
      request.httpMethod = "POST"
      request.httpBody = Data(payload.utf8)
      request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
      request.setValue("application/json, text/plain;q=0.1", forHTTPHeaderField: "Accept")
      request.setValue(authHeader, forHTTPHeaderField: "Authorization")
    } else {
      var components = URLComponents()
      components.scheme = "http"
      components.host = host
      components.path = "/api/setData"
      components.queryItems = [
        URLQueryItem(name: "path", value: endpoint.path), URLQueryItem(name: "role", value: role),
        URLQueryItem(name: "value", value: valueJSON),
        URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
      ]
      guard let url = components.url else { return }
      request = URLRequest(url: url)
      request.httpMethod = "GET"
    }
    if let timeout { request.timeoutInterval = timeout }

    let (data, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      let body = String(data: data, encoding: .utf8) ?? ""
      if http.statusCode == 401 || http.statusCode == 403 {
        Logger.network.notice(
          "setData authentication required on [\(endpoint.path)]: HTTP \(http.statusCode)"
        )
        throw AmbeoClientError.authenticationRequired
      }
      Logger.network.error("setData error on [\(endpoint.path)]: HTTP \(http.statusCode): \(body)")
      throw AmbeoClientError.httpError(statusCode: http.statusCode)
    }

    applyLocalWrite(endpoint, responseData: data, valueJSON: valueJSON)
  }

  /// Verifies that `password` is accepted by the soundbar's protected `webserver:changePassword`
  /// GET endpoint. Throws `AmbeoClientError.authenticationRequired` on HTTP 401/403.
  public func verifyPassword(
    _ password: String,
    user: String = AmbeoAuth.defaultUser,
    timeout: TimeInterval? = nil
  ) async throws {
    guard !isShutDown else { throw URLError(.cancelled) }
    var components = URLComponents()
    components.scheme = "http"
    components.host = host
    components.path = "/api/getData"
    components.queryItems = [
      URLQueryItem(name: "path", value: "webserver:changePassword"),
      URLQueryItem(name: "roles", value: "value"),
    ]
    guard let url = components.url else { return }

    let authHeader = AmbeoAuth.authorizationHeader(
      uri: url.absoluteString,
      user: user,
      password: password
    )
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.setValue(authHeader, forHTTPHeaderField: "Authorization")
    if let timeout { request.timeoutInterval = timeout }

    let (_, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      if http.statusCode == 401 || http.statusCode == 403 {
        throw AmbeoClientError.authenticationRequired
      }
      throw AmbeoClientError.httpError(statusCode: http.statusCode)
    }
  }

  /// Changes the soundbar's webserver password via `webserver:changePassword` (`role=activate`)
  /// using `HMAC_SHA256_AES256`, then verifies the new password immediately.
  public func changePassword(
    oldPassword: String,
    newPassword: String,
    user: String = AmbeoAuth.defaultUser,
    timeout: TimeInterval? = nil
  ) async throws {
    guard !isShutDown else { throw URLError(.cancelled) }
    var components = URLComponents()
    components.scheme = "http"
    components.host = host
    components.path = "/api/setData"
    guard let url = components.url else { return }

    let salt = AmbeoAuth.randomSalt()
    let key = AmbeoAuth.hashedPassword(password: oldPassword, salt: salt)
    let valueJSON = try AmbeoAuth.changePasswordValueJSON(
      user: user,
      oldPassword: oldPassword,
      newPassword: newPassword
    )
    let payload = try AmbeoAuth.setDataEncryptedPostBody(
      path: "webserver:changePassword",
      role: "activate",
      valueJSON: valueJSON,
      key: key
    )
    let authHeader = AmbeoAuth.authorizationHeader(
      uri: url.absoluteString,
      payload: payload,
      user: user,
      password: oldPassword,
      salt: salt,
      encrypted: true
    )

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.httpBody = Data(payload.utf8)
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/plain;q=0.1", forHTTPHeaderField: "Accept")
    request.setValue(authHeader, forHTTPHeaderField: "Authorization")
    if let timeout { request.timeoutInterval = timeout }

    let (_, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      if http.statusCode == 401 || http.statusCode == 403 {
        Logger.network.notice("Password change rejected: HTTP \(http.statusCode)")
        throw AmbeoClientError.authenticationRequired
      }
      Logger.network.error("Password change failed: HTTP \(http.statusCode)")
      throw AmbeoClientError.httpError(statusCode: http.statusCode)
    }

    try await verifyPassword(newPassword, user: user, timeout: timeout)
    Logger.network.info("Soundbar device password changed and verified.")
  }

  private func applyLocalWrite<E: AmbeoEndpointProtocol>(
    _ endpoint: E,
    responseData: Data,
    valueJSON: String
  ) {
    var updatedValue: E.Payload? = nil
    if let single = try? decoder.decode(AmbeoEntry<E>.self, from: responseData),
      let v = single.value
    {
      updatedValue = v
    } else if let container = try? decoder.decode(
      AmbeoValueContainer<E.Payload>.self,
      from: Data(valueJSON.utf8)
    ) {
      updatedValue = container.decodedValue
    }

    if let v = updatedValue {
      updateState(path: endpoint.path, newValue: v)
      expectedEchoValues[endpoint.path, default: []].insert(echoToken(v))
    }
  }

  /// Removes an offset using a fresh hardware read, including after a lost poll connection.
  /// False means no usable volume was fetched; callers must preserve their recovery ledger.
  public func removeVolumeBoost(_ amount: Int, timeout: TimeInterval? = nil) async throws -> Bool {
    guard amount > 0 else { return true }
    let endpoint = AmbeoEndpoint.Player.Volume()
    guard let current = await fetchDirectValue(for: endpoint, timeout: timeout),
      let entry = stateCache[endpoint.path] as? AmbeoEntry<AmbeoEndpoint.Player.Volume>
    else { return false }
    let volume = max(entry.edit?.min ?? 0, current - amount)
    try await set(endpoint, valueJSON: "{\"type\":\"i32_\",\"i32_\":\(volume)}", timeout: timeout)
    return true
  }

  /// Triggers an action on an AMBEO endpoint using `role=activate`.
  public func activate(path: String = "ui:/inputs/hdmiTv", valueJSON: String = "{}") async throws {
    var components = URLComponents()
    components.scheme = "http"
    components.host = host
    components.path = "/api/setData"
    components.queryItems = [
      URLQueryItem(name: "path", value: path), URLQueryItem(name: "role", value: "activate"),
      URLQueryItem(name: "value", value: valueJSON),
      URLQueryItem(name: "_nocache", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
    ]

    guard let url = components.url else { return }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"

    let (data, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      let body = String(data: data, encoding: .utf8) ?? ""
      Logger.network.error("activate error on [\(path)]: HTTP \(http.statusCode): \(body)")
      throw URLError(.badServerResponse)
    }
    Logger.network.info("Activated endpoint [\(path)] successfully.")
  }
}
