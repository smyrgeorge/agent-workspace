# Agents

An agent of a crew has a name, a role, a colour and a state. It's an agent-shell session in its own git worktree, on a
branch of its own for each piece of work. Its role says what it does and may do ([Roles and crews](roles.md)).

## Making one

`c` in the app, or `M-x agent-workspace-new` in the project, makes an agent. It asks for its role (or a crew), then its
name. The agent gets its worktree and its session starts; then it waits for you, or, if it loops, takes the next ready
issue of its role.

| Key or command | Action |
|---|---|
| `c` | A new agent, or a [crew](roles.md#crews) |
| `C-u c` | Also ask for its model, permission mode and colour |
| `c`, then For one job | An agent [made for one job](#made-for-one-job) |
| `c` (on a ready issue) | An agent for that issue |
| `M-x agent-workspace-new` | A new agent, from the project (the app needn't be open) |
| `bin/agent-workspace new --role builder [--name ada] [--prompt TEXT]` | A new agent, from the shell ([The command line](command-line.md#new)) |
| `bin/agent-workspace new --role builder --once --prompt TEXT` | An agent [made for one job](#made-for-one-job) |

1. **Its role, or a crew** (`Role or crew:`). Each role is a row, its columns lined up: its icon in its colour, its
   name, what it does, how many of it run (`2 of 2` if its file sets a [`max`](roles.md#a-role-file)), its model
   (`your default` if it has none), its permission mode (`auto` if it has none), the issues it takes (its labels, then
   how many the app's issue list has ready for it), the role it hands them to, and the one it replaced. The roles are
   grouped by where they come from, each group under a divider: [yours, the project's, the
   starters](roles.md#where-roles-live), then For one job ([Made for one job](#made-for-one-job)), then the
   [crews](roles.md#crews), then, while agents run, Save as the project's crew ([The project's
   crew](#the-projects-crew)), then the role and crew files left out for a mistake.

   ```
   ──── local · .agent-shell/agent-workspace/roles ────────────────────────────────────────────────
   ⚗ tester        my own tests                      2 of 2  at its max
   ──── starters ──────────────────────────────────────────────────────────────────────────────────
   ⚙ builder       builds what you give it           1       your default  auto  build ·3 ready  → tester, documenter, reviewer
   ✎ scribe        writes issues with you            1       your default  auto
   ──── one job ───────────────────────────────────────────────────────────────────────────────────
   ➀ For one job   an agent that does one job, returns its result and leaves: its role, then its job
   ──── crews ─────────────────────────────────────────────────────────────────────────────────────
   ⁂ small         write and build; you merge        scribe, builder              nothing to add
   ⁂ full          write, build, review and merge    scribe, builder, reviewer    + reviewer
   ⁂ extended      full, with two builders           scribe, builder 2, reviewer  + builder, reviewer
   ──── the project's crew · .agent-workspace/crew.json ───────────────────────────────────────────
   ⇩ Save as the project's crew  the crew as it is (2 agents) in .agent-workspace/crew.json, for you to commit
   ──── left out ──────────────────────────────────────────────────────────────────────────────────
   ✗ helper        line 3: mode autoo: not one of default, acceptEdits, plan, auto, dontAsk, bypassPermissions
   ```

   - A role whose file sets a `max` is dimmed at that many, says `at its max`, and is refused. So is a crew with nothing
     to add, and a file left out, which names its file and line.
   - The role offered first (an issue's) is selected, in its group.
   - In a narrower minibuffer, the columns on the right go first: the role it replaced, the role it hands to, its
     labels, its mode, its model. Then what it does is cut. A crew's row loses where it comes from, then its agents;
     what it would add is cut last.
   - `c` on a ready issue makes an agent for that issue, claimed for it at once as `t` does, with no crews offered. On
     any other issue, it makes a plain agent.
2. **Its name.** Leave it empty and one is made for it from `agent-workspace-names` (`ada`, `grace`, `linus`...), each
   with an initial no other agent has. With none left, it's its role and a number, `builder-3`. A name is a lowercase
   letter, then lowercase letters, digits or `-`, 20 characters at most. A name the crew has is refused, including an
   agent [saved](#the-saved-crew) but not running. A name made for it passes over those a forgotten agent left (its
   worktree or branch still there).

- With `C-u`, it also asks for the agent's model, permission mode and colour. Its role's are the defaults (its mode is
  auto, unless its role says).
- A crew picked asks nothing more: see [Crews](roles.md#crews).
- If its worktree can't be made, nothing is made, and you're told why. If its session doesn't start, it's stuck, saying
  why.
- Made while the crew isn't running (no app open), it's added to the [saved crew](#the-saved-crew), and the others
  start beside it when the app opens.

From Lisp, `:issue` makes it for an issue. Its worktree goes on the issue's [branch](#its-branches), and the issue is
its first message ("Work on demo-a1b: ..."):

```elisp
(agent-workspace-create :role "builder" :name "ada" :issue "demo-a1b" :issue-title "Lexer: string escapes")
```

### Made for one job

`agent-workspace new --role investigator --once --prompt "Why is the lexer slow?"` makes an agent for that job alone,
whatever its role: it does it, returns its result, and leaves the crew. A lead makes one from its session, and so
does an agent whose role [allows it](working-together.md#an-agent-for-one-job). You make one from your shell, or with
`c`, For one job: it asks for its role, its name, then its job. It counts towards its role's `max`, if it has one.

- It's told it has one job, who made it, and to end it with [`agent-workspace done RESULT`](command-line.md#done). The
  end of a turn doesn't end its job: it can wait on its background work, or ask you.
- Its result goes to the agent that made it, as data, as an answer to a message does. If you or a script made it, or its
  maker has left the crew, the result goes to the Activity panel.
- Then, its turn over, it leaves as forgetting it does, with nothing asked. Its worktree and branches go when they hold
  nothing your checkout hasn't. Otherwise they're kept, and the Activity panel says what they hold: `its worktree is
  kept, .agent-shell/worktrees/builder-bob: 1 file not committed`. Text typed at its prompt or a message queued for it
  holds it back.
- At rest without its result, and nothing of it in the background, it's reminded once (not after a turn you
  interrupted). At rest again without it, it stays, done, for you to look at.
- A `➀` after its name on its bar and its pane's header line, and on its lane in the
  [minimap](the-app.md#the-minimap), says it's there for one job. Hover it for who made it and the job's first line.
- One another agent makes isn't selected as it comes, and its leaving keeps your cursor and the agent you had selected
  (unless that was it).
- The [Activity panel](the-app.md#the-activity-panel) says who made it, and its result as it leaves. Its lines stay
  there after it left, and `F` shows them alone. The [pulse](the-app.md#the-pulse) keeps counting what it cost and the
  issues it closed.
- Killed, forgotten or stuck before its result, its maker is told that the job ended without one, and why.
- It never [loops](working-together.md#loops). It isn't offered issues, nor given what's sent to its role
  (`#investigator`).
- It's not in the [saved crew](#the-saved-crew). If the crew closes or Emacs stops before its result, it isn't started
  again: as the crew opens, its maker and the Activity panel are told, and its worktree goes or is kept as above.

## An agent

Each agent has its own session, permission mode, worktree, colour and name.

- **Its session** is an agent-shell session of its role's `kind` (Claude Code by default), in the buffer
  `ada · builder`. It's told who it is, and that it works with you ([What an agent is told](getting-started.md#what-an-agent-is-told)).
  Its role's model, tools, denied tools and MCP servers apply. Its environment has its name (`BEADS_ACTOR`,
  `AGENT_WORKSPACE_AGENT`), the project (`AGENT_WORKSPACE_PROJECT`) and its issues (`BEADS_DIR`).
- **Its permission mode** is Claude Code's auto mode: Claude decides what needs your OK. A role's `mode` changes it for
  the role's agents, and `e` (or `C-u c`) for one agent. `agent-workspace-permission-mode` sets it for every Claude Code
  agent (nil: Claude Code's own default). Another kind of agent starts in its own default mode, or, if its role has
  `deny` its kind doesn't hold itself, in its mode that asks ([What holds](roles.md#what-holds-kind-by-kind)). The
  agent's line shows its mode.
- **Its worktree** is `.agent-shell/worktrees/builder-ada`: its role, then its name. It's made with the agent on the
  branch `agent/ada`, from your checkout's HEAD. Each piece of its work gets a [branch](#its-branches) there. The
  worktree is kept when the agent stops, so the next start finds its work, on the branch it was on. Renaming the agent
  or changing its role moves it. It's locked, with the agent's name as the reason (`git worktree list -v`).
  `.agent-shell/` stays out of git: a crew adds it to the repository's `.git/info/exclude` if no `.gitignore` does.
- **Its colour** is one of `agent-workspace-colours`: 21, as many as the names it's given, so a crew of 21 has no
  colour twice. The first 8 are the theme's ANSI colours, the 13 after them the agent workspace's own, each with a
  colour for a dark theme and one for a light one. By default it's its role's, if that's free, else a free one: none of
  the crew's, including saved agents not running.
- **Its name** goes into the issues' history: its `bd` commands run as `ada`.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-permission-mode` | `"auto"` | The permission mode of Claude Code agents; nil: Claude Code's own default |
| `agent-workspace-worktrees-directory` | `".agent-shell/worktrees"` | Where agents' worktrees go, in their project |
| `agent-workspace-colours` | blue, magenta, green, yellow, cyan, red, white, black, orange, violet, teal, pink... | The colours agents get, in the order a free one is taken |
| `agent-workspace-names` | `ada`, `grace`, `linus`, `ken`, `ivan`... | The names a new agent gets when you leave its name empty |

## Its states

| State | Means |
|---|---|
| waking up | its session is starting |
| at the desk | it waits for you |
| working | its turn runs, timed from its start; its bar shows its role's icon and its issue, `⚙ demo-a1b`; messages, errors and the Activity panel say "working on demo-a1b" |
| hand raised | it waits for a permission or an answer: "wants to run npm install" |
| done, have a look | its turn ended; once you show its session, it's at the desk |
| waiting | its turn ended, and work it left running in the background goes on: its bar says on what, `⧖ 2 commands` |
| napping | it [loops](working-together.md#loops) and no issue is ready for it: "napping: nothing to do" |
| stuck | an error stopped it |
| asleep | you stopped it; it stays in the crew |
| gone home | killed, or its process ended |

A state follows its session's events: it's never polled, but for what a waiting agent waits on. It's always shown by
its glyph and words, never by colour alone.

- A command or a monitor an agent left running in the background can wake it after its turn, with no prompt of yours.
  It's working then too, and its [loop](working-together.md#loops) and [the inbox](working-together.md#the-inbox)'s
  events wait for it. Once it stops, it's done (napping again if it loops).
- Such a turn is over when its agent says it ended: Claude Code does, and a kind whose adapter has a way to say it
  (its `:turn-end-meta` in `agent-workspace-kinds`). Otherwise, it's over once the session has been quiet for 2 minutes
  with no tool running: ACP itself gives an agent no way to say so.
- A subagent's work doesn't wake it, where its adapter says which tool calls are a subagent's: Claude Code's does (a
  kind's `:subagent-meta`). Another agent's subagents can't be told apart from it.
- That turn ends as one of yours does: its reply in the Activity panel, and a question it left on its canvas raising its
  hand. A hand already raised for a question on its canvas stays raised through it.

### Waiting on its background work

An agent whose turn ends with work of its own still running in the background is waiting, not at the desk:
`⧖ 2 commands`, `⧖ 1 sub-agent`, `⧖ 1 command, 1 sub-agent`. Any kind's agent: ACP says nothing of background
work, so its processes say it.

- Its commands are the ones it left running: a command run in the background, a monitor's, a terminal it kept open.
  Each is a process under its agent's: a shell running a command (`zsh -lc "make test"`), or, for Claude Code, a shell
  its Bash tool started (a kind's `:command-regexp` says what its commands' command lines hold). They're looked for as
  its turn ends, then every 3 seconds while it waits, and every 10, then every 30, while no waiting agent's count
  changes (a dev server left running): one `ps` for all the agents waiting.
- What ran under its agent before its first prompt doesn't count: its adapter's own processes, its MCP servers. Nor
  does what a command runs, nor a command that left it (it detached itself, and its parent is no longer its agent).
- A sub-agent it left running counts from its first update after the turn, until it ends, or the agent's next turn
  starts, or it's been quiet for 2 minutes (`agent-workspace-quiet-turn`). That's only where its adapter says which
  tool calls are a sub-agent's (Claude Code's).
- Once none is left, it's at the desk again, or done if you haven't looked at it since its turn ended. Its next turn
  (your prompt, or the one its background work wakes it for) makes it working, and that turn's end looks again.
- While it waits, its [loop](working-together.md#loops) takes no issue, but a message or an event reaches it, as one
  at the desk.
- Waiting is work: it counts as working in the tally (`▶`), in [the pulse](the-app.md#the-pulse)'s `▶` and its
  hours, and in the [minimap](the-app.md#the-minimap), a command each minute it waits. Its bar still says what on.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-quiet-turn` | `120` | Seconds of quiet before a turn the agent started by itself is over |

## Its branches

Each piece of an agent's work gets a branch of its own, in its worktree, made as the work starts. Its line shows the
branch it's on.

| Key or command | Action |
|---|---|
| `d`, or `M-x agent-workspace-review` | A branch's changes in Magit: what it did since it left yours (`main...fix/demo-a1b-…`). Without Magit, as a diff |
| `M`, or `M-x agent-workspace-merge` | Merge a branch into your checkout. It closes the issue the branch is for, tells the agent and deletes the branch. The agent rests on `agent/ada`, at the result |
| `b` | Every branch waiting to be merged, in the stage's place ([The branches to merge](the-app.md#the-branches-to-merge)) |

<p align="center">
  <img src="images/branches.png" width="640" alt="The branches to merge, in the stage's place: each agent's branch, ahead and behind, whether it merges cleanly, its agent's state">
</p>

`M-x agent-workspace-review` and `M-x agent-workspace-merge` are there once the agent workspace is loaded (the app
opened once).

- **An issue** given to it (`t`, the Activity panel's `[Give it to ken]`, its [loop](working-together.md#loops),
  `:issue` as it's made) gets a branch named after its type, id and title: `fix/demo-a1b-minimap-dividers-line-up`. The
  prefix is `fix/` for a bug, `feat/` for a feature, else the issue's type (`task/`, `chore/`). Then come the title's
  first 4 words, leaving out small ones like "a" or "the".
  - The branch is made from your checkout's branch as it is then.
  - An issue given back to the agent finds its branch again, with its work, whatever its words. A branch another agent
    has is taken from it, if that agent is at rest.
  - Given while the agent works, the branch comes as the issue starts its next turn.
- **A prompt of yours** while the agent rests (from the Activity panel, `#`, or typed in its session) gets a branch
  named from its first words (lowercase, an `Area: ` before them dropped, at most 48 characters), such as
  `fix-the-parser`. It's made where the agent is (your branch's tip, below), with no file changes. A `/` command doesn't
  get one, nor what the agent is only told (a merge, an event).
- **Between pieces of work**, the agent rests on `agent/ada`, at your branch's tip. Nothing is merged from it. An agent
  with work there from before keeps it, and `M` merges it.
  - As each of its turns starts, before it gets the prompt, `agent/ada` is fast-forwarded to your branch's tip: it
    reads what your checkout has (`CLAUDE.md`, skills), and a prompt's branch starts there. Nothing is fetched.
  - The same as its session starts: made, woken (`Z`), restarted (`r`), or made again on an `agent/ada` an agent of
    that name left. The session reads `CLAUDE.md`, the skills and its settings once, as it starts, and keeps them: they
    are your branch's, not those of when it went home.
  - One with commits of its own on `agent/ada`, or uncommitted changes, stays where it is. The Activity panel says so
    once, as its session starts or at a turn, not again until that changes: `ada stays on agent/ada, behind main: it has
    changes not committed`.
  - Held there, it's marked until it's free: a `⚠` after its name on its bar and its pane's header line, and in its
    role's icon's place in the [minimap](the-app.md#the-minimap); hover it for why. `agent-workspace status` gives it as
    `held`. It reads your branch as it was when it was held: merge its commits (`M`), or reset `agent/ada` to your
    branch. The `⚠` goes as its next session or turn starts and finds it free, or once it leaves `agent/ada` for an
    issue's branch (back there, the next start says again).
  - Another branch (an issue's, a builder's a reviewer is on) is never moved, nor anything for a prompt steered into a
    turn running.
  - `agent-workspace-rest-follows-main` nil: `agent/ada` moves only when the agent's branch is merged.
- Each branch is noted as its agent's in the repository's config (`branch.BRANCH.agent-workspace-agent`), so the
  branches of an agent you forgot are still known as its.

An agent that can't edit gets no branch, and stays on `agent/ada` for a prompt or an issue, following your branch there.
That's one whose role denies it editing (the scribe, the investigator, the reviewer, the triager, the planner, the
designer, security, the profiler, the lead), or one in plan mode. An issue's branch that a builder made is still checked
out for such an agent: a reviewer reviews there.

- An agent whose worktree has uncommitted changes can't take an issue: you're told which branch has them.
- A branch it leaves holding nothing (a question answered, an investigation) is deleted.

### Its worktrees of other repositories

A role whose work changes repositories besides the project lists them, each with the label that selects it
([Other repositories](roles.md#other-repositories)). An agent of that role given an issue with one of those labels gets
a worktree of that repository too, as it has its own:

- It's `.agent-shell/repositories/maintainer-grace/agent-ui` in the project: its role and name, then the repository's
  folder name. `.agent-shell/` stays out of git, so it's outside every repository's files.
- It's on the issue's branch, named as its own (`feat/demo-a1b-lexer-string-escapes`): made from the branch the
  repository's checkout is on (`main`), or found again with its work. It's locked, with the agent's name as the reason.
- It comes with the issue's branch: at once, or as the issue starts its next turn. There's one per repository: the next
  issue naming it moves it to that issue's branch. The branch it leaves is deleted if it holds nothing `main` hasn't,
  else kept, and the Activity panel says so.
- The issue's first prompt says where each one is:

  ```
  Work on demo-a1b: Lexer: string escapes

  Its changes to other repositories go in your worktrees of them, each on its branch:
  ~/dev/agent-ui's at ~/src/demo/.agent-shell/repositories/maintainer-grace/agent-ui.
  ```

  `agent-workspace status` lists them with its own worktree ([status](command-line.md#status)).
- The issue isn't given, and nothing changes, when one can't be had: its repository isn't there, its worktree has
  uncommitted changes on another branch, or the issue's branch is checked out elsewhere. A branch another agent of the
  crew has is taken from it (its worktree of the repository removed, the branch kept) if that agent is at rest or works
  on another issue, with nothing uncommitted there and no command running in that worktree. Such a command is any
  process whose folder is in it, or a shell's command that names it; not a terminal's idle shell. When the system
  doesn't list its processes, the branch stays where it is for now.
- An agent that can't edit gets one only where the issue's branch is there already.
- A label added later to the issue it holds, naming another of its role's repositories, brings that worktree too, when
  the app's issue list next fetches the issues (after an agent's `bd` command, or `.beads` changing), while the agent
  works too. The Activity panel says so, and the agent is told where (after its turn, if it's in one):

  ```
  Your issue demo-a1b got the label agent-workflow. Its changes to other repositories go in your worktrees of them,
  each on its branch: ~/dev/agent-workflow's at ~/src/demo/.agent-shell/repositories/maintainer-grace/agent-workflow.
  ```

  One that can't be had, for the reasons above, changes nothing: the agent is told why, once, and gets it at a fetch
  after that's fixed. A label removed changes nothing.
- Once the issue is no longer its (closed, handed on, given back; as its turn ends, if it's in one), and when it's
  forgotten, each worktree holding nothing its repository's `main` hasn't and nothing uncommitted is removed, its branch
  deleted: `grace removed its worktree of agent-ui: feat/demo-a1b-… holds nothing main hasn't`. One holding work stays,
  and the Activity panel says so once: `grace keeps its worktree of agent-ui, ~/…: feat/demo-a1b-… holds commits main
  hasn't`. Merged later, it goes at the next change.
- Renaming the agent or changing its role moves them with its worktree.

Nothing is merged or pushed in those repositories: that's yours, or its role's.

### Merging

- `d` and `M` take the branch the agent is on, or ask which when others of its branches hold work (a looping agent's
  earlier issues).
- A merge always makes a merge commit naming the branch, even when it could fast-forward:
  `Merge branch 'fix/demo-a1b-minimap-dividers-line-up'`.
- While the agent works, or has uncommitted changes, the branch stays for now, and you're told: `M` again later.
- A merge that conflicts stops in your checkout, for you to resolve.
- Merging an issue's branch (`fix/demo-a1b-…`) closes the issue, its reason naming the branch, and the Activity panel
  says so: `merged fix/demo-a1b-… into main: demo-a1b closed`. It doesn't close an issue closed already, a branch of no
  issue, or a merge stopped on conflicts (close the issue once you've finished it).
- A reviewer closes the issue of each branch it merges.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-close-on-merge` | `t` | nil: merging a branch closes no issue |

## What you do to one

You can interrupt an agent, kill it, restart it fresh, put it to sleep, wake it, rename it, change its role or recolour
it. Forgetting it takes it out of the crew.

| Key | Action |
|---|---|
| `i` | Interrupt it (its raised hands refused) |
| `K` | Kill it: it's gone home |
| `r` | Restart it fresh |
| `Z` | Put it to sleep, or wake it |
| `e` | Change its name, colour, role, permission mode or model |
| `p` | Pin it, or unpin it: [scaling](#pinning-one) never removes a pinned one |
| `X`, or its `mouse-3` menu | Forget it: out of the crew (asked first) |

- Renaming it moves its worktree and `agent/ada` too. The branches of its work keep their names. It can't take the name
  of a forgotten agent whose worktree or branch is still there.
- Renaming it or changing its role can't happen while it works. Its running session starts again, fresh, in its moved
  worktree.
- Restarted, or put to sleep and woken, it keeps its issue. If that's in a flow, its new session is told
  [the issue's step](working-together.md#flows), and waits for your word to go on.
- Waking it, or restarting one that isn't running, needs room in its role (its `max`, if it has one).
- Killing it gives back the issue you gave it, if that issue is still in progress and assigned to the agent: open and
  unassigned again. If `bd` fails, the Activity panel says so and it's tried again.
- Forgetting it ends its session, gives back the issue you gave it as killing does, and selects the next agent. Its
  worktree and branches go too when they hold nothing your checkout hasn't. Otherwise, you're shown what they hold
  (uncommitted changes, and each of its branches with commits not on yours) and asked whether to keep them.

## Its panels

An agent can open [project dashboards](https://github.com/smyrgeorge/agent-ui/blob/main/docs/dashboards.md) and keep
them open while it works, such as a test watcher or a service's logs (`agent-ui open tests`, from its session). A panel
it opens runs in its worktree, on its branch's code (its `.agent-ui/dashboards/NAME.el`, one its branch alone has too),
and is its own: `tests · ada`. A file from elsewhere is no panel: Agent UI opens a project's dashboards only.

| Key | Action |
|---|---|
| `v` | Go into the agent's Agent UI, where its panels are; again, the next view |
| `q` (in a view) | Close it |

- Two agents opening `tests` get one each, and yours from the main checkout stays yours.
- They're shown in the agent's pane, with its canvases, never popped up elsewhere. Its line counts them: `◫2`.
- The agent reads them as data (`agent-ui get --panel tests`). A panel not shown (its agent's pane folded) fetches only
  when its agent reads it.
- They share the project's trust: trust the project and its agents' worktrees are trusted too. A panel file changed on
  an agent's branch is asked about again.
- They close when the agent is killed, put to sleep or forgotten, and when the crew closes.
- A renamed agent keeps them: they open again in its moved worktree, under its new name.
- They're saved with the crew, by name, and open again when it starts again ([The saved crew](#the-saved-crew)).

## Its name on its worktree

- Its worktree is a project of its own, named `demo · ada` (projectile's and project.el's name for it).
- A file of its worktree shows the agent in its mode line, in its colour: `▌A ada · builder`. A click there selects the
  agent.
- A tab bar can start that file's tab with the agent's avatar, `▌A`: `(agent-workspace-tab-prefix BUFFER)` gives it.
- A worktree left by an agent you've forgotten shows its name dimmed.

## The saved crew

The crew is kept per project on this machine, in `.agent-shell/agent-workspace/crew.json`, beside the Activity panel's
feed and the inbox. It isn't committed. `M-x agent-workspace-open` in a project whose crew isn't running starts every
agent in it again. A project can commit its crew too, in `.agent-workspace/crew.json`, read under this one: see
[The project's crew](#the-projects-crew).

| Key or command | Action |
|---|---|
| `M-x agent-workspace-open` | Start the saved crew again |
| `gR` | Read `crew.json` again, after you edit it |
| `c`, then Save as the project's crew | Save the crew as it is in `.agent-workspace/crew.json`, to commit |

It keeps:

- each agent's name, role and colour, its model and permission mode when they aren't its role's, and its kind when it
  isn't Claude Code;
- whether it's asleep, whether it [loops](working-together.md#loops), and whether it's [pinned](#pinning-one);
- the [panels](#its-panels) it has open, by name, never their data;
- your [favourites](the-app.md#favourites), by name, in the order you marked them, once you've marked or unmarked one.
  Without them, an older file's too, the crew's lead is a favourite. An empty list means none, the lead included;
- the [monitors](monitors.md#pausing) you paused, by name, while one is (`"monitors": {"paused": ["unstick"]}`);
- the agents of [the project's crew](#the-projects-crew) you forgot here, by name, while there's one
  (`"removed": ["ken"]`);
- which agent is selected, whether the minimap is shown, whether the [Activity panel](the-app.md#the-activity-panel) is
  open on the stage (`"open"`), full size (`"full"`) or folded (`"folded"`). An older file's room under the stage
  (`"room"`) is read, and left out the next time it's written;
- whether its agents may [message each other](working-together.md#agents-asking-each-other) (`talk`: `"on"`, `"ask"` or
  `"off"`), and the event sources you turned off (`sources_off`, each with whom it's off for: `["ci", "#reviewer"]`), in
  the settings, under `messages`. An older file has them in its layout: they're read there too, unless its settings say,
  and moved the next time it's written;
- other packages' settings for the crew, by package (`"settings": {"telegram": {"threads": "on-demand"}}`): set by
  hand or by the package ([Lisp](lisp.md#the-saved-crew)), read with the rest and written back as they are, never
  run. The [options for scaling](#its-options-for-scaling) are there too, under `scaling`.

It doesn't keep an agent's session, state, issue or branch, nor an agent [made for one job](#made-for-one-job). Started
again, its worktree is on the branch it was on.

```json
{
  "version": 2,
  "agents": [
    {
      "name": "ada",
      "role": "builder",
      "colour": "blue",
      "loop": true,
      "panels": [
        "logs",
        "tests"
      ]
    },
    {
      "name": "ken",
      "role": "builder",
      "colour": "green",
      "asleep": true
    }
  ],
  "favourites": [
    "ken"
  ],
  "layout": {
    "view": "stage",
    "activity": "folded",
    "selected": "ada",
    "open": true,
    "minimap": true
  },
  "settings": {
    "messages": {
      "talk": "on",
      "sources_off": []
    },
    "telegram": {
      "threads": "on-demand"
    }
  }
}
```

- It's written when the crew changes (a panel opened or closed too), as `jq .` prints it, a key a line. It's read as
  JSON, never run, so scripts can read it too.
- Closing the crew leaves it as it was, with its agents' panels in it.
- Started again, every agent is fresh, each in its worktree, with its role as it is now. Its panels open again there,
  fetched afresh.
- Asleep agents stay asleep, and their panels open when they wake.
- Looping agents come back awake and take the next ready issue (asleep, with `agent-workspace-loop` set to nil). The
  others wait for you.
- An agent made while the crew isn't running (`M-x agent-workspace-new`, `bin/agent-workspace new` or `crew`) is added
  to it. The saved agents stay in it, and start beside the new one when the app opens.
- An agent that can't start (its role is gone, its worktree can't be made) is stuck, saying why, and the others start.
- A panel whose file is gone, or one that's no dashboard of the project (a file from elsewhere, from an older
  `crew.json`), is skipped, saying so, and the others open.
- A wrong agent is left out, and a warning names it: `crew.json: agent 2 (ken): its colour "pink" isn't one of ...`. It
  stays in the file as it was, for you to mend.
- A file that isn't JSON, or isn't a crew, is reported, and nothing starts. It's kept as it is until you make an agent.
- A project's crew runs in one Emacs at a time. Opening it in another Emacs (or making an agent there) is refused,
  saying which Emacs runs it.
- After you edit the file, `gR` reads it again. Until then, the crew changing doesn't overwrite your edit, and the
  Activity panel says so.
- `gR` asks before it starts an agent, forgets one or turns a loop on. It applies a colour, the panels or a loop turned
  off without asking, `talk` and `sources_off`, and packages' settings: each one changed is said to the package.
- A package's setting set while the crew isn't running, or once it's closed, is written at once, the rest of the file as
  it was. With no file yet, one is made, with no agents. A settings object that isn't one, or a package's, is reported
  and left out.

### The project's crew

`.agent-workspace/crew.json` is the project's crew, committed: a fresh clone starts the same crew on another machine.
It's in `crew.json`'s format, with the project's keys only:

- each agent's `name`, `role`, `colour`, `model`, `mode`, `kind`, `loop` and `pinned` (not of those
  [scaling](#scaling) added, unless you pinned them);
- the `favourites`;
- the layout's `view`, `activity` and `minimap`;
- the `settings`: `talk` and `sources_off` under `messages`, packages' own, and
  [scaling's options](#its-options-for-scaling), which only you write there.

An agent's `asleep`, `scaled` and `panels`, the monitors paused, and the layout's `selected` and `open` are each machine's: in
the project's file, they're ignored.

Your `crew.json` is read over it:

- An agent your `crew.json` has is yours, whole. One of the project's it doesn't have is added, so an agent added to
  the project's crew later starts here too.
- An agent the project pins is pinned here too, unless your `crew.json` says `"pinned": false` for it: unpinning it here
  writes that.
- An agent of the project's you forget, or rename, is added to your `crew.json`'s `removed` by the name it had, and
  doesn't start again here. Making an agent of that name takes it off.
- Your favourites once you've marked or unmarked one here, else the project's.
- The layout and the settings key by key (the settings by package, then key): yours, else the project's. So are `talk`
  and `sources_off`, whichever of the two places each file has them in.
- With no `crew.json` of yours, the crew is the project's. Opening the app starts it as it would start yours: each agent
  in its worktree, made if it isn't there yet, looping agents taking ready issues as `agent-workspace-loop` allows.

Every change to the crew goes to your `crew.json`. Only Save as the project's crew writes the project's: `c`, then its
row after the crews, `M-x agent-workspace-crew-save-project`, or `agent-workspace crew-save`
([Command line](command-line.md#crew-save)). It writes the crew as it is, the project's keys only, says what it wrote,
and empties your `removed`: none of them is in the project's crew any more. The file's
[options for scaling](#its-options-for-scaling) stay as they are. If the file isn't JSON, it's refused, for you to mend.
You commit it.

It isn't a crew file of `.agent-workspace/crews/` ([Roles and crews](roles.md)): a crew file lists roles and counts,
picked with `c` to add agents. The project's `crew.json` is the crew itself, its agents by name.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-crew-file` | `".agent-shell/agent-workspace/crew.json"` | The saved crew, in its project |
| `agent-workspace-project-crew-file` | `".agent-workspace/crew.json"` | The project's crew, committed, read under it |

## Scaling

With scaling on, a crew grows and shrinks by its queues, without asking you: with the lead alone in it, an issue ready
for a builder starts a builder, which takes it. With no more issues for it, the builder goes again, nothing of its work
lost. [Pin](#pinning-one) an agent to keep it.

While [the crew is paused](working-together.md#pausing-the-crew), it adds, wakes and removes nobody.

### What it adds

- **When it looks:** a moment after the issues or the crew change, and every minute, while the crew runs here with its
  app open (shown or not). It starts one agent at a time, then looks again.
- **A new agent** has a name of its own, its role's settings, and its loop on, whatever `agent-workspace-loop` says: it
  takes the issue by itself. The agent you're looking at stays the one selected.
- **One issue never starts two:** an agent that starts, or is free, counts as there to take it, and an issue an agent
  has just taken isn't waiting any more. The new agent is written to `crew.json` at once, so it's counted after a
  restart of Emacs too.
- **An asleep agent is woken before one is added,** pinned or yours too: it's no reason to leave issues waiting. One
  that's stuck without an issue is started again likewise. Only an agent whose loop is on: turn its loop off (`L`) to
  keep it asleep, and a new agent comes instead.
- **An agent that doesn't start** isn't tried again and again. Its loop's own tries over, the Activity panel says why,
  and the role's next try comes 10 minutes later, then 20, 40, and an hour at most. It's the same agent that's started
  again, not another one beside it.
- **Turned off,** it stops at once. The agents it added stay, and nobody is removed.

While scaling is on, the [minimap](the-app.md#the-minimap)'s header line shows `⇅` and the crew's agents of
`max_agents`: `⇅ 5/8`. The count is in the warning colour while a limit keeps issues waiting, or keeps a role below its
[`min`](#a-roles-own-options).

[The flow's bar](the-app.md#scaling-in-the-flows-pane), on the app's stage, shows the same count. Its pane says why
scaling hasn't acted yet: each wait with when it ends, each limit that holds. At its bottom, it lists the last 20 things
scaling did, until you fold that list. While scaling is on, a project without flows has that bar too, for scaling alone.

The Activity panel says each one, with why, and a limit that stops scaling while issues wait, or below a role's `min`.
The limit is said once, until the role has no issue ready, gets an agent, or meets another limit:

```
ken  added by scaling: 1 issue is ready for it, and the crew has no builder
ada  woken by scaling: 2 issues are ready for it, and none of its agents runs
     scaling adds no builder: 7 issues are ready, the oldest for 25m, and none of its agents is free, but the crew has
     3 builders, and max_per_role is 3
```

An agent it added has `"scaled": true` in your `crew.json`, and [`status`](command-line.md#status) says so. It's never
in the project's committed crew: Save as the project's crew leaves it out. To keep one there, pin it (`p`).

### What it removes

Every agent but the lead, those you added too, once it has been [idle](#what-scaling-decides) for long enough itself and
its role has no issue ready: the role goes down to one, then to none, never below its [`min`](#a-roles-own-options). The
one idle the longest goes first, one at a time. The crew's last agent stays, whatever its role.

Each agent has its own countdown. One at work, or one that became idle later, doesn't keep the others: with 10 and 30
minutes, `grace` at work, `linus` idle for 10 minutes and `ivan` for 4, `linus` goes now and `ivan` in 6 minutes. Once
`grace` is done too, with no other issue for it, it's the role's last, and goes after 30 minutes of its own.

An agent whose issue is with another one, in review say, is idle too, and goes as any other.

An agent stays while anything of its is unfinished:

- it holds an issue, or is taking one, its hand is raised, or its background work runs;
- a prompt, an event or a message waits for it, a message of its waits for your OK, or it waits for another agent's
  answer;
- an agent it made for one job is at work, or a temporary monitor it made runs;
- its worktree, or its [worktree of another repository](#its-worktrees-of-other-repositories), has uncommitted changes,
  a commit no other branch holds, or a command running (or the system doesn't list its processes, so that isn't known);
- you're in a conversation with it: the cursor is in its session, text is typed at its prompt, or you wrote to it since
  its last issue, and haven't seen its answer yet or its turn ended less than an hour ago.

The next one of its role goes instead, once its own time is over. Right before one goes, the issues are read again and
all of it is checked again: an agent given an issue meanwhile stays.

Its worktrees and its own `agent/ada` go. Its branches with work that isn't merged stay, and the Activity panel names
them:

```
ken  removed by scaling: ken has been idle for 1h, and it goes after down_to_zero_after_minutes (60); not merged
     yet, kept: feat/demo-a1b-lexer-string-escapes
     demo-a1b was sent back to ken, who left the crew: any builder takes it
```

Work sent back to an agent that left the crew is unassigned, so any agent of its role takes it: an issue open and ready,
with a role's label, assigned to a name the crew's log has. An issue of somebody who never was in the crew stays theirs.

### In the crew's log

What scaling does is in [the crew's log](the-app.md#the-crews-log) too, a line of kind `scaling` each, with its full
time. You can list it after Emacs restarts, for the days the log keeps:

```json
{"time":1798234562,"kind":"scaling","action":"removed","agent":"joan","role":"reviewer","why":"joan has been idle for 11m, and it goes after down_to_one_after_minutes (10)"}
```

| `action` | What happened |
|---|---|
| `added` | A new agent was added |
| `woken` | One asleep was woken |
| `started` | One whose session had ended, or that was stuck, was started again |
| `removed` | One [left the crew](#what-it-removes). `why` names its branches that stay |
| `failed` | One didn't start, or couldn't be made. `why` says when the role's next try comes |
| `held` | A limit stops scaling. Written once, as the Activity panel says it |

`agent` is left out when there is none: a limit, or an agent that couldn't be made. A look that changes nothing writes
no line. In Lisp, [`agent-workspace-log-entries`](lisp.md#the-app) returns them. [The flow's
pane](the-app.md#scaling-in-the-flows-pane) lists the last 20.

### Pinning one

A pinned agent is never removed. `p` on its bar, anywhere in the app or in its session after your prefix, pins it, and
again unpins it; [`agent-workspace pin ada on`](command-line.md#pin) does from a shell. A pin follows its name on its
bar (`⚲` in a terminal). It counts in the limits as any agent, and is woken as any other.

It's kept in your `crew.json`, `"pinned": true` on the agent, across a restart of Emacs. The project's committed crew
may pin one too, for every clone: yours wins, its `false` too. The lead needs no pin, and an agent
[made for one job](#made-for-one-job) can't have one: it leaves once that's done.

### Its options for scaling

Scaling is off, unless a project's `crew.json` turns it on with `enabled`. Its other options are there too, each key
optional:

```json
"settings": {
  "scaling": {
    "enabled": true,
    "add_after_minutes": 5,
    "exclude_roles": ["designer"],
    "roles": {
      "builder": {"max": 2, "add_after_minutes": 2},
      "reviewer": {"min": 1, "down_to_one_after_minutes": 20}
    }
  }
}
```

Each key comes from the first of these that has it:

1. your `.agent-shell/agent-workspace/crew.json`, for this machine alone;
2. the project's committed `.agent-workspace/crew.json`;
3. your Emacs settings, for every project (not `enabled`, which has none);
4. its default.

So your `"enabled": false` wins over the project's `true`.

| Key | Option | Default | What it is |
|---|---|---|---|
| `add_after_minutes` | `agent-workspace-scaling-add-after-minutes` | `10` | How long a role's issues wait, ready, before one more agent is added |
| `down_to_one_after_minutes` | `agent-workspace-scaling-down-to-one-after-minutes` | `15` | How long an agent is idle before it goes, while its role has several, those at work counted |
| `down_to_zero_after_minutes` | `agent-workspace-scaling-down-to-zero-after-minutes` | `60` | How long the last agent of a role is idle before it goes too |
| `max_per_role` | `agent-workspace-scaling-max-per-role` | `3` | The most agents of one role |
| `max_agents` | `agent-workspace-scaling-max-agents` | `8` | The most agents in the whole crew. Everyone counts, the lead and pinned agents too |
| `max_test_suites` | `agent-workspace-scaling-max-test-suites` | `2` | The most test suites that run at once |
| `exclude_roles` | `agent-workspace-scaling-exclude-roles` | `[]` | Roles that never scale |
| `roles` | `agent-workspace-scaling-roles` | `{}` | [A role's own options](#a-roles-own-options) |

- `max_test_suites` acts with scaling off too: it limits the scripts that ask for a place with
  [`agent-workspace suite`](command-line.md#suite).
- `roles` is merged role by role, and each role's keys one by one: with `"builder": {"max": 1}` in your `crew.json`, the
  builders keep the project's `min` and waiting times, or your Emacs setting's.
- `exclude_roles` is replaced whole: `[]` excludes none.
- The minutes are numbers, 0 or more; the limits whole numbers above 0; a `min` a whole number, 0 or more.
- An edit is read as the rest of `crew.json` is: as the crew opens, or with `gR`.
- To see the values in force, all places merged, open [the flow's pane](the-app.md#scaling-in-the-flows-pane): Scaling's
  settings has every general one, and the roles that differ.
- Saving the crew as the project's leaves the project's `scaling` as it is, and never writes yours there. To change the
  project's, edit its file.
- A mistake is a warning naming its file, and the rest of the file holds:
  `crew.json: its settings' scaling: max_agents "8" isn't a whole number above 0: ignored`. The next place's value
  applies instead. An unknown key, or a role the project hasn't got, is ignored likewise. The warnings come as the crew
  opens, and with `gR`.
- An older `.agent-workspace/scaling.json` isn't read. A warning says to move its options to `crew.json`.
- A role in your Emacs settings that a project hasn't got is no mistake: they're for every project.

#### A role's own options

Under `roles`, a role takes any of these. A key it leaves out is the crew's:

| Key | In Emacs | What it is |
|---|---|---|
| `max` | `:max` | The most agents of it, in place of `max_per_role`, higher or lower |
| `min` | `:min` | The fewest agents of it. `0` when left out |
| `add_after_minutes` | `:add-after-minutes` | Its own, in place of the crew's |
| `down_to_one_after_minutes` | `:down-to-one-after-minutes` | Its own, in place of the crew's |
| `down_to_zero_after_minutes` | `:down-to-zero-after-minutes` | Its own, in place of the crew's |

In Emacs, for every project: `(setq agent-workspace-scaling-roles '(("builder" :max 2 :add-after-minutes 2)))`.

- **`min`:** scaling never removes an agent that would leave the role with fewer. When it has fewer, scaling adds up to
  it at once, with no issue waiting.
- **Who counts:** the same agents as for `max`, those asleep and pinned too. Nobody is woken for a `min`: an agent it
  keeps may sleep until an issue comes.
- **The limits win:** the role file's `max:`, the role's `max` or `max_per_role`, and `max_agents`. A `min` they keep
  out of reach changes nothing else: an agent asleep is still woken for issues that wait.
- **A `min` above the role's `max`** is a mistake: a warning names the file the `min` is in, and the next place's `min`
  applies instead. The `max` is the one that applies, whichever place it's from.
- **A role that never scales** (the lead, one without labels, one of `exclude_roles`) doesn't for its `min` either.

### What scaling decides

From the queues, the options and the time, each role gets one more agent, loses one, or stays as it is, with the reason
in a sentence. Lisp can ask for it, scaling on or off
([`agent-workspace-scaling-decisions`](lisp.md#the-saved-crew)), and so can the shell, while it's on
([`agent-workspace status`](command-line.md#status)): asking starts and removes nobody. One that loses an
agent names those that may go. Which one does is up to [what each has unfinished](#what-it-removes).

| A role | When |
|---|---|
| Gets its first agent | An issue is ready for it, and none of its agents runs: it has none, or they're asleep. No wait |
| Gets one up to its `min` | It has fewer agents than its [`min`](#a-roles-own-options). No issue nor wait needed |
| Gets one more | Its oldest ready issue has waited longer than `add_after_minutes`, none of its agents is free or starting, it's the bottleneck, and one more clears its issues clearly sooner. A short burst adds nobody |
| Loses one | No issue is ready for it, and one of its agents has been idle for `down_to_one_after_minutes`, with several, those at work counted; or its only one has been idle for `down_to_zero_after_minutes` |
| Loses none | Its agents are all [pinned](#pinning-one), or no more than its `min` |
| Never changes | It leads the crew, it has no labels, or `exclude_roles` names it |

- **The waiting times** are the role's own, where [`roles`](#a-roles-own-options) has them. The reason then says so: `it
  goes after its down_to_one_after_minutes in roles (20)`.
- **Ready issues** are those a new agent could take: one assigned to somebody (handed back to its agent, or yours)
  isn't counted.
- **A free agent** would take the next issue by itself: its loop on, at rest (nothing typed at its prompt, queued or in
  the background), and holding no issue. One whose turn ended with its issue still in progress, to ask you something
  say, isn't free: its loop waits for you.
- **The bottleneck** is the role whose issues have waited longest, of those that may still get an agent. Only it gets
  one more at a time. One whose last agent didn't start leaves its place to the next until its next try.
- **Work held up further on** comes before that: a role gets no more while a role its work goes on to has issues waiting
  longer than that role's `add_after_minutes` with none of its agents free, even one at its limit or left out. No more
  builders while the review is behind. Where work goes on to is the later steps of the project's
  [flows](working-together.md#flows), or, without flows, its roles' `hands-to` (`any` aside). A first agent isn't held
  up.
- **Clearly sooner** is a quarter of the time at least, or an hour, and never under 5 minutes, as
  [the pulse estimates it](the-app.md#when-a-roles-issues-clear): 4 issues of 18 minutes take 1 builder 72 minutes and 2
  builders 36, so one more comes. With the role's pace not known, the quarter alone counts. An agent that isn't free
  counts as on an issue, whatever it does.
- **Idle** is an agent at rest (at the desk, done, napping or asleep) that holds no issue, since it became so itself,
  whatever the others of its role do. Emacs restarted, it counts from then.
- **The limits:** the role file's `max:`, the role's `max` in `roles` (in place of `max_per_role`, higher or lower),
  `max_per_role`, `max_agents`. Agents asleep count, and those made for one job; those gone home don't. To
  wake one, which adds nobody, only those that run are counted. A crew above a
  limit by the agents you added gets no more, and loses none for it. With few places left in `max_agents`, first agents
  come before those up to a `min`, and those before one more, the longest wait first.
- The reason names the limit that stops an agent: `4 issues are ready, the oldest for 25m, and none of its agents is
  free, but the crew has 3 reviewers, and max_per_role is 3`.
- It uses what Emacs has already, and runs no command. Since when an issue waits comes from the histories
  [the pulse](the-app.md#the-pulse) reads while the app is shown; with scaling on, the ready issues' are read while it's
  hidden too. Until an issue's is read, its wait adds nobody. So with the pulse off, a role gets its first agent, never
  one more. With the app not open, or `bd` failing, every role
  stays.

## Closing a crew

`Q` in the app, killing its workspace, or quitting Emacs stops every agent at once, without asking, even one working or
with its hand raised. No process of theirs is left running: what hasn't exited after a few seconds is killed. Their
worktrees and branches stay, and so does the saved crew.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-exit-timeout` | `7` | Seconds a stopped session's processes have to exit, before any left is killed |
