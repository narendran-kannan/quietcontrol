import BmapCore
import Foundation
import Testing

private func address(_ suffix: UInt8) throws -> DeviceAddress {
  try DeviceAddress(bytes: [0x02, 0x00, 0x00, 0x00, 0x00, suffix])
}

@Test func hostListCanonicalizesOrderDeduplicatesAndPreservesHeaderVariants() throws {
  let a1 = try address(0x01)
  let a2 = try address(0x02)
  let a3 = try address(0x03)

  let shuffled = try HostList(
    payload: [0x7A] + a3.bytes + a1.bytes + a2.bytes + a1.bytes)
  #expect(shuffled.headerByte == 0x7A)
  #expect(shuffled.addresses == [a1, a2, a3])
  #expect(shuffled.rawAddresses == [a3, a1, a2, a1])
  #expect(shuffled.hosts == [a1, a2, a3])
  #expect(shuffled.contains(a2))

  let otherOrder = try HostList(payload: [0x7A] + a2.bytes + a3.bytes + a1.bytes)
  #expect(otherOrder.addresses == shuffled.addresses)
  #expect(otherOrder.rawAddresses == [a2, a3, a1])

  let headerZero = try HostList(payload: [0x00] + a2.bytes)
  #expect(headerZero.headerByte == 0x00)
  #expect(headerZero.addresses == [a2])

  let headerOnly = try HostList(payload: [0xFF])
  #expect(headerOnly.headerByte == 0xFF)
  #expect(headerOnly.addresses.isEmpty)
  #expect(headerOnly.rawAddresses.isEmpty)

  let empty = try HostList(payload: [])
  #expect(empty.headerByte == nil)
  #expect(empty.addresses.isEmpty)

  #expect(throws: BmapDecodeError.invalidLength(
    field: "host list", actual: 5, multipleOf: 6)) {
    try HostList(payload: [0x01] + [2, 3, 4, 5, 6])
  }
}

@Test func hostInfoPreservesRawFlagsAndHandlesAllNameCasesSafely() throws {
  let addr = try address(0x05)

  let linkedWithUnknownBits = try HostInfo(
    payload: addr.bytes + [0xF3, 0xAA, 0xBB] + Array("Synthetic Phone".utf8))
  #expect(linkedWithUnknownBits.address == addr)
  #expect(linkedWithUnknownBits.status == 0xF3)
  #expect(linkedWithUnknownBits.flags == 0xF3)
  #expect(linkedWithUnknownBits.isLinked)
  #expect(linkedWithUnknownBits.isConnected)
  #expect(linkedWithUnknownBits.reservedBytes == [0xAA, 0xBB])
  #expect(linkedWithUnknownBits.name == "Synthetic Phone")

  let unlinkedUnknownBits = try HostInfo(payload: addr.bytes + [0xFE, 0, 0])
  #expect(!unlinkedUnknownBits.isLinked)
  #expect(unlinkedUnknownBits.status == 0xFE)
  #expect(unlinkedUnknownBits.name == nil)

  let nulPadded = try HostInfo(
    payload: addr.bytes + [0x01, 0, 0] + Array("Synthetic".utf8) + [0, 0]
      + Array("Ignored".utf8))
  #expect(nulPadded.name == "Synthetic")

  let whitespace = try HostInfo(payload: addr.bytes + [0x01, 0, 0] + Array("  \n".utf8))
  #expect(whitespace.name == nil)

  let invalidUTF8 = try HostInfo(payload: addr.bytes + [0x01, 0, 0, 0xC3, 0x28])
  #expect(invalidUTF8.name == nil)
  #expect(invalidUTF8.rawNameBytes == [0xC3, 0x28])

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "host info", expectedAtLeast: 9, actual: 8)) {
    try HostInfo(payload: addr.bytes + [0x01, 0x00])
  }
}

