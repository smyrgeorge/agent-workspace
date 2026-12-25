# Moving a crew to flows

For the lead, and only when the user asks. The crew works by its roles' `hands-to` and `returns-to`; after the move, its
issues follow [flows](flows.md), files of the project. You edit no file: you agree the flows with the user, then file
the ticket for the agent that writes them.

What stays as it is:

- **`hands-to` and `returns-to` stay in the role files.** An issue in no flow still moves by them, and undoing the move
  is reverting the ticket's commit.
- **An issue without a `flow:` label goes on as before**, one in progress too. In a project with flows it's only marked
  as in none.

## 1. Draft

```sh
agent-workspace flows draft
```

It only reads, writes no file, and asks for no permission. Its reply:

| Key | What |
|---|---|
| `starters` | The starter flows that move issues as this crew does already. Not empty: there's no draft, and the ticket adds those |
| `drafts` | Else, the flow files drafted: each one's `name`, `file` and `text` |
| `roles` | The roles they come from: each one's `name`, its `file`, and its `origin` (`starter`, `project`, `local`) |
| `unsettled` | What it couldn't settle: your questions for the steps below |

It refuses without agent-workflow, which reads flows: tell the user to install it first.

## 2. Read the role files

Read each file of `roles`, whole, and the project's own instructions (its `AGENTS.md`). The draft knows only the roles'
keys. Look for what's in the prose, and note its file and line:

| The role says | In the flow |
|---|---|
| It waits for the user: "ask before you merge", "the user picks" | A step of the user's (`role: user`) there, with an outcome for each answer. What the role does after it is a step of its own, `needs` the user's |
| Work goes back: "a red pipeline goes to the builder" | An outcome, `rerun JOB` |
| Work ends early: "nothing to fix: close it" | An outcome, `end` |
| It files another issue: "file the fix for the builders" | An outcome, `flow NAME JOB`. This issue closes, and the other starts at JOB |
| It does one thing or another | An outcome for each, `goto JOB` for one that skips steps |

So a reviewer whose file says "merge it only once the user approves" becomes three steps: `review`, `approve` and
`merge`, as in the example of [flows.md](flows.md).

- One outcome for each thing that can happen. "Close it, and file one for the writer if users see the change" is two:
  `shipped: end` and `document: flow docs`.
- An answer the role doesn't name (the user drops the change) is a question, not an outcome you add.
- Never leave out an approval you found. Not sure it's one: it's a question for the user.
- A flow for each kind of issue: issues that start at another role, or skip half the steps, are another flow.
- One of the [starter flows](../../../docs/roles.md#the-starter-flows) may be what you now have: `build-with-approval`,
  say. Then use it.

## 3. Compare it with what issues did

```sh
bd list --status closed --sort closed --limit 10 --json
bd history demo-a1b --events --json
```

Follow the labels, the status and the assignee of each issue: the roles it went through, where it went back, and how
long it waited for the user. A path the flow doesn't have is a question: is it a step that's missing, another kind of
issue, or a one-off?

## 4. Agree it with the user

Show each flow as a graph, on your canvas if you have one, else as a Mermaid block: its steps, whose each is, its
outcomes on the arrows, the user's steps standing out. Beside it, ask the open questions: those of `unsettled` you
couldn't answer, and yours. Each with what you'd do, and where you read it.

Correct it with them until they say it's right. Ask too which issues each flow is for: that's its `description`.

## 5. File the ticket

Once they agree, and not before. As [writing-issues.md](writing-issues.md) says, for the role that changes the project's
files (a builder, usually). Its agent knows nothing of your talk, so the ticket holds everything:

- **Goal:** the crew works by these flows, and why.
- **The flow files,** each whole, in a code block, with its path: `.agent-workspace/flows/NAME.yml`. A starter flow:
  copy its text into the ticket too, from the package's `starters/flows/`.
- **The rules to change:** those a flow now holds, and that would be wrong or done twice for an issue in one. Each by
  its role file and line, with its text now and its new text. The new text must hold for both kinds of issues, or one in
  progress would skip the rule:
  - an approval: "An issue in no flow: ask the user, and merge once they approve. An issue in a flow: its flow has the
    step where they approve; merge nothing before it."
  - an issue it files: "An issue in no flow: file the writer's yourself. An issue in a flow: take the outcome that leads
    to the writer's flow."

  Take a rule out whole only if every issue it's about is in a flow.
- **What stays:** `hands-to` and `returns-to`, every rule about how the work is done, and one that's true with a flow or
  without ("changes: give it back to its builder"). A starter's role file has nothing to change.
- **One commit** with all of it, so that reverting it undoes the move.
- **Acceptance criteria,** for its agent, on its branch: the flow files have the text of the ticket, only the lines it
  names changed in the role files, `hands-to` and `returns-to` are as they were, and it's one commit. The flows are read
  only once they're in the project's main checkout, so checking that they work is yours, after the merge.

Then tell the user its id, and end your turn.

## 6. After the merge

The user tells you, or a temporary monitor they agreed to does (`issue-closed ID`). Check that `agent-workspace flows`
lists the flows, with no `problems`. If it has some, tell the user what's wrong, and stop there. Else offer to put the
open issues in the flows:

1. List the open issues that are for a role and in no flow, each with the flow and the step you'd give it. The user
   picks which.
2. Leave those in progress alone, unless the user says otherwise: they finish the old way.
3. Label each one picked. Its role's label stays, and says its step. When its role has several steps in the flow, add
   the step's label too:

```sh
bd update demo-a1b --add-label flow:change
bd update demo-c3d --add-label flow:change --add-label step:review
```

A new issue gets its labels as [writing-issues.md](writing-issues.md) says.

## Going back

Revert the ticket's commit. The flow files go, the roles' rules come back, and the crew hands work on as before.

- `flow:` and `step:` labels left on issues do no harm: they're ignored in a project without flows.
- An issue waiting at a step of the user's that no agent has (`blocked`, with no role's label) reaches no one then. Give
  it its role's label and open it: `bd update demo-a1b --remove-label step:open --add-label build --status open`.
