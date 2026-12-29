import AppIntents
import BmapSession
import Foundation
import QuietControlAutomation

// MARK: - Shared intent errors

struct AutomationIntentError: Error, LocalizedError, Sendable {
  let message: String

  var errorDescription: String? { message }
}

// MARK: - Intent parameter enums

enum IntentListeningMode: String, AppEnum, CaseIterable, Sendable {
  case quiet
  case aware
  case immersion

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Listening Mode" }
  static var caseDisplayRepresentations: [IntentListeningMode: DisplayRepresentation] {
    [
      .quiet: "Quiet",
      .aware: "Aware",
      .immersion: "Immersion",
    ]
  }

  var automationMode: AutomationMode {
    switch self {
    case .quiet: .quiet
    case .aware: .aware
    case .immersion: .immersion
    }
  }
}

enum IntentImmersiveSetting: String, AppEnum, CaseIterable, Sendable {
  case still
  case motion

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Immersive Audio" }
  static var caseDisplayRepresentations: [IntentImmersiveSetting: DisplayRepresentation] {
    [
      .still: "Still",
      .motion: "Motion",
    ]
  }

  var target: ImmersiveSpatialTarget {
    switch self {
    case .still: .still
    case .motion: .motion
    }
  }
}

// MARK: - Intents

/// `SetListeningModeIntent(mode:)` — performs the validated confirmed switch
/// through `AppModel` (`selectListeningMode`) and reports success only after
/// the confirmed mode matches the requested preset.
struct SetListeningModeIntent: AppIntent {
  static let title: LocalizedStringResource = "Set Listening Mode"
  static let description = IntentDescription(
    "Switch your Bose headphones to Quiet, Aware, or Immersion using QuietControl's confirmed mode switch."
  )

  @Parameter(title: "Mode")
  var mode: IntentListeningMode

  init() {}

  init(mode: IntentListeningMode) {
    self.mode = mode
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.setListeningMode(mode.automationMode)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      throw Self.intentError(error)
    }
  }

  static func intentError(_ error: Error) -> AutomationIntentError {
    if let actionError = error as? AutomationActionError {
      return AutomationIntentError(message: actionError.errorDescription ?? "Listening mode change failed")
    }
    return AutomationIntentError(message: error.localizedDescription)
  }
}

/// `CycleListeningModeIntent` — Quiet → Aware → Immersion → Quiet based only on
/// the confirmed current mode; unknown/modified (`0xFF`) modes return an error.
struct CycleListeningModeIntent: AppIntent {
  static let title: LocalizedStringResource = "Cycle Listening Mode"
  static let description = IntentDescription(
    "Advance the confirmed listening mode through Quiet, Aware, and Immersion. Unknown or modified modes are not guessed."
  )

  init() {}

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.cycleListeningMode()
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      if let actionError = error as? AutomationActionError {
        throw AutomationIntentError(message: actionError.errorDescription ?? "Cycle failed")
      }
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `SetImmersiveIntent(setting:)` — only when Immersive Audio is supported,
/// writes are enabled for the device, and Immersion is confirmed active.
struct SetImmersiveIntent: AppIntent {
  static let title: LocalizedStringResource = "Set Immersive Audio"
  static let description = IntentDescription(
    "Set Immersive Audio to Still or Motion while Immersion mode is active and confirmed."
  )

  @Parameter(title: "Setting")
  var setting: IntentImmersiveSetting

  init() {}

