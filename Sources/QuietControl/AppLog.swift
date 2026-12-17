import Foundation
import QuietControlAutomation
import os

/// App-side loggers. URL handling logs ignored/unsupported `quietcontrol://`
/// intents instead of crashing or guessing an action.
enum QuietControlLog {
  static let url = Logger(
    subsystem: QuietControlBuild.bundleIdentifier, category: "url")
}
