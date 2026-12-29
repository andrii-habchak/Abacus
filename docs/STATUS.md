# Status

_Last updated: 2026-12-29 (orchestrator)_

## Now

_Updated 2026-12-29 (orchestrator)._ **Owner requests N10–N12** (`docs/ROADMAP.md`, D75, D76, TA v1.14).
Merged: contracts and **migration v20** (`txns.payoutOfID`, `debtSettlements`, `debtSettlementLines`), N12 account
filter (currency tile, "N tx"), N10 "Add Deel transaction", N11a core and N11b UI of connected loans and paybacks (window,
Connections card, list badges, editor line; disconnecting reopens a settled debt that is not at zero, D77).
Gate green: 1,423 tests with real samples, app build. No lane is running.
**Version 1.8.1 (build 18)**: `dist/Abacus-1.8.1.dmg` built for owner testing, not tagged; adds the editor's Connect Payback
button, removes its Cleared checkboxes and fixes cleared marks after a conversion (D78, **migration v21**, next free v22).
The owner runs 1.8.0 (v20). **Next:** N13 needs the owner's review.
Not checked by anyone: real clicks in the Deel and Connect payback windows, the list refresh after Create, the Disconnect
question, the "You borrowed" side and a missing rate on screen, the filter menu in dark mode.
Known limits of N10: a renamed Salary category is not recognised; deleting the payout transfer keeps the salary, so
importing the statement again would count it twice.
The next build the owner runs applies v20: back up `abacus.sqlite`
first. If the default `build.noindex` fails with SwiftSyntax module errors, build into a fresh folder under it.

_Updated 2026-11-18 00:00 CET (orchestrator, run finished)._ **Roadmap N1–N7 is merged on `main`** (N8 deferred).
No lane is running. Gate green after the last merge: 1,355 tests with real samples, app build.
Merged tonight, each `--no-ff`, gate after each: N5c forecast snapshots + overlay/accuracy maths; N2r app reloads after
writes by `abacus-mcp`/`abacus-import` (+ stale-sheet warning in the editor); N5a scheduled-item repositories, matching,
launch sweep; N7c lock finish (sheets/alerts and toolbar hidden while locked, `whenUnlocked` queue, not restorable while
locked, README recovery line); N5d Forecast view; N5b Upcoming section (Bills, All items, suggestions, item editor,
dashboard widget, sidebar badge, sweep + daily snapshot at launch/activation/foreign write, import "Matches scheduled"
badge); QA-N and QA-N2 reports (`docs/status/QA-N*.md`); QA-fix (`abacus-import` exits with an error line instead of
crashing; snapshot runs quit with a sheet open); N5b-fix (Upcoming totals after rates arrive, sweep re-run on a write
during a sweep, scheduled-match count in review and CLI, editor and sample-data fixes); N7d (lock screen looks active
over a hidden sheet). TA is v1.13 (R-REC §4.8, R-LOCK §4.9).
Not checked by anyone (no Accessibility permission for synthetic input): real clicks in Upcoming (Mark paid, Skip,
Link existing…, suggestion buttons, calendar popover), clicks on Unlock/Quit over a hidden sheet, suggestions card with
real patterns, the Forecast overlay picked by menu.

