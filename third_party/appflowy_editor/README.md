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
- `appflowy_rich_text.dart` sizes the caret of an empty block from the block's own text style.
- `EditorState.autoScrollBottomInset` holds the height that the app covers above the keyboard, so
  the caret stays above the Format panel. `AutoScroller.revealCaret` takes an optional duration.
- `editor_scroll_controller.dart`, `page_block_component.dart` and
  `scrollable_positioned_list.dart` let the note editor request a viewport-sized mount. Animated
  jumps retain the two-list transition cache.
- `resizable_image.dart` reuses the source bytes and requests a decode width based on the
  constrained display width and device pixel ratio. Resizing the image refreshes the request when
  the drag ends.
- `scrollable_positioned_list.dart` owns both list scroll controllers. A `PositionedList` disposes
  the fallback controller it creates.
- `editor_state.dart` disposes the editable and toggled-style notifiers when the editor closes.
- `document.dart` disposes deleted subtrees and replaced nodes. Type changes keep their children,
  moves keep their live nodes, and undo can recreate deleted nodes with their original IDs.
  `table_action.dart` leaves table node disposal to the document.
- `table_col.dart` removes row-height listeners when their nodes leave the column or when the
  column unmounts.
- `transaction.dart` keeps text that waits for composing in its own transaction, so an edit that is
  refused can't reach another document. `keyboard_service_widget.dart` opens no text input for an
  editor that is not editable.
- `selection_commands.dart` deletes a selection that starts or ends on a block without text, keeps
  the unselected lines nested under a removed block, and clears only the selected cells of a table.
  `delta_input_on_replace_impl.dart` puts typed text at the caret that the deletion left.
- `table_action.dart` changes a row or a column in one transaction, so one undo reverts it.
