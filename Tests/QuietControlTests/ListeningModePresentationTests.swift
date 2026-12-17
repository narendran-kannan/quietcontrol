import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let modeDate = Date(timeIntervalSince1970: 1_700_000_000)

private func freshStatus(_ mode: ListeningMode) -> ListeningModeStatus {
  ListeningModeStatus(
    mode: mode,
    lastUpdated: modeDate,
    isStale: false,
    failure: nil,
    pendingTarget: nil,
    isSwitching: false,
    switchFailure: nil
  )
}

private func row(_ presentation: ListeningModePresentation, _ preset: ListeningModePreset)
  -> ListeningModeRowPresentation
{
  presentation.rows.first { $0.preset == preset }!
}

@Test func listeningModeRowsMatchSpecCopyIconsAndIdentifiers() {
  let presentation = ListeningModePresentation.make(
    status: freshStatus(.quiet),
    isReady: true,
    isRefreshing: false
  )
  #expect(presentation.title == "Listening Mode")
  #expect(presentation.rows.map(\.preset) == [.quiet, .aware, .immersion])
  #expect(presentation.rows.map(\.index) == [0, 1, 2])
  #expect(presentation.rows.map(\.id) == ["quiet", "aware", "immersion"])
  #expect(presentation.rows.map(\.title) == ["Quiet", "Aware", "Immersion"])
  #expect(
    presentation.rows.map(\.description)
      == ["Full noise cancellation", "Hear your surroundings", "Wider, more spacious sound"])
  let icons = presentation.rows.map(\.systemImage)
  #expect(icons.allSatisfy { !$0.isEmpty })
  #expect(Set(icons).count == 3)

  for row in presentation.rows {
    #expect(row.accessibilityIdentifier == "mode.row.\(row.id)")
    #expect(row.checkmarkIdentifier == "mode.checkmark.\(row.id)")
    #expect(row.spinnerIdentifier == "mode.spinner.\(row.id)")
    #expect(!row.accessibilityLabel.isEmpty)
    #expect(row.accessibilityLabel.contains(row.title))
    #expect(row.accessibilityLabel.contains(row.description))
    #expect(row.accessibilityHint == "Switch to \(row.title)")
  }
  #expect(presentation.refresh.title == "Refresh")
  #expect(presentation.refresh.help == "Refresh listening mode status")
  #expect(presentation.refresh.accessibilityIdentifier == "mode.refreshButton")
  #expect(!presentation.accessibilityLabel.isEmpty)
  #expect(!presentation.accessibilityLabel.contains("listeningMode."))
}

@Test func listeningModeConfirmedPendingAndDisabledStates() {
  let confirmed = ListeningModePresentation.make(
    status: freshStatus(.aware),
    isReady: true,
    isRefreshing: false
  )
  #expect(row(confirmed, .quiet).isConfirmed == false)
  #expect(row(confirmed, .aware).isConfirmed)
  #expect(row(confirmed, .immersion).isConfirmed == false)
  #expect(confirmed.rows.allSatisfy { $0.isEnabled && !$0.isPending })
  #expect(row(confirmed, .aware).accessibilityLabel.contains("selected"))
  #expect(row(confirmed, .quiet).accessibilityLabel.contains("not selected"))
  #expect(confirmed.refresh.isEnabled)
  #expect(confirmed.refresh.showsProgress == false)
  #expect(confirmed.banner == nil)
  #expect(confirmed.error == nil)
  #expect(confirmed.statusMessage == nil)
  #expect(confirmed.showsLoading == false)
  #expect(confirmed.isSwitching == false)

  // Previous confirmed row remains checked while the target shows a spinner.
  let switching = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: false,
    failure: nil,
    pendingTarget: .aware,
    isSwitching: true,
    switchFailure: nil
  )
  let pending = ListeningModePresentation.make(
    status: switching, isReady: true, isRefreshing: false)
  #expect(row(pending, .quiet).isConfirmed)
  #expect(row(pending, .aware).isPending)
  #expect(row(pending, .aware).isConfirmed == false)
  #expect(row(pending, .aware).showsSpinner)
  #expect(row(pending, .immersion).isPending == false)
  #expect(pending.rows.allSatisfy { !$0.isEnabled })
  #expect(pending.refresh.isEnabled == false)
  #expect(pending.isSwitching)
  #expect(row(pending, .aware).accessibilityLabel.contains("switching"))

  // A pending target is never presented as confirmed even if the status mode
  // happens to equal the target.
  let pendingSame = ListeningModeStatus(
    mode: .aware,
    lastUpdated: modeDate,
    isStale: false,
    pendingTarget: .aware,
    isSwitching: true
  )
  let same = ListeningModePresentation.make(
    status: pendingSame, isReady: true, isRefreshing: false)
  #expect(row(same, .aware).isPending)
  #expect(row(same, .aware).isConfirmed == false)
}

