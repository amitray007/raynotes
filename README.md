# Raynotes

A notes app for Android and the web that looks and works like Apple Notes on iOS 27.
Notes sync through Cloudflare R2.

## Status

Scaffold only. The first work is the note editor and the folder and note list screens.

## Develop

Run Flutter, Dart and the Android SDK on a cloud box, not on a local Mac. Tool versions live in
`mise.toml`.

```sh
mise install
mise run check   # format check, analyze, tests
flutter run -d chrome
```

## Reference

- `docs/reference/ios27-notes-inventory.md`: the iOS 27 Notes screens, features and visual
  details, taken from screen recordings.
- `docs/reference/notekit/README.md`: notes from NoteKit, an Android app with the same goal,
  built in Flutter.
