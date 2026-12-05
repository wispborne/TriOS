# Catalog: QA plan

The Catalog tab lists mods from a downloaded catalog. A user can search, filter and sort them, read a mod's details, open its pages, and download it.

Scripted test: `integration_test/catalog_test.dart`. Read [README.md](README.md) for how plans and passes work.

## Sandbox

```bash
SMOKE=.claude/skills/trios-smoke/scripts/smoke.sh
bash $SMOKE sandbox "$BOX" --game "<game folder>" \
  --mod "LazyLib-3.0.0" --mod "Console Commands-4.0.9" --mod-off "AI Tweaks-2.1.9"
```

The names after `--mod` are folders in the game's `mods` folder, so they differ from one machine to the next. What the checks need:

- **Two enabled mods that the catalog lists.** LazyLib and Console Commands.
- **One disabled mod that is older than the catalog's version**, and that needs a mod the sandbox does not have. AI Tweaks 2.1.9 does both: the catalog has a newer version, and it needs LunaLib.

Default window size (1400x900). Leave debug mode off.

## Things to know before testing here

- **The catalog is downloaded** from GitHub when the tab first opens (about 27 MB in three files), then kept in `data/cache` for 6 to 24 hours. A fresh sandbox always downloads it.
- **The Game Version filter starts on the newest game version.** A fresh sandbox shows about 60 of 1,300 mods. Pick "All Versions" before a check that looks for a mod by name.
- **These download and install with no question asked:** the Install and Update buttons on a card and in the dialog, an item under Downloads in the card's right-click menu, a download link in a forum post, a download link in the web page, and the Install icon on a Requires chip. Only mods with an "Install with TriOS" link ask first. Do none of these without the user's go-ahead.
- **Get, Open download page and "Open in the built-in browser"** load a real web page in the browser panel. That is the network, and the page may show a cookie banner. Leave the banner alone.
- **A download is first saved in the real temp folder**, outside the sandbox, and removed once the mod is installed.
- **To run a download check twice**, delete the new mod folder from the sandbox's `game/mods`. TriOS notices within a few seconds and the card goes back to Install or Update.
- **Links that would open your browser are recorded, not opened.** Read them with `opened`. The same goes for copied text, with `copied`.

## Checks

How: `test` = a step in the scripted test. `live` = by hand in a live session. `needs go-ahead` = ask the user first.

### Opening

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-OPEN-1 | Open the Catalog tab on a fresh sandbox. | Cards appear. The count line reads "N Mods (M shown)" with N over 1,000. Nothing is logged as an error. | test |
| CAT-OPEN-2 | Look at the count line and the Game Version filter. | Game Version is set to the newest version, so M is smaller than N. | test |

### Sort

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-SORT-1 | Pick Name in the sort dropdown. Then try Newest, Game Version, Popular, Most Discussed, Recently Active. | The first card changes each time. The choice is saved in settings (`catalogPageState.sortKey`). | test (Name), live (the rest) |
| CAT-SORT-2 | Click the arrow next to the dropdown. | The order reverses. The arrow's tooltip changes between Ascending and Descending. The direction is saved. | test |
| CAT-SORT-3 | Pick Random, then click Shuffle. | A Shuffle button replaces the arrow. Each click gives a new order. | test |
| CAT-SORT-4 | With Random picked, open another tab and come back. | The order is the same. | test |
| CAT-SORT-5 | With Random picked, restart TriOS. | Random is still picked, and the order is new. | live (needs a restart) |

### Search

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-SEARCH-1 | Type `lazylib` (with All Versions). | LazyLib is the first card. The sort shows "Best match" and the arrow is greyed out. | test |
| CAT-SEARCH-2 | Clear the search with the X. | The sort from before comes back. Every mod is shown again. | test |
| CAT-SEARCH-3 | Type `nexerlin` (a typo). | Nexerelin is first. | test |
| CAT-SEARCH-4 | Try `"console commands"`, `lazylib, magiclib`, and `faction -portrait`. | Quotes match the exact phrase. A comma matches either side. A minus hides matches. | test |
| CAT-SEARCH-5 | Type `is:tool`. Then clear it and click the Tool chip. | Both show the same number of mods. Also try `author:wisp`, `from:discord`, `has:source version:0.98`. | test (is:tool), live (the rest) |
| CAT-SEARCH-6 | Type something no mod has, such as `zzzzqqq`. | "0 shown". | test |
| CAT-SEARCH-7 | Click an empty part of the page, press `/`. Press Down, then Enter. | The search box takes the cursor and lists the fields (name, author, category, and so on). Enter puts the picked field in the box, such as `author:`, and lists its values. | test |
| CAT-SEARCH-8 | Click the (i) in the search box. | The "Search Help" dialog opens with eight rules. Close closes it. | test |
| CAT-SEARCH-9 | Paste a mod's forum address into the search box. | That mod is found. | live |