@Test func listeningModeLoadingUnavailableAndRefreshPlaceholders() {
  let loading = ListeningModePresentation.make(
    status: .empty, isReady: true, isRefreshing: true)
  #expect(loading.showsLoading)
  #expect(loading.statusMessage == "Reading current mode…")
  #expect(loading.isUnavailable)
  #expect(loading.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(loading.rows.allSatisfy { $0.accessibilityLabel.contains("unavailable") })
  #expect(loading.refresh.isEnabled == false)
  #expect(loading.refresh.showsProgress)
  #expect(loading.error == nil)

  let notReady = ListeningModePresentation.make(
    status: freshStatus(.quiet), isReady: false, isRefreshing: false)
  #expect(notReady.isUnavailable)
  #expect(notReady.statusMessage == "Connect to your headphones to change the listening mode.")
  #expect(notReady.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(notReady.refresh.isEnabled == false)
  #expect(notReady.showsLoading == false)

  // Explicit refresh with an existing fresh confirmed row keeps the checkmark
  // visible but disables rows/refresh while the read is in flight.
  let refreshingExisting = ListeningModePresentation.make(
    status: freshStatus(.quiet), isReady: true, isRefreshing: true)
  #expect(row(refreshingExisting, .quiet).isConfirmed)
  #expect(refreshingExisting.rows.allSatisfy { !$0.isEnabled })
  #expect(refreshingExisting.refresh.isEnabled == false)
  #expect(refreshingExisting.refresh.showsProgress)
  #expect(refreshingExisting.statusMessage == nil)
  #expect(refreshingExisting.showsLoading == false)
}

@Test func listeningModeModifiedAndOtherNonPresetBannersNeverHighlightPresets() {
  let modified = ListeningModePresentation.make(
    status: freshStatus(.liveModified), isReady: true, isRefreshing: false)
  #expect(modified.banner?.kind == .modified)
  #expect(modified.banner?.text == "Current mode was changed on the headphones")
  #expect(modified.banner?.accessibilityIdentifier == "mode.banner")
  #expect(modified.rows.allSatisfy { !$0.isConfirmed && !$0.isPending && $0.isEnabled })
  #expect(modified.error == nil)
  #expect(modified.refresh.isEnabled)
  #expect(modified.accessibilityLabel.contains("changed on the headphones"))

  let unknown = ListeningModePresentation.make(
    status: freshStatus(.unknown(200)), isReady: true, isRefreshing: false)
  #expect(unknown.banner?.kind == .modified)
  #expect(unknown.banner?.text == "Current mode was changed on the headphones")
  #expect(unknown.rows.allSatisfy { !$0.isConfirmed })

  let cinema = ListeningModePresentation.make(
    status: freshStatus(.cinema), isReady: true, isRefreshing: false)
  #expect(cinema.banner?.kind == .otherPreset)
  #expect(cinema.banner?.text.contains("Cinema") == true)
  #expect(cinema.rows.allSatisfy { !$0.isConfirmed && $0.isEnabled })

  let custom = ListeningModePresentation.make(
    status: freshStatus(.custom(7)), isReady: true, isRefreshing: false)
  #expect(custom.banner?.kind == .otherPreset)
  #expect(custom.banner?.text.contains("Custom 7") == true)
  #expect(custom.rows.allSatisfy { !$0.isConfirmed })
}

@Test func listeningModeSwitchFailureKeepsPreviousConfirmedRowAndShowsRetryCancel() {
  let failure = ListeningModeFailure.mismatchedMode(requested: 1, actual: 0)
  let status = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: false,
    failure: nil,
    pendingTarget: nil,
    isSwitching: false,
    switchFailure: ListeningModeSwitchFailure(target: .aware, failure: failure)
  )
  let presentation = ListeningModePresentation.make(
    status: status, isReady: true, isRefreshing: false)
  #expect(row(presentation, .quiet).isConfirmed)
  #expect(row(presentation, .aware).isConfirmed == false)
  #expect(row(presentation, .aware).isPending == false)
  let error = presentation.error
  #expect(error?.kind == .switchFailure)
  #expect(error?.message == "Couldn't confirm the mode switch. Try again.")
  #expect(error?.targetTitle == "Aware")
  #expect(error?.detail?.contains("Aware") == true)
  #expect(error?.detail?.contains("different mode") == true)
  #expect(error?.showsRetry == true)
  #expect(error?.isRetryEnabled == true)
  #expect(error?.showsCancel == true)
  #expect(error?.retryTitle == "Retry")
  #expect(error?.cancelTitle == "Cancel")
  #expect(error?.accessibilityIdentifier == "mode.error")
  #expect(error?.retryIdentifier == "mode.retryButton")
  #expect(error?.cancelIdentifier == "mode.cancelButton")
  #expect(presentation.isUnavailable == false)
  #expect(presentation.refresh.isEnabled)

  // Retry disabled while switching/refreshing or when failure is not retryable.
  let busy = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: false,
    pendingTarget: nil,
    isSwitching: true,
    switchFailure: ListeningModeSwitchFailure(target: .aware, failure: .timeout)
  )
  let busyPresentation = ListeningModePresentation.make(
    status: busy, isReady: true, isRefreshing: false)
  #expect(busyPresentation.error?.isRetryEnabled == false)
  #expect(row(busyPresentation, .quiet).isConfirmed)

  let cancelled = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: false,
    switchFailure: ListeningModeSwitchFailure(target: .immersion, failure: .cancelled)
  )
  let cancelledPresentation = ListeningModePresentation.make(
    status: cancelled, isReady: true, isRefreshing: false)
  #expect(cancelledPresentation.error?.isRetryEnabled == false)
  #expect(cancelledPresentation.error?.targetTitle == "Immersion")
  #expect(cancelledPresentation.error?.detail?.contains("cancelled") == true)
}

