import Foundation
import Testing

@testable import BmapCore
@testable import QuietControlProbeCore

private final class FakeTransport: BmapTransport, @unchecked Sendable {
  var sent: [[UInt8]] = []
  let notifications: AsyncStream<[UInt8]>
  private let continuation: AsyncStream<[UInt8]>.Continuation
  var responseForRequest: (([UInt8]) -> [[UInt8]])?

  init(responseForRequest: (([UInt8]) -> [[UInt8]])? = nil) {
    self.responseForRequest = responseForRequest
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream(
      bufferingPolicy: .unbounded
    )
    self.notifications = stream
    self.continuation = continuation
  }

  func send(_ bytes: [UInt8]) async throws {
    sent.append(bytes)
    if let responses = responseForRequest?(bytes) {
      for response in responses {
        continuation.yield(response)
      }
    }
  }

  func enqueue(_ packets: [[UInt8]]) {
    for packet in packets {
      continuation.yield(packet)
    }
  }

  func close() async {
    continuation.finish()
  }
}

private func responseNotifications(
  for packetBytes: [UInt8],
  table: [BmapAddress: [UInt8]]
) -> [[UInt8]] {
  // GET request packet bytes: [block, function, 0x01, 0x00].
  guard packetBytes.count >= 4 else { return [] }
  let address = BmapAddress(block: packetBytes[0], function: packetBytes[1])
  guard let payload = table[address] else { return [] }
  let packet = BmapPacket(block: address.block, function: address.function, operator: .status, payload: payload)
  guard let bytes = try? packet.encoded() else { return [] }
  return [bytes]
}

@Test func argumentParserDefaultsAndHelp() throws {
  #expect(try ProbeArgumentParser.parse([]) == .run(ProbeOptions()))
  #expect(try ProbeArgumentParser.parse(["--help"]) == .help)
  #expect(try ProbeArgumentParser.parse(["-h"]) == .help)

  let options = try ProbeArgumentParser.parse([
    "--timeout", "2.5",
    "--trace",
    "--characteristic", "secure",
    "--service", "0000febe-0000-1000-8000-00805f9b34fb",
    "--probe-4-14",
  ])
  guard case .run(let parsed) = options else {
    Issue.record("expected run command")
    return
  }
  #expect(parsed.timeout == 2.5)
  #expect(parsed.trace)
  #expect(parsed.characteristic == .secure)
  #expect(parsed.serviceUUID == "0000FEBE-0000-1000-8000-00805F9B34FB")
  #expect(parsed.probeAudioSourcesMetadata)
}

@Test func runnerOptional414ProbeIsReadOnlyAndOptionalOnError() async {
  let table: [BmapAddress: [UInt8]] = [
    BmapAddress(block: 0, function: 3): [0x40, 0x66, 0x00],
    BmapAddress(block: 0, function: 5): Array("1.6.7".utf8),
    BmapAddress(block: 2, function: 2): [50, 0xFF, 0xFF, 0],
    BmapAddress(block: 31, function: 3): [0],
    BmapAddress(block: 4, function: 14): [0xDE, 0xAD],
  ]
  let transport = FakeTransport { bytes in
    responseNotifications(for: bytes, table: table)
  }
  var lines: [String] = []
  let runner = ProbeRunner(
    transport: transport,
    timeout: 0.5,
    traceEnabled: false,
    reads: ProbeRead.allWithAudioSourcesMetadataProbe,
    output: { lines.append($0) }
  )
  let exitCode = await runner.run()
  #expect(exitCode == 0)
  #expect(transport.sent.last == [0x04, 0x0E, 0x01, 0x00])
  #expect(transport.sent.count == 5)
  let text = lines.joined(separator: "\n")
  #expect(text.contains("[4.14] payload: DE AD"))
  #expect(text.contains("[4.14] raw payload only"))

  // Missing/unsupported 4.14 response is informational (optional probe).
  let missing = FakeTransport { bytes in
    guard bytes.count >= 4 else { return [] }
    let address = BmapAddress(block: bytes[0], function: bytes[1])
    if address == BmapAddress(block: 4, function: 14) {
      let packet = BmapPacket(
        block: 4, function: 14, operator: .error, payload: [4])
      return [(try? packet.encoded()) ?? []]
    }
    return responseNotifications(for: bytes, table: table)
  }
  var missingLines: [String] = []
  let missingRunner = ProbeRunner(
    transport: missing,
    timeout: 0.5,
    traceEnabled: false,
    reads: ProbeRead.allWithAudioSourcesMetadataProbe,
    output: { missingLines.append($0) }
  )
  let missingExit = await missingRunner.run()
  #expect(missingExit == 0)
  #expect(missingLines.joined(separator: "\n").contains("[4.14] error: 4 (FuncNotSupported)"))
}

