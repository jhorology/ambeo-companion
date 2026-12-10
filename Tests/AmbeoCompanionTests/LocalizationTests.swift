import AmbeoCore
import Foundation
import Observation
import Testing
import os

@testable import AmbeoCompanion

@Suite("Localization") struct LocalizationTests {
  private static let localizations = ["en", "ja"]

  private static func table(_ localization: String) throws -> [String: String] {
    let url = try #require(
      Bundle.module.url(
        forResource: "Localizable",
        withExtension: "strings",
        subdirectory: nil,
        localization: localization
      )
    )
    return try #require(NSDictionary(contentsOf: url) as? [String: String])
  }

  /// Keys passed to `tr(...)` in `L10n.swift`. Presets and AMBEO levels are built at runtime
  /// from `AmbeoEndpoint`, so they are checked separately.
  private static func referencedKeys() throws -> Set<String> {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
      "../../Sources/AmbeoCompanion/UI/L10n.swift"
    ).standardized
    let text = try String(contentsOf: source, encoding: .utf8)
    let regex = try Regex(#"tr\("([^"]+)""#)
    return Set(text.matches(of: regex).compactMap { $0.output[1].substring.map(String.init) })
  }

  @Test("Every localization defines the same keys", arguments: localizations) func keyParity(
    localization: String
  ) throws {
    let base = try Self.table("en")
    let table = try Self.table(localization)
    #expect(Set(table.keys) == Set(base.keys))
    #expect(table.values.allSatisfy { !$0.isEmpty })
  }

  @Test("Every key used by L10n exists", arguments: localizations) func referencedKeysExist(
    localization: String
  ) throws {
    let keys = try Self.referencedKeys()
    #expect(!keys.isEmpty)
    let missing = keys.subtracting(try Self.table(localization).keys)
    #expect(missing.isEmpty, "Missing in \(localization): \(missing.sorted())")
  }

  @Test("Every soundbar preset and AMBEO level has a translation", arguments: localizations)
  func soundbarValues(localization: String) throws {
    let table = try Self.table(localization)
    let presets = AmbeoEndpoint.Audio.Preset.allPresets.map { "preset.\($0)" }
    let levels = AmbeoEndpoint.Audio.AmbeoLevel.allLevels.map { "ambeoLevel.\($0)" }
    for key in presets + levels { #expect(table[key] != nil, "\(key) in \(localization)") }
  }

  @Test("A language override reads that localization regardless of the system order")
  func languageOverride() {
    func settingsTitle(_ language: AppLanguage) -> String {
      Localization.bundle(for: language).localizedString(
        forKey: "menu.settings",
        value: nil,
        table: nil
      )
    }
    #expect(settingsTitle(.en) == "Settings...")
    #expect(settingsTitle(.ja) == "設定…")
    #expect([settingsTitle(.en), settingsTitle(.ja)].contains(settingsTitle(.system)))
  }

  @Test("Reading an L10n string registers an observation that fires on a language change")
  func observation() {
    let changed = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
      _ = L10n.Menu.settings
    } onChange: {
      changed.withLock { $0 = true }
    }
    Localization.shared.apply(.system)
    #expect(changed.withLock { $0 })
  }

  @Test("The language setting defaults to system and survives unknown values")
  func languageDecoding() throws {
    func decode(_ json: String) throws -> AppLanguage {
      try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).language
    }
    #expect(try decode("{}") == .system)
    #expect(try decode(#"{"language":"ja"}"#) == .ja)
    #expect(try decode(#"{"language":"fr"}"#) == .system)
  }

  @MainActor @Test("The override is mirrored to AppleLanguages and cleared for system")
  func appleLanguagesMirror() throws {
    let suite = "LocalizationTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = AppSettingsStore(defaults: defaults, storageKey: "settings")

    store.applyAppleLanguages(.ja)
    #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String] == ["ja"])
    store.applyAppleLanguages(.system)
    #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil)
  }

  @Test("Format strings keep the same placeholders across localizations") func placeholders() throws
  {
    let regex = try Regex(#"%(?:\d+\$)?[@dlu]+"#)
    func placeholders(_ value: String) -> [String] {
      value.matches(of: regex).map { String(value[$0.range]) }
    }
    let base = try Self.table("en")
    for localization in Self.localizations {
      for (key, value) in try Self.table(localization) {
        #expect(placeholders(value) == placeholders(base[key] ?? ""), "\(key) in \(localization)")
      }
    }
  }
}
