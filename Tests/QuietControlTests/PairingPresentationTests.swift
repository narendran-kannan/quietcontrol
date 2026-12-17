import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let pairingPresentationDate = Date(timeIntervalSince1970: 1_700_000_000)

private func presentationPairingStatus(
  stage: PairingStage,
  confirmedPhase: PairingPhase? = nil,
  failedOperation: PairingOperation? = nil,
  capability: PairingCapability = .supported
) -> PairingStatus {
  let failure: PairingFailure?
  if case .failed(let mapped) = stage {
    failure = mapped
  } else {
    failure = nil
  }
  return PairingStatus(
    stage: stage,
    confirmedPhase: confirmedPhase,
    lastUpdated: pairingPresentationDate,
    lastConfirmedAt: confirmedPhase == nil ? nil : pairingPresentationDate,
    pairingStartedAt: confirmedPhase == .pairing ? pairingPresentationDate : nil,
    failure: failure,
    failedOperation: failedOperation,
    connectionGeneration: 1,
    capability: capability
  )
}

private func makePairingPresentation(
  pairingStatus: PairingStatus,
  isReady: Bool = true
) -> AudioSourcesPresentation {
  AudioSourcesPresentation.make(
    status: .empty,
    isReady: isReady,
    isRefreshing: false,
    switchStatus: .empty,
    pairingStatus: pairingStatus
  )
}

@Test func pairingButtonEnabledWhenReadyIdleAndDisabledWithExplanations() {
  let idle = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .idle, confirmedPhase: .idle))
  #expect(idle.pairingButton.title == "Pair New Device")
  #expect(idle.pairingButton.systemImage == "plus.circle")
  #expect(idle.pairingButton.isEnabled)
  #expect(idle.pairingButton.showsProgress == false)
  #expect(idle.pairingButton.accessibilityIdentifier == "audioSources.pairNewDeviceButton")
  #expect(idle.pairingButton.help == "Put the headphones into pairing mode for a new device")
  #expect(idle.pairingCard == nil)
  #expect(idle.pairingError == nil)
  #expect(idle.pairingUnsupportedText == nil)
  #expect(idle.pairingUnsupportedIdentifier == nil)

  let notReady = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .idle), isReady: false)
  #expect(!notReady.pairingButton.isEnabled)
  #expect(notReady.pairingButton.disabledReason == "Connect to the headphones to pair a new device.")
  #expect(notReady.pairingButton.help == "Connect to the headphones to pair a new device.")

  let pairing = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .pairing, confirmedPhase: .pairing))
  #expect(!pairing.pairingButton.isEnabled)
  #expect(pairing.pairingButton.disabledReason == "Pairing mode is already active.")

  let starting = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .starting))
  #expect(!starting.pairingButton.isEnabled)
  #expect(starting.pairingButton.disabledReason == "A pairing request is already in progress.")

  let failed = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .failed(.rejected("InvalidState")), failedOperation: .start))
  #expect(!failed.pairingButton.isEnabled)
  #expect(failed.pairingButton.disabledReason == "Retry or dismiss the pairing error first.")
}

@Test func pairingStartingWaitingAndCancelingCardsExposeCopyButtonsAndIdentifiers() {
  let starting = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .starting))
  let startingCard = starting.pairingCard
  #expect(startingCard?.statusText == "Starting…")
  #expect(startingCard?.instructionsText == L10n.pairingInstructions)
  #expect(startingCard?.detailText == "Turning on pairing mode on the headphones.")
  #expect(startingCard?.showsSpinner == true)
  #expect(startingCard?.cancelAction?.title == "Cancel Pairing")
  #expect(startingCard?.cancelAction?.isEnabled == false)
  #expect(startingCard?.cancelAction?.help == "Pairing is starting…")
  #expect(startingCard?.accessibilityIdentifier == "pairing.card")
  #expect(startingCard?.statusIdentifier == "pairing.status")
  #expect(startingCard?.instructionsIdentifier == "pairing.instructions")
  #expect(startingCard?.detailIdentifier == "pairing.detail")
  #expect(startingCard?.spinnerIdentifier == "pairing.spinner")
  #expect(startingCard?.cancelAction?.accessibilityIdentifier == "pairing.cancelButton")
  #expect(startingCard?.accessibilityLabel == "Starting…")
  #expect(startingCard?.accessibilityValue.contains("Starting…") == true)
  #expect(starting.pairingError == nil)

  let waiting = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .pairing, confirmedPhase: .pairing))
  let waitingCard = waiting.pairingCard
  #expect(waitingCard?.statusText == "Waiting for New Device")
  #expect(waitingCard?.instructionsText?.contains("Bluetooth settings") == true)
  #expect(waitingCard?.instructionsText?.contains("Bose headphones") == true)
  #expect(waitingCard?.detailText.contains("new device") == true)
  #expect(waitingCard?.detailText.contains("not in QuietControl") == true)
  #expect(waitingCard?.detailText.contains("drop one connected device") == true)
  #expect(waitingCard?.showsSpinner == true)
  #expect(waitingCard?.cancelAction?.title == "Cancel Pairing")
  #expect(waitingCard?.cancelAction?.isEnabled == true)
  #expect(waitingCard?.cancelAction?.help == "Stop pairing mode on the headphones")
  #expect(waitingCard?.cancelAction?.accessibilityIdentifier == "pairing.cancelButton")
  #expect(waiting.sectionAccessibilityValue.contains("Waiting for New Device"))

  let canceling = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .canceling, confirmedPhase: .pairing))
  let cancelingCard = canceling.pairingCard
  #expect(cancelingCard?.statusText == "Stopping…")
  #expect(cancelingCard?.instructionsText == nil)
  #expect(cancelingCard?.instructionsIdentifier == nil)
  #expect(cancelingCard?.detailText == "Asking the headphones to leave pairing mode.")
  #expect(cancelingCard?.showsSpinner == true)
  #expect(cancelingCard?.cancelAction?.isEnabled == false)
  #expect(cancelingCard?.cancelAction?.help == "Pairing is stopping…")
}

