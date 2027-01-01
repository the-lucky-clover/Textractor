# Textractor Pro camera checks

## Start on the Mac

Open the menu bar or Dock capture controls. Choose **Continuity Camera → Choose device** and use the system menu to take a photo or scan documents. The native path uses AppKit and the system camera interface on iPhone or iPad. Textractor on iOS can stay closed.

## Start on iPhone or iPad

Open **Sources → Scan documents** or **Take a photo** and allow camera access. Finish the capture and swipe through the pages. Choose **Import into this packet** for local OCR or **Continue on Mac** for Handoff. For Handoff, keep the review sheet open and click the Textractor Pro Handoff icon in the Mac Dock. The Mac can receive the scan directly or through an already open camera panel.

Use nearby devices with Wi-Fi, Bluetooth and Handoff on, the same Apple Account with two-factor authentication, and both apps signed by the same developer team. Run the new code on both devices. Signing and distribution identities come from the existing build configuration.

The review sheet holds up to 50 pages with a 32 MiB transfer limit. Captures are rendered upright as JPEGs with a longest edge up to 2,400 pixels. Closing the sheet discards pages you haven't imported locally. Handoff advertises a length and checksum and sends a PDF of just the reviewed batch through Apple continuation streams. The phone reports receipt after the Mac checks the bytes. OCR can still fail, for example on a blank page. Mac history, redaction, barcode mode and clipboard settings apply to imported pages. The phone packet is independent.

## Local tests on a Mac

From the repository root, use Xcode, XcodeGen and an available iOS 17 or later simulator. No distribution account or hosted workflow is used by these tests.

```sh
swift test --filter ScanHandoffTests
xcodegen generate
xcodebuild -project Textractor.xcodeproj -scheme Textractor -configuration Debug \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcrun simctl list devices available
# Set SIMULATOR_ID to an available iPhone simulator UDID from the list.
xcodebuild -project Textractor.xcodeproj -scheme TextractorMobile \
  -destination "platform=iOS Simulator,id=${SIMULATOR_ID:?Set SIMULATOR_ID}" \
  -only-testing:TextractorMobileTests/CameraBatchTests test
```

## Physical device checklist

- [ ] Use test pages with distinct page numbers and no personal information. Try a single photo, then a portrait and landscape pair. Check order and orientation in the phone preview and the text copied on Mac.
- [ ] Start each way. Exercise a cold Mac launch, a running menu bar app and an open device panel. Check one import per scan.
- [ ] Cancel in the system scanner, close the Mac panel, stop Handoff on the phone and retry. A previous transfer must never complete a new import.
- [ ] Test denied camera access, unavailable hardware, Handoff off and an interrupted transfer. Verify recovery and that a partial transfer does not enter OCR.
- [ ] Check redaction, additive clipboard and a blank second page. Verify that a failed OCR page is reported and never counted as a complete document.
- [ ] Verify local-only import, an almost full packet and resuming an interrupted import without duplicating pages.
- [ ] Check the generated app plists for the iOS camera usage description and Mac scan activity. Validate the local Mac archive and installer separately with `scripts/validate_macos_archive.py`.
