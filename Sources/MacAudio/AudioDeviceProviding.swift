import Foundation

/// Abstraction over CoreAudio HAL enumeration/default switching/change
/// observation so `MacAudio` and AppModel tests never touch real audio
/// settings.
///
/// Methods are synchronous because the CoreAudio HAL calls are synchronous
/// property reads/writes. Implementations should be `Sendable` (the CoreAudio
/// provider serializes listener state with a lock).
public protocol AudioDeviceProviding: Sendable {
  /// Enumerate ALL CoreAudio devices (input and output). Callers filter
  /// output-capable devices via `AudioDeviceDescriptor.isOutput`.
  func enumerateDevices() throws -> [AudioDeviceDescriptor]

  /// Current macOS default output device id, or nil when none/unavailable.
  func defaultOutputDeviceID() throws -> AudioOutputDeviceID?

  /// Sets the macOS default output device. Must not be called speculatively by
  /// the provider itself; `MacAudioRecoveryController` only invokes this for a
  /// matched Bose candidate.
  func setDefaultOutputDevice(_ id: AudioOutputDeviceID) throws

  /// Registers a handler invoked when devices or the default output change.
  /// Returns a token used for `removeChangeListener`.
  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID

  /// Removes a previously registered change listener. Safe if already gone.
  func removeChangeListener(_ id: UUID)
}

/// Inert provider used by explicit/test `AppModel` initializers and as a safe
/// default. Performs no CoreAudio calls and never changes system audio output.
public struct NoopAudioDeviceProvider: AudioDeviceProviding {
  public init() {}

  public func enumerateDevices() throws -> [AudioDeviceDescriptor] {
    []
  }

  public func defaultOutputDeviceID() throws -> AudioOutputDeviceID? {
    nil
  }

  public func setDefaultOutputDevice(_ id: AudioOutputDeviceID) throws {
    throw MacAudioFailure.deviceNotFound
  }

  public func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    UUID()
  }

  public func removeChangeListener(_ id: UUID) {}
}
