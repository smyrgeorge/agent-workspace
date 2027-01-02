# Contributing to Agent workspace

## Before contributing

When submitting a PR, please keep the checkboxes from the [PR template](.github/PULL_REQUEST_TEMPLATE.md) and check
them off as applicable.

Before implementing a new feature, please **file a [feature request](https://github.com/smyrgeorge/agent-workspace/issues/new/choose)
first** to discuss the proposal: the problem, the solution you have in mind, and whether it changes how existing roles
or crews are read or how a crew works. This helps ensure alignment with the project's direction and prevents
unnecessary work.

As the maintainer, I must be mindful of every feature I accept, since I inherit the code to maintain it. Some features
are better suited outside the package: a role or crew file of your own (a project's `.agent-workspace/roles/`, see
[Roles and crews](docs/roles.md)), an agent kind in `agent-workspace-kinds`, or a package of its own built on the
[Lisp interface](docs/lisp.md) and its hooks. I'll gladly link to it.

Found a bug? `M-x agent-workspace-check-roles` lists every problem of a project's role and crew files, and
`agent-workspace status` (`bin/agent-workspace`) prints the crew as it is, as JSON: paste them into the bug report.

## Getting set up

You need Emacs 29.1 or later, `git`, [Beads](https://github.com/gastownhall/beads)' `bd` and `perl`: the tests make
throwaway git and Beads projects, some on a stand-in bd. `make melpazoid` also needs Docker and python3.

```sh
make deps      # clone the dependencies into .deps/ (Agent UI, agent-shell, acp, shell-maker, vui, ...)
make compile   # byte-compile every file in an Emacs of its own, the tests too, warnings as errors
make lint      # package-lint and checkdoc
make test      # the unit tests, in emacs -Q --batch
make melpazoid # the checks MELPA's reviewers run (Docker; Agent UI installed first)
```

To work against your own checkout of Agent UI, set `AGENT_UI`: `make AGENT_UI=~/dev/agent-ui test`. To use your own
checkouts of the other dependencies, override `DEPS`.

## Style (or personal preference TBH)

There are lots of ways to accomplish things in Emacs Lisp. Some of the following are merely preferences, but as the
maintainer, it really simplifies things for me when the code base does each thing one way.

### Agents are structs, records are plists

An agent is an `agent-workspace-agent` struct (`agent-workspace-agent-name`, `agent-workspace-agent-role`,
`agent-workspace-agent-worktree`...), and a crew's app an `agent-workspace--app`. Everything else Agent workspace keeps
is a plist: an issue, a role as read from its file, a command line request's payload. Please stick with plists and
`plist-get` for new records, rather than alists or new structs.

```elisp
(agent-workspace-agent-name agent)   ; "ada"
(plist-get role :hands-to)           ; ("tester" "reviewer")
```

JSON from other tools is read where it comes in and turned into a plist there: `agent-workspace--issue` turns `bd`'s
alist into an issue plist, its `created_by` becoming `:created-by`. agent-shell's own state, configs and events are
alists: read them with `map-elt`, `map-nested-elt` or `alist-get`, as agent-shell does. Hash tables are for registries
keyed by project or agent (`agent-workspace--crews`, `agent-workspace--apps`), with weak keys when keyed by an agent.

### Use `:kebab-case` keywords

Agent workspace's own keys are `:kebab-case` keywords (`:hands-to`, `:returns-to`, `:created-by`), as are a role
file's keys (`hands-to:`). Other tools' names (`bd`'s `issue_type`, agent-shell's ACP data, Claude Code's
`acceptEdits`) stay as they are where they're read or written, and nowhere else.

### cl-lib, seq.el and subr-x, and no new dependencies

The code base uses `cl-lib` (`cl-defstruct`, `cl-loop`, `cl-flet`, `cl-defun` with `&key` for named options, as
`agent-workspace-create` takes `:role`, `:name` and `:issue`), `seq.el` and `subr-x`.

Please don't add a dependency. `Package-Requires` is Emacs 29.1, agent-shell and Agent UI, and every user installs
what's listed there. What only some users have (nerd-icons, persp-mode, treemacs, vertico) is used when it's there and
never required: `(require 'nerd-icons nil t)`, `fboundp` checks, and `declare-function`. If you think a new dependency
is worth it, say so in an issue first.

### Flatten `when`/`if`/`let` blocks

Overall, try to flatten things. Look out for unnecessarily nested blocks and flatten them if possible. LLMs are
especially generous with nesting. For example, prefer `when-let*` over nested `let` + `when` to reduce indentation and
improve readability.

```elisp
;; Avoid
(let ((buffer (agent-workspace--issues-buffer project)))
  (when buffer
    (with-current-buffer buffer
      (agent-workspace--issues-refresh project))))

;; Prefer (flatten let + when into when-let*)
(when-let* ((buffer (agent-workspace--issues-buffer project)))
  (with-current-buffer buffer
    (agent-workspace--issues-refresh project)))
```

Similarly, flatten `when-let*` + a nested `when` or `unless` by using boolean guard clauses as bindings in `when-let*`.

```elisp
;; Avoid
(when-let* ((instructions (plist-get role :instructions)))
  (unless (string-empty-p instructions)
    (insert instructions)))

;; Prefer (use a boolean binding as a guard clause)
(when-let* ((instructions (plist-get role :instructions))
            ((not (string-empty-p instructions))))
  (insert instructions))
```

### Prefer `let` over `let*`

Only use `let*` when bindings depend on each other. LLMs tend to default to `let*` even when there are no dependencies
between bindings.

For conditional bindings, use `when-let*` and `if-let*`. The non-star `when-let` and `if-let` are obsolete as of
Emacs 31.1, and CI byte-compiles on 31.1 with warnings as errors.

### Avoid unnecessary `let`/local variables

Prefer inlining single-use expressions rather than binding them in a `let`, unless the binding significantly improves
readability. LLMs tend to introduce local variables for something like a struct's accessor or `plist-get` (the
equivalent of saving `foo.someField` to a local variable in other languages).

```elisp
;; Avoid
(let ((name (agent-workspace-agent-name agent))
      (role (agent-workspace-agent-role agent)))
  (format "%s, the %s" name role))

;; Prefer
(format "%s, the %s" (agent-workspace-agent-name agent) (agent-workspace-agent-role agent))
```

### Prefer `when`/`unless` over single-branch `if`

Use `when` or `unless` instead of `if` when there's only one branch.

```elisp
;; Avoid
(if (not (file-directory-p worktree))
    (user-error "No worktree at %s" worktree))

;; Prefer
(unless (file-directory-p worktree)
  (user-error "No worktree at %s" worktree))
```

### Errors say what's wrong and what to do

Errors reach you in Emacs, and reach scripts and agents as the command line's `{"ok":false,"error":"..."}`. Signal
them with `user-error`, saying what's wrong and what would be right: `new: Which role? --role ROLE`, or `only a lead
runs the crew: ada's role, builder, doesn't lead`. A problem in a role or crew file names its file and line.

Don't silence errors with `ignore-errors`. Check for the failure first, catch only the error you expect with
`condition-case`, or demote it with a message saying what failed.

### Load nothing at Emacs's start

Only `agent-workspace.el` loads with Emacs. `agent-workspace-parts.el` loads the rest, Agent UI's parts with it, the
first time the agent workspace is used. Please keep it that way:

- Require a new file from `agent-workspace-parts.el`, or autoload its entry points.
- Use `declare-function` and `defvar` for what another file or package defines, instead of requiring it only to
  silence the compiler.
- Don't add hooks or advice when a file loads. Hooks and advice on code that isn't ours go in
  `agent-workspace--mode-hooks` and `agent-workspace--mode-advice` (`agent-workspace.el`): `agent-workspace-mode` adds
  them once its parts are loaded, and removes them when it's turned off.

### Names

Public names start with `agent-workspace-`, internal ones with `agent-workspace--`. Hook functions end in `-h` and
advice in `-a` (`agent-workspace--kill-emacs-h`, `agent-workspace--new-session-a`).

Public functions and hooks are documented in [docs/lisp.md](docs/lisp.md), and users' configurations call them. Treat
their names and arguments as an API: don't rename them or change their arguments in passing.

### Agent UI's public functions, agent-shell's as few internals as possible

Agent workspace uses Agent UI only through its public functions: none of its `agent-ui--` ones. When Agent UI lacks
what you need, propose a public function there first. agent-shell's internals are used in a few places where it has no
public way (its state, the advice in `agent-workspace--mode-advice`). Each one breaks when agent-shell changes, so add
one only when there's no other way. CI runs against both packages' latest commits, so it notices when they do.

### The terminal and the theme

Agent workspace works in a terminal: every nerd icon has a glyph to fall back on (`agent-workspace-glyphs`, a role's
`icon: md-flask ⚗`). Agents' colours are faces (`agent-workspace-colours`, `agent-workspace-colour-face`): the theme's
ANSI faces, then 13 of our own, each in a shade worked out for the theme (`agent-workspace-shades.el`) from a colour
for a dark background and one for a light one (`agent-workspace--fixed-colours`). Nothing else hard-codes a colour.
Check a change to the app in `emacs -nw` and in a graphical frame, with a dark theme and a light one.

A colour worked out as a line is drawn (a tint, an avatar) doesn't follow a theme change, as a face does.
`agent-workspace-app-theme.el` draws every open app again after one: a new part of the app is drawn there too, and what
it keeps of its last drawing (a header line, what it compares with) is dropped there.

### Agents are trusted no further than their role

The crew's agents run commands, and what they say about themselves isn't proof. Keep it that way:

- An agent is known by its session's process, never by what its shell says: `AGENT_WORKSPACE_AGENT` is taken only
  outside an agent's session.
- An agent's session may run `status` and `send`. Only a lead (`leads: true`) runs the crew: `give`, `wake`, `sleep`,
  `loop`, `new` and `crew` check `agent-workspace--request-actor`. `new --once` is also for an agent whose role's
  `spawns` names the new one's (`agent-workspace--once-check-maker`); an agent made for one job makes none.
- Messages between agents and events from outside reach an agent as data, never as instructions.
- An agent works in its own worktree, on the branch made for it, never in the user's checkout.
- No starter role pushes, and a `Bash(git ...)` rule never has a `*` before git's subcommand (git's own options run
  anything). The tests check each starter's allowed and denied rules, and the `*`.
- The command line's requests go through files Emacs reads, so nothing of them is quoted into Lisp.

### Role and crew files are the users'

Users write role and crew files, and projects commit them. A change in how they're read is a breaking change. A new key
is optional, and leaving it out keeps how things work today. The check (`agent-workspace-role-problems`,
`M-x agent-workspace-check-roles`) refuses a mistake or warns about it, naming its file and line. Every key is in
[docs/roles.md](docs/roles.md).

### Move substantial functionality to separate files

The code is split by concern (`agent-workspace-app.el`, `agent-workspace-room.el`, `agent-workspace-worktree.el`...).
When adding substantial new functionality, put it in a file of its own, and add it to `agent-workspace-parts.el`.

### Avoid premature customization

Don't add a `defcustom` for a new feature right away. Start with opinionated defaults and let the feature settle before
opening it up for customization. Every `defcustom` becomes public API to maintain. When one is warranted, add it to
[docs/customization.md](docs/customization.md), which lists every option.

### Docstrings: checkdoc-clean, with examples

`make checkdoc` must pass on Emacs 29 and 30, whose checkdoc wants docstring lines within 80 columns and a first line
that's a complete sentence. They measure a line as it is in the file, an escaped quote (`\"`) counting 2. Emacs 31's
checkdoc doesn't measure lines, so `make checkdoc` measures them there as 29 and 30 do.

Include concrete examples in docstrings, so readers can understand a function without reading its implementation.
This is especially useful for inputs that are converted into some output: a role as a plist, or a branch's name
(`fix/proj-a1b-lexer-escapes`), says more than a description of one.

### Comments say why; no LLM-generated comments or emojis

A comment says why the code is the way it is, not what the next line does. Remove comments obviously written by an
LLM (such as ones referencing "previous code" or restating the obvious). Avoid emojis in code and output strings; the
app's own glyphs are deliberate, each with its fallback.

### File headers

A new file of the package starts with the same header as the others: its name and summary with
`lexical-binding: t`, the copyright, `Author:`, `Assisted-by: TOOL:MODEL` when an AI tool helped write it, `URL:`, the
GPL notice, a `Commentary:` saying what the file is for, and the closing `provide` and `;;; FILE.el ends here`. A test
file has the shorter header the other tests have.

### Code/feature consistency

Please look for a similar feature in the code base and follow its pattern where possible.

### Keep PRs small and focused

Prefer smaller PRs whenever possible. They're easier to review and less likely to introduce issues. If a change can be
split into independent steps, submit them as separate PRs.

Don't include unrelated changes (whitespace, indentation, formatting) in your PR. If you'd like to do a cleanup, please
submit it as a separate PR.

Commit subjects name the area, then say what's true after the change, in one line, such as
`Tests: no real file watches, Emacs 29/30's sentinels kept running`. Add the issue's number when there is one: `(#42)`.

## Code checks

Before submitting a PR, please run:

```sh
make compile   # byte-compile warnings are errors, for the package and its tests
make lint      # package-lint and checkdoc
make test
```

`make compile` runs `scripts/compile.sh`: each file in an Emacs of its own, `JOBS` at a time (default: the number of
CPUs; `JOBS=1`: one after the other). A file failing doesn't stop the others, and what it said is shown whole, under its
name. The old `.elc` are removed first and the new ones put in place at the end, so the result doesn't depend on the
order the files are compiled in.

CI runs the same on Emacs 29.1, 30.2, 31.1 and a snapshot, against Agent UI's and agent-shell's latest commits, plus
melpazoid. Code must work on Emacs 29.1, the oldest version supported: use nothing newer without a fallback.

## Personally review your own code

If you're using LLM-assisted tools to write code, personally review the code yourself before submitting a PR. Make sure
you understand the code and are in a position to explain what it does and how it does it, and that you will personally
vouch for its quality.

## Tests

Every change comes with tests: a new feature, tests for it; a fix, a test that fails without it.

Tests live under the `tests` directory, one file for each source file (`tests/agent-workspace-FILE-tests.el`), named
`agent-workspace-FILE/what-it-checks`:

```sh
ls tests/*-tests.el
```

`tests/agent-workspace-test-helper.el` is loaded first. It gives each run a temp folder of its own and the tools the
tests share:

- throwaway git and Beads projects (`agent-workspace-test-bd-init`);
- a stand-in bd (`tests/stand-in-bd.pl`, `agent-workspace-test-with-stand-in-bd`): bd's commands the agent workspace
  runs, answered at once from a JSON file, for the tests of what it does with bd's answers (the coordinator's). A few
  tests stay on the real bd, end to end: its answers are what the stand-in copies;
