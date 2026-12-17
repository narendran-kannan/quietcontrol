import BmapCore
import BmapLink
import Foundation

/// Typed failure for audio-sources reads (QC-16). Transport, decode, and
/// session errors are mapped at the session boundary so `AppModel`/UI never
/// depend on `BmapLinkError`/`BmapDecodeError`.
public enum AudioSourcesFailure: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case disconnected
  case cancelled
  case timeout
  /// Device reported `FuncNotSupported`/`OpNotSupported`/`FBlockNotSupported`
  /// (for example `4.9` local address or `4.5` metadata unavailable).
  case unsupported
  case malformedResponse
  case deviceError(String)
  case protocolError(String)
  case unexpectedResponse(String)
  case failed(String)

  public var description: String {
    switch self {
    case .notReady:
      "Headphone session is not ready"
    case .disconnected:
      "Connection closed before the audio-sources request completed"
    case .cancelled:
      "Audio-sources request was cancelled"
    case .timeout:
      "Audio-sources request timed out"
    case .unsupported:
      "Audio sources are not supported on this device"
    case .malformedResponse:
      "Invalid audio-sources response"
    case .deviceError(let detail):
      "Device error: \(detail)"
    case .protocolError(let detail):
      "Protocol error: \(detail)"
    case .unexpectedResponse(let detail):
      "Unexpected audio-sources response: \(detail)"
    case .failed(let detail):
      "Audio-sources request failed: \(detail)"
    }
  }

  public var isUnsupported: Bool {
    self == .unsupported
  }

  public var isRetryable: Bool {
    switch self {
    case .notReady, .cancelled, .disconnected, .unsupported:
      false
    case .timeout, .malformedResponse, .deviceError, .protocolError, .unexpectedResponse,
      .failed:
      true
    }
  }

  /// Maps errors from `HeadphoneSession`, `BmapLink`, and `BmapCore` decoders
  /// into the app-layer failure type.
  public static func map(_ error: Error) -> AudioSourcesFailure {
    if let failure = error as? AudioSourcesFailure {
      return failure
    }
    if let decodeError = error as? BmapDecodeError {
      _ = decodeError
      return .malformedResponse
    }
    if let validationError = error as? BmapValidationError {
      _ = validationError
      return .malformedResponse
    }
    if let sessionError = error as? SessionError {
      switch sessionError {
      case .notReady:
        return .notReady
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        return .deviceError(detail.description)
      default:
        return .failed(sessionError.description)
      }
    }
    if let linkError = error as? BmapLinkError {
      switch linkError {
      case .timeout:
        return .timeout
      case .cancelled:
        return .cancelled
      case .notConnected, .transportClosed:
        return .disconnected
      case .protocolError(let detail):
        switch detail.code.protocolErrorKind {
        case .functionNotSupported, .operationNotSupportedOrAuthRequired, .blockNotSupported:
          return .unsupported
        default:
          return .deviceError(detail.description)
        }
      case .transportFailure(let detail):
        return .failed(detail)
      case .malformedResponse:
        return .malformedResponse
      case .unconfirmed(let address, let expected, let actual):
        _ = address
        return .unexpectedResponse(
          "unconfirmed expected [\(hexString(expected))] actual [\(hexString(actual))]")
      case .unexpectedResponse(let response):
        return .unexpectedResponse(
          "\(response.operator) payload [\(hexString(response.payload))]")
      case .invalidRequest(let detail):
        return .failed(detail)
      }
    }
    if error is CancellationError {
      return .cancelled
    }
    return .failed(String(describing: error))
  }
}

/// Per-host metadata loading state for the fast/metadata two-pass read model.
public enum HostMetadataState: Equatable, Sendable {
  /// Fast pass painted the remembered host; `4.5` metadata is queued or in
  /// flight.
  case loading
  /// `4.5` metadata read succeeded (the name may still be nil when empty,
  /// NUL-only, or invalid UTF-8).
  case loaded
  /// `4.5` metadata read failed for this host; the host remains in the list.
  case failed(AudioSourcesFailure)
}

/// One remembered host in a reconciled audio-sources snapshot.
///
/// `isConnected`/`flags` reflect the `4.5` linked bit/raw status only once
/// `metadataState == .loaded` (`isConnectionKnown`); before then they default
/// to false/0 rather than guessing. `isActive` and `isThisMac` are derived
/// from `5.1` and `4.9` respectively. A host never disappears when metadata
/// fails, and metadata updates never reorder the canonical address order.
public struct RememberedHost: Equatable, Sendable {
  public let address: DeviceAddress
  public let name: String?
  public let isConnected: Bool
  public let isConnectionKnown: Bool
  public let isActive: Bool
  public let isThisMac: Bool
  /// Raw `4.5` status flags byte (bit 0 linked); 0 before metadata loads.
  public let flags: UInt8
  public let metadataState: HostMetadataState

