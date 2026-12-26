# The command line

`bin/agent-workspace`, in the package's folder (`agent-workspace-command`), shows the crew of the project it's run in
and runs it: it makes agents, gives them issues, sends them events, wakes them, puts them to sleep, turns their loops on
and off. It's for you, your scripts, and the crew's agents: an agent sees its crew and messages another with it, and a
lead runs the crew with it. It reaches Emacs through `emacsclient`, and Emacs does the work: each call is one quick
round trip, its reply JSON on stdout.

The examples call it `agent-workspace`. To have it by that name in a shell:

```sh
alias agent-workspace="$(emacsclient --eval 'agent-workspace-command' | tr -d '"')"
```

An agent's roles may name it `{command}`: its full path, filled in as the agent's session starts
([What it may name](roles.md#what-it-may-name)).

The project is the git repository of the folder it's run in: its main checkout, from one of its worktrees too.
`--project DIR` names another folder's, for a script run elsewhere ([From another folder](#from-another-folder)). The
crew needn't be open in the app: an agent made from the shell then goes in the [saved crew](agents.md#the-saved-crew),
and starts with the others when the app opens.

## Operations

```sh
agent-workspace new --role builder                  # a new agent, a name made for it
agent-workspace new --role investigator --name sam --prompt "Look into demo-a1b"
agent-workspace new --role investigator --once --prompt "Why is the lexer slow?"   # for one job, then gone
agent-workspace done "It copies the buffer"         # from that agent's session: its result
agent-workspace crew full                           # the agents of the crew file full the crew lacks
agent-workspace crew-save                           # the crew as it is, saved as the project's, to commit
agent-workspace send --to ada --from ci "The build broke on main"
agent-workspace send --to '#builder' --from cron - < triage.txt   # a role's first free agent; - reads stdin
agent-workspace send --to linus --steer "Your command hangs: stop it"  # into the turn linus works on now
agent-workspace send --project ~/src/demo --to ada --from cron "Nightly run failed"   # from any folder
agent-workspace status                              # the crew as it is
agent-workspace flows                               # the project's flows, and the labels of a new issue in each
agent-workspace flows ticket                        # one of them
agent-workspace flows draft                         # first flows for a crew that has none, from its roles
agent-workspace monitors                            # the crew's monitors, their statuses
agent-workspace monitor add --name wait-ken --when "agent-rest ken" --send "ken is free" --to ada --once
agent-workspace monitor remove wait-ken             # a temporary monitor removed before its end
agent-workspace give demo-a1b --to grace            # as t: claimed as grace, sent now or after her turn
agent-workspace sleep linus                         # as Z on an awake agent
agent-workspace wake linus                          # as Z on an agent asleep or gone home
agent-workspace loop linus on                       # as L; off turns it off
agent-workspace suite --name "make test"            # in a script, before its tests: waits for a place for them
```

| Operation | Arguments | What it does |
|---|---|---|
| `new` | `--role ROLE [--name NAME] [--prompt TEXT] [--once]` | Makes an agent: its worktree, its session; NAME left out, one is made for it; TEXT its first message; `--once`: made for that [one job](agents.md#made-for-one-job) |
| `done` | `RESULT\|-` | From the session of an agent made for one job: gives its result, and it leaves |
| `crew` | `NAME` | Makes the agents the crew file NAME has that the crew lacks |
| `crew-save` | | Saves the crew as it is in `.agent-workspace/crew.json`, the project's crew, for you to commit |
| `send` | `--to NAME\|#ROLE\|#all [--from SOURCE] [--steer] TEXT\|-` | An event for an agent, a role's first free agent or every agent; from an agent's session, its message; `--steer`: into the turn it works on |
| `status` | | The crew as it is |
| `flows` | `[NAME]` | The project's [flows](working-together.md#flows), or the one NAME: their steps, and the labels and status of a new issue |
| `flows draft` | | [First flows](#flows-draft) for a crew that has none, from its roles, to finish with the lead. It writes no file |
| `monitors` | | The crew's [monitors](monitors.md), their statuses |
| `monitor add` | `--name NAME --when EVENT (--send TEXT [--to NAME\|#ROLE] \| --tell-user TEXT) (--once \| --for MINUTES \| --until WHEN)` | Makes a [temporary monitor](monitors.md#temporary-monitors): Emacs waits for EVENT, sends TEXT or tells the user, and it ends |
| `monitor remove` | `NAME` | Removes a temporary monitor before its end |
| `give` | `ISSUE --to NAME` | Gives the issue to the agent, as `t` does |
| `wake` | `NAME` | Wakes the agent (asleep, gone home or stuck): a fresh session |
| `sleep` | `NAME` | Puts the agent to sleep, as `Z` does |
| `loop` | `NAME on\|off` | Turns its loop on or off, as `L` does. `on` starts a stuck agent again |
| `pin` | `NAME on\|off` | Pins it or unpins it, as `p` does: scaling never removes a pinned one |
| `pause` | `[--now]` | [Pauses the crew](working-together.md#pausing-the-crew), as `gp` does; `--now`: interrupts those at work, as `gP` does, without asking |
| `resume` | | Resumes the crew, as `go` does |
| `suite` | `[--name NAME] [--no-wait]` | For a script that runs tests: waits for one of the crew's [places for test suites](#suite), and takes it |

A TEXT of `-` is read from stdin; after `--`, the rest is the text. `--to #builder` needs quoting in a shell, where `#`
starts a comment: `--to '#builder'`. Options also take `--option=VALUE`. Every operation but `done` takes `--project DIR` too.
`agent-workspace --help` prints the command's own summary.

## Replies and exit statuses

The reply is JSON on stdout, errors included:

| Reply | Meaning |
|---|---|
| `{"ok": true, ...}` | Done. |
| `{"ok": false, "error": "No agent ken in this crew"}` | Not done, and why. |

| Status | Meaning |
|---|---|
| `0` | Done. |
| `1` | Not done; the reply says why. |
| `2` | A wrong use: an unknown operation, a missing or extra argument. |
| `3` | No Emacs to talk to: no server answered, or Emacs runs without the agent workspace (`(require 'agent-workspace)`). |

In a folder whose project can have no crew, every operation is refused, saying why: `No crew here: not a git
repository: every agent works in a git worktree of its own`.

## From another folder

Every operation but `done` takes `--project DIR`: the crew of DIR's project, not of the folder it's run in. For a script, a cron
job or a CI relay that doesn't run in the project:

```sh
agent-workspace send --project ~/src/demo --to ada --from ci "The build broke on main"
agent-workspace status --project ~/src/demo/.agent-shell/worktrees/builder-ada   # demo's crew
```

- DIR is any folder of the project, an agent's worktree too. A relative one is from the folder it's run in.
- In `send`, it comes before TEXT: after it, `--project` is part of the text.
- The reply says the project it used, after `ok`: `{"ok": true, "project": "/home/you/src/demo", "events": [...]}`.
- A folder whose project can have no crew is refused, naming it: `No crew here (/home/you/notes): not a git repository:
  every agent works in a git worktree of its own`, or `no such folder`.
- From an agent's session, `send` names only its own crew's project: its message goes to its own crew, so another
  project's is refused.

## new

```sh
agent-workspace new --role ROLE [--name NAME] [--prompt TEXT] [--once]
```

Makes an agent of ROLE, as `c` does ([Making one](agents.md#making-one)): its worktree, then its session. NAME left
out, one is made for it from `agent-workspace-names`. TEXT, if given, is its first message, sent once it's ready.

```json
{"ok": true, "name": "ada", "role": "builder",
 "worktree": "/home/you/src/demo/.agent-shell/worktrees/builder-ada", "branch": "agent/ada", "state": "waking"}
```

It's refused for a role that isn't one of the project's, or that's at its `max` (if its file sets one), and for a
name the crew has. If its worktree can't be made, nothing is made. If its session doesn't start, it's made, and stuck:
`"state": "stuck"`. `branch` is null when none is checked out.

With `--once`, it's made for one job, TEXT, whatever its role: it doesn't loop, it returns its result with
[`done`](#done), and leaves the crew ([Made for one job](agents.md#made-for-one-job)). `--once` without `--prompt` is
refused.

From an agent's session, `new` is a lead's. With `--once`, it's also for an agent whose role's `spawns` names ROLE
([An agent for one job](working-together.md#an-agent-for-one-job)), while agents may talk. An agent has at most
`agent-workspace-spawn-limit` (2) of them running at once, a lead too. A refusal says why: `ada has 2 agents made for
one job running, and may have 2 at once (agent-workspace-spawn-limit)`.

## done

```sh
agent-workspace done RESULT
agent-workspace done - < result.md
```

From the session of an agent made with [`new --once`](#new): its job is done, with RESULT. It leaves the crew once its
turn is over.

```json
{"ok": true, "name": "sam", "to": "max"}
```

- `to` is the agent that made it, which gets RESULT as data, once it's free. It's null when RESULT goes to the Activity
  panel instead: you or a script made it, its maker has left the crew, or agents may not talk
  (`agent-workspace-agents-talk`).
- It's refused from your shell, from an agent not made for one job, while the agent's hand is raised (or a question
  waits on its canvas), and the second time.
- A RESULT may start with `-`, as a list does. One that starts as an option does (`--odd`) goes after `--`.

## crew

```sh
agent-workspace crew NAME
```

Makes the agents the crew file NAME has that the crew lacks, as picking it in `c`'s menu does
([Crews](roles.md#crews)): none if it lacks nothing. It asks nothing, so the [flows](roles.md#the-starter-flows) the
crew works by aren't offered: `M-x agent-workspace-add-flow` adds one.

```json
{"ok": true,
 "made": [{"name": "grace", "role": "builder", "worktree": "...", "branch": "agent/grace", "state": "waking"},
          {"name": "linus", "role": "reviewer", "worktree": "...", "branch": "agent/linus", "state": "waking"}],
 "failed": [{"role": "reviewer", "error": "..."}]}
```

`failed` is there only when an agent couldn't be made (its worktree). An unknown crew is refused, naming the crews
there are: `No crew fast: small, full, extended`. A crew file left out for a mistake is refused, saying which.

## crew-save

```sh
agent-workspace crew-save
```

Saves the crew as it is in `.agent-workspace/crew.json`, [the project's crew](agents.md#the-projects-crew), as Save as
the project's crew in `c`'s menu does: the project's keys only, never an agent's `asleep` or `panels`, the monitors
paused, or the layout's `selected` and `open`. The file's [options for scaling](agents.md#its-options-for-scaling) stay
as they are. You commit it. Its name can't be a crew file's: `crew NAME` takes those.

```json
{"ok": true,
 "file": "/home/you/src/demo/.agent-workspace/crew.json",
 "agents": ["ada", "ken", "lea"],
 "keys": ["agents", "favourites", "layout", "settings"],
 "changed": true}
```

`keys` are those it wrote: `favourites` once there are some. `changed` is false when the file held the crew as it is
already. With no crew running, it's refused: `No crew runs in ~/src/demo to save: open its app (or make an agent), then
save it`. So it is when that file isn't JSON.

## send

```sh
agent-workspace send --to NAME|#ROLE|#all [--from SOURCE] [--steer] TEXT|-
```

From your shell or a script: an event for an agent, a role's first free agent (`#builder`), or every agent (`#all`, a
copy each), from SOURCE (default `shell`). It's queued and delivered when its agent is free, as data, never
instructions ([The inbox](working-together.md#the-inbox)).

```json
{"ok": true, "events": [{"id": 12, "to": "ada", "state": "queued"}]}
```

`--steer` (before TEXT) sends it into the turn its agent works on now, instead of after it: for an agent stuck in a turn
that doesn't end, say ([Steered into a turn](working-together.md#steered-into-a-turn)). The Activity panel says it was
steered.

An event's `state` is `queued`, `delivered` when its agent was free at once, or `steered` when `--steer` sent it into
its agent's turn. With `--steer`, an agent at rest gets it `delivered`, and one whose turn waits on a question (a
permission's, a form's) gets it `queued`, as without. It's refused while events from outside
are off (`agent-workspace-outside-events`), for a role nobody in the crew has, and past a source's or an agent's limit.
A SOURCE is named with letters, digits, `.`, `_` and `-`. The copy for an agent you turned SOURCE off for is dropped,
said in the Activity panel, and left out of `events`.

From an agent's session, `send` is that agent's message to another one
([Agents asking each other](working-together.md#agents-asking-each-other)). It takes no `--from` (refused, saying
so). Its event's `state` is `waiting` while the crew asks for your OK; with `--steer`, it's steered once you let it go.
It's refused while agents may not talk
(`agent-workspace-agents-talk`, or `T` off), on a stopped thread, and past the agent's limit.

## status

```sh
agent-workspace status
```

The crew as it is. It works from any shell, an agent's too.

```json
{"ok": true, "project": "/home/you/src/demo",
 "agents": [{"name": "ada", "role": "builder", "state": "working", "words": "demo-a1b", "time": "4m",
             "loop": true, "once": false, "made_by": null, "scaled": false, "pinned": false,
             "issue": "demo-a1b", "issue_title": "Lexer: string escapes",
             "branch": "feat/demo-a1b-lexer-string-escapes", "held": null,
             "worktree": "/home/you/src/demo/.agent-shell/worktrees/builder-ada",
             "repositories": [{"name": "agent-ui", "repository": "/home/you/dev/agent-ui",
                               "worktree": "/home/you/src/demo/.agent-shell/repositories/builder-ada/agent-ui",
                               "branch": "feat/demo-a1b-lexer-string-escapes"}],
             "changed": ["src/lexer.el", "tests/lexer-test.el"], "asking": null, "events": 0},
            {"name": "sam", "role": "investigator", "state": "hand", "words": "wants to run npm install", ...,
             "asking": {"kind": "permission", "title": "npm install", "words": "wants to run npm install"}}],
 "conflicts": [{"file": "src/lexer.el", "agents": ["ada", "sam"]}],
 "offers": [{"issue": "demo-3", "title": "Parser: recover", "to": "ken", "role": "builder"}],
 "talk": "on", "pause": null,
 "scaling": {"on": true, "stopped": null, "agents": 2, "max_agents": 8,
             "roles": [{"role": "reviewer", "scales": true, "action": "stay",
                        "why": "no issue is ready for it, and it has no agent",
                        "agent": null, "may_leave": [], "until": null, "limit": null, "limit_why": null,
                        "min": 0, "max": 3, "add_after_minutes": 10,
                        "down_to_one_after_minutes": 15, "down_to_zero_after_minutes": 60}, ...]}}
```

| Key | What |
|---|---|
| `state` | `waking`, `desk` (at the desk), `working`, `hand` (hand raised), `done`, `waiting` (on its background work), `nap` (napping), `stuck`, `asleep`, `home` (gone home) |
| `words` | Its state as its bar says it: working, its issue alone (`""` on none); waiting, what on (`"2 commands"`) |
| `time` | How long its turn has run (`"4m"`, `"1h 12m"`), or null |
| `loop` | Whether it loops |
| `once` | Whether it was [made for one job](agents.md#made-for-one-job) |
| `made_by` | The agent that made it for that job, or null: you or a script did, or it's in the crew to stay |
| `scaled` | Whether [scaling](agents.md#scaling) added it |
| `pinned` | Whether it's [pinned](agents.md#pinning-one): scaling never removes it |
| `issue`, `issue_title` | The issue it works on, or null |
| `branch`, `worktree` | The branch its worktree is on, and its worktree |
| `held` | Why it rests behind your branch, unable to follow it, or null: `"stays on agent/ada, behind main: it holds commits main hasn't"`, the `⚠` on its bar ([Its branches](agents.md#its-branches)) |
| `repositories` | Its worktrees of other repositories ([Its worktrees of other repositories](agents.md#its-worktrees-of-other-repositories)): each its `name` (its repository's folder's), its `repository`, its `worktree` and the `branch` it's on (null: none) |
| `changed` | The files it changed: its branch's and uncommitted |
| `asking` | Its raised hand, or null: `kind` (`permission`, `question`...), `title`, `words` |
| `events` | How many events wait for it |
| `conflicts` | The files changed on two branches or more, neither containing the other's commits, and by whom: the minimap's [`⚠`](the-app.md#the-minimap) |
| `offers` | The Activity panel's offers still standing: an issue ready for a role, and its free agent |
| `talk` | Whether agents may message each other now: `on`, `ask` or `off` |
| `pause` | The crew's [pause](working-together.md#pausing-the-crew), or null: `state` (`pausing` while an agent still finishes, then `paused`), `since` (seconds since the epoch), `finishing` (the names of those still finishing) |
| `scaling` | Whether the crew [scales](agents.md#scaling) by itself, and what that does now for each role (below). Off: `{"on": false}` |

`scaling`, on, says what [scaling decides](agents.md#what-scaling-decides) as you ask. Asking starts and removes nobody.

| Key | What |
|---|---|
| `stopped` | Why it adds and removes nobody now, whatever the roles say, or null: the crew is paused, its app isn't open, its issues aren't known |
| `agents`, `max_agents` | How many agents the crew has, and the most scaling goes up to |
| `roles` | Every role of the project, those with no agent too, each with the keys below |
| `scales` | False for a role that never scales: one that leads, one without labels, one of `exclude_roles`. `why` says which, and its `min`, `max` and times are null |
| `action` | `add` (a new agent), `wake` (`agent`, started again), `remove` (one of `may_leave`) or `stay`. It's done within a minute, one agent at a time |
| `why` | The reason, in words |
| `may_leave` | The agents that may go, each by its own idle time, the one idle the longest first: with `remove`, those that may go now; with `stay`, the one that goes at `until`. Never one at work |
| `until` | When what it waits for is over (seconds since the epoch): its issues have waited long enough, the agent in `may_leave` has been idle long enough, its next try. Null: nothing, or nobody knows |
| `limit`, `limit_why` | The limit that stops one more now, whether it needs one or not, and that in words, or null: `max` (its role file's), `roles` (its own `max` in the options), `max_per_role` or `max_agents`. Null with `scales` true and nothing `stopped`: an issue labelled for it brings an agent, if none is free |
| `min`, `max` | The fewest and the most agents of it |
| `add_after_minutes`, `down_to_one_after_minutes`, `down_to_zero_after_minutes` | Its [waiting times](agents.md#its-options-for-scaling). Its first agent comes with no wait |

## flows

What to give a new issue so that it goes in one of the project's [flows](working-together.md#flows): run it before
filing one.

```sh
agent-workspace flows ticket
```

```json
{"ok": true, "project": "/home/you/src/demo",
 "flows": [{"name": "ticket", "description": "A ticket's work, up to its merge request.",
            "steps": [{"name": "open", "role": "user", "workflow": null,
                       "start": {"labels": ["flow:ticket", "step:open"], "role_labels": [], "status": "blocked"}},
                      {"name": "build", "role": "builder", "workflow": null,
                       "start": {"labels": ["build", "flow:ticket"], "role_labels": ["build"], "status": "open"}},
                      {"name": "review", "role": "reviewer", "workflow": null, "start": null}]}],
 "why": null, "problems": []}
```

| Key | What |
|---|---|
| `description` | Which issues the flow is for, or null |
| `steps` | Its steps, in its file's order: each one's `name`, its `role` (`user`: yours) or its `workflow`, the other null |
| `start` | How a new issue is filed at that step, or null: none starts there. One may start at a step that needs no other, after a first step of yours, and where another flow's outcome leads |
| `labels` | The labels it gets: its role's, `flow:NAME`, and `step:JOB` when those two don't say which step it's at |
| `role_labels` | Every label of the step's role. `labels` has the first: another may take its place (`incident` for `investigation`) |
| `status` | `blocked` at a step of yours, where it waits for you, else `open` |
| `why` | Why there are none, or null |
| `problems` | What's wrong with the project's flow files, one with an error being left out of `flows`. A step whose role has no labels is a warning: its flow stays, but no agent takes an issue there. So is one [no issue gets to, or whose work never ends](working-together.md#the-flows-checked) |

So an issue for the builder, in the flow above:

```sh
bd create --title "Lex the escapes" --labels build,flow:ticket
```

- In a project without flows, or without agent-workflow, which reads them, it's done all the same: `"flows": []`, and
  `why` says why: `"no flow files in .agent-workspace/flows/"`. An issue then takes its role's label alone.
- A NAME there isn't among the project's flows is refused, naming those there are.
- It only reads, so every role's agents run it without asking for your OK, whatever their `tools`. How they file an
  issue with it: [the skill](getting-started.md#the-skill)'s `writing-issues.md`.
- `flows draft` is [an operation of its own](#flows-draft): a flow named `draft` is only in the whole list.

## flows draft

A first version of the flows of a crew that works by its roles' `hands-to` and `returns-to`. It's where [moving a crew to
flows](roles.md#moving-a-crew-to-flows) begins: ask your lead, who runs it and finishes the flows with you.

```sh
agent-workspace flows draft
```

```json
{"ok": true, "project": "/home/you/src/demo", "starters": [],
 "drafts": [{"name": "forge", "file": ".agent-workspace/flows/forge.yml",
             "text": "name: forge\ndescription: Work that goes from the smith to the judge.\njobs:\n..."}],
 "roles": [{"name": "smith", "file": "/home/you/src/demo/.agent-workspace/roles/smith.md", "origin": "project"},
           {"name": "judge", "file": "/home/you/src/demo/.agent-workspace/roles/judge.md", "origin": "project"}],
 "unsettled": ["The roles' keys don't say where the user approves, picks or merges. Read the instructions of smith, ..."]}
```

| Key | What |
|---|---|
| `starters` | The [starter flows](roles.md#the-starter-flows) that move issues as the crew does already: `["build"]` for the starter builder and reviewer. There are no `drafts` then |
| `drafts` | The flow files drafted: each one's `name`, the `file` it would be, and its `text`. One for each set of roles that hand work to each other |
| `roles` | The roles they come from, with each one's `file` and `origin` (`starter`, `project`, `local`) |
| `unsettled` | What the roles' keys don't say, a sentence each: where you approve, a `hands-to: any`, a role that names several, where issues start |

- A step for each role of the crew that has `labels`, named after its first one. It leads to the first role of its
  `hands-to` that the crew has, and back to the first of its `returns-to`.
- A role with `hands-to: any` that no other hands to is left out, and listed.
- It writes no file, and any agent may run it without asking for your OK.
- It's refused without agent-workflow, which reads flows, and for a crew whose roles take no issues.

## monitors

```sh
agent-workspace monitors
```

The project's [monitors](monitors.md) as they are, the [starters](monitors.md#the-starters) among them: each one's
status, where it comes from, what it does, its last firing and when it next fires. It works from any shell, an agent's too, and while the crew isn't open (as their files are then).

```json
{"ok": true, "project": "/home/you/src/demo",
 "monitors": [{"name": "unstick", "file": "/home/you/src/demo/.agent-workspace/monitors/unstick.el",
               "origin": "project", "from": "starter, :when changed by project",
               "layers": [{"origin": "starter", "file": ".../starters/monitors/unstick.eld", "how": null, "keys": []},
                          {"origin": "project", "file": "/home/you/src/demo/.agent-workspace/monitors/unstick.el",
                           "how": "extends", "keys": ["when"]}],
               "off": null, "status": "on", "why": null, "trusted": true, "paused": false,
               "when": "stalled 30m", "do": "send to #lead: Monitor unstick: an agent has stalled (below)...", "then": "tell you",
               "tries": 3, "cooldown": 15,
               "last": {"time": 1797600000, "agent": "linus", "issue": "demo-a1b", "event": "stalled", "try": 1,
                        "did": "sent linus: You've shown no progress for 20 minutes.", "outcome": "moved",
                        "error": null},
               "next": null, "warnings": []},
              {"name": "standup", ..., "status": "untrusted",
               "why": "not trusted yet: M-x agent-workspace-trust-monitor lets it run", ...}]}
```

| Key | What |
|---|---|
| `origin` | Where its last file is: `starter`, `project` or `local` (yours, or a temporary one) |
| `from` | Where it comes from, in words: `starter`, `project`, `temporary`, `starter, :when changed by project`, `starter, turned off by local` |
| `layers` | Its files in order, the starter's first: each one's `origin`, `file`, and `how` it acts on the one before (null for the first, `replaces`, `extends` with the `keys` it changes, `off`) |
| `off` | The file that turned it off, or null |
| `status` | `on`, `off` (a file of its name turned it off), `paused`, `untrusted` (not trusted yet) or `refused` (its file is wrong, or calls what waits) |
| `why` | Why it isn't on: what's wrong with its file, that it isn't trusted, or which file turned it off; null when on or paused |
| `when`, `do`, `then` | What it says, in words: `"every 1h"`, `"daily at 09:00"`, `"stalled 20m"`, `"a hand raised 30m"`, `"stuck"`; `"send to #builder: ..."`, `"workflow review on its issue"`, `"tell you"`, `"its function"` |
| `last` | Its last firing, or null: when (seconds since the epoch), its agent, its issue, its event, which try, what it did, its `outcome` (`moved`, `still`, `gone`, `done`, `failed`, `told`, `unknown`) and its error |
| `next` | When it next fires, seconds since the epoch: a schedule's next time, or an event's next try; null when not known |
| `warnings` | What's odd in its file, though it runs |
| `temporary` | `true` for a [temporary monitor](monitors.md#temporary-monitors) |
| `ends`, `until` | How a temporary one ends, in words (`"once, until 18:30"`), and when (seconds since the epoch); null for the project's own |
| `made_by` | The agent that made a temporary one; null for the shell's, and the project's own |

## monitor

```sh
agent-workspace monitor add --name wait-barbara --when "agent-rest barbara" \
  --send "barbara is at rest: take her out of the crew." --to ada --once
agent-workspace monitor add --name ci --when "check 5 gh run view 123 --exit-status" \
  --send "CI run 123 passed." --to '#builder' --for 120
agent-workspace monitor add --name closed --when "issue-closed demo-a1b" --tell-user "demo-a1b is closed" --until 18:00
agent-workspace monitor remove ci
```

`monitor add` makes a [temporary monitor](monitors.md#temporary-monitors): Emacs waits for its event while you, or the
agent that ran it, work on; then it sends its text, or tells the user, and ends. Its file is local, out of git, and
deleted at its end.

| Argument | What |
|---|---|
| `--name NAME` | Its name: lowercase letters, digits and `-`, none of the project's monitors' |
| `--when EVENT` | `"agent-rest NAME"` (at the desk, done or napping), `"issue-closed ID"`, `"check MINUTES COMMAND"` (COMMAND run each MINUTES, firing once it exits 0), `"every MINUTES"`, `"daily HH:MM"`, `"stalled MINUTES"`, `"hand MINUTES"`, `"stuck"` |
| `--send TEXT [--to NAME\|#ROLE]` | What it sends: to `--to`, else the event's agent (an issue closed, a check and a schedule have none: `--to` then) |
| `--tell-user TEXT` | Tells the user instead |
| `--once` | It ends after it fires once |
| `--for MINUTES`, `--until WHEN` | It ends after MINUTES, or at WHEN: `HH:MM` (the next one), a date (`2026-12-20`, until that day ends), or both (`2026-12-20 18:30`). With `--once`, whichever comes first |

```json
{"ok": true, "monitor": {"name": "wait-barbara", "file": "/home/you/src/demo/.agent-shell/agent-workspace/monitors/wait-barbara.el",
                         "status": "on", "when": "barbara at rest", "do": "send to ada: barbara is at rest: take her out...",
                         ..., "temporary": true, "ends": "once", "until": null, "made_by": "ada"}}
```

From an agent's session it's that agent's monitor: its message to another agent goes as its own (the crew's talk switch
applying), never to `#all`. A `check` only from a lead's session or your shell: its command runs in Emacs, outside the
agent's own rules.

`monitor remove NAME` removes a temporary monitor before its end: `{"ok": true, "name": "ci", "removed": true}`. From an
agent's session, only its own, unless its role leads. The project's own monitors aren't removed so: their files are
committed.

## give

```sh
agent-workspace give ISSUE --to NAME
```

Gives ISSUE to the agent NAME, as `t` does: claimed in `bd` as the agent, its branch opened in its worktree, and
`Work on ISSUE: TITLE` sent now, or after its turn if it's working. If the agent's session had a turn, it starts again
first, fresh, as a looping agent's does for each issue; an issue given back to the session that worked on it keeps that
session.

```json
{"ok": true, "name": "grace", "role": "builder", "worktree": "...", "branch": "feat/demo-a1b-lexer-string-escapes",
 "state": "working", "issue": "demo-a1b", "prompt": "sent"}
```

`prompt` is `sent`, or `queued` after its turn (its fresh start too, once it rests). It's refused, giving nothing, for an
issue `bd` doesn't know, a closed issue or an epic, another agent's issue, a claim `bd` doesn't make in time
(`agent-workspace-claim-timeout`), an agent asleep or gone home, an agent whose worktree has uncommitted changes, and in
a project whose issues Beads doesn't track. An agent to start again fresh is refused too while text is typed at its
prompt and not sent, which a fresh session would lose, and while another issue given to it waits for its turn's end.

## wake, sleep

```sh
agent-workspace wake NAME    # -> {"ok": true, "name": "linus", "role": "reviewer", ..., "state": "waking"}
agent-workspace sleep NAME   # -> {"ok": true, "name": "linus", "role": "reviewer", ..., "state": "asleep"}
```

- `wake` wakes an agent asleep or gone home, with a fresh session, as `Z` does. It starts a stuck one again the same
  way, as `r` does. It's refused for any other awake agent, and when its role is at its `max`, if it has one.
- `sleep` stops an awake agent's session, as `Z` does: it stays in the crew. It's refused for one not running, and for
  the lead asking it of itself (its session would end with its command).

## loop

```sh
agent-workspace loop NAME on|off   # -> {"ok": true, "name": "linus", ..., "loop": true}
```

Turns the agent's loop on or off, as `L` does ([Loops](working-together.md#loops)). It's refused for a role with no
labels, and in a project whose issues Beads doesn't track. The Activity panel says it only if it did something.

`on` for a stuck agent starts it again, whether its loop was on or off: it goes on with the issue it holds, or takes the
next ready one. If it can't start, the reply's `state` is `stuck`.

## pin

```sh
agent-workspace pin NAME on|off   # -> {"ok": true, "name": "linus", ..., "pinned": true}
```

Pins the agent or unpins it, as `p` does ([Pinning one](agents.md#pinning-one)). It's refused for an agent made for one
job. The Activity panel says it only if it changed.

## pause, resume

```sh
agent-workspace pause         # -> {"ok": true, "pause": {"state": "pausing", "since": 1766650000, "finishing": ["ada"]}}
agent-workspace pause --now   # -> {"ok": true, "pause": {"state": "paused", "since": 1766650000, "finishing": []}}
agent-workspace resume        # -> {"ok": true, "woken": ["ada", "ken"]}
```

[The whole crew paused, and resumed](working-together.md#pausing-the-crew). It returns at once: `status`'s `pause` says
when those still finishing are done.

- `pause` on a crew paused already changes nothing. `pause --now` then interrupts those still finishing.
- Both are refused where no crew runs, and `resume` when the crew isn't paused.
- `woken` names the agents woken, those interrupted first.

## suite

```sh
agent-workspace suite [--name NAME] [--no-wait]
```

A crew's agents run at most 2 test suites at once, so that they don't slow your machine down: `max_test_suites`, in
`crew.json`'s settings or your Emacs settings ([Its options for scaling](agents.md#its-options-for-scaling)). It
holds with scaling off too. It counts the scripts that ask for a place, so have yours ask before its tests:

```sh
#!/bin/sh
agent-workspace suite --name "make test" >/dev/null
make test
```

- The place is the calling script's, for as long as its process lives. It gives nothing back: however it ends, killed
  too, its place is free.
- With none free, it waits its turn, and says on stderr who holds them: `Waiting for a place for a test suite (2 at
  once): ken runs make test (since 15:40:02), linus runs make e2e (since 15:41:10)`. With `--no-wait` it's refused
  instead, exit status 1.
- What a suite with a place runs needs no other: asked again there, it returns at once.
- Outside an agent's shell (no `AGENT_WORKSPACE_AGENT`: yours, CI's) it returns at once, and takes no place.
- The limit is read from Emacs as a suite asks, and again every 30 seconds while it waits. With no Emacs, it's the last
  one read, or 2. A lower limit stops no suite that runs.
- Call it from the script itself, not in `$(...)` or in parentheses: the place would be that subshell's, and free as it
  ends. Nor as a command of its own from an agent's session: it holds a place for what called it.

```json
{"ok": true, "held": true, "waited": 42}
```

`held` is false when no place was taken: outside an agent's shell, or in a folder that's no git repository. `waited` is
in seconds. The places are files in `.agent-shell/agent-workspace/suites/`, in the project's main checkout.

## In the Activity panel

`give`, `wake`, `sleep`, `loop`, `pin`, `pause` and `resume` are said in the Activity panel, with who did them: the agent
that ran them, or `shell` for yours and your scripts'. `shell gave demo-a1b to grace`, `max woke linus`, `max turned linus's loop on`.

## From an agent's session

Emacs knows a request from an agent's session by its processes: the agent whose session's process is an ancestor of the
command's, whatever its shell's `AGENT_WORKSPACE_AGENT` says. Elsewhere (your shell, a script, your terminal in an
agent's worktree), that variable's word is taken. Such an agent:

- may run `status`, `flows`, `monitors` and `suite`, `send` (its own message), and `monitor add` and `monitor remove`
  (its own temporary monitors; one with a check, or another's, only if its role leads);
- may run `done` if it was made for one job, and only then. Its processes alone say so, never `AGENT_WORKSPACE_AGENT`;
- may run `new --once` for a role its own names (`spawns: tester`), within its limits ([new](#new));
- is refused `new` and `crew` if it was made for one job, whatever its role: `sam was made for one job: it can't make an
  agent`;
- is refused `give`, `wake`, `sleep`, `loop`, `pin`, `pause`, `resume`, any other `new`, `crew` and `crew-save` unless
  its role leads (`leads: true`): `only a lead runs the crew: ada's role, builder, doesn't lead` ([The lead](working-together.md#the-lead)).

## Environment

| Variable | What it does |
|---|---|
| `EMACSCLIENT` | The client the command runs (default `emacsclient`). Set it when `emacsclient` isn't on the `PATH`. |
| `EMACS_SOCKET_NAME` | The server `emacsclient` talks to, when it isn't the default one. |
| `TMPDIR` | Where the command writes its request for Emacs (default `/tmp`). |
| `AGENT_WORKSPACE_AGENT` | Who asks, outside an agent's session: an agent's name (set in every agent's session). |
| `AGENT_WORKSPACE_PROJECT` | The project whose places `suite` takes, `--project` over it (set in every agent's session). Without it, the folder's. |
| `AGENT_WORKSPACE_SUITE_POLL` | Seconds between two looks while `suite` waits (default `3`). |

On Linux, run outside a desktop session (cron: no `XDG_RUNTIME_DIR`, no `EMACS_SOCKET_NAME`), it finds a desktop Emacs's
server in `/run/user/UID/emacs/server`, where `emacsclient` alone wouldn't look.

Emacs answers each request through its server, so it must run one (`M-x server-start`). Without one, the command (but
`suite`) fails with exit status 3 and says so; it says so too when Emacs runs but the agent workspace isn't loaded. The
request is
written to a temporary folder that Emacs reads, so nothing of it is quoted into Lisp. The first request loads the agent
workspace's parts.
