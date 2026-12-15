import AmbeoCore
import Testing

@testable import AmbeoCompanion

@Suite("Media Key Permission State") struct MediaKeyPermissionsTests {
  private func permissions(
    _ access: SystemControlAccess,
    _ tap: MediaKeyTapState
  ) -> MediaKeyPermissions {
    MediaKeyPermissions(systemControl: access, musicAutomation: .granted, mediaKeyTap: tap)
  }

  @Test("No control access needs setup and does not start the tap") func noAccess() {
    let state = permissions(.none, .unknown)
    #expect(!state.mediaKeysGranted)
    #expect(state.mediaKeysNeedAttention)
    #expect(!state.isGranted(.accessibility))
    #expect(!state.isWarning(.accessibility))
  }

  @Test("Full access counts as working unless macOS refused the tap") func fullAccess() {
    #expect(permissions(.full, .unknown).isGranted(.accessibility))
    #expect(permissions(.full, .installed).isGranted(.accessibility))
    let refused = permissions(.full, .failed)
    #expect(refused.mediaKeysGranted)
    #expect(refused.mediaKeysNeedAttention)
    #expect(!refused.isGranted(.accessibility))
    #expect(refused.isWarning(.accessibility))
    #expect(refused.statusLabel(for: .accessibility) == L10n.Permissions.mediaKeyTapFailed)
  }

  /// macOS 27.3 "Choose Apps": `AXIsProcessTrusted()` is true, but the tap may be refused.
  @Test("Per-app access is tried and only counts once the tap is installed") func limitedAccess() {
    let untried = permissions(.limited, .unknown)
    #expect(untried.mediaKeysGranted)
    #expect(!untried.mediaKeysNeedAttention)
    #expect(!untried.isGranted(.accessibility))
    #expect(untried.statusLabel(for: .accessibility) == L10n.Permissions.systemControlLimited)

    #expect(permissions(.limited, .installed).isGranted(.accessibility))

    let refused = permissions(.limited, .failed)
    #expect(refused.mediaKeysNeedAttention)
    #expect(refused.isWarning(.accessibility))
    #expect(refused.statusLabel(for: .accessibility) == L10n.Permissions.systemControlNeedsOverride)
  }
}
