import CoreAudio
import Foundation

/// Abstraction over CoreAudio HAL microphone-in-use detection so the monitor
/// and rules engine tests never touch real audio devices or require
/// microphone permission.
///
/// Detection is read-only: it inspects input-capable devices' running/IO state
/// via `kAudioDevicePropertyDeviceIsRunning` (input scope when supported) and
/// `kAudioDevicePropertyDeviceIsRunningSomewhere`. No audio is captured or
/// recorded and no TCC microphone prompt is triggered by reading HAL
/// properties.
public protocol MicrophoneActivityProviding: Sendable {
  /// Returns true when any input-capable CoreAudio device is currently running.
  func isAnyInputDeviceRunning() throws -> Bool

  /// Registers a handler invoked when input-device running state or the
  /// device list changes. Returns a token for `removeChangeListener`.
  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID

  /// Removes a previously registered listener. Safe if already removed.
  func removeChangeListener(_ id: UUID)
}

/// Inert provider used by explicit/test `AppModel` initializers and as a safe
/// default. Performs no CoreAudio calls and always reports inactive.
public struct NoopMicrophoneActivityProvider: MicrophoneActivityProviding {
  public init() {}

  public func isAnyInputDeviceRunning() throws -> Bool {
    false
  }

  public func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    UUID()
  }

  public func removeChangeListener(_ id: UUID) {}
}

