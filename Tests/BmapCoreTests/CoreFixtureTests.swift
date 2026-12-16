import Foundation
import Testing

@testable import BmapCore

private func bytesFromHex(_ hex: String) -> [UInt8]? {
  let tokens = hex.split(whereSeparator: { $0.isWhitespace })
  var result: [UInt8] = []
  result.reserveCapacity(tokens.count)
  for token in tokens {
    guard token.count == 2, let byte = UInt8(token, radix: 16) else { return nil }
    result.append(byte)
  }
  return result
}

private func repositoryRoot() -> URL {
  URL(filePath: #filePath)
    .deletingLastPathComponent()  // BmapCoreTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repository root
}

@Test func coreFixturesCarryProvenanceAndDecodeWithTypedDecoders() throws {
  let fixtures = [
    "product-id-gen2.json",
    "battery-multi.json",
    "listening-mode-live-modified.json",
    "mode-config-custom.json",
    "live-settings-gen2.json",
    "spatial-gen1.json",
    "eq-profile-signed.json",
    "host-list.json",
    "host-info.json",
    "active-source.json",
    "pairing-state.json",
    "charging.json",
  ]

  for fixture in fixtures {
    let url = repositoryRoot().appending(path: "Fixtures/core/\(fixture)")
    let data = try Data(contentsOf: url)
    let json = try JSONSerialization.jsonObject(with: data)
    let root = try #require(json as? [String: Any], "fixture \(fixture)")

    let provenance = try #require(root["provenance"] as? [String: Any], "fixture \(fixture)")
    let source = try #require(provenance["source"] as? String, "fixture \(fixture)")
    #expect(
      source.contains("public docs") || source.contains("sanitized own capture")
        || source.contains("upstream MIT fixture"),
      "fixture \(fixture) source must use the provenance convention")
    let model = try #require(provenance["model"] as? String, "fixture \(fixture)")
    let firmware = try #require(provenance["firmware"] as? String, "fixture \(fixture)")
    let date = try #require(provenance["date"] as? String, "fixture \(fixture)")
    #expect(!model.isEmpty, "fixture \(fixture)")
    #expect(!firmware.isEmpty, "fixture \(fixture)")
    #expect(!date.isEmpty, "fixture \(fixture)")
    #expect(provenance["sanitized"] as? Bool == true, "fixture \(fixture)")

    let addressText = try #require(root["address"] as? String, "fixture \(fixture)")
    let operatorName = try #require(root["operator"] as? String, "fixture \(fixture)")
    #expect(operatorName == "STATUS", "fixture \(fixture)")
    let payloadHex = try #require(root["payload_hex"] as? String, "fixture \(fixture)")
    let payload = try #require(bytesFromHex(payloadHex), "fixture \(fixture)")
    let expected = try #require(root["expected"] as? [String: Any], "fixture \(fixture)")

    switch addressText {
    case "0.3":
      let product = try ProductID(payload: payload)
      #expect(product.value == 0x4082)
      #expect(product.model == .qcUltraGen2)
      #expect(product.variant == 1)
      #expect(expected["product_id"] as? String == product.hex)

    case "2.2":
      let records = try BatteryRecord.decode(payload)
      #expect(records.count == 3)
      #expect(records[0].percent == 80)
      #expect(records[0].minutesRemaining == 120)
      #expect(records[0].component == 1)
      #expect(records[1].percent == 45)
      #expect(records[1].minutesRemaining == nil)
      #expect(records[1].component == 2)
      #expect(records[2].isPercentUnknown)
      #expect(records[2].percentValue == nil)
      #expect(records[2].minutesRemaining == nil)
      #expect(records[2].component == 3)

    case "31.3":
      let mode = try ListeningModeState.decode(payload)
      #expect(mode == .liveModified)
      #expect(mode.isLiveModified)
      #expect(!mode.isSavedPreset)
      #expect(expected["live_modified"] as? Bool == true)

    case "31.6":
      let config = try ModeConfig(payload: payload)
      #expect(config.name == "Synthetic Commute")
      #expect(config.cnc == 2)
      #expect(config.autoCNC == 0)
      #expect(config.spatial == .still)
      #expect(config.windBlock == 3)
      #expect(config.anc == 1)
      #expect(expected["name"] as? String == config.name)

    case "31.10":
      let settings = try AudioModesSettings(payload: payload)
      #expect(settings.cnc == 3)
      #expect(settings.autoCNC == 0)
      #expect(settings.spatial == .motion)
      #expect(settings.windBlock == 0)
      #expect(settings.anc == 1)
      #expect(expected["spatial"] as? Int == Int(settings.spatial.rawValue))

      // The fixture tuple can be used as a guarded read-modify-write source.
      let target = try settings.replacingSpatial(.still)
      let request = try AudioModesSettingsWriteGuard.setGetRequest(
        original: settings, target: target, immersionActive: true)
      #expect(request.payload == [0x03, 0x00, 0x01, 0x00, 0x01])

    case "5.15":
      let spatial = try SpatialAudioSetting.decode(payload: payload)
      #expect(spatial == .motion)
      #expect(expected["spatial"] as? Int == Int(spatial.rawValue))
      #expect(try Gen1SpatialValidator.validate(payload: payload) == .motion)

    case "1.7":
      let profile = try EQProfile(payload: payload)
      #expect(profile[.bass]?.current == -3)
      #expect(profile[.mid]?.current == 0)
      #expect(profile[.treble]?.current == 7)
      #expect(profile[.bass]?.min == -10)
      #expect(profile[.bass]?.max == 10)

    case "4.4":
      let list = try HostList(payload: payload)
      let address1 = try DeviceAddress(parsing: "02:00:00:00:00:01")
      let address2 = try DeviceAddress(parsing: "02:00:00:00:00:02")
      #expect(list.addresses == [address1, address2])
      #expect(expected["addresses"] as? [String] == list.addresses.map(\.description))

    case "4.5":
      let info = try HostInfo(payload: payload)
      #expect(info.address.description == "02:00:00:00:00:01")
      #expect(info.status == 1)
      #expect(info.isLinked)
      #expect(info.name == "Synthetic Phone")
      #expect(expected["name"] as? String == info.name)

    case "5.1":
      let source = try AudioSource(payload: payload)
      #expect(source.supportedMask == 1)
      #expect(source.type == .bluetooth)
      #expect(source.addresses.map(\.description) == ["02:00:00:00:00:01"])
      #expect(expected["type"] as? Int == Int(source.type.rawValue))

    case "4.8":
      let state = try PairingState(payload: payload)
      #expect(state.state == 1)
      #expect(state.isPairing)
      #expect(expected["is_pairing"] as? Bool == true)

    case "2.5":
      let charging = try ChargingState(payload: payload)
      #expect(charging.isCharging)
      #expect(expected["is_charging"] as? Bool == true)

    default:
      Issue.record("unhandled fixture \(fixture) address \(addressText)")
    }
  }
}

