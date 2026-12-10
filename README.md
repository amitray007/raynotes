# Raynotes

A notes app for Android and the web that looks and works like Apple Notes on iOS 27.
Notes live on the device and sync through your own Cloudflare R2 bucket.

## Features

- Folders, All Notes, Recently Deleted (kept 30 days), and tags from `#words` in the text
- Note lists grouped by Pinned, Today, Yesterday, Previous 7 Days, Previous 30 Days, then months
- Swipe a note to share, move, delete or pin it; long-press for a preview with more actions;
  select several notes to move or delete them together
- Search across note text, with suggestions for checklists, photos and pinned notes
- Editor with Title, Heading, Subheading, Body and Monostyled styles, bold, italic, underline,
  strikethrough, highlight, links, lists, checklists, quotes, dividers and tables
- Links between notes: type `>>` or search for a note in the link sheet
- Collapsible sections: tap the chevron beside a heading to fold the lines under it
- Locked notes: one notes password encrypts a note's text on the device (AES-256-GCM, key from
  PBKDF2). Sync carries only the encrypted text and the title. Notes stay open until Lock Now or
  a minute in the background. A forgotten password cannot be recovered
- Photos from the camera or gallery, with thumbnails in the note list
- Uncheck All and Move Checked to Bottom for checklists
- Copy a note as Markdown; share it as text, Markdown or PDF; import Markdown files
- Find and replace in a note, list styles, text colors, tables, read-only notes and per-note text size
- Backup to one file and import it again; storage overview; app lock with biometrics on Android
- Liquid Glass bars, menus that grow from their buttons, and glass dialogs; Classic style and
  Reduce Transparency for slower phones
- Light, dark or system theme, eight accent colors, and iOS page transitions on Android and web

## Keyboard shortcuts

On a Mac use Command; elsewhere use Control. Browsers keep some keys, such as Command-N, for
themselves.

| Keys | Action |
| --- | --- |
| Command-N | New note |
| Command-F | Search |
| Command-K | Add or edit a link |
| Shift-Command-T / H / J / B / M | Title, Heading, Subheading, Body, Monostyled |
| Shift-Command-L | Checklist |
| Shift-Command-U | Mark as checked |
| Shift-Command-7 / 9 | Bulleted list, numbered list |
| Command-' | Block quote |
| Command-B / I / U | Bold, italic, underline |

## Install

Open the [latest release](https://github.com/amitray007/raynotes/releases/latest) on your Android phone.
Choose the signed APK for your device and open it to install.

| Device | APK file ending |
| --- | --- |
| 64-bit ARM (most phones) | `-arm64-v8a.apk` |
| 32-bit ARM | `-armeabi-v7a.apk` |
| Other or unknown | `raynotes-v<version>.apk` (universal) |

Installing a later release keeps your notes. The same release includes the web app as a ZIP.

To cut a release, set `version` in `pubspec.yaml`, merge it, then push a tag such as `v0.1.0`.
The release workflow signs with the key in the `RAYNOTES_KEYSTORE_BASE64` and
`RAYNOTES_KEYSTORE_PASSWORD` repository secrets.

## Host the web app

Extract the web ZIP and serve the full directory over HTTPS. Keep the app, renderer and deferred
chunks from the same release. Revalidate cached files on each visit because their names can stay
the same across releases.

- **Cloudflare Pages.** Upload the extracted directory with its included `_headers` file.
- **Caddy.** Copy the included `Caddyfile` into your server configuration. Set `RAYNOTES_HOST`
  to your domain and `RAYNOTES_WEB_ROOT` to the extracted directory.
- **Other hosts.** Serve `.wasm` files as `application/wasm`. Enable gzip, Brotli or Zstandard
  for Wasm and JavaScript. Send `Cross-Origin-Opener-Policy: same-origin`,
  `Cross-Origin-Embedder-Policy: require-corp`, and `Cross-Origin-Resource-Policy: same-origin`
  on the app and its assets. Use `Cache-Control: no-cache` with ETag or Last-Modified validators.

In the browser console, `crossOriginIsolated` should return `true`. This lets supported browsers
run the Skwasm renderer on a worker. Without the isolation headers, Skwasm uses the main thread.
Browsers that cannot run Skwasm fall back to the bundled CanvasKit renderer.

## Develop

Run Flutter, Dart and the Android SDK on a cloud machine, not on a local Mac. Tool versions
live in `mise.toml`.

```sh
mise install
mise run check            # format check, analyze, tests
flutter run -d chrome     # add --dart-define=RAYNOTES_DEMO=true for sample notes
cd worker && npm ci && npm run check
```

## Sync

Sync goes through a small Cloudflare Worker in `worker/` that stores one R2 object per note or
folder. The newer edit of a note wins. To set it up:

1. Create an R2 bucket named `raynotes` in your Cloudflare account.
2. In `worker/`, run `npx wrangler secret put SYNC_TOKEN` and enter a long random token.
3. Run `npm run deploy` and note the Worker address it prints.
4. In the app, open Settings and enter the Worker address and the token.

Set `ALLOWED_ORIGINS` in `worker/wrangler.toml` to the web app's address to stop other sites
from calling the Worker from a browser. The token guards every request either way.

Update the Worker before releasing an app that uses sync protocol 3. Password rotation stages
encrypted notes in R2 before it commits the new password. Keep a protocol 3 Worker in place
after the first rotation so it can read any committed notes still waiting to be copied into
their regular records.

See the [Worker guide](worker/README.md) for the post-deploy R2 scrub and recovery from a v0.3.0
lock conflict.

### Device-only drafts

Raynotes uses Android Keystore-backed storage for the key to local recovery drafts.
On HTTPS or localhost, the web app keeps the key in the browser for that origin. Scripts with
access to that origin or the full browser profile can access the key. Recover these drafts in
Note Lock before exporting or making a scheduled backup.

## Reference

- `docs/reference/ios27-notes-inventory.md`: the iOS 27 Notes screens, features and visual
  details, taken from screen recordings.
- `docs/reference/notekit/README.md`: notes from NoteKit, an Android app with the same goal,
  built in Flutter.
