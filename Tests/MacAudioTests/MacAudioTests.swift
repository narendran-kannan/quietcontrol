import BmapCore
import CoreAudio
import Foundation
import Testing

@testable import MacAudio

// MARK: - Test doubles

private final class FakeAudioDeviceProvider: AudioDeviceProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var devicesStorage: [AudioDeviceDescriptor]
  private var deviceSequences: [[AudioDeviceDescriptor]] = []
  private var defaultIDStorage: AudioOutputDeviceID?
  private var enumerationErrorStorage: MacAudioFailure?
  private var setErrorStorage: MacAudioFailure?
  private var updatesDefaultOnSet = true
  private var enumerationCountStorage = 0
  private var setCallsStorage: [AudioOutputDeviceID] = []
  private var listeners: [UUID: @Sendable () -> Void] = [:]

  init(devices: [AudioDeviceDescriptor] = [], defaultOutputID: AudioOutputDeviceID? = nil) {
    self.devicesStorage = devices
    self.defaultIDStorage = defaultOutputID
  }

  var enumerationCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return enumerationCountStorage
  }

  var setCalls: [AudioOutputDeviceID] {
    lock.lock()
    defer { lock.unlock() }
    return setCallsStorage
  }

  var listenerCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return listeners.count
  }

  func setDevices(_ devices: [AudioDeviceDescriptor]) {
    lock.lock()
    devicesStorage = devices
    lock.unlock()
  }

  func setDeviceSequences(_ sequences: [[AudioDeviceDescriptor]]) {
    lock.lock()
    deviceSequences = sequences
    lock.unlock()
  }

  func setDefaultOutputID(_ id: AudioOutputDeviceID?) {
    lock.lock()
    defaultIDStorage = id
    lock.unlock()
  }

  func setEnumerationError(_ failure: MacAudioFailure?) {
    lock.lock()
    enumerationErrorStorage = failure
    lock.unlock()
  }

  func setSetError(_ failure: MacAudioFailure?) {
    lock.lock()
    setErrorStorage = failure
    lock.unlock()
  }

  func setUpdatesDefaultOnSet(_ updates: Bool) {
    lock.lock()
    updatesDefaultOnSet = updates
    lock.unlock()
  }

  func emitChange() {
    lock.lock()
    let handlers = Array(listeners.values)
    lock.unlock()
    for handler in handlers {
      handler()
    }
  }

  func enumerateDevices() throws -> [AudioDeviceDescriptor] {
    lock.lock()
    defer { lock.unlock() }
    enumerationCountStorage += 1
    if let failure = enumerationErrorStorage {
      throw failure
    }
    if !deviceSequences.isEmpty {
      let next = deviceSequences.removeFirst()
      devicesStorage = next
      return next
    }
    return devicesStorage
  }

  func defaultOutputDeviceID() throws -> AudioOutputDeviceID? {
    lock.lock()
    defer { lock.unlock() }
    return defaultIDStorage
  }

  func setDefaultOutputDevice(_ id: AudioOutputDeviceID) throws {
    lock.lock()
    defer { lock.unlock() }
    setCallsStorage.append(id)
    if let failure = setErrorStorage {
      throw failure
    }
    if updatesDefaultOnSet {
      defaultIDStorage = id
    }
  }

  func addChangeListener(_ handler: @escaping @Sendable () -> Void) -> UUID {
    let token = UUID()
    lock.lock()
    listeners[token] = handler
    lock.unlock()
    return token
  }

  func removeChangeListener(_ id: UUID) {
    lock.lock()
    listeners.removeValue(forKey: id)
    lock.unlock()
  }
}

private final class AutoAdvanceMacAudioClock: MacAudioClock, @unchecked Sendable {
  private let lock = NSLock()
  private var nowNanos: UInt64 = 0
  private var sleepsStorage: [Duration] = []

