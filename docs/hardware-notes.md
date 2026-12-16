# Hardware notes

Sanitized read-only probe results. Device names, MAC addresses, and serial numbers are
never recorded here.

## 2026-12-16 — QuietComfort Ultra Headphones (Gen 1), product ID 0x4066

- **Date:** 2026-12-16
- **Device:** QuietComfort Ultra Headphones (Gen 1); BMAP `0.3` product ID `0x4066`
  (`16486`), variant `0x01`
- **Firmware:** `1.6.7+g6ebabd2` (BMAP `0.5`, payload length 14 bytes)
- **Mac / macOS:** `Mac18,5`, macOS 27.0 (build 26A425), Swift 6.4, Xcode Command Line Tools
- **Probe:** `./.build/debug/quietcontrol-probe --timeout 10 --trace`
- **Service / characteristic:** FEBE `0000FEBE-0000-1000-8000-00805F9B34FB`; secure
  `C65B8F2F-AEE2-4C89-B758-BC4892D6F2D8` selected in `auto` mode, notifications enabled
  and confirmed. Both secure and unsecure characteristics were discovered; the unsecure
  fallback was not used.
- **Discovery path observed:**
  - First successful run: broad scan matched Bose manufacturer data (company `0x009E`).
  - Later runs: scan matched the FEBE service advertisement.
- **Timings (third run, trace timestamps):**
  - Bluetooth powered on: 52 ms
  - Peripheral found (FEBE service scan): 2773 ms
  - Connected: 3738 ms
  - Service discovered: 3882 ms
  - Notifications confirmed on secure characteristic: 3941 ms
  - Each GET response: ~60 ms (`0.3` at 4001 ms, `0.5` at 4061 ms, `2.2` at 4121 ms,
    `31.3` at 4181 ms)
  - Total process wall time: 4.75 s (an earlier successful run completed in 1.62 s; scan
    time varies)
- **Raw request/response pairs (sanitized):**
  - `0.3` GET: packet `00 03 01 00`; write segment `00 00 03 01 00`;
    notification `00 00 03 03 03 40 66 01`; response payload `40 66 01`
    -> product ID `0x4066`, variant `0x01`.
  - `0.5` GET: packet `00 05 01 00`; write segment `00 00 05 01 00`;
    notification `00 00 05 03 0E 31 2E 36 2E 37 2B 67 36 65 62 61 62 64 32`;
    payload ASCII `1.6.7+g6ebabd2`.
  - `2.2` GET: packet `02 02 01 00`; write segment `00 02 02 01 00`;
    notification `00 02 02 03 04 3C FF FF 00`; response payload `3C FF FF 00`
    -> 60%, remaining minutes `0xFFFF` (unknown), component 0 (primary).
  - `31.3` GET: packet `1F 03 01 00`; write segment `00 1F 03 01 00`;
    notification `00 1F 03 03 01 00`; response payload `00`
    -> mode 0 (`Quiet`).
- **Quirks / observations:**
  - The first invocation with `--timeout 5` failed with "Bluetooth state did not become
    available within 5.0s"; a retry with `--timeout 10` succeeded and later invocations
    were quick. Keep a generous timeout for the first run after granting Bluetooth
    permission.
  - Battery remaining-time field was `0xFFFF` (unknown) while percentage was reported.
  - Firmware string includes the build suffix `+g6ebabd2`.
  - All four responses fit in one BLE segment on this firmware; multi-segment
    reassembly is covered by unit tests with a fake transport.
  - Four sequential GETs in one session worked; stale/unsolicited notifications are
    drained before each request and unrelated packets are ignored.
- **Concurrent Classic + BLE test (same Mac, later on 2026-12-16):**
  - With the headphones actively connected to this Mac over Bluetooth Classic
    (`system_profiler SPBluetoothDataType` lists the device under connected devices,
    vendor `0x009E`, product `0x4066`, firmware `1.6.7`),
    `quietcontrol-probe --timeout 15 --trace` exited `0`.
  - FEBE discovered at 717 ms, connected at 1698 ms, secure notifications confirmed at
    1900 ms; all four GETs succeeded in sequence (about 60–90 ms each) with the same
    decoded values (product ID `0x4066`, firmware `1.6.7+g6ebabd2`, battery 60%,
    mode `0x00` Quiet). The Classic connection remained active when the probe finished.
- **Not exercised / deferred:**
  - Bose phone app / RFCOMM holder active on **another** host: the primary setup is a
    Classic connection to the Mac (verified above), and no phone/Bose-app setup was
    available. Documented as not tested and not blocking M0. Both Classic-attached and
    other-host scenarios are intended to be supported; optional RFCOMM fallback is
    tracked separately (QC-24 / issue #24).
  - Explicit `--characteristic unsecure` path (auto selected secure).
  - `31.3` returning `0xFF` live-modified mode (device reported Quiet, `0x00`).
