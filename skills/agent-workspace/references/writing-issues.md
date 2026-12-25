# Writing issues

For every role that files an issue, or routes one filed already. An issue reaches an agent by its labels alone, and in a
project with flows it needs its flow's label too. What's below holds in any project. Your role's instructions, and the
project's own (its `AGENTS.md`), say what's particular to it, such as how titles are written: they win.

## 1. Ask for the flows

```sh
agent-workspace flows
```

Run it each time, before you file: the flows are the project's, and they change. (`agent-workspace` is the command at the
path your system prompt gives. It only reads, and asks for no permission.)

```json
{"ok": true, "project": "/home/you/src/demo",
 "flows": [{"name": "ticket", "description": "A ticket's work, up to its merge.",
            "steps": [{"name": "open", "role": "user", "workflow": null,
                       "start": {"labels": ["flow:ticket", "step:open"], "role_labels": [], "status": "blocked"}},
                      {"name": "build", "role": "builder", "workflow": null,
                       "start": {"labels": ["build", "flow:ticket"], "role_labels": ["build"], "status": "open"}},
                      {"name": "review", "role": "reviewer", "workflow": null, "start": null}]}],
 "why": null, "problems": []}
```

**`"flows": []`**: the project has none (`why` says why). Go to [Without flows](#without-flows).

`problems` not empty: a flow file has a mistake, and its flow may be missing from the list. Tell the user.

## 2. Pick the flow and the step

- **The flow:** the one whose `description` says it's for this kind of issue. Two could be, or none is: ask the user.
  Never make up a `flow:` label.
- **The step:** one whose `start` isn't null, and whose `role` does what the issue asks for first. Usually the
  first one of an agent's. A step of the user's (`role: user`) is for an issue they must act on before any agent does:
  choose it when they said so, or the project's instructions do.

## 3. File it with that step's labels and status

Take `labels` and `status` from the step's `start` as they are:

```sh
bd create --title "Lexer: read string escapes" --type feature --priority 2 \
  --description "..." --acceptance "..." --labels build,flow:ticket
```

- `status` is `open`: nothing to add, it's the default. It's `blocked`: add `--status blocked`.
- **`role_labels` has several:** the role takes several kinds of issues, and `labels` has only the first. Put the one
  that fits this issue in its place: with `["investigation", "incident"]`, an outage gets `incident,flow:alert`.
- Leave the assignee empty: a free agent of the role takes it.
- Labels of the project's own (an area, a component) go beside these. Never the label of a second role: two roles would
  take the issue.

Filing it hands it on: a looping agent may take it within seconds. So file it complete, and only once the user agreed,
unless your role's instructions say otherwise. Something urgent too: ask, and say it's urgent.

`--type` is `bug`, `feature`, `task`, `chore` or `epic`. `--priority` goes from 0, critical, taken first, to 4, backlog.

## Without flows

The role's label alone, and no `flow:` nor `step:` label:

```sh
bd create --title "Lexer: read string escapes" --type feature --priority 2 \
  --description "..." --acceptance "..." --labels build
```

Your system prompt lists the project's roles and the labels of each. A role with no labels takes no issues.

## What it says

The agent that takes it starts in a fresh session and knows only what the issue says.

- **Title:** the area, then the change or the problem.
- **Description:** the problem or the goal first, then what happens now and where in the code, then what should happen.
  For a bug: how to reproduce it.
- **Design** (`--design`): the decisions already made, and why.
- **Acceptance criteria** (`--acceptance`): what the agent can check, one per line.
- One piece of work each: what one agent builds, and one branch holds. Larger: several issues, linked.

Look for one filed already first: `bd search "string escapes"`.

## Linking issues

| The two | Command |
|---|---|
| B needs A done first | `bd create --deps A ...` for B, or `bd dep add B A` once both are filed: B isn't ready until A is closed |
| B is a part of the epic A | `bd create --parent A --no-inherit-labels ...` for B |
| B was found while working on A | `bd create --deps discovered-from:A ...` for B |
| They're about the same thing | `bd dep add B A --type related` |

- **A child takes its parent's labels** without `--no-inherit-labels`: the epic's role would take it too. Give each child
  its own labels, its flow's with them: each is an issue of its own, in a flow of its own.
- An epic holds its children together: it gets no role's label and no flow, so no agent takes it whole. One you were
  given to split loses the label that brought it to you once its children are filed.
- File the issues that others need first, then those that need them with `--deps`: filed without it, one can be taken
  before you add the link.

## Routing one filed already

A triager's issue, or one marked as in no flow, gets the labels it would have had:

```sh
bd update demo-a1b --remove-label triage --add-label build --add-label flow:ticket --status open --assignee ""
```

`--status` is the step's. Its old role's labels all go. Without flows: the same, without the `flow:` label. An issue
already in a flow follows its flow: the message that gave it to you says how.

## Check it

`bd show ID --json`: its labels are the step's (with the one of `role_labels` you chose, and the project's own) and
no other, its status is the step's, and its links are there.
