# Contributing to QuietControl

Thanks for helping improve QuietControl! Contributions of code, tests, docs,
fixtures, and especially **sanitized hardware reports** are welcome. The project
is an unofficial, MIT-licensed, local-only macOS controller for Bose
QuietComfort Ultra headphones and earbuds; please keep contributions scoped,
truthful about verification, and free of proprietary material.

By participating you agree to follow the
[Code of Conduct](CODE_OF_CONDUCT.md) (Contributor Covenant 2.1). By
contributing, you agree that your contributions are licensed under the
repository's [MIT License](LICENSE).

## Prerequisites and toolchain

- macOS 14 or later (current live-tested environment: macOS 27 arm64,
  Apple Silicon).
- Swift 6.4+ Command Line Tools (`xcode-select --install`). Full Xcode is
  **not required** to build, test, and bundle the app.
- No third-party dependencies; SwiftPM only.

The CLT-only workflow is first-class:

- `swift build`, `swift test`, `swift build -c release`, and
  `./scripts/bundle.sh --no-sign` work with the Command Line Tools alone.
- Swift 6.4 CLT ships Swift Testing (`import Testing`) but not XCTest, and
  places the Swift Testing macro plugin under
  `/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`;
  `Package.swift` adds that plugin path automatically when the CLT layout is
  present.
- **App Intents metadata is not embedded in CLT-only builds.**
  `appintentsmetadataprocessor` / Xcode's `ExtractAppIntentsMetadata` phase is
  supplied with full Xcode, not the Command Line Tools, and SwiftPM does not run
  it. App Intent types compile and their controller logic is unit-tested, but
  Shortcuts action discovery and `Metadata.appintents` require a full Xcode app
  target build (see [`docs/APP_INTENTS.md`](docs/APP_INTENTS.md)) and a GUI/
  Shortcuts smoke. Do not claim Shortcuts discovery or widget-gallery
  verification from CLT builds. Similarly, `scripts/bundle.sh` logs this
  limitation instead of fabricating metadata.
- Xcode/xcodebuild is not used in CI; CI runs on GitHub's macOS runner with
  SwiftPM.

## Setup and local checks

```sh
git clone https://github.com/narendran-kannan/quietcontrol.git
cd quietcontrol

swift build                  # debug build of all modules, app target, CLI, probe, widget
swift test                   # Swift Testing suites (no Bluetooth/audio hardware needed)
swift build -c release       # release binaries under .build/release
./scripts/bundle.sh --no-sign # assemble build/QuietControl.app (ad-hoc signed, native arch)
./scripts/bundle.sh --no-sign --arch universal  # arm64+x86_64 bundle (lipo-verified)

plutil -lint build/QuietControl.app/Contents/Info.plist
codesign --verify --deep --strict --verbose=2 build/QuietControl.app
./scripts/check-imports.sh
./scripts/lint-no-proprietary.sh
./scripts/check-no-network.sh
bash -n scripts/bundle.sh scripts/package-release.sh scripts/verify-release.sh \
  scripts/check-imports.sh scripts/lint-no-proprietary.sh scripts/check-no-network.sh

# Optional local release packaging/verification (artifacts under gitignored build/release):
./scripts/package-release.sh --arch universal --no-sign
./scripts/verify-release.sh --dir build/release --arch universal

./.build/debug/quietcontrol-probe --help
./.build/debug/quietcontrol --help
```

Release preparation is documented separately: see [`CHANGELOG.md`](CHANGELOG.md),
[`docs/RELEASING.md`](docs/RELEASING.md), [`docs/VERIFYING_RELEASES.md`](docs/VERIFYING_RELEASES.md),
[`packaging/homebrew/README.md`](packaging/homebrew/README.md), and
[`docs/adr/0002-omit-sparkle-for-v1.md`](docs/adr/0002-omit-sparkle-for-v1.md). Never commit
build artifacts (`build/`, `dist/`, `.dmg`, `.zip`), signing keys/certificates, or secrets;
release workflow secrets are documented only by name in `docs/RELEASING.md`.

