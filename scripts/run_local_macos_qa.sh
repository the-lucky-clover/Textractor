#!/usr/bin/env bash
# Local-only checks. No install, signing, provisioning, upload, or hosted CI dispatch.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Native QA requires macOS with Xcode. Portable: python3 -m unittest discover -s scripts' >&2
  exit 1
fi
if [[ $# -gt 1 ]]; then
  echo 'Usage: bash scripts/run_local_macos_qa.sh [representative-corpus.json]' >&2
  exit 1
fi
for tool in python3 swift xcodebuild xcodegen; do
  command -v "$tool" >/dev/null || { echo "Missing local tool: $tool" >&2; exit 1; }
done
mkdir -p qa-results
export TEXTRACTOR_QA_OUTPUT
TEXTRACTOR_QA_OUTPUT="$(mktemp -d "$root/qa-results/local-XXXXXX")"
export TEXTRACTOR_QA_COMMIT
TEXTRACTOR_QA_COMMIT="$(git rev-parse HEAD)"
unset TEXTRACTOR_OCR_CORPUS
if [[ $# == 1 ]]; then
  export TEXTRACTOR_OCR_CORPUS
  TEXTRACTOR_OCR_CORPUS="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve(strict=True))' "$1")"
fi
printf '%s\n' "$TEXTRACTOR_QA_COMMIT" > "$TEXTRACTOR_QA_OUTPUT/source-commit.txt"
git status --porcelain=v1 > "$TEXTRACTOR_QA_OUTPUT/worktree-status.txt"
sw_vers > "$TEXTRACTOR_QA_OUTPUT/os.txt"
system_profiler SPHardwareDataType > "$TEXTRACTOR_QA_OUTPUT/hardware-private.txt"
xcodebuild -version > "$TEXTRACTOR_QA_OUTPUT/xcode.txt"
echo "Evidence: $TEXTRACTOR_QA_OUTPUT (hardware report may contain device identifiers)"
python3 -m unittest discover -s scripts -v 2>&1 | tee "$TEXTRACTOR_QA_OUTPUT/portable.log"
python3 scripts/check_release_signoff.py --platform macos --stage candidate
swift test --enable-code-coverage 2>&1 | tee "$TEXTRACTOR_QA_OUTPUT/unit.log"
python3 scripts/benchmark_report.py "$TEXTRACTOR_QA_OUTPUT/ocr-measurements.json" --output "$TEXTRACTOR_QA_OUTPUT/synthetic-summary.json"
swift test --scratch-path "$TEXTRACTOR_QA_OUTPUT/store-build" -Xswiftc -DAPP_STORE \
  --filter 'ReleaseSafetyTests|SettingsRegressionTests|ScrollQualityTests' 2>&1 | tee "$TEXTRACTOR_QA_OUTPUT/store-tests.log"
xcodegen generate
xcodebuild test -project Textractor.xcodeproj -scheme Textractor -destination 'platform=macOS' \
  -parallel-testing-enabled NO -resultBundlePath "$TEXTRACTOR_QA_OUTPUT/playtests.xcresult" \
  CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$TEXTRACTOR_QA_OUTPUT/ui.log"
bash scripts/archive_appstore.sh --unsigned --archive-path "$TEXTRACTOR_QA_OUTPUT/Textractor Pro.xcarchive" \
  2>&1 | tee "$TEXTRACTOR_QA_OUTPUT/archive.log"
if [[ -n "${TEXTRACTOR_OCR_CORPUS:-}" ]]; then
  python3 scripts/ocr_quality_gate.py "$TEXTRACTOR_QA_OUTPUT/representative-ocr.json" \
    --corpus "$TEXTRACTOR_OCR_CORPUS" --output "$TEXTRACTOR_QA_OUTPUT/representative-summary.json"
else
  echo 'Native checks completed; representative OCR is BLOCKED (no corpus supplied). Signing and device acceptance remain pending.'
  exit 2
fi
echo 'Local checks passed. Production signing, signed-app acceptance and Apple validation remain separate.'
