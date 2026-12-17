import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let eqPresentationDate = Date(timeIntervalSince1970: 1_700_000_000)

private func freshEQStatus(
  profile: EQProfile? = makeEQProfile(),
  isStale: Bool = false,
  isUnsupported: Bool = false,
  failure: EQFailure? = nil,
  pendingTargets: [EQBand: Int] = [:],
  pendingOperation: EQAdjustment? = nil,
  isApplying: Bool = false,
  setFailure: EQSetFailure? = nil
) -> EQStatus {
  EQStatus(
    profile: profile,
    lastUpdated: profile == nil ? nil : eqPresentationDate,
    isStale: isStale,
    isUnsupported: isUnsupported,
    failure: failure,
    pendingTargets: pendingTargets,
    pendingOperation: pendingOperation,
    isApplying: isApplying,
    setFailure: setFailure
  )
}

private func band(_ presentation: SoundPresentation, _ target: EQBand)
  -> EQBandPresentation
{
  presentation.bands.first { $0.band == target }!
}

private func preset(_ presentation: SoundPresentation, id: String) -> SoundPresetPresentation? {
  presentation.presets.first { $0.id == id }
}

// MARK: - Built-in table / clamping / formatting

@Test func builtInPresetTableMatchesSpecOrderAndValues() {
  #expect(BuiltInEQPreset.allCases == [.flat, .bassPlus, .vocal, .podcast, .bright])
  #expect(BuiltInEQPreset.allCases.map(\.id) == [
    "flat", "bassPlus", "vocal", "podcast", "bright",
  ])
  #expect(BuiltInEQPreset.allCases.map(\.values) == [
    [0, 0, 0],
    [4, 1, 2],
    [0, 3, 1],
    [-2, 3, 0],
    [0, 1, 4],
  ])
  #expect(BuiltInEQPreset.allCases.map(\.displayName) == [
    "Flat", "Bass+", "Vocal", "Podcast", "Bright",
  ])
  for builtIn in BuiltInEQPreset.allCases {
    let preset = EQPreset.builtIn(builtIn)
    #expect(preset.id == builtIn.id)
    #expect(preset.values == builtIn.values)
    #expect(preset.displayName == builtIn.displayName)
    #expect(preset.isBuiltIn)
  }
}

@Test func eqPresetClampingRespectsDeviceRangeAndDrivesActiveMatching() {
  let narrow = makeEQProfile(levels: [0, 0, 0], min: -2, max: 3)
  let targets = EQPresetLogic.clampedTargets(values: BuiltInEQPreset.bassPlus.values, profile: narrow)
  #expect(targets == [.bass: 3, .mid: 1, .treble: 2])

  let wide = makeEQProfile(levels: [0, 0, 0], min: -10, max: 10)
  #expect(EQPresetLogic.clampedTargets(values: BuiltInEQPreset.podcast.values, profile: wide)
    == [.bass: -2, .mid: 3, .treble: 0])

  let matchedNarrow = makeEQProfile(levels: [3, 1, 2], min: -2, max: 3)
  #expect(EQPresetLogic.matches(values: BuiltInEQPreset.bassPlus.values, profile: matchedNarrow))
  #expect(EQPresetLogic.activeBuiltIn(for: matchedNarrow) == .bassPlus)

  let matchedFlat = makeEQProfile(levels: [0, 0, 0], min: -2, max: 3)
  #expect(EQPresetLogic.activeBuiltIn(for: matchedFlat) == .flat)

  let custom = try! CustomEQPreset(name: "Warm", values: [2, 2, 2])
  let customProfile = makeEQProfile(levels: [2, 2, 2], min: -5, max: 5)
  #expect(EQPresetLogic.activeBuiltIn(for: customProfile) == nil)
  #expect(EQPresetLogic.activeCustom(for: customProfile, customPresets: [custom])?.id == custom.id)
  // Built-in match takes priority over an identical custom preset.
  let vocalCustom = try! CustomEQPreset(name: "My Vocal", values: [0, 3, 1])
  let vocalProfile = makeEQProfile(levels: [0, 3, 1], min: -10, max: 10)
  #expect(EQPresetLogic.activeBuiltIn(for: vocalProfile) == .vocal)
  #expect(EQPresetLogic.activeCustom(for: vocalProfile, customPresets: [vocalCustom]) == nil)
}