@Test func argumentParserRefusesUnknownAndInvalidArguments() {
  #expect(throws: ProbeArgumentError("unknown argument: --write")) {
    try ProbeArgumentParser.parse(["--write"])
  }
  #expect(throws: ProbeArgumentError("unknown argument: --start")) {
    try ProbeArgumentParser.parse(["--start"])
  }
  #expect(throws: ProbeArgumentError("unknown argument: --bogus")) {
    try ProbeArgumentParser.parse(["--bogus"])
  }
  #expect(throws: ProbeArgumentError("unknown argument: extra")) {
    try ProbeArgumentParser.parse(["extra"])
  }
  #expect(throws: ProbeArgumentError("--timeout requires a value in seconds")) {
    try ProbeArgumentParser.parse(["--timeout"])
  }
  #expect(throws: ProbeArgumentError("--timeout expects a positive number of seconds, got '0'")) {
    try ProbeArgumentParser.parse(["--timeout", "0"])
  }
  #expect(throws: ProbeArgumentError("--timeout expects a positive number of seconds, got 'abc'")) {
    try ProbeArgumentParser.parse(["--timeout", "abc"])
  }
  #expect(throws: ProbeArgumentError("--characteristic requires secure, unsecure, or auto")) {
    try ProbeArgumentParser.parse(["--characteristic"])
  }
  #expect(
    throws: ProbeArgumentError("--characteristic expects secure, unsecure, or auto, got 'fast'")
  ) {
    try ProbeArgumentParser.parse(["--characteristic", "fast"])
  }
  #expect(throws: ProbeArgumentError("--service requires a UUID")) {
    try ProbeArgumentParser.parse(["--service"])
  }
  #expect(throws: ProbeArgumentError("--service expects a UUID, got 'not-a-uuid'")) {
    try ProbeArgumentParser.parse(["--service", "not-a-uuid"])
  }
}

@Test func runnerSendsReadOnlyGetsAndDecodesAllFields() async {
  let table: [BmapAddress: [UInt8]] = [
    BmapAddress(block: 0, function: 3): [0x40, 0x66, 0x00],
    BmapAddress(block: 0, function: 5): Array("1.6.7".utf8),
    BmapAddress(block: 2, function: 2): [50, 0xFF, 0xFF, 0],
    BmapAddress(block: 31, function: 3): [0xFF],
  ]
  let transport = FakeTransport { bytes in
    responseNotifications(for: bytes, table: table)
  }
  var lines: [String] = []
  let runner = ProbeRunner(
    transport: transport,
    timeout: 0.5,
    traceEnabled: true,
    output: { lines.append($0) }
  )

  let exitCode = await runner.run()
  let text = lines.joined(separator: "\n")

  #expect(exitCode == 0)
  #expect(transport.sent == [
    [0x00, 0x03, 0x01, 0x00],
    [0x00, 0x05, 0x01, 0x00],
    [0x02, 0x02, 0x01, 0x00],
    [0x1F, 0x03, 0x01, 0x00],
  ])
  #expect(text.contains("product_id: 0x4066 (16486)"))
  #expect(text.contains("firmware: \"1.6.7\""))
  #expect(text.contains("battery[0]: 50% (component 0: primary), remaining: unknown"))
  #expect(text.contains("mode: 0xFF (live-modified / unknown (not a saved preset))"))
  #expect(text.contains("GET request: 1F 03 01 00"))
  #expect(text.contains("trace: [2.2] write segment: 00 02 02 01 00"))
}

