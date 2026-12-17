import BmapCore
import BmapLink
import BmapSession
import Foundation
import MacAudio

// MARK: - Shared rule runtime types

enum RuleField: String, CaseIterable, Equatable, Hashable, Sendable {
  case mode
  case immersive
  case eq
}

enum RuleFailureReason: Error, Equatable, Sendable, CustomStringConvertible {
  case notReady
  case busy
  case unsupported
  case rejected
  case timeout
  case disconnected
  case invalidRule
  case unknownPreset
  case notInImmersion
  case failed

  var description: String {
    switch self {
    case .notReady: "Headphone session is not ready"
    case .busy: "Another headphone operation is in progress"
    case .unsupported: "The device or firmware does not support this action"
    case .rejected: "The headphones rejected the action"
    case .timeout: "The action timed out"
    case .disconnected: "Headphones disconnected"
    case .invalidRule: "The rule action is invalid"
    case .unknownPreset: "The selected EQ preset is unavailable"
    case .notInImmersion: "Immersive Audio requires Immersion mode"
    case .failed: "The action failed"
    }
  }
}

enum RuleExecutionStatus: Equatable, Sendable {
  case inactive
  case active
  case applying
  case failed(RuleFailureReason)

  var isFailed: Bool {
    if case .failed = self { return true }
    return false
  }
}

enum RuleSkipReason: Equatable, Sendable {
  case alreadySatisfied
  case manualOverride
  case disabledTriggerUnsupported
}

/// Snapshot of confirmed device state used for skip-already-confirmed checks
/// and capturing restore baselines before a rule changes a field.
struct RuleDeviceSnapshot: Equatable, Sendable {
  let isReady: Bool
  let mode: RuleListeningMode?
  let immersive: RuleImmersiveTarget?
  let eqBands: [Int]?

  init(
    isReady: Bool = false,
    mode: RuleListeningMode? = nil,
    immersive: RuleImmersiveTarget? = nil,
    eqBands: [Int]? = nil
  ) {
    self.isReady = isReady
    self.mode = mode
    self.immersive = immersive
    self.eqBands = eqBands
  }
}

enum RuleFieldOutcome: Equatable, Sendable {
  case applied
  case skippedAlreadySatisfied
  case skippedNotReady
  case failed(RuleFailureReason)
}

/// Result of an explicit manual "Run Rule" automation request.
enum RuleManualRunOutcome: Equatable, Sendable {
  case applied
  case skippedAlreadySatisfied
  case failed(String)
}

enum RuleEQTarget: Equatable, Sendable {
  case preset(RuleEQPreset)
  case bands([Int])
}

struct RuleFrontmostApp: Equatable, Hashable, Sendable {
  let bundleID: String?
  let name: String?

  init(bundleID: String?, name: String?) {
    let trimmedBundle = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.bundleID = (trimmedBundle?.isEmpty == false) ? trimmedBundle : nil
    self.name = (trimmedName?.isEmpty == false) ? trimmedName : nil
  }
}

enum FocusRuleState: Equatable, Sendable {
  case unsupported
  case inactive
  case active
}

struct RunningAppOption: Equatable, Hashable, Identifiable, Sendable {
  let bundleID: String
  let name: String

  var id: String { bundleID }
}

/// In-memory redacted activity log event. Raw app names/paths, device names
/// and addresses are never stored; frontmost app context logs only bundle ID.
enum RuleActivityEvent: Equatable, Sendable {
  case microphoneInUse(Bool)
  case frontmostAppChanged(bundleID: String?)
  case headphonesConnected(Bool)
  case boseAudioOutput(Bool)
  case focusChanged(FocusRuleState)
  case ruleApplied(ruleName: String, actions: RuleActions)
  case ruleRestored(ruleName: String, field: RuleField)
  case ruleRestoreFailed(ruleName: String, field: RuleField, reason: RuleFailureReason)
  case ruleFailed(ruleName: String, reason: RuleFailureReason)
  case ruleSkipped(ruleName: String, reason: RuleSkipReason)
  case manualOverride(field: RuleField)
  case dryRun(ruleName: String, matched: Bool, actions: RuleActions, ready: Bool)
}

