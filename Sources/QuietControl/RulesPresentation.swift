import Foundation
import MacAudio

struct RuleActionPresentation: Equatable, Sendable {
  let title: String
  let help: String
  let systemImage: String
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool

  init(
    title: String,
    help: String,
    systemImage: String,
    accessibilityIdentifier: String,
    isEnabled: Bool = true,
    showsProgress: Bool = false
  ) {
    self.title = title
    self.help = help
    self.systemImage = systemImage
    self.accessibilityIdentifier = accessibilityIdentifier
    self.isEnabled = isEnabled
    self.showsProgress = showsProgress
  }
}

struct RuleRowPresentation: Equatable, Sendable {
  let id: UUID
  let priority: Int
  let title: String
  let triggerText: String
  let actionsText: String
  let status: RuleExecutionStatus
  let statusText: String
  let statusSystemImage: String
  let statusIdentifier: String
  let rowIdentifier: String
  let toggleOn: Bool
  let toggleIdentifier: String
  let toggleAccessibilityLabel: String
  let editAction: RuleActionPresentation
  let testAction: RuleActionPresentation
  let deleteAction: RuleActionPresentation
  let priorityUpAction: RuleActionPresentation
  let priorityDownAction: RuleActionPresentation
  let accessibilityLabel: String
  let accessibilityValue: String
}

struct RuleTemplatePresentation: Equatable, Sendable {
  let template: RuleTemplate
  let title: String
  let detail: String
  let systemImage: String
  let identifier: String
  let action: RuleActionPresentation
}

struct RuleActivityRowPresentation: Equatable, Sendable {
  let id: UUID
  let timestampText: String
  let message: String
  let systemImage: String
  let outcome: RuleActivityOutcome
  let identifier: String
}

struct RuleTriggerOptionPresentation: Equatable, Sendable {
  let kind: RuleTriggerKind
  let title: String
  let systemImage: String
  let isSelected: Bool
  let isSupported: Bool
  let disabledReason: String?
  let identifier: String
}

struct RuleEditorOptionPresentation: Equatable, Sendable {
  let id: String
  let title: String
  let isSelected: Bool
  let identifier: String
}

struct RuleEditorPresentation: Equatable, Sendable {
  let title: String
  let isEditing: Bool
  let name: String
  let enabled: Bool
  let triggerKind: RuleTriggerKind
  let triggerOptions: [RuleTriggerOptionPresentation]
  let appBundleID: String
  let appName: String
  let showsAppFields: Bool
  let runningApps: [RunningAppOption]
  let listeningMode: RuleListeningMode?
  let immersive: RuleImmersiveTarget?
  let showsImmersivePicker: Bool
  let eqPreset: RuleEQPreset?
  let restoreOnEnd: Bool
  let modeOptions: [RuleEditorOptionPresentation]
  let immersiveOptions: [RuleEditorOptionPresentation]
  let eqOptions: [RuleEditorOptionPresentation]
  let focusNote: String?
  let errorText: String?
  let saveAction: RuleActionPresentation
  let cancelAction: RuleActionPresentation
  let testAction: RuleActionPresentation
  let nameFieldIdentifier: String
  let triggerPickerIdentifier: String
  let bundleIDFieldIdentifier: String
  let appNameFieldIdentifier: String
  let pickRunningAppIdentifier: String
  let modePickerIdentifier: String
  let immersivePickerIdentifier: String
  let eqPickerIdentifier: String
  let restoreToggleIdentifier: String
  let enabledToggleIdentifier: String
  let errorIdentifier: String
}

struct RulesPresentation: Equatable, Sendable {
  let title: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let addAction: RuleActionPresentation
  let templatesTitle: String
  let templates: [RuleTemplatePresentation]
  let listTitle: String
  let rows: [RuleRowPresentation]
  let emptyText: String
  let activityTitle: String
  let activityLogIdentifier: String
  let activityRows: [RuleActivityRowPresentation]
  let noActivityText: String
  let clearActivityAction: RuleActionPresentation
  let storeErrorText: String?
  let focusNote: String?
  let editor: RuleEditorPresentation?

  @MainActor
  static func make(model: AppModel) -> RulesPresentation {
    make(
      rules: model.rules,
      statuses: model.ruleStatuses,
      activity: model.ruleActivity,
      customPresets: model.customEQPresets,
      draft: model.ruleEditorDraft,
      editorError: model.ruleEditorError,
      runningApps: model.runningApps,
      focusSupported: model.ruleEngine.isFocusSupported,
      storeError: model.ruleStoreError
    )
  }

