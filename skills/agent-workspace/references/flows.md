# Writing a flow

How agents follow one: [Flows](../../../docs/working-together.md#flows). Its format, whole, is agent-workflow's, the
package that reads it: [its flows](https://github.com/smyrgeorge/agent-workflow/blob/main/docs/workflows.md#flows).
Without that package, a project has no flows.

Four ship with the package, in its `starters/flows/`: `build`, `build-with-approval`, `build-alone` and `investigate`.
One may do, or be a start: ask the user to add it (`M-x agent-workspace-add-flow`).

A file per kind of issue, `.agent-workspace/flows/NAME.yml`, committed:

```yaml
name: change
description: A change to the project, up to its merge.
jobs:
  build:
    role: builder
  review:
    needs: build
    role: reviewer
    outcomes:
      good: continue
      changes: rerun build
  approve:
    needs: review
    role: user
    outcomes:
      approved: continue
      changes: rerun build
      dropped: end
  merge:
    needs: approve
    role: reviewer
```

- `description` says which issues it's for: whoever files one picks the flow by it. Make each flow's tell it from the
  others.
- A job is a step. Its `needs` is the step before it, and it's one of `role: NAME` (any free agent of that role),
  `role: user` (it waits for the user) or `workflow: NAME` (a workflow the user runs).
- An issue is at one step at a time. Work done side by side is several issues.
- `outcomes` are the ways a step can end, each with where the issue goes. Without them, a step has one: `done`, which is
  `continue`.

| Outcome's value | Then |
|---|---|
| `continue` | On to the step that needs this one. None does: the issue closes |
| `rerun JOB` | Back to an earlier step, to the agent that did it. JOB itself: done again, by the agent that has the issue |
| `goto JOB` | On to a later step, those between skipped |
| `flow NAME`, `flow NAME JOB` | This issue closes, and another, linked to it, is at that flow's first step, or at JOB. A list: several issues |
| `end` | The issue closes |

A step may name its `parts`, in order, each by a regexp of the commands that are it. The user then sees which part an
agent is in:

```yaml
name: quick
description: A small change, built and merged by its builder.
jobs:
  build:
    role: builder
    parts:
      suite: '^make test'
      merge: '^git merge '
```

A crew that works by `hands-to` moves to flows as [moving-to-flows.md](moving-to-flows.md) says.

Before you write one:

1. Read the roles (`labels`, `hands-to`, `returns-to`, and what their instructions say of handing on), the flows there
   are, and how the last issues really moved (`bd history ID`). Agree the steps with the user.
2. Each `role` must be one of the project's, with labels: an issue reaches it by them. One without is a warning in
   `problems`: no agent takes an issue at that step.
   Two more warnings there: a step with `needs` that no other step's outcome leads to, and one whose every way goes
   round a loop, so its work never ends. Give the loop an outcome out of it.
3. Take no `approve`, `if` or `steps` from a workflow: nothing runs a flow, so they're errors.
4. Once it's saved, `agent-workspace flows NAME` gives its steps, and where an issue may start. A mistake is in
   `problems`, with its file and line. An error leaves the flow out: the agents of its issues then ask the user where
   each goes next, and merge, close and hand on nothing before.

An issue filed before keeps its way: it's in no flow until it gets the label. A role's `hands-to` and `returns-to` still
hold for those in none.
