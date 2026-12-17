import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private let presentationDate = Date(timeIntervalSince1970: 1_700_000_000)

private func rule(
  id: UUID = UUID(),
  name: String,
  priority: Int,
  enabled: Bool = true,
  triggers: [ContextTrigger] = [.microphoneInUse],
  actions: RuleActions = RuleActions(listeningMode: .aware),
  restoreOnEnd: Bool = true
) -> ContextRule {
  ContextRule(
    id: id,
    name: name,
    enabled: enabled,
    priority: priority,
    triggers: triggers,
    actions: actions,
    restoreOnEnd: restoreOnEnd
  )
}

@Test func rulesPresentationListsRowsTemplatesStatusesAndIdentifiers() throws {
  let firstID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
  let secondID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
  let custom = try CustomEQPreset(name: "Voice", values: [0, 2, 1])
  let rules = [
    rule(
      id: firstID,
      name: "Meeting",
      priority: 1,
      triggers: [.microphoneInUse],
      actions: RuleActions(listeningMode: .aware)
    ),
    rule(
      id: secondID,
      name: "Music",
      priority: 2,
      triggers: [.frontmostApp(bundleIDs: ["com.apple.Music"], names: ["Music"])],
      actions: RuleActions(
        listeningMode: .immersion,
        immersive: .motion,
        eqPreset: .custom(custom.id)),
      restoreOnEnd: false
    ),
  ]
  let presentation = RulesPresentation.make(
    rules: rules,
    statuses: [firstID: .active, secondID: .failed(.notReady)],
    activity: [],
    customPresets: [custom],
    draft: nil,
    editorError: nil,
    runningApps: [],
    focusSupported: false,
    storeError: "Ignored 1 invalid rule entry",
    timeFormatter: { _ in "12:00:00" }
  )

  #expect(presentation.title == L10n.rulesTitle)
  #expect(presentation.accessibilityIdentifier == "rules.panel")
  #expect(presentation.addAction.accessibilityIdentifier == "rules.addButton")
  #expect(presentation.templates.map(\.template) == RuleTemplate.allCases)
  #expect(presentation.templates.map(\.identifier) == [
    "rules.template.meeting",
    "rules.template.music",
    "rules.template.podcasts",
    "rules.template.connect",
  ])
  #expect(presentation.rows.count == 2)
  let first = presentation.rows[0]
  #expect(first.rowIdentifier == "rules.row.\(firstID.uuidString)")
  #expect(first.toggleIdentifier == "rules.toggle.\(firstID.uuidString)")
  #expect(first.statusIdentifier == "rules.status.\(firstID.uuidString)")
  #expect(first.editAction.accessibilityIdentifier == "rules.edit.\(firstID.uuidString)")
  #expect(first.testAction.accessibilityIdentifier == "rules.testButton.\(firstID.uuidString)")
  #expect(first.deleteAction.accessibilityIdentifier == "rules.delete.\(firstID.uuidString)")
  #expect(first.priorityUpAction.accessibilityIdentifier == "rules.priorityUp.\(firstID.uuidString)")
  #expect(
    first.priorityDownAction.accessibilityIdentifier == "rules.priorityDown.\(firstID.uuidString)")
  #expect(first.priorityUpAction.isEnabled == false)
  #expect(first.priorityDownAction.isEnabled == true)
  #expect(first.status == .active)
  #expect(first.statusText == L10n.ruleStatusActive)
  #expect(first.triggerText == L10n.ruleTriggerMicrophone)
  #expect(first.actionsText.contains(L10n.listeningModeAwareTitle))

  let second = presentation.rows[1]
  #expect(second.priorityUpAction.isEnabled == true)
  #expect(second.priorityDownAction.isEnabled == false)
  #expect(second.status == .failed(.notReady))
  #expect(second.statusText.contains(L10n.ruleReasonNotReady))
  #expect(second.triggerText.contains("Music"))
  #expect(second.actionsText.contains(L10n.immersiveMotion))
  #expect(second.actionsText.contains("Voice"))

  #expect(presentation.focusNote == L10n.rulesFocusUnavailableNote)
  #expect(presentation.storeErrorText?.contains("Ignored 1 invalid rule entry") == true)
  #expect(presentation.emptyText == L10n.rulesEmpty)
  #expect(presentation.editor == nil)
  #expect(presentation.activityLogIdentifier == "rules.activityLog")
  #expect(presentation.clearActivityAction.accessibilityIdentifier == "rules.clearActivityButton")
  #expect(presentation.clearActivityAction.isEnabled == false)
}

