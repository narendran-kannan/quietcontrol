import BmapCore
import BmapSession
import Foundation

struct SmartEQPresetOptionPresentation: Equatable, Sendable {
  let id: String
  let title: String
  let reference: SmartEQPresetReference
  let isSelected: Bool
  let accessibilityIdentifier: String
}

struct SmartEQActionPresentation: Equatable, Sendable {
  let title: String
  let help: String
  let systemImage: String
  let accessibilityIdentifier: String
  let isEnabled: Bool
  let showsProgress: Bool
}

struct SmartEQErrorPresentation: Equatable, Sendable {
  let message: String
  let detail: String?
  let retryTitle: String
  let retryHelp: String
  let dismissTitle: String
  let dismissHelp: String
  let showsRetry: Bool
  let isRetryEnabled: Bool
  let showsDismiss: Bool
  let accessibilityIdentifier: String
  let retryIdentifier: String
  let dismissIdentifier: String
}

/// Complete Sound → Smart EQ presentation derived from controller status,
/// local settings, and current custom presets.
struct SmartEQPresentation: Equatable, Sendable {
  let title: String
  let toggleTitle: String
  let toggleHelp: String
  let toggleIdentifier: String
  let isEnabled: Bool
  let isToggleEnabled: Bool
  let privacyNote: String
  let statusText: String
  let statusIdentifier: String
  let showsProgress: Bool
  let isUnavailable: Bool
  let isOff: Bool
  let trackText: String?
  let trackAccessibilityText: String?
  let trackIdentifier: String
  let matchedPresetText: String?
  let reasonText: String?
  let matchedPresetIdentifier: String
  let reasonIdentifier: String
  let noMatchText: String?
  let manualPausedText: String?
  let rulesPausedText: String?
  let error: SmartEQErrorPresentation?
  let fallbackTitle: String
  let fallbackHelp: String
  let fallbackOptions: [SmartEQPresetOptionPresentation]
  let fallbackPickerIdentifier: String
  let refreshAction: SmartEQActionPresentation
  let mappingsAction: SmartEQActionPresentation
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let errorIdentifier: String

  static let maxTrackDisplayLength = 48