@Test func signedEQValueFormattingUsesPlusMinusAndZero() {
  #expect(EQValueFormatter.format(0) == "0")
  #expect(EQValueFormatter.format(4) == "+4")
  #expect(EQValueFormatter.format(10) == "+10")
  #expect(EQValueFormatter.format(-2) == "−2")
  #expect(EQValueFormatter.format(-10) == "−10")
  #expect(EQValueFormatter.range(min: -5, max: 5) == "−5…+5")
}

@Test func customEQPresetValidationRejectsInvalidNamesAndValues() {
  #expect(throws: CustomEQPresetValidationError.emptyName) {
    try CustomEQPreset(name: "   \n ", values: [0, 0, 0])
  }
  #expect(throws: CustomEQPresetValidationError.nameTooLong) {
    try CustomEQPreset(name: String(repeating: "x", count: 33), values: [0, 0, 0])
  }
  #expect(throws: CustomEQPresetValidationError.invalidValues) {
    try CustomEQPreset(name: "Bad", values: [11, 0, 0])
  }
  #expect(throws: CustomEQPresetValidationError.invalidValues) {
    try CustomEQPreset(name: "Bad", values: [0, 0])
  }
  let preset = try! CustomEQPreset(name: "  My   Preset ", values: [-10, 0, 10])
  #expect(preset.name == "My Preset")
  #expect(preset.bass == -10)
  #expect(preset.mid == 0)
  #expect(preset.treble == 10)
  #expect(CustomEQPreset.nameKey("  Flat ") == "flat")
}

// MARK: - Sound presentation

@Test func soundPresentationBandsShowRangeConfirmedSignedValueAndPendingSeparately() {
  let profile = makeEQProfile(levels: [-2, 3, -4], min: -5, max: 5)
  let status = freshEQStatus(
    profile: profile,
    pendingTargets: [.bass: 4],
    pendingOperation: .band(.bass, 4),
    isApplying: true
  )
  let presentation = SoundPresentation.make(
    status: status, customPresets: [], isReady: true, isRefreshing: false)

  #expect(presentation.title == "Sound")
  #expect(presentation.accessibilityIdentifier == "section.sound")
  #expect(presentation.bands.map(\.band) == [.bass, .mid, .treble])
  #expect(presentation.bands.map(\.title) == ["Bass", "Mid", "Treble"])
  #expect(presentation.bands.map(\.id) == ["bass", "mid", "treble"])
  let icons = presentation.bands.map(\.systemImage)
  #expect(icons.allSatisfy { !$0.isEmpty })
  #expect(Set(icons).count == 3)
  for row in presentation.bands {
    #expect(row.minimum == -5)
    #expect(row.maximum == 5)
    #expect(row.identifier == "eq.band.\(row.id)")
    #expect(row.sliderIdentifier == "eq.slider.\(row.id)")
    #expect(row.valueIdentifier == "eq.value.\(row.id)")
    #expect(row.pendingIdentifier == "eq.pending.\(row.id)")
    #expect(!row.isEnabled)
    #expect(!row.accessibilityLabel.isEmpty)
    #expect(!row.accessibilityHint.isEmpty)
    #expect(row.accessibilityHint.contains(row.title))
  }

  let bass = band(presentation, .bass)
  #expect(bass.confirmedValue == -2)
  #expect(bass.confirmedText == "−2")
  #expect(bass.pendingValue == 4)
  #expect(bass.pendingText == "Applying +4…")
  #expect(bass.accessibilityLabel.contains("Bass"))
  #expect(bass.accessibilityLabel.contains("−2"))
  #expect(bass.accessibilityLabel.contains("Applying +4…"))
  #expect(bass.accessibilityValue == "−2")

  let mid = band(presentation, .mid)
  #expect(mid.confirmedValue == 3)
  #expect(mid.confirmedText == "+3")
  #expect(mid.pendingValue == nil)
  #expect(mid.pendingText == nil)
  #expect(mid.accessibilityValue == "+3")

  let treble = band(presentation, .treble)
  #expect(treble.confirmedValue == -4)
  #expect(treble.confirmedText == "−4")

  #expect(presentation.isApplying)
  #expect(presentation.pendingOperation == .band(.bass, 4))
  #expect(!presentation.resetFlat.isEnabled)
  #expect(!presentation.savePreset.isEnabled)
  #expect(presentation.refresh.isEnabled == false)
  #expect(!presentation.accessibilityLabel.isEmpty)
  #expect(!presentation.accessibilityLabel.contains("eq."))
}

