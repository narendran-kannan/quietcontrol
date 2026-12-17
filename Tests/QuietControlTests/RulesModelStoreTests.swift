import BmapCore
import BmapSession
import Foundation
import Testing

@testable import QuietControl

private func tempRulesURL(_ name: String = "rules.json") -> URL {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("quietcontrol-rules-\(UUID().uuidString)", isDirectory: true)
  return directory.appendingPathComponent(name)
}

private func sampleRule(
  name: String = "Meeting",
  priority: Int = 1,
  enabled: Bool = true,
  triggers: [ContextTrigger] = [.microphoneInUse],
  actions: RuleActions = RuleActions(listeningMode: .aware),
  restoreOnEnd: Bool = true,
  id: UUID = UUID()
) -> ContextRule {
  ContextRule(
    id: id,
    name: name,
    enabled: enabled,
    priority: priority,
    triggers: triggers,
    actions: actions,
    restoreOnEnd: restoreOnEnd
  )
}

@Test func ruleModelCodableRoundTripCoversAllTriggersAndActions() throws {
  let customID = UUID()
  let rules: [ContextRule] = [
    sampleRule(
      name: "  Meeting   rule  ",
      triggers: [.microphoneInUse],
      actions: RuleActions(listeningMode: .aware)
    ),
    sampleRule(
      name: "App",
      priority: 2,
      triggers: [
        .frontmostApp(
          bundleIDs: ["com.apple.Music", "com.spotify.client"],
          names: ["Music", "Spotify"])
      ],
      actions: RuleActions(
        listeningMode: .immersion,
        immersive: .motion,
        eqPreset: .builtIn("bassPlus"))
    ),
    sampleRule(
      name: "Connect",
      priority: 3,
      triggers: [.headphonesConnected, .boseAudioOutput],
      actions: RuleActions(eqPreset: .custom(customID)),
      restoreOnEnd: false
    ),
    sampleRule(
      name: "Focus",
      priority: 4,
      triggers: [.focus],
      actions: RuleActions(listeningMode: .quiet)
    ),
  ]
  let encoder = JSONEncoder()
  let data = try encoder.encode(rules)
  let decoded = try JSONDecoder().decode([ContextRule].self, from: data)
  #expect(decoded == rules)
  #expect(decoded[0].name == "Meeting rule")
  #expect(decoded[1].triggers == [
    .frontmostApp(
      bundleIDs: ["com.apple.Music", "com.spotify.client"],
      names: ["Music", "Spotify"])
  ])
  #expect(decoded[2].actions.eqPreset == .custom(customID))
  #expect(decoded[2].restoreOnEnd == false)
}

@Test func ruleModelDefensiveDecodeFallsBackForUnknownEnumsAndMissingOptionals() throws {
  let id = UUID().uuidString
  let json = """
  {
    "id": "\(id)",
    "name": "Future Rule",
    "priority": 7,
    "triggers": [{"type": "futureTrigger", "raw": "future"}],
    "actions": {
      "listeningMode": "spatialFuture",
      "immersive": "ultra",
      "eqPreset": {"kind": "futurePreset", "raw": "x"}
    }
  }
  """
  let rule = try JSONDecoder().decode(ContextRule.self, from: Data(json.utf8))
  #expect(rule.name == "Future Rule")
  #expect(rule.enabled == true)
  #expect(rule.restoreOnEnd == true)
  #expect(rule.triggers == [.unknown("future")])
  #expect(rule.actions.listeningMode == .unknown("spatialFuture"))
  #expect(rule.actions.immersive == .unknown("ultra"))
  #expect(rule.actions.eqPreset == .unknown("x"))
  // Unknown enums never crash decoding but fail validation so the store drops
  // the entry with a recorded error.
  #expect(rule.validationError() == .invalidTrigger)
}