  var sleeps: [Duration] {
    lock.lock()
    defer { lock.unlock() }
    return sleepsStorage
  }

  var nowNanosValue: UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  func now() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  func sleep(for duration: Duration) async throws {
    if Task.isCancelled { throw CancellationError() }
    recordSleep(duration)
    await Task.yield()
    if Task.isCancelled { throw CancellationError() }
  }

  private func recordSleep(_ duration: Duration) {
    lock.lock()
    sleepsStorage.append(duration)
    let delta = duration.macAudioNanoseconds
    let (sum, overflow) = nowNanos.addingReportingOverflow(delta)
    nowNanos = overflow ? .max : sum
    lock.unlock()
  }
}

private final class SuspendedMacAudioClock: MacAudioClock, @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Error>?
  private var sleepStartedContinuation: CheckedContinuation<Void, Never>?
  private var sleepStarted = false
  private var nowNanos: UInt64 = 0

  func now() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return nowNanos
  }

  func waitForSleepStarted() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      lock.lock()
      if sleepStarted {
        lock.unlock()
        continuation.resume()
      } else {
        sleepStartedContinuation = continuation
        lock.unlock()
      }
    }
  }

  func sleep(for duration: Duration) async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let started = register(continuation)
        started?.resume()
      }
    } onCancel: {
      cancelSuspendedSleep()
    }
  }

  private func register(
    _ continuation: CheckedContinuation<Void, Error>
  ) -> CheckedContinuation<Void, Never>? {
    lock.lock()
    self.continuation = continuation
    sleepStarted = true
    let started = sleepStartedContinuation
    sleepStartedContinuation = nil
    lock.unlock()
    return started
  }

  private func cancelSuspendedSleep() {
    lock.lock()
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume(throwing: CancellationError())
  }
}

