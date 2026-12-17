import BmapCore
import BmapLink
import BmapSession
import Foundation
import Testing
import VirtualHeadphone

@testable import QuietControl

private func mapping(
  id: UUID = UUID(),
  label: String? = nil,
  enabled: Bool = true,
  priority: Int = 1,
  field: SmartEQMatchField,
  keyword: String,
  preset: SmartEQPresetReference = .builtIn("bassPlus")
) -> SmartEQMappingRule {
  SmartEQMappingRule(
    id: id,
    label: label,
    enabled: enabled,
    priority: priority,
    field: field,
    keyword: keyword,
    preset: preset
  )
}

private func track(
  title: String = "Track",
  artist: String? = nil,
  album: String? = nil,
  genre: String? = nil,
  trackNumber: UInt16? = nil,
  totalTracks: UInt16? = nil
) -> NowPlayingTrack {
  NowPlayingTrack(
    title: title,
    artist: artist,
    album: album,
    genre: genre,
    trackNumber: trackNumber,
    totalTracks: totalTracks
  )
}

private func customPreset(name: String, values: [Int] = [1, 2, 3]) throws -> CustomEQPreset {
  try CustomEQPreset(name: name, values: values)
}

@Test func smartEQMappingPrecedenceUsesPriorityThenDeclarationOrder() {
  let titleRule = mapping(priority: 1, field: .title, keyword: "live", preset: .builtIn("bright"))
  let genreRule = mapping(priority: 2, field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  let matched = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(title: "Live at the Jazz Club", genre: "Jazz")),
    rules: [genreRule, titleRule],
    customPresets: []
  )
  guard case .matched(let winner, let preset) = matched else {
    Issue.record("expected match")
    return
  }
  #expect(winner.id == titleRule.id)
  #expect(preset == .builtIn(.bright))

  // Lower numeric priority wins even when declared later.
  var higherGenre = genreRule
  higherGenre.priority = 0
  let prioritized = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(title: "Live at the Jazz Club", genre: "Jazz")),
    rules: [titleRule, higherGenre],
    customPresets: []
  )
  guard case .matched(let priorityWinner, let priorityPreset) = prioritized else {
    Issue.record("expected match")
    return
  }
  #expect(priorityWinner.id == higherGenre.id)
  #expect(priorityPreset == .builtIn(.vocal))

  // Equal priority keeps declaration order.
  let first = mapping(priority: 1, field: .title, keyword: "rock", preset: .builtIn("bassPlus"))
  let second = mapping(priority: 1, field: .title, keyword: "rock", preset: .builtIn("bright"))
  let tied = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(title: "Rock Anthem")),
    rules: [first, second],
    customPresets: []
  )
  guard case .matched(let tieWinner, _) = tied else {
    Issue.record("expected match")
    return
  }
  #expect(tieWinner.id == first.id)

  // Disabled rules are skipped.
  var disabled = first
  disabled.enabled = false
  let skipped = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(title: "Rock Anthem")),
    rules: [disabled, second],
    customPresets: []
  )
  guard case .matched(let skipWinner, _) = skipped else {
    Issue.record("expected match")
    return
  }
  #expect(skipWinner.id == second.id)

  // Priority normalization sorts and renumbers 1...n.
  let normalized = SmartEQPriority.normalize([
    mapping(priority: 5, field: .genre, keyword: "a"),
    mapping(priority: 2, field: .genre, keyword: "b"),
    mapping(priority: 2, field: .genre, keyword: "c"),
  ])
  #expect(normalized.map(\.keyword) == ["b", "c", "a"])
  #expect(normalized.map(\.priority) == [1, 2, 3])
}

@Test func smartEQMappingMatchesAllFieldsCaseAndDiacriticInsensitive() throws {
  let appRule = mapping(field: .appBundleID, keyword: "com.apple.Music")
  let appContext = SmartEQMatchContext(
    track: track(genre: "Jazz"), appBundleID: "COM.APPLE.MUSIC")
  guard case .matched = SmartEQMappingEvaluator.evaluate(
    context: appContext, rules: [appRule], customPresets: [])
  else {
    Issue.record("app bundle ID should match case-insensitively")
    return
  }
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      appRule, context: SmartEQMatchContext(track: track(), appBundleID: nil)) == false)
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      appRule, context: SmartEQMatchContext(track: track(), appBundleID: "com.other.app")) == false)

  let genreRule = mapping(field: .genre, keyword: "  JAZZ ")
  #expect(genreRule.keyword == "JAZZ")
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      genreRule, context: SmartEQMatchContext(track: track(genre: "Jäzz Fusion"))))

  let titleRule = mapping(field: .title, keyword: "blue   song")
  #expect(titleRule.keyword == "blue song")
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      titleRule, context: SmartEQMatchContext(track: track(title: "The BLUE song (Live)"))))

  let artistRule = mapping(field: .artist, keyword: "miles")
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      artistRule, context: SmartEQMatchContext(track: track(artist: "Miles Davis"))))
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      artistRule, context: SmartEQMatchContext(track: track(artist: nil))) == false)
  #expect(
    SmartEQMappingEvaluator.ruleMatches(
      artistRule, context: SmartEQMatchContext(track: nil)) == false)
}

