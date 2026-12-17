import Foundation

/// Listening-mode targets accepted by the `quietcontrol://` URL scheme and CLI.
///
/// Kept independent of `BmapSession` so this module stays Foundation-only; the
/// app maps these values onto `ListeningModePreset` at the routing boundary.
public enum AutomationMode: String, CaseIterable, Equatable, Hashable, Sendable {
  case quiet
  case aware
  case immersion

  public init?(name: String) {
    self.init(rawValue: name.lowercased())
  }

  public var identifier: String { rawValue }
}

/// Typed result of parsing a `quietcontrol://` URL.
///
/// Grammar (all scheme/host/mode names are matched case-insensitively):
/// - `quietcontrol://mode/quiet|aware|immersion` — optional query
///   `announce=1` or `announce=0`. An absent `announce` means `false`.
///   One optional trailing slash is tolerated. Unknown query parameters are
///   ignored for forward compatibility. Repeated `announce` parameters are
///   accepted when they agree; conflicting or invalid values (anything other
///   than exact `0`/`1`, an empty value, a bare `?announce`) make the URL
///   malformed so it is rejected and logged instead of silently switching.
/// - `quietcontrol://status` — opens the panel / refreshes status. An empty
///   path or `/` is accepted; any non-empty extra path is unknown. Query
///   parameters are ignored.
/// - `quietcontrol://cycle` — advances the confirmed listening mode through
///   Quiet → Aware → Immersion. Empty path or `/` only; unknown current modes
///   (including modified `0xFF`) are reported as errors rather than guessed.
/// - Future namespaces `eq`, `immersive`, and `rule` parse as `.unsupported`
///   (never executed by this version).
/// - Unknown hosts, unknown modes/mode paths, missing hosts, other schemes,
///   userinfo/ports, and malformed percent-encoding never become commands.
public enum ControlURLParseResult: Equatable, Sendable {
  case mode(AutomationMode, announce: Bool)
  case status
  case cycle
  case unsupported(namespace: String)
  case unknown(reason: String)
  case malformed(reason: String)

  /// Whether this result maps to an action this version understands.
  public var isRecognized: Bool {
    switch self {
    case .mode, .status, .cycle:
      return true
    case .unsupported, .unknown, .malformed:
      return false
    }
  }

  /// Short human-readable description for logs and CLI errors.
  public var rejectionDescription: String? {
    switch self {
    case .mode, .status, .cycle:
      return nil
    case .unsupported(let namespace):
      return "URL intent '\(namespace)' is not supported in this version"
    case .unknown(let reason):
      return "unrecognized quietcontrol URL: \(reason)"
    case .malformed(let reason):
      return "invalid quietcontrol URL: \(reason)"
    }
  }
}

/// Pure parser and builder for the `quietcontrol://` automation URL grammar.
public enum ControlURLParser {
  /// Hosts reserved for later milestones; recognized so they can be logged as
  /// unsupported instead of being mistaken for malformed input.
  public static let unsupportedNamespaces: Set<String> = ["eq", "immersive", "rule"]

