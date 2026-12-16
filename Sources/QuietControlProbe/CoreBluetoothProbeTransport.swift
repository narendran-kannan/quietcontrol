import CoreBluetooth
import Foundation
import QuietControlProbeCore

public struct CharacteristicSelection: Equatable, Sendable {
  public let role: String
  public let uuid: String
  public let usesWriteWithoutResponse: Bool

  public init(role: String, uuid: String, usesWriteWithoutResponse: Bool) {
    self.role = role
    self.uuid = uuid
    self.usesWriteWithoutResponse = usesWriteWithoutResponse
  }
}

/// CoreBluetooth implementation of the read-only probe transport.
///
/// All waits are bounded by the configured timeout. The class is synchronous
/// (condition-variable waits) so the CLI exits cleanly and deterministically;
/// CoreBluetooth callbacks run on a private serial queue and only touch state
/// while holding the shared condition lock.
public final class CoreBluetoothProbeTransport: NSObject, ProbeTransport, @unchecked Sendable {
  private let serviceUUID: CBUUID
  private let preference: CharacteristicPreference
  private let timeout: TimeInterval
  private let trace: ((String) -> Void)?
  private let queue = DispatchQueue(label: "io.github.narendran-kannan.quietcontrol.probe.bluetooth")
  private let condition = NSCondition()

  private var central: CBCentralManager?
  private var peripheral: CBPeripheral?
  private var selectedCharacteristic: CBCharacteristic?
  private var selectedRole: String?

  private var centralState: CBManagerState = .unknown
  private var scanMode: ScanMode = .none
  private var scanMatch: CBPeripheral?
  private var connectFinished = false
  private var connectError: Error?
  private var servicesFinished = false
  private var servicesError: Error?
  private var discoveredService: CBService?
  private var characteristicsFinished = false
  private var characteristicsError: Error?
  private var discoveredCharacteristics: [CBCharacteristic] = []
  private var pendingNotifyUUID: CBUUID?
  private var notifyFinishedFor: CBUUID?
  private var notifyError: Error?
  private var notifications: [[UInt8]] = []
  private var disconnected = false

  private enum ScanMode {
    case none
    case service
    case broad
  }

  public init(
    serviceUUIDString: String,
    preference: CharacteristicPreference,
    timeout: TimeInterval,
    trace: ((String) -> Void)? = nil
  ) {
    self.serviceUUID = CBUUID(string: serviceUUIDString)
    self.preference = preference
    self.timeout = timeout
    self.trace = trace
    super.init()
    self.central = CBCentralManager(
      delegate: self,
      queue: queue,
      options: [CBCentralManagerOptionShowPowerAlertKey: false]
    )
  }

  public func connectAndPrepare() throws -> CharacteristicSelection {
    try waitForBluetooth()
    guard let central else {
      throw ProbeTransportError.notReady("Bluetooth central was not initialized")
    }

    let peripheral: CBPeripheral
    if let alreadyConnected = retrieveConnectedPeripheral(central: central) {
      peripheral = alreadyConnected
    } else if let advertised = try scanForPeripheral(central: central, mode: .service) {
      peripheral = advertised
    } else {
      trace?("no peripheral advertising \(serviceUUID.uuidString); scanning broadly for Bose manufacturer data or name")
      guard let broadMatch = try scanForPeripheral(central: central, mode: .broad) else {
        throw ProbeTransportError.timeout(
          "no peripheral with service \(serviceUUID.uuidString) or Bose advertisement found within \(timeout)s")
      }
      peripheral = broadMatch
    }

    condition.lock()
    self.peripheral = peripheral
    disconnected = false
    condition.unlock()

    peripheral.delegate = self
    try ensureConnected(central: central, peripheral: peripheral)
    let service = try discoverService(peripheral: peripheral)
    let characteristics = try discoverCharacteristics(peripheral: peripheral, service: service)
    return try selectAndEnable(peripheral: peripheral, characteristics: characteristics)
  }

  public func send(_ segment: [UInt8]) throws {
    condition.lock()
    let peripheral = self.peripheral
    let characteristic = self.selectedCharacteristic
    let isDisconnected = self.disconnected
    condition.unlock()

    guard !isDisconnected, let peripheral, let characteristic else {
      throw ProbeTransportError.notReady("BLE transport is not connected")
    }
    let writeType: CBCharacteristicWriteType =
      characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
    peripheral.writeValue(Data(segment), for: characteristic, type: writeType)
  }

