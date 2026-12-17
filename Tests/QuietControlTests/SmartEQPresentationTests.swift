import BmapCore
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private func presentationTrack(
  title: String,
  artist: String? = nil,
  album: String? = nil,
  genre: String? = nil,
  trackNumber: UInt16? = 1,
  totalTracks: UInt16? = 10
) -> NowPlayingTrack {
  NowPlayingTrack(
    title: title, artist: artist, album: album, genre: genre, trackNumber: trackNumber,
    totalTracks: totalTracks)
}

private func presentationMapping(
  id: UUID = UUID(),
  label: String? = nil,
  enabled: Bool = true,
  priority: Int = 1,
  field: SmartEQMatchField = .genre,
  keyword: String = "jazz",
  preset: SmartEQPresetReference = .builtIn("vocal")
) -> SmartEQMappingRule {
  SmartEQMappingRule(
    id: id, label: label, enabled: enabled, priority: priority, field: field, keyword: keyword,
    preset: preset)
}

@Test func smartEQPresentationRendersPhasesTrackPresetReasonAndFallback() throws {
  let track = presentationTrack(
    title: "Blue Song", artist: "Synthetic Artist", genre: "Jazz")

  let off = SmartEQPresentation.make(
    status: .off,
    configuration: .default,
    isReady: false
  )
  #expect(off.title == "Smart EQ")
  #expect(off.isEnabled == false)
  #expect(off.isOff)
  #expect(off.isToggleEnabled)
  #expect(off.statusText == L10n.smartEQStatusOff)
  #expect(off.statusIdentifier == "smartEQ.status")
  #expect(off.toggleIdentifier == "smartEQ.toggle")
  #expect(off.mappingsAction.accessibilityIdentifier == "smartEQ.mappingsButton")
  #expect(off.refreshAction.accessibilityIdentifier == "smartEQ.refreshButton")
  #expect(off.fallbackPickerIdentifier == "smartEQ.fallbackPicker")
  #expect(off.accessibilityIdentifier == "section.smartEQ")
  #expect(!off.refreshAction.isEnabled)

  let unavailable = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .unavailable),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: false
  )
  #expect(unavailable.isUnavailable)
  #expect(unavailable.statusText == "Now playing unavailable")
  #expect(unavailable.statusIdentifier == "smartEQ.unavailable")
  #expect(unavailable.error == nil)

  let reading = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .readingTrack, track: track),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(reading.statusText == L10n.smartEQStatusReading)
  #expect(reading.showsProgress)
  #expect(reading.trackText == "Blue Song — Synthetic Artist")
  #expect(reading.trackAccessibilityText == "Now playing: Blue Song — Synthetic Artist")
  #expect(reading.trackIdentifier == "smartEQ.track")

  let choosing = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .choosingProfile, track: track),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(choosing.statusText == L10n.smartEQStatusChoosing)
  #expect(choosing.showsProgress)

  let match = SmartEQMatchInfo(
    ruleID: UUID(), label: "Jazz", field: .genre, keyword: "jazz")
  let applying = SmartEQPresentation.make(
    status: SmartEQStatus(
      phase: .applying,
      track: track,
      matchedPreset: .builtIn(.vocal),
      match: match
    ),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(applying.statusText == L10n.smartEQStatusApplying)
  #expect(applying.showsProgress)
  #expect(applying.matchedPresetText == "Preset: Vocal")
  #expect(applying.reasonText == "Jazz")
  #expect(applying.matchedPresetIdentifier == "smartEQ.matchedPreset")
  #expect(applying.reasonIdentifier == "smartEQ.reason")

  let tuned = SmartEQPresentation.make(
    status: SmartEQStatus(
      phase: .tuned,
      track: track,
      matchedPreset: .builtIn(.vocal),
      match: SmartEQMatchInfo(
        ruleID: UUID(), label: nil, field: .genre, keyword: "jazz")
    ),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(tuned.statusText == L10n.smartEQStatusTuned)
  #expect(!tuned.showsProgress)
  #expect(tuned.reasonText == "Genre matches “jazz”")
  #expect(tuned.refreshAction.isEnabled)

  let appMatch = SmartEQPresentation.make(
    status: SmartEQStatus(
      phase: .tuned,
      track: track,
      matchedPreset: .builtIn(.bassPlus),
      match: SmartEQMatchInfo(
        ruleID: UUID(), label: nil, field: .appBundleID, keyword: "com.apple.Music")
    ),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(appMatch.reasonText == "App is com.apple.Music")

  let noMatchConfig = SmartEQConfiguration(
    enabled: true, fallbackPreset: .builtIn("bassPlus"))
  let noMatch = SmartEQPresentation.make(
    status: SmartEQStatus(
      phase: .noMatchFallback,
      track: track,
      matchedPreset: .builtIn(.bassPlus),
      isUsingFallback: true
    ),
    configuration: noMatchConfig,
    isReady: true
  )
  #expect(noMatch.noMatchText == "No match — using Bass+")
  #expect(noMatch.statusText == "No match — using Bass+")
  #expect(noMatch.statusIdentifier == "smartEQ.noMatch")
  #expect(noMatch.matchedPresetText == nil)
  #expect(noMatch.reasonText == nil)
  #expect(noMatch.fallbackOptions.first(where: \.isSelected)?.title == "Bass+")
  #expect(noMatch.fallbackOptions.count == BuiltInEQPreset.allCases.count)

  let manualPaused = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .manualPaused, track: track),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(manualPaused.manualPausedText == "Auto paused until next track")
  #expect(manualPaused.statusText == "Auto paused until next track")
  #expect(manualPaused.statusIdentifier == "smartEQ.manualPaused")

  let rulesPaused = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .rulesPaused, track: track),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  #expect(rulesPaused.rulesPausedText == L10n.smartEQStatusRulesPaused)
  #expect(rulesPaused.statusText == L10n.smartEQStatusRulesPaused)
  #expect(rulesPaused.statusIdentifier == "smartEQ.rulesPaused")
}

