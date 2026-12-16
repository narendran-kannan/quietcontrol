import CoreAudio
import Testing

@testable import MacAudio

@Test func macAudioBuildsAgainstCoreAudio() {
  #expect(!MacAudio.version.isEmpty)
  // Smoke-check that the CoreAudio types we depend on are importable from tests.
  #expect(kAudioObjectSystemObject != 0)
}
