# TeleDrive integration plan

## Status

This document records the integration work needed before adding a TeleDrive destination to YTKACE. It is deliberately a design step, not a claim that uploads are already working.

## Required user experience

- A single video or audio download asks the user to choose **Disk** or **TeleDrive** every time.
- A playlist asks once and applies the choice to every selected item.
- A channel batch asks once and applies the choice to every item.
- **Disk** means the existing YTKACE download library.
- Keep a local YTKACE copy after a successful cloud upload until the user can safely choose a different policy.

## What the current YTKACE code supports

The download coordinator currently stores destination state as two booleans: save to Photos and share the file. Completed non-Photos downloads are moved into YTKACE's own library and have YTKACE metadata written.

Playlist downloads already have a batch queue. The queue resolves a destination once and passes that choice to each queued item. The existing destination picker also includes Photos and Share Sheet; the requested two-choice flow should be implemented as a separate destination policy rather than overloading those booleans.

The repository's playlist browse hook explicitly handles browse IDs beginning with `VL`. A channel-wide batch path based on a channel ID beginning with `UC` was not found during this review. Channel download support must be located or implemented before claiming the channel requirement is complete.

## TeleDrive compatibility requirements

TeleDrive is not a generic upload endpoint. Its library is backed by Telegram MTProto uploads plus a private storage channel and a TeleDrive-specific index. A file appearing in an arbitrary Telegram chat is not enough to make it appear in the TeleDrive library.

The TeleDrive data model includes, at minimum:

- File name, byte size, MIME type and virtual folder path.
- Telegram message ID and storage channel ID.
- Upload timestamp, with optional hash, segments, encryption data and thumbnail metadata.

The TeleDrive uploader also handles Telegram upload limits, chunking, retries, rate limits and index persistence. A compatible YTKACE implementation must preserve these rules and use the same account/channel/index state as TeleDrive.

## iOS integration blocker

The inspected TeleDrive iOS Info.plist exposes its Documents folder to Files and supports opening documents in place. It does not declare a custom URL scheme or document-import type that provides a proven automatic upload handoff from YTKACE. A Files export is not equivalent to adding a file to TeleDrive's cloud index.

Therefore, do not show a working **TeleDrive** destination until one of these is available and tested:

1. A supported TeleDrive import/share extension or deep-link contract that reports successful import; or
2. A native, compatible MTProto uploader in YTKACE that can authenticate, find the correct TeleDrive storage channel, upload, and commit the TeleDrive index.

## Recommended implementation order

1. Add an explicit destination enum to each download job: YTKACE library or TeleDrive. Do not use the current Photos/share booleans to represent cloud upload.
2. Preserve the existing local save flow and retain local copies after cloud upload.
3. Implement the TeleDrive account connection and secure credential storage using a documented, supported Telegram login flow.
4. Implement compatible upload, segment handling, retry/resume, rate limiting and index commit.
5. Add per-item destination selection and pass one selected destination through playlist and channel queues.
6. Add channel-wide video enumeration and tests for pagination, duplicates, unavailable videos and cancellation.
7. Test single video, audio-only, playlist and channel flows on a real device. Test failures and app suspension before marking the feature complete.

## Licensing and security

TeleDrive is GPL-3.0. Do not copy its source files into the MIT-licensed YTKACE project without reviewing the license impact. Prefer a clean, independently written implementation against a documented compatibility contract, and get legal review before distributing linked or copied code.

Telegram session data is highly sensitive. Store it in the iOS Keychain, never log it, and never place API hashes or session strings in source control. Uploads must fail closed if account or storage-channel identity cannot be verified.
