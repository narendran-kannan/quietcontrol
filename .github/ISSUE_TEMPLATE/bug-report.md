---
name: Bug report
about: Something is broken or behaves unexpectedly
title: ""
labels: bug
assignees: ''
---

**What happened**

**What you expected**

**Steps to reproduce**
1.
2.
3.

**Environment**
- QuietControl version/commit (or `quietcontrol --version`):
- macOS version/build + Mac model/architecture (Apple Silicon/Intel):
- Headphones/earbuds model + BMAP product ID/variant (`0.3`) + firmware (`0.5`):
- Transport: BLE (secure/unsecure characteristic) or Classic RFCOMM (channel/source); fallback setting on/off:
- QuietControl stage: idle / connecting / ready / reconnecting / failed / unavailable
- Is the Bose phone app active or another BMAP tool holding Classic RFCOMM?
- Hardware/Xcode verification status (if relevant, e.g. CLT-only build vs Xcode build):

**Sanitized logs / traces / screenshots**
<!-- Collect logs with:
log show --last 15m --info --debug --style compact --predicate 'subsystem == "io.github.narendran-kannan.quietcontrol"'
Remove MAC addresses, serial numbers, device names, UUIDs, host names, track metadata, and personal info before posting. See docs/HARDWARE_TESTING.md for sanitization steps. -->
```
```

**Additional context / checklist**
- [ ] I read `docs/HARDWARE_TESTING.md` and sanitized the evidence.
- [ ] This is not a security vulnerability (report those privately via GitHub Security Advisories; see `SECURITY.md`).
- [ ] I can reproduce this on the latest `main`.