  static func make(
    rules: [ContextRule],
    statuses: [UUID: RuleExecutionStatus],
    activity: [RuleActivityEntry],
    customPresets: [CustomEQPreset],
    draft: RuleEditorDraft?,
    editorError: RuleValidationError?,
    runningApps: [RunningAppOption],
    focusSupported: Bool,
    storeError: String?,
    timeFormatter: (Date) -> String = { RulesPresentation.defaultTimeText($0) }
  ) -> RulesPresentation {
    let ordered = RulePriority.normalize(rules)
    let rows = ordered.enumerated().map { index, rule in
      makeRow(
        rule: rule,
        index: index,
        count: ordered.count,
        status: statuses[rule.id] ?? .inactive,
        customPresets: customPresets,
        focusSupported: focusSupported
      )
    }
    let templates = RuleTemplate.allCases.map { template in
      RuleTemplatePresentation(
        template: template,
        title: template.defaultName,
        detail: template.templateDescription,
        systemImage: template.systemImage,
        identifier: template.accessibilityIdentifier,
        action: RuleActionPresentation(
          title: L10n.ruleAddTemplateButton,
          help: template.templateDescription,
          systemImage: "plus.circle",
          accessibilityIdentifier: template.accessibilityIdentifier
        )
      )
    }
    let activityRows = activity.reversed().map { entry in
      makeActivityRow(
        entry: entry,
        customPresets: customPresets,
        timeFormatter: timeFormatter
      )
    }
    return RulesPresentation(
      title: L10n.rulesTitle,
      accessibilityLabel: L10n.rulesAccessibilityLabel,
      accessibilityIdentifier: "rules.panel",
      addAction: RuleActionPresentation(
        title: L10n.rulesAddButton,
        help: L10n.rulesAddHelp,
        systemImage: "plus",
        accessibilityIdentifier: "rules.addButton"
      ),
      templatesTitle: L10n.rulesTemplatesTitle,
      templates: templates,
      listTitle: L10n.rulesListTitle,
      rows: rows,
      emptyText: L10n.rulesEmpty,
      activityTitle: L10n.rulesActivityTitle,
      activityLogIdentifier: "rules.activityLog",
      activityRows: activityRows,
      noActivityText: L10n.rulesActivityEmpty,
      clearActivityAction: RuleActionPresentation(
        title: L10n.rulesClearActivityButton,
        help: L10n.rulesClearActivityHelp,
        systemImage: "trash",
        accessibilityIdentifier: "rules.clearActivityButton",
        isEnabled: !activity.isEmpty
      ),
      storeErrorText: storeError.map { L10n.rulesStoreError($0) },
      focusNote: focusSupported ? nil : L10n.rulesFocusUnavailableNote,
      editor: draft.map {
        makeEditor(
          draft: $0,
          editorError: editorError,
          runningApps: runningApps,
          customPresets: customPresets,
          focusSupported: focusSupported
        )
      }
    )
  }

  // MARK: Rows