  public func receive(timeout: TimeInterval) throws -> [UInt8]? {
    condition.lock()
    defer { condition.unlock() }
    if !notifications.isEmpty {
      return notifications.removeFirst()
    }
    if timeout <= 0 {
      return nil
    }
    if disconnected {
      throw ProbeTransportError.bluetooth("peripheral disconnected")
    }
    let deadline = Date().addingTimeInterval(timeout)
    while notifications.isEmpty {
      if disconnected {
        throw ProbeTransportError.bluetooth("peripheral disconnected")
      }
      let remaining = deadline.timeIntervalSinceNow
      if remaining <= 0 {
        return nil
      }
      if !condition.wait(until: deadline), notifications.isEmpty {
        return nil
      }
    }
    return notifications.removeFirst()
  }

  public func close() {
    condition.lock()
    scanMode = .none
    let peripheral = self.peripheral
    let central = self.central
    condition.unlock()
    central?.stopScan()
    if let peripheral, peripheral.state == .connected || peripheral.state == .connecting {
      central?.cancelPeripheralConnection(peripheral)
    }
  }

  // MARK: - Synchronous setup helpers

  private func waitForBluetooth() throws {
    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while (centralState == .unknown || centralState == .resetting) && Date() < deadline {
      _ = condition.wait(until: deadline)
    }
    let state = centralState
    condition.unlock()

    switch state {
    case .poweredOn:
      trace?("Bluetooth powered on")
    case .unknown, .resetting:
      throw ProbeTransportError.timeout(
        "Bluetooth state did not become available within \(timeout)s (permission prompt unanswered or session locked?)")
    case .unauthorized:
      throw ProbeTransportError.bluetooth(
        "Bluetooth access is not authorized; grant permission in System Settings > Privacy & Security > Bluetooth")
    case .poweredOff:
      throw ProbeTransportError.bluetooth("Bluetooth is powered off")
    case .unsupported:
      throw ProbeTransportError.bluetooth("Bluetooth LE is unsupported on this Mac")
    @unknown default:
      throw ProbeTransportError.bluetooth("unexpected Bluetooth state \(state.rawValue)")
    }
  }

  private func retrieveConnectedPeripheral(central: CBCentralManager) -> CBPeripheral? {
    let connected = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
    guard let first = connected.first else { return nil }
    trace?("found \(connected.count) already-connected peripheral(s) with service \(serviceUUID.uuidString); using one")
    return first
  }

  private func scanForPeripheral(central: CBCentralManager, mode: ScanMode) throws -> CBPeripheral? {
    condition.lock()
    scanMode = mode
    scanMatch = nil
    condition.unlock()

    let services: [CBUUID]? = mode == .service ? [serviceUUID] : nil
    central.scanForPeripherals(
      withServices: services,
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
    )

    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while scanMatch == nil && Date() < deadline && centralState == .poweredOn {
      _ = condition.wait(until: deadline)
    }
    let match = scanMatch
    let state = centralState
    scanMode = .none
    condition.unlock()
    central.stopScan()

    if state != .poweredOn {
      throw ProbeTransportError.bluetooth("Bluetooth became unavailable while scanning")
    }
    if match != nil {
      let reason =
        mode == .service
        ? "advertises service \(serviceUUID.uuidString)"
        : "matched Bose manufacturer data (0x009E) or Bose-ish name"
      trace?("found peripheral: \(reason)")
    }
    return match
  }

  private func ensureConnected(central: CBCentralManager, peripheral: CBPeripheral) throws {
    if peripheral.state == .connected {
      trace?("peripheral was already connected")
      return
    }
    condition.lock()
    connectFinished = false
    connectError = nil
    condition.unlock()

    central.connect(peripheral, options: nil)

    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while !connectFinished && Date() < deadline {
      _ = condition.wait(until: deadline)
    }
    let finished = connectFinished
    let error = connectError
    condition.unlock()

    if !finished {
      central.cancelPeripheralConnection(peripheral)
      throw ProbeTransportError.timeout("timed out connecting to peripheral after \(timeout)s")
    }
    if let error {
      throw ProbeTransportError.bluetooth("connect failed: \(error.localizedDescription)")
    }
    trace?("connected")
  }

  private func discoverService(peripheral: CBPeripheral) throws -> CBService {
    condition.lock()
    servicesFinished = false
    servicesError = nil
    discoveredService = nil
    condition.unlock()

    peripheral.discoverServices([serviceUUID])

    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while !servicesFinished && Date() < deadline {
      _ = condition.wait(until: deadline)
    }
    let finished = servicesFinished
    let error = servicesError
    let service = discoveredService
    condition.unlock()

    guard finished else {
      throw ProbeTransportError.timeout(
        "timed out discovering service \(serviceUUID.uuidString) after \(timeout)s")
    }
    if let error {
      throw ProbeTransportError.bluetooth("service discovery failed: \(error.localizedDescription)")
    }
    guard let service else {
      throw ProbeTransportError.bluetooth("service \(serviceUUID.uuidString) not found on peripheral")
    }
    trace?("discovered service \(service.uuid.uuidString)")
    return service
  }

