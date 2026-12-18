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
    "docs/adr/0003-adhoc-github-website-distribution.md",
    "docs/hardware-notes.md",
    "docs/RELEASING.md",
    "docs/VERIFYING_RELEASES.md",
    "docs/adr/0002-omit-sparkle-for-v1.md",
    "docs/release-notes/v1.0.0.md",
    "docs/release-notes/v1.0.0-rc.1.md",
    "packaging/homebrew/quietcontrol.rb",
    "packaging/homebrew/README.md",
    "scripts/bundle.sh",
    "scripts/check-imports.sh",
    "scripts/check-no-network.sh",
    "scripts/package-release.sh",
    "scripts/verify-release.sh",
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

  let readme = try #require(contentsByPath["README.md"])
  for link in [
    "docs/BMAP.md", "docs/HARDWARE_TESTING.md", "PRIVACY.md", "SECURITY.md",
    "CONTRIBUTING.md", "docs/COOKBOOK.md", "THIRD_PARTY_NOTICES.md",
    "CHANGELOG.md", "docs/RELEASING.md", "docs/VERIFYING_RELEASES.md",
    "docs/adr/0002-omit-sparkle-for-v1.md",
    "docs/adr/0003-adhoc-github-website-distribution.md",
    "docs/WEBSITE.md", "packaging/homebrew/README.md",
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
  ] {
    #expect(bundleScript.contains(token), "bundle.sh should contain \(token)")
  }

  let packageScript = try #require(contentsByPath["scripts/package-release.sh"])
  for token in [
    "hdiutil create", "ditto -c -k", "SHA256SUMS", "shasum -a 256 -c",
    "notarytool submit", "stapler staple", "stapler validate", "spctl -a -vv",
    "NOTARYTOOL_KEYCHAIN_PROFILE", "NOTARYTOOL_KEY_ID", "NOTARYTOOL_APPLE_ID",
    "NOT notarized", "partial notary", "Developer ID Application",
  ] {
    #expect(packageScript.contains(token), "package-release.sh should contain \(token)")
  }

  let verifyScript = try #require(contentsByPath["scripts/verify-release.sh"])
  for token in [
    "hdiutil attach", "hdiutil detach", "lipo -archs", "codesign --verify",
    "shasum -a 256 -c", "stapler validate", "--expect-notarized",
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

  let rcReleaseNotes = try #require(contentsByPath["docs/release-notes/v1.0.0-rc.1.md"])
  for token in [
    "1.0.0-rc.1", "2026-12-18", "ad-hoc", "not notarized", "SHA256SUMS",
    "Open Anyway", "0x4066", "0x4082", "0x4062", "#22", "#23",
  ] {
    #expect(rcReleaseNotes.contains(token), "v1.0.0-rc.1 release notes should mention \(token)")
  }
}
