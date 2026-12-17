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
    "LICENSE",
    "docs/BMAP.md",
    "docs/HARDWARE_TESTING.md",
    "docs/COOKBOOK.md",
    "docs/ARCHITECTURE.md",
    "docs/hardware-notes.md",
    "scripts/check-no-network.sh",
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
  ] {
    #expect(readme.contains(link), "README.md should link \(link)")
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
}
