import BmapBLE
import BmapCore
import Foundation
import QuietControlProbeCore

final class ProbeOutputEmitter: @unchecked Sendable {
  private let lock = NSLock()
  private let startedAt = Date()

  func emit(_ line: String) {
    let rendered: String
    if line.hasPrefix("trace: ") {
      let elapsed = Int(Date().timeIntervalSince(startedAt) * 1000)
      rendered = "trace: [+\(elapsed)ms] \(line.dropFirst("trace: ".count))"
    } else {
      rendered = line
    }
    lock.lock()
    print(rendered)
    lock.unlock()
  }

  func trace(_ message: String) {
    emit("trace: \(message)")
  }
}

func probeTimeoutDuration(_ seconds: TimeInterval) -> Duration {
  let clamped = max(0, seconds)
  let whole = Int64(clamped)
  let fractionalMilliseconds = Int64(((clamped - Double(whole)) * 1000).rounded())
  return Duration.seconds(whole) + Duration.milliseconds(fractionalMilliseconds)
}

let arguments = Array(CommandLine.arguments.dropFirst())

do {
  let command = try ProbeArgumentParser.parse(arguments)
  switch command {
  case .help:
    print(ProbeArgumentParser.usage)
    exit(0)
  case .run(let options):
    let emitter = ProbeOutputEmitter()
    let trace: (@Sendable (String) -> Void)? = options.trace ? { @Sendable message in
      emitter.trace(message)
    } : nil
    let central = BmapBLECentral(serviceUUID: options.serviceUUID, trace: trace)
    let preference =
      BLECharacteristicPreference(rawValue: options.characteristic.rawValue) ?? .auto
    do {
      let link = try await central.connect(
        timeout: probeTimeoutDuration(options.timeout),
        characteristicPreference: preference
      )
      emitter.emit(
        "characteristic: \(link.info.characteristicRole.rawValue) \(link.info.characteristicUUID)"
      )
      let reads =
        options.probeAudioSourcesMetadata
        ? ProbeRead.allWithAudioSourcesMetadataProbe : ProbeRead.all
      let runner = ProbeRunner(
        transport: link,
        timeout: options.timeout,
        traceEnabled: options.trace,
        reads: reads,
        output: { emitter.emit($0) }
      )
      let exitCode = await runner.run()
      await link.close()
      exit(Int32(exitCode))
    } catch {
      FileHandle.standardError.write(Data("quietcontrol-probe: error: \(error)\n".utf8))
      exit(1)
    }
  }
} catch {
  FileHandle.standardError.write(Data("quietcontrol-probe: \(error)\n".utf8))
  FileHandle.standardError.write(Data("\(ProbeArgumentParser.shortUsage)\n".utf8))
  exit(2)
}