@Test func ruleValidationCoversStructuralRules() throws {
  #expect(sampleRule(name: "   ").validationError() == .emptyName)
  #expect(
    sampleRule(name: String(repeating: "a", count: ContextRule.maxNameLength + 1))
      .validationError() == .nameTooLong)
  #expect(
    ContextRule(name: "No triggers", priority: 1, triggers: [], actions: RuleActions(listeningMode: .quiet))
      .validationError() == .noTriggers)
  #expect(
    sampleRule(triggers: [.frontmostApp(bundleIDs: ["  "], names: [])])
      .validationError() == .appTriggerNeedsIdentifier)
  #expect(sampleRule(triggers: [.unknown("x")]).validationError() == .invalidTrigger)
  #expect(sampleRule(actions: .none).validationError() == .noActions)
  #expect(
    sampleRule(actions: RuleActions(listeningMode: .unknown("bad")))
      .validationError() == .invalidListeningMode)
  #expect(
    sampleRule(actions: RuleActions(listeningMode: .aware, immersive: .still))
      .validationError() == .immersiveRequiresImmersion)
  #expect(
    sampleRule(actions: RuleActions(listeningMode: .immersion, immersive: .unknown("x")))
      .validationError() == .invalidImmersiveTarget)
  #expect(
    sampleRule(actions: RuleActions(eqPreset: .builtIn("missing")))
      .validationError() == .invalidEQPreset)
  let missingID = UUID()
  #expect(
    sampleRule(actions: RuleActions(eqPreset: .custom(missingID)))
      .validationError(customPresetIDs: []) == .customPresetNotFound)
  #expect(
    sampleRule(actions: RuleActions(eqPreset: .custom(missingID)))
      .validationError(customPresetIDs: [missingID]) == nil)
  #expect(
    sampleRule(actions: RuleActions(eqPreset: .unknown("x")))
      .validationError() == .invalidEQPreset)
}

@Test func ruleTemplatesCreateValidEditableRulesWithExpectedActions() {
  let meeting = RuleTemplate.meeting.makeRule(priority: 1)
  #expect(meeting.validationError() == nil)
  #expect(meeting.triggers == [.microphoneInUse])
  #expect(meeting.actions == RuleActions(listeningMode: .aware))
  #expect(meeting.restoreOnEnd == true)

  let music = RuleTemplate.music.makeRule(priority: 2)
  #expect(music.validationError() == nil)
  guard case .frontmostApp(let musicIDs, let musicNames)? = music.triggers.first else {
    Issue.record("Expected frontmost app trigger")
    return
  }
  #expect(musicIDs.contains("com.apple.Music"))
  #expect(musicIDs.contains("com.spotify.client"))
  #expect(musicNames.contains("Spotify"))
  #expect(music.actions.listeningMode == .quiet)
  #expect(music.actions.eqPreset == .builtIn(BuiltInEQPreset.bassPlus.rawValue))
  #expect(music.restoreOnEnd == true)

  let connect = RuleTemplate.connect.makeRule(priority: 3)
  #expect(connect.validationError() == nil)
  #expect(connect.triggers == [.headphonesConnected])
  #expect(connect.actions.listeningMode == .quiet)
  #expect(connect.restoreOnEnd == false)

  let podcasts = RuleTemplate.podcasts.makeRule(priority: 4)
  #expect(podcasts.validationError() == nil)
  #expect(podcasts.actions.eqPreset == .builtIn(BuiltInEQPreset.vocal.rawValue))
}

@Test func priorityNormalizationAssignsUniqueContiguousStableOrder() {
  let a = sampleRule(name: "A", priority: 5, id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  let b = sampleRule(name: "B", priority: 1, id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
  let c = sampleRule(name: "C", priority: 1, id: UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!)
  let d = sampleRule(name: "D", priority: 1, id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  let normalized = RulePriority.normalize([a, b, c, d])
  // Ascending numeric priority first; ties keep declaration order.
  #expect(normalized.map(\.name) == ["B", "C", "D", "A"])
  #expect(normalized.map(\.priority) == [1, 2, 3, 4])
  // Idempotent on re-normalize.
  #expect(RulePriority.normalize(normalized) == normalized)
}

@Test func editorDraftBuildsRuleAndNormalizesInputs() {
  var draft = RuleEditorDraft()
  draft.name = "  My   Music Rule "
  draft.triggerKind = .frontmostApp
  draft.appBundleID = "  com.apple.Music "
  draft.appName = " Music "
  draft.listeningMode = .immersion
  draft.immersive = .still
  draft.eqPreset = .builtIn("vocal")
  draft.restoreOnEnd = false
  let rule = draft.makeRule(id: UUID(), priority: 3)
  #expect(rule.name == "My Music Rule")
  #expect(
    rule.triggers == [.frontmostApp(bundleIDs: ["com.apple.Music"], names: ["Music"])])
  #expect(rule.actions == RuleActions(
    listeningMode: .immersion, immersive: .still, eqPreset: .builtIn("vocal")))
  #expect(rule.restoreOnEnd == false)
  #expect(rule.validationError() == nil)

  // Switching the draft away from Immersion drops the immersive action.
  var nonImmersion = draft
  nonImmersion.listeningMode = .quiet
  let noImmersive = nonImmersion.makeRule(id: UUID(), priority: 4)
  #expect(noImmersive.actions.immersive == nil)
}

