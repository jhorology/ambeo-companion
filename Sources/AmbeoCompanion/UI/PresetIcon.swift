enum PresetIcon {
  static func systemName(for preset: String) -> String {
    switch preset.lowercased() {
    case "adaptive": return "wand.and.stars"
    case "music": return "music.note"
    case "movie": return "film"
    case "news": return "newspaper"
    case "sports": return "sportscourt"
    default: return "slider.horizontal.3"  // neutral
    }
  }
}