**Migration:** the next build the owner runs applies **v18** (and v19 if not yet applied). Back up `abacus.sqlite`
first (N1's pre-migration snapshot also covers it).

**Owner to decide or check** (details in the lane notes):
- Real Touch ID / password prompt; with the editor open, type an amount, ⌥⌘L, Unlock, amount still there (N7c).
- Leftover `abacus.lock.test.<uuid>.plist` files (65 bytes) in `~/Library/Preferences` from earlier lock test runs
  can be deleted; new runs clean up at quit (N7c).
- Upcoming tabs follow the prototype (toolbar Bills · Forecast, Bills has Upcoming · All items); Import lost its
  ⌘-digit shortcut with 11 sidebar sections; sidebar badge is grey (system badge) (N5b).
- "Not now" on a suggestion lasts for the session only (a setting key would be a Model change); Mark paid uses today (N5b).
- Unlinking an occurrence is remembered as a `suggestionDismissals` row keyed `unlinked-txn|<id>`; a column in a
  later migration would be cleaner (N5a).
- Try `abacus-mcp` in an AI client; further MCP write tools wanted?
- Delete merged worktrees and branches (agents may not delete).
- Five old `abacus-import` crash reports in `~/Library/Logs/DiagnosticReports` can be deleted (QA-fix).
- Lock over a hidden sheet shows no traffic lights (title bar hidden with the toolbar); ⌘Q/⌘H/⌘M work (N7d).

The 2026-11-17 plan below is kept for reference; every row in it is merged.

### Plan of 2026-11-17 (done)

_Updated 2026-11-17 (orchestrator)._ **Execution plan for the rest of the roadmap** (N1, N3, N4, N6 done;
N2 merged; N5 first slice and N7 partial merged; N8 deferred). Nothing is running yet; wave A starts on the
owner's go. Leftover branches `wp/N1-backups`, `wp/N2-mcp`, `wp/N5-spec` carry only commits already on
`main` (patch-equivalent; `main`'s `MCPDatabase.swift` is newer) — safe to delete with the other merged
worktrees (owner, deletes are blocked for agents).

**What is not done** (from `docs/status/N2.md`, `N5.md`, `N7.md`):
1. N5 steps 1–7: repositories, `ScheduledMatch` + import hook, launch sweep, forecast snapshots, overlay and
   accuracy maths, Upcoming UI, Forecast UI. Spec §2 (`R-REC-1…22`) not folded into the TA.
2. N7: sheet hiding at lock (`R-LOCK-11`, security gap), toolbar visible while locked, queued messages
   (`R-LOCK-12`), saved-state / Mission Control spike (`R-LOCK-9`), README lock + recovery text; real Touch ID
   prompt unchecked. `R-LOCK-…` not folded into the TA.
3. N2 app side: the running app does not notice writes by `abacus-mcp` / `abacus-import` (no
   `PRAGMA data_version` poll, no Darwin-notification observer, no stale-sheet warning); spec in
   `docs/status/N2.md`. End-to-end check with a real MCP client not run. Further write tools await the owner.
4. Docs: `docs/ROADMAP.md` N2 row still said "in progress".

**Waves** (max 4 lanes, `docs/PLAN.md` §4; branches `wp/<id>-<slug>`; each lane writes `docs/status/<id>.md`):

| Wave | Lane | Content | Owned paths | Must not touch | Effort |
|------|------|---------|-------------|----------------|--------|
| 0 | orchestrator | Fold N5 spec §2 and N7 spec into the TA (v1.13, change log, remove "recurring" from §1/§7); N5 protocol contracts (`ScheduledItemRepository`, occurrence + dismissal + snapshot repositories) in `AbacusDomain/Protocols/`; `SettingKey.scheduledGraceDays` (14), `.forecastHorizonDays` (90); ROADMAP N2 → done | shared files | — | — |
| A | **N5a** core | N5 steps 1–3: repositories, `ScheduledMatch` in `AbacusImport/Dedupe/Matching.swift` + `RowAnalyzer` hook (preview badge, undo un-matches, manual save/edit), launch sweep (missed, end, pause/resume; never creates a `Txn`). Tests R-REC-1, 3, 5, 6, 7, 16 | `AbacusStore/Repositories/Scheduled*`, `AbacusImport/Dedupe/Matching.swift`, `RowAnalyzer.swift`, tests | UI, `Schema.swift`, Forecast files | high |
| A | **N5c** forecast data | N5 steps 4–5: `ForecastSnapshotRepository` (daily take, 90 days, retention 120 daily then weekly to 2 years, read dedupe by `takenDay`), overlay + gap split + accuracy maths (pure). Tests R-REC-13…15, 17–20 | `AbacusStore/Repositories/ForecastSnapshotRepository.swift`, `AbacusDomain/Calc/Forecast*`, `Calc/ForecastOverlay*`, tests | N5a paths, UI | high |
| A | **N2r** app refresh | App side of cross-process changes: `data_version` poll on a separate reader (1 s, foreground only), Darwin observer for `io.github.andrii-habchak.Abacus.database-changed`, reload on activate, stale-sheet warning on Save (editor). Tests with two connections on a temp DB | `AbacusFeatures/Shell/AppSession*.swift` (refresh part), new `Shell/DatabaseChangeWatcher.swift`, editor save check in `AbacusFeatures/Editor/` | Lock files, Upcoming/Forecast, `AbacusMCP` | standard |
| A | **N7c** lock finish | Spike + fix `R-LOCK-11` (hide attached sheets/alerts at lock, restore on unlock, never discard drafts), hide toolbar while locked, `R-LOCK-12` queue, `R-LOCK-9` saved-state spike (disable restorable state if images are saved), README lock + `defaults write` recovery text | `App/macOS/Lock/**`, `AbacusFeatures/Lock/**`, `AbacusApp.swift` / `AppCommands` lock lines only, README lock section | `AppSession` refresh code (N2r), editor | standard |
| B | **N5b** Upcoming UI | After N5a. Against approved `docs/design/N5-upcoming.dc.html`: Bills, All items, suggestions card, editor sheet (next five dates), dashboard widget "Upcoming (30 days)". Orchestrator lands sidebar item + badge and dashboard slot first | `AbacusFeatures/Upcoming/**`, `App/macOS/Upcoming/**`, widget file under `Dashboard/` | Shell/sidebar (orchestrator), Lock | high |
| C | **N5d** Forecast UI | After N5b and N5c. Forecast tab of Upcoming against `N5-forecast.dc.html`: horizon/series/currency, warnings, overlay chart, accuracy panel; net worth adds `DebtBook` terms (R-REC-13) | `AbacusFeatures/Forecast/**`, `App/macOS/Forecast/**` | N5b files except the tab hook | high |
| C | **QA-N** | Visual pass on a scratch DB with sample data (light/dark): Upcoming, Forecast, lock screen with an open sheet, MCP write → app refresh. Report only, fixes go back to lanes | `docs/status/QA-N.md`, screenshots | code | standard |

**Merge order:** N2r → N5a → N5c → N5b → N5d → N7c (lock merges last per N7 spec; it rebases on `main` first),
then QA-N. Each merge: diff inside owned paths, tests cite requirement IDs, gate green (`swift test` with
`ABACUS_SAMPLES`, app build), `--no-ff`, ticks in ROADMAP/PLAN, STATUS updated, push.
**Migrations:** none new (v18 and v19 already on `main`). The first build the owner runs with v18 needs a
backup of `abacus.sqlite` (N1's pre-migration snapshot also covers it).
**Owner, when convenient (not blocking):** check the real Touch ID prompt after N7c; try `abacus-mcp` in an
AI client after N2r; say whether any further MCP write tools are wanted; delete merged worktrees/branches;
ask for version 1.8.0 + DMG when the waves are in.

_Updated 2026-11-03 23:55 CET (orchestrator, **paused**)._ Execution is paused until the weekly limit resets
(Wed 2026-11-04 02:00 CET); nothing runs before 01:59 CET. State: `main` is green (`swift test` with real samples passes,
Release build + DMG build 16 done), no lane is running, every lane worktree is clean (the N2 branch commits are duplicates of
work already on `main`). Next stage, in order: (1) owner review of the N5 (recurring, forecast) and N7 (app lock) specs and
prototypes, then wave 2 lanes for them; (2) the QA-170 open differences from the N6 prototype listed below; (3) the two open
N3 owner questions in `docs/status/N3.md`; (4) tidy: remove merged lane worktrees and branches, drop the untracked N9
screenshots; (5) N8 stays deferred.

_Update 2026-11-04 00:05 CET: QA-171 merged (`wp/QA-171-n6-polish`, `docs/status/QA-171.md`): segmented All / Cleared /
Uncleared filter, Mark cleared / uncleared / settled buttons and legend, footer Balance · Cleared · Uncleared for one
account, no duplicate Reconcile title. Gate green (605 tests in the main run, app build). Not seen running in the app:
the filter row scrolls sideways, so check it in a narrow window. Skipped on purpose: Accounts-list badge, Import done-step
date (matches the prototype). Item (2) of the next stage above is therefore done. No further lane is running; the pause
above stays in force until the owner reviews N5 / N7._

_Update 2026-11-04 01:35 CET: N7 app lock merged in part (`wp/N7-app-lock`, `docs/status/N7.md`): lock model, lock screen,
Security settings tab, ⌥⌘L, off by default. Gate green (618 tests, app build). **Not done:** hiding open sheets when the lock
triggers (R-LOCK-11, security gap, needs the spike from the spec), toolbar still visible while locked, queued messages
(R-LOCK-12), README recovery text, real Touch ID prompt unverified. Do not announce the lock as complete until those are done._

_Update 2026-11-04 01:40 CET (**execution stopped until the owner restarts**): N5 first slice merged (`wp/N5-recurring`,
`docs/status/N5.md`): migration v18 (five tables), entities, recurrence rules, occurrence and forecast engine, subscription
detection, tests; no UI or repositories yet. Gate green (618 tests in the main run, app build). **Next stage, in order:**
(1) N5 steps 1-8 in `docs/status/N5.md` (repositories first, then UI against the approved prototypes; known limits: net
worth ignores debts, monthly day-spread rule rejects a 30th/1st pattern); (2) finish N7: hide open sheets on lock
(R-LOCK-11, security gap), hide the toolbar while locked, R-LOCK-12, README recovery text, check the real Touch ID prompt;
(3) tidy merged lane worktrees and branches (needs the owner, deletes are blocked for agents); (4) N8 stays deferred.
No lane is running; main is clean and pushed._

_Updated 2026-11-03 (orchestrator, earlier)._ Merged: QA-170 (Reconcile screen had no ideal size and rendered blank; import
Pending payments / Balance gaps sub-tabs showed the Decisions text) and N9 (event editor as a sheet, Archive/Delete icons on
event rows, separate "New event" / "New category" toolbar pills). Gate green (1,221 tests with real samples, app build).
1.7.0 is rebuilt as build 16 (the first 1.7.0 DMG predated the Reconcile fix). Open (from `docs/status/QA-170.md`, differences
from the N6 prototype): filter menu label reads "Cleared" while All, Mark cleared/uncleared buttons and legend, footer
Balance·Cleared·Uncleared, duplicate Reconcile title, date style on the Done step. Not checked by anyone: hover highlight and
real clicks (no Accessibility permission for synthetic events).
DEBUG-only launch options added by QA-170 (scratch databases only): `-AbacusOpenSheet reconcile`, `-AbacusReconcileAccount`,
`-AbacusReconcileStart`, `-AbacusReconcileDay`, `-AbacusReconcileClosing`, `-AbacusReconcileTickAll`,
`-AbacusReconcileShowCleared`, `-AbacusImportCard`, `-AbacusImportReviewFilter pending|gaps|decisions|categories`,
`-AbacusImportStale keep|markSettled|delete`, `-AbacusImportCommit YES`.

_Updated 2026-11-03 (orchestrator, newest)._ **N6 reconciliation is on `main`** (cleared flag per transaction side, migration **v19**
`reconciliations` table, Reconcile screen, cleared column and filter, stale pending holds and balance-gap checks at import) plus
the QA wave fixes (`abacus-import` correction flag, MCP opens idle WAL databases). Gate green (1,217 tests with real samples, app
build). **The owner backs up `abacus.sqlite` before running a build with v19** (N1's pre-migration snapshot also covers it). New N6
screens not yet checked visually by the owner. N5 (v18) and N7 are specs awaiting owner review.

_Updated 2026-11-03 (orchestrator, later)._ Merged since: N1 backups (snapshot store, retention, pre-migration and launch
snapshots, Settings › Data list/Back up now/second folder), N3b (per-currency debt caption, D73), `AbacusMCP` → `AbacusFX`
dependency. Gate green (1,170 tests, app build). No migration added. N2 is finishing (live rates, N1 snapshot wiring, README
without tool names). Draft specs + prototypes for N5, N6, N7 are on `main` for owner review (`docs/status/N*-spec.md`,
`docs/design/N*.dc.html`); no UI lane starts before approval. The owner backs up `abacus.sqlite` before the next build only if a
migration is added (none yet).

_Updated 2026-11-03 (orchestrator, newest): roadmap run started._ Gate green (1,121 tests with real samples, app build).
Merged: N3 stabilisation (correction badge, headless `abacus-import` links refunds/estimated transfers, undo of a batch
whose rows a later import absorbed is refused until that import is undone, timing test made robust), N4 research note,
N2 target skeleton. No migration added. Running: N1 backups, N2 MCP read tools, spec lanes N5, N6, N7 (TA text +
prototypes for owner review). Owner questions: `docs/status/N3.md` (debt filter date range, per-currency caption).
Note: a stale `build.noindex` gave SwiftSyntax module-resolution errors; a fresh derived-data path builds fine.

_Updated 2026-11-03 (orchestrator, newest)._ The owner checked the app visually (1.6.2): fine, so the
"not checked visually" notes below are closed. Roadmap answers recorded in `docs/ROADMAP.md`.

_Updated 2026-11-01 (orchestrator, earlier). Version 1.6.0 (build 12), DMG built for owner testing, not tagged. Also on `main`: C44 (History "Move to another account…" on the review list,
"Undo import" label, Undone badge and disabled buttons; interpretations in `docs/status/C44.md`), step bar without
numbers, About panel with author and GitHub link. Gate green (565 tests, app build). Not checked visually.

_Updated 2026-11-01 (orchestrator, latest)._ **C40–C43 are on `main`** (not versioned/tagged): C40 transfer popup
(double-click, From/To, related transactions, Change transaction) and account + date window in the counterpart
sheet; C41 import column sorting, undo fix (confirm button cleared the batch before the task ran), target-account
warnings; C42 special-letter folding in rule matching (Ł etc.) and rule suggestions for review resolutions;
C43 account "Show all transactions", Rules before Import in the sidebar. Budget test wiring fixed
(`ManageDependencies.live` now uses the session clock). Gate green; new UI not checked visually.
Proposals not built (see `docs/status/C41.md`): History "Move to another account…", "Replace with a new file…",
balance-continuity account detection.

_Updated 2026-10-31 (orchestrator, latest)._ **1.5.1 is on `main`** (build 11, not tagged): C36 import review
(selection fix, merged Needs review tab, rules resolve unknown types), C37 searchable account pickers and Edit
rule layout, C38 own-account transfer counterparts (migration v16), C39 re-assign search and built-in target.
Gate green (swift test with real samples, app build); the large-data timing test can flake in a full parallel
run, rerun it alone. Not checked visually: all new sheets, pickers, segmented control, counterpart sheet.
Back up `abacus.sqlite` first. Open: no badge for correction transactions; headless `abacus-import` neither
links refunds nor offers counterparts; undoing the batch that created an absorbed transaction deletes the transfer.

_Updated 2026-10-30 (orchestrator, earlier)._ **1.4.1 is on `main`** (build 8, not tagged): owner-test fixes C24–C27
on top of 1.4.0 (debt filter freeze and chips, one total on widget and rows, Edit debt sheet, debt link on
the account editor, multi-select drag). Gate green (swift test with real samples, app build). Not checked
visually; the drag-scroll hook (C27) is the first thing for the owner to try. Open: whether removing a
debt filter should restore the previous date range (now stays "All dates"); the per-currency caption
under the total (C25).

_Updated 2026-10-30 (orchestrator, earlier)._ **1.4.0 is on `main`** (build 7, not tagged, DMG not built yet):
accounts drive debts (TA v1.9, D59–D61): C19 core (migration v13), C20 Debts UI + widget, C21 Transactions
debt filter, C22 import/rules/convert as transfers to a debt account, C23 legend alignment. Gate green
(swift test with real samples, app build). Not checked visually in the running app. Back up
`abacus.sqlite` before the first launch. Owner to confirm the interpretations in `docs/status/C19.md`,
`C20.md`, `C22.md` (e.g. bank rows matching hand-entered transfers are linked automatically).

_Updated 2026-10-30 (orchestrator, later)._ **1.3.0 is on `main`** (build 6, not tagged): debts linked to
bank transactions (C17, migration v12) and the Debts view (C18). `dist/Abacus-1.3.0.dmg` is for owner
testing; back up `abacus.sqlite` first. 735 tests green.

_Updated 2026-10-30 (orchestrator)._ **1.2.2 is released** (build 5, tag `v1.2.2`, GitHub release with the DMG, 2026-10-30): C15 rule
conditions (starts with / equals) and C16 PKO hold sign fix on top of 1.2.1.
No database changes. Released so far: `v1.0.0`, `v1.2.1` (2026-10-27), `v1.2.2`.

_Updated 2026-10-27 (orchestrator)._ **1.2.1** (version 1.2.1, build 4) was released as `v1.2.1`
on 2026-10-27.
1.1.0 and 1.2.0 were test builds and are folded into 1.2.1 (see CHANGELOG).

- Done since v1.0.0 (all merged, gate green, 695 tests incl. real-data tests):
  - Phase 3c, owner review of 1.0.0: C3 import window height, C4 navigation, C5 colours,
    C6 budget currency, C7 rules.
  - Phase 3d, owner review of 1.1.0: C8 budget total, C9 rules rollback, C10 categories,
    C11 transactions/events, C12 account groups, C13 dashboard widgets, C14 debts.
  - Phase 3e, stability: S1 crashes and speed, S2 native outline lists and sheet editors,
    S3 budget Save states and the rules tester removed.
- Database: migrations v4–v11 run on the owner's real database at the first launch of 1.1.0+.
  The debts conversion (v10) was checked on the real Saldo export in memory (balances and net
  worth unchanged). The owner backs up `abacus.sqlite` before installing.
- README screenshots retaken 2026-10-28 with real window captures (ScreenCaptureKit, R2), EUR,
  full dashboard; sample data only.
- `build.noindex/` is the build output folder (Spotlight skips it); the old `build/` can be deleted.

**Waiting on the owner**: feedback on 1.2.2; confirm the lane interpretations in `docs/status/C6.md` to
`C16.md` and `S1.md`–`S3.md`. Open import ideas offered 2026-10-30, not started: multi-file import,
"Uncategorised" card in the import wizard, PKO exchange fee line, IBAN hint on unpaired halves,
moving import mappings when a category is merged or deleted.

## Done

- Repo `andrii-habchak/Abacus`; agent guide `AGENTS.md`.
- Research (comparable apps, multi-currency, FX sources, persistence) → TA + D5–D8.
- Saldo and PKO exports analysed → `docs/import/`. Real files in git-ignored `samples/private/`.
- TA v1.2 (all questions closed; prototype-review changes), decisions D1–D20, `PLAN.md`.
- P0 Foundation (`docs/status/P0.md`).
- D1 Prototypes: all six groups approved; sources + decisions in `docs/design/`.

## Next

1. Owner tests 1.2.2; fix what they report on a lane, rebuild the DMG, release as the next patch.
2. Roadmap (2026-11-03): items N1–N8 in `docs/ROADMAP.md`, started only when the owner marks them
   approved (D68). iOS and sync are postponed (D66).
3. Deferred, only on request: merge the "card" and "bank account" kinds (they behave the same);
   SQL aggregates for balances/usage counts beyond ~20k transactions (S1); combine the save
   cascade's per-screen reloads (S1).

The hand-off for a new orchestrator session is `docs/NEXT.md` (`scripts/next-session.sh` prints
and copies it).

## In flight

| WP | Lane / session | Branch | State |
|----|----------------|--------|-------|
| A5 Store | background agent | `wp/A5-store` | **merged** 2026-10-21 (all repositories, list/report queries, import commit/undo, backup; 20k list query 78 ms optimised) |
| A3 Saldo parser | background agent | `wp/A3-saldo` | **merged** 2026-10-21 (real export: 964 transfers paired, all 24 account balances reproduced) |
| A2 FX | background agent | `wp/A2-fx` | **merged** 2026-10-21 (Frankfurter/NBU + fallback, RateTable converter, RateRefresher) |
| A4 PKO parser | background agent | `wp/A4-pko` | **merged** 2026-10-21 (79/79 real rows parse) |
| A1 Calculators | background agent | `wp/A1-calc` | **merged** 2026-10-21 (balances, net worth + series, reporting, budget, events) |
| B1 Shell, settings, rates | background agent | `wp/B1-shell` | **merged** 2026-10-21: live AppSession, routing for all sections but Import, editor, Load Sample Data, rates, Settings |
| B3 Transaction list | background agent | `wp/B3-transactions` | **merged** 2026-10-21 on PreviewData; screenshots `docs/status/B3-screens/`; wiring notes in `docs/status/B3.md` |
| B2 Dashboard | background agent | `wp/B2-dashboard` | **merged** 2026-10-21 on PreviewData; screenshots `docs/status/B2-screens/`; wiring notes in `docs/status/B2.md` |
| A6 Import pipeline | background agent | `wp/A6-pipeline` | **merged** 2026-10-21 (real Saldo+PKO pass; decisions in `docs/status/A6.md`) |
| B4 Editor | background agent | `wp/B4-editor` | **merged** 2026-10-21 on PreviewData; screenshots `docs/status/B4-screens/`; wiring notes in `docs/status/B4.md` |
| B5 Management | background agent | `wp/B5-manage` | **merged** 2026-10-21 on PreviewData; screenshots `docs/status/B5-screens/`; wiring notes in `docs/status/B5.md` |
| B6 Import wizard | background agent | `wp/B6-import` | **merged and wired** 2026-10-21; screenshots `docs/status/B6-screens/` |
| C1 List filters | background agent | `wp/C1-filters` | **merged** 2026-10-22 |
| C2 Settings, data, defaults | background agent | `wp/C2-settings` | **merged** 2026-10-22 |
| R1 Release prep | background agent | `wp/R1-release` | **merged** 2026-10-22 (icon, 1.0.0, `scripts/build-dmg.sh`, README, CHANGELOG) |
| C3 Import window height | background agent | `wp/C3-import-height` | **merged** 2026-10-27 |
| C4 Navigation | background agent | `wp/C4-navigation` | **merged** 2026-10-27 (click-only donut drill-down, budget edit button, currency switch per section) |
| C5 Colours | background agent | `wp/C5-colours` | **merged** 2026-10-27 (palette, random + manual colours, migration v4 fills uncoloured/grey rows once; notes `docs/status/C5.md`) |
| C6 Budget currency | background agent | `wp/C6-budget-currency` | **merged** 2026-10-27 (migration v5; interpretations to confirm in `docs/status/C6.md`) |
| C11 Transactions/events | background agent | `wp/C11-transactions-events` | **merged** 2026-10-27 (event list shows all dates; notes `docs/status/C11.md`) |
| C9 Rules | background agent | `wp/C9-rules` | **merged** 2026-10-27 (apply fix, rollback via migration v8; interpretations in `docs/status/C9.md`) |
| C8 Budget | background agent | `wp/C8-budget` | **merged** 2026-10-27 (widget showed the saved limits; the editor lost unsaved edits — fixed; interpretations in `docs/status/C8.md`) |
| C10 Categories | background agent | `wp/C10-categories` | **merged** 2026-10-27 (built-in Uncategorised, one colour mapping, migration v9; interpretations in `docs/status/C10.md`) |
| C13 Dashboard | background agent | `wp/C13-dashboard` | **merged** 2026-10-27 (income donut, income vs expenses, widget reorder; Debts slot `DashboardView(debts:)`; notes `docs/status/C13.md`) |
| C12 Accounts | background agent | `wp/C12-accounts` | **merged** 2026-10-27 (account groups via migration v11, grouped pickers, net worth hierarchy; interpretations in `docs/status/C12.md`) |
| S3 Budget/rules polish | background agent | `wp/S3-polish` | **merged** 2026-10-27 (Save button states, rules tester removed; notes `docs/status/S3.md`) |
| C15 Rule conditions | background agent | `wp/C15-rule-match` | **merged** 2026-10-30 (Description starts with; "exactly" shown as Description equals; no migration; notes `docs/status/C15.md`) |
| C16 PKO hold sign | background agent | `wp/C16-pending-sign` | **merged** 2026-10-30 (holds always expenses; settling repairs a wrong-sign hold; owner DB checked: nothing to repair; notes `docs/status/C16.md`) |
| C18 Debts view | background agent | `wp/C18-debts-view` | **merged** 2026-10-30 (accounts card per person, display-currency totals; interpretations in `docs/status/C18.md`) |
| C17 Debt linking | background agent | `wp/C17-debt-linking` | **merged** 2026-10-30 (import Debt… action, matching, convert, rule action; migration v12; interpretations in `docs/status/C17.md`) |
| S2 Lists | background agent | `wp/S2-lists` | **merged** 2026-10-27 (NSOutlineView lists, sheet editors, split New account; real mouse drag not tested; notes `docs/status/S2.md`) |
| S1 Stability | background agent | `wp/S1-stability` | **merged** 2026-10-27 (debts binding crash reproduced and fixed, safe bindings, Day/Month speed-up, soak + hang watch tools; timings in `docs/status/S1.md`) |
| C14 Debts | background agent | `wp/C14-debts` | **merged** 2026-10-27 (debts separate from accounts, migration v10 converts debt accounts — real-data invariants hold; follow-up: dashboard opens scrolled when Debts is first; interpretations in `docs/status/C14.md`) |
| C7 Rules | background agent | `wp/C7-rules` | **merged** 2026-10-27 (migration v6 rebuilds `categoryRules`; interpretations to confirm in `docs/status/C7.md`) |

## Contract-change requests (orchestrator queue)

- ~~A4: currency minor-unit helper~~ → done: `CurrencyDigits` in `Money.swift`.
- A4 → A6: normalise `Account.iban` (no spaces, no `PL`) before comparing with `counterpartyIBAN`;
  ATM rows arrive as `.transfer` to external account "Cash", currency exchange as `.transferHalf`.
- Contract change on `main` (2026-10-21): `Txn.bookedDay` (migration "v2: txns.bookedDay") and
  `NormalizedRow.bookedDay`. Running lanes (A5, A3, A2, A1) rebase onto `main` before merge; A5
  must include the column in backup/restore.
- A3 request "refund flag on NormalizedLine" → **not added**; convention instead (D22): an attached
  record of kind `.income` in an **expense** category is a refund line. A1 (calculators) and A6
  (pipeline) honour it.
- A3: switch its local minor-units table to `CurrencyDigits` when next touched (low priority).
- `project.yml`: app sources are a synced folder — UI lanes add files under `App/macOS/` without
  regenerating or committing the `.xcodeproj`.
- A2 → A5: `RateStore.save` must upsert by primary key (the refresher reuses ids); the whole
  cache is loaded with `rates(from: 1900-01-01, to: 9999-12-31)` (sent to A5).
- A2 → app wiring (orchestrator, after B1): `RateRefresher.start()` on launch, `runDailySchedule()`
  in a task, `ensureRates(for:)` per screen, `refreshNow()` for Refresh / Try again, auto flag from
  `SettingKey.ratesAutoRefresh`.
- A5 requests (optional, deferred): fold `StoreError.currencyLocked/.invalidParent` into
  `RepositoryError`; add `list(matching:)` (totals) and `transaction(_:)` to the `TxnRepository`
  protocol if view models need them through the protocol (today on `SQLiteTxnRepository`).
- Done on `main`: `AbacusImportTests` depends on `AbacusStore` (pipeline integration tests).
- Done on `main`: migration v3 `importBatchID` on accounts, categories, events; undo removes the
  batch's created entities when unused (D28).
- Done on `main`: `Calc.convert` returns 0 for a zero amount without needing a rate (B2 request).
- B2 request (backlog): `TxnQuery` filter for uncategorised transactions, so the Uncategorised slice
  can drill down.

## Getting real data into the app (owner request, 2026-10-21)

1. B1 (scope added): routes Dashboard and Transactions to the live database, starts the rate
   refresher, keeps placeholders for other sections, adds "Load sample data" (seeds PreviewData
   into an empty database).
2. A6 (scope added): headless import entry point with the wizard's defaults.
3. Orchestrator, after both merge: a small command-line importer that loads the owner's real
   Saldo export and PKO statement from `samples/private/` into
   `~/Library/Application Support/Abacus/abacus.sqlite`, then checks balances.
- 2026-10-21: `abacus-import` tool (AbacusKit executable) added; the owner's real Saldo export is
  imported into the app database: 3,888 transactions, 43 accounts (10 archived), 33 categories,
  280 unpaired halves under "Uncategorised"; all 24 account balances equal the export's.
- 2026-10-21: real PKO PLN statement imported into "PKO private" (owner: PLN → "PKO private",
  USD → "PKO private $", EUR → "PKO Euro", remembered per currency). A "Balance correction" income
  of the gap on 21 Sep aligns Saldo's stale balance with the bank's opening balance; the account
  now equals the bank's latest booked balance with pending holds counted as spent. 1 currency
  exchange half is under "Uncategorised" for review.
- Done on `main`: `TxnRepository.transaction(_:)` (default implementation for fakes).
- Done: one rule matcher (AbacusImport `RuleMatcher`, case/diacritic/whitespace folding) used by imports,
  the editor suggestion and the rules tester. Remaining B5 requests:
  Features vs A6 `RuleMatcher` in AbacusImport — consolidate on A6's); optional protocol
  `balances(asOf:)` / per-category usage counts for 20k-transaction performance; R-CAT-4 default
  categories on first launch still open.
- Fixed 2026-10-21: the synced app folder (D23) had never been applied — screens merged before
  were not compiled into the app until `cd15c07`+1; now `project.yml` uses `type: syncedFolder`
  and the app builds with all screens.
- B1 incident (reported by the lane): a stale screenshot script launched a debug build on the
  real database without writing anything; verified afterwards — counts unchanged, no rate rows.
- Real-data check without screenshots: `RealDataAppSessionTests` imports both real exports into
  memory and loads every screen through `AppSession.live` (counts/timings only): all load, the
  dashboard in ~0.6 s, the list in ~0.15 s. Screenshots of real data are not taken (privacy).
- B1 requests (deferred): `SettingKey.lastBackupExport` (now in UserDefaults); "Change…" data
  folder needs a store-side move/reopen; editor should call `ensureRates(for:)` for old days.
- CI on GitHub has never run: every job stops with "account is locked due to a billing issue"
  (GitHub Actions billing on the owner's account; macOS runners on a private repo use paid
  minutes). Owner: use local builds, ignore GitHub CI (D37) — workflow made manual-only.
- B6 notes: needs-review rows start undecided with a "Use suggestions (N)" button (the pipeline
  refuses undecided rows); changing the PKO target account rebuilds the preview; a file with
  nothing new disables Import. Deferred: `TxnQuery` filter by import batch (so "Show
  transactions" opens only that batch); editing a learned rule inside the preview.
- Contracts on `main` for Phase 3 lanes: `TxnQuery.includeUncategorised`, `TxnQuery.importBatchIDs`,
  `SettingKey.lastBackupExport`.

## Open items (2026-10-27)

- ~~Import window height~~ → fixed in C3.
- ~~Release v1.0.0~~ → tagged and pushed 2026-10-27.
- ~~1.1.0 / 1.2.0 test builds~~ → superseded by 1.2.1.
- **1.2.1**: owner testing; tag after the OK. Known: debug-build main-thread pauses of
  120–600 ms around sheet open/close (AppKit animation, S1); real mouse drag and drop on the new
  outline lists not yet tried by anyone but the owner (no Accessibility permission for
  synthetic events here).
- **Owner checks**: lane interpretations (C6–C14, S1–S3 status notes); "Uncategorised" rows to
  review; C2 choice D40 (data folder move deletes the old file after a verified copy).
- **Deferred, small**: an open editor doesn't pick up rates fetched by other screens until its
  own request returns (C2); card vs bank account merge; very-large-data SQL aggregates.

Debug tools for checks (DEBUG builds, scratch databases only): `-AbacusLoadLargeSampleData YES`,
`-AbacusSoak YES`, `-AbacusHangWatch YES`, `-AbacusOpenSheet …`, `-AbacusDashboardScrollTo …`,
`-AbacusBudgetDemo edited|saved`, `-AbacusWindowWidth/-AbacusWindowHeight` (see the S1, S2, S3,
C11, C13, C14 status notes).

## How to check the UI safely (never on the owner's real data)

The app reads launch options before opening a database (C2): `-AbacusDatabasePath <tmp file>`,
`-AbacusLoadSampleData YES`, `-AbacusPreviewData YES`, `-AbacusSection <section>`,
`-AbacusOpenSettings general|rates|data`, `-AbacusDark YES`, `-AbacusImportFile <csv>` (DEBUG:
opens Import's review step on that file), snapshot `-AbacusSnapshotDir <dir>
-AbacusSnapshotName <name> [-AbacusSnapshotDelay <s>]` (`App/macOS/Shell/WindowSnapshot.swift`).
Also set `CFFIXED_USER_HOME=<scratch dir>` so saved window sizes and preferences don't touch the
owner's. The terminal has no Screen Recording permission; use the in-app snapshot. Never take
screenshots of the real database.
The snapshot captures the app's own windows with ScreenCaptureKit (no permission needed; real glass and chrome), `-AbacusDisplayCurrency EUR` switches currency, `-AbacusSnapshotFullPage YES` grows the window to the whole page (R2).