private final class CallbackCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  func increment() {
    lock.lock()
    value += 1
    lock.unlock()
  }

  var current: Int {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

private let boseAddress = try! DeviceAddress(bytes: [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
private let otherAddress = try! DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, 0x01])

private func descriptor(
  _ id: UInt32,
  name: String,
  uid: String,
  outputChannels: Int = 2,
  inputChannels: Int = 0
) -> AudioDeviceDescriptor {
  AudioDeviceDescriptor(
    id: AudioOutputDeviceID(rawValue: id),
    name: name,
    uid: uid,
    outputChannelCount: outputChannels,
    inputChannelCount: inputChannels
  )
}

private func snapshotDate() -> Date {
  Date(timeIntervalSince1970: 1_700_000_000)
}

// MARK: - Scaffold + address/UID formatting

@Test func macAudioBuildsAgainstCoreAudio() {
  #expect(!MacAudio.version.isEmpty)
  #expect(MacAudio.version == "0.2.0")
  // Smoke-check that the CoreAudio types we depend on are importable from tests.
  #expect(kAudioObjectSystemObject != 0)
}

@Test func addressFormattingPreservesLeadingZerosAndAcceptsCommonFormats() throws {
  let leadingZero = try DeviceAddress(bytes: [0x00, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E])
  #expect(BoseAudioOutputUID.canonicalAddressString(for: leadingZero) == "00-0A-0B-0C-0D-0E")
  #expect(BoseAudioOutputUID.outputUID(for: leadingZero) == "00-0A-0B-0C-0D-0E:output")
  #expect(BoseAudioOutputUID.outputUID(forBytes: leadingZero.bytes) == "00-0A-0B-0C-0D-0E:output")
  #expect(BoseAudioOutputUID.outputUID(forBytes: [0x01, 0x02]) == nil)

  let expected = "AA-BB-CC-DD-EE-FF:output"
  let formats = [
    "AA-BB-CC-DD-EE-FF",
    "aa:bb:cc:dd:ee:ff",
    "AA BB CC DD EE FF",
    "aabbccddeeff",
    " aa-bb-cc-dd-ee-ff ",
  ]
  for format in formats {
    #expect(BoseAudioOutputUID.outputUID(forAddressString: format) == expected)
  }
  #expect(BoseAudioOutputUID.outputUID(forAddressString: "not-an-address") == nil)
  #expect(BoseAudioOutputUID.outputUID(forAddressString: "AA-BB-CC-DD-EE") == nil)
  #expect(BoseAudioOutputUID.outputUID(forAddressString: "AA-BB-CC-DD-EE-1G") == nil)
  #expect(BoseAudioOutputUID.outputUID(forAddressString: "") == nil)

  #expect(BoseAudioOutputUID.uidMatches(expected, localAddress: boseAddress))
  #expect(BoseAudioOutputUID.uidMatches(expected.lowercased(), localAddress: boseAddress))
  #expect(!BoseAudioOutputUID.uidMatches("AA-BB-CC-DD-EE-FF:input", localAddress: boseAddress))
  #expect(!BoseAudioOutputUID.uidMatches("02-00-00-00-00-01:output", localAddress: boseAddress))
}

// MARK: - Matching

@Test func knownLocalAddressMatchesExactUIDIncludingRenamedAndExcludesOthers() throws {
  let boseUID = BoseAudioOutputUID.outputUID(for: boseAddress)
  let devices = [
    descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", outputChannels: 2),
    descriptor(2, name: "Living Room Speaker", uid: boseUID, outputChannels: 2),
    descriptor(3, name: "Bose QuietComfort Ultra", uid: "02-00-00-00-00-01:output"),
    descriptor(4, name: "Bose Headphones Mic", uid: "AA-BB-CC-DD-EE-FF:input", outputChannels: 0, inputChannels: 1),
    descriptor(5, name: "Bose Input Only", uid: boseUID, outputChannels: 0, inputChannels: 1),
  ]
  let snapshot = MacAudioOutputMatcher.makeSnapshot(
    devices: devices,
    defaultOutputID: AudioOutputDeviceID(rawValue: 1),
    localAddress: boseAddress,
    timestamp: snapshotDate()
  )
  #expect(snapshot.outputs.map(\.id.rawValue) == [3, 2, 1])
  #expect(snapshot.outputs.count == 3)
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 4 }))
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 5 }))
  let candidate = try #require(snapshot.boseCandidates.first)
  #expect(candidate.id.rawValue == 2)
  #expect(candidate.name == "Living Room Speaker")
  #expect(candidate.boseMatchKind == .uidExact)
  #expect(candidate.isBoseCandidate)
  #expect(snapshot.boseCandidates.count == 1)
  #expect(snapshot.boseMatch?.kind == .uidExact)
  #expect(snapshot.boseMatch?.confidence == .high)
  #expect(snapshot.defaultOutput?.id.rawValue == 1)
  #expect(snapshot.defaultOutputName == "MacBook Pro Speakers")
  #expect(!snapshot.isUsingBoseOutput)

  // With a known local address, a Bose-named output with a different UID is
  // not a candidate (no name fallback).
  let wrongAddressSnapshot = MacAudioOutputMatcher.makeSnapshot(
    devices: [devices[2]],
    defaultOutputID: nil,
    localAddress: boseAddress,
    timestamp: snapshotDate()
  )
  #expect(wrongAddressSnapshot.boseCandidates.isEmpty)
  #expect(wrongAddressSnapshot.boseMatch == nil)
}

