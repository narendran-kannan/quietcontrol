import Foundation
import QuietControlProbeCore

let arguments = Array(CommandLine.arguments.dropFirst())

do {
  let command = try ProbeArgumentParser.parse(arguments)
  switch command {
  case .help:
    print(ProbeArgumentParser.usage)
    exit(0)
  case .run(let options):
    let startedAt = Date()
    func emit(_ line: String) {
      if line.hasPrefix("trace: ") {
        let elapsed = Int(Date().timeIntervalSince(startedAt) * 1000)
        print("trace: [+\(elapsed)ms] \(line.dropFirst("trace: ".count))")
      } else {
        print(line)
      }
    }
    let trace: ((String) -> Void)? = options.trace ? { message in
      emit("trace: \(message)")
    } : nil
    let transport = CoreBluetoothProbeTransport(
      serviceUUIDString: options.serviceUUID,
      preference: options.characteristic,
      timeout: options.timeout,
      trace: trace
    )
    do {
      let selection = try transport.connectAndPrepare()
      emit("characteristic: \(selection.role) \(selection.uuid)")
      let runner = ProbeRunner(
        transport: transport,
        timeout: options.timeout,
        traceEnabled: options.trace,
        output: { emit($0) }
      )
      let exitCode = runner.run()
      transport.close()
      exit(Int32(exitCode))
    } catch {
      transport.close()
      FileHandle.standardError.write(Data("quietcontrol-probe: error: \(error)\n".utf8))
      exit(1)
    }
  }
} catch {
  FileHandle.standardError.write(Data("quietcontrol-probe: \(error)\n".utf8))
  FileHandle.standardError.write(Data("\(ProbeArgumentParser.shortUsage)\n".utf8))
  exit(2)
}