@Test func rulesPresentationStatusCopyCoversEveryStateAndReason() {
  let id = UUID()
  let rule = rule(id: id, name: "Test Rule", priority: 1)
  func make(status: RuleExecutionStatus) -> RulesPresentation {
    RulesPresentation.make(
      rules: [rule],
      statuses: [id: status],
      activity: [],
      customPresets: [],
      draft: nil,
      editorError: nil,
      runningApps: [],
      focusSupported: true,
      storeError: nil
    )
  }
  #expect(make(status: .inactive).rows[0].statusText == L10n.ruleStatusInactive)
  #expect(make(status: .active).rows[0].statusText == L10n.ruleStatusActive)
  #expect(make(status: .applying).rows[0].statusText == L10n.ruleStatusApplying)
  let failures: [(RuleFailureReason, String)] = [
    (.notReady, L10n.ruleReasonNotReady),
    (.busy, L10n.ruleReasonBusy),
    (.unsupported, L10n.ruleReasonUnsupported),
    (.rejected, L10n.ruleReasonRejected),
    (.timeout, L10n.ruleReasonTimeout),
    (.disconnected, L10n.ruleReasonDisconnected),
    (.invalidRule, L10n.ruleReasonInvalidRule),
    (.unknownPreset, L10n.ruleReasonUnknownPreset),
    (.notInImmersion, L10n.ruleReasonNotInImmersion),
    (.failed, L10n.ruleReasonFailed),
  ]
  for (reason, expected) in failures {
    let row = make(status: .failed(reason)).rows[0]
    #expect(row.statusText.contains(expected))
    #expect(row.statusSystemImage == "exclamationmark.triangle.fill")
  }
  #expect(RulesPresentation.triggerSummary([.focus], focusSupported: true) == L10n.ruleTriggerFocus)
  #expect(
    RulesPresentation.triggerSummary([.focus], focusSupported: false)
      == L10n.ruleTriggerFocusGated)
  #expect(RulesPresentation.triggerSummary([.headphonesConnected], focusSupported: true)
    == L10n.ruleTriggerHeadphones)
  #expect(RulesPresentation.triggerSummary([.boseAudioOutput], focusSupported: true)
    == L10n.ruleTriggerBoseOutput)
  #expect(RulesPresentation.modeTitle(.unknown("future")) == L10n.ruleUnknownValue)
  #expect(RulesPresentation.eqPresetTitle(.builtIn("missing"), customPresets: [])
    == L10n.ruleUnknownValue)
  #expect(RulesPresentation.eqPresetTitle(.custom(UUID()), customPresets: [])
    == L10n.ruleMissingPreset)
}