@Test func unknownLocalAddressUsesConservativeNameHeuristicAndDoesNotGuessRenamed() throws {
  let devices = [
    descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice"),
    descriptor(2, name: "Bose QuietComfort Ultra Headphones", uid: "AA-BB-CC-DD-EE-FF:output"),
    descriptor(3, name: "Living Room Speaker", uid: "AA-BB-CC-DD-EE-FF:output"),
    descriptor(4, name: "Built-In Bose Like", uid: "BuiltInHeadphoneOutputDevice"),
    descriptor(5, name: "Bose QuietComfort Mic", uid: "AA-BB-CC-DD-EE-FF:input",
               outputChannels: 0, inputChannels: 1),
    descriptor(6, name: "Bose Input Device", uid: "12-34-56-78-9A-BC:input", outputChannels: 2),
    descriptor(7, name: "Sony WH-1000XM5", uid: "11-22-33-44-55-66:output"),
  ]
  let snapshot = MacAudioOutputMatcher.makeSnapshot(
    devices: devices,
    defaultOutputID: AudioOutputDeviceID(rawValue: 2),
    localAddress: nil,
    timestamp: snapshotDate()
  )
  #expect(snapshot.boseCandidates.map(\.id.rawValue) == [2])
  #expect(snapshot.boseMatch?.kind == .nameHeuristic)
  #expect(snapshot.boseMatch?.confidence == .low)
  #expect(snapshot.boseMatch?.deviceName == "Bose QuietComfort Ultra Headphones")
  #expect(snapshot.isUsingBoseOutput)
  // All output-capable devices are listed; the input-only device is excluded
  // and only the Bose-named output is a candidate.
  #expect(snapshot.outputs.count == 6)
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 5 }))
  #expect(snapshot.outputs.filter(\.isBoseCandidate).map(\.id.rawValue) == [2])
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 1 && $0.isBoseCandidate }))
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 4 && $0.isBoseCandidate }))
  #expect(!snapshot.outputs.contains(where: { $0.id.rawValue == 6 && $0.isBoseCandidate }))

  for term in ["Bose", "QUIETCOMFORT", "Quiet Comfort", "QC Ultra", "qc35", "qc45", "QC Earbuds", "SoundLink"] {
    #expect(MacAudioOutputMatcher.isBoseNameMatch("\(term) Device"))
  }
  for name in ["MacBook Pro Speakers", "External Headphones", "AirPods Pro", "Sony WH-1000XM5", ""] {
    #expect(!MacAudioOutputMatcher.isBoseNameMatch(name))
  }

  // Renamed device with unknown local address -> no candidate, never guess.
  let renamed = MacAudioOutputMatcher.makeSnapshot(
    devices: [descriptor(3, name: "Living Room Speaker", uid: "AA-BB-CC-DD-EE-FF:output")],
    defaultOutputID: nil,
    localAddress: nil,
    timestamp: snapshotDate()
  )
  #expect(renamed.boseCandidates.isEmpty)
  #expect(renamed.boseMatch == nil)
}

@Test func multipleCandidatesAreDeterministicPreferConfidenceDefaultThenNameAndID() throws {
  let devices = [
    descriptor(10, name: "Bose QuietComfort A", uid: "AA-AA-AA-AA-AA-AA:output"),
    descriptor(20, name: "Bose QuietComfort B", uid: "BB-BB-BB-BB-BB-BB:output"),
    descriptor(30, name: "Bose QuietComfort C", uid: "CC-CC-CC-CC-CC-CC:output"),
  ]
  let noDefault = MacAudioOutputMatcher.makeSnapshot(
    devices: devices, defaultOutputID: nil, localAddress: nil, timestamp: snapshotDate())
  #expect(noDefault.boseCandidates.map(\.id.rawValue) == [10, 20, 30])
  #expect(noDefault.boseMatch?.deviceID.rawValue == 10)

  let defaultMiddle = MacAudioOutputMatcher.makeSnapshot(
    devices: devices,
    defaultOutputID: AudioOutputDeviceID(rawValue: 20),
    localAddress: nil,
    timestamp: snapshotDate()
  )
  #expect(defaultMiddle.boseCandidates.map(\.id.rawValue) == [20, 10, 30])
  #expect(defaultMiddle.boseMatch?.deviceID.rawValue == 20)
  #expect(defaultMiddle.isUsingPreferredBoseOutput)

  // Known local address: exact UID candidate wins and excludes name-only ones.
  let uidMatch = MacAudioOutputMatcher.makeSnapshot(
    devices: [
      descriptor(1, name: "Bose QuietComfort Something Else", uid: "AA-AA-AA-AA-AA-AA:output"),
      descriptor(2, name: "Renamed", uid: BoseAudioOutputUID.outputUID(for: otherAddress)),
    ],
    defaultOutputID: nil,
    localAddress: otherAddress,
    timestamp: snapshotDate()
  )
  #expect(uidMatch.boseCandidates.map(\.id.rawValue) == [2])
  #expect(uidMatch.boseMatch?.kind == .uidExact)
}