@Test func smartEQPresentationTruncatesTrackVisuallyButKeepsFullAccessibility() {
  let longTitle = "A Very Long Track Title That Definitely Exceeds The Compact Panel Width"
  let longArtist = "An Equally Long Synthetic Artist Name"
  let track = presentationTrack(title: longTitle, artist: longArtist)
  let presentation = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .tuned, track: track, matchedPreset: .builtIn(.vocal)),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: true
  )
  let display = presentation.trackText ?? ""
  #expect(display.count == SmartEQPresentation.maxTrackDisplayLength)
  #expect(display.hasSuffix("…"))
  #expect(presentation.trackAccessibilityText == "Now playing: \(longTitle) — \(longArtist)")
  #expect(presentation.trackAccessibilityText?.contains(longTitle) == true)
  #expect(SmartEQPresentation.truncate("Short", maxLength: 48) == "Short")
}

@Test func smartEQPresentationErrorsMapMessagesRetryAndIdentifiers() {
  let timeout = SmartEQPresentation.makeError(
    failure: .metadata(.timeout), isReady: true)
  #expect(timeout.message == L10n.smartEQErrorMetadata)
  #expect(timeout.detail == L10n.smartEQFailureTimeout)
  #expect(timeout.isRetryEnabled)
  #expect(timeout.showsRetry && timeout.showsDismiss)
  #expect(timeout.accessibilityIdentifier == "smartEQ.error")
  #expect(timeout.retryIdentifier == "smartEQ.retryButton")
  #expect(timeout.dismissIdentifier == "smartEQ.dismissButton")

  let unsupported = SmartEQPresentation.makeError(
    failure: .metadata(.unsupported), isReady: true)
  #expect(unsupported.detail == L10n.smartEQFailureUnsupported)
  #expect(!unsupported.isRetryEnabled)

  let presetMissing = SmartEQPresentation.makeError(
    failure: .presetUnavailable, isReady: true)
  #expect(presetMissing.message == L10n.smartEQErrorPresetUnavailable)
  #expect(!presetMissing.isRetryEnabled)

  let fallbackMissing = SmartEQPresentation.makeError(
    failure: .fallbackPresetUnavailable, isReady: true)
  #expect(fallbackMissing.message == L10n.smartEQErrorFallbackUnavailable)

  let eqFailed = SmartEQPresentation.makeError(
    failure: .eq(.readBackMismatch(band: .mid, expected: 3, actual: 0)), isReady: true)
  #expect(eqFailed.message == L10n.smartEQErrorEQ)
  #expect(eqFailed.isRetryEnabled)
  #expect(eqFailed.detail?.contains("Mid") == true)

  let eqUnsupported = SmartEQPresentation.makeError(
    failure: .eq(.unsupported), isReady: true)
  #expect(eqUnsupported.message == L10n.smartEQErrorEQUnavailable)
  #expect(!eqUnsupported.isRetryEnabled)

  let notReady = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .error, error: .metadata(.timeout)),
    configuration: SmartEQConfiguration(enabled: true),
    isReady: false
  )
  #expect(notReady.error?.isRetryEnabled == false)
}

