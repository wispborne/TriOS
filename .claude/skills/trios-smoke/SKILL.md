---
name: trios-smoke
description: Run the real TriOS app in a sandbox (throwaway settings, stand-in game folder, copied mods) and drive it with test code or one command at a time, with pictures as evidence. Use when a TriOS change or bug must be seen or exercised in the running app rather than in unit tests - layout, clicks, dialogs, tooltips, tabs loading, startup - and for a QA pass on a tab (docs/qa).
---

# TriOS smoke test

Run the real app in a **sandbox** and prove the result with pictures. A passing exit code says nothing about what a user sees, so open every picture a run saves.

This skill is the one case where an agent starts TriOS itself. Every start goes through `scripts/smoke.sh`, which is what puts TriOS in the sandbox. Run it from the repo root.

For a full test of one tab, read `docs/qa/README.md` first. It says how QA plans, their scripted tests and run reports fit together. `docs/qa/<area>.md` lists the checks for a tab that has a plan.

## Pick a mode

| Mode | Use it for | Command |
|---|---|---|
| **Scripted test** | Checking a fix or a feature, and keeping the check. Dart test code in `integration_test/` finds things by their text, clicks, and records pass or fail per step. | `smoke.sh test` |
| **Live session** | Exploring, reproducing a bug, or working out the steps for a scripted test. TriOS stays open and does one command at a time. | `smoke.sh live`, then `smoke.sh do` |

Both use test input inside the app. The real mouse, keyboard, clipboard and web browser are never used. The TriOS window shows for a second or two while it starts, then is kept behind the other windows for the whole run.

**Tell the user before the first run** that a TriOS window will flash up at each start and that closing it ends the run. A window that appears with no warning gets closed.

## Run

```bash
SMOKE=.claude/skills/trios-smoke/scripts/smoke.sh
BOX=<scratch folder>/trios-box          # a new folder outside the repo

bash $SMOKE sandbox "$BOX" --game "<game folder>" --mod lw_lazylib
bash $SMOKE test "$BOX" integration_test/smoke_test.dart
bash $SMOKE sheets "$BOX"
bash $SMOKE destroy "$BOX"
```

- **Game folder**: the one holding `starsector.exe` and `starsector-core`. Take it from the user or from `CLAUDE.local.md`. Windows layout only so far.
- **`sandbox` options**: `--mod <id or folder>` copies a mod from the game's mods folder and enables it, `--mod-off` copies without enabling, `--window 1600x900` sets the window size, `--set key=value` writes one field of `Settings` (`--set debugMode=true`). No `--mod` gives a game with no mods. A mod with several versions installed needs its folder name, such as `--mod "LazyLib-3.0.0"`. The window size includes the frame: the default 1400x900 gives a page of 1384x861, and TriOS will not go narrower than about 1050.
- **Rebuild the sandbox before each run.** Running `sandbox` again on the same folder rebuilds it from scratch in a few seconds. A sandbox that has been used keeps what the last run did: TriOS opens on the tab that run ended on, with its settings, caches and log. Skip the rebuild only to check what TriOS remembers after a restart.
- **`test`** builds a debug TriOS, runs one test file and exits 0 only when the run printed `TRIOS_SMOKE COMPLETE`. It prints the build, each step as it starts and the result; everything else TriOS and Flutter print goes to `out/run.log`. The run that opens every tab takes a little over a minute and the Catalog test about two, build included. The first build after a big change adds a few more. Run it in the background and wait for it to end.
- **Timings.** `test` ends with how long the whole run took and its five slowest steps. `result.json` has every step's time under `stepSeconds`.
- **Results** are in `$BOX/out`: `run.log`, `result.json`, and the pictures. `test` deletes the pictures of the run before when it starts, so every picture there is from the last run. The TriOS log is `$BOX/data/TriOS-log.log`.
- **`sheets`** puts the pictures in `out/` on sheets of four, each with its file name, in `out/sheets/`. Read the sheets first. Open a single picture when a detail is too small to judge.
- **One run at a time per checkout.** Every run rebuilds `build/windows/x64/runner/Debug/TriOS.exe`. While a debug TriOS started from the IDE is open, `smoke.sh` stops and says so. Ask the user to close it; never stop it yourself.
- **Debug build.** It is slower than a release build, so a smoke run says nothing about speed or memory. A row too wide for its space is drawn with a striped marker and logged as an error; a release build only cuts the content off.

## The sandbox

`smoke.sh sandbox` builds three folders:

| Folder | What it is |
|---|---|
| `data/` | Everything TriOS keeps: settings, caches, log. TriOS uses it because `TRIOS_DATA_DIR` points there (`lib/main.dart`). The settings file is `data/trios_settings-v1.json`. |
| `game/` | A stand-in game folder. The big folders TriOS only reads (`graphics`, `sounds`, `jre`, most of `data`) are links to the real game. Everything TriOS can write to is a copy: `vmparams`, the core jars, `data/config`, `data/campaign/rules.csv`. `mods/` holds copies of the mods you asked for, and `saves/` is empty. |
| `out/` | Pictures and results. |

The harness refuses to start TriOS when `TRIOS_DATA_DIR` is missing or was not made by the sandbox script.

### What the harness keeps inside

- **Links and folders TriOS would open** in your browser or file manager are recorded and nothing opens. Read them with `s.opened` or the live command `opened`. This covers `openAsUriInBrowser()`, `openInExplorer()` and `launchUrl()`.
- **Copied text** goes to a clipboard the test owns. Yours is neither read nor changed. Read it with `s.copied` or `copied`.

Not covered yet, so these still act for real: code that calls `OpenFilex.open` directly (the top bar's folder buttons, the About page, the first-run page, the install-error dialog, the self-updater), `showInExplorer()`, and copying a picture (`super_clipboard`). Route a call through the two helpers above before a test clicks it.

### What reaches outside

Keep tests away from these, or get the user's go-ahead first:

- **The link handler.** "Enable" on the "Install with TriOS" prompt, the same switch in Settings, and finishing the first-run dialog all rewrite `HKCU\Software\Classes\starsector-mod` to point at the test build. That breaks the user's real "Install with TriOS" links.
- **Starting the game.** The launch button starts the real game.
- **The self-update prompt.** Updating replaces files in the build folder.
- **Downloading a mod.** Most download buttons start at once with no question: the Catalog's Install and Update buttons, its download menu items, and download links in a forum post or in the built-in browser. The file lands in the sandbox, but it is a real download from a third party. Ask the user first, naming the file and where it comes from. The area's QA plan lists which buttons these are.
- **The network.** TriOS fetches the mod catalog, version files and its own release list as usual. The built-in browser loads real web pages, which may show a cookie banner: leave it alone. A check that depends on the network can fail for reasons outside the change.

Deleting a mod or a save in the sandbox sends that copy to the real Recycle Bin, which is harmless clutter.

The stand-in game folder has a copy of the real game's `starsector.log`. The Dashboard and the Log Viewer show it, so they list the mods of the user's last real game, whatever mods the sandbox has.

## Write a scripted test

One file in `integration_test/` holds one `smokeTest`, because TriOS can start only once per process. Copy `integration_test/smoke_test.dart` for a small test, or `integration_test/catalog_test.dart` for a tab's full set of checks. The helpers are in `integration_test/support/smoke.dart`.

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
| Find something | `s.text('Add Mod(s)')`, `s.textHas('Lazy')`, `s.tip('Refresh')` for icon buttons (by their tooltip), `s.type('ModsGridPage')`, `s.fields` for text boxes, or any flutter_test `find.*`. Finders only see what is inside the window. |
| Click | `s.tap(finder)`, `s.rightClick`, `s.doubleClick`, `s.clickAt(Offset)`. `index:` picks among several matches. `shift: true` holds Shift. A click waits up to five seconds for its target to be on screen and uncovered, so a click on a menu item can follow the click that opens the menu. |
| Tooltip | `s.hover(finder)`, then `s.shot`. |
| Type | `s.enterText(finder, 'text')`, `s.enterTextAt(Offset, 'text')`, `s.pressKey(LogicalKeyboardKey.escape)`. Enter also submits a one-line text box. |
| Scroll, drag | `s.scrollAt(offset, dy)`, `s.scrollUntilVisible(finder, offset)`, `s.dragFrom(offset, by)`. |
| Wait | `s.waitFor(finder)`, `s.waitGone(finder)`, `s.waitUntil(() => ...)`, `s.wait(duration)`. `s.waitUntilLogIsQuiet()` waits for a tab to finish loading when the test knows nothing else about it. |
| Switch tab | `s.openTab(TriOSTools.ships)`. It closes any open menu first, as a user's click on a tab would. It also opens Sector Map and Codex, which have a sidebar button only with `--set debugMode=true`. |
| App state | `s.read(AppState.mods)` reads any Riverpod provider. `s.read(appSettings)` is the settings as they are now. |
| What TriOS opened or copied | `s.takeOpened()` and `s.takeCopied()` give what was recorded since the last call. |
| Picture | `s.shot('name')` saves `out/name.png`. The page in the built-in browser is part of the picture. |
| What is on screen, as text | `s.describeScreen()`. `within:`, `has:` and `kind:` keep it short. |
| Known harmless log errors | `s.ignoreLogErrors.add('text of the line')`, with a comment saying why. |

Rules that keep a test honest:

- **See it fail first.** Run the test on the code before the fix and watch the step fail. For checks on code that already works, break a few expectations in a copy of the test and run that once. A check that has never failed is unproven.
- **Wait for a thing, not for a time.** `waitFor` the text or state the next action needs. Fixed `wait`s make a test slow and flaky. The helpers themselves pause only a tenth of a second after a click, so a check that reads the result straight after a click must wait for that result by name.
- **Assert the setup.** An empty list can mean "filter works" or "the mods never loaded". Check the list was full first.
- **Check the state, not only the screen.** After a click, read the provider or the setting it should have changed. A picture shows one moment; the state says what TriOS will do next.
- **Use `waitFor`, never `pumpAndSettle`.** TriOS has animations that never stop, so `pumpAndSettle` times out.
- **Compare downloaded data with itself.** The catalog changes daily. Check that one count is smaller than another or that a well-known mod comes first, not that a search finds 16 mods.

Keep a test that guards a fix. Delete a test written only to look at something once.

## When a step fails

The failure line lists what is on screen and reachable. Read it before the picture.

- **No result line at all** means TriOS stopped before the end. Someone closing its window does that. Ask before assuming a crash, and run it again.
- **A dialog you did not expect** is the usual cause. Example: Enable on a mod made for another game version opens "Force to ...?" first. Answer the dialog in the test.
- **`text` matches the whole text exactly, with the same capitals.** Use `textHas` for part of one. Icon buttons have no text: find them with `tip`.
- **`tip` matches part of a tooltip.** `tip('Reset')` also matches a button whose tooltip starts "Resets filters back to default". List the candidates with `screen kind=tip has=Reset` and use a longer piece of the tooltip.
- **The sidebar starts collapsed**, so the tab buttons are icons. Use `openTab`, or find a button by its tooltip: `tip('Mod Manager')`, `tip('Ship Viewer')`. The list of what is on screen has every tooltip.
- **An `error` line in the list of what is on screen** is a red box with yellow text: a part of the page that crashed while it was being built. The line holds the start of the error message.
- **A logged error comes with the widget it was in.** A step that fails on "A RenderFlex overflowed" also gives the lines Flutter printed about which widget and file. The live command `errors` gives them as `WHERE:`.
- **A menu or dialog takes a moment to close.** Right after Escape or a click it can still be listed. `waitGone` something on it before going on.
- **An error from `gestures/arena.dart` (`Failed assertion ... state.members.contains`)** means a click landed while a dialog or popup menu was still closing. `tap` and the other finder-based actions wait for that to finish. `clickAt` does not, so `waitGone` the menu before a `clickAt`.
- **A dropdown keeps hidden copies of all its options** under the box, listed as `(covered)`. The copy to click is the uncovered one, which is there only while the menu is open. `tap` waits for it.
- **Tooltip text is listed as `(covered)`**, because a tooltip ignores the mouse. It is on screen.
- **Things move when the page changes.** A chip that gets a tick becomes wider and pushes its neighbours along. A panel scrolls when its content gets shorter. Find by text or tooltip after each change. Keep `clickAt` for things with neither, and look up the position again each time.
- **Something scrolled out of the window is not found.** Use `scrollUntilVisible`, or `scroll` in a live session, first.
- **Tabs that are not showing keep their widgets alive**, and finders skip them. Open the tab before looking for something on it.
- **An error from a tab you did not touch** still fails the step it happened in. TriOS loads data in the background.
- **Positions change with the window size.** Find by text or tooltip.
- **Key presses do not type.** `pressKey` sends a key, such as `/` or Enter, to whatever handles keys. To put text in a box use `enterText`.
- **Errors that start `'package:flutter/...': Failed assertion` or `'dart:ui/...': Failed assertion`** (they mention `mouse_tracker`, `NaN` or `Matrix4`) mean Flutter has stopped drawing properly. From then on every click fails with the same error and pictures show an old frame, so nothing after the first such error counts. Find what set it off, then start TriOS again.

## Live session

```bash
bash $SMOKE live "$BOX"                       # returns when TriOS is ready
bash $SMOKE do "$BOX" screen in=0,40,700,300  # what is in that part of the window, as text
bash $SMOKE do "$BOX" tab name=modManager
bash $SMOKE do "$BOX" type field=0 value=lazy
bash $SMOKE do "$BOX" tap text="Add Mod(s)"   # quote a value with spaces or brackets
bash $SMOKE do "$BOX" hover tip=Refresh
bash $SMOKE do "$BOX" shot name=mods-filtered
bash $SMOKE do "$BOX" errors
bash $SMOKE stop "$BOX"
```

`smoke.sh do "$BOX" help` lists every command. They are the helpers above under other names.

- **Send several commands in one call** with `run`, putting `--` between them: `smoke.sh run "$BOX" tap text=Tool -- screen in=60,85,400,105 -- errors`. They run in order and stop at the first that fails. Each answer comes back under a `> command` line. Use it for every act-then-look, because one call is far quicker than three.
- **Act, then look.** Every action answers `ok`, `ok, but ...` or `FAILED: ...`. Follow it with `screen`, and with `shot` when looks matter. `do` exits 1 on `FAILED`, so commands joined with `&&` stop at the first one that fails.
- **Read "ok, but".** It means the click happened and may not have gone where you meant: several things matched and it took the first, or something covers the target. Add `n=<number>` or a longer text and try again.
- **`screen` first, `shot` second.** `screen` is cheap and gives the exact texts and positions to act on: one line per item with its kind (`text`, `tip`, `field`, `error`), its middle point and its text. `(covered)` means a dialog or menu is over it.
- **Keep `screen` short.** A page with a grid has hundreds of items. `in=x1,y1,x2,y2` keeps one part of the window, `has=<text>` the items containing it, `kind=tip` one kind, and `covered=0` leaves out what is covered, which is the short way to read a dialog or menu.
- **Ask for `errors`** after each thing you try, and before you stop.
- **`settings key=<part of a name>`** shows what TriOS has saved, such as `settings key=catalog`. Use it to check that a click changed the setting it should.
- **`opened` and `copied`** show what TriOS tried to open or copy since you last asked.
- **`type field=<n>`** counts the text boxes as `screen kind=field covered=0` lists them. `type at=<x>,<y>` takes the box at that point.
- **`tap ... shift=1`** holds Shift during the click.
- **Write down what you find as you go**, in a notes file in the scratch folder. A long session forgets its early results.
- **The session runs the code it was built from.** After a code change, `stop` and `live` again.
- **Stop the session** when you are done. It also closes itself after 30 minutes without a command. A stopped session leaves the sandbox as TriOS left it, so `live` again carries on with the same settings: that is how to check what survives a restart. Rebuild the sandbox for a clean start.
- **To test what TriOS does after a crash**, leave a file named `running.lock` in `data/` before `live`. `stop` removes it, because the test run ends without TriOS's own shutdown.
- To let the user watch, `do "$BOX" window show=front`.

When the live steps are worth keeping, write them as a scripted test.

## Keep it quick

Most of the time in a smoke run is spent outside TriOS. Plan around these:

- **Every `test` and `live` costs about 40 seconds before TriOS is on screen**, changed code or not, because Flutter builds the program each time. The first build after a big change takes a few minutes. So make changes in batches. Collect several fixes or harness changes, then build once.
- **Restart only for a reason.** A live session keeps working until the code changes. Checks that need a restart (what TriOS remembers) go together at the end of a session.
- **A scripted step takes two to five seconds. A live command takes a round trip each.** Once the steps are known, a scripted test is the quick way to check them again. After a fix, add a step and run the test. Do not click through it by hand a second time.
- **In a live session, use `run`** and keep `screen` narrow with `in=`, `has=` and `kind=`. Take a picture only when looks matter.
- **Start long runs in the background** and write up, or read code, while they go. The unit tests (`fvm flutter test`, about 40 seconds) can run while you read a smoke run's results, but not during one: both want the processor, and a slow machine makes waits time out.
- **Look at the slowest steps** that `test` prints. A step far slower than the rest usually has a fixed wait in it, or waits for something that has already happened.
- **Do not trade away checks for speed.** Shorter waits are fine while each step still waits for its result by name and the test still fails when a check is broken on purpose.

## Finish

1. Run `smoke.sh sheets` and read every sheet. Say what the pictures show. Report only what you exercised.
2. Report every `TRIOS_SMOKE FAIL` line, and each log error you chose to ignore.
3. `smoke.sh stop` any live session, then `smoke.sh destroy` the sandbox. Always remove a sandbox with `destroy`: it takes the links out first, so nothing in the real game folder is deleted through one. Copy the pictures you need out of `out/` first.
4. Show the user the pictures that prove the change.
5. After a full pass on a tab, write the run report and update the plan, as `docs/qa/README.md` says.

A smoke run adds to `flutter test` and `flutter analyze`. It does not replace them.
