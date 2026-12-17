import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

// MARK: - Onboarding mapping

@Test func onboardingCoversEverySessionStateWithNonEmptyCopy() {
  let readyInfo = DeviceInfo(
    productID: 0x4066,
    variant: 2,
    firmware: "4.0.1",
    diagnostics: LinkDiagnostics(advertisedName: "Living Room Headphones")
  )

  let states: [SessionState] = [
    .idle,
    .connecting,
    .reconnecting(attempt: 3),
    .unavailable(.bluetoothOff),
    .unavailable(.bluetoothUnauthorized),
    .unavailable(.bluetoothUnsupported),
    .unavailable(.bluetoothUnavailable("adapter resetting")),
    .unavailable(.headphonesNotFound),
    .unavailable(.timedOut(operation: "connect")),
    .failed(.connectionFailed("boom")),
    .failed(.capabilityProbeFailed("bad identity")),
    .failed(.protocolViolation("unexpected op")),
    .failed(.unexpected("oops")),
    .ready(readyInfo),
  ]

  var kinds: [OnboardingPresentation.Kind] = []
  for state in states {
    let presentation = OnboardingPresentation.make(for: state)
    kinds.append(presentation.kind)

    #expect(!presentation.title.isEmpty, "title for \(state)")
    #expect(!presentation.message.isEmpty, "message for \(state)")
    #expect(!presentation.systemImage.isEmpty, "icon for \(state)")
    #expect(presentation.title != "onboarding.title", "localized title for \(state)")
    if let guidance = presentation.guidance {
      #expect(!guidance.isEmpty, "guidance for \(state)")
    }

    if case .ready = state {
      #expect(presentation.showsRetry == false)
      #expect(presentation.retryEnabled == false)
      #expect(presentation.showsOpenBluetoothSettings == false)
      #expect(presentation.showsProgress == false)
      #expect(presentation.message.contains("Living Room Headphones"))
    } else if case .connecting = state {
      #expect(presentation.showsProgress)
      #expect(presentation.showsRetry)
      #expect(presentation.retryEnabled == false)
    } else if case .reconnecting = state {
      #expect(presentation.showsProgress)
      #expect(presentation.showsRetry)
      #expect(presentation.retryEnabled == false)
      #expect(presentation.message.contains("3"))
    } else {
      #expect(presentation.showsRetry)
      #expect(presentation.retryEnabled)
    }
  }

  #expect(Set(kinds.map { String(describing: $0) }).count == states.count)
}

@Test func onboardingPermissionAndAvailabilityActionsMatchSpec() {
  let poweredOff = OnboardingPresentation.make(for: .unavailable(.bluetoothOff))
  #expect(poweredOff.kind == .bluetoothOff)
  #expect(poweredOff.showsOpenBluetoothSettings)
  #expect(poweredOff.showsRetry)
  #expect(poweredOff.retryEnabled)

  let unauthorized = OnboardingPresentation.make(for: .unavailable(.bluetoothUnauthorized))
  #expect(unauthorized.kind == .bluetoothUnauthorized)
  #expect(unauthorized.showsOpenBluetoothSettings)
  #expect(unauthorized.guidance?.contains("quit and reopen") == true)

  let unsupported = OnboardingPresentation.make(for: .unavailable(.bluetoothUnsupported))
  #expect(unsupported.kind == .bluetoothUnsupported)
  #expect(unsupported.showsOpenBluetoothSettings == false)

  let unavailable = OnboardingPresentation.make(
    for: .unavailable(.bluetoothUnavailable("adapter resetting")))
  #expect(unavailable.kind == .bluetoothUnavailable)
  #expect(unavailable.message.contains("adapter resetting"))
  #expect(unavailable.showsOpenBluetoothSettings == false)

  let notFound = OnboardingPresentation.make(for: .unavailable(.headphonesNotFound))
  #expect(notFound.kind == .headphonesNotFound)
  #expect(notFound.message.contains("No compatible"))

  let timedOut = OnboardingPresentation.make(
    for: .unavailable(.timedOut(operation: "connect")))
  #expect(timedOut.kind == .timedOut)
  #expect(timedOut.message.contains("connect"))
}

@Test func onboardingFailureReasonsPreserveDetailsAndAllowRetry() {
  let connection = OnboardingPresentation.make(
    for: .failed(.connectionFailed("link dropped")))
  #expect(connection.kind == .connectionFailed)
  #expect(connection.message.contains("link dropped"))
  #expect(connection.showsRetry)
  #expect(connection.retryEnabled)

  let probe = OnboardingPresentation.make(
    for: .failed(.capabilityProbeFailed("malformed product id")))
  #expect(probe.kind == .capabilityProbeFailed)
  #expect(probe.message.contains("malformed product id"))

  let violation = OnboardingPresentation.make(
    for: .failed(.protocolViolation("unexpected operator")))
  #expect(violation.kind == .protocolViolation)
  #expect(violation.message.contains("unexpected operator"))

  let unexpected = OnboardingPresentation.make(for: .failed(.unexpected("oops")))
  #expect(unexpected.kind == .unexpected)
  #expect(unexpected.message.contains("oops"))
}

// MARK: - Header presentation / device names

