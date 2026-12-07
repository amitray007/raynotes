# NoteKit (com.inotesapp.inotes) - hands-on notes, 2026-12-07

Version 2.3.0 (code 1095), min SDK 24, target 36. Ran on Google's Android 11 emulator
(x86_64 with ARM translation) on a boat box; redroid 12/14/15/16 failed (no ARM translator or
translator crash). APK came from APKPure via apkeep; box had no secrets and was deleted after.

## Stack (strings in libapp.so)
Flutter. appflowy (editor), objectbox + hive + isar (local storage), google_sign_in + googleapis
drive/v3 (sync and backup to Google Drive), record + just_audio (voice notes), local_auth
(app/note lock), cunning_document_scanner, markdown, liquid_glass, google_mobile_ads (AdMob),
purchases_flutter (RevenueCat subscriptions).

## What it gets right (Android, no iPhone)
- Large titles, inset grouped cards, yellow accent, Inter-like font, SF-style line icons
- Floating bottom pill (search) + round compose button; floating back and "..." buttons
- Keyboard accessory bar above Gboard: Aa, checklist, table, attach, list
- Format strip: Title / Heading / Subheading / Body chips; B I U S, highlighter, link when selected
- Custom iOS-style selection menu (Cut, Copy, Paste, Select All, Share) and yellow handles
- iOS 26-style circular swipe actions (Share, Move, Delete)
- iOS push transitions with dimmed parallax and edge swipe-back (transitions.mp4, about 5 fps
  because the emulator renders on CPU; timing in it is not reliable)
- Scrolled note shows the current heading in the top bar

## Gaps seen
- No real glass blur: bars are solid white pills with a soft shadow
- Long-press on a note row opened the note (no context-menu preview)
- Ads consent screen at first launch (210 ad partners)

## Paywall (free tier limits)
"Unlimited Folders" and "Sync" carry the premium badge; Settings leads with "Upgrade to Premium".
Prices did not load (no Play billing on the emulator).