  init(setting: IntentImmersiveSetting) {
    self.setting = setting
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.setImmersive(setting.target)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      if let actionError = error as? AutomationActionError {
        throw AutomationIntentError(message: actionError.errorDescription ?? "Immersive Audio change failed")
      }
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `SetEQPresetIntent(preset:)` — resolves a built-in or custom preset by name
/// or ID and applies it through the validated multi-band EQ path.
struct SetEQPresetIntent: AppIntent {
  static let title: LocalizedStringResource = "Set EQ Preset"
  static let description = IntentDescription(
    "Apply a built-in or saved custom EQ preset by name or ID through QuietControl's confirmed EQ flow."
  )

  @Parameter(title: "Preset")
  var preset: String

  init() {}

  init(preset: String) {
    self.preset = preset
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.setEQPreset(named: preset)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      if let actionError = error as? AutomationActionError {
        throw AutomationIntentError(message: actionError.errorDescription ?? "EQ change failed")
      }
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `GetBatteryIntent` — returns device name + aggregate battery percentage, or
/// an honest unknown/unavailable message.
struct GetBatteryIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Headphone Battery"
  static let description = IntentDescription(
    "Read your connected headphones' battery percentage and device name."
  )

  init() {}

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.battery()
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      if let actionError = error as? AutomationActionError {
        throw AutomationIntentError(message: actionError.errorDescription ?? "Battery unavailable")
      }
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `GetCurrentModeIntent` — returns the confirmed current mode, including
/// honest Cinema/Custom/Modified/Unknown labels and unknown fallback.
struct GetCurrentModeIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Current Listening Mode"
  static let description = IntentDescription(
    "Read the current confirmed listening mode from QuietControl."
  )

  init() {}

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.currentMode()
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch {
      if let actionError = error as? AutomationActionError {
        throw AutomationIntentError(message: actionError.errorDescription ?? "Current mode unavailable")
      }
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `EnableRuleIntent` / `DisableRuleIntent` / `RunRuleIntent` — reference a
/// saved rule by name or ID; ambiguous names and missing rules are typed errors.
struct EnableRuleIntent: AppIntent {
  static let title: LocalizedStringResource = "Enable Rule"
  static let description = IntentDescription("Enable a saved QuietControl rule by name or ID.")

  @Parameter(title: "Rule")
  var rule: String

  init() {}

  init(rule: String) {
    self.rule = rule
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.setRuleEnabled(query: rule, enabled: true)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch let actionError as AutomationActionError {
      throw AutomationIntentError(message: actionError.errorDescription ?? "Rule update failed")
    } catch {
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

struct DisableRuleIntent: AppIntent {
  static let title: LocalizedStringResource = "Disable Rule"
  static let description = IntentDescription("Disable a saved QuietControl rule by name or ID.")

  @Parameter(title: "Rule")
  var rule: String

  init() {}

  init(rule: String) {
    self.rule = rule
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.setRuleEnabled(query: rule, enabled: false)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch let actionError as AutomationActionError {
      throw AutomationIntentError(message: actionError.errorDescription ?? "Rule update failed")
    } catch {
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

struct RunRuleIntent: AppIntent {
  static let title: LocalizedStringResource = "Run Rule"
  static let description = IntentDescription(
    "Run a saved, enabled QuietControl rule's actions now through the validated confirmed paths."
  )

  @Parameter(title: "Rule")
  var rule: String

  init() {}

  init(rule: String) {
    self.rule = rule
  }

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    do {
      let controller = await MainActor.run { AppRuntime.sharedModel.makeAutomationController() }
      let result = try await controller.runRule(query: rule)
      return .result(
        value: result.message,
        dialog: IntentDialog(stringLiteral: result.message)
      )
    } catch let actionError as AutomationActionError {
      throw AutomationIntentError(message: actionError.errorDescription ?? "Rule run failed")
    } catch {
      throw AutomationIntentError(message: error.localizedDescription)
    }
  }
}

/// `ShowPanelIntent` — opens the menu-bar panel via the app presenter / pending
/// show hook used by `quietcontrol://status`.
struct ShowPanelIntent: AppIntent {
  static let title: LocalizedStringResource = "Show QuietControl Panel"
  static let description = IntentDescription("Open the QuietControl menu-bar panel.")

  init() {}

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = await MainActor.run { () -> String in
      let model = AppRuntime.sharedModel
      model.automationRequestPanelShow()
      return L10n.automationPanelShown
    }
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - App Shortcuts provider

/// App Shortcuts phrases for the QuietControl actions. `SetEQPresetIntent` is
/// intentionally not listed here: its free-form preset parameter accepts
/// built-in and user-saved custom names, and App Shortcut phrase interpolation
/// only allows AppEnum/AppEntity parameters. It remains available as a
/// Shortcuts action via App Intents metadata. Action discovery in the Shortcuts
/// app also requires App Intents metadata (`appintentsmetadataprocessor`),
/// which full Xcode generates during an app build; see docs/APP_INTENTS.md.
struct QuietControlShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: SetListeningModeIntent(),
      phrases: [
        "Set \(.applicationName) to \(\.$mode)",
        "Switch \(.applicationName) listening mode to \(\.$mode)",
      ],
      shortTitle: "Set Listening Mode",
      systemImageName: "headphones"
    )
    AppShortcut(
      intent: CycleListeningModeIntent(),
      phrases: ["Cycle \(.applicationName) listening mode"],
      shortTitle: "Cycle Listening Mode",
      systemImageName: "arrow.triangle.2.circlepath"
    )
    AppShortcut(
      intent: SetImmersiveIntent(),
      phrases: ["Set \(.applicationName) Immersive Audio to \(\.$setting)"],
      shortTitle: "Set Immersive Audio",
      systemImageName: "wave.3.right"
    )
    AppShortcut(
      intent: GetBatteryIntent(),
      phrases: ["Check \(.applicationName) battery"],
      shortTitle: "Get Battery",
      systemImageName: "battery.75"
    )
    AppShortcut(
      intent: GetCurrentModeIntent(),
      phrases: ["Get \(.applicationName) listening mode"],
      shortTitle: "Get Current Mode",
      systemImageName: "ear"
    )
    AppShortcut(
      intent: EnableRuleIntent(),
      phrases: ["Enable a \(.applicationName) rule"],
      shortTitle: "Enable Rule",
      systemImageName: "checkmark.circle"
    )
    AppShortcut(
      intent: DisableRuleIntent(),
      phrases: ["Disable a \(.applicationName) rule"],
      shortTitle: "Disable Rule",
      systemImageName: "xmark.circle"
    )
    AppShortcut(
      intent: RunRuleIntent(),
      phrases: ["Run a \(.applicationName) rule"],
      shortTitle: "Run Rule",
      systemImageName: "play.circle"
    )
    AppShortcut(
      intent: ShowPanelIntent(),
      phrases: ["Open \(.applicationName)"],
      shortTitle: "Show Panel",
      systemImageName: "menubar.rectangle"
    )
  }
}
