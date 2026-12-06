# QA plans

A QA plan lists what a user can do in one area of TriOS and what should happen. Each line is a check that can be run again after a change.

Unit tests in `test/` check rules and data. QA plans check the running app: that a click reaches the right code, that a setting is saved, that a dialog opens and closes, that the page looks right.

## What is here

| Path | What it holds |
|---|---|
| `docs/qa/<area>.md` | The plan for one area: its checks, and the sandbox they need. |
| `docs/qa/runs/<date>-<area>.md` | What one full pass found: the result of every check, and the problems. |
| `integration_test/<area>_test.dart` | The checks that run by themselves. One file starts TriOS once and runs its steps in order. |

The checks run in the sandbox of the `trios-smoke` skill (`.claude/skills/trios-smoke/SKILL.md`). Read that skill before running or writing a check.

## Areas

| Area | Plan | Scripted test | Last full pass |
|---|---|---|---|
| Catalog | [catalog.md](catalog.md) | `integration_test/catalog_test.dart` | 2026-11-16 |
| Startup and tab switching | none yet | `integration_test/smoke_test.dart` | |
| Dashboard | none yet | | |
| Mod Manager | none yet | | |
| Mod Profiles & Saves | none yet | | |
| Log Viewer (Chipper) | none yet | | |
| Ship Viewer | none yet | | |
| Weapon Viewer | none yet | | |
| Hullmod Viewer | none yet | | |
| Faction Viewer | none yet | | |
| Portrait Viewer & Replacer | none yet | | |
| VRAM Estimator | none yet | | |
| Tips Manager | none yet | | |
| Codex (debug only) | none yet | | |
| Sector Map (debug only) | none yet | | |
| Settings | none yet | | |
| Toolbar, launcher and game settings | none yet | | |
| Mod install: files, links, downloads | none yet | `integration_test/mod_install_blind_test.dart` | 2026-11-18 |
| Activity panel and toasts | none yet | | |
| Chatbot | none yet | | |
| First run and self-update | none yet | | |

Add a row when you add a plan. Update "Last full pass" when you write a run report.

## How a plan is written

A plan starts with the sandbox it needs, as the exact `smoke.sh sandbox` command. Then it lists checks in tables, grouped by the part of the page.

| Column | What goes in it |
|---|---|
| ID | A short name that never changes, such as `CAT-SEARCH-3`. Run reports and test steps refer to it. A removed check's ID is not used again. |
| Do | What to do, in a user's words. One action or a short run of actions. |
| Expect | What should be true afterwards. Something you can see or read from the app. |
| How | `test`: a step in the area's scripted test does it. `live`: done by hand in a live session, with the reason it is not scripted. `needs go-ahead`: it reaches outside the sandbox, so ask the user first. |

### Which checks are worth writing

Write a check when both are true:

- A user would notice if it broke.
- A unit test would not catch it. This covers how the page is put together, what is saved between runs, dialogs and menus, and how things look.

Leave these out:

- Rules that `test/` already covers. One check that the feature is connected is enough. For example, the Catalog search has one check per kind of search, not one per scoring rule.
- Exact numbers that come from live data, such as how many mods a search finds. Check the direction instead: fewer than before, more than zero, this mod before that one.
- A separate check for each of several controls that work the same way. Check one, and say which ones it stands for.

### Data from the network

Some areas show data that TriOS downloads, such as the mod catalog. That data changes every day. Write those checks against things that are unlikely to change: a well-known mod such as LazyLib, the order of two counts, a label. A check that fails only because the data changed should be rewritten.

## How to run a full pass

1. Read the area's plan.
2. Build the sandbox with the command at the top of the plan.
3. Run the scripted test: `smoke.sh test <sandbox> integration_test/<area>_test.dart`. Open every picture it saves.
4. Do the `live` checks in a live session: `smoke.sh live <sandbox>`.
5. Ask the user before any `needs go-ahead` check. Skip the ones they decline, and say so in the report.
6. Write `docs/qa/runs/<date>-<area>.md` from the template below.
7. Update the plan: add checks for anything new you had to figure out, and fix checks that no longer match the app.
8. Stop the live session and destroy the sandbox.

After a change to one part of an area, run the scripted test and the `live` checks for that part. A run report is only needed for a full pass.

## Run report template

```markdown
# <Area>: QA pass, <date>

- TriOS: <version and commit>
- Sandbox: <the command used>
- Who ran it: <person or agent>

## Summary

<Two or three sentences: how many checks passed, how many failed, how many were not run.>

## Problems found

### <P1> <One-line description>

- Kind: bug | wrong text | looks wrong | design question | data
- Check: <ID>
- Steps: <numbered, short>
- Expected: <...>
- Got: <...>
- Where in the code: <file:line, when known>

## Results

| ID | Result | Note |
|---|---|---|
| CAT-OPEN-1 | pass | |
| CAT-DL-1 | not run | needs go-ahead |
```

Results are `pass`, `fail` (with a problem number) or `not run` (with the reason).

A problem in a run report is not yet tracked work. The user decides which problems become OpenSpec changes (see `docs/agents/issue-tracker.md`).

## Writing a scripted test for a plan

- One file per area, named `<area>_test.dart`, with one `smokeTest`. Split into `<area>_<part>_test.dart` only when one run takes more than about five minutes.
- Name each step after what it checks and end it with the check IDs it covers: `'search narrows the grid (CAT-SEARCH-1, CAT-SEARCH-2)'`.
- Start each step from a known page. Steps keep running after one fails, and a step that fails half way leaves a search typed or a dialog open. Give the test a reset helper that every step calls first: close what is open, clear the search and the filters, put the sort back. `catalog_test.dart` has one (`resetPage`). Without it one real failure shows up as ten.
- Check the first step's setup: that the sandbox has the mods the plan asks for. A wrong sandbox should fail there, with a message that says so.
- See the checks fail once. Copy the test, break four or five expectations in the copy, run it, and confirm that exactly those steps fail. Delete the copy.
- Follow the rules in the `trios-smoke` skill: wait for a thing and not for a time, check the state as well as the screen, and compare downloaded data with itself.