// MARK: - Monitor/default switching/observation

@Test func monitorEnumeratesOutputsReadsDefaultAndSwitchesWithReadBack() throws {
  let boseUID = BoseAudioOutputUID.outputUID(for: boseAddress)
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
  let bose = descriptor(2, name: "Bose QuietComfort Ultra", uid: boseUID)
  let input = descriptor(3, name: "Bose Mic", uid: "AA-BB-CC-DD-EE-FF:input",
                         outputChannels: 0, inputChannels: 1)
  let provider = FakeAudioDeviceProvider(
    devices: [builtin, bose, input],
    defaultOutputID: AudioOutputDeviceID(rawValue: 1)
  )
  let monitor = MacAudioMonitor(provider: provider, now: { snapshotDate() })

  let snapshot = try monitor.currentSnapshot(localAddress: boseAddress)
  #expect(snapshot.outputs.map(\.id.rawValue) == [2, 1])
  #expect(snapshot.defaultOutput?.id.rawValue == 1)
  #expect(snapshot.boseMatch?.deviceID.rawValue == 2)
  #expect(try monitor.defaultOutput(localAddress: boseAddress)?.id.rawValue == 1)
  #expect(try monitor.defaultOutputID()?.rawValue == 1)

  let switched = try monitor.setDefaultOutput(
    AudioOutputDeviceID(rawValue: 2), localAddress: boseAddress)
  #expect(provider.setCalls == [AudioOutputDeviceID(rawValue: 2)])
  #expect(switched.defaultOutput?.id.rawValue == 2)
  #expect(switched.isUsingBoseOutput)
  #expect(switched.isUsingPreferredBoseOutput)
  #expect(switched.boseMatch?.kind == .uidExact)
  #expect(try monitor.defaultOutputID()?.rawValue == 2)

  #expect(throws: MacAudioFailure.deviceNotFound) {
    try monitor.setDefaultOutput(
      AudioOutputDeviceID(rawValue: 999), localAddress: boseAddress)
  }
  #expect(provider.setCalls.count == 1)
}

@Test func monitorSurfacesSetFailureAndReadBackMismatch() throws {
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))
  let provider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let monitor = MacAudioMonitor(provider: provider, now: { snapshotDate() })

  provider.setSetError(.defaultOutputSwitchFailed(code: -50))
  #expect(throws: MacAudioFailure.defaultOutputSwitchFailed(code: -50)) {
    try monitor.setDefaultOutput(AudioOutputDeviceID(rawValue: 2), localAddress: boseAddress)
  }
  #expect(provider.setCalls == [AudioOutputDeviceID(rawValue: 2)])

  provider.setSetError(nil)
  provider.setUpdatesDefaultOnSet(false)
  #expect(throws: MacAudioFailure.self) {
    try monitor.setDefaultOutput(AudioOutputDeviceID(rawValue: 2), localAddress: boseAddress)
  }
  do {
    try monitor.setDefaultOutput(AudioOutputDeviceID(rawValue: 2), localAddress: boseAddress)
    Issue.record("Expected read-back mismatch")
  } catch let failure as MacAudioFailure {
    #expect(
      failure == .readBackMismatch(
        expectedDeviceName: "Bose QuietComfort Ultra", actualDeviceName: nil))
  }

  provider.setEnumerationError(.enumerationFailed(code: 42))
  #expect(throws: MacAudioFailure.enumerationFailed(code: 42)) {
    try monitor.currentSnapshot(localAddress: nil)
  }
}

