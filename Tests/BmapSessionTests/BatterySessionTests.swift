import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

actor BatteryPushRecorder {
  private(set) var pushes: [BatteryPush] = []
  private(set) var finished = false

  func run(_ stream: AsyncStream<BatteryPush>) async {
    for await push in stream {
      pushes.append(push)
    }
    finished = true
  }

  var snapshot: [BatteryPush] { pushes }
}

@Test func sessionReadsBatteryAndSurfacesOnlyValidCurrentBatteryPushes() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(2),
      drainWindow: .zero,
      idleTimeout: .seconds(3600)
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen2)
  harness.factory.enqueueSuccess(headphone)
  let recorder = BatteryPushRecorder()
  let batteryTask = Task { await recorder.run(harness.session.batteryUpdates) }

  await harness.session.activate()
  try await waitForReady(harness.session)
  let snapshot = await harness.session.snapshot()
  #expect(snapshot.connectionGeneration > 0)

  let result = try await harness.session.readBattery()
  #expect(result.connectionGeneration == snapshot.connectionGeneration)
  #expect(result.records.count == 1)
  #expect(result.records.first?.percentValue == 80)
  #expect(result.records.first?.minutesRemaining == 120)
  #expect(result.records.first?.component == 0)
  let lastSent = await headphone.sentPackets().last
  #expect(lastSent?.address == BmapRequests.batteryAddress)
  #expect(lastSent?.operator == .get)
  if case .ready = await harness.session.state {
    // Read-only battery failure never drops a ready session.
  } else {
    Issue.record("session should remain ready after a successful battery read")
  }

  // Malformed 2.2 payload and unrelated address are ignored.
  await headphone.pushStatus(for: BmapRequests.batteryAddress, payload: [80, 0, 0])
  await headphone.pushStatus(for: BmapRequests.currentModeAddress, payload: [0])

  // Valid 2.2 STATUS push (65 %, 60 minutes, primary component) is surfaced.
  await headphone.pushStatus(
    for: BmapRequests.batteryAddress,
    payload: [65, 0, 60, 0]
  )
  try await waitUntil("valid battery push recorded") {
    await recorder.snapshot.count == 1
  }
  let pushes = await recorder.snapshot
  #expect(pushes.count == 1)
  #expect(pushes.first?.connectionGeneration == snapshot.connectionGeneration)
  #expect(pushes.first?.records.first?.percentValue == 65)
  #expect(pushes.first?.records.first?.minutesRemaining == 60)

  await harness.session.shutdown()
  await harness.stateTask.value
  await batteryTask.value
  #expect(await recorder.finished)
}

@Test func sessionReadBatteryTimeoutKeepsSessionReadyAndCanRecover() async throws {
  let harness = SessionHarness.make(
    configuration: SessionConfiguration(
      probeTimeout: .seconds(1),
      batteryTimeout: .seconds(2),
      drainWindow: .zero,
      idleTimeout: .seconds(3600)
    )
  )
  let headphone = VirtualHeadphone(clock: harness.clock, state: .qcUltraGen1)
  harness.factory.enqueueSuccess(headphone)

  // Not ready yet -> notReady error.
  do {
    _ = try await harness.session.readBattery()
    Issue.record("expected notReady before activation")
  } catch let error as SessionError {
    #expect(error == .notReady)
  }

  await harness.session.activate()
  try await waitForReady(harness.session)
  await headphone.setPersistentFault(.silence, for: BmapRequests.batteryAddress, op: .get)

  let readTask = Task {
    try await harness.session.readBattery()
  }
  try await waitForSleeper(harness.clock, deadline: SessionFakeClock.seconds(2))
  harness.clock.advance(by: .seconds(2))
  do {
    _ = try await readTask.value
    Issue.record("expected battery read timeout")
  } catch let error as BmapLinkError {
    if case .timeout = error {
      // Expected.
    } else {
      Issue.record("unexpected link error: \(error)")
    }
  } catch {
    Issue.record("unexpected error: \(error)")
  }
  #expect(await harness.session.state == .ready(try #require(await harness.session.deviceInfo)))

  await headphone.setPersistentFault(nil, for: BmapRequests.batteryAddress, op: .get)
  let recovered = try await harness.session.readBattery()
  #expect(recovered.records.first?.percentValue == 80)
  #expect(BatteryFailure.map(BmapLinkError.timeout(
    address: BmapRequests.batteryAddress, expectation: .status, duration: .seconds(2)
  )) == .timeout)
  #expect(BatteryFailure.map(SessionError.notReady) == .notReady)
  await harness.stop()
}
