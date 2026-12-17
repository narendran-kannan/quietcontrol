# TEMPLATE ONLY — not a final/submittable cask yet.
#
# QuietControl v1.0.0 has not been tagged or published. Before copying this
# file into a Homebrew tap or submitting it to homebrew/cask:
#   1. Publish the vX.Y.Z GitHub Release with QuietControl-X.Y.Z.dmg and
#      SHA256SUMS (see docs/RELEASING.md).
#   2. Replace `version` with the released version (no leading "v").
#   3. Replace `sha256` with the SHA-256 of QuietControl-X.Y.Z.dmg from
#      SHA256SUMS. Do NOT commit or submit placeholder checksums.
#   4. Run `brew audit --cask --strict ./quietcontrol.rb` and
#      `brew style ./quietcontrol.rb` against a real released artifact.
#
# The release must be universal and, ideally, Developer ID signed and notarized.
# If only an ad-hoc/unsigned build is published, keep the Gatekeeper caveats
# accurate and do not claim the app is notarized.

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

    Gatekeeper note: a Developer ID signed and notarized release passes
    Gatekeeper normally. An ad-hoc/unsigned build is NOT notarized; if macOS
    blocks it after a browser download, verify SHA256SUMS and use
    System Settings > Privacy & Security > Open Anyway (or
    `brew install --cask --no-quarantine quietcontrol` only after verifying the
    checksum). Rebuilding/re-signing an ad-hoc app changes its identity and may
    reset Bluetooth/Login Items permissions.
  EOS
end