  private static func makeRow(
    rule: ContextRule,
    index: Int,
    count: Int,
    status: RuleExecutionStatus,
    customPresets: [CustomEQPreset],
    focusSupported: Bool
  ) -> RuleRowPresentation {
    let id = rule.id.uuidString
    let triggerText = triggerSummary(rule.triggers, focusSupported: focusSupported)
    let actionsText = actionsSummary(rule.actions, customPresets: customPresets)
    let statusInfo = statusPresentation(status)
    let accessibilityLabel = L10n.ruleRowAccessibilityLabel(rule.name, rule.priority)
    let accessibilityValue = L10n.ruleRowAccessibilityValue(
      triggerText, actionsText, statusInfo.text)
    return RuleRowPresentation(
      id: rule.id,
      priority: rule.priority,
      title: rule.name,
      triggerText: triggerText,
      actionsText: actionsText,
      status: status,
      statusText: statusInfo.text,
      statusSystemImage: statusInfo.systemImage,
      statusIdentifier: "rules.status.\(id)",
      rowIdentifier: "rules.row.\(id)",
      toggleOn: rule.enabled,
      toggleIdentifier: "rules.toggle.\(id)",
      toggleAccessibilityLabel: L10n.ruleToggleAccessibilityLabel(rule.name),
      editAction: RuleActionPresentation(
        title: L10n.ruleEditButton,
        help: L10n.ruleEditHelp(rule.name),
        systemImage: "pencil",
        accessibilityIdentifier: "rules.edit.\(id)"
      ),
      testAction: RuleActionPresentation(
        title: L10n.ruleTestButton,
        help: L10n.ruleTestHelp(rule.name),
        systemImage: "play.circle",
        accessibilityIdentifier: "rules.testButton.\(id)"
      ),
      deleteAction: RuleActionPresentation(
        title: L10n.ruleDeleteButton,
        help: L10n.ruleDeleteHelp(rule.name),
        systemImage: "trash",
        accessibilityIdentifier: "rules.delete.\(id)"
      ),
      priorityUpAction: RuleActionPresentation(
        title: L10n.rulePriorityUpButton,
        help: L10n.rulePriorityUpHelp,
        systemImage: "arrow.up",
        accessibilityIdentifier: "rules.priorityUp.\(id)",
        isEnabled: index > 0
      ),
      priorityDownAction: RuleActionPresentation(
        title: L10n.rulePriorityDownButton,
        help: L10n.rulePriorityDownHelp,
        systemImage: "arrow.down",
        accessibilityIdentifier: "rules.priorityDown.\(id)",
        isEnabled: index + 1 < count
      ),
      accessibilityLabel: accessibilityLabel,
      accessibilityValue: accessibilityValue
    )
  }

  static func statusPresentation(
    _ status: RuleExecutionStatus
  ) -> (text: String, systemImage: String) {
    switch status {
    case .inactive:
      return (L10n.ruleStatusInactive, "circle")
    case .active:
      return (L10n.ruleStatusActive, "checkmark.circle.fill")
    case .applying:
      return (L10n.ruleStatusApplying, "arrow.triangle.2.circlepath")
    case .failed(let reason):
      return (L10n.ruleStatusFailed(reasonText(reason)), "exclamationmark.triangle.fill")
    }
  }

  static func reasonText(_ reason: RuleFailureReason) -> String {
    switch reason {
    case .notReady: L10n.ruleReasonNotReady
    case .busy: L10n.ruleReasonBusy
    case .unsupported: L10n.ruleReasonUnsupported
    case .rejected: L10n.ruleReasonRejected
    case .timeout: L10n.ruleReasonTimeout
    case .disconnected: L10n.ruleReasonDisconnected
    case .invalidRule: L10n.ruleReasonInvalidRule
    case .unknownPreset: L10n.ruleReasonUnknownPreset
    case .notInImmersion: L10n.ruleReasonNotInImmersion
    case .failed: L10n.ruleReasonFailed
    }
  }

  static func fieldTitle(_ field: RuleField) -> String {
    switch field {
    case .mode: L10n.ruleFieldMode
    case .immersive: L10n.ruleFieldImmersive
    case .eq: L10n.ruleFieldEQ
    }
  }

  static func modeTitle(_ mode: RuleListeningMode?) -> String {
    switch mode {
    case .quiet?: L10n.listeningModeQuietTitle
    case .aware?: L10n.listeningModeAwareTitle
    case .immersion?: L10n.listeningModeImmersionTitle
    case .unknown?: L10n.ruleUnknownValue
    case nil: L10n.ruleActionNone
    }
  }

  static func immersiveTitle(_ target: RuleImmersiveTarget?) -> String {
    switch target {
    case .still?: L10n.immersiveStill
    case .motion?: L10n.immersiveMotion
    case .unknown?: L10n.ruleUnknownValue
    case nil: L10n.ruleActionNone
    }
  }

  static func eqPresetTitle(
    _ preset: RuleEQPreset?,
    customPresets: [CustomEQPreset]
  ) -> String {
    guard let preset else { return L10n.ruleActionNone }
    switch preset {
    case .builtIn(let raw):
      if let builtIn = BuiltInEQPreset(rawValue: raw) {
        return builtIn.displayName
      }
      return L10n.ruleUnknownValue
    case .custom(let id):
      if let custom = customPresets.first(where: { $0.id == id }) {
        return custom.name
      }
      return L10n.ruleMissingPreset
    case .unknown:
      return L10n.ruleUnknownValue
    }
  }