### Filter panel

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-FILTER-1 | Click the filter button at the top left of the grid. Click "Filters" to hide the panel again. | The panel opens and closes. Whether it is open is saved. | test (open), live (close, restart) |
| CAT-FILTER-2 | Set Status to "Only Installed". | Only the sandbox's three mods are shown. Enabled ones have a green Installed button. | test |
| CAT-FILTER-3 | Tick "Has Update". | Only the outdated mod is left, and its button reads Update. The row shows the number of updates. | test |
| CAT-FILTER-4 | Click a chip (Tool) three times. | First click: only mods with it. Second: only mods without it. Third: every mod. The two counts add up to the total. | test |
| CAT-FILTER-5 | Use the three icons in a chip group's header: Include all, Exclude all, Clear all filters. | Exclude all on Attributes shows 0 mods. Clear brings every mod back. | live |
| CAT-FILTER-6 | Click "Safe to add mid-game" twice (excluded), without moving the mouse. | Only mods whose author said they are not safe are left: far fewer than "every mod that is not safe". The tooltip on screen changes to "...are not safe to add mid-game." | test |
| CAT-FILTER-7 | Pick "All Versions" in Game Version, then a version. | All Versions shows every mod. A version shows only that version's mods. | test (All Versions), live (a version) |
| CAT-FILTER-8 | Open Dependencies (it starts closed). Click Standalone. Clear it, then click LazyLib once and twice. | Standalone shows mods that need nothing. LazyLib once shows mods that need it, twice shows mods that don't. Closed, the group shows how many chips are set. | live |
| CAT-FILTER-9 | Scroll to AI use. Pick each preset, ending on "Show everything". | Each preset shows fewer mods. "Absolutely no AI" shows very few. "Show everything" brings them all back. | test (Absolutely no AI), live (the rest) |
| CAT-FILTER-10 | Pick Custom in AI use. Change the mode, tick parts, change the level, tick "Ignore if AI content is optional". | Each change moves the count. "Only show AI-gen…" with nothing ticked shows 0. Custom starts from the preset picked before it. A group with only some parts ticked shows a dash, not a full box. | live |
| CAT-FILTER-11 | Drag a handle on Posted, Last edited and Last release. Click the X next to one. | The header shows the date range. The count drops. The X resets that slider only. | live (dragging by position) |
| CAT-FILTER-12 | Click a group's name. | The group closes and opens. | live |
| CAT-FILTER-13 | Click a group's lock icon, set the group, restart TriOS. | The group's setting is back after the restart. Groups without the lock start at their default. | live (needs a restart) |
| CAT-FILTER-14 | Lock a group and set it. Set other filters. Click Clear All. Then change something unrelated, such as the AI summary choice in the ⋮ menu. | Every filter is at its default: Game Version on the newest version, the rest empty. They stay that way after the unrelated change. The locked group is saved as cleared, so it is still cleared after a restart. | test (all but the restart), live (the restart) |
| CAT-FILTER-15 | Hold Shift and click a chip while other chips are set. | Only that chip is included. | live |
| CAT-FILTER-16 | Mute the outdated mod's update (CAT-CARD-8), then look at "Has Update". | It shows "+ 1" with the tooltip "1 muted update". | live |

### More options menu (⋮)

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-MENU-1 | Pick Always, Only if missing, Never under "Show AI mod summaries". | The choice is saved. With Always, cards show the AI sentence with a sparkle icon. With Never they show the author's text. | test (saved), live (cards) |
| CAT-MENU-2 | Drag "Grid item min. size" and "Space between cards". | The grid changes while dragging. The menu stays open. Both are saved. | live |
| CAT-MENU-3 | Click "Data sources…". | The "Catalog Data Sources" dialog opens. | test |
| CAT-MENU-4 | Turn on "Disable all AI-related features" in Settings, then open this menu. | The three AI choices are greyed out, with the tooltip "Turn on AI features in Settings to use this." No AI text shows on cards or in the dialog. | live |

