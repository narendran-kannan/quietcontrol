import BmapCore
import Foundation

/// Identified headphone and safe diagnostics. Identity always comes from the
/// read-only `0.3`/`0.5` BMAP requests; advertised BLE names are never used for
/// model detection.
public struct DeviceInfo: Equatable, Sendable, CustomStringConvertible {
  public let productID: UInt16
  public let variant: UInt8
  public let firmware: String
  public let diagnostics: LinkDiagnostics

  public init(
    productID: UInt16,
    variant: UInt8,
    firmware: String,
    diagnostics: LinkDiagnostics = LinkDiagnostics()
  ) {
    self.productID = productID
    self.variant = variant
    self.firmware = firmware
    self.diagnostics = diagnostics
  }

  public var model: ProductModel {
    ProductModel(productID: productID)
  }

  public var productHex: String {
    String(format: "0x%04X", productID)
  }

  public var characteristic: String? {
    diagnostics.characteristic
  }

  /// Identifier-free description safe for logs and state descriptions.
  public var description: String {
    "\(model) [\(productHex)] firmware \(firmware) (\(diagnostics.redactedDescription))"
  }
}

/// Device family/model class detected from the BMAP product ID.
public enum DeviceModelClass: String, Equatable, Sendable, CaseIterable {
  case qcUltraGen1Headphones
  case qcUltraGen2Headphones
  case qcUltraEarbuds2
  case unknown

  public var isKnown: Bool { self != .unknown }
}

/// Which read/write path QC-14 should use for Immersive Audio.
///
/// * `.spatialAudio5_15` — Gen 1 QC Ultra headphones (`0x4066`): `5.15`
///   GET/SETGET.
/// * `.audioModesSettings31_10` — Gen 2 QC Ultra headphones (`0x4082`) and
///   QC Ultra Earbuds 2 (`0x4062`): guarded `31.10` live-settings path.
/// * `.none` — unknown/unsupported product: conservative, no Immersive writes.
///
/// QC-14 consumes `DeviceCapabilities.immersivePath`; it must not hard-code
/// model names. Per-device/firmware overrides can replace the base matrix.
public enum ImmersivePath: String, Equatable, Sendable, CaseIterable {
  case spatialAudio5_15
  case audioModesSettings31_10
  case none
}

/// Capability of the optional `4.12` route-source command. Unknown until an
/// attempt observes the response or a profile override supplies it; callers
/// fall back to `4.1`/`4.2` when unknown/unsupported.
public enum RoutingCapability: String, Equatable, Sendable, CaseIterable {
  case unknown
  case supported
  case unsupported
}

/// Earbuds battery records advertised by the product profile. Headphones use
/// the primary/combined battery record instead. Mapping is documented as an
/// open hardware verification item (ANALYSIS_AND_PLAN §3.6 #7).
public enum EarbudsBatteryComponent: String, Equatable, Sendable, CaseIterable {
  case right
  case left
  case chargingCase = "case"
  case combined
}

/// Which guarded write protocol profile QC-14 uses for Immersive Audio.
///
/// The profile is separate from `immersiveWritesEnabled`: the profile names
/// the protocol path (and therefore which validators/guards apply), while
/// `immersiveWritesEnabled` is the per-model/firmware safety gate.
///
/// Default policy (QC-14):
/// - `0x4066` (Gen 1, `.spatialAudio5_15`): profile `.spatialAudio5_15`,
///   writes enabled by default so hardware verification can exercise the
///   guarded `5.15` SETGET path. Still marked hardware-needed until verified.
/// - `0x4082` / `0x4062` (Gen 2 headphones / Earbuds 2,
///   `.audioModesSettings31_10`): profile `.audioModesSettings31_10`, writes
///   **disabled** by default because guarded `31.10` writes are unverified on
///   available hardware. Read-only resolution/display remains allowed. Tests
///   and future verified firmware profiles can enable writes through
///   `DeviceCapabilityOverride(immersiveWritesEnabled: true)`.
/// - Unknown products (`.none`): profile `.none`, writes always disabled.
public enum ImmersiveWriteProfile: String, Equatable, Sendable, CaseIterable {
  case none
  case spatialAudio5_15
  case audioModesSettings31_10
}

