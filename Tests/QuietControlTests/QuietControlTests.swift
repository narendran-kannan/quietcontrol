import Testing

@testable import QuietControl

@Test func bundleIdentityMatchesTheIssueSpec() {
  #expect(QuietControlBuild.bundleIdentifier == "io.github.narendran-kannan.quietcontrol")
  #expect(QuietControlBuild.urlScheme == "quietcontrol")
  #expect(QuietControlBuild.minimumMacOSVersion == "14.0")
}
