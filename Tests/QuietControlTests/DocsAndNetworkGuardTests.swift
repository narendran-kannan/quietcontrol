import Foundation
import Testing

/// QC-25: local-only network guard. Mirrors `scripts/check-no-network.sh`:
/// package/app sources must not reference network frameworks, network client
/// APIs, sockets, or telemetry/analytics SDKs, and remote URLs are allowed only
/// as the four static GitHub link constants in `AppPresentation.swift` (opened
/// in the browser on an explicit user click).
@Test func sourcesContainNoNetworkAPIsOrNonGitHubEndpoints() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let sources = repositoryRoot.appending(path: "Sources")
  let fileManager = FileManager.default
  guard
    let enumerator = fileManager.enumerator(
      at: sources,
      includingPropertiesForKeys: [.isRegularFileKey],
      options: [.skipsHiddenFiles]
    )
  else {
    Issue.record("Could not enumerate \(sources.path())")
    return
  }

  let forbiddenTokens = [
    "import Network", "import NetworkExtension", "import CFNetwork", "import WebKit",
    "URLSession", "URLSessionConfiguration", "URLRequest", "NWConnection", "NWListener",
    "NWBrowser", "NWPathMonitor", "nw_connection", "NSURLConnection", "CFSocket",
    "SCNetworkReachability", "CFHTTP", "WKWebView", "TelemetryDeck", "FirebaseAnalytics",
    "Sentry", "Amplitude", "Mixpanel", "PostHog", "GoogleAnalytics", "SegmentAnalytics",
    "CocoaLumberjack",
  ]
  let allowedURLs = [
    "https://github.com/narendran-kannan/quietcontrol",
    "https://github.com/narendran-kannan/quietcontrol/tree/main/docs",
    "https://github.com/narendran-kannan/quietcontrol/issues",
    "https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md",
  ]
  let allowedURLFile = "Sources/QuietControl/AppPresentation.swift"

  var scanned = 0
  for case let file as URL in enumerator where file.pathExtension == "swift" {
    scanned += 1
    let contents = try String(contentsOf: file, encoding: .utf8)
    let codeLines = contents
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
      .filter { line in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("/*")
          && !trimmed.hasPrefix("*")
      }
    let code = codeLines.joined(separator: "\n")
    let fileName = file.lastPathComponent

    for token in forbiddenTokens {
      let isImport = token.hasPrefix("import ")
      let matched: Bool
      if isImport {
        let framework = String(token.dropFirst("import ".count))
        matched = code.contains("import \(framework)")
      } else {
        // Word-ish boundary check so e.g. `audioSourcesMetadataTask` does not
        // match a generic token like `dataTask`.
        let pattern = "(^|[^A-Za-z0-9_])\(NSRegularExpression.escapedPattern(for: token))([^A-Za-z0-9_]|$)"
        matched = code.range(of: pattern, options: .regularExpression) != nil
      }
      #expect(!matched, "\(fileName) must not contain network/SDK token \(token)")
    }
    #expect(
      code.range(
        of: "(^|[^A-Za-z0-9_])socket[[:space:]]*\\(",
        options: .regularExpression
      ) == nil,
      "\(fileName) must not open sockets")

    let relativePath = "Sources/\(file.pathComponents.suffix(2).joined(separator: "/"))"
    let lines = codeLines
    for line in lines {
      var searchRange = line.startIndex..<line.endIndex
      while let match = line.range(of: "https?://", options: .regularExpression, range: searchRange) {
        let rest = line[match.lowerBound...]
        let allowedLine =
          relativePath == allowedURLFile
          && allowedURLs.contains(where: { rest.hasPrefix("\($0)\"") })
        #expect(
          allowedLine,
          "\(fileName) must not contain a remote endpoint outside the static GitHub link allowlist: \(line)")
        searchRange = match.upperBound..<line.endIndex
      }
    }
  }
  #expect(scanned > 0, "Expected Swift sources to be scanned")
}