/// CoreAudio HAL implementation of [`MicrophoneActivityProviding`].
///
/// - Enumerates devices through `kAudioHardwarePropertyDevices` and filters to
///   input-capable devices using `kAudioDevicePropertyStreamConfiguration` on
///   the input scope.
/// - Reads `kAudioDevicePropertyDeviceIsRunning` on the input scope first (so
///   an output-only playback session on a combo device does not count as a
///   meeting), falling back to `kAudioDevicePropertyDeviceIsRunningSomewhere`
///   when the scoped property is unavailable. Property reads are defensive and
///   never throw or crash; enumeration failures map to `MacAudioFailure`.
/// - Change observation registers a system `kAudioHardwarePropertyDevices`
///   listener plus per-input-device property listeners, all on a private
///   serial queue, and removes every listener on stop/deinit.
/// - No microphone recording, audio capture, or special permission is used.
///   Creating the provider performs no CoreAudio calls.
public final class CoreAudioMicrophoneActivityProvider: MicrophoneActivityProviding,
  @unchecked Sendable
{
  private struct ListenerRegistration {
    let objectID: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope
    let block: AudioObjectPropertyListenerBlock
  }

  private let listenerQueue = DispatchQueue(
    label: "io.github.quietcontrol.macaudio.microphone-listeners")
  private let lock = NSLock()
  private var registrations: [UUID: [ListenerRegistration]] = [:]
  private let coreProvider = CoreAudioDeviceProvider()

  public init() {}

  deinit {
    removeAllListeners()
  }

  public func isAnyInputDeviceRunning() throws -> Bool {
    let devices: [AudioDeviceDescriptor]
    do {
      devices = try coreProvider.enumerateDevices()
    } catch {
      throw MacAudioFailure.map(error)
    }
    for device in devices where device.inputChannelCount > 0 {
      if Self.isInputDeviceRunning(AudioDeviceID(device.id.rawValue)) {
        return true
      }
    }
    return false
  }

  public func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    var registered: [ListenerRegistration] = []
    let system = AudioObjectID(kAudioObjectSystemObject)
    var devicesAddress = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      guard let self else { return }
      self.rebuildDeviceListeners(for: token, handler: handler)
      handler()
    }
    if AudioObjectAddPropertyListenerBlock(
      system, &devicesAddress, listenerQueue, devicesBlock) == noErr
    {
      registered.append(
        ListenerRegistration(
          objectID: system,
          selector: kAudioHardwarePropertyDevices,
          scope: kAudioObjectPropertyScopeGlobal,
          block: devicesBlock
        ))
    }

    for inputDevice in Self.inputDeviceIDs() {
      registered.append(
        contentsOf: Self.deviceListenerRegistrations(
          deviceID: inputDevice,
          queue: listenerQueue,
          handler: handler
        ))
    }

    lock.lock()
    registrations[token] = registered
    lock.unlock()
    return token
  }

  public func removeChangeListener(_ id: UUID) {
    lock.lock()
    let registered = registrations.removeValue(forKey: id) ?? []
    lock.unlock()
    remove(registered)
  }

  private func rebuildDeviceListeners(
    for token: UUID,
    handler: @escaping @Sendable () -> Void
  ) {
    lock.lock()
    guard let existing = registrations[token] else {
      lock.unlock()
      return
    }
    lock.unlock()
    // Keep the system devices listener; replace per-device listeners.
    let systemAndOther = existing.filter {
      $0.objectID == AudioObjectID(kAudioObjectSystemObject)
    }
    let previousDeviceRegistrations = existing.filter {
      $0.objectID != AudioObjectID(kAudioObjectSystemObject)
    }
    remove(previousDeviceRegistrations)
    var updated = systemAndOther
    for inputDevice in Self.inputDeviceIDs() {
      updated.append(
        contentsOf: Self.deviceListenerRegistrations(
          deviceID: inputDevice,
          queue: listenerQueue,
          handler: handler
        ))
    }
    lock.lock()
    if registrations[token] != nil {
      registrations[token] = updated
    }
    lock.unlock()
  }

  private func removeAllListeners() {
    lock.lock()
    let all = registrations
    registrations.removeAll()
    lock.unlock()
    for entries in all.values {
      remove(entries)
    }
  }

  private func remove(_ entries: [ListenerRegistration]) {
    for entry in entries {
      var address = AudioObjectPropertyAddress(
        mSelector: entry.selector,
        mScope: entry.scope,
        mElement: kAudioObjectPropertyElementMain
      )
      _ = AudioObjectRemovePropertyListenerBlock(
        entry.objectID, &address, listenerQueue, entry.block)
    }
  }

  private static func inputDeviceIDs() -> [AudioDeviceID] {
    guard let devices = try? CoreAudioDeviceProvider().enumerateDevices() else { return [] }
    return devices.filter { $0.inputChannelCount > 0 }.map { AudioDeviceID($0.id.rawValue) }
  }

  private static func deviceListenerRegistrations(
    deviceID: AudioDeviceID,
    queue: DispatchQueue,
    handler: @escaping @Sendable () -> Void
  ) -> [ListenerRegistration] {
    var results: [ListenerRegistration] = []
    let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
      (kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeInput),
      (kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal),
    ]
    for (selector, scope) in selectors {
      var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
      )
      let block: AudioObjectPropertyListenerBlock = { _, _ in
        handler()
      }
      if AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, block) == noErr {
        results.append(
          ListenerRegistration(
            objectID: deviceID,
            selector: selector,
            scope: scope,
            block: block
          ))
      }
    }
    return results
  }

  private static func isInputDeviceRunning(_ deviceID: AudioDeviceID) -> Bool {
    if let value = uint32Property(
      deviceID, selector: kAudioDevicePropertyDeviceIsRunning,
      scope: kAudioObjectPropertyScopeInput)
    {
      return value != 0
    }
    if let value = uint32Property(
      deviceID, selector: kAudioDevicePropertyDeviceIsRunningSomewhere,
      scope: kAudioObjectPropertyScopeGlobal)
    {
      return value != 0
    }
    if let value = uint32Property(
      deviceID, selector: kAudioDevicePropertyDeviceIsRunning,
      scope: kAudioObjectPropertyScopeGlobal)
    {
      return value != 0
    }
    return false
  }

  private static func uint32Property(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope
  ) -> UInt32? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: scope,
      mElement: kAudioObjectPropertyElementMain
    )
    guard AudioObjectHasProperty(objectID, &address) else { return nil }
    var value: UInt32 = 0
    var dataSize = UInt32(MemoryLayout<UInt32>.size)
    let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, &value)
    guard status == noErr else { return nil }
    return value
  }
}

/// Debounce configuration for [`MicrophoneActivityMonitor`]. Defaults follow
/// the proven 1.5 s start / 3 s end delays so brief mic probes and short gaps
/// between meeting apps' audio streams do not flap the context.
public struct MicrophoneActivityConfiguration: Equatable, Sendable {
  public var startDelay: Duration
  public var endDelay: Duration

  public init(
    startDelay: Duration = .milliseconds(1_500),
    endDelay: Duration = .seconds(3)
  ) {
    self.startDelay = startDelay
    self.endDelay = endDelay
  }

  public static let `default` = MicrophoneActivityConfiguration()
}

/// Debounced, event-driven microphone-in-use monitor.
///
/// - A raw `true` must persist for `startDelay` (1.5 s) before `onChange(true)`
///   fires; a quick mic probe shorter than that is ignored.
/// - Once active, `false` must persist for `endDelay` (3 s) before
///   `onChange(false)` fires; a brief gap that returns to `true` is ignored.
/// - Uses the injected `MacAudioClock` (no busy polling); only one timer task is
///   kept and cancelled on state changes/`stop()`/`deinit`.
/// - Provider listener is registered only between `start()` and `stop()`.
/// - `onChange` may be invoked from a background queue; main-actor callers hop
///   to their own isolation domain.
public final class MicrophoneActivityMonitor: @unchecked Sendable {
  private let provider: any MicrophoneActivityProviding
  private let clock: any MacAudioClock
  private let configuration: MicrophoneActivityConfiguration
  private let onChange: @Sendable (Bool) -> Void
  private let lock = NSLock()

