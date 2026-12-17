import BmapCore
import Foundation

/// CoreAudio output monitor: builds [`MacAudioOutputSnapshot`] values from an
/// injected [`AudioDeviceProviding`], reads/switches the default output with
/// read-back verification, and optionally forwards CoreAudio change
/// notifications.
///
/// Change observation is a lazily-started, single listener registration owned
/// by this object; `stopObserving()`/`deinit` remove it from the provider so
/// no listener leaks. AppModel also refreshes explicitly on panel open, source
/// switches, pairing source refreshes, and user actions, so correctness does
/// not depend on callbacks firing.
public final class MacAudioMonitor: @unchecked Sendable {
  private let provider: any AudioDeviceProviding
  private let now: @Sendable () -> Date
  private let lock = NSLock()
  private var observationToken: UUID?

  public init(
    provider: any AudioDeviceProviding = CoreAudioDeviceProvider(),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.provider = provider
    self.now = now
  }

  public func currentSnapshot(localAddress: DeviceAddress?) throws -> MacAudioOutputSnapshot {
    let devices: [AudioDeviceDescriptor]
    let defaultID: AudioOutputDeviceID?
    do {
      devices = try provider.enumerateDevices()
      defaultID = try provider.defaultOutputDeviceID()
    } catch {
      throw MacAudioFailure.map(error)
    }
    return MacAudioOutputMatcher.makeSnapshot(
      devices: devices,
      defaultOutputID: defaultID,
      localAddress: localAddress,
      timestamp: now()
    )
  }

  public func defaultOutputID() throws -> AudioOutputDeviceID? {
    do {
      return try provider.defaultOutputDeviceID()
    } catch {
      throw MacAudioFailure.map(error)
    }
  }

  public func defaultOutput(localAddress: DeviceAddress?) throws -> AudioOutputDevice? {
    try currentSnapshot(localAddress: localAddress).defaultOutput
  }

  /// Switches the default output to `id` (must be a current output-capable
  /// device), reads the default back, and returns the refreshed snapshot. The
  /// caller is responsible for restricting automatic switches to a matched
  /// Bose candidate; this low-level method rejects unknown/non-output devices
  /// and verifies the switch via read-back.
  @discardableResult
  public func setDefaultOutput(
    _ id: AudioOutputDeviceID,
    localAddress: DeviceAddress?
  ) throws -> MacAudioOutputSnapshot {
    let before = try currentSnapshot(localAddress: localAddress)
    guard let device = before.outputs.first(where: { $0.id == id }) else {
      throw MacAudioFailure.deviceNotFound
    }
    guard device.isOutput else {
      throw MacAudioFailure.notOutputDevice(name: device.name)
    }
    do {
      try provider.setDefaultOutputDevice(id)
    } catch {
      throw MacAudioFailure.map(error)
    }
    let readBackID: AudioOutputDeviceID?
    do {
      readBackID = try provider.defaultOutputDeviceID()
    } catch {
      throw MacAudioFailure.map(error)
    }
    guard readBackID == id else {
      let after = try? currentSnapshot(localAddress: localAddress)
      let actualName = after?.defaultOutput?.name
      throw MacAudioFailure.readBackMismatch(
        expectedDeviceName: device.name,
        actualDeviceName: actualName
      )
    }
    return try currentSnapshot(localAddress: localAddress)
  }

  /// Starts (or replaces) change observation. The handler is invoked on the
  /// provider's callback queue; callers should hop to their own isolation
  /// domain if needed.
  public func startObserving(_ handler: @escaping @Sendable () -> Void) {
    stopObserving()
    let token = provider.addChangeListener(handler)
    lock.lock()
    observationToken = token
    lock.unlock()
  }

  public func stopObserving() {
    lock.lock()
    let token = observationToken
    observationToken = nil
    lock.unlock()
    if let token {
      provider.removeChangeListener(token)
    }
  }

  deinit {
    stopObserving()
  }
}
