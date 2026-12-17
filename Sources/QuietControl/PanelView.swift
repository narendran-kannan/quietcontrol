import BmapCore
import BmapSession
import SwiftUI

/// Root panel shown by the menu-bar item (~340 pt wide, system material).
///
/// Layout: header (device/status) → scrollable onboarding + placeholder
/// sections → footer (Launch at Login toggle + state, repo link, version,
/// About, Quit). Every state produces visible onboarding copy, so the panel is
/// never blank. Panel open/close hooks are driven by `MenuBarController`'s
/// popover delegate so programmatic opens (URL `status` / CLI `show`) and
/// menu-bar clicks share the same lifecycle path.
struct PanelView: View {
  let model: AppModel

  var body: some View {
    VStack(spacing: 0) {
      HeaderView(model: model)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          OnboardingCardView(presentation: model.onboarding)
          ListeningModeSectionView(
            presentation: model.listeningMode,
            immersive: model.immersiveAudio,
            onSelect: { preset in
              Task { await model.selectListeningMode(preset) }
            },
            onRefresh: {
              Task { await model.refreshMode() }
            },
            onRetry: {
              Task { await model.retryListeningMode() }
            },
            onCancelError: {
              model.dismissModeError()
            },
            onImmersiveSelect: { target in
              Task { await model.setImmersive(target) }
            },
            onImmersiveRetry: {
              Task { await model.retryImmersiveSet() }
            },
            onImmersiveCancel: {
              model.dismissImmersiveError()
            }
          )
          SoundSectionView(model: model)
          AudioSourcesSectionView(
            presentation: model.audioSources,
            onRefresh: {
              Task { await model.refreshAudioSources() }
            },
            onSwitch: { address in
              Task { await model.switchAudioSource(to: address) }
            },
            onConfirmPrompt: {
              Task { await model.confirmAudioSourceSwitchPrompt() }
            },
            onCancelPrompt: {
              model.cancelAudioSourceSwitchPrompt()
            },
            onStopWaiting: {
              Task { await model.stopWaitingForAudioSourceSwitch() }
            },
            onRetry: {
              Task { await model.retryAudioSourceSwitch() }
            },
            onDismissError: {
              model.cancelAudioSourceSwitchError()
            },
            onPairNewDevice: {
              Task { await model.startPairing() }
            },
            onCancelPairing: {
              Task { await model.cancelPairing() }
            },
            onRetryPairing: {
              Task { await model.retryPairing() }
            },
            onDismissPairingError: {
              model.dismissPairingError()
            },
            onMacAudioRefresh: {
              Task { await model.refreshMacAudio() }
            },
            onMacAudioUseThisMac: {
              Task { await model.useThisMac() }
            },
            onMacAudioCancel: {
              Task { await model.cancelMacAudioRecovery() }
            },
            onMacAudioRetry: {
              Task { await model.retryMacAudio() }
            },
            onMacAudioOpenBluetoothSettings: {
              model.openBluetoothSettings()
            }
          )
          ForEach(model.placeholders, id: \.id) { section in
            PlaceholderSectionView(section: section)
          }
        }
        .padding(14)
      }
      Divider()
      FooterView(model: model)
    }
    // AppKit popover/MenuBarExtra sizes its window from the root view's
    // minimum height, so a flexible ScrollView collapses to a sliver. A fixed
    // height keeps the header, Listening Mode rows + Immersive Audio control,
    // and footer usable while longer content (Sound/Audio Sources) scrolls
    // inside the remaining space.
    .frame(width: 340, height: 620)
    .background(.regularMaterial)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(L10n.panelAccessibilityLabel))
    .accessibilityIdentifier("panel.root")
    .sheet(
      isPresented: Binding(
        get: { model.showingAbout },
        set: { model.setAboutPresented($0) }
      )
    ) {
      AboutView(model: model, onClose: { model.dismissAbout() })
    }
  }
}

/// Device/status header bound to the mirrored `SessionState`/`DeviceInfo` and
/// battery read model. Actions dispatch through `AppModel` only; views never
/// touch CoreBluetooth/BmapBLE.
struct HeaderView: View {
  let model: AppModel