@Test func runnerDecodesReassembledMultiPacketResponse() async throws {
  let payload: [UInt8] = Array(repeating: [50, 0xFF, 0xFF, 0], count: 5).flatMap { $0 }
  #expect(payload.count == 20)
  let packet = try BmapPacket(block: 2, function: 2, operator: .status, payload: payload)
  let encoded = try packet.encoded()

  let transport = FakeTransport { bytes in
    guard bytes == [0x02, 0x02, 0x01, 0x00] else { return [] }
    // BmapTransport delivers complete reassembled packet bytes.
    return [encoded]
  }
  var lines: [String] = []
  let runner = ProbeRunner(
    transport: transport,
    timeout: 0.5,
    traceEnabled: true,
    output: { lines.append($0) }
  )

  _ = await runner.run()
  let text = lines.joined(separator: "\n")
  #expect(text.contains("reassembled packet bytes: 02 02 03 14"))
  #expect(text.contains("battery[4]: 50%"))
  #expect(text.contains("reassembly") == false)
}

@Test func runnerToleratesUnrelatedPacketsAndDrainsStaleNotificationsBetweenRequests() async throws {
  let productPacket = try BmapPacket(
    block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x00]
  ).encoded()
  let batteryPacket = try BmapPacket(
    block: 2, function: 2, operator: .status, payload: [75, 0x00, 0x3C, 0]
  ).encoded()
  let unrelatedPacket = try BmapPacket(
    block: 1, function: 7, operator: .status, payload: [0xAA, 0xBB]
  ).encoded()

  let transport = FakeTransport { bytes in
    guard bytes.count >= 4 else { return [] }
    let address = BmapAddress(block: bytes[0], function: bytes[1])
    switch address {
    case BmapAddress(block: 0, function: 3):
      // Unrelated packet before the matching reply.
      return [unrelatedPacket, productPacket]
    case BmapAddress(block: 2, function: 2):
      return [batteryPacket]
    default:
      // Missing firmware and mode responses would time out; supply empty
      // status payloads so the test completes quickly.
      return []
    }
  }
  // Stale notification already waiting before the first request.
  let stale = try BmapPacket(block: 9, function: 2, operator: .status, payload: [0x01]).encoded()
  transport.enqueue([stale])

  var lines: [String] = []
  let runner = ProbeRunner(
    transport: transport,
    timeout: 0.5,
    traceEnabled: true,
    output: { lines.append($0) }
  )

  _ = await runner.run()
  let text = lines.joined(separator: "\n")
  // The stale packet is queued before the probe starts, but whether the reader
  // task forwards it during the bounded pre-request drain window or after the
  // first GET is sent depends on scheduling. Both paths tolerate it safely.
  #expect(
    text.contains("drained stale notification: 09 02 03 01 01")
      || text.contains("ignoring unrelated 9.2 STATUS: 09 02 03 01 01")
  )
  #expect(text.contains("ignoring unrelated 1.7 STATUS"))
  #expect(text.contains("product_id: 0x4066"))
  #expect(text.contains("battery[0]: 75%"))
}

@Test func runnerHandlesTimeoutAndFirmwareErrorWithoutCrashing() async throws {
  let errorPacket = try BmapPacket(
    block: 0, function: 5, operator: .error, payload: [4]
  ).encoded()
  let productPacket = try BmapPacket(
    block: 0, function: 3, operator: .status, payload: [0x40, 0x66, 0x00]
  ).encoded()

  let transport = FakeTransport { bytes in
    guard bytes.count >= 4 else { return [] }
    let address = BmapAddress(block: bytes[0], function: bytes[1])
    if address == BmapAddress(block: 0, function: 3) {
      return [productPacket]
    }
    if address == BmapAddress(block: 0, function: 5) {
      return [errorPacket]
    }
    return []
  }
  var lines: [String] = []
  let runner = ProbeRunner(
    transport: transport,
    timeout: 0.01,
    traceEnabled: false,
    output: { lines.append($0) }
  )

  let exitCode = await runner.run()
  let text = lines.joined(separator: "\n")
  #expect(exitCode == 1)  // battery and mode timed out
  #expect(text.contains("product_id: 0x4066"))
  #expect(text.contains("error: 4 (FuncNotSupported)"))
  #expect(text.contains("firmware: unavailable"))
  #expect(text.contains("timed out waiting for 2.2 response"))
}
