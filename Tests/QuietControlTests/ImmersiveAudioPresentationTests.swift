import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let presentationDate = Date(timeIntervalSince1970: 1_700_000_000)

private func freshListening(_ mode: ListeningMode) -> ListeningModeStatus {
  ListeningModeStatus(
    mode: mode,
    lastUpdated: presentationDate,
    isStale: false,
    failure: nil,
    pendingTarget: nil,
    isSwitching: false,
    switchFailure: nil
  )
}

private func freshImmersive(
  path: ImmersivePath = .spatialAudio5_15,
  writesEnabled: Bool = true,
  effectiveState: ImmersiveEffectiveState,
  failure: ImmersiveAudioFailure? = nil,
  pendingTarget: ImmersiveSpatialTarget? = nil,
  isSetting: Bool = false,
  setFailure: ImmersiveAudioSetFailure? = nil,
  isStale: Bool = false
) -> ImmersiveAudioStatus {
  ImmersiveAudioStatus(
    path: path,
    writesEnabled: writesEnabled,
    effectiveState: effectiveState,
    reading: nil,
    lastUpdated: presentationDate,
    isStale: isStale,
    failure: failure,
    pendingTarget: pendingTarget,
    isSetting: isSetting,
    setFailure: setFailure
  )
}

private func caps(_ productID: UInt16) -> DeviceCapabilities {
  DeviceCapabilityResolver.resolve(productID: productID, firmware: "1.0.0")
}