@Test func listeningModeReadFailureShowsUnavailableErrorWithRetry() {
  let status = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: true,
    failure: .timeout
  )
  let presentation = ListeningModePresentation.make(
    status: status, isReady: true, isRefreshing: false)
  #expect(presentation.isUnavailable)
  #expect(presentation.statusMessage == "Listening mode unavailable")
  #expect(presentation.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(presentation.refresh.isEnabled)
  #expect(presentation.error?.kind == .readFailure)
  #expect(presentation.error?.message == "Couldn't read the listening mode. Try again.")
  #expect(presentation.error?.detail == "request timed out")
  #expect(presentation.error?.targetTitle == nil)
  #expect(presentation.error?.showsRetry == true)
  #expect(presentation.error?.isRetryEnabled == true)
  #expect(presentation.error?.showsCancel == true)
  #expect(presentation.error?.retryIdentifier == "mode.retryButton")
  #expect(presentation.error?.cancelIdentifier == "mode.cancelButton")

  // Dismissed read error keeps the mode unavailable/stale with no highlight.
  let dismissed = ListeningModeStatus(
    mode: .quiet,
    lastUpdated: modeDate,
    isStale: true,
    failure: nil
  )
  let dismissedPresentation = ListeningModePresentation.make(
    status: dismissed, isReady: true, isRefreshing: false)
  #expect(dismissedPresentation.isUnavailable)
  #expect(dismissedPresentation.statusMessage == "Listening mode unavailable")
  #expect(dismissedPresentation.error == nil)
  #expect(dismissedPresentation.rows.allSatisfy { !$0.isConfirmed && !$0.isEnabled })
  #expect(dismissedPresentation.refresh.isEnabled)
}

@Test func listeningModeFailureMappingAndCopyAreTypedAndLocalized() {
  #expect(ListeningModeFailure.map(SessionError.notReady) == .notReady)
  #expect(ListeningModeFailure.map(ListeningModeFailure.modeSwitchInProgress) == .modeSwitchInProgress)
  #expect(ListeningModeFailure.map(BmapLinkError.cancelled) == .cancelled)
  #expect(ListeningModeFailure.map(BmapLinkError.notConnected) == .disconnected)
  #expect(ListeningModeFailure.map(BmapLinkError.transportClosed) == .disconnected)
  #expect(ListeningModeFailure.map(CancellationError()) == .cancelled)
  #expect(ListeningModeFailure.map(BmapDecodeError.emptyPayload(field: "listening mode")) == .malformedResponse)
  #expect(
    ListeningModeFailure.map(
      BmapLinkError.timeout(
        address: BmapRequests.currentModeAddress,
        expectation: .result,
        duration: .seconds(4)
      )
    ) == .timeout
  )
  if case .deviceError(let detail) = ListeningModeFailure.map(
    BmapLinkError.protocolError(BmapResponseError(code: .busy)))
  {
    #expect(detail.contains("Busy"))
  } else {
    Issue.record("expected deviceError mapping")
  }
  #expect(ListeningModeFailure.timeout.isRetryable)
  #expect(ListeningModeFailure.mismatchedMode(requested: 1, actual: 0).isRetryable)
  #expect(ListeningModeFailure.modeSwitchInProgress.isRetryable == false)
  #expect(ListeningModeFailure.cancelled.isRetryable == false)
  #expect(ListeningModeFailure.notReady.isRetryable == false)
  #expect(ListeningModeFailure.invalidMode(3).isRetryable == false)
  #expect(ListeningModeFailure.disconnected.isRetryable == false)

  let failures: [ListeningModeFailure] = [
    .notReady,
    .modeSwitchInProgress,
    .invalidMode(3),
    .timeout,
    .cancelled,
    .disconnected,
    .malformedResponse,
    .deviceError("12 (Busy)"),
    .unexpectedResponse("STATUS payload [02]"),
    .mismatchedMode(requested: 1, actual: 0),
    .failed("boom"),
  ]
  for failure in failures {
    let text = ListeningModePresentation.failureDescription(failure)
    #expect(!text.isEmpty)
    #expect(!text.contains("listeningMode."))
  }
  #expect(
    ListeningModePresentation.failureDescription(.mismatchedMode(requested: 1, actual: 0))
      .contains("0"))
  #expect(
    ListeningModePresentation.failureDescription(.mismatchedMode(requested: 1, actual: 0))
      .contains("1"))
}