@Test func soundPresentationActivePresetOnlyFromConfirmedFreshProfile() {
  let narrow = makeEQProfile(levels: [3, 1, 2], min: -2, max: 3)
  let custom = try! CustomEQPreset(name: "My Vocal", values: [0, 3, 1])
  let builtIn = SoundPresentation.make(
    status: freshEQStatus(profile: narrow),
    customPresets: [custom],
    isReady: true,
    isRefreshing: false
  )
  // Narrow range clamps Bass+ (4,1,2) to (3,1,2) and highlights it.
  #expect(preset(builtIn, id: "bassPlus")?.isActive == true)
  #expect(preset(builtIn, id: "flat")?.isActive == false)
  #expect(preset(builtIn, id: "bassPlus")?.isEnabled == true)
  #expect(preset(builtIn, id: "bassPlus")?.accessibilityIdentifier == "eq.preset.bassPlus")
  #expect(preset(builtIn, id: "bassPlus")?.activeIdentifier == "eq.preset.active.bassPlus")
  #expect(preset(builtIn, id: "bassPlus")?.deleteIdentifier == nil)
  #expect(preset(builtIn, id: "bassPlus")?.accessibilityLabel.contains("selected") == true)
  #expect(preset(builtIn, id: custom.id.uuidString)?.isCustom == true)
  #expect(preset(builtIn, id: custom.id.uuidString)?.isEnabled == true)
  #expect(preset(builtIn, id: custom.id.uuidString)?.deleteIdentifier
    == "eq.preset.delete.\(custom.id.uuidString)")
  #expect(preset(builtIn, id: custom.id.uuidString)?.accessibilityIdentifier
    == "eq.preset.\(custom.id.uuidString)")
  #expect(builtIn.presets.map(\.id).prefix(5) == [
    "flat", "bassPlus", "vocal", "podcast", "bright",
  ])

  // Custom values match only when no built-in matches.
  let customProfile = makeEQProfile(levels: [2, 2, 2], min: -5, max: 5)
  let warm = try! CustomEQPreset(name: "Warm", values: [2, 2, 2])
  let customActive = SoundPresentation.make(
    status: freshEQStatus(profile: customProfile),
    customPresets: [warm],
    isReady: true,
    isRefreshing: false
  )
  #expect(customActive.presets.filter(\.isActive).map(\.id) == [warm.id.uuidString])

  // A pending target never becomes the active preset.
  let pendingStatus = freshEQStatus(
    profile: narrow,
    pendingTargets: [.bass: 0, .mid: 3, .treble: 1],
    pendingOperation: .preset(.builtIn(.vocal)),
    isApplying: true
  )
  let pending = SoundPresentation.make(
    status: pendingStatus, customPresets: [custom], isReady: true, isRefreshing: false)
  #expect(preset(pending, id: "bassPlus")?.isActive == true)
  #expect(preset(pending, id: "vocal")?.isActive == false)
  #expect(preset(pending, id: "vocal")?.isEnabled == false)
  #expect(pending.presets.allSatisfy { !$0.isEnabled })
  #expect(pending.resetFlat.isEnabled == false)
  #expect(pending.savePreset.isEnabled == false)

  // Stale/unavailable statuses show no active preset and disable everything.
  let stale = SoundPresentation.make(
    status: freshEQStatus(profile: narrow, isStale: true),
    customPresets: [custom],
    isReady: true,
    isRefreshing: false
  )
  #expect(stale.presets.allSatisfy { !$0.isActive && !$0.isEnabled })
  #expect(stale.bands.allSatisfy { !$0.isEnabled })
}