@Test func pairingUnsupportedStateShowsActionableUnsupportedCopyAndNoError() {
  let unsupported = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .unsupported, capability: .unsupported))
  #expect(!unsupported.pairingButton.isEnabled)
  #expect(unsupported.pairingButton.disabledReason == "Pairing mode is not supported on this device.")
  #expect(unsupported.pairingUnsupportedText
    == "Pairing mode is not supported by these headphones. Pair from the other device's Bluetooth settings instead.")
  #expect(unsupported.pairingUnsupportedIdentifier == "pairing.unsupported")
  #expect(unsupported.pairingCard == nil)
  #expect(unsupported.pairingError == nil)
  #expect(unsupported.sectionAccessibilityValue.contains("not supported"))
}

@Test func pairingFailuresHaveDistinctActionableCopyAndRetryDismissRules() {
  let cases: [(PairingStatus, String, String?)] = [
    (
      presentationPairingStatus(
        stage: .failed(.unconfirmed(.startNotConfirmed(lastObserved: .idle))),
        failedOperation: .start),
      "Couldn't confirm pairing mode started",
      "didn't report"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.unconfirmed(.cancelNotConfirmed(lastObserved: .pairing))),
        confirmedPhase: .pairing,
        failedOperation: .cancel),
      "Couldn't confirm pairing mode stopped",
      "still report pairing mode active"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.rejected("10 (InvalidState)")), failedOperation: .start),
      "Pairing request was rejected",
      "refused to change pairing mode"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.timeout(.start)), failedOperation: .start),
      "Pairing request timed out",
      "didn't respond"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.timeout(.cancel)), confirmedPhase: .pairing,
        failedOperation: .cancel),
      "Cancel pairing timed out",
      "still report pairing mode active"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.timeout(.refresh)), failedOperation: .refresh),
      "Pairing status check timed out",
      "didn't respond"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.disconnected)),
      "Headphones disconnected",
      "Pairing status is unavailable"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.malformedResponse), failedOperation: .start),
      "Couldn't read pairing status",
      "unexpected pairing response"
    ),
    (
      presentationPairingStatus(
        stage: .failed(.unexpectedResponse("unknown pairing phase 2")),
        failedOperation: .start),
      "Pairing status unavailable",
      "unexpected pairing state"
    ),
  ]
  var headlines = Set<String>()
  for (status, expectedHeadline, expectedDetailFragment) in cases {
    let presentation = makePairingPresentation(pairingStatus: status)
    let error = presentation.pairingError
    #expect(error?.headline == expectedHeadline)
    #expect(error?.detail?.contains(expectedDetailFragment ?? "") == true)
    #expect(error?.retryTitle == "Retry")
    #expect(error?.dismissTitle == "Dismiss")
    #expect(error?.retryIdentifier == "pairing.retryButton")
    #expect(error?.dismissIdentifier == "pairing.dismissButton")
    #expect(error?.accessibilityIdentifier == "pairing.error")
    #expect(error?.detailIdentifier == "pairing.error.detail")
    #expect(error?.accessibilityLabel == expectedHeadline)
    #expect(error?.isDismissEnabled == true)
    #expect(error?.isRetryEnabled == status.isRetryableFailure)
    #expect(presentation.pairingCard == nil)
    #expect(presentation.sectionAccessibilityValue.contains(expectedHeadline))
    headlines.insert(expectedHeadline)
  }
  #expect(headlines.count == cases.count)

  // Retry is disabled when not ready even for an otherwise retryable failure.
  let notReady = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .failed(.timeout(.start)), failedOperation: .start),
    isReady: false)
  #expect(notReady.pairingError?.isRetryEnabled == false)
  #expect(notReady.pairingError?.isDismissEnabled == true)

  // Disconnected retry is disabled even while the session is still marked ready.
  let disconnected = makePairingPresentation(
    pairingStatus: presentationPairingStatus(stage: .failed(.disconnected)))
  #expect(disconnected.pairingError?.isRetryEnabled == false)

  // Busy/not-ready failures show specific copy without retry.
  let busy = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .failed(.busy), failedOperation: .start))
  #expect(busy.pairingError?.headline == "A pairing request is already in progress.")
  #expect(busy.pairingError?.isRetryEnabled == false)
  let notReadyFailure = makePairingPresentation(
    pairingStatus: presentationPairingStatus(
      stage: .failed(.notReady), failedOperation: .refresh))
  #expect(notReadyFailure.pairingError?.headline == "Connect to the headphones to manage pairing.")
  #expect(notReadyFailure.pairingError?.isRetryEnabled == false)
}

@Test func pairingPresentationDefaultsStayBackwardCompatible() {
  let presentation = AudioSourcesPresentation.make(
    status: .empty, isReady: true, isRefreshing: false)
  #expect(presentation.pairingButton.title == "Pair New Device")
  #expect(presentation.pairingButton.isEnabled)
  #expect(presentation.pairingCard == nil)
  #expect(presentation.pairingError == nil)
  #expect(presentation.pairingUnsupportedText == nil)
}
