# Monitors

A monitor is something you'd otherwise do by hand to the crew, again and again: nudge an agent that has stopped moving,
remind yourself of a hand left raised, start a workflow every morning. You write it down once, in a file, and the crew
does it by itself, on a schedule or when something happens in it. Each time, the Activity panel says what it did, and
the crew's log keeps whether it helped.

```elisp
;;; nudge.el --- Monitor: nudge a stalled agent -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :version 1
 :when (:stalled 20)
 :do (:send "You've shown no progress for 20 minutes. Check your background command: if it's stuck, stop it and say why.")
 :tries 3 :cooldown 15
 :then (:tell-user))
```

This one sends a message to any agent that has shown no progress for 20 minutes. If the agent still hasn't moved 15
minutes later, it sends it again, up to 3 times, and then tells you.

Every crew has three monitors to start with, which ship with the package: `stuck-on-issue`, reporting a stalled agent
to the crew's lead, `idle-too-long`, starting the lead and the scribe again, fresh, after 10 minutes at rest, and
`stuck-on-leftover`, asking a looping worker to stop what it left running in the background
([The starters](#the-starters)). A project changes one, replaces it or turns it off with a file of the same name, and
so do you, for yourself alone ([A file of the same name](#a-file-of-the-same-name)).

A monitor can be [temporary](#temporary-monitors) too: made by a command, for a while, by an agent or a script waiting
for something (an agent at rest, an issue closed, CI done) without a loop of its own. It sends its message when that
happens, and ends.

## Its file

Each monitor is a file, `.agent-workspace/monitors/NAME.el` in the project, committed with it, or one of the
[starters](#the-starters). It holds one `(agent-workspace-monitor ...)` form. The files are read as the crew opens (its
first agent in this Emacs), and again when one is added, changed or removed, in the project's folder, in your local one
or among the starters: every open crew picks up a starter's change by itself. While the starters' folder is gone (the
package being rebuilt), an open crew keeps its starters as they were, and reads them again once it's back. They run
while the crew is open.

| Key | What it is |
|---|---|
| `:when` | When it fires: a schedule, or something that happens to an agent ([When](#when)) |
| `:do` | What it does ([What it does](#what-it-does)) |
| `:tries` | How many times at most it tries, for an agent, while that lasts. Default `1` |
| `:cooldown` | The minutes between its tries, and the minutes an agent has to move before a try counts as not helping. Default `15` |
| `:then` | `(:tell-user)`, or `(:tell-user TEXT)`: after its last try, if that didn't help, you're told once |
| `:version` | `1` |
| `:extends` | `t`: it changes the monitor of its name before it, only the keys it gives ([A file of the same name](#a-file-of-the-same-name)) |
| `:off` | `t`: it turns the monitor of its name before it off, and has nothing else but `:version` |

The file is read as data, never run as it is: only a function in its `:do` is code, and it runs once you trust it
([Trusting a monitor](#trusting-a-monitor)).

### When

| `:when` | It fires |
|---|---|
| `(:every MINUTES)` | Every MINUTES, the first time MINUTES after the crew opened |
| `(:daily "HH:MM")` | Each day at that time. If Emacs wasn't running then, it waits for the next day |
| `(:stalled MINUTES)` | For each agent stalled for MINUTES, as the [pulse](the-app.md) says it: holding an issue, working or waiting on its background work, with no tool call, no change of state and no commit for that long (a command running for much longer than it usually takes, too) |
| `(:hand MINUTES)` | For each agent whose hand has been raised for MINUTES |
| `(:stuck)` | For each agent that's stuck |
| `(:agent-rest NAME)` | When the agent NAME is at rest: at the desk, done or napping |
| `(:idle MINUTES)` | For each agent at the desk or done for MINUTES since its session's last turn ended. Not one napping, which costs nothing, nor one whose session has had no turn yet (started again, fresh) |
| `(:idle MINUTES :agents ("ada" "#lead"))` | The same, for the agents named alone: a name, or a role's agents (`"#lead"`) |
| `(:leftover MINUTES)` | For each looping worker holding no issue that has waited MINUTES on its own background work (a command, a watcher it left running), counted from when that wait began: it's given no issue meanwhile. It lasts until the agent rests, its loop is turned off or it's given an issue, through the turns its tries start ([Leftover work](#leftover-work)) |
| `(:issue-closed ID)` | When the issue ID is closed. `bd show ID` runs each minute, without waiting |
| `(:check COMMAND :every MINUTES)` | When COMMAND exits 0. It runs each MINUTES (default 5) in the project's root, without waiting: a string for the shell, or a list (a program and its arguments). `gh run view 123 --exit-status`, `test -f build/done` |

The first two are schedules: a schedule fires each time it comes, and `:tries` and `:then` don't apply to it. The
stalled, hand, stuck, at-rest, idle and leftover events are an agent's: each agent it happens to is tried on its own. An issue
closed and a check are no agent's: like a schedule, their `:send` needs `:to`. Like an agent's, each is tried up to
`:tries` times while it lasts (once by default), and anew when it begins again: the agent comes to rest again, the check
starts passing again.

### What it does

| `:do` | It does |
|---|---|
| `(:send TEXT)` | Sends TEXT to the event's agent, as the Activity panel sends it: at once, or after its turn if it's busy |
| `(:send TEXT :to NAME)` | Sends it to the agent NAME, to a role's first free agent (`"#builder"`), or to every agent awake (`"#all"`). An agent other than the event's gets who and what it's about under TEXT ([A message to another agent](#a-message-to-another-agent)). A schedule has no agent of its own, so it needs `:to`. A role the crew has no agent of: you're told instead, once while the event lasts (`Monitor stuck-on-issue: linus stalled 25m (no lead in the crew to send it to)`), its outcome `told`, with no more tries |
| `(:workflow NAME :issue ID)` | Starts a run of the agent workflow NAME on the issue, and doesn't wait for it. `:issue it` is the event's agent's issue. It needs [agent-workflow](https://github.com/smyrgeorge/agent-workflow) |
| `(:workflow NAME :input (:KEY VALUE...))` | Starts a run of a workflow that takes no issue, given its inputs |
| `(:restart)` | Starts the event's agent again, fresh, as `r` does: its worktree, branch and issue stay, its conversation goes ([Starting an agent again](#starting-an-agent-again)). A schedule, an issue closed and a check have no agent of their own: it's refused there |
| `(:tell-user)`, `(:tell-user TEXT)` | Tells you: what happened, or TEXT |
| `(lambda (monitor event) ...)` | Calls your function, in the project's root. What it returns can say what it did ([What your function did](#what-your-function-did)) |

Your function gets the monitor's status (as [`agent-workspace-monitors`](#from-lisp-and-the-shell) gives it) and the
event, a plist:

| Key | What |
|---|---|
| `:kind` | `stalled`, `hand`, `stuck`, `rest`, `idle`, `leftover`, `issue-closed`, `check`, `every` or `daily` |
| `:agent` | The agent it happened to (an `agent-workspace-agent`), or nil for a schedule |
| `:issue` | The agent's issue, or the issue closed |
| `:state` | An agent at rest's state: `desk`, `done` or `nap`; an idle one's, `desk` or `done` |
| `:seconds` | How long it has been stalled, its hand raised, idle, or waiting on its leftover work |
| `:since` | When an idle agent's last turn ended, or a leftover's wait began, a `float-time` |
| `:on` | What a stalled agent is on: its command, its last tool call. What a leftover's agent waits on: `1 command` |
| `:command` | Non-nil when the agent is stalled on a command that has run much longer than it usually takes: `:on` is that command. A check's: its command |
| `:usual` | How long that command usually takes, in seconds, or nil if it isn't known yet |
| `:error` | Why a stuck agent is stuck |
| `:try` | Which try this is |

```elisp
;;; restart.el --- Monitor: start a stuck agent again -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :when (:stuck)
 :do (lambda (_monitor event) (agent-workspace-restart (plist-get event :agent)))
 :tries 2 :cooldown 5
 :then (:tell-user))
```

A function must never wait: it runs in your Emacs, frozen meanwhile. Run a command with `agent-workspace-monitor-run`
instead of `call-process` or `shell-command-to-string`:

```elisp
(lambda (monitor _event)
  (agent-workspace-monitor-run monitor '("gh" "run" "list" "-L" "1" "--json" "conclusion")
    (lambda (runs)
      (when (equal (alist-get 'conclusion (car runs)) "failure")
        (agent-workspace-send (agent-workspace-agent "ada") "CI failed on main: have a look." :submit t)))))
```

`(agent-workspace-monitor-run MONITOR COMMAND CALLBACK :timeout SECONDS)` runs COMMAND (a list, or a string for the
shell) in the project's root without waiting. Once it ends well, CALLBACK gets its output, parsed when it reads as JSON
(objects as alists, arrays as lists), else as text. A failure is said in `*Messages*`. It's killed when the crew
closes, or after `:timeout` seconds (60).

#### What your function did

Your function's firing is said in the Activity panel as `ran its function`. It can say more, or nothing, by returning a
plist, as the other actions do:

| It returns | The firing |
|---|---|
| `(:did "deleted 3 branches")` | Its line in the Activity panel says that: `every 2h: deleted 3 branches`. So does the crew's log |
| `(:quiet t)` | Says nothing in the Activity panel, nor its outcome. The crew's log and the monitor's status keep it, with its `:did` if it has one |
| Anything else | `ran its function` |

A function that runs a command with `agent-workspace-monitor-run` returns before the command ends, so before it knows
what it did. It can return `(:quiet t)`, then say what the command did itself, in its callback, with
`agent-workspace-room-post`:

```elisp
(lambda (monitor _event)
  (agent-workspace-monitor-run monitor '("gh" "run" "list" "-L" "1" "--json" "conclusion")
    (lambda (runs)
      (when (equal (alist-get 'conclusion (car runs)) "failure")
        (agent-workspace-room-post (plist-get monitor :project) :kind 'monitor :monitor (plist-get monitor :name)
                                   :text "CI failed on main"))))
  '(:quiet t))
```

### A message to another agent

A `:send` can report an agent's event to someone else, the crew's lead say, who then decides what to do:

```elisp
;;; report.el --- Monitor: tell the lead about a stalled agent -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :when (:stalled 20)
 :do (:send "An agent has stalled: look into it and decide what to do." :to "ada")
 :tries 3 :cooldown 15)
```

The agent it goes to isn't the one the event is about, so TEXT is followed by who and what it's about:

```text
An agent has stalled: look into it and decide what to do.

Monitor report, about linus (builder):
- Its issue: p-1 (Fix the lexer)
- Stalled 25m: no tool call, no change of state, no commit (on: make test)
- Try 1 of 3
```

| Event | Its line |
|---|---|
| Stalled | `Stalled 25m: no tool call, no change of state, no commit`, then what it was on |
| Stalled on a command | ``Stalled: its command `make test` has run 22m; it usually takes 4m``, or `its usual time isn't known yet` |
| A hand raised | `Its hand raised 30m` |
| Stuck | `Stuck: ` and why |
| At rest | `At rest: at the desk`, `done` or `napping` |
| Idle | `Idle 12m: at the desk`, or `done` |
| Leftover work | `Waiting 6m on what it left running: 1 command` |

An agent holding no issue says `It holds no issue`. A monitor you fire by hand says `Fired by the user, by hand`
instead of its try. A `:send` to the event's own agent (no `:to`, or `:to` naming it) gets TEXT alone, as does every
agent a schedule sends to.

## Starting an agent again

An agent that's given no issues, a crew's lead say, keeps one conversation for as long as it runs, and each
of its turns reads all of it again. `(:restart)` on `(:idle ...)` starts it again, fresh, once it has rested a while.
The starter `idle-too-long` does it for the lead and the scribe:

```elisp
(agent-workspace-monitor
 :version 1
 :when (:idle 10 :agents ("#lead" "#scribe"))
 :do (:restart))
```

- It's said as a restart is, with why: `ada started again, fresh: 10m idle`. The monitor's own line isn't said; the
  crew's log keeps it, its outcome `done`.
- Once per rest: started again, its new session has had no turn, so it isn't idle until its next turn ends.
- Not while something would be lost. When it would start the agent again, any of these holds it back: its hand is
  raised, its turn started since, an event is queued for it (its own or its role's), a prompt waits in its session's
  queue, it waits on its background work, its prompt has text typed in it and not sent. That's said
  (`ada idle 10m: not started again: its prompt has text typed, not sent`), and it waits for the agent's next rest.
- Nor is a worker you [hold](agents.md#holding-one) that has finished, or one in its
  [minute to look](agents.md#a-minute-to-look), whatever the event: `not started again: it's held`.
- What was said only in its conversation is gone with it: an agent started this way keeps what matters in issues and
  notes.

On any other agent's event, `(:restart)` starts it again at once, as `r` does, saying why: `stuck`, `stalled 25m`.

## Leftover work

An agent's turn can end with something of its own still running in the background: a command, a watcher, "I'll pick up
from here when it finishes". It's waiting on it, not at rest, and the coordinator gives a looping worker its next issue
only at rest. `(:leftover MINUTES)` is the event for it: a looping worker holding no issue that has waited MINUTES on
its own background work, counted from when that wait began. The starter `stuck-on-leftover` asks the agent to stop it:

```elisp
(agent-workspace-monitor
 :version 1
 :when (:leftover 5)
 :do (:send "Monitor stuck-on-leftover: your turn is over, but you left something running in the background, and you're given no other issue until it ends. Stop it unless it's still needed, and say which.")
 :tries 3 :cooldown 10
 :then (:tell-user))
```

- The event lasts until the agent rests (at the desk, done or napping, nothing of it in the background), its
  loop is turned off, it's given an issue, or it leaves the crew.
- The turn its message starts doesn't end it. Waiting again after that turn, the agent is tried again once that new
  wait has lasted MINUTES and the cooldown is over, as the event's next try. After the last, `:then (:tell-user)` tells
  you once, and it's tried no more until it rests. If each turn ended the event, its tries would start over every
  time, and you'd never be told.
- Fired by hand, it fires on each looping worker that has waited long enough, not on one at work on its last message.

## The starters

Every crew has these, unless a file of the same name changes, replaces or turns one off
([A file of the same name](#a-file-of-the-same-name)). They ship in the package's `starters/monitors/` (`NAME.eld`,
read as a monitor's file is), and run without asking your trust: they're the package's own code.

| Monitor | When | It does | Why |
|---|---|---|---|
| `stuck-on-issue` | `(:stalled 20)`: an agent holding an issue with no progress for 20 minutes, or a command run far past its usual time | Sends the crew's lead `Monitor stuck-on-issue: an agent has stalled (below). Check it, then nudge it or stop its hung command, as your role allows, and tell the user what you found and what you did.` with who stalled and on what under it (`:to "#lead"`). 3 tries, 15 minutes apart, then you're told. With no lead in the crew, you're told at once instead | The starter lead acts on its reports by itself, a standing permission its role gives it and no other: it checks the agent, nudges it, stops its command if it's clearly hung, and tells you ([The lead](working-together.md#the-lead)) |
| `idle-too-long` | `(:idle 10 :agents ("#lead" "#scribe"))`: the lead or the scribe at the desk or done, 10 minutes since its last turn ended | `(:restart)`: starts it again, fresh ([Starting an agent again](#starting-an-agent-again)) | The roles that never loop keep one conversation, which only grows, and each turn reads all of it again. Agents that loop start each issue in a fresh session already |
| `stuck-on-leftover` | `(:leftover 5)`: a looping worker holding no issue, its turn over, waiting 5 minutes on what it left running in the background | Sends the agent `Monitor stuck-on-leftover: your turn is over, but you left something running in the background, and you're given no other issue until it ends. Stop it unless it's still needed, and say which.` 3 tries, each once it has waited 5 minutes again, 10 minutes apart at the soonest, then you're told ([Leftover work](#leftover-work)). It never stops a process itself: the agent decides | A looping worker is given its next issue only at rest: what it left running keeps it from one until someone notices |

`agent-workspace-starter-monitors-directory` is their folder; nil, none.

## A file of the same name

A crew's monitors are read from three places, in this order:

| Place | Whose |
|---|---|
| The starters, `starters/monitors/` in the package's folder | Every crew's |
| `.agent-workspace/monitors/` in the project, committed | The team's |
| `.agent-shell/agent-workspace/monitors/` in the project's main checkout, out of git | Yours alone (temporary monitors are kept there too) |

A file with the name of a monitor before it acts on that one. The last file decides:

| The file | It |
|---|---|
| A whole monitor, without `:extends` | Replaces it whole |
| `(agent-workspace-monitor :version 1 :extends t :when (:stalled 30))` | Changes only the keys it gives, at the top level: here its `:when`. The rest stay the one before's, and follow it when it changes (a starter updated with the package) |
| `(agent-workspace-monitor :version 1 :off t)` | Turns it off: in the project's folder for everyone, in your local folder for you alone. Its status is `off`, with the file that did (`turned off by .agent-workspace/monitors/stuck-on-issue.el`); it fires nothing, not even by hand |

- A file that replaces or changes a starter is code from the repository, or yours: it runs once you trust it, as any
  monitor's file ([Trusting a monitor](#trusting-a-monitor)). Only the files a monitor runs code from are asked: the
  last that replaced it whole and those after that changed it, never a starter. A file that turns one off asks nothing.
- After an `:off`, a later file that replaces or changes it turns it on again: your local file over the project's
  `:off`, say.
- `:extends t` or `:off t` with no monitor of its name before it is refused, as is `:off t` with any key but
  `:version`. A file before the last that's wrong refuses the monitor, saying where it is
  (`the starter: ...`, `.agent-workspace/monitors/stuck-on-issue.el: ...`).
- The starters were renamed: `unstick` is now `stuck-on-issue`, `leftover-background` is `stuck-on-leftover`, and
  `restart-long-running` is `idle-too-long`. A file of yours or the project's named after an old one no longer acts on
  the starter: rename it to the new name, or an `:extends` or `:off` one is refused, and a whole one runs beside the
  starter. A starter you had paused under its old name is on again: pause it once more.
- Turning one off isn't pausing: a file says it, and git keeps it for the team. Pausing is a switch you flip while the
  crew runs, kept in `crew.json` ([Pausing](#pausing)).
- Each monitor's status says where it comes from: its `:origin`, where its last file is (`starter`, `project` or
  `local`), and its `:layers`, its files in order, each with what it did. In words: `starter`, `project`,
  `starter, :when changed by project`, `starter, replaced by local`, `starter, turned off by project`. The app's
  monitors pane shows it in its From column, `agent-workspace monitors` in `"from"` and `"layers"`.

## Tries, cooldown and telling you

For an agent's event, a monitor works on each agent on its own, for as long as the event lasts:

1. It fires as soon as the event happens: the agent has been stalled 20 minutes, say.
2. It fires again each `:cooldown` minutes while the event lasts, up to `:tries` times in all.
3. After its last try's cooldown, if the event still lasts, `:then (:tell-user)` tells you, once.
4. Once the event is over (the agent moved, its hand was answered, it isn't stuck any more), it's forgotten: if it
   happens again, the monitor starts again from its first try.

A leftover's tries also wait for the agent: each comes once it has waited MINUTES again after the turn the last one
started ([Leftover work](#leftover-work)).

You're told through `agent-workspace-monitor-tell-functions`, which your configuration can point at a notification or
a chat, and otherwise in the echo area.

## What it did

Each firing is said in the Activity panel, under the monitor's name, and written in the crew's log
(`.agent-shell/agent-workspace/log.jsonl`) with its outcome. The Activity panel says a message it sent by its first
line, cut to 50 characters; the log keeps it whole too (`"did-whole"`), for the app's recent firings. A function's
firing that returned `(:quiet t)` is only written in the log ([What your function did](#what-your-function-did)):

```text
 10:04 ◎  stuck-on-issue  linus stalled 25m: sent linus: You've shown no progress for 20 minutes. (try 1 of 3)
 10:19 ◎  stuck-on-issue  linus didn't move in 15m
 10:19 ◎  stuck-on-issue  linus stalled 40m: sent linus: You've shown no progress for 20 minutes. (try 2 of 3)
 10:22 ◎  stuck-on-issue  linus moved, 3m after
```

| Outcome | It means |
|---|---|
| `moved` | The agent moved within the cooldown: a tool call, a change of its state, or a commit |
| `still` | The agent didn't move within the cooldown |
| `gone` | The agent left the crew first |
| `done` | It did what it says, and had no agent to watch: a schedule's workflow or function, a restart (or what held it back) |
| `failed` | It couldn't: the agent asleep, the workflow refused, its function's error. The Activity panel says why |
| `told` | You were told, after its last try |
| `unknown` | The crew closed before the outcome was known |

The Activity panel's filters (`F`) show the monitors' firings alone, or each with its agent's lines, and a firing's line
stands out when it failed or told you.

## Temporary monitors

A temporary monitor is made for a while, by a command, when an agent or a script needs to wait for something: Emacs
watches for it while they work on, sends the message, and the monitor ends. The lead waiting for barbara to finish her
issue, to take her out of the crew, no longer keeps a loop running in its own session:

```sh
agent-workspace monitor add --name wait-barbara --when "agent-rest barbara" \
  --send "barbara is at rest: take her out of the crew." --to ada --once
```

| It's | How |
|---|---|
| Where | `.agent-shell/agent-workspace/monitors/NAME.el` in the project: local, out of git, never committed. The project's own stay in `.agent-workspace/monitors/`. A temporary one named as a starter or the project's is left out, and the command makes none with a name in use |
| How it ends | After it fires once (`--once`), after MINUTES (`--for`), at a time (`--until`), or whichever comes first with `--once`. Then its file is deleted, and the Activity panel says so. Emacs restarted meanwhile, it goes on until its end; one whose end passed meanwhile ends as it's read |
| What it does | Only sends: `--send TEXT` (to `--to NAME` or `--to '#ROLE'`; without `--to`, to the event's agent), or `--tell-user TEXT`. A file of one with anything else (a workflow, a function) is refused |
| Who made it | The agent that ran the command, or the shell. An agent's message to another agent goes as that agent's own, the crew's talk switch applying: off, it isn't sent; ask, it waits for your OK. To itself, and `--tell-user`, it always goes |
| Trust | Its file is let run as the command writes it: you aren't asked. One written there otherwise waits for your trust, as the project's own do |
| A check | Only a lead or your shell makes a monitor with `--when "check ..."`: its command runs in Emacs, outside the agent's own rules |

`--when` takes an event in words: `"agent-rest NAME"`, `"issue-closed ID"`, `"check MINUTES COMMAND"`,
`"every MINUTES"`, `"daily HH:MM"`, `"stalled MINUTES"`, `"hand MINUTES"`, `"stuck"`. `--until` takes `HH:MM` (the next
one), a date (`2026-12-20`: until that day ends), or both (`2026-12-20 18:30`).

`agent-workspace monitor remove NAME` removes one before its end: its maker, a lead, or your shell. Each is said in the
Activity panel, with who made it and what it waits for:

```text
 17:02 ◎  wait-barbara  made by ada: when barbara at rest, send to ada: barbara is at rest: take her out of the crew. (once)
 17:41 ◎  wait-barbara  barbara at rest (done): sent ada: barbara is at rest: take her out of the crew.
 17:41 ◎  wait-barbara  ended: it fired once
```

Its file holds what the command made, read as the others are, with how it ends and who made it:

```elisp
;;; wait-barbara.el --- Temporary monitor, made by ada -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :version 1
 :when (:agent-rest "barbara")
 :do (:send "barbara is at rest: take her out of the crew." :to "ada")
 :once t
 :until "2026-12-19T19:00:00+0200"
 :made-by "ada"
 :made "2026-12-19T17:02:00+0200")
```

| Key | What it is |
|---|---|
| `:once` | `t`: it ends after it fires once |
| `:until` | When it ends, an ISO 8601 time |
| `:made-by` | The agent that made it; none, the shell |
| `:made` | When it was made |

These keys are a temporary monitor's only: in the project's own, they're refused. In the local folder, a file without
them is your own monitor, not a temporary one ([A file of the same name](#a-file-of-the-same-name)). A temporary
monitor's message isn't followed: its outcome is `done` (or `failed`) at once.

## In the app

The crew's app has a bar for its monitors on the stage, after the pulse's: how many are on and paused, the last firing
and its outcome, and what fires next. It opens into a pane with each monitor's status and its last firing, and the
recent firings (a message one sent whole, every line), where `RET` opens a monitor's file (its last one), `x` fires it,
`p` pauses or resumes it. Its From column says where each comes from (`starter, :when changed by project`), when some
come from a starter or a local file; one turned off says `off`.

The [temporary ones](#temporary-monitors) have a section of their own under the others, **Temporary monitors**, while
there are some. Its Ends column says how each ends (`once, until 18:30`), and Made by who made it: the agent, or
`shell`. The bar counts them with the others. See [The monitors](the-app.md#the-monitors).

Buttons do the same with the mouse (a click, or `RET` on one):

- Beside each monitor's status: **Pause** on one that's on, **Resume** on one paused, **Fire** on one that's on, and
  **Open** (its file) on each. One off, not trusted or refused has Open alone.
- Above the tables, a toolbar for the monitors of both: **Pause all** (every monitor that's on) while one is on,
  **Resume all** (every one paused) while one is paused, and **Reload** (their files read again, as `gr`). Monitors off,
  not trusted or refused are left as they are.

Pressed, the pane is drawn again with the new statuses and the buttons that now apply.

<p align="center">
  <img src="images/monitors.png" width="480" alt="The monitors' pane on the stage: each monitor, its status, when it fires, what it does (a long message wrapped whole), its last firing and its next; then the recent firings, each with its agent and its outcome">
</p>

## Firing one by hand

`x` on a monitor in the app's monitors pane (or its row's Fire), or `M-x agent-workspace-monitor-fire`, fires it now,
as its `:when` would:

- A schedule's `:do` is done once, and its next firing stays when it was.
- An agent's event's is done for each agent it's on now (each agent stalled 20 minutes, say), and none if no agent is.
  A leftover's isn't done for an agent at work on its last message.
  It doesn't count as one of its tries, and its own next try comes a cooldown later, not at once after yours.
- The Activity panel says it as run by you (`every 1h, run by you: sent ada: ...`), and the crew's log keeps its
  outcome, marked `"by-you": true`.
- A monitor paused, not trusted or refused doesn't fire: it says why.

## Trusting a monitor

A monitor's file comes from the project's repository, and it makes the crew act: it runs only once you've trusted it,
as Agent UI's [project dashboards](https://github.com/smyrgeorge/agent-ui/blob/main/docs/dashboards.md) do, and
shares their trust. A [starter](#the-starters) runs without asking: it's the package's own. A file of the project's
or yours that replaces or changes one is asked about as any other.

| Command | What it does |
|---|---|
| `M-x agent-workspace-trust-monitor` | Pick a monitor not trusted yet, then: `y` run it (each of its files not trusted yet), `p` trust the project, `v` view its files first, one each time, `n` not now |
| `M-x agent-ui-trust-project` | Trust the current project: all of its code runs without asking, its monitors too |
| `M-x agent-ui-forget-project` | Stop trusting a project you trusted |

- A monitor not trusted doesn't run. The Activity panel says so once, and its status says why.
- A `y` is remembered for the file's content (its sha256), in Agent UI's trust file. When the file changes, it isn't
  trusted any more until you say so again, unless its project is trusted.
- The check refuses a file that's wrong, saying what's wrong and where, and one whose code calls what waits (Agent UI's
  `agent-ui-dashboard-blocking`: `call-process`, `shell-command-to-string`, `sleep-for` and the like), with its line. A
  refused monitor never runs, trusted or not.

## Pausing

| Command | What it does |
|---|---|
| `M-x agent-workspace-monitor-pause` | Pause a monitor: it fires nothing |
| `M-x agent-workspace-monitor-resume` | Resume a paused monitor |
| `M-x agent-workspace-monitors-pause-all` | Pause every monitor that's on (the monitors pane's Pause all) |
| `M-x agent-workspace-monitors-resume-all` | Resume every paused monitor (its Resume all) |
| `M-x agent-workspace-monitor-fire` | Fire a monitor now ([Firing one by hand](#firing-one-by-hand)) |
| `M-x agent-workspace-monitors-reload` | Read the monitors' files again, when a change wasn't noticed |

A paused monitor stays paused after Emacs restarts, those paused all at once too: the
[saved crew](agents.md#the-saved-crew) keeps it, in `crew.json`'s `"monitors": {"paused": [...]}`, written once for
all. Resumed, a schedule starts again from then. Pausing or resuming all leaves monitors off, not trusted or refused as
they are: one paused, then turned off or refused, stays paused.

While [the whole crew is paused](working-together.md#pausing-the-crew), no monitor fires, by hand neither, and no check
runs. No monitor's own pause changes. At Resume, nothing missed is made up for: a schedule goes on with its next time.

## From Lisp and the shell

`agent-workspace monitors` prints every monitor's status as JSON ([monitors](command-line.md#monitors)).

| Function or hook | What it is |
|---|---|
| `(agent-workspace-monitors &optional PROJECT)` | Every monitor's status, a plist each: `:name`, `:file` (its last file), `:origin` (`starter`, `project`, `local`), `:layers` (its files in order, each `:origin`, `:file`, `:how`: nil the first, `replaces`, `extends` with its `:keys`, or `off`), `:origin-text` (`"starter, :when changed by project"`), `:off` (the file that turned it off), `:status` (`on`, `off`, `paused`, `untrusted`, `refused`), `:why`, `:trusted`, `:paused`, `:when`, `:do`, `:tries`, `:cooldown`, `:then`, `:when-text`, `:do-text`, `:last` (its last firing and its outcome, `:by-you` if you fired it, `:did-whole` a message it sent whole), `:next` (when it next fires), `:warnings`; a temporary one's `:temporary`, `:once`, `:until` (a `float-time`), `:made-by` and `:ends-text` (`"once, until 18:30"`). With the crew not open, as their files are now |
| `(agent-workspace-monitor-add PROJECT NAME &key when do once until made-by)` | Makes a [temporary monitor](#temporary-monitors): WHEN and DO as its file's `:when` and `:do`, ONCE non-nil, UNTIL a `float-time`, MADE-BY an agent's name. Its status; a user error, nothing made, if NAME is taken or it's wrong |
| `(agent-workspace-monitor-remove PROJECT NAME &optional BY)` | Removes a temporary monitor before its end, said in the Activity panel as removed by BY |
| `(agent-workspace-monitor-fire PROJECT NAME)` | Fires the monitor NAME now ([Firing one by hand](#firing-one-by-hand)): how many times it fired |
| `(agent-workspace-monitors-pause-all &optional PROJECT)`, `(agent-workspace-monitors-resume-all &optional PROJECT)` | Pauses every monitor that's on, or resumes every paused one, `crew.json` written once: the names of those it changed, nil if none |
| `agent-workspace-monitor-functions` | Called with a project and a monitor's status each time it changes: read, read again, its last firing found in the crew's log (read after it), removed (`:status` `removed`; a temporary one's `:ended` says why: `"ended: it fired once"`, `"removed by ada"`), paused or resumed, trusted, fired, its outcome known, you told |
| `agent-workspace-monitor-tell-functions` | Called with a project, a text and a monitor's status to tell you, until one returns non-nil. None does: the echo area |
