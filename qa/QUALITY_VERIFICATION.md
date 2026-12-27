# Textractor Pro: expanded quality verification

This is an executable test plan, not completed device signoff. Use the public name
Textractor Pro and preserve `com.textractor.app`. The store edition continues to
exclude automatic scrolling and external paste-key observation.

## Local execution

Portable tooling tests (Linux or Mac):

```sh
python3 -m unittest discover -s scripts -v
python3 scripts/check_release_signoff.py --platform macos --stage candidate
```

On a Mac with Xcode and XcodeGen already installed, run:

```sh
bash scripts/run_local_macos_qa.sh /absolute/path/to/corpus/manifest.json
```

This runs unit tests, an isolated APP_STORE policy test build, UI tests, an unsigned
universal archive, and OCR reports locally. Each run gets a fresh evidence folder.
Without a corpus it runs the other checks, then exits **2** with representative OCR
blocked. Errors exit nonzero. A skipped corpus test is not representative OCR evidence.
No hosted workflow, provisioning update, signing, install, or upload is requested.
The hardware report is private and can contain identifiers; redact it before sharing.
The dirty-worktree record must be empty for release acceptance; rerun on the committed
candidate before using results for signoff.

## Representative OCR corpus

Supply at least **14 distinct, reviewed real images**: two per category below.
Use saved screen captures, scans or camera photos with permission to retain them.
Keep private samples outside Git. Crop sensitive information before collecting truth.
Hand-transcribe the expected text from each image; preserve code whitespace and
punctuation. Inspect reading order for columns and vertical text. Corpus labels
alone cannot establish authenticity; review the actual images and provenance.

| Category | Coverage | Maximum per-iteration CER |
| --- | --- | --- |
| clean_prose | Light and dark UI, serif and sans-serif | 1% |
| code | Indentation, punctuation, braces, ambiguous 0/O and 1/l | 5% |
| small_text | 1× and 2× captures, small browser/UI fonts | 10% |
| degraded | Blur, low contrast, JPEG artifacts or skew | 10% |
| multilingual | At least two non-English languages supported on the reference OS | 5% |
| vertical | Real vertical Japanese pages, reading order and mixed punctuation | 10% |
| blank | Plain background and non-text imagery | No recognized text |

Clean prose/code and p95 ≤1500 ms retain the November release brief targets.
The remaining category limits and minimum sample counts are newly proposed project
acceptance thresholds, not measured performance claims or Apple requirements. Review
these limits before freezing the corpus; changing the checked-in policy invalidates
prior macOS source signoff. Minimum three measured iterations after one warm-up per
image. Report the worst iteration's Unicode code-point CER and per-image p95; no
case-folding or whitespace normalization. Do not compare timings across different
hardware, OS, input dimensions or corpus versions.

Manifest format (illustration only; one case is deliberately insufficient):

```json
{
  "schema_version": 1,
  "id": "reviewed-mac-corpus-v1",
  "kind": "representative",
  "cases": [
    {
      "id": "prose-light-1x",
      "category": "clean_prose",
      "image": "images/prose-light.png",
      "languages": ["en-US"],
      "expected": "Replace with the exact independently reviewed text."
    }
  ]
}
```

Use `languages: []` for Automatic. Paths must be unique and relative to the manifest;
the native runner rejects paths resolving outside its directory. Add a private
provenance note identifying origin, capture scale and transcription reviewer. The
runner queries Vision's supported languages on that OS and fails unsupported requests.
The gate rejects missing images' measurements, skipped results, unknown/duplicate IDs,
truth/language mismatches, blank false positives, invalid latency and insufficient
coverage. It does not certify screen capture permissions or the signed app runtime.

```sh
python3 scripts/ocr_quality_gate.py qa-results/RUN/representative-ocr.json \
  --corpus /absolute/path/to/corpus/manifest.json \
  --output qa-results/RUN/representative-summary.json
```

## Scroll and accessibility acceptance