@Test func rulesPresentationFormatsActivityAndKeepsRedaction() throws {
  let custom = try CustomEQPreset(name: "Warm", values: [1, 1, 1])
  let actions = RuleActions(
    listeningMode: .aware, immersive: nil, eqPreset: .custom(custom.id))
  let events: [RuleActivityEvent] = [
    .microphoneInUse(true),
    .microphoneInUse(false),
    .frontmostAppChanged(bundleID: "com.example.secret"),
    .frontmostAppChanged(bundleID: nil),
    .headphonesConnected(true),
    .headphonesConnected(false),
    .boseAudioOutput(true),
    .boseAudioOutput(false),
    .focusChanged(.active),
    .focusChanged(.inactive),
    .ruleApplied(ruleName: "Meeting", actions: actions),
    .ruleRestored(ruleName: "Meeting", field: .mode),
    .ruleRestoreFailed(ruleName: "Meeting", field: .eq, reason: .notReady),
    .ruleFailed(ruleName: "Meeting", reason: .rejected),
    .ruleSkipped(ruleName: "Meeting", reason: .alreadySatisfied),
    .ruleSkipped(ruleName: "Meeting", reason: .manualOverride),
    .ruleSkipped(ruleName: "Meeting", reason: .disabledTriggerUnsupported),
    .manualOverride(field: .mode),
    .dryRun(ruleName: "Meeting", matched: false, actions: actions, ready: true),
    .dryRun(ruleName: "Meeting", matched: true, actions: actions, ready: true),
    .dryRun(ruleName: "Meeting", matched: true, actions: actions, ready: false),
  ]
  let entries = events.enumerated().map { index, event in
    RuleActivityEntry(
      timestamp: presentationDate.addingTimeInterval(Double(index)),
      event: event,
      outcome: .info
    )
  }
  let presentation = RulesPresentation.make(
    rules: [],
    statuses: [:],
    activity: entries,
    customPresets: [custom],
    draft: nil,
    editorError: nil,
    runningApps: [],
    focusSupported: true,
    storeError: nil,
    timeFormatter: { _ in "12:00:00" }
  )
  #expect(presentation.activityRows.count == events.count)
  // Newest entry first.
  #expect(presentation.activityRows.first?.identifier == "rules.activity.\(entries.last!.id.uuidString)")
  #expect(presentation.activityRows.allSatisfy { $0.timestampText == "12:00:00" })
  let messages = presentation.activityRows.map(\.message)
  #expect(messages.contains { $0.contains("com.example.secret") })
  #expect(messages.contains { $0.contains(L10n.ruleReasonNotReady) })
  #expect(messages.contains { $0.contains(L10n.ruleReasonRejected) })
  #expect(messages.contains { $0.contains(L10n.ruleSkipManualOverride) })
  #expect(messages.contains { $0.contains("Aware") && $0.contains("Warm") })
  #expect(messages.allSatisfy { !$0.isEmpty })
  #expect(presentation.clearActivityAction.isEnabled)
}