@Test func monitorObservesChangesAndCleansUpListenerOnStopAndDeinit() {
  let provider = FakeAudioDeviceProvider()
  let counter = CallbackCounter()
  var monitor: MacAudioMonitor? = MacAudioMonitor(provider: provider)
  #expect(provider.listenerCount == 0)

  monitor?.startObserving { counter.increment() }
  #expect(provider.listenerCount == 1)
  provider.emitChange()
  #expect(counter.current == 1)

  monitor?.stopObserving()
  #expect(provider.listenerCount == 0)
  provider.emitChange()
  #expect(counter.current == 1)

  monitor?.startObserving { counter.increment() }
  #expect(provider.listenerCount == 1)
  monitor = nil
  #expect(provider.listenerCount == 0)
}

// MARK: - Recovery controller

@Test func recoveryAlreadyUsingBoseSendsNoWrite() async throws {
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))
  let provider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 2))
  let controller = MacAudioRecoveryController(
    provider: provider, clock: AutoAdvanceMacAudioClock())
  let result = await controller.recover(
    localAddress: boseAddress, trigger: .automaticSourceSwitch)
  guard case .alreadyUsingBose(let snapshot, let match) = result else {
    Issue.record("Expected alreadyUsingBose, got \(result)")
    return
  }
  #expect(provider.setCalls.isEmpty)
  #expect(snapshot.isUsingBoseOutput)
  #expect(snapshot.isUsingPreferredBoseOutput)
  #expect(match.kind == .uidExact)
  #expect(match.confidence == .high)
}

@Test func recoverySwitchesToMatchedBoseCandidateAndNeverToNonBose() async throws {
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))
  let provider = FakeAudioDeviceProvider(
    devices: [builtin, bose], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let clock = AutoAdvanceMacAudioClock()
  let controller = MacAudioRecoveryController(
    provider: provider, clock: clock, configuration: .init(timeout: .zero))
  let result = await controller.recover(
    localAddress: boseAddress, trigger: .automaticSourceSwitch)
  guard case .switched(let snapshot, let match) = result else {
    Issue.record("Expected switched, got \(result)")
    return
  }
  #expect(provider.setCalls == [AudioOutputDeviceID(rawValue: 2)])
  #expect(snapshot.defaultOutput?.id.rawValue == 2)
  #expect(snapshot.isUsingBoseOutput)
  #expect(match.deviceName == "Bose QuietComfort Ultra")
  #expect(match.kind == .uidExact)
}