@Test func smartEQMappingResolvesBuiltInAndCustomPresetsByIdAndName() throws {
  let warm = try customPreset(name: "Warm")
  let customPresets = [warm]

  #expect(SmartEQPresetReference.builtIn("bassPlus").resolve(customPresets: []) == .builtIn(.bassPlus))
  #expect(SmartEQPresetReference.builtIn("Bass+").resolve(customPresets: []) == .builtIn(.bassPlus))
  #expect(SmartEQPresetReference.builtIn("flat").resolve(customPresets: []) == .builtIn(.flat))
  #expect(SmartEQPresetReference.builtIn("missing").resolve(customPresets: []) == nil)

  #expect(
    SmartEQPresetReference.custom(id: warm.id, name: nil).resolve(customPresets: customPresets)
      == .custom(warm))
  #expect(
    SmartEQPresetReference.custom(id: UUID(), name: "warm").resolve(customPresets: customPresets)
      == .custom(warm))
  #expect(
    SmartEQPresetReference.custom(id: UUID(), name: "missing").resolve(customPresets: customPresets)
      == nil)

  let rule = mapping(field: .genre, keyword: "jazz", preset: .custom(id: nil, name: "WARM"))
  guard case .matched(_, let resolved) = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(genre: "Jazz")),
    rules: [rule],
    customPresets: customPresets
  ) else {
    Issue.record("expected custom preset name resolution")
    return
  }
  #expect(resolved == .custom(warm))

  // A first matching rule with a missing preset reports unavailable instead of
  // silently falling through to a lower-priority matching rule.
  let missingRule = mapping(
    priority: 1, field: .genre, keyword: "jazz", preset: .custom(id: UUID(), name: nil))
  let fallbackRule = mapping(
    priority: 2, field: .genre, keyword: "jazz", preset: .builtIn("vocal"))
  guard case .presetUnavailable(let unavailableRule) = SmartEQMappingEvaluator.evaluate(
    context: SmartEQMatchContext(track: track(genre: "Jazz")),
    rules: [missingRule, fallbackRule],
    customPresets: customPresets
  ) else {
    Issue.record("expected unavailable preset result")
    return
  }
  #expect(unavailableRule.id == missingRule.id)
}

@Test func smartEQMappingNoMatchAndTemplateRules() {
  let rules = [
    mapping(field: .genre, keyword: "jazz", preset: .builtIn("vocal")),
    mapping(field: .title, keyword: "podcast", preset: .builtIn("podcast")),
  ]
  #expect(
    SmartEQMappingEvaluator.evaluate(
      context: SmartEQMatchContext(track: track(title: "Rock Song", genre: "Rock")),
      rules: rules,
      customPresets: []
    ) == .noMatch)
  #expect(
    SmartEQMappingEvaluator.evaluate(
      context: SmartEQMatchContext(track: nil, appBundleID: "com.apple.Music"),
      rules: rules,
      customPresets: []
    ) == .noMatch)
  #expect(
    SmartEQMappingEvaluator.evaluate(
      context: SmartEQMatchContext(track: track(genre: "Rock")),
      rules: [mapping(enabled: false, field: .genre, keyword: "rock")],
      customPresets: []
    ) == .noMatch)

  let template = SmartEQDefaultMappings.templateRules()
  #expect(template.count == 7)
  #expect(template.map(\.priority) == Array(1...7))
  #expect(template.allSatisfy { $0.isValid })
  #expect(template.first { $0.field == .genre && $0.keyword == "jazz" }?.preset == .builtIn("vocal"))
  #expect(
    template.first { $0.field == .title && $0.keyword == "podcast" }?.preset
      == .builtIn("podcast"))
}

@Test func smartEQMappingValidationRejectsEmptyLongAndInvalidFields() {
  #expect(mapping(field: .genre, keyword: "   ").validationError == .emptyKeyword)
  #expect(
    mapping(field: .genre, keyword: String(repeating: "a", count: 65)).validationError
      == .keywordTooLong)
  #expect(
    mapping(
      label: String(repeating: "b", count: 65), field: .genre, keyword: "jazz"
    ).validationError == .labelTooLong)
  #expect(
    mapping(field: .genre, keyword: "jazz", preset: .custom(id: nil, name: nil)).validationError
      == .invalidPreset)
  #expect(
    mapping(field: .genre, keyword: "jazz", preset: .builtIn("  ")).validationError
      == .invalidPreset)
  let valid = mapping(label: "  Jazz   nights ", field: .genre, keyword: "  jazz   nights ")
  #expect(valid.label == "Jazz nights")
  #expect(valid.keyword == "jazz nights")
  #expect(valid.validationError == nil)
}

