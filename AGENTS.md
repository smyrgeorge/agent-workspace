# Agent workspace - Project Guidelines

Agent workspace is an Emacs Lisp package: a crew of coding agents on one project, run from one app in Emacs, built on
[agent-shell](https://github.com/xenodium/agent-shell) and [Agent UI](https://github.com/smyrgeorge/agent-ui). This
file is for agents working **on** this repository. What a crew's agents are told is in the code
(`agent-workspace-agent-context` and `agent-workspace-context-functions`) and in the starter roles' instructions
(`starters/roles/`). Change those only when what a crew's agents are told should change.

## Communication norms

PR and issue conversations are human relationships. The maintainer prefers talking directly to humans.

When contributing:

- Write your own PR descriptions and issue comments. Don't have AI generate them.
- If you used AI to research something, summarize the findings in your own words and give your level of endorsement
  rather than pasting AI output verbatim. Concise, human-written summaries save the maintainer from having to parse
  lengthy generated text.
- Review all code in your PR yourself and vouch for its quality.

## Contributing

This is an Emacs Lisp project. See [CONTRIBUTING.md](CONTRIBUTING.md) for style guidelines, code checks, documentation
and testing. Please adhere to these guidelines.

In short, before a change is done:

- `make deps` once, then `make compile` (each file in an Emacs of its own, warnings are errors, the tests' too),
  `make lint` (package-lint and checkdoc) and `make test` all pass. The tests need `git`, Beads' `bd` and `perl` on the
  `PATH`, and run a test file per Emacs, side by side (`JOBS=1`: in one). CI runs them on Emacs 29.1, 30.2, 31.1 and a
  snapshot, against Agent UI's and agent-shell's latest commits, so use nothing newer than Emacs 29.1 without a
  fallback. `make AGENT_UI=~/dev/agent-ui test` runs them against a working copy of Agent UI.
- The change comes with tests (`tests/agent-workspace-FILE-tests.el`). A fix comes with a test that fails without it.
- Tests run with `make test`, in `emacs -Q --batch`. Don't load the test files into a running Emacs: the test helper
  points `user-emacs-directory` at a temp folder, empties git's global config and turns file watches off.
- A change to what agents are told, to role or crew files, or to the command line updates [docs/](docs/) with it, and
  the skill (`skills/agent-workspace/`) and the starters (`starters/`) when they're affected. The tests check the starters as they ship.
- An agent is a struct (`agent-workspace-agent`); other records are plists (`plist-get`). JSON from `bd` is read as
  alists and turned into plists where it comes in.
- Agent UI is used only through its public functions, never an `agent-ui--` one.
- Only `agent-workspace.el` loads with Emacs; everything else loads when first used, so don't make Emacs's startup
  load more. Hooks and advice on code that isn't ours go in `agent-workspace--mode-hooks` and
  `agent-workspace--mode-advice`.
- A new file starts with the header the others have, with `;; Assisted-by: TOOL:MODEL` under its Author line when an
  AI tool helped write it.
