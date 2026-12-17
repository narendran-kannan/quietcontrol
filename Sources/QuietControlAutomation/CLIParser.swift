import Foundation

/// A validated CLI action. `url` is the exact URL to hand to `/usr/bin/open`.
public enum CLICommand: Equatable, Sendable {
  case mode(AutomationMode, announce: Bool)
  case show
  case url(URL)

  /// URL forwarded to the running app via `open -g`.
  public var urlToOpen: URL {
    switch self {
    case .mode(let mode, let announce):
      return ControlURLBuilder.modeURL(mode, announce: announce)
    case .show:
      return ControlURLBuilder.statusURL()
    case .url(let url):
      return url
    }
  }
}

/// Result of parsing argv (excluding the executable name).
public enum CLIParseResult: Equatable, Sendable {
  case help
  case version
  case action(CLICommand)
  case usageError(String)
}

/// Pure parser for the `quietcontrol` CLI.
///
/// Commands:
/// - `mode quiet|aware|immersion [--announce]` (mode names case-insensitive)
/// - `show`
/// - `url <quietcontrol://...>` (must be a recognized mode/status URL)
/// - `--help` / `-h`, `--version` / `-v`
///
/// Any invalid, missing, conflicting, or extra argument returns a helpful
/// `.usageError` and no URL is ever opened.
public enum CLIArgumentParser {
  public static let usageLine = "usage: quietcontrol <mode|show|url|--help|--version> [arguments]"

  public static func parse(_ arguments: [String]) -> CLIParseResult {
    guard let first = arguments.first else {
      return .usageError(
        "error: missing command. \(usageLine)\nRun 'quietcontrol --help' for details.")
    }

    switch first {
    case "--help", "-h":
      guard arguments.count == 1 else {
        return .usageError("error: --help does not take arguments. \(usageLine)")
      }
      return .help
    case "--version", "-v":
      guard arguments.count == 1 else {
        return .usageError("error: --version does not take arguments. \(usageLine)")
      }
      return .version
    case "mode":
      return parseMode(Array(arguments.dropFirst()))
    case "show":
      guard arguments.count == 1 else {
        return .usageError(
          "error: show does not take arguments. \(usageLine)")
      }
      return .action(.show)
    case "url":
      return parseURL(Array(arguments.dropFirst()))
    default:
      return .usageError(
        "error: unknown command '\(first)'. \(usageLine)\nRun 'quietcontrol --help' for details.")
    }
  }

  private static func parseMode(_ arguments: [String]) -> CLIParseResult {
    var mode: AutomationMode?
    var announce = false
    var sawAnnounceFlag = false

    for argument in arguments {
      if argument == "--announce" {
        guard !sawAnnounceFlag else {
          return .usageError("error: --announce may only be given once. \(usageLine)")
        }
        sawAnnounceFlag = true
        announce = true
        continue
      }
      if argument.hasPrefix("-") {
        return .usageError(
          "error: unknown option '\(argument)' for mode. \(usageLine)")
      }
      guard let parsed = AutomationMode(name: argument) else {
        return .usageError(
          "error: unknown listening mode '\(argument)'. Expected quiet, aware, or immersion.")
      }
      guard mode == nil else {
        return .usageError(
          "error: unexpected argument '\(argument)' for mode. \(usageLine)")
      }
      mode = parsed
    }

    guard let mode else {
      return .usageError(
        "error: missing listening mode. Expected quiet, aware, or immersion. \(usageLine)")
    }
    return .action(.mode(mode, announce: announce))
  }

  private static func parseURL(_ arguments: [String]) -> CLIParseResult {
    guard let raw = arguments.first else {
      return .usageError("error: missing URL for url. \(usageLine)")
    }
    guard arguments.count == 1 else {
      return .usageError(
        "error: unexpected argument '\(arguments[1])' for url. \(usageLine)")
    }
    guard raw.lowercased().hasPrefix("\(QuietControlBuild.urlScheme)://") else {
      return .usageError(
        "error: URL must use the \(QuietControlBuild.urlScheme):// scheme.")
    }
    switch ControlURLParser.parse(string: raw) {
    case .mode, .status, .cycle:
      guard let url = URL(string: raw) else {
        return .usageError("error: invalid \(QuietControlBuild.urlScheme):// URL.")
      }
      return .action(.url(url))
    case .unsupported(let namespace):
      return .usageError(
        "error: quietcontrol URL intent '\(namespace)' is not supported in this version.")
    case .unknown(let reason):
      return .usageError("error: unrecognized quietcontrol URL: \(reason)")
    case .malformed(let reason):
      return .usageError("error: invalid quietcontrol URL: \(reason)")
    }
  }
}

