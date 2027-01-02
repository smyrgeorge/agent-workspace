# Agent workspace

**A crew of coding agents on one project, run from one app in Emacs.**

Agent workspace has several coding agents work on one project at once, as a **crew**. Each agent has a name, a role, a
colour and a state, and works in its own git worktree, on a branch of its own for each piece of work, so agents don't
get in each other's way or touch your checkout. Each is an [agent-shell](https://github.com/xenodium/agent-shell)
session. Its role, a Markdown file, says what it does and may do. One app shows it all: the project's issues on the
left, a stage with a pane per agent beside them, and an Activity panel where the crew talks to you. Agents take
ready issues by themselves, hand work on to each other through the issues, and wait for you to merge what they built.

![The crew's app: the issues and the minimap on the left; the stage beside them, ada's pane open, the other agents folded to bars, then the pulse's, the monitors' and the Activity panel's bars](docs/images/app.png)

> [!NOTE]
> Agent workspace is young and under active development. Its issues are [Beads](https://github.com/gastownhall/beads)'
> (`bd`): there are no other issue trackers yet. Expect rough edges, and please
> [report what you find](https://github.com/smyrgeorge/agent-workspace/issues).

## Features

### The crew

- **A crew on one project**, each agent with a name, a role, a colour and a state, in one app: the issues, a stage
  with a pane per agent (your favourites first, `M-*` going through them), and an Activity panel.
- **A worktree per agent, a branch per piece of work**, named after its issue (`fix/demo-a1b-lexer-escapes`). A role's
  other repositories too: an issue labelled for one gets its agent a worktree of it, on the issue's branch.
- **Roles as Markdown files**: what an agent may do without asking, what it may never do, its model, permission mode,
  the issues it takes, where its finished work goes, and its instructions. Twelve ship with the package.
- **Crews as Markdown files**: the agents a crew should have, made at once. Three ship with the package.
- **Any agent agent-shell runs**: Claude Code by default; Codex, Gemini CLI, OpenCode, Qwen Code, Copilot, Goose and
  Cursor too.
- **Workers**: one pool of agents with no role of their own. Each takes the role of the issue it's given, in a fresh
  session. The pool grows and shrinks by itself, as issues wait, unless you turn that off.
- **Loops**: the crew's coordinator gives each free worker the next ready issue, claimed so two never get the same one. A
  worker naps when nothing is left.
- **Fixed agents**: a lead, a scribe. Each keeps its role and its conversation, and gets only what you give it.
- **Work handed on through issues**: builder, tester, documenter, reviewer, then merged once approved; changes go
  back to be built, by the first worker free.
- **A lead**: a role that answers your questions about the crew, and runs it on your word.
- **Saved crews**, per project, started again as the app opens.
- **Driven from the shell** with one command, `bin/agent-workspace` (JSON replies): for you, your scripts, and the
  agents.

<p align="center">
  <img src="docs/images/stage.png" width="480" alt="The stage: ada's session at work on her issue, her plan on her canvas below it, ken's bar, sam's bar with its hand raised and its buttons, then the pulse's, the monitors' and the Activity panel's bars">
</p>

### Flows

- **A flow is the path one kind of issue takes**, written in a file of the project's: its steps, whose each one is, and
  where each outcome leads. A change is built, then reviewed, then merged; one the reviewer sends back is there for
  any free worker. A project has [as many flows as it needs](docs/working-together.md#flows).
- **Steps of your own**: put one where you want a say, before the merge for example. The work waits there for your
  approval, and goes on once you give it.
- **Every issue on its step**: a bar on the stage counts the issues moving, waiting for you and sent back. Its pane has
  what waits for you first, then the flows as a graph, each open issue on the step it's at, with its agent and how long
  it's been there. A step can name what's inside it (its suite, its merge), shown as its agent's commands run.
- **Four to start with**: [the starter flows](docs/roles.md#the-starter-flows) build a change (with your approval before
  the merge, or with you as the reviewer, if you like) or investigate a problem. Add one to the project and change it as
  you like. [Agent workflow](https://github.com/smyrgeorge/agent-workflow), a package of its own, reads them.

<p align="center">
  <img src="docs/images/flow.png" width="480" alt="The flow's pane on the stage: its bar's figures; the issues waiting for you; the flows as a graph, two unfolded, their steps with the issues at them and the arrows between, one folded to a box with its count; then each issue in a flow, its step, its agent, for how long and its state">
</p>

### The issues

- **The project's issues beside the agents**: what waits for you first, then in progress, ready and blocked, each by
  role and epic, deferred, done today. `t` gives one to an agent; `RET` reads one below the list, or in the stage's
  place (`o`): who holds it, the roles it went through, its story, its branch and links.

<p align="center">
  <img src="docs/images/issues.png" width="300" alt="The issues: in progress by role with their agents, ready by role and epic, blocked, done today, each section with its count; below the list, an issue read: who holds it, the roles it went through, its acceptance criteria and its story">
</p>

### Talking with the crew

- **The Activity panel**: one chat for the crew, and all it does, on the stage. Their answers, their issues, raised
  hands, messages between agents, monitors firing, and your messages (`#ada fix the test`), filtered as you like.
- **Raised hands answered from one place**: a permission or a question, as buttons, across the crew.
- **Agents asking each other**, through an inbox, as data: on, ask you first, or off.
- **An inbox for events from outside**: a script, CI or a timer sends one, delivered when its agent is free.

<p align="center">
  <img src="docs/images/activity.png" width="480" alt="The Activity panel full size: your messages and the agents' answers, messages between agents, issues claimed and closed, a monitor firing, a raised hand with its buttons, an issue offered to a free agent, and the compose line">
</p>

### Watching the crew

- **A minimap**: what each agent did, minute by minute, and the files two agents change (a merge conflict later).
- **The crew's pulse**: a bar after the agents' with the issues closed, how long they take, what they cost today, the
  agent whose work has stalled and the worst bottleneck; its pane the agents stalled, the flow by role (when each role's
  issues clear, and with one more agent), each agent (its state, for how long, its issue), the hands waiting on you,
  each role's work hour by hour, where an issue's time goes, closed a day, the tokens and cost by role, issue and day,
  and the work sent back.

<p align="center">
  <img src="docs/images/pulse.png" width="480" alt="The pulse's pane on the stage: the issues closed today, how long they take, the hands waiting on you and today's cost as tiles, then the agent stalled, the flow by role, each agent and the hands waiting">
</p>

### Monitors

- **Monitors**: what you'd do to the crew by hand, again and again, written once in a file of the project's: nudge a
  stalled agent, remind you of a hand left raised, start a workflow every morning. The crew does it on a schedule or
  when something happens (an agent stalled, a hand left raised, an agent stuck): a message sent, a workflow started,
  an agent started again, your function called, you told after its last try. Each firing in the Activity panel with
  whether it helped; a bar after the pulse's with the last firing and the next, its pane each monitor and its recent
  firings. Two to start with, every crew's: a stalled agent reported to the lead, and the lead and the scribe started
  again, fresh, after 10 minutes at rest; a file of the same name changes, replaces or turns one off, the project's for
  the team, yours for you. Temporary ones too, made from the shell by an agent or a script waiting for something (an
  agent at rest, an issue closed, CI done): its message sent once it happens, then gone.

<p align="center">
  <img src="docs/images/monitors.png" width="480" alt="The monitors' pane on the stage: each monitor, its status, when it fires, what it does (a long message wrapped whole), its last firing and its next; then the recent firings, each with its agent and its outcome">
</p>

### Merging

- **Your checkout stays yours**: you review and merge each agent's branch, or the crew's reviewer does.
- **Branches to merge**: each with its commits ahead and behind, and whether it merges cleanly, merged with one key.

<p align="center">
  <img src="docs/images/branches.png" width="640" alt="The branches to merge, in the stage's place: each agent's branch, ahead and behind, whether it merges cleanly, its agent's state">
</p>

## Extensions

An extension is a package of its own, built on Agent workspace's public functions and hooks alone
([the Emacs Lisp interface](docs/lisp.md)). Install and turn on the ones you want: Agent workspace works the same
without them.

- **[Agent workspace Telegram](https://github.com/smyrgeorge/agent-workspace-telegram)**: the crew in a Telegram group,
  through a bot of yours that Emacs runs. Talk to its agents and answer their raised hands, a topic per agent, and
  follow its agents, issues, monitors, activity and pulse from your phone. Installed as Agent workspace is
  (`(package-vc-install "https://github.com/smyrgeorge/agent-workspace-telegram")`, or
  [another way](https://github.com/smyrgeorge/agent-workspace-telegram#install)), then turned on with
  `(agent-workspace-telegram-mode 1)`.
- **[Agent workspace remote](https://github.com/smyrgeorge/agent-workspace-remote)**: the crew's heavy jobs, such as
  builds and test suites, on other machines over SSH. A shell command runs one there, on a synced copy of a folder, and
  a flow runs a merge's suite, or a step's command, there with `runs-on`. A pane of the app shows each machine's load
  and jobs. Installed likewise
  (`(package-vc-install "https://github.com/smyrgeorge/agent-workspace-remote")`, or
  [another way](https://github.com/smyrgeorge/agent-workspace-remote#install)), then loaded with
  `(require 'agent-workspace-remote)`. List the project's machines in its `crew.json`
  ([how](https://github.com/smyrgeorge/agent-workspace-remote/blob/main/docs/machines.md)), then trust each with
  `M-x agent-workspace-remote-trust`.

## A role

A Markdown file in the project's `.agent-workspace/roles/`:

```markdown
---
description: tests built work, reproduces a bug as a failing test
tools: Read, Grep, Glob, Edit(tests/**), Write(tests/**), Bash(git add:*), Bash(git commit:*), Bash(bd:*)
deny: Bash(git push:*)
labels: test
hands-to: documenter, reviewer
returns-to: builder
max: 2
icon: md-flask ⚗
colour: yellow
---
Test what the builder built against its issue, then run the whole suite.
```

Its front matter says what its agents may do, which issues they take (`labels`), and where they hand them when done.
The text after it is their instructions. The package ships starters: the roles `scribe`, `investigator`, `builder`,
`reviewer`, `tester`, `documenter`, `triager`, `planner`, `designer`, `security`, `profiler` and `lead`, the crews
`small`, `full` and `extended`, the monitors `stuck-on-issue`, `idle-too-long` and `stuck-on-leftover`, and four
[flows](docs/roles.md#the-starter-flows) to add to a project: `build`, `build-with-approval`, `build-alone` and
`investigate`. Every key: [Roles and crews](docs/roles.md), [Monitors](docs/monitors.md#the-starters).

## Requirements

- Emacs 29.1 or later, running as a server (`M-x server-start`): the command reaches Emacs through `emacsclient`.
- [agent-shell](https://github.com/xenodium/agent-shell), installed as a dependency.
- [Agent UI](https://github.com/smyrgeorge/agent-ui), not on MELPA yet: install it from GitHub first.
- `git`, and [Beads](https://github.com/gastownhall/beads)' `bd` for the crew's issues.
- An agent agent-shell runs: Claude Code by default.

## Install

Agent workspace and Agent UI aren't on MELPA yet. Install both from GitHub.

With `package-vc` (Emacs 29+):

```elisp
(package-vc-install "https://github.com/smyrgeorge/agent-ui")
(package-vc-install "https://github.com/smyrgeorge/agent-workspace")
```

With `use-package` (Emacs 30+):

```elisp
(use-package agent-ui
  :vc (:url "https://github.com/smyrgeorge/agent-ui" :rev :newest)
  :config (agent-ui-mode 1))

(use-package agent-workspace
  :vc (:url "https://github.com/smyrgeorge/agent-workspace" :rev :newest)
  :config
  (server-start)
  (agent-workspace-mode 1))
```

With [straight.el](https://github.com/radian-software/straight.el):

```elisp
(straight-use-package
 '(agent-ui :host github :repo "smyrgeorge/agent-ui"
            :files (:defaults "bin" "skills" "assets")))
(straight-use-package
 '(agent-workspace :host github :repo "smyrgeorge/agent-workspace"
                   :files (:defaults "bin" "skills" "docs" "starters")))
```

With Doom Emacs, in `packages.el`:

```elisp
(package! agent-ui
  :recipe (:host github :repo "smyrgeorge/agent-ui"
           :files (:defaults "bin" "skills" "assets")))
(package! agent-workspace
  :recipe (:host github :repo "smyrgeorge/agent-workspace"
           :files (:defaults "bin" "skills" "docs" "starters")))
```

The package needs its `bin/`, `skills/`, `docs/` and `starters/` folders, not only its Lisp files: keep them in your
recipe's `:files`. `skills/` and `docs/` are what its agents read to know how a crew works.

## Setup

```elisp
(require 'agent-workspace)
(server-start)            ; bin/agent-workspace reaches Emacs through it
(agent-workspace-mode 1)
```

`agent-workspace-mode` ties the agent workspace to Emacs. A crew's agent is told what it is as its session starts, the
app's buffers are shown where they belong, its agents' canvases and panels go on their panes, and the crews' agents
stop as Emacs quits. Only `agent-workspace.el` loads with Emacs: the rest loads the first time you use it. Turn on
Agent UI too (`(agent-ui-mode 1)`, see [its setup](https://github.com/smyrgeorge/agent-ui#setup)), so the agents get
their canvases.

The app's keys are plain Emacs bindings in its buffers. In an agent's own session, the same keys work after a prefix
you bind:

```elisp
(with-eval-after-load 'agent-shell
  (define-key agent-shell-mode-map (kbd "C-c w") agent-workspace-session-map))
```

Then, in a git repository with a commit, `M-x agent-workspace-open` opens its crew's app. The stage is empty the
first time: `c` makes an agent, or a whole crew. [Getting started](docs/getting-started.md) goes through a first crew.

## Try it from a shell

The command is `bin/agent-workspace` in the package's folder (its full path is in `agent-workspace-command`). Any shell
in a project can use it while Emacs runs its server, and any other naming the project (`--project DIR`):

```sh
alias agent-workspace="$(emacsclient --eval 'agent-workspace-command' | tr -d '"')"

agent-workspace crew full                       # the agents the crew file full has, made: ada, grace, linus
agent-workspace new --role tester --name ken    # one more agent
agent-workspace new --role tester --once --prompt "Reproduce demo-a1b"   # for one job, then gone
agent-workspace status                          # the crew as it is
agent-workspace give demo-a1b --to grace        # an issue given to grace, as t does
agent-workspace send --to grace --from ci "The build broke on main"   # an event, delivered when she's free
```

Every reply is JSON: `{"ok":true,...}`, or `{"ok":false,"error":"..."}` saying what's wrong.
[The command line](docs/command-line.md) has every operation.

## How it works

Emacs runs each agent as an agent-shell session in its own worktree, `.agent-shell/worktrees/NAME`, and follows
its session's events: its state is never polled. The issues come from `bd`, in the background, again after each
agent's `bd` command and at the end of each turn. An agent works on the branch made for its issue, one issue at a time, moves
issues with `bin/agent-workspace` alone (`bd`'s own commands for it are denied it), and sees its crew and messages another with `bin/agent-workspace`. Emacs tells which agent
ran a command by its processes, not by what its shell says. The crew is saved per project in
`.agent-shell/agent-workspace/crew.json`, beside its Activity panel's feed and its inbox, never committed; the project's
own crew, committed in `.agent-workspace/crew.json`, is read under it.

## Documentation

- [Getting started](docs/getting-started.md)
- [The app](docs/the-app.md): opening it, the issues, the stage, the pulse, the flow, the monitors, the keys, the
  minimap, the crew under treemacs, the Activity panel, raised hands, the branches to merge
- [Agents](docs/agents.md): making one, its worktree, its states, its branches, what you do to one, its panels, the
  saved crew
- [Roles and crews](docs/roles.md): role files, the starters, crew files, agents other than Claude Code
- [Working together](docs/working-together.md): loops, work handed on through issues, agents asking each other, the
  lead, the inbox
- [Monitors](docs/monitors.md): files that act on the crew on a schedule or an event, their trust, their outcomes
- [The command line](docs/command-line.md)
- [Customization](docs/customization.md), [the Emacs Lisp interface](docs/lisp.md)

## Development

```sh
make deps        # clone the dependencies into .deps/
make compile     # byte-compile, warnings as errors, several files at once (JOBS=1: one by one)
make lint        # package-lint and checkdoc
make test        # the unit tests, in emacs -Q, a file per Emacs (git, bd, perl on PATH; JOBS=1: in one); on a Mac, in Docker
make AGENT_UI=~/dev/agent-ui test   # against a working copy of Agent UI
make melpazoid   # the checks MELPA's reviewers run (scripts/melpazoid.sh: Docker; Agent UI installed first)
scripts/release.sh   # a release: agent-workspace.el's version tagged (vX.Y.Z) and pushed, checked first
```

The screenshots in this README and in the docs are made by a script, `scripts/media.sh` (macOS: it uses
`screencapture`), from the scenes in `scripts/media/media.el`:

```sh
make media-deps   # the dependencies, and doom-themes for the look
make media        # every screenshot, into docs/images/
scripts/media.sh pulse branches   # only those
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
