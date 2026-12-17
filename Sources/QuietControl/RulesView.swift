import Foundation
import SwiftUI

/// Rules sheet: list of context rules with enable toggles, deterministic
/// priority up/down, edit/test/delete, templates, custom rule editor, and the
/// in-memory redacted activity log. All state lives in `AppModel` (CLT builds
/// lack the SwiftUI macro plugin for view-local `@State`). Views never import
/// CoreBluetooth/BmapBLE/CoreAudio.
struct RulesView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.rulesPresentation
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "sparkles")
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.headline)
        Spacer(minLength: 4)
        Button(L10n.rulesCloseButton) {
          if presentation.editor != nil {
            model.cancelRuleEditor()
          } else {
            model.dismissRules()
          }
        }
        .accessibilityLabel(Text(L10n.rulesCloseButton))
        .accessibilityHint(Text(L10n.rulesCloseHelp))
        .accessibilityIdentifier("rules.closeButton")
      }

      if let storeError = presentation.storeErrorText {
        Text(storeError)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("rules.storeError")
      }

      if let edit = presentation.editor {
        RuleEditorView(model: model, presentation: edit)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            templateSection(presentation)
            ruleListSection(presentation)
            activitySection(presentation)
          }
          .padding(.trailing, 2)
        }
      }
    }
    .padding(14)
    .frame(width: 430, height: 560)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }

  private func templateSection(_ presentation: RulesPresentation) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(presentation.templatesTitle)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 6),
          GridItem(.flexible(), spacing: 6),
        ],
        spacing: 6
      ) {
        ForEach(presentation.templates, id: \.template) { item in
          Button {
            _ = model.addRuleFromTemplate(item.template)
          } label: {
            HStack(alignment: .top, spacing: 6) {
              Image(systemName: item.systemImage)
                .font(.caption)
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                  .font(.caption.weight(.medium))
                  .lineLimit(2)
                  .fixedSize(horizontal: false, vertical: true)
                Text(item.detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
                  .fixedSize(horizontal: false, vertical: true)
              }
              Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(7)
            .background(
              Color.primary.opacity(0.04),
              in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          }
          .buttonStyle(.plain)
          .help(item.detail)
          .accessibilityLabel(Text(item.title))
          .accessibilityHint(Text(item.detail))
          .accessibilityIdentifier(item.identifier)
        }
      }

      HStack(spacing: 8) {
        Button {
          model.presentNewRuleEditor()
        } label: {
          Label(presentation.addAction.title, systemImage: presentation.addAction.systemImage)
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .help(presentation.addAction.help)
        .accessibilityLabel(Text(presentation.addAction.title))
        .accessibilityHint(Text(presentation.addAction.help))
        .accessibilityIdentifier(presentation.addAction.accessibilityIdentifier)

        Spacer(minLength: 0)
      }
    }
  }

  private func ruleListSection(_ presentation: RulesPresentation) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(presentation.listTitle)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)

      if let focusNote = presentation.focusNote {
        Text(focusNote)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("rules.focusNote")
      }

      if presentation.rows.isEmpty {
        Text(presentation.emptyText)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("rules.empty")
      } else {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(presentation.rows, id: \.id) { row in
            RuleRowView(model: model, row: row)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rules.list")
      }
    }
  }

  private func activitySection(_ presentation: RulesPresentation) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Text(presentation.activityTitle)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        Button(presentation.clearActivityAction.title) {
          model.clearRuleActivity()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.clearActivityAction.isEnabled)
        .help(presentation.clearActivityAction.help)
        .accessibilityLabel(Text(presentation.clearActivityAction.title))
        .accessibilityHint(Text(presentation.clearActivityAction.help))
        .accessibilityIdentifier(presentation.clearActivityAction.accessibilityIdentifier)
      }

      if presentation.activityRows.isEmpty {
        Text(presentation.noActivityText)
          .font(.caption2)
          .foregroundStyle(.secondary)
      } else {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(presentation.activityRows, id: \.id) { row in
            HStack(alignment: .top, spacing: 5) {
              Image(systemName: row.systemImage)
                .font(.caption2)
                .foregroundStyle(row.outcome == .failed ? Color.red : Color.secondary)
                .accessibilityHidden(true)
              Text(row.timestampText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
              Text(row.message)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(row.identifier)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation.activityLogIdentifier)
      }
    }
  }
}

