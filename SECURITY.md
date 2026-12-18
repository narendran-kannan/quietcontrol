# Security policy

QuietControl is an unofficial, MIT-licensed, local-only macOS controller for
Bose QuietComfort Ultra headphones and earbuds. It is not affiliated with or
endorsed by Bose Corporation. This policy covers the QuietControl app, CLI,
read-only probe, widget extension, bundled scripts, and repository contents.

## Supported versions

| Version | Supported? | Notes |
|---|---|---|
| `main` (pre-1.0) | **Yes** — best effort | Active development branch; fixes land on `main`. No tagged releases exist yet. |
| v1.0 and later | Planned | No v1.0.0 tag/artifact is published yet. v1 is planned as ad-hoc signed universal builds via GitHub Releases + the personal website (ADR 0003; not notarized, no paid Apple Developer account). Support policy will be documented with the first tagged release. |
| Older commits/tags | No | No backports or security maintenance for historical commits/forks. |

Always test against the latest `main` before reporting. Include the commit SHA
or version/build shown by `quietcontrol --version` (and the app About sheet).

## Reporting a vulnerability

**Do not open a public issue for a security vulnerability.**

Use GitHub's private vulnerability reporting (GitHub Security Advisories) on the
repository:

- https://github.com/narendran-kannan/quietcontrol/security/advisories/new
  (also available from the repository **Security** tab → **Report a
  vulnerability**)

No email address is provided. Please include:

- affected commit/version and macOS version/architecture;
- a clear description of the issue and impact;
- reproduction steps or proof-of-concept, using synthetic/sanitized data only;
- whether the issue is in QuietControl code, a dependency of macOS/Bluetooth
  behavior, or a third-party project;
- any suggested mitigation.

**Sanitize before submitting:** remove real Bluetooth MAC addresses, serial
numbers, personal device names, UUIDs, track metadata, host names, Wi-Fi/account
identifiers, and unrelated system logs. Replace with placeholders as described
in [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md). Do not include live
Bluetooth captures from other people's devices.

## Scope

### In scope

- QuietControl app (`Sources/QuietControl`), widget extension, CLI
  (`quietcontrol`), read-only probe (`quietcontrol-probe`), and shared modules
  (`Sources/Bmap*`, `Sources/MacAudio`, `Sources/QuietControlAutomation`,
  `Sources/VirtualHeadphone`).
- Local BMAP protocol parsing/validation, BLE/RFCOMM transport handling,
  confirmation/rollback logic, local JSON persistence/recovery, URL scheme/CLI
  parsing, hotkey handling, rule/Smart EQ local logic, and bundle/packaging
  scripts in this repository.
- Privacy/network-posture violations (for example any network API, telemetry,
  endpoint, or unexpected data persistence/logging introduced in app code).
- Provenance/licence violations (proprietary code/assets/strings, missing
  attribution).
- Build/CI/release configuration in `.github/workflows/ci.yml`,
  `.github/workflows/release.yml`, `scripts/`, and `packaging/`.

### Out of scope

- **Bose firmware, headphones/earbuds hardware, and the Bose phone app**:
  QuietControl does not update firmware, bypass authentication, or control the
  Bose app. Report device/firmware issues to Bose.
- **macOS, CoreBluetooth/IOBluetooth/CoreAudio, and third-party apps**:
  vulnerabilities in the OS/frameworks should go to Apple; bugs in reference
  projects should go to their maintainers.
- **Physical/safety effects of Bluetooth audio** (for example ANC/Immersive
  behavior): report as a normal bug with sanitized evidence unless it is a
  security issue in QuietControl's validation/confirmation logic.
- **Social engineering, spam, or denial-of-service requiring an already
  compromised Mac/account**, or issues only reproducible with unreleased/
  modified forks.

## Local-only network policy

QuietControl is designed to make **no network requests**. The current codebase:

- has no `Network`, `NetworkExtension`, `CFNetwork`, `WebKit`, `URLSession`,
  `NWConnection`, `CFSocket`, or socket usage and no telemetry/analytics/crash
  SDKs or third-party dependencies;
- contains only static GitHub repository/docs/issues/notices URLs that are
  opened in the user's browser via `NSWorkspace` **on an explicit click**, plus
  the local `x-apple.systempreferences:` Bluetooth-settings URL and local
  `quietcontrol://` URL scheme;
- performs local Bluetooth BMAP (BLE, optional Classic RFCOMM), local CoreAudio
  output/microphone-running-state inspection, and local JSON persistence only
  (see [`PRIVACY.md`](PRIVACY.md)).

Enforcement:

- `scripts/check-no-network.sh` (run in CI and by contributors) scans Swift
  sources for forbidden network frameworks/APIs/endpoints and rejects remote
  URLs except the documented static GitHub link constants in
  `Sources/QuietControl/AppPresentation.swift`.
- Swift Testing source guard tests in
  `Tests/QuietControlTests/QuietControlSourceGuardTests.swift` enforce the same
  posture and module import boundaries.

Any future optional feature that needs network access requires a new ADR,
explicit user opt-in, a privacy/security policy update, and guard updates. Do
not add network calls, telemetry, analytics, accounts, cloud AI/relay, or
unknown endpoints in a pull request. Report bypasses privately via Security
Advisories.

## Protocol, log and trace redaction

- `BmapLink` never logs or persists packets by default; tracing is opt-in.
  `BmapTraceEvent.redactingPayload()` can replace payload bytes before
  persistence/display. Raw BMAP payloads may contain host addresses/names;
  sanitize before sharing.
- `SessionLogRedaction` replaces UUID-shaped and MAC-shaped runs with
  `<redacted-uuid>` / `<redacted-mac>`; structural session logs omit peripheral
  identifiers/advertised names. Review unified logs manually anyway.
- Smart EQ keeps raw track metadata in memory only and redacts description
  strings; it does not persist or log titles/artists/albums/genres.
- Rule activity logs bundle IDs only (never app names/paths, device names, or
  addresses) and is in-memory.
- Fixtures: `Fixtures/ble/` are sanitized Gen 1 captures (no names/MACs/serials);
  `Fixtures/core/` are synthetic payloads using locally administered addresses
  `02:00:00:00:00:0N` and `Synthetic` names. New fixtures must follow that
  provenance/sanitization convention; never commit real captures containing
  personal data.

## Provenance and proprietary material

- QuietControl is MIT licensed (`LICENSE`).
- No ANCBuddy code, assets, copy, endpoints, keys, or licence/trial logic is
  included. No Bose assets/branding beyond descriptive compatibility mentions.
  `scripts/lint-no-proprietary.sh` and CI enforce this in source/build files.
- No third-party source code has been copied into this repository so far; see
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Any future reused/adapted
  MIT-compatible code must be attributed with upstream project, file, commit,
  copyright and licence text, and preserve headers. Do not add third-party
  dependencies without an issue/ADR and provenance review.

## Response expectations

This is a volunteer, maintainer-led open-source project with no paid support,
SLA, bug bounty, or warranty. Reports are handled on a best-effort basis.
Please allow reasonable time for triage and a fix; coordinated disclosure is
appreciated. We may close reports that are out of scope, unreproducible without
sensitive data, or duplicates, and will explain the reasoning when possible.

## Safe reporting checklist

1. Sanitize logs/traces/screenshots (MACs, serials, device names, UUIDs, track
   metadata, host names, account identifiers).
2. Do not test on other people's devices or disrupt shared audio without
   consent; restore headphones to Quiet/Flat EQ and fallback off after testing.
3. Use synthetic fixtures or minimal repro packets.
4. Submit via GitHub Security Advisories, not a public issue, if the report
   could expose users or enable abuse.
5. For non-sensitive bugs, use the bug-report issue template and link this
   policy if privacy/network behavior is involved.
