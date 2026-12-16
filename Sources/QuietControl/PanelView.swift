import SwiftUI

/// Root panel shown by the menu-bar item (~340 pt wide, system material).
///
/// Layout: header (device/status) → scrollable onboarding + placeholder
/// sections → footer (Launch at Login placeholder, repo link, version,
/// About, Quit). Every state produces visible onboarding copy, so the panel is
/// never blank.
struct PanelView: View {
  let model: AppModel

  var body: some View {
    VStack(spacing: 0) {
      HeaderView(model: model)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          OnboardingCardView(
            presentation: model.onboarding,
            onRetry: {
              Task { await model.retry() }
            },
            onOpenBluetoothSettings: {
              model.openBluetoothSettings()
            }
          )
          ForEach(model.placeholders, id: \.id) { section in
            PlaceholderSectionView(section: section)
          }
        }
        .padding(14)
      }
      .frame(maxHeight: 380)
      Divider()
      FooterView(model: model)
    }
    .frame(width: 340)
    .frame(minHeight: 220)
    .background(.regularMaterial)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(L10n.panelAccessibilityLabel))
    .accessibilityIdentifier("panel.root")
    .onAppear {
      Task { await model.panelDidAppear() }
    }
    .onDisappear {
      Task { await model.panelDidDisappear() }
    }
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

/// Device/status header bound to the mirrored `SessionState`/`DeviceInfo`.
struct HeaderView: View {
  let model: AppModel

  var body: some View {
    let header = model.header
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
          .lineLimit(2)
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("header.status")
        if header.showsDisconnect {
          Button {
            Task { await model.disconnect() }
          } label: {
            Image(systemName: "xmark.circle")
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
          .help(L10n.headerDisconnectHelp)
          .accessibilityLabel(Text(L10n.headerDisconnectButton))
          .accessibilityIdentifier("header.disconnectButton")
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("panel.header")
  }
}

/// Onboarding/permission card derived from `OnboardingPresentation`.
struct OnboardingCardView: View {
  let presentation: OnboardingPresentation
  let onRetry: () -> Void
  let onOpenBluetoothSettings: () -> Void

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

      if presentation.showsRetry || presentation.showsOpenBluetoothSettings {
        HStack(spacing: 8) {
          if presentation.showsRetry {
            Button(L10n.onboardingRetryButton, action: onRetry)
              .disabled(!presentation.retryEnabled)
              .help(
                presentation.retryEnabled
                  ? L10n.onboardingRetryHelp
                  : L10n.onboardingRetryDisabledHint
              )
              .accessibilityLabel(Text(L10n.onboardingRetryButton))
              .accessibilityIdentifier("onboarding.retryButton")
          }
          if presentation.showsOpenBluetoothSettings {
            Button(L10n.onboardingOpenBluetoothSettingsButton, action: onOpenBluetoothSettings)
              .accessibilityLabel(Text(L10n.onboardingOpenBluetoothSettingsButton))
              .accessibilityIdentifier("onboarding.openBluetoothSettingsButton")
          }
        }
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

/// Footer with Launch at Login placeholder, repo link, version, About, Quit.
struct FooterView: View {
  let model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Toggle(isOn: .constant(false)) {
          Text(L10n.footerLaunchAtLogin)
            .font(.callout)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .disabled(true)
        .help(L10n.footerLaunchAtLoginComingSoon)
        .accessibilityLabel(Text(L10n.footerLaunchAtLogin))
        .accessibilityHint(Text(L10n.footerLaunchAtLoginComingSoon))
        .accessibilityIdentifier("footer.launchAtLogin")
        Spacer(minLength: 4)
        Text(L10n.footerLaunchAtLoginComingSoon)
          .font(.caption2)
          .foregroundStyle(.secondary)
      }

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
  }
}

/// About/settings stub: version/build from Info.plist, non-affiliation
/// disclaimer, MIT note, and repository/docs links. No licence or purchase UI.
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
