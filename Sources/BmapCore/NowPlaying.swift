import Foundation

/// BMAP AudioManagement `5.6` now-playing attribute IDs.
///
/// Wire-layout caveat (QC-23): the community evidence for `5.6` (egno/cans)
/// documents title id `0`, track number `3`, total tracks `4`, and genre `6`.
/// Artist (`1`) and album (`2`) are probable but not hardware-verified. This
/// enum documents the simulator/provider approximation: one `STATUS` per
/// attribute with payload `[attributeID, value bytes...]` where text values are
/// UTF-8 and numeric fields are ASCII decimal strings. Unknown IDs are ignored
/// defensively; replace this layout when hardware notes pin down the real wire
/// format.
public enum NowPlayingAttribute: UInt8, CaseIterable, Equatable, Sendable {
  case title = 0
  case artist = 1
  case album = 2
  case trackNumber = 3
  case totalTracks = 4
  case genre = 6
}

/// One decoded now-playing track from BMAP `5.6` metadata.
///
/// Raw metadata is kept only in memory; `description` is intentionally
/// redacted so logging a track never leaks a title, artist, album, or genre.
/// `trackKey` is a deterministic local FNV-1a fingerprint of the normalized
/// title/artist/album/track number used only for in-memory dedupe (not a
/// cryptographic hash and never persisted by the app).
public struct NowPlayingTrack: Equatable, Sendable, CustomStringConvertible {
  public let title: String
  public let artist: String?
  public let album: String?
  public let genre: String?
  public let trackNumber: UInt16?
  public let totalTracks: UInt16?
  /// Last valid raw value bytes (without the attribute ID) per known attribute.
  public let rawAttributes: [UInt8: [UInt8]]

  public init(
    title: String,
    artist: String? = nil,
    album: String? = nil,
    genre: String? = nil,
    trackNumber: UInt16? = nil,
    totalTracks: UInt16? = nil,
    rawAttributes: [UInt8: [UInt8]] = [:]
  ) {
    self.title = title
    self.artist = artist
    self.album = album
    self.genre = genre
    self.trackNumber = trackNumber
    self.totalTracks = totalTracks
    self.rawAttributes = rawAttributes
  }

  public var trackKey: String {
    Self.trackKey(
      title: title,
      artist: artist,
      album: album,
      trackNumber: trackNumber
    )
  }

  /// Stable, privacy-safe key derived from title + artist + album + track
  /// number. Case/diacritic/whitespace differences do not change the key.
  public static func trackKey(
    title: String,
    artist: String? = nil,
    album: String? = nil,
    trackNumber: UInt16? = nil
  ) -> String {
    let parts = [
      normalizeKeyPart(title),
      normalizeKeyPart(artist ?? ""),
      normalizeKeyPart(album ?? ""),
      trackNumber.map(String.init) ?? "",
    ]
    let canonical = parts.joined(separator: "\u{1F}")
    return "np1-\(fnv1a64Hex(canonical))"
  }

  /// Redacted description safe for logs/diagnostics; raw metadata is omitted.
  public var description: String {
    let attributes = [
      "titleBytes=\(title.utf8.count)",
      "artist=\(artist == nil ? "none" : "present")",
      "album=\(album == nil ? "none" : "present")",
      "genre=\(genre == nil ? "none" : "present")",
      "track=\(trackNumber.map(String.init) ?? "none")",
      "total=\(totalTracks.map(String.init) ?? "none")",
    ]
    return "NowPlayingTrack(\(attributes.joined(separator: ", ")))"
  }

  private static func normalizeKeyPart(_ raw: String) -> String {
    raw.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
    .split(whereSeparator: \.isWhitespace)
    .joined(separator: " ")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func fnv1a64Hex(_ value: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in value.utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(format: "%016llx", hash)
  }
}

/// Defensive decode outcome for a `5.6` attribute payload list. Malformed or
/// unknown attributes never fail the whole decode; they are counted/collected
/// for diagnostics without leaking values.
public struct NowPlayingDecodeResult: Equatable, Sendable {
  public let track: NowPlayingTrack?
  public let malformedPayloadCount: Int
  public let unknownAttributeIDs: [UInt8]
  public let duplicateAttributeIDs: [UInt8]
  public let attributePayloadCount: Int