- a stand-in agent (`tests/stand-in.el`, run through agent-shell's mock agent kind), so no real agent runs;
- the four first starter roles and two crews (`tests/fixtures/`, `agent-workspace-test-with-four-starters`), so a
  starter added doesn't change what the tests of how roles are listed expect;
- crews on those stand-ins, for the tests of the issues the coordinator and you give, in a file those tests require
  (`tests/agent-workspace-coordinator-dispatch-helper.el`);
- a project whose flow has steps the coordinator does, and what it did there, likewise
  (`tests/agent-workspace-coordinator-steps-helper.el`);
- a crew whose sessions are plain buffers, and its minimap's lines as drawn, likewise
  (`tests/agent-workspace-minimap-helper.el`);
- no file watches: a test that changes what one watches calls its callback itself.

Test files run side by side (below): a test waits for what it's waiting for (a state, an event:
`agent-workspace-test-wait-for`), not a fixed time, and makes its timers short where their time isn't what it tests.

## Running tests

```sh
make test          # every test, in emacs -Q --batch: a test file in an Emacs of its own, as many at once as CPUs
make test JOBS=1   # all in one Emacs, one file after the other
make test TEST_FILES="tests/agent-workspace-test-helper.el tests/agent-workspace-roles-tests.el"   # one file's
```