private struct RuleRowView: View {
  let model: AppModel
  let row: RuleRowPresentation

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .top, spacing: 6) {
        Toggle(
          isOn: Binding(
            get: { row.toggleOn },
            set: { model.setRuleEnabled(id: row.id, enabled: $0) }
          )
        ) {
          EmptyView()
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityLabel(Text(row.toggleAccessibilityLabel))
        .accessibilityIdentifier(row.toggleIdentifier)

        VStack(alignment: .leading, spacing: 2) {
          Text(row.title)
            .font(.callout.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
          Text(row.triggerText)
            .font(.caption2)
            .foregroundStyle(.secondary)
          Text(row.actionsText)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        HStack(spacing: 3) {
          Image(systemName: row.statusSystemImage)
            .font(.caption2)
            .foregroundStyle(
              row.status == .active
                ? Color.green : (row.status.isFailed ? Color.red : Color.secondary)
            )
            .accessibilityHidden(true)
          Text(row.statusText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(row.statusIdentifier)
      }

      HStack(spacing: 8) {
        ruleActionButton(row.priorityUpAction) {
          model.moveRuleUp(id: row.id)
        }
        ruleActionButton(row.priorityDownAction) {
          model.moveRuleDown(id: row.id)
        }
        Spacer(minLength: 4)
        ruleActionButton(row.testAction) {
          model.testRule(id: row.id)
        }
        ruleActionButton(row.editAction) {
          model.presentRulesEditor(ruleID: row.id)
        }
        ruleActionButton(row.deleteAction) {
          model.deleteRule(id: row.id)
        }
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.035),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(row.accessibilityLabel))
    .accessibilityValue(Text(row.accessibilityValue))
    .accessibilityIdentifier(row.rowIdentifier)
  }

  private func ruleActionButton(
    _ action: RuleActionPresentation,
    perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      Image(systemName: action.systemImage)
        .font(.caption)
        .accessibilityHidden(true)
    }
    .buttonStyle(.borderless)
    .controlSize(.small)
    .disabled(!action.isEnabled)
    .help(action.help)
    .accessibilityLabel(Text(action.title))
    .accessibilityHint(Text(action.help))
    .accessibilityIdentifier(action.accessibilityIdentifier)
  }
}

private struct RuleTriggerOptionButton: View {
  let option: RuleTriggerOptionPresentation
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: option.isSelected ? "checkmark.circle.fill" : "circle")
          .font(.caption)
          .accessibilityHidden(true)
        Image(systemName: option.systemImage)
          .font(.caption)
          .accessibilityHidden(true)
        Text(option.title)
          .font(.caption)
          .lineLimit(1)
        if let reason = option.disabledReason {
          Text(reason)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 3)
      .padding(.horizontal, 5)
      .background(
        background,
        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(!option.isSupported)
    .opacity(option.isSupported ? 1 : 0.55)
    .accessibilityLabel(Text(option.title))
    .accessibilityHint(Text(option.disabledReason ?? ""))
    .accessibilityIdentifier(option.identifier)
  }

  private var background: Color {
    option.isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.035)
  }
}