  private var listenerToken: UUID?
  private var running = false
  private var rawActive = false
  private var publishedActive = false
  private var timerTask: Task<Void, Never>?
  private var timerGeneration: UInt64 = 0
  private var pendingTarget: Bool?
  private var lastFailureStorage: MacAudioFailure?

  public init(
    provider: any MicrophoneActivityProviding = NoopMicrophoneActivityProvider(),
    clock: any MacAudioClock = MacAudioSystemClock(),
    configuration: MicrophoneActivityConfiguration = .default,
    onChange: @escaping @Sendable (Bool) -> Void
  ) {
    self.provider = provider
    self.clock = clock
    self.configuration = configuration
    self.onChange = onChange
  }

  deinit {
    stop()
  }

  public var isMicrophoneActive: Bool {
    lock.lock()
    defer { lock.unlock() }
    return publishedActive
  }

  public var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return running
  }

  public var lastFailure: MacAudioFailure? {
    lock.lock()
    defer { lock.unlock() }
    return lastFailureStorage
  }

  /// Starts listening and evaluates the current provider state. Idempotent.
  public func start() {
    lock.lock()
    if running {
      lock.unlock()
      return
    }
    running = true
    rawActive = false
    publishedActive = false
    pendingTarget = nil
    lastFailureStorage = nil
    timerGeneration &+= 1
    timerTask?.cancel()
    timerTask = nil
    lock.unlock()

    let token = provider.addChangeListener { [weak self] in
      self?.handleProviderChange()
    }
    lock.lock()
    if running {
      listenerToken = token
    } else {
      lock.unlock()
      provider.removeChangeListener(token)
      return
    }
    lock.unlock()
    refreshRawState()
  }

  /// Stops listening, cancels any pending debounce timer, and removes the
  /// provider listener. Idempotent.
  public func stop() {
    lock.lock()
    guard running || listenerToken != nil || timerTask != nil else {
      lock.unlock()
      return
    }
    running = false
    rawActive = false
    publishedActive = false
    pendingTarget = nil
    timerGeneration &+= 1
    timerTask?.cancel()
    timerTask = nil
    let token = listenerToken
    listenerToken = nil
    lock.unlock()
    if let token {
      provider.removeChangeListener(token)
    }
  }

  private func handleProviderChange() {
    refreshRawState()
  }

  private func refreshRawState() {
    let active: Bool
    do {
      active = try provider.isAnyInputDeviceRunning()
    } catch {
      let failure = MacAudioFailure.map(error)
      lock.lock()
      lastFailureStorage = failure
      lock.unlock()
      active = false
    }
    lock.lock()
    guard running else {
      lock.unlock()
      return
    }
    rawActive = active
    let published = publishedActive
    if active == published {
      // Raw state agrees with published state; cancel any pending transition.
      if pendingTarget != nil {
        pendingTarget = nil
        timerGeneration &+= 1
        timerTask?.cancel()
        timerTask = nil
      }
      lock.unlock()
      return
    }
    // A transition is needed. If the same transition is already pending, keep
    // the existing timer so repeated events do not extend debounce windows.
    if pendingTarget == active {
      lock.unlock()
      return
    }
    pendingTarget = active
    timerGeneration &+= 1
    let newGeneration = timerGeneration
    timerTask?.cancel()
    let delay = active ? configuration.startDelay : configuration.endDelay
    let clock = self.clock
    let task = Task { [weak self] in
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      self?.timerFired(generation: newGeneration, target: active)
    }
    timerTask = task
    lock.unlock()
  }

  private func timerFired(generation: UInt64, target: Bool) {
    let notify: Bool
    lock.lock()
    guard running, generation == timerGeneration, pendingTarget == target else {
      lock.unlock()
      return
    }
    pendingTarget = nil
    timerTask = nil
    // Re-check raw state captured by provider listener; if it changed while the
    // timer was in flight, the listener already updated rawActive/cancelled.
    guard rawActive == target, publishedActive != target else {
      lock.unlock()
      return
    }
    publishedActive = target
    notify = true
    lock.unlock()
    if notify {
      onChange(target)
    }
  }
}