### Cards

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-CARD-1 | Rest the mouse on a card. Use one with a long source address (Mikohime Unofficial Java 28+). | A summary panel shows after a moment: picture, author, dates, summary. Nothing in it runs off the edge: a long address ends in "…". | test (the long address), live (looks) |
| CAT-CARD-2 | Look at the installed mods' cards. | Enabled: green bar and "Installed". Outdated: "Update", and its tooltip names both versions and the file. | test |
| CAT-CARD-3 | Click the source code icon (`<>`) on a card. | The mod's source page is opened (recorded). | test |
| CAT-CARD-4 | Right-click a card of an installed mod. | Sections: Downloads, Open, Installed Mod, Links, then Debug Info. | test |
| CAT-CARD-5 | Menu: "Copy download link". | The link is copied. A message says "Download link copied to clipboard". | test |
| CAT-CARD-6 | Menu: "Open in your web browser", "Open forum page", "Open in Discord", "Copy Discord link". | The forum page, the forum page, a `discord://` link, and the copied https link. | test (web browser), live (the rest) |
| CAT-CARD-7 | Menu on an enabled mod (Console Commands): Disable, then Enable. | The mod is turned off, then on, in the game's enabled mods. The card's bar tooltip follows. | test |
| CAT-CARD-8 | Menu: click "Mute this update (x)". Then click "Unmute this update (x)". Also try "Mute all updates" in its submenu, and the bell's own right-click menu. | Each click closes the menu. Muted: a bell and a grey Installed button, with a tooltip saying what is muted. Unmuted: the Update button is back. | test (mute and unmute this update), live (the rest) |
| CAT-CARD-9 | Menu: Debug Info. | A dialog with the mod's raw data. Close closes it. | live |
| CAT-CARD-10 | Click the scales icon on a card with a license (Realistic Combat). | A "License: <mod>" dialog, or the license page when the mod gives an address. | live |
| CAT-CARD-11 | Look at a card that is part of a thread (Font Mod Bundle). | It has a "part of <thread>" line with a tooltip. | live |
| CAT-CARD-12 | Right-click the card of a disabled mod that needs a mod you don't have (AI Tweaks needs LunaLib). | The item reads "Enable (requires LunaLib)" and is greyed out. Clicking it enables nothing. | test |

### Details dialog

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-DLG-1 | Click a card. Close with the X, open again, close with Escape. | The dialog opens with the mod's name, tabs and side panels. Both ways close it. Badges in the forum post (Apex Design Collective has two) are drawn whole, at their normal size. | test (open and close), live (badges) |
| CAT-DLG-2 | Use the Previous and Next buttons and the arrow keys. | The dialog steps through the mods in the grid's order. Previous is greyed out on the first mod. | test |
| CAT-DLG-3 | Open the Gallery and Updates tabs (Nexerelin). | Gallery shows pictures, with "Show N small pictures" when some are small. Updates shows the release history. | live |
| CAT-DLG-4 | Click a gallery picture. Use the arrows, `=`, `-`, `0`, "Open original", Escape. | A viewer with "1 of N". Arrows step and stop at the ends. `=` zooms in, `0` resets. Escape closes the viewer and leaves the dialog. | live (pictures come from the network) |
| CAT-DLG-5 | Click each button in Links, and "Open in your web browser" in the header. | Each opens the right address (recorded). | test (Forum thread, Source code), live (the rest) |
| CAT-DLG-6 | Click a Requires chip (LazyLib on Nexerelin), then Back. Follow a chip again, then press Next. | The chip opens that mod and a Back button appears. Back returns. Paging removes Back. | test (chip and Back), live (paging) |
| CAT-DLG-7 | Click "Hide AI summaries", then "Show AI summary". | The AI text goes and comes back. The setting follows. | test |
| CAT-DLG-8 | Open an installed, outdated mod (AI Tweaks). | "Get it" has Enable, Update and a mute button. Enable is blocked with "Requires LunaLib" because that mod is missing. | live |
| CAT-DLG-9 | Open a Discord-only mod (Lobster Sector). | No browser buttons in the header. Links has only Discord. The dialog still opens when the mod has no download. | live |
| CAT-DLG-10 | Open a mod that shares its name (Apex Design Collective). | A warning box lists the other mod. Clicking it opens that mod, with Back. | live |
| CAT-DLG-11 | Open a mod that is part of a thread (Font Mod Bundle) and click "From the forum thread…". | The Add-ons tab opens and lists the thread's other downloads. | live |
| CAT-DLG-12 | Click Full screen, then Exit full screen. | The dialog fills the window, then goes back. | test |
| CAT-DLG-13 | Rest the mouse on a link in the forum post. | The link's address shows in a bar at the bottom of the dialog. | live |
| CAT-DLG-14 | Open "Other download options" (the arrow next to Install) and press Escape. | The menu lists the other downloads. Escape closes the menu only. A second Escape closes the dialog. | test |
| CAT-DLG-15 | Scroll the side column. | Details has the save answers with the author's words, Category with "Original categories", and the dates. "More by <author>" and "Similar mods" open the mod they name. | live |
| CAT-DLG-16 | Rest the mouse on a summary under the name that ends in "…" (Industrial.Evolution). | A tooltip shows the whole summary. It is no wider than the cards' hover summary and stays inside the window. | test |