@Test func recoveryExplicitAllowsNameFallbackButAutomaticRequiresConfirmation() async throws {
  let named = descriptor(2, name: "Bose QuietComfort Ultra", uid: "AA-BB-CC-DD-EE-FF:output")
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")

  let autoProvider = FakeAudioDeviceProvider(
    devices: [builtin, named], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let auto = MacAudioRecoveryController(
    provider: autoProvider, clock: AutoAdvanceMacAudioClock())
  let autoResult = await auto.recover(localAddress: nil, trigger: .automaticSourceSwitch)
  guard case .requiresConfirmation(let snapshot, let match) = autoResult else {
    Issue.record("Expected requiresConfirmation, got \(autoResult)")
    return
  }
  #expect(autoProvider.setCalls.isEmpty)
  #expect(match.kind == .nameHeuristic)
  #expect(match.confidence == .low)
  #expect(snapshot.defaultOutput?.id.rawValue == 1)

  let explicitProvider = FakeAudioDeviceProvider(
    devices: [builtin, named], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let explicit = MacAudioRecoveryController(
    provider: explicitProvider, clock: AutoAdvanceMacAudioClock())
  let explicitResult = await explicit.recover(localAddress: nil, trigger: .explicitUserAction)
  guard case .switched(_, let explicitMatch) = explicitResult else {
    Issue.record("Expected explicit name switch, got \(explicitResult)")
    return
  }
  #expect(explicitProvider.setCalls == [AudioOutputDeviceID(rawValue: 2)])
  #expect(explicitMatch.kind == .nameHeuristic)
}

@Test func recoveryPollsUntilBoseAppearsAndSwitchesOnce() async throws {
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))
  let provider = FakeAudioDeviceProvider(
    devices: [builtin], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  provider.setDeviceSequences([[builtin], [builtin], [builtin, bose]])
  let clock = AutoAdvanceMacAudioClock()
  let controller = MacAudioRecoveryController(
    provider: provider,
    clock: clock,
    configuration: .init(pollInterval: .milliseconds(500), timeout: .seconds(5))
  )
  let result = await controller.recover(
    localAddress: boseAddress, trigger: .automaticSourceSwitch)
  guard case .switched(let snapshot, _) = result else {
    Issue.record("Expected switched after polling, got \(result)")
    return
  }
  // 3 polling enumerations + before/after snapshot reads inside setDefaultOutput.
  #expect(provider.enumerationCount == 5)
  #expect(clock.sleeps == [.milliseconds(500), .milliseconds(500)])
  #expect(provider.setCalls == [AudioOutputDeviceID(rawValue: 2)])
  #expect(snapshot.isUsingBoseOutput)
}

@Test func recoveryTimesOutWithMissingStateAndNoWrites() async throws {
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
  let provider = FakeAudioDeviceProvider(
    devices: [builtin], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let clock = AutoAdvanceMacAudioClock()
  let controller = MacAudioRecoveryController(
    provider: provider,
    clock: clock,
    configuration: .init(pollInterval: .milliseconds(250), timeout: .seconds(1))
  )
  let result = await controller.recover(localAddress: nil, trigger: .automaticSourceSwitch)
  guard case .missingOutput(let snapshot) = result else {
    Issue.record("Expected missingOutput, got \(result)")
    return
  }
  #expect(snapshot.boseCandidates.isEmpty)
  #expect(snapshot.defaultOutput?.id.rawValue == 1)
  #expect(provider.enumerationCount == 5)
  #expect(clock.sleeps.count == 4)
  #expect(provider.setCalls.isEmpty)
}

@Test func recoveryCancellationStopsPollingAndNeverWritesDefault() async throws {
  let builtin = descriptor(1, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice")
  let provider = FakeAudioDeviceProvider(
    devices: [builtin], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let clock = SuspendedMacAudioClock()
  let controller = MacAudioRecoveryController(
    provider: provider,
    clock: clock,
    configuration: .init(pollInterval: .milliseconds(500), timeout: .seconds(8))
  )
  let task = Task {
    await controller.recover(localAddress: nil, trigger: .explicitUserAction)
  }
  await clock.waitForSleepStarted()
  #expect(provider.enumerationCount == 1)
  task.cancel()
  let result = await task.value
  #expect(result == .cancelled)
  #expect(provider.setCalls.isEmpty)
  #expect(provider.enumerationCount == 1)
}

@Test func recoveryPreCancelledTaskDoesNotEnumerateOrWrite() async throws {
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))
  let provider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  let controller = MacAudioRecoveryController(
    provider: provider, clock: AutoAdvanceMacAudioClock())
  let task = Task {
    try? await Task.sleep(for: .seconds(10))
    return await controller.recover(localAddress: boseAddress, trigger: .explicitUserAction)
  }
  task.cancel()
  let result = await task.value
  #expect(result == .cancelled)
  #expect(provider.setCalls.isEmpty)
  #expect(provider.enumerationCount == 0)
}

@Test func recoverySurfacesEnumerationSetAndReadBackFailures() async throws {
  let bose = descriptor(2, name: "Bose QuietComfort Ultra",
                        uid: BoseAudioOutputUID.outputUID(for: boseAddress))

  let enumProvider = FakeAudioDeviceProvider(devices: [bose])
  enumProvider.setEnumerationError(.enumerationFailed(code: 7))
  let enumController = MacAudioRecoveryController(
    provider: enumProvider, clock: AutoAdvanceMacAudioClock())
  #expect(
    await enumController.recover(localAddress: boseAddress, trigger: .explicitUserAction)
      == .failed(.enumerationFailed(code: 7)))
  #expect(enumProvider.setCalls.isEmpty)

  let setProvider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  setProvider.setSetError(.defaultOutputSwitchFailed(code: -10851))
  let setController = MacAudioRecoveryController(
    provider: setProvider, clock: AutoAdvanceMacAudioClock())
  #expect(
    await setController.recover(localAddress: boseAddress, trigger: .automaticSourceSwitch)
      == .failed(.defaultOutputSwitchFailed(code: -10851)))
  #expect(setProvider.setCalls == [AudioOutputDeviceID(rawValue: 2)])

  let mismatchProvider = FakeAudioDeviceProvider(
    devices: [bose], defaultOutputID: AudioOutputDeviceID(rawValue: 1))
  mismatchProvider.setUpdatesDefaultOnSet(false)
  let mismatchController = MacAudioRecoveryController(
    provider: mismatchProvider, clock: AutoAdvanceMacAudioClock())
  let mismatchResult = await mismatchController.recover(
    localAddress: boseAddress, trigger: .automaticSourceSwitch)
  guard case .failed(.readBackMismatch(let expected, _)) = mismatchResult else {
    Issue.record("Expected readBackMismatch, got \(mismatchResult)")
    return
  }
  #expect(expected == "Bose QuietComfort Ultra")
  #expect(mismatchProvider.setCalls == [AudioOutputDeviceID(rawValue: 2)])
}

