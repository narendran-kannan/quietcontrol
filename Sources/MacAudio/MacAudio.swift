import BmapCore
import Foundation

/// macOS audio plumbing for QuietControl (QC-19): output-device enumeration,
/// Bose output matching, default-output switching, and a bounded recovery flow.
///
/// Module boundary: CoreAudio + Foundation + BmapCore only. No Bluetooth
/// protocol, CoreBluetooth, IOBluetooth, BmapLink, BmapSession, or SwiftUI
/// imports. The only Bluetooth input is a host [`DeviceAddress`] (or bytes /
/// string) used to derive the CoreAudio UID pattern. No microphone recording
/// or audio capture is performed; no special permission is required to
/// enumerate output devices or change the default output.
public enum MacAudio {
  /// Module implementation version (scaffold was 0.1.0).
  public static let version = "0.2.0"
}

/// Opaque CoreAudio device identifier. Wrapping `AudioDeviceID` keeps CoreAudio
/// types out of `QuietControl`'s app/UI surface.
public struct AudioOutputDeviceID: Hashable, Sendable, RawRepresentable, CustomStringConvertible {
  public let rawValue: UInt32

  public init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public var description: String {
    String(rawValue)
  }
}

/// Raw device descriptor returned by an [`AudioDeviceProviding`] backend.
/// Contains both input and output metadata so the monitor can filter to
/// output-capable devices (output channels > 0) without hiding excluded
/// non-output devices from fake-provider tests.
public struct AudioDeviceDescriptor: Equatable, Sendable {
  public let id: AudioOutputDeviceID
  public let name: String
  public let uid: String
  public let outputChannelCount: Int
  public let inputChannelCount: Int

  public init(
    id: AudioOutputDeviceID,
    name: String,
    uid: String,
    outputChannelCount: Int,
    inputChannelCount: Int = 0
  ) {
    self.id = id
    self.name = name
    self.uid = uid
    self.outputChannelCount = outputChannelCount
    self.inputChannelCount = inputChannelCount
  }

  public var isOutput: Bool {
    outputChannelCount > 0
  }
}

/// How a Bose output device was matched.
public enum BoseMatchKind: String, Equatable, Sendable, CustomStringConvertible {
  /// Exact CoreAudio UID `<BT-ADDRESS-WITH-HYPHENS>:output`, derived from the
  /// local host Bluetooth address reported by BMAP `4.9`. High confidence;
  /// works even when the user renamed the device.
  case uidExact
  /// Conservative device-name heuristic used only when the local address is
  /// unknown. Low confidence; never auto-switched by recovery.
  case nameHeuristic

  public var confidence: BoseMatchConfidence {
    switch self {
    case .uidExact: .high
    case .nameHeuristic: .low
    }
  }

  public var description: String {
    switch self {
    case .uidExact: "UID exact match"
    case .nameHeuristic: "name heuristic match"
    }
  }
}

public enum BoseMatchConfidence: String, Equatable, Sendable {
  case high
  case low
}

/// Matching metadata for the preferred Bose output candidate.
public struct BoseOutputMatch: Equatable, Sendable {
  public let deviceID: AudioOutputDeviceID
  public let deviceName: String
  public let deviceUID: String
  public let kind: BoseMatchKind

  public init(
    deviceID: AudioOutputDeviceID,
    deviceName: String,
    deviceUID: String,
    kind: BoseMatchKind
  ) {
    self.deviceID = deviceID
    self.deviceName = deviceName
    self.deviceUID = deviceUID
    self.kind = kind
  }

  public var confidence: BoseMatchConfidence { kind.confidence }
}

/// One output-capable CoreAudio device, annotated with Bose matching and
/// whether it is the current macOS default output.
public struct AudioOutputDevice: Equatable, Sendable, Identifiable {
  public let id: AudioOutputDeviceID
  public let name: String
  public let uid: String
  public let isOutput: Bool
  public let isBoseCandidate: Bool
  public let boseMatchKind: BoseMatchKind?
  public let isDefault: Bool

  public init(
    id: AudioOutputDeviceID,
    name: String,
    uid: String,
    isOutput: Bool = true,
    isBoseCandidate: Bool = false,
    boseMatchKind: BoseMatchKind? = nil,
    isDefault: Bool = false
  ) {
    self.id = id
    self.name = name
    self.uid = uid
    self.isOutput = isOutput
    self.isBoseCandidate = isBoseCandidate
    self.boseMatchKind = boseMatchKind
    self.isDefault = isDefault
  }
}

/// Point-in-time macOS output snapshot: output-capable devices, current default
/// output, deterministic Bose candidate selection, and timestamp.
public struct MacAudioOutputSnapshot: Equatable, Sendable {
  public let outputs: [AudioOutputDevice]
  public let defaultOutputID: AudioOutputDeviceID?
  public let defaultOutput: AudioOutputDevice?
  public let boseCandidates: [AudioOutputDevice]
  public let boseMatch: BoseOutputMatch?
  public let timestamp: Date

