# Clue Map

A native macOS workspace for collecting evidence, connecting ideas and writing the story behind them. Arrange rich Cards, shapes and text on a freeform canvas, then read and edit selected Cards in Notes without creating separate copies.

Built with SwiftUI and AppKit. Workspace data and managed media copies stay local; no account is required.

Source: [haytham-xu/clue_map](https://github.com/haytham-xu/clue_map). Licensed under [MIT](LICENSE).

## Core features

| Capability | What you can do |
| --- | --- |
| **A freeform relationship canvas** | Arrange Cards, shapes and standalone text without a rigid tree. Pan, zoom, connect ideas, and keep your chosen positions. |
| **Find Cards across your workspace** | **Search all Boards** sits above Canvas/Notes in the sidebar. Compact **Search Board** sits just before Import in the canvas toolbar. Both match Card titles, Content and Details, including Cards not shown in Notes. Results show the owning Board; click a result to select and focus that Card. |
| **Rich, readable Cards** | Combine ordered Text, Markdown, named links, images and native inline video. Title, Content and collapsible Details are optional; empty sections stay hidden. Set alignment and optional height for each Content or Details block; text remains complete as it grows. |
| **Details on demand** | Expand Details per Card. The Canvas toolbar switch enables or hides Details sections; when enabled, each Card keeps its own saved expanded/collapsed state. |
| **Canvas and Notes, one source of truth** | Check **Show in Notes** to include a Card in a searchable current-Folder or All Notes list. Edit with a live document preview, then use **Show in Canvas** to return to its location. |
| **Connections you control** | Use Free boundary endpoints or Anchored midpoint ports, obstacle-aware routing, editable route guides, stroke styles and optional endpoint markers. Connections never rearrange your content. |
| **Visual organization** | Use filled or hollow shapes, adjustable rounded corners, typography, local text colors, layer ordering, marquee selection, groups and multi-element resizing. Convert a filled rounded rectangle into a Card while retaining its text, connections, group and layer placement. |
| **Sources beside the reasoning** | Keep Board and Card References separate from visible content. Choose compact links or cached metadata previews; refresh keeps the last successful preview if a fetch fails. |
| **Native editing and local storage** | Double-click Cards for an autosaving edit/preview popup; edit filled shapes and Text directly on the canvas. Use temporary or pinned properties, Undo/Redo, versioned workspace storage and managed media copies. |

Clue Map is a local visual research and note-taking tool, not an automatic tree-layout mind mapper. Cloud sync, real-time collaboration, general-purpose export and third-party canvas imports are not currently provided. AI-generated boards can be imported using [Clue Map Exchange v1](#ai-board-import--copy-ready-specification). Link-preview fetching and opening external links use the network; local editing does not require it.

## See it in use

These are actual native app captures, not mockups. The research, workflow and notebook images use the included, editable [example workspace](examples/showcase/workspace.json); interaction captures use isolated synthetic workspaces. All sample writing is fictional and original. The examples require no remote media or preview fetches.

### Research studio: collect and connect

Bring a question, observations, named source links and an image into one board. A hollow Frame visually marks related material, standalone text adds context, and Details keeps supporting material out of the way.

![Research studio with Markdown, text, source links, a managed image, a hollow Frame and connected Cards](docs/images/research-canvas.png)

### Visual workflow: shape the relationships

Use filled rounded rectangles, per-element typography and color, and Anchored connections with chosen ports. The arrows below are decorative endpoint markers; connections remain unlabeled.

![Visual workflow with six styled shapes, a standalone heading and anchored connections with arrow markers](docs/images/visual-workflow.png)

### Field notebook: turn a map into a readable explanation

Notes offers a searchable list, inline editing and a pane-width reading preview of Markdown, links and Details. Only explicitly opted-in Cards appear here; they retain their owning Board and canvas geometry.

![Field notebook showing the note list, native editor and live document preview including Details](docs/images/notes-workspace.png)

### Card editing: write and preview together

Double-click a Card for editing on the left and a live Card preview on the right. Changes autosave, including when you close the popup. Geometry stays in the canvas properties panel.

The Card editor remains visible when you switch to another app. Clicking elsewhere in its owning main window saves and closes it; media pickers and auxiliary windows do not dismiss it.

**Settings** opens a full page inside the main window (also available with Command-comma); Back, Canvas/Notes, or selecting a Board returns to the workspace. Its **Dev Settings** section contains development-only editor controls, intended to be hidden in the product version. Filled Frame defaults start at 140 × 64; their dimensions and editor window width/height can be adjusted there. Window dimensions independently accept absolute points or percentages of the main window content area, with a minimum of 720 × 500 points. These preferences are local to the app, not stored in Boards.

Removing the last visible Content from a titled Card in Canvas restores its natural header height, rather than stretching the title to the old body height. Width-only dragging preserves automatic height, and Notes edits continue to preserve canvas geometry.

Expanded Details float above canvas Cards and shapes independently of their owning Card's layer. Expanding, collapsing or interacting with Details never raises the Card itself. When expanded Details overlap, the most recently expanded panel appears on top; Details remain excluded from connection routing obstacles.

![Autosaving Card popup with Markdown editing on the left and a live Card preview on the right](docs/images/card-editor.png)

### Ghosts: add connected Cards in place

Hover a Card to reveal same-size **+ New Card** ghosts on each side. Click one to create a connected sibling without moving existing elements. The new Card opens for editing, and additional ghost positions remain available around the original Card.

![Four directional ghosts appear around a hovered Card](docs/images/card-ghost-directions.png)

![A newly created Card stays connected while more sibling ghost positions remain available](docs/images/card-ghost-siblings.png)

## Try the examples safely

The [sample profile](examples/showcase/) contains three Boards, nine Cards, nine shape/text elements, ten connections and one managed image:

| Board / Folder | Demonstrates |
| --- | --- |
| Research studio | Mixed content, Free connections, a hollow Frame, source References and two Cards opted into Notes |
| Visual workflow | Filled shapes, custom fonts/colors, Anchored ports and arrow markers |
| Field notebook | Three opted-in Notes, Markdown reading, links and supporting Details |

After [building the app](#build), copy the sample into a fresh profile and launch the executable with that directory. Quit any other running Clue Map instance first. Do not copy it over your normal Application Support folder.

```bash
PROFILE="$(mktemp -d "${TMPDIR:-/tmp/}clue-map-example.XXXXXX")"
cp -R examples/showcase/. "$PROFILE/"
"dist/Clue Map.app/Contents/MacOS/ClueMap" --data-dir "$PROFILE"
```

Edits affect only that temporary copy. This is a ready-to-open workspace profile, not an in-app import format. The samples are not installed into existing user workspaces.

## AI board import — copy-ready specification

Ask an AI to research a topic, then turn its answer into **editable native Cards, shapes, Text and connections**, rather than a screenshot. Clue Map Exchange v1 is a public input contract, separate from the internal workspace schema. It is not JSON Canvas; `.canvas` interoperability is not implemented in this version.

### Paste content or choose a file

1. Open the destination Board in **Canvas**.
2. Click **Import AI Board** (the down-arrow import icon), or choose **Board > Import AI Board…**.
3. Paste/type the JSON into the input area, use **Paste Clipboard**, or choose a UTF-8 `.json` / text file with **Choose JSON File…**. Files load into the same editable input area for inspection.
4. Click **Import into Board**. Validation errors leave the input open and import nothing.

Both entry points use the same parser. A single `json` code fence is accepted, but surrounding prose is not. Regular Command-V retains its existing text/media-paste behavior; structured imports use the dedicated entry point.

**Placement:** imported `x` and `y` values are reserved hints and ignored. Clue Map measures native content, lays out the new batch in input order with up to three columns, and places it to the right of all existing Card/shape bounds, including the horizontal extent of expanded Details. It never relocates existing elements. Imported Cards have natural content height; optional height is a minimum, not a crop. Shape/Text height grows to fit its text. The viewport reveals the first imported item, and the batch is selected for adjustment. One Undo/Redo removes/restores the batch, connections and appended Board References together.

The destination Board is captured when the dialog opens. If it is no longer active, the import is rejected rather than sent elsewhere. The existing Board name is preserved: imported `board.title` and `board.references` are appended to Board References. Source node IDs are local to the JSON; fresh internal IDs are generated on every import, so the same document can be imported repeatedly.

### Give this block to your AI

Copy the **entire block below** into the AI conversation along with your research request. It is self-contained; the AI does not need access to this repository.

```text
Generate a Clue Map Exchange v1 JSON document for my research request.
Return exactly one JSON object. Do not include surrounding explanation.
Use the language requested for my research; do not translate source titles unnecessarily.

RESEARCH QUALITY
- Distinguish verified facts, interpretations, hypotheses and open questions.
- Do not invent citations, quotations, authors, dates or URLs.
- Put real source URLs and provenance in Card references and/or named link blocks.
- If you cannot verify a claim or access sources, say so explicitly.
- Use concise Card titles and readable, focused content. Put supporting material in details.

DOCUMENT
{
  "format": "clue-map",
  "version": 1,
  "board": { "title": "Research topic", "references": "Scope and source limitations" },
  "nodes": [ ... ],
  "edges": [ ... ]
}
format, version and nodes are required. board and edges are optional.
board accepts only optional title and references strings.

NODES
Each node has a unique nonempty string id (at most 100 characters).
Use simple IDs such as question, finding-1, source-1; do not generate UUIDs.
Choose exactly one of these node types:

1. Card:
{
  "id": "finding-1",
  "type": "card",
  "title": "A concise finding",
  "content": [
    { "type": "markdown", "text": "**Finding:** explain it, with appropriate uncertainty." },
    { "type": "link", "text": "Actual source title", "url": "https://example.com/source#section" }
  ],
  "details": [
    { "type": "text", "text": "Supporting context and limitations." }
  ],
  "references": "Source attribution and verification status.",
  "showInNotes": true
}
Only id and type are always required, but a Card must have a nonblank title,
at least one content block, or at least one details block.
title, content, details, references and showInNotes are optional.
showInNotes defaults to false. Only explicitly opted-in Cards appear in Notes.
Content and Details are ordered arrays of blocks:
- {"type":"text","text":"Literal text; Markdown characters are not formatted."}
- {"type":"markdown","text":"## Heading\n\n- An item\n- Another item"}
- {"type":"link","text":"Display name","url":"https://example.com/page#section"}
Block text must be nonblank. A link needs a real http/https URL with no
embedded credentials or whitespace. Only link blocks may have url.
The example.com URL above illustrates syntax; do not cite it as research evidence.

2. Filled shape:
{"id":"next-step","type":"shape","shape":"roundedRectangle","text":"Validate the finding"}
shape is optional and defaults to roundedRectangle.
Other supported shapes: rectangle, ellipse, diamond.
text is optional and may be empty. Shapes have no separate title or Notes status.

3. Standalone Text:
{"id":"context","type":"text","text":"A short annotation"}
text is required and nonblank. It is literal text, not Markdown.

OPTIONAL GEOMETRY
All node types may include width (120..800) and height (44..1600).
Omit them unless needed. Content can grow taller than a requested height.
Optional x and y must be finite numbers between -10000000 and 10000000,
but Clue Map ignores them on import and places the batch in empty space.
Do not spend effort calculating coordinates. Node array order controls reading order.

CONNECTIONS
{"from":"question","to":"finding-1"}
Default type is free: floating endpoints, with obstacle-aware routing.
To choose fixed sides:
{"from":"finding-1","to":"next-step","type":"anchored","fromSide":"right","toSide":"left"}
Sides: top, right, bottom, left. Only anchored edges accept sides.
Omitted anchored sides default to right for fromSide and left for toSide.
from and to must reference different node IDs in this document.
An edge may have an optional unique nonblank id (at most 100 characters).
Edges are unlabeled and do not imply hierarchy or semantic direction.
Explain relationship meaning in the Cards, not a label field.

LIMITS AND SAFETY
- 1..100 nodes, 0..300 edges, at most 100 blocks per Content/Details section.
- At most 20000 characters per string, and 200000 characters across node
  titles, text, references, block text and link URLs combined.
- The entire UTF-8 input must be no more than 2000000 bytes.
- Omit unused optional fields; do not use null.
- Do not add fields beyond those described here.
- No images, video, local file paths, asset IDs, HTML embeds, scripts,
  groups, styles, edge labels or external-node references in v1.
- Import does not download assets or fetch link previews.
- The document only adds a new batch; it cannot update or delete existing data.
```

### Machine-readable schema and working example

- [JSON Schema, Draft 2020-12](docs/clue-map-exchange-v1.schema.json) defines the structural contract. The app additionally checks graph ID uniqueness, endpoint existence, URL validity and aggregate limits.
- [Complete example input](examples/ai-research.clue-map.json) is ready to copy or select in the import dialog. It creates three Cards, a filled shape, standalone Text and four connections; its writing is explicitly illustrative rather than fabricated research.
- Unknown fields, unsupported versions/types, bad links, duplicate IDs, self-links and dangling connections reject the **whole batch**, with an error. There is no partial-success fallback.
- Import never reads local paths supplied by the JSON, executes embedded code or fetches URLs. Named links retain their original fragments and open only when clicked.
- Existing user-authored text is not translated. Exchange content may use any language.

## Workspace

Switch between the centered, side-by-side **Canvas** and **Notes** buttons below Clue Map in the left sidebar, or with Command-1 / Command-2. The collapsed sidebar keeps both mode icons in one row. Both pages use the same cards.

- Create and switch between separate boards. Clicking a board selects it. Its trailing ellipsis offers Rename and References. Rename opens an inline field; Return or clicking outside saves, and Escape cancels.
- Cards display only populated title, content and details sections. Content and details support ordered text, Markdown, links, images and videos. Markdown renders headings, emphasis, links, lists, quotes, fenced code and separators; Text preserves literal content.
- Adding media creates a compact card without a title or details. Single-click selects Canvas elements. Double-click a Card for an autosaving popup with editing on the left and a live Card preview on the right, without Done or Cancel. Card Layout lives only in the right properties panel. Double-click filled Frames and standalone Text to edit their text directly on the Canvas. Right-click always opens the actions menu, including Open properties, layer and group commands. Settings no longer offers click-trigger preferences; old stored values do not change these interactions. Pending imports finish even if an editor closes. Notes retains its inline editing and document preview.
- Select a Card and use **Command-C / Command-V** to duplicate its full content, styles, References, Notes status, disclosure and width/height policies. Selection copies also retain relative geometry, shapes, groups, layer order and internal connections, with fresh identities. Native text selections keep ordinary text copy/paste. A paste is one Undo action.
- Double-click empty Canvas space to create a resource at that location. **Settings > Canvas > Double-click empty space creates** chooses Card, Text or a shape; the default is Card. Dragging, Shift-clicking and clicking existing elements keep their normal behavior.
- **Settings > Language** switches the interface and native app menus live between English (default) and Chinese. Saved Board names, Card content, References and Frame text stay as authored; switching languages keeps active drafts and native text selection.
- **Settings > Card defaults** sets the width and optional manual height for new Cards and Notes. Editing default width opts out of automatic growth; enable **Automatically grow width** to retain adaptive sizing. **Automatic height** keeps the full Content visible. Existing and copied Cards retain their geometry, and standalone media imports keep their compact sizing.
- Text and shape body text offer **Horizontal** (Left / Center / Right) and **Vertical** (Top / Center / Bottom) position controls. Alignment updates canvas rendering and inline editing live and persists with the document; it does not change connection bounds or Frame name placement.
- Newly created Cards, Text and shapes appear above existing Canvas elements. Previous elements keep their relative order, and Undo restores the prior layer placement.
- **Title font** starts collapsed in Card editors. Expand it to adjust typography; opening the controls does not change inherited styles.
- Drag Cards near another Card's left/center/right or top/center/bottom alignment to snap into place. A dashed guide appears while aligned and disappears on release. Groups and multi-selection move by one common delta. The six-point screen threshold stays consistent across zoom; hold Option to move without snapping. Expanded Details do not participate in alignment.
- Images do not open on click and have no filename/caption row. Links show their display name only. Video plays inline with native controls; local MP4/MOV and other native-supported codecs are accepted, without autoplay.
- Drag any card’s bottom-right grip to resize directly. Selected cards also expose right-edge and bottom-edge handles. Escape restores the starting size and automatic-width policy; Undo reverses one resize gesture. Single media scales to fit. Text and Markdown Content remain complete, with height growing as needed and no internal Content scrollbar. Headers keep a stable minimum height, and extra manual height stays before the Details row so it remains at the bottom.
- Card Layout in the right Canvas inspector edits Width, Height, X and Y; Notes keeps its left Layout rail. Clearing Height returns to natural height. New cards automatically grow wider for longer Content, up to a readable column width. Dragging or entering Width keeps that manual width; tiny positive widths remain supported. Only explicitly edited geometry fields are saved.
- Drag headers, or the top edge of an untitled card, to arrange clues. Pan and zoom in an unbounded canvas.
- Collapse the left sidebar to a persistent icon rail. Board icons keep their names in tooltips.
- All Canvas inspectors use the same 360-point width, so switching between Cards, Shapes, Text, connections and References keeps the same canvas area and camera center. The right panel disappears completely when closed.

Drag a rectangle over empty canvas space to select multiple elements; drag any selected member to move them together. Multi-selection uses one shared outline, without separate outlines around each selected element. The selection has one bottom-right grip that resizes all selected Cards and Frames together, adjusting positions and dimensions from their captured starting bounds. One Undo reverses the entire resize; Escape restores the original geometry and automatic-width policy. Shift adds or removes selection. Right click offers **Group** and **Ungroup**. Grouped elements move together and each movement is one Undo action.

Hover a card to reveal its four connection dots and connected ghosts matching its rendered base shell above, below, left and right. Occupied directions offer further sibling slots around the original parent, skipping existing Cards, shapes and expanded Details. Creating a linked Card preserves the camera and properties panel visibility. Clicking opens a new Card popup with the exact preview dimensions, excluding expanded Details. Existing Content and Details sections each start with one empty block matching the parent's first block type. The parent title is a gray hint that disappears on first Title focus and is never saved as the child title. No parent text, URLs or media are copied. Empty media blocks provide Choose controls that fill their existing slot. Undo removes the created card and Free connection together.

## References and frames

Click outside the current canvas element or selection to finish the operation, save edits and clear focus. Properties opened from a context menu close after saving. The top-right properties icon instead pins a persistent 360-point panel: it follows selection and remains open after background clicks until the icon is clicked again. Closing a Card popup or clicking outside it saves; its media picker does not dismiss it. Empty clicks inside hollow Frames or multi-selection gaps keep selection; another Card's native controls also finish the previous focus. Shift marquee, connection controls and resize grips keep their normal behavior.

Every card has a permanent **References** text area after Details in its editor. It is separate from visible content and is omitted from both canvas cards and Notes previews. **References** in the Canvas toolbar opens a collapsible right inspector with the board's own references followed by every card's references; both levels can be edited there. Card references follow the card when it moves to another Folder.

Four direct centered icon buttons create a Filled Rounded Rectangle, hollow Rounded Rectangle, Ellipse and Text. Text remains at the right end of that row. Factory defaults for the filled preset are 140 × 64, corner radius 10, white fill at 100% opacity and a solid, fully opaque 1.5-point graphite border. Settings > Filled rounded rectangle defaults configures radius, fill, colors, border width/pattern and opacities; its dimensions are development-only controls in Dev Settings. User-configured preferences and existing elements are not overwritten by factory-default changes. Rectangle and Diamond remain supported in saved boards and the Shape inspector, without direct toolbar buttons. The board name stays on the left. The right toolbar has separate Add Image or Video, Add Card, References and properties buttons. Filled Frames have no visible Frame name or name controls; legacy names are retained in storage. Hollow Frame names support six positions and Inside/Outside placement. The Shape inspector edits shape, size, position, center text, fill, border width, pattern, colors and opacity live. Hollow interiors pass clicks through; filled shapes cover elements according to their layer. Right click offers Bring to Front, Send to Back, Bring Forward and Send Backward. Selection never silently changes a layer. Frames can connect to cards and other frames; Free endpoints touch visible outlines and Anchored ports remain user chosen.

Rounded rectangles expose **Corner radius** in the right inspector, updating the visible outline, hit testing and Free endpoints live. A radius of zero gives square corners; larger radii are limited by the shape's size when rendered. Settings also configures the filled preset's default radius. Hover any filled Frame to reveal directional ghosts. Clicking one creates an empty Frame with the parent's size and visual style plus a Free connection, and can be undone/redone together. An occupied left/right slot offers siblings above and below it; occupied top/bottom slots offer siblings on the left and right. Further additions keep the original parent and skip existing Card/Frame bounds instead of overlapping or moving them. New ghosts remain available immediately after creation, including while crossing the newly created sibling. Frame ghost creation retains the inspector's open/closed state, camera and zoom, so the whiteboard does not shift. Names and center text are not copied. Covered ghost clicks, drags and stale Board callbacks cannot create elements.

Inline text editing uses a transparent native editor without a separate field border, preserving the underlying shape's fill, outline and rounded corners.

Standalone Text has its own Text inspector: text content, font family/size/weight, layout, arrangement and deletion. It has no Frame name, name placement, Shape, Fill or Border controls, and Shapes cannot be converted to Text through their picker. Existing text content, geometry and connections remain compatible with saved documents; legacy Frame-only metadata is retained in storage but not displayed for Text. Text and Shapes belong to their board and do not appear as Notes.

## Notes

Notes lists only cards checked **Show in Notes** in their editor, with current Folder and **All Notes** scopes. Ordinary new cards, media cards and ghost cards are unchecked; **New Note** creates a checked card. Removing the check keeps the canvas card and its content. Existing cards without a saved check remain ordinary cards. Each whiteboard is also a Folder. Select a note to edit its full text, Markdown, links, images and videos on the left, with a live reading preview on the right. The preview renders the complete title, content and Details as a document, with readable fonts, natural wrapping and vertical scrolling. It has no card outline, fixed card size or zoom controls. Card dimensions and whiteboard disclosure do not constrain either Notes pane. Changes save automatically. Title and body snippets help identify untitled cards without changing their saved titles. Sort by existing Board order or title; sorting leaves the canvas untouched. The Canvas Card popup has its own live Card preview with Fit/100% controls; Notes uses an unscaled document preview instead.

Choose **Folder** at the top of either editor to move a card to another whiteboard. Both Notes and the Canvas Card popup autosave the move. The app follows the same card to its destination, retaining content, media, size and position. Moving a card detaches its connections on the source whiteboard. Undo returns the card and restores those connections; Redo moves it again. Pending imports follow the card. A destination with a conflicting card identity is unavailable. Folders are the existing whiteboards, with no separate copies or hierarchy.

**New Note** creates a card in the current Board. In All Notes, it follows the selected note's Board, or the current Board if none is selected. **Show in Canvas** selects the owning Board and focuses the same card. Ordinary mode switching preserves the whiteboard camera. Deleting a note removes its card and connections; Undo restores them. Pending media imports keep their original destination through navigation and quit.

## Link previews

Each link block offers **Link** and **Preview** in the card editor. Link keeps the display name and opens the default browser. Preview shows the page title, up to three lines of its description, its source and an available small cover image. Clicking a preview opens the original link in the browser, including a saved heading fragment. Both Content and Details support previews.

Preview loads asynchronously when selected and is cached locally. Reopening the board reuses the saved preview; **Refresh** in the editor fetches it again. Missing descriptions or images are omitted. Failed loads keep the ordinary clickable link; failed refreshes retain the saved preview. Page-provided metadata is used, so login-protected pages and sites without suitable metadata may have limited previews. Existing links remain in Link mode until changed.

## Connections

Connections are undirected and unlabeled.

- **Free** follows card edges and stays straight when the path is clear. Obstructions produce broad, smooth curved detours. Start from a source dot and drop on the destination card.
- **Anchored** uses Top, Right, Bottom or Left midpoint anchors. Connect dot to dot. Both sides are editable in the inspector; routing keeps the choices while cards move.

Releasing without a valid destination cancels the gesture and immediately removes the temporary line.

New connections start as Free. Right-click a line and choose **Open properties**, or select it with the properties panel pinned, to change it to Anchored. Edit type, sides, straight/curve/polyline shape, width, color, opacity and solid/dashed/long-dash/dotted strokes. Changes appear immediately and save automatically. A slider gesture forms one undo step; color changes are coalesced.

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

The script always replaces `dist/Clue Map.app` and ad hoc signs an app for the current architecture. CLUE_MAP_BUILD_BUFFER controls intermediate icon resources; CLUE_MAP_TEST_ROOT controls test assets.

Opt-in native integration tests require isolated directories:

    "dist/Clue Map.app/Contents/MacOS/ClueMap" --smoke-test --data-dir ./test-data --report-dir ./test-report

Use fresh temporary profiles. --demo seeds only empty profiles. --data-dir or CLUE_MAP_DATA_DIR overrides the normal system Application Support location.

For the AI import flow, add `--smoke-test-exchange --exchange-file examples/ai-research.clue-map.json`
and either `--exchange-manual-picker` (select that file in the native chooser) or
`--exchange-skip-picker` (exercise chooser cancellation and clipboard import instead).
The JSON report records `nativeFileSelection: false` when selection was skipped; a passing
clipboard check does not claim that manual file selection was verified.

### Regenerate the examples and screenshots

The opt-in fixture generator refuses an existing output directory. Set `SHOWCASE` to a new directory outside the repository, such as a path in your session's artifact folder:

```bash
CLUE_MAP_SHOWCASE_OUTPUT="$SHOWCASE" swift test --no-parallel --filter ReadmeShowcaseTests
"dist/Clue Map.app/Contents/MacOS/ClueMap" \
  --smoke-test --smoke-test-showcase \
  --data-dir "$SHOWCASE/workspace" \
  --report-dir "$SHOWCASE/screenshots"
```

The first command creates the three Boards and their managed image. The second runs the actual app against that isolated profile, captures the four views and exits. Review the PNGs before copying the workspace into `examples/showcase/` and the images into `docs/images/`. Do not copy smoke reports, logs or caches into the sample. The normal test suite also validates the checked-in sample's relationships and managed assets.

## Data and architecture

ClueMapCore owns models, storage, images and routing. ClueMap owns native UI, camera, input, live editing and board-specific undo. Decode, route search and writes stay off the main actor; paint-only edits reuse geometry.

Schema 19 reads versions 1–18 and adds per-block horizontal/vertical alignment and optional height, defaulting existing content to left/top with automatic height. Schema 18 added persistent UTF-16 local text-color ranges to filled Frames, and schema 17 added font colors and selected-text ranges. Existing documents retain their prior appearance when optional fields are absent. Per-Frame corner radius retains its previous 18-point fallback. Existing documents retain their section-specific typography, original default fonts and Frame name position/placement, Note opt-in, Markdown, shape fills/text, layer order, groups, References and workspace mode. Notes references the existing Card identities and content; no separate note copies are created. Link modes, card sizing, Free guides, video blocks and relationships are preserved. Preview snapshots and small managed covers remain separate from workspace edits. Migration remains in memory until save. Corrupt, unsupported and externally changed files are preserved.

Card Content/Details blocks can switch type without losing their source, URL or managed asset. Native block editors grow to the configurable maximum height before scrolling. Title and block font controls start collapsed, with toggles at the right of their header rows. Card sections show their headings and insertion controls without redundant instructional captions. Linked Card ghosts match the parent’s actual base shell dimensions; repeat clicks cannot activate a consumed ghost before the new Card reaches the canvas. Dragging resize handles snaps active edges to nearby Card/Shape alignment guides; hold Option to bypass snapping.
