# December 20, 2026 verification iteration

Status: **draft, not approved for submission**. Base: `d98d46ff05004cec31635839b18a59ca70363b04`.

Implemented expanded testing and release checks:

- Added representative-image OCR execution through the actual `OCRService`, with explicit
  missing-corpus skip and unsupported-language failures. Expanded the separate synthetic
  smoke corpus from three to seven cases (35 measured runs when executed).
- Added an OCR coverage/accuracy/latency gate: at least 14 distinct images, seven categories,
  three measured iterations per image, blank false-positive detection and strict provenance
  fields for corpus identity, requested languages and ground truth. Rejects malformed and
  missing measurements. Images are not included; no new OCR accuracy result is claimed.
- Added exact pixel-oracle scroll tests for 36 overlap/width combinations, cumulative
  variable steps and invalid overlaps. The composer now rejects overlap exceeding the
  preceding image. Experimental automatic scroll detection remains outside store scope.
- Updated toast and checkmark Reduce Motion behavior, labeled onboarding progress, and
  added Escape dismissal. Added two UI tests for keyboard actions and AX names/reachability.
- Added exported-app preflight for exact identity/version/build, universal packaging,
  actual distribution signature/team and signed entitlements. It is separate from archive
  signing and does not claim installer/provisioning or Apple validation.
- Added required keyboard/visual accessibility, store-feature-policy and exported-app
  evidence to submission signoff. OCR threshold changes now invalidate macOS source signoff.
- Added a local Mac QA runner with unique evidence directories and no hosted build request.

## Observed in this iteration

| Check | Result |
| --- | --- |
| Existing portable baseline before changes | 51 tests passed |
| Expanded portable suite | **71 tests passed**, Linux/Python 3.12.16 |
| macOS candidate configuration | Passed |
| iOS candidate configuration | Passed |
| Modified Python modules compile | Passed |
| Local runner shell syntax | Passed |
| Whitespace/diff check | Passed |
| Submission metadata gate | Blocked as expected: draft metadata, missing URLs/contact/declarations/screenshots |
| Native Mac access | SSH stopped locally on an SSH configuration ownership/permissions error; no Mac command ran |
| App Store Connect access | Browser reached Apple Account sign-in; app/team/build record not inspected |

The Python tests exercise tooling, validation rules and failure handling. They do not
execute Apple Vision, SwiftUI, CoreGraphics, codesign or Xcode. New native Swift tests
and UI changes have **not** been compiled or run in this Linux workspace. No current
physical-Mac, VoiceOver, OCR corpus, production signature or Apple validation result exists.
Historical November native/CI results retained in `release-signoff.json` describe the old
source only; shipping inputs changed, so those results do not approve this iteration.

## Remaining work

Run [QUALITY_VERIFICATION.md](QUALITY_VERIFICATION.md) on a Mac with Xcode, supply reviewed
representative images, fix any native compilation/test failures, and perform signed-candidate
device acceptance. Inspect real scroll overlap quality separately for the non-store edition.
Confirm Apple account/app identity and metadata, sign/export, validate the installer and app,
then retain Apple's validation result. The draft remains blocked until fresh evidence is
recorded for the selected source and exact build. No upload or review submission was made.
