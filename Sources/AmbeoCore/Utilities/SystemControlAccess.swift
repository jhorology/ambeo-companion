@preconcurrency import ApplicationServices
import Darwin
import Foundation

/// How far the user has let this process control the Mac. A consuming `CGEventTap` needs this
/// (TCC's Accessibility/PostEvent service).
///
/// From macOS 27.3 the service is listed as "System & App Protection Override", and the user can
/// allow either every app ("Override System Protections") or only chosen apps ("Choose Apps").
/// `AXIsProcessTrusted()` then returns true for either choice, so it no longer proves that an
/// event tap can be created.
public enum SystemControlAccess: Equatable, Sendable {
  /// Trusted for all applications. Before macOS 27.3 this is the only granted state.
  case full
  /// macOS 27.3 or later: allowed to control only the apps the user chose.
  case limited
  case none

  public static func current() -> Self {
    guard AXIsProcessTrusted() else { return .none }
    guard let options = allApplicationsCheckOptions(prompt: false) else { return .full }
    return AXIsProcessTrustedWithOptions(options) ? .full : .limited
  }

  /// Asks macOS to let this process control all applications, where macOS supports asking.
  /// Returns whether access is already full. The prompt is not guaranteed to appear, so the
  /// caller should still lead the user to System Settings.
  @discardableResult public static func requestFullAccess() -> Bool {
    guard let options = allApplicationsCheckOptions(prompt: true) else { return false }
    return AXIsProcessTrustedWithOptions(options)
  }

  /// Whether macOS distinguishes full from per-app access (macOS 27.3 and later).
  public static var supportsPerAppAccess: Bool { targetKeys != nil }

  // The macOS 27.3 constants are looked up at run time so the package still builds with older
  // SDKs and runs on older systems. Immutable CFStrings, so sharing them across threads is safe.
  nonisolated(unsafe) private static let targetKeys:
    (option: CFString, allApplications: CFString)? = {
      guard #available(macOS 27.3, *),
        let option = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
        let allApplications = constant("kAXTrustedCheckTargetAllApplications")
      else { return nil }
      return (option, allApplications)
    }()

  private static func constant(_ name: String) -> CFString? {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return symbol.assumingMemoryBound(to: CFString?.self).pointee
  }

  private static func allApplicationsCheckOptions(prompt: Bool) -> CFDictionary? {
    guard let targetKeys else { return nil }
    let options: [CFString: Any] = [
      targetKeys.option: targetKeys.allApplications,
      kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt,
    ]
    return options as CFDictionary
  }
}
