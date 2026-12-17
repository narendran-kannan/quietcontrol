import CoreAudio
import Foundation

/// CoreAudio HAL implementation of [`AudioDeviceProviding`].
///
/// - Enumeration: `kAudioHardwarePropertyDevices`; output capability is
///   determined from `kAudioDevicePropertyStreamConfiguration` output-scope
///   buffer channel counts (`> 0`). Device name (`kAudioObjectPropertyName`,
///   falling back to `kAudioDevicePropertyDeviceNameCFString`) and UID
///   (`kAudioDevicePropertyDeviceUID`) are read defensively with no force
///   unwraps.
/// - Default output: reads/writes `kAudioHardwarePropertyDefaultOutputDevice`
///   via `AudioObjectGetPropertyData`/`AudioObjectSetPropertyData`. The
///   separate `kAudioHardwarePropertyDefaultSystemOutputDevice` (alert/system
///   sounds) is intentionally NOT modified: the primary output device is the
///   authoritative macOS "Output" selection, and leaving system-sound routing
///   alone avoids overriding a user's separate alert-output preference.
/// - Change observation: CoreAudio property listener blocks on the system
///   object for `kAudioHardwarePropertyDevices` and
///   `kAudioHardwarePropertyDefaultOutputDevice`, dispatched on a private
///   serial queue, with explicit removal on `removeChangeListener`/`deinit`.
/// - No microphone recording, audio capture, or special permissions are used.
///   Creating the provider performs no CoreAudio calls; work only happens when
///   monitor/controller methods are invoked.
public final class CoreAudioDeviceProvider: AudioDeviceProviding, @unchecked Sendable {
  private struct ListenerRegistration {
    let selector: AudioObjectPropertySelector
    let block: AudioObjectPropertyListenerBlock
  }

  private let listenerQueue = DispatchQueue(label: "io.github.quietcontrol.macaudio.listeners")
  private let lock = NSLock()
  private var registrations: [UUID: [ListenerRegistration]] = [:]

  public init() {}

  deinit {
    removeAllListeners()
  }

  // MARK: Enumeration

  public func enumerateDevices() throws -> [AudioDeviceDescriptor] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    let sizeStatus = AudioObjectGetPropertyDataSize(system, &address, 0, nil, &dataSize)
    guard sizeStatus == noErr else {
      throw MacAudioFailure.enumerationFailed(code: sizeStatus)
    }
    let idSize = MemoryLayout<AudioDeviceID>.size
    guard idSize > 0 else { return [] }
    let count = Int(dataSize) / idSize
    var ids = [AudioDeviceID](repeating: 0, count: count)
    if count > 0 {
      var mutableSize = dataSize
      let status = AudioObjectGetPropertyData(
        system, &address, 0, nil, &mutableSize, &ids)
      guard status == noErr else {
        throw MacAudioFailure.enumerationFailed(code: status)
      }
    }
    return ids.map { deviceID in
      let id = AudioOutputDeviceID(rawValue: deviceID)
      let outputChannels = channelCount(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput)
      let inputChannels = channelCount(deviceID: deviceID, scope: kAudioObjectPropertyScopeInput)
      let name =
        stringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName)
        ?? stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString)
      let uid = stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID)
      return AudioDeviceDescriptor(
        id: id,
        name: name ?? "Audio Device \(deviceID)",
        uid: uid ?? "",
        outputChannelCount: outputChannels,
        inputChannelCount: inputChannels
      )
    }
  }

  // MARK: Default output

  public func defaultOutputDeviceID() throws -> AudioOutputDeviceID? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var deviceID: AudioDeviceID = 0
    var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(system, &address, 0, nil, &dataSize, &deviceID)
    guard status == noErr else {
      throw MacAudioFailure.defaultOutputReadFailed(code: status)
    }
    if deviceID == AudioDeviceID(kAudioObjectUnknown) {
      return nil
    }
    return AudioOutputDeviceID(rawValue: deviceID)
  }

  public func setDefaultOutputDevice(_ id: AudioOutputDeviceID) throws {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var deviceID: AudioDeviceID = id.rawValue
    let status = AudioObjectSetPropertyData(
      system,
      &address,
      0,
      nil,
      UInt32(MemoryLayout<AudioDeviceID>.size),
      &deviceID
    )
    guard status == noErr else {
      throw MacAudioFailure.defaultOutputSwitchFailed(code: status)
    }
  }

  // MARK: Change observation

  public func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    let selectors: [AudioObjectPropertySelector] = [
      kAudioHardwarePropertyDevices,
      kAudioHardwarePropertyDefaultOutputDevice,
    ]
    var registered: [ListenerRegistration] = []
    let system = AudioObjectID(kAudioObjectSystemObject)
    for selector in selectors {
      var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )
      let block: AudioObjectPropertyListenerBlock = { _, _ in
        handler()
      }
      let status = AudioObjectAddPropertyListenerBlock(
        system, &address, listenerQueue, block)
      if status == noErr {
        registered.append(ListenerRegistration(selector: selector, block: block))
      }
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

  private func removeAllListeners() {
    lock.lock()
    let all = registrations
    registrations.removeAll()
    lock.unlock()
    for registrations in all.values {
      remove(registrations)
    }
  }

  private func remove(_ registrations: [ListenerRegistration]) {
    let system = AudioObjectID(kAudioObjectSystemObject)
    for registration in registrations {
      var address = AudioObjectPropertyAddress(
        mSelector: registration.selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
      )
      _ = AudioObjectRemovePropertyListenerBlock(
        system, &address, listenerQueue, registration.block)
    }
  }

  // MARK: Defensive CoreAudio property helpers

  private func channelCount(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreamConfiguration,
      mScope: scope,
      mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
      dataSize > 0
    else { return 0 }
    let alignment = MemoryLayout<AudioBufferList>.alignment
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(dataSize), alignment: alignment)
    defer { raw.deallocate() }
    var mutableSize = dataSize
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &mutableSize, raw) == noErr else {
      return 0
    }
    let bufferList = UnsafeMutableAudioBufferListPointer(
      raw.assumingMemoryBound(to: AudioBufferList.self))
    var channels = 0
    for buffer in bufferList {
      channels += Int(buffer.mNumberChannels)
    }
    return channels
  }

  private func stringProperty(
    deviceID: AudioDeviceID,
    selector: AudioObjectPropertySelector
  ) -> String? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var value: Unmanaged<CFString>?
    var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) { pointer in
      AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, pointer)
    }
    guard status == noErr, let value else { return nil }
    let string = value.takeRetainedValue() as String
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
