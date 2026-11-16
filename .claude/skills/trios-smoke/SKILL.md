---
name: trios-smoke
description: Run the real TriOS app in a sandbox (throwaway settings, stand-in game folder, copied mods) and drive it with test code or one command at a time, with pictures as evidence. Use when a TriOS change or bug must be seen or exercised in the running app rather than in unit tests - layout, clicks, dialogs, tooltips, tabs loading, startup.
---

# TriOS smoke test

Run the real app in a **sandbox** and prove the result with pictures. A passing exit code says nothing about what a user sees, so open every picture a run saves.

This skill is the one case where an agent starts TriOS itself. Every start goes through `scripts/smoke.sh`, which is what puts TriOS in the sandbox. Run it from the repo root.

## Pick a mode

| Mode | Use it for | Command |
|---|---|---|
| **Scripted test** | Checking a fix or a feature, and keeping the check. Dart test code in `integration_test/` finds things by their text, clicks, and records pass or fail per step. | `smoke.sh test` |
| **Live session** | Exploring, reproducing a bug, or working out the steps for a scripted test. TriOS stays open and does one command at a time. | `smoke.sh live`, then `smoke.sh do` |

Both use test input inside the app. The real mouse and keyboard are never used, and the TriOS window goes behind the other windows once it has started.

## Run

```bash
SMOKE=.claude/skills/trios-smoke/scripts/smoke.sh
BOX=<scratch folder>/trios-box          # a new folder outside the repo

bash $SMOKE sandbox "$BOX" --game "<game folder>" --mod lw_lazylib
bash $SMOKE test "$BOX" integration_test/smoke_test.dart
bash $SMOKE destroy "$BOX"
```

- **Game folder**: the one holding `starsector.exe` and `starsector-core`. Take it from the user or from `CLAUDE.local.md`. Windows layout only so far.
- **`sandbox` options**: `--mod <id or folder>` copies a mod from the game's mods folder and enables it, `--mod-off` copies without enabling, `--window 1600x900` sets the window size, `--set key=value` writes one field of `Settings` (`--set debugMode=true`). No `--mod` gives a game with no mods. The window size includes the frame: the default 1400x900 gives a page of 1384x861, and TriOS will not go narrower than about 1050.
- **Rebuild the sandbox before each run.** Running `sandbox` again on the same folder rebuilds it from scratch in a few seconds. A sandbox that has been used keeps what the last run did: TriOS opens on the tab that run ended on, with its settings, caches and log.
- **`test`** builds a debug TriOS, runs one test file and exits 0 only when the run printed `TRIOS_SMOKE COMPLETE`. It prints the build, each step as it starts and the result; everything else TriOS and Flutter print goes to `out/run.log`. The run that opens every tab takes about two minutes, and the first build adds a few more. Run it in the background and wait for it to end.
- **Results** are in `$BOX/out`: `run.log`, `result.json`, and the pictures. `test` deletes the pictures of the run before when it starts, so every picture there is from the last run. The TriOS log is `$BOX/data/TriOS-log.log`.
- **One run at a time per checkout.** Every run rebuilds `build/windows/x64/runner/Debug/TriOS.exe`. While a debug TriOS started from the IDE is open, `smoke.sh` stops and says so. Ask the user to close it; never stop it yourself.
- **Debug build.** It is slower than a release build, so a smoke run says nothing about speed or memory.

## The sandbox

`smoke.sh sandbox` builds three folders:

| Folder | What it is |
|---|---|
| `data/` | Everything TriOS keeps: settings, caches, log. TriOS uses it because `TRIOS_DATA_DIR` points there (`lib/main.dart`). The settings file is `data/trios_settings-v1.json`. |
| `game/` | A stand-in game folder. The big folders TriOS only reads (`graphics`, `sounds`, `jre`, most of `data`) are links to the real game. Everything TriOS can write to is a copy: `vmparams`, the core jars, `data/config`, `data/campaign/rules.csv`. `mods/` holds copies of the mods you asked for, and `saves/` is empty. |
| `out/` | Pictures and results. |