@Test func immersivePresentationVisibilityMatrixMatchesEffectiveModeAndCapabilities() {
  // Preset Immersion with Gen 1 enabled writes -> visible/enabled, confirmed Still.
  let gen1 = caps(0x4066)
  let presetStill = freshImmersive(effectiveState: .presetImmersion(.still))
  var presentation = ImmersiveAudioPresentation.make(
    status: presetStill,
    listening: freshListening(.immersion),
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.title == "Immersive Audio")
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled)
  #expect(presentation.isModifiedImmersion == false)
  #expect(presentation.confirmedSetting == .still)
  #expect(presentation.still.title == "Still")
  #expect(presentation.motion.title == "Motion")
  #expect(presentation.still.isConfirmed)
  #expect(presentation.motion.isConfirmed == false)
  #expect(presentation.still.isEnabled && presentation.motion.isEnabled)
  #expect(presentation.still.accessibilityIdentifier == "immersive.segment.still")
  #expect(presentation.motion.accessibilityIdentifier == "immersive.segment.motion")
  #expect(presentation.still.pendingIdentifier == "immersive.pending.still")
  #expect(presentation.motion.pendingIdentifier == "immersive.pending.motion")
  #expect(presentation.still.accessibilityLabel.contains("Still"))
  #expect(presentation.still.accessibilityLabel.contains("selected"))
  #expect(presentation.motion.accessibilityLabel.contains("not selected"))
  #expect(!presentation.accessibilityLabel.isEmpty)
  #expect(!presentation.accessibilityLabel.contains("immersiveAudio."))
  #expect(presentation.unavailableText == nil)
  #expect(presentation.modifiedBanner == nil)
  #expect(presentation.error == nil)
  #expect(presentation.accessibilityIdentifier == "section.immersiveAudio")

  // Preset Immersion with spatial Off: visible/enabled, no segment selected.
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(effectiveState: .presetImmersion(.off)),
    listening: freshListening(.immersion),
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled)
  #expect(presentation.still.isConfirmed == false)
  #expect(presentation.motion.isConfirmed == false)

  // Gen 2 default profile: visible but disabled with unavailable copy.
  let gen2 = caps(0x4082)
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      path: .audioModesSettings31_10,
      writesEnabled: false,
      effectiveState: .presetImmersion(.still)
    ),
    listening: freshListening(.immersion),
    capabilities: gen2,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.unavailableText == "Immersive Audio unavailable")
  #expect(presentation.unavailableIdentifier == "immersive.unavailable")
  #expect(presentation.confirmedSetting == .still)
  #expect(presentation.still.isEnabled == false && presentation.motion.isEnabled == false)

  // Unknown `.none` product: visible disabled unavailable.
  let unknownCaps = caps(0x9999)
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      path: .none,
      writesEnabled: false,
      effectiveState: .presetImmersionUnresolved,
      failure: .unsupportedPath
    ),
    listening: freshListening(.immersion),
    capabilities: unknownCaps,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.unavailableText == "Immersive Audio unavailable")

  // Non-Immersion modes hide the control completely.
  for mode: ListeningMode in [.quiet, .aware, .cinema, .custom(5), .unknown(200)] {
    presentation = ImmersiveAudioPresentation.make(
      status: freshImmersive(effectiveState: .none),
      listening: freshListening(mode),
      capabilities: gen1,
      isReady: true,
      isSwitching: false,
      isRefreshing: false
    )
    #expect(presentation.isVisible == false, "mode \(mode)")
    #expect(presentation.isEnabled == false)
    #expect(presentation.still.isEnabled == false && presentation.motion.isEnabled == false)
    #expect(presentation.error == nil)
  }

  // 0xFF resolved modified Immersion: visible/enabled + merged banner.
  let modified = freshImmersive(effectiveState: .modifiedImmersion(.still))
  presentation = ImmersiveAudioPresentation.make(
    status: modified,
    listening: freshListening(.liveModified),
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled)
  #expect(presentation.isModifiedImmersion)
  #expect(presentation.still.isConfirmed)
  #expect(presentation.modifiedBanner?.text == "Modified — Immersive (Still)")
  #expect(presentation.modifiedBanner?.accessibilityIdentifier == "immersive.modifiedBanner")

  // 0xFF resolved modified Immersion with Gen 2 gated writes: visible disabled.
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      path: .audioModesSettings31_10,
      writesEnabled: false,
      effectiveState: .modifiedImmersion(.motion)
    ),
    listening: freshListening(.liveModified),
    capabilities: gen2,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.isModifiedImmersion)
  #expect(presentation.modifiedBanner?.text == "Modified — Immersive (Motion)")
  #expect(presentation.unavailableText == "Immersive Audio unavailable")

  // Unresolved 0xFF hides the control; generic mode banner remains.
  let unresolved = freshImmersive(effectiveState: .none)
  presentation = ImmersiveAudioPresentation.make(
    status: unresolved,
    listening: freshListening(.liveModified),
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible == false)
  #expect(presentation.modifiedBanner == nil)
  let unresolvedMode = ListeningModePresentation.make(
    status: freshListening(.liveModified),
    isReady: true,
    isRefreshing: false,
    immersive: unresolved
  )
  #expect(unresolvedMode.banner?.kind == .modified)
  #expect(unresolvedMode.banner?.text == "Current mode was changed on the headphones")
  #expect(unresolvedMode.banner?.accessibilityIdentifier == "mode.banner")
  #expect(unresolvedMode.rows.allSatisfy { !$0.isConfirmed })

  // Merged 0xFF banner in ListeningModePresentation never highlights a preset.
  let mergedMode = ListeningModePresentation.make(
    status: freshListening(.liveModified),
    isReady: true,
    isRefreshing: false,
    immersive: modified
  )
  #expect(mergedMode.rows.allSatisfy { !$0.isConfirmed && !$0.isPending })
  #expect(mergedMode.banner?.kind == .modifiedImmersion)
  #expect(mergedMode.banner?.text == "Modified — Immersive (Still)")
  #expect(mergedMode.banner?.accessibilityIdentifier == "immersive.modifiedBanner")
  #expect(mergedMode.accessibilityLabel.contains("Modified — Immersive (Still)"))

  // Disconnected / stale listening mode hides the control.
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(effectiveState: .presetImmersion(.still)),
    listening: freshListening(.immersion).markedStale(failure: .notReady),
    capabilities: gen1,
    isReady: false,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible == false)
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(effectiveState: .presetImmersion(.still)),
    listening: freshListening(.immersion),
    capabilities: gen1,
    isReady: true,
    isSwitching: true,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.still.isEnabled == false)
}