  static func triggerSummary(
    _ triggers: [ContextTrigger],
    focusSupported: Bool
  ) -> String {
    guard let trigger = triggers.first else { return L10n.ruleTriggerNone }
    switch trigger {
    case .microphoneInUse:
      return L10n.ruleTriggerMicrophone
    case .frontmostApp(let bundleIDs, let names):
      let labels = !names.isEmpty ? names : bundleIDs
      let joined = labels.joined(separator: ", ")
      return joined.isEmpty
        ? L10n.ruleTriggerAppEmpty : L10n.ruleTriggerApp(joined)
    case .headphonesConnected:
      return L10n.ruleTriggerHeadphones
    case .boseAudioOutput:
      return L10n.ruleTriggerBoseOutput
    case .focus:
      return focusSupported ? L10n.ruleTriggerFocus : L10n.ruleTriggerFocusGated
    case .unknown:
      return L10n.ruleTriggerUnknown
    }
  }

  static func actionsSummary(
    _ actions: RuleActions,
    customPresets: [CustomEQPreset]
  ) -> String {
    var parts: [String] = []
    if let mode = actions.listeningMode {
      parts.append(L10n.ruleActionMode(modeTitle(mode)))
    }
    if let immersive = actions.immersive {
      parts.append(L10n.ruleActionImmersive(immersiveTitle(immersive)))
    }
    if let eq = actions.eqPreset {
      parts.append(L10n.ruleActionEQ(eqPresetTitle(eq, customPresets: customPresets)))
    }
    return parts.isEmpty ? L10n.ruleActionNone : parts.joined(separator: ", ")
  }

  // MARK: Activity

  private static func makeActivityRow(
    entry: RuleActivityEntry,
    customPresets: [CustomEQPreset],
    timeFormatter: (Date) -> String
  ) -> RuleActivityRowPresentation {
    let message = activityMessage(entry.event, customPresets: customPresets)
    let systemImage: String
    switch entry.outcome {
    case .info: systemImage = "info.circle"
    case .applied: systemImage = "checkmark.circle.fill"
    case .restored: systemImage = "arrow.uturn.backward.circle"
    case .skipped: systemImage = "minus.circle"
    case .failed: systemImage = "exclamationmark.triangle"
    case .dryRun: systemImage = "play.circle"
    }
    return RuleActivityRowPresentation(
      id: entry.id,
      timestampText: timeFormatter(entry.timestamp),
      message: message,
      systemImage: systemImage,
      outcome: entry.outcome,
      identifier: "rules.activity.\(entry.id.uuidString)"
    )
  }

  static func activityMessage(
    _ event: RuleActivityEvent,
    customPresets: [CustomEQPreset]
  ) -> String {
    switch event {
    case .microphoneInUse(let active):
      return active ? L10n.ruleActivityMicrophoneOn : L10n.ruleActivityMicrophoneOff
    case .frontmostAppChanged(let bundleID):
      return bundleID.map { L10n.ruleActivityAppChanged($0) }
        ?? L10n.ruleActivityAppChangedUnknown
    case .headphonesConnected(let connected):
      return connected
        ? L10n.ruleActivityHeadphonesConnected : L10n.ruleActivityHeadphonesDisconnected
    case .boseAudioOutput(let active):
      return active
        ? L10n.ruleActivityBoseOutputOn : L10n.ruleActivityBoseOutputOff
    case .focusChanged(let state):
      return state == .active ? L10n.ruleActivityFocusOn : L10n.ruleActivityFocusOff
    case .ruleApplied(let ruleName, let actions):
      return L10n.ruleActivityApplied(
        ruleName, actionsSummary(actions, customPresets: customPresets))
    case .ruleRestored(let ruleName, let field):
      return L10n.ruleActivityRestored(ruleName, fieldTitle(field))
    case .ruleRestoreFailed(let ruleName, let field, let reason):
      return L10n.ruleActivityRestoreFailed(ruleName, fieldTitle(field), reasonText(reason))
    case .ruleFailed(let ruleName, let reason):
      return L10n.ruleActivityFailed(ruleName, reasonText(reason))
    case .ruleSkipped(let ruleName, let reason):
      let reasonText: String
      switch reason {
      case .alreadySatisfied: reasonText = L10n.ruleSkipAlreadySatisfied
      case .manualOverride: reasonText = L10n.ruleSkipManualOverride
      case .disabledTriggerUnsupported: reasonText = L10n.ruleSkipUnsupported
      }
      return L10n.ruleActivitySkipped(ruleName, reasonText)
    case .manualOverride(let field):
      return L10n.ruleActivityManualOverride(fieldTitle(field))
    case .dryRun(let ruleName, let matched, let actions, let ready):
      if !matched {
        return L10n.ruleActivityDryRunNoMatch(ruleName)
      }
      let plan = actionsSummary(actions, customPresets: customPresets)
      if ready {
        return L10n.ruleActivityDryRunMatched(ruleName, plan)
      }
      return L10n.ruleActivityDryRunNotReady(ruleName, plan)
    }
  }

