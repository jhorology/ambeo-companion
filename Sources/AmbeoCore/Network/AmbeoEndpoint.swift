import Foundation

public protocol AmbeoEndpointProtocol: Sendable {
  associatedtype Payload: Decodable & Sendable
  associatedtype Edit: Decodable & Sendable
  var path: String { get }
  func apply(_ value: Payload, to state: inout AmbeoState)
}

public struct NoEdit: Decodable, Sendable { public init() {} }

public enum AmbeoEndpoint {
  public enum Player {
    public struct Volume: AmbeoEndpointProtocol {
      public typealias Payload = Int
      public let path = "player:volume"

      public struct Edit: Decodable, Sendable {
        @Stringified public var min: Int?
        @Stringified public var max: Int?
        @Stringified public var step: Int?

        enum CodingKeys: String, CodingKey { case min, max, step }

        /// Every key is decoded optionally. Firmware omits fields inside `edit`, and a required key
        /// would fail the whole entry, silently dropping callers to their fallback range.
        public init(from decoder: Decoder) throws {
          let container = try decoder.container(keyedBy: CodingKeys.self)
          _min = try container.decodeIfPresent(Stringified<Int>.self, forKey: .min) ?? Stringified()
          _max = try container.decodeIfPresent(Stringified<Int>.self, forKey: .max) ?? Stringified()
          _step =
            try container.decodeIfPresent(Stringified<Int>.self, forKey: .step) ?? Stringified()
        }
      }

      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.volume = value }
    }

    public struct Mute: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "settings:/mediaPlayer/mute"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.isMuted = value }
    }

    public struct PlayTime: AmbeoEndpointProtocol {
      public typealias Payload = Int64
      public typealias Edit = NoEdit
      public let path = "player:player/data/playTime"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {}
    }

    public struct PlayerData: AmbeoEndpointProtocol {
      public typealias Payload = AmbeoPlayerData
      public typealias Edit = NoEdit
      public let path = "player:player/data"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.playerState = value.state
        state.playerServiceID = value.serviceID
      }
    }
  }

  public enum Audio {
    public struct Preset: AmbeoEndpointProtocol {
      public typealias Payload = String
      public let path = "settings:/popcorn/audio/audioPresets/audioPreset"
      public static let allPresets: [String] = [
        "adaptive", "music", "movie", "news", "neutral", "sports",
      ]

      public struct Edit: Decodable, Sendable {
        public let enumPath: String?

        enum CodingKeys: String, CodingKey { case enumPath }

        /// Optional for the same reason as `Player.Volume.Edit`: a missing key must not fail the entry.
        public init(from decoder: Decoder) throws {
          let container = try decoder.container(keyedBy: CodingKeys.self)
          enumPath = try container.decodeIfPresent(String.self, forKey: .enumPath)
        }
      }

      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.preset = value
        if let level = state.ambeoLevels[value.lowercased()] { state.ambeoLevel = level }
      }
    }

    public struct AmbeoMode: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "settings:/popcorn/audio/ambeoModeStatus"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.isAmbeoMode = value }
    }

    public struct AmbeoLevel: AmbeoEndpointProtocol {
      public typealias Payload = String
      public typealias Edit = NoEdit
      public let path: String
      public let preset: String
      public static let allLevels: [String] = ["light", "standard", "boost"]

      public init(preset: String = "adaptive") {
        self.preset = preset
        self.path = "settings:/popcorn/audio/audioPresets/ambeoModeLevel_\(preset)"
      }
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        let presetName = self.preset.lowercased()
        state.ambeoLevels[presetName] = value
        if state.preset.lowercased() == presetName { state.ambeoLevel = value }
      }
    }

    public struct NightMode: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "settings:/popcorn/audio/nightModeStatus"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.isNightMode = value }
    }

    public struct VoiceEnhancement: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "settings:/popcorn/audio/voiceEnhancement"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.isVoiceEnhancement = value
      }
    }

    public struct EcoMode: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "uipopcorn:ecoModeState"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.isEcoMode = value }
    }

    public struct DecoderAudioFormat: AmbeoEndpointProtocol {
      public typealias Payload = AmbeoAudioFormat
      public typealias Edit = NoEdit
      public let path = "imx8af:decoderAudioFormat"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.audioFormat = value }
    }
  }

  public enum System {
    public struct PowerTarget: AmbeoEndpointProtocol {
      public typealias Payload = AmbeoPowerTarget
      public typealias Edit = NoEdit
      public let path = "powermanager:target"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.powerTarget = value }
    }

    public struct MaxIdleTime: AmbeoEndpointProtocol {
      public typealias Payload = Int
      public typealias Edit = NoEdit
      public let path = "settings:/system/maxIdleTime"
      public static let supportedValues: [Int] = [0, 300, 600, 900, 1800]
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) { state.maxIdleTime = value }
    }
  }

  public enum UI {
    public struct LedBarBrightness: AmbeoEndpointProtocol {
      public typealias Payload = Int
      public typealias Edit = Player.Volume.Edit
      public let path = "ui:/settings/interface/ledBrightness"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.ledBarBrightness = value
      }
    }

    public struct CodecLedBrightness: AmbeoEndpointProtocol {
      public typealias Payload = Int
      public typealias Edit = Player.Volume.Edit
      public let path = "ui:/settings/interface/codecLedBrightness"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.codecLedBrightness = value
      }
    }

    public struct AmbeoLogoBrightness: AmbeoEndpointProtocol {
      public typealias Payload = Int
      public typealias Edit = Player.Volume.Edit
      public let path = "ui:/settings/interface/ambeoSection/brightness"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.logoBrightness = value
      }
    }

    public struct AmbeoLogoState: AmbeoEndpointProtocol {
      public typealias Payload = Bool
      public typealias Edit = NoEdit
      public let path = "settings:/popcorn/ui/ledStatus"
      public init() {}
      public func apply(_ value: Payload, to state: inout AmbeoState) {
        state.isLogoLedEnabled = value
      }
    }
  }
}