  public init(
    address: DeviceAddress,
    name: String? = nil,
    isConnected: Bool = false,
    isConnectionKnown: Bool = false,
    isActive: Bool = false,
    isThisMac: Bool = false,
    flags: UInt8 = 0,
    metadataState: HostMetadataState = .loading
  ) {
    self.address = address
    self.name = name
    self.isConnected = isConnected
    self.isConnectionKnown = isConnectionKnown
    self.isActive = isActive
    self.isThisMac = isThisMac
    self.flags = flags
    self.metadataState = metadataState
  }

  public var rawFlags: UInt8 { flags }
  public var isMetadataLoaded: Bool { metadataState == .loaded }
  public var isMetadataFailed: Bool {
    if case .failed = metadataState { return true }
    return false
  }
  public var metadataFailure: AudioSourcesFailure? {
    if case .failed(let failure) = metadataState { return failure }
    return nil
  }
  public var isMetadataLoading: Bool { metadataState == .loading }
  public var isLinked: Bool { isConnected && isConnectionKnown }
}

/// Reconciled audio-sources snapshot: stable remembered-host order plus
/// active/auxiliary/this-Mac truth and separate partial-failure indicators for
/// the fast pass (`4.4` host list, `5.1` active source, `4.9` local address).
public struct AudioSourcesSnapshot: Equatable, Sendable {
  public let remembered: [RememberedHost]
  /// Deterministic first valid Bluetooth address from `5.1` (or nil for
  /// none/auxiliary/unknown/failure).
  public let activeAddress: DeviceAddress?
  /// All complete Bluetooth addresses parsed from `5.1` in wire order (used
  /// by future switching logic and tests; `activeAddress` is the first).
  public let activeAddresses: [DeviceAddress]
  public let auxiliaryActive: Bool
  public let thisMacAddress: DeviceAddress?
  /// True only when `5.1` succeeded and reported a recognized state
  /// (none/auxiliary/Bluetooth with an address). False means "Active stream
  /// not reported" rather than guessing.
  public let activeReported: Bool
  public let lastUpdated: Date
  public let hostListFailure: AudioSourcesFailure?
  public let activeSourceFailure: AudioSourcesFailure?
  public let localAddressFailure: AudioSourcesFailure?

  public init(
    remembered: [RememberedHost],
    activeAddress: DeviceAddress?,
    activeAddresses: [DeviceAddress] = [],
    auxiliaryActive: Bool,
    thisMacAddress: DeviceAddress?,
    activeReported: Bool,
    lastUpdated: Date,
    hostListFailure: AudioSourcesFailure? = nil,
    activeSourceFailure: AudioSourcesFailure? = nil,
    localAddressFailure: AudioSourcesFailure? = nil
  ) {
    self.remembered = remembered
    self.activeAddress = activeAddress
    self.activeAddresses = activeAddresses
    self.auxiliaryActive = auxiliaryActive
    self.thisMacAddress = thisMacAddress
    self.activeReported = activeReported
    self.lastUpdated = lastUpdated
    self.hostListFailure = hostListFailure
    self.activeSourceFailure = activeSourceFailure
    self.localAddressFailure = localAddressFailure
  }

  public var hostListUnsupported: Bool { hostListFailure?.isUnsupported == true }
  public var activeSourceUnsupported: Bool { activeSourceFailure?.isUnsupported == true }
  public var localAddressUnsupported: Bool { localAddressFailure?.isUnsupported == true }

  /// All fast-pass sources were unsupported, so the section is unavailable.
  public var isUnsupported: Bool {
    hostListFailure?.isUnsupported == true && activeSourceFailure?.isUnsupported == true
  }

  /// Returns a copy with one host's `4.5` metadata merged in place. Missing
  /// addresses leave the snapshot unchanged; order and selection-derived
  /// fields (`isActive`, `isThisMac`) are preserved.
  public func updatingHostMetadata(address: DeviceAddress, info: HostInfo) -> AudioSourcesSnapshot {
    replacingHost(address: address) { host in
      RememberedHost(
        address: host.address,
        name: info.name,
        isConnected: info.isLinked,
        isConnectionKnown: true,
        isActive: host.isActive,
        isThisMac: host.isThisMac,
        flags: info.status,
        metadataState: .loaded
      )
    }
  }

  /// Returns a copy with one host's metadata failure recorded in place while
  /// keeping any previously known data, order, and host presence.
  public func markingHostMetadataFailed(
    address: DeviceAddress,
    failure: AudioSourcesFailure
  ) -> AudioSourcesSnapshot {
    replacingHost(address: address) { host in
      RememberedHost(
        address: host.address,
        name: host.name,
        isConnected: host.isConnected,
        isConnectionKnown: host.isConnectionKnown,
        isActive: host.isActive,
        isThisMac: host.isThisMac,
        flags: host.flags,
        metadataState: .failed(failure)
      )
    }
  }