  public init(
    track: NowPlayingTrack?,
    malformedPayloadCount: Int = 0,
    unknownAttributeIDs: [UInt8] = [],
    duplicateAttributeIDs: [UInt8] = [],
    attributePayloadCount: Int = 0
  ) {
    self.track = track
    self.malformedPayloadCount = malformedPayloadCount
    self.unknownAttributeIDs = unknownAttributeIDs
    self.duplicateAttributeIDs = duplicateAttributeIDs
    self.attributePayloadCount = attributePayloadCount
  }
}

/// Decodes the documented/synthetic `5.6` attribute payloads:
/// `[attributeID, value bytes...]`.
///
/// Rules:
/// - Empty payloads, id-only payloads, invalid UTF-8, NUL-only text, and
///   non-decimal numeric fields are counted malformed and skipped.
/// - Text values stop at the first NUL and are trimmed; duplicate known IDs
///   keep the last valid value.
/// - Unknown IDs and empty/very long values are tolerated without crashing or
///   force unwraps; long text is preserved for matching and truncated only by
///   presentation.
/// - A track requires a non-empty title (id `0`); records with no usable title
///   decode to `track == nil` (no active track/attributes only).
public enum NowPlayingDecoder {
  public static func decode(attributePayloads: [[UInt8]]) -> NowPlayingDecodeResult {
    var title: String?
    var artist: String?
    var album: String?
    var genre: String?
    var trackNumber: UInt16?
    var totalTracks: UInt16?
    var rawAttributes: [UInt8: [UInt8]] = [:]
    var seenKnown = Set<UInt8>()
    var duplicates = Set<UInt8>()
    var unknown = Set<UInt8>()
    var malformed = 0

    for payload in attributePayloads {
      guard let rawID = payload.first else {
        malformed += 1
        continue
      }
      guard let attribute = NowPlayingAttribute(rawValue: rawID) else {
        unknown.insert(rawID)
        continue
      }
      if !seenKnown.insert(rawID).inserted {
        duplicates.insert(rawID)
      }
      let rawValue = Array(payload.dropFirst())
      guard !rawValue.isEmpty else {
        malformed += 1
        continue
      }
      guard let text = decodeText(rawValue) else {
        malformed += 1
        continue
      }
      switch attribute {
      case .title:
        title = text
      case .artist:
        artist = text
      case .album:
        album = text
      case .genre:
        genre = text
      case .trackNumber:
        guard let parsed = parseDecimalUInt16(text) else {
          malformed += 1
          continue
        }
        trackNumber = parsed
      case .totalTracks:
        guard let parsed = parseDecimalUInt16(text) else {
          malformed += 1
          continue
        }
        totalTracks = parsed
      }
      rawAttributes[rawID] = rawValue
    }

    let decodedTrack: NowPlayingTrack?
    if let title, !title.isEmpty {
      decodedTrack = NowPlayingTrack(
        title: title,
        artist: artist,
        album: album,
        genre: genre,
        trackNumber: trackNumber,
        totalTracks: totalTracks,
        rawAttributes: rawAttributes
      )
    } else {
      decodedTrack = nil
    }
    return NowPlayingDecodeResult(
      track: decodedTrack,
      malformedPayloadCount: malformed,
      unknownAttributeIDs: unknown.sorted(),
      duplicateAttributeIDs: duplicates.sorted(),
      attributePayloadCount: attributePayloads.count
    )
  }

  /// Cuts at the first NUL, validates UTF-8, and trims surrounding whitespace.
  /// Returns nil for empty/NUL-only/invalid-UTF-8 values.
  private static func decodeText(_ bytes: [UInt8]) -> String? {
    let prefix: [UInt8]
    if let nulIndex = bytes.firstIndex(of: 0x00) {
      prefix = Array(bytes[..<nulIndex])
    } else {
      prefix = bytes
    }
    guard !prefix.isEmpty,
      let raw = String(bytes: prefix, encoding: .utf8)
    else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func parseDecimalUInt16(_ text: String) -> UInt16? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
      let value = UInt16(trimmed)
    else { return nil }
    return value
  }
}
