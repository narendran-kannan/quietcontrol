import AppKit
import SwiftUI

/// Global hotkeys settings sheet: enable toggle, per-action shortcut display,
/// record/clear controls, reset to defaults, and local persistence/registration
/// errors. All state lives in `AppModel` (no view-local `@State` macros; CLT
/// builds lack the SwiftUI macro plugin). No real hotkeys are registered by
/// unit tests because explicit test initializers inject a no-op registrar.
struct HotkeysView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.hotkeysPresentation
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "keyboard")
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(presentation.title)
            .font(.headline)
          Text(presentation.subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(presentation.closeTitle) {
          model.dismissHotkeys()
        }
        .accessibilityLabel(Text(presentation.closeTitle))
        .accessibilityHint(Text(presentation.closeHelp))
        .accessibilityIdentifier(presentation.closeIdentifier)
      }

      Toggle(
        isOn: Binding(
          get: { model.hotkeyConfiguration.isEnabled },
          set: { model.setHotkeysEnabled($0) }
        )
      ) {
        HStack(spacing: 6) {
          Text(presentation.toggleTitle)
            .font(.callout)
          Text(presentation.toggleStateText)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      }
      .toggleStyle(.switch)
      .controlSize(.small)
      .help(presentation.toggleHelp)
      .accessibilityLabel(Text(presentation.toggleTitle))
      .accessibilityHint(Text(presentation.toggleHelp))
      .accessibilityIdentifier(presentation.toggleIdentifier)

      Text(presentation.summaryText)
        .font(.caption)
        .foregroundStyle(presentation.summaryIsError ? Color.red : Color.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(presentation.summaryIdentifier)

      if let storeError = presentation.storeErrorText {
        Text(storeError)
          .font(.caption2)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.storeErrorIdentifier)
      }

      if let actionError = presentation.actionErrorText {
        Text(actionError)
          .font(.caption2)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.actionErrorIdentifier)
      }

      if let prompt = presentation.recordingPrompt {
        Text(prompt)
          .font(.caption)
          .foregroundStyle(.primary)
          .padding(6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            Color.accentColor.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
          )
          .accessibilityIdentifier(presentation.recordingPromptIdentifier)
        HotkeysKeyMonitorView(model: model)
          .frame(width: 0, height: 0)
          .accessibilityHidden(true)
      }

      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(presentation.rows, id: \.action) { row in
            HotkeyRowView(model: model, row: row)
          }
        }
        .padding(.trailing, 2)
      }

      HStack(spacing: 8) {
        Button(presentation.resetTitle) {
          model.resetHotkeyDefaults()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .help(presentation.resetHelp)
        .accessibilityHint(Text(presentation.resetHelp))
        .accessibilityIdentifier(presentation.resetIdentifier)

        Spacer(minLength: 4)

        Text(L10n.hotkeysPersistenceNote)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(14)
    .frame(width: 420, height: 460)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }
}

private struct HotkeyRowView: View {
  let model: AppModel
  let row: HotkeyRowPresentation

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        VStack(alignment: .leading, spacing: 1) {
          Text(row.title)
            .font(.callout.weight(.medium))
          Text(row.detail)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Text(row.shortcutText)
          .font(.callout.monospaced())
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
          )
          .accessibilityIdentifier(row.shortcutIdentifier)
      }

      HStack(spacing: 6) {
        Button(row.recordTitle) {
          model.beginHotkeyRecording(row.action)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .help(row.recordHelp)
        .accessibilityLabel(Text(row.recordTitle))
        .accessibilityHint(Text(row.recordHelp))
        .accessibilityIdentifier(row.recordIdentifier)

        Button(row.clearTitle) {
          model.clearHotkey(row.action)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!row.hasShortcut)
        .help(row.clearHelp)
        .accessibilityHint(Text(row.clearHelp))
        .accessibilityIdentifier(row.clearIdentifier)

        Spacer(minLength: 4)

        Text(row.statusText)
          .font(.caption2)
          .foregroundStyle(row.statusIsError ? Color.red : Color.secondary)
          .lineLimit(2)
          .multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(row.statusIdentifier)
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
    .accessibilityIdentifier(row.rowIdentifier)
  }
}

/// Local key monitor active only while the user is recording a shortcut in the
/// Hotkeys sheet. Escape cancels; other keys are converted into a validated
/// `HotkeyShortcut` through `AppModel` and consumed.
private struct HotkeysKeyMonitorView: NSViewRepresentable {
  let model: AppModel

  func makeCoordinator() -> Coordinator {
    Coordinator(model: model)
  }

  func makeNSView(context: Context) -> NSView {
    context.coordinator.start()
    return NSView(frame: .zero)
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    context.coordinator.model = model
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.stop()
  }

  @MainActor
  final class Coordinator {
    var model: AppModel
    private var monitor: Any?

    init(model: AppModel) {
      self.model = model
    }

    func start() {
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
        guard let self else { return event }
        if event.keyCode == 53 {
          self.model.cancelHotkeyRecording()
          return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers = HotkeyModifiers()
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        self.model.captureHotkey(
          keyCode: UInt32(event.keyCode),
          modifiers: modifiers
        )
        return nil
      }
    }

    func stop() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }
  }
}