  public init(
    outputs: [AudioOutputDevice],
    defaultOutputID: AudioOutputDeviceID?,
    boseCandidates: [AudioOutputDevice],
    boseMatch: BoseOutputMatch?,
    timestamp: Date
  ) {
    self.outputs = outputs
    self.defaultOutputID = defaultOutputID
    self.defaultOutput =
      defaultOutputID.flatMap { id in outputs.first(where: { $0.id == id }) }
    self.boseCandidates = boseCandidates
    self.boseMatch = boseMatch
    self.timestamp = timestamp
  }

  public var defaultOutputName: String? {
    defaultOutput?.name
  }

  /// The preferred Bose candidate in deterministic order (matches current
  /// default first, then lower confidence/name/id), or nil.
  public var preferredBoseCandidate: AudioOutputDevice? {
    guard let match = boseMatch else { return nil }
    return boseCandidates.first(where: { $0.id == match.deviceID })
  }

  /// True only when CoreAudio reports a matched Bose candidate as the current
  /// macOS default output. Never inferred from headphone connection/source.
  public var isUsingBoseOutput: Bool {
    guard let defaultOutput else { return false }
    return defaultOutput.isBoseCandidate
  }

  public var isUsingPreferredBoseOutput: Bool {
    guard let defaultOutputID, let match = boseMatch else { return false }
    return defaultOutputID == match.deviceID
  }
}

/// Typed MacAudio failure. CoreAudio `OSStatus` values are kept as `Int32`
/// rather than exposing raw CoreAudio errors to the app layer.
public enum MacAudioFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case enumerationFailed(code: Int32)
  case defaultOutputReadFailed(code: Int32)
  case defaultOutputSwitchFailed(code: Int32)
  case deviceNotFound
  case notOutputDevice(name: String)
  case readBackMismatch(expectedDeviceName: String, actualDeviceName: String?)
  case missingBoseOutput
  case cancelled
  case busy
  case failed(String)

  public var description: String {
    switch self {
    case .enumerationFailed(let code):
      "Could not enumerate audio devices (OSStatus \(code))"
    case .defaultOutputReadFailed(let code):
      "Could not read the default audio output (OSStatus \(code))"
    case .defaultOutputSwitchFailed(let code):
      "Could not switch the default audio output (OSStatus \(code))"
    case .deviceNotFound:
      "The selected audio output device is not available"
    case .notOutputDevice(let name):
      "Device '\(name)' is not an output-capable audio device"
    case .readBackMismatch(let expected, let actual):
      "Default output did not change to '\(expected)' (actual: \(actual ?? "none"))"
    case .missingBoseOutput:
      "No Bose audio output device is available"
    case .cancelled:
      "Mac audio operation was cancelled"
    case .busy:
      "Another Mac audio operation is already in progress"
    case .failed(let detail):
      "Mac audio operation failed: \(detail)"
    }
  }

  public var isRetryable: Bool {
    switch self {
    case .cancelled, .busy:
      false
    case .enumerationFailed, .defaultOutputReadFailed, .defaultOutputSwitchFailed,
      .deviceNotFound, .notOutputDevice, .readBackMismatch, .missingBoseOutput, .failed:
      true
    }
  }

  public static func map(_ error: Error) -> MacAudioFailure {
    if let failure = error as? MacAudioFailure {
      return failure
    }
    if error is CancellationError {
      return .cancelled
    }
    return .failed(String(describing: error))
  }
}

/// CoreAudio Bluetooth-output UID formatting and comparison.
///
/// `sdevgill/bose-switcher` derives the output device UID from the host
/// Bluetooth address as `<ADDR-WITH-HYPHENS-UPPERCASED>:output`, for example
/// `AA-BB-CC-DD-EE-FF:output`. Formatting always emits two uppercase hex digits
/// per byte so leading zeros are preserved.
public enum BoseAudioOutputUID {
  public static let outputSuffix = ":output"

  public static func canonicalAddressString(for address: DeviceAddress) -> String {
    address.bytes.map { String(format: "%02X", $0) }.joined(separator: "-")
  }

  public static func canonicalAddressString(forBytes bytes: [UInt8]) -> String? {
    guard bytes.count == DeviceAddress.byteCount else { return nil }
    return bytes.map { String(format: "%02X", $0) }.joined(separator: "-")
  }

  public static func outputUID(for address: DeviceAddress) -> String {
    canonicalAddressString(for: address) + outputSuffix
  }

  public static func outputUID(forBytes bytes: [UInt8]) -> String? {
    canonicalAddressString(forBytes: bytes).map { $0 + outputSuffix }
  }

  /// Parses colon-, hyphen-, space-separated, or compact 12-hex-digit address
  /// strings (case-insensitive) and returns the canonical output UID.
  public static func outputUID(forAddressString string: String) -> String? {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let address = try? DeviceAddress(parsing: trimmed) else { return nil }
    return outputUID(for: address)
  }

