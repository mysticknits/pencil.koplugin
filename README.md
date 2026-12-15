# pencil.koplugin

[![Latest release](https://img.shields.io/github/v/release/mysticknits/pencil.koplugin?style=for-the-badge&label=Latest%20release)](https://github.com/mysticknits/pencil.koplugin/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/mysticknits/pencil.koplugin/total?style=for-the-badge&label=Downloads)](https://github.com/mysticknits/pencil.koplugin/releases)
[![Support me on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20my%20work-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/mysticknitscodes)

## Information

This has been tested on:

- Kobo Libra Colour/Kobo Stylus 2/Epub format

**This will currently only work on Kobo devices! I will attempt to add other device support by request and at a later date**

If you change the font size or margins after writing, your annotations will be WONKY. This is something I will eventually address but for now, get your book set before you start writing.

Rotating the device is handled: annotations written in the other orientation show as a small badge, and tapping the badge opens a saved picture of what you wrote.

**Interested in helping maintain Pencil?** See [Looking for maintainers](#looking-for-maintainers).

### Requires KOReader 2026.07 "Sailing Walrus" or newer

## Features

- **Pen tip**: Draw annotations on your ebooks
- **Eraser end**: Flip your stylus over to erase strokes instantly. It also removes KOReader text highlights it touches
- **Highlighter**: Hold the stylus side button and drag to draw a highlighter stroke (or a KOReader text highlight, with the experimental option below); tap the side button to toggle pencil/eraser
- **Side button modes**: Choose what the side button does: Highlight, Note, Hand note or Select, with a color for each (see below)
- **Handwritten notes**: Attach a note written with the pen to a highlight, and read it where KOReader shows typed notes
- **Swap Eraser/Highlighter**: Swap the roles of the eraser end and the side button from the menu, if your stylus reports them the other way round
- **Undo**: Undo your last stroke or eraser action
- **Quick tool box**: Switch tool, preset, color, width and eraser size from a small panel (see below)
- **Clear strokes**: Clear annotations for the current page or the entire document
- **Annotation grouping**: Strokes are automatically grouped into logical annotations based on timing and proximity
- **Enable/disable toggle**: Turn the plugin on or off via the menu or a mapped gesture
- **Per-document storage**: Annotations are saved with each book
- **Annotation previews**: A picture of each annotation is saved, so it can be shown after rotating the device or from the Bookmarks menu. The Pencil menu shows how much space they use and can clear them for the current book
- **Input debug mode**: Log raw stylus events to help diagnose detection issues

## Instructions for Installation

[![Download pencil.koplugin.zip](https://img.shields.io/badge/Download-pencil.koplugin.zip-2ea44f?style=for-the-badge&logo=github)](https://github.com/mysticknits/pencil.koplugin/releases/latest/download/pencil.koplugin.zip)

1. Make sure you are running KOReader 2026.07 or newer. The stylus input support this plugin needs is built into KOReader from that release on, so no KOReader files need to be replaced.
2. Download [`pencil.koplugin.zip`](https://github.com/mysticknits/pencil.koplugin/releases/latest/download/pencil.koplugin.zip) from the latest release.
3. Unzip it. You'll get a `pencil.koplugin` folder.
4. Copy the `pencil.koplugin` folder into KOReader's `plugins` folder:
   - Kobo: `.adds/koreader/plugins/pencil.koplugin/`
5. Restart KOReader, then turn Pencil on (see below).

What changed in each version is on the [releases page](https://github.com/mysticknits/pencil.koplugin/releases).

### Trying a pre-release

Before each release, a test version comes out first, marked **Pre-release** on the [releases page](https://github.com/mysticknits/pencil.koplugin/releases), with a tag like `0.6.0-beta.1`. Install it the same way, using the `pencil.koplugin.zip` attached to that pre-release. The download button above always gets the latest stable release, never a pre-release.

Pre-releases can have bugs, so back up the `.sdr` folders of books you've written in first. If something goes wrong, please [open an issue](https://github.com/mysticknits/pencil.koplugin/issues) and mention the pre-release you're on. Testing them is one of the most helpful things you can do for Pencil!

### Upgrading from an older version of this plugin

Earlier releases of this plugin required replacing KOReader's `/frontend/device/input.lua` with a modified copy. That is no longer needed. Updating KOReader to 2026.07 or newer installs a fresh `input.lua`, which replaces the modified one.

### Older KOReader versions

If you can't update KOReader, use [release 0.5.0](https://github.com/mysticknits/pencil.koplugin/releases/tag/0.5.0) or earlier. Those releases include the `input.lua` file and installation instructions for KOReader 2026.03 "Snowflake".

**Don't go back to 0.5.0 on books you've written in with 0.6.0 or newer.** From 0.6.0, Pencil saves ink in a new, much smaller format that older versions can't read, and opening those books in an older version can erase their ink. Back up your books' `.sdr` folders before switching versions.

## Configuring the Pencil Plugin

1. Enable the plugin from the Pencil menu (Top menu > More tools > Pencil > Enabled)
2. If your stylus's side button mapping is reversed, toggle **Swap Eraser and Highlighter** in the Pencil menu
3. Optionally map actions to gestures in Gesture Manager:
   - **Pencil: toggle on/off** — enable or disable the plugin
   - **Pencil: toggle pencil/eraser** — switch between tools
   - **Pencil: select pencil** — switch to pencil
   - **Pencil: select eraser** — switch to eraser
   - **Pencil: undo** — undo last stroke or eraser action
   - **Pencil: select highlighter** — switch to the highlighter (marker)
   - **Pencil: swap to previous tool** — flip between the tool in hand and the one before it
   - **Pencil: open tool box** — open the quick tool box (below)
   - **Pencil: choose side button mode** — open the side button panel (below)

## Quick tool box

A small panel for switching tool without leaving the page. Open it from **Pencil menu > Tool box > Open tool box**, with the **Pencil: open tool box** gesture, or (optional) by holding the pen still on the page for half a second (**Tool box > Open by holding the pen still**, off by default so pausing mid-sentence doesn't open it; it replaces the experimental color picker while on).

- **Tools**: Pen, Marker (highlighter), Eraser, Undo, and a close button
- **Presets**: a row of up to six saved tools (default pens and markers). Tap to take one up; **hold** a slot, or tap the **+**, to save the tool in hand there
- **Colors and widths**: ten pen colors, five marker colors, pen widths 3/5/7/9 and marker widths 12/20/30/40. The eraser has three sizes (10/20/40)
- Stays open while you pick several things; tap outside or the close button to dismiss it
- Everything is remembered between sessions. **Reset saved tools** restores the default presets

Built from core KOReader widgets only. It does not exist while you draw: it's created when opened and freed when closed, nothing in the pen path knows about it, and while open only the panel repaints, not the page.

## Side button modes

Hold the side button, drag across text and lift the pen: the text is highlighted. To do something else with it, **keep the pen still at the end of the drag** for a moment (one second; change it in **Pencil menu > Side button > Hold at the end of a selection**). A panel opens with four choices for that selection:

- **Highlight**: highlights the text, in the color you pick
- **Note**: highlights the text and opens KOReader's note editor
- **Hand note**: highlights the text and opens a blank sheet to write on
- **Select**: selects the text and shows KOReader's usual menu, as if you had selected it with a finger. A single word opens the dictionary if that's what KOReader is set to do

Tap a name, or tap a color in its row to pick both at once. Highlight, Note and Hand note each remember their own color. Tap outside the panel to do what a plain drag does.

The choice is for that selection only; the next plain drag highlights again. To change what a plain drag does, or a color without selecting anything, hold the side button and keep the pen still for half a second **before** dragging, or use **Pencil menu > Side button**.

When the experimental **Text highlight (side button)** option below is off, a plain drag in Highlight mode draws with the marker, so there's no selection to choose for. Note, Hand note and Select always work on text, whether or not that option is on.

### Handwritten notes

On the sheet, the pen, the eraser end and the side button (marker) work as on the page, and fingers don't draw. **Pen** opens the tool box. **Save** keeps the note; **Cancel** discards your changes, and removes the highlight if it was new. The sheet is also saved if the device goes to sleep.

A handwritten note is an ordinary KOReader note on a highlight, so it's read the same way: tap the highlight to see it, and to edit or delete it. It's in the bookmark list as "Handwritten: ..."; long-press it there to see the ink. To mark highlights that have a note in the page margin, use KOReader's own note marker setting. You can also add a handwritten note with the **Hand note** button in KOReader's selection menu.

The ink is kept next to the book's other KOReader data, in `pencil_notes` inside the book's `.sdr` folder. KOReader's highlight export only contains the text "Handwritten note", not the ink.

## Questions or Issues with the Plugin

If you have any questions or a feature request, please submit an issue in this repo.
If you're experiencing issues with the plugin, please enable input debug mode in the Pencil menu, reproduce the issue, and include the debug log file in your issue report. On a Kobo the log is at `.adds/koreader/pencil_input_debug.log`, and **Clear debug log** in the Pencil menu starts a fresh one. **Show annotation status** in the Pencil menu shows where this book's ink is saved and how many strokes each page has, which is also handy to include.

## Experimental Features

Some features are still in development and are hidden behind an experimental toggle. You can find them under **Pencil menu > Experimental**.

### Color picker

When enabled, holding the pen still on the page opens a picker with 10 color options. When disabled, the pen stays on its last-saved color.

**To enable:** Pencil menu > Experimental > Color picker

### Pen width picker

When enabled, the picker also shows pen width options (3, 5, 7, 9), rendered as black bars whose height previews the stroke thickness. **Requires the color picker to also be enabled.**

**To enable:** Pencil menu > Experimental > Pen width picker

### Text highlight (side button)

When enabled, holding the stylus side button while dragging across words creates a KOReader text highlight, like long-pressing and choosing Highlight. When disabled, the side button draws a freehand highlighter stroke instead.

In EPUBs, a highlight can cross pages: drag into the bottom-right corner to carry on onto the next page, or into the top-left corner to go back. When you lift the pen, the highlight is saved and you're back on the page you started on. This uses KOReader's "Auto-scroll when selection reaches a corner" setting, which is on by default.

**To enable:** Pencil menu > Experimental > Text highlight (side button)

### Bookmark Sync

When enabled, the plugin automatically groups your pencil strokes into logical annotations (based on timing and proximity) and creates KOReader bookmarks for each one. This means annotated pages show up in the **Bookmarks menu**, so you can quickly navigate back to pages you've written on.

**To enable:** Pencil menu > Experimental > Bookmark sync

**What happens when you turn it on:**
- Existing pencil annotations are grouped and bookmarks are created immediately
- New strokes are grouped and bookmarked as you draw
- Bookmarks appear in KOReader's Bookmarks menu as "Pencil annotation on page X". Long-press one to see a picture of the annotation
- Annotated pages show KOReader's folded page corner
- Erasing or undoing strokes updates the bookmarks and the page corner automatically

**What happens when you turn it off:**
- All pencil bookmarks are removed from the Bookmarks menu
- Your pencil strokes and drawings are not affected — only the bookmarks are removed
- Annotation groups are still tracked internally, so you won't lose any grouping data if you turn it back on

## Features In the Pipeline

1. Export of annotations
2. Keeping annotations in place when the font size or margins change

## Contributing

Contributions are welcome. Please open a pull request against `main`. Nothing in this section affects installing the plugin: only the `pencil.koplugin` folder is copied to a device.

### Looking for maintainers

I'd love help keeping Pencil going. A lot of good work is happening in forks, and I'd rather bring it together here. If you'd like to be an active maintainer, reviewing pull requests, triaging issues, or testing on devices I don't have, please [open an issue](https://github.com/mysticknits/pencil.koplugin/issues/new?title=Maintainer%20interest) and tell me a little about yourself, your device and what you'd like to work on.

### Unit tests

The specs in `spec/` stub out KOReader and run with [busted](https://lunarmodules.github.io/busted/). CI runs them on every pull request.

```
luarocks install busted
busted spec
```

### Integration tests and the emulator

To test against real KOReader without a device, build KOReader's desktop emulator. The `integration/` folder has a script that links your working copy of the plugin into it:

```
integration/run.sh test   # run integration tests inside KOReader's test harness
integration/run.sh emu    # open the emulator with a test book
```

In the emulator, the mouse acts as the stylus. Hold E while dragging to use the eraser end, and hold H to use the side button. Clicks near the top or bottom edge open KOReader's menus.

See [integration/README.md](integration/README.md) for the one-time setup and more detail. These tests need a local emulator build, so CI doesn't run them. Please run them before opening a pull request that touches drawing, erasing or bookmarks.

### Releases and pre-releases

Every release goes out as a pre-release first, so people can try it on their devices before it reaches everyone:

1. On the [releases page](https://github.com/mysticknits/pencil.koplugin/releases), draft a new release from `main` with a tag like `0.6.0-beta.1`, tick **Set as a pre-release**, and publish it. The Release zip workflow attaches `pencil.koplugin.zip` automatically.
2. Ask for testers: comment on the issues it fixes, and mention anyone who has offered to test on their device.
3. Fix what comes up and publish `0.6.0-beta.2`, and so on.
4. When a beta has held up, publish `0.6.0` from the same commit as a normal release. Its notes should thank the contributors and testers.

Pre-releases never count as the latest release, so the README's download button keeps pointing at the last stable one.

## Support Pencil ☕

Pencil is a labour of love, made in my spare time with plenty of coffee and a good dose of stubbornness. If it's made your reading a little more joyful and you'd like to support my work, please consider [buying me a coffee on Ko-fi](https://ko-fi.com/mysticknitscodes)! 💛

Every coffee helps keep Pencil growing. And if donating isn't your thing, starring the repo, reporting a bug or telling a fellow reader about it means the world to me too! ✨

[![Support me on Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/mysticknitscodes)

## Acknowledgements

Eraser end detection based on techniques from [eraser.koplugin](https://github.com/SimonLiu423/eraser.koplugin) by SimonLiu.

xoxo
