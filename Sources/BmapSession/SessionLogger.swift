import Foundation
import os

public enum SessionLogLevel: String, Equatable, Sendable {
  case debug
  case info
  case notice
  case warning
  case error
}

/// One structured lifecycle log entry. Messages are already identifier-free;
/// the logger itself performs defence-in-depth redaction too.
public struct SessionLogEntry: Equatable, Sendable, CustomStringConvertible {
  public let level: SessionLogLevel
  public let subsystem: String
  public let category: String
  public let message: String

  public init(
    level: SessionLogLevel,
    subsystem: String = OSLogSessionLogger.defaultSubsystem,
    category: String = OSLogSessionLogger.defaultCategory,
    message: String
  ) {
    self.level = level
    self.subsystem = subsystem
    self.category = category
    self.message = SessionLogRedaction.redact(message)
  }

  public var description: String {
    "[\(level.rawValue)] \(message)"
  }
}

public protocol SessionLogger: Sendable {
  func log(_ entry: SessionLogEntry)
}

/// Default production logger using unified logging (subsystem/category suitable
/// for hardware reports). No file logging is performed.
public struct OSLogSessionLogger: SessionLogger {
  public static let defaultSubsystem = "io.github.narendran-kannan.quietcontrol"
  public static let defaultCategory = "session"

  private let logger: Logger

  public init(
    subsystem: String = OSLogSessionLogger.defaultSubsystem,
    category: String = OSLogSessionLogger.defaultCategory
  ) {
    self.logger = Logger(subsystem: subsystem, category: category)
  }

  public func log(_ entry: SessionLogEntry) {
    let message = SessionLogRedaction.redact(entry.message)
    switch entry.level {
    case .debug:
      logger.debug("\(message, privacy: .public)")
    case .info:
      logger.info("\(message, privacy: .public)")
    case .notice:
      logger.notice("\(message, privacy: .public)")
    case .warning:
      logger.warning("\(message, privacy: .public)")
    case .error:
      logger.error("\(message, privacy: .public)")
    }
  }
}

/// Silent logger useful in tests/CLI when no OSLog output is desired.
public struct NoopSessionLogger: SessionLogger {
  public init() {}
  public func log(_ entry: SessionLogEntry) {}
}

/// Removes common identifier shapes (UUIDs and colon/dash-separated MAC-like
/// runs) before text reaches a logger. Structural logs never include peripheral
/// identifiers or advertised names in the first place.
public enum SessionLogRedaction {
  public static func redact(_ message: String) -> String {
    var result = message
    result = replace(
      pattern: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#,
      in: result,
      with: "<redacted-uuid>"
    )
    result = replace(
      pattern: #"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#,
      in: result,
      with: "<redacted-mac>"
    )
    return result
  }

  private static func replace(pattern: String, in text: String, with replacement: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.stringByReplacingMatches(
      in: text,
      options: [],
      range: range,
      withTemplate: replacement
    )
  }
}
