# Mod install: wide pass, 2026-11-18

- TriOS: 1.8.0-preview02, commit 1599b5e5 plus the uncommitted mod install changes in the working tree
- Sandbox: `smoke.sh sandbox <box> --game "C:/Program Files (x86)/Fractal Softworks/Starsector" --mod lw_lazylib`
- Test: `integration_test/mod_install_blind_test.dart`
- Who ran it: Claude, without reading the earlier mod install reports first

## Summary

47 install scenarios ran in the real app, built the way users install mods: drag-and-drop of archives, folders and loose files, Add Mod(s) with a picked `mod_info.json`, and download links served from this computer. Nothing was lost or damaged in any scenario. No temporary folders were left behind, no mod was listed twice, and every source the user dropped was left as it was. 10 problems were found. Two are worth fixing soon (P1, P2). The rest are smaller wording, layout or design questions.

How the test starts installs: the real file picker and real OS drag-and-drop can't be driven by the harness. The test calls the same code that `drag_drop_handler.dart`, `add_new_mods_button.dart` and `downloadAndInstallMod` call. Everything after that point is the real app.

## Problems found

### P1 Replacing a mod while one of its files is open gives a generic error with a raw Windows message

- Kind: bug, wrong text
- Check: B-39
- Steps:
  1. Have Yankee 1.0 installed. Hold one of its files open the way Java does (read and write allowed, delete not allowed). This is what happens when the game is running.
  2. Drop a Yankee 1.0 archive and tick "Replace all already-present mods".
- Expected: a message that says a file in the mod is in use, probably by the game, and to close the game and try again.
- Got: "Error. There was an error while installing. Please install the mod manually. Check the TriOS logs for more information." Below that: `PathAccessException: Rename failed, path = '...\mods\Yankee-1.0' (OS Error: Access is denied, errno = 5)`. Installing by hand would fail the same way while the file is open. The good part: the old copy was left whole (6 files) and nothing was half-replaced.
- Where in the code: the log line "Unable to move ... aside to replace it" in the batch install code.

### P2 Corrupt and password-protected archives show raw 7-Zip output

- Kind: wrong text
- Check: B-08, B-11
- Steps: drop a `.zip` that is random bytes, or a `.7z` with a password.
- Expected: one line, such as "This file is not a valid archive." or "This archive has a password."
- Got: about eight lines of 7-Zip error output with full file paths, in orange. The useful sentence ("The file does not appear to be a valid archive." / "The archive is password-protected.") is the last line. TriOS also logs an error for each ("Error scanning source ..."), which goes to Sentry for a user mistake.

### P3 A dropped folder with no mod in it has no name in the error list

- Kind: looks wrong
- Check: B-31
- Steps: drop a folder that holds only text files.
- Expected: the row names the folder, as archive rows name the file.
- Got: the row under "Couldn't be installed:" shows only "No mod_info.json found in source", with no name above it.

### P4 Dropping a `mod_info.json` file fails, but picking it with Add Mod(s) works

- Kind: bug
- Check: B-34, B-35
- Steps: drag a mod's `mod_info.json` file onto TriOS.
- Expected: the mod in that folder installs, the same as picking that file in Add Mod(s).
- Got: "Couldn't install this file. mod_info.json: Not a supported archive format." Add Mod(s) with the same file installs the mod.
- Where in the code: `_handleDroppedModFilesAndFolders` in `lib/trios/drag_drop_handler.dart` sends every file to the archive path. `add_new_mods_button.dart` checks for `mod_info.json` first.

### P5 The same archive dropped twice quickly installs twice, and the popup lists it twice

- Kind: design question
- Check: B-26
- Steps: drop `Sierra-1.0.zip`, then drop it again a moment later.
- Expected: either the second drop is ignored, or it asks "already installed" the way B-22 does.
- Got: no question. The second install moved the first copy aside and replaced it. The "Mods installed" popup lists "Sierra 1.0" twice. The end result is correct: one copy, all 802 files.

### P6 A mod that carries an old backup copy of itself installs both by default

- Kind: design question
- Check: B-18
- Steps: drop `Oscar-2.0.zip`, which holds `Oscar/mod_info.json` (2.0) and `Oscar/backup/Oscar-old/mod_info.json` (1.0).
- Got: "Install 2 of 2 mods", both ticked. Pressing Install adds Oscar 1.0 and Oscar 2.0. A user who doesn't read the paths ends up with a stray old version.
- Question: should a `mod_info.json` that sits inside another mod's folder be left unticked, or not offered?

### P7 Failed downloads showed nothing on screen

- Kind: design question (not fully checked)
- Check: B-42, B-43
- Steps: start a download from a link that gives a 404, and one that gives a web page.
- Got: TriOS works out the right reason ("There is no file at this link (HTTP 404)..." and "This link is to a website or folder, not a mod file...") and stores it on the download. In the pictures taken 2 seconds later there is no dialog and no failure row in the "Mods installed" popup. I did not open the activity panel, so the message may be there. Someone should check that a failed download is visible without hunting for it.

### P8 Reinstalling the same version opens a dialog titled "Install 0 of 1 mods"

- Kind: wrong text
- Check: B-22, B-38, B-39
- Got: title "Install 0 of 1 mods", with nothing ticked and a disabled button reading "No mods selected". The user has to tick the mod or "Replace all already-present mods". The behaviour is safe. The title reads oddly. The error-only version of this dialog (B-07 and others) also keeps the disabled "No mods selected" button next to Cancel, where one "Close" button would do.

