import Foundation

/// Characteristic preference exposed by the CLI and future app settings.
public enum BLECharacteristicPreference: String, Equatable, Sendable {
  /// Prefer the secure characteristic, falling back to the unsecure one if the
  /// secure one is missing, unusable, or fails to enable notifications.
  case auto
  /// Only try the secure characteristic.
  case secure
  /// Only try the unsecure characteristic.
  case unsecure
}

/// Role of the selected BMAP GATT characteristic.
public enum BLECharacteristicRole: String, Equatable, Sendable {
  case secure
  case unsecure
}

/// CoreBluetooth-free characteristic properties used by the selection logic.
public struct BLECharacteristicDescriptor: Equatable, Sendable {
  public let uuid: String
  public let hasNotify: Bool
  public let hasWriteWithoutResponse: Bool
  public let hasWrite: Bool

  public init(
    uuid: String,
    hasNotify: Bool,
    hasWriteWithoutResponse: Bool,
    hasWrite: Bool = false
  ) {
    self.uuid = uuid
    self.hasNotify = hasNotify
    self.hasWriteWithoutResponse = hasWriteWithoutResponse
    self.hasWrite = hasWrite
  }

  /// The BLE transport always writes with `.withoutResponse` and needs
  /// notifications for replies, so a characteristic is usable only when it
  /// supports both notify and write-without-response.
  public var isUsable: Bool {
    hasNotify && hasWriteWithoutResponse
  }
}

/// A usable characteristic candidate in preference order.
public struct BLECharacteristicCandidate: Equatable, Sendable {
  public let role: BLECharacteristicRole
  public let uuid: String
  public let usesWriteWithoutResponse: Bool

  public init(role: BLECharacteristicRole, uuid: String, usesWriteWithoutResponse: Bool) {
    self.role = role
    self.uuid = uuid
    self.usesWriteWithoutResponse = usesWriteWithoutResponse
  }
}

/// Pure characteristic selection: prefers secure `C65B8F2F...`, falls back to
/// unsecure `D417C028...` only when secure is missing or unusable in `auto`.
public enum BLECharacteristicSelector {
  public static let secureCharacteristicUUID = BmapBLE.secureCharacteristicUUID
  public static let unsecureCharacteristicUUID = BmapBLE.unsecureCharacteristicUUID

  /// Returns usable candidates in the order they should be tried. If the
  /// secure characteristic is present and usable but enabling notifications
  /// later fails, the caller tries the next candidate (unsecure) only in
  /// `auto` mode.
  public static func rankedCandidates(
    from descriptors: [BLECharacteristicDescriptor],
    preference: BLECharacteristicPreference
  ) -> [BLECharacteristicCandidate] {
    let roles: [BLECharacteristicRole]
    switch preference {
    case .secure:
      roles = [.secure]
    case .unsecure:
      roles = [.unsecure]
    case .auto:
      roles = [.secure, .unsecure]
    }

    var candidates: [BLECharacteristicCandidate] = []
    for role in roles {
      let expectedUUID =
        role == .secure ? secureCharacteristicUUID : unsecureCharacteristicUUID
      guard
        let descriptor = descriptors.first(where: {
          $0.uuid.uppercased() == expectedUUID
        }),
        descriptor.isUsable
      else {
        continue
      }
      candidates.append(
        BLECharacteristicCandidate(
          role: role,
          uuid: expectedUUID,
          usesWriteWithoutResponse: true
        )
      )
    }
    return candidates
  }
}

/// Pure advertisement matching used by the broad discovery scan.
public enum BLEAdvertisementMatcher {
  /// Bose Corporation's Bluetooth SIG company identifier, little-endian on air.
  public static let boseCompanyID: UInt16 = 0x009E

  public static func matchesBoseManufacturerData(_ bytes: [UInt8]?) -> Bool {
    guard let bytes, bytes.count >= 2 else { return false }
    let companyID = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
    return companyID == boseCompanyID
  }

  public static func isBoseLikeName(_ name: String?) -> Bool {
    guard let name else { return false }
    let lower = name.lowercased()
    return lower.contains("bose") || lower.contains("quietcomfort") || lower.contains("qc ultra")
  }

  /// Broad-scan predicate. FEBE service scans and manufacturer-data matching do
  /// not depend on the advertised name, so renamed headphones remain
  /// discoverable; the name check is only an extra fallback in the broad scan.
  public static func matchesBose(
    manufacturerData: [UInt8]?,
    advertisedName: String?,
    peripheralName: String?
  ) -> Bool {
    if matchesBoseManufacturerData(manufacturerData) {
      return true
    }
    if isBoseLikeName(advertisedName) {
      return true
    }
    return isBoseLikeName(peripheralName)
  }
}

/// Which discovery stage found the peripheral.
public enum BLEDiscoveryPath: String, Equatable, Sendable {
  case cachedIdentifier
  case connectedPeripheral
  case serviceScan
  case broadScan
}

/// Captured identity/diagnostics for a ready link. `advertisedName` is for
/// display/diagnostics only and is never used for model detection; model
/// detection belongs to BMAP product-ID reads above the transport.
public struct BmapBLELinkInfo: Equatable, Sendable {
  public let peripheralIdentifier: UUID
  public let advertisedName: String?
  public let characteristicRole: BLECharacteristicRole
  public let characteristicUUID: String
  public let usesWriteWithoutResponse: Bool
  public let rssi: Int?
  public let discoveryPath: BLEDiscoveryPath

  public init(
    peripheralIdentifier: UUID,
    advertisedName: String?,
    characteristicRole: BLECharacteristicRole,
    characteristicUUID: String,
    usesWriteWithoutResponse: Bool,
    rssi: Int?,
    discoveryPath: BLEDiscoveryPath
  ) {
    self.peripheralIdentifier = peripheralIdentifier
    self.advertisedName = advertisedName
    self.characteristicRole = characteristicRole
    self.characteristicUUID = characteristicUUID
    self.usesWriteWithoutResponse = usesWriteWithoutResponse
    self.rssi = rssi
    self.discoveryPath = discoveryPath
  }
}
