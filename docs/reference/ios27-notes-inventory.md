# iOS 27 Notes - observed inventory

Source: frames from three YouTube walkthroughs. Observed on screen, not from Apple docs.
The video frames stay outside this repository (about 230 MB).

## Screens

1. **Folders list** (root): large title "Folders", top-right "new folder" icon and "Edit".
   Sections: Quick Notes, Shared, then account group "iCloud" (collapsible chevron) with
   All iCloud, Notes, user folders, Recently Deleted; then "Tags" with tag chips (All Tags, #tag...).
   Rows: yellow folder glyph, title, count, chevron, inset grouped cards. Bottom: floating glass
   search field (mic icon) + compose button.
2. **Note list** (inside a folder): back chevron, centered "Notes / 1,730 Notes" title-with-subtitle
   when scrolled, large title when at top, "..." menu. Grouped by Pinned, Today, Yesterday,
   Previous 7 Days, Previous 30 Days, months. Row = bold title, then "time  first line" in grey,
   then folder name (in All iCloud) and a thumbnail at right for attachments. Floating bottom
   search + compose.
3. **Search**: tapping the bottom field shows "Suggested": Shared Notes, Locked Notes, Notes with
   Checklists, Tags, Drawings, Scanned Documents, Attachments. Results: "Top Hits" then "Notes"
   with highlighted thumbnails.
4. **Note editor**: top bar = back, undo, share, "...", and a yellow circular checkmark (Done) while
   editing. Date line centered above title ("8 June 2026 at 18:51"). Title style big bold.
   Bottom (not editing) = floating glass pill with checklist, attach (paperclip), markup (pen-in-
   circle), Writing Tools/AI icon; compose button at right.
5. **Keyboard accessory bar** (editing): Aa (format), checklist, table, paperclip, markup, AI,
   then overflow. Scrolls horizontally.
6. **Format sheet** (Aa): "Format" header with close X; styles Title / Heading (yellow pill when
   active) / Subheading / Body / Monostyled; B I U S, highlighter pen, colour dot; bulleted,
   dashed, numbered lists, indent/outdent, block quote.
7. **Selection**: edit menu pill (Cut, Copy, Paste, Delete in red, AI icon, >). Long-press opens a
   glass context menu: Cut/Copy/Paste icons row, Delete, Writing Tools, AutoFill >, Insert Divider
   Line, Attach File, Copy as Markdown, Format >, Add to Playground, Translate, Look Up, Share.
   Selection handles and highlight use the yellow accent.
8. **Inline format bar** when text is selected: B (yellow when active), I, U, S, highlighter, link, list.
9. **Attach menu** (paperclip): Scan Text, Scan Documents, Take Photo or Video, Choose Photo or Video,
   Image Playground, Record Audio, Attach File.
10. **Add Link sheet**: X / "Add Link" / yellow check. "Link To" field (URL or note title, shows
    a yellow note chip), "Link to Section" row (None >), Name + "Use Section Title" toggle.
    "Link to Section" pushes a list of the note's headings with a checkmark.
11. **Note link typing**: `>>` then text pops a menu: "Create note '...'" plus matching notes with
    dates. Inserted link renders as yellow underlined text with a note glyph; section links show an
    arrow glyph ("-> Club Success Plan").
12. **Audio recording**: sheet with title "New Recording", date, red waveform with yellow playhead,
    timer "00:06,24", skip -15/+15, play, red pause/stop. Done -> inline card in note
    ("New Recording · Audio · 6s · Play") with transcript; detail has Summary row and transcript.
13. **Share sheet**: note preview header with "Collaborate" / "Send Copy" switch, contacts row,
    app row (AirDrop, Messages, Mail, WhatsApp), actions row (Copy, Export as Markdown, ...).
14. **Widgets**: Notes folder widget (yellow header bar, note rows with time + preview), sizes incl.
    extra large; long-press menu Edit Widget / Edit Home Screen / Remove Widget.
15. **Dark mode**: pure black background, cards #1C1C1E-like, same yellow accent; lined paper
    background option visible in one note.

## Features seen (build checklist)

- Folders, nested folders, smart folders, Quick Notes, Shared, Recently Deleted, tags (#tag in text)
- Pin notes; date grouping; note count; gallery view (iOS 26 video)
- Rich text: title/heading/subheading/body/monostyled, B/I/U/S, highlight colours, 3 list types,
  indent, block quote, checklists (circle checkboxes), tables, divider lines (iOS 27)
- Collapsible sections under headings (chevron next to heading)
- Note-to-note links and section links (iOS 27), `>>` quick link
- Attachments: photos, scans, files, drawings (handwriting with Straighten / Translate), audio
  recording with transcript + summary
- Copy as Markdown, export/import Markdown (iOS 26+)
- Search with suggestions and filters; undo/redo; lock notes; collaborate/share
- Math Notes (inline evaluation, 3D graphs) - optional
- Apple-only, skip: Siri / Apple Intelligence, Writing Tools AI, Image Playground, Call recording

## Visual tokens to confirm against Apple's iOS 27 Figma kit

- Accent: Notes yellow (selection, active pill, check button, links)
- Background: systemGroupedBackground in lists, white editor; dark: black + elevated greys
- Large title ~34pt bold; note title ~28pt bold; body 17pt; row secondary 15pt grey
- Editor rhythm, measured from the light-mode frames (393 pt wide iPhone, about 1 pt of error):
  baselines are 26.2 pt apart in body text and 24.2 pt in bulleted lists, 37.5 pt in a two-line
  title and 32.2 pt from a heading to its first body line. Text starts 20 pt from the edge, list
  text 36 pt further in per level, bullets are centred 18.7 pt in. A divider takes about 52 pt.
  A new note has no placeholder, only a title-high caret (36 pt). No frame shows a checklist.
- Floating glass bars: capsule, blur + light border, compose button as separate glass circle
- Icons: SF Symbols (use a close open-source match, e.g. Lucide/Phosphor, or redraw)
