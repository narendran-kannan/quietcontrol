import SwiftUI

/// Connection settings/diagnostics sheet (QC-24): opt-in Classic RFCOMM
/// fallback toggle (off by default), trade-off explanation, active transport
/// and last fallback failure diagnostics, and explicit "Connect via Classic".
/// All state lives in `AppModel` (CLT builds lack SwiftUI @State macros); views
/// never import CoreBluetooth/IOBluetooth/BmapBLE/BmapRFCOMM.
struct ConnectionSettingsView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.connectionSettingsPresentation
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "antenna.radiowaves.left.and.right")
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(presentation.title)
            .font(.headline)
          Text(presentation.subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("connection.subtitle")
        }
        Spacer(minLength: 4)
        Button(presentation.closeTitle) {
          model.dismissConnectionSettings()
        }
        .help(presentation.closeHelp)
        .accessibilityLabel(Text(presentation.closeTitle))
        .accessibilityHint(Text(presentation.closeHelp))
        .accessibilityIdentifier(presentation.closeIdentifier)
      }

      Toggle(
        isOn: Binding(
          get: { model.connectionSettingsPresentation.isFallbackEnabled },
          set: { newValue in
            Task { await model.setClassicFallbackEnabled(newValue) }
          }
        )
      ) {
        HStack(spacing: 6) {
          Text(presentation.toggleTitle)
            .font(.callout)
          Text(presentation.toggleStateText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("connection.classicFallbackState")
        }
      }
      .toggleStyle(.switch)
      .controlSize(.small)
      .disabled(!presentation.isToggleEnabled)
      .help(presentation.toggleHelp)
      .accessibilityLabel(Text(presentation.toggleTitle))
      .accessibilityHint(Text(presentation.toggleHelp))
      .accessibilityValue(Text(presentation.toggleStateText))
      .accessibilityIdentifier(presentation.toggleIdentifier)

      Text(presentation.tradeoffNote)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("connection.tradeoffNote")

      Text(presentation.persistenceNote)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(presentation.persistenceIdentifier)

      if let storeError = presentation.storeErrorText {
        Text(storeError)
          .font(.caption2)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.storeErrorIdentifier)
      }

      Divider()

      VStack(alignment: .leading, spacing: 6) {
        Text(presentation.diagnosticsTitle)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("connection.diagnostics.title")

        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(presentation.activeTransportLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer(minLength: 4)
          Text(presentation.activeTransportText)
            .font(.caption.weight(.medium))
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(presentation.activeTransportIdentifier)
        }

        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(presentation.lastFallbackFailureLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer(minLength: 4)
          Text(presentation.lastFallbackFailureText)
            .font(.caption.weight(.medium))
            .foregroundStyle(presentation.hasFallbackFailure ? Color.red : Color.secondary)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(presentation.lastFallbackFailureIdentifier)
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        Color.primary.opacity(0.04),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("connection.diagnostics")

      Divider()

      Text(presentation.explicitNote)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("connection.explicitNote")

      HStack(spacing: 8) {
        Button {
          Task { await model.connectViaClassic() }
        } label: {
          Label(presentation.connectViaClassicTitle, systemImage: "link")
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.isConnectViaClassicEnabled)
        .help(presentation.connectViaClassicHelp)
        .accessibilityLabel(Text(presentation.connectViaClassicTitle))
        .accessibilityHint(Text(presentation.connectViaClassicHelp))
        .accessibilityIdentifier(presentation.connectViaClassicIdentifier)

        Spacer(minLength: 4)
      }
    }
    .padding(14)
    .frame(width: 430, height: 480)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }
}
