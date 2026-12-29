# TeleDrive integration

## Intended behavior

- Every single video or audio download asks **Disk (YTKACE Library)** or **TeleDrive**.
- A playlist or channel batch asks once and applies that choice to the full batch.
- Disk saves to the existing YTKACE library.
- TeleDrive opens the iOS share sheet so the user can choose TeleDrive's **Save to TeleDrive** Share Extension.
- YTKACE keeps its local copy when TeleDrive is selected.

## YTKACE implementation

- The coordinator now asks for the destination for each single download.
- Playlist and channel batches ask once before starting the queue.
- Batch sharing collects all completed files and opens one share sheet at the end.
- The destination is stored on each download job and copied to retries.
- Channel browsing is detected from a YouTube channel browse ID beginning with `UC`. The implementation reads the channel's Videos tab parameters and follows browse continuation pages.

## TeleDrive handoff

TeleDrive cannot safely read YTKACE's private sandbox or accept a raw file path from another app. The supported iOS handoff is its Share Extension:

1. YTKACE completes and saves the download to its own library.
2. YTKACE opens the iOS share sheet for that file. For a playlist or channel, it opens one share sheet containing the batch.
3. The user selects TeleDrive's **Save to TeleDrive** action.
4. The TeleDrive Share Extension copies the shared files into the shared App Group inbox and writes a manifest.
5. When TeleDrive is opened or returns to the foreground, it reads the manifest and adds the files to its existing upload queue.
6. TeleDrive's normal uploader sends the files to its storage channel and updates its own index.

This means the YTKACE destination choice is one prompt, followed by the normal iOS share sheet where the user selects TeleDrive. iOS does not let YTKACE silently choose another app's Share Extension.

## Companion TeleDrive work

The receiving code is in the draft PR:
https://github.com/forgefyx-boop/teledrive/pull/1

That branch includes the Swift Share Extension receiver, native App Group bridge, Rust commands, and frontend upload-queue importer. The Tauri-generated Xcode project is not tracked, so the Share Extension target, App Group capabilities, entitlements, and embedding still need to be configured in Xcode. See TeleDrive's `docs/IOS_SHARE_EXTENSION_SETUP.md`.

## Testing still required

Neither project has been built or device-tested in this environment.

Before calling the integration complete:
- Build YTKACE with Theos and test a single video and audio download.
- Test a playlist and a channel with multiple continuation pages.
- Confirm Disk and TeleDrive prompts appear at the right time.
- Install a TeleDrive iOS build containing the Share Extension.
- Share one file and a multi-file batch from YTKACE to TeleDrive.
- Confirm every file enters TeleDrive's upload queue, uploads to the correct storage channel, and appears in the TeleDrive library index.
- Test cancel, upload failure, app suspension, and app restart.

## Licensing

YTKACE's branch changes its license to GPL-3.0 to match TeleDrive's GPL-3.0-or-later licensing. The original YTKACE MIT license history is recorded in the repository's license notice. Keep third-party notices intact.