  private func discoverCharacteristics(
    peripheral: CBPeripheral,
    service: CBService
  ) throws -> [CBCharacteristic] {
    let wanted = [
      CBUUID(string: ProbeArgumentParser.secureCharacteristicUUID),
      CBUUID(string: ProbeArgumentParser.unsecureCharacteristicUUID),
    ]
    condition.lock()
    characteristicsFinished = false
    characteristicsError = nil
    discoveredCharacteristics = []
    condition.unlock()

    peripheral.discoverCharacteristics(wanted, for: service)

    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while !characteristicsFinished && Date() < deadline {
      _ = condition.wait(until: deadline)
    }
    let finished = characteristicsFinished
    let error = characteristicsError
    let characteristics = discoveredCharacteristics
    condition.unlock()

    guard finished else {
      throw ProbeTransportError.timeout("timed out discovering characteristics after \(timeout)s")
    }
    if let error {
      throw ProbeTransportError.bluetooth(
        "characteristic discovery failed: \(error.localizedDescription)")
    }
    trace?("discovered \(characteristics.count) candidate characteristic(s)")
    return characteristics
  }

  private func selectAndEnable(
    peripheral: CBPeripheral,
    characteristics: [CBCharacteristic]
  ) throws -> CharacteristicSelection {
    let secureUUID = CBUUID(string: ProbeArgumentParser.secureCharacteristicUUID)
    let unsecureUUID = CBUUID(string: ProbeArgumentParser.unsecureCharacteristicUUID)
    let secure = characteristics.first { $0.uuid == secureUUID }
    let unsecure = characteristics.first { $0.uuid == unsecureUUID }

    let candidates: [(role: String, characteristic: CBCharacteristic?, expectedUUID: String)]
    switch preference {
    case .secure:
      candidates = [("secure", secure, ProbeArgumentParser.secureCharacteristicUUID)]
    case .unsecure:
      candidates = [("unsecure", unsecure, ProbeArgumentParser.unsecureCharacteristicUUID)]
    case .auto:
      candidates = [
        ("secure", secure, ProbeArgumentParser.secureCharacteristicUUID),
        ("unsecure", unsecure, ProbeArgumentParser.unsecureCharacteristicUUID),
      ]
    }

    var lastError: Error?
    for candidate in candidates {
      guard let characteristic = candidate.characteristic else {
        trace?("\(candidate.role) characteristic \(candidate.expectedUUID) not present")
        lastError = ProbeTransportError.notReady(
          "\(candidate.role) characteristic \(candidate.expectedUUID) not found")
        continue
      }
      let hasNotify = characteristic.properties.contains(.notify)
      let hasWrite =
        characteristic.properties.contains(.writeWithoutResponse)
        || characteristic.properties.contains(.write)
      guard hasNotify && hasWrite else {
        trace?(
          "\(candidate.role) characteristic \(characteristic.uuid.uuidString) unusable (notify=\(hasNotify), write=\(hasWrite))")
        lastError = ProbeTransportError.notReady(
          "\(candidate.role) characteristic \(characteristic.uuid.uuidString) lacks notify/write properties")
        continue
      }
      do {
        try enableNotifications(peripheral: peripheral, characteristic: characteristic, role: candidate.role)
        condition.lock()
        selectedCharacteristic = characteristic
        selectedRole = candidate.role
        condition.unlock()
        trace?("selected \(candidate.role) characteristic \(characteristic.uuid.uuidString)")
        return CharacteristicSelection(
          role: candidate.role,
          uuid: characteristic.uuid.uuidString,
          usesWriteWithoutResponse: characteristic.properties.contains(.writeWithoutResponse)
        )
      } catch {
        lastError = error
        if preference == .auto {
          trace?(
            "failed to enable notifications on \(candidate.role) characteristic: \(error); trying next candidate")
          condition.lock()
          if pendingNotifyUUID == characteristic.uuid {
            pendingNotifyUUID = nil
          }
          condition.unlock()
          peripheral.setNotifyValue(false, for: characteristic)
        }
      }
    }

    if let lastError {
      throw lastError
    }
    throw ProbeTransportError.notReady("no usable secure or unsecure characteristic found")
  }

