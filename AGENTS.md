# Raynotes agent notes

Check command: `mise run check` for the app; `npm run check` in `worker/` for the sync Worker.

- Run Flutter, Dart, the Android SDK and emulators on a cloud box only. Never install or run
  them on Amit's Mac.
- The target look is Apple Notes on iOS 27. Before you change a screen, compare it with
  `docs/reference/ios27-notes-inventory.md` and `docs/reference/notekit/README.md`.
- Do not ship Apple assets: no SF Pro font, no SF Symbols files, no Apple icons. Use Inter and
  open-source icons.
- Keep sync behind one interface. Cloudflare R2 is the first backend; another backend must not
  change the editor or the screens.
- Keep the sync protocol in step on both sides: `lib/sync/` (Dart client) and `worker/src/`
  (Worker). `test/integration/` runs one against the other; CI starts a local Worker for it.
- UI code follows `.agents/skills/liquid-glass-widgets/SKILL.md` (vendored from liquid_glass_widgets
  1.25.3; update it together with the package). `.claude/skills` links to the same folder.