  static func make(
    status: SmartEQStatus,
    configuration: SmartEQConfiguration,
    customPresets: [CustomEQPreset] = [],
    isReady: Bool,
    isEQUnsupported: Bool = false,
    isQuieting: Bool = false
  ) -> SmartEQPresentation {
    let fallbackResolved = configuration.fallbackPreset.resolve(customPresets: customPresets)
    let fallbackName = fallbackResolved?.displayName ?? L10n.smartEQMappingsUnavailablePreset

    let trackFullText: String? = {
      guard let track = status.track else { return nil }
      if let artist = track.artist, !artist.isEmpty {
        return "\(track.title) — \(artist)"
      }
      return track.title
    }()
    let trackText = trackFullText.map { truncate($0, maxLength: maxTrackDisplayLength) }
    let trackAccessibilityText = trackFullText.map { L10n.smartEQTrackAccessibility($0) }

    let noMatchText: String? =
      status.phase == .noMatchFallback
      ? L10n.smartEQNoMatchFallback(fallbackName)
      : nil
    let manualPausedText: String? =
      status.phase == .manualPaused ? L10n.smartEQStatusManualPaused : nil
    let rulesPausedText: String? =
      status.phase == .rulesPaused ? L10n.smartEQStatusRulesPaused : nil

    let statusText: String
    let statusIdentifier: String
    switch status.phase {
    case .off:
      statusText = L10n.smartEQStatusOff
      statusIdentifier = "smartEQ.status"
    case .idle:
      statusText = L10n.smartEQStatusIdle
      statusIdentifier = "smartEQ.status"
    case .unavailable:
      statusText = L10n.smartEQStatusUnavailable
      statusIdentifier = "smartEQ.unavailable"
    case .readingTrack:
      statusText = L10n.smartEQStatusReading
      statusIdentifier = "smartEQ.status"
    case .choosingProfile:
      statusText = L10n.smartEQStatusChoosing
      statusIdentifier = "smartEQ.status"
    case .applying:
      statusText = L10n.smartEQStatusApplying
      statusIdentifier = "smartEQ.status"
    case .tuned:
      statusText = L10n.smartEQStatusTuned
      statusIdentifier = "smartEQ.status"
    case .noMatchFallback:
      statusText = noMatchText ?? L10n.smartEQStatusTuned
      statusIdentifier = "smartEQ.noMatch"
    case .manualPaused:
      statusText = L10n.smartEQStatusManualPaused
      statusIdentifier = "smartEQ.manualPaused"
    case .rulesPaused:
      statusText = L10n.smartEQStatusRulesPaused
      statusIdentifier = "smartEQ.rulesPaused"
    case .error:
      statusText = L10n.smartEQStatusError
      statusIdentifier = "smartEQ.status"
    }

    let showsProgress =
      status.phase == .readingTrack || status.phase == .choosingProfile
      || status.phase == .applying

    let matchedPresetText: String? = {
      guard !status.isUsingFallback, status.phase != .manualPaused,
        status.phase != .rulesPaused, let preset = status.matchedPreset
      else { return nil }
      return L10n.smartEQMatchedPreset(preset.displayName)
    }()
    let reasonText: String? = {
      guard !status.isUsingFallback, let match = status.match else { return nil }
      if let label = match.label, !label.isEmpty { return label }
      if match.field == .appBundleID {
        return L10n.smartEQReasonApp(match.keyword)
      }
      return L10n.smartEQReason(field: match.field.displayName, keyword: match.keyword)
    }()

    let error = status.error.map { failure in
      makeError(failure: failure, isReady: isReady)
    }

    var fallbackOptions: [SmartEQPresetOptionPresentation] = []
    for builtIn in BuiltInEQPreset.allCases {
      let reference = SmartEQPresetReference.builtIn(builtIn.rawValue)
      let selected = fallbackResolved == .builtIn(builtIn)
      fallbackOptions.append(
        SmartEQPresetOptionPresentation(
          id: "builtin.\(builtIn.rawValue)",
          title: builtIn.displayName,
          reference: reference,
          isSelected: selected,
          accessibilityIdentifier: "smartEQ.fallback.\(builtIn.rawValue)"
        ))
    }
    for custom in customPresets {
      let reference = SmartEQPresetReference.custom(id: custom.id, name: custom.name)
      let selected = fallbackResolved == .custom(custom)
      fallbackOptions.append(
        SmartEQPresetOptionPresentation(
          id: "custom.\(custom.id.uuidString)",
          title: custom.name,
          reference: reference,
          isSelected: selected,
          accessibilityIdentifier: "smartEQ.fallback.custom.\(custom.id.uuidString)"
        ))
    }

    let canRefresh = configuration.enabled && isReady && !isQuieting
    let refreshAction = SmartEQActionPresentation(
      title: L10n.smartEQRefreshButton,
      help: L10n.smartEQRefreshHelp,
      systemImage: "arrow.clockwise",
      accessibilityIdentifier: "smartEQ.refreshButton",
      isEnabled: canRefresh,
      showsProgress: status.phase == .readingTrack
    )
    let mappingsAction = SmartEQActionPresentation(
      title: L10n.smartEQMappingsButton,
      help: L10n.smartEQMappingsHelp,
      systemImage: "list.bullet",
      accessibilityIdentifier: "smartEQ.mappingsButton",
      isEnabled: !isQuieting,
      showsProgress: false
    )

    return SmartEQPresentation(
      title: L10n.smartEQTitle,
      toggleTitle: L10n.smartEQToggleTitle,
      toggleHelp: L10n.smartEQToggleHelp,
      toggleIdentifier: "smartEQ.toggle",
      isEnabled: configuration.enabled,
      isToggleEnabled: !isQuieting,
      privacyNote: L10n.smartEQPrivacyNote,
      statusText: statusText,
      statusIdentifier: statusIdentifier,
      showsProgress: showsProgress,
      isUnavailable: status.phase == .unavailable,
      isOff: status.phase == .off,
      trackText: trackText,
      trackAccessibilityText: trackAccessibilityText,
      trackIdentifier: "smartEQ.track",
      matchedPresetText: matchedPresetText,
      reasonText: reasonText,
      matchedPresetIdentifier: "smartEQ.matchedPreset",
      reasonIdentifier: "smartEQ.reason",
      noMatchText: noMatchText,
      manualPausedText: manualPausedText,
      rulesPausedText: rulesPausedText,
      error: error,
      fallbackTitle: L10n.smartEQFallbackPickerTitle,
      fallbackHelp: L10n.smartEQFallbackPickerHelp,
      fallbackOptions: fallbackOptions,
      fallbackPickerIdentifier: "smartEQ.fallbackPicker",
      refreshAction: refreshAction,
      mappingsAction: mappingsAction,
      accessibilityLabel: L10n.smartEQSectionAccessibility(statusText),
      accessibilityIdentifier: "section.smartEQ",
      errorIdentifier: "smartEQ.error"
    )
  }

