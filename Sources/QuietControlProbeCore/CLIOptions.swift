import Foundation

public enum CharacteristicPreference: String, Equatable, Sendable {
  case secure
  case unsecure
  case auto
}

public struct ProbeOptions: Equatable, Sendable {
  public var timeout: TimeInterval
  public var trace: Bool
  public var characteristic: CharacteristicPreference
  public var serviceUUID: String
  /// Optional read-only `4.14` probe for hardware investigation only
  /// (undocumented payload; no decoded semantics and never used by the app).
  public var probeAudioSourcesMetadata: Bool

  public init(
    timeout: TimeInterval = 15,
    trace: Bool = false,
    characteristic: CharacteristicPreference = .auto,
    serviceUUID: String = ProbeArgumentParser.defaultServiceUUID,
    probeAudioSourcesMetadata: Bool = false
  ) {
    self.timeout = timeout
    self.trace = trace
    self.characteristic = characteristic
    self.serviceUUID = serviceUUID
    self.probeAudioSourcesMetadata = probeAudioSourcesMetadata
  }
}

public enum ProbeCommand: Equatable, Sendable {
  case help
  case run(ProbeOptions)
}

public struct ProbeArgumentError: Error, Equatable, Sendable, CustomStringConvertible {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
}

/// Parser for the read-only probe CLI.
///
/// There are deliberately no write/START/STOP commands: any unknown option,
/// including `--write`, `--start`, or `--stop`, is rejected.
public enum ProbeArgumentParser {
  public static let defaultServiceUUID = "0000FEBE-0000-1000-8000-00805F9B34FB"
  public static let secureCharacteristicUUID = "C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8"
  public static let unsecureCharacteristicUUID = "D417C028-9818-4354-99D1-2AC09D074591"

  public static let shortUsage = """
    Usage: quietcontrol-probe [--timeout <seconds>] [--trace] [--characteristic secure|unsecure|auto] [--service <uuid>] [--probe-4-14] [--help]
    Read-only BMAP probe: sends GET requests only (0.3, 0.5, 2.2, 31.3; optional 4.14 probe).
    """

  public static let usage = """
    quietcontrol-probe — read-only BMAP BLE probe

    Connects to a Bose headphone over the FEBE GATT service and sends only
    read-only GET requests:
      0.3  product ID
      0.5  firmware string (if present)
      2.2  battery records
      31.3 current listening mode (0xFF = live-modified/unknown)

    Options:
      --timeout <seconds>                Per-operation timeout (default: 15)
      --trace                            Print wire bytes and selection details
      --characteristic secure|unsecure|auto
                                         Characteristic preference (default: auto)
      --service <uuid>                   GATT service UUID (default: FEBE)
      --probe-4-14                       Optional read-only 4.14 probe (undocumented
                                         audio-sources metadata; raw payload only)
      --help, -h                         Show this help

    No write, START, STOP, or mode-switching commands are implemented.
    """

  public static func parse(_ arguments: [String]) throws -> ProbeCommand {
    var options = ProbeOptions()
    var index = 0
    var sawHelp = false

    while index < arguments.count {
      let argument = arguments[index]
      switch argument {
      case "--help", "-h":
        sawHelp = true
        index += 1
      case "--trace":
        options.trace = true
        index += 1
      case "--probe-4-14":
        options.probeAudioSourcesMetadata = true
        index += 1
      case "--timeout":
        index += 1
        guard index < arguments.count else {
          throw ProbeArgumentError("--timeout requires a value in seconds")
        }
        let raw = arguments[index]
        guard let value = TimeInterval(raw), value.isFinite, value > 0 else {
          throw ProbeArgumentError("--timeout expects a positive number of seconds, got '\(raw)'")
        }
        options.timeout = value
        index += 1
      case "--characteristic":
        index += 1
        guard index < arguments.count else {
          throw ProbeArgumentError("--characteristic requires secure, unsecure, or auto")
        }
        let raw = arguments[index]
        guard let preference = CharacteristicPreference(rawValue: raw) else {
          throw ProbeArgumentError(
            "--characteristic expects secure, unsecure, or auto, got '\(raw)'")
        }
        options.characteristic = preference
        index += 1
      case "--service":
        index += 1
        guard index < arguments.count else {
          throw ProbeArgumentError("--service requires a UUID")
        }
        let raw = arguments[index]
        guard let normalized = normalizeServiceUUID(raw) else {
          throw ProbeArgumentError("--service expects a UUID, got '\(raw)'")
        }
        options.serviceUUID = normalized
        index += 1
      default:
        throw ProbeArgumentError("unknown argument: \(argument)")
      }
    }

    if sawHelp {
      return .help
    }
    return .run(options)
  }

  private static func normalizeServiceUUID(_ raw: String) -> String? {
    if let uuid = UUID(uuidString: raw) {
      return uuid.uuidString
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let pattern = "^([0-9A-Fa-f]{4}|[0-9A-Fa-f]{8}|[0-9A-Fa-f]{32})$"
    guard trimmed.range(of: pattern, options: .regularExpression) != nil else {
      return nil
    }
    return trimmed.uppercased()
  }
}