private struct RuleEditorView: View {
  let model: AppModel
  let presentation: RuleEditorPresentation

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        Text(presentation.title)
          .font(.callout.weight(.semibold))

        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.ruleEditorNameLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          TextField(
            L10n.ruleEditorNamePlaceholder,
            text: Binding(
              get: { model.ruleEditorDraft?.name ?? "" },
              set: { model.setRuleEditorName($0) }
            )
          )
          .textFieldStyle(.roundedBorder)
          .accessibilityLabel(Text(L10n.ruleEditorNameLabel))
          .accessibilityIdentifier(presentation.nameFieldIdentifier)
        }

        Toggle(
          isOn: Binding(
            get: { model.ruleEditorDraft?.enabled ?? true },
            set: { model.setRuleEditorEnabled($0) }
          )
        ) {
          Text(L10n.ruleEditorEnabledLabel)
            .font(.caption)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityIdentifier(presentation.enabledToggleIdentifier)

        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.ruleEditorTriggerLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          VStack(alignment: .leading, spacing: 4) {
            ForEach(presentation.triggerOptions, id: \.kind) { option in
              RuleTriggerOptionButton(option: option) {
                model.setRuleEditorTriggerKind(option.kind)
              }
            }
          }
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier(presentation.triggerPickerIdentifier)
          if let focusNote = presentation.focusNote {
            Text(focusNote)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        if presentation.showsAppFields {
          appFields
        }

        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.ruleEditorModeLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          Picker(
            L10n.ruleEditorModeLabel,
            selection: Binding(
              get: { model.ruleEditorDraft?.listeningMode },
              set: { model.setRuleEditorListeningMode($0) }
            )
          ) {
            Text(L10n.ruleActionNone).tag(nil as RuleListeningMode?)
            Text(L10n.listeningModeQuietTitle).tag(Optional(RuleListeningMode.quiet))
            Text(L10n.listeningModeAwareTitle).tag(Optional(RuleListeningMode.aware))
            Text(L10n.listeningModeImmersionTitle).tag(Optional(RuleListeningMode.immersion))
          }
          .pickerStyle(.menu)
          .accessibilityIdentifier(presentation.modePickerIdentifier)
        }

        if presentation.showsImmersivePicker {
          VStack(alignment: .leading, spacing: 4) {
            Text(L10n.ruleEditorImmersiveLabel)
              .font(.caption)
              .foregroundStyle(.secondary)
            Picker(
              L10n.ruleEditorImmersiveLabel,
              selection: Binding(
                get: { model.ruleEditorDraft?.immersive },
                set: { model.setRuleEditorImmersive($0) }
              )
            ) {
              Text(L10n.ruleActionNone).tag(nil as RuleImmersiveTarget?)
              Text(L10n.immersiveStill).tag(Optional(RuleImmersiveTarget.still))
              Text(L10n.immersiveMotion).tag(Optional(RuleImmersiveTarget.motion))
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(presentation.immersivePickerIdentifier)
          }
        }

        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.ruleEditorEQLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          Picker(
            L10n.ruleEditorEQLabel,
            selection: Binding(
              get: { model.ruleEditorDraft?.eqPreset },
              set: { model.setRuleEditorEQPreset($0) }
            )
          ) {
            Text(L10n.ruleActionNone).tag(nil as RuleEQPreset?)
            ForEach(BuiltInEQPreset.allCases, id: \.rawValue) { preset in
              Text(preset.displayName).tag(
                Optional(RuleEQPreset.builtIn(preset.rawValue)))
            }
            ForEach(model.customEQPresets, id: \.id) { preset in
              Text(preset.name).tag(Optional(RuleEQPreset.custom(preset.id)))
            }
          }
          .pickerStyle(.menu)
          .accessibilityIdentifier(presentation.eqPickerIdentifier)
        }

        Toggle(
          isOn: Binding(
            get: { model.ruleEditorDraft?.restoreOnEnd ?? true },
            set: { model.setRuleEditorRestoreOnEnd($0) }
          )
        ) {
          Text(L10n.ruleEditorRestoreLabel)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .help(L10n.ruleEditorRestoreHelp)
        .accessibilityHint(Text(L10n.ruleEditorRestoreHelp))
        .accessibilityIdentifier(presentation.restoreToggleIdentifier)

        if let errorText = presentation.errorText {
          Text(errorText)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(presentation.errorIdentifier)
        }

        HStack(spacing: 8) {
          Button {
            model.testRuleEditor()
          } label: {
            Label(
              presentation.testAction.title, systemImage: presentation.testAction.systemImage)
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .font(.caption)
          .help(presentation.testAction.help)
          .accessibilityLabel(Text(presentation.testAction.title))
          .accessibilityHint(Text(presentation.testAction.help))
          .accessibilityIdentifier(presentation.testAction.accessibilityIdentifier)

          Spacer(minLength: 4)

          Button(presentation.cancelAction.title) {
            model.cancelRuleEditor()
          }
          .keyboardShortcut(.cancelAction)
          .accessibilityLabel(Text(presentation.cancelAction.title))
          .accessibilityHint(Text(presentation.cancelAction.help))
          .accessibilityIdentifier(presentation.cancelAction.accessibilityIdentifier)

          Button(presentation.saveAction.title) {
            model.saveRuleEditor()
          }
          .keyboardShortcut(.defaultAction)
          .accessibilityLabel(Text(presentation.saveAction.title))
          .accessibilityHint(Text(presentation.saveAction.help))
          .accessibilityIdentifier(presentation.saveAction.accessibilityIdentifier)
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("rules.editor")
  }

  private var appFields: some View {
    VStack(alignment: .leading, spacing: 6) {
      VStack(alignment: .leading, spacing: 3) {
        Text(L10n.ruleEditorAppBundleIDLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        TextField(
          L10n.ruleEditorAppBundleIDPlaceholder,
          text: Binding(
            get: { model.ruleEditorDraft?.appBundleID ?? "" },
            set: { model.setRuleEditorAppBundleID($0) }
          )
        )
        .textFieldStyle(.roundedBorder)
        .accessibilityLabel(Text(L10n.ruleEditorAppBundleIDLabel))
        .accessibilityIdentifier(presentation.bundleIDFieldIdentifier)
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(L10n.ruleEditorAppNameLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        TextField(
          L10n.ruleEditorAppNamePlaceholder,
          text: Binding(
            get: { model.ruleEditorDraft?.appName ?? "" },
            set: { model.setRuleEditorAppName($0) }
          )
        )
        .textFieldStyle(.roundedBorder)
        .accessibilityLabel(Text(L10n.ruleEditorAppNameLabel))
        .accessibilityIdentifier(presentation.appNameFieldIdentifier)
      }
      if presentation.runningApps.isEmpty {
        Text(L10n.ruleEditorNoRunningApps)
          .font(.caption2)
          .foregroundStyle(.secondary)
      } else {
        Menu {
          ForEach(presentation.runningApps, id: \.bundleID) { app in
            Button("\(app.name) — \(app.bundleID)") {
              model.setRuleEditorRunningApp(app)
            }
          }
        } label: {
          Label(L10n.ruleEditorPickRunningAppTitle, systemImage: "app.badge")
            .font(.caption)
        }
        .accessibilityLabel(Text(L10n.ruleEditorPickRunningAppTitle))
        .accessibilityIdentifier(presentation.pickRunningAppIdentifier)
      }
    }
  }
}
