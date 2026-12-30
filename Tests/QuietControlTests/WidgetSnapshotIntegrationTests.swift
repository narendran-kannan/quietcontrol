import BmapCore
import BmapLink
import BmapSession
import Foundation
import QuietControlAutomation
import Testing
import VirtualHeadphone

@testable import QuietControl

private final class WidgetTestLog: @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [String] = []

  func append(_ entry: String) {
    lock.lock()
    entries.append(entry)
    lock.unlock()
  }

  var all: [String] {
    lock.lock()
    defer { lock.unlock() }
    return entries
  }
}

final class FakeWidgetSnapshotStore: WidgetSnapshotStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var snapshots: [WidgetSnapshot] = []
  private var stored: WidgetSnapshot?
  private var loadValue: WidgetSnapshot?
  private var saveError: Error?
  private(set) var saveCalls = 0

  var savedSnapshots: [WidgetSnapshot] {
    lock.lock()
    defer { lock.unlock() }
    return snapshots
  }

  var latest: WidgetSnapshot? {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  func setLoadValue(_ snapshot: WidgetSnapshot?) {
    lock.lock()
    loadValue = snapshot
    lock.unlock()
  }

  func setSaveError(_ error: Error?) {
    lock.lock()
    saveError = error
    lock.unlock()
  }

  func load() -> WidgetSnapshot? {
    lock.lock()
    defer { lock.unlock() }
    return loadValue
  }

  func save(_ snapshot: WidgetSnapshot) throws {
    lock.lock()
    defer { lock.unlock() }
    if let saveError { throw saveError }
    saveCalls += 1
    snapshots.append(snapshot)
    stored = snapshot
  }

  func clear() {
    lock.lock()
    stored = nil
    lock.unlock()
  }
}

final class FakeWidgetReloader: WidgetReloading, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0

  var reloadCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return count
  }

  func reloadWidget() {
    lock.lock()
    count += 1
    lock.unlock()
  }
}

private func widgetReadySnapshot(
  productID: UInt16 = 0x4066,
  name: String = "Test Headphones",
  generation: UInt64 = 1
) -> SessionSnapshot {
  let info = DeviceInfo(
    productID: productID,
    variant: 0,
    firmware: "1.0.0+test",
    diagnostics: LinkDiagnostics(advertisedName: name)
  )
  let capabilities = DeviceCapabilityResolver.resolve(productID: productID, firmware: info.firmware)
  return SessionSnapshot(
    state: .ready(info),
    deviceInfo: info,
    capabilities: capabilities,
    lastError: nil,
    connectionGeneration: generation
  )
}

@MainActor
@Test func appModelPublishesWidgetSnapshotOnConfirmedChangesAndReloads() async throws {
  let fake = FakeSession()
  let store = FakeWidgetSnapshotStore()
  let reloader = FakeWidgetReloader()
  let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    batteryDebounce: .seconds(3600),
    now: { fixedNow },
    widgetSnapshotStore: store,
    widgetReloader: reloader
  )
  #expect(store.savedSnapshots.isEmpty)
  #expect(reloader.reloadCount == 0)

  await fake.emit(widgetReadySnapshot())
  try await waitUntil("widget snapshot connected + battery + mode", timeout: .seconds(30)) {
    store.latest?.connected == true
      && store.latest?.deviceName == "Test Headphones"
      && store.latest?.batteryPercent == 80
      && store.latest?.mode == .quiet
  }
  let readySnapshot = try #require(store.latest)
  #expect(readySnapshot.timestamp == fixedNow)
  #expect(reloader.reloadCount == store.saveCalls)
  #expect(store.saveCalls >= 2)

  let reloadsBeforePush = reloader.reloadCount
  await fake.emitModePush(.aware, generation: 1)
  try await waitUntil("mode push snapshot aware", timeout: .seconds(30)) {
    store.latest?.mode == .aware
  }
  #expect(reloader.reloadCount > reloadsBeforePush)

  await fake.emitBatteryPush([BatteryRecord(percent: 42, minutesRemaining: 90, component: 0)], generation: 1)
  try await waitUntil("battery push snapshot 42", timeout: .seconds(30)) {
    store.latest?.batteryPercent == 42
  }

  await fake.emitModePush(.liveModified, generation: 1)
  try await waitUntil("modified mode snapshot", timeout: .seconds(30)) {
    store.latest?.mode == .liveModified
  }

  // Disconnect marks the snapshot not connected and clears mode/battery.
  await fake.emit(
    state: .idle,
    deviceInfo: nil,
    capabilities: nil,
    lastError: nil,
    connectionGeneration: 1
  )
  try await waitUntil("disconnected snapshot", timeout: .seconds(30)) {
    store.latest?.connected == false
  }
  let disconnected = try #require(store.latest)
  #expect(disconnected.connected == false)
  #expect(disconnected.mode == .unavailable)
  #expect(disconnected.deviceName == nil)
  #expect(disconnected.batteryPercent == nil)
  #expect(disconnected.timestamp == fixedNow)

  // Re-emitting the same disconnected state does not spam writes/reloads.
  let savesAfterDisconnect = store.saveCalls
  await fake.emit(
    state: .idle,
    deviceInfo: nil,
    capabilities: nil,
    lastError: nil,
    connectionGeneration: 1
  )
  for _ in 0..<10 { await Task.yield() }
  #expect(store.saveCalls == savesAfterDisconnect)

  await model.shutdown()
  await fake.finish()
}

@MainActor
@Test func appModelWidgetSnapshotWriteFailureDoesNotCrashOrReload() async throws {
  struct WriteFailure: Error {}
  let fake = FakeSession()
  let store = FakeWidgetSnapshotStore()
  store.setSaveError(WriteFailure())
  let reloader = FakeWidgetReloader()
  let log = WidgetTestLog()
  let model = AppModel(
    session: fake,
    urlOpener: FakeURLOpener(),
    version: .fallback,
    about: .current(),
    terminator: {},
    batteryDebounce: .seconds(3600),
    now: { Date(timeIntervalSince1970: 1_700_000_000) },
    log: { log.append($0) },
    widgetSnapshotStore: store,
    widgetReloader: reloader
  )
  await fake.emit(widgetReadySnapshot())
  try await waitUntil("snapshot write attempted", timeout: .seconds(30)) {
    log.all.contains { $0.contains("Widget snapshot write failed") }
  }
  #expect(store.savedSnapshots.isEmpty)
  #expect(reloader.reloadCount == 0)
  await model.shutdown()
  await fake.finish()
}