@Test func deviceNameFormatterHandlesEmptyWhitespaceAndLongNames() {
  #expect(DeviceNameFormatter.normalized(nil) == nil)
  #expect(DeviceNameFormatter.normalized("   \n\t ") == nil)
  #expect(DeviceNameFormatter.normalized("  Naren's\n  Headphones  ") == "Naren's Headphones")
  #expect(DeviceNameFormatter.format(nil, fallback: "Your headphones") == "Your headphones")
  #expect(DeviceNameFormatter.format("   ", fallback: "Your headphones") == "Your headphones")
  #expect(DeviceNameFormatter.format("Short", fallback: "Fallback") == "Short")

  let longName = String(repeating: "A", count: 90)
  let formatted = DeviceNameFormatter.format(longName, fallback: "Fallback")
  #expect(formatted.count == DeviceNameFormatter.defaultMaxLength)
  #expect(formatted.hasSuffix("…"))
  #expect(formatted.hasPrefix(String(repeating: "A", count: 47)))

  let custom = DeviceNameFormatter.format(longName, fallback: "Fallback", maxLength: 12)
  #expect(custom.count == 12)
  #expect(custom.hasSuffix("…"))
}

@Test func headerReadyUsesDeviceIdentityAndHandlesLongNames() {
  let longName = "QuietComfort Ultra Headphones " + String(repeating: "x", count: 80)
  let info = DeviceInfo(
    productID: 0x4082,
    variant: 1,
    firmware: "2.0.1",
    diagnostics: LinkDiagnostics(advertisedName: longName)
  )
  let header = DeviceHeaderPresentation.make(for: .ready(info))

  #expect(header.title.count == DeviceNameFormatter.defaultMaxLength)
  #expect(header.title.hasSuffix("…"))
  #expect(header.fullTitle == longName)
  #expect(header.subtitle.contains("QuietComfort Ultra Headphones (Gen 2)"))
  #expect(header.subtitle.contains("Firmware 2.0.1"))
  #expect(header.status == "Connected")
  #expect(header.showsDisconnect)
  #expect(header.showsProgress == false)
  #expect(header.accessibilityLabel.contains(longName))
  #expect(header.accessibilityLabel.contains("firmware 2.0.1"))

  // Without an advertised name, fall back to the BMAP model description.
  let anonymous = DeviceInfo(productID: 0x4066, variant: 0, firmware: "1.0.0")
  let fallbackHeader = DeviceHeaderPresentation.make(for: .ready(anonymous))
  #expect(fallbackHeader.title == "QuietComfort Ultra Headphones (Gen 1)")
  #expect(fallbackHeader.fullTitle == "QuietComfort Ultra Headphones (Gen 1)")
  #expect(fallbackHeader.subtitle == "Firmware 1.0.0")
}

@Test func headerNonReadyStatesNeverBlankAndReflectProgress() {
  let connecting = DeviceHeaderPresentation.make(for: .connecting)
  #expect(!connecting.title.isEmpty)
  #expect(connecting.showsProgress)
  #expect(connecting.showsDisconnect == false)
  #expect(!connecting.subtitle.isEmpty)

  let unavailable = DeviceHeaderPresentation.make(for: .unavailable(.bluetoothOff))
  #expect(!unavailable.title.isEmpty)
  #expect(!unavailable.subtitle.isEmpty)
  #expect(unavailable.showsDisconnect == false)
  #expect(unavailable.accessibilityLabel.contains(unavailable.subtitle))

  let reconnecting = DeviceHeaderPresentation.make(for: .reconnecting(attempt: 2))
  #expect(reconnecting.showsProgress)
}

// MARK: - Version / About / sections

@Test func versionReadsInfoDictionaryWithBuildFallbacks() {
  let unbundled = AppVersion(infoDictionary: nil)
  #expect(unbundled.shortVersion == QuietControlBuild.version)
  #expect(unbundled.build == "1")
  #expect(unbundled.displayString.contains(QuietControlBuild.version))
  #expect(unbundled.displayString.contains("1"))

  let blank = AppVersion(shortVersion: "  ", build: "")
  #expect(blank == AppVersion.fallback)

  let bundled = AppVersion(infoDictionary: [
    "CFBundleShortVersionString": "1.2.3",
    "CFBundleVersion": "42",
  ])
  #expect(bundled.shortVersion == "1.2.3")
  #expect(bundled.build == "42")
  #expect(bundled.displayString.contains("1.2.3"))
  #expect(bundled.displayString.contains("42"))
}

@Test func aboutIncludesNonAffiliationMitAndRepositoryLinks() {
  let about = AboutInfo.current()
  #expect(about.disclaimer.contains("Not affiliated with Bose Corporation"))
  #expect(about.license.contains("MIT"))
  #expect(about.repositoryURL.absoluteString == "https://github.com/narendran-kannan/quietcontrol")
  #expect(about.documentationURL.absoluteString.contains("github.com/narendran-kannan/quietcontrol"))
  #expect(about.issuesURL.absoluteString.contains("/issues"))
  #expect(
    about.acknowledgementsURL.absoluteString
      == "https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md")
  #expect(!about.tagline.lowercased().contains("trial"))
  #expect(!about.tagline.lowercased().contains("purchase"))
  #expect(!about.license.lowercased().contains("trial"))
  #expect(!about.disclaimer.lowercased().contains("trial"))
}

@Test func placeholderSectionsAreClearlyMarkedAndWired() {
  let sections = PlaceholderSection.defaults()
  // QC-12 replaced the Listening Mode placeholder with a real section; Sound
  // and Audio Sources remain clearly-marked placeholders for QC-15/QC-16/17.
  #expect(sections.map(\.id) == ["sound", "audioSources"])
  #expect(sections.map(\.title) == ["Sound", "Audio Sources"])
  for section in sections {
    #expect(!section.title.isEmpty)
    #expect(section.detail.contains("Placeholder"))
    #expect(!section.systemImage.isEmpty)
  }
}
