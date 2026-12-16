import BmapCore
import BmapLink
import Foundation
import Testing
import VirtualHeadphone

/// QC-09 acceptance example: full `BmapLink` ↔ `VirtualHeadphone` loop without
/// CoreBluetooth. Sends GET `2.2` battery, decodes the reply, and asserts the
/// wire traffic log in both directions.
@Test func bmapLinkBatteryGetLoopOverVirtualHeadphone() async throws {
  let clock = VirtualClock()
  let headphone = VirtualHeadphone(clock: clock)
  let link = BmapLink(transport: headphone, clock: clock, drainWindow: .zero)

  let request = BmapRequests.getBattery()
  let response = try await link.request(
    request,
    expecting: .status,
    timeout: .seconds(1),
    tag: "loop.battery"
  )

  let records = try BatteryRecord.decode(response.payload)
  #expect(records.count == 1)
  #expect(records[0].percentValue == 80)
  #expect(records[0].minutesRemaining == 120)
  #expect(records[0].component == 0)

  #expect(await headphone.sentBytes() == [[0x02, 0x02, 0x01, 0x00]])
  #expect(await headphone.sentPackets() == [request])

  let emittedBytes = await headphone.emittedBytes()
  #expect(emittedBytes == [[0x02, 0x02, 0x03, 0x04, 0x50, 0x00, 0x78, 0x00]])

  let emittedPackets = await headphone.emittedPackets()
  #expect(emittedPackets.count == 1)
  let reply = try #require(emittedPackets.first?.first)
  #expect(reply.address == BmapRequests.batteryAddress)
  #expect(reply.operator == .status)
  #expect(try BatteryRecord.decode(reply.payload) == records)

  let wireLog = await headphone.wireLog()
  #expect(wireLog.map(\.direction) == [.sent, .emitted])
  #expect(wireLog[0].packets == [request])
  #expect(wireLog[1].packets == [reply])

  await link.close()
  #expect(await headphone.isClosed)
}