  /// Case-insensitive exact UID comparison against the expected `<ADDR>:output`.
  public static func uidMatches(_ uid: String, localAddress: DeviceAddress) -> Bool {
    let normalizedUID = uid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalizedUID == outputUID(for: localAddress).lowercased()
  }
}

/// Pure snapshot builder and conservative Bose matching rules.
public enum MacAudioOutputMatcher {
  /// Conservative Bose product name terms. A renamed speaker that matches none
  /// of these is only found by exact UID (when the local address is known).
  public static let boseNameTerms: [String] = [
    "bose",
    "quietcomfort",
    "quiet comfort",
    "qc ultra",
    "qc35",
    "qc45",
    "qc earbuds",
    "soundlink",
  ]

  public static func isBoseNameMatch(_ name: String) -> Bool {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !normalized.isEmpty else { return false }
    return boseNameTerms.contains { normalized.contains($0) }
  }

  /// Built-in speakers/microphones and explicitly input-suffixed devices are
  /// never name-heuristic candidates.
  public static func isExcludedBuiltInOrInput(_ descriptor: AudioDeviceDescriptor) -> Bool {
    let uid = descriptor.uid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if uid.hasPrefix("builtin") { return true }
    if uid.hasSuffix(":input") { return true }
    let name = descriptor.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if name.hasPrefix("built-in") || name.hasPrefix("builtin") { return true }
    return false
  }

  /// Matching rule:
  /// - When `localAddress` is known, only an exact UID match is a Bose
  ///   candidate (high confidence). Name heuristics are not used, so a stale
  ///   or unrelated Bose-named output cannot be selected when this Mac's
  ///   address is known.
  /// - When `localAddress` is nil, only conservative Bose name matches on
  ///   output-capable, non-built-in devices are candidates (low confidence).
  public static func matchKind(
    for descriptor: AudioDeviceDescriptor,
    localAddress: DeviceAddress?
  ) -> BoseMatchKind? {
    guard descriptor.isOutput else { return nil }
    if let localAddress {
      guard !isExcludedBuiltInOrInput(descriptor) else { return nil }
      return BoseAudioOutputUID.uidMatches(descriptor.uid, localAddress: localAddress)
        ? .uidExact : nil
    }
    guard !isExcludedBuiltInOrInput(descriptor) else { return nil }
    return isBoseNameMatch(descriptor.name) ? .nameHeuristic : nil
  }

  /// Builds a deterministic snapshot from enumerated descriptors.
  ///
  /// Multiple candidates are ordered by confidence (UID exact before name),
  /// then current default, then case-insensitive name, then device id. The
  /// preferred candidate is the first entry; automatic recovery only switches
  /// high-confidence UID matches.
  public static func makeSnapshot(
    devices: [AudioDeviceDescriptor],
    defaultOutputID: AudioOutputDeviceID?,
    localAddress: DeviceAddress?,
    timestamp: Date
  ) -> MacAudioOutputSnapshot {
    let outputs: [AudioOutputDevice] = devices.compactMap { descriptor in
      guard descriptor.isOutput else { return nil }
      let trimmedName = descriptor.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = trimmedName.isEmpty ? "Audio Device \(descriptor.id.rawValue)" : trimmedName
      let uid = descriptor.uid.trimmingCharacters(in: .whitespacesAndNewlines)
      let kind = matchKind(for: descriptor, localAddress: localAddress)
      return AudioOutputDevice(
        id: descriptor.id,
        name: name,
        uid: uid,
        isOutput: true,
        isBoseCandidate: kind != nil,
        boseMatchKind: kind,
        isDefault: descriptor.id == defaultOutputID
      )
    }.sorted { lhs, rhs in
      let lhsName = lhs.name.lowercased()
      let rhsName = rhs.name.lowercased()
      if lhsName != rhsName { return lhsName < rhsName }
      return lhs.id.rawValue < rhs.id.rawValue
    }

    let candidates = outputs.filter(\.isBoseCandidate).sorted { lhs, rhs in
      let lhsRank = confidenceRank(lhs.boseMatchKind)
      let rhsRank = confidenceRank(rhs.boseMatchKind)
      if lhsRank != rhsRank { return lhsRank < rhsRank }
      if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
      let lhsName = lhs.name.lowercased()
      let rhsName = rhs.name.lowercased()
      if lhsName != rhsName { return lhsName < rhsName }
      return lhs.id.rawValue < rhs.id.rawValue
    }

    let match: BoseOutputMatch? = candidates.first.flatMap { candidate in
      guard let kind = candidate.boseMatchKind else { return nil }
      return BoseOutputMatch(
        deviceID: candidate.id,
        deviceName: candidate.name,
        deviceUID: candidate.uid,
        kind: kind
      )
    }

    return MacAudioOutputSnapshot(
      outputs: outputs,
      defaultOutputID: defaultOutputID,
      boseCandidates: candidates,
      boseMatch: match,
      timestamp: timestamp
    )
  }

  private static func confidenceRank(_ kind: BoseMatchKind?) -> Int {
    switch kind {
    case .uidExact: 0
    case .nameHeuristic: 1
    case nil: 2
    }
  }
}