@Test func existingSanitizedBLEFixturesDecodeWithNewTypedDecoders() throws {
  let fixtures = [
    "2026-12-16-qc-ultra-gen1-battery-get.json",
    "2026-12-16-qc-ultra-gen1-firmware-get.json",
    "2026-12-16-qc-ultra-gen1-mode-get.json",
    "2026-12-16-qc-ultra-gen1-product-id-get.json",
  ]

  for fixture in fixtures {
    let url = repositoryRoot().appending(path: "Fixtures/ble/\(fixture)")
    let data = try Data(contentsOf: url)
    let json = try JSONSerialization.jsonObject(with: data)
    let root = try #require(json as? [String: Any], "fixture \(fixture)")
    let request = try #require(root["request"] as? [String: Any], "fixture \(fixture)")
    let response = try #require(root["response"] as? [String: Any], "fixture \(fixture)")

    let addressText = try #require(request["address"] as? String, "fixture \(fixture)")
    let requestHex = try #require(request["packet_hex"] as? String, "fixture \(fixture)")
    let responseHex = try #require(response["packet_hex"] as? String, "fixture \(fixture)")
    let requestBytes = try #require(bytesFromHex(requestHex), "fixture \(fixture)")
    let responseBytes = try #require(bytesFromHex(responseHex), "fixture \(fixture)")
    let requestPacket = try BmapPacket(decoding: requestBytes)
    let responsePacket = try BmapPacket(decoding: responseBytes)

    switch addressText {
    case "0.3":
      #expect(requestPacket == BmapRequests.getProductID())
      let product = try ProductID(payload: responsePacket.payload)
      #expect(product.value == 0x4066)
      #expect(product.model == .qcUltraGen1)
      #expect(product.variant == 1)

    case "0.5":
      #expect(requestPacket == BmapRequests.getFirmware())
      let firmware = try FirmwareVersion(payload: responsePacket.payload)
      #expect(firmware.string == "1.6.7+g6ebabd2")

    case "2.2":
      #expect(requestPacket == BmapRequests.getBattery())
      let records = try BatteryRecord.decode(responsePacket.payload)
      #expect(records.count == 1)
      #expect(records[0].percent == 60)
      #expect(records[0].minutesRemaining == nil)
      #expect(records[0].component == 0)

    case "31.3":
      #expect(requestPacket == BmapRequests.getCurrentMode())
      #expect(try ListeningModeState.decode(responsePacket.payload) == .quiet)

    default:
      Issue.record("unhandled BLE fixture \(fixture) address \(addressText)")
    }
  }
}