### P9 The "mod_info.json" hover popup on install cards shows TriOS's own fields

- Kind: looks wrong
- Check: seen in the B-18, B-33 and B-36 pictures
- Got: hovering a card in the install dialog shows a popup titled "mod_info.json". It shows TriOS's parsed copy of the file, with fields the file doesn't have (`"isUtility": false`, `"originalGameVersion": null`, `"sortString": null`), not the file itself.

### P10 Folder drops show the full path, cut off

- Kind: looks wrong
- Check: B-30, B-32, B-33
- Got: install cards for folders show the absolute path (`C:\Users\...\AppData\Local\Temp\...`), cut off before the part that matters. Cards for archives show the short path inside the archive (`Pack\Golf\mod_info.json`).

## Results

| ID | What | Result | Note |
|---|---|---|---|
| B-01 | zip, mod in one top folder | pass | installed as `Alpha-1.0`, no dialog |
| B-02 | 7z | pass | |
| B-03 | zip with `mod_info.json` at the root | pass | folder named `Charlie-1.0` |
| B-04 | zip with a wrapper folder and a readme | pass | `mod_info.json` ends up directly in the mod folder |
| B-05 | zip made on a Mac (`__MACOSX`, `.DS_Store`) | pass | the junk folder is not installed as a mod |
| B-06 | modpack zip with three mods | pass | "Install 3 of 3 mods", all three installed |
| B-07 | zip with no mod | pass | clear message |
| B-08 | corrupt zip | fail | P2 |
| B-09 | text file | pass | "Not a supported archive format" |
| B-10 | empty zip | pass | |
| B-11 | password-protected 7z | fail | P2 |
| B-12 | Russian and emoji names, accented author | pass | folder `Мод ✨ Café-1.0`, Russian file name kept |
| B-13 | `#` comments and a trailing comma | pass | |
| B-13b | `//` comments inside the braces | pass | refused. The game's own reader (old org.json, `#` stripped first) also refuses these, so this matches the game |
| B-13c | unquoted key | pass | installed. No real mod in the game folder uses one |
| B-14 | broken `mod_info.json` | pass | "Could not parse any mod_info.json in source" |
| B-15 | `mod_info.json` with no id | pass | same message. Could say what is missing |
| B-16 | version as major/minor/patch | pass | `Mike-2.1.c` |
| B-17 | paths over 260 characters | pass | all 7 files installed |
| B-18 | mod with a backup copy inside | fail | P6 |
| B-19 | zip holding a 7z of the mod | pass | "No mod_info.json found". Could hint at the archive inside |
| B-20 | 3000 files | pass | about 4 seconds |
| B-21 | real mod (AashPad) zipped from the game folder | pass | same file count as the original |
| B-21b | real mod (Epitaph Frost) with `//` lines after the closing brace | pass | |
| B-22 | same mod and version again | fail | P8. Safe: nothing changes unless the user ticks |
| B-23 | enabled mod gets a newer version | pass | both kept, 1.1 becomes the enabled one |
| B-24 | enabled mod gets an older version | pass | 1.1 stays enabled, 0.9 added |
| B-25 | two versions of one mod in one drop | pass | both offered, both installed |
| B-26 | same archive dropped twice quickly | fail | P5 |
| B-27 | different mod packed in a folder whose name is taken | pass | installed as `Tango-1.0`. Alpha untouched |
| B-28 | new version with a changed id | pass | installed beside the old one, no question |
| B-28b | same, while the old one is enabled | pass | old stays enabled, new one disabled. The id-change question is only for the Update button (`mod_id_change.dart`), so this is by design |
| B-29 | drop a mod folder | pass | source folder untouched |
| B-30 | drop a folder holding two mods | pass | P10 for the paths shown |
| B-31 | drop a folder with no mod | fail | P3 |
| B-32 | drop a mod that is already in the mods folder, replace | pass | all files still there |
| B-33 | drop the mods folder itself | pass | lists all 29 as already installed, nothing ticked. Cancel does nothing |
| B-34 | drop a loose `mod_info.json` | fail | P4 |
| B-35 | Add Mod(s) with a picked `mod_info.json` | pass | |
| B-36 | Cancel on a modpack dialog | pass | nothing installed, install list cleared |
| B-37 | second drop while the first dialog is open | pass | the second mod waits as "Queued", then installs after the first dialog is answered |
| B-38 | replace a mod whose files are read-only | pass | replaced, new file count |
| B-39 | replace a mod while a file in it is open | fail | P1 |
| B-40 | download with a file name header | pass | |
| B-41 | download with no file name header, query string in the link | pass | |
| B-42 | download link that gives a 404 | not checked | P7 |
| B-43 | download link that gives a web page | not checked | P7 |

## Not covered

- The real Windows file picker and real drag-and-drop from Explorer. The test calls the same code those call.
- `.rar` archives. 7-Zip can't make one to test with.
- Catalog, version checker and forum downloads from real sites. These need a go-ahead.
- The game actually running. An open file handle stood in for it.
- A full disk, a mods folder TriOS can't write to, and a download that drops partway.
- "Install with TriOS" links. They change the user's real link handler.

## Notes for the test harness

- `find.byType(Dialog)` matched nothing in this test, though the app's dialogs contain a `Dialog` widget. Matching on `runtimeType.toString()` works. The cause wasn't found.
- A test that writes paths longer than 260 characters into the sandbox breaks `smoke.sh sandbox` and `destroy`: Dart can't list those folders. The test now deletes them itself with `robocopy /MIR`.
