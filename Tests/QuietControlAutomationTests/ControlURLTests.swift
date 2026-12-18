import Foundation
import Testing

@testable import QuietControlAutomation

@Test func buildIdentityIsShared() {
  #expect(QuietControlBuild.bundleIdentifier == "io.github.narendran-kannan.quietcontrol")
  #expect(QuietControlBuild.urlScheme == "quietcontrol")
  #expect(QuietControlBuild.minimumMacOSVersion == "14.0")
  #expect(QuietControlBuild.version == "1.0.0-rc.1")
  #expect(QuietControlBuild.buildNumber == "1")
}

// MARK: - URL parser

@Test func controlURLBuilderAndParserRoundTripEveryMode() {
  for mode in AutomationMode.allCases {
    let silent = ControlURLBuilder.modeURL(mode)
    #expect(ControlURLParser.parse(silent) == .mode(mode, announce: false))
    #expect(ControlURLParser.parse(string: silent.absoluteString) == .mode(mode, announce: false))

    let announced = ControlURLBuilder.modeURL(mode, announce: true)
    #expect(ControlURLParser.parse(announced) == .mode(mode, announce: true))
    #expect(ControlURLParser.parse(string: announced.absoluteString) == .mode(mode, announce: true))
    #expect(announced.absoluteString.contains("announce=1"))
  }
  let status = ControlURLBuilder.statusURL()
  #expect(status.absoluteString == "quietcontrol://status")
  #expect(ControlURLParser.parse(status) == .status)
  #expect(ControlURLBuilder.modeURL(.quiet).absoluteString == "quietcontrol://mode/quiet")
}

@Test func controlURLParserIsCaseInsensitiveForSchemeHostAndMode() {
  #expect(ControlURLParser.parse(string: "QUIETCONTROL://MODE/AWARE") == .mode(.aware, announce: false))
  #expect(ControlURLParser.parse(string: "QuietControl://mode/Quiet") == .mode(.quiet, announce: false))
  #expect(
    ControlURLParser.parse(string: "quietcontrol://MoDe/ImMeRsIoN") == .mode(.immersion, announce: false))
  #expect(ControlURLParser.parse(string: "quietcontrol://STATUS") == .status)
  #expect(
    ControlURLParser.parse(string: "quietcontrol://mode/aware?ANNOUNCE=1") == .mode(.aware, announce: true))
}

@Test func controlURLParserModeQueryRules() {
  #expect(ControlURLParser.parse(string: "quietcontrol://mode/aware?announce=1") == .mode(.aware, announce: true))
  #expect(ControlURLParser.parse(string: "quietcontrol://mode/aware?announce=0") == .mode(.aware, announce: false))
  #expect(
    ControlURLParser.parse(string: "quietcontrol://mode/aware?foo=bar&announce=1&baz=2")
      == .mode(.aware, announce: true))

  // Repeated announce values are accepted only when they agree.
  #expect(
    ControlURLParser.parse(string: "quietcontrol://mode/aware?announce=1&announce=1")
      == .mode(.aware, announce: true))
  #expect(
    ControlURLParser.parse(string: "quietcontrol://mode/aware?announce=0&announce=0")
      == .mode(.aware, announce: false))

  // Conflicting or invalid announce values never silently produce a mode switch.
  for invalid in [
    "quietcontrol://mode/aware?announce=1&announce=0",
    "quietcontrol://mode/aware?announce=yes",
    "quietcontrol://mode/aware?announce=true",
    "quietcontrol://mode/aware?announce=2",
    "quietcontrol://mode/aware?announce=",
    "quietcontrol://mode/aware?announce",
  ] {
    let result = ControlURLParser.parse(string: invalid)
    guard case .malformed = result else {
      Issue.record("expected malformed for \(invalid), got \(result)")
      continue
    }
    #expect(!result.isRecognized)
    #expect(result.rejectionDescription?.contains("invalid quietcontrol URL") == true)
  }
}

@Test func controlURLParserAcceptsOptionalTrailingSlashForModeAndStatus() {
  #expect(ControlURLParser.parse(string: "quietcontrol://mode/quiet/") == .mode(.quiet, announce: false))
  #expect(ControlURLParser.parse(string: "quietcontrol://mode/quiet/?announce=1") == .mode(.quiet, announce: true))
  #expect(ControlURLParser.parse(string: "quietcontrol://status/") == .status)
  #expect(ControlURLParser.parse(string: "quietcontrol://status?x=1") == .status)
}

@Test func controlURLParserScopeRulesForStatusAndModePaths() {
  // Extra status paths/queries are defined: query ignored, non-empty path unknown.
  let statusExtra = ControlURLParser.parse(string: "quietcontrol://status/extra")
  #expect(!statusExtra.isRecognized)
  if case .unknown(let reason) = statusExtra {
    #expect(reason.contains("/extra"))
  } else {
    Issue.record("expected unknown, got \(statusExtra)")
  }

  for path in [
    "quietcontrol://mode",
    "quietcontrol://mode/",
    "quietcontrol://mode/cinema",
    "quietcontrol://mode/quiet/extra",
    "quietcontrol://mode//quiet",
  ] {
    let result = ControlURLParser.parse(string: path)
    guard case .unknown = result else {
      Issue.record("expected unknown for \(path), got \(result)")
      continue
    }
    #expect(!result.isRecognized)
  }
}

