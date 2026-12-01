# Mod install edge cases: QA pass, 2026-11-17

- TriOS: 1599b5e5, plus the uncommitted install changes in the working tree (seven_zip.dart, mod_manager_logic.dart, batch installation, error dialog)
- Sandbox: `smoke.sh sandbox <box> --game "<game folder>" --mod lw_lazylib`
- Scripted test: `integration_test/mod_install_edge_test.dart` (new), run twice with the same result
- Who ran it: Claude

This is not a full pass of the "Mod install" area. It covers installing from local archives and folders only. Downloads, "Install with TriOS" links and drag-and-drop were not run. There is no plan for this area yet, so the checks are named by their test step.

## Summary

The existing `integration_test/mod_install_test.dart` was also run on a fresh sandbox: 17 of 17 steps pass.

The new test has 28 steps: 17 pass, 11 fail. The 11 failures come from 9 problems. Six of them lose or damage a mod that was already installed. All six only happen in unusual situations, but each one fails without warning the user that their old copy is gone.

## Problems found

### P1 Replacing a mod deletes the old copy before the new one is unpacked

- Kind: bug
- Check: "replacing a mod with a damaged copy keeps the old copy"
- Steps: 1. Install Same V 1.0 and enable it. 2. Install a damaged archive of Same V 1.0. 3. Tick "Replace all already-present mods", click Install.
- Expected: an error, and Same V 1.0 still installed and enabled.
- Got: an error, and Same V is gone from the mods folder (it is in the Recycle Bin). `enabled_mods.json` still lists it, so the game will be asked to load a mod that is not there.
- Where in the code: `lib/mod_manager/batch_installation/batch_installation_notifier.dart:456`. The old folder is sent to the Recycle Bin before `installMod` runs.

### P2 Installing a mod folder from the mods folder itself deletes it

- Kind: bug
- Check: "installing a mod folder that is already in the mods folder"
- Steps: 1. Install Self Mod 1.0. 2. Install the folder `mods/Self Mod-1.0` (as if dragged from Explorer onto TriOS). 3. Tick "Replace all already-present mods", click Install.
- Expected: nothing changes, or TriOS says the mod is already there.
- Got: "PathNotFoundException: Directory listing failed". The mod is gone. TriOS sent the folder to the Recycle Bin, then tried to copy from it.
- Where in the code: same line as P1. The source and the folder being replaced are the same folder.

### P3 A different mod with the same name and version goes into the first mod's folder

- Kind: bug
- Checks: "two different mods with the same name and version", "two different mods with the same name in one batch"
- Steps: 1. Install mod `edge_twin_a`, name "Twin", version 1.0. 2. Install mod `edge_twin_b`, also named "Twin" 1.0.
- Expected: two folders, one per mod.
- Got: one folder, `Twin-1.0`. It has the second mod's `mod_info.json` and files from both mods. The first mod is no longer installed. No question, no warning. With both in one batch, the install dialog shows two identical "Clash v1.0" rows with nothing to tell them apart, and the result is the same.
- Where in the code: `lib/mod_manager/mod_manager_logic.dart:256` (`installMod`). Nothing checks whether the target folder already holds a different mod.

### P4 A file held open by another program leaves the old copy half deleted

- Kind: bug
- Check: "replacing a mod while the game has one of its files open"
- Steps: 1. Install Locked 1.0 (31 files). 2. Hold one of its files open, as the game does with a loaded jar. 3. Install Locked 1.0 again with "Replace" ticked.
- Expected: an error, and the old copy whole.
- Got: an error ("The process cannot access the file"), and the old copy has 24 of its 31 files. TriOS still lists it as installed.
- Where in the code: `lib/utils/platform_specific.dart:94`. When the Recycle Bin move fails, `deleteSync(recursive: true)` deletes files until it reaches the open one.

### P5 Keeping the folder name, an update while a file is open splits the old version in two

- Kind: bug
- Check: "keeping the folder name, an update while a file is open"
- Steps: 1. Set folder naming to "keep the highest version's folder name". 2. Install Held 1.0 (31 files) into `Held`. 3. Hold one file open. 4. Install Held 2.0.
- Expected: an error, and Held 1.0 whole in one folder.
- Got: an error. Held 1.0 is now split: 24 files stay in `Held`, 8 files are in `Held-1.0` with no `mod_info.json`. The open file is in both, because it was copied but could not be deleted.
- Where in the code: `lib/mod_manager/mod_manager_logic.dart:163` and `:170`. The file-by-file move stops part way and rethrows, with no move back.

### P6 Keeping the folder name, two updates in one batch: one fails