### Browser panel

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-WEB-1 | Click the Browser tab on the right edge, then again. | The panel opens and closes. Its state is saved. | test |
| CAT-WEB-2 | Open the panel on a fresh sandbox. | It asks first: "Load Once" and "Always Load". After a crash it says so. | test (the buttons), live (Load Once, Always Load) |
| CAT-WEB-3 | Click Get on a mod that only has a web page. | The panel opens and loads that page, without asking. | live (network) |
| CAT-WEB-4 | Open a page with Get. Then use Index, Back, Forward, Reload, "Open in Browser". Type an address and press Enter. | Each does what it says. The address box shows the address of the page on screen every time, and is wide enough to read at the panel's default width. | live (network) |
| CAT-WEB-5 | Click the moon icon ("Forum Dark Theme Instructions"). | A dialog with three steps. Before it has ever been used, a panel 700 or wider shows it as a button with its name; a narrower panel shows the icon. | live |
| CAT-WEB-6 | Drag the panel's left edge. Drag it until the panel is narrower than 400. | The width is saved. Under 400 the panel closes. It reopens at the saved width. | live |
| CAT-WEB-7 | Drag the panel to about 650 wide, open the filters, and shrink the window to its smallest. | The panel gets narrower to leave the Catalog room. The toolbar and the filter panel fit. No error is logged. The cards may be cut off on the right. | live |

### Data sources dialog

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-DATA-1 | Open it from the ⋮ menu. | Three cards: Mod Catalog, Mod Details, Mod Extras. Each shows a count, when it was cached and its size. | test |
| CAT-DATA-2 | Click Copy URL, Open File, Website, "Open cache folder". | The address is copied. The file, the GitHub page and the folder are opened (recorded). | test (Copy URL, cache folder), live (the rest) |
| CAT-DATA-3 | Click "Refresh now" on one card. | The file is downloaded again. The card reads "Cached 0s ago". | live (network) |
| CAT-DATA-4 | Click "Clear cache" on one card. | The file is deleted and the Catalog downloads it again. The card follows: it ends on "Cached 0s ago" with a real size, and never shows "-1 B". | test |

### Downloads

| ID | Do | Expect | How |
|---|---|---|---|
| CAT-DL-1 | Click Install on a mod with an "Install with TriOS" link (Fleet Toolkit). Untick boxes, then Cancel. | A dialog lists the mod and what it needs, with what is already installed unticked. The button counts the ticked mods. Cancel downloads nothing. | test |
| CAT-DL-2 | Click Install on a card of a mod with a direct download. | It downloads and installs. The button shows progress, then Installed. | needs go-ahead |
| CAT-DL-3 | Click Update on the outdated mod. | The new version's folder appears in `mods` next to the old one. The card reads Installed. The download icon in the top bar gets a badge, and its panel lists the mod with where it came from. | needs go-ahead |
| CAT-DL-4 | Open a mod's details and click a download link in its forum post. Rest the mouse on the link first to see the file. | The file is downloaded and installed, in a folder named after the mod. The browser panel does not open. "Get it" changes to Installed. | needs go-ahead |
| CAT-DL-5 | Click the Install icon on a Requires chip, and Install on an Add-ons row. | That mod is downloaded and installed. | needs go-ahead |
| CAT-DL-6 | In CAT-DL-1's dialog, click "Download & Install". | The ticked mods are downloaded and installed. | needs go-ahead |
| CAT-DL-7 | Click a download link on a page in the browser panel. | The file is downloaded and installed, named after the mod whose page it is. The page does not change. | needs go-ahead |

## Not covered yet

- The Catalog with no network: first open, and an expired cache.
- Spoiler blocks and embedded videos in forum posts.
- "Always Load" across a restart.
- macOS and Linux. On Linux the browser panel is replaced by a message.