@Test func controlURLParserRecognizesFutureNamespacesAsUnsupported() {
  for (raw, namespace) in [
    ("quietcontrol://eq/bass", "eq"),
    ("quietcontrol://EQ/bass/+3", "eq"),
    ("quietcontrol://immersive/still", "immersive"),
    ("quietcontrol://rule/meeting/enable", "rule"),
  ] {
    let result = ControlURLParser.parse(string: raw)
    #expect(result == .unsupported(namespace: namespace))
    #expect(!result.isRecognized)
    #expect(result.rejectionDescription?.contains(namespace) == true)
  }
}

@Test func controlURLParserRejectsUnknownAndMalformedInputsSafely() {
  for raw in [
    "quietcontrol://unknown",
    "quietcontrol://modeaware",
    "https://example.com/mode/quiet",
    "quietcontrol:mode/quiet",
    "quietcontrol://",
    "quietcontrol:///mode/quiet",
    "quietcontrol://mode:80/quiet",
    "quietcontrol://user@mode/quiet",
    "",
    "not a url",
  ] {
    let result = ControlURLParser.parse(string: raw)
    guard case .unknown = result else {
      if case .malformed = result { continue }
      Issue.record("expected unknown/malformed for '\(raw)', got \(result)")
      continue
    }
    #expect(!result.isRecognized)
  }

  let wrongScheme = ControlURLParser.parse(string: "https://example.com")
  #expect(wrongScheme == .malformed(reason: "URL scheme must be quietcontrol://"))

  // Invalid percent-escapes are rejected, not decoded into a command.
  let badPercent = ControlURLParser.parse(string: "quietcontrol://mode/%ZZ")
  guard case .malformed = badPercent else {
    Issue.record("expected malformed percent-encoding, got \(badPercent)")
    return
  }

  // Encoded slash cannot smuggle in extra segments.
  let encodedSlash = ControlURLParser.parse(string: "quietcontrol://mode/quiet%2Faware")
  #expect(!encodedSlash.isRecognized)

  // Valid percent-encoded ASCII resolves safely; UTF-8 unknown names stay unknown.
  #expect(ControlURLParser.parse(string: "quietcontrol://mode/qu%69et") == .mode(.quiet, announce: false))
  let utf8 = ControlURLParser.parse(string: "quietcontrol://mode/qu%C3%AEet")
  guard case .unknown = utf8 else {
    Issue.record("expected unknown UTF-8 mode, got \(utf8)")
    return
  }
}

// MARK: - CLI parser and driver

@Test func cliParserParsesModeCommandsCaseInsensitivelyWithOptionalAnnounce() {
  #expect(CLIArgumentParser.parse(["mode", "quiet"]) == .action(.mode(.quiet, announce: false)))
  #expect(CLIArgumentParser.parse(["mode", "AWARE"]) == .action(.mode(.aware, announce: false)))
  #expect(
    CLIArgumentParser.parse(["mode", "Immersion", "--announce"])
      == .action(.mode(.immersion, announce: true)))
  #expect(
    CLIArgumentParser.parse(["mode", "--announce", "aware"])
      == .action(.mode(.aware, announce: true)))
}

@Test func cliParserParsesShowAndValidatedURLCommands() {
  #expect(CLIArgumentParser.parse(["show"]) == .action(.show))
  #expect(
    CLIArgumentParser.parse(["url", "quietcontrol://mode/aware?announce=1"])
      == .action(.url(URL(string: "quietcontrol://mode/aware?announce=1")!)))
  #expect(
    CLIArgumentParser.parse(["url", "quietcontrol://status/"])
      == .action(.url(URL(string: "quietcontrol://status/")!)))
}

@Test func cliParserHelpAndVersionFlags() {
  #expect(CLIArgumentParser.parse(["--help"]) == .help)
  #expect(CLIArgumentParser.parse(["-h"]) == .help)
  #expect(CLIArgumentParser.parse(["--version"]) == .version)
  #expect(CLIArgumentParser.parse(["-v"]) == .version)
}

@Test func cliParserRejectsInvalidArgumentsWithoutOpeningAnything() {
  let invalidInvocations: [[String]] = [
    [],
    ["mode"],
    ["mode", "cinema"],
    ["mode", "quiet", "aware"],
    ["mode", "quiet", "--bogus"],
    ["mode", "quiet", "--announce", "--announce"],
    ["show", "extra"],
    ["url"],
    ["url", "quietcontrol://mode/aware", "extra"],
    ["url", "https://example.com"],
    ["url", "http://quietcontrol://mode/aware"],
    ["url", "quietcontrol://mode/cinema"],
    ["url", "quietcontrol://eq/bass"],
    ["url", "quietcontrol://mode/aware?announce=maybe"],
    ["url", "quietcontrol://mode/%ZZ"],
    ["unknown"],
    ["--help", "extra"],
    ["--version", "extra"],
  ]
  for arguments in invalidInvocations {
    let result = CLIArgumentParser.parse(arguments)
    guard case .usageError(let message) = result else {
      Issue.record("expected usageError for \(arguments), got \(result)")
      continue
    }
    #expect(!message.isEmpty)
    #expect(message.hasPrefix("error:"))
  }
}