/// Read-only capability snapshot computed from product ID + firmware and
/// optional per-device overrides. A conservative unknown product reports no
/// feature/write capabilities and `.none` Immersive path.
public struct DeviceCapabilities: Equatable, Sendable {
  public let productID: UInt16
  public let modelClass: DeviceModelClass
  public let listeningModesSupported: Bool
  public let immersivePath: ImmersivePath
  /// Guarded Immersive write protocol profile for the selected path.
  public let immersiveWriteProfile: ImmersiveWriteProfile
  /// Per-profile write gate. Defaults are conservative for unverified
  /// hardware; see `ImmersiveWriteProfile` and the resolver table below.
  public let immersiveWritesEnabled: Bool
  public let audioSourcesSupported: Bool
  public let pairingSupported: Bool
  public let earbudsBatteryComponents: [EarbudsBatteryComponent]
  public let routing4_12: RoutingCapability
  /// False for unknown product IDs: session capability probing and future
  /// feature code stay read-only for unrecognized hardware.
  public let supportsConfigurationWrites: Bool

  public init(
    productID: UInt16,
    modelClass: DeviceModelClass,
    listeningModesSupported: Bool,
    immersivePath: ImmersivePath,
    immersiveWriteProfile: ImmersiveWriteProfile = .none,
    immersiveWritesEnabled: Bool = false,
    audioSourcesSupported: Bool,
    pairingSupported: Bool,
    earbudsBatteryComponents: [EarbudsBatteryComponent],
    routing4_12: RoutingCapability,
    supportsConfigurationWrites: Bool
  ) {
    self.productID = productID
    self.modelClass = modelClass
    self.listeningModesSupported = listeningModesSupported
    self.immersivePath = immersivePath
    self.immersiveWriteProfile = immersiveWriteProfile
    self.immersiveWritesEnabled = immersiveWritesEnabled
    self.audioSourcesSupported = audioSourcesSupported
    self.pairingSupported = pairingSupported
    self.earbudsBatteryComponents = earbudsBatteryComponents
    self.routing4_12 = routing4_12
    self.supportsConfigurationWrites = supportsConfigurationWrites
  }

  /// True only when writes are enabled *and* the write profile matches the
  /// resolved Immersive path. Production code must use this (never a
  /// hard-coded product ID) before attempting an Immersive write.
  public var supportsImmersiveWrites: Bool {
    guard immersiveWritesEnabled else { return false }
    switch (immersivePath, immersiveWriteProfile) {
    case (.spatialAudio5_15, .spatialAudio5_15),
      (.audioModesSettings31_10, .audioModesSettings31_10):
      return true
    default:
      return false
    }
  }

  /// Read-only Immersive resolution is possible when a supported path exists,
  /// regardless of the write gate.
  public var supportsImmersiveRead: Bool {
    immersivePath != .none
  }
}

/// Per-product override hook (future settings/profile overrides). Nil fields
/// inherit the built-in matrix.
public struct DeviceCapabilityOverride: Equatable, Sendable {
  public var listeningModesSupported: Bool?
  public var immersivePath: ImmersivePath?
  public var immersiveWriteProfile: ImmersiveWriteProfile?
  public var immersiveWritesEnabled: Bool?
  public var audioSourcesSupported: Bool?
  public var pairingSupported: Bool?
  public var earbudsBatteryComponents: [EarbudsBatteryComponent]?
  public var routing4_12: RoutingCapability?
  public var supportsConfigurationWrites: Bool?

  public init(
    listeningModesSupported: Bool? = nil,
    immersivePath: ImmersivePath? = nil,
    immersiveWriteProfile: ImmersiveWriteProfile? = nil,
    immersiveWritesEnabled: Bool? = nil,
    audioSourcesSupported: Bool? = nil,
    pairingSupported: Bool? = nil,
    earbudsBatteryComponents: [EarbudsBatteryComponent]? = nil,
    routing4_12: RoutingCapability? = nil,
    supportsConfigurationWrites: Bool? = nil
  ) {
    self.listeningModesSupported = listeningModesSupported
    self.immersivePath = immersivePath
    self.immersiveWriteProfile = immersiveWriteProfile
    self.immersiveWritesEnabled = immersiveWritesEnabled
    self.audioSourcesSupported = audioSourcesSupported
    self.pairingSupported = pairingSupported
    self.earbudsBatteryComponents = earbudsBatteryComponents
    self.routing4_12 = routing4_12
    self.supportsConfigurationWrites = supportsConfigurationWrites
  }