  private func replacingHost(
    address: DeviceAddress,
    transform: (RememberedHost) -> RememberedHost
  ) -> AudioSourcesSnapshot {
    guard let index = remembered.firstIndex(where: { $0.address == address }) else {
      return self
    }
    var updated = remembered
    updated[index] = transform(updated[index])
    return AudioSourcesSnapshot(
      remembered: updated,
      activeAddress: activeAddress,
      activeAddresses: activeAddresses,
      auxiliaryActive: auxiliaryActive,
      thisMacAddress: thisMacAddress,
      activeReported: activeReported,
      lastUpdated: lastUpdated,
      hostListFailure: hostListFailure,
      activeSourceFailure: activeSourceFailure,
      localAddressFailure: localAddressFailure
    )
  }

  /// True when every remembered host finished metadata loading (loaded or
  /// failed; no `.loading` hosts remain).
  public var isMetadataComplete: Bool {
    remembered.allSatisfy { !$0.isMetadataLoading }
  }
}

/// Per-connection cache entry for `4.9` local address. Deterministic results
/// (success/unsupported/malformed) are sticky for the link generation so
/// refreshes do not re-query; transient failures are not cached.
public struct AudioSourcesLocalAddressCache: Equatable, Sendable {
  public let connectionGeneration: UInt64
  public let address: DeviceAddress?
  public let failure: AudioSourcesFailure?
  public let isSticky: Bool

  public init(
    connectionGeneration: UInt64,
    address: DeviceAddress?,
    failure: AudioSourcesFailure?,
    isSticky: Bool
  ) {
    self.connectionGeneration = connectionGeneration
    self.address = address
    self.failure = failure
    self.isSticky = isSticky
  }
}

/// Output of one fast pass over a `BmapLink`: the snapshot plus an optional
/// cache update for `4.9`.
public struct AudioSourcesFastPass: Equatable, Sendable {
  public let snapshot: AudioSourcesSnapshot
  /// Non-nil only when this pass queried `4.9` and produced a sticky result.
  public let localAddressCache: AudioSourcesLocalAddressCache?

  public init(snapshot: AudioSourcesSnapshot, localAddressCache: AudioSourcesLocalAddressCache?) {
    self.snapshot = snapshot
    self.localAddressCache = localAddressCache
  }
}

/// Session-facing result of the fast pass, tagged with the connection
/// generation it was read on so stale results can be discarded.
public struct AudioSourcesFastResult: Equatable, Sendable {
  public let snapshot: AudioSourcesSnapshot
  public let connectionGeneration: UInt64

  public init(snapshot: AudioSourcesSnapshot, connectionGeneration: UInt64) {
    self.snapshot = snapshot
    self.connectionGeneration = connectionGeneration
  }
}

/// Session-facing result of a single `4.5` host metadata read.
public struct HostMetadataReadResult: Equatable, Sendable {
  public let address: DeviceAddress
  public let info: HostInfo
  public let rawPayload: [UInt8]
  public let connectionGeneration: UInt64

  public init(
    address: DeviceAddress,
    info: HostInfo,
    rawPayload: [UInt8] = [],
    connectionGeneration: UInt64
  ) {
    self.address = address
    self.info = info
    self.rawPayload = rawPayload
    self.connectionGeneration = connectionGeneration
  }
}

/// Read-only BMAP audio-sources reader over `BmapLink` (QC-16).
///
/// Issues only GET requests expecting STATUS: `4.4` remembered host list,
/// `5.1` active source, `4.9` local address (cached per connection), and
/// `4.5` per-host metadata. It never sends SET/SETGET/START and never probes
/// `4.14`. Fast-pass requests are bounded by `listTimeout` and each `4.5`
/// metadata request by `metadataTimeout`; host-list/active-source/local
/// failures are recorded separately in the snapshot so partial results paint.
public struct AudioSourcesReader: Sendable {
  public let listTimeout: Duration
  public let metadataTimeout: Duration

  public init(
    listTimeout: Duration = .seconds(4),
    metadataTimeout: Duration = .seconds(3)
  ) {
    self.listTimeout = listTimeout
    self.metadataTimeout = metadataTimeout
  }