@Test func smartEQPresentationFallbackOptionsIncludeCustomPresets() throws {
  let warm = try CustomEQPreset(name: "Warm", values: [1, 2, 3])
  let configuration = SmartEQConfiguration(
    enabled: true,
    fallbackPreset: .custom(id: warm.id, name: warm.name)
  )
  let presentation = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .noMatchFallback, isUsingFallback: true),
    configuration: configuration,
    customPresets: [warm],
    isReady: true
  )
  #expect(presentation.noMatchText == "No match — using Warm")
  #expect(presentation.fallbackOptions.contains { $0.title == "Warm" && $0.isSelected })
  #expect(presentation.fallbackOptions.last?.accessibilityIdentifier
    == "smartEQ.fallback.custom.\(warm.id.uuidString)")

  // Missing custom fallback shows the unavailable label instead of guessing.
  let missing = SmartEQPresentation.make(
    status: SmartEQStatus(phase: .noMatchFallback, isUsingFallback: true),
    configuration: configuration,
    customPresets: [],
    isReady: true
  )
  #expect(missing.noMatchText == "No match — using \(L10n.smartEQMappingsUnavailablePreset)")
  #expect(missing.fallbackOptions.allSatisfy { !$0.isSelected })
}

@Test func smartEQMappingsPresentationRendersRowsEditorControlsAndErrors() throws {
  let warm = try CustomEQPreset(name: "Warm", values: [1, 2, 3])
  let idA = UUID()
  let idB = UUID()
  let configuration = SmartEQConfiguration(
    enabled: true,
    mappings: [
      presentationMapping(
        id: idA, label: "Jazz", priority: 2, field: .genre, keyword: "jazz",
        preset: .custom(id: warm.id, name: warm.name)),
      presentationMapping(
        id: idB, label: nil, priority: 1, field: .appBundleID,
        keyword: "com.apple.Music", preset: .builtIn("bassPlus")),
    ]
  )
  let presentation = SmartEQMappingsPresentation.make(
    configuration: configuration,
    customPresets: [warm],
    draft: nil,
    editorError: nil,
    storeError: "disk full"
  )
  #expect(presentation.title == L10n.smartEQMappingsTitle)
  #expect(presentation.accessibilityIdentifier == "smartEQ.mappingPanel")
  #expect(presentation.storeErrorText?.contains("disk full") == true)
  #expect(presentation.privacyNote.contains("never saved"))
  #expect(presentation.editor == nil)
  #expect(presentation.rows.count == 2)

  let first = presentation.rows[0]
  #expect(first.id == idB)
  #expect(first.priority == 1)
  #expect(first.title == L10n.smartEQMappingsRowDefaultTitle(1))
  #expect(first.detail == "App is com.apple.Music")
  #expect(first.presetTitle == "Bass+")
  #expect(first.isEnabled)
  #expect(first.enabledText == L10n.smartEQMappingsEnabled)
  #expect(first.rowIdentifier == "smartEQ.mapping.row.\(idB.uuidString)")
  #expect(first.toggleIdentifier == "smartEQ.mapping.toggle.\(idB.uuidString)")
  #expect(first.presetIdentifier == "smartEQ.mapping.preset.\(idB.uuidString)")
  #expect(!first.upAction.isEnabled)
  #expect(first.downAction.isEnabled)
  #expect(first.editAction.accessibilityIdentifier == "smartEQ.mapping.edit.\(idB.uuidString)")
  #expect(first.deleteAction.accessibilityIdentifier
    == "smartEQ.mapping.delete.\(idB.uuidString)")

  let second = presentation.rows[1]
  #expect(second.title == "Jazz")
  #expect(second.detail == "Genre contains “jazz”")
  #expect(second.presetTitle == "Warm")
  #expect(second.upAction.isEnabled)
  #expect(!second.downAction.isEnabled)
  #expect(presentation.addAction.accessibilityIdentifier == "smartEQ.mapping.addButton")
  #expect(presentation.defaultsAction.accessibilityIdentifier
    == "smartEQ.mapping.defaultsButton")
  #expect(presentation.closeAction.accessibilityIdentifier
    == "smartEQ.mapping.closeButton")

  // Editor draft with validation error and selected custom preset.
  let draft = SmartEQMappingEditorDraft(
    editingRuleID: nil,
    label: "Warm",
    field: .title,
    keyword: "warm",
    preset: .custom(id: warm.id, name: warm.name),
    enabled: true
  )
  let editing = SmartEQMappingsPresentation.make(
    configuration: configuration,
    customPresets: [warm],
    draft: draft,
    editorError: .emptyKeyword,
    storeError: nil
  )
  let editor = try #require(editing.editor)
  #expect(editor.title == "New Mapping")
  #expect(editor.editorIdentifier == "smartEQ.mapping.editor")
  #expect(editor.labelFieldIdentifier == "smartEQ.mapping.labelField")
  #expect(editor.fieldPickerIdentifier == "smartEQ.mapping.fieldPicker")
  #expect(editor.keywordFieldIdentifier == "smartEQ.mapping.keywordField")
  #expect(editor.presetPickerIdentifier == "smartEQ.mapping.presetPicker")
  #expect(editor.enabledToggleIdentifier == "smartEQ.mapping.enabledToggle")
  #expect(editor.errorText == L10n.smartEQErrorEmptyKeyword)
  #expect(editor.fieldOptions.count == SmartEQMatchField.allCases.count)
  #expect(editor.fieldOptions.first(where: { $0.field == .title })?.isSelected == true)
  #expect(editor.fieldOptions.first(where: { $0.field == .title })?.accessibilityIdentifier
    == "smartEQ.mapping.editor.field.title")
  #expect(editor.presetOptions.contains { $0.title == "Warm" && $0.isSelected })
  #expect(editor.presetOptions.first(where: { $0.title == "Warm" })?.accessibilityIdentifier
    == "smartEQ.mapping.editor.preset.\(warm.id.uuidString)")
  #expect(editor.saveAction.accessibilityIdentifier == "smartEQ.mapping.saveButton")
  #expect(editor.cancelAction.accessibilityIdentifier == "smartEQ.mapping.cancelButton")
  #expect(editing.addAction.isEnabled == false)

  let empty = SmartEQMappingsPresentation.make(
    configuration: .default,
    customPresets: [],
    draft: nil,
    editorError: nil,
    storeError: nil
  )
  #expect(empty.rows.isEmpty)
  #expect(empty.emptyText == L10n.smartEQMappingsEmpty)
  #expect(empty.emptyIdentifier == "smartEQ.mapping.empty")
  #expect(empty.editor == nil)
}