- Kind: bug
- Check: "keeping the folder name, two updates in one batch"
- Steps: 1. Same folder setting as P5. 2. Install Race 1.0 into `Race`. 3. Install Race 2.0 and Race 3.0 together.
- Expected: 1.0, 2.0 and 3.0 installed, 3.0 in `Race`.
- Got: 3.0 fails with "Directory listing failed ... Race\*". 2.0 ends up in `Race`, 1.0 in `Race-1.0`, 3.0 nowhere.
- Where in the code: `lib/mod_manager/batch_installation/batch_installation_notifier.dart:438`. Each install in the batch decides its folder from the mod list as it was before the batch, so both updates try to move 1.0 out of `Race` and both aim for `Race`.

### P7 Installing an older version switches the enabled mod to it

- Kind: design question
- Check: "installing an older version leaves the newer one enabled"
- Steps: 1. Install Down 2.0 and enable it. 2. Install Down 1.0.
- Expected (my assumption): 2.0 stays enabled, 1.0 is kept beside it.
- Got: 1.0 is enabled and 2.0 is turned off. The setting is "switch to the new version if it was enabled", and it treats any version just installed as "new", even an older one.
- Where in the code: `lib/mod_manager/batch_installation/batch_installation_notifier.dart:654`.

### P8 A mod_info.json with no name gives a folder called "null-1.0"

- Kind: bug (small)
- Check: "a mod_info.json with no name"
- Got: the mod installs into `mods/null-1.0`. The mod list shows "(no name)", which is fine.
- Where in the code: `lib/models/mod_variant.dart:113`. `modInfo.name?.take(100)` is put into a string, so a missing name becomes "null".

### P9 enabled_mods.json lists a mod that is not installed

- Kind: bug (follows from P1)
- Check: "one enabled mod_info.json per enabled mod after all this"
- Got: after P1, `enabled_mods.json` still has `edge_samev`.

## Fixes, same day

After the fixes the new test passes 27 of 27 steps. The table below is the run before the fixes.

- P1, P2, P4, P9: replacing a mod moves the installed copy into `mods/.trios-replacing` first, and sends it to the Recycle Bin only once the new copy is in. If the install fails, the old copy goes back. If the old copy can't be moved (a file is open), the install stops with an error and nothing changes. A folder source that is the installed folder itself is left alone.
- P3: a mod goes into "Name-1.0 (2)" when "Name-1.0" already holds a different mod, or another install in the same batch is writing to it. A file in the way gets the same treatment, so "Blocked Mod" now installs instead of failing. A folder of the same mod is still used, so "never change folder names" still unpacks an update over the old folder.
- P5: when moving the old version's files one by one fails, the files already moved go back.
- P6: versions of the same mod in one batch install one at a time, each reading the mod list as the one before it left it.
- P7: after an install, TriOS switches to the highest version it just installed, and only if it is not older than the enabled one.
- P8: a mod with no name uses its id in the folder name.
- Found while fixing: reloading the same folder twice listed its mod twice (`lib/trios/mod_variants.dart`). A folder listed twice is now read once.

- P3, the dialog: when two rows have the same name but different mod ids, each row shows its mod id in grey after the name.

## Results

| Check (test step) | Result | Note |
|---|---|---|
| starts with LazyLib only | pass | |
| a mod_info.json with no name | fail | P8 |
| a name and version with characters Windows forbids | pass | `Bad: <Name>? "quoted" \| star*`, version `1.0/beta:2` |
| Chinese and accented names, in the mod and its files | pass | file contents checked too |
| two different mods with the same name and version | fail | P3 |
| replacing the enabled mod with the same version keeps it enabled | pass | `enabled_mods.json` checked too |
| replacing a mod with a damaged copy keeps the old copy | fail | P1 |
| installing a mod folder that is already in the mods folder | fail | P2 |
| a folder source and an archive are left as they were | pass | the archive can be deleted straight after |
| an archive with no mod_info.json | pass | "Couldn't install this file", nothing left behind |
| a mod_info.json that is not valid | pass | same dialog |
| a mod_info.json with comments, trailing commas and a BOM | pass | `#` comments only. A `//` comment is refused, and the game's JSON reader refuses it too |
| mod_info.json in capitals | pass | |
| an archive cannot write outside the mods folder | pass | entries named `Slip/../../escaped.txt` and deeper were not written anywhere |
| a file in the way of the new folder | pass | error shown, the file left alone |
| read-only files in an old version | pass | the old version is removed with "keep 1 version" |
| replacing a mod while the game has one of its files open | fail | P4 |
| keeping the folder name, an update while a file is open | fail | P5 |
| keeping the folder name, two updates in one batch | fail | P6 |
| two different mods with the same name in one batch | fail | P3 |
| the same archive twice in one batch | pass | the dialog allows only one |
| unticking one of two mods installs only the other | pass | |
| a mod with another mod inside it | pass | both installed, the inner one also stays inside the outer one's folder |
| a second install starts while the first is running | pass | no dialog, both installed |
| installing an older version leaves the newer one enabled | fail | P7 |
| one enabled mod_info.json per enabled mod after all this | fail | P9 |
| nothing left in the temp folder | pass | |