  var body: some View {
    let header = model.header
    let battery = header.battery
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 10) {
        ZStack {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .frame(width: 36, height: 36)
          if header.showsProgress {
            ProgressView()
              .controlSize(.small)
              .accessibilityLabel(Text(L10n.onboardingProgressAccessibilityLabel))
          } else {
            Image(systemName: header.systemImage)
              .font(.title3)
              .accessibilityHidden(true)
          }
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(header.title)
            .font(.headline)
            .lineLimit(2)
            .truncationMode(.tail)
            .help(header.fullTitle)
            .accessibilityLabel(Text(header.accessibilityLabel))
            .accessibilityIdentifier("header.deviceName")
          Text(header.subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("header.statusDetail")
        }

        Spacer(minLength: 4)

        VStack(alignment: .trailing, spacing: 4) {
          Text(header.status)
            .font(.caption.weight(.medium))
            .foregroundStyle(header.showsDisconnect ? Color.green : Color.secondary)
            .lineLimit(3)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("header.status")

          HStack(spacing: 4) {
            Image(systemName: battery.systemImage)
              .font(.caption)
              .accessibilityHidden(true)
            Text(battery.valueText)
              .font(.caption.monospacedDigit().weight(.semibold))
          }
          .foregroundStyle(
            battery.isLow ? Color.red : (battery.isStale ? Color.secondary : Color.primary)
          )
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Color.primary.opacity(0.06), in: Capsule())
          .opacity(battery.isStale ? 0.7 : 1)
          .help(battery.helpText)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(battery.accessibilityLabel))
          // Retained for existing automation/VoiceOver; QC-20's canonical
          // aggregate identifier is exposed through BatteryPresentation.
          .accessibilityIdentifier("header.battery")

          if let caption = battery.caption {
            Text(caption)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(2)
              .multilineTextAlignment(.trailing)
              .accessibilityIdentifier("header.batteryStatus")
          }
        }
      }

      // QC-20: compact per-component earbuds row (Right / Left / Case) and
      // accurate cable indicator only when the device uses component battery
      // and the state is fresh/known. Headphones keep the single pill above.
      if battery.showsComponents, !battery.components.isEmpty {
        HStack(spacing: 6) {
          ForEach(battery.components, id: \.component) { component in
            HStack(spacing: 3) {
              Image(systemName: component.systemImage)
                .font(.caption2)
                .accessibilityHidden(true)
              Text(component.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
              Text(component.valueText)
                .font(.caption2.monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(
              component.isLow ? Color.red : (component.isStale ? Color.secondary : Color.primary)
            )
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .opacity(component.isStale ? 0.7 : 1)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .help(component.helpText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(component.accessibilityLabel))
            .accessibilityIdentifier(component.accessibilityIdentifier)
          }
          Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("battery.components")
      }

      if let charging = battery.charging {
        HStack(spacing: 4) {
          Image(systemName: charging.systemImage)
            .font(.caption2)
            .accessibilityHidden(true)
          Text(charging.text)
            .font(.caption2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityLabel(Text(charging.accessibilityLabel))
            .accessibilityIdentifier(charging.accessibilityIdentifier)
        }
        .foregroundStyle(.secondary)
        .help(charging.helpText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(charging.accessibilityLabel))
        .accessibilityIdentifier(charging.containerAccessibilityIdentifier)
      }

      if !header.actions.isEmpty {
        HStack(spacing: 6) {
          ForEach(header.actions, id: \.kind) { action in
            Button {
              perform(action.kind)
            } label: {
              HStack(spacing: 4) {
                if action.showsProgress {
                  ProgressView()
                    .controlSize(.mini)
                    .accessibilityHidden(true)
                } else if let systemImage = action.systemImage {
                  Image(systemName: systemImage)
                    .accessibilityHidden(true)
                }
                Text(action.title)
                  .lineLimit(1)
              }
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!action.isEnabled)
            .help(action.help)
            .accessibilityLabel(Text(action.title))
            .accessibilityHint(Text(action.help))
            .accessibilityIdentifier(action.accessibilityIdentifier)
          }
          Spacer(minLength: 0)
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("panel.header")
  }

  private func perform(_ kind: HeaderActionKind) {
    switch kind {
    case .connect:
      Task { await model.connect() }
    case .retry:
      Task { await model.retry() }
    case .cancel:
      Task { await model.cancelConnection() }
    case .disconnect:
      Task { await model.disconnect() }
    case .refresh:
      Task { await model.refreshBatteryAndCharging() }
    case .openBluetoothSettings:
      model.openBluetoothSettings()
    }
  }
}

/// Onboarding/permission card derived from `OnboardingPresentation`.
///
/// Informational only: state-specific actions live in the header so the same
/// Connect/Retry/Cancel/Open Bluetooth Settings controls are not duplicated or
/// contradicted between header and card.
struct OnboardingCardView: View {
  let presentation: OnboardingPresentation

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 10) {
        if presentation.showsProgress {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel(Text(L10n.onboardingProgressAccessibilityLabel))
        } else {
          Image(systemName: presentation.systemImage)
            .font(.title3)
            .frame(width: 22)
            .accessibilityHidden(true)
        }

        VStack(alignment: .leading, spacing: 3) {
          Text(presentation.title)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("onboarding.title")
          Text(presentation.message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("onboarding.message")
        }
      }

      if let guidance = presentation.guidance {
        Text(guidance)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("onboarding.guidance")
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.05),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("onboarding.card")
  }
}

/// Listening Mode section (QC-12): Refresh action, three selectable preset
/// rows with icon/title/description/checkmark/spinner, neutral modified/other
/// preset banner, loading/unavailable placeholders, and an inline error row
/// with Retry/Cancel. All actions dispatch through `AppModel`; the view never
/// touches CoreBluetooth/BmapBLE.
struct ListeningModeSectionView: View {
  let presentation: ListeningModePresentation
  let immersive: ImmersiveAudioPresentation
  let onSelect: (ListeningModePreset) -> Void
  let onRefresh: () -> Void
  let onRetry: () -> Void
  let onCancelError: () -> Void
  let onImmersiveSelect: (ImmersiveSpatialTarget) -> Void
  let onImmersiveRetry: () -> Void
  let onImmersiveCancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "waveform")
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.headline)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        Button {
          onRefresh()
        } label: {
          HStack(spacing: 4) {
            if presentation.refresh.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
            } else {
              Image(systemName: presentation.refresh.systemImage)
                .accessibilityHidden(true)
            }
            Text(presentation.refresh.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.refresh.isEnabled)
        .help(presentation.refresh.help)
        .accessibilityLabel(Text(presentation.refresh.title))
        .accessibilityHint(Text(presentation.refresh.help))
        .accessibilityIdentifier(presentation.refresh.accessibilityIdentifier)
      }

      if let statusMessage = presentation.statusMessage {
        HStack(spacing: 6) {
          if presentation.showsLoading {
            ProgressView()
              .controlSize(.mini)
              .accessibilityHidden(true)
          }
          Text(statusMessage)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mode.status")
      }

      ForEach(presentation.rows, id: \.index) { row in
        Button {
          onSelect(row.preset)
        } label: {
          HStack(alignment: .top, spacing: 10) {
            Image(systemName: row.systemImage)
              .font(.callout)
              .frame(width: 22)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(row.title)
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
              Text(row.description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if row.showsCheckmark {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel(Text(L10n.listeningModeConfirmedCheckmark(row.title)))
                .accessibilityIdentifier(row.checkmarkIdentifier)
            } else if row.showsSpinner {
              ProgressView()
                .controlSize(.small)
                .accessibilityLabel(Text(L10n.listeningModeSwitchingSpinner(row.title)))
                .accessibilityIdentifier(row.spinnerIdentifier)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(
            Color.primary.opacity(row.isConfirmed ? 0.08 : 0.035),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )
          .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!row.isEnabled)
        .opacity(row.isEnabled || row.isConfirmed || row.isPending ? 1 : 0.7)
        .accessibilityLabel(Text(row.accessibilityLabel))
        .accessibilityHint(Text(row.accessibilityHint))
        .accessibilityIdentifier(row.accessibilityIdentifier)
      }

      if let banner = presentation.banner {
        HStack(alignment: .top, spacing: 6) {
          Image(systemName: banner.systemImage)
            .font(.caption)
            .accessibilityHidden(true)
          Text(banner.text)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(banner.accessibilityIdentifier)
      }

      if immersive.isVisible {
        ImmersiveAudioControlView(
          presentation: immersive,
          onSelect: onImmersiveSelect,
          onRetry: onImmersiveRetry,
          onCancel: onImmersiveCancel
        )
      }

      if let error = presentation.error {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.message)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
              if let detail = error.detail {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          HStack(spacing: 8) {
            if error.showsRetry {
              Button {
                onRetry()
              } label: {
                Text(error.retryTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .disabled(!error.isRetryEnabled)
              .help(L10n.listeningModeRetryHelp)
              .accessibilityLabel(Text(error.retryTitle))
              .accessibilityHint(Text(L10n.listeningModeRetryHelp))
              .accessibilityIdentifier(error.retryIdentifier)
            }
            if error.showsCancel {
              Button {
                onCancelError()
              } label: {
                Text(error.cancelTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .help(L10n.listeningModeCancelHelp)
              .accessibilityLabel(Text(error.cancelTitle))
              .accessibilityHint(Text(L10n.listeningModeCancelHelp))
              .accessibilityIdentifier(error.cancelIdentifier)
            }
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier("section.listeningMode")
  }
}

/// Still | Motion segmented control shown under the Listening Mode rows only
/// while Immersion is the effective mode (preset Immersion or `0xFF` resolved
/// as modified Immersion). Disabled with “Immersive Audio unavailable” when
/// the device profile gates writes off/unsupported; pending spinner/disabled
/// controls and inline Retry/Cancel errors keep confirmed truthfulness.
struct ImmersiveAudioControlView: View {
  let presentation: ImmersiveAudioPresentation
  let onSelect: (ImmersiveSpatialTarget) -> Void
  let onRetry: () -> Void
  let onCancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: "waveform")
          .font(.caption)
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.caption.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("immersive.title")
        Spacer(minLength: 4)
        if presentation.showsLoading || presentation.isSetting {
          ProgressView()
            .controlSize(.mini)
            .accessibilityHidden(true)
        }
      }

      HStack(spacing: 4) {
        ForEach([presentation.still, presentation.motion], id: \.target) { segment in
          Button {
            onSelect(segment.target)
          } label: {
            HStack(spacing: 4) {
              if segment.showsPendingSpinner {
                ProgressView()
                  .controlSize(.mini)
                  .accessibilityHidden(true)
                  .accessibilityIdentifier(segment.pendingIdentifier)
              } else if segment.isConfirmed {
                Image(systemName: "checkmark.circle.fill")
                  .font(.caption)
                  .accessibilityHidden(true)
              }
              Text(segment.title)
                .font(.callout.weight(segment.isConfirmed ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 24)
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(
              segment.isConfirmed
                ? Color.accentColor.opacity(0.18)
                : Color.primary.opacity(0.04),
              in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
          }
          .buttonStyle(.plain)
          .disabled(!segment.isEnabled)
          .opacity(segment.isEnabled || segment.isConfirmed || segment.isPending ? 1 : 0.65)
          .accessibilityLabel(Text(segment.accessibilityLabel))
          .accessibilityIdentifier(segment.accessibilityIdentifier)
        }
      }
      .padding(3)
      .background(
        Color.primary.opacity(0.04),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .opacity(presentation.isEnabled || presentation.isSetting ? 1 : 0.8)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("immersive.segments")

      if let unavailable = presentation.unavailableText {
        Text(unavailable)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.unavailableIdentifier)
      }

      if let error = presentation.error {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.message)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("immersive.errorMessage")
              if let detail = error.detail {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          HStack(spacing: 8) {
            if error.showsRetry {
              Button {
                onRetry()
              } label: {
                Text(error.retryTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .disabled(!error.isRetryEnabled)
              .help(L10n.immersiveRetryHelp)
              .accessibilityLabel(Text(error.retryTitle))
              .accessibilityHint(Text(L10n.immersiveRetryHelp))
              .accessibilityIdentifier(error.retryIdentifier)
            }
            if error.showsCancel {
              Button {
                onCancel()
              } label: {
                Text(error.cancelTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .help(L10n.immersiveCancelHelp)
              .accessibilityLabel(Text(error.cancelTitle))
              .accessibilityHint(Text(L10n.immersiveCancelHelp))
              .accessibilityIdentifier(error.cancelIdentifier)
            }
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.035),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }
}

/// Sound section (QC-15): 3-band Bass/Mid/Treble EQ sliders with confirmed
/// numeric read-back and separate subtle pending intent, built-in and custom
/// preset pills, Reset Flat, Save Preset sheet, refresh/loading/unavailable/
/// unsupported states, and an inline Retry/Cancel error row. Slider writes are
/// committed only on release; the numeric display always shows the last
/// confirmed hardware value, never an unconfirmed target.
struct SoundSectionView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.sound
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "slider.horizontal.3")
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.headline)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        Button {
          Task { await model.refreshEQ() }
        } label: {
          HStack(spacing: 4) {
            if presentation.refresh.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
            } else {
              Image(systemName: presentation.refresh.systemImage)
                .accessibilityHidden(true)
            }
            Text(presentation.refresh.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.refresh.isEnabled)
        .help(presentation.refresh.help)
        .accessibilityLabel(Text(presentation.refresh.title))
        .accessibilityHint(Text(presentation.refresh.help))
        .accessibilityIdentifier(presentation.refresh.accessibilityIdentifier)
      }

      if let statusText = presentation.statusText, let statusIdentifier = presentation.statusIdentifier {
        HStack(spacing: 6) {
          if presentation.showsLoading || presentation.isApplying {
            ProgressView()
              .controlSize(.mini)
              .accessibilityHidden(true)
          } else if presentation.isUnsupported || presentation.isUnavailable {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
          }
          Text(statusText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(statusIdentifier)
      }

      ForEach(presentation.bands, id: \.band) { band in
        EQBandControlView(band: band, model: model)
      }

      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 6),
          GridItem(.flexible(), spacing: 6),
        ],
        spacing: 6
      ) {
        ForEach(presentation.presets, id: \.id) { preset in
          SoundPresetPillView(
            preset: preset,
            onSelect: {
              Task { await model.setEQPreset(preset.preset) }
            },
            onDelete: { id in
              model.deleteCustomPreset(id: id)
            }
          )
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("eq.presets")

      HStack(spacing: 8) {
        Button {
          Task { await model.resetFlat() }
        } label: {
          Label(presentation.resetFlat.title, systemImage: presentation.resetFlat.systemImage)
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.resetFlat.isEnabled)
        .help(presentation.resetFlat.help)
        .accessibilityLabel(Text(presentation.resetFlat.title))
        .accessibilityHint(Text(presentation.resetFlat.help))
        .accessibilityIdentifier(presentation.resetFlat.accessibilityIdentifier)

        Spacer(minLength: 4)

        Button {
          model.presentSavePresetSheet()
        } label: {
          Label(presentation.savePreset.title, systemImage: presentation.savePreset.systemImage)
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.savePreset.isEnabled)
        .help(presentation.savePreset.help)
        .accessibilityLabel(Text(presentation.savePreset.title))
        .accessibilityHint(Text(presentation.savePreset.help))
        .accessibilityIdentifier(presentation.savePreset.accessibilityIdentifier)
      }

      if let error = presentation.error {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.message)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("eq.errorMessage")
              if let detail = error.detail {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          HStack(spacing: 8) {
            if error.showsRetry {
              Button {
                Task { await model.retryEQ() }
              } label: {
                Text(error.retryTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .disabled(!error.isRetryEnabled)
              .help(L10n.eqRetryHelp)
              .accessibilityLabel(Text(error.retryTitle))
              .accessibilityHint(Text(L10n.eqRetryHelp))
              .accessibilityIdentifier(error.retryIdentifier)
            }
            if error.showsCancel {
              Button {
                model.dismissEQError()
              } label: {
                Text(error.cancelTitle)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .help(L10n.eqCancelHelp)
              .accessibilityLabel(Text(error.cancelTitle))
              .accessibilityHint(Text(L10n.eqCancelHelp))
              .accessibilityIdentifier(error.cancelIdentifier)
            }
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }

      Divider()

      SmartEQSectionView(model: model)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
    .sheet(
      isPresented: Binding(
        get: { model.isSavePresetSheetPresented },
        set: { model.setSavePresetSheetPresented($0) }
      )
    ) {
      SaveEQPresetSheet(model: model)
    }
  }
}

/// Smart EQ subsection inside Sound: enable toggle (off by default), status/
/// phase spinner, truncated current-track line with full accessibility copy,
/// matched preset/reason, no-match fallback copy + compact picker, manual/rule
/// paused notes, inline Retry/Dismiss error row, Check Now, and Mappings sheet
/// access. All state lives in `AppModel`/`SmartEQController`.
private struct SmartEQSectionView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.smartEQPresentation
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: "music.note.list")
          .font(.caption)
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.callout.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        Button {
          Task { await model.refreshSmartEQNowPlaying() }
        } label: {
          HStack(spacing: 3) {
            if presentation.refreshAction.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
            } else {
              Image(systemName: presentation.refreshAction.systemImage)
                .accessibilityHidden(true)
            }
            Text(presentation.refreshAction.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.refreshAction.isEnabled)
        .help(presentation.refreshAction.help)
        .accessibilityLabel(Text(presentation.refreshAction.title))
        .accessibilityHint(Text(presentation.refreshAction.help))
        .accessibilityIdentifier(presentation.refreshAction.accessibilityIdentifier)
      }

      Toggle(
        isOn: Binding(
          get: { model.smartEQPresentation.isEnabled },
          set: { newValue in
            Task { await model.setSmartEQEnabled(newValue) }
          }
        )
      ) {
        Text(presentation.toggleTitle)
          .font(.caption)
      }
      .toggleStyle(.switch)
      .controlSize(.mini)
      .disabled(!presentation.isToggleEnabled)
      .help(presentation.toggleHelp)
      .accessibilityLabel(Text(presentation.toggleTitle))
      .accessibilityHint(Text(presentation.toggleHelp))
      .accessibilityIdentifier(presentation.toggleIdentifier)

      Text(presentation.privacyNote)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      HStack(spacing: 5) {
        if presentation.showsProgress {
          ProgressView()
            .controlSize(.mini)
            .accessibilityHidden(true)
        } else if presentation.isUnavailable || presentation.error != nil {
          Image(systemName: "exclamationmark.triangle")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        Text(presentation.statusText)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.statusIdentifier)
      }

      if let trackText = presentation.trackText {
        Text(trackText)
          .font(.caption.weight(.medium))
          .lineLimit(1)
          .truncationMode(.tail)
          .accessibilityLabel(Text(presentation.trackAccessibilityText ?? trackText))
          .accessibilityIdentifier(presentation.trackIdentifier)
      }

      if let matchedPresetText = presentation.matchedPresetText {
        Text(matchedPresetText)
          .font(.caption)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.matchedPresetIdentifier)
      }

      if let reasonText = presentation.reasonText {
        Text(reasonText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(presentation.reasonIdentifier)
      }

      if let noMatchText = presentation.noMatchText {
        Text(noMatchText)
          .font(.caption)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("smartEQ.noMatch")
      }

      if let manualPausedText = presentation.manualPausedText {
        Text(manualPausedText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("smartEQ.manualPaused")
      }

      if let rulesPausedText = presentation.rulesPausedText {
        Text(rulesPausedText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("smartEQ.rulesPaused")
      }

      HStack(spacing: 8) {
        Text(presentation.fallbackTitle)
          .font(.caption2)
          .foregroundStyle(.secondary)
        Picker(
          presentation.fallbackTitle,
          selection: Binding(
            get: {
              model.smartEQPresentation.fallbackOptions.first(where: \.isSelected)?.id ?? ""
            },
            set: { newID in
              guard
                let option = model.smartEQPresentation.fallbackOptions.first(where: {
                  $0.id == newID
                })
              else { return }
              model.setSmartEQFallbackPreset(option.reference)
            }
          )
        ) {
          ForEach(presentation.fallbackOptions, id: \.id) { option in
            Text(option.title).tag(option.id)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.mini)
        .font(.caption2)
        .help(presentation.fallbackHelp)
        .accessibilityLabel(Text(presentation.fallbackTitle))
        .accessibilityHint(Text(presentation.fallbackHelp))
        .accessibilityIdentifier(presentation.fallbackPickerIdentifier)

        Spacer(minLength: 4)

        Button {
          model.showSmartEQMappings()
        } label: {
          Label(presentation.mappingsAction.title, systemImage: presentation.mappingsAction.systemImage)
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.mappingsAction.isEnabled)
        .help(presentation.mappingsAction.help)
        .accessibilityLabel(Text(presentation.mappingsAction.title))
        .accessibilityHint(Text(presentation.mappingsAction.help))
        .accessibilityIdentifier(presentation.mappingsAction.accessibilityIdentifier)
      }

      if let error = presentation.error {
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.message)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("smartEQ.errorMessage")
              if let detail = error.detail {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          HStack(spacing: 8) {
            if error.showsRetry {
              Button {
                Task { await model.retrySmartEQ() }
              } label: {
                Text(error.retryTitle).lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .disabled(!error.isRetryEnabled)
              .help(error.retryHelp)
              .accessibilityLabel(Text(error.retryTitle))
              .accessibilityHint(Text(error.retryHelp))
              .accessibilityIdentifier(error.retryIdentifier)
            }
            if error.showsDismiss {
              Button {
                model.dismissSmartEQError()
              } label: {
                Text(error.dismissTitle).lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .help(error.dismissHelp)
              .accessibilityLabel(Text(error.dismissTitle))
              .accessibilityHint(Text(error.dismissHelp))
              .accessibilityIdentifier(error.dismissIdentifier)
            }
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
    .sheet(
      isPresented: Binding(
        get: { model.isSmartEQShowingMappings },
        set: { model.setSmartEQMappingsPresented($0) }
      )
    ) {
      SmartEQMappingsView(model: model)
    }
  }
}

/// Local Smart EQ mappings sheet: ordered rows with enable/priority/edit/delete,
/// Add Mapping, opt-in Add Suggested Rules, and inline editor. All copy is
/// localized and no raw track metadata is shown or stored here.
private struct SmartEQMappingsView: View {
  let model: AppModel

  var body: some View {
    let presentation = model.smartEQMappingsPresentation
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "music.note.list")
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.headline)
        Spacer(minLength: 4)
        Button(presentation.closeAction.title) {
          if presentation.editor != nil {
            model.cancelSmartEQMappingEditor()
          } else {
            model.dismissSmartEQMappings()
          }
        }
        .help(presentation.closeAction.help)
        .accessibilityLabel(Text(presentation.closeAction.title))
        .accessibilityHint(Text(presentation.closeAction.help))
        .accessibilityIdentifier(presentation.closeAction.accessibilityIdentifier)
      }

      Text(presentation.subtitle)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(presentation.subtitleIdentifier)

      Text(presentation.privacyNote)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(presentation.privacyIdentifier)

      if let storeError = presentation.storeErrorText {
        Text(storeError)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("smartEQ.mapping.storeError")
      }

      if let editor = presentation.editor {
        mappingEditor(editor)
      } else {
        HStack(spacing: 8) {
          Button {
            model.presentNewSmartEQMappingEditor()
          } label: {
            Label(presentation.addAction.title, systemImage: presentation.addAction.systemImage)
              .lineLimit(1)
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .font(.caption)
          .disabled(!presentation.addAction.isEnabled)
          .help(presentation.addAction.help)
          .accessibilityLabel(Text(presentation.addAction.title))
          .accessibilityHint(Text(presentation.addAction.help))
          .accessibilityIdentifier(presentation.addAction.accessibilityIdentifier)

          Button {
            model.addSuggestedSmartEQMappings()
          } label: {
            Label(presentation.defaultsAction.title, systemImage: presentation.defaultsAction.systemImage)
              .lineLimit(1)
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .font(.caption)
          .disabled(!presentation.defaultsAction.isEnabled)
          .help(presentation.defaultsAction.help)
          .accessibilityLabel(Text(presentation.defaultsAction.title))
          .accessibilityHint(Text(presentation.defaultsAction.help))
          .accessibilityIdentifier(presentation.defaultsAction.accessibilityIdentifier)
        }

        if presentation.rows.isEmpty {
          Text(presentation.emptyText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(presentation.emptyIdentifier)
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 6) {
              ForEach(presentation.rows, id: \.id) { row in
                mappingRow(row)
              }
            }
            .padding(.trailing, 2)
          }
        }
      }
    }
    .padding(14)
    .frame(width: 430, height: 560)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }

  private func mappingRow(_ row: SmartEQMappingRowPresentation) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Toggle(
          isOn: Binding(
            get: { row.isEnabled },
            set: { newValue in
              model.setSmartEQMappingEnabled(id: row.id, enabled: newValue)
            }
          )
        ) {
          Text(row.title)
            .font(.caption.weight(.medium))
            .lineLimit(1)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityLabel(Text(row.toggleAccessibilityLabel))
        .accessibilityIdentifier(row.toggleIdentifier)

        Spacer(minLength: 4)

        Button {
          model.moveSmartEQMappingUp(id: row.id)
        } label: {
          Image(systemName: row.upAction.systemImage)
            .font(.caption2)
            .accessibilityHidden(true)
        }
        .buttonStyle(.borderless)
        .controlSize(.mini)
        .disabled(!row.upAction.isEnabled)
        .help(row.upAction.help)
        .accessibilityLabel(Text(row.upAction.title))
        .accessibilityHint(Text(row.upAction.help))
        .accessibilityIdentifier(row.upAction.accessibilityIdentifier)

        Button {
          model.moveSmartEQMappingDown(id: row.id)
        } label: {
          Image(systemName: row.downAction.systemImage)
            .font(.caption2)
            .accessibilityHidden(true)
        }
        .buttonStyle(.borderless)
        .controlSize(.mini)
        .disabled(!row.downAction.isEnabled)
        .help(row.downAction.help)
        .accessibilityLabel(Text(row.downAction.title))
        .accessibilityHint(Text(row.downAction.help))
        .accessibilityIdentifier(row.downAction.accessibilityIdentifier)

        Button {
          model.presentSmartEQMappingEditor(id: row.id)
        } label: {
          Image(systemName: row.editAction.systemImage)
            .font(.caption2)
            .accessibilityHidden(true)
        }
        .buttonStyle(.borderless)
        .controlSize(.mini)
        .disabled(!row.editAction.isEnabled)
        .help(row.editAction.help)
        .accessibilityLabel(Text(row.editAction.title))
        .accessibilityHint(Text(row.editAction.help))
        .accessibilityIdentifier(row.editAction.accessibilityIdentifier)

        Button {
          model.deleteSmartEQMapping(id: row.id)
        } label: {
          Image(systemName: row.deleteAction.systemImage)
            .font(.caption2)
            .accessibilityHidden(true)
        }
        .buttonStyle(.borderless)
        .controlSize(.mini)
        .disabled(!row.deleteAction.isEnabled)
        .help(row.deleteAction.help)
        .accessibilityLabel(Text(row.deleteAction.title))
        .accessibilityHint(Text(row.deleteAction.help))
        .accessibilityIdentifier(row.deleteAction.accessibilityIdentifier)
      }

      HStack(spacing: 6) {
        Text(row.detail)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        Text(row.presetTitle)
          .font(.caption2.weight(.medium))
          .lineLimit(1)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(row.presetIdentifier)
      }
      Text(row.enabledText)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("smartEQ.mapping.state.\(row.id.uuidString)")
    }
    .padding(7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.04),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(row.rowAccessibilityLabel))
    .accessibilityIdentifier(row.rowIdentifier)
  }

  private func mappingEditor(_ editor: SmartEQMappingEditorPresentation) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Text(editor.title)
          .font(.callout.weight(.semibold))

        Text(L10n.smartEQMappingEditorLabelLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        TextField(
          L10n.smartEQMappingEditorLabelPlaceholder,
          text: Binding(
            get: { model.smartEQMappingsPresentation.editor?.label ?? "" },
            set: { model.setSmartEQMappingEditorLabel($0) }
          )
        )
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier(editor.labelFieldIdentifier)

        Text(L10n.smartEQMappingEditorFieldLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        Picker(
          L10n.smartEQMappingEditorFieldLabel,
          selection: Binding(
            get: { model.smartEQMappingsPresentation.editor?.field ?? editor.field },
            set: { model.setSmartEQMappingEditorField($0) }
          )
        ) {
          ForEach(editor.fieldOptions, id: \.id) { option in
            Text(option.title).tag(option.field)
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.small)
        .accessibilityLabel(Text(L10n.smartEQMappingEditorFieldLabel))
        .accessibilityIdentifier(editor.fieldPickerIdentifier)

        Text(L10n.smartEQMappingEditorKeywordLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        TextField(
          L10n.smartEQMappingEditorKeywordPlaceholder,
          text: Binding(
            get: { model.smartEQMappingsPresentation.editor?.keyword ?? "" },
            set: { model.setSmartEQMappingEditorKeyword($0) }
          )
        )
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier(editor.keywordFieldIdentifier)

        Text(L10n.smartEQMappingEditorPresetLabel)
          .font(.caption)
          .foregroundStyle(.secondary)
        Picker(
          L10n.smartEQMappingEditorPresetLabel,
          selection: Binding(
            get: {
              model.smartEQMappingsPresentation.editor?.presetOptions.first(where: \.isSelected)?.id
                ?? ""
            },
            set: { newID in
              guard
                let option = model.smartEQMappingsPresentation.editor?.presetOptions.first(where: {
                  $0.id == newID
                })
              else { return }
              model.setSmartEQMappingEditorPreset(option.reference)
            }
          )
        ) {
          ForEach(editor.presetOptions, id: \.id) { option in
            Text(option.title).tag(option.id)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .accessibilityLabel(Text(L10n.smartEQMappingEditorPresetLabel))
        .accessibilityIdentifier(editor.presetPickerIdentifier)

        Toggle(
          isOn: Binding(
            get: { model.smartEQMappingsPresentation.editor?.isEnabled ?? true },
            set: { model.setSmartEQMappingEditorEnabled($0) }
          )
        ) {
          Text(L10n.smartEQMappingEditorEnabledLabel)
            .font(.caption)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityIdentifier(editor.enabledToggleIdentifier)

        if let errorText = editor.errorText {
          Text(errorText)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(editor.errorIdentifier)
        }

        HStack(spacing: 8) {
          Spacer()
          Button(editor.cancelAction.title) {
            model.cancelSmartEQMappingEditor()
          }
          .disabled(!editor.cancelAction.isEnabled)
          .help(editor.cancelAction.help)
          .accessibilityLabel(Text(editor.cancelAction.title))
          .accessibilityHint(Text(editor.cancelAction.help))
          .accessibilityIdentifier(editor.cancelAction.accessibilityIdentifier)

          Button(editor.saveAction.title) {
            model.saveSmartEQMappingEditor()
          }
          .keyboardShortcut(.defaultAction)
          .disabled(!editor.saveAction.isEnabled)
          .help(editor.saveAction.help)
          .accessibilityLabel(Text(editor.saveAction.title))
          .accessibilityHint(Text(editor.saveAction.help))
          .accessibilityIdentifier(editor.saveAction.accessibilityIdentifier)
        }
      }
      .padding(.trailing, 2)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(editor.editorIdentifier)
  }
}

/// One band row: label/icon, step-1 slider bounded by the device-reported
/// min/max, confirmed signed numeric value, and a subtle pending target while
/// a write is applying. Draft slider position lives in `AppModel` (CLT builds
/// have no SwiftUI macro plugin for `@State`), commits only on release, and
/// restores to confirmed hardware values after failure/no-op.
private struct EQBandControlView: View {
  let band: EQBandPresentation
  let model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: band.systemImage)
          .font(.caption)
          .frame(width: 18)
          .accessibilityHidden(true)
        Text(band.title)
          .font(.callout.weight(.medium))
        Spacer(minLength: 4)
        if band.pendingText != nil {
          ProgressView()
            .controlSize(.mini)
            .accessibilityHidden(true)
        }
        Text(band.confirmedText)
          .font(.callout.monospacedDigit().weight(.semibold))
          .foregroundStyle(band.isEnabled ? Color.primary : Color.secondary)
          .accessibilityIdentifier(band.valueIdentifier)
      }

      Slider(
        value: Binding(
          get: { Double(model.eqSliderValue(for: band.band)) },
          set: { newValue in
            model.setEQDraft(band.band, value: Int(newValue.rounded()))
          }
        ),
        in: Double(band.minimum)...Double(band.maximum),
        step: 1,
        onEditingChanged: { editing in
          guard !editing else { return }
          Task { await model.commitEQDraft(band.band) }
        }
      )
      .disabled(!band.isEnabled)
      .controlSize(.small)
      .accessibilityLabel(Text(band.title))
      .accessibilityValue(Text(band.confirmedText))
      .accessibilityHint(Text(band.accessibilityHint))
      .accessibilityIdentifier(band.sliderIdentifier)

      if let pendingText = band.pendingText {
        Text(pendingText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(band.pendingIdentifier)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.035),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(band.accessibilityLabel))
    .accessibilityValue(Text(band.accessibilityValue))
    .accessibilityIdentifier(band.identifier)
  }
}

private struct SoundPresetPillView: View {
  let preset: SoundPresetPresentation
  let onSelect: () -> Void
  let onDelete: (UUID) -> Void

  var body: some View {
    HStack(spacing: 2) {
      Button {
        onSelect()
      } label: {
        HStack(spacing: 4) {
          if preset.isActive {
            Image(systemName: "checkmark.circle.fill")
              .font(.caption)
              .accessibilityLabel(Text(L10n.eqPresetSelected))
              .accessibilityIdentifier(preset.activeIdentifier)
          }
          Text(preset.title)
            .font(.caption.weight(preset.isActive ? .semibold : .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 22)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
          preset.isActive
            ? Color.accentColor.opacity(0.18)
            : Color.primary.opacity(0.04),
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
      }
      .buttonStyle(.plain)
      .disabled(!preset.isEnabled)
      .opacity(preset.isEnabled || preset.isActive ? 1 : 0.65)
      .help(preset.valuesText)
      .accessibilityLabel(Text(preset.accessibilityLabel))
      .accessibilityIdentifier(preset.accessibilityIdentifier)

      if let deleteIdentifier = preset.deleteIdentifier,
        case .custom(let custom) = preset.preset
      {
        Button {
          onDelete(custom.id)
        } label: {
          Image(systemName: "trash")
            .font(.caption2)
            .accessibilityHidden(true)
        }
        .buttonStyle(.borderless)
        .controlSize(.mini)
        .help(preset.deleteHelp ?? L10n.eqPresetDeleteHelp(preset.title))
        .accessibilityLabel(
          Text(preset.deleteHelp ?? L10n.eqPresetDeleteHelp(preset.title)))
        .accessibilityIdentifier(deleteIdentifier)
      }
    }
  }
}

private struct SaveEQPresetSheet: View {
  let model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(L10n.eqSavePresetSheetTitle)
        .font(.headline)
      Text(L10n.eqPresetNameLabel)
        .font(.caption)
        .foregroundStyle(.secondary)
      TextField(
        L10n.eqPresetNamePlaceholder,
        text: Binding(
          get: { model.savePresetNameDraft },
          set: { model.setSavePresetNameDraft($0) }
        )
      )
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier("eq.presetNameField")
      .onSubmit { model.confirmSavePreset() }
      if let errorText = model.savePresetErrorMessage {
        Text(errorText)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("eq.presetNameError")
      }
      HStack(spacing: 8) {
        Spacer()
        Button(L10n.eqCancelPreset) {
          model.dismissSavePresetSheet()
        }
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier("eq.cancelCustomPreset")
        Button(L10n.eqSavePresetConfirm) {
          model.confirmSavePreset()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(
          model.savePresetNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("eq.saveCustomPresetConfirm")
      }
    }
    .padding(16)
    .frame(width: 280)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("eq.savePresetSheet")
  }
}

/// Audio Sources section (QC-16 read model + QC-17 switching + QC-18
/// pairing): fast-pass remembered hosts with
/// active/connected/remembered/This-Mac markers, per-host metadata
/// loading/failure, honest active-stream summary, partial-failure warnings,
/// fold-out row Switch/Connect actions, pending progress with Stop Waiting/
/// Cancel, explicit consent prompts (two-host warning or disconnect fallback),
/// inline Retry/Cancel errors, an explicit Refresh button, and Pair New Device
/// / active pairing waiting card / Cancel Pairing / pairing Retry-Dismiss /
/// unsupported states. Mac audio output routing is deferred to QC-19. No row
/// action or pairing state is optimistically confirmed; confirmation comes from
/// the session's read-only 4.8/5.1/4.5 passes.
struct AudioSourcesSectionView: View {
  let presentation: AudioSourcesPresentation
  let onRefresh: () -> Void
  let onSwitch: (DeviceAddress) -> Void
  let onConfirmPrompt: () -> Void
  let onCancelPrompt: () -> Void
  let onStopWaiting: () -> Void
  let onRetry: () -> Void
  let onDismissError: () -> Void
  let onPairNewDevice: () -> Void
  let onCancelPairing: () -> Void
  let onRetryPairing: () -> Void
  let onDismissPairingError: () -> Void
  let onMacAudioRefresh: () -> Void
  let onMacAudioUseThisMac: () -> Void
  let onMacAudioCancel: () -> Void
  let onMacAudioRetry: () -> Void
  let onMacAudioOpenBluetoothSettings: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "hifispeaker.2")
          .accessibilityHidden(true)
        Text(presentation.title)
          .font(.headline)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        Button(action: onRefresh) {
          HStack(spacing: 4) {
            if presentation.refresh.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
            } else {
              Image(systemName: presentation.refresh.systemImage)
                .accessibilityHidden(true)
            }
            Text(presentation.refresh.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.refresh.isEnabled)
        .help(presentation.refresh.help)
        .accessibilityLabel(Text(presentation.refresh.title))
        .accessibilityHint(Text(presentation.refresh.help))
        .accessibilityIdentifier(presentation.refresh.accessibilityIdentifier)
      }

      if let statusText = presentation.statusText,
        let statusIdentifier = presentation.statusIdentifier
      {
        HStack(spacing: 6) {
          if presentation.showsLoading {
            ProgressView()
              .controlSize(.mini)
              .accessibilityHidden(true)
          } else if presentation.isUnavailable || presentation.isUnsupported
            || presentation.isStale
          {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
          }
          Text(statusText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(statusIdentifier)
      }

      if let activeText = presentation.activeSummaryText,
        let activeIdentifier = presentation.activeSummaryIdentifier
      {
        HStack(spacing: 6) {
          Image(systemName: "waveform")
            .font(.caption)
            .foregroundStyle(presentation.rows.contains(where: \.isActive) ? .primary : .secondary)
            .accessibilityHidden(true)
          Text(activeText)
            .font(.callout.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(activeIdentifier)
      }

      if let metadataText = presentation.metadataLoadingText,
        let metadataIdentifier = presentation.metadataLoadingIdentifier
      {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .accessibilityHidden(true)
          Text(metadataText)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(metadataIdentifier)
      }

      if let routingText = presentation.routingUnsupportedText,
        let routingIdentifier = presentation.routingUnsupportedIdentifier
      {
        HStack(alignment: .top, spacing: 6) {
          Image(systemName: "info.circle")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(routingText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(routingIdentifier)
      }

      if let progressText = presentation.switchProgressText,
        let progressIdentifier = presentation.switchProgressIdentifier
      {
        HStack(alignment: .top, spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .accessibilityLabel(Text(progressText))
            .accessibilityIdentifier("audioSources.switch.spinner")
          Text(progressText)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          if let stop = presentation.switchStopAction {
            Button(action: onStopWaiting) {
              Label(stop.title, systemImage: stop.systemImage)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!stop.isEnabled)
            .help(stop.help)
            .accessibilityLabel(Text(stop.title))
            .accessibilityHint(Text(stop.help))
            .accessibilityIdentifier(stop.accessibilityIdentifier)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(progressIdentifier)
      }

      if let prompt = presentation.switchPrompt {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(prompt.message)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(prompt.messageIdentifier)
              if let detail = prompt.detail,
                let detailIdentifier = prompt.detailIdentifier
              {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
                  .accessibilityIdentifier(detailIdentifier)
              }
            }
          }
          HStack(spacing: 8) {
            Button(action: onConfirmPrompt) {
              Text(prompt.confirmTitle)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .accessibilityLabel(Text(prompt.confirmTitle))
            .accessibilityIdentifier(prompt.confirmIdentifier)

            Button(action: onCancelPrompt) {
              Text(prompt.cancelTitle)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .accessibilityLabel(Text(prompt.cancelTitle))
            .accessibilityIdentifier(prompt.cancelIdentifier)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(prompt.accessibilityIdentifier)
      }

      if let error = presentation.switchError {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.headline)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
              if let detail = error.detail {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          HStack(spacing: 8) {
            Button(action: onRetry) {
              Text(error.retryTitle)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!error.isRetryEnabled)
            .help(L10n.audioSourcesSwitchRetryHelp)
            .accessibilityLabel(Text(error.retryTitle))
            .accessibilityHint(Text(L10n.audioSourcesSwitchRetryHelp))
            .accessibilityIdentifier(error.retryIdentifier)

            Button(action: onDismissError) {
              Text(error.cancelTitle)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .help(L10n.audioSourcesSwitchCancelHelp)
            .accessibilityLabel(Text(error.cancelTitle))
            .accessibilityHint(Text(L10n.audioSourcesSwitchCancelHelp))
            .accessibilityIdentifier(error.cancelIdentifier)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }

      if let noticeText = presentation.switchNoticeText,
        let noticeIdentifier = presentation.switchNoticeIdentifier
      {
        Text(noticeText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(noticeIdentifier)
      }

      if !presentation.rows.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(presentation.rows, id: \.identifier) { row in
            AudioSourceRowView(row: row, onSwitch: { onSwitch(row.address) })
          }
        }
        .opacity(presentation.isStale ? 0.72 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audioSources.rows")
      } else if let emptyText = presentation.emptyText,
        let emptyIdentifier = presentation.emptyIdentifier
      {
        Text(emptyText)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(emptyIdentifier)
      }

      if !presentation.issues.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(presentation.issues, id: \.accessibilityIdentifier) { issue in
            HStack(alignment: .top, spacing: 6) {
              Image(systemName: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
              Text(issue.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(issue.accessibilityIdentifier)
          }
        }
      }

      if let macAudio = presentation.macAudio {
        MacAudioRowView(
          presentation: macAudio,
          onRefresh: onMacAudioRefresh,
          onUseThisMac: onMacAudioUseThisMac,
          onCancel: onMacAudioCancel,
          onRetry: onMacAudioRetry,
          onOpenBluetoothSettings: onMacAudioOpenBluetoothSettings
        )
      }

      Divider().opacity(0.5)

      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Button(action: onPairNewDevice) {
            Label(presentation.pairingButton.title, systemImage: presentation.pairingButton.systemImage)
              .lineLimit(1)
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .font(.caption)
          .disabled(!presentation.pairingButton.isEnabled)
          .help(presentation.pairingButton.help)
          .accessibilityLabel(Text(presentation.pairingButton.title))
          .accessibilityHint(Text(presentation.pairingButton.help))
          .accessibilityIdentifier(presentation.pairingButton.accessibilityIdentifier)
          Spacer(minLength: 4)
        }
        if let disabledReason = presentation.pairingButton.disabledReason,
          !presentation.pairingButton.isEnabled
        {
          Text(disabledReason)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("pairing.disabledReason")
        }
        if let unsupportedText = presentation.pairingUnsupportedText,
          let unsupportedIdentifier = presentation.pairingUnsupportedIdentifier
        {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            Text(unsupportedText)
              .font(.caption)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier(unsupportedIdentifier)
        }
      }

      if let card = presentation.pairingCard {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            if card.showsSpinner {
              ProgressView()
                .controlSize(.mini)
                .accessibilityLabel(Text(card.statusText))
                .accessibilityIdentifier(card.spinnerIdentifier ?? "pairing.spinner")
            }
            Text(card.statusText)
              .font(.caption.weight(.medium))
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier(card.statusIdentifier)
            Spacer(minLength: 4)
            if let cancel = card.cancelAction {
              Button(action: onCancelPairing) {
                Label(cancel.title, systemImage: cancel.systemImage)
                  .lineLimit(1)
              }
              .buttonStyle(.borderless)
              .controlSize(.small)
              .font(.caption)
              .disabled(!cancel.isEnabled)
              .help(cancel.help)
              .accessibilityLabel(Text(cancel.title))
              .accessibilityHint(Text(cancel.help))
              .accessibilityIdentifier(cancel.accessibilityIdentifier)
            }
          }
          if let instructions = card.instructionsText,
            let instructionsIdentifier = card.instructionsIdentifier
          {
            Text(instructions)
              .font(.caption)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier(instructionsIdentifier)
          }
          Text(card.detailText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(card.detailIdentifier ?? "pairing.detail")
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(card.accessibilityLabel))
        .accessibilityValue(Text(card.accessibilityValue))
        .accessibilityIdentifier(card.accessibilityIdentifier)
      }

      if let error = presentation.pairingError {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
              Text(error.headline)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
              if let detail = error.detail,
                let detailIdentifier = error.detailIdentifier
              {
                Text(detail)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
                  .accessibilityIdentifier(detailIdentifier)
              }
            }
          }
          HStack(spacing: 8) {
            Button(action: onRetryPairing) {
              Label(error.retryTitle, systemImage: error.retrySystemImage)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!error.isRetryEnabled)
            .help(error.retryHelp)
            .accessibilityLabel(Text(error.retryTitle))
            .accessibilityHint(Text(error.retryHelp))
            .accessibilityIdentifier(error.retryIdentifier)

            Button(action: onDismissPairingError) {
              Text(error.dismissTitle)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!error.isDismissEnabled)
            .help(error.dismissHelp)
            .accessibilityLabel(Text(error.dismissTitle))
            .accessibilityHint(Text(error.dismissHelp))
            .accessibilityIdentifier(error.dismissIdentifier)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(error.accessibilityLabel))
        .accessibilityValue(Text(error.accessibilityValue))
        .accessibilityIdentifier(error.accessibilityIdentifier)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityValue(Text(presentation.sectionAccessibilityValue))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }
}

/// Compact Mac audio row inside the Audio Sources section (QC-19). Shows the
/// observed macOS default output, Bose candidate/confidence, Use This Mac,
/// missing guidance with Open Bluetooth Settings/Retry, recovery polling with
/// Stop, errors, and the active-source note. SF Symbols only; no CoreAudio
/// imports in views.
private struct MacAudioRowView: View {
  let presentation: MacAudioPresentation
  let onRefresh: () -> Void
  let onUseThisMac: () -> Void
  let onCancel: () -> Void
  let onRetry: () -> Void
  let onOpenBluetoothSettings: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: "hifispeaker")
          .font(.caption)
          .accessibilityHidden(true)
        Text(presentation.defaultOutputText ?? presentation.title)
          .font(.callout.weight(.medium))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(
            presentation.defaultOutputIdentifier ?? "macAudio.defaultOutput")
        Spacer(minLength: 4)
        Button(action: onRefresh) {
          HStack(spacing: 4) {
            if presentation.refreshAction.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
            } else {
              Image(systemName: presentation.refreshAction.systemImage)
                .accessibilityHidden(true)
            }
            Text(presentation.refreshAction.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!presentation.refreshAction.isEnabled)
        .help(presentation.refreshAction.help)
        .accessibilityLabel(Text(presentation.refreshAction.title))
        .accessibilityHint(Text(presentation.refreshAction.help))
        .accessibilityIdentifier(presentation.refreshAction.accessibilityIdentifier)
      }

      if let stateText = presentation.stateText,
        let stateIdentifier = presentation.stateIdentifier
      {
        HStack(spacing: 6) {
          Image(systemName: iconName(for: stateIdentifier))
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(stateText)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(stateIdentifier)
      }

      if let confidenceText = presentation.matchConfidenceText,
        let confidenceIdentifier = presentation.matchConfidenceIdentifier
      {
        Text(confidenceText)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(confidenceIdentifier)
      }

      if let recoveryText = presentation.recoveryStatusText,
        let recoveryIdentifier = presentation.recoveryStatusIdentifier
      {
        HStack(alignment: .top, spacing: 6) {
          if presentation.showsProgress {
            ProgressView()
              .controlSize(.mini)
              .accessibilityLabel(Text(recoveryText))
              .accessibilityIdentifier("macAudio.spinner")
          }
          Text(recoveryText)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          if let stop = presentation.stopAction {
            Button(action: onCancel) {
              Label(stop.title, systemImage: stop.systemImage)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!stop.isEnabled)
            .help(stop.help)
            .accessibilityLabel(Text(stop.title))
            .accessibilityHint(Text(stop.help))
            .accessibilityIdentifier(stop.accessibilityIdentifier)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(recoveryIdentifier)
      }

      if presentation.hasBoseCandidate, !presentation.isUsingThisMac,
        let useAction = presentation.useThisMacAction
      {
        Button(action: onUseThisMac) {
          Label(useAction.title, systemImage: useAction.systemImage)
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!useAction.isEnabled)
        .help(useAction.help)
        .accessibilityLabel(Text(useAction.title))
        .accessibilityHint(Text(useAction.help))
        .accessibilityIdentifier(useAction.accessibilityIdentifier)
      }

      if let guidance = presentation.guidanceText,
        let guidanceIdentifier = presentation.guidanceIdentifier
      {
        Text(guidance)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier(guidanceIdentifier)
      }

      if let errorText = presentation.errorText,
        let errorIdentifier = presentation.errorIdentifier
      {
        HStack(alignment: .top, spacing: 6) {
          Image(systemName: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(errorText)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(errorIdentifier)
      }

      if presentation.openBluetoothSettingsAction != nil || presentation.retryAction != nil {
        HStack(spacing: 8) {
          if let open = presentation.openBluetoothSettingsAction {
            Button(action: onOpenBluetoothSettings) {
              Label(open.title, systemImage: open.systemImage)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!open.isEnabled)
            .help(open.help)
            .accessibilityLabel(Text(open.title))
            .accessibilityHint(Text(open.help))
            .accessibilityIdentifier(open.accessibilityIdentifier)
          }
          if let retry = presentation.retryAction {
            Button(action: onRetry) {
              Label(retry.title, systemImage: retry.systemImage)
                .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.caption)
            .disabled(!retry.isEnabled)
            .help(retry.help)
            .accessibilityLabel(Text(retry.title))
            .accessibilityHint(Text(retry.help))
            .accessibilityIdentifier(retry.accessibilityIdentifier)
          }
        }
      }

      if let noteText = presentation.noteText,
        let noteIdentifier = presentation.noteIdentifier
      {
        HStack(alignment: .top, spacing: 6) {
          Image(systemName: "info.circle")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(noteText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(noteIdentifier)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.05),
      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
    .accessibilityValue(Text(presentation.accessibilityValue))
    .accessibilityIdentifier(presentation.accessibilityIdentifier)
  }

  private func iconName(for stateIdentifier: String) -> String {
    switch stateIdentifier {
    case "macAudio.usingThisMac": "checkmark.circle"
    case "macAudio.unavailable": "exclamationmark.triangle"
    default: "hifispeaker.2"
    }
  }
}

private struct AudioSourceRowView: View {
  let row: AudioSourcesRowPresentation
  let onSwitch: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .top, spacing: 6) {
        Image(systemName: row.isActive ? "waveform" : "hifispeaker")
          .font(.caption)
          .frame(width: 18)
          .foregroundStyle(row.isActive ? Color.primary : Color.secondary)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          Text(row.displayName)
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .truncationMode(.middle)
          if row.displayName != row.addressText {
            Text(row.addressText)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        Button(action: onSwitch) {
          HStack(spacing: 4) {
            if row.action.showsProgress {
              ProgressView()
                .controlSize(.mini)
                .accessibilityLabel(Text(row.action.title))
                .accessibilityIdentifier(
                  row.pendingSpinnerIdentifier ?? row.action.accessibilityIdentifier)
            } else {
              Image(systemName: row.action.systemImage)
                .font(.caption2)
                .accessibilityHidden(true)
            }
            Text(row.action.title)
              .lineLimit(1)
          }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.caption)
        .disabled(!row.action.isEnabled)
        .help(row.action.help)
        .accessibilityLabel(Text(row.action.title))
        .accessibilityHint(Text(row.action.help))
        .accessibilityIdentifier(row.action.accessibilityIdentifier)
      }

      if !row.badges.isEmpty {
        HStack(spacing: 4) {
          ForEach(row.badges, id: \.accessibilityIdentifier) { badge in
            HStack(spacing: 3) {
              Image(systemName: badge.systemImage)
                .font(.caption2)
                .accessibilityHidden(true)
              Text(badge.title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
              Color.primary.opacity(0.06),
              in: Capsule()
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(badge.accessibilityIdentifier)
          }
        }
      }

      if let metadataText = row.metadataText {
        HStack(spacing: 4) {
          if row.isMetadataLoading {
            ProgressView()
              .controlSize(.mini)
              .accessibilityHidden(true)
          }
          Text(metadataText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(row.metadataIdentifier ?? "audioSources.metadata")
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
    .accessibilityIdentifier(row.identifier)
  }
}

/// Clearly-marked placeholder row for sections delivered by later issues.
struct PlaceholderSectionView: View {
  let section: PlaceholderSection

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: section.systemImage)
          .accessibilityHidden(true)
        Text(section.title)
          .font(.headline)
        Spacer(minLength: 4)
        Text(L10n.sectionPlaceholderBadge)
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            Color.primary.opacity(0.06),
            in: Capsule()
          )
      }
      Text(section.detail)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      Text("\(section.title). \(section.detail) \(L10n.sectionPlaceholderBadge)")
    )
    .accessibilityIdentifier("section.\(section.id)")
  }
}

/// Footer with Launch at Login toggle + state detail, repo link, version,
/// About, and Quit. Toggling dispatches through `LaunchAtLoginManager`; the
/// toggle is disabled while busy or unavailable, `.requiresApproval`/errors
/// surface an "Open Login Items Settings" button, and the control never
/// pretends to be on unless `SMAppService` actually reports `.enabled`.
struct FooterView: View {
  let model: AppModel

  var body: some View {
    let launch = model.launchAtLoginPresentation
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Toggle(
            isOn: Binding(
              get: { launch.isOn },
              set: { newValue in
                Task { await model.launchAtLogin.setEnabled(newValue) }
              }
            )
          ) {
            Text(L10n.footerLaunchAtLogin)
              .font(.callout)
          }
          .toggleStyle(.switch)
          .controlSize(.mini)
          .disabled(!launch.isToggleEnabled)
          .help(launch.helpText)
          .accessibilityLabel(Text(launch.accessibilityLabel))
          .accessibilityHint(Text(launch.helpText))
          .accessibilityIdentifier("footer.launchAtLogin")
          Spacer(minLength: 4)
          if launch.isBusy {
            ProgressView()
              .controlSize(.mini)
              .accessibilityHidden(true)
          }
          Text(launch.detailText)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("footer.launchAtLoginState")
        }

        if let errorText = launch.errorText {
          Text(errorText)
            .font(.caption2)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("footer.launchAtLoginError")
        }

        if launch.showsOpenLoginItemsButton {
          Button {
            model.launchAtLogin.openLoginItemsSettings()
          } label: {
            Label(launch.openSettingsButtonTitle, systemImage: "gearshape")
              .lineLimit(1)
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .font(.caption)
          .help(launch.openSettingsHelp)
          .accessibilityLabel(Text(launch.openSettingsAccessibilityLabel))
          .accessibilityHint(Text(launch.openSettingsHelp))
          .accessibilityIdentifier("footer.launchAtLoginOpenSettingsButton")
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("footer.launchAtLoginGroup")

      HStack(spacing: 10) {
        Button {
          model.openRepository()
        } label: {
          Label(L10n.footerRepository, systemImage: "link")
        }
        .buttonStyle(.borderless)
        .help(L10n.footerRepositoryHelp)
        .accessibilityLabel(Text(L10n.footerRepositoryAccessibilityLabel))
        .accessibilityIdentifier("footer.repositoryButton")

        Text(model.version.displayString)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .accessibilityIdentifier("footer.version")

        Spacer(minLength: 4)

        Button {
          model.showHotkeys()
        } label: {
          Label(L10n.footerHotkeysButton, systemImage: "keyboard")
        }
        .buttonStyle(.borderless)
        .help(L10n.footerHotkeysButtonHelp)
        .accessibilityLabel(Text(L10n.footerHotkeysButtonAccessibilityLabel))
        .accessibilityHint(Text(L10n.footerHotkeysButtonHelp))
        .accessibilityIdentifier("footer.hotkeysButton")
      }

      // Connection/Rules/About/Quit sit on their own row so none of the
      // footer labels get squeezed or clipped in the 340pt panel.
      HStack(spacing: 10) {
        Spacer(minLength: 4)

        Button {
          model.showConnectionSettings()
        } label: {
          Label(L10n.footerConnectionButton, systemImage: "antenna.radiowaves.left.and.right")
        }
        .buttonStyle(.borderless)
        .help(L10n.footerConnectionButtonHelp)
        .accessibilityLabel(Text(L10n.footerConnectionButtonAccessibilityLabel))
        .accessibilityHint(Text(L10n.footerConnectionButtonHelp))
        .accessibilityIdentifier("connection.button")

        Button {
          model.showRules()
        } label: {
          Label(L10n.rulesButton, systemImage: "sparkles")
        }
        .buttonStyle(.borderless)
        .help(L10n.rulesButtonHelp)
        .accessibilityLabel(Text(L10n.rulesButtonAccessibilityLabel))
        .accessibilityHint(Text(L10n.rulesButtonHelp))
        .accessibilityIdentifier("rules.button")

        Button {
          model.showAbout()
        } label: {
          Label(L10n.footerAbout, systemImage: "info.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(L10n.footerAboutAccessibilityLabel))
        .accessibilityIdentifier("footer.aboutButton")

        Button {
          Task { await model.quit() }
        } label: {
          Label(L10n.footerQuit, systemImage: "power")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(L10n.footerQuitAccessibilityLabel))
        .accessibilityIdentifier("footer.quitButton")
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("panel.footer")
    .sheet(
      isPresented: Binding(
        get: { model.showingRules },
        set: { model.setRulesPresented($0) }
      )
    ) {
      RulesView(model: model)
    }
    .sheet(
      isPresented: Binding(
        get: { model.showingHotkeys },
        set: { model.setHotkeysPresented($0) }
      )
    ) {
      HotkeysView(model: model)
    }
    .sheet(
      isPresented: Binding(
        get: { model.showingConnectionSettings },
        set: { model.setConnectionSettingsPresented($0) }
      )
    ) {
      ConnectionSettingsView(model: model)
    }
  }
}

/// About/settings stub: version/build from Info.plist, non-affiliation
/// disclaimer, MIT note, and repository/docs/acknowledgements links. No
/// licence, trial, purchase, or update UI.
struct AboutView: View {
  let model: AppModel
  let onClose: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: "headphones")
          .font(.title2)
          .frame(width: 32, height: 32)
          .background(
            Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )
          .accessibilityLabel(Text(L10n.aboutAppIconAccessibilityLabel))
        VStack(alignment: .leading, spacing: 2) {
          Text(model.about.appName)
            .font(.headline)
          Text(model.version.displayString)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
      }

      Text(model.about.tagline)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)

      Text(model.about.disclaimer)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("about.disclaimer")

      Text(model.about.license)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Divider()

      VStack(alignment: .leading, spacing: 6) {
        Button {
          model.openRepository()
        } label: {
          Label(L10n.aboutRepository, systemImage: "link")
        }
        .buttonStyle(.link)
        .accessibilityLabel(Text(L10n.aboutRepository))
        .accessibilityIdentifier("about.repositoryButton")

        Button {
          model.openDocumentation()
        } label: {
          Label(L10n.aboutDocumentation, systemImage: "book")
        }
        .buttonStyle(.link)
        .accessibilityLabel(Text(L10n.aboutDocumentation))
        .accessibilityIdentifier("about.documentationButton")

        Button {
          model.openAcknowledgements()
        } label: {
          Label(L10n.aboutAcknowledgements, systemImage: "doc.text")
        }
        .buttonStyle(.link)
        .accessibilityLabel(Text(L10n.aboutAcknowledgements))
        .accessibilityIdentifier("about.acknowledgementsButton")
      }

      HStack {
        Spacer()
        Button(L10n.aboutClose) {
          onClose()
        }
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel(Text(L10n.aboutClose))
        .accessibilityIdentifier("about.closeButton")
      }
    }
    .padding(16)
    .frame(width: 300)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("about.root")
  }
}