enum RuleActivityOutcome: String, Equatable, Sendable {
  case info
  case applied
  case restored
  case skipped
  case failed
  case dryRun
}

struct RuleActivityEntry: Equatable, Sendable, Identifiable {
  let id: UUID
  let timestamp: Date
  let event: RuleActivityEvent
  let outcome: RuleActivityOutcome

  init(
    id: UUID = UUID(),
    timestamp: Date,
    event: RuleActivityEvent,
    outcome: RuleActivityOutcome
  ) {
    self.id = id
    self.timestamp = timestamp
    self.event = event
    self.outcome = outcome
  }
}

// MARK: - Context events / providers / executor

enum RuleContextEvent: Equatable, Sendable {
  case microphoneInUseChanged(Bool)
  case frontmostAppChanged(RuleFrontmostApp?)
  case headphonesConnectedChanged(Bool)
  case boseAudioOutputChanged(Bool)
  case focusChanged(FocusRuleState)
  case deviceReadyChanged(Bool)
}

struct RuleEngineContext: Equatable, Sendable {
  var microphoneInUse = false
  var frontmostApp: RuleFrontmostApp?
  var headphonesConnected = false
  var boseAudioOutput = false
  var focus: FocusRuleState = .unsupported
  var deviceReady = false
}

@MainActor
protocol FrontmostAppMonitoring: AnyObject {
  var currentApp: RuleFrontmostApp? { get }
  func start(onChange: @escaping @Sendable (RuleFrontmostApp?) -> Void)
  func stop()
  func runningApplications() -> [RunningAppOption]
}

@MainActor
protocol FocusContextProviding: AnyObject {
  var isSupported: Bool { get }
  var currentState: FocusRuleState { get }
  func start(onChange: @escaping @Sendable (FocusRuleState) -> Void)
  func stop()
}

@MainActor
protocol RuleActionExecuting: AnyObject {
  func ruleDeviceSnapshot() -> RuleDeviceSnapshot
  func ruleApplyMode(_ mode: RuleListeningMode) async -> RuleFieldOutcome
  func ruleApplyImmersive(_ target: RuleImmersiveTarget) async -> RuleFieldOutcome
  func ruleApplyEQ(_ target: RuleEQTarget) async -> RuleFieldOutcome
}

// MARK: - Rule engine

/// Event-driven, @MainActor rules engine owned by `AppModel`.
///
/// Only enabled rules whose triggers/conditions match the current context
/// participate. The lowest numeric priority (1 = highest) wins; ties are
/// resolved by normalized declaration order. Only one rule is active/applied
/// at a time; overlapping triggers re-evaluate deterministically once the
/// higher-priority context ends. Restore baselines are captured per field the
/// first time a rule changes it, and manual overrides clear pending restore for
/// that field until all matching contexts end. Failed actions are logged once
/// per trigger episode and are not retried in a loop.
@MainActor
final class RuleEngine {
  static let maxActivityEntries = 60

  weak var delegate: (any RuleActionExecuting)?
  var onChange: (([UUID: RuleExecutionStatus], [RuleActivityEntry]) -> Void)?

  private let clock: any BmapClock
  private let microAudioClock: any MacAudioClock
  private let microphoneProvider: any MicrophoneActivityProviding
  private let microphoneConfiguration: MicrophoneActivityConfiguration
  private let frontmostMonitor: any FrontmostAppMonitoring
  private let focusProvider: any FocusContextProviding
  private let now: @Sendable () -> Date

  private(set) var rules: [ContextRule] = []
  private(set) var context = RuleEngineContext()
  private(set) var statuses: [UUID: RuleExecutionStatus] = [:]
  private(set) var activity: [RuleActivityEntry] = []
  private(set) var isRunning = false

