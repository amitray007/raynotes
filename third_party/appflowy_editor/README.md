# AppFlowy Editor

Runtime files from [AppFlowy Editor 6.1.0](https://github.com/AppFlowy-IO/appflowy-editor/tree/cabdd2819d5796787c2a808e6f2161e21251d8fd), commit `cabdd2819d5796787c2a808e6f2161e21251d8fd`.
The [upstream license](LICENSE) offers MPL 2.0 and AGPL 3.0. The vendored package keeps the
library, runtime assets, and package manifest. The app imports the original package name.
Local analyzer options keep the upstream quote and annotation conventions and skip generated
translations.

## Raynotes patches

- `block_selection_area.dart` computes selection geometry only for selected blocks. Caret changes
  leave other mounted blocks clean. `cursor.dart` isolates the caret's blink from the block paint.
  `paragraph_block_component.dart` uses a direct index lookup for the active placeholder.
- `mobile_selection_service.dart` skips handle frames for Android typing when no handle is visible
  and coalesces handle updates that land in the same frame.
- `scroll_service_widget.dart` coalesces caret reveal callbacks and uses one timer while
  waiting for the Android keyboard. `editor_state.dart` looks up the caret block directly
  when measuring a collapsed selection.
- `editor_scroll_controller.dart`, `page_block_component.dart` and
  `scrollable_positioned_list.dart` let the note editor request a viewport-sized mount. Animated
  jumps retain the two-list transition cache.
- `resizable_image.dart` reuses the source bytes and requests a decode width based on the
  constrained display width and device pixel ratio. Resizing the image refreshes the request when
  the drag ends.
