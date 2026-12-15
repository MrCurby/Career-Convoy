# Career-Convoy – notes for working on this repository

BeamMP mod that brings the normal BeamNG.drive career to multiplayer. Overview: `README.md`; details: `docs/`.

## Language: English only

Everything in this repository is written in **English**:
code comments, docstrings, strings, log lines, console and chat output, UI texts, test
descriptions, tool output, commit messages and documentation.

This applies to every change, including small fixes and new files. `tests/language_check.py`
enforces it: it runs in `tools/test.sh` and fails on German umlauts or typical German words, and
GitHub then builds no release. If it flags a false positive, rephrase the English text rather than
weakening the check.

(The person maintaining the project may talk to you in German – answer in their language, but keep
the repository English.)

## Texts players see: short and simple

Players must see at once what to do, with as little text as possible. This applies to everything
in the game: app and menu labels, buttons, hints, tooltips, toasts, signs in the world, dialogs.

- Simple, everyday English; no technical words (no "node", "coupler", "physics step").
- Buttons and labels: one to three words, a verb where it is an action ("Take job", "Haul in").
- Hints and toasts: one short line, at most about eight words ("Too heavy? Use more strength.").
  No explanations of how it works inside – those belong in `docs/`.
- Prefer an icon, a color or a state the player can see (a ring that fills, a green ring) over a
  sentence that describes it.
- Show a hint only when it is needed (e.g. "Too heavy?" only while the rope is stuck), not all
  the time.

## Clean code

The maintainer puts a lot of weight on tidy code. Keep it that way with every change:

- Names say exactly what a thing is, so it is clear on first read. Never one-letter names or
  short forms (no `i`, `t`, `p`, `msg`, `tmp`), also not for loop variables, parameters or
  module tables: a module's table is named like its file (`local fuel = {}`).
  `tests/naming_check.py` checks it in `tools/test.sh`.
- Move code into a new file only when it adds something (a separate concern, reuse); more files
  are a cost too.
- Names say what a thing does. When a part grows beyond its name (the menu that was called
  "Time"), rename it everywhere: files, folders, identifiers, guihooks, settings, comments, docs.
- Each file does what its name says; move code that drifted into the wrong place.
- **No duplicated code.** Before writing a helper, search whether one already exists; never copy
  a function or a block into a second file, also not "just a small one" (`speedOf`, `serverIdOf`
  were copied into several files once). Code that more than one file needs goes into one place:
  - helpers for any extension: the client's `util.lua` (e.g. `util.careerActive()`,
    `util.speedOf()`, `util.registerPhoneApp()`); for any server module: the server's `util.lua`
  - helpers of one feature: its own module (e.g. `jobs.tierSettings()` for tow and taxi jobs)
  - the same steps repeated within one file: a local function
  When you find a copy while working on something else, merge it.
- No stale comments or docs: when behavior changes, fix every comment that describes it.
- No leftovers: remove old names, aliases ("old name for older callers") and dead code instead of
  keeping them around. Data on players' PCs or servers is migrated once instead (layouts:
  `cleanup.lua` RENAMES/MOVES, state flags: STATE_RENAMED in `util.lua`; server settings: RENAMED / REMOVED in the server's `config.lua`,
  checked against the last release by `tests/config_update_test.lua`; the rename from SharedCareer
  on players' PCs: STATE_FILE_BEFORE_RENAME in `util.lua`, the old keys in the UI apps).

## Tests: only where the game can't show a mistake

Features are tried out and checked in the game, not with tests. Tests only guard what breaks
silently or costs players something. Details: `docs/development.md` ("What gets tests").

- Add or change tests only for: money (transfers, payouts), saved data (career saves, job levels,
  licenses, the server's data files), server settings and their migration, and messages between
  client and server that the server must check.
- No tests for UI, texts, layouts, drawing or features still being tried out – also not "just a
  small one". Don't extend the game mocks for a feature.
- A test fails because of an intended change: change or delete that test, don't bend the code
  around it.
- A server bug that came back once gets a small test.
- Still run `tools/test.sh` before every commit.

## Workflow

- `tools/test.sh` – syntax check, all tests, language check, naming check. Run it before every commit.
- Lua is formatted with StyLua (`stylua.toml`); run `stylua .` before committing Lua changes
  (not checked by the tests).
- Each change in its own branch; never push to `main`. Every push to a branch builds a dev build
  (`CareerConvoy-<last release>-dev.<commit>.zip`, GitHub pre-release `build-<branch>`); a test
  server installs it with `./server.sh update --dev` (or `--dev=<branch>`).
- Once it works in the game: a pull request into `main`. Its checks run the tests and
  `tools/version_check.sh`. The version in the code always stays `"dev"`; never set it by hand.
- Releases: on GitHub, Actions → Release → Run workflow (patch, minor, major or an exact version;
  "Review first" makes a draft to edit). It builds `CareerConvoy-<version>.zip`, creates release
  `v<version>` with the notes of all pull requests since the last release and posts it to
  Discord. Servers install it with `./server.sh update`. Step by step: `docs/releasing.md`.
- Pull request text becomes the release notes (GitHub and Discord): follow
  `.github/pull_request_template.md` – short bullet points for players and server owners, no file
  names, commits, tests or code details.
- See `docs/development.md` for the layout of the code and how the mod works inside.

## Branch names

Name every branch after what it does: `<type>/<topic>`, lowercase, words joined with hyphens.

| Type | For | Example |
|---|---|---|
| `feat/` | a new feature or a visible improvement | `feat/rope-ground-marker` |
| `fix/` | a bug fix | `fix/rope-after-reset` |
| `refactor/` | cleaner code, same behavior | `refactor/grab-drawing` |
| `docs/` | documentation only | `docs/server-setup` |
| `ci/` | workflows, build and release tooling | `ci/dev-builds` |
| `chore/` | everything else (versions, cleanup) | `chore/remove-old-settings` |

This also applies in cloud sessions that come with a generated branch name (such as
`claude/<random-words>`): the maintainer's standing permission is to create the branch with the
logical name from `main` and push there instead; don't use the generated one. One branch per topic –
a new topic gets a new branch, even within the same session. Its dev build is then named after it
too (`build-feat-rope-ground-marker`).