  // MARK: Editor

  private static func makeEditor(
    draft: RuleEditorDraft,
    editorError: RuleValidationError?,
    runningApps: [RunningAppOption],
    customPresets: [CustomEQPreset],
    focusSupported: Bool
  ) -> RuleEditorPresentation {
    let triggerOptions: [RuleTriggerOptionPresentation] = [
      RuleTriggerOptionPresentation(
        kind: .microphoneInUse,
        title: L10n.ruleTriggerMicrophone,
        systemImage: "mic",
        isSelected: draft.triggerKind == .microphoneInUse,
        isSupported: true,
        disabledReason: nil,
        identifier: RuleTriggerKind.microphoneInUse.editorAccessibilityIdentifier
      ),
      RuleTriggerOptionPresentation(
        kind: .frontmostApp,
        title: L10n.ruleTriggerAppPickerTitle,
        systemImage: "app",
        isSelected: draft.triggerKind == .frontmostApp,
        isSupported: true,
        disabledReason: nil,
        identifier: RuleTriggerKind.frontmostApp.editorAccessibilityIdentifier
      ),
      RuleTriggerOptionPresentation(
        kind: .headphonesConnected,
        title: L10n.ruleTriggerHeadphones,
        systemImage: "headphones",
        isSelected: draft.triggerKind == .headphonesConnected,
        isSupported: true,
        disabledReason: nil,
        identifier: RuleTriggerKind.headphonesConnected.editorAccessibilityIdentifier
      ),
      RuleTriggerOptionPresentation(
        kind: .boseAudioOutput,
        title: L10n.ruleTriggerBoseOutput,
        systemImage: "hifispeaker",
        isSelected: draft.triggerKind == .boseAudioOutput,
        isSupported: true,
        disabledReason: nil,
        identifier: RuleTriggerKind.boseAudioOutput.editorAccessibilityIdentifier
      ),
      RuleTriggerOptionPresentation(
        kind: .focus,
        title: L10n.ruleTriggerFocus,
        systemImage: "moon",
        isSelected: draft.triggerKind == .focus,
        isSupported: focusSupported,
        disabledReason: focusSupported ? nil : L10n.rulesFocusUnavailableNote,
        identifier: RuleTriggerKind.focus.editorAccessibilityIdentifier
      ),
    ]

    let modeOptions = [
      RuleEditorOptionPresentation(
        id: "none", title: L10n.ruleActionNone,
        isSelected: draft.listeningMode == nil, identifier: "rules.editor.mode.none"),
      RuleEditorOptionPresentation(
        id: "quiet", title: L10n.listeningModeQuietTitle,
        isSelected: draft.listeningMode == .quiet, identifier: "rules.editor.mode.quiet"),
      RuleEditorOptionPresentation(
        id: "aware", title: L10n.listeningModeAwareTitle,
        isSelected: draft.listeningMode == .aware, identifier: "rules.editor.mode.aware"),
      RuleEditorOptionPresentation(
        id: "immersion", title: L10n.listeningModeImmersionTitle,
        isSelected: draft.listeningMode == .immersion,
        identifier: "rules.editor.mode.immersion"),
    ]

    let immersiveOptions = [
      RuleEditorOptionPresentation(
        id: "none", title: L10n.ruleActionNone,
        isSelected: draft.immersive == nil, identifier: "rules.editor.immersive.none"),
      RuleEditorOptionPresentation(
        id: "still", title: L10n.immersiveStill,
        isSelected: draft.immersive == .still, identifier: "rules.editor.immersive.still"),
      RuleEditorOptionPresentation(
        id: "motion", title: L10n.immersiveMotion,
        isSelected: draft.immersive == .motion, identifier: "rules.editor.immersive.motion"),
    ]

    var eqOptions: [RuleEditorOptionPresentation] = [
      RuleEditorOptionPresentation(
        id: "none", title: L10n.ruleActionNone,
        isSelected: draft.eqPreset == nil, identifier: "rules.editor.eq.none")
    ]
    for builtIn in BuiltInEQPreset.allCases {
      let target = RuleEQPreset.builtIn(builtIn.rawValue)
      eqOptions.append(
        RuleEditorOptionPresentation(
          id: "builtin.\(builtIn.rawValue)",
          title: builtIn.displayName,
          isSelected: draft.eqPreset == target,
          identifier: "rules.editor.eq.builtin.\(builtIn.rawValue)"
        ))
    }
    for custom in customPresets {
      let target = RuleEQPreset.custom(custom.id)
      eqOptions.append(
        RuleEditorOptionPresentation(
          id: "custom.\(custom.id.uuidString)",
          title: custom.name,
          isSelected: draft.eqPreset == target,
          identifier: "rules.editor.eq.custom.\(custom.id.uuidString)"
        ))
    }

    return RuleEditorPresentation(
      title: draft.editingRuleID == nil ? L10n.ruleEditorNewTitle : L10n.ruleEditorEditTitle,
      isEditing: draft.editingRuleID != nil,
      name: draft.name,
      enabled: draft.enabled,
      triggerKind: draft.triggerKind,
      triggerOptions: triggerOptions,
      appBundleID: draft.appBundleID,
      appName: draft.appName,
      showsAppFields: draft.triggerKind == .frontmostApp,
      runningApps: runningApps,
      listeningMode: draft.listeningMode,
      immersive: draft.immersive,
      showsImmersivePicker: draft.listeningMode == .immersion,
      eqPreset: draft.eqPreset,
      restoreOnEnd: draft.restoreOnEnd,
      modeOptions: modeOptions,
      immersiveOptions: immersiveOptions,
      eqOptions: eqOptions,
      focusNote: focusSupported ? nil : L10n.rulesFocusUnavailableNote,
      errorText: editorError.map(errorText),
      saveAction: RuleActionPresentation(
        title: L10n.ruleEditorSave,
        help: L10n.ruleEditorSaveHelp,
        systemImage: "checkmark",
        accessibilityIdentifier: "rules.editor.saveButton"
      ),
      cancelAction: RuleActionPresentation(
        title: L10n.ruleEditorCancel,
        help: L10n.ruleEditorCancelHelp,
        systemImage: "xmark",
        accessibilityIdentifier: "rules.editor.cancelButton"
      ),
      testAction: RuleActionPresentation(
        title: L10n.ruleTestButton,
        help: L10n.ruleEditorTestHelp,
        systemImage: "play.circle",
        accessibilityIdentifier: "rules.testButton"
      ),
      nameFieldIdentifier: "rules.editor.nameField",
      triggerPickerIdentifier: "rules.editor.triggerPicker",
      bundleIDFieldIdentifier: "rules.editor.bundleIDField",
      appNameFieldIdentifier: "rules.editor.appNameField",
      pickRunningAppIdentifier: "rules.editor.pickRunningApp",
      modePickerIdentifier: "rules.editor.modePicker",
      immersivePickerIdentifier: "rules.editor.immersivePicker",
      eqPickerIdentifier: "rules.editor.eqPicker",
      restoreToggleIdentifier: "rules.editor.restoreToggle",
      enabledToggleIdentifier: "rules.editor.enabledToggle",
      errorIdentifier: "rules.editor.error"
    )
  }

  static func errorText(_ error: RuleValidationError) -> String {
    switch error {
    case .emptyName: L10n.ruleErrorEmptyName
    case .nameTooLong: L10n.ruleErrorNameTooLong
    case .noTriggers: L10n.ruleErrorNoTriggers
    case .invalidTrigger: L10n.ruleErrorInvalidTrigger
    case .appTriggerNeedsIdentifier: L10n.ruleErrorAppNeedsIdentifier
    case .noActions: L10n.ruleErrorNoActions
    case .invalidListeningMode: L10n.ruleErrorInvalidMode
    case .invalidImmersiveTarget: L10n.ruleErrorInvalidImmersive
    case .immersiveRequiresImmersion: L10n.ruleErrorImmersiveNeedsImmersion
    case .invalidEQPreset: L10n.ruleErrorInvalidEQ
    case .customPresetNotFound: L10n.ruleErrorMissingPreset
    }
  }

  private static func defaultTimeText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.timeZone = TimeZone.current
    formatter.dateStyle = .none
    formatter.timeStyle = .medium
    return formatter.string(from: date)
  }
}

extension AppModel {
  var rulesPresentation: RulesPresentation {
    RulesPresentation.make(model: self)
  }
}