@Test func soundPresentationLoadingUnavailableUnsupportedAndNotReadyStates() {
  // Loading placeholder while first profile is being read.
  let loading = SoundPresentation.make(
    status: freshEQStatus(profile: nil, isStale: true),
    customPresets: [],
    isReady: true,
    isRefreshing: true
  )
  #expect(loading.showsLoading)
  #expect(loading.statusText == "Reading equalizer…")
  #expect(loading.statusIdentifier == "eq.loading")
  #expect(loading.loadingIdentifier == "eq.loading")
  #expect(loading.unavailableIdentifier == "eq.unavailable")
  #expect(loading.error == nil)
  #expect(loading.bands.allSatisfy { $0.confirmedText == "—" && !$0.isEnabled })
  #expect(loading.refresh.showsProgress)
  #expect(loading.refresh.isEnabled == false)

  // Not ready (idle/disconnected).
  let notReady = SoundPresentation.make(
    status: freshEQStatus(profile: nil, isStale: true),
    customPresets: [],
    isReady: false,
    isRefreshing: false
  )
  #expect(notReady.isUnavailable)
  #expect(notReady.statusText == "Connect to your headphones to change the equalizer.")
  #expect(notReady.statusIdentifier == "eq.unavailable")
  #expect(notReady.refresh.isEnabled == false)
  #expect(notReady.resetFlat.isEnabled == false)
  #expect(notReady.savePreset.isEnabled == false)

  // Unsupported device error 4/5 path.
  let unsupported = SoundPresentation.make(
    status: EQStatus.unsupported(),
    customPresets: [try! CustomEQPreset(name: "Mine", values: [1, 1, 1])],
    isReady: true,
    isRefreshing: false
  )
  #expect(unsupported.isUnsupported)
  #expect(unsupported.isUnavailable)
  #expect(unsupported.statusText == "Equalizer unavailable")
  #expect(unsupported.statusIdentifier == "eq.unavailable")
  #expect(unsupported.error == nil)
  #expect(unsupported.bands.allSatisfy { !$0.isEnabled })
  #expect(unsupported.presets.allSatisfy { !$0.isEnabled && !$0.isActive })
  #expect(unsupported.resetFlat.isEnabled == false)
  #expect(unsupported.savePreset.isEnabled == false)
  // The read-only refresh action remains available while ready.
  #expect(unsupported.refresh.isEnabled)
  #expect(unsupported.bands.allSatisfy { $0.confirmedText == "—" })

  // Failed read keeps the last confirmed profile but disables editing and
  // shows the inline read-error row with Retry/Cancel.
  let readFailure = SoundPresentation.make(
    status: freshEQStatus(profile: makeEQProfile(), isStale: true, failure: .timeout),
    customPresets: [],
    isReady: true,
    isRefreshing: false
  )
  #expect(readFailure.isUnavailable)
  #expect(readFailure.statusText == "Equalizer unavailable")
  #expect(readFailure.bands.allSatisfy { !$0.isEnabled })
  #expect(band(readFailure, .bass).confirmedText == "0")
  #expect(readFailure.error?.message == "Couldn't read the equalizer. Try again.")
  #expect(readFailure.error?.detail == L10n.eqFailureTimeout)
  #expect(readFailure.error?.showsRetry == true)
  #expect(readFailure.error?.isRetryEnabled == true)
  #expect(readFailure.error?.showsCancel == true)
  #expect(readFailure.error?.accessibilityIdentifier == "eq.error")
  #expect(readFailure.error?.retryIdentifier == "eq.retryButton")
  #expect(readFailure.error?.cancelIdentifier == "eq.cancelButton")

  // Non-retryable read failure disables Retry.
  let notReadyFailure = SoundPresentation.make(
    status: freshEQStatus(profile: makeEQProfile(), isStale: true, failure: .notReady),
    customPresets: [],
    isReady: true,
    isRefreshing: false
  )
  #expect(notReadyFailure.error?.isRetryEnabled == false)
}

