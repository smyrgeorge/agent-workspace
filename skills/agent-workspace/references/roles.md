# Writing a role or a crew file

Everything on them, every key and what the check refuses: [Roles and crews](../../../docs/roles.md).

## A role

A Markdown file named after the role: `.agent-workspace/roles/tester.md` for the project's, committed;
`.agent-shell/agent-workspace/roles/tester.md` for the user's own. Its front matter is what its agents may do. The text
after it is their instructions, added to their system prompt.

```markdown
---
description: writes and runs tests
tools: Read, Grep, Glob, Edit(tests/**), Write(tests/**), Bash(git add:*), Bash(git commit:*), Bash(bd:*)
deny: Bash(git push:*)
labels: test
hands-to: reviewer
returns-to: builder
max: 2
icon: md-flask ⚗
colour: yellow
---
You're a tester: you write and run the tests of the issue you're given, in your worktree, on its branch.

- Read the issue (bd show ID --json).
- Add the tests its acceptance criteria need, and run the suite.
- Commit on your branch. Never push.
- Then hand it on, as you're told, and tell the user what you did: your turn ends there.
```

| Key | What |
|---|---|
| `description` | What it does, in a few words. Required: every agent is told it |
| `tools`, `deny` | Allowed without asking, and never allowed: `Tool` or `Tool(pattern)`, in Claude Code's syntax. Anything else asks the user |
| `labels` | The issues for it: any free worker takes them, in this role. None: only fixed agents have the role, given work by the user |
| `hands-to`, `returns-to` | Roles in order: where finished work goes, and where work goes back (to any free worker, in that role). `hands-to: any`: the agent chooses, a role, a flow's step or a duplicate. An issue in a flow follows its flow instead |
| `max` | How many of it at once, the workers in that role counted: its next issue waits. Left out: no limit. Set it only when the user wants one |
| `model`, `mode`, `effort`, `kind` | Its model, its permission mode, its reasoning effort (a level its model offers: `low`), which agent runs it. Left out: the user's defaults |
| `talks-to`, `spawns` | The roles it may message without the user's OK, and those it may make an agent of for one job |
| `leads` | `true`: its agents run the crew, on the user's word. A crew needs only one lead |
| `repositories` | Other repositories it changes, each `LABEL: PATH`. An agent adds one to its issue with `agent-workspace repository NAME`, NAME the folder's |
| `runs-on` | The label of the machine its agents run on (`runs-on: heavy`), one label. Needs an extension that runs agents there: without it, they're stuck. Only when the user asks for it |
| `icon`, `colour` | How its agents look |

A **worker** is an agent with no role of its own, and only workers take the ready issues by themselves: given an issue
of any role that has `labels` and doesn't lead, it takes that role, in a fresh session with that file's instructions,
tools, model, effort and kind. Once the issue leaves it, it has no role (`"role": null` in `status`). So write a role's
instructions for an agent that has done nothing before.

Before you write one:

1. Start from a file there is: the project's, or a starter (`starters/roles/` of the package). A project's role replaces
   the starter of the same name **whole**: copy the starter, then change it. A project may have
   [no starters](../../../docs/roles.md#without-the-starters) (`"starters": {"enabled": false}` in its `crew.json`'s
   settings): a copied starter then warns about each role that it names and the project does not have. Take those names
   out of the copy, or copy those roles too.
2. Give each label to one role only: two roles with the same label take each other's issues.
3. Say what's particular to it. Its issue is claimed for it: never tell it to claim, close, label or assign one with
   `bd`. Those commands are denied every role but a lead's, whatever its `tools` say. Its agents are already told who
   they are, their worktree and branch, to hold one issue at a time, the project's roles, and how to hand on (from
   `hands-to` and `returns-to`, each outcome with its `agent-workspace finish` command): don't repeat it, and name no label to change. Where a rule needs one, say the outcome: "changes needed: the outcome changes".
   A reviewer that merges: say it merges only when the issue is in no flow, or its flow has no merge step
   (`uses: merge`) nor a step of the user's after its review. The starter reviewer says so.
4. If it files issues, point it to the agent-workspace skill's writing-issues.md, and add only what's particular to the
   project (how titles are written, which reviews an issue needs). Don't list the project's flows.
5. Never put a `*` before a git subcommand (`Bash(git -C * push)` in `tools`): git's own options run anything. Name the
   exact path, with a placeholder: `{main}`, `{main-branch}`, `{name}`, `{project}`, `{command}`, `{agent-workflow}` or
   `{worktree:NAME}`.
6. Ask the user to run `M-x agent-workspace-check-roles`: it lists each problem with its file and line.

Its rules reach an agent as its session starts, so a running one keeps the old ones until it starts again.

## A crew file

`.agent-workspace/crews/NAME.md`: the roles a crew should have, each with how many.

```markdown
---
description: write, build, review and merge
agents: scribe, builder 2, reviewer
flows: build
---
```

`flows`, optional, names the flows the crew works by, the project's or the package's starters. When the user picks the
crew in the app, those the project lacks are offered.

`agent-workspace crew NAME` makes the agents that the crew lacks. It removes none, and offers no flow.