/// QC-25: keep the maintained docs/templates present and cross-linked so the
/// protocol/privacy/security/contributor/hardware process does not regress.
@Test func requiredDocsAndTemplatesExistAndCoverKeyClaims() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let requiredFiles = [
    "README.md",
    "PRIVACY.md",
    "SECURITY.md",
    "CONTRIBUTING.md",
    "CODE_OF_CONDUCT.md",
    "THIRD_PARTY_NOTICES.md",
    "CHANGELOG.md",
    "LICENSE",
    "docs/BMAP.md",
    "docs/HARDWARE_TESTING.md",
    "docs/COOKBOOK.md",
    "docs/ARCHITECTURE.md",
    "docs/WEBSITE.md",
    "docs/APP_STORE.md",
    "docs/APP_STORE_SUBMISSION.md",
    "docs/APP_INTENTS.md",
    "docs/adr/0003-adhoc-github-website-distribution.md",
    "docs/hardware-notes.md",
    "docs/RELEASING.md",
    "docs/VERIFYING_RELEASES.md",
    "docs/adr/0002-omit-sparkle-for-v1.md",
    "docs/release-notes/v1.0.0.md",
    "docs/release-notes/v1.0.0-rc.1.md",
    "docs/release-notes/v1.0.0-rc.2.md",
    "packaging/homebrew/quietcontrol.rb",
    "packaging/homebrew/README.md",
    "packaging/appstore/PrivacyInfo.xcprivacy",
    "packaging/appstore/entitlements/QuietControl.appstore.entitlements",
    "packaging/appstore/entitlements/QuietControlWidget.appstore.entitlements",
    "packaging/appstore/entitlements/QuietControl.debug.entitlements",
    "packaging/appstore/entitlements/QuietControlWidget.debug.entitlements",
    "packaging/appstore/QuietControl-Info.plist",
    "packaging/appstore/QuietControlWidget-Info.plist",
    "packaging/appstore/ExportOptions.plist",
    "packaging/appstore/Assets.xcassets/AppIcon.appiconset/Contents.json",
    "packaging/appstore/Assets.xcassets/Contents.json",
    "QuietControl.xcodeproj/project.pbxproj",
    "QuietControl.xcodeproj/xcshareddata/xcschemes/QuietControl.xcscheme",
    "scripts/bundle.sh",
    "scripts/check-imports.sh",
    "scripts/check-no-network.sh",
    "scripts/package-release.sh",
    "scripts/verify-release.sh",
    "scripts/make-app-icon.sh",
    "scripts/render-app-icon.swift",
    "scripts/verify-appstore-archive.sh",
    ".github/workflows/ci.yml",
    ".github/workflows/release.yml",
    ".github/ISSUE_TEMPLATE/bug-report.md",
    ".github/ISSUE_TEMPLATE/hardware-report.md",
    ".github/ISSUE_TEMPLATE/feature-request.md",
    ".github/ISSUE_TEMPLATE/config.yml",
    ".github/pull_request_template.md",
  ]
  var contentsByPath: [String: String] = [:]
  for relativePath in requiredFiles {
    let url = repositoryRoot.appending(path: relativePath)
    let contents = try String(contentsOf: url, encoding: .utf8)
    #expect(!contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(relativePath) is empty")
    contentsByPath[relativePath] = contents
  }

  // Binary/asset app-icon artifacts (not UTF-8 text).
  let iconICNS = repositoryRoot.appending(path: "packaging/appstore/AppIcon.icns")
  let iconAttributes = try FileManager.default.attributesOfItem(atPath: iconICNS.path)
  #expect((iconAttributes[.size] as? NSNumber)?.intValue ?? 0 > 1024)
  let appIconSet = repositoryRoot.appending(path: "packaging/appstore/Assets.xcassets/AppIcon.appiconset")
  let iconPNGs = try FileManager.default.contentsOfDirectory(atPath: appIconSet.path)
    .filter { $0.hasSuffix(".png") }
  #expect(iconPNGs.count == 10, "AppIcon.appiconset should contain all 10 macOS icon PNGs")

  let readme = try #require(contentsByPath["README.md"])
  for link in [
    "docs/BMAP.md", "docs/HARDWARE_TESTING.md", "PRIVACY.md", "SECURITY.md",
    "CONTRIBUTING.md", "docs/COOKBOOK.md", "THIRD_PARTY_NOTICES.md",
    "CHANGELOG.md", "docs/RELEASING.md", "docs/VERIFYING_RELEASES.md",
    "docs/adr/0002-omit-sparkle-for-v1.md",
    "docs/adr/0003-adhoc-github-website-distribution.md",
    "docs/WEBSITE.md", "docs/APP_STORE.md", "packaging/homebrew/README.md",
  ] {
    #expect(readme.contains(link), "README.md should link \(link)")
  }
  for token in [
    "v1.0.0-rc.1", "Open Anyway", "tccutil",
    "Application Support/QuietControl", "Homebrew", "notarized",
  ] {
    #expect(readme.contains(token), "README.md should document release/install detail \(token)")
  }

  let bmap = try #require(contentsByPath["docs/BMAP.md"])
  for token in [
    "0x4066", "0x4082", "0x4062", "1.6.7+g6ebabd2", "31.10", "5.15", "5.6",
    "4.12", "4.8", "31.3", "0xFF", "FuncNotSupported", "hardware-unverified",
    "Hardware-verified", "simulated", "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8",
    "0000FEBE-0000-1000-8000-00805F9B34FB",
  ] {
    #expect(bmap.contains(token), "docs/BMAP.md should document \(token)")
  }

  let privacy = try #require(contentsByPath["PRIVACY.md"])
  for file in [
    "rules.json", "smart-eq.json", "hotkeys.json", "connection.json",
    "custom-eq-presets.json", "widget-snapshot.json",
  ] {
    #expect(privacy.contains(file), "PRIVACY.md should document \(file)")
  }
  #expect(privacy.contains("No network calls") || privacy.contains("no network"))
  #expect(privacy.contains("never written to disk or unified") || privacy.contains("No track metadata is stored"))

  let security = try #require(contentsByPath["SECURITY.md"])
  #expect(security.contains("security/advisories/new"))
  #expect(security.contains("No email address is provided") || security.contains("No email"))

  let contributing = try #require(contentsByPath["CONTRIBUTING.md"])
  for token in [
    "swift build", "swift test", "swift build -c release",
    "./scripts/bundle.sh --no-sign", "./scripts/check-no-network.sh",
    "Swift Testing", "THIRD_PARTY_NOTICES.md", "CODE_OF_CONDUCT.md",
  ] {
    #expect(contributing.contains(token), "CONTRIBUTING.md should mention \(token)")
  }

  let hardware = try #require(contentsByPath["docs/HARDWARE_TESTING.md"])
  for token in [
    "io.github.narendran-kannan.quietcontrol", "sanitize", "hardware-report.md",
    "RFCOMM", "Smart EQ", "Mac audio", "Earbuds", "Quiet", "Flat",
  ] {
    #expect(hardware.lowercased().contains(token.lowercased()), "HARDWARE_TESTING.md should mention \(token)")
  }

  // QC-26: release/packaging scripts, docs, workflow, ADR, and Homebrew template
  // must stay present and preserve the no-secret/no-network/signing guardrails.
  let bundleScript = try #require(contentsByPath["scripts/bundle.sh"])
  for token in [
    "--arch", "universal", "lipo -create", "lipo -archs", "COPYFILE_DISABLE=1",
    "SOURCE_DATE_EPOCH", "NSHumanReadableCopyright", "CFBundleShortVersionString",
    "quietcontrol", "http://www.apple.com/DTDs/PropertyList-1.0.dtd",
    "--app-store", "ITSAppUsesNonExemptEncryption", "NSBluetoothAlwaysUsageDescription",
    "QuietControlAppGroup", "QUIETCONTROL_APP_GROUP", "AppIcon.icns",
    "PrivacyInfo.xcprivacy", "QuietControlWidget.appstore.entitlements",
    "QuietControl.appstore.entitlements", "CFBundleIconFile",
  ] {
    #expect(bundleScript.contains(token), "bundle.sh should contain \(token)")
  }
  #expect(
    !bundleScript.contains("NSBluetoothPeripheralUsageDescription"),
    "bundle.sh must not emit the obsolete NSBluetoothPeripheralUsageDescription key")

  let appEntitlements = try #require(
    contentsByPath["packaging/appstore/entitlements/QuietControl.appstore.entitlements"])
  for token in [
    "com.apple.security.app-sandbox", "com.apple.security.device.bluetooth",
    "com.apple.security.application-groups", "$(QUIETCONTROL_APP_GROUP)",
  ] {
    #expect(appEntitlements.contains(token), "App Store app entitlements should contain \(token)")
  }
  for forbidden in [
    "com.apple.security.network.client", "com.apple.security.network.server",
    "com.apple.security.device.audio-input", "com.apple.security.device.microphone",
    "com.apple.security.automation.apple-events", "com.apple.security.files.",
  ] {
    #expect(
      !appEntitlements.contains(forbidden),
      "App Store app entitlements must not grant \(forbidden)")
  }
  let widgetEntitlements = try #require(
    contentsByPath["packaging/appstore/entitlements/QuietControlWidget.appstore.entitlements"])
  for token in [
    "com.apple.security.app-sandbox", "com.apple.security.application-groups",
    "$(QUIETCONTROL_APP_GROUP)",
  ] {
    #expect(widgetEntitlements.contains(token), "widget entitlements should contain \(token)")
  }
  #expect(!widgetEntitlements.contains("com.apple.security.device.bluetooth"))
  #expect(!widgetEntitlements.contains("com.apple.security.network.client"))

  let privacyManifest = try #require(contentsByPath["packaging/appstore/PrivacyInfo.xcprivacy"])
  for token in [
    "NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes",
    "NSPrivacyAccessedAPITypes",
  ] {
    #expect(privacyManifest.contains(token), "privacy manifest should contain \(token)")
  }

  let packageScript = try #require(contentsByPath["scripts/package-release.sh"])
  for token in [
    "hdiutil create", "ditto -c -k", "SHA256SUMS", "shasum -a 256 -c",
    "notarytool submit", "stapler staple", "stapler validate", "spctl -a -vv",
    "NOTARYTOOL_KEYCHAIN_PROFILE", "NOTARYTOOL_KEY_ID", "NOTARYTOOL_APPLE_ID",
    "NOT notarized", "partial notary", "Developer ID Application",
    "--key-id", "--issuer", "--key \"$NOTARYTOOL_KEY_PATH\"",
    "codesign --force --timestamp", "--context context:primary-signature",
    "codesign --verify --strict",
  ] {
    #expect(packageScript.contains(token), "package-release.sh should contain \(token)")
  }

  let verifyScript = try #require(contentsByPath["scripts/verify-release.sh"])
  for token in [
    "hdiutil attach", "hdiutil detach", "lipo -archs", "codesign --verify",
    "shasum -a 256 -c", "stapler validate", "--expect-notarized",
    "codesign --verify --strict",
  ] {
    #expect(verifyScript.contains(token), "verify-release.sh should contain \(token)")
  }

  let releaseWorkflow = try #require(contentsByPath[".github/workflows/release.yml"])
  for token in [
    "tags:", "\"v*\"", "workflow_dispatch", "contents: read", "contents: write",
    "environment: release", "package-release.sh", "verify-release.sh",
    "swift test", "check-no-network.sh", "lint-no-proprietary.sh",
    "actions/upload-artifact", "gh release create", "if: always()",
    "security delete-keychain", "base64 -D", "NOTARYTOOL_KEY_P8_BASE64",
    "publish:", "default: false", "Require public repository before publishing",
    "REPOSITORY_PRIVATE", "make it public",
  ] {
    #expect(releaseWorkflow.contains(token), "release.yml should contain \(token)")
  }
  for token in [
    "-----BEGIN", "ghp_", "github_pat_", "AKIA", "sk-", "BEGIN PRIVATE KEY",
  ] {
    #expect(!releaseWorkflow.contains(token), "release.yml must not contain hardcoded secret material (\(token))")
  }
  #expect(releaseWorkflow.contains("secrets."), "release.yml should source optional credentials from GitHub secrets")
  // Every action must be pinned to a full commit SHA (no floating tags).
  for line in releaseWorkflow.split(separator: "\n") {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("uses:") {
      #expect(
        line.range(of: #"@[0-9a-f]{40}(\s|$)"#, options: .regularExpression) != nil,
        "release.yml action must be pinned to a full commit SHA: \(line)")
    }
  }
  // Signing/notary secrets must only be available to the protected job.
  let releaseParts = releaseWorkflow.components(separatedBy: "\n  build-package:")
  #expect(releaseParts.count == 2, "release.yml should have a build-package job")
  if releaseParts.count == 2 {
    #expect(
      !releaseParts[0].contains("secrets."),
      "build-verify must not receive repository/environment secrets")
    let packageJob = releaseParts[1].components(separatedBy: "\n  publish-release:")[0]
    #expect(packageJob.contains("environment: release"), "build-package must use the protected release environment")
    #expect(packageJob.contains("secrets.MACOS_CERTIFICATE_P12_BASE64"))
    #expect(packageJob.contains("secrets.NOTARYTOOL_KEY_P8_BASE64"))
    #expect(releaseParts[0].contains("--app-store"), "build-verify should smoke-test the App Store layout")
  }
  let ciWorkflow = try #require(contentsByPath[".github/workflows/ci.yml"])
  for line in ciWorkflow.split(separator: "\n") {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("uses:") {
      #expect(
        line.range(of: #"@[0-9a-f]{40}(\s|$)"#, options: .regularExpression) != nil,
        "ci.yml action must be pinned to a full commit SHA: \(line)")
    }
  }
  for token in [
    "--app-store", "QuietControlAppGroup", "PrivacyInfo.xcprivacy",
    "xcodebuild", "QuietControl.xcodeproj", "Metadata.appintents",
    "QuietControl.xcarchive",
  ] {
    #expect(ciWorkflow.contains(token), "CI should smoke-test Xcode/App Store token \(token)")
  }

  let pbxproj = try #require(contentsByPath["QuietControl.xcodeproj/project.pbxproj"])
  for token in [
    "QuietControlWidget.appex", "com.apple.product-type.app-extension",
    "EXTRACT_APP_INTENTS_METADATA = YES", "Assets.xcassets", "PrivacyInfo.xcprivacy",
    "QuietControlAutomation", "BmapRFCOMM", "CODE_SIGN_ENTITLEMENTS",
    "QUIETCONTROL_APP_GROUP", "QuietControl-Info.plist",
    "QuietControlWidget-Info.plist", "QuietControlWidget.debug.entitlements",
    "QuietControl.appstore.entitlements", "Embed Foundation Extensions",
    "Sources/QuietControl", "Sources/QuietControlWidget",
  ] {
    #expect(pbxproj.contains(token), "Xcode project should reference \(token)")
  }
  let xcscheme = try #require(
    contentsByPath["QuietControl.xcodeproj/xcshareddata/xcschemes/QuietControl.xcscheme"])
  #expect(xcscheme.contains("QuietControl.app"))
  #expect(xcscheme.contains("QuietControl.xcodeproj"))
  let xcodeAppInfo = try #require(contentsByPath["packaging/appstore/QuietControl-Info.plist"])
  for token in [
    "ITSAppUsesNonExemptEncryption", "NSBluetoothAlwaysUsageDescription",
    "QuietControlAppGroup", "$(QUIETCONTROL_APP_GROUP)", "$(MARKETING_VERSION)",
    "$(CURRENT_PROJECT_VERSION)", "quietcontrol", "LSUIElement",
  ] {
    #expect(xcodeAppInfo.contains(token), "Xcode app Info.plist should contain \(token)")
  }
  #expect(!xcodeAppInfo.contains("NSBluetoothPeripheralUsageDescription"))
  let xcodeWidgetInfo = try #require(
    contentsByPath["packaging/appstore/QuietControlWidget-Info.plist"])
  for token in [
    "com.apple.widgetkit-extension", "QuietControlAppGroup",
    "$(QUIETCONTROL_APP_GROUP)", "$(MARKETING_VERSION)",
  ] {
    #expect(xcodeWidgetInfo.contains(token), "Xcode widget Info.plist should contain \(token)")
  }
  let debugAppEntitlements = try #require(
    contentsByPath["packaging/appstore/entitlements/QuietControl.debug.entitlements"])
  #expect(debugAppEntitlements.contains("com.apple.security.app-sandbox"))
  #expect(debugAppEntitlements.contains("com.apple.security.device.bluetooth"))
  #expect(!debugAppEntitlements.contains("com.apple.security.application-groups"))
  let debugWidgetEntitlements = try #require(
    contentsByPath["packaging/appstore/entitlements/QuietControlWidget.debug.entitlements"])
  #expect(debugWidgetEntitlements.contains("com.apple.security.app-sandbox"))
  #expect(!debugWidgetEntitlements.contains("com.apple.security.application-groups"))
  #expect(!debugWidgetEntitlements.contains("com.apple.security.device.bluetooth"))
  let l10n = try String(
    contentsOf: repositoryRoot.appending(path: "Sources/QuietControl/L10n.swift"), encoding: .utf8)
  #expect(l10n.contains("#if SWIFT_PACKAGE"), "L10n must gate Bundle.module for Xcode builds")
  #expect(l10n.contains("Bundle.module"))

  let appIntentsDoc = try #require(contentsByPath["docs/APP_INTENTS.md"])
  for token in [
    "QuietControl.xcodeproj", "Metadata.appintents", "SetEQPresetIntent",
    "xcodebuild", "appintentsmetadataprocessor", "10 discoverable actions",
    "nine App Shortcut phrases", "CODE_SIGNING_ALLOWED=NO",
  ] {
    #expect(appIntentsDoc.contains(token), "docs/APP_INTENTS.md should cover \(token)")
  }

  let exportOptions = try #require(contentsByPath["packaging/appstore/ExportOptions.plist"])
  for token in ["app-store-connect", "QPKM2TY7ZQ", "signingStyle", "teamID"] {
    #expect(exportOptions.contains(token), "ExportOptions.plist should contain \(token)")
  }
  let appStoreVerifier = try #require(contentsByPath["scripts/verify-appstore-archive.sh"])
  for token in [
    "Apple Distribution", "com.apple.security.app-sandbox",
    "com.apple.security.device.bluetooth", "com.apple.security.application-groups",
    "com.apple.security.network.client", "Metadata.appintents",
    "embedded.provisionprofile", "QuietControlWidget.appex",
  ] {
    #expect(appStoreVerifier.contains(token), "App Store archive verifier should check \(token)")
  }
  let submissionDoc = try #require(contentsByPath["docs/APP_STORE_SUBMISSION.md"])
  for token in [
    "group.io.github.narendran-kannan.quietcontrol",
    "io.github.narendran-kannan.quietcontrol.widget",
    "Apple Distribution", "Mac Installer Distribution", "App Store Connect",
    "Data Not Collected", "verify-appstore-archive.sh", "ExportOptions.plist",
    "QuietControl", "Bose", "QuietComfort", "Hardware demo video",
  ] {
    #expect(submissionDoc.contains(token), "APP_STORE_SUBMISSION.md should cover \(token)")
  }

  let appStoreDoc = try #require(contentsByPath["docs/APP_STORE.md"])
  for token in [
    "Mac App Store", "Apple Developer Program", "Developer ID", "App Review",
    "5.2.1", "5.2.2", "Data Not Collected", "privacy policy", "Xcode",
    "Apple Distribution", "Mac Installer Distribution", "VirtualHeadphone",
    "Bose", "QuietComfort", "--app-store", "QUIETCONTROL_APP_GROUP", "0600",
    "environment", "Blocked", "Fixed", "Review preparation",
    "QuietControl.xcodeproj", "Metadata.appintents",
  ] {
    #expect(appStoreDoc.contains(token), "docs/APP_STORE.md should cover \(token)")
  }

  let changelog = try #require(contentsByPath["CHANGELOG.md"])
  for token in [
    "[Unreleased]", "[1.0.0-rc.1]", "2026-12-18", "release candidate",
    "NOT notarized", "0x4066", "0x4082", "0x4062", "1.6.7+g6ebabd2",
    "#22", "#23", "Hardware-unverified", "Sparkle",
  ] {
    #expect(changelog.contains(token), "CHANGELOG.md should mention \(token)")
  }

  let adr0002 = try #require(contentsByPath["docs/adr/0002-omit-sparkle-for-v1.md"])
  let excludedLegacyName = ["ANC", "Buddy"].joined()
  for token in [
    "Sparkle", "EdDSA", "appcast", excludedLegacyName,
    "io.github.narendran-kannan.quietcontrol", "GitHub Releases", "Homebrew",
  ] {
    #expect(adr0002.contains(token), "ADR 0002 should mention \(token)")
  }

  let releasing = try #require(contentsByPath["docs/RELEASING.md"])
  for token in [
    "Developer ID", "notarytool", "stapler", "vX.Y.Z", "Homebrew",
    "environment", "MACOS_CERTIFICATE_P12_BASE64", "NOTARYTOOL_KEY_ID",
    "partial", "notarized", "reproducibility", "rollback",
  ] {
    #expect(releasing.lowercased().contains(token.lowercased()), "RELEASING.md should mention \(token)")
  }

  let verifying = try #require(contentsByPath["docs/VERIFYING_RELEASES.md"])
  for token in [
    "shasum -a 256 -c", "lipo -archs", "plutil -lint", "codesign --verify",
    "stapler validate", "spctl -a -vv", "Open Anyway", "quarantine", "tccutil",
    "clean-Mac", "Reproducibility limitations",
  ] {
    #expect(verifying.lowercased().contains(token.lowercased()), "VERIFYING_RELEASES.md should mention \(token)")
  }

  let cask = try #require(contentsByPath["packaging/homebrew/quietcontrol.rb"])
  for token in [
    "TEMPLATE ONLY", "REPLACE_WITH_DMG_SHA256", "cask \"quietcontrol\"",
    "livecheck", "uninstall", "zap trash", "Application Support/QuietControl",
    "io.github.narendran-kannan.quietcontrol", "Gatekeeper",
    "PERSONAL TAP", "homebrew/cask", "Homebrew 5", "NOT\n    notarized",
    "Open Anyway",
  ] {
    #expect(cask.contains(token), "Homebrew cask template should contain \(token)")
  }
  #expect(cask.contains("Not affiliated") || cask.contains("not affiliated"))
  #expect(
    !cask.contains("brew install --cask --no-quarantine"),
    "Homebrew template must not recommend the deprecated --no-quarantine workaround")

  let adr0003 = try #require(
    contentsByPath["docs/adr/0003-adhoc-github-website-distribution.md"])
  for token in [
    "ad-hoc", "GitHub Releases", "personal website", "Homebrew 5",
    "personal", "not notarized", "WEBSITE.md", "Developer ID",
    "io.github.narendran-kannan.quietcontrol",
  ] {
    #expect(adr0003.contains(token), "ADR 0003 should mention \(token)")
  }

  let website = try #require(contentsByPath["docs/WEBSITE.md"])
  for token in [
    "GitHub Releases", "SHA256SUMS", "shasum -a 256 -c SHA256SUMS",
    "Open Anyway", "xattr -dr com.apple.quarantine", "Gen 1", "0x4066",
    "not notarized", "Homebrew",
  ] {
    #expect(website.contains(token), "website snippet should mention \(token)")
  }

  let releaseNotes = try #require(contentsByPath["docs/release-notes/v1.0.0.md"])
  for token in ["Draft", "0x4066", "0x4082", "0x4062", "#22", "#23", "notarized"] {
    #expect(releaseNotes.contains(token), "v1.0.0 draft release notes should mention \(token)")
  }

  let rc2ReleaseNotes = try #require(contentsByPath["docs/release-notes/v1.0.0-rc.2.md"])
  for token in [
    "1.0.0-rc.2", "2026-12-30", "Developer ID", "notarized", "stapled",
    "QPKM2TY7ZQ", "SHA256SUMS", "source=Notarized Developer ID", "0x4066",
    "0x4082", "0x4062", "#22", "#23", "Mac App Store",
  ] {
    #expect(rc2ReleaseNotes.contains(token), "v1.0.0-rc.2 release notes should mention \(token)")
  }

  let rcReleaseNotes = try #require(contentsByPath["docs/release-notes/v1.0.0-rc.1.md"])
  for token in [
    "1.0.0-rc.1", "2026-12-18", "ad-hoc", "not notarized", "SHA256SUMS",
    "Open Anyway", "0x4066", "0x4082", "0x4062", "#22", "#23",
  ] {
    #expect(rcReleaseNotes.contains(token), "v1.0.0-rc.1 release notes should mention \(token)")
  }
}