The harness refuses to start TriOS when `TRIOS_DATA_DIR` is missing or was not made by the sandbox script.

Four things reach outside the sandbox. Keep tests away from them, or get the user's go-ahead first:

- **The link handler.** "Enable" on the "Install with TriOS" prompt, the same switch in Settings, and finishing the first-run dialog all rewrite `HKCU\Software\Classes\starsector-mod` to point at the test build. That breaks the user's real "Install with TriOS" links.
- **Starting the game.** The launch button starts the real game.
- **The self-update prompt.** Updating replaces files in the build folder.
- **The network.** TriOS fetches the mod catalog, version files and its own release list as usual. A check that depends on them can fail for reasons outside the change.

Deleting a mod or a save in the sandbox sends that copy to the real Recycle Bin, which is harmless clutter.

The stand-in game folder has a copy of the real game's `starsector.log`. The Dashboard and the Log Viewer show it, so they list the mods of the user's last real game, whatever mods the sandbox has.

## Write a scripted test

One file in `integration_test/` holds one `smokeTest`, because TriOS can start only once per process. Copy `integration_test/smoke_test.dart`. The helpers are in `integration_test/support/smoke.dart`.

```dart
void main() {
  smokeTest('mods can be searched', (s) async {
    await s.step('mods tab lists LazyLib', () async {
      await s.openTab(TriOSTools.modManager);
      await s.waitFor(s.textHas('LazyLib'));
      await s.shot('mods');
    });
    await s.step('search hides the rest', () async {
      await s.enterText(s.fields, 'zzzz');
      await s.waitGone(s.textHas('LazyLib'));
    });
  });
}
```

| Need | Use |
|---|---|
| A named part of the test | `s.step(name, body)`. A failed step is recorded with a picture `FAIL-<name>.png` and the test carries on, so one start reports every failure. An error TriOS logs or throws during a step fails that step. |
| One pass or fail line | `s.check(what, condition)`, or `expect(...)` inside a step. |
| Find something | `s.text('Add Mod(s)')`, `s.textHas('Lazy')`, `s.tip('Refresh')` for icon buttons (by their tooltip), `s.type('ModsGridPage')`, `s.fields` for text boxes, or any flutter_test `find.*`. |
| Click | `s.tap(finder)`, `s.rightClick`, `s.doubleClick`, `s.clickAt(Offset)`. `index:` picks among several matches. |
| Tooltip | `s.hover(finder)`, then `s.shot`. |
| Type | `s.enterText(finder, 'text')`, `s.pressKey(LogicalKeyboardKey.escape)`. |
| Scroll, drag | `s.scrollAt(offset, dy)`, `s.dragFrom(offset, by)`. |
| Wait | `s.waitFor(finder)`, `s.waitGone(finder)`, `s.waitUntil(() => ...)`, `s.wait(duration)`. |
| Switch tab | `s.openTab(TriOSTools.ships)`. It closes any open menu first, as a user's click on a tab would. It also opens Sector Map and Codex, which have a sidebar button only with `--set debugMode=true`. |
| App state | `s.read(AppState.mods)` reads any Riverpod provider. |
| Picture | `s.shot('name')` saves `out/name.png`. |
| What is on screen, as text | `s.describeScreen()`. |
| Known harmless log errors | `s.ignoreLogErrors.add('text of the line')`, with a comment saying why. |

Rules that keep a test honest:

- **See it fail first.** Run the test on the code before the fix and watch the step fail. A check that has never failed is unproven.
- **Wait for a thing, not for a time.** `waitFor` the text or state the next action needs. Fixed `wait`s make a test slow and flaky.
- **Assert the setup.** An empty list can mean "filter works" or "the mods never loaded". Check the list was full first.
- **Use `waitFor`, never `pumpAndSettle`.** TriOS has animations that never stop, so `pumpAndSettle` times out.

