---
id: QC-25
title: "[M7] Protocol, privacy, security, contributor, and hardware-testing docs"
labels: ["type:task", "area:docs", "priority:p1"]
milestone: "M7 - Docs, Hardening & v1.0"
depends_on: ["QC-20", "QC-21"]
---
## Goal

Make the project maintainable and trustworthy: accurate protocol documentation, explicit privacy
and security posture, contributor workflow, and a repeatable hardware-testing process. This is a
rolling task — draft `docs/BMAP.md` early (after QC-02) and finalize for v1.0.

## Context

- `docs/ANALYSIS_AND_PLAN.md` is the research snapshot; `docs/IMPLEMENTATION_PLAN.md` is the plan.
  Product docs must reflect what is actually implemented and verified, not just what was planned.
- Privacy stance: no telemetry, no analytics, no accounts, no network calls by default. Smart EQ is
  local. Future optional features that need network require an ADR and explicit opt-in; right now
  there are none.
- Provenance: keep `THIRD_PARTY_NOTICES.md` current with every reused/adapted MIT file + commit;
  sanitized fixtures only; no ANCBuddy code/assets/backends.
- Hardware reports are essential for feature-gating (`hardware-needed` issues). Provide templates
  and a matrix.

## Scope

- [ ] `docs/BMAP.md` (maintained reference):
  - transport overview (BLE FEBE, char selection, segmentation, RFCOMM fallback), packet layout,
    operators, error codes, decimal-vs-hex address notation;
  - operation table with exact payloads, verification status, evidence/source, and safety notes
    (`31.10`, `4.12` caveats, mode `0xFF`, `31.1` auth caveat);
  - device/firmware capability matrix (Gen1, Gen2, Earbuds2) with what has been hardware verified
    and by whom/what test;
  - sanitized examples (request/response hex) with provenance.
- [ ] `docs/ARCHITECTURE.md`: module boundaries, data flow, concurrency model, session lifecycle,
  request expectation semantics, rules engine, Smart EQ, build/bundle architecture. Link ADR(s).
- [ ] `docs/HARDWARE_TESTING.md`: test matrix checklist per model/firmware (connect, modes,
  immersive with ANC check, EQ read/write, sources list/switch/fallback, pairing, Mac audio,
  earbuds battery, sleep/wake, Bluetooth off/on, Bose app active, quit), how to collect logs/traces
  and sanitize them, how to file hardware reports.
- [ ] `PRIVACY.md`: what is stored locally (preferences, presets/rules, custom presets, maybe
  last device UUID), what is never collected, no network; clear statement for Smart EQ metadata.
- [ ] `SECURITY.md`: supported versions, private vulnerability reporting/GitHub advisories, scope,
  local-only network policy, how protocol traces are redacted.
- [ ] `CONTRIBUTING.md`: setup (Xcode CLT, `swift test`, `scripts/bundle.sh`), issue/PR workflow,
  coding conventions, fixture provenance/sanitization, adding a device profile/capability, adding
  a rule trigger/action, Code of Conduct link (Contributor Covenant if added).
- [ ] GitHub templates: update bug/hardware forms, add feature request template, PR template
  checklist (tests, hardware matrix, provenance, no proprietary strings, privacy/no network).
- [ ] Final README pass: accurate feature list per release, screenshots (our own, no ANCBuddy/Bose
  assets), install/build/troubleshooting, disclaimer, licence/acknowledgements.
- [ ] Cookbook/recipes doc (optional, useful): Shortcuts ideas, Raycast/Alfred/Stream Deck snippets,
  rule examples.

## Acceptance criteria

- [ ] Protocol doc matches code: every implemented op lists payload, verification status, and tests;
      unsafe paths clearly called out.
- [ ] Privacy doc can truthfully state "no network access"; CI grep confirms no networking
      frameworks/endpoints in app code.
- [ ] A new contributor can build, test, bundle, add a device profile, and submit a hardware report
      using only the repo docs.
- [ ] Licences/provenance audited: every reused line attributed; no ANCBuddy/Bose assets.
- [ ] Issue/PR templates and labels/milestones reflect the workflow.

## Out of scope

Marketing site, paid support/SLA docs, legal advice beyond standard disclaimers, translations.