@Test func smartEQConfigurationStoreRoundTripsAndRecoversFromCorruption() throws {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("qc-smart-eq-tests-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let fileURL = directory.appendingPathComponent("smart-eq.json")
  let store = FileSmartEQStore(fileURL: fileURL)

  // Missing file -> off by default, empty mappings, no error.
  let missing = store.load()
  #expect(missing.configuration == .default)
  #expect(missing.configuration.enabled == false)
  #expect(missing.configuration.fallbackPreset == .flat)
  #expect(missing.error == nil)

  let warm = try customPreset(name: "Warm")
  let saved = SmartEQConfiguration(
    enabled: true,
    fallbackPreset: .custom(id: warm.id, name: warm.name),
    mappings: [
      mapping(label: "Jazz", priority: 4, field: .genre, keyword: "jazz", preset: .builtIn("vocal")),
      mapping(label: "App", priority: 2, field: .appBundleID, keyword: "com.apple.Music"),
      mapping(label: "Warm", priority: 2, field: .title, keyword: "warm", preset: .custom(id: warm.id, name: warm.name)),
    ]
  )
  try store.save(saved)
  let loaded = store.load()
  #expect(loaded.error == nil)
  #expect(loaded.droppedEntryCount == 0)
  #expect(loaded.configuration.enabled == true)
  #expect(loaded.configuration.fallbackPreset == .custom(id: warm.id, name: warm.name))
  #expect(loaded.configuration.mappings.map(\.priority) == [1, 2, 3])
  #expect(loaded.configuration.mappings.map(\.label) == ["App", "Warm", "Jazz"])
  #expect(loaded.configuration.mappings.map(\.field) == [.appBundleID, .title, .genre])
  #expect(loaded.configuration.mappings.map(\.keyword) == ["com.apple.Music", "warm", "jazz"])
  #expect(loaded.configuration.mappings.map(\.preset) == [
    .builtIn("bassPlus"),
    .custom(id: warm.id, name: warm.name),
    .builtIn("vocal"),
  ])

  // Corrupt JSON recovers to disabled default + recorded error.
  try Data("{not json".utf8).write(to: fileURL)
  let corrupt = store.load()
  #expect(corrupt.configuration == .default)
  #expect(corrupt.error != nil)

  // Wrong top-level shape and future schema version.
  try JSONSerialization.data(withJSONObject: [1, 2, 3]).write(to: fileURL)
  #expect(store.load().configuration == .default)
  #expect(store.load().error != nil)
  try JSONSerialization.data(withJSONObject: [
    "schemaVersion": 2, "enabled": true, "mappings": [],
  ]).write(to: fileURL)
  let future = store.load()
  #expect(future.configuration == .default)
  #expect(future.error?.contains("version") == true)

  // Partial invalid mappings keep valid entries, drop invalid/duplicate IDs, and
  // normalize priorities; invalid fallback defaults to Flat with an error.
  let validID = UUID()
  let duplicateID = UUID()
  let duplicateEntry: [String: Any] = [
    "id": duplicateID.uuidString,
    "enabled": true,
    "priority": 7,
    "field": "genre",
    "keyword": "rock",
    "preset": ["kind": "builtIn", "id": "bright"],
  ]
  let raw: [String: Any] = [
    "schemaVersion": 1,
    "enabled": true,
    "fallbackPreset": ["kind": "unknownKind", "id": "x"],
    "mappings": [
      [
        "id": validID.uuidString,
        "enabled": true,
        "priority": 5,
        "field": "genre",
        "keyword": "jazz",
        "preset": ["kind": "builtIn", "id": "vocal"],
      ],
      [
        "id": UUID().uuidString,
        "enabled": true,
        "priority": 1,
        "field": "genre",
        "keyword": "   ",
        "preset": ["kind": "builtIn", "id": "vocal"],
      ],
      duplicateEntry,
      duplicateEntry,
      [
        "id": UUID().uuidString,
        "enabled": true,
        "priority": 2,
        "field": "futureField",
        "keyword": "x",
        "preset": ["kind": "builtIn", "id": "vocal"],
      ],
    ],
  ]
  try JSONSerialization.data(withJSONObject: raw).write(to: fileURL)
  let partial = store.load()
  #expect(partial.droppedEntryCount == 3)
  #expect(partial.error?.contains("3") == true)
  #expect(partial.configuration.fallbackPreset == .flat)
  #expect(partial.configuration.mappings.count == 2)
  #expect(partial.configuration.mappings.map(\.keyword) == ["jazz", "rock"])
  #expect(partial.configuration.mappings.map(\.priority) == [1, 2])

  // Empty file acts like missing/default.
  try Data().write(to: fileURL)
  #expect(store.load().configuration == .default)
  #expect(store.load().error == nil)

  let defaultStore = FileSmartEQStore.defaultStore()
  #expect(defaultStore.fileURL.path.hasSuffix("Application Support/QuietControl/smart-eq.json"))
}
