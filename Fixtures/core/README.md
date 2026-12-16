# Core protocol fixtures

Fixtures in this folder exercise the typed `BmapCore` decoders and request
builders. They are **synthetic** payloads derived from the protocol notes in
`docs/ANALYSIS_AND_PLAN.md` §3.3–§3.5; none contain a real device capture,
serial number, device name, or MAC address.

## Provenance convention

Every JSON fixture contains a `provenance` object with at least:

- `source`: `public docs`, `sanitized own capture`, or `upstream MIT fixture`
  (plus a short description)
- `model`: device model the payload is meant to represent
- `firmware`: firmware version, or `synthetic/unknown` for constructed payloads
- `date`: ISO date the fixture was added
- `sanitized`: always `true`
- `notes`: extra context, including that addresses/names are synthetic

All addresses use the locally administered synthetic range `02:00:00:00:00:0N`.
Names are prefixed with `Synthetic`. Existing sanitized captures remain in
`Fixtures/ble/` and are not modified.