@Test func audioSourceHandlesNoneBluetoothAuxiliaryAndCountStylePayloads() throws {
  let a1 = try address(0x01)
  let a2 = try address(0x02)
  let a3 = try address(0x03)

  let none = try AudioSource(payload: [0x00, 0x01, 0x00])
  #expect(none.type == .none)
  #expect(none.isNone)
  #expect(none.activeAddress == nil)
  #expect(!none.auxiliaryActive)
  #expect(none.activeReported)
  #expect(none.rawTypeByte == 0)
  #expect(!none.interpretedAsAddressCount)

  let btSingle = try AudioSource(payload: [0x12, 0x34, 0x01] + a1.bytes)
  #expect(btSingle.type == .bluetooth)
  #expect(btSingle.addresses == [a1])
  #expect(btSingle.activeAddress == a1)
  #expect(btSingle.activeReported)
  #expect(!btSingle.auxiliaryActive)

  let btMultiple = try AudioSource(payload: [0x00, 0x01, 0x01] + a1.bytes + a2.bytes)
  #expect(btMultiple.type == .bluetooth)
  #expect(btMultiple.addresses == [a1, a2])
  #expect(btMultiple.activeAddress == a1)
  #expect(btMultiple.activeReported)

  let btWithoutAddress = try AudioSource(payload: [0x00, 0x00, 0x01])
  #expect(btWithoutAddress.type == .bluetooth)
  #expect(btWithoutAddress.addresses.isEmpty)
  #expect(btWithoutAddress.activeAddress == nil)
  #expect(!btWithoutAddress.activeReported)

  let aux = try AudioSource(payload: [0x00, 0x01, 0x02])
  #expect(aux.type == .auxiliary)
  #expect(aux.auxiliaryActive)
  #expect(aux.activeAddress == nil)
  #expect(aux.activeReported)
  #expect(aux.addresses.isEmpty)

  // Count-style firmware byte 2: 2 addresses => Bluetooth, not auxiliary.
  let countTwo = try AudioSource(payload: [0x00, 0x01, 0x02] + a1.bytes + a2.bytes)
  #expect(countTwo.type == .bluetooth)
  #expect(countTwo.addresses == [a1, a2])
  #expect(countTwo.activeAddress == a1)
  #expect(countTwo.activeReported)
  #expect(countTwo.interpretedAsAddressCount)
  #expect(countTwo.rawTypeByte == 2)

  // Count-style firmware byte 2: 3 addresses with byte 2 == 3.
  let countThree = try AudioSource(payload: [0x00, 0x01, 0x03] + a1.bytes + a2.bytes + a3.bytes)
  #expect(countThree.type == .bluetooth)
  #expect(countThree.addresses.count == 3)
  #expect(countThree.interpretedAsAddressCount)

  let unknown = try AudioSource(payload: [0x00, 0x00, 0x09])
  #expect(unknown.type == .unknown(9))
  #expect(!unknown.activeReported)
  #expect(unknown.activeAddress == nil)

  // Unknown byte 2 with a mismatched number of addresses stays unknown.
  let unknownMismatch = try AudioSource(payload: [0x00, 0x00, 0x05] + a1.bytes)
  #expect(unknownMismatch.type == .unknown(5))
  #expect(!unknownMismatch.activeReported)
  #expect(unknownMismatch.addresses == [a1])

  #expect(throws: BmapDecodeError.malformedPayload(
    field: "audio source", expectedAtLeast: 3, actual: 2)) {
    try AudioSource(payload: [0x00, 0x01])
  }
  #expect(throws: BmapDecodeError.invalidLength(
    field: "audio source addresses", actual: 5, multipleOf: 6)) {
    try AudioSource(payload: [0x00, 0x01, 0x01] + [1, 2, 3, 4, 5])
  }
}

@Test func localAddressDecoderRequiresExactlySixBytesAnd414ProbeIsReadOnly() throws {
  let addr = try address(0x02)
  let decoded = try LocalAddress(payload: addr.bytes)
  #expect(decoded.address == addr)
  #expect(decoded.bytes == addr.bytes)

  let short = Array(addr.bytes.dropLast())
  #expect(throws: BmapDecodeError.malformedPayload(
    field: "local address", expectedAtLeast: 6, actual: 5)) {
    try LocalAddress(payload: short)
  }
  #expect(throws: BmapDecodeError.unexpectedLength(
    field: "local address", expected: 6, actual: 7)) {
    try LocalAddress(payload: addr.bytes + [0x00])
  }

  // `4.14` is exposed only as an explicit read-only probe helper; its payload
  // semantics are deliberately not modeled.
  let probe = BmapRequests.getAudioSourcesMetadataReadOnlyProbe()
  #expect(try probe.encoded() == [0x04, 0x0E, 0x01, 0x00])
  #expect(probe.operator == .get)
  #expect(BmapRequests.audioSourcesMetadataAddress == BmapAddress(block: 4, function: 14))
}
