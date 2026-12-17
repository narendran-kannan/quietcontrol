import Carbon
import Foundation

/// Carbon-based system-wide hotkey registrar (`RegisterEventHotKey` +
/// `InstallEventHandler`). Carbon global hotkeys do not require Accessibility
/// permission and need no third-party dependency. Events are delivered on the
/// main event loop; the registrar routes them through its `onTrigger` closure.
final class CarbonHotkeyRegistrar: HotkeyRegistering, @unchecked Sendable {
  /// Four-character signature 'QCHK'.
  private static let signature: OSType = 0x5143_484B
  private static let conflictStatus: OSStatus = -9878  // eventHotKeyExistsErr

  private let lock = NSLock()
  private var handlerRef: EventHandlerRef?
  private var hotKeyRefs: [HotkeyAction: EventHotKeyRef] = [:]
  private var actionsByID: [UInt32: HotkeyAction] = [:]
  private var handler: (@Sendable (HotkeyAction) -> Void)?

  var onTrigger: (@Sendable (HotkeyAction) -> Void)? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return handler
    }
    set {
      lock.lock()
      handler = newValue
      lock.unlock()
    }
  }

  private static let carbonCallback: EventHandlerUPP = { _, eventRef, userData in
    guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
    let registrar = Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(userData).takeUnretainedValue()
    return registrar.handleCarbonEvent(eventRef)
  }

  private func handleCarbonEvent(_ event: EventRef) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
      event,
      EventParamName(kEventParamDirectObject),
      EventParamType(typeEventHotKeyID),
      nil,
      MemoryLayout<EventHotKeyID>.size,
      nil,
      &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == Self.signature else {
      return OSStatus(eventNotHandledErr)
    }
    lock.lock()
    let action = actionsByID[hotKeyID.id]
    let callback = handler
    lock.unlock()
    if let action, let callback {
      callback(action)
    }
    return noErr
  }

  private func ensureHandlerLocked() throws {
    if handlerRef != nil { return }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    var ref: EventHandlerRef?
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      Self.carbonCallback,
      1,
      &spec,
      Unmanaged.passUnretained(self).toOpaque(),
      &ref
    )
    guard status == noErr, let ref else {
      throw HotkeyRegistrationError.failed("Could not install hotkey event handler (OSStatus \(status))")
    }
    handlerRef = ref
  }

  func register(action: HotkeyAction, shortcut: HotkeyShortcut) throws {
    lock.lock()
    defer { lock.unlock() }
    try ensureHandlerLocked()
    if let existing = hotKeyRefs.removeValue(forKey: action) {
      UnregisterEventHotKey(existing)
    }
    actionsByID = actionsByID.filter { $0.value != action }
    var hotKeyRef: EventHotKeyRef?
    let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.carbonID)
    let status = RegisterEventHotKey(
      shortcut.carbonKeyCode,
      shortcut.carbonModifiers,
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &hotKeyRef
    )
    guard status == noErr, let hotKeyRef else {
      if status == Self.conflictStatus {
        throw HotkeyRegistrationError.conflict
      }
      throw HotkeyRegistrationError.failed(
        "Could not register \(shortcut.displayString) (OSStatus \(status))")
    }
    hotKeyRefs[action] = hotKeyRef
    actionsByID[action.carbonID] = action
  }

  func unregister(action: HotkeyAction) {
    lock.lock()
    defer { lock.unlock() }
    if let ref = hotKeyRefs.removeValue(forKey: action) {
      UnregisterEventHotKey(ref)
    }
    actionsByID = actionsByID.filter { $0.value != action }
  }

  func unregisterAll() {
    lock.lock()
    defer { lock.unlock() }
    for ref in hotKeyRefs.values {
      UnregisterEventHotKey(ref)
    }
    hotKeyRefs.removeAll()
    actionsByID.removeAll()
    if let handlerRef {
      RemoveEventHandler(handlerRef)
      self.handlerRef = nil
    }
  }
}
