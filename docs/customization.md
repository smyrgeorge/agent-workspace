# Customization

The agent workspace's user options are in the `agent-workspace` customization group
(`M-x customize-group RET agent-workspace`), or can be set with `setq` in your init file:

```elisp
(setq agent-workspace-permission-mode "acceptEdits"
      agent-workspace-compose-max-lines 8
      agent-workspace-inbox-quiet-hours '("22:00" . "08:00"))
```

Only `agent-workspace.el` loads with Emacs, and most options are defined in its parts, which load the first time it's
used ([Getting started](getting-started.md#setting-it-up)). Set them with `setq` at any time: a value set before an
option is defined is kept. To bind one with `let`, or to see them all in `M-x customize-group`, before the agent
workspace was used, `(require 'agent-workspace-parts)` first. Those defined in `agent-workspace.el` are marked
*(always)*.

A few settings are plain variables rather than user options, marked *(variable)*, and a few constants, marked
*(constant)*. Paths relative to a project are relative to its main checkout.

## Where things are

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-roles-directory` | `".agent-workspace/roles"` | Where a project keeps its own roles, committed. |
| `agent-workspace-local-roles-directory` | `".agent-shell/agent-workspace/roles"` | Where a project keeps your own roles, out of git. They replace the project's and the starters of the same name. |
| `agent-workspace-crews-directory` *(always)* | `".agent-workspace/crews"` | Where a project keeps its own crew files, committed. |
| `agent-workspace-local-crews-directory` *(always)* | `".agent-shell/agent-workspace/crews"` | Where a project keeps your own crew files, out of git. |
| `agent-workspace-worktrees-directory` | `".agent-shell/worktrees"` | Where agents' worktrees go, in their project. `.agent-shell/` is kept out of git. |
| `agent-workspace-crew-file` | `".agent-shell/agent-workspace/crew.json"` | The saved crew ([The saved crew](agents.md#the-saved-crew)). |
| `agent-workspace-project-crew-file` | `".agent-workspace/crew.json"` | The project's crew, committed, read under the saved crew ([The project's crew](agents.md#the-projects-crew)). |
| `agent-workspace-inbox-file` | `".agent-shell/agent-workspace/inbox.jsonl"` | Where a project's queued events are kept. |
| `agent-workspace-messages-file` | `".agent-shell/agent-workspace/messages.json"` | Where a project's stopped threads and messages waiting for your OK are kept. |
| `agent-workspace-starter-roles-directory` *(variable)* | `starters/roles/` in the package's folder | The starter roles. |
| `agent-workspace-starter-crews-directory` *(variable)* | `starters/crews/` in the package's folder | The starter crews. |
| `agent-workspace-starter-flows-directory` *(variable)* | `starters/flows/` in the package's folder | The [starter flows](roles.md#the-starter-flows), in force once added to a project. |
| `agent-workspace-starter-monitors-directory` *(variable)* | `starters/monitors/` in the package's folder | The [starter monitors](monitors.md#the-starters), every crew's; nil, none. |
| `agent-workspace-skill` *(constant)* | `skills/agent-workspace/SKILL.md` in the package's folder | [The skill](getting-started.md#the-skill) that explains to agents how a crew works. |
| `agent-workspace-command` *(constant)* | `bin/agent-workspace` in the package's folder | The command, its full path: what you run from a shell, and what an agent runs to see its crew and message another. |

The Activity panel's feed is kept in `.agent-shell/agent-workspace/room.jsonl`, the crew's log (its agents' hours,
hands, usage and commands' times, for [the pulse](the-app.md#the-pulse), and what [scaling](agents.md#scaling) did) in
`.agent-shell/agent-workspace/log.jsonl`.

## Agents

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-kind` *(always)* | `claude-code` | The kind of agent a role without `kind` runs: a key of `agent-workspace-kinds`. |
| `agent-workspace-kinds` | Claude Code, Codex, Gemini CLI, OpenCode, Qwen Code, Copilot, Goose, Cursor | The agents a crew can have. Each is a kind (a symbol, agent-shell's identifier for it) and a plist: `:config`, a function returning agent-shell's config for it; `:claude-code`, non-nil if it's Claude Code (Claude Code's values for the keys below, unless it gives its own); optionally `:models`, `:modes` and `:mode`, its models and its permission modes (a role's checked against them, and offered until a session of it has [said its own](agents.md#its-model-and-its-mode)) and the mode its agents start in; `:rules`, a function giving its role's tools and deny to its own settings; `:holds`, a function saying which deny rules those hold in any mode (none: all); `:asking-mode`, the mode that asks before each tool, for a role's deny it doesn't hold itself; `:turn-end-meta`, `:subagent-meta` and `:command-regexp`, what its adapter says of a turn it started, of a sub-agent's tool calls, and what its commands' command lines hold; `:question-permission`, the field of a permission's response its questions asked as a permission are answered in. [What holds, kind by kind](roles.md#what-holds-kind-by-kind). |
| `agent-workspace-permission-mode` *(always)* | `"auto"` | The permission mode a Claude Code agent starts in when neither you (`e`, `C-u c`) nor its role (`mode:`) chose one. `auto` lets Claude decide what needs your OK. nil: Claude Code's own default. |
| `agent-workspace-modes` *(constant)* | `default`, `acceptEdits`, `plan`, `auto`, `dontAsk`, `bypassPermissions` | Claude Code's permission modes. |
| `agent-workspace-models` | `("fable" "opus" "sonnet" "haiku")` | Claude Code's models a role's `model` is checked against (`inherit`, or a model's id `claude-...`, is fine too). Offered too when you choose one (`e`, `C-u c`), until a session of Claude Code in the project has [said its own](agents.md#its-model-and-its-mode). |
| `agent-workspace-session-rules-function` *(always)* | nil | For an agent other than Claude Code: a function called in its session's buffer as it starts, with its role's rules in Claude Code's syntax, `(:tools RULES :deny RULES)`, to answer its permission requests by them. nil: its requests are asked of you. |
| `agent-workspace-names` | `ada`, `grace`, `linus`, `ken`, `ivan`, `hedy`, `joan`, `tim`, `peter`, `ole`, `sophie`, `vint`, `dennis`, `radia`, `barbara`, `margaret`, `frances`, `edsger`, `niklaus`, `whitfield`, `yukihiro` | The names a new agent gets when you leave its name empty, in order. One in use, whose initial an agent has, or left by a forgotten agent is passed over. None left: its role and a number (`builder-3`). |
| `agent-workspace-colours` | `blue`, `magenta`, `green`, `yellow`, `cyan`, `red`, `white`, `black`, then `orange`, `violet`, `teal`, `pink`, `emerald`, `lime`, `rose`, `sky`, `lavender`, `mint`, `peach`, `olive`, `brown` | The colours agents get, in the order a free one is taken: 21, one for each of `agent-workspace-names`. One too close to your theme's background to be seen (`black` in many dark themes, `white` in a light one) is passed over, a role's too; an agent that has it already keeps it, drawn in a colour near it that can be read, as a role's is where the app shows it (the pulse, an issue's labels, the role picker). The first 8 are the theme's ANSI faces (`ansi-color-blue`...), red the last of their hues: on a bar it reads as an error. The 13 after them are faces of the agent workspace's own (`agent-workspace-colour-orange`...), each in [a shade worked out for your theme](agents.md#the-13-colours-in-your-theme), told apart from the theme's and from each other. One you or your theme set keeps its colour: customize one (`M-x customize-face`) as any face. A colour of your own: a face named `agent-workspace-colour-NAME`, and NAME in this list. |
| `agent-workspace-quiet-turn` | `120` | Seconds an agent's session stays quiet, no tool of it running, before a turn it started by itself (woken by a background task) is taken as over, when nothing said so. |
| `agent-workspace-exit-timeout` | `7` | Seconds a stopped session's processes have to exit, before any left is killed. |

## What agents are told

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-system-prompt` *(always)* | `t` | Tell a crew's agent what it is as its session starts: who it is and how it works in its crew, then its role's instructions; in its system prompt, after agent-shell's, or first in its first message for an agent that takes none. nil: tell it yourself, with `agent-workspace-agent-context` ([What agents are told](lisp.md#what-agents-are-told)). |

## Who an agent works with

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-agents-talk` *(always)* | `t` | The crew's agents talk to each other: their messages (as `T` says) and their issues handed on from role to role. nil: each works only with you; a message is refused, `T` is off, a role's `hands-to` and `spawns` are ignored, and messages left queued aren't delivered. |
| `agent-workspace-outside-events` *(always)* | `t` | Events from outside (`bin/agent-workspace send` from a shell or a script) reach the crew, through its inbox. nil: refused, nothing but you prompts an agent, and events left queued aren't delivered. |
| `agent-workspace-talk` | `on` | Whether a new crew's agents may message each other: `on` (each message sent at once), `ask` (each waits for your OK in the Activity panel) or `off`. `T` changes a crew's; `crew.json` keeps it. |
| `agent-workspace-thread-pause` | `5` | A thread waits for your OK after this many messages without you. |
| `agent-workspace-message-limit` | `10` | At most this many messages an hour from one agent. |
| `agent-workspace-spawn-limit` | `2` | At most this many agents [made for one job](working-together.md#an-agent-for-one-job) by one agent run at once, a lead's too. Yours aren't counted. |

## Steps that code does

The crew's coordinator does [a merge](working-together.md#a-merge) and [a
command](working-together.md#a-command) by itself, once a flow of the project has a step with `uses: merge` or
`run: COMMAND`:

- What tests a merge is the step's `suite`, in the flow's file. It runs only if you trust that file, or its project. So
  does a `run` step's command.
- Neither is stopped by itself, however long it takes: you're asked, as the option below says. Agent workflow's
  `agent-workflow-script-timeout` doesn't apply to a `suite` here.
- A command gets `AGENT_WORKSPACE_ISSUE`, `AGENT_WORKSPACE_BRANCH`, `AGENT_WORKSPACE_BATCH`, `AGENT_WORKSPACE_PROJECT`
  and `AGENT_WORKSPACE_STEP` in its environment. Exit status 0 is `done`, 1 is `failed`, and any other asks you.
- A step with a `batch`, a command or a merge, may be done [once for several issues](working-together.md#once-for-several-issues).
- A step whose `runs-on` names a label has its commands run on [another
  machine](working-together.md#on-another-machine), which needs Agent workspace remote.
- Two failures of the step return an issue to the step its `failed` leads to. At the third, you're asked.
- No agent can be named `coordinator`: that's who has the issue in Beads meanwhile.

To have you or an agent do it, give the step a role in place of `uses: merge` or `run`.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-steps-at-once` | `2` | How many merges and commands run at once in a project, at most: a command that runs for several issues is one. Only those that [hold different repositories](working-together.md#steps-that-run-at-the-same-time) do. 1: one at a time. A project's `crew.json` may say its own, `steps_at_once`, which wins ([The coordinator's options](agents.md#the-coordinators-options)). The limit of the test suites that agents run is another, [`agent-workspace-scaling-max-test-suites`](#scaling). |
| `agent-workspace-step-limit` | `60` | Minutes a merge or a command runs before you're asked whether to keep waiting or [stop it](working-together.md#a-step-that-takes-too-long). Keep waiting, and you're asked again after as many. Set it well above what your whole test suite takes. nil: you aren't asked. |

## Loops

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-loop` *(always)* | `t` | The coordinator gives out ready issues without you: a new [worker](agents.md#workers) has its [loop](working-together.md#loops) on from the start, and a crew started again brings its looping workers back awake. nil: a new worker doesn't loop (`L` turns its loop on), and a crew started again brings its looping workers back asleep: waking one starts it. |
| `agent-workspace-loop-check` | `5` | Minutes between two looks of the coordinator at the project's ready issues, besides one each time its `.beads` changes. nil: none. |
| `agent-workspace-loop-retry` | `30` | Seconds after a looping worker's failure before the coordinator tries it again. |
| `agent-workspace-loop-failures` | `3` | Failures in a row after which a looping worker is given no more issues: stuck, saying why. |

## Scaling

How a crew is scaled by its queues, unless its `crew.json` turns it off ([Scaling](agents.md#scaling)): workers are
added, and removed once idle. These options say when, and how many. The coordinator does the rest: it says what waits, adds and
removes the agents, and gives the issues out ([Loops](working-together.md#loops)). The options in a project's `crew.json`, yours then the committed one, go over them, key by key
([Its options for scaling](agents.md#its-options-for-scaling)).
`agent-workspace-scaling-max-test-suites` acts with scaling off too ([suite](command-line.md#suite)).

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-scaling-add-after-minutes` | `10` | Minutes a role's issues wait, ready, before one more worker is added. |
| `agent-workspace-scaling-down-to-one-after-minutes` | `1` | Minutes a worker is idle before it goes, while the crew has several, those at work counted. |
| `agent-workspace-scaling-down-to-zero-after-minutes` | `1` | Minutes the crew's last worker is idle before it goes too. |
| `agent-workspace-scaling-max-per-role` | `3` | The most agents of one role at once. |
| `agent-workspace-scaling-max-agents` | `8` | The most agents in the whole crew, the lead, pinned agents and [those you hold](agents.md#holding-one) too. The workers' [last place](agents.md#the-pools-limits) is kept for a role with no worker busy. |
| `agent-workspace-scaling-max-test-suites` | `2` | The most test suites the crew's agents run at once, scaling on or off. |
| `agent-workspace-scaling-exclude-roles` | nil | Roles that never add a worker, by name: `("designer")`. One that's free still takes their issues. |
| `agent-workspace-scaling-roles` | nil | What a single role has of its own: `(("builder" :max 3 :min 1 :add-after-minutes 2))`. `:max`, `:min`, `:add-after-minutes` ([A role's own options](agents.md#a-roles-own-options)). `:down-to-one-after-minutes` and `:down-to-zero-after-minutes` are obsolete: they do nothing, and give a warning. |

## The inbox

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-event-mode` | nil | The permission mode a turn an event starts runs in (Claude Code's id), its agent's own mode back once it ends: `"plan"`, it reads and investigates on its own, and editing asks you. An agent of another kind isn't switched, unless its kind's `:modes` have it. nil: its agent's own mode. |
| `agent-workspace-inbox-source-limit` | `20` | At most this many events an hour from one source. |
| `agent-workspace-inbox-agent-limit` | `100` | At most this many events a day for one agent (or role). |
| `agent-workspace-inbox-quiet-hours` | nil | Hours no event is delivered (they wait): `(START . END)`, `"HH:MM"` each, `("22:00" . "08:00")` across midnight. nil: none. |

## Branches

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-close-on-merge` | `t` | Merging an issue's branch closes the issue. nil: it closes none. |
| `agent-workspace-rest-follows-main` | `t` | An agent at rest follows your branch: as its session and each of its turns start, `agent/ada` is fast-forwarded to your branch's tip, unless it holds commits of its own or uncommitted changes (the Activity panel says so once, and a `⚠` marks it until it's free). nil: it moves only when the agent's branch is merged ([Its branches](agents.md#its-branches)). |

## The app

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-issues-share` | `0.4` | The issue list's share of its frame's width, a fraction: 74 columns in a frame 186 wide. Never less than `agent-workspace-issues-width`, nor so wide that the stage keeps fewer than 60 columns (40 in a frame of 100). Worked out again as the frame changes size. nil: `agent-workspace-issues-width`, whatever the frame. |
| `agent-workspace-issues-width` | `50` | The issue list's least width, in columns: what it takes when its share of the frame is less (in a frame under about 125 columns). Less in a frame under 110 columns (24 at least): the stage keeps 60 for an agent's pane. |
| `agent-workspace-issues-title-rows` | `5` | The rows an issue's title takes in the issue list at most: a long one wraps at its words, then is cut with `…` on its last. `1`: each title on its issue's row. Set with `setopt` (or Customize) while the app runs, the list is drawn again at once; with `setq`, as it's next drawn (`gr`). |
| `agent-workspace-issues-labels` | `t` | The issue list shows an issue's labels [after its title](the-app.md#the-issues), under Waiting for you, In progress and Ready, but its flow's, its step's, `human` and the roles'. They don't count in the title's rows. nil: no labels. Set with `setopt` (or Customize) while the app runs, the list is drawn again at once. |
| `agent-workspace-issues-label-colours` | `nil` | The colours you give labels in the issue list, `(LABEL . COLOUR)` each: `(("ci" . "teal") ("docs" . "#c678dd"))`. COLOUR is one of `agent-workspace-colours`, or any colour Emacs knows, muted as the others are. A label that isn't there has one worked out from its name. Drawn again at once, as above. |
| `agent-workspace-issue-view-place` | `below` | Where an issue opened with `RET` in the issue list is [read](the-app.md#an-issue-below-the-list-or-in-the-stages-place) first: `below` the list, between it and the minimap, the stage as it was; `stage`, in the stage's place. `o` there moves it to the other place, where the issues opened after it are read too, while the app is open. |
| `agent-workspace-issue-view-share` | `0.4` | The share of the left column (the issue list and the minimap) an issue read below the list takes: 15 rows of 38. Less if the list would keep fewer than 10 rows; a longer issue scrolls. |
| `agent-workspace-issue-edit-function` | `nil` | Called with an issue's id and its project's folder to edit it: `e` in the issue [read below the list or in the stage's place](the-app.md#an-issue-below-the-list-or-in-the-stages-place), which only reads it. Your tracker's view of it, an editor of its fields. nil: `e` says how to set it. |
| `agent-workspace-issues-short-ids` | `t` | The issue list shows ids without the project's issue prefix (bd's, and its `-`): `pbk.196` for `doom-pbk.196`, the full id on hover. An id that doesn't start with it is shown in full. nil: every id in full. |
| `agent-workspace-issues-folded` | `(deferred done)` | The issue list's sections folded when the app opens, each to its heading and count: `yours` (WAITING FOR YOU), `doing` (IN PROGRESS), `ready`, `blocked`, `deferred`, `done` (DONE TODAY). `TAB` on a heading folds or opens it, kept while the app is open. nil: every section open. |
| `agent-workspace-issue-types` | Beads' `bug`, `feature`, `task`, `epic`, `chore`, `decision` | How an issue's type is drawn: `(TYPE ICON FACE)`, TYPE Beads' (`bd`'s `issue_type`), ICON a nerd icon's name (a codicon, `nf-cod-bug`; its first letter in a terminal), FACE its colour. A type not there: a dim dot. |
| `agent-workspace-compose-lines` | `1` | The [Activity panel](the-app.md#the-activity-panel)'s compose line's lines of text, at least: it grows as its text needs. |
| `agent-workspace-compose-max-lines` | `5` | The most lines of text the compose line grows to (half the panel at most): past them, it scrolls. |
| `agent-workspace-room-kept` | `500` | How many of the Activity panel's feed's entries are kept, per project. |
| `agent-workspace-minimap` | `t` | A crew's app shows its minimap, under the issue list, until `m` hides it; `crew.json` keeps what you chose. |
| `agent-workspace-minimap-lines` | `10` | The most agents' lanes the minimap, and the crew under treemacs, show at once: past them the lanes scroll. The coordinator's is one more, always shown. |
| `agent-workspace-activity-minutes` | `15` | How many minutes a lane of the minimap shows, a cell each, beside its agent's words. A lane too narrow for the words shows more (see `agent-workspace-minimap-words-width`). |
| `agent-workspace-reading-commands` | `cat`, `grep`, `rg`, `sed` (not `-i`), `find` (not `-delete`, `-exec`), `git log`, `git show`, `git diff`, `bd show`... | The commands that only read: an agent running one reads, in its minimap lane, rather than runs a command. Each a command's name (`cat`, `/bin/cat` too), or its name and subcommand (`git log`, git's `-C DIR` before it skipped); or a list, `("sed" "-i" "--in-place")`, its options that make it write. A command line reads when every command in it does (`cat a.el \| head`, `cd src && rg x`); one writing into a file (`>`), with a substitution (`$(...)`) or left in the background runs. |
| `agent-workspace-minimap-words-width` | `12` | The fewest columns a lane of the minimap, or of the crew under treemacs, shows its agent's words in (where it is, its state: `1 command`, `working`). With fewer left, it shows none (they're on hover): its minutes take their place, as many in every lane, its state's glyph at the window's edge. Each agent's activity is kept for the longest lane: this and `agent-workspace-activity-minutes`, 27 minutes. |
| `agent-workspace-pulse` | `t` | A crew's app shows [its pulse](the-app.md#the-pulse), a bar on the stage after every agent's: the issues closed, how long they take, where the work waits; `s` opens its pane. nil: no pulse. Set with `setopt` (or Customize) while the app runs, it's laid out again at once. |
| `agent-workspace-monitors-bar` | `t` | A crew's app shows [its monitors' bar](the-app.md#the-monitors) on the stage, after the pulse's, while the project has monitors: how many are on and paused, the last firing and its outcome, what fires next; `RET` or `TAB` opens its pane. nil: no bar. Set with `setopt` (or Customize) while the app runs, it's laid out again at once. |
| `agent-workspace-stall-minutes` | `20` | Minutes without progress after which an agent holding an issue, working or waiting on its background work, is [stalled](the-app.md#stalls): no tool call, no sub-agent's update, no commit. The pulse's bar says the worst, its pane lists them. A command it runs is stalled once it runs 3 times as long as it usually takes (never under 5 minutes, or this if less); one with no history, after this. `0`: no stall told. |
| `agent-workspace-log-days` | `14` | The days a crew's log keeps, today the last: its agents' states, the hands raised and answered, each turn's tokens and cost, for [the pulse's pane](the-app.md#the-pulse), and what [the coordinator](the-app.md#the-coordinator-in-the-flows-pane) and [scaling](agents.md#scaling) did. Older lines are dropped as the crew opens, and as a day's first line is written. `0`: no log kept, nor what the coordinator and scaling did, nor [the parts of a flow's steps](working-together.md#whats-inside-a-step) once over. |
| `agent-workspace-sidebar` | `t` | A crew's lanes under treemacs, while treemacs shows its project. nil: never. |
| `agent-workspace-mode-line-tally` | `needs-you` | What a crew's tally says in the mode line of a frame not showing it: `needs-you`, its hands raised, done and stuck (nothing when none); `all`, its working agents too; nil, nothing. |
| `agent-workspace-glyphs` *(variable)* | nerd icons, and their glyphs for a terminal | The state glyphs: `(WHAT NERD-ICON GLYPH)` each, for `waking`, `working`, `hand`, `done`, `desk`, `waiting`, `nap`, `loop`, `once` (made for one job), `asleep`, `stuck`, `home`, `canvas`, `branch`, `held` (resting behind your branch), `hold` (a worker you [hold](agents.md#holding-one)); the pulse's `timer`, `bottleneck`, `stalled`; the flow's, `flow`; a monitor's, `monitor`; `scaling`, in the minimap's header line; `coordinator`, its avatar in its lane and on the issue it does a step of, and its icon in the pulse; `automatic`, the issue list's heading of the issues at its steps. A role's come from its file (`icon:`). |
| `agent-workspace-minimap-glyphs` *(variable)* | nerd icons (a magnifying glass, a pencil, a play, a hand, a paper plane), and `≡`, `+`, `>`, `!`, `→`, `·` | A minimap cell's glyphs by what the agent did most in its minute, `gave` the coordinator's as it gives an issue: `(KIND NERD-ICON GLYPH...)`. In a graphical frame its nerd icon, drawn as large as fits a column; else, and in a terminal, the first glyph drawn one column wide, else the next. |
| `agent-workspace-issues-timeout` *(variable)* | `30` | Seconds a fetch of the issues may take: longer (`bd` hanging on a lock), it's stopped, and the list says so. |
| `agent-workspace-claim-timeout` *(variable)* | `10` | Seconds `bd` may take to claim an issue you give an agent: longer, it's stopped and asked whether it claimed it. Claimed, the issue is given; not, nothing is given; no answer, the claim is given back, unless the agent held the issue already. |
| `agent-workspace-bd-tries` *(variable)* | `3` | Times `bd` is run for a claim that fails for a moment. |

The issue list's badges, a step of yours' each, take their colour from a face's foreground:

| Face | Whose | Its colour, unless you or your theme set it |
|---|---|---|
| `agent-workspace-step-yellow` | The first step, the fifth... | `ansi-color-yellow`'s |
| `agent-workspace-step-orange` | The second | `agent-workspace-colour-orange`'s |
| `agent-workspace-step-violet` | The third | `agent-workspace-colour-violet`'s |
| `agent-workspace-step-green` | The fourth | `ansi-color-green`'s |
| `agent-workspace-step-to-do` | `to do` | `agent-workspace-colour-teal`'s |

The tint behind the name is worked out from it. A colour that can't be read on its tint, as many of a light theme's, is
drawn nearer to the text's.

The app draws an agent's canvases and panels with Agent UI: their colours and keys follow Agent UI's options
([Agent UI's customization](https://github.com/smyrgeorge/agent-ui/blob/main/docs/customization.md)). So does the trust
in a project's dashboards, an agent's panels' too.

## Functions of yours

| Variable | Default | What it does |
|---|---|---|
| `agent-workspace-no-crew-function` *(variable)* | nil | Called with a folder whose project can have no crew, and why (a sentence), as you open its app: offer what would make one (a terminal with `git init`, say). nil: just say why. |
| `agent-workspace-open-issue-function` *(variable)* | nil | Called with an issue's id and its project's folder, to show the agent's issue: `I`. nil: its id and title in the echo area. `RET` in the issue list shows an issue below it, whatever this is. |
| `agent-workspace-session-rules-function` *(always)* | nil | See [Agents](#agents). |

For example, an issue shown with `bd show` in a buffer:

```elisp
(setq agent-workspace-open-issue-function
      (lambda (id dir)
        (let ((default-directory dir))
          (with-current-buffer (get-buffer-create (format "*bd %s*" id))
            (let ((inhibit-read-only t))
              (erase-buffer)
              (call-process "bd" nil t nil "show" id))
            (special-mode)
            (pop-to-buffer (current-buffer))))))
```

## Keys

| Variable | What it is |
|---|---|
| `agent-workspace-session-map` *(variable, always)* | The app's keys in an agent's session, after a prefix of yours: bind it in `agent-shell-mode-map` ([In an agent's session](the-app.md#in-an-agents-session)). |
| `agent-workspace-mode-map` *(variable, always)* | The app's keys everywhere in it, an agent's session too: `M-]`, `M-[`, `` M-` ``, `M-*` ([Keys](the-app.md#keys)). Each bound only in the app's own windows, in its frame. |
| `agent-workspace-app-keys` *(constant)* | The keys every buffer of the app has: `((KEY . COMMAND)...)`. |
| `agent-workspace-keymaps` *(variable)* | The app's views' maps (variables), each with its keys bound, those of [an extension's pane](lisp.md#an-extensions-pane) too: to add Vim's states from, with `agent-workspace-keymap-bindings` ([With evil](the-app.md#with-evil)). |

To change a key, bind it in a view's map once the agent workspace is loaded:

```elisp
(with-eval-after-load 'agent-workspace-app-keys
  (define-key agent-workspace-issues-mode-map (kbd "n") #'agent-workspace-issue-next)
  (define-key agent-workspace-issues-mode-map (kbd "p") #'agent-workspace-issue-previous))
```

## Hooks

Hooks for your own code (a notification when an agent raises its hand, a project of yours started as its app opens)
are listed in [Emacs Lisp interface](lisp.md#hooks).
