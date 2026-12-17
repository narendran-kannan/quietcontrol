import Foundation
import QuietControlAutomation

let result = CLIDriver.execute(
  arguments: Array(CommandLine.arguments.dropFirst()),
  runner: SystemOpenURLRunner()
)

if !result.standardOutput.isEmpty {
  FileHandle.standardOutput.write(Data(result.standardOutput.utf8))
}
if !result.standardError.isEmpty {
  FileHandle.standardError.write(Data(result.standardError.utf8))
}
exit(result.exitCode)