@Test func soundPresentationErrorMessagesMapRejectedUnconfirmedAndPartialFailures() {
  let profile = makeEQProfile(levels: [0, 0, 0])
  func errorMessage(operation: EQAdjustment, failure: EQFailure) -> String? {
    SoundPresentation.make(
      status: freshEQStatus(
        profile: profile,
        setFailure: EQSetFailure(operation: operation, failure: failure)),
      customPresets: [],
      isReady: true,
      isRefreshing: false
    ).error?.message
  }

  #expect(errorMessage(operation: .band(.bass, 5), failure: .echoMismatch(
    expected: [0x05, 0x00], actual: [0x00, 0x00])) == "Couldn't confirm the EQ change. Try again.")
  #expect(errorMessage(operation: .band(.bass, 5), failure: .deviceError("InvalidData"))
    == "EQ change rejected. Try again.")
  #expect(errorMessage(operation: .band(.bass, 5), failure: .outOfRange(
    band: .bass, value: 12, min: -10, max: 10)) == "EQ change rejected. Try again.")
  #expect(errorMessage(operation: .preset(.builtIn(.vocal)),
    failure: .partialApply(failedBand: .mid, applied: [.bass: 0], failure: .timeout))
    == "Couldn't confirm the EQ change. Try again.")
  #expect(errorMessage(operation: .preset(.builtIn(.vocal)),
    failure: .partialApply(failedBand: .mid, applied: [.bass: 0], failure: .deviceError("InvalidData")))
    == "EQ change rejected. Try again.")
  #expect(errorMessage(operation: .resetFlat, failure: .timeout)
    == "Couldn't confirm the EQ change. Try again.")

  let bandFailure = SoundPresentation.make(
    status: freshEQStatus(
      profile: profile,
      setFailure: EQSetFailure(
        operation: .band(.bass, 5),
        failure: .echoMismatch(expected: [0x05, 0x00], actual: [0x00, 0x00]))),
    customPresets: [],
    isReady: true,
    isRefreshing: false
  )
  #expect(bandFailure.error?.detail?.contains("Bass +5") == true)
  #expect(bandFailure.error?.targetTitle == "Bass +5")
  #expect(bandFailure.error?.isRetryEnabled == true)
  #expect(bandFailure.bands.allSatisfy { $0.isEnabled })

  let busyFailure = SoundPresentation.make(
    status: freshEQStatus(
      profile: profile,
      setFailure: EQSetFailure(operation: .band(.mid, -2), failure: .busy)),
    customPresets: [],
    isReady: true,
    isRefreshing: false
  )
  #expect(busyFailure.error?.isRetryEnabled == false)
  #expect(busyFailure.error?.detail?.contains("Mid −2") == true)

  // Failure descriptions are localized and never empty for every case.
  let failures: [EQFailure] = [
    .notReady, .disconnected, .cancelled, .timeout, .busy, .unsupported,
    .invalidValue(99), .invalidBand(4),
    .outOfRange(band: .treble, value: 8, min: -5, max: 5),
    .malformedResponse, .deviceError("InvalidData"), .protocolError("bad"),
    .unexpectedResponse("err"), .echoMismatch(expected: [0x01, 0x00], actual: [0x00, 0x00]),
    .readBackMismatch(band: .bass, expected: 4, actual: 0),
    .siblingBandChanged(band: .mid, expected: 0, actual: 2),
    .partialApply(failedBand: .mid, applied: [.bass: 1], failure: .timeout),
    .failed("nope"),
  ]
  for failure in failures {
    let description = SoundPresentation.failureDescription(failure)
    #expect(!description.isEmpty)
    #expect(!description.contains("eq.failure."), "unlocalized \(failure)")
  }
  #expect(SoundPresentation.failureDescription(.outOfRange(
    band: .bass, value: 8, min: -5, max: 5)).contains("−5…+5"))
  #expect(SoundPresentation.failureDescription(.readBackMismatch(
    band: .bass, expected: 4, actual: 0)).contains("+4"))
  #expect(SoundPresentation.failureDescription(.partialApply(
    failedBand: .mid, applied: [:], failure: .timeout)).contains("Mid"))
}