@Test func rulesPresentationEditorCoversDraftOptionsValidationAndFocusGating() throws {
  let custom = try CustomEQPreset(name: "Speech", values: [0, 4, 0])
  let apps = [
    RunningAppOption(bundleID: "com.apple.Music", name: "Music"),
    RunningAppOption(bundleID: "com.example.notes", name: "Notes"),
  ]
  var draft = RuleEditorDraft()
  draft.editingRuleID = UUID()
  draft.name = "Notes Rule"
  draft.enabled = true
  draft.triggerKind = .frontmostApp
  draft.appBundleID = "com.example.notes"
  draft.appName = "Notes"
  draft.listeningMode = .immersion
  draft.immersive = .still
  draft.eqPreset = .custom(custom.id)
  draft.restoreOnEnd = false

  let presentation = RulesPresentation.make(
    rules: [],
    statuses: [:],
    activity: [],
    customPresets: [custom],
    draft: draft,
    editorError: .appTriggerNeedsIdentifier,
    runningApps: apps,
    focusSupported: false,
    storeError: nil
  )
  let editor = try #require(presentation.editor)
  #expect(editor.isEditing)
  #expect(editor.title == L10n.ruleEditorEditTitle)
  #expect(editor.nameFieldIdentifier == "rules.editor.nameField")
  #expect(editor.triggerPickerIdentifier == "rules.editor.triggerPicker")
  #expect(editor.bundleIDFieldIdentifier == "rules.editor.bundleIDField")
  #expect(editor.appNameFieldIdentifier == "rules.editor.appNameField")
  #expect(editor.pickRunningAppIdentifier == "rules.editor.pickRunningApp")
  #expect(editor.modePickerIdentifier == "rules.editor.modePicker")
  #expect(editor.immersivePickerIdentifier == "rules.editor.immersivePicker")
  #expect(editor.eqPickerIdentifier == "rules.editor.eqPicker")
  #expect(editor.restoreToggleIdentifier == "rules.editor.restoreToggle")
  #expect(editor.enabledToggleIdentifier == "rules.editor.enabledToggle")
  #expect(editor.errorIdentifier == "rules.editor.error")
  #expect(editor.saveAction.accessibilityIdentifier == "rules.editor.saveButton")
  #expect(editor.cancelAction.accessibilityIdentifier == "rules.editor.cancelButton")
  #expect(editor.testAction.accessibilityIdentifier == "rules.testButton")
  #expect(editor.name == "Notes Rule")
  #expect(editor.showsAppFields)
  #expect(editor.runningApps == apps)
  #expect(editor.showsImmersivePicker)
  #expect(editor.listeningMode == .immersion)
  #expect(editor.immersive == .still)
  #expect(editor.eqPreset == .custom(custom.id))
  #expect(editor.restoreOnEnd == false)
  #expect(editor.errorText == L10n.ruleErrorAppNeedsIdentifier)
  #expect(editor.focusNote == L10n.rulesFocusUnavailableNote)

  let triggerOptions = Dictionary(uniqueKeysWithValues: editor.triggerOptions.map { ($0.kind, $0) })
  #expect(triggerOptions[.focus]?.isSupported == false)
  #expect(triggerOptions[.focus]?.disabledReason == L10n.rulesFocusUnavailableNote)
  #expect(triggerOptions[.frontmostApp]?.isSelected == true)
  #expect(triggerOptions[.focus]?.identifier == "rules.editor.trigger.focus")
  #expect(editor.modeOptions.first(where: \.isSelected)?.id == "immersion")
  #expect(editor.immersiveOptions.first(where: \.isSelected)?.id == "still")
  #expect(editor.eqOptions.contains { $0.id == "custom.\(custom.id.uuidString)" && $0.isSelected })
  #expect(editor.eqOptions.map(\.id).contains("builtin.bassPlus"))

  // New custom draft defaults to mic trigger, Quiet action, restore on.
  var newDraft = RuleEditorDraft()
  newDraft.listeningMode = .quiet
  let newPresentation = RulesPresentation.make(
    rules: [],
    statuses: [:],
    activity: [],
    customPresets: [],
    draft: newDraft,
    editorError: nil,
    runningApps: [],
    focusSupported: true,
    storeError: nil
  )
  let newEditor = try #require(newPresentation.editor)
  #expect(newEditor.title == L10n.ruleEditorNewTitle)
  #expect(newEditor.isEditing == false)
  #expect(newEditor.showsAppFields == false)
  #expect(newEditor.showsImmersivePicker == false)
  #expect(newEditor.focusNote == nil)
  #expect(newEditor.triggerOptions.first(where: { $0.kind == .focus })?.isSupported == true)
  #expect(RulesPresentation.errorText(.emptyName) == L10n.ruleErrorEmptyName)
  #expect(RulesPresentation.errorText(.customPresetNotFound) == L10n.ruleErrorMissingPreset)
}

