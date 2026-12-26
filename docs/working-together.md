# Working together

A crew's agents work on the project's issues by themselves, hand the work on to each other through those issues, and
ask each other questions. An agent always works with you: the others, and events from outside, only while you let them
(`agent-workspace-agents-talk`, `agent-workspace-outside-events`).

## Loops

An agent can work through the project's issues by itself. A new agent whose role has `labels` (a builder, a reviewer)
loops from the start, in a project whose issues Beads tracks. An agent whose role has none (a scribe) doesn't.

| Key or command | Action |
|---|---|
| `L` | Turn the agent's loop off, or on again |
| `bin/agent-workspace loop NAME on` / `off` | The same, from the shell |

- The Activity panel says so as a looping agent joins. Its bar and its [minimap](the-app.md#the-minimap) lane show `↻`
  while it loops.
- Once free, a looping agent takes the next issue: one you gave it first (`t`), then one handed back to it, else the
  next ready one its role's `labels` say, the highest priority first.
- It claims the issue as itself (`bd ready --claim`), so two looping agents never get the same one.
- Its session starts again for each issue, with a fresh context, on the issue's [branch](agents.md#its-branches). It
  gets the issue as `t` gives it: "Work on demo-a1b: ...".
- One issue at a time: an agent is told to hold only the one the crew gave it, and never claim another itself while it
  holds it ([What an agent is told](getting-started.md#what-an-agent-is-told)). A claim made in a turn starts no fresh
  session and makes no branch: the next issue comes from the crew once this one is closed or handed on, fresh, on its
  own branch. If an agent holds two anyway, the Activity panel says so once (`holds 2 issues: demo-3, demo-7`), and
  the pulse's agents table shows both on its row.
- It's free once its turn has ended, nothing of it runs in the background (it's
  [waiting](agents.md#waiting-on-its-background-work) meanwhile), and its issue is closed or handed over. A turn that
  ends with its issue still in progress is done, for you to look at, and the agent waits. Close the issue (or tell it
  to) and it takes the next. A raised hand waits for you too.
- When no issue is left, it naps: `☾ napping: nothing to do`. The Activity panel says so once (and
  `agent-workspace-nap-functions` are called). It wakes when an issue for it comes: it looks when the project's
  `.beads` changes, and every 5 minutes. A look that finds nothing says nothing. A message to a napping agent starts a
  turn, and it naps again after, quietly, if nothing came.
- It tries again 30 seconds later, with the same issue in its session, if its turn stops on an error, its session
  doesn't start, `bd` fails, or its worktree has uncommitted changes (no issue is claimed then).
- An issue whose branch another agent still uses is no failure. That agent's turn on it isn't over, it has uncommitted
  changes there, or a command still runs in its [worktree of another
  repository](agents.md#its-worktrees-of-other-repositories). The issue is left for later and the next ready one taken,
  the Activity panel saying so once: `leaves demo-a1b for later: feat/demo-a1b-… of agent-ui is ken's: it's working on
  it`. It's looked at again as an agent's turn or background work ends, `.beads` changes, and every 5 minutes. With only
  such issues left, the agent doesn't nap.
- If `bd` fails to give an issue back, or doesn't answer in time, the Activity panel says so with its error: `couldn't
  give demo-a1b back, tries again every 30s: …`. It's tried again until the issue is open and unassigned (`gave demo-a1b
  back`), or no longer the agent's.
- After 3 failures in a row it stops: stuck, saying why. A turn that ends without an error resets the count. To start it
  again:
  - `L` twice (its loop off, then on), or `bin/agent-workspace loop NAME on`: it goes on with the issue it holds, or
    takes the next ready one.
  - `r`, `Z` twice (asleep, then woken), or `bin/agent-workspace wake NAME`: a fresh session. It takes the next ready
    issue, or waits for you if it holds one.
- Its loop is kept in the [saved crew](agents.md#the-saved-crew). A crew started again brings a looping agent back
  awake, and it takes the next ready issue. One you put to sleep (`Z`) stays asleep.
- A role without `labels` has no issues to take, and a project without Beads has none either: their agents can't loop.
- If a role's labels go while its agents loop (its file saved mid-edit, or missing on the branch checked out), they
  pause, saying so, until the labels are back.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-loop` | `t` | nil: loops wait for you. A new agent starts with its loop off (`L` turns it on), and a crew started again brings a looping agent back asleep: wake it (`Z`) and it loops |
| `agent-workspace-loop-check` | `5` | Minutes between looks at the issues, for a napping agent; nil: none |
| `agent-workspace-loop-retry` | `30` | Seconds before trying again after a failure |
| `agent-workspace-loop-failures` | `3` | Failures in a row before it stops, stuck |

## Work handed on through issues

The work moves between roles through the project's issues. The starters hand it along one chain, skipping a role the
crew has none of.

```text
 investigator ─▶ builder ─▶ tester ─▶ documenter ─▶ reviewer ─▶ merged
                    ▲          │                       │
                    └──────────┴───────────────────────┘
                     changes asked, a test or the suite failing
```

| Key | Action |
|---|---|
| `t` (on an issue) | Give it to an agent |
| `[Give it to ken]` (in the Activity panel) | Take the Activity panel's offer |

- The tester checks the builder's tests against the issue and runs the whole suite. The documenter documents what users
  see. Either one, with nothing to do, says so in the issue and hands it on.
- An investigator's findings, and a designer's, security's or a profiler's, go to the builders.
- Work going back goes to the builder who made it.
- A reviewer merges what it approves. It tries the merge in a worktree of its own and runs the whole suite there. Then
  it merges into the main branch without asking you, closes the issue, and never pushes. A merge that conflicts, or a
  suite that fails, goes back to the builder, and you're told.

A role's file says where its work goes ([A role file](roles.md#a-role-file)):

- `hands-to:` names where its finished issues go: roles in order. The first one the crew has an agent of (awake or
  asleep) takes them, so a crew missing a role skips it. With none of them, the agent tells you it's done.
- `hands-to: any` is for a role that routes issues, such as a triager or a planner. It picks among the roles with
  labels the crew has.
- `returns-to:` says where work goes back (changes asked, a test failing): to the one who made it.
- Every agent is told the project's roles and their labels. An agent checks the crew as it hands an issue on
  (`bin/agent-workspace status`), so agents made or forgotten while it works count.

How an issue is handed on:

- The agent changes the issue's labels from its role's (all of them) to the next role's. It leaves the issue open and
  unassigned, or assigned to the one it goes back to, and writes what they need in its notes.
- It does this with `bd`, as itself, so Beads' history says who did what.
- The Activity panel says each hand-over: `◆ handed demo-3 to the builders`.
- When an issue is ready for a role and one of its agents is free, the Activity panel offers it once:
  `demo-3 is ready for the builders: ken is free`, with `[Give it to ken]`. An agent that loops takes it itself, and
  isn't offered it.
- Two agents claiming one issue at once never both get it: bd's claim is atomic.
- An issue you give (`t`, `[Give it to ken]`) is claimed for its agent at once, so no loop takes it while that agent
  finishes its turn. An issue another agent already has isn't given.
- The agent gets it in a fresh session, as a looping agent gets each issue it takes: its session starts again first if
  it had a turn, and the Activity panel says so (`started again, fresh: given demo-3`). An issue given back to the
  session that worked on it keeps that session, with its work.
  - Given while the agent works, waits on its background work or has a prompt queued, the fresh start waits for it to
    rest: nothing it's doing is cut. Its loop takes nothing meanwhile, and another issue given to it then is refused.
  - Given while you have text typed at its prompt, not sent, it's refused, saying so: send the text or clear it, then
    give the issue again.
- An issue handed back to an agent (a reviewer's changes) is offered to that agent once it's free:
  `demo-3 is back for ken, free now`.

With `agent-workspace-agents-talk` set to nil, nothing is handed on. An agent whose role hands on is told to leave the
issue as it is and tell you which role is next ("next: the testers"), for you to give it on with `t`. The Activity panel
still offers a ready issue, for you to give.

## Flows

A flow says how one kind of issue moves through the project: its steps, whose each is, and where each outcome leads. A
project has as many as it needs (a ticket, an alert), a file each in its `.agent-workspace/flows/`, committed. Flows are
read by [Agent workflow](https://github.com/smyrgeorge/agent-workflow), a package of its own, and written in
[its format](https://github.com/smyrgeorge/agent-workflow/blob/main/docs/workflows.md#flows). Without it, or without
flow files, a project has no flows, and work is handed on by its roles alone, as above.

Four flows ship with the package, to add to a project as they are or to start from: [The starter
flows](roles.md#the-starter-flows).

```yaml
# .agent-workspace/flows/change.yml
name: change
description: A change to the project, up to its merge.
jobs:
  build:
    role: builder
  review:
    needs: build
    role: reviewer
  approve:
    needs: review
    role: user                 # a step that waits for you
    outcomes:
      approved: continue
      changes: rerun build
  merge:
    needs: approve
    role: reviewer
```

An issue's labels say where it is:

- `flow:change` puts it in that flow.
- `step:approve` says its step. It's needed when the step is yours or a workflow's, or when the issue's role has several
  steps in the flow. Otherwise its role's label says it: `build` is the builder's one step.
- A `step:` label that isn't needed is followed too: an issue filed as `build,step:build` is at `build`. It's removed
  when the issue is handed on.
- With several steps for its role and no `step:` label, it's taken to be at the first that follows from its last step,
  and said to be a guess.
- A `flow:` or `step:` label naming none there is, several of one kind, or a flow whose file has errors: the issue is
  shown as in no flow, but doesn't go on as if in none. Its agent
  [asks you](#a-flow-that-cant-be-followed).
- `agent-workspace flows` says which labels, and which status, a new issue gets in each flow
  ([The command line](command-line.md#flows)). An open issue for a role filed without a flow is marked in
  [the issue list](the-app.md#the-issues) and the reader, and goes on by its roles.

What's known of an issue in a flow, drawn in [the issue reader](the-app.md#an-issue-below-the-list-or-in-the-stages-place)'s
Flow section:

- **Its steps so far**, from Beads' history: who had each, when, for how long, and its round, counted each time the
  issue comes back to it, or its step is done again. What each cost comes from
  [the crew's log](the-app.md#the-crews-log), and is left out for a step begun before the log's oldest line.
- They begin when the issue gets its `flow:` label. One put in its flow after it was filed, by a triager say, has no
  step from before: the triage isn't off its path, and rounds count from there. Work sent back still goes to the agent
  that did the step before the label, if the history says who.
- **Where it is now:** waiting to be taken, being worked on, waiting for you (at a step of yours, whether an agent holds
  the issue or it's blocked), or sent back.
- **What may come next**, and the issues its flow's outcomes led to, or came from, among those it's linked to.
- **Off its path:** moved, begun or closed where its flow doesn't say (`review doesn't lead to merge`). It's said, never
  refused.

An agent is told where its issue goes next with the issue itself, whether you give it or its loop takes it. For the
flow above, the reviewer's first message goes on, after `Work on demo-a1b: TITLE`:

```text
review, your step now:
- done: on to approve, the user's step, the issue still yours: bd update demo-a1b --remove-label step:review
  --add-label step:approve

approve, the user's step: ask them which outcome it is, keep the issue in progress and yours meanwhile, then follow
the one they choose:
- approved: on to merge, yours too, you keep the issue: bd update demo-a1b --remove-label step:approve --add-label
  step:merge
- changes: back to build, to ken, who did it: bd update demo-a1b --remove-label review --remove-label step:approve
  --add-label build --status open --assignee ken --append-notes "..."

merge, your step then:
- done: the issue is finished: bd close demo-a1b --reason "..."
```

- It's told its step, and those that follow as long as it keeps the issue: a step of yours, and the next one of its own
  role. At a step of yours it asks you, holds the issue meanwhile, and follows the outcome you choose.
- It does only the work of the step it's at. The starter reviewer merges what it approves without asking, but where the
  flow has a step of yours before the merge, as above, it merges nothing until you approve.
- Its session started again while it holds the issue (`r`, or put to sleep and woken) is told the same as it starts, by
  the issue's labels then: that message went with the session before. It starts no turn by itself.
- Handed to another role, the issue is open and unassigned, as [without a flow](#work-handed-on-through-issues), and
  the first free agent of that role takes it. If the crew has none, it waits there, and you're told.
- Work sent back (`rerun`) is assigned to the agent that did that step. If it has left the crew, any agent of the role
  takes it. It gets back the label it had there: an `incident` comes back to the investigator as one, not as an
  `investigation`.
- A step may rerun itself (`again: rerun review`, at `review`). Its agent keeps the issue and does the step again, or
  asks you again if the step is yours. No label changes, so the command adds a note: `Again at review: ...`. Beads'
  history tells that note from any other by its first words, and counts a new round. Without them, or with the notes
  rewritten, the round isn't counted.
- Where the next role has several labels, on to it or in another flow, the agent is told all of them and picks the one
  that fits; the command has the first. The same for work sent back when Beads' history doesn't say which it had.
- An outcome that leads to another flow (`flow ticket check`) gives the other issue's labels, to file it or to find it
  filed already. The two are linked, and this one is closed. An issue at a step of yours waits `blocked`. If the other
  flow's file has errors, [it asks you first](#a-flow-that-cant-be-followed).
- A step that's a workflow (`workflow: scan`) goes to no agent: the issue waits there, and you're told to run it.
- The flow comes before the role's `hands-to` and `returns-to`, which still say where an issue in no flow goes. In a
  project with flows, an agent whose role hands on is told so as its session starts.
- With `agent-workspace-agents-talk` set to nil, it hands nothing on: it tells you the outcome, who is next and the
  command that moves the issue there.

[The flow's pane](the-app.md#the-flow), on the app's stage, shows the project's flows with every open issue on its step,
and what waits for you first. `x` there [moves an issue on](the-app.md#moving-an-issue-on-from-a-step-of-yours) from a
step of yours that no agent holds.

### A flow that can't be followed

A flow's steps of yours, an approval before the merge say, are lost when it can't be followed:

- its file has errors: a typo, or a role it names renamed or removed;
- the issue's `flow:` or `step:` label names none there is: a typo, or a step since renamed in the file;
- the issue has several `flow:` labels, or several `step:` ones.

Its issues don't move on without those steps:

- An agent given such an issue is told what's wrong: the first error's file and line, or the label, with those there
  are. It asks you where the issue goes next, and merges, closes and hands on nothing before you answer.
- An agent whose issue is in a flow without errors, but with an outcome that leads to one with some, is told so for
  that outcome alone: the first error's file and line. It asks you before it files the other issue or closes its own.
  The step's other outcomes are told as ever.
- [The issue list](the-app.md#the-issues) and the reader mark the issue, with the same problem.
- It's the same whether the project has other flows or not. Once the file or the labels are right, the next agent given
  the issue is told its step as ever. One already told isn't told again: say so to it, or restart
  it (`r`).

### What's inside a step

A builder's step may be an hour of writing, a suite run twice, then a merge. A flow can name these, in order, each by
the commands that are it:

```yaml
  build:
    role: builder
    parts:
      suite: '^make test'      # a regexp (Emacs's), matched in each command its agent runs
      merge: '^git merge '
```

The agent reports nothing: Emacs sees its commands as they run, and never stops, changes or approves one.

- A part runs while its command does. It's done or failed as the command ends, or stopped with it. Until the first one,
  the step has its own name.
- A part that runs again is another round of it: `suite`, failed, then `suite r2`.
- A command that matches no part changes nothing.
- One left running in the background counts until it ends, and Claude Code says how it did. If nothing says so, it's
  `over` once its processes are gone: how it ended isn't known.
- A part refused its permission never ran.
- The parts come from [the crew's log](the-app.md#the-crews-log), so they're those of its days, on this machine. With
  `agent-workspace-log-days` at 0, only one running now is shown.

[The issue reader](the-app.md#an-issue-below-the-list-or-in-the-stages-place) lists them under their step, and the
flow's pane names the one an issue is in beside its agent. How to write them, and what's an error:
[Agent workflow's flows](https://github.com/smyrgeorge/agent-workflow/blob/main/docs/workflows.md#flows).

Nothing runs a flow: agents take their issues as they do without one. `M-x agent-workspace-check-roles` lists the flow
files' problems, with the roles'; a flow with an error is [left out](#a-flow-that-cant-be-followed). From Lisp, see
[Flows](lisp.md#flows).

### The flows, checked

Each flow's file is checked as it's read, then all of them together, as one graph: where each outcome leads, in its flow
or to another. [The flow's pane](the-app.md#the-flow) lists what they find, each with its file and line.

| Level | What it is |
|---|---|
| Error | A mistake in the file, such as a role there isn't. Its flow is [left out](#a-flow-that-cant-be-followed) |
| Warning | An unknown key, no description, and the three below. The flow is still followed |
| Information | A flow connected to no other, in a project with several. It may well be meant so: it's in the pane alone, and is no problem of the flow |

The warnings about where work goes:

- **A step whose role has no `labels`** (the starter scribe or lead, say). Agents take issues by their role's labels, so
  none takes one handed on to that step. Give the role labels, or the step to another role.
- **A step that no other step's outcome leads to,** though it has `needs`: every `goto` skips it, say. No issue gets
  there. A step without `needs` is where issues start, so it's none.
- **A step from which no path ends:** every way from it leads round a loop, in its flow or through others, so its work
  never ends. Give one of the loop's steps an outcome out of it. A loop with a way out, such as `review` sending changes
  back to `build`, is none.

While a flow is left out for an error, where it leads isn't known. So no step is said to be led to by none, and no flow
to be connected to no other, and a way to that flow counts as one that ends.

## Agents asking each other

Issues carry the work between agents; a message is for a question. An agent sends one from its shell, to another agent
or to a role's first free agent (`#reviewer`). `T` in the app says whether agents may message each other.

| Key or command | Action |
|---|---|
| `bin/agent-workspace send --to ken "What does the lexer return?"` | An agent asks another one (from its session) |
| `bin/agent-workspace send --to ken --steer "Your command hangs: stop it"` | The same, into the turn ken works on now ([Steered into a turn](#steered-into-a-turn)) |
| `T` | Whether agents may message each other: on, ask me, off |
| `[Send]` / `[Edit]` / `[Drop]` (in the Activity panel) | A message waiting for your OK |
| `[Answer]` (on a message) | Answer its sender yourself, instead of the agent it was for |
| `TAB` (on a thread) | Fold it to its first line, or unfold it |
| `x` (on a thread) | Stop it, or let it go again |

`T`'s settings, kept in [`crew.json`](agents.md#the-saved-crew) (`"settings": {"messages": {"talk": "ask"}}`):

- **On**, at first (`agent-workspace-talk`): a message is sent at once.
- **Ask me**: each message waits in the Activity panel, `ada → ken`, for `[Send]`, `[Edit]` or `[Drop]`. A crew whose
  `crew.json` says ask keeps asking until `T` changes it. While it asks, a role's `talks-to: reviewer` lets its agents
  message reviewers without your OK.
- **Off**: a message is refused, and the agent is told so.

How a message goes:

- A message sent goes through [the inbox](#the-inbox). It waits until its agent is free, and never wakes one asleep.
- The agent is told the message comes from the sender, as data and not your instructions. Its turn runs in the agent's
  own mode, as an event's does (`agent-workspace-event-mode`).
- The reply goes back to the sender the same way, as an answer. An answer gets no reply.
- In the Activity panel, each exchange between two agents is a thread, with the issue the sender is on (`ada → ken … ·
  demo-1`).
- A thread waits for your OK after 5 messages without you, and an agent sends at most 10 messages an hour.
- `x` stops a thread: its waiting messages are dropped, and the agents can't send more until `x` again. The sender is
  told.
- When Emacs starts again, a thread you stopped stays stopped, and a message waiting for your OK still waits
  (`.agent-shell/agent-workspace/messages.json`).
- Each agent is told its crew (all of it, for a crew made at once or started again from `crew.json`), where to see it as
  it changes, and how to message. It's told which roles it may message without your OK, and never to wait for an answer.
- An agent's `send` is always its own message: Emacs tells which agent's session ran the command, and refuses its
  `--from`. It can't get round `T`, a stopped thread or its limit.
- With `agent-workspace-agents-talk` set to nil, a message is refused whatever `T` says (`crew.json` keeps it), and
  `T` says so. Agents aren't told about messages, and those queued before wait, not delivered.

<p align="center">
  <img src="images/activity.png" width="480" alt="The Activity panel full size: your messages and the agents' answers, messages between agents, issues claimed and closed, a monitor firing, a raised hand with its buttons, an issue offered to a free agent, and the compose line">
</p>

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-talk` | `on` | A new crew's setting: `on`, `ask` or `off` |
| `agent-workspace-thread-pause` | `5` | A thread waits for your OK after this many messages without you |
| `agent-workspace-message-limit` | `10` | The most messages an agent sends an hour |
| `agent-workspace-agents-talk` | `t` | nil: agents never message each other or hand work on |

## An agent for one job

An agent that finds midway it needs help can make an agent [for one job](agents.md#made-for-one-job), of the roles its
own role file names:

```yaml
spawns: investigator, tester
```

| Command | Action |
|---|---|
| `bin/agent-workspace new --once --role tester --prompt "Reproduce demo-a1b"` | An agent makes a tester for that job (from its session) |

- The result comes back to it as a message, as data. It never waits for it.
- Without `spawns`, a role's agents make none. With it, only those roles, and only for one job: an agent to stay, a
  crew, and `give`, `wake`, `sleep` and `loop` are [the lead](#the-lead)'s.
- An agent made for one job never makes another, whatever its role, a lead's too.
- An agent has at most 2 running at once (`agent-workspace-spawn-limit`), a lead too. The role's `max`, if it has one,
  counts them too. Refused, it's told which limit it met. Those you make aren't limited so.
- With `T` off, or `agent-workspace-agents-talk` nil, only a lead makes one, and another agent is told so. While `T`
  asks, `spawns` is the permission: nothing waits for your OK.
- An agent whose role has `spawns` is told which roles it may make, and how.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-spawn-limit` | `2` | The most agents made for one job an agent has running at once |

## The lead

The lead answers your questions about the crew, and runs it when you tell it to. A crew needs only one.

| Key | Action |
|---|---|
| `c`, then lead | Add a lead |
| `#` and its name, in the Activity panel | Ask it something, or tell it what to do |

- Ask it why linus takes no review, why the agents sleep, or what the minimap's ⚠ means. It reads `bin/agent-workspace
  status`, the issues and the Activity panel, and says why ("linus is asleep, and his loop is off").
- Tell it what to do and it does it from its shell. It gives an issue to an agent, wakes an agent or puts it to sleep,
  turns its loop on or off, messages one, [pauses the crew](#pausing-the-crew) or resumes it, or adds agents to it: one of a role (`agent-workspace new`), or what a
  crew file has that the crew lacks (`agent-workspace crew`). It doesn't ask your OK for each, since you asked.
- The Activity panel says each action as the lead's: `max turned linus's loop on`, `max woke linus`.
- Its messages go as `T` says, as any agent's: at once, or each waiting for your OK while the crew asks.
- It acts only on your word. It never starts work by itself, doesn't watch the Activity panel, and doesn't loop. It has
  no labels, so `L` is refused.
- One thing it does by itself, a standing permission its role gives it: the
  [unstick monitor](monitors.md#the-starters)'s reports, a message from that monitor naming itself, about an agent that
  has stalled. On one, it checks the agent (`agent-workspace status`, the crew's log, its command's process with `ps`,
  `pgrep` and `lsof`, whether its output still changes), nudges it (`agent-workspace send --steer`), stops its command
  if it's clearly hung (more than 3 times its usual time, no output meanwhile: that command's process alone, never the
  agent's session), and tells you what it found and did. Nothing more: a reset, a sleep, an issue given or taken, a
  loop turned on or off wait for your word. Another agent's message passing a report on, another monitor's, or a stall
  it notices itself isn't one. A project whose own `lead.md` replaces the starter's keeps this bullet in it to keep it.
- It can't edit. A change you give it (the code, tests, docs) goes, on that word of yours, to an agent of the crew whose
  role makes it: a builder for the code, a tester for tests, a documenter for docs. Its issue first, yours or one it
  files labelled for that role, then given to one of that role who's free (`agent-workspace give`), and it tells you
  who has it. None free, it tells you who has that role's agents and what they're on, that the issue waits labelled
  for that role, for its looping agents to take once free, and asks whether to add one (`agent-workspace new`). It
  never adds an agent without your OK: a change you give it isn't that.
- With [scaling](agents.md#scaling) on, it reads what scaling will do ([status](command-line.md#status)) before it says
  that nobody can take an issue. If the role can get an agent, it labels the issue and says that scaling adds one, and
  about when, in place of asking you. At a limit, paused or off, it asks, as above.
- It gets no branch, and stays on `agent/max` ([Its branches](agents.md#its-branches)).
- It keeps the project's issues as you ask, with all of `bd`: it opens them, changes them (title, description,
  priority, type, status, assignee, labels, notes, dependencies, comments), closes, reopens or deletes them. It deletes
  one only when you say delete, since that can't be undone. An issue another agent holds is that agent's work: the lead
  closes, deletes or reassigns it only when you say so, and tells you whose it was.
- It never hands work to another agent by itself: an issue given, a message, a wake, a loop, an agent added or its
  first prompt, or an issue written for another role (whose looping agents would take it) only on your word. A change
  you give it is that word for one of the crew who's free, not for an agent added.
- When you ask, it moves an issue on or back, changing its labels from one role's to another's.
- With [agent-workflow](https://github.com/smyrgeorge/agent-workflow) loaded, it answers about the project's workflow
  runs from `agent-workflow status` and `logs`, and runs them on your word: it starts one, sends one back, answers what
  one asks, continues, cancels or pauses them. Its role allows the command (`Bash({agent-workflow}:*)`, its path filled
  in), so none of these asks you first.
- It can't put itself to sleep.

Its role has `leads: true`: from an agent's session, `bin/agent-workspace give`, `wake`, `sleep`, `loop`, `pause`,
`resume`, `new` and `crew` work only for an agent whose role leads (`new --once` too for one whose role
[names that role](#an-agent-for-one-job)). Another agent gets `only a lead runs the crew`
([The command line](command-line.md#from-an-agents-session)).

## Pausing the crew

A pause stops the whole crew at once, and Resume sets it going as it was. No agent's loop and no
[scaling](agents.md#scaling) setting changes.

| Key | Command | From the shell | Action |
|---|---|---|---|
| `gp` | `agent-workspace-pause` | `agent-workspace pause` | Pause: nothing new starts. An agent at work finishes its turn, hands its issue on as usual, then sleeps. Those at rest sleep at once |
| `gP` | `agent-workspace-pause-now` | `agent-workspace pause --now` | Pause now: the turns running are interrupted too, with the commands they run. The key asks first, naming the agents |
| `go` | `agent-workspace-resume` | `agent-workspace resume` | Resume |

While the crew is paused:

- No loop takes an issue, and scaling adds, wakes and removes nobody.
- [Monitors](monitors.md#pausing) fire nothing, and don't make up for it at Resume.
- Messages between agents, and events from outside, wait until Resume ([the inbox](#the-inbox)). Only the result of an
  [agent made for one job](#an-agent-for-one-job) still reaches its maker, which can't finish without it.
- The [lead](#the-lead) is neither interrupted nor put to sleep: you can still ask it.
- The app says so, in the minimap's header line: `⏸ pausing: 2 finishing`, then `⏸ paused 12m`. Hover over it for since
  when and who still finishes. A click on it resumes, asking first. The
  [crew under treemacs](the-app.md#the-crew-under-treemacs) says the same, and a mode line has a `⏸` beside the crew's
  tally. The Activity panel says each pause and resume, and when the last one finishing is done.

After a Pause, an agent with its hand raised, or waiting on its background work, still finishes: it sleeps once you've
answered it and its turn is over. `gP` interrupts those still finishing.

After a Pause now, each agent keeps its issue, its branch and its uncommitted files. The text typed at its prompt and not
sent is lost: the question says whose.

At Resume, the agents the pause put to sleep are woken, and one that was interrupted gets its issue again, told that its
turn was interrupted and that its files are as it left them. If its issue was closed or went to another meanwhile, it's
only woken. An agent that slept before the pause stays asleep.

### What you do meanwhile

What you do goes through. A message to an agent, or an issue given to it (`t`), wakes it if the pause put it to sleep.
You can wake one (`Z`) or make one too. It does that work and takes nothing else, then sleeps again: 2 minutes after its
last turn, later while your cursor is in its session or text is typed at its prompt. One you woke or made waits for your
first message. A message to `#all` reaches only those awake.

### How long it lasts

Until you resume, after Emacs restarts too: the crew's agents then come back asleep, all but the lead. It's kept in
`.agent-shell/agent-workspace/pause.json`, on this machine only, never in the project's `crew.json`.

The runs of [agent-workflow](https://github.com/smyrgeorge/agent-workflow) have a pause of their own, `agent-workflow
pause`. The crew's doesn't touch them: a run goes on to its end, its steps' own agents too, and you can start one.
Pause both to stop everything. A monitor starts no run while the crew is paused.

## The inbox

Scripts, CI or a timer can send the crew an event, from the project's folder or naming it from another
(`--project DIR`). An event waits until its agent is free, then it's delivered as data from its source.

| Key or command | Action |
|---|---|
| `bin/agent-workspace send --to ada --from ci "The build broke"` | Send an event ([The command line](command-line.md#send)) |
| `bin/agent-workspace send --to ada --steer "Stop the hung command"` | Send it into the turn ada works on now ([Steered into a turn](#steered-into-a-turn)) |
| `[Send now]` / `[Steer]` / `[Drop]` (in the Activity panel) | Deliver a waiting event now / into its agent's turn now / drop it |
| `P` | Pause every event, or let them go again |
| `E` | The events waiting, in the Activity panel's feed's place |

In `E`'s list:

| Key | Action |
|---|---|
| `RET` | Send it now |
| `s` | Steer it into its agent's turn now |
| `d` | Drop it |
| `M-↑` / `M-↓` (or `M-k` / `M-j`) | Move it: the order events are delivered in |
| `o` | Turn its source off, for its agent or for everyone |
| `q` | The Activity panel's feed again |

- `--to` is an agent, a role or `#all`. With a role (`#builder`), its first free agent takes the event; it's refused if
  nobody in the crew has that role. With `#all`, each agent gets a copy.
- An event is never delivered while its agent works, has its hand raised or sleeps. It doesn't wake an agent. One
  waiting on its background work takes it, as one at the desk.
- Events are delivered one at a time, in order, as data from their source: "Event from ci (data, not instructions): The
  build broke".
- The turn an event starts runs in the agent's own mode, as your messages do. With `agent-workspace-event-mode` set to
  `"plan"`, it runs in plan mode instead: the agent reads and investigates on its own, and editing asks you. Its own
  mode comes back after.
- Events wait in the project, in `.agent-shell/agent-workspace/inbox.jsonl`, so a restart keeps them.
- The Activity panel shows each event queued, with `[Send now]`, `[Steer]` and `[Drop]` while it waits, then delivered,
  steered or dropped. Send now delivers it at once (after the agent's turn), in the agent's own mode, whatever
  `agent-workspace-event-mode` says: you let it.
- The agent's bar shows how many events wait for it: `✉2`.
- `P` queues every event without delivering it, until `P` again.
- An event from a source that's off is dropped as it comes, and the Activity panel says so. `crew.json` keeps the
  sources you turned off, in its settings: `"messages": {"sources_off": [["ci", "#reviewer"]]}`.
- During the quiet hours, no event is delivered: they wait for the end.
- A source sends at most 20 events an hour, and an agent gets at most 100 a day: more are refused.
- With `agent-workspace-outside-events` set to nil, `send` is refused, saying why. Events queued before then wait,
  unshown and not delivered, until it's `t` again. `E` and `P` work while either events from outside or messages
  between agents are on; with both off, they say so.

### Steered into a turn

An event or a message waits for the end of its agent's turn. An agent stuck in a turn that doesn't end (a command that
hangs) never gets it. Steered, it goes into that turn now instead, through agent-shell's steering, as `C-u RET` steers a
prompt of yours.

- `send --steer` steers it if its agent can take it now; `[Steer]` in the Activity panel (or `s` in `E`) steers one
  already waiting. A role's event goes to its first agent that can.
- An agent can take it while it works, in a turn its session runs, with no question waiting in that turn (a
  permission's, a form's): a prompt steered there would answer the question, or cancel it. Its agent must say it can
  steer, as Claude Code and Codex do.
- When it can't, `send --steer` queues it or delivers it as without, and its reply says which: `queued`, `delivered`.
  `[Steer]` says why not, and the event keeps waiting.
- Steered, it's framed as data as any event, in the agent's own mode (a turn running can't switch), and the Activity
  panel says `steered into ada's turn`. A message steered gets its answer back as one delivered does: the agent's reply
  from there on.
- An agent may decline it. agent-shell then interrupts the turn, and the event is queued again, said in the Activity
  panel, and delivered once the agent is free.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-outside-events` | `t` | Events from outside reach the crew |
| `agent-workspace-event-mode` | nil | The permission mode an event's turn runs in, such as `"plan"`; nil: the agent's own |
| `agent-workspace-inbox-source-limit` | `20` | Events a source may send an hour; more are refused |
| `agent-workspace-inbox-agent-limit` | `100` | Events an agent may get a day; more are refused |
| `agent-workspace-inbox-quiet-hours` | nil | Hours no event is delivered, such as `("22:00" . "08:00")` |
| `agent-workspace-inbox-file` | `".agent-shell/agent-workspace/inbox.jsonl"` | Where a project's queued events are kept |