@Test func macAudioModuleImportsOnlyCoreAudioFoundationAndBmapCore() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let directory = repositoryRoot.appending(path: "Sources/MacAudio")
  let files = try FileManager.default.contentsOfDirectory(
    at: directory, includingPropertiesForKeys: nil)
  let allowed: Set<String> = ["CoreAudio", "Foundation", "BmapCore"]
  let forbidden = [
    "CoreBluetooth", "IOBluetooth", "BmapLink", "BmapSession", "BmapBLE", "BmapTransport",
    "SwiftUI", "AppKit",
  ]
  var scanned = 0
  for file in files where file.pathExtension == "swift" {
    let contents = try String(contentsOf: file, encoding: .utf8)
    for line in contents.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("import ") else { continue }
      let module = String(trimmed.dropFirst("import ".count))
        .trimmingCharacters(in: .whitespaces)
      #expect(
        allowed.contains(module),
        "\(file.lastPathComponent) imports disallowed module \(module)")
      for banned in forbidden {
        #expect(module != banned, "\(file.lastPathComponent) must not import \(banned)")
      }
    }
    scanned += 1
  }
  #expect(scanned >= 4)
}

@Test func coreAudioProviderSafeReadOnlySmokeDoesNotChangeDefaults() {
  let provider = CoreAudioDeviceProvider()
  do {
    let devices = try provider.enumerateDevices()
    for device in devices {
      #expect(device.id.rawValue != 0 || device.name.isEmpty == false)
      #expect(device.outputChannelCount >= 0)
    }
    _ = try provider.defaultOutputDeviceID()
  } catch let failure as MacAudioFailure {
    // Environment-dependent enumeration/read failures must be typed, never a
    // crash; this test never calls setDefaultOutputDevice.
    #expect(failure != .cancelled)
  } catch {
    Issue.record("Unexpected non-MacAudioFailure error: \(error)")
  }
}