final class FakeOpenURLRunner: OpenURLRunning, @unchecked Sendable {
  private let lock = NSLock()
  private var _opened: [URL] = []
  private let error: Error?

  init(error: Error? = nil) {
    self.error = error
  }

  func open(_ url: URL) throws {
    lock.lock()
    _opened.append(url)
    lock.unlock()
    if let error { throw error }
  }

  var opened: [URL] {
    lock.lock()
    defer { lock.unlock() }
    return _opened
  }
}

@Test func cliDriverOpensBuiltModeShowAndURLCommandsWithExitZero() {
  let cases: [([String], String)] = [
    (["mode", "quiet"], "quietcontrol://mode/quiet"),
    (["mode", "AWARE"], "quietcontrol://mode/aware"),
    (["mode", "immersion", "--announce"], "quietcontrol://mode/immersion?announce=1"),
    (["show"], "quietcontrol://status"),
    (["url", "quietcontrol://mode/aware?announce=1"], "quietcontrol://mode/aware?announce=1"),
    (["url", "quietcontrol://status"], "quietcontrol://status"),
  ]
  for (arguments, expectedURL) in cases {
    let runner = FakeOpenURLRunner()
    let result = CLIDriver.execute(arguments: arguments, runner: runner)
    #expect(result.exitCode == 0, "exit for \(arguments)")
    #expect(result.standardOutput.isEmpty)
    #expect(result.standardError.isEmpty)
    #expect(runner.opened.map(\.absoluteString) == [expectedURL])
  }
}

@Test func cliDriverPrintsHelpAndVersionWithoutRunningOpen() {
  let runner = FakeOpenURLRunner()
  let help = CLIDriver.execute(arguments: ["--help"], runner: runner)
  #expect(help.exitCode == 0)
  #expect(help.standardError.isEmpty)
  #expect(help.standardOutput.contains("Usage:"))
  #expect(help.standardOutput.contains("mode <quiet|aware|immersion>"))
  #expect(help.standardOutput.contains("quietcontrol://"))

  let version = CLIDriver.execute(arguments: ["--version"], runner: runner)
  #expect(version.exitCode == 0)
  #expect(version.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "quietcontrol 1.0.0-rc.1 (1)")
  #expect(version.standardError.isEmpty)
  #expect(runner.opened.isEmpty)
}

@Test func cliDriverReturnsNonZeroWithoutSideEffectsOnInvalidArgs() {
  let runner = FakeOpenURLRunner()
  let result = CLIDriver.execute(arguments: ["mode", "cinema"], runner: runner)
  #expect(result.exitCode == CLIDriver.usageExitCode)
  #expect(result.exitCode != 0)
  #expect(result.standardOutput.isEmpty)
  #expect(result.standardError.contains("error:"))
  #expect(result.standardError.contains("cinema"))
  #expect(runner.opened.isEmpty)
}

@Test func cliDriverReportsOpenFailuresWithNonZeroExitCode() {
  let message = NSError(domain: "test.open", code: 1, userInfo: [NSLocalizedDescriptionKey: "open failed"])
  let runner = FakeOpenURLRunner(error: message)
  let result = CLIDriver.execute(arguments: ["mode", "aware"], runner: runner)
  #expect(result.exitCode == CLIDriver.runtimeFailureExitCode)
  #expect(result.exitCode != 0)
  #expect(result.standardOutput.isEmpty)
  #expect(result.standardError.contains("open failed"))
  #expect(runner.opened.map(\.absoluteString) == ["quietcontrol://mode/aware"])

  let structured = FakeOpenURLRunner(
    error: OpenURLRunError(exitCode: 9, message: "boom"))
  let structuredResult = CLIDriver.execute(arguments: ["show"], runner: structured)
  #expect(structuredResult.exitCode == 9)
  #expect(structuredResult.standardError.contains("boom"))
}

@Test func automationAndCLITargetsStayFoundationOnly() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let directories = [
    repositoryRoot.appending(path: "Sources/QuietControlAutomation"),
    repositoryRoot.appending(path: "Sources/QuietControlCLI"),
  ]
  let forbidden = [
    "import SwiftUI", "import AppKit", "import ServiceManagement", "import CoreBluetooth",
    "import IOBluetooth", "import BmapBLE", "import BmapSession",
  ]
  var scanned = 0
  for directory in directories {
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil)
    for file in files where file.pathExtension == "swift" {
      let contents = try String(contentsOf: file, encoding: .utf8)
      for marker in forbidden {
        #expect(
          !contents.contains(marker),
          "\(file.lastPathComponent) must not contain \(marker)")
      }
      scanned += 1
    }
  }
  #expect(scanned > 0)
}