@Test func immersivePresentationPendingLoadingAndErrorsUseSpecCopyAndRetryRules() {
  let gen1 = caps(0x4066)
  let listening = freshListening(.immersion)

  // Pending target shows spinner/disabled; confirmed selection stays previous.
  let pending = freshImmersive(
    effectiveState: .presetImmersion(.still),
    pendingTarget: .motion,
    isSetting: true
  )
  var presentation = ImmersiveAudioPresentation.make(
    status: pending,
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isSetting)
  #expect(presentation.isEnabled == false)
  #expect(presentation.pendingTarget == .motion)
  #expect(presentation.still.isConfirmed)
  #expect(presentation.motion.isPending)
  #expect(presentation.motion.showsPendingSpinner)
  #expect(presentation.motion.isConfirmed == false)
  #expect(presentation.still.isEnabled == false && presentation.motion.isEnabled == false)

  // Stale in-flight resolution shows loading but no unavailable copy/selection.
  presentation = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      effectiveState: .presetImmersionUnresolved,
      isStale: true
    ),
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.isVisible)
  #expect(presentation.isEnabled == false)
  #expect(presentation.showsLoading)
  #expect(presentation.unavailableText == nil)
  #expect(presentation.confirmedSetting == nil)
  #expect(presentation.still.isConfirmed == false)

  // Unconfirmed failure copy + Retry/Cancel identifiers.
  let unconfirmedStatus = freshImmersive(
    effectiveState: .presetImmersion(.still),
    setFailure: ImmersiveAudioSetFailure(
      target: .motion,
      failure: .readBackMismatch(expected: .motion, actual: .still)
    )
  )
  presentation = ImmersiveAudioPresentation.make(
    status: unconfirmedStatus,
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(presentation.still.isConfirmed)
  #expect(presentation.motion.isConfirmed == false)
  let error = presentation.error
  #expect(error?.message == "Couldn't confirm immersive audio")
  #expect(error?.targetTitle == "Motion")
  #expect(error?.detail?.contains("Motion") == true)
  #expect(error?.detail?.contains("Still") == true)
  #expect(error?.showsRetry == true)
  #expect(error?.isRetryEnabled == true)
  #expect(error?.showsCancel == true)
  #expect(error?.retryTitle == "Retry")
  #expect(error?.cancelTitle == "Cancel")
  #expect(error?.accessibilityIdentifier == "immersive.error")
  #expect(error?.retryIdentifier == "immersive.retryButton")
  #expect(error?.cancelIdentifier == "immersive.cancelButton")

  // Rejected guard/device copy.
  let rejected = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      effectiveState: .presetImmersion(.still),
      setFailure: ImmersiveAudioSetFailure(target: .still, failure: .autoCNCActive(1))
    ),
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(rejected.error?.message == "Change rejected. Try again.")
  #expect(rejected.error?.detail?.contains("Auto-CNC") == true)
  #expect(rejected.error?.isRetryEnabled == true)

  // Unavailable profile failure copy and disabled retry.
  let unavailable = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      effectiveState: .presetImmersion(.still),
      setFailure: ImmersiveAudioSetFailure(target: .still, failure: .writesDisabled)
    ),
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(unavailable.error?.message == "Immersive Audio unavailable")
  #expect(unavailable.error?.isRetryEnabled == false)
  #expect(unavailable.error?.showsRetry == true)
  #expect(unavailable.error?.showsCancel == true)

  // Non-retryable failure disables Retry; switching/refreshing also disables it.
  let busy = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      effectiveState: .presetImmersion(.still),
      setFailure: ImmersiveAudioSetFailure(target: .motion, failure: .busy)
    ),
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: false,
    isRefreshing: false
  )
  #expect(busy.error?.isRetryEnabled == false)
  let busySwitching = ImmersiveAudioPresentation.make(
    status: freshImmersive(
      effectiveState: .presetImmersion(.still),
      setFailure: ImmersiveAudioSetFailure(target: .motion, failure: .timeout)
    ),
    listening: listening,
    capabilities: gen1,
    isReady: true,
    isSwitching: true,
    isRefreshing: false
  )
  #expect(busySwitching.error?.isRetryEnabled == false)
  #expect(busySwitching.showsLoading)
}