  static func makeError(
    failure: SmartEQFailure,
    isReady: Bool
  ) -> SmartEQErrorPresentation {
    let message: String
    let detail: String?
    switch failure {
    case .metadata(let metadata):
      message = L10n.smartEQErrorMetadata
      detail = metadataDetail(metadata)
    case .presetUnavailable:
      message = L10n.smartEQErrorPresetUnavailable
      detail = nil
    case .fallbackPresetUnavailable:
      message = L10n.smartEQErrorFallbackUnavailable
      detail = nil
    case .eq(let eqFailure):
      if eqFailure.isUnsupported {
        message = L10n.smartEQErrorEQUnavailable
      } else {
        message = L10n.smartEQErrorEQ
      }
      detail = SoundPresentation.failureDescription(eqFailure.rootFailure)
    }
    return SmartEQErrorPresentation(
      message: message,
      detail: detail,
      retryTitle: L10n.smartEQRetryButton,
      retryHelp: L10n.smartEQRetryHelp,
      dismissTitle: L10n.smartEQDismissButton,
      dismissHelp: L10n.smartEQDismissHelp,
      showsRetry: true,
      isRetryEnabled: isReady && failure.isRetryable,
      showsDismiss: true,
      accessibilityIdentifier: "smartEQ.error",
      retryIdentifier: "smartEQ.retryButton",
      dismissIdentifier: "smartEQ.dismissButton"
    )
  }

  private static func metadataDetail(_ failure: NowPlayingFailure) -> String? {
    switch failure {
    case .notReady: L10n.smartEQFailureNotReady
    case .disconnected: L10n.smartEQFailureDisconnected
    case .cancelled: L10n.smartEQFailureCancelled
    case .timeout: L10n.smartEQFailureTimeout
    case .unsupported: L10n.smartEQFailureUnsupported
    case .unavailable: L10n.smartEQFailureUnavailable
    case .malformedResponse: L10n.smartEQFailureMalformed
    case .deviceError(let detail): detail
    case .protocolError(let detail): detail
    case .unexpectedResponse(let detail): detail
    case .failed(let detail): detail
    }
  }

  /// Tail-truncates UI copy to `maxLength` characters while preserving the
  /// full string separately for accessibility.
  static func truncate(_ value: String, maxLength: Int) -> String {
    guard maxLength > 1, value.count > maxLength else { return value }
    let prefix = value.prefix(maxLength - 1)
    return "\(prefix)…"
  }
}

// MARK: - Mappings sheet presentation

struct SmartEQFieldOptionPresentation: Equatable, Sendable {
  let field: SmartEQMatchField
  let id: String
  let title: String
  let isSelected: Bool
  let accessibilityIdentifier: String
}

struct SmartEQMappingRowPresentation: Equatable, Sendable {
  let id: UUID
  let priority: Int
  let title: String
  let detail: String
  let presetTitle: String
  let isEnabled: Bool
  let enabledText: String
  let rowAccessibilityLabel: String
  let rowIdentifier: String
  let toggleIdentifier: String
  let toggleAccessibilityLabel: String
  let presetIdentifier: String
  let editAction: SmartEQActionPresentation
  let deleteAction: SmartEQActionPresentation
  let upAction: SmartEQActionPresentation
  let downAction: SmartEQActionPresentation
}

struct SmartEQMappingEditorPresentation: Equatable, Sendable {
  let title: String
  let label: String
  let field: SmartEQMatchField
  let fieldOptions: [SmartEQFieldOptionPresentation]
  let keyword: String
  let preset: SmartEQPresetReference
  let presetOptions: [SmartEQPresetOptionPresentation]
  let isEnabled: Bool
  let errorText: String?
  let saveAction: SmartEQActionPresentation
  let cancelAction: SmartEQActionPresentation
  let editorIdentifier: String
  let labelFieldIdentifier: String
  let fieldPickerIdentifier: String
  let keywordFieldIdentifier: String
  let presetPickerIdentifier: String
  let enabledToggleIdentifier: String
  let errorIdentifier: String
}

