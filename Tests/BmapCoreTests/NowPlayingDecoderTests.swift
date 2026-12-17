import Foundation
import Testing

@testable import BmapCore

@Test func nowPlayingRequestBuildersMatchGoldenWireBytes() throws {
  let start = BmapRequests.startNowPlaying()
  #expect(start.address == BmapRequests.nowPlayingAddress)
  #expect(start.operator == .start)
  #expect(start.payload == [0])
  #expect(try start.encoded() == [0x05, 0x06, 0x05, 0x01, 0x00])

  let get = BmapRequests.getNowPlayingTitle()
  #expect(get.address == BmapRequests.nowPlayingAddress)
  #expect(get.operator == .get)
  #expect(get.payload.isEmpty)
  #expect(try get.encoded() == [0x05, 0x06, 0x01, 0x00])
}

@Test func nowPlayingDecodesShuffledAttributesAndIgnoresUnknown() throws {
  let payloads: [[UInt8]] = [
    [6] + Array("Jazz".utf8),
    [3] + Array("2".utf8),
    [9, 0xAA, 0xBB],
    [0] + Array("Blue Song".utf8),
    [4] + Array("9".utf8),
    [1] + Array("Synthetic Artist".utf8),
    [2] + Array("Synthetic Album".utf8),
    [0xFE],
  ]
  let result = NowPlayingDecoder.decode(attributePayloads: payloads)
  #expect(result.malformedPayloadCount == 0)
  #expect(result.unknownAttributeIDs == [0x09, 0xFE])
  #expect(result.attributePayloadCount == payloads.count)
  let track = try #require(result.track)
  #expect(track.title == "Blue Song")
  #expect(track.artist == "Synthetic Artist")
  #expect(track.album == "Synthetic Album")
  #expect(track.genre == "Jazz")
  #expect(track.trackNumber == 2)
  #expect(track.totalTracks == 9)
  #expect(track.rawAttributes[0] == Array("Blue Song".utf8))
}

@Test func nowPlayingDecoderToleratesMalformedShortNULInvalidUTF8AndLongValues() {
  let longTitle = String(repeating: "A", count: 1200)
  let invalidUTF8: [UInt8] = [0x01, 0xFF, 0xFE]
  let payloads: [[UInt8]] = [
    [],  // empty
    [0x00],  // id-only short
    invalidUTF8,  // invalid UTF-8 artist
    [0x03] + Array("not-a-number".utf8),
    [0x04] + Array("99999".utf8),
    [0x06, 0x00, 0x41],  // NUL-only genre
    [0x00] + Array("First".utf8),
    [0x00] + Array((longTitle + "\0ignored").utf8),  // duplicate title, last valid wins
    [0x06] + Array("J\u{00E4}zz\0tail".utf8),
  ]
  let result = NowPlayingDecoder.decode(attributePayloads: payloads)
  let track = result.track
  #expect(track?.title == longTitle)
  #expect(track?.genre == "Jäzz")
  #expect(track?.trackNumber == nil)
  #expect(track?.totalTracks == nil)
  #expect(track?.artist == nil)
  #expect(result.duplicateAttributeIDs == [0x00, 0x06])
  #expect(result.malformedPayloadCount == 6)
}

@Test func nowPlayingDecoderReturnsNoTrackWithoutUsableTitle() {
  let noTitle = NowPlayingDecoder.decode(attributePayloads: [
    [6] + Array("Jazz".utf8),
    [3] + Array("1".utf8),
  ])
  #expect(noTitle.track == nil)

  let emptyTitle = NowPlayingDecoder.decode(attributePayloads: [
    [0] + Array("   \0tail".utf8)
  ])
  #expect(emptyTitle.track == nil)
  #expect(emptyTitle.malformedPayloadCount == 1)

  let empty = NowPlayingDecoder.decode(attributePayloads: [])
  #expect(empty.track == nil)
  #expect(empty.attributePayloadCount == 0)
}

@Test func nowPlayingTrackKeyIsStableNormalizedAndPrivacySafe() {
  let base = NowPlayingTrack(
    title: "  Blue   Song ",
    artist: "Synthetic Artist",
    album: "Album",
    genre: "Jazz",
    trackNumber: 2,
    totalTracks: 9
  )
  let normalized = NowPlayingTrack(
    title: "blue song",
    artist: "SYNTHETIC   artist",
    album: "album",
    genre: "Rock",
    trackNumber: 2,
    totalTracks: 12
  )
  let otherTrackNumber = NowPlayingTrack(
    title: "blue song", artist: "SYNTHETIC artist", album: "album", trackNumber: 3)
  let otherArtist = NowPlayingTrack(
    title: "blue song", artist: "Other", album: "album", trackNumber: 2)

  #expect(base.trackKey == normalized.trackKey)
  #expect(base.trackKey != otherTrackNumber.trackKey)
  #expect(base.trackKey != otherArtist.trackKey)
  #expect(base.trackKey.hasPrefix("np1-"))
  #expect(base.trackKey == "np1-\(base.trackKey.dropFirst(4))")

  let description = String(describing: base)
  #expect(!description.contains("Blue"))
  #expect(!description.contains("Song"))
  #expect(!description.contains("Synthetic"))
  #expect(!description.contains("Artist"))
  #expect(!description.contains("Album"))
  #expect(!description.contains("Jazz"))
  #expect(description.contains("titleBytes="))
  #expect(description.contains("genre=present"))
}
