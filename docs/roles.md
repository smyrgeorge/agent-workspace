# Roles and crews

A **role** is what a kind of agent does and may do. A **crew file** lists the agents a crew should have. Both are
Markdown files, as Claude Code's own agents are: a front matter, then text. The package ships starters of both, and a
project adds its own, and you yours. A fixed agent has one role, its own. A
[worker](agents.md#workers) has none: it takes the role of each issue it's given.

## The starter roles

These ship with the package, in `starters/roles/`:

| Role | Does | May |
|---|---|---|
| scribe | writes issues with you | read, `bd`; no edits |
| investigator | investigates what you give it, writes its findings into the issue, hands it to the builders | read, search the web, `bd`; no edits |
| builder | builds what you give it with its tests, runs them, commits on its branch, hands it on (to the testers, the documenters or the reviewers) | edit, commit; never push |
| reviewer | reviews a branch; changes asked go back to the builders. Approved, in a flow with [a merge step](working-together.md#a-merge), it's merged there, by no agent. Else the reviewer merges it, once the whole suite passes in a worktree of its own, without asking you, and closes its issue; a conflict or a failure goes back to the builders | read, `bd`, merge there, then into the main branch; no edits, never push |
| tester | tests built work against its issue, runs the suite, reproduces a bug as a failing test; hands it on (to the documenters or the reviewers), or back to the builders | edit its tests (`tests/`), commit; never push |
| documenter | documents finished features: how to use them, their keys and settings | edit the docs (`docs/`, Markdown), commit; never push |
| triager | triages new issues (labelled `triage`): type, priority, duplicates, splits, then the role that takes each | read, `bd`; no edits; on haiku |
| planner | breaks an epic into issues with acceptance criteria and their order, shown to you before filing | read, `bd`; no edits |
| designer | draws UI and UX mockups on its canvas for you to pick, writes your pick into the issue | read, `bd`, Agent UI; no edits |
| security | reviews a change or the code for vulnerabilities, each finding with its severity, place and fix | read, search the web, `bd`; no edits |
| profiler | measures and profiles, finds the hot spots, proposes fixes with their expected gain | read, `bd`; no edits |
| lead | answers your questions about the crew, runs it when you tell it to: gives an issue, wakes or puts an agent to sleep, turns a loop on or off, messages one ([The lead](working-together.md#the-lead)); keeps the issues as you ask: opens, changes, closes, reopens, deletes; hands a change you give it to an agent of the crew whose role makes it; answers about the project's [agent workflows](https://github.com/smyrgeorge/agent-workflow) and runs them on your word; on the [stuck-on-issue monitor](monitors.md#the-starters)'s reports alone, by itself, checks the stalled agent, nudges it, stops its hung command and tells you | read, `bd`, `bin/agent-workspace`, `bin/agent-workflow`, `ps`, `pgrep`, `lsof`, `kill`; no edits; hands work on and runs workflows only on your word |

- The tester edits only `tests/` without asking, and the documenter only `docs/` and Markdown files. A project whose
  tests or docs are elsewhere changes that in its copy (`M-x agent-workspace-copy-role`).
- The scribe, planner, triager, lead and investigator file issues as [the agent-workspace
  skill](getting-started.md#the-skill)'s `writing-issues.md` says: in a project with
  [flows](working-together.md#flows), with the labels and status `agent-workspace flows` gives, else with the role's
  label alone. A role of your own that files issues can point to it too, and say only what's particular to the project.
- The starters name no `kind`, so they run on `agent-workspace-kind` (Claude Code). They're written for Claude Code:
  their `tools` and `deny` use its syntax.
- The designer's Agent UI tools are named as Claude Code names an MCP server's tools (`mcp__agent-ui`).
- The triager runs on Claude Code's `haiku`. Another agent keeps its own default model: a Claude Code model is set for
  Claude Code only.
- Their colours and icons are in their files. None has a `max`: a crew has as many agents of a role as you add.

## A role file

A front matter, then its instructions:

```markdown
---
description: writes and runs tests
tools: Read, Edit, Bash(npm test:*)
deny: WebFetch
model: haiku
mode: acceptEdits
labels: test
max: 2
icon: md-flask ⚗
colour: yellow
---
Write the tests first, then run them.
```

| Key | What | Check |
|---|---|---|
| `name` | Its file's name, if given | Another: an error |
| `description` | What it does (required) | None, or empty: an error |
| `kind` | Which agent runs it: `claude-code`, `codex`, `gemini-cli`, `opencode`, `qwen-code`, `copilot`, `goose`, `cursor` (`agent-workspace-kinds`). Default: `agent-workspace-kind` (`claude-code`) | Another: an error |
| `tools` | Allowed without asking: Claude Code's `allowedTools`, another kind's own where it takes them ([What holds](#what-holds-kind-by-kind)). A comma-separated line, or a YAML list | Each `Tool` or `Tool(pattern)`, else an error |
| `deny` | Never offered: Claude Code's `disallowedTools`, another kind's own, or asked ([What holds](#what-holds-kind-by-kind)) | The same; on a kind that doesn't hold it, a warning |
| `model` | Claude Code's `fable`, `opus`, `sonnet`, `haiku`, or a model's id (`claude-...`); another agent's own. None, or `inherit`: your default model | Claude Code's not one of `agent-workspace-models`, another's not one of its `:models`: a warning |
| `mode` | Its permission mode: Claude Code's `default`, `acceptEdits` (or `accept-edits`), `plan`, `auto`, `dontAsk`, `bypassPermissions`; another agent's own (Codex's `read-only`...). None: `agent-workspace-permission-mode` (`auto`) for Claude Code; another kind's mode that asks if the role is denied what it doesn't hold, else its own default | Claude Code's not one: an error; another's not one of its `:modes`: a warning |
| `effort` | Its reasoning effort: a level its model offers (`low`, `high`...). None, or `inherit`: your agent's default | Nothing: the levels are its model's. One it doesn't offer isn't set: its session stays at its agent's level |
| `labels` | The issues it's for: their Beads labels. The crew's [workers](agents.md#workers) take them, and this role with each (not a role that `leads`) | |
| `max` | How many of it may run at once: the workers in that role, and its fixed agents. At its max, its next issue waits. None: no limit of its own | Not a whole number above 0: an error |
| `talks-to` | The roles it may [message](working-together.md#agents-asking-each-other) without your OK while the crew asks | Naming no role of the project's, or its own: a warning |
| `spawns` | The roles it may make agents of, each [for one job](working-together.md#an-agent-for-one-job) (`spawns: investigator, tester`). None: it makes none. A lead needs none. No starter has it: a project adds it in its own copy | The same |
| `hands-to` | Where its finished issues [go](working-together.md#work-handed-on-through-issues): roles in order, the first the crew has an agent of; `any`: every role with labels, the agent choosing, or a flow's step, or closed as a duplicate. An issue in a [flow](working-together.md#flows) follows its flow instead | The same |
| `returns-to` | Where work goes back (changes asked, a test failing), to any free worker, in that role. In a flow, its flow says | The same |
| `leads` | `true`: its agents run the crew from their shell ([The lead](working-together.md#the-lead)). Default `false` | Neither `true` nor `false`: an error |
| `repositories` | Other repositories its work changes, each `LABEL: PATH`: an issue labelled LABEL gets its agent a worktree of PATH ([Other repositories](#other-repositories)). A comma-separated line, or a YAML list | An item not `LABEL: PATH`, or two in folders of the same name: an error |
| `runs-on` | The label of the machine its agents run on: `runs-on: heavy` ([On another machine](#on-another-machine)). None: they run here | Not one label (letters, digits, `.`, `_` and `-`): an error |
| `icon` | A nerd icon (`md-NAME` or `cod-NAME`) for the GUI, then a glyph for a terminal | Not a nerd icon: a warning |
| `colour` (or `color`) | Its agents' colour, while no other agent has it and it can be seen on the theme's background; the role's own icon and name are drawn in it too, or in one near it that can be read: one of `agent-workspace-colours`, the theme's `blue`, `magenta`, `green`, `yellow`, `cyan`, `red`, `white` or `black`, or the agent workspace's `orange`, `violet`, `teal`, `pink`, `emerald`, `lime`, `rose`, `sky`, `lavender`, `mint`, `peach`, `olive` or `brown` | Another: an error |

Claude Code enforces `tools`, `deny` and `mode`: they're its options, not only told. Other kinds: [What holds, kind by
kind](#what-holds-kind-by-kind). Its instructions, the text after
the front matter, are added to its agents' system prompt, after what every crew's agent is told
([What an agent is told](getting-started.md#what-an-agent-is-told)). There's no worktree key: every agent has its own.

### What it may name

`tools`, `deny` and the instructions can name the agent's own paths, filled in as its session starts:

| Placeholder | Is |
|---|---|
| `{main}` | The project's main checkout |
| `{main-branch}` | The branch it's on |
| `{name}` | The agent's name |
| `{project}` | The main checkout's folder name |
| `{command}` | `bin/agent-workspace`, its full path (`agent-workspace-command`) |
| `{agent-workflow}` | [agent-workflow](https://github.com/smyrgeorge/agent-workflow)'s `bin/agent-workflow`, once it's loaded: its path as every session is told it (`~/` for your home folder) |
| `{worktree:NAME}` | The agent's worktree of its role's repository NAME, its folder's name ([Other repositories](#other-repositories)): `~/` for your home folder |

They're filled in shell-quoted, so a rule names the exact command, as the reviewer's do:
`Bash(git -C {main} merge --no-ff *)`. The lead's `Bash({command}:*)` lets it run the crew's command without asking,
and its `Bash({agent-workflow}:*)` agent-workflow's. Every role's agents may run four of its operations so, whatever their `tools`:
`{command} flows` [only reads](command-line.md#flows); `{command} finish` and `{command} repository` change only the
issue they hold ([finish](command-line.md#finish), [repository](command-line.md#repository)); `{command} take` gives
them [one you asked them to work on](command-line.md#take). They may read [the agent-workspace
skill](getting-started.md#the-skill) too, with the docs and starters it points to.

A placeholder with no value, `{agent-workflow}` without agent-workflow, leaves out a `tools` or `deny` entry naming
it; the instructions keep it as it is. A package adds its own to `agent-workspace-role-placeholders`: a name, and a
function of the agent whose session starts returning its value, not quoted, or nil ([Lisp](lisp.md#roles-and-crews)).

A `*` before a git command's subcommand (`Bash(git -C * merge *)`) would allow git's own options there too, and `-c`
runs anything without a prompt. Any other `{word}` is left as it is, with a warning.

### Other repositories

A role whose work changes repositories besides the project lists them, each with the label that selects it:

```markdown
---
description: changes the libraries
labels: agent-ui, agent-workflow
repositories:
  - agent-ui: ~/dev/agent-ui
  - agent-workflow: ~/dev/agent-workflow
tools: Read({worktree:agent-ui}/**), Edit({worktree:agent-ui}/**), Bash(git -C {worktree:agent-ui} commit:*)
---
Change the libraries in your worktrees of them.
```

- Each item is a label, a colon, then the repository's folder: its main checkout, `~/` for your home folder, a relative
  one from the project's main checkout. Inline too: `repositories: agent-ui: ~/dev/agent-ui, agent-workflow:
  ~/dev/agent-workflow`.
- An agent of the role given an issue with that label gets its own worktree of that repository, on the issue's branch
  ([Its worktrees of other repositories](agents.md#its-worktrees-of-other-repositories)), and so does one whose issue
  gets the label later. Several labels may name one
  repository, and one label several. A label needn't be one of the role's `labels`: an issue you give it (`t`) brings
  its repositories too.
- `{worktree:NAME}` in `tools`, `deny` and the instructions is the agent's worktree of the repository whose folder is
  NAME (`agent-ui`), where it is or will be: its rules hold for whichever issue it works on. It's written with `~/` for
  your home folder, as Claude Code reads a `Read` or `Edit` rule's path. One naming none of the role's repositories
  leaves out its `tools` or `deny` entry, with a warning.

- [A step of a flow that code does](working-together.md#steps-that-run-at-the-same-time) names one the same way in its
  `holds`, and in the `repositories` that [a merge](working-together.md#a-merge-in-several-repositories) merges too: by
  its folder's name. Two roles' folders of one name, different ones, are an error of a flow that names it.

### On another machine

A role with a `runs-on` has its agents on another machine, one with that label:

```yaml
runs-on: heavy
```

The agent workspace knows no machines itself: an extension prepares the agent's place there
([`agent-workspace-agent-runs-on-function`](lisp.md#agents-on-another-machine)). The label is a machine's, not its name.

- **Its line says `waking up: waiting for a machine with the label heavy`** until its place is prepared. Emacs doesn't
  wait. Killed or put to sleep meanwhile, it doesn't start later.
- **It never runs here instead.** With no extension, no machine or no connection, it's stuck and says why. So is an agent
  whose role's file has a `runs-on` and is left out for a mistake.
- **A [worker](agents.md#workers) goes where its issue's role says,** in the fresh session that the issue starts, and is
  here again for an issue of a role with no `runs-on`.
- **Its folders are the ones there:** in what it's told, in its `tools` and `deny`, and in each message that you or the crew
  send it. A path in what it answers is one there.
- **It has no MCP server that's a command here,** only those at a URL, and it reads and writes its files itself, not through
  Emacs. Other agents' sessions keep both.
- **Gemini CLI can't run there:** it reads what its role is denied in a file here. It's stuck, saying so.

### Where roles live

| Place | Folder | |
|---|---|---|
| The starters | `starters/roles/` in the package's folder | `agent-workspace-starter-roles-directory` *(variable)* |
| The project's own | `.agent-workspace/roles/`, committed | `agent-workspace-roles-directory` |
| Yours, for a project | `.agent-shell/agent-workspace/roles/`, out of git | `agent-workspace-local-roles-directory` |

- A role replaces the one with the same name before it: a starter, then the project's, then yours. The picker says
  where each comes from, and what it replaced.
- A project can [turn the starters off](#without-the-starters).
- Your own roles are for a repository where the rest of the team doesn't use crews. `.agent-shell/` is ignored: a crew
  adds it to the repository's `.git/info/exclude`. Both folders are relative to the main checkout, so its agents'
  worktrees have them too.

| Command | Action |
|---|---|
| `M-x agent-workspace-copy-role` | Copy a role to change it: a starter into the project's roles, or a starter or a project's role into yours |
| `M-x agent-workspace-check-roles` | Read every role, crew and [flow](working-together.md#flows) file again and list its problems, each line taking you to its file and line |

### Without the starters

A project can turn the starters off, its roles and [crews](#crews) alike, and see only its own:

1. **Make your own roles first.** `M-x agent-workspace-copy-role` copies a starter, such as `lead`, to
   `.agent-workspace/roles/`. Or write a new file there.
2. **Turn the starters off** in `.agent-workspace/crew.json`, [the project's crew](agents.md#the-projects-crew):

   ```json
   "settings": {
     "starters": { "enabled": false }
   }
   ```

3. **Reload the crew** with `gR`. `c` offers only your own roles and crews.
4. **Commit the file.** Everyone who opens this project sees the same list. Other projects still have the starters.

To go back, remove the setting, and press `gR`.

- They're on unless `enabled` is `false`. In your own `.agent-shell/agent-workspace/crew.json`, the setting wins over
  the project's, for this machine alone.
- `M-x agent-workspace-copy-role` still offers the starters.
- A role you copied names others (`talks-to`, `spawns`, `hands-to`, `returns-to`). Each one the project doesn't
  have is a warning: take it out of your copy, or copy that role too.
- With no role left, a warning says how to copy one or turn the starters on: as the crew opens, with `gR`, and with `c`.
- The [starter flows](#the-starter-flows) and [monitors](monitors.md#the-starters) stay: a flow does nothing until you
  add it, and a monitor is turned off by itself.

### What the check refuses

- A role file needs its front matter and a `description`. Its name (its file's) is a lowercase letter, then lowercase
  letters, digits or `-`.
- A file with a mistake is left out (the [picker](agents.md#making-one) lists it, refused), and a warning names its
  file and line. Mistakes are a front matter missing or not closed, a line of it that isn't a key, a `name` that isn't
  its file's, a `kind`, `mode`, `max` or `colour` that isn't one there is, a `leads` that isn't `true` or `false`, a
  `tools` or `deny` entry that isn't `Tool` or `Tool(pattern)`, a `runs-on` that isn't one label, and a `repositories` item that isn't `LABEL: PATH`, or
  two in folders of the same name.
- Some problems are only warned about, and the role is kept:
  - an unknown key, or one given twice (the last is used);
  - a Claude Code role's `model` that isn't `inherit`, one of `agent-workspace-models`, or a model's id (`claude-...`);
  - a role with `deny` naming a kind that doesn't hold it (weaker there: [below](#what-holds-kind-by-kind)), or with a
    `mode` other than the one its kind asks in;
  - another kind's `model` or `mode` not one of its `:models` or `:modes`;
  - an `icon` that isn't a nerd icon;
  - a `{word}` in `tools` or `deny` that isn't one of the placeholders (it's left as it is), or a `{worktree:NAME}`
    naming none of its repositories (its entry is left out);
  - a tool both allowed and denied (it's denied);
  - no instructions;
  - a `talks-to`, `spawns`, `hands-to` or `returns-to` naming no role of the project's, or its own.

## Agents other than Claude Code

A role's `kind` runs another agent agent-shell knows. `agent-workspace-kinds` lists them, each with the function
making its agent-shell config, and what its adapter does (its ACP server's own ways, beyond ACP):

| Kind | agent-shell's config |
|---|---|
| `claude-code` | `agent-shell-anthropic-make-claude-code-config` |
| `codex` | `agent-shell-openai-make-codex-config` |
| `gemini-cli` | `agent-shell-google-make-gemini-config` |
| `opencode` | `agent-shell-opencode-make-agent-config` |
| `qwen-code` | `agent-shell-qwen-make-agent-config` |
| `copilot` | `agent-shell-github-make-copilot-config` |
| `goose` | `agent-shell-goose-make-agent-config` |
| `cursor` | `agent-shell-cursor-make-agent-config` |

- An agent follows its role's kind. Given another role (or when its role file's `kind` changes), it starts again on
  that kind, and its own model, mode and effort are dropped. An agent given its own kind (a model of another kind
  picked with `e` or `C-u c`, `:kind` in Lisp, `kind` in `crew.json`) keeps it, also when it's its role's kind now and
  that one changes later.
- A [worker](agents.md#workers) has no kind, model, mode or effort of its own: each issue's role says them, and it
  starts on them. With no issue, it's of the kind `agent-workspace-kind`.
- An agent whose kind takes no system prompt is told what it is in a crew first in its first message
  ([What an agent is told](getting-started.md#what-an-agent-is-told)).

### Issues moved by the crew's commands alone

Every role but a lead's (`leads: true`) is denied the `bd` commands that change an issue's labels, status or assignee,
whatever its `tools` and `deny` say, a role of your own too. An agent moves its issue with
[`agent-workspace finish`](command-line.md#finish), and has [`take`](command-line.md#take) and
[`repository`](command-line.md#repository) for the rest.

| Denied | |
|---|---|
| `bd update` with | `--status` (`-s`), `--assignee` (`-a`), `--add-label` (`-l`), `--remove-label`, `--set-labels`, `--claim`, `--defer` |
| `bd ready` with | `--claim` |
| `bd duplicates` with | `--auto-merge` |
| Whole | `bd close` (`done`), `todo done`, `reopen`, `assign`, `unclaim`, `label`, `tag`, `set-state`, `ship`, `defer`, `undefer`, `reclaim`, `delete`, `duplicate`, `supersede`, `epic close-eligible`, `human respond`, `human dismiss`, `batch`, `sql` |

- **Everything else of `bd` is as the role's `tools` say:** `show`, `list`, `create` with its labels and status, and
  `update` with a title, a description, a design, acceptance criteria, notes, a type or a priority.
- **A text that names one of those flags** (`bd update ID --notes "... --status ..."`) is denied too: the rule reads the
  whole command. In a file (`--body-file`, `--design-file`) it isn't.
- **A lead has none of these denials.** It's told to use them only when you ask.
- **You aren't affected:** your shell, your keys, and your changes in Beads always count.
- **It's a guard against mistakes, not a security boundary.** A shell has other ways to run a command.
- **By kind of agent:**
  - Claude Code, Qwen Code, OpenCode and Gemini CLI deny each of them.
  - Copilot can't deny one flag of a command. It denies the whole commands, and asks before any `bd update`, `bd ready` or
    `bd duplicates`: a role's `Bash(bd:*)` is given to it as the `bd` commands that change none of this. A role allowed
    every command (`Bash` alone) isn't asked.
  - Codex, Goose and Cursor take no rules, so an agent of any role but a lead's starts in the mode that asks before each
    tool, its role with a `deny` of its own or not ([below](#what-holds-kind-by-kind)).
- **An agent gets them as its session starts:** one that's running keeps the rules it had.
- **A project whose sessions run `bd prime` as they start** (`bd setup claude` adds it) still tells its agents to claim
  and close with `bd`. Write what it says for them in the project's `.beads/PRIME.md`, or run something else for a session
  with `AGENT_WORKSPACE_AGENT` in its environment.

### What holds, kind by kind

Most of a crew is the same on every kind: the Activity panel, loops, issues handed on, branches and merges, raised hands
for permissions, the activity, the issue list. These differ:

| Kind | `deny` | Waiting on its commands | A turn it starts itself ends | Sub-agents told apart | Its questions |
|---|---|---|---|---|---|
| `claude-code` | Held: its options | Yes | At its model's result | Yes | A raised hand (its form) |
| `codex` | Asked: starts in `read-only` | Yes | Once quiet | No | A raised hand with agent-shell's forms on, else answered empty |
| `gemini-cli` | Held: its policy (an edit's path asked: starts in `default`) | Yes | (none) | No | In its answer's text |
| `opencode` | Held: its config | Yes | Once quiet | No | A raised hand with agent-shell's forms on, else in its answer's text |
| `qwen-code` | Held: its flags | Yes | Once quiet | Yes | A raised hand (asked as a permission) |
| `copilot` | Held: its flags | Yes | Once quiet | No | A raised hand with agent-shell's forms on (its 1.0.115 on) |
| `goose` | Asked: starts in `approve` | Yes | (none) | No | Its MCP servers', with agent-shell's forms on |
| `cursor` | Asked: starts in `agent` | Yes | (none) | No | A raised hand (a permission, its answers the buttons) |

- **`deny` held** means the agent itself refuses it, in any mode: Claude Code's `disallowedTools`, Qwen Code's
  `--exclude-tools` (its syntax is Claude Code's), Copilot's `--deny-tool` (`shell(git push:*)`, `write`), OpenCode's
  `permission` config given in `OPENCODE_CONFIG_CONTENT`, Gemini CLI's policy file given by `--admin-policy` (its
  highest tier, above your own policies). Its `tools` go there too: Claude Code's `allowedTools`, Qwen Code's
  `--allowed-tools`, Copilot's `--allow-tool`; OpenCode asks nothing in its modes, so it needs none; Gemini CLI's
  requests, in a mode that asks, are answered by them (below). What a kind's syntax can't say is left out (Copilot: a
  command with a `*` inside it, an edit's glob; OpenCode: an edit's path).
- **Gemini CLI's policy** is written as its agent's session starts, to the project's
  `.agent-shell/agent-workspace/gemini-cli/NAME.toml`: a command as its prefix (`Bash(git push:*)`, and
  `Bash(git push)` too, is `git push` and what follows it), one with a `*` inside it as a regular expression
  (`Bash(git -C * push)`), the edits as `replace` and `write_file`, an MCP server's tools by `mcpName`. Its `autoEdit`
  edits without asking its policy, so an edit's path (`Edit(docs/**)`) isn't held there: a role with one starts its
  agents in `default`, as a kind that asks, and the rest of its `deny` is held in any mode. Gemini CLI ignores
  `--admin-policy` when its system folder of admin policies has one (`/Library/Application Support/GeminiCli/policies`
  on macOS, `/etc/gemini-cli/policies` on Linux): set such a role's `mode: default` there.
- **`deny` asked** means the kind takes no rules from outside without your own config changed, so a role with `deny`,
  or any but a lead's ([above](#issues-moved-by-the-crews-commands-alone)), starts its agents in the mode that asks
  before each tool (its `:asking-mode`; a role's own `mode` wins, with a warning if it has `deny`). So does a kind holding only part of it, for the rest (its `:holds`: Gemini CLI's, an edit's path). Each
  permission request is then answered by `agent-workspace-session-rules-function`: one matching `deny` refused, one
  matching `tools` allowed, and with neither, asked of you. With no function, every request is asked of you. Codex's
  `read-only` asks before edits and before what leaves its sandbox (the network: `git push`), not before a command
  reading files. Cursor's `agent` asks unless you set its approval mode to unrestricted (`--force`).
- **A kind holding neither** (one you add without `:rules` or `:asking-mode`): its `deny` only refuses what it asks,
  and in a mode that asks nothing, nothing is refused. A role naming it with `deny` gets a warning, and the role
  picker says "deny not held".
- **Waiting on its commands:** any kind's commands left running under its process ([Waiting on its background
  work](agents.md#waiting-on-its-background-work)). One that detached itself from its agent (Goose's `cmd &`) isn't
  seen.
- **A turn it starts itself** (woken by its background work: Codex, OpenCode, Qwen Code, Copilot do) ends at its
  model's result where its adapter says it (`:turn-end-meta`), else once its session has been quiet for 2 minutes.
- **Sub-agents** are told apart where its adapter says which tool calls are a sub-agent's (`:subagent-meta`: Claude
  Code's `parentToolUseId`, Qwen Code's `parentToolCallId`). Another's sub-agents' work, if it comes after its turn,
  is taken for a turn of its own.
- **Questions** raise its hand, answered from the Activity panel and Telegram, when they come as agent-shell's form (an
  elicitation: Claude Code's AskUserQuestion), as Qwen Code's ask_user_question (a permission request whose answers
  the agent workspace sends: `:question-permission`), or as permission buttons (Cursor's). Codex's, OpenCode's,
  Copilot's and Goose's forms come only with agent-shell's forms on: always in its latest, behind
  `agent-shell-elicitation--experimental-feature-enabled` in one before; without them, Codex's are answered empty and
  OpenCode's asked in its answer's text. Gemini CLI asks in its answer's text: no hand.
- **Its `model` and `mode` are its kind's.** Claude Code's are checked against its names and modes (an unknown mode
  an error), and its agents start in `agent-workspace-permission-mode` (`auto`). Another's are checked against its
  `:modes` (a warning: they change with its adapter), and its agents start in its own default mode. No other kind's
  models are listed there: they come from your account, and `e` and `C-u c` offer
  [those its sessions say](agents.md#its-model-and-its-mode). Copilot's modes are URLs, shown by their last part
  (`plan`).
- **They hold for that kind only.** An agent given another kind than its role's starts in its own kind's mode (the one
  that asks, where the role is denied what the kind doesn't hold), and never on a role's Claude Code model.
- **Its `effort` is its model's.** Any kind takes it, if its session offers levels (ACP's `thought_level`). It's set as
  the session starts, after your own options for that agent in agent-shell. `e` lists the levels a running session offers.

`agent-workspace-kinds`' keys for a kind you add, or to change one: `:models`, `:modes`, `:mode`, `:rules`, `:holds`,
`:asking-mode`, `:turn-end-meta`, `:subagent-meta`, `:command-regexp`, `:question-permission`
([Options](customization.md)). A kind with `:claude-code` has Claude Code's for those it doesn't give.

## Crews

A crew file lists the agents a crew should have. Pick it in `c`'s menu, and the agents the crew lacks are made at once:
the whole crew on an empty stage, only what's missing in a crew that has some, nothing when every agent is there.

| Key or command | Action |
|---|---|
| `c`, then a crew | Make the agents the crew lacks, then offer the [flows](#the-starter-flows) it works by |
| `bin/agent-workspace crew full` | The same, from the shell ([The command line](command-line.md#crew)) |
| `M-x agent-workspace-check-roles` | List the crew files' problems, with the roles' |

These ship with the package, in `starters/crews/`:

| Crew | Agents | Works by the flow |
|---|---|---|
| small | a scribe, and a worker that builds: you review, the builder telling you its work is ready. Approved, it's merged by the flow, or by you without it | `build-alone` |
| full | a scribe, and two workers that build and review: what the reviewer approves is merged, by the flow, or by the reviewer without it | `build` |
| extended | a scribe, and three workers: two issues built at once | `build` |

- **Workers or fixed agents.** The file's roles that have `labels`, other than one that leads, make that many
  [workers](agents.md#workers): `builder 2, reviewer` makes 3, and each takes builds and reviews alike. Its other roles
  (a lead, a scribe) make fixed agents.
- It makes as many of them as the file counts, less those the crew has: its workers, and its agents of each other role.
  Asleep and gone-home agents count, and, while the crew isn't running, those `crew.json` keeps.
- Each agent is made as `c` makes one with its name left empty: a name from `agent-workspace-names`, a fixed agent with
  its role's colour, model and mode, a worker [looping](working-together.md#loops). Nothing is asked, not even with
  `C-u`. They're in the crew at once, in the file's order, their worktrees made in the background.
- A project without flows hands an issue on by its roles' `hands-to`, and a worker can take every role with labels: what
  the crew `small` or `full` builds is then tested, documented and reviewed, in a fresh session each.
- Then, with [Agent workflow](https://github.com/smyrgeorge/agent-workflow) installed, each flow the crew works by that
  the project lacks is offered. Declined, only the agents are made. Without Agent workflow, nothing is offered.
- The Activity panel says who was made: `crew full: + scribe ada, worker ken, worker rex`.
- It only adds. The crew's agents stay as they are (their loops too), including one beyond the file's count or of a role
  it doesn't list.
- An agent whose worktree can't be made isn't made, and the Activity panel says why. One whose session doesn't start is
  stuck, saying why. The others are made.
- A crew isn't saved as such: the [saved crew](agents.md#the-saved-crew) is still just its agents. A crew file lists
  roles and counts; [the project's crew](agents.md#the-projects-crew), `.agent-workspace/crew.json`, is a crew itself,
  its agents by name.

### A crew file

```markdown
---
description: write, build, review and merge
agents: scribe, builder 2, reviewer
flows: build
---
Notes for you: not read.
```

- `agents` are roles, each with how many (none: 1). Those with labels say how many workers there are, not what each
  does. A YAML list works too (`- builder 2`).
- `flows`, if given, are the flows the crew works by: starters, or the project's own.
- A crew file needs its front matter, with a `description` and `agents`. A file with a mistake is left out (the menu
  lists it, refused), and a warning names its file and line. Mistakes are those of a role file's front matter, and a
  role that isn't one of the project's, a count that isn't a whole number above 0, and more agents of a role than its
  `max` allows.
- An unknown key, a role given twice (the last is used), and a flow there isn't are only warned about.

| Place | Folder | |
|---|---|---|
| The starters | `starters/crews/` in the package's folder | `agent-workspace-starter-crews-directory` *(variable)* |
| The project's own | `.agent-workspace/crews/`, committed | `agent-workspace-crews-directory` |
| Yours, for a project | `.agent-shell/agent-workspace/crews/`, out of git | `agent-workspace-local-crews-directory` |

A crew replaces the one with the same name before it: a starter, then the project's, then yours. Its row in the menu
says where it comes from. A project that [turns the starters off](#without-the-starters) has no starter crews either.

## The starter flows

A [flow](working-together.md#flows) says how a kind of issue moves from step to step. These ship with the package, in
`starters/flows/`, and use only the starter roles. They need
[Agent workflow](https://github.com/smyrgeorge/agent-workflow), which reads them.

| Flow | What happens | The crew it needs |
|---|---|---|
| `build` | The builder builds, the reviewer reviews, and what it approves is merged. Changes go back to the builder | `full`, `extended` |
| `build-with-approval` | The same, but it waits for your approval before it's merged | `full`, `extended` |
| `build-alone` | The builder builds, then you review. What you approve is merged | `small` |
| `investigate` | The investigator finds the cause and files a fix, which waits for you to open it | An investigator, and one of the three above |

Unlike a starter role, a starter flow does nothing until you add it to a project:

| Key or command | Action |
|---|---|
| `gf` in the app, `M-x agent-workspace-add-flow` | Pick one, see it, and add it to the project |
| `c`, then a crew | Offers the flows the crew works by that the project lacks |

- Adding one copies it to the project's `.agent-workspace/flows/`, yours to change and commit.
- You see the file before it's written, and which roles it needs that the crew has no agent of. An issue waits at such a
  step until the crew has one.
- A flow of the same name that differs is replaced only if you say so.
- For the three build flows, you're then asked for the command that runs the project's tests (`make test`). It's written
  as the merge's `suite`. Left empty, no tests run on the merge, and a comment in the file says how to add them.
- Once a project has a flow, its open issues that are in none [are marked](the-app.md#the-issues). They still go from
  role to role as before.

The three build flows end in a step `merge`, which no agent does: the crew's coordinator [merges the
branch](working-together.md#a-merge) once the tests pass on the merge, and closes the issue. A conflict or a failing test
sends it back to the builder. Before the tests' command runs the first time, you're asked to trust the flow's file. An
Agent workflow too old to know this step can't read the three: they aren't offered until you update it.

A build flow you added before it had this step works as it did: its reviewer (in `build-alone`, you) merges, and reports
`merged`. To have the step, add the flow again with `gf`, which asks before it replaces your file. An issue of the flow
that's open goes on from the step it's at.

The three build flows start at `open`, a step of yours, where a fix found by an investigation waits. An issue filed to
be built starts at `build`. To open a fix, press `x` on it in the app
([Moving an issue on](the-app.md#moving-an-issue-on-from-a-step-of-yours)), or move it there from a shell:

```sh
bd update demo-a1b --remove-label step:open --add-label build --status open
```

`investigate` sends its fix to the project's build flow. Adding it writes that flow's name in the copy, asking which when
there are several: any flow with a first step of yours that leads to a builder's. With none, it offers to add one first.

### Moving a crew to flows

A crew that works by `hands-to` and `returns-to` can move to flows. Ask your lead: "move the crew to flows". It never
starts this by itself.

1. It drafts the flows from the crew's roles ([`flows draft`](command-line.md#flows-draft)), then reads the role files for
   what their keys don't say: where you approve, what goes back, which issues start another one.
2. It compares them with the path your last closed issues took.
3. It shows you each flow as a graph, with its open questions, and corrects it with you.
4. Once you agree, it files a ticket for the role that changes the project's files, with the flow files in it. The lead
   edits no file.
5. After the merge, it offers to put your open issues in the flows: you pick which.

- Issues in no flow go on as before, those in progress too: `hands-to` and `returns-to` stay in the role files.
- To go back, revert the ticket's commit. `flow:` labels left on issues are ignored in a project without flows. An issue
  that waits at a step of yours, with no role's label, needs that label again, and to be opened.
- A copy of the starter lead made before this (`.agent-workspace/roles/lead.md`) doesn't point to these steps: name them
  as you ask ("follow the agent-workspace skill's moving-to-flows.md").
