# TEMPLATE ONLY — not the published cask.
#
# The published personal tap is
# https://github.com/narendran-kannan/homebrew-quietcontrol (Casks/quietcontrol.rb)
# and currently serves v1.0.0-rc.2 (Developer ID signed, notarized, stapled).
# This file keeps placeholder version/sha256 values as a starting point for
# future releases. It is for a PERSONAL TAP only: Homebrew 5+ requires
# Developer ID signing and notarization for the official homebrew/cask tap;
# rc.2 now meets that signing bar but is not submitted there (and
# --no-quarantine is deprecated). See
# docs/adr/0003-adhoc-github-website-distribution.md and
# packaging/homebrew/README.md.
#
# To update the personal tap for a future release:
#   1. Publish the public vX.Y.Z GitHub Release with QuietControl-X.Y.Z.dmg and
#      SHA256SUMS (see docs/RELEASING.md and docs/WEBSITE.md).
#   2. Set `version` in the tap's Casks/quietcontrol.rb to the released version
#      (no leading "v").
#   3. Replace `sha256` with the SHA-256 of QuietControl-X.Y.Z.dmg from
#      SHA256SUMS. Do NOT commit or submit placeholder checksums.
#   4. Validate the tap cask with `ruby -c Casks/quietcontrol.rb`, `brew style`
#      where available, and a functional
#      `brew install --cask narendran-kannan/quietcontrol/quietcontrol` /
#      `brew uninstall --cask quietcontrol` test; note that `brew audit` may
#      flag the unsigned ad-hoc build by design.
#   5. `livecheck` with `:github_latest` ignores GitHub pre-releases (like
#      rc.2); omit it for pre-releases and re-add it once a stable release
#      exists.
#
# Older/ad-hoc builds are NOT notarized and need the Gatekeeper workaround
# below. Release builds from v1.0.0-rc.2 onward are Developer ID signed,
# notarized, and stapled; adjust the caveat only when the release provenance
# is verified. Personal taps do not bypass macOS security checks.

cask "quietcontrol" do
  version "0.0.0"
  sha256 "REPLACE_WITH_DMG_SHA256"

  url "https://github.com/narendran-kannan/quietcontrol/releases/download/v#{version}/QuietControl-#{version}.dmg"
  name "QuietControl"
  desc "Unofficial menu-bar controller for Bose QuietComfort Ultra headphones and earbuds"
  homepage "https://github.com/narendran-kannan/quietcontrol"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"

  app "QuietControl.app"

  # The app is an LSUIElement menu-bar app with bundle id
  # io.github.narendran-kannan.quietcontrol. Launch at Login uses
  # SMAppService.mainApp; users should turn it off before uninstalling (see
  # caveats) because there is no cask login_item stanza for SMAppService.
  uninstall quit: "io.github.narendran-kannan.quietcontrol"

  # Paths verified against Sources/ and PRIVACY.md: local JSON settings live in
  # Application Support/QuietControl; widget-snapshot.json normally lives there
  # too, or in the App Group container if an entitled build ever uses it. There
  # are no app-created log files or UserDefaults/Preferences plist keys.
  zap trash: [
    "~/Library/Application Support/QuietControl",
    "~/Library/Group Containers/group.io.github.narendran-kannan.quietcontrol",
  ]

  caveats <<~EOS
    QuietControl is an unofficial, MIT-licensed project and is not affiliated
    with Bose Corporation. Only QC Ultra Headphones Gen 1 (0x4066, firmware
    1.6.7+g6ebabd2) is live-verified; Gen 2 and Earbuds 2 remain unverified.

    Before uninstalling, turn off Launch at Login in QuietControl's footer and
    remove QuietControl from System Settings > General > Login Items if it is
    still listed. Your local settings live under
    ~/Library/Application Support/QuietControl; `brew uninstall --zap` removes
    them when using the tap version of this cask.

    Gatekeeper note: releases from v1.0.0-rc.2 onward are Developer ID signed,
    notarized, and stapled by Apple, so Gatekeeper accepts them on personal
    Macs and managed Macs allowing App Store and identified developers.
    Older/ad-hoc releases (such as v1.0.0-rc.1) are NOT
    notarized and require Open Anyway or `xattr -dr com.apple.quarantine /Applications/QuietControl.app`
    only after verifying trust. This is a PERSONAL TAP cask, not part of
    official Homebrew, which requires Developer ID signing and notarization
    under Homebrew 5 policy. After downloading, verify SHA256SUMS. No
    --no-quarantine shortcut is provided. Newer Homebrew versions may require
    trusting this third-party tap before installing its casks. Do not disable
    Gatekeeper or SIP.
  EOS
end