  private var activeRuleID: UUID?
  private var baseline: [RuleField: BaselineEntry] = [:]
  private var manualOverriddenFields: Set<RuleField> = []
  private var microphoneMonitor: MicrophoneActivityMonitor?
  private var microphoneMonitorStarted = false
  private var frontmostStarted = false
  private var focusStarted = false
  private var evaluationTask: Task<Void, Never>?
  private var needsEvaluation = false
  private var runRevision: UInt64 = 0

  private struct BaselineEntry: Equatable {
    let value: RuleBaseline
    let ruleName: String
  }

  private enum RuleBaseline: Equatable {
    case mode(RuleListeningMode)
    case immersive(RuleImmersiveTarget)
    case eq([Int])
  }

  init(
    clock: any BmapClock = BmapSystemClock(),
    microphoneClock: (any MacAudioClock)? = nil,
    microphoneProvider: any MicrophoneActivityProviding = NoopMicrophoneActivityProvider(),
    microphoneConfiguration: MicrophoneActivityConfiguration = .default,
    frontmostMonitor: any FrontmostAppMonitoring = NoopFrontmostAppMonitor(),
    focusProvider: any FocusContextProviding = GatedFocusMonitor(),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.clock = clock
    self.microAudioClock =
      microphoneClock
      ?? BmapMacAudioClock(clock: clock)
    self.microphoneProvider = microphoneProvider
    self.microphoneConfiguration = microphoneConfiguration
    self.frontmostMonitor = frontmostMonitor
    self.focusProvider = focusProvider
    self.now = now
  }

  // MARK: Lifecycle

  func start() {
    guard !isRunning else {
      syncRequiredMonitors()
      scheduleEvaluationIfNeeded()
      return
    }
    isRunning = true
    runRevision &+= 1
    syncRequiredMonitors()
    scheduleEvaluationIfNeeded()
    notifyStateChanged()
  }