@Test func fileRuleStoreMissingFileReturnsEmptyWithoutError() {
  let url = tempRulesURL()
  let store = FileRuleStore(fileURL: url)
  let loaded = store.load()
  #expect(loaded.rules.isEmpty)
  #expect(loaded.error == nil)
  #expect(loaded.droppedEntryCount == 0)
}

@Test func fileRuleStorePersistsAcrossReinitializationAndNormalizesPriorities() throws {
  let url = tempRulesURL()
  let store = FileRuleStore(fileURL: url)
  let first = sampleRule(name: "Meeting", priority: 4)
  let second = sampleRule(
    name: "Music",
    priority: 2,
    triggers: [.frontmostApp(bundleIDs: ["com.apple.Music"], names: [])],
    actions: RuleActions(listeningMode: .quiet, eqPreset: .builtIn("bassPlus"))
  )
  try store.save([first, second])

  let reloaded = FileRuleStore(fileURL: url).load()
  #expect(reloaded.error == nil)
  #expect(reloaded.droppedEntryCount == 0)
  #expect(reloaded.rules.map(\.name) == ["Music", "Meeting"])
  #expect(reloaded.rules.map(\.priority) == [1, 2])
  #expect(reloaded.rules[0].id == second.id)
  #expect(reloaded.rules[1].id == first.id)

  let raw = try String(contentsOf: url, encoding: .utf8)
  #expect(raw.contains("\"schemaVersion\" : 1"))
  #expect(raw.contains("\"rules\""))
}

@Test func fileRuleStoreRecoversFromCorruptMissingOrUnsupportedFiles() throws {
  let url = tempRulesURL()
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  let store = FileRuleStore(fileURL: url)

  try Data("{not json".utf8).write(to: url)
  let corrupt = store.load()
  #expect(corrupt.rules.isEmpty)
  #expect(corrupt.error != nil)

  try Data("[]".utf8).write(to: url)
  let wrongShape = store.load()
  #expect(wrongShape.rules.isEmpty)
  #expect(wrongShape.error != nil)

  let future = """
  {"schemaVersion": 99, "rules": []}
  """
  try Data(future.utf8).write(to: url)
  let unsupported = store.load()
  #expect(unsupported.rules.isEmpty)
  #expect(unsupported.error?.contains("99") == true)

  let missingRules = """
  {"schemaVersion": 1}
  """
  try Data(missingRules.utf8).write(to: url)
  #expect(store.load().error != nil)
}

@Test func fileRuleStoreDropsInvalidAndDuplicateEntriesButKeepsValidOnes() throws {
  let url = tempRulesURL()
  let validID = UUID()
  let valid = sampleRule(name: "Valid", priority: 2, id: validID)
  let duplicateID = sampleRule(name: "Duplicate", priority: 3, id: validID)
  let emptyName = sampleRule(name: "   ", priority: 1)
  let unsupportedTrigger = ContextRule(
    id: UUID(),
    name: "Future",
    priority: 1,
    triggers: [.unknown("future")],
    actions: RuleActions(listeningMode: .quiet)
  )
  let encoder = JSONEncoder()
  let encoderData = try encoder.encode([valid, duplicateID, emptyName, unsupportedTrigger])
  let ruleObjects = try JSONSerialization.jsonObject(with: encoderData) as! [Any]
  let document: [String: Any] = [
    "schemaVersion": 1,
    "rules": ruleObjects + [["garbage": true]],
  ]
  let documentData = try JSONSerialization.data(withJSONObject: document)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try documentData.write(to: url)

  let loaded = FileRuleStore(fileURL: url).load()
  #expect(loaded.rules.count == 1)
  #expect(loaded.rules.first?.id == validID)
  #expect(loaded.rules.first?.priority == 1)
  #expect(loaded.droppedEntryCount == 4)
  #expect(loaded.error?.contains("4") == true)
}

@Test func defaultFileRuleStorePointsAtApplicationSupportQuietControl() {
  let store = FileRuleStore.defaultStore()
  #expect(store.fileURL.lastPathComponent == "rules.json")
  #expect(store.fileURL.deletingLastPathComponent().lastPathComponent == "QuietControl")
  #expect(store.fileURL.path.contains("Application Support"))
}

@Test func inMemoryRuleStoreRoundTripsAndPreservesLoadError() throws {
  let rule = sampleRule()
  let store = InMemoryRuleStore(initial: [rule], loadError: "Ignored 1 invalid rule entry")
  let loaded = store.load()
  #expect(loaded.rules.map(\.id) == [rule.id])
  #expect(loaded.error == "Ignored 1 invalid rule entry")
  let second = sampleRule(name: "Second", priority: 0)
  try store.save([second])
  #expect(store.load().rules.map(\.id) == [second.id])
  #expect(store.load().rules.first?.priority == 1)
}
