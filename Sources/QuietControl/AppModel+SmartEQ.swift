import BmapCore
import BmapSession
import Foundation

extension AppModel: SmartEQDelegate {}

extension AppModel {
  var smartEQPresentation: SmartEQPresentation {
    SmartEQPresentation.make(
      status: smartEQ.status,
      configuration: smartEQ.configuration,
      customPresets: customEQPresets,
      isReady: isSmartEQDeviceReady,
      isEQUnsupported: eqStatus.isUnsupported,
      isQuieting: isSmartEQQuieting
    )
  }

  var smartEQMappingsPresentation: SmartEQMappingsPresentation {
    SmartEQMappingsPresentation.make(
      configuration: smartEQ.configuration,
      customPresets: customEQPresets,
      draft: smartEQ.mappingEditorDraft,
      editorError: smartEQ.mappingEditorError,
      storeError: smartEQ.storeError,
      isQuieting: isSmartEQQuieting
    )
  }

  var isSmartEQShowingMappings: Bool { smartEQ.showingMappings }

  private var isSmartEQDeviceReady: Bool {
    if case .ready = state { return !isQuitting }
    return false
  }

  private var isSmartEQQuieting: Bool { isQuitting }

  // MARK: Toggle / refresh / retry

  func setSmartEQEnabled(_ enabled: Bool) async {
    _ = await smartEQ.setEnabled(enabled)
  }

  func refreshSmartEQNowPlaying() async {
    guard !isQuitting else { return }
    await smartEQ.refreshNowPlaying()
  }

  func retrySmartEQ() async {
    guard !isQuitting else { return }
    await smartEQ.retry()
  }

  func dismissSmartEQError() {
    if let setFailure = eqStatus.setFailure,
      case .smartEQ = setFailure.operation
    {
      dismissEQError()
    }
    smartEQ.dismissError()
  }

  func setSmartEQFallbackPreset(_ preset: EQPreset) {
    _ = smartEQ.setFallbackPreset(SmartEQPresetReference(preset: preset))
  }

  func setSmartEQFallbackPreset(_ reference: SmartEQPresetReference) {
    _ = smartEQ.setFallbackPreset(reference)
  }

  // MARK: Mappings sheet / editor

  func setSmartEQMappingsPresented(_ presented: Bool) {
    smartEQ.setMappingsPresented(presented)
  }

  func showSmartEQMappings() {
    smartEQ.showMappings()
  }

  func dismissSmartEQMappings() {
    smartEQ.dismissMappings()
  }

  func presentNewSmartEQMappingEditor() {
    smartEQ.presentNewMappingEditor()
  }

  func presentSmartEQMappingEditor(id: UUID) {
    smartEQ.presentMappingEditor(id: id)
  }

  func cancelSmartEQMappingEditor() {
    smartEQ.cancelMappingEditor()
  }

  func setSmartEQMappingEditorLabel(_ label: String) {
    smartEQ.setMappingEditorLabel(label)
  }

  func setSmartEQMappingEditorField(_ field: SmartEQMatchField) {
    smartEQ.setMappingEditorField(field)
  }

  func setSmartEQMappingEditorKeyword(_ keyword: String) {
    smartEQ.setMappingEditorKeyword(keyword)
  }

  func setSmartEQMappingEditorPreset(_ reference: SmartEQPresetReference) {
    smartEQ.setMappingEditorPreset(reference)
  }

  func setSmartEQMappingEditorPreset(_ preset: EQPreset) {
    smartEQ.setMappingEditorPreset(preset)
  }

  func setSmartEQMappingEditorEnabled(_ enabled: Bool) {
    smartEQ.setMappingEditorEnabled(enabled)
  }

  func saveSmartEQMappingEditor() {
    smartEQ.saveMappingEditor()
  }

  func addSuggestedSmartEQMappings() {
    smartEQ.addDefaultMappings()
  }

  func deleteSmartEQMapping(id: UUID) {
    smartEQ.deleteMapping(id: id)
  }

  func setSmartEQMappingEnabled(id: UUID, enabled: Bool) {
    smartEQ.setMappingEnabled(id: id, enabled: enabled)
  }

  func toggleSmartEQMappingEnabled(id: UUID) {
    smartEQ.toggleMappingEnabled(id: id)
  }

  func moveSmartEQMappingUp(id: UUID) {
    smartEQ.moveMappingUp(id: id)
  }

  func moveSmartEQMappingDown(id: UUID) {
    smartEQ.moveMappingDown(id: id)
  }
}