  private func enableNotifications(
    peripheral: CBPeripheral,
    characteristic: CBCharacteristic,
    role: String
  ) throws {
    condition.lock()
    pendingNotifyUUID = characteristic.uuid
    notifyFinishedFor = nil
    notifyError = nil
    condition.unlock()

    peripheral.setNotifyValue(true, for: characteristic)

    condition.lock()
    let deadline = Date().addingTimeInterval(timeout)
    while notifyFinishedFor != characteristic.uuid && Date() < deadline {
      _ = condition.wait(until: deadline)
    }
    let confirmed = notifyFinishedFor == characteristic.uuid
    let error = notifyError
    condition.unlock()

    guard confirmed else {
      condition.lock()
      if pendingNotifyUUID == characteristic.uuid {
        pendingNotifyUUID = nil
      }
      condition.unlock()
      throw ProbeTransportError.timeout(
        "timed out waiting for notification state confirmation on \(characteristic.uuid.uuidString)")
    }
    if let error {
      condition.lock()
      if pendingNotifyUUID == characteristic.uuid {
        pendingNotifyUUID = nil
      }
      condition.unlock()
      throw ProbeTransportError.bluetooth(
        "failed to enable notifications on \(characteristic.uuid.uuidString): \(error.localizedDescription)")
    }
    guard characteristic.isNotifying else {
      throw ProbeTransportError.bluetooth(
        "notifications were not enabled on \(characteristic.uuid.uuidString)")
    }
    trace?("notifications enabled and confirmed on \(role) characteristic \(characteristic.uuid.uuidString)")
  }

  private func matchesBose(
    advertisementData: [String: Any],
    peripheral: CBPeripheral
  ) -> Bool {
    if let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
      manufacturerData.count >= 2
    {
      let bytes = [UInt8](manufacturerData.prefix(2))
      if bytes[0] == 0x9E && bytes[1] == 0x00 {
        return true
      }
    }
    let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
    let name = (advertisedName ?? peripheral.name ?? "").lowercased()
    return name.contains("bose") || name.contains("quietcomfort") || name.contains("qc ultra")
  }
}

// MARK: - CBCentralManagerDelegate

extension CoreBluetoothProbeTransport: CBCentralManagerDelegate {
  public func centralManagerDidUpdateState(_ central: CBCentralManager) {
    condition.lock()
    centralState = central.state
    condition.broadcast()
    condition.unlock()
  }

  public func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    condition.lock()
    defer { condition.unlock() }
    guard scanMatch == nil else { return }
    switch scanMode {
    case .none:
      return
    case .service:
      scanMatch = peripheral
      condition.broadcast()
    case .broad:
      if matchesBose(advertisementData: advertisementData, peripheral: peripheral) {
        scanMatch = peripheral
        condition.broadcast()
      }
    }
  }

  public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    condition.lock()
    connectError = nil
    connectFinished = true
    condition.broadcast()
    condition.unlock()
  }

  public func centralManager(
    _ central: CBCentralManager,
    didFailToConnect peripheral: CBPeripheral,
    error: Error?
  ) {
    condition.lock()
    connectError = error ?? ProbeTransportError.bluetooth("unknown connection error")
    connectFinished = true
    condition.broadcast()
    condition.unlock()
  }

  public func centralManager(
    _ central: CBCentralManager,
    didDisconnectPeripheral peripheral: CBPeripheral,
    error: Error?
  ) {
    condition.lock()
    disconnected = true
    condition.broadcast()
    condition.unlock()
  }
}

// MARK: - CBPeripheralDelegate

extension CoreBluetoothProbeTransport: CBPeripheralDelegate {
  public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    condition.lock()
    defer { condition.unlock() }
    servicesError = error
    discoveredService = peripheral.services?.first { $0.uuid == serviceUUID }
    servicesFinished = true
    condition.broadcast()
  }

  public func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    condition.lock()
    defer { condition.unlock() }
    guard service.uuid == serviceUUID else { return }
    characteristicsError = error
    discoveredCharacteristics = service.characteristics ?? []
    characteristicsFinished = true
    condition.broadcast()
  }

  public func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    condition.lock()
    defer { condition.unlock() }
    if let pending = pendingNotifyUUID, characteristic.uuid == pending {
      notifyError = error
      notifyFinishedFor = pending
      condition.broadcast()
    }
  }

  public func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard error == nil, let value = characteristic.value else { return }
    condition.lock()
    defer { condition.unlock() }
    if let selected = selectedCharacteristic, characteristic.uuid == selected.uuid {
      notifications.append([UInt8](value))
      condition.broadcast()
    }
  }
}