Unit tests never touch live Bluetooth, real audio defaults, real hotkeys, or
the user's `Application Support` files (production `AppModel()` uses file
stores; explicit test initializers use in-memory/no-op stores, fake sessions,
`VirtualHeadphone`, fake clocks/providers). The `quietcontrol-probe` is the
only hardware-facing read-only CLI; never run GUI/hardware tests in CI.

Hardware smoke is manual. Use
[`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md) for the matrix,
sanitization and reporting process, and [`docs/hardware-notes.md`](docs/hardware-notes.md)
as the evidence log.

## Issue and pull-request workflow

1. **Pick or file an issue.** Local IDs `QC-01`…`QC-26` map 1:1 to GitHub
   issues ([`docs/ISSUE_MAP.md`](docs/ISSUE_MAP.md)); issue mirrors live in
   `docs/issues/`. Use the bug-report, hardware-report, or feature-request
   templates. `hardware-report` issues are how hardware-needed features are
   verified/closed; include model/product ID/variant, firmware, macOS,
   transport, sanitized evidence, and what was not tested.
2. **Branch per issue:** `qc-<local-id>-<short-slug>`, for example
   `qc-25-docs-guards`. Keep PRs scoped; do not mix unrelated features/refactors.
3. **Commit messages:** conventional commits with issue reference, e.g.
   `docs: add BMAP protocol reference (Refs #25)` or
   `fix(rfcomm): stop recursive open-complete delegate reassignment (Closes #24)`.
   Use `Refs #n` for partial work and `Closes #n` only when the PR completes the
   issue; hardware-needed issues stay open or are noted as remaining unverified
   until hardware results exist.
4. **Before pushing:** run the checks above, update docs when behavior/protocol/
   user-visible copy changes, verify no network/proprietary/dependency
   regressions, and update [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)
   for any reused/adapted code.
5. **PR description:** use `.github/pull_request_template.md`; state tests run,
   exact hardware model/firmware/macOS/result (or "none" for docs/CI/build-only),
   provenance/licence checks, sanitized fixtures, privacy/no-network check, and
   docs updates. Attach/describe sanitized evidence only; never paste real
   MACs/serials/device names/track metadata.
6. **CI must be green:** debug build, `swift test`, release build, bundle,
   plist/signature checks, module import guards (`scripts/check-imports.sh`),
   no-proprietary lint, no-network guard, and shell syntax checks. Report any
   intentionally pending hardware/Xcode smoke honestly in the PR/issue. Release
   tags/releases are only created through the checklist in
   [`docs/RELEASING.md`](docs/RELEASING.md) and the manually approved release
   workflow; do not create `v1.0.0`/release artifacts or claim signing/
   notarization without the required credentials and clean-Mac verification.

### Hardware-needed issues

If you don't have the hardware (Gen 2 headphones, QC Ultra Earbuds 2, a second
host, etc.), implement and test with `VirtualHeadphone`/fixtures, clearly state
what remains unverified, and leave the issue/`hardware-needed` status honest.
Never fabricate captures or screenshots. Hardware reports from testers are
valuable contributions even without code changes.

## Coding conventions

### Module boundaries and imports

From `docs/IMPLEMENTATION_PLAN.md` and `docs/ARCHITECTURE.md` (enforced by
source-guard tests and CI greps):

- `BmapCore`: Foundation only — packet codec, stream parser, LE segment codec,
  typed decoders/builders, validation/safety helpers, model profile
  types/profile constants as appropriate. No Bluetooth/Audio/UI imports.
- `BmapLink`: Foundation + `BmapCore` only — single-flight request broker,
  response expectations, timeouts/streams/events, opt-in trace hook.
- `BmapSession`: Foundation + `os` logging + `BmapCore`/`BmapLink` — lifecycle,
  reconnect/idle, capability snapshot, EQ/Immersive/Audio Sources/Pairing/
  NowPlaying controllers. No Bluetooth/UI/audio imports.
- `VirtualHeadphone`: Foundation + `BmapCore`/`BmapLink` — deterministic
  in-memory simulator (library target used by tests).
- `BmapBLE`: CoreBluetooth + `BmapCore` only; owns all CoreBluetooth access.
- `BmapRFCOMM`: IOBluetooth + Foundation + `BmapCore` only; must not import
  CoreBluetooth/`BmapBLE`; the only module allowed to import IOBluetooth.
- `MacAudio`: CoreAudio + Foundation + `BmapCore` only; must not import
  Bluetooth modules, `BmapLink`/`BmapSession`, SwiftUI/AppKit.
- `QuietControlAutomation` and `QuietControlCLI`: Foundation only (no
  SwiftUI/AppKit/Intents/Carbon/ServiceManagement/Bluetooth/CoreAudio).
- `QuietControl` app: SwiftUI/AppKit + the libraries above. Views/`AppModel`
  must not import CoreBluetooth/IOBluetooth/CoreAudio/`BmapBLE`/`BmapRFCOMM`
  directly; only `BLEHeadphoneConnectionFactory.swift` and
  `ClassicHeadphoneConnectionFactory.swift` bridge transports. `ServiceManagement`
  is imported only by `LaunchAtLogin.swift`.
- `QuietControlWidget`: WidgetKit + SwiftUI + `QuietControlAutomation` only;
  no Bluetooth/CoreAudio/AppKit/Carbon/ServiceManagement.
- **No network imports/APIs/endpoints/telemetry/third-party SDKs** in sources.
  `scripts/check-no-network.sh` and source guards allow only the four static
  GitHub link constants in `AppPresentation.swift` (opened on user click).
  Add a dependency only with an ADR/issue and provenance review; current policy
  is none (Sparkle is intentionally omitted for v1 per ADR 0002).
- **Release/packaging scripts** (`scripts/bundle.sh`, `scripts/package-release.sh`,
  `scripts/verify-release.sh`) are tracked; generated `build/`, `dist/`,
  `.dmg`/`.zip`, keys/certificates, and temporary signing material must stay
  untracked. Workflow secrets must never be echoed or committed; partial
  signing/notary credential configuration must fail clearly rather than label an
  ad-hoc/unsigned artifact as signed/notarized.

### Swift 6 and state

- Swift language mode 6; honor strict concurrency (`Sendable`, actor
  isolation, `@MainActor` for AppKit/UI/model, nonisolated helpers where
  appropriate). Use typed errors and avoid `try!`/force unwraps in decoders and
  network/protocol paths; defensive decoders count/reject malformed data instead
  of trapping.
- `HeadphoneSession`, `BmapLink`, and `VirtualHeadphone` are actors/serialized
  brokers; keep one serialized wire and gate whole multi-step operations with
  `withLink` so guarded read-modify-write/read-back sequences cannot interleave.
- All UI/model draft and presentation state lives in `AppModel` or
  controllers/Observable models, not view-local `@State` (consistent with the
  CLT build constraint and deterministic UI tests).
- Views use SF Symbols only, localized copy via `L10n` +
  `en.lproj/Localizable.strings`, and accessibility labels/values/hints/
  identifiers (tests assert identifiers/copy). No third-party UI/icons/assets.
- State truth: show pending/confirmed/failed/unconfirmed/unavailable honestly;
  never show an unconfirmed write as confirmed; do not guess unknown modes/
  payloads. Writes must go through validated confirmed paths with read-back/
  echo checks where implemented (`1.7` EQ, `5.15`/guarded `31.10` Immersive,
  `31.3` mode, `4.8` pairing, audio-source switching).

### Testing

- Use **Swift Testing** (`import Testing`, `@Test`, `#expect`, `#require`), not
  XCTest. Keep tests deterministic: inject clocks (`VirtualClock`/`BmapClock`),
  fake sessions/factories/registrars/providers, in-memory stores; never hit live
  Bluetooth, real audio defaults, real hotkeys, or user files.
- Cover pure code in `BmapCoreTests`, broker/transport in `BmapLinkTests`/
  `BmapBLETests`/`BmapRFCOMMTests`, session state machines in
  `BmapSessionTests`, simulator scenarios in `VirtualHeadphoneTests`, app/UI
  logic/presentation/strings/guards in `QuietControlTests`, audio in
  `MacAudioTests`, automation in `QuietControlAutomationTests`, probe in
  `QuietControlProbeTests`.
- Add a `VirtualHeadphone` scenario or scripted responder/fault for new protocol
  paths (see `docs/ARCHITECTURE.md` "Adding a scenario or test"); add fixture
  tests for decoders/request builders.
- Source-guard tests enforce module import boundaries, Bluetooth isolation,
  widget boundaries, no network/MediaRemote/AppleScript tokens, and required
  docs/templates. Update guards if a rule legitimately changes (never weaken
  silently).

### Fixture provenance and sanitization

- Every JSON fixture carries a `provenance` object (`source`, `model`,
  `firmware`, `date`, `sanitized: true`, `notes`; `Fixtures/core` convention in
  `Fixtures/core/README.md`, `Fixtures/ble` captures use documented fields).
- **Never commit real captures containing personal data** (real MAC addresses,
  serial numbers, custom device names, UUIDs, track metadata). Sanitized
  captures must have those removed/replaced; protocol fixtures use synthetic
  locally administered addresses `02:00:00:00:00:0N` and `Synthetic ...` names.
- Label fixtures honestly: a synthetic/community-derived payload is
  **simulated/fixture**, not hardware verified. Record real observations in
  `docs/hardware-notes.md` (sanitized) and in [`docs/BMAP.md`](docs/BMAP.md)
  verification status/evidence columns. Never present simulator results as
  hardware verification.

### Adding a device profile or capability resolver entry

1. Add the product ID to `ProductModel` (`Sources/BmapCore/ProbeDecoders.swift`)
   and `BmapSession/DeviceCapabilities.swift` (`DeviceModelClass`,
   `DeviceCapabilityResolver` constants/base matrix), keeping the unknown-product
   fallback conservative.
2. Define the capability/profile fields (`immersivePath`, write profile, write
   gate default **disabled** unless hardware-verified, audio sources/pairing,
   battery components, routing capability, configuration writes). Add a
   `DeviceCapabilityOverride` only as the documented test/future-verification
   hook; production code must consume `DeviceCapabilities`, never hard-code
   model names in UI/session.
3. If a new protocol path/shape is needed, add typed decode/validation and
   safety guards in `BmapCore`, builders in `BmapRequests.swift`, and a
   simulator responder/preset (`VirtualHeadphoneState.qcUltra...` in
   `VirtualHeadphoneTypes.swift`).
4. Add unit/simulator tests (decoder, resolver, guard/refusal paths, session/
   app behavior) and a synthetic fixture; update
   [`docs/BMAP.md`](docs/BMAP.md) capability matrix + operation table,
   `docs/hardware-notes.md` if hardware evidence exists, README hardware table,
   and [`docs/HARDWARE_TESTING.md`](docs/HARDWARE_TESTING.md) checklist.
5. Mark unverified models honestly and keep `hardware-needed` tracking until a
   sanitized hardware report confirms real behavior. For Gen 2/Earbuds 2,
   keep guarded `31.10` writes disabled by default until verified.

### Adding a rule trigger, action, or context provider

Rule model/engine live in `Sources/QuietControl/RuleModel.swift`,
`RuleEngine.swift`, `RuleProviders.swift`, with UI/presentation in
`RulesPresentation.swift`/`RulesView.swift` and wiring in `AppModel.swift`.
See [`docs/RULES.md`](docs/RULES.md).

1. **Model:** extend `ContextTrigger`, action enums, conditions, validation,
   Codable defensive decoding (unknown future kinds/values must decode safely
   and fail validation with a recorded error, never crash), templates if
   appropriate, and schema/priority/migration expectations.
2. **Engine:** implement matching/planning/apply/restore/preemption semantics
   in `RuleEngine`; actions must call the normal confirmed `AppModel` paths
   (mode `31.3`, guarded Immersive, verified EQ), never bypass pending/
   read-back/validation or write while not ready. Keep activity log redacted
   (bundle IDs only; no app names/paths/device names/addresses), preserve
   manual-override precedence and one-attempt-per-episode failure behavior.
3. **Provider:** add an injectable provider protocol + production monitor for
   new context (like `MicrophoneActivityMonitor` or
   `NSWorkspaceFrontmostAppMonitor`): event-driven, no polling loop, no audio
   capture/microphone permission, no private APIs; start/stop only while an
   enabled rule uses it; clean up listeners on deinit/stop; graceful typed
   failure. Reuse existing AppModel/session/MacAudio state where possible.
4. **UI/copy/tests:** update Rules sheet editor/presentation, `L10n.swift` and
   `Localizable.strings`, accessibility identifiers, templates; add tests to
   `RulesModelStoreTests`, `RuleEngineTests`, `RulesAppModelTests`,
   `RulesPresentationTests` (and provider tests in `MacAudioTests` if
   applicable). Update `docs/RULES.md`. No shell/script actions, network, or
   cloud sync.

### Adding a localized string and `AppStrings` tests

1. Add the key/value to
   `Sources/QuietControl/Resources/en.lproj/Localizable.strings` (keep keys
   grouped/commented by feature; `%@`/`%ld` format specifiers consistent with
   `L10n` helpers).
2. Add a typed accessor to `Sources/QuietControl/L10n.swift` (localized
   format helpers as needed). Views/presentation/AppModel must use `L10n`, not
   hard-coded user-visible copy (SF Symbols for icons only).
3. Update/add presentation tests asserting copy/identifiers and catalog key
   coverage in `Tests/QuietControlTests/AppStringsTests.swift` (and feature
   `*PresentationTests.swift`). Note `AppStringsTests`/`AutomationStringsTests`
   validate catalog coverage/non-empty copy; a missing key should fail tests.
4. Keep accessibility identifiers stable unless intentionally changed and update
   tests/docs accordingly.

## Provenance and third-party material

- Keep [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) current for every
  reused or closely adapted MIT-compatible file: upstream project, file,
  commit, copyright line, licence text, and whether code or only protocol
  concepts were referenced. Preserve copyright headers.
- Protocol notes from community projects must be rewritten/summarized with
  source links, not copied verbatim.
- **No ANCBuddy code, assets, copy, endpoints, keys, or licence/trial logic.
  No Bose logos/assets/branding beyond descriptive compatibility mentions; no
  private MediaRemote-via-Perl helper or cloud relay.** `scripts/lint-no-proprietary.sh`
  and CI enforce forbidden markers in source/build files (Markdown docs may
  discuss the interoperability analysis).
- No new third-party dependency without an issue/ADR, provenance/licence
  review, and privacy/network review.

## Code of Conduct

All participants are expected to follow the
[Contributor Covenant 2.1](CODE_OF_CONDUCT.md). Report unacceptable behavior
privately through GitHub Security Advisories on the repository
(https://github.com/narendran-kannan/quietcontrol/security/advisories/new) or
contact the maintainer via GitHub if non-sensitive. No email address is
published.

Questions or ideas? Open a feature-request issue (with privacy/local-only
considerations and hardware needs) or a hardware-report issue.
