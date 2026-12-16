import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

struct VirtualTestTimeoutError: Error, CustomStringConvertible {
  let message: String
  var description: String { "timed out waiting for \(message)" }
}

func waitUntil(
  _ description: String,
  maxYields: Int = 100_000,
  condition: @Sendable () async -> Bool
) async throws {
  for _ in 0..<maxYields {
    if await condition() { return }
    await Task.yield()
  }
  throw VirtualTestTimeoutError(message: description)
}

actor VirtualEventRecorder {
  private(set) var events: [BmapEvent] = []
  private var finished = false

  func run(_ stream: AsyncStream<BmapEvent>) async {
    for await event in stream {
      events.append(event)
    }
    finished = true
  }

  var count: Int { events.count }
  var snapshot: [BmapEvent] { events }
  var isFinished: Bool { finished }
}

struct VirtualHarness {
  let clock: VirtualClock
  let headphone: VirtualHeadphone
  let link: BmapLink
  let recorder: VirtualEventRecorder
  let eventsTask: Task<Void, Never>

  static func make(
    state: VirtualHeadphoneState = .qcUltraGen1,
    drainWindow: Duration = .zero,
    maximumPayloadLength: Int = BmapPacket.maximumPayloadLength,
    clock: VirtualClock = VirtualClock()
  ) -> VirtualHarness {
    let headphone = VirtualHeadphone(clock: clock, state: state)
    let link = BmapLink(
      transport: headphone,
      clock: clock,
      drainWindow: drainWindow,
      maximumPayloadLength: maximumPayloadLength
    )
    let recorder = VirtualEventRecorder()
    let eventsTask = Task {
      await recorder.run(link.events)
    }
    return VirtualHarness(
      clock: clock,
      headphone: headphone,
      link: link,
      recorder: recorder,
      eventsTask: eventsTask
    )
  }

  func stop() async {
    await link.close()
    await eventsTask.value
  }
}

func expectVirtualLinkError(
  _ body: () async throws -> Void,
  matches expected: (BmapLinkError) -> Bool,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  do {
    try await body()
    Issue.record("Expected BmapLinkError", sourceLocation: sourceLocation)
  } catch let error as BmapLinkError {
    #expect(expected(error), "unexpected error: \(error)", sourceLocation: sourceLocation)
  } catch {
    Issue.record("Unexpected error type: \(error)", sourceLocation: sourceLocation)
  }
}

func expectProtocolErrorCode(
  _ code: BmapErrorCode,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () async throws -> Void
) async {
  await expectVirtualLinkError(
    body,
    matches: { error in
      if case .protocolError(let detail) = error {
        return detail.code == code
      }
      return false
    },
    sourceLocation: sourceLocation
  )
}
