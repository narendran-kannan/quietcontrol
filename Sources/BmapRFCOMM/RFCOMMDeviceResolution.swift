import Foundation

/// Paired Classic Bluetooth device metadata used by the pure resolver.
public struct RFCOMMDeviceInfo: Equatable, Sendable, CustomStringConvertible {
  public let address: String
  public let name: String?
  public let isPaired: Bool
  public let hasSerialPortService: Bool

  public init(
    address: String,
    name: String? = nil,
    isPaired: Bool = true,
    hasSerialPortService: Bool = false
  ) {
    self.address = address
    self.name = name
    self.isPaired = isPaired
    self.hasSerialPortService = hasSerialPortService
  }

  public var description: String {
    // Address is deliberately redacted; name is display-only metadata.
    "paired=\(isPaired) spp=\(hasSerialPortService) name=\(name ?? "<unknown>")"
  }
}

/// Hints for selecting the Classic device. macOS does not expose a public
/// mapping from a CoreBluetooth peripheral UUID to the Classic Bluetooth
/// address, so `bleIdentifier` is retained only as context/diagnostics; the
/// resolver uses a persisted address/name or paired SPP/Bose devices.
public struct RFCOMTargetHint: Equatable, Sendable {
  public let preferredAddress: String?
  public let preferredName: String?
  public let bleIdentifier: UUID?

  public init(
    preferredAddress: String? = nil,
    preferredName: String? = nil,
    bleIdentifier: UUID? = nil
  ) {
    self.preferredAddress = preferredAddress
    self.preferredName = preferredName
    self.bleIdentifier = bleIdentifier
  }

  public static let none = RFCOMTargetHint()
}

/// Resolved Classic target plus channel discovery provenance.
public struct RFCOMMResolvedTarget: Equatable, Sendable {
  public let device: RFCOMMDeviceInfo
  public let channel: UInt8
  public let discoveryPath: String
  public let channelSource: String

  public init(
    device: RFCOMMDeviceInfo,
    channel: UInt8,
    discoveryPath: String,
    channelSource: String
  ) {
    self.device = device
    self.channel = channel
    self.discoveryPath = discoveryPath
    self.channelSource = channelSource
  }
}

/// Device lookup abstraction (`IOBluetooth` wrapper in production, fake in
/// tests).
public protocol RFCOMMDeviceCatalog: Sendable {
  /// Paired Classic devices. Throws `RFCOMMError.poweredOff`/`.bluetoothUnavailable`.
  func pairedDevices() throws -> [RFCOMMDeviceInfo]
  /// SDP serial-port (`0x1101`) RFCOMM channel for `device`, or nil when SDP
  /// has no usable record (caller falls back to the known control channel).
  func serialPortChannel(for device: RFCOMMDeviceInfo) -> UInt8?
}

/// Device + channel resolution boundary.
public protocol RFCOMMChannelResolving: Sendable {
  func resolve(hint: RFCOMTargetHint) throws -> RFCOMMResolvedTarget
}

/// Pure resolver: persisted address → persisted name → paired SPP service
/// (`0x1101`) → Bose-like paired device. Channel comes from the SDP serial
/// port record when available, otherwise the documented fallback channel 2.
public struct StandardRFCOMMChannelResolver: RFCOMMChannelResolving, Sendable {
  public let catalog: any RFCOMMDeviceCatalog
  public let fallbackChannel: UInt8

  public init(
    catalog: any RFCOMMDeviceCatalog,
    fallbackChannel: UInt8 = BmapRFCOMM.defaultFallbackChannel
  ) {
    self.catalog = catalog
    self.fallbackChannel = fallbackChannel
  }

  public func resolve(hint: RFCOMTargetHint) throws -> RFCOMMResolvedTarget {
    let devices = try catalog.pairedDevices().filter(\.isPaired)
    guard !devices.isEmpty else {
      throw RFCOMMError.notPaired(nil)
    }

    if let rawAddress = hint.preferredAddress,
      let wanted = Self.normalizeAddress(rawAddress), !wanted.isEmpty
    {
      guard let match = devices.first(where: { Self.normalizeAddress($0.address) == wanted }) else {
        throw RFCOMMError.notPaired("saved Classic address is not paired")
      }
      return resolved(device: match, discoveryPath: "persistedAddress")
    }

    if let rawName = hint.preferredName,
      let wanted = Self.normalizeName(rawName), !wanted.isEmpty
    {
      let matches = devices.filter { Self.normalizeName($0.name) == wanted }
      let match = matches.first(where: \.hasSerialPortService) ?? matches.first
      guard let match else {
        throw RFCOMMError.notPaired("saved Classic name is not paired")
      }
      return resolved(device: match, discoveryPath: "persistedName")
    }

    let sppDevices = devices.filter(\.hasSerialPortService)
    if let boseSPP = sppDevices.first(where: { Self.isBoseLike($0.name) }) {
      return resolved(device: boseSPP, discoveryPath: "pairedSPP")
    }
    if let anySPP = sppDevices.first {
      return resolved(device: anySPP, discoveryPath: "pairedSPP")
    }
    if let bose = devices.first(where: { Self.isBoseLike($0.name) }) {
      return resolved(device: bose, discoveryPath: "pairedBose")
    }
    throw RFCOMMError.notPaired(nil)
  }

  private func resolved(
    device: RFCOMMDeviceInfo,
    discoveryPath: String
  ) -> RFCOMMResolvedTarget {
    if let sdpChannel = catalog.serialPortChannel(for: device),
      (1...30).contains(sdpChannel)
    {
      return RFCOMMResolvedTarget(
        device: device,
        channel: sdpChannel,
        discoveryPath: discoveryPath,
        channelSource: "sdp"
      )
    }
    return RFCOMMResolvedTarget(
      device: device,
      channel: fallbackChannel,
      discoveryPath: discoveryPath,
      channelSource: "fallback-\(fallbackChannel)"
    )
  }

  static func normalizeAddress(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let compact = raw.filter { $0.isHexDigit }.uppercased()
    return compact.isEmpty ? nil : compact
  }

  static func normalizeName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return collapsed.isEmpty ? nil : collapsed.lowercased()
  }

  static func isBoseLike(_ name: String?) -> Bool {
    guard let normalized = normalizeName(name) else { return false }
    return normalized.contains("bose") || normalized.contains("quietcomfort")
      || normalized.contains("qc ultra") || normalized.contains("qc45")
  }
}

/// Sessions-level guard ensuring only one RFCOMM client is open at a time.
public final class RFCOMMClientGate: @unchecked Sendable {
  public static let shared = RFCOMMClientGate()

  private let lock = NSLock()
  private var activeToken: UUID?

  public init() {}

  public var isInUse: Bool {
    lock.lock()
    defer { lock.unlock() }
    return activeToken != nil
  }

  /// Acquires the single RFCOMM client slot or throws `.connectionInProgress`.
  public func acquire() throws -> UUID {
    lock.lock()
    defer { lock.unlock() }
    guard activeToken == nil else {
      throw RFCOMMError.connectionInProgress
    }
    let token = UUID()
    activeToken = token
    return token
  }

  /// Releases the slot only if `token` still owns it.
  public func release(_ token: UUID) {
    lock.lock()
    defer { lock.unlock() }
    if activeToken == token {
      activeToken = nil
    }
  }
}