  func stop() {
    isRunning = false
    runRevision &+= 1
    needsEvaluation = false
    evaluationTask?.cancel()
    evaluationTask = nil
    stopMonitors()
    activeRuleID = nil
    baseline.removeAll()
    manualOverriddenFields.removeAll()
    statuses = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, .inactive) })
    context = RuleEngineContext()
    notifyStateChanged()
  }

  /// Replaces the rule list (normalized priorities). Disabling/deleting the
  /// active rule clears ownership so evaluation restores affected fields or
  /// applies the next matching rule. Editing an active rule's definition
  /// re-evaluates it; unrelated updates are no-ops.
  func updateRules(_ newRules: [ContextRule]) {
    let normalized = RulePriority.normalize(newRules)
    let oldByID = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0) })
    for rule in normalized {
      if let old = oldByID[rule.id] {
        let definitionChanged =
          old.name != rule.name || old.triggers != rule.triggers
          || old.conditions != rule.conditions || old.actions != rule.actions
          || old.restoreOnEnd != rule.restoreOnEnd
        if !old.enabled && rule.enabled {
          // Explicit re-enable: next trigger applies normally.
          manualOverriddenFields.removeAll()
        }
        if definitionChanged {
          if activeRuleID == rule.id {
            activeRuleID = nil
          }
          statuses[rule.id] = .inactive
        }
      }
    }
    let newIDs = Set(normalized.map(\.id))
    for old in rules where !newIDs.contains(old.id) {
      if activeRuleID == old.id {
        activeRuleID = nil
      }
      statuses.removeValue(forKey: old.id)
    }
    for rule in normalized {
      if !rule.enabled {
        if activeRuleID == rule.id {
          activeRuleID = nil
        }
        statuses[rule.id] = .inactive
      } else if statuses[rule.id] == nil {
        statuses[rule.id] = .inactive
      }
    }
    rules = normalized
    syncRequiredMonitors()
    scheduleEvaluationIfNeeded()
    notifyStateChanged()
  }

  /// Event hook used by providers, AppModel session/MacAudio integration, and
  /// tests/future automation. Repeated identical events are deduped.
  func handle(_ event: RuleContextEvent) {
    switch event {
    case .microphoneInUseChanged(let active):
      guard context.microphoneInUse != active else { return }
      context.microphoneInUse = active
      appendActivity(.microphoneInUse(active), outcome: .info)
    case .frontmostAppChanged(let app):
      let normalized: RuleFrontmostApp?
      if let app {
        let mapped = RuleFrontmostApp(bundleID: app.bundleID, name: app.name)
        normalized = (mapped.bundleID == nil && mapped.name == nil) ? nil : mapped
      } else {
        normalized = nil
      }
      if context.frontmostApp == normalized { return }
      context.frontmostApp = normalized
      appendActivity(.frontmostAppChanged(bundleID: normalized?.bundleID), outcome: .info)
    case .headphonesConnectedChanged(let connected):
      guard context.headphonesConnected != connected else { return }
      context.headphonesConnected = connected
      appendActivity(.headphonesConnected(connected), outcome: .info)
    case .boseAudioOutputChanged(let active):
      guard context.boseAudioOutput != active else { return }
      context.boseAudioOutput = active
      appendActivity(.boseAudioOutput(active), outcome: .info)
    case .focusChanged(let state):
      guard context.focus != state else { return }
      context.focus = state
      if state != .unsupported {
        appendActivity(.focusChanged(state), outcome: .info)
      }
    case .deviceReadyChanged(let ready):
      guard context.deviceReady != ready else { return }
      context.deviceReady = ready
    }
    notifyStateChanged()
    scheduleEvaluationIfNeeded()
  }

  /// Called by AppModel when a manual user choice changes a rule-affected
  /// field. Clears any pending restore baseline and prevents the active rule
  /// from overwriting that field until all matching triggers end.
  func handleManualOverride(_ field: RuleField) {
    guard isRunning else { return }
    let hasActiveContext =
      activeRuleID != nil || baseline[field] != nil || !matchingRules().isEmpty
    guard hasActiveContext else { return }
    let hadBaseline = baseline.removeValue(forKey: field) != nil
    let wasAlreadyOverridden = manualOverriddenFields.contains(field)
    manualOverriddenFields.insert(field)
    if hadBaseline || !wasAlreadyOverridden {
      appendActivity(.manualOverride(field: field), outcome: .skipped)
      notifyStateChanged()
    }
  }

  func clearActivity() {
    activity.removeAll()
    notifyStateChanged()
  }

  /// Pure dry-run for the editor/list Test button: computes whether the rule
  /// matches the current context and what actions it would plan, logs it to
  /// the activity log, and performs no headphone writes or status changes.
  @discardableResult
  func dryRun(rule: ContextRule) -> RuleActivityEntry? {
    guard rule.validationError() == nil else { return nil }
    let snapshot = delegate?.ruleDeviceSnapshot() ?? RuleDeviceSnapshot()
    let matched = ruleEnabledMatchIgnoringEnabled(rule)
    let entry = appendActivity(
      .dryRun(
        ruleName: ContextRule.normalizedName(rule.name),
        matched: matched,
        actions: rule.actions,
        ready: snapshot.isReady
      ),
      outcome: .dryRun
    )
    notifyStateChanged()
    return entry
  }

  /// Runs a saved, enabled rule's actions immediately through the same
  /// validated delegate paths used by context triggers. This is an explicit
  /// automation request (not a dry run): the rule need not match the current
  /// context, but it must be enabled, valid, and the device ready. No restore
  /// baseline is captured for a manual run, and overlapping evaluation/apply
  /// work is refused as busy rather than interleaving writes.
  func runRuleNow(id: UUID) async -> RuleManualRunOutcome {
    guard isRunning, let delegate else {
      return .failed("Rules engine is not running")
    }
    guard let rule = rules.first(where: { $0.id == id }) else {
      return .failed("Rule not found")
    }
    guard rule.enabled else {
      return .failed("Rule is disabled")
    }
    guard rule.validationError() == nil else {
      return .failed("Rule is invalid")
    }
    if evaluationTask != nil || activeRuleID != nil
      || statuses.values.contains(.applying)
    {
      return .failed(RuleFailureReason.busy.description)
    }
    let snapshot = delegate.ruleDeviceSnapshot()
    guard snapshot.isReady else {
      return .failed(RuleFailureReason.notReady.description)
    }
    let activityCountBefore = activity.count
    let failure = await applyCandidate(
      rule, initialSnapshot: snapshot, captureBaselines: false)
    if let failure {
      return .failed(failure.description)
    }
    if activity.count > activityCountBefore, let last = activity.last, last.outcome == .skipped {
      return .skippedAlreadySatisfied
    }
    return .applied
  }

  /// Running apps supplied by the injected frontmost monitor for the rule
  /// editor's optional app picker (empty for the inert test provider).
  func runningApplications() -> [RunningAppOption] {
    frontmostMonitor.runningApplications()
  }

  var isFocusSupported: Bool {
    focusProvider.isSupported
  }

  /// True when the rules engine owns the EQ field through an active rule EQ
  /// action or a manual EQ override while a rule context is matched. Smart EQ
  /// defers to rules while this is true (QC-23).
  var isEQControlledByRules: Bool {
    if manualOverriddenFields.contains(.eq) { return true }
    if let activeRuleID,
      let rule = rules.first(where: { $0.id == activeRuleID }),
      rule.actions.eqPreset != nil
    {
      return true
    }
    return false
  }

  /// Feed a simulated context event through the same event path for tests and
  /// future automation surfaces. No real hardware is touched directly; any
  /// matching rule still applies through the normal confirmed AppModel path.
  func simulate(_ event: RuleContextEvent) {
    handle(event)
  }

  // MARK: Matching / evaluation

  private var enabledRules: [ContextRule] {
    rules.filter(\.enabled)
  }

  private func scheduleEvaluationIfNeeded() {
    guard isRunning else { return }
    if enabledRules.isEmpty && activeRuleID == nil && baseline.isEmpty {
      return
    }
    scheduleEvaluation()
  }

  private func scheduleEvaluation() {
    guard isRunning else { return }
    needsEvaluation = true
    guard evaluationTask == nil else { return }
    let revision = runRevision
    evaluationTask = Task { [weak self] in
      await self?.runEvaluationLoop(revision: revision)
    }
  }

  private func runEvaluationLoop(revision: UInt64) async {
    while isRunning, revision == runRevision, needsEvaluation {
      needsEvaluation = false
      await evaluateOnce()
    }
    guard revision == runRevision else { return }
    evaluationTask = nil
    if needsEvaluation, isRunning {
      scheduleEvaluation()
    }
  }

  private func matchingRules() -> [ContextRule] {
    enabledRules.filter { ruleMatches($0) }
  }

  private func ruleMatches(_ rule: ContextRule) -> Bool {
    guard rule.validationError() == nil else { return false }
    guard conditionsMatch(rule.conditions) else { return false }
    return rule.triggers.contains { triggerMatches($0) }
  }

  private func ruleEnabledMatchIgnoringEnabled(_ rule: ContextRule) -> Bool {
    guard conditionsMatch(rule.conditions) else { return false }
    return rule.triggers.contains { triggerMatches($0) }
  }

  private func conditionsMatch(_ conditions: RuleConditions) -> Bool {
    guard !conditions.appBundleIDFilter.isEmpty else { return true }
    guard let bundleID = context.frontmostApp?.bundleID?.lowercased() else { return false }
    return conditions.appBundleIDFilter.contains { $0.lowercased() == bundleID }
  }

  private func triggerMatches(_ trigger: ContextTrigger) -> Bool {
    switch trigger {
    case .microphoneInUse:
      return context.microphoneInUse
    case .frontmostApp(let bundleIDs, let names):
      guard let app = context.frontmostApp else { return false }
      let blockID = app.bundleID?.lowercased()
      let appName = app.name?.lowercased()
      if let blockID, bundleIDs.contains(where: { $0.lowercased() == blockID }) {
        return true
      }
      if let appName, names.contains(where: { $0.lowercased() == appName }) {
        return true
      }
      return false
    case .headphonesConnected:
      return context.headphonesConnected
    case .boseAudioOutput:
      return context.boseAudioOutput
    case .focus:
      return focusProvider.isSupported && context.focus == .active
    case .unknown:
      return false
    }
  }

  private func evaluateOnce() async {
    guard isRunning, let delegate else {
      notifyStateChanged()
      return
    }
    let snapshot = delegate.ruleDeviceSnapshot()
    let matching = matchingRules()
    let candidate = matching.first
    let candidateID = candidate?.id

    for rule in rules where rule.id != candidateID {
      if statuses[rule.id] != .inactive {
        statuses[rule.id] = .inactive
      }
    }

    guard let candidate else {
      let fields = RuleField.allCases.filter { baseline[$0] != nil }
      for field in fields {
        await restoreBaselineField(field)
      }
      baseline.removeAll()
      manualOverriddenFields.removeAll()
      activeRuleID = nil
      for rule in rules {
        statuses[rule.id] = .inactive
      }
      notifyStateChanged()
      return
    }

    let candidateTargets = Set(candidate.actions.targetedFields)
    let orphanedFields = RuleField.allCases.filter {
      baseline[$0] != nil && !candidateTargets.contains($0)
    }
    for field in orphanedFields {
      await restoreBaselineField(field)
    }

    let sameActive = activeRuleID == candidate.id
    let currentStatus = statuses[candidate.id] ?? .inactive
    let failedNotReadyRetry: Bool
    if sameActive, case .failed(.notReady) = currentStatus {
      failedNotReadyRetry = snapshot.isReady && context.deviceReady
    } else {
      failedNotReadyRetry = false
    }
    let shouldApply = !sameActive || failedNotReadyRetry

    if shouldApply {
      if !snapshot.isReady {
        activeRuleID = candidate.id
        statuses[candidate.id] = .failed(.notReady)
        appendActivity(.ruleFailed(ruleName: candidate.name, reason: .notReady), outcome: .failed)
        notifyStateChanged()
        return
      }
      activeRuleID = candidate.id
      statuses[candidate.id] = .applying
      notifyStateChanged()
      let failure = await applyCandidate(candidate, initialSnapshot: snapshot)
      if let failure {
        statuses[candidate.id] = .failed(failure)
      } else {
        statuses[candidate.id] = .active
      }
    } else if activeRuleID == candidate.id {
      // Preserve the existing active/failed status for the same trigger
      // episode; repeated context events never re-issue actions.
      if statuses[candidate.id] == nil {
        statuses[candidate.id] = .active
      }
    }
    notifyStateChanged()
  }

  private func applyCandidate(
    _ rule: ContextRule,
    initialSnapshot: RuleDeviceSnapshot,
    captureBaselines: Bool = true
  ) async -> RuleFailureReason? {
    guard let delegate else { return .failed }
    var appliedActions = RuleActions()
    var skippedManual = false
    var allSatisfied = true
    var snapshot = initialSnapshot

    // 1. Listening mode first (Immersion makes Immersive Audio applicable).
    if let mode = rule.actions.listeningMode {
      if manualOverriddenFields.contains(.mode) {
        skippedManual = true
        allSatisfied = false
      } else {
        let previousMode = snapshot.mode
        let outcome = await delegate.ruleApplyMode(mode)
        switch outcome {
        case .applied:
          allSatisfied = false
          appliedActions.listeningMode = mode
          recordBaselineIfNeeded(field: .mode, rule: rule, capture: captureBaselines) {
            guard let previousMode else { return nil }
            return .mode(previousMode)
          }
        case .skippedAlreadySatisfied:
          if !rule.restoreOnEnd { baseline[.mode] = nil }
        case .skippedNotReady:
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: .notReady), outcome: .failed)
          return .notReady
        case .failed(let reason):
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: reason), outcome: .failed)
          return reason
        }
        snapshot = delegate.ruleDeviceSnapshot()
      }
    }

    // 2. Immersive Audio Still/Motion (only meaningful in Immersion).
    if let immersive = rule.actions.immersive {
      if manualOverriddenFields.contains(.immersive) {
        skippedManual = true
        allSatisfied = false
      } else {
        let previousImmersive = snapshot.immersive
        let outcome = await delegate.ruleApplyImmersive(immersive)
        switch outcome {
        case .applied:
          allSatisfied = false
          appliedActions.immersive = immersive
          recordBaselineIfNeeded(field: .immersive, rule: rule, capture: captureBaselines) {
            guard let previousImmersive else { return nil }
            return .immersive(previousImmersive)
          }
        case .skippedAlreadySatisfied:
          if !rule.restoreOnEnd { baseline[.immersive] = nil }
        case .skippedNotReady:
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: .notReady), outcome: .failed)
          return .notReady
        case .failed(let reason):
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: reason), outcome: .failed)
          return reason
        }
        snapshot = delegate.ruleDeviceSnapshot()
      }
    }

    // 3. EQ preset last.
    if let eqPreset = rule.actions.eqPreset {
      if manualOverriddenFields.contains(.eq) {
        skippedManual = true
        allSatisfied = false
      } else {
        let previousEQ = snapshot.eqBands
        let outcome = await delegate.ruleApplyEQ(.preset(eqPreset))
        switch outcome {
        case .applied:
          allSatisfied = false
          appliedActions.eqPreset = eqPreset
          recordBaselineIfNeeded(field: .eq, rule: rule, capture: captureBaselines) {
            guard let previousEQ, previousEQ.count == 3 else { return nil }
            return .eq(previousEQ)
          }
        case .skippedAlreadySatisfied:
          if !rule.restoreOnEnd { baseline[.eq] = nil }
        case .skippedNotReady:
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: .notReady), outcome: .failed)
          return .notReady
        case .failed(let reason):
          appendActivity(
            .ruleFailed(ruleName: rule.name, reason: reason), outcome: .failed)
          return reason
        }
      }
    }

    if !appliedActions.isEmpty {
      appendActivity(.ruleApplied(ruleName: rule.name, actions: appliedActions), outcome: .applied)
    } else if skippedManual {
      appendActivity(
        .ruleSkipped(ruleName: rule.name, reason: .manualOverride), outcome: .skipped)
    } else if allSatisfied {
      appendActivity(
        .ruleSkipped(ruleName: rule.name, reason: .alreadySatisfied), outcome: .skipped)
    }
    return nil
  }

  private func recordBaselineIfNeeded(
    field: RuleField,
    rule: ContextRule,
    capture: Bool = true,
    previous: () -> RuleBaseline?
  ) {
    guard capture else { return }
    if manualOverriddenFields.contains(field) {
      baseline[field] = nil
      return
    }
    if rule.restoreOnEnd {
      if baseline[field] == nil, let value = previous() {
        baseline[field] = BaselineEntry(value: value, ruleName: rule.name)
      }
    } else {
      baseline[field] = nil
    }
  }

  private func restoreBaselineField(_ field: RuleField) async {
    guard let entry = baseline.removeValue(forKey: field) else { return }
    if manualOverriddenFields.contains(field) { return }
    guard let delegate else { return }
    let outcome: RuleFieldOutcome
    switch entry.value {
    case .mode(let mode):
      outcome = await delegate.ruleApplyMode(mode)
    case .immersive(let target):
      outcome = await delegate.ruleApplyImmersive(target)
    case .eq(let bands):
      outcome = await delegate.ruleApplyEQ(.bands(bands))
    }
    switch outcome {
    case .applied, .skippedAlreadySatisfied:
      appendActivity(
        .ruleRestored(ruleName: entry.ruleName, field: field), outcome: .restored)
    case .skippedNotReady:
      appendActivity(
        .ruleRestoreFailed(ruleName: entry.ruleName, field: field, reason: .notReady),
        outcome: .failed)
    case .failed(let reason):
      appendActivity(
        .ruleRestoreFailed(ruleName: entry.ruleName, field: field, reason: reason),
        outcome: .failed)
    }
  }

  @discardableResult
  private func appendActivity(
    _ event: RuleActivityEvent,
    outcome: RuleActivityOutcome
  ) -> RuleActivityEntry {
    let entry = RuleActivityEntry(timestamp: now(), event: event, outcome: outcome)
    activity.append(entry)
    if activity.count > Self.maxActivityEntries {
      activity.removeFirst(activity.count - Self.maxActivityEntries)
    }
    return entry
  }

  private func notifyStateChanged() {
    onChange?(statuses, activity)
  }

  // MARK: Monitor management

  private func syncRequiredMonitors() {
    guard isRunning else {
      stopMonitors()
      return
    }
    let needsMic = enabledRules.contains { rule in
      rule.triggers.contains {
        if case .microphoneInUse = $0 { return true }
        return false
      }
    }
    let needsFrontmost = enabledRules.contains { rule in
      rule.triggers.contains {
        if case .frontmostApp = $0 { return true }
        return false
      } || !rule.conditions.appBundleIDFilter.isEmpty
    }
    let needsFocus = enabledRules.contains { rule in
      rule.triggers.contains {
        if case .focus = $0 { return true }
        return false
      }
    } && focusProvider.isSupported

    if needsMic {
      if microphoneMonitor == nil {
        microphoneMonitor = MicrophoneActivityMonitor(
          provider: microphoneProvider,
          clock: microAudioClock,
          configuration: microphoneConfiguration
        ) { [weak self] active in
          Task { @MainActor [weak self] in
            self?.handle(.microphoneInUseChanged(active))
          }
        }
      }
      if !microphoneMonitorStarted {
        microphoneMonitorStarted = true
        microphoneMonitor?.start()
      }
    } else {
      if microphoneMonitorStarted {
        microphoneMonitorStarted = false
        microphoneMonitor?.stop()
      }
      if context.microphoneInUse {
        context.microphoneInUse = false
      }
    }

    if needsFrontmost {
      if !frontmostStarted {
        frontmostStarted = true
        frontmostMonitor.start { [weak self] app in
          Task { @MainActor [weak self] in
            self?.handle(.frontmostAppChanged(app))
          }
        }
        if context.frontmostApp == nil, let current = frontmostMonitor.currentApp {
          // Initial value without duplicating an activity event if the monitor
          // also invokes its callback synchronously.
          context.frontmostApp = current
        }
      }
    } else {
      if frontmostStarted {
        frontmostStarted = false
        frontmostMonitor.stop()
      }
      context.frontmostApp = nil
    }

    if needsFocus {
      if !focusStarted {
        focusStarted = true
        focusProvider.start { [weak self] state in
          Task { @MainActor [weak self] in
            self?.handle(.focusChanged(state))
          }
        }
        context.focus = focusProvider.currentState
      }
    } else {
      if focusStarted {
        focusStarted = false
        focusProvider.stop()
      }
      if !focusProvider.isSupported {
        context.focus = .unsupported
      }
    }
  }

  private func stopMonitors() {
    if microphoneMonitorStarted {
      microphoneMonitorStarted = false
      microphoneMonitor?.stop()
    }
    if frontmostStarted {
      frontmostStarted = false
      frontmostMonitor.stop()
    }
    if focusStarted {
      focusStarted = false
      focusProvider.stop()
    }
  }
}