  public func apply(to base: DeviceCapabilities) -> DeviceCapabilities {
    DeviceCapabilities(
      productID: base.productID,
      modelClass: base.modelClass,
      listeningModesSupported: listeningModesSupported ?? base.listeningModesSupported,
      immersivePath: immersivePath ?? base.immersivePath,
      immersiveWriteProfile: immersiveWriteProfile ?? base.immersiveWriteProfile,
      immersiveWritesEnabled: immersiveWritesEnabled ?? base.immersiveWritesEnabled,
      audioSourcesSupported: audioSourcesSupported ?? base.audioSourcesSupported,
      pairingSupported: pairingSupported ?? base.pairingSupported,
      earbudsBatteryComponents: earbudsBatteryComponents ?? base.earbudsBatteryComponents,
      routing4_12: routing4_12 ?? base.routing4_12,
      supportsConfigurationWrites: supportsConfigurationWrites ?? base.supportsConfigurationWrites
    )
  }
}

/// Built-in product matrix + override application.
///
/// | Product ID | Model | Listening modes | Immersive path/profile | Immersive writes | Routing 4.12 |
/// |---|---|---|---|---|---|
/// | `0x4066` | QC Ultra Headphones Gen 1 | yes | `5.15` / `.spatialAudio5_15` | **enabled** (guarded, hardware-verify pending) | unknown |
/// | `0x4082` | QC Ultra Headphones Gen 2 | yes | `31.10` / `.audioModesSettings31_10` | **disabled by default** (unverified; read-only resolution allowed) | unknown |
/// | `0x4062` | QC Ultra Earbuds 2 | yes | `31.10` / `.audioModesSettings31_10` | **disabled by default** (unverified; read-only resolution allowed) | unknown |
/// | other | unknown (conservative) | no | none / `.none` | disabled | unknown |
///
/// `4.12` remains `.unknown` until a caller attempts it or a profile override
/// supplies a result. Immersive writes can only be enabled for the matching
/// path/profile and only through the guarded `ImmersiveAudioController`.
public enum DeviceCapabilityResolver {
  public static let qcUltraGen1ProductID: UInt16 = 0x4066
  public static let qcUltraGen2ProductID: UInt16 = 0x4082
  public static let qcUltraEarbuds2ProductID: UInt16 = 0x4062

  public static func baseCapabilities(productID: UInt16, firmware: String) -> DeviceCapabilities {
    // Firmware is accepted so future firmware-specific gate changes can use it
    // without changing call sites; the base matrix keys on product ID only.
    _ = firmware
    switch productID {
    case qcUltraGen1ProductID:
      return DeviceCapabilities(
        productID: productID,
        modelClass: .qcUltraGen1Headphones,
        listeningModesSupported: true,
        immersivePath: .spatialAudio5_15,
        immersiveWriteProfile: .spatialAudio5_15,
        immersiveWritesEnabled: true,
        audioSourcesSupported: true,
        pairingSupported: true,
        earbudsBatteryComponents: [],
        routing4_12: .unknown,
        supportsConfigurationWrites: true
      )
    case qcUltraGen2ProductID:
      return DeviceCapabilities(
        productID: productID,
        modelClass: .qcUltraGen2Headphones,
        listeningModesSupported: true,
        immersivePath: .audioModesSettings31_10,
        immersiveWriteProfile: .audioModesSettings31_10,
        immersiveWritesEnabled: false,
        audioSourcesSupported: true,
        pairingSupported: true,
        earbudsBatteryComponents: [],
        routing4_12: .unknown,
        supportsConfigurationWrites: true
      )
    case qcUltraEarbuds2ProductID:
      return DeviceCapabilities(
        productID: productID,
        modelClass: .qcUltraEarbuds2,
        listeningModesSupported: true,
        immersivePath: .audioModesSettings31_10,
        immersiveWriteProfile: .audioModesSettings31_10,
        immersiveWritesEnabled: false,
        audioSourcesSupported: true,
        pairingSupported: true,
        earbudsBatteryComponents: [.right, .left, .chargingCase, .combined],
        routing4_12: .unknown,
        supportsConfigurationWrites: true
      )
    default:
      return DeviceCapabilities(
        productID: productID,
        modelClass: .unknown,
        listeningModesSupported: false,
        immersivePath: .none,
        immersiveWriteProfile: .none,
        immersiveWritesEnabled: false,
        audioSourcesSupported: false,
        pairingSupported: false,
        earbudsBatteryComponents: [],
        routing4_12: .unknown,
        supportsConfigurationWrites: false
      )
    }
  }

  public static func resolve(
    productID: UInt16,
    firmware: String,
    override: DeviceCapabilityOverride? = nil
  ) -> DeviceCapabilities {
    let base = baseCapabilities(productID: productID, firmware: firmware)
    return override?.apply(to: base) ?? base
  }
}