struct SmartEQMappingsPresentation: Equatable, Sendable {
  let title: String
  let subtitle: String
  let privacyNote: String
  let accessibilityLabel: String
  let accessibilityIdentifier: String
  let rows: [SmartEQMappingRowPresentation]
  let emptyText: String
  let addAction: SmartEQActionPresentation
  let defaultsAction: SmartEQActionPresentation
  let closeAction: SmartEQActionPresentation
  let storeErrorText: String?
  let privacyIdentifier: String
  let subtitleIdentifier: String
  let emptyIdentifier: String
  let editor: SmartEQMappingEditorPresentation?

  static func make(
    configuration: SmartEQConfiguration,
    customPresets: [CustomEQPreset],
    draft: SmartEQMappingEditorDraft?,
    editorError: SmartEQMappingValidationError?,
    storeError: String?,
    isQuieting: Bool = false
  ) -> SmartEQMappingsPresentation {
    let ordered = SmartEQPriority.normalize(configuration.mappings)
    let rows = ordered.enumerated().map { index, rule -> SmartEQMappingRowPresentation in
      let title = rule.label ?? L10n.smartEQMappingsRowDefaultTitle(index + 1)
      let detail: String
      if rule.field == .appBundleID {
        detail = L10n.smartEQMappingRuleAppDetail(rule.keyword)
      } else {
        detail = L10n.smartEQMappingRuleDetail(
          field: rule.field.displayName, keyword: rule.keyword)
      }
      let presetTitle =
        rule.preset.displayName(customPresets: customPresets)
        ?? L10n.smartEQMappingsUnavailablePreset
      let stateText = rule.enabled ? L10n.smartEQMappingsEnabled : L10n.smartEQMappingsDisabled
      let id = rule.id.uuidString
      return SmartEQMappingRowPresentation(
        id: rule.id,
        priority: rule.priority,
        title: title,
        detail: detail,
        presetTitle: presetTitle,
        isEnabled: rule.enabled,
        enabledText: stateText,
        rowAccessibilityLabel: "\(title), \(detail), \(presetTitle), \(stateText)",
        rowIdentifier: "smartEQ.mapping.row.\(id)",
        toggleIdentifier: "smartEQ.mapping.toggle.\(id)",
        toggleAccessibilityLabel: L10n.smartEQMappingToggleLabel(title),
        presetIdentifier: "smartEQ.mapping.preset.\(id)",
        editAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingEdit,
          help: L10n.smartEQMappingEditHelp(title),
          systemImage: "pencil",
          accessibilityIdentifier: "smartEQ.mapping.edit.\(id)",
          isEnabled: !isQuieting,
          showsProgress: false
        ),
        deleteAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingDelete,
          help: L10n.smartEQMappingDeleteHelp(title),
          systemImage: "trash",
          accessibilityIdentifier: "smartEQ.mapping.delete.\(id)",
          isEnabled: !isQuieting,
          showsProgress: false
        ),
        upAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingMoveUp,
          help: L10n.smartEQMappingPriorityUpHelp,
          systemImage: "arrow.up",
          accessibilityIdentifier: "smartEQ.mapping.up.\(id)",
          isEnabled: !isQuieting && index > 0,
          showsProgress: false
        ),
        downAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingMoveDown,
          help: L10n.smartEQMappingPriorityDownHelp,
          systemImage: "arrow.down",
          accessibilityIdentifier: "smartEQ.mapping.down.\(id)",
          isEnabled: !isQuieting && index + 1 < ordered.count,
          showsProgress: false
        )
      )
    }

    let editor: SmartEQMappingEditorPresentation?
    if let draft {
      let fieldOptions = SmartEQMatchField.allCases.map { field in
        SmartEQFieldOptionPresentation(
          field: field,
          id: field.rawValue,
          title: field.displayName,
          isSelected: draft.field == field,
          accessibilityIdentifier: "smartEQ.mapping.editor.field.\(field.rawValue)"
        )
      }
      let presetOptions = presetOptions(
        selected: draft.preset,
        customPresets: customPresets,
        identifierPrefix: "smartEQ.mapping.editor.preset"
      )
      editor = SmartEQMappingEditorPresentation(
        title: L10n.string(
          draft.editingRuleID == nil
            ? L10n.smartEQMappingEditorTitleNewKey
            : L10n.smartEQMappingEditorTitleEditKey),
        label: draft.label,
        field: draft.field,
        fieldOptions: fieldOptions,
        keyword: draft.keyword,
        preset: draft.preset,
        presetOptions: presetOptions,
        isEnabled: draft.enabled,
        errorText: editorError?.message,
        saveAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingEditorSave,
          help: L10n.smartEQMappingEditorSaveHelp,
          systemImage: "checkmark",
          accessibilityIdentifier: "smartEQ.mapping.saveButton",
          isEnabled: !isQuieting,
          showsProgress: false
        ),
        cancelAction: SmartEQActionPresentation(
          title: L10n.smartEQMappingEditorCancel,
          help: L10n.smartEQMappingEditorCancelHelp,
          systemImage: "xmark",
          accessibilityIdentifier: "smartEQ.mapping.cancelButton",
          isEnabled: true,
          showsProgress: false
        ),
        editorIdentifier: "smartEQ.mapping.editor",
        labelFieldIdentifier: "smartEQ.mapping.labelField",
        fieldPickerIdentifier: "smartEQ.mapping.fieldPicker",
        keywordFieldIdentifier: "smartEQ.mapping.keywordField",
        presetPickerIdentifier: "smartEQ.mapping.presetPicker",
        enabledToggleIdentifier: "smartEQ.mapping.enabledToggle",
        errorIdentifier: "smartEQ.mapping.error"
      )
    } else {
      editor = nil
    }

    return SmartEQMappingsPresentation(
      title: L10n.smartEQMappingsTitle,
      subtitle: L10n.smartEQMappingsSubtitle,
      privacyNote: L10n.smartEQMappingsPrivacyNote,
      accessibilityLabel: L10n.smartEQMappingsAccessibilityLabel,
      accessibilityIdentifier: "smartEQ.mappingPanel",
      rows: rows,
      emptyText: L10n.smartEQMappingsEmpty,
      addAction: SmartEQActionPresentation(
        title: L10n.smartEQMappingsAddButton,
        help: L10n.smartEQMappingsAddHelp,
        systemImage: "plus",
        accessibilityIdentifier: "smartEQ.mapping.addButton",
        isEnabled: !isQuieting && editor == nil,
        showsProgress: false
      ),
      defaultsAction: SmartEQActionPresentation(
        title: L10n.smartEQMappingsDefaultsButton,
        help: L10n.smartEQMappingsDefaultsHelp,
        systemImage: "wand.and.stars",
        accessibilityIdentifier: "smartEQ.mapping.defaultsButton",
        isEnabled: !isQuieting && editor == nil,
        showsProgress: false
      ),
      closeAction: SmartEQActionPresentation(
        title: L10n.smartEQMappingsCloseButton,
        help: L10n.smartEQMappingsCloseHelp,
        systemImage: "xmark",
        accessibilityIdentifier: "smartEQ.mapping.closeButton",
        isEnabled: true,
        showsProgress: false
      ),
      storeErrorText: storeError.map { L10n.smartEQMappingsStoreError($0) },
      privacyIdentifier: "smartEQ.mapping.privacyNote",
      subtitleIdentifier: "smartEQ.mapping.subtitle",
      emptyIdentifier: "smartEQ.mapping.empty",
      editor: editor
    )
  }

  static func presetOptions(
    selected: SmartEQPresetReference,
    customPresets: [CustomEQPreset],
    identifierPrefix: String
  ) -> [SmartEQPresetOptionPresentation] {
    let selectedResolved = selected.resolve(customPresets: customPresets)
    var options: [SmartEQPresetOptionPresentation] = []
    for builtIn in BuiltInEQPreset.allCases {
      let reference = SmartEQPresetReference.builtIn(builtIn.rawValue)
      let isSelected = selected == reference || selectedResolved == .builtIn(builtIn)
      options.append(
        SmartEQPresetOptionPresentation(
          id: "builtin.\(builtIn.rawValue)",
          title: builtIn.displayName,
          reference: reference,
          isSelected: isSelected,
          accessibilityIdentifier: "\(identifierPrefix).\(builtIn.rawValue)"
        ))
    }
    for custom in customPresets {
      let reference = SmartEQPresetReference.custom(id: custom.id, name: custom.name)
      let isSelected = selected == reference || selectedResolved == .custom(custom)
      options.append(
        SmartEQPresetOptionPresentation(
          id: "custom.\(custom.id.uuidString)",
          title: custom.name,
          reference: reference,
          isSelected: isSelected,
          accessibilityIdentifier: "\(identifierPrefix).\(custom.id.uuidString)"
        ))
    }
    return options
  }
}