@Test func rulesLocalizedKeysExistInCatalogAndResolve() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let catalogURL = repositoryRoot
    .appending(path: "Sources/QuietControl/Resources/en.lproj/Localizable.strings")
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
    let value = String(trimmed[valueStart..<endQuote.lowerBound])
    return (key, value)
  }
  let dictionary = Dictionary(uniqueKeysWithValues: entries)
  let requiredKeys = [
    "rules.button", "rules.buttonHelp", "rules.buttonAccessibilityLabel", "rules.title",
    "rules.accessibilityLabel", "rules.closeButton", "rules.closeHelp", "rules.addButton",
    "rules.addHelp", "rules.templatesTitle", "rules.listTitle", "rules.empty",
    "rules.activityTitle", "rules.activityEmpty", "rules.clearActivityButton",
    "rules.clearActivityHelp", "rules.focusUnavailableNote", "rules.addTemplateButton",
    "rules.editButton", "rules.testButton", "rules.deleteButton", "rules.priorityUpButton",
    "rules.priorityDownButton", "rules.priorityUpHelp", "rules.priorityDownHelp",
    "rules.status.inactive", "rules.status.active", "rules.status.applying",
    "rules.status.failedFormat", "rules.reason.notReady", "rules.reason.busy",
    "rules.reason.unsupported", "rules.reason.rejected", "rules.reason.timeout",
    "rules.reason.disconnected", "rules.reason.invalidRule", "rules.reason.unknownPreset",
    "rules.reason.notInImmersion", "rules.reason.failed", "rules.field.mode",
    "rules.field.immersive", "rules.field.eq", "rules.action.none", "rules.unknownValue",
    "rules.missingPreset", "rules.trigger.none", "rules.trigger.microphone",
    "rules.trigger.appPickerTitle", "rules.trigger.appFormat", "rules.trigger.appEmpty",
    "rules.trigger.headphones", "rules.trigger.boseOutput", "rules.trigger.focus",
    "rules.trigger.focusGated", "rules.trigger.unknown", "rules.action.modeFormat",
    "rules.action.immersiveFormat", "rules.action.eqFormat",
    "rules.activity.microphoneOn", "rules.activity.microphoneOff",
    "rules.activity.appChangedFormat", "rules.activity.appChangedUnknown",
    "rules.activity.headphonesConnected", "rules.activity.headphonesDisconnected",
    "rules.activity.boseOutputOn", "rules.activity.boseOutputOff",
    "rules.activity.focusOn", "rules.activity.focusOff", "rules.activity.appliedFormat",
    "rules.activity.restoredFormat", "rules.activity.restoreFailedFormat",
    "rules.activity.failedFormat", "rules.activity.skippedFormat",
    "rules.activity.manualOverrideFormat", "rules.activity.dryRunNoMatchFormat",
    "rules.activity.dryRunMatchedFormat", "rules.activity.dryRunNotReadyFormat",
    "rules.skip.alreadySatisfied", "rules.skip.manualOverride", "rules.skip.unsupported",
    "rules.editor.newTitle", "rules.editor.editTitle", "rules.editor.saveButton",
    "rules.editor.saveHelp", "rules.editor.cancelButton", "rules.editor.cancelHelp",
    "rules.editor.testHelp", "rules.editor.nameLabel", "rules.editor.namePlaceholder",
    "rules.editor.enabledLabel", "rules.editor.triggerLabel",
    "rules.editor.appBundleIDLabel", "rules.editor.appBundleIDPlaceholder",
    "rules.editor.appNameLabel", "rules.editor.appNamePlaceholder",
    "rules.editor.pickRunningAppTitle", "rules.editor.noRunningApps",
    "rules.editor.modeLabel", "rules.editor.immersiveLabel", "rules.editor.eqLabel",
    "rules.editor.restoreLabel", "rules.editor.restoreHelp", "rules.editor.disabledLabel",
    "rules.template.meeting.name", "rules.template.meeting.description",
    "rules.template.music.name", "rules.template.music.description",
    "rules.template.podcasts.name", "rules.template.podcasts.description",
    "rules.template.connect.name", "rules.template.connect.description",
    "rules.error.emptyName", "rules.error.nameTooLong", "rules.error.noTriggers",
    "rules.error.invalidTrigger", "rules.error.appNeedsIdentifier", "rules.error.noActions",
    "rules.error.invalidMode", "rules.error.invalidImmersive",
    "rules.error.immersiveNeedsImmersion", "rules.error.invalidEQ",
    "rules.error.missingPreset", "rules.storeErrorFormat",
    "rules.row.accessibilityLabelFormat", "rules.row.accessibilityValueFormat",
    "rules.toggle.accessibilityLabelFormat", "rules.editHelpFormat", "rules.testHelpFormat",
    "rules.deleteHelpFormat", "eq.ruleRestoreTitle",
  ]
  for key in requiredKeys {
    #expect(dictionary[key] != nil, "missing key \(key)")
    #expect(dictionary[key]?.isEmpty == false)
  }
  #expect(L10n.rulesButton == "Rules")
  #expect(L10n.ruleTestButton == "Test")
  #expect(L10n.ruleEditorSave == "Save")
  #expect(L10n.ruleEditorCancel == "Cancel")
  #expect(L10n.ruleTemplateMeetingName.contains("Aware"))
  #expect(L10n.ruleTemplateMusicName.contains("Bass+"))
  #expect(L10n.ruleActivityApplied("Meeting", "Mode: Aware").contains("Meeting"))
  #expect(L10n.ruleActivityAppChanged("com.example.app").contains("com.example.app"))
  #expect(L10n.rulesStoreError("disk full").contains("disk full"))
  #expect(L10n.eqRuleRestoreTitle == "Rule restore")
  #expect(!L10n.rulesFocusUnavailableNote.isEmpty)
}
