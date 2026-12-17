import Foundation
import Testing

@testable import QuietControl

@Test func automationAndHotkeyStringsArePresentAndNonEmptyInCatalog() throws {
  let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let catalogURL = repositoryRoot
    .appending(path: "Sources/QuietControl/Resources/en.lproj/Localizable.strings")
  let contents = try String(contentsOf: catalogURL, encoding: .utf8)
  var dictionary: [String: String] = [:]
  for line in contents.split(separator: "\n") {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("\""), let equals = trimmed.range(of: "\" = \"") else {
      continue
    }
    let key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<equals.lowerBound])
    let valueStart = equals.upperBound
    guard let endQuote = trimmed.range(of: "\";", options: .backwards) else { continue }
    dictionary[key] = String(trimmed[valueStart..<endQuote.lowerBound])
  }

  let requiredKeys = [
    "footer.hotkeysButton",
    "footer.hotkeysButtonHelp",
    "footer.hotkeysButtonAccessibilityLabel",
    "hotkeys.title",
    "hotkeys.subtitle",
    "hotkeys.accessibilityLabel",
    "hotkeys.closeButton",
    "hotkeys.resetButton",
    "hotkeys.enableTitle",
    "hotkeys.enableHelp",
    "hotkeys.enabledStateOn",
    "hotkeys.enabledStateOff",
    "hotkeys.summaryDisabled",
    "hotkeys.summaryActive",
    "hotkeys.summaryPartialFormat",
    "hotkeys.action.quiet",
    "hotkeys.action.aware",
    "hotkeys.action.immersion",
    "hotkeys.action.cycle",
    "hotkeys.action.quietDetail",
    "hotkeys.action.awareDetail",
    "hotkeys.action.immersionDetail",
    "hotkeys.action.cycleDetail",
    "hotkeys.status.registered",
    "hotkeys.status.disabled",
    "hotkeys.status.notSet",
    "hotkeys.notSet",
    "hotkeys.recording",
    "hotkeys.recordButton",
    "hotkeys.recordHelpFormat",
    "hotkeys.clearButton",
    "hotkeys.clearHelpFormat",
    "hotkeys.rowStateFormat",
    "hotkeys.rowStateNotSetFormat",
    "hotkeys.recordingPrompt",
    "hotkeys.conflictFormat",
    "hotkeys.persistenceNote",
    "hotkeys.error.invalidKey",
    "hotkeys.error.missingModifier",
    "hotkeys.error.shiftOnly",
    "hotkeys.error.unsupportedModifier",
    "hotkeys.store.corruptFormat",
    "hotkeys.store.saveFailedFormat",
    "hotkeys.registration.conflict",
    "hotkeys.registration.duplicateFormat",
    "hotkeys.registration.failedFormat",
    "automation.modeSwitchedFormat",
    "automation.modeUnconfirmedFormat",
    "automation.modeSwitchFailedFormat",
    "automation.notReady",
    "automation.appQuitting",
    "automation.currentModeUnknown",
    "automation.currentModeNotCyclableFormat",
    "automation.immersiveUnsupported",
    "automation.immersiveWritesDisabled",
    "automation.immersiveNotInImmersion",
    "automation.immersiveFailedFormat",
    "automation.immersiveSetFormat",
    "automation.eqNameEmpty",
    "automation.eqPresetNotFoundFormat",
    "automation.eqUnsupported",
    "automation.eqNotReady",
    "automation.eqFailedFormat",
    "automation.eqUnconfirmedFormat",
    "automation.eqPresetSetFormat",
    "automation.batteryFormat",
    "automation.batteryUnknownFormat",
    "automation.batteryUnavailableFormat",
    "automation.batteryNoDevice",
    "automation.currentModeFormat",
    "automation.currentModeUnknownResult",
    "automation.currentModeUnknownValue",
    "automation.mode.cinema",
    "automation.mode.customFormat",
    "automation.mode.modified",
    "automation.mode.unknownFormat",
    "automation.mode.unknownValue",
    "automation.ruleIdentifierEmpty",
    "automation.ruleNotFoundFormat",
    "automation.ruleAmbiguousFormat",
    "automation.ruleEnabledFormat",
    "automation.ruleDisabledFormat",
    "automation.ruleSaveFailedFormat",
    "automation.ruleRunAppliedFormat",
    "automation.ruleRunSkippedFormat",
    "automation.ruleRunDisabledFormat",
    "automation.ruleRunInvalidFormat",
    "automation.ruleRunFailedFormat",
    "automation.panelShown",
  ]
  for key in requiredKeys {
    let value = try #require(dictionary[key], "missing catalog key \(key)")
    #expect(!value.isEmpty, "empty copy for \(key)")
  }

  #expect(L10n.hotkeysTitle == "Global Hotkeys")
  #expect(L10n.hotkeysRecordingPrompt != "hotkeys.recordingPrompt")
  #expect(L10n.automationModeModified == "Modified")
  #expect(L10n.hotkeyActionCycle == "Cycle")
  #expect(L10n.hotkeysErrorShiftOnly.contains("Shift"))
  #expect(L10n.hotkeysRegistrationConflict.contains("in use"))
  #expect(L10n.footerHotkeysButtonAccessibilityLabel == "Open Global Hotkeys")
}