| Check | Automated coverage added | Required physical acceptance |
| --- | --- | --- |
| Stitching | Exact RGBA oracles for 36 overlap/width combinations, cumulative unequal scroll steps, impossible overlaps and duplicate-frame rejection | Real browser/PDF captures: inspect seams, line order, omitted and repeated lines |
| Scroll scope | Existing APP_STORE policy tests remain in the local runner | Store menu exposes no automatic scroll or paste-observation control; no Accessibility request for excluded functionality |
| Onboarding | Return advances; Escape dismisses; named settings buttons remain reachable | Keyboard-only first launch, language selection, Back/Done, focus restoration and no focus traps |
| VoiceOver | AX-name/reachability assertions provide partial coverage | Complete onboarding, capture/import, review, copy, history, preferences and permission recovery using VoiceOver |
| Reduced Motion | Toast/checkmark implementation now reads system preference; toast also reads app preference | Toggle before and while visible; confirm no scale/move/drawing animation; retain readable success/error state |
| Visual access | Pending physical audit | Light/dark, Increase Contrast, Differentiate Without Color, Reduce Transparency, display scaling, clipped labels and focus indicator |

Scroll composer tests verify known overlaps, **not** scroll-distance detection.
The non-store automatic capture still uses a supplied overlap and a similarity stop
heuristic. Test sticky headers, repeated rows, one-line movement, lazy loading,
animations, nested scrollers, end-of-page, resize and cancellation before enabling
that feature in any release. Do not treat composer tests as end-to-end scroll quality.

For every physical check retain OS, hardware/display arrangement, candidate commit,
version/build, app digest, result and evidence. Include mixed-scale secondary screens
left/right/above/below, display unplug, Spaces/Stage Manager, permission deny/allow/revoke,
clipboard preservation on failure, existing-history migration and multi-page Continuity
Camera order/cancellation. Exercise macOS 14 and the currently supported release.

## Signing and App Store checks

Build/export using the existing `scripts/archive_appstore.sh` with the confirmed Apple
team. Validate the exported installer signature with `pkgutil --check-signature` and
retain the output. Extract its app without installing it, then run:

```sh
python3 scripts/verify_store_app.py '/path/to/exported/Textractor Pro.app' \
  --team-id YOURTEAMID --version 2.0.0 --build 2000 \
  --output /path/to/evidence/exported-app-preflight.json
```

Use confirmed version/build values; the example is the historical candidate.
This checks universal resources, exact version/build, strict code-signature verification,
App Store distribution identity, matching team and signed sandbox/restricted runtime
entitlements. It rejects ad-hoc, development and Developer ID identities for this
export check. Archives may legitimately use development signing before export, so
the earlier archive check retains that distinction. No private key is read or changed.
Provisioning/capability acceptance and installer validation are separate checks.

In Xcode Organizer use **Validate App** on the actual candidate and retain Apple's
result. Confirm App Store Connect team, agreements, app name, bundle ID, previous
build numbers, real support/privacy URLs, review contact, signed-build screenshots,
privacy declarations and distribution settings. The checked-in metadata is still a
draft; do not populate declarations or accessibility claims from assumptions.
For accessibility labels, test every common task with each claimed feature. Apple
does not offer the Larger Text label for Mac; test display scaling separately.

Only record `passed` for observed evidence. New submission checks require keyboard
and visual accessibility, store feature policy, and exported-app preflight in addition
to prior signing, VoiceOver, representative OCR and Apple-validation checks.

```sh
python3 scripts/check_release_signoff.py --platform macos --stage submission
```

## Primary references checked December 20, 2026

- [Apple accessibility testing](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)
- [Accessibility label criteria](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels/)
- [Vision language support](https://developer.apple.com/documentation/vision/vnrecognizetextrequest/supportedrecognitionlanguages())
- [Mac distribution signing](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac)
- [Signing certificate types](https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates/)
- [Upload and processing](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- [Xcode validation](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)