/// Abstraction over `/usr/bin/open` so CLI invocation can be tested without
/// spawning processes or launching the app.
public protocol OpenURLRunning: Sendable {
  func open(_ url: URL) throws
}

public struct OpenURLRunError: Error, Equatable, Sendable, CustomStringConvertible {
  public let exitCode: Int32
  public let message: String

  public init(exitCode: Int32, message: String) {
    self.exitCode = exitCode
    self.message = message
  }

  public var description: String {
    if message.isEmpty {
      return "open exited with status \(exitCode)"
    }
    return "open exited with status \(exitCode): \(message)"
  }
}

/// Runs `/usr/bin/open -g <url>` and waits for it to exit. `-g` keeps the
/// terminal/foreground app focused instead of bringing QuietControl forward.
public struct SystemOpenURLRunner: OpenURLRunning {
  public static let openExecutablePath = "/usr/bin/open"

  public init() {}

  public func open(_ url: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: Self.openExecutablePath)
    process.arguments = ["-g", url.absoluteString]
    let stderrPipe = Pipe()
    process.standardError = stderrPipe
    process.standardOutput = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      throw OpenURLRunError(
        exitCode: 127,
        message: "could not start \(Self.openExecutablePath): \(error.localizedDescription)")
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
      let text = String(bytes: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      throw OpenURLRunError(exitCode: process.terminationStatus, message: text)
    }
  }
}

/// Complete, platform-independent CLI result (stdout, stderr, exit code).
public struct CLIExecutionResult: Equatable, Sendable {
  public let exitCode: Int32
  public let standardOutput: String
  public let standardError: String

  public init(exitCode: Int32, standardOutput: String, standardError: String) {
    self.exitCode = exitCode
    self.standardOutput = standardOutput
    self.standardError = standardError
  }
}

/// Pure CLI driver executed by the `quietcontrol` executable and unit tests.
public enum CLIDriver {
  public static let usageExitCode: Int32 = 2
  public static let runtimeFailureExitCode: Int32 = 1

  public static var helpText: String {
    """
    QuietControl CLI — send commands to the QuietControl menu-bar app.

    Usage:
      quietcontrol mode <quiet|aware|immersion> [--announce]
      quietcontrol show
      quietcontrol url <quietcontrol://...>
      quietcontrol --help
      quietcontrol --version

    Commands:
      mode <name>   Switch listening mode through the normal confirmed flow.
      show          Open the QuietControl panel and refresh status.
      url <url>     Validate and forward a quietcontrol:// URL. Accepted URL
                    intents: quietcontrol://mode/<quiet|aware|immersion>[?announce=1]
                    and quietcontrol://status (unknown or later-milestone
                    intents are rejected).

    Options:
      --announce    Request spoken mode announcement (sets announce=1).
      -h, --help    Show this help.
      -v, --version Show version and build.

    URLs are forwarded with `/usr/bin/open -g`, which keeps Terminal focused.
    Limitation: URL-only `show`/`status` cannot return battery or mode values
    to the shell; open the panel to read live state.
    """
  }

  public static var versionText: String {
    "quietcontrol \(QuietControlBuild.version) (\(QuietControlBuild.buildNumber))"
  }

  public static func execute(
    arguments: [String],
    runner: any OpenURLRunning
  ) -> CLIExecutionResult {
    switch CLIArgumentParser.parse(arguments) {
    case .help:
      return CLIExecutionResult(exitCode: 0, standardOutput: helpText + "\n", standardError: "")
    case .version:
      return CLIExecutionResult(exitCode: 0, standardOutput: versionText + "\n", standardError: "")
    case .usageError(let message):
      return CLIExecutionResult(exitCode: usageExitCode, standardOutput: "", standardError: message + "\n")
    case .action(let command):
      do {
        try runner.open(command.urlToOpen)
        return CLIExecutionResult(exitCode: 0, standardOutput: "", standardError: "")
      } catch {
        let exitCode: Int32
        if let runError = error as? OpenURLRunError, runError.exitCode != 0 {
          exitCode = runError.exitCode
        } else {
          exitCode = runtimeFailureExitCode
        }
        return CLIExecutionResult(
          exitCode: exitCode,
          standardOutput: "",
          standardError: "error: couldn't open \(command.urlToOpen.absoluteString): \(error)\n"
        )
      }
    }
  }
}