@Test func soundPresentationActionMetadataAndCustomPresetErrorMessages() {
  let ready = SoundPresentation.make(
    status: freshEQStatus(),
    customPresets: [try! CustomEQPreset(name: "Mine", values: [1, 2, 3])],
    isReady: true,
    isRefreshing: false
  )
  #expect(ready.refresh.title == "Refresh")
  #expect(ready.refresh.help == "Refresh equalizer values")
  #expect(ready.refresh.accessibilityIdentifier == "eq.refreshButton")
  #expect(ready.refresh.isEnabled)
  #expect(ready.resetFlat.title == "Reset Flat")
  #expect(ready.resetFlat.accessibilityIdentifier == "eq.resetFlatButton")
  #expect(ready.resetFlat.isEnabled)
  #expect(ready.savePreset.title == "Save Preset…")
  #expect(ready.savePreset.accessibilityIdentifier == "eq.savePresetButton")
  #expect(ready.savePreset.isEnabled)
  #expect(ready.error == nil)

  #expect(SoundPresentation.presetErrorMessage(.emptyName)
    == "Enter a preset name.")
  #expect(SoundPresentation.presetErrorMessage(.nameTooLong)
    == "Preset names can be up to 32 characters.")
  #expect(SoundPresentation.presetErrorMessage(.invalidValues).contains("−10"))
  #expect(SoundPresentation.presetErrorMessage(.duplicateName)
    == "A preset with that name already exists.")
  #expect(SoundPresentation.presetErrorMessage(.storageFailed("disk full"))
    == "Couldn't save the custom preset.")
  #expect(SoundPresentation.presetErrorMessage(.unavailable) == "Equalizer unavailable")
}

// MARK: - File store unit behavior

@Test func fileCustomPresetStoreRoundTripsAndRecoversFromPartialOrCorruptFiles() throws {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-eq-store-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let fileURL = directory.appendingPathComponent("custom-eq-presets.json")
  let store = FileCustomEQPresetStore(fileURL: fileURL)

  // Missing file -> empty with no error.
  let missing = store.load()
  #expect(missing.presets.isEmpty)
  #expect(missing.error == nil)
  #expect(missing.droppedEntryCount == 0)

  let first = try CustomEQPreset(name: "First", values: [-2, 0, 4])
  let second = try CustomEQPreset(name: "Second", values: [1, 2, 3])
  try store.save([first, second])
  #expect(FileManager.default.fileExists(atPath: fileURL.path))
  let reloaded = FileCustomEQPresetStore(fileURL: fileURL).load()
  #expect(reloaded.presets == [first, second])
  #expect(reloaded.error == nil)
  #expect(reloaded.droppedEntryCount == 0)

  // Partially invalid JSON array: keep valid, drop malformed/duplicate names.
  let validID = UUID()
  let duplicateID = UUID()
  let raw = """
    [
      {"id":"\(validID.uuidString)","name":"Valid","values":[1,2,3]},
      {"id":"not-a-uuid","name":"BadID","values":[0,0,0]},
      {"id":"\(UUID().uuidString)","name":"BadValues","values":[1,2]},
      {"id":"\(UUID().uuidString)","name":"BadRange","values":[20,0,0]},
      {"id":"\(duplicateID.uuidString)","name":" valid ","values":[0,0,0]},
      {"id":"\(UUID().uuidString)","name":"BoolValue","values":[true,0,0]},
      42
    ]
    """
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  try Data(raw.utf8).write(to: fileURL)
  let partial = store.load()
  #expect(partial.presets.count == 1)
  #expect(partial.presets.first?.id == validID)
  #expect(partial.presets.first?.name == "Valid")
  #expect(partial.droppedEntryCount == 6)
  #expect(partial.error != nil)

  // Corrupt JSON -> empty + recorded error.
  try Data("{broken".utf8).write(to: fileURL)
  let corrupt = store.load()
  #expect(corrupt.presets.isEmpty)
  #expect(corrupt.error != nil)
  #expect(corrupt.droppedEntryCount == 0)

  // Wrong top-level type -> recorded error.
  try Data("{\"not\":\"an array\"}".utf8).write(to: fileURL)
  let wrongType = store.load()
  #expect(wrongType.presets.isEmpty)
  #expect(wrongType.error != nil)
}
