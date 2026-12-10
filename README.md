# Pinch Reader

An iPhone/iPad reader for **PDF** and **CBZ** comics/ebooks that turns pages with hand gestures seen by the front camera.

| Gesture (in front of the camera) | Action |
| --- | --- |
| Pinch **thumb + index finger** | Next page |
| Touch **thumb + pinky** | Previous page |

Open your hand between flips. The little camera preview gets a green border when your hand is detected. Hand tracking uses Apple's on-device Vision framework, so no video leaves the phone.

Also: tap the left/right edges or swipe to flip, tap the middle to show/hide controls, pinch or double-tap to zoom, a page slider, right-to-left (manga) mode, page-curl animation, and your place is remembered in each book.

## Komga

Open the **Komga** tab and enter your server address (e.g. `http://192.168.1.20:25600`) plus your Komga email/password or an API key. Then:

- Browse libraries → series → books, with search and a **Continue reading** row.
- Pages stream from the server (CBZ, CBR, PDF and image EPUBs), with the same hand gestures.
- Read progress syncs back to Komga as you read.
- Flip past the last page to get an "up next" card; flip again to open the next chapter/volume.
- Swipe a book left to **download** it (CBZ/PDF) for offline reading; swipe right to mark read/unread.

Plain-HTTP and local-network servers are allowed. The first time you connect, iOS will ask for Local Network permission. Tap Allow.

## Getting the IPA

Every push to `main` runs the **Build IPA** GitHub Action. When it finishes, the IPA is attached to the newest release (Releases → `PinchReader.ipa`) and also saved as a workflow artifact. You can re-run it from Actions → Build IPA → Run workflow.

## Installing

The IPA is **unsigned** (no paid Apple developer account needed), so install it with a sideloading tool that signs it for you:

- **Sideloadly** or **AltStore / SideStore** with a free Apple ID (the app must be refreshed every 7 days), or
- **TrollStore** on supported iOS versions (permanent).

## Adding books

- Tap **+** in the library to import PDF / CBZ files from Files, iCloud Drive, etc.
- Or use "Open in…/Share" from another app and choose Pinch Reader.
- Or copy files into **Files → On My iPhone → Pinch Reader**, then pull down in the library to refresh.

## Tuning gestures

Reader → ⚙︎ Settings → adjust **Sensitivity**. Turn on **Show finger-distance readout** to see live values (`idx` = thumb↔index, `pky` = thumb↔pinky, relative to palm length); a flip fires when one drops below the shown threshold.

## Building locally

```sh
brew install xcodegen
xcodegen generate
open GestureReader.xcodeproj
```