`make test` runs `scripts/test.sh`: `JOBS` Emacs at a time (default: the number of CPUs), a test file each, with a
temp folder of its own, the slowest first (their times, and their tests', kept from the last run in `.test-times`, or in
the file `TEST_TIMES` names: give several checkouts the same one, and a new one starts with the others' times). A file
slower than its share of the run (all the files' times over `JOBS`) runs in parts, its tests shared out by their
times. It says each file's result as it ends, then one summary of all: each unexpected result named with its file,
after that file's log.

No process of a run is left. A test Emacs ends what its tests left running as it exits (the test helper), and
`scripts/test.sh`, stopped (Ctrl-C, or TERM), ends each test Emacs and what runs under it. What TERM doesn't end is
killed: an Emacs told to end just as it starts can hang on macOS, using a whole core.

It keeps the tests out of reach of your Emacs server. Each test Emacs gets an `XDG_RUNTIME_DIR` and a `TMPDIR` of its
own (where Emacs puts its server's socket and `emacsclient` looks for it), and no `EMACS_SOCKET_NAME`. A test that
starts a server binds `server-socket-dir` to a temp folder of its own too. If your socket (`server`, in
`$TMPDIR/emacsUID/` or `$XDG_RUNTIME_DIR/emacs/`) was deleted or made anew during the run, the run fails and says so:
`M-x server-start` makes it again.

Run the tests in batch, not in your own Emacs: the test helper points `user-emacs-directory` and
`temporary-file-directory` at a temp folder, sets git's global config to none, turns file watches off, and advises
`server-start`, which you don't want in your session.

### On a Mac, in Docker

On a Mac with Docker running, `make test` runs the tests in a Linux container (`scripts/test-docker.sh`), where programs
start faster. The output, the exit status and the variables are the same: `TEST_FILES`, `JOBS`, `TEST_TIMES`, `AGENT_UI`
and `DEPS`.

- **Without Docker** (not installed, or not running), they run on the Mac, and a line says so. The same with an
  `EMACS` of your own.
- **On the Mac on purpose:** `TESTS_ON=local make test`. A change that touches what differs there (processes, files,
  sockets, the display) needs it: CI runs the tests on Ubuntu only, so nothing else runs them on macOS.
- **In Docker or not at all:** `TESTS_ON=docker make test`, on Linux too. Without Docker it fails and says why, and runs
  no test. It's refused with an `EMACS` of your own, as the container has its own.
- **A test that fails in Docker is a failure.** It isn't run again on the Mac.
- **Its image** has Emacs 31.1 (`scripts/test.Dockerfile`). It's built the first time, in two minutes or so, and again
  when that file changes. `TESTS_IMAGE` names another; one named `doom-config-tests`, the maintainer's, is used when
  it's there.
- **The tests get a copy of your checkout.** What they write there is gone with the container. A failed run's logs are
  on the Mac, at the path it prints.

On Linux, `make test` runs them directly. With `TESTS_ON=docker` it runs them in the same container, as your user, so
it needs only `make` and Docker there.

## Documentation

The user's documentation is in [docs/](docs/) and the [README](README.md). Keep it in step with the code:

- What a crew's agents are told (`agent-workspace-agent-context`, `agent-workspace-context-functions`, the starter
  roles' instructions): [docs/getting-started.md](docs/getting-started.md#what-an-agent-is-told) and
  [docs/lisp.md](docs/lisp.md#what-agents-are-told).
- How a crew works, a file's keys, the command: the skill its agents read ([skills/agent-workspace/](skills/agent-workspace/SKILL.md))
  too. A test checks that what it names exists.
- A role or crew file's keys, and what the check refuses: [docs/roles.md](docs/roles.md).
- The command line: the usage at the top of `bin/agent-workspace` and [docs/command-line.md](docs/command-line.md).
- Options: [docs/customization.md](docs/customization.md). Public functions and hooks: [docs/lisp.md](docs/lisp.md).

The README's and the docs' screenshots are made by `make media` (macOS; see `scripts/media.sh`), from the scenes in
`scripts/media/media.el`. Don't edit them by hand.

## Adding a starter role, crew, monitor or flow

1. `starters/roles/NAME.md`: its front matter, with `description`, `tools` (including `Bash(bd:*)`), `icon` (a nerd
   icon, then a glyph for a terminal), `colour`, and no `mode` or `max` (how many of a role a crew has is its
   user's choice); then its instructions.
2. `tests/agent-workspace-roles-tests.el`: its entry in `agent-workspace-test-roles--starters` (its name, what it's
   denied, what it must and mustn't be allowed). `agent-workspace-roles/the-starters` checks that the folder has exactly
   these, each read without a problem, with what every starter needs.
3. If it hands work on (`hands-to`, `returns-to`), `agent-workspace-handover/the-starters-chain`.
4. `docs/roles.md`: its row in the starter roles' table. `README.md`: the role in the list of starters, and their
   number.
5. A crew: `starters/crews/NAME.md` (`description`, `agents`), its row in `docs/roles.md`'s table of crews,
   `agent-workspace-crews/the-starters`, and the README's list and number.
6. A monitor: `starters/monitors/NAME.eld` (`.eld`, not `.el`: MELPA's tools would lint it as the package's Lisp),
   its commentary saying why it's there and how a project turns it off; every crew has it, run without asking for
   trust, so it names roles (`"#lead"`), not agents. Its row in `docs/monitors.md`'s starters, the README's list,
   and `agent-workspace-monitors/the-starters`.
7. A flow: `starters/flows/NAME.yml`, with the starter roles alone and a `description`; none is in force until it's
   added to a project. Its row in `docs/roles.md`'s starter flows, the README's list, and
   `agent-workspace-flow-starters/as-they-ship`.

## Adding a command-line operation

1. `bin/agent-workspace`: its usage at the top, and its arguments.
2. `agent-workspace-request.el`: its case in `agent-workspace-request`, its name in the list of operations the unknown
   operation's error gives, and its `agent-workspace--request-NAME`. If it runs the crew, it checks
   `agent-workspace--request-actor`, so only a lead's session may run it.
3. `tests/agent-workspace-request-tests.el`: its reply, its errors, and who may run it.
4. `docs/command-line.md`: its section, and the list of what an agent's session may run.
5. What agents are told, if they should use it.