Keep a test that guards a fix. Delete a test written only to look at something once.

## When a step fails

The failure line lists what is on screen and reachable. Read it before the picture.

- **A dialog you did not expect** is the usual cause. Example: Enable on a mod made for another game version opens "Force to ...?" first. Answer the dialog in the test.
- **`text` matches the whole text exactly, with the same capitals.** Use `textHas` for part of one. Icon buttons have no text: find them with `tip`.
- **The sidebar starts collapsed**, so the tab buttons are icons. Use `openTab`, or find a button by its tooltip: `tip('Mod Manager')`, `tip('Ship Viewer')`. The list of what is on screen has every tooltip.
- **An `error` line in the list of what is on screen** is a red box with yellow text: a part of the page that crashed while it was being built. The line holds the start of the error message.
- **A menu or dialog takes a moment to close.** Right after Escape or a click it can still be listed. `waitGone` something on it before going on.
- **Tabs that are not showing keep their widgets alive**, and finders skip them. Open the tab before looking for something on it.
- **An error from a tab you did not touch** still fails the step it happened in. TriOS loads data in the background.
- **Positions change with the window size.** Find by text or tooltip; keep `clickAt` for things with neither.
- **Errors that start `'package:flutter/...': Failed assertion` or `'dart:ui/...': Failed assertion`** (they mention `mouse_tracker`, `NaN` or `Matrix4`) mean Flutter has stopped drawing properly. From then on every click fails with the same error and pictures show an old frame, so nothing after the first such error counts. Find what set it off, then start TriOS again.

## Live session

```bash
bash $SMOKE live "$BOX"                       # returns when TriOS is ready
bash $SMOKE do "$BOX" screen                  # what is on screen, as text
bash $SMOKE do "$BOX" tab name=modManager
bash $SMOKE do "$BOX" type field=0 value=lazy
bash $SMOKE do "$BOX" tap text="Add Mod(s)"   # quote a value with spaces or brackets
bash $SMOKE do "$BOX" hover tip=Refresh
bash $SMOKE do "$BOX" shot name=mods-filtered
bash $SMOKE do "$BOX" errors
bash $SMOKE stop "$BOX"
```

`smoke.sh do "$BOX" help` lists every command. They are the helpers above under other names.

- **Act, then look.** Every action answers only `ok` or `FAILED: ...`. Follow it with `screen`, and with `shot` when looks matter. `do` exits 1 on `FAILED`, so commands joined with `&&` stop at the first one that fails.
- **`screen` first, `shot` second.** `screen` is cheap and gives the exact texts and positions to act on: one line per item with its kind (`text`, `tip`, `field`, `error`), its middle point and its text. `(covered)` means a dialog or menu is over it. `screen covered=0` leaves the covered items out, which is the short way to read a dialog or menu.
- **Ask for `errors`** after each thing you try, and before you stop.
- **The session runs the code it was built from.** After a code change, `stop` and `live` again.
- **Stop the session** when you are done. It also closes itself after 30 minutes without a command. A stopped session leaves the sandbox as TriOS left it, so `live` again carries on with the same settings; rebuild the sandbox for a clean start.
- To let the user watch, `do "$BOX" window show=front`.

When the live steps are worth keeping, write them as a scripted test.

## Finish

1. Open every picture in `out/` and say what each one shows. Report only what you exercised.
2. Report every `TRIOS_SMOKE FAIL` line, and each log error you chose to ignore.
3. `smoke.sh stop` any live session, then `smoke.sh destroy` the sandbox. Always remove a sandbox with `destroy`: it takes the links out first, so nothing in the real game folder is deleted through one.
4. Show the user the pictures that prove the change.

A smoke run adds to `flutter test` and `flutter analyze`. It does not replace them.
