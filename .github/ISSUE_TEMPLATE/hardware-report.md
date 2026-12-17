---
name: Hardware report
about: Report results on a Bose model / firmware version
title: "[Hardware] <model> / firmware <version>"
labels: hardware-report
assignees: ''
---

Thanks for testing on real hardware! Follow `docs/HARDWARE_TESTING.md` (matrix,
safe testing rules, log collection, sanitization) and sanitize everything
before posting: remove real MAC addresses, serial numbers, device/host names,
UUIDs, and track metadata. Never fabricate results.

**Device and environment**
- Headphones/earbuds model:
- BMAP product ID + variant (`0.3`) (if known; run `quietcontrol-probe` read-only):
- Firmware version (`0.5`):
- Mac model + Apple Silicon/Intel:
- macOS version + build:
- QuietControl version/commit:
- Transport tested: BLE (characteristic role) / Classic RFCOMM (channel + SDP `0x1101`/fallback) / both
- Classic fallback setting: off (default) / enabled / explicit Connect via Classic
- Bose phone app active or another BMAP tool holding RFCOMM? yes/no/unknown

**Feature results** (works / unconfirmed / fails / not tested — record error codes/notes)
- Identity (`0.3`/`0.5`) and battery (`2.2`) / charging (`2.5`):
- Connect / reconnect / sleep-wake / Bluetooth off-on / TCC prompt:
- Listening modes Quiet / Aware / Immersion (and `0xFF` modified/Cinema/custom if seen):
- Immersive Audio Still / Motion (`5.15` or guarded `31.10`) + ANC caveat:
- Manual 3-band EQ read/write (updated-profile reply?), presets, reset, custom preset persistence:
- Audio Sources list: active (`5.1`), local (`4.9`), remembered (`4.4`/`4.5`), `4.14` probe (informational only):
- Audio source switching: `4.12` supported? `4.1`/`4.2` fallback/consent? or unsupported/not tested:
- Pairing start / cancel / `4.8` read-back / new-device completion / two-host:
- Mac audio: output enumeration, Bose output matching UID/name, recovery, default switch/restore, Open Bluetooth Settings:
- Earbuds battery components / charging (Right/Left/Case/Combined, `FF` unknown, cable vs on battery):
- Rules engine (mic/app/connect/Bose output; Focus is gated off) + manual override/restore:
- Local Smart EQ (`5.6` GET/START raw shape if available; unavailable path; mapped apply/fallback):
- Classic RFCOMM fallback: off-by-default zero attempts, explicit connect/read/write, held-channel busy/timeout, corrupt settings recovery, automatic BLE-failure fallback:
- Native automation (#22): hotkeys / Shortcuts metadata (Xcode build) / widget gallery:
- Quit cleanup (session shutdown, hotkeys unregistered, state restored, temp files removed):

**Caveats observed**

**Not tested / still unverified**

**Sanitized trace or log** (remove MAC addresses, serials, device names, UUIDs, track metadata)
```sh
# log show --last 15m --info --debug --style compact \
#   --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'
```

**Checklist**
- [ ] I followed `docs/HARDWARE_TESTING.md` safe testing rules and restored Quiet / Flat EQ / fallback off.
- [ ] Evidence is sanitized (no real MACs, serials, device names, UUIDs, host names, or track metadata).
- [ ] I did not include fabricated or simulated results as hardware verification.
- [ ] I understand this report may be recorded in `docs/hardware-notes.md` / linked from a `hardware-needed` issue.