@Test func smartEQLocalizationCatalogContainsAllNewCopy() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let catalogURL = repositoryRoot.appending(
    path: "Sources/QuietControl/Resources/en.lproj/Localizable.strings")
  let contents = try String(contentsOf: catalogURL, encoding: .utf8)
  let entries = contents.split(separator: "\n").compactMap { line -> (String, String)? in
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("\""), let equals = trimmed.range(of: "\" = \"") else {
      return nil
    }
    let keyStart = trimmed.index(after: trimmed.startIndex)
    let key = String(trimmed[keyStart..<equals.lowerBound])
    let valueStart = equals.upperBound
    guard let endQuote = trimmed.range(of: "\";", options: .backwards) else { return nil }
    return (key, String(trimmed[valueStart..<endQuote.lowerBound]))
  }
  let dictionary = Dictionary(uniqueKeysWithValues: entries)
  let requiredKeys = [
    "smartEQ.title", "smartEQ.toggleTitle", "smartEQ.toggleHelp", "smartEQ.privacyNote",
    "smartEQ.statusOff", "smartEQ.statusIdle", "smartEQ.statusUnavailable",
    "smartEQ.statusReading", "smartEQ.statusChoosing", "smartEQ.statusApplying",
    "smartEQ.statusTuned", "smartEQ.statusManualPaused", "smartEQ.statusRulesPaused",
    "smartEQ.statusError", "smartEQ.noTrack", "smartEQ.matchedPresetFormat",
    "smartEQ.reasonFormat", "smartEQ.reasonAppFormat", "smartEQ.noMatchFallbackFormat",
    "smartEQ.fallbackPickerTitle", "smartEQ.fallbackPickerHelp", "smartEQ.refreshButton",
    "smartEQ.refreshHelp", "smartEQ.mappingsButton", "smartEQ.mappingsHelp",
    "smartEQ.mappingsTitle", "smartEQ.mappingsSubtitle", "smartEQ.mappingsPrivacyNote",
    "smartEQ.mappingsAccessibilityLabel", "smartEQ.mappingsCloseButton",
    "smartEQ.mappingsCloseHelp", "smartEQ.mappingsEmpty", "smartEQ.mappingsAddButton",
    "smartEQ.mappingsAddHelp", "smartEQ.mappingsDefaultsButton",
    "smartEQ.mappingsDefaultsHelp", "smartEQ.mappingsStoreErrorFormat",
    "smartEQ.mappingsRowDefaultTitleFormat", "smartEQ.mappingsEnabled",
    "smartEQ.mappingsDisabled", "smartEQ.mappingsUnavailablePreset", "smartEQ.match.app",
    "smartEQ.match.genre", "smartEQ.match.title", "smartEQ.match.artist",
    "smartEQ.mappingRuleDetailFormat", "smartEQ.mappingRuleAppDetailFormat",
    "smartEQ.mappingToggleLabelFormat", "smartEQ.mappingEditHelpFormat",
    "smartEQ.mappingDeleteHelpFormat", "smartEQ.mappingPriorityUpHelp",
    "smartEQ.mappingPriorityDownHelp", "smartEQ.mappingMoveUp", "smartEQ.mappingMoveDown",
    "smartEQ.mappingDelete", "smartEQ.mappingEdit", "smartEQ.mappingEditorTitleNew",
    "smartEQ.mappingEditorTitleEdit", "smartEQ.mappingEditorLabelLabel",
    "smartEQ.mappingEditorLabelPlaceholder", "smartEQ.mappingEditorFieldLabel",
    "smartEQ.mappingEditorKeywordLabel", "smartEQ.mappingEditorKeywordPlaceholder",
    "smartEQ.mappingEditorPresetLabel", "smartEQ.mappingEditorEnabledLabel",
    "smartEQ.mappingEditorSave", "smartEQ.mappingEditorCancel",
    "smartEQ.mappingEditorSaveHelp", "smartEQ.mappingEditorCancelHelp",
    "smartEQ.errorEmptyKeyword", "smartEQ.errorKeywordTooLong", "smartEQ.errorLabelTooLong",
    "smartEQ.errorInvalidPreset", "smartEQ.errorMetadata", "smartEQ.errorPresetUnavailable",
    "smartEQ.errorFallbackUnavailable", "smartEQ.errorEQ", "smartEQ.errorEQUnavailable",
    "smartEQ.retryButton", "smartEQ.retryHelp", "smartEQ.dismissButton",
    "smartEQ.dismissHelp", "smartEQ.accessibilityLabel", "smartEQ.sectionAccessibilityFormat",
    "smartEQ.trackAccessibilityFormat", "smartEQ.template.electronic",
    "smartEQ.template.dance", "smartEQ.template.jazz", "smartEQ.template.classical",
    "smartEQ.template.podcast", "smartEQ.template.podcastTitle", "smartEQ.template.rock",
    "smartEQ.failure.notReady", "smartEQ.failure.disconnected", "smartEQ.failure.timeout",
    "smartEQ.failure.cancelled", "smartEQ.failure.unsupported", "smartEQ.failure.unavailable",
    "smartEQ.failure.malformed",
  ]
  for key in requiredKeys {
    #expect(dictionary[key] != nil, "missing Smart EQ key \(key)")
    #expect(dictionary[key]?.isEmpty == false)
  }
  #expect(L10n.smartEQTitle == "Smart EQ")
  #expect(L10n.smartEQStatusUnavailable == "Now playing unavailable")
  #expect(L10n.smartEQStatusManualPaused == "Auto paused until next track")
  #expect(L10n.smartEQMatchedPreset("Vocal") == "Preset: Vocal")
  #expect(L10n.smartEQNoMatchFallback("Flat") == "No match — using Flat")
  #expect(L10n.smartEQMappingRuleDetail(field: "Genre", keyword: "jazz")
    == "Genre contains “jazz”")
  #expect(L10n.smartEQErrorEmptyKeyword == "Enter a keyword.")
}
