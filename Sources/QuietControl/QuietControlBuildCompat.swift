import QuietControlAutomation

/// Keeps the `QuietControlBuild` name available inside the app module and its
/// existing tests while the single source of truth lives in the shared
/// Foundation-only automation module.
public typealias QuietControlBuild = QuietControlAutomation.QuietControlBuild
