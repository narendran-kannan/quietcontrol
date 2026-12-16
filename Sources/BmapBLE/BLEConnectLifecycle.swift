import Foundation

/// Stages of a single connect attempt.
public enum BLEConnectPhase: Equatable, Sendable {
  case waitingForBluetooth
  case findingPeripheral
  case scanningService
  case scanningBroad
  case connecting
  case discoveringService
  case discoveringCharacteristics
  case enablingNotifications
  case ready
  case finished
}

/// Cleanup actions required when a connect attempt terminates abnormally
/// (timeout, cancellation, or failure). Returned at most once.
public struct BLECleanupActions: Equatable, Sendable {
  public let stopScan: Bool
  public let removePeripheralDelegate: Bool
  public let cancelPeripheralConnection: Bool

  public init(
    stopScan: Bool = false,
    removePeripheralDelegate: Bool = false,
    cancelPeripheralConnection: Bool = false
  ) {
    self.stopScan = stopScan
    self.removePeripheralDelegate = removePeripheralDelegate
    self.cancelPeripheralConnection = cancelPeripheralConnection
  }

  public static let none = BLECleanupActions()

  public var isEmpty: Bool {
    !stopScan && !removePeripheralDelegate && !cancelPeripheralConnection
  }
}

/// Pure connect-lifecycle state reducer: tracks the current phase, whether a
/// scan is active, and whether this attempt owns a peripheral connection. It
/// guarantees that abort cleanup (stop scan, detach delegate, cancel
/// connection) is produced exactly once even when timeout and cancellation race.
public struct BLEConnectLifecycle: Equatable, Sendable {
  public private(set) var phase: BLEConnectPhase = .waitingForBluetooth
  public private(set) var scanActive = false
  public private(set) var connectionInUse = false
  public private(set) var peripheralDelegateAttached = false
  public private(set) var isTerminal = false

  public var isActive: Bool {
    !isTerminal
  }

  public init() {}

  public mutating func setPhase(_ phase: BLEConnectPhase) {
    guard !isTerminal else { return }
    self.phase = phase
  }

  public mutating func setScanActive(_ active: Bool) {
    guard !isTerminal else { return }
    scanActive = active
  }

  public mutating func setConnectionInUse(_ active: Bool) {
    guard !isTerminal else { return }
    connectionInUse = active
  }

  public mutating func setPeripheralDelegateAttached(_ attached: Bool) {
    guard !isTerminal else { return }
    peripheralDelegateAttached = attached
  }

  /// Completes a successful connect: stop any lingering scan but keep the
  /// peripheral connected (the new link owns it). Returns cleanup once.
  public mutating func finishReady() -> BLECleanupActions {
    guard !isTerminal else { return .none }
    let stopScan = scanActive
    scanActive = false
    connectionInUse = false
    peripheralDelegateAttached = false
    isTerminal = true
    phase = .ready
    return BLECleanupActions(stopScan: stopScan)
  }

  /// Aborts an incomplete attempt (timeout, cancellation, or failure). The
  /// first call returns the cleanup actions; later calls return nil so cleanup
  /// and continuation resumption happen exactly once.
  public mutating func abort() -> BLECleanupActions? {
    guard !isTerminal else { return nil }
    let actions = BLECleanupActions(
      stopScan: scanActive,
      removePeripheralDelegate: peripheralDelegateAttached,
      cancelPeripheralConnection: connectionInUse
    )
    scanActive = false
    connectionInUse = false
    peripheralDelegateAttached = false
    isTerminal = true
    phase = .finished
    return actions
  }
}