  public static func parse(_ url: URL) -> ControlURLParseResult {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return .malformed(reason: "could not decode URL components")
    }
    return parse(components)
  }

  public static func parse(string: String) -> ControlURLParseResult {
    // `URL(string:)` silently percent-escapes a stray `%` (for example `%ZZ`
    // becomes `%25ZZ`), so validate the raw string first to reject malformed
    // percent escapes instead of treating them as a mode token.
    guard hasValidPercentEncoding(string) else {
      return .malformed(reason: "invalid percent-encoding")
    }
    guard let url = URL(string: string), url.scheme != nil else {
      return .malformed(reason: "not a valid URL")
    }
    return parse(url)
  }

  private static func parse(_ components: URLComponents) -> ControlURLParseResult {
    // URL(string:) / URLComponents can leave invalid percent escapes in place
    // instead of failing; reject them explicitly so malformed input never
    // reaches the mode/path checks as a partially decoded token.
    guard hasValidPercentEncoding(components.percentEncodedPath) else {
      return .malformed(reason: "invalid percent-encoding in path")
    }
    if let query = components.percentEncodedQuery,
      !hasValidPercentEncoding(query)
    {
      return .malformed(reason: "invalid percent-encoding in query")
    }
    if let host = components.percentEncodedHost, !hasValidPercentEncoding(host) {
      return .malformed(reason: "invalid percent-encoding in host")
    }
    guard let rawScheme = components.scheme, !rawScheme.isEmpty else {
      return .malformed(reason: "missing URL scheme")
    }
    let scheme = rawScheme.lowercased()
    guard scheme == QuietControlBuild.urlScheme.lowercased() else {
      return .malformed(reason: "URL scheme must be \(QuietControlBuild.urlScheme)://")
    }
    guard components.user == nil, components.password == nil, components.port == nil else {
      return .malformed(reason: "userinfo and port are not allowed")
    }
    guard let rawHost = components.host, !rawHost.isEmpty else {
      return .malformed(reason: "missing host")
    }
    let host = rawHost.lowercased()

    switch host {
    case "mode":
      return parseMode(components)
    case "status":
      return parseStatus(components)
    case "cycle":
      return parseCycle(components)
    default:
      if unsupportedNamespaces.contains(host) {
        return .unsupported(namespace: host)
      }
      return .unknown(reason: "unknown host '\(rawHost)'")
    }
  }

  private static func parseMode(_ components: URLComponents) -> ControlURLParseResult {
    let rawPath = components.path
    // URLComponents.path is percent-decoded; an encoded slash therefore
    // becomes a real separator and cannot smuggle extra segments past the
    // exact-one-segment rule below.
    let trimmedLeading = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
    let trimmed =
      trimmedLeading.hasSuffix("/") ? String(trimmedLeading.dropLast()) : trimmedLeading
    let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
    guard segments.count == 1, let rawMode = segments.first, !rawMode.isEmpty else {
      if trimmed.isEmpty {
        return .unknown(reason: "missing listening mode")
      }
      return .unknown(reason: "unexpected mode path '\(rawPath)'")
    }
    guard let mode = AutomationMode(name: String(rawMode)) else {
      return .unknown(reason: "unknown listening mode '\(rawMode)'")
    }

    // Query: repeated `announce` values must agree; invalid values reject the
    // whole URL rather than silently proceeding with a mode switch.
    var announce: Bool?
    for item in components.queryItems ?? [] {
      guard item.name.lowercased() == "announce" else { continue }
      let value: Bool
      switch item.value {
      case "1":
        value = true
      case "0":
        value = false
      default:
        return .malformed(reason: "announce must be 0 or 1")
      }
      if let existing = announce, existing != value {
        return .malformed(reason: "conflicting announce values")
      }
      announce = value
    }
    return .mode(mode, announce: announce ?? false)
  }

  private static func hasValidPercentEncoding(_ value: String) -> Bool {
    let scalars = Array(value.unicodeScalars)
    var index = 0
    while index < scalars.count {
      if scalars[index] == "%" {
        guard index + 2 < scalars.count,
          isHexDigit(scalars[index + 1]),
          isHexDigit(scalars[index + 2])
        else { return false }
        index += 3
      } else {
        index += 1
      }
    }
    return true
  }

  private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case "0"..."9", "a"..."f", "A"..."F":
      return true
    default:
      return false
    }
  }

  private static func parseStatus(_ components: URLComponents) -> ControlURLParseResult {
    let rawPath = components.path
    guard rawPath.isEmpty || rawPath == "/" else {
      return .unknown(reason: "unexpected path '\(rawPath)' for status")
    }
    return .status
  }

  private static func parseCycle(_ components: URLComponents) -> ControlURLParseResult {
    let rawPath = components.path
    guard rawPath.isEmpty || rawPath == "/" else {
      return .unknown(reason: "unexpected path '\(rawPath)' for cycle")
    }
    return .cycle
  }
}

/// Builders for the valid `quietcontrol://` URLs so the CLI and tests
/// round-trip through the same grammar as the app parser.
public enum ControlURLBuilder {
  public static func modeURL(_ mode: AutomationMode, announce: Bool = false) -> URL {
    var components = URLComponents()
    components.scheme = QuietControlBuild.urlScheme
    components.host = "mode"
    components.path = "/\(mode.rawValue)"
    if announce {
      components.queryItems = [URLQueryItem(name: "announce", value: "1")]
    }
    // The components are static/validated, so the URL is always constructible.
    guard let url = components.url else {
      preconditionFailure("failed to build \(QuietControlBuild.urlScheme)://mode URL")
    }
    return url
  }

  public static func statusURL() -> URL {
    var components = URLComponents()
    components.scheme = QuietControlBuild.urlScheme
    components.host = "status"
    guard let url = components.url else {
      preconditionFailure("failed to build \(QuietControlBuild.urlScheme)://status URL")
    }
    return url
  }

  public static func cycleURL() -> URL {
    var components = URLComponents()
    components.scheme = QuietControlBuild.urlScheme
    components.host = "cycle"
    guard let url = components.url else {
      preconditionFailure("failed to build \(QuietControlBuild.urlScheme)://cycle URL")
    }
    return url
  }
}