  /// Fast pass: `4.4` + `5.1` (+ cached/one-time `4.9`) with per-request
  /// timeouts. Partial failures are captured in the snapshot; cancellation
  /// aborts the pass with `.cancelled` so callers never apply stale results.
  public func readFast(
    using link: BmapLink,
    cachedLocalAddress: AudioSourcesLocalAddressCache? = nil,
    connectionGeneration: UInt64,
    now: Date = Date()
  ) async throws -> AudioSourcesFastPass {
    if Task.isCancelled { throw AudioSourcesFailure.cancelled }

    var parsedHostList: HostList?
    var hostListFailure: AudioSourcesFailure?
    do {
      let response = try await link.request(
        BmapRequests.getHostList(),
        expecting: .status,
        timeout: listTimeout,
        tag: "sources.fast.hostList"
      )
      parsedHostList = try HostList(payload: response.payload)
    } catch {
      let failure = AudioSourcesFailure.map(error)
      if failure == .cancelled { throw failure }
      hostListFailure = failure
    }

    if Task.isCancelled { throw AudioSourcesFailure.cancelled }

    var parsedActiveSource: AudioSource?
    var activeSourceFailure: AudioSourcesFailure?
    do {
      let response = try await link.request(
        BmapRequests.getActiveSource(),
        expecting: .status,
        timeout: listTimeout,
        tag: "sources.fast.activeSource"
      )
      parsedActiveSource = try AudioSource(payload: response.payload)
    } catch {
      let failure = AudioSourcesFailure.map(error)
      if failure == .cancelled { throw failure }
      activeSourceFailure = failure
    }

    if Task.isCancelled { throw AudioSourcesFailure.cancelled }

    var localAddress: DeviceAddress?
    var localAddressFailure: AudioSourcesFailure?
    var cacheUpdate: AudioSourcesLocalAddressCache?
    if let cached = cachedLocalAddress,
      cached.connectionGeneration == connectionGeneration
    {
      localAddress = cached.address
      localAddressFailure = cached.failure
    } else {
      do {
        let response = try await link.request(
          BmapRequests.getLocalAddress(),
          expecting: .status,
          timeout: listTimeout,
          tag: "sources.fast.localAddress"
        )
        let decoded = try LocalAddress(payload: response.payload).address
        localAddress = decoded
        cacheUpdate = AudioSourcesLocalAddressCache(
          connectionGeneration: connectionGeneration,
          address: decoded,
          failure: nil,
          isSticky: true
        )
      } catch {
        let failure = AudioSourcesFailure.map(error)
        if failure == .cancelled { throw failure }
        localAddressFailure = failure
        let sticky: Bool
        switch failure {
        case .unsupported, .malformedResponse:
          sticky = true
        default:
          sticky = false
        }
        if sticky {
          cacheUpdate = AudioSourcesLocalAddressCache(
            connectionGeneration: connectionGeneration,
            address: nil,
            failure: failure,
            isSticky: true
          )
        }
      }
    }

    let activeAddress = parsedActiveSource?.activeAddress
    let activeAddresses: [DeviceAddress] = {
      guard let parsedActiveSource, parsedActiveSource.type == .bluetooth else { return [] }
      return parsedActiveSource.addresses
    }()
    let activeReported = parsedActiveSource?.activeReported ?? false
    let auxiliaryActive = parsedActiveSource?.auxiliaryActive ?? false

    let remembered: [RememberedHost] =
      parsedHostList?.addresses.map { address in
        RememberedHost(
          address: address,
          name: nil,
          isConnected: false,
          isConnectionKnown: false,
          isActive: address == activeAddress,
          isThisMac: address == localAddress,
          flags: 0,
          metadataState: .loading
        )
      } ?? []

    let snapshot = AudioSourcesSnapshot(
      remembered: remembered,
      activeAddress: activeAddress,
      activeAddresses: activeAddresses,
      auxiliaryActive: auxiliaryActive,
      thisMacAddress: localAddress,
      activeReported: activeReported,
      lastUpdated: now,
      hostListFailure: hostListFailure,
      activeSourceFailure: activeSourceFailure,
      localAddressFailure: localAddressFailure
    )
    return AudioSourcesFastPass(snapshot: snapshot, localAddressCache: cacheUpdate)
  }

  /// Reads one host's `4.5` metadata (`[addr×6, status, ?, ?, name...]`) via a
  /// bounded GET. Rejects a response whose embedded address does not match the
  /// requested host as malformed.
  public func readHostMetadata(
    address: DeviceAddress,
    using link: BmapLink
  ) async throws -> HostInfo {
    if Task.isCancelled { throw AudioSourcesFailure.cancelled }
    do {
      let response = try await link.request(
        BmapRequests.getHostInfo(address: address),
        expecting: .status,
        timeout: metadataTimeout,
        tag: "sources.metadata.host"
      )
      let info = try HostInfo(payload: response.payload)
      guard info.address == address else {
        throw AudioSourcesFailure.malformedResponse
      }
      return info
    } catch {
      throw AudioSourcesFailure.map(error)
    }
  }
}
