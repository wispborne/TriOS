# 1.8.0
- Added
  - Catalog: better search, new filters/sorts, updated mod detail page (still unpolished UI, but didn't want to hold up this release more).
  - Ship blueprints may now be copied to the clipboard or saved as PNG files.
  - Opacity sliders for ship overlays (bounds/mounts/weapon arcs).
  - Added built-in custom shield textures for Project MISTRAL and Orbital Manipulation & Maintenance.
  - Mod page now lets you search by mod category.
  - Clicking "Report Bug" now lets you censor/draw on your screenshots and not send your mod list.
  - Weapons can be filtered/sorted by mount type.
  - Ships and weapons can be grouped/sorted by faction.
  - Data warning if .version file says something different than mod_info.json (like the 1.7.0 feature but now works in the other direction).
  - Grid column widths can auto-size now.
  - Notification if a mod updates a new mod (e.g. author changes their mod name and id).
  - Added "Crew Salary" and "Parts/D-mod" to ship info displays.
  - Added a "Show original" checkbox for ships modified by [other] mods, to compare with and without their changes.
  - Added the mod's id to the install dialog when two different mods have the same name.
- Fixed
  - Vertical alignment of game icon with sidebar layout.
  - Weapons with dual barrels now display stats correctly.
  - Catalog entries for add-on mods no longer get confused with their parent mod when they share a forum thread.
  - Radar background animation didn't move.
  - Refreshing the Ship Viewer now reloads changed sprites, graphics, engine and shield styles, and `trios.json` settings.
  - Tentative mitigation for VRAM Estimator scanning when OS is low on file handles.
  - Invalid Windows filename characters in a mod's version (whyyyy) prevented mods from installing.
  - Fixed random black screen on startup.
  - Drag'n'drop to change a mod's category no longer has a risk of assigning the wrong category if "Repeat mods in all categories" is enabled.
  - "Open with TriOS" is no longer broken if you move TriOS on disk.
  - Game paths on settings page now apply correctly again.
  - Changelogs now download more efficiently.
  - Ship credit cost column now sorts numbers correctly.
  - Mod category menu item could only be toggled once.
  - Ships that were modified by a mod now show under vanilla, not the mod (e.g. Afflictor (P)).
  - "Open with TriOS" on Linux failed without an error when `xdg-utils` or `desktop-file-utils` wasn't installed.
  - Fixed activating a mod profile leaving a mod disabled when the profile's version of it wasn't installed.
  - Fixed picking a version from a mod's version menu not showing the Force Version popup.
  - Mod installation fixes
    - Fixed a failed update deleting the older copy of a mod, for example when the game had one of its files open.
    - Fixed installing a mod that was already in the mods folder deleting it.
    - Fixed two different mods with the same name and version installing into the same folder.
    - Fixed installing two versions of the same mod at once failing when "Rename all mod folders" is off.
    - Fixed installing an older version of a mod switching to it.
    - Fixed mods without a name installing into a folder called "null-1.0".
    - Fixed a mod sometimes showing up twice in the list after installing.
    - Fixed backup files like `mod_info.json.bak` showing up as mods.
    - Fixed installing a password-protected archive hanging.
    - Fixed temporary files being left behind after opening archives.
- Changed
  - Default ship viewer background is now space4 (darker).
  - You may now hit `/` to focus the searchbar on all pages.
  - Skins with the same name and base hull are now collapsed into a single row.
  - Sorting the mod grid by version now works too, but why would you do that.
  - Updated Sentry (opt-in error reporting library) to hopefully not spawn Powershell instances on launch.
  - Migrated to a new schema of the mod catalog.
  - Clearer warning when trying to drag'n'drop to install a mod while the game is running.
  - The mod audit log now keeps up to 25,000 entries (5 MB).
  - Mods you've force-version-updated now show the original version on the Mods tab instead of `**`. 

# 1.7.0
- Added
  - Catalog: 
    - Installing mods is more streamlined.
    - Forum activity is now shown.
    - Hovering a mod card shows a summary: mod image, description, latest changelog, support links, and save compatibility.
    - Mod pop-ups show that same summary at the top. You can turn it off in the Catalog menu. 
  - Faction Viewer: fleet weights are now shown, giving an overview of which mods are adding ships to fleets.
  - Faction Viewer: now shows which mod added each faction, separate from mods that only modify it.
  - Ship and weapon details now show which mods change them.
  - Popup when a download or install starts.
  - Missing dependencies now have buttons to install or find them.
  - Ship Viewer now shows animated engines and shields.
  - Ship Viewer now shows an in-game background behind ships (changeable).
  - Ship Viewer now has tooltips for modules.
  - Ship and Weapons viewers now have any/all filter options (using Advanced checkbox).
  - Ship and Weapons viewers now show more filters, including ranges (e.g. `12` - `60 DP`).
  - 'Last Updated' column on the Mods page.
  - May now mute updates for just one version of a mod.
  - May now search by built-in hullmod.
  - More background effects (`Settings - Theme Modifiers`).
  - Added Knights of Ludd, Luddic Church, Luddic Path, [REDACTED], Player, Pirates, Independents, Sindrian Diktat, BiOS, and Lavender themes.
  - More app icons to choose from in `Settings - Interface - Theme Modifiers`: Lion's Guard, Derelict, and Mercenary.
  - More fonts to choose from in `Settings - Interface`.
  - You may now create your own themes.
  - Ship Viewer may now group ships by hull size, tech/manufacturer, or designation.
  - Ship Viewer now shows custom shield textures, with a huge caveat.
    - Shield textures are only set via code, so TriOS cannot detect them automatically.
    - Mods must include a `data/config/trios.json` for the shield textures to show up in TriOS.
    - 16 mods have support out of the box (since I already happened to have them installed and could search).
  - Ship, weapon, and hullmod viewers now have Previous/Next buttons. Arrow keys work too.
  - Catalog: mod cards now show where the source code lives and what license the mod uses.
    - Click the code icon to open the mod's GitHub, GitLab, or Bitbucket page; click the scales icon to read the license.
    - The hover card and the mod pop-up have matching "Source code" and "License" sections.
    - New `Has Source Code` chip in the Attributes filter.
  - Mods page now shows a warning icon next to mods whose data has a problem, starting with mods whose `.version` file and `mod_info.json` don't agree on the version.
    - Hover the icon to see the problem, click it for details.
    - Right-click the icon, or use the Mods page menu, to turn the icons off.
  - Tooltip on the "Clear All" filter button explaining default and spoiler filters.
  - Now remembers the url you used to download a mod through TriOS, allowing you to redownload/reinstall mods.
  - Freeze columns in grids (e.g. to "pin" the ship name when scrolling).
- Fixed
  - Table columns may now be as wide as the window itself.
  - A ship no longer lists the same built-in hullmod twice when two mods both name it.
  - Ships/weapons/etc with stats should now reflect any mods' changes to those stats.
  - Deep links now correctly check for already-installed mods on app cold starts.
  - Catalog: mods now show as `Installed` even when the mod's real name differs from the name in the catalog (e.g. "Ashpad" installs as "Aashpad").
  - Large Google Drive files now download correctly instead of failing with "archive not supported".
  - Faction viewer pips are now ordered to match vanilla.
  - Tech/Manufacturer grouping on the Ships page no longer treats different capitalizations as separate groups.
  - Lowtech station was off-center.
  - Large ships/stations are now properly centered and zoomed on load.
  - Ship/station modules now show up immediately.
  - Faction Viewer: `Only Enabled Mods` now actually only shows data from enabled mods.
  - Some ship modules did not show up.
    - Happened when the mod used a json map instead of a json array of pairs like Vanilla.
  - Crash on launch on Linux if the window size was set larger than all monitors.
  - Number of barrels is now taken into account for weapon stats.
    - Fixes DPS for weapons like Solis Cannon, Defabrication Swarm, and Gatebreaker Shotgun.
  - More weapon stat fixes (Hydra shows `Special` for dmg, IR Autolance is now a beam, wording fixes, more).
  - A few ships/weapons didn't load because of invalid data, whereas Starsector set default values and loaded them.
    - e.g. `armaa_hazard_torso` has `DS` as its `energy/second`; this now loads.
  - Linux/MacOS: deleting a mod folder didn't work.
  - The screen reader checkbox sometimes lost its value. The app restarted itself to apply the setting and could reload settings from disk before the change was saved. It now applies right away, with no restart.
  - Chipper: a log that can't be read now shows an error instead of loading forever.
  - Linux: VRAM Estimator no longer includes mods/saves as Vanilla VRAM (Linux's game folder structure is different than Win/Mac).
- Changed
  - New app logo by Vexlia.
  - Greatly sped up the check for new/updated files on program launch.
  - Changed the json parser to a rewrite of the actual Starsector json parser.
    - It's 5.4x faster on average, too; previously, TriOS would use a real json parser (fast), then use a yaml parser as a fallback for "Starsector json" (slow).
  - Now caching mod list for faster startup.
  - TriOS now uses less RAM.
    - Ship and weapon sprites now share one 64 MB cache.
    - Ship and weapon scan data is now compressed in memory.
    - Chipper no longer keeps a copy of the whole log in memory for the whole session.
  - Under-the-hood upgrade from Riverpod (state management) 2 to 3.
    - This should improve performance by not running any logic on pages that are not visible.
    - But it's also a large change, so please report any bugs I may not have found!
  - Added slight delay before showing ship/weapon/etc tooltips to prevent lag if you quickly mouse over a bunch of items.
  - About page now has an AI disclosure section.
  - Ship blueprint view options are now persisted.
  - TriOS cache backups are now 7zipped to save space.
  - Mod search now searches for their dependencies also.
  - Tweaked button colors on the Mods page so enabled mod buttons are less bright and don't look as bad with themes.
    - You can revert this via an option in the menu on the Mods page.
  - Improved log parser highlighting logic.

# 1.6.1
- Added
  - Popup when a mod is installed and the Activity panel is closed, giving you a convenient "Enable" mod button.
- Fixed
  - Mod names like `#Vexlia's Faster Devstart` no longer break game loading when installed through TriOS.
    - The leading `#` in the mod folder name prevented the game from loading scripts, idk why.
  - With TriLink, remote .version files are now resolved immediately, fixing a bug where GraphicsLib wouldn't download.
- Changed
  - In TriLinks, the version field is now optional and treated as a minimum requirement.
  - Motes are now motier (Settings - Theme Modifiers).

# 1.6.0
- Added
  - Factions Viewer
  - 'Install With TriOS' button support for one-click installs from forum pages.
  - Installation Activity panel, like web browsers' download pages.
  - May now filter for ships with built-ins on Ship Viewer page.
  - Ship Viewer dialog: built-in weapons are now shown on the mount tooltips.
  - May now use some elements of Hegemony & Pride themes on any theme.
  - Optional animated motes on some UI elements. Enable below the Themes dropdown.
  - VRAM Estimator now shows your PC's total VRAM and how much of it you'll use.
  - Weapons Viewer now shows all layers of a weapon, including glows.
    - May also right-click to copy a full weapon sprite to clipboard.
  - Ships show engine glows, too.
- Fixed
  - Built-in weapons not showing on ship tooltips.
  - Portrait Replacer.
  - Ship skins not applying weapon slot changes.
  - Column visibility indicator showing hidden columns as visible.
  - Aliasing on mod icons.
- Changed
  - May now hide the layout toggle button.
  - Mod context menu now always uses the more powerful Category submenu.
  - Refactored mod installation code to support installing multiple mods at once.
  - Now using base 2 instead of 10 for VRAM/folder sizes (1kb = 1024 instead of 1000).
    - This is so that your PC's VRAM shows as expected: 24GB instead of 25.7GB on a RTX 3090, for example.

# 1.5.1
- Added
  - Mods Catalog can now hide mods that you have installed already.
- Fixed
  - Mods could have a negative VRAM estimate (e.g. Ship Mastery System).
    - Caused by miscategorizing small images as backgrounds.
  - Ships Viewer: Stretch Icons To Fit now works.
  - Invisible crash-on-quit that showed up in Event Viewer and used all my Sentry.io quota :') 
- Changed
  - Mod Index url now links to raw.github instead of github.
    - Removes a redirect that might've been rarely causing the mod catalog to not load.

# 1.5.0
- Added
  - Mod Catalog: category and game version dropdowns, sort options (name, newest, oldest, game version), and full-text search.
    - Catalog cards now show installation status, available updates, and game version requirements.
    - UI refresh.
  - VRAM Estimator: new intelligent mode that tries to only include images that are actually used.
    - Also added more detailed per-image breakdown on the VRAM estimator page.
    - Optimized estimation time. Large modlists now take seconds.
  - Toolbar icons can now be rearranged. Mostly.
  - Mods page: two-layer grouping, such as grouping by categories and then by enabled status.
  - Ship/Weapon/Hullmod Filters may now be remembered across app restarts (click save icon).
  - Ship/Weapon/Hullmod Viewers now have advanced search, e.g. `size:medium damage:high_explosive range:>20`.
  - Ships/Weapons Viewers: Added descriptions to the new tooltips.
  - Ships Viewer: filter by stations.
  - Ships Viewer: sensor stats now shown on tooltip.
  - New theme: Hegemony.
  - More.
- Fixed
  - Onboarding dialog appearing every launch.
  - Portrait Replacer crashing Starsector if some cases where a portrait and its replacement were different sizes.
  - Ships Viewer: DP is now calculated correctly.
  - Improved .csv parsing to handle multi-line strings.
  - Weapon, ship, and hullmod columns weren't read if they had mixed case headers.
  - Log Viewer: incomplete logs would show `null, null` when copying mod info.
  - Context menu could clip off the bottom of the screen.
  - Ships Viewer: renamed Supplies/Rec to DP and added columns for ship builtins.
  - Weapons Viewer: many fixes to the weapon tooltips. Wow the game has a lot of special code for this stuff.
- Changed
  - Cleaned up how a few themes look on the new ship/weapon tooltips.
  - Refactored game detection and added a new default detection method on Windows that should be faster.
  - MacOS: No longer appears to support self-update when it actually doesn't.
  - Improved json parsing speed by ~60%.
    - If a file is *valid* json, it will parse much faster than before.
    - If it is ""Starsector json"" (has comments, unquoted strings, other invalid syntax) then it will parse at the same slow speed as before.
  - Minor overall performance improvement by avoiding recalculation of computed values (e.g. enabled mod versions, ship mounts, etc).
    - And other minor performance improvements (e.g. not prebuilding expensive tooltips)
  - VRAM Estimator: cache is now stored as msgpack (smaller, faster)
  - Bundled fonts rather than background downloading.

# 1.4.1
- Added
  - Ships Viewer: overlays for mounts, modules, and bounds.
  - Ships Viewer: new tooltip that matches in-game tooltip.
  - Ships Viewer: filter by weapon slot parameters.
  - Weapons Viewer: filter by hint.
  - Weapons Viewer: new tooltip that matches in-game tooltip.
- Fixed
  - Broken Delta Core joke is now hidden as it should have been.
    - If you want to experience the non-broken version of it, you can enable it from Settings - Debug - April Fools 2026.
  - Notification after updating a mod had button that'd enable the previous mod version.
  - Missing tooltip on rules.csv widget of new layout.
  - Ship names not wrapping.

# 1.4.0
- Added
  - **Mod Categories**
    - Assign one or more categories to a mod.
    - Group mods by category.
    - Add and edit categories.
  - **Mod color tagging**: show a color next to a mod's name as a mnemonic.
  - New UI layout that moves most buttons to a left sidebar. 
    - Optional, enable it from the toolbar.
  - Mods page: new Header Styles: Line and Small Card.
    - Small Card is a shorter, more compact version of the previous mod group UI.
    - Right-click on a mod group (e.g. Enabled) and select Header Style.
  - Hullmod Viewer.
  - Dashboard: added edit button next to game launcher path to show that you can set a custom launch file (e.g. fr.bat).
  - Mods page: "Updates" group pinned to the top. May be configured/turned off.
  - Mods page: Right-click shortcut to view a mod's ships/weapons/hullmods/portraits.
  - Mods page: mod info tooltip on hovering the mod title.
  - Ships viewer: .skin files are now shown (e.g. Falcon (P)).
  - Ships/Weapons/Portraits Viewers: "# filters active" indicator.
  - Two new themes: Turkey (real), Pride.
- Fixed
  - Enabling a mod could leave multiple mod versions enabled (introduced in 1.3.4).
  - Window position/size sometimes getting reset between restarts.
  - Light themes now suck slightly less and cleaned up a couple more themes.
  - Scroll position on theme selector menu would reset.
  - More cases of invalid json are now treated as valid, meaning more ships/weapons are loaded.
- Changed
  - Removed JRE Manager.
    - Every Mikohime version uses a different file structure and installation method, which would require TriOS patches for compatibility.
    - TriOS supports setting custom launcher files (e.g. Miko_Rouge.bat).
    - It will automatically find launcher settings files and update them when you assign RAM allocation.
    - With vanilla now using Java 17, you no longer *require* a third-party performance mod like before. 
    - tldr; install Mikohime/Fast Rendering without TriOS, then set the custom launcher file on the TriOS Settings page, and use TriOS to assign RAM.
  - Mods page: Clicking the version button now immediately enables/disables a mod, rather than opening a mod version menu.
    - New sub-button will open the version menu instead.
  - Mods page: Groups have a more readable font.
  - VRAM Estimate on Mods page hides the exact VRAM estimates unless you hover over the VRAM column.
    - The new, smaller mod group UI made it look very messy with so many numbers visible.
  - Ships/Weapons Viewers: Moved some filters on the toolbar into the filter panel.
  - Mods page: When hovering a mod name, show mod info tooltip.
  - Ships/Weapons Viewers: Images smaller than the display area won't be scaled up by default.
  - Improved error message when downloading a mod actually downloads a text file.
  - Improved notification behavior even more.
  - Ship Viewer: ship icons are less blurry.
  - Too many other tiny tweaks to list.

# 1.3.4
- Added
  - Portraits now read game data to display more info.
  - Portrait Viewer/Replacer now has filters.
  - Warning if there are two of the same mod with the same version in your mods folder.
  - Log viewer now has a searchbar and makes better use of space.
  - Assign a custom RAM allocation.
  - Option to make the mod list on the Dashboard colorful!
    - Also added one to the Mods list but it's kind of bad.
- Fixed
  - Lag when changing mods after having opened ships/weapons/portraits viewers.
  - Linux: crash when disabling a mod.
    - Note: Linux users, make sure that TriOS has permissions to your Starsector folder.
- Changed
  - The Mod Browser's webview is now disabled by default.
    - This is to address crash loops that would happen on some systems, where if a user ever selected the mod browser, TriOS would crash on load.
  - Ship/Weapon filters are now sorted alphabetically (except hull sizes) and not reset when the UI refreshes.
  - Loading ships/weapons is slightly less laggy now (limited UI rebuilds and moved some logic to async).
  - Cleaned up download notifications and added an "installation progress" notification.
  - Improved json/yaml parsing performance by 20%.
  - Aligned dashboard mod list mod names.

# 1.3.3
- Added
  - Debug setting: "Allow insecure HTTPS connections" to help with mod downloads failing due to SSL certificate verification issues.
- Fixed
  - Portrait Replacer could crash the game (`EXCEPTION_ACCESS_VIOLATION`) if a portrait's dimensions weren't a power of two.
  - Tips page did not load.
  - Version Checker not using correct comparison algorithm (did not take special cases such as "RC" into account).
  - Linux: Not starting on some Linux forks due to the Execute bit being set in Sentry's SDK.
    - Note: this was due to a bug in Sentry and was fixed by Sentry.
  - "Clean Up" button for removing old mods didn't work due to a debug flag being left on.
  - Mod Profiles: activating a profile now correctly reports Missing Version when the mod is installed but the profile references a version you don't have, instead of incorrectly reporting the whole mod as missing.
  - Mods that use `//` as comments in their mod_info.json file no longer fail to install/show (e.g. Epitaph Frost).
  - Ship/Weapon pages did not load if already selected on app start.
  - Ship Viewer: Decorative 'weapons' are no longer counted as weapon slots.
- Changed
  - Removed `libarchive`, which was replaced by 7zip in 1.1.0.

# 1.3.2
- Fixed
  - Mod downloads never completing.

# 1.3.1
- Fixed
  - TriOS not launching for some users.
    - Updated a bunch of dependencies (Flutter & Dart SDK, many others). One of them fixed the crash. 

# 1.3.0
- Added
  - **Portrait Replacer**
    - Enable "Replace Mode", then drag'n'drop to replace.
    - A new TriOS Companion Mod is required to perform the replacements at runtime, and will be installed automatically if missing.
      - The only thing the Companion Mod does is do any portrait replacements you've specified. It has no impact on anything else.
  - **Import Mod Profiles** and Modlists (contributed by hihahahalol)
    - Copy your mod profile or list to the clipboard and send it to someone else.
    - Copy someone else's and import it.
    - This will not automatically download mods.
  - Report A Bug
    - New icon (hidable) to submit a bug report, optionally with a full screenshot.
  - Menu option: Delete Mod (all versions)
    - Added to multi-select menu as well (hold Control or Shift to select multiple mods).
  - Export data (mods, ships, weapons) to csv.
  - You may now set custom paths for more game folders: executable, mods, saves, and game data (core).
  - Ship Viewer now has three options for showing spoilers; none, "show CODEX_UNLOCKABLE", and show all spoilers including <ultra redacted>.
  - Weapon Viewer now shows OP.
  - Added popup dialogs to Weapons and Ships that display full information.
  - Option to have Favorited mods not pinned at the top of the mod list.
  - If you use Fast Rendering, its custom vmparams file (`fr.vmparams`) is now modified when you change RAM from within TriOS.
  - Warning if RAM settings are different across launcher config files (e.g. if you have 6gb for vanilla but only 4gb for Fast Rendering).
  - Option to show only disabled mods on the Dashboard mod list.
  - New fallback method of checking if game is running that uses `wmic` if the main method (which requires a system JDK (not JRE) fails.
  - If "Check If game is running" has errors, they appear on Settings page.
  - If `modNexusId` is present in a `.version` file but `modForumId` isn't, then the context menu `Open Forum Page` will use the Nexus page instead.
- Fixed
  - Chinese and other non-DOS characters in file paths causing mods to not install fully or at all.
  - Ship Viewer filters not working.
  - Custom launcher files are no longer hardcoded to use the game folder as their working directory.
    - This fixes Fast Rendering, which launches using a .bat in the `starsector-core` folder.
  - VRAM pie chart breaking after refreshing data.
  - Theme selection menu is no longer a textbox.
  - Mod icons that used vanilla icon paths weren't shown.
  - Ship names are now based on ship_data.csv, not .ship files.
  - When reading ships and weapons, column names are now trimmed of whitespace.
    - Fixes Mayasuran Navy ships not having the correct names due to the name column being ` name` instead of `name`.
- Changed
  - Cleaned up search bar positioning on Ships and Weapons Viewer pages.
  - CODEX_UNLOCKABLE ships are now hidden by default on the Ship Viewer.
  - Cleaned up the Filter UI (icon in top-left) on the Ships and Weapons Viewer pages.
  - Mac version now requires MacOS 13 (Ventura, released 2022).
  - Log now waits to load until after mods are loaded to hasten startup.
  - Some parts of the Ship and Weapon Viewer UI is persisted across restarts (buttons).
  - Sorting by mod name now uses an "intuitive" sort (e.g. 'a', ' x', 'Z') instead of Starsector's sort (e.g. '   x', 'Z', 'a').
    - Added a new column to the mod list to sort by mod load order.
  - Context menus (right-click menu) is now slightly prettier.
  - Cleaned up the "Clean up mods" dialog on Settings that lets you remove old versions of mods.
    - Defaults to not removing currently-enabled mods now.
  - More warnings around Direct Launch and how it might cause invisible ships on some PCs.
  - Ships, weapons, and portraits no longer automatically refresh in the background when mods are swapped/updated.
    - This is for performance reasons. Instead, each page has a manual Refresh button.
    - In the future, I plan to have the page refresh if needed when it's displayed.

# 1.2.3
- Fixed
    - Game Version misread as "9" when Fast Rendering is installed.
        - This was due to Fast Rendering changing the game file that TriOS was reading the version from.
    - Launch Precheck Failed dialog did not scroll if you had too many failures listed.
- Changed
    - Optimized loading of portraits.

# 1.2.2
- Added
  - Search bar for tips page.
  - Filter section for ships.
- Fixed
  - Ship Viewer: Sorting did not work correctly for columns with numbers.
- Changed
  - Set some scrollbars to always be visible.

# 1.2.1
- Fixed
  - Performance regression when enabling/disabling mods.
- Changed
  - Hide GraphicsLib images from the Portraits Viewer.

# 1.2.0
- Added
  - Ships Viewer
  - MacOS and Linux now show the current JRE and RAM allocation (when hovering the launch button).
  - Right-click option to force re-estimate mods in a group (e.g. all enabled).
  - Sort By options for the mods list on the Dashboard page.
  - Special VRAM Estimate handling for Illustrated Entities, which unloads textures when not in use.
  - Mods page: may now right-click on checked rows and choose to copy those mods to clipboard.
  - Weapons Viewer: may now click on image to open in Explorer, and right-click to open data folder (same as Ships Viewer grid).
  - Mods page: may now right-click on groups (e.g. Enabled, Disabled) and take bulk actions on them.
- Fixed
  - A mod archive (zip/rar/7z) without a root-level folder would be installed to /mods, rather than creating a subfolder.
    - Bug introduced in some recent version, it handled this correctly in the past.
  - Mods Grid: If two mod versions had the same Version Checker version but different mod_info.json versions, the "Click to use newer version" button could suggest updating to the wrong version.
  - Reordering columns on Mods/Weapons/Ships pages.
  - MacOS and Linux incorrectly showing warnings that the JRE wasn't supported.
  - Mods page: If a mod had a missing dependency, you couldn't disable it.
  - Mods page: Cleaned up warning outline colors and warning tooltip colors.
  - Date formats did not respect your locale.
- Changed
  - Greatly simplified GraphicsLib from VRAM estimation.
    - Not quite as accurate as before the GraphicsLib 1.12.0 update, but GraphicsLib uses far less VRAM now so it shouldn't be too far off.
    - With GraphicsLib dynamically unloading textures, estimating VRAM becomes complex.
  - Mods page: Split the changelogs & Version Checker icons part of the `Version` column into their own column and added sorting for it.
    - Sorting is, in order: has update, then no update but has changelog, then no update and no changelog, then doesn't support version checker.
  - Added "Show Enabled [Only]" to Weapons Viewer.
  - Updated to Flutter 3.32.2 and updated various dependencies.
  - "Update All" button now asks if you're sure if updating more than one mod, rather than 5+.
  - Added a mention on the Dashboard page that errors in the log don't mean there's a problem with the game or mods.
  - Further clarify that TriOS isn't needed to launch Starsector.
  - Removed warning from tooltip on Create Profile button that it would use the first versions of a mod that the save was made with, as Starsector now updates this version to the last one used.
  - The mod update tooltip is now more readable.
  - May now hit Enter to finish editing a profile name.
  - Mods page: When sorting by a column other than Name, mods will be secondarily-sorted alphabetically.

# 1.1.10
- Added
  - Enable/Disable All mods
    - Found in the new menu at the top-right of the Mods page.
  - Button to switch to the latest version of a mod if you're using an outdated one.
  - Button in Settings to hide the donation button.
  - Shortcut to open `settings.json`, found under Game Settings on Dashboard.
  - On log section of Dashboard, added explanatory tooltip and slight UI refresh.
- Fixed
  - Unreadable font color on "change version" button if multiple mods were enabled and lowest one was for wrong game version (thanks, SirHartley...)
  - Alignment of mod dependency buttons (thanks SirHartley!)
  - Window scaling not applying on load.
  - Mods with a Version Checker `modThreadId` in the format of `1234.0` was being read as `12340` (e.g. Detailed Combat Results).
  - Added game compatibility checks to more places that you can enable mods from.
  - If app was maximized on close, it would not be properly maximized when reopened.
  - Catalog didn't show loading indicator when the mod list was loading.
  - Fixed/reduced notification spam. No longer shows useless notifications for mods when you swap versions, and fixed dupes probably  (introduced last update I think).
  - Mods no longer disappear and reappear when enabling/disabling (introduced last update).
  - Reduced how often mods are reloaded from disk if there are many changes in a short time.
  - Sped up downloads from Bitbucket.
  - Launch button on dashboard now shows a warning if you have the wrong JRE selected, same as the toolbar launch button does.
- Changed
  - Clearer popup when there is an error installing a mod (usually happens when there is a Unicode character in the path).
  - Catalog items now indicate better that they may be clicked.
  - Improved changelog parsing, now highlights versions more reliably.
  - Changelogs are now fetched on program start.
  - Some settings files, like mod metadata and mod profiles, now have a backup (.bak) created on app launch.
  - Cleaned up Mods tab toolbar.
    - Removed the "Est. VRAM" button, since there are buttons on the mod groups (Enabled/Disable) now that do that.
  - New license (from GPLv3 to "usually not GPLv3"). 
  - Aligned versions on Mods page.

# 1.1.9
- Added
  - Editor for game FPS limit and vsync toggle.
  - Post-install validation to check that mod files were installed as expected.
- Fixed
  - Disabled semantics for Linux builds to prevent text input field freezes.
  - Restoring window position did not respect scaling.
  - Restoring window position did not remember your monitor.
  - Edge case where mods folder could be deleted.
    - A `mods/mod_info.json` file (directly in the mods folder) would be read as a mod. Deleting it would delete its parent folder, which would be `mods`.
- Changed
  - Mods Grid: Cut-off text now has a tooltip on hover.

# 1.1.8
- Fixed
  - Version Checker error for mods on Bitbucket, such as GraphicsLib and other Dark.Revenant mods.

# 1.1.7
- Added
  - Setting to scale TriOS larger or smaller.
- Fixed
  - Mods not switching to enabled or being deleted after installing a new version.
    - Only affected 7zip, not libarchive.

# 1.1.6
- Added
  - .webp icon support for mod icons.
- Fixed
  - Mods could sometimes be partially installed or split across two folders.
  - Empty folders left in `mods` folder (same root cause as partial install bug).
  - Mods unable to be installed if Starsector not on C: drive (or same as temp folder).
- Changed
  - Downloaded mod archives (zip/7z/rar) are now cleaned out of the OS's temp folder after being installed.

# 1.1.5
- Changed
  - Launcher icon now shows a warning if you have an unsupported JRE selected.
    - For example, if you have JRE 23/24 selected for Starsector 0.98a.

# 1.1.4
- Added
  - Catalog now shows the game version of a downloadable mod.
- Fixed
  - "File is being used by another process" error when installing mods sometimes.
  - Game version not being read correctly. (please let me know if this still happens)

# 1.1.3
- Added
  - VRAM Estimator can can now filter to only enabled mods.
- Fixed
  - Disabled JRE 23/24 for Starsector 0.98a.
    - Mikohime is not updated for it, breaks it, and is not needed because vanilla uses Java 17 now.
  - Downloads taking more than 30 seconds were getting messed up.
- Changed
  - A bit of UI polish to the VRAM Estimator page to bring it more in line with other pages.
- Fixed
  - Trailing comma in mod_info.json top-level object wouldn't load (e.g. Extra Skills mod).

# 1.1.2
- Fixed
  - Multiple versions of same mod showing in VRAM Estimator (since 1.1.0).
  - Unable to sort by VRAM on mods tab (since 1.0.0).

# 1.1.1
- Fixed
  - Some downloads very slow to start.
    - Fixed for certain sites (e.g. github) that don't require a slower method of getting file download info.

# 1.1.0 
- TriOS settings may be reset (sorry). Profiles are safe.
- Added
  - Tips manager.
    - View in-game tips by mod and select which ones to hide. 
  - Mods tab: May now group by Enabled (default), Mod Type, Game Version, and Author.
  - Support for MediaFire download links (thanks, AtlanticAccent & ChatGPT).
  - VRAM Estimator now shows the top 10 most "expensive" images per mod.
- Fixed
  - Searching on the Mods tab also filtered the Dashboard mods.
  - Search included some less relevant results and didn't include perfect matches (e.g. searching "iron shell" didn't show it, but "iron shel" did).
  - Mods tab performance improvement.
    - VRAM estimate was recalculated from cached data each time it was displayed. The sum is now cached.
  - Mod downloads not showing download progress. 
  - MacOS: Catalog WebView breaking everything and not loading. Now loads.
  - MacOS: 'New Mod' notification's Open button not working.
  - MacOS: Custom game executable not working right.
- Changed
  - 7zip is now the default compression library, rather than libarchive.
    - MacOS users won't need to install compression libraries manually anymore.
    - Weird Linux users (like those on Debian 12) will be able to use it (the build of libarchive in TriOS didn't support it).
    - There is an option to use libarchive if you want to, in Settings. If you need it, let me know, otherwise it'll be removed (a large amount of TriOS's filesize is libarchive).
  - Weapons tab: massively decreased RAM usage.
    - For my setup, with 4,514 weapons loaded, it went from using 820MB to using 195MB.
    - Accomplished by switching to my own grid implementation, which is the same as on the Mods tab.
    - Also added ability to group weapons by mod.
  - Removed "more tools" dropdown, now displays the tool icons directly on the toolbar.
  - VRAM Estimator performance improvement.
    - Analyzing perf showed that it was spending a ton of time creating relative file paths. Cached them.
    - Also removed multithreading.
    - Time to check GraphicsLib went from 5000ms to ~100ms.
  - Reduced chance of double-clicking "Update" of TriOS. 
  - Added quick button to estimate VRAM for a group of mods (e.g. all enabled).

# 1.0.6
- Fixed
  - JRE & RAM Settings dropdown error if Miko_R3.txt or Miko_R4.txt is missing.
  - Searching on the Mods tab also filtered the Dashboard mods.
- Changed
  - [Removed in 1.1.0 due to bugs] Cannot run multiple instances of TriOS anymore. Opening a second instance instead focuses the existing one (Windows and Linux).

# 1.0.5
- Added
  - Mute updates option for mods.
- Fixed
  -  Spawned java.exe processes would stay open.
    - These are used to detect whether Starsector is running.
  - TriOS changelog showing unreleased versions when it shouldn't.
  - Mod Catalog list performance improvements.
  - .dmp files being created every launch (some WebView library bug, fixed by updating it to a beta). 
  - Catalog browser scrolling too fast (also fixed by updating the library).
  - Set a limit on how much RAM the JRE version check uses (min 32mb, max 128mb).
    - This is the code that scans which JREs are present in the game folder and detects their version.
  - Linux: Show a message on the Catalog webview explaining that it's not supported.
    - The mod catalog itself still works, just not the webview.

# 1.0.4
- Added
  - New setting to override the path of the Starsector launcher. 
- Fixed
  - During onboarding, selecting your game folder using the dialog didn't actually select it.

# 1.0.3
- Added
  - Mods tab: right-click on a version number for a menu to recheck updates.
  - Mods tab: side panel now opens using a button, rather than a click on the mod row
  - Debug feature to update to a specific release.
- Fixed
  - All mods sometimes showing as not supporting Version Checker.
  - Changelogs not shown correctly for mods using Google Drive to host the text. 
  - Double scrollbar on Mods tab.
  - WebView not working because the data folder couldn't be accessed (showed a popup warning).
    - WebView data folder is now `C:\Users\%USERPROFLE%\AppData\Roaming\org.wisp\TriOS\EBWebView`.
    - If you logged in to the forum, you'll need to log in again.
  - Tall tooltips on Portraits Viewer.
  - App not checking correctly if game/mods folders exist in some cases.
  - Errors sent to Sentry not including my custom messages.
  - Mods tab: removed "Disable" option for already-disabled mods.
  - Linux & others probably: During onboarding, fixed selecting a game folder not actually selecting it.
  - Linux: fixed "Run as admin" always showing.
  - Linux: fixed "Open log folder" not working.
- Changed
  - Mods tab: Side panel now has a dedicated button to open it, rather than a single-click.

# 1.0.2
- Fixed
  - Crash on Mod Catalog for some Windows 10 users.
    - Hopefully.
  - Too-tall VRAM tooltip on Enabled/Disabled groups. 
  - Search on Dashboard not allowing typing properly.
  - Game version compatibility treating different RCs as different game versions.
  - No tooltip explaining why a mod missing a dependency cannot be enabled.

# 1.0.1
- Fixed
  - No/hidden scrollbars on mod grid.

# 1.0.0
- Added
  - **Onboarding** popup on first launch.
    - Prompts for game location and how many versions of each mod to keep.
    - Will reset your settings to default due to new settings format.
  - **Mod Catalog**
    - Browse & download mods from the Official Forum and the Unofficial Discord.
    - Same mods as here: https://starmodder2.pages.dev
  - **JRE 24** (by Himemi) download support.
  - **Mod Grid rewritten** from scratch.
    - Improved performance.
    - Saves column width, position, visibility, and sorting.
    - Switched to reuse my old SMOL code :)
  - **VRAM Estimator** polish
    - Now displayed on the Mods tab.
    - Now remembered across restarts.
    - You may now estimate one mod at a time.
    - Shows VRAM taken by your GraphicsLib settings for mods.
  - May now select outdated mods to be asked if you want to **force them to run** anyway.
    - Mods "updated" this way will show asterisks next to their version. Hover to see the original version.
    - Do this at your own risk! Mods sometimes work on a newer game version, and sometimes don't.
  - **Mass-enable/disable** mods, using control-click and shift-click to select mods.
    - Can also mass-force mods to work with the current Starsector version.
  - **Favorites** let you pin a mod on the Mods tab.
  - Mods can now be sorted by **"First Seen" or "Last Enabled"**.
    - This is the date the mod was first seen or enabled by TriOS, not when it was first installed.
  - May now **install a mod from folder**, not just from zip/7z/rar.
    - Either drag'n'drop a folder or select the `mod_info.json` file from the Add button.
  - **Tooltips are now more responsive** and have replaced most of the old, "standard" styled tooltips.
  - Setting to **disable "game is running"** check.
  - Warning for 2+ enabled mod folders for the same mod.
- Fixed
  - Mod grid no longer resets itself constantly.
    - e.g. sorting now works.
  - Mod download notification url can't show more than 3 lines anymore.
  - Creating a new mod profile now uses your current mods.
  - TriOS update notification shows download size before downloading and doesn't endlessly animate.
  - Delete Mods not working.
  - Logfile not properly rolling over at 25MB until app restart.
  - Mods folder path used `/` instead of `\`.
  - Launch precheck no longer full height.
  - Version checker errors now have a capped height.
  - MacOS running the game when clicking "Open Game Folder".
  - On settings page, game folder and mods folder paths had opposite-facing slashes and it was awful.
- Changed
  - Note: TriOS settings have been reset due to a new format. 
    - Mod profiles should be fine. 
  - "Launch" button now reacts to clicks a bit faster and is more clear that the game's running.
  - Mod Audit Log on Profiles page is now persisted across restarts.
  - Starsector log shown on the Dashboard now automatically refreshes when the game closes.
    - And shows when it was last refreshed.
  - Slightly faster + more reliable VRAM checker thanks to @deliagwath.
    - No longer re-parsing `mod_info.json` files every time.
  - TriOS log button now opens folder instead of file.
  - Tooltip border uses a theme color.
  - Removed sticky headers, as they had some bugs I couldn't fix.
  - Moved "Disable" button to the top of the dropdown.
  - Removed auto-update setting in order to prevent potential crash loops.
  - Tons of other small UI fixes and tweaks.

# 0.3.4
- Added
  - **Weapon browser** (in Toolbox dropdown).
    - Includes spoilers for modded weapons!
- Fixed
  - `__MACOSX` folders breaking mod installs.
    - e.g. Diktat Enhancement.
  - More Google Drive handling fixes
    - Thank you to @DRE4DNOUGHT for all these bug reports!
  - Mod installs sometimes failing if they required user input (dialog window) and took a long time.
    - e.g. AotD or any other mod that uses google drive.

# 0.3.3
- Added
  - Now checks if the game is running and disables mod changes through TriOS.
  - Setting to switch to a newly updated version of a mod automatically.
- Fixed
  - Some Google Drive downloads not working (if they didn't link directly to the download).
- Changed
  - Downloads now show up immediately when clicked.
    - Before, it would wait until it retrieved the file name, which in the case of Google Drive, could take a while.
  - Combined two http calls into one (get file name + check if there is a file to download).
    - Should slightly speed up download of mods that use Google Drive (e.g. AotD).
  - Now reads the game's version directly from `starfarer_obf.jar`, rather than from your log file.
    - This fixes rare cases where the logfile has a different version than the game (e.g. right after updating), or has none (e.g. right after installing).

# 0.3.2
- Fixed
  - Removed "work in progress" tooltip on Mod Profiles tab.

# 0.3.1
- Fixed 
  - Forgot to enable Mod Profiles.

# 0.3.0
- Added
  - **Mod Profiles**
  - Tooltip when launching game showing version, Java version, and RAM assigned.
  - "Dependents" in the side panel now shows any specific version wanted.
  - Installing a zip with multiple mods inside now shows the paths of each detected mod to make it easier to figure out which one you want.
- Fixed
  - Timeout when checking for mod updates in some cases (tons of mods, slow PC, spotty internet).
    - TriOS now has a max of 10 API requests active at a time, rather than sending one per mod all at once.
    - Switched to a new HTTP client (wrapper around the native one), so let me know if network calls regress.
    - New setting to control this added to Settings page.
  - "Cannot write to vmparams file Miko_R3.txt" error when not using JRE 23.
  - Mod version dropdowns sometimes breaking.
    - Caused by dirty state and equality comparison comparing the whole object. Now compares just ids.
- Changed
  - Roboto as default text theme again, instead of Ibm Plex Sans.
    - It's clearer at small sizes.

# 0.2.7
- Added
  - Option to never rename mod folders (requested by Nissa).
    - CAUTION: You probably don't want to use this. If you install a new mod version and there's a folder name conflict, it'll overwrite data.
    - The UI for is it pretty dirty, will change it to a dropdown menu later.
    - Help I can't stop playing Satisfactory.
- Fixed
  - TriOS logfile button not working.
  - Starsector logfile button not working.
  - No longer warned if you have a newer dependency than a mod wants.
    - e.g. If a mod requires MagicLib 1.0.0 and you have 1.1.0, it will no longer warn you.
  - When installing a mod update, no longer overwrites previous version if "Rename all mod folders" is unchecked and previous version folder name has its name set by TriOS.
    - e.g. If you have a folder `Tahlan Shipworks-1.2.3` and update to a new version of Tahlan, it would put the new version in `Tahlan Shipworks-1.2.3` and delete the actual 1.2.3.
    - Now, if this is detected, it uses whatever the new version's folder is in the .zip file (e.g. `Tahlan Shipworks`) and doesn't change the older version.

# 0.2.6
- Fixed
  - Mod Profiles tab being accidentally enabled. The feature isn't ready yet.

# 0.2.5
- Added
  - Launch precheck now warns about mods incompatible with the current game version.
    - It also gives you a button to force-update their game version. 
- Fixed
  - Launch precheck warned about dependencies because of different versions that were still probably compatible.
    - Now only warns if there's a more serious version mismatch (and the dependency requires a specific version).
    - For example, if a mod requires MagicLib 1.0.0 and you have 1.0.1, it won't warn you, but if you only have 0.9.9, it will.

# 0.2.4
- Changed
  - May now bypass the launcher precheck, or turn it off in Settings.

# 0.2.3
- Added
  - If a dependency is missing, a button with a fix appears.
    - If dependency is disabled, button enables it.
    - If not found, searches Google for it.
    - **No longer automatically enables dependencies nor disables mods with unmet dependencies.**
- Fixed
  - Delete now tries to permanently delete if moving to Trash/Recycle Bin fails.
  - Game launch precheck didn't seem to be working.
- Changed
  - "Admin required" warning now shows a bit more info about what the issue is.

# 0.2.2
- Fixed
  - Crash introduced in 0.2.0 that could happen if an invalid tab was selected.
  
# 0.2.1
- Added
  - **Self-update for Linux and MacOS**.
    - MacOS doesn't automatically restart after updating.
  - When running as Admin, shows a shield icon in the toolbar notifying you that drag'n'drop won't work.
- Fixed
  - Scanner for mod changes on disk broke sometimes when a file was deleted.
- Changed
  - Moved VRAM and Portraits tools into a new dropdown menu to save space on the toolbar.

# 0.2.0
- Added
  - **Retain last N versions** of a mod.
    - Keep only the latest version of a mod by setting this to 1.
  - Option to keep the **same folder name when updating** a mod.
    - This is the new default. It is useful for modders who create a dependency on a folder path and don't want that path to change. 
- Fixed
  - Self-update failed if there were any non-ASCII characters in the TriOS or temp folder paths.
    - The Windows self-updater now works completely differently, doing an in-place update with no .bat script.
    - Windows, you so crazy.
- Changed
  - Incompatible mods are now dimmed on the Dashboard.
  - Tab bar cleanup. More compact, **icons won't be cut off** if narrow, Settings moved again.
  - Settings page always shows the scrollbar to make it more obvious that there are more settings.
  - Deleting a mod now sends it to the recycling bin/trash, rather than permanently deleting it.
  - Added timer to error logging so duplicate errors don't eat my quota.

# 0.1.10
- Fixed
  - RAM changer error if current RAM is set to an invalid number.
  - More rare/internal error fixes.
- Changed
  - White flashbang on startup is now black.
  - Cleaner error messages when a download fails.

# 0.1.9
- Added
  - Troubleshooting option to redownload and reinstall a mod, if direct download is supported.
  - Prettified tooltips if mod has an icon.
- Fixed
  - Non-ASCII characters in file paths causing mod installation to fail.
  - Another source of error spam, hopefully.
- Changed
  - Dashboard mod listing now shows versions on the right, making the mod name easier to read.

# 0.1.8
- Added
  - Mod Audit Log in the Profiles tab shows when mods are enabled/disabled and why.
  - "I don't believe you" option for if the TriOS self-updater says there's no update but you know there is.
  - Context menu option to change mod version on the Dashboard tab.
- Fixed
  - Version Checker updates failing if there was a certificate error (specifically sc2mafia.com).
  - When installing a new version of a mod while another version was enabled, both would end up enabled.
    - Now, the newly installed one will be disabled (unless you select Enable on the notification that appears).
  - If a file failed to extract, the mod install wouldn't fail and you'd have to check the log to know some file was missed.
    - Now, a dialog will appear with the error message as well as buttons to open the folders for manual install.
- Changed
  - Shiny new version comparison algorithm that takes into account dev/alpha/beta/rc, plus a ton of weird edge cases modders love putting in.
    - Nes and Timid, wtf.
  - When a mod is disabled, now sets all mod info files to `mod_info.json` instead of `mod_info.json.disabled`.
    - This improves compatibility with MOSS and manual mod management.
    - The only time `mod_info.json.disabled` is needed is when you want to enable one version and you have others installed.
  - Mod details panel is now cooler looking for mods with icons.

# 0.1.7
- Added
  - New prerelease update channel.
    - Updates will go to the prerelease channel first, then to the stable channel after.
    - You can switch between channels in the Settings page.
    - This lets me test bug fixes and hopefully catch catastrophic bugs early.
  - More info shown in the install dialog, now shows all mod_info.json info.
- Fixed
  - Maybe fixed a crash due to Chipper's parsing thread and the UI thread fighting over the same file.
  - Mod ending up disabled after updating and enabling them.
  - Version checker wasn't ignoring mods without a .version file, so if it misidentified the highest version of a mod, which didn't have a .version file, it wouldn't look for a different version with one.
    - tldr: version checking is more reliable for certain weird cases.
  - Mods showing enabled in the Dashboard modlist even when disabled (happened when enabled in `enabled_mods.json` but the mod info file was `mod_info.json.disabled`).
- Changed
  - Condensed toolbar, which was getting bloated.
  - Renamed log file to `TriOS-log.log` instead of `latest.log`.
    - (will show up as only `TriOS-log` if you have file extensions hidden, which is the Windows default)

# 0.1.6
- Added
  - More info shown in the the install dialog, now shows all mod_info.json info.
- Fixed
  - Some logspam that's blowing up my error reporting data quota.

# 0.1.5
- Added
  - "Delete Mod" context menu item.
  - "Edit mod_info.json" context menu item.
  - "Open Folder" menu item now shows all versions installed.
  - "Dependents" info in the mod details panel, showing which mods depend on the selected mod.
  - About page on toolbar.
  - Shortcut to open Starsector folder on toolbar, which is getting a little crowded (but moved JRE tab off the toolbar, see below).
- Fixed
  - Chipper log viewer not correctly condensing consecutive lines.
  - MacOS LibArchive path (i.e. MacOS should work now).
  - MacOS grey screen if unable to create log file.
    - Now falls back to only console output if cannot create log file.
    - Also, now uses AppData on Windows and Library/Application Support on MacOS for the log file.
      - This avoids permissions issues to create the log file.
  - Freeze+crash when installing mods and the dialog came up (either multiple mods at once or reinstalling a mod).
  - Grey screen if using an old TriOS version after using a newer one that added a new setting.
    - Will reset settings to default if this happens, after making a backup.
  - Mod grid showed mods as Enabled incorrectly sometimes.
    - The "enabled" checked `enabled_mods.json`, but didn't check whether TriOS disabled the `mod_info.json` file.
  - Force Game Version didn't work for mods that were disabled and had multiple versions (i.e. had `mod_info.json.disabled-by-TriOS`).
  - Incorrect sorting in same cases (e.g. LazyLib `2.0` and `2.0b`).
    - Now sorts using `.version` file first, then by `mod_info.json`'s version with everything but numbers and periods removed, and finally by `mod_info.json`'s version without anything removed.
  - Toolbar icons needing to be scrolled to unnecessarily.
- Changed
  - Moved the JRE tab into the Dashboard.
  - Mods tab: in the version selector, `versions are a different color if they are for a different version of the game.`
  - Disabled mods with multiple versions will now use `mod_info.json.disabled` instead of `mod_info.json.disabled-by-TriOS`.
    - It's less obvious now why it's called `.disabled`, but it makes it cross-compatible with SMOL.
  - "Skip Game Launcher" is now disabled by default, since it can cause very weird issues.
    - e.g. zoomed-in combat, no Windows title bar, invisible ships.
  - Improved toolbar icons for game folder, changelog, and log file.

# 0.1.4
- Added
  - Drag'n'drop now supports urls. Drag a url from your browser and it'll download and install the mod.
- Fixed
  - (Hopefully fixed) Self-update and installing mods not working for some users 
    - Error mentioned system32, I swear that's some null fallback path, I don't touch that.
  - Notification timers resetting.
  - Notifications could time out when still downloading a mod.

# 0.1.3
- Fixed
  - Internal error when switching from JRE 23 to any other.
  - "Admin permission required" warning if not using JRE 23.
    - And added more info about what the issue is if the warning does appear.
- Changed
  - Settings page is now scrollable.
  - Polished "Debugging" section in Settings a little.

# 0.1.2
- Fixed
  - Bugs where sometimes UI wouldn't update after changing out a mod  (found using error reporting).
  - Instance of launcher breaking if unable to read default game settings from registry (found using error reporting).
  - Portrait Viewer: Error if unable to get image size (found using error reporting).

# 0.1.1
- Fixed
  - Notifications defaulting to 7000 seconds instead of 7 seconds.

# 0.1.0

- Added
    - Opt-in crash & error reporting.
        - Not enabled by default.
        - No personal data is sent. No IP address, no language/timezone, no PC name, nothing.
        - Example of the report I see: https://i.imgur.com/k9E6zxO.png.
        - Generates a random id for you, so I can tell if 10 of the same error is from 10 people or 1 person.
        - This will help me find bugs that may otherwise not get reported.
    - Changelog viewer, for mods that include a link to a changelog in their .version files.
    - When a mod is added, shows a notification allowing you to enable it.
        - Bonus: if the mod has an icon, the notification is themed (lol).
    - Portrait Viewer. 
      - Can't yet change portraits; decided to work on Mod Profiles next instead of finishing this.
    - Added write permission check for vmparams.
- Fixed
    - Dashboard: Hide the Updates section if there aren't any updates.
    - Chipper: Handled error if a folder is dropped instead of a file.
    - When updating a mod, the new version is no longer automatically enabled.
        - Click "Enable" in the notification that appears.
        - This is to allow you to update a mod but still decide whether to use the update (it may be save-breaking).
    - Hide the "Skip Game Launcher" option if using JRE 23 (thanks Zon).
    - Checks for when a mod is "enabled" in `enabled_mods.json` but the mod doesn't actually exist anymore.
    - Checks to ensure sliders on Settings page can't break the page if value is invalid.
- Changed
  - Notifications disappear after a configurable amount of time.
  - Dashboard: "Copy mod info" now only copies enabled mods, and they are sorted by name.

# 0.0.58

- Added
    - Search box to filter mods.
    - "Skip Game Launcher" option in the Dashboard.
        - Enabled by default, disable it to act like double-clicking Starsector.exe.
    - "Add Mod(s)" button on Mods tab.
- Fixed
    - Unable to install mods with tabs in the mod_info.json file (e.g. VIC).
    - "Add Mods" button didn't work if you selected more than one mod.
    - If you unplug a monitor and TriOS was on that monitor, it'll now switch to another plugged-in monitor.
    - Mod folder names had the last character removed (e.g.`LunaLi-1.0.0`).
    - Some light theme fixes.
- Changed
    - Dashboard: tooltip moved to top-left of cursor to avoid it hiding the mod list so much.
    - Now caches icon paths, should be a little faster when scrolling mods.

# 0.0.57

- Fixed
    - Broken Mods tab (grey screen).
    - YOU WERE SEEING THE WRONG THEME THIS WHOLE TIME?!
        - Toolbar icons are now aligned properly and other little UI things now look the way I've been seeing them this whole time.
    - First install now sets the mods folder correctly.
- Changed
    - Checks for mod folder changes every 15 seconds instead of every 5.
        - Always checks whenever TriOS is re-focused (i.e. you switch back to it).

# 0.0.56

- Fixed
    - Mods tab: Enabled/Disabled groups not expanding/collapsing on click.

# 0.0.55

- Added
    - JRE 23: May now hide the console window.
    - Mods tab: Enabled and Disabled mod categories.
    - Mods tab: More info on the side panel for mods.
    - Dashboard: Shows mods folder and current JRE below the Launch button.
- Fixed
    - Various tiny UI fixes.
- Changed
    - Mods tab: is quicker to load after the first time.
    - Hid unusable launch settings on Dashboard if using JRE 23.

# 0.0.54

- Fixed
    - Mod grid showing wrong mod info for many columns.

# 0.0.53

- Added
    - On first run, uses your most recent Starsector install instead of the default install location.
    - Mod grid now shows more info at once and has more column features (move columns, filter, hide, etc).
    - **The grid column controls are still a little janky and don't yet persist between restarts.**
- Fixed
    - Tooltips going off-screen.
    - Letters in mod versions are no longer ignored by Version Checker.
    - Dashboard: First mod in "Updates" wasn't shown.
    - Changing game path via filepicker changes text field.
    - Unable to install (certain?) mods due to "Invalid value: Not in inclusive range" error.
    - Unable to update mods on Bitbucket due to it 403ing when asked if a file exists to download.
    - Update All Mods confirmation prompt always said you have 0 mods.
- Changed
    - Can select text in the mod details panel.
    - Clearer errors when Version Checker fails.
    - Always show the Version Checker remote (online) url in tooltips.

# 0.0.52

- Added
    - Mods tab: side panel to display mod info.
- Fixed
    - JRE manager failing if JRE 23 isn't present.
- Changed
    - Limit changelog to not show unreleased versions (except when viewed from self-update notification).

# 0.0.51

- Fixed
    - Self-update toast didn't display.

# 0.0.50

(pulled in mins due to self-update bug)

- Added
    - Hide mod updates button.
    - Changelog viewer.
- Fixed
    - Enabling not-latest dependencies or ones for incompatible game versions.
    - Mod update count was wrong.
    - Version Checker was based on which version of a mod was enabled instead of the highest version you have.
- Changed
    - Show Mod Info menu item now shows all versions and is prettier.