@Test func immersiveFailureMappingCopyAndRetryabilityAreTypedAndLocalized() {
  #expect(ImmersiveAudioFailure.map(ImmersiveAudioFailure.busy) == .busy)
  #expect(ImmersiveAudioFailure.map(SessionError.notReady) == .notReady)
  #expect(ImmersiveAudioFailure.map(SessionError.timeout(operation: "x")) == .timeout)
  #expect(ImmersiveAudioFailure.map(SessionError.cancelled) == .cancelled)
  #expect(ImmersiveAudioFailure.map(SessionError.transportClosed) == .disconnected)
  #expect(ImmersiveAudioFailure.map(CancellationError()) == .cancelled)
  #expect(ImmersiveAudioFailure.map(BmapLinkError.cancelled) == .cancelled)
  #expect(ImmersiveAudioFailure.map(BmapLinkError.notConnected) == .disconnected)
  #expect(ImmersiveAudioFailure.map(BmapLinkError.transportClosed) == .disconnected)
  #expect(ImmersiveAudioFailure.map(BmapLinkError.malformedResponse("x")) == .malformedResponse)
  #expect(ImmersiveAudioFailure.map(BmapDecodeError.emptyPayload(field: "audio modes settings"))
    == .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: 0))
  #expect(
    ImmersiveAudioFailure.map(
      BmapDecodeError.unexpectedLength(field: "audio modes settings", expected: 5, actual: 3))
      == .invalidPayloadLength(field: "audio modes settings", expected: 5, actual: 3))
  #expect(
    ImmersiveAudioFailure.map(
      BmapLinkError.timeout(
        address: BmapRequests.liveSettingsAddress,
        expectation: .setGet(echo: [3, 0, 1, 2, 1]),
        duration: .seconds(4)
      )) == .timeout)
  #expect(
    ImmersiveAudioFailure.map(
      BmapLinkError.unconfirmed(
        address: BmapRequests.liveSettingsAddress,
        expectedPayload: [3, 0, 1, 2, 1],
        actualPayload: [3, 0, 0, 2, 1]
      )) == .echoMismatch(expected: [3, 0, 1, 2, 1], actual: [3, 0, 0, 2, 1]))
  if case .deviceError(let detail) = ImmersiveAudioFailure.map(
    BmapLinkError.protocolError(BmapResponseError(code: .busy)))
  {
    #expect(detail.contains("Busy"))
  } else {
    Issue.record("expected deviceError mapping")
  }
  if case .unexpectedResponse(let detail) = ImmersiveAudioFailure.map(
    BmapLinkError.unexpectedResponse(
      BmapResponse(packet: BmapPacket(block: 5, function: 15, operator: .status, payload: []))))
  {
    #expect(detail.contains("STATUS"))
  } else {
    Issue.record("expected unexpectedResponse mapping")
  }
  #expect(
    ImmersiveAudioFailure.map(SpatialGen1ValidationError.invalidPayloadLength(0))
      == .invalidPayloadLength(field: "spatial audio", expected: 1, actual: 0))
  #expect(
    ImmersiveAudioFailure.map(SpatialGen1ValidationError.unsupportedSpatialValue(7))
      == .unsupportedSpatialValue(7))
  #expect(
    ImmersiveAudioFailure.map(AudioModesSettingsWriteGuardError.notInImmersionContext)
      == .notInImmersion)
  #expect(
    ImmersiveAudioFailure.map(AudioModesSettingsWriteGuardError.autoCNCActive(1))
      == .autoCNCActive(1))
  #expect(
    ImmersiveAudioFailure.map(AudioModesSettingsWriteGuardError.unsupportedTargetSpatial(4))
      == .invalidTarget(4))
  #expect(
    ImmersiveAudioFailure.map(
      AudioModesSettingsWriteGuardError.protectedFieldChanged(
        field: "anc", original: 1, requested: 0))
      == .protectedFieldChanged(field: "anc", expected: 1, actual: 0))
  #expect(ImmersiveAudioFailure.map(BmapValidationError.invalidSpatialValue(3)) == .invalidTarget(3))

  #expect(ImmersiveAudioFailure.timeout.isRetryable)
  #expect(ImmersiveAudioFailure.echoMismatch(expected: [1], actual: [0]).isRetryable)
  #expect(ImmersiveAudioFailure.readBackMismatch(expected: .still, actual: .motion).isRetryable)
  #expect(ImmersiveAudioFailure.modeChangedUnexpectedly(expected: .immersion, actual: .liveModified).isRetryable)
  #expect(ImmersiveAudioFailure.autoCNCActive(1).isRetryable)
  #expect(ImmersiveAudioFailure.deviceError("12 (Busy)").isRetryable)
  #expect(ImmersiveAudioFailure.busy.isRetryable == false)
  #expect(ImmersiveAudioFailure.notReady.isRetryable == false)
  #expect(ImmersiveAudioFailure.disconnected.isRetryable == false)
  #expect(ImmersiveAudioFailure.cancelled.isRetryable == false)
  #expect(ImmersiveAudioFailure.unsupportedPath.isRetryable == false)
  #expect(ImmersiveAudioFailure.writesDisabled.isRetryable == false)
  #expect(ImmersiveAudioFailure.invalidTarget(0).isRetryable == false)

  // Spec message copy mapping.
  #expect(ImmersiveAudioPresentation.message(for: .autoCNCActive(1)) == "Change rejected. Try again.")
  #expect(ImmersiveAudioPresentation.message(for: .notInImmersion) == "Change rejected. Try again.")
  #expect(ImmersiveAudioPresentation.message(for: .deviceError("Busy")) == "Change rejected. Try again.")
  #expect(
    ImmersiveAudioPresentation.message(for: .echoMismatch(expected: [1], actual: [0]))
      == "Couldn't confirm immersive audio")
  #expect(
    ImmersiveAudioPresentation.message(for: .readBackMismatch(expected: .still, actual: .motion))
      == "Couldn't confirm immersive audio")
  #expect(
    ImmersiveAudioPresentation.message(
      for: .modeChangedUnexpectedly(expected: .immersion, actual: .liveModified))
      == "Couldn't confirm immersive audio")
  #expect(
    ImmersiveAudioPresentation.message(for: .unsupportedPath) == "Immersive Audio unavailable")
  #expect(
    ImmersiveAudioPresentation.message(for: .writesDisabled) == "Immersive Audio unavailable")
  #expect(ImmersiveAudioPresentation.message(for: .notReady) == "Immersive Audio unavailable")

  let failures: [ImmersiveAudioFailure] = [
    .notReady, .disconnected, .cancelled, .timeout, .busy, .unsupportedPath,
    .writesDisabled, .notInImmersion, .autoCNCActive(1), .invalidTarget(9),
    .invalidPayloadLength(field: "spatial audio", expected: 1, actual: 2),
    .unsupportedSpatialValue(9), .malformedResponse,
    .echoMismatch(expected: [1], actual: [2]),
    .readBackMismatch(expected: .still, actual: .motion),
    .protectedFieldChanged(field: "anc", expected: 1, actual: 0),
    .modeChangedUnexpectedly(expected: .immersion, actual: .liveModified),
    .deviceError("12 (Busy)"), .protocolError("bad"), .unexpectedResponse("RESULT"),
    .failed("boom"),
  ]
  for failure in failures {
    let description = ImmersiveAudioPresentation.failureDescription(failure)
    #expect(!description.isEmpty)
    #expect(!description.contains("immersiveAudio."))
    #expect(!description.contains("immersiveAudio.failure"))
  }
  #expect(ImmersiveAudioPresentation.failureDescription(.readBackMismatch(
    expected: .still, actual: .motion)).contains("Motion"))
}
