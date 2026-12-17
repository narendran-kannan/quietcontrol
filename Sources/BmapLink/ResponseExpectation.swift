import Foundation

/// How `BmapLink` should recognise the terminal response to a BMAP request.
///
/// Matching always compares the request's `(block, function)` address first.
/// `ERROR` replies for that address always fail the request with
/// `BmapLinkError.protocolError` (unless the payload is empty, which is
/// `malformedResponse`). Every packet that is not consumed by the active
/// request is forwarded to `BmapLink.events`.
public enum ResponseExpectation: Equatable, Sendable {
  /// `GET → STATUS`.
  ///
  /// The first matching-address `STATUS` packet satisfying the optional
  /// `payloadMatches` filter completes the request. A same-address `STATUS`
  /// rejected by the filter is forwarded to `events` and does not complete the
  /// request.
  ///
  /// A same-address `STATUS` push that arrives *before* the request is sent
  /// (during `drainBefore`, or while the link is idle) goes to `events`. A
  /// same-address `STATUS` that arrives after the send cannot be distinguished
  /// from the GET reply by the BMAP wire format; callers that expect
  /// unsolicited pushes of the same address should supply `payloadMatches` or
  /// use `drainBefore` with a quiet drain window.
  case status

  /// `SETGET → STATUS` with exact echo verification.
  ///
  /// The matching-address `STATUS` payload is compared byte-for-byte with
  /// `echo` (same length, same bytes, no trimming or normalisation). Any
  /// difference throws `BmapLinkError.unconfirmed` instead of treating the
  /// write as successful. `BmapLink` requires `echo == packet.payload` when the
  /// request is submitted so the expected value can never diverge from what
  /// was written.
  case setGet(echo: [UInt8])

  /// `SETGET → STATUS` accepting the matching-address `STATUS` payload as-is
  /// for caller validation.
  ///
  /// Some settings functions return the updated record instead of echoing the
  /// request bytes; for example `1.7` EQ SETGET returns the full 12-byte EQ
  /// profile on Gen 1 hardware. The caller must validate the returned payload
  /// (echo or updated record) and read back separately when required. A
  /// matching-address `ERROR` still fails with `.protocolError`, and an
  /// unexpected non-`STATUS` operator fails with `.unexpectedResponse`.
  case setGetStatus

  /// `START → RESULT`, optionally preceded by one or more `PROCESSING` packets.
  ///
  /// `PROCESSING` for the request address is accepted as an interim packet and
  /// the request keeps waiting for the final `RESULT`. A same-address `STATUS`
  /// push is treated as unsolicited, forwarded to `events`, and never mistaken
  /// for the result. The optional `payloadMatches` filter applies to the final
  /// `RESULT`; a rejected `RESULT` is forwarded to `events` and the request
  /// keeps waiting until timeout.
  case result

  /// `START → RESULT` or `STATUS`, whichever arrives first (QC-17).
  ///
  /// Some firmware answers `4.12` route-source START with either a 7-byte
  /// `RESULT` or an 8-byte `STATUS` record. `PROCESSING` is tolerated as an
  /// interim packet and the request keeps waiting. The caller must validate the
  /// returned payload shape and still confirm the resulting active source with
  /// a fresh read; a same-address `STATUS` is treated as the reply here.
  case resultOrStatus

  /// `START → PROCESSING` or `RESULT`, whichever arrives first.
  ///
  /// Returns immediately when the first matching-address `PROCESSING` *or*
  /// `RESULT` (accepted by optional `payloadMatches`) arrives. Use this for
  /// commands where `PROCESSING`-only is normal (for example host
  /// connect/disconnect, which is then polled through another function).
  /// Same-address `STATUS` pushes are forwarded to `events`.
  case processingOrResult

  /// Collect a stream of consecutive `STATUS` records (listings/enumerations).
  ///
  /// Matching `STATUS` records (accepted by optional `payloadMatches`) are
  /// collected in arrival order. The request completes when:
  /// - `stopAfter` records have been collected (`stopAfter` must be `> 0`), or
  /// - `quietWindow` elapses after the last accepted record.
  ///
  /// The overall `timeout` bounds the entire operation, including waiting for
  /// the first record. If no record arrives before `timeout`, the request fails
  /// with `BmapLinkError.timeout` (there is no empty success). A filtered-out
  /// same-address record is forwarded to `events` and does not restart the
  /// quiet window. A matching-address `ERROR` fails the whole collection.
  ///
  /// Because this mode can return more than one response, use
  /// `BmapLink.collect(_:expecting:...)`; `BmapLink.request(...)` rejects this
  /// expectation with `invalidRequest`.
  case statusStream(quietWindow: Duration, stopAfter: Int?)
}
