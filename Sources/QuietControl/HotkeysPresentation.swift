import Foundation

struct HotkeyRowPresentation: Equatable, Sendable {
  let action: HotkeyAction
  let title: String
  let detail: String
  let shortcutText: String
  let hasShortcut: Bool
  let isRecording: Bool
  let recordTitle: String
  let recordHelp: String
  let recordIdentifier: String
  let clearTitle: String
  let clearHelp: String
  let clearIdentifier: String
  let shortcutIdentifier: String
  let statusText: String
  let statusIsError: Bool
  let statusIdentifier: String
  let rowIdentifier: String
  let accessibilityLabel: String
}

struct HotkeysPresentation: Equatable, Sendable {
  let title: String
  let subtitle: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let closeTitle: String
  let closeHelp: String
  let closeIdentifier: String
  let resetTitle: String
  let resetHelp: String
  let resetIdentifier: String
  let toggleTitle: String
  let toggleHelp: String
  let toggleIdentifier: String
  let toggleStateText: String
  let summaryText: String
  let summaryIsError: Bool
  let summaryIdentifier: String
  let rows: [HotkeyRowPresentation]
  let recordingPrompt: String?
  let recordingPromptIdentifier: String
  let storeErrorText: String?
  let storeErrorIdentifier: String
  let actionErrorText: String?
  let actionErrorIdentifier: String

  static func title(for action: HotkeyAction) -> String {
    switch action {
    case .quiet: L10n.hotkeyActionQuiet
    case .aware: L10n.hotkeyActionAware
    case .immersion: L10n.hotkeyActionImmersion
    case .cycle: L10n.hotkeyActionCycle
    }
  }

  static func detail(for action: HotkeyAction) -> String {
    switch action {
    case .quiet: L10n.hotkeyActionQuietDetail
    case .aware: L10n.hotkeyActionAwareDetail
    case .immersion: L10n.hotkeyActionImmersionDetail
    case .cycle: L10n.hotkeyActionCycleDetail
    }
  }

  static func make(
    configuration: HotkeyConfiguration,
    statuses: [HotkeyAction: HotkeyRegistrationStatus],
    recordingAction: HotkeyAction?,
    storeError: String?,
    actionError: String?
  ) -> HotkeysPresentation {
    let rows = HotkeyAction.allCases.map { action -> HotkeyRowPresentation in
      let shortcut = configuration.shortcut(for: action)
      let status = statuses[action] ?? .disabled
      let recording = recordingAction == action
      let statusText: String
      let statusIsError: Bool
      switch status {
      case .registered:
        statusText = L10n.hotkeysStatusRegistered
        statusIsError = false
      case .disabled:
        statusText = L10n.hotkeysStatusDisabled
        statusIsError = false
      case .notConfigured:
        statusText = L10n.hotkeysStatusNotSet
        statusIsError = false
      case .failed(let message):
        statusText = message
        statusIsError = true
      }
      let shortcutText = shortcut?.displayString ?? L10n.hotkeysNotSet
      let rowTitle = title(for: action)
      let rowDetail = detail(for: action)
      let stateText: String
      if recording {
        stateText = L10n.hotkeysRecording
      } else if shortcut != nil {
        stateText = L10n.hotkeysRowState(shortcutText, statusText)
      } else {
        stateText = L10n.hotkeysRowStateNotSet(rowTitle)
      }
      return HotkeyRowPresentation(
        action: action,
        title: rowTitle,
        detail: rowDetail,
        shortcutText: shortcutText,
        hasShortcut: shortcut != nil,
        isRecording: recording,
        recordTitle: recording ? L10n.hotkeysRecording : L10n.hotkeysRecordButton,
        recordHelp: L10n.hotkeysRecordHelp(rowTitle),
        recordIdentifier: "hotkeys.record.\(action.rawValue)",
        clearTitle: L10n.hotkeysClearButton,
        clearHelp: L10n.hotkeysClearHelp(rowTitle),
        clearIdentifier: "hotkeys.clear.\(action.rawValue)",
        shortcutIdentifier: "hotkeys.shortcut.\(action.rawValue)",
        statusText: statusText,
        statusIsError: statusIsError,
        statusIdentifier: "hotkeys.status.\(action.rawValue)",
        rowIdentifier: "hotkeys.row.\(action.rawValue)",
        accessibilityLabel: stateText
      )
    }

    let failures = HotkeyAction.allCases.compactMap { statuses[$0]?.errorText }
    let summaryText: String
    let summaryIsError: Bool
    if !configuration.isEnabled {
      summaryText = L10n.hotkeysSummaryDisabled
      summaryIsError = false
    } else if !failures.isEmpty {
      summaryText = L10n.hotkeysSummaryPartial(failures.count)
      summaryIsError = true
    } else {
      summaryText = L10n.hotkeysSummaryActive
      summaryIsError = false
    }
    return HotkeysPresentation(
      title: L10n.hotkeysTitle,
      subtitle: L10n.hotkeysSubtitle,
      accessibilityLabel: L10n.hotkeysAccessibilityLabel,
      accessibilityIdentifier: "hotkeys.panel",
      closeTitle: L10n.hotkeysCloseButton,
      closeHelp: L10n.hotkeysCloseHelp,
      closeIdentifier: "hotkeys.closeButton",
      resetTitle: L10n.hotkeysResetButton,
      resetHelp: L10n.hotkeysResetHelp,
      resetIdentifier: "hotkeys.resetButton",
      toggleTitle: L10n.hotkeysEnableTitle,
      toggleHelp: L10n.hotkeysEnableHelp,
      toggleIdentifier: "hotkeys.enabledToggle",
      toggleStateText: configuration.isEnabled
        ? L10n.hotkeysEnabledStateOn : L10n.hotkeysEnabledStateOff,
      summaryText: summaryText,
      summaryIsError: summaryIsError,
      summaryIdentifier: "hotkeys.summary",
      rows: rows,
      recordingPrompt: recordingAction == nil ? nil : L10n.hotkeysRecordingPrompt,
      recordingPromptIdentifier: "hotkeys.recordingPrompt",
      storeErrorText: storeError,
      storeErrorIdentifier: "hotkeys.storeError",
      actionErrorText: actionError,
      actionErrorIdentifier: "hotkeys.actionError"
    )
  }
}
