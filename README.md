# Clue Map

A native macOS clue board for connecting text, Markdown, links, images, videos and shapes. Built with SwiftUI and AppKit; data and media copies stay local.

Source: [haytham-xu/clue_map](https://github.com/haytham-xu/clue_map). Licensed under [MIT](LICENSE).

## Workspace

Switch between the centered, side-by-side **Canvas** and **Notes** buttons below Clue Map in the left sidebar, or with Command-1 / Command-2. The collapsed sidebar keeps both mode icons in one row. Both pages use the same cards.

- Create and switch between separate boards. Clicking a board selects it. Its trailing ellipsis offers Rename and References. Rename opens an inline field; Return or clicking outside saves, and Escape cancels.
- Cards display only populated title, content and details sections. Content and details support ordered text, Markdown, links, images and videos. Markdown renders headings, emphasis, links, lists, quotes, fenced code and separators; Text preserves literal content.
- Adding media creates a compact card without a title or details. Clicking opens a split editor by default, with structured editing on the left and a live card preview on the right. Settings offers single click, double click or right click. Dragging never opens the editor. Clicking outside saves and closes. Only Cancel discards changes, including a staged Folder choice. Pending imports finish before saving a closing editor.
- Images do not open on click and have no filename/caption row. Links show their display name only. Video plays inline with native controls; local MP4/MOV and other native-supported codecs are accepted, without autoplay.
- Drag any card’s bottom-right grip to resize directly. Selected cards also expose right-edge and bottom-edge handles. Escape restores the starting size and automatic-width policy; Undo reverses one resize gesture. Single media scales to fit. Text and Markdown Content remain complete, with height growing as needed and no internal Content scrollbar. Headers keep a stable minimum height, and extra manual height stays before the Details row so it remains at the bottom.
- The editor's left Layout rail edits Width, Height, X and Y. Clearing Height returns to natural height. New cards automatically grow wider for longer Content, up to a readable column width. Dragging or entering Width keeps that manual width; tiny positive widths remain supported. Notes still previews the complete document at a readable size. Only explicitly edited geometry fields are saved.
- Drag headers, or the top edge of an untitled card, to arrange clues. Pan and zoom in an unbounded canvas.
- Collapse the left sidebar to a persistent icon rail. Board icons keep their names in tooltips.
- The right connection inspector disappears completely when closed. It never opens a modal sheet.

Drag a rectangle over empty canvas space to select multiple elements; drag any selected member to move them together. The selection has one bottom-right grip that resizes all selected Cards and Frames together, adjusting positions and dimensions from their captured starting bounds. One Undo reverses the entire resize; Escape restores the original geometry and automatic-width policy. Shift adds or removes selection. Right click offers **Group** and **Ungroup**. Grouped elements move together and each movement is one Undo action.

Hover a card to reveal its four connection dots and a compact connected ghost. Clicking opens a new card editor with natural dimensions. Existing Content and Details sections each start with one empty block matching the parent's first block type. The parent title is a gray hint that disappears on first Title focus and is never saved as the child title. No parent text, URLs or media are copied. Empty media blocks provide Choose controls that fill their existing slot. Undo removes the created card and Free connection together. In right-click editing mode, hold Option while right-clicking for card actions.

## References and frames

Click outside the current canvas element or selection to finish the operation, save edits and clear focus. Frame/connection inspectors and floating Card editors close after saving. Empty clicks inside hollow Frames or multi-selection gaps keep selection; another Card's native controls also finish the previous focus. Shift marquee, connection controls and resize grips keep their normal behavior.

Every card has a permanent **References** text area after Details in its editor. It is separate from visible content and is omitted from both canvas cards and Notes previews. **References** in the Canvas toolbar opens a collapsible right inspector with the board's own references followed by every card's references; both levels can be edited there. Card references follow the card when it moves to another Folder.

Five direct centered icon buttons create Rectangle, Rounded Rectangle, Ellipse, Diamond and Text. The board name stays on the left. The right toolbar has separate Add Image or Video, Add Card, References and inspector buttons. Clicking a Frame opens its right inspector. New Frame names start empty; six name positions (top/bottom, left/center/right) and Inside/Outside placement update live. Existing saved names keep their text and default to top-left outside placement. The inspector edits shape, size, position, center text, fill, border width, pattern, colors and opacity live. Hollow interiors pass clicks through; filled shapes cover elements according to their layer. Right click offers Bring to Front, Send to Back, Bring Forward and Send Backward. Selection never silently changes a layer. Frames can connect to cards and other frames; Free endpoints touch visible ellipse/diamond outlines and Anchored ports remain user chosen. Standalone Text follows the same single/double/right-click setting and edits directly on the canvas. Clicking outside or Command-Return saves; Escape cancels, with local text Undo. Frames belong to their board and do not appear as Notes.

## Notes

Notes lists only cards checked **Show in Notes** in their editor, with current Folder and **All Notes** scopes. Ordinary new cards, media cards and ghost cards are unchecked; **New Note** creates a checked card. Removing the check keeps the canvas card and its content. Existing cards without a saved check remain ordinary cards. Each whiteboard is also a Folder. Select a note to edit its full text, Markdown, links, images and videos on the left, with a live reading preview on the right. The preview renders the complete title, content and Details as a document, with readable fonts, natural wrapping and vertical scrolling. It has no card outline, fixed card size or zoom controls. Card dimensions and whiteboard disclosure do not constrain either Notes pane. Changes save automatically. Title and body snippets help identify untitled cards without changing their saved titles. Sort by existing Board order or title; sorting leaves the canvas untouched. Whiteboard editing keeps the card preview and its Fit/100% controls.

Choose **Folder** at the top of either editor to move a card to another whiteboard. Notes applies the move through autosave; the whiteboard panel applies it on Done or outside dismissal. The app follows the same card to its destination, retaining content, media, size and position. Moving a card detaches its connections on the source whiteboard. Undo returns the card and restores those connections; Redo moves it again. Pending imports follow the card. A destination with a conflicting card identity is unavailable. Folders are the existing whiteboards, with no separate copies or hierarchy.

**New Note** creates a card in the current Board. In All Notes, it follows the selected note's Board, or the current Board if none is selected. **Show in Canvas** selects the owning Board and focuses the same card. Ordinary mode switching preserves the whiteboard camera. Deleting a note removes its card and connections; Undo restores them. Pending media imports keep their original destination through navigation and quit.

## Link previews

Each link block offers **Link** and **Preview** in the card editor. Link keeps the display name and opens the default browser. Preview shows the page title, up to three lines of its description, its source and an available small cover image. Clicking a preview opens the original link in the browser, including a saved heading fragment. Both Content and Details support previews.

Preview loads asynchronously when selected and is cached locally. Reopening the board reuses the saved preview; **Refresh** in the editor fetches it again. Missing descriptions or images are omitted. Failed loads keep the ordinary clickable link; failed refreshes retain the saved preview. Page-provided metadata is used, so login-protected pages and sites without suitable metadata may have limited previews. Existing links remain in Link mode until changed.

## Connections

Connections are undirected and unlabeled.

- **Free** follows card edges and stays straight when the path is clear. Obstructions produce broad, smooth curved detours. Start from a source dot and drop on the destination card.
- **Anchored** uses Top, Right, Bottom or Left midpoint anchors. Connect dot to dot. Both sides are editable in the inspector; routing keeps the choices while cards move.

New connections start as Free. Select or double-click a line to open the inspector and change it to Anchored. Edit type, sides, straight/curve/polyline shape, width, color, opacity and solid/dashed/long-dash/dotted strokes. Changes appear immediately and save automatically. A slider gesture forms one undo step; color changes are coalesced.

Width uses a logarithmic slider with magnetic recommendations at 1, 1.5, 2, 3, 4 and 6. Hold Option while dragging to bypass snapping, enter an exact value, or use the 0.1 stepper. Pattern options show stroke samples. Start and end can independently use None, Arrow, Dot or Diamond markers.

Select any Anchored shape to expose controls along its path. Drag horizontal lanes vertically and vertical lanes horizontally. Near-zero segments merge on release, removing redundant controls while preserving the chosen endpoint sides. Reset route is always available directly below the source/target names. Select a Free line and drag its control points to choose a shorter or preferred route. Safe curve adjustments appear during the drag; changing sides around an obstacle uses a coalesced background route. The last safe curve remains visible until the new route is ready. Free guides and Anchored guides are stored independently.

Old connections without saved anchors become Free. There is no binding queue or locked endpoint state. Switching to Anchored restores saved sides or starts with Right/Left defaults, which can be edited immediately. Expanded details never contribute to anchor height.

Lines can cross. Normal non-overlapping layouts avoid card shell interiors. Details never alter route geometry and may cover a line. Overlapping shells can make routing impossible; the app preserves positions and keeps content above lines.

## Colors and fonts

Connection colors and Frame fill/border colors offer twelve common swatches. **Advanced color** expands the native color picker for a custom choice. Changes appear immediately on the canvas. Existing custom colors are preserved.

Card titles, individual Text/Markdown/Link blocks, Board/Card References, Frame names and center text, and standalone Text have independent font family, size and weight settings. Card editor font controls expand beside their section; Frame and References settings are in the right inspector. Choose an installed Mac font or System, enter a precise size or use the stepper, and Reset to restore that section's defaults. Canvas and Notes previews use the same formatting. Markdown keeps its heading hierarchy and code formatting; enlarged Card text grows naturally without internal Content scrolling.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| Command-N | New card / note |
| Command-1 / Command-2 | Canvas / Notes |
| Shift-Command-N | New board |
| Command-V | Paste |
| Shift-Command-V | Paste as new card |
| Command-Z / Shift-Command-Z | Undo / redo |
| Delete | Delete selection |
| Space + drag | Pan |
| Escape | Cancel a connection, selection drag or resize |

## Build

Requires macOS 14+ and Swift 6 with a macOS SDK.

    swift build
    swift test --no-parallel
    scripts/build-app.sh
    open "dist/Clue Map.app"

The script accepts an output directory and ad hoc signs an app for the current architecture. CLUE_MAP_BUILD_BUFFER controls intermediate icon resources; CLUE_MAP_TEST_ROOT controls test assets.

Opt-in native integration tests require isolated directories:

    "dist/Clue Map.app/Contents/MacOS/ClueMap" --smoke-test --data-dir ./test-data --report-dir ./test-report

Use fresh temporary profiles. --demo seeds only empty profiles. --data-dir or CLUE_MAP_DATA_DIR overrides the normal system Application Support location.

## Data and architecture

ClueMapCore owns models, storage, images and routing. ClueMap owns native UI, camera, input, live editing and board-specific undo. Decode, route search and writes stay off the main actor; paint-only edits reuse geometry.

Schema 13 reads versions 1–12 and adds optional section-specific font settings. Existing documents retain their original default fonts and Frame name position/placement, Note opt-in, Markdown, shape fills/text, layer order, groups, References and workspace mode. Notes references the existing Card identities and content; no separate note copies are created. Link modes, card sizing, Free guides, video blocks and relationships are preserved. Preview snapshots and small managed covers remain separate from workspace edits. Migration remains in memory until save. Corrupt, unsupported and externally changed files are preserved.
