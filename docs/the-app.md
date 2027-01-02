# The app

A crew runs from one app: the project's issues on the left, with the minimap under them, and the stage where the agents
work beside them, the crew's chat and all it does in its [Activity panel](#the-activity-panel).

![The crew's app: the issues and the minimap on the left; the stage beside them, ada's pane open, the other agents folded to bars, then the pulse's, the monitors' and the Activity panel's bars](images/app.png)

## Opening it

| Command or key | What it does |
|---|---|
| `M-x agent-workspace-open` | Open the crew of the project you're in. Outside a project, it asks which |
| `M-x agent-workspace-open-here`, or `C-u M-x agent-workspace-open` | The same, in the window you're in |
| `c` | A new agent, or a whole [crew](roles.md#crews) |
| `q` | Leave the app; the crew goes on |
| `Q` | Close the crew at once |

- With persp-mode on, the app opens in a workspace of its own, `crew · demo`. When another open crew's project has
  the same folder name, the workspace's name adds the parent folder's: `crew · b/web`. Without persp-mode, it takes
  the selected frame, and leaving gives you back the windows you had.
- `agent-workspace-open-here` keeps the workspace you're in, and lays the app out in its frame.
- The first time, the stage is empty and says so: `c` makes an agent, or a whole crew. A crew saved in the project
  starts again ([The saved crew](agents.md#the-saved-crew)).
- A project that isn't a git repository, or has no commit yet, can't have a crew: every agent needs a worktree,
  branched from a commit. Opening it says why (`agent-workspace-no-crew-function` can offer what would fix it).
- A project's crew runs in one Emacs at a time. Opening it in another Emacs is refused, saying which Emacs runs it.
- In a small frame (a terminal's 80x24), the issue list narrows. An agent's pane still opens, and the Activity panel
  opens full size where the stage has no room for it.
- When you leave with `q`, the crew goes on. Its lanes show [under treemacs](#the-crew-under-treemacs) while treemacs
  shows the project, and the mode line shows what needs you. A click there brings you back.
- `q` goes back to the workspace you came from, however you entered the crew's (Doom's workspace keys too). If that
  one is gone, it goes to the one you used before it, or to another. It makes a new workspace (Doom's main one, else
  `main`) only when there's no other, with one window.
- A file opened from the app (from an agent's reply, a branch's changes) goes where you came from: the app is left,
  and the crew goes on. A file shown only for a moment (a preview, anything that puts your windows back after it)
  leaves the app as it was.
- `Q`, or killing the crew's workspace, closes the crew at once, without asking. Every agent exits, and the app's
  windows, buffers and workspace go. Its worktrees stay, and so does the saved crew.
- If `Q` can't kill the crew's workspace, it says so, with the workspace's name and the error, and kills it again as
  Doom's `SPC TAB d` does: with `+workspace-kill` when it's there, else with `persp-kill` once more. If that fails too,
  it says so, and doesn't say the crew is closed.

## The issues

The issues are on the left, grouped by where they stand. Moving the cursor there, with a key, a search or a
click, never selects an agent: the highlight follows it, and the stage stays as it was. `RET` on an issue
[reads it below the list](#an-issue-below-the-list-or-in-the-stages-place). The [minimap](#the-minimap) is under them.

<p align="center">
  <img src="images/issues.png" width="300" alt="The issues: in progress by role with their agents, ready by role and epic, blocked, done today, each section with its count; below the list, an issue read: who holds it, the roles it went through, its acceptance criteria and its story">
</p>

- **Waiting for you:** what only you can move forward, at the top, and not there with none. The issues at a
  [step of yours](working-together.md#flows) that no agent holds, and those labelled `human`, bd's label for work that
  needs a person. Grouped by their state: the step they're at, whichever their flow, or `to do` for a `human` one at no
  step of yours. Each group's heading has its name, on a badge, and how many issues it has. The steps with the fewest
  left to the end of their flow come first (`approve` before `approve-fix`), those with as many left by name, and
  `to do` last. The order doesn't depend on the issues, so a group keeps its place.
  - The steps' badges are yellow, orange, violet and green, in the steps' order, then yellow again. `to do` is teal. A
    step keeps its colour whether the others have issues or not. With 256 colours or fewer, a badge is its name in its
    colour, no tint behind it. The colours are [faces](customization.md#the-app).
  - In each group, by epic, under the same headings as in the lists below, the most urgent first. In an epic, that's by
    priority, then the one that came to wait for you last. The epics go by their first issue, and so does `no epic`,
    which isn't always last here. A group whose issues have no open epic has no epics' headings.
  - Each issue has `P0` or `P1` and how long it has waited on its right: `P0 2h`. That's since it came to the step, or
    got the label (since it was created, if its history doesn't say). Until its history is read, it's `…`, and the
    issue comes after the others of its priority.
  - `x` moves one at a step [on](#moving-an-issue-on-from-a-step-of-yours). One that another open issue blocks is under
    Blocked until that one is closed. One an agent holds, asking you, is under In progress.
- **In progress, Ready and Blocked:** the three work the same way. Each shows its heading and count, `(0)` and nothing
  under it with no issues.
  - Grouped by the role they're for (a role whose labels they have), whoever has them, in the roles' order. Each role's
    heading has its icon and how many of its issues are there.
  - After the roles, `automatic` (a console icon, `>` in a terminal): the issues at a step the coordinator does itself,
    [a merge](working-together.md#a-merge) or [a command](working-together.md#a-command), claimed or not. They need no
    agent. Last, `no role`: those of none.
  - In each group, by epic. Each epic's heading says how many of its issues are there, and its issues are under it. A
    subtask goes under its nearest epic, and issues of no epic come last, under `no epic`. A group whose issues have no
    open epic has no epics' headings. Then by priority.
  - On an issue's left, the avatar of the crew's agent on it, or the coordinator's (`▌☻` in a terminal) while it does
    the issue's step. The agent's state is in the [minimap](#the-minimap).
  - On its right, `P0` or `P1`, the open issues that block it (a click on an id reads that one), and the name of
    somebody not in the crew it's assigned to. While one command runs [for several
    issues](working-together.md#once-for-several-issues), each says which others: `with 3 4`. With nothing on its right,
    a title runs to the list's edge, a blank kept there.
  - bd's `blocked` status puts an issue under Blocked too, except at a step of yours, where every issue has it: only
    another open issue blocks one there.
- **Deferred:** put off with bd's `deferred` status, by priority. Folded when the app opens, and not there with none.
  No agent is given one: opened again (`bd undefer ID`), it's under Ready.
- **Done today:** who closed each, and when. Folded when the app opens: its heading alone, with its count
  (`▸ DONE TODAY (10)`).
- A section's `▾` or `▸` is at the list's edge, and its name in line with the icons and badges under it.
- Under a section's heading, there are two indentations, the same in every section: 2 columns for the headings of its
  groups and epics and for the issues under no such epic's heading, 4 for an epic's issues and those under `no epic`. An
  issue's row starts there with the first it has: an avatar, or its type.
- bd's pinned and hooked issues aren't shown.
- `TAB` on a section's heading folds the section to its heading and count (`▸`), or opens it again (`▾`). `RET` on
  a heading, or a click on its `▾` or `▸`, does the same, and `TAB` on an issue folds its section. `j` and `k` stop on
  a folded section's heading, as on an issue. The list keeps what you folded while the app is open, each time it reads
  the issues again. The app opened again folds the sections in `agent-workspace-issues-folded` (DEFERRED and DONE
  TODAY), the others open.
- Each issue's type comes before its id: its icon in its colour (`agent-workspace-issue-types`). In a terminal, it's
  the type's first letter.
- Ids are shown without the project's issue prefix, which every id of it starts with (bd's issue prefix and its `-`):
  `pbk.196` for `doom-pbk.196`, in every section, an epic's heading and what blocks an issue. Hovering over one shows it
  in full, and that a click reads it. An id that doesn't start with it is shown in full. What you do with an issue
  (`RET`, `t`, `c`) uses its full id, as do the Activity panel, the status and what agents are told.
  `agent-workspace-issues-short-ids` nil shows every id in full. The prefix is asked of bd when the app opens, and
  again on `gr`.
- In a project with [flows](working-together.md#flows), an open issue for a role that's in none of them, with no `flow:`
  label or one that [can't be followed](working-together.md#a-flow-that-cant-be-followed), has the flow's
  icon (`⇶` in a terminal) in the warning colour on its right. Hovering over it says why, and so does
  [the reader](#an-issue-below-the-list-or-in-the-stages-place). It's only shown: the issue goes from role to role as
  [without a flow](working-together.md#work-handed-on-through-issues), except one whose flow can't be followed, where
  its agent asks you first. Epics aren't marked.
- A long title wraps at its words onto the rows under it, 5 at most (`agent-workspace-issues-title-rows`), then is
  cut with `…`.
- Under Waiting for you, In progress and Ready, an issue's labels come after its title, on more rows under it when they
  need them: `Fix the lexer  parser  ci`. Those that say where the issue is aren't shown: `flow:` and `step:` labels,
  `human`, and the labels of the project's roles. Each label has a muted colour of its own, worked out from its name, so
  it's the same everywhere; two labels may share one. `agent-workspace-issues-label-colours` gives a label the colour
  you want, and `agent-workspace-issues-labels` nil shows no labels. In a terminal with 256 colours they aren't muted,
  and with fewer they're all grey.
- A title that starts with its epic's lead (the epic's title up to its first `: `, 30 characters at most) is shown
  without it, in every section: under the epic `Agent workspace: enhancements`, `Agent workspace: its issue list`
  reads `its issue list`. With no epic of it open, its parent's title gives the lead (open, or closed today). A title
  that would be empty without it stays whole.

The list takes 40% of the frame's width (`agent-workspace-issues-share`), 50 columns at least
(`agent-workspace-issues-width`): 74 in a frame 186 columns wide, 50 in one under about 125. The minimap under it is as
wide. In a frame under 110 columns it takes less, so that the stage keeps 60 for an agent's pane: 40 in a frame of 100.
Resizing the frame lays the app out again.

They're read with `bd`, in the background: when the app opens, on `gr`, after an agent's `bd` command, at the end of
each turn, and when the project's `.beads` changes, whoever changed it (you in a shell, an agent of another session).
A burst of changes reads them once, a second after the last. After `gr`, the echo area says when they're in, changed or
not: `Issues refreshed: 1 in progress, 2 ready, 3 blocked, 3 deferred` (`2 waiting for you` first, if any do), or why
they aren't. A project whose
issues Beads doesn't track says so there.

### An issue, below the list or in the stage's place

`RET` on an issue, or a click on its id, reads it below the issue list, between it and the minimap, the stage as it
was: 40% of the left column (`agent-workspace-issue-view-share`), the list keeping 10 rows at least. A longer issue
scrolls. `q` closes it, the list getting its rows back and the cursor going back to where it was. Killing its buffer
(`C-x k`, `kill-buffer`) closes it as `q` does, in either place. An id is the only part of an issue's rows a click
opens, highlighted under the mouse: a click elsewhere moves the cursor there.

`o` moves it to the stage's place, as `b` shows the branches: the issue list and the minimap stay where they
were, and the agents go on working. `o` there moves it back below the list, and `q` gives the stage back. The issues
you open after it are read where you moved it, while the app is open. `agent-workspace-issue-view-place` says where
the first one is read: `below` the list (the default) or `stage`. A frame too low for it below the list reads it in
the stage's place.

It's the same reader in both places, with the same keys: what follows holds for both.

- While it's shown, in either place, moving in the list (`j`, `k`) shows the issue the cursor is on, as a mail reader
  does. The cursor stays in the list, and the issue is read with `bd` once it rests there.
- On an epic's heading, `RET` reads the epic. On a section's heading, it folds or opens the section, as before.
- Its text is as wide as its window allows, at a reading width of 80 columns at most, and its Markdown is drawn as
  Agent UI draws it: headings, lists, task lists, code blocks in their language.
- It's read-only. It works in a terminal too, each icon with its glyph.

**At its top.** The header line has the issue's number alone (`gdm0`), in view as the text scrolls, with a `⟳` after it
while the issue is fetched. The text starts with:

- Its title, whole, in bold, wrapped to the window.
- Its badges: its status (`◐ in progress`; at a step of yours, `◆ waits for you, at approve`, unless an agent has it or
  another open issue blocks it), its type and its priority (`P1 high`).
- Its labels as chips: the one that says which role it's for in that role's colour, named
  (`[agent-workspace · for the maintainers]`), the others dimmed.
- Who holds it: an agent of the crew with its avatar, name and role, what it's doing now (working, where in its turn:
  `look.el:214`, a link; its hand raised, with its buttons; done) and for how long. Anyone else, their name and since
  when. A closed issue, who closed it and when.
- The roles it went through, from `bd history`'s record of its labels: `investigator ✓ ─▶ maintainer ● ─▶ tester ○
  ─▶ closed ○`. The role it's for now is `●`, then where that role hands its work on next (the crew's first of its
  `hands-to`), then closed. An issue in a [flow](working-together.md#flows) has its Flow section instead. In
  a project with flows, one in none keeps this line, with why under it: `in no flow: no flow: label`, or the flow or
  the step its labels name that there isn't, or the error in its flow's file.
- Its epic and the epic's progress: `epic pbk  Agent workspace: enhancements  ▰▰▰▱▱▱ 12 of 30`.

**Its sections,** each with its heading, folding to it with `TAB` (`RET` on a heading too). The reader keeps what you
folded for the issues after it, while the app is open.

- **Flow,** for an issue in a [flow](working-together.md#flows): its steps as a checklist, beside a graph of them (under
  it where it's narrow, as below the list), drawn by Agent workflow as it draws a run's jobs.
  - A step done says how long it took, who did it, when they took it and what it cost, when
    [the crew's log](#the-crews-log) still has it. The step it's at says since when. Those to come are dimmed.
  - Each round is a step of its own: `build`, then `build r2`. A step that sent the work back is `↩` in the graph, with
    the reason on its arrow: the note its agent added to the issue in the same command, or the outcome's name without
    one. The checklist has the note's whole first paragraph.
  - A step whose flow names [its parts](working-together.md#whats-inside-a-step) has them under it, in the checklist:
    its own name until the first, then each time one ran, for how long, and whether it failed (`suite`, `suite r2`),
    then those to come. Folded, its line names the one it's in: `● build · ken · suite`.
  - A step that waits for you is `◆`, in the warning colour, with the agent that asks.
  - `a guess` means no `step:` label says which of its role's steps it's at. `off its path` says why the flow doesn't
    allow where it went.
  - Folded, its line says where the issue is: `◆ approve · waits for you`.
- **Chain,** for an issue whose work came from another issue, or went on as others, by its flow's outcomes: all of that
  work as a tree, from the issue it began with, over any number of flows. It's the same tree from each of its issues,
  the one you read marked `◂`. Its heading counts those done.

  ```text
  ▾ Chain · 2 of 3 done
     ✓ ui3c  investigate: done, at investigate  The list loses its place
     ├─ ✓ a1b  build: done, at review  Keep the cursor's line
     └─ ◐ c2d ◂  build: ● review · ada  Keep the window's start
  ```

  - Each issue has its status, its id (`RET` reads it, a closed one too), its flow, where it is in it, or that it's done
    and at which step, and its title.
  - An issue is under the one that led to it when both are true: an outcome of that one's flow leads to where it is in
    its own, and it's linked to that one as `related` (`bd dep add FIX INVESTIGATION --type related`, what an agent is
    told to do for such an outcome) or `discovered-from`.
  - Linked any other way, it isn't in the tree: `blocks` (it only waits for the other), `relates-to` (it doesn't say
    which led to which), a parent, or `related` the other way round. A fix that's missing: look at its link first.
  - An issue that several led to is under each, `shown above` after the first.
  - It's read in the background, only while it's shown: folded, nothing is read for it. An issue linked to none it could
    be tied to has no such section.
- **Description**, **Design**, **Acceptance** and **Notes**, those it has. The acceptance criteria are boxes, counted:
  `Acceptance · 2 of 3`. A list item without a box gets one, and `- [x]` is ticked.
- **Children,** on an epic or any issue with some: each with its status, those open first, then the last ten closed.
- **Story:** one timeline, with times and names. `bd`'s events (filed, labelled, claimed, given back, closed...), its
  notes split at each `NAME, DATE:` paragraph (each at the time it was added), and its comments, in full. A closed
  issue's close reason comes first. When it spans days, each day has a heading.
- **Branch,** folded to a line: its branch (`fix/ID-...`), its commits your branch hasn't, whether it merges cleanly.
  Opened, its commits. `d` shows its changes.
- **Links,** folded to a line: its parent, what blocks it and what it blocks, the issues related to it, each with its
  status. `RET` on one reads it.

**Links in its text.** An issue's id reads it here (`l` comes back, `r` goes forward again, as in help). A commit opens
in Magit, `path:line` opens the file at that line, and a URL opens in the browser. A click does the same.

**From it.** `n` and `p` read the next and the previous issue in the list's order, the list's cursor moving with them.
`c` comments on it (`bd comment`, as you). `t` gives it to an agent, as `t` in the list does. `#` asks the crew's lead
about it: the Activity panel's compose line, `#LEAD ID:` written in it. `e` edits it with
`agent-workspace-issue-edit-function`, a function you set (your tracker's view of it); without one, `e` says so. `gr`
reads it again.

It's read with `bd`, in the background, as it's shown (`bd show`, its history, the issues depending on it, its epic's
count), each part drawn as it comes, and again whenever the list is read again. An issue read before shows at once,
then is read anew.

## The stage

The stage is beside the issues. Every agent has a pane there: your [favourites](#favourites) first, then
the others in role order. The selected agent's pane is open, and the others are folded to a bar. After them comes
[the crew's pulse](#the-pulse), a bar of its own, then, while the project has any, [its flows](#the-flow) and
[the monitors](#the-monitors). The flows' bar is there while [scaling](#scaling-in-the-flows-pane) is on too. A pane
that [an extension adds](lisp.md#an-extensions-pane) has its bar after these.

<p align="center">
  <img src="images/stage.png" width="480" alt="The stage: ada's session at work on her issue, her plan on her canvas below it, ken's bar, sam's bar with its hand raised and its buttons, then the pulse's, the monitors' and the Activity panel's bars">
</p>

- An open pane shows the agent's session. Below it is its
  [Agent UI](https://github.com/smyrgeorge/agent-ui/blob/main/docs/canvas.md#in-the-sessions-pane), as in any
  session's pane: its canvas, its other canvases (`ask`, where it asks you things) and its
  [panels](agents.md#its-panels). They're laid out to use the room, each with a bar naming it, and no mode line under
  them, as the session has none. Shown elsewhere, they keep theirs.
- `v` goes into them, and again to the next one. `V` lets Agent UI take the whole pane, the session keeping its last
  lines; `V` again goes back.
- A question in Agent UI doesn't take your cursor: the agent raises its hand instead.
- `q` in a view closes it. A view also goes when the agent clears it, or once you've answered the question on `ask`.
  With no view left, the session takes the whole pane again.
- A folded agent's bar shows its avatar, name, role, state and how long it's been working, a star before a
  favourite's name. While it works, its state
  is its role's icon, then its issue: `⚙ demo-1` (the icon alone on no issue). While it
  [waits on its background work](agents.md#waiting-on-its-background-work), what on: `⧖ 2 commands`. It shows `↻`
  while it loops, `➀` if it was [made for one job](agents.md#made-for-one-job) (hover it for who made it and the job's
  first line), `⚲` if it's [pinned](agents.md#pinning-one), `⏸ held` if you
  [hold it](agents.md#holding-one), `✉2` while two events wait for it, and `◫2` when it has two panels open.
- A `⚠` after its name means it rests on `agent/ada` behind your branch, which it can't follow: it holds commits your
  branch hasn't, or uncommitted changes ([Its branches](agents.md#its-branches)). Hover it for why: `stays on
  agent/ada, behind main: it holds commits main hasn't`. It goes once the agent is free to follow again.
- A bar and an open pane's header line show, first on their right, how full the agent's context is: `20%`. It's green,
  yellow from 60% and red from 85%, as agent-shell colours it. Hover it for the tokens and cost. It's updated as the
  agent reports its usage, and shows nothing until it has. Then come its permission mode, its model and its branch.
- A raised hand tints the line in the warning colour, its options as buttons ([Raised hands](#raised-hands)).
- In a window under 90 columns, a line keeps only the name, the state, the buttons, the context and the panels.
- The stage arranges itself: drag a border, or resize the frame, and it's tiled again. A window opening in its frame
  (a popup at the bottom, help) leaves each bar one row, the open pane giving up the room.

### Favourites

The agents you talk to most come first, and a key goes through them. `*` on an agent's bar marks it a favourite, and
again unmarks it: anywhere in the app, the agent you're on, and in its session after your prefix.

```text
▸ ▌A ★ ada · lead · ○ at the desk
▸ ▌K ★ ken · builder · ⚙ demo-4 · 3m
▸ ▌L   lin · builder · ○ at the desk
```

- Favourites come first on the stage, in the order you marked them, then the others in role order. The minimap,
  `j` / `k` and `M-]` / `M-[` follow the stage.
- A favourite's bar and header line have a star before its name (`★` in a terminal). The other agents' names, and the
  pulse's, keep the same column. A crew with no favourite has no blank there.
- `M-*`, anywhere in the app and in an agent's session (insert state too), goes to the next favourite, the cursor in its
  session; again, the one after, and after the last, the first. From an agent that isn't one, the first. It works in a
  terminal too.
- Until you mark or unmark one, [the project's crew](agents.md#the-projects-crew)'s favourites are, else the crew's
  lead (an agent whose role [leads](roles.md)). Unmark it, and it stays unmarked.
- [`crew.json`](agents.md#the-saved-crew) keeps them, once you've marked or unmarked one, across a restart of the crew
  and of Emacs. An agent you forget drops out; one you rename stays.

## The pulse

The pulse is the crew's metrics, for a crew too big for its bars and the minimap to tell how it does as a whole, and
where its work waits. It's a bar on the stage after every agent's, and it opens like an agent's pane.

```text
▸ ▌∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3 · $41.20         ⚠ reviewers: 5 waiting, oldest 2h, clears in ~1h 40m
▸ ▌∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3   ⧗ linus: stalled 22m, tests/run.sh all  ⚠ reviewers: 5 waiting, oldest 2h
```

- Folded, it shows the issues closed today, the median time from claimed to closed over the last 7 days, the agents
  working (waiting on their background work too), napping and with a hand raised (a state none is in is left out), and
  what the agents' turns cost today, if it fits whole (hover it for the tokens). Its avatar is a heartbeat, the shape
  and size of an agent's (`▌∿` in a terminal), in the text's colour rather than an agent's: its name starts in the
  agents' names' column.
- On its right, in the warning colour, after a warning sign (`⚠` in a terminal), the worst bottleneck: the role whose
  ready issues have waited longest while none of its agents is free (at the desk, done or napping), and when its issues
  clear at its pace (below, [When a role's issues clear](#when-a-roles-issues-clear)), if it's known; hover it for when
  they'd clear with one more agent. A role with no agent in the crew isn't one. Nothing shows when no role's issues
  wait.
- Before it, the worst stall (`⧗` in a terminal): the agent whose work has gone longest without moving, for how long,
  and what it's on (below, [Stalls](#stalls)). It needs you sooner than the bottleneck: when both don't fit, the stall
  shows alone.
- It's always after the agents' bars, and always in view: when they're more than fit, it and the bars after it keep the
  stage's last rows, and the agents past the rows left are left out.
- `RET`, `TAB` or a click on its bar opens its pane in place, the bars above it, its line as the pane's header line.
  `s` opens it from anywhere in the app. `TAB` in it folds it again; selecting an agent or killing its pane's buffer
  folds it too.
- `j` and `k` on the bars reach it: after the last agent, before the first. `M-]` and `M-[` skip it.
- It isn't an agent: on its bar or in its pane, the keys that act on one (`i`, `K`, `r`, `Z`, `X`, `e`, `d`, `M`, `I`,
  `L`, `#`, `v`, `V`) say so, and do nothing. `a` and `A` go to the next raised hand.

Its pane, drawn with Agent UI's components as agent-workflow's run pane is: its figures as tiles on top, then each
part in a box titled with what it is and how many (`Flow by role · 3 roles`). An agent shows as its avatar and its name
in its colour, a role as its icon and name in its colour, what's secondary muted. Each table is as wide as its box.

<p align="center">
  <img src="images/pulse.png" width="480" alt="The pulse's pane on the stage: the issues closed today, how long they take, the hands waiting on you and today's cost as tiles, then the agent stalled, the flow by role, each agent and the hands waiting">
</p>

| Part | What it shows |
|---|---|
| The tiles | The issues closed today (and over 7 days), claimed → closed and filed → closed (median and p90, over 7 days), the hands waiting on you (the longest), what the turns cost today (their tokens) |
| Waiting on you | The hands raised today and over 7 days, how long they waited for your answer (median and p90, over 7 days); the hands raised now, each its agent, what it asks and how long it has waited |
| Stalled | The agents whose work has stalled, the longest first: each its avatar and name, its issue, for how long, what it's on (a command run long: how long it usually takes); none, a line saying so |
| Flow by role | Each role, its agents' avatars and how many are busy, its issues ready, in progress and closed today, its median claimed → closed, its oldest ready issue's wait, when its issues clear (`~1h 10m, ~35m with 2`: with one more agent too; below); `⚠` marks the bottleneck. The hands raised are in Waiting on you |
| Agents | Who does what now. Each agent, a row: its avatar and name, its role, its state in words (`working on a1b`, `waiting on 1 command`), the issue it holds (its title on hover; more than one, each, in the warning colour: the one given it, then those it claimed itself), how long it has been in its state, whether it loops. Those that need you first (a hand raised, stuck), then those working or waiting on their background work, then the rest, each in the stage's order. What was done and what it cost are by role, in Flow by role and in Tokens and cost by role: agents come and go |
| At work by role | The last 24 hours, an hour a tile, a role a row: how many of its agents were at work on average ([below](#at-work-by-role)) |
| Where an issue's time goes | What the time of an issue is made of on average, over the issues whose flow ended in the last 7 days ([below](#where-an-issues-time-goes)) |
| Closed a day, cost a day | Side by side (one under the other in a pane under 100 columns), the last 14 days each, as lines from 0 up: the issues closed (the busiest day in its title), what the turns cost |
| Tokens and cost by role | Each role, its tokens and cost today and over 7 days, then all of them |
| Cost per issue | The 10 issues whose turns cost the most over 7 days, and the turns on none, each with the roles whose turns they were (its builder's and its reviewer's, whoever they were) and its title whole, a long one wrapped onto the lines under it |
| Sent back | The issues returned over the last 7 days to a role that had them before (a reviewer's back to its builder), from their labels' changes in `bd`'s history: when, the issue, from which role to which |

- Its figures come from `bd` alone, in the background, never holding Emacs: the issue list's fetch (as the app opens,
  `gr`, after an agent's `bd` command, when `.beads` changes), and with it the issues closed over the last 14 days
  (`bd list --brief`), fetched again when one more closes or the day changes. The agents' states come from the crew.
- A ready issue has waited since it became ready for its role, the latest of: filed, its last blocker closed (or its
  dependency on it removed), reopened or set back to open (released by its agent), handed on to the role (its label
  added). A note, a comment or another edit doesn't start its wait again. Until its history is read, it counts from
  when it was filed or its last blocker closed.
- It reads issues' histories (`bd history`) three at a time, and an issue's again only once it changed: the ready
  issues' while the app is shown, for when each became ready; the others', for "Sent back", only while the pane is
  shown. While it reads, "Sent back"'s title says how far it is.
- Its hours, an issue's time, its hands and its cost come from the crew's log, which `bd` doesn't know (below), and so does an agent's time in
  its state: it survives a restart. The crew opened again, an agent woken back at the desk or napping as it was before
  is still in the same state, since then; one in another state is in it since it took it.
- An agent that has left the crew still counts: its cost and the issues it closed stay in the totals, in its role's and
  in each issue's cost.
- It's drawn again as the agents' states change and as the issues are fetched, and only what changed; its pane shown,
  as an agent's time in its state changes too. Its glyphs are evened as Agent UI's canvas evens them, so a table's
  columns line up in the GUI too.
- `gr` in its pane reads it all again.
- `agent-workspace-pulse` nil: no pulse.

### When a role's issues clear

The flow by role's "Clears in" says when each role's ready and in-progress issues are done at its pace, so you can tell
whether one more agent of a role would help:

- **Its pace:** its median time from claimed to closed over the last 7 days (its "Median").
- **The estimate:** its agents running (not asleep, not gone home) each take one issue at a time, so its issues clear in
  as many rounds of its pace as they need, rounded up: 4 issues, 1 builder and a median of 18 minutes, `~1h 10m`; 3
  issues and 2 builders, two rounds, `~35m`. It's rounded to 5 minutes, `~` before it: an estimate.
- **With one more agent:** when the role runs fewer agents than its `max:` (or has none) and has ready issues waiting,
  the estimate with one more follows: `~1h 10m, ~35m with 2`. None of its agents running, that one alone: `~1h 30m
  with 1`.
- **Not enough history:** fewer than 3 of its issues claimed and closed over the last 7 days, or nothing left to clear:
  `–`.
- The bottleneck on the pulse's bar says its role's: `⚠ builders: 4 waiting, oldest 1h, clears in ~1h 10m`.
- A pane too narrow for the table leaves the column out, as Agent UI does any column that doesn't fit, and says so
  under it.

### Stalls

An agent's work has stalled when it stops moving while it holds an issue: you see it on the pulse instead of having to
ask.

- **No progress** for `agent-workspace-stall-minutes` (20): an agent holding an issue, working on it or waiting on its
  background work, with no tool call in its session (a sub-agent's update is one too), no change of its state and no
  commit on its branch (its worktree's HEAD moved) for so long.
- **A command run much longer than usual**: while a command of its runs, the command says instead. It's stalled once it
  has run 3 times as long as it usually takes, its median over the last 7 days in the crew's log, and never under 5
  minutes (or the set time, if that's less). A command with no history: the set time. A command is the same one when
  its command line is, its blanks aside.
- **Never stalled:** with a hand raised (it waits on you, and says so), at the desk, done, napping, stuck, asleep or
  gone, and with no issue.
- What it's on: the command running; waiting on its background work, the command it left running there (Claude Code's
  `run_in_background`), else what it waits on; else its last tool call's title, else its issue's title.
- A command is timed from its tool call's first update (from its permission's answer, if it asked) to its last. A
  command left running in the background has its tool call over at once: its time isn't known, so the set time applies
  to the agent waiting on it.
- It's worked out as the pulse is drawn, and again as the next stall starts or a stall's minutes change, by a timer
  while the app is shown. `agent-workspace-stall-minutes` 0: no stall told.

### At work by role

<p align="center">
  <img src="images/pulse-time.png" width="480" alt="Further down in the pulse's pane: the roles' work hour by hour, darker tiles where more agents were at work, then where an issue's time goes, each part with its average, its share and a bar, then the issues closed and the cost a day">
</p>

Agents are used again, come and go, so the hours are their roles', not theirs. The last 24 hours, the current one last
(since the crew's log began, until it covers them: `At work by role · since 21:00`):

- **A role that worked, a row**, in the roles' order. A tile is how many of its agents were at work on average in that
  hour, working or waiting on their background work: two builders busy all of it, 2.0; one for half of it, 0.5. The
  current hour counts over what there's been of it.
- **The coordinator**, a row: its [steps](working-together.md#a-merge) (a merge, a command), several at once added up.
- **Waiting on you**, a row in the warning colour: the hands raised, several at once added up.
- **One scale for them all**, from faint to strong, its end under the tiles: the most agents of a role there were at
  once, one at least.
- An hour with nothing is an empty tile (`··` in a terminal), one the crew was closed for most of a dash (`╌╌`).
- Hover over a tile for its hour, its role, its value and which agents worked then.

### Where an issue's time goes

From when an agent first took an issue to the end of its [flow](working-together.md#flows), the average over the issues
whose flow ended in the last 7 days. The title says how many they are, and how long one takes. Each part has its
average, its share (they add up to 100%) and a bar in its role's colour, the largest first.

Each minute counts once, for the first of these that holds:

1. The coordinator does one of the issue's steps (`publish, merge and load`: the flow's own names).
2. An agent works on it (`builder works`).
3. An agent's turn is over, and its commands still run, its tests or its checks (`builder waits on its commands`).
4. It waits on you: a hand raised on it, or the coordinator's question about it.
5. Nobody's on it: between two steps, no agent free, or its agent's session starting.

- The time the crew was closed is left out.
- An issue sent back counts once, its builder's turns added up. So does one whose flow ended twice, the time between
  left out.
- It comes from the crew's log, so an issue taken before the log's first day counts from there. With no flow ended, a
  line says so.

### The crew's log

The pulse's hours, an issue's time, its hands, cost and agents' times in their states come from a log the crew keeps per
project, on this machine:
`.agent-shell/agent-workspace/log.jsonl`, a JSON object a line, the last `agent-workspace-log-days` days (14).

- What it keeps: the crew opening (its first agent in this Emacs) and closing (Emacs quitting too); each agent's state
  as it changes, with its role and issue; an agent renamed; each turn's tokens (agent-shell's, at its end) and what its
  session's cost rose by, with the issue the turn was on; each command an agent ran that took 10 seconds or more, and
  how long, for [its stalls](#stalls); each one that's [a part of its step](working-together.md#whats-inside-a-step),
  whatever its time, with the part and whether it failed; each issue moved with [`finish`](command-line.md#finish) or
  [`x`](#moving-an-issue-on-from-a-step-of-yours): its outcome, the steps it went from and to, and why; each
  [merge](working-together.md#a-merge) and [command](working-together.md#a-command) of the coordinator's, as it starts
  and as it ends, and why; what else [the coordinator did](#the-coordinator-in-the-flows-pane), a line of kind
  `coordinator` each: an issue it gave, an agent it reminded, a question it asked you, a failure, and why; what
  [scaling](agents.md#in-the-crews-log) did, and why, which the pulse leaves out.
- Closed time: when Emacs stopped without closing the crew (it crashed, it was killed), the crew counts as closed from
  the log's last line before it opened again. Closed time has a mark of its own in the hours, never an idle hour's, and a hand open
  as the crew closed isn't counted as answered.
- It's written a moment later, its new lines appended at once, never holding Emacs, and at once as the crew closes.
  Nothing ticks: a crew at rest writes nothing. It's read as the crew opens, a slice at a time; older lines are dropped
  then, and as a day's first line is written.
- The cost is what the agent reports (Claude Code's, through agent-shell): an agent that says none counts none.

## The flow

A project with [flows](working-together.md#flows) has a bar of its own on the stage, after the pulse's: how its work
moves, and what of it waits for you. It opens like the pulse's pane: the flows, with the open issues on their steps.
It says too [what the crew's coordinator does, waits for and did](#the-coordinator-in-the-flows-pane).
With [scaling](agents.md#scaling) on, it also shows [what scaling waits for, its settings and what it
did](#scaling-in-the-flows-pane).

```text
▸ ▌∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3
▸ ⇶  flow · 4 moving · 2 waiting · 1 sent back · ⇅ 5/8                      ◆ a1b waits for you at approve, 2h
```

- Folded, it shows how many issues are moving (an agent on them), waiting for you, sent back to a step they had been
  at, queued (at an agent's step, nobody on them yet), and blocked (waiting for another open issue, at a step of yours
  too, or at an agent's step with bd's `blocked` status, nobody on them, as in [the issue list](#the-issues), but for
  those labelled `human`: they wait for you there); none, left out. Each issue is counted once: one sent back, then
  blocked, as blocked. On its right, the one that has waited for you longest, if it fits.
- After them, how many errors and warnings the flows' files have, if any (`· 1 error · 2 warnings`). Its pane lists
  them.
- Then how many questions of the coordinator's wait for you, if any (`· 2 questions`), in the warning colour. [Its
  pane](#the-coordinator-in-the-flows-pane) shows them first, and you answer them there.
- Then, with scaling on, how many agents the crew has of `max_agents` (`⇅ 5/8`), in the warning colour while a limit
  holds scaling back. Hover it for that limit.
- It's always in view, after the pulse, before [the monitors](#the-monitors). A project with no flows, and scaling off,
  has no such bar: it comes with the first flow's file (`gf` adds a [starter](roles.md#the-starter-flows)) and goes with
  the last. With every flow left out for its errors, it's there all the same, its pane listing them in place of the
  graph.
- `RET`, `TAB` or a click on its bar opens its pane in place, its line as the pane's header line. `TAB` in it folds it
  again; selecting an agent, opening another of these panes or killing its buffer folds it too.
- `j` and `k` on the bars reach it: after the pulse, before the monitors. `M-]` and `M-[` skip it.
- It isn't an agent: on its bar or in its pane, the keys that act on one say so, and do nothing.

<p align="center">
  <img src="images/flow.png" width="480" alt="The flow's pane on the stage: its bar's figures; the issues waiting for you; the flows as a graph, two unfolded, their steps with the issues at them and the arrows between, one folded to a box with its count; then each issue in a flow, its step, its agent, for how long and its state">
</p>

| Part | What it shows |
|---|---|
| The coordinator asks you | [Its questions to you](#the-coordinator-in-the-flows-pane), first in the pane, a button for each answer. It asks nothing: no box |
| Waiting for you | The issues at a step of yours that no other open issue blocks, across all the flows, the longest first: each its flow, its step, the issue it came from, for how long, its title. It's there whether their flows are folded or not, and an issue leaves it once you act (`x` [moves it on](#moving-an-issue-on-from-a-step-of-yours)). Nothing waiting: no list |
| The flows | One graph: each flow with its steps, whose each is, the arrows between them named by their outcomes, and each issue under the step it's at. Folded, a flow is a box with its count of issues. The arrows from flow to flow are dashed (`╌▷` as text): the issue closes, and new ones linked to it start there. A flow that can end has one green box, `✓ end`, with an arrow from each step whose outcome ends it: the issue closes there. A line under the graph says what each of the two means, when it shows. A step of yours is marked `◆`, in the warning colour. A step that's an Agent workflow workflow shows that workflow's jobs, from its file (not its runs) |
| Coordinator | [What the coordinator does and waits for](#the-coordinator-in-the-flows-pane), a block for each repository, and why |
| Scaling now | With scaling on, [what it waits for](#scaling-in-the-flows-pane) |
| Checks | What [the checks of the flows](working-together.md#the-flows-checked) find, the worst first: errors, warnings, then information, quieter. Each its flow, its step, what's wrong, its file and line. They find nothing: no list |
| Issues in a flow | Each open issue in a flow, a row: its flow, its step and its round there (`review r2`; `?`: a guess), the issue it came from, who has it, how long it's been there, its state (`moving`, with [the part of its step](working-together.md#whats-inside-a-step) it's in, `moving · suite`; `waits for you`, `sent back`, `queued`, `blocked by a1b`, or `blocked` when no open issue blocks it; stalled, for how long; off its path, why), its title |
| In no flow | A line, how many open issues are in none, and under it the list of them, with why when their labels name a flow or a step there isn't. None: no line. Folded, the line alone |
| What the coordinator did | [The last 20 things it did](#the-coordinator-in-the-flows-pane), under a line. Folded, the line alone |
| Scaling's settings | With scaling on, [the limits and waiting times it goes by](#scaling-in-the-flows-pane), under a line. Folded, the line alone |
| What scaling did | With scaling on, [the last 20 things it did](#scaling-in-the-flows-pane), under a line. Folded, the line alone |

On the graph, an issue is its id, who has it, the part of its step it's in (`● a1b · ada · suite · 2h`) and how long
it's been at its step, after a mark: `●` moving, `◆` waiting for you, `↩` sent back, `○` queued, `⊘` blocked. One whose
agent's work has [stalled](#stalls) says so, as on the pulse, in the warning colour. A step shows 8 issues at most, then
how many more.

The From column says which issue's outcome led to this one (an investigation, for its fix), a closed one too, by the
same links as [its chain](#an-issue-below-the-list-or-in-the-stages-place). It's there only when some issue came from
another.

| Key | Action |
|---|---|
| `o` on an issue, or `RET` or a click on the one it came from | Read it at its [Chain section](#an-issue-below-the-list-or-in-the-stages-place): all that work, from where it began |
| `RET` or a click on an issue | Read it in the [issue reader](#an-issue-below-the-list-or-in-the-stages-place), at its Flow section |
| `RET` or a click on a line of the checks | Open its file, at its line |
| `RET` or a click on a flow, on the line of the issues in none, on What the coordinator did, on Scaling's settings, or on What scaling did | Fold it, or unfold it: kept so while Emacs runs, the app closed and opened again too |
| `RET` or a click on an answer to a question of the coordinator's | Answer it, as in [the Activity panel](#the-activity-panel). If it can't be done, a message says why, and the question stays |
| `RET` or a click on the question | Go to it in the Activity panel. If its filter hides the question, it's off |
| `RET` or a click on a row of scaling's, or on an agent's name in one of the coordinator's | Open its agent's pane. If the agent left the crew, a message says so |
| `x` on an issue at a step of yours | [Move it on](#moving-an-issue-on-from-a-step-of-yours) |
| `S` on the issue whose merge or command runs | [Stop it](working-together.md#a-step-that-takes-too-long), asking first |
| `TAB` | Fold the pane |
| `gr` | Read it all again |

Every part shows unfolded at first, a flow you add later too.

In a graphical frame the graph is a chart to look around in, first in the pane (after what the coordinator asks you), as
wide as it and about half as high (48%): all of the flows are in view at first, however small. What waits for you and the
other parts are under it. It only shows: nothing on it moves an issue.

| Mouse or key, on the chart | Action |
|---|---|
| Drag | Move it |
| Pinch, or `Ctrl`+wheel (`Cmd`+wheel on macOS) | Zoom at the pointer |
| `+` / `-` / `0` | Zoom in / zoom out / show all of it |
| `h` / `j` / `k` / `l` | Move left / down / up / right, while there's more to see that way. At its edge, `j` goes on to the next line |
| Click on an issue | Read it in the [issue reader](#an-issue-below-the-list-or-in-the-stages-place), at its Flow section, as in the tables. Hovering it says its title |
| Click on a flow's title, or its folded box | Fold it, or unfold it |

- A drag that starts on an issue moves the chart, and opens nothing. Nor does a click on a step, on how many more it has,
  on a flow's end, or on an empty place.
- The keys work with the cursor on the chart, where it is as the pane first opens. The wheel alone scrolls the pane.
- The zoom and the place stay as the issues change.
- A row of buttons under it, one a flow, folds and unfolds its boxes too.

In a terminal the graph is text, after what waits for you. Its own lines fold and unfold, and `RET` or a click on an
issue there reads it.

- An issue's step comes from its labels, at once; since when it's there, and whether it was sent back, from `bd`'s
  history of it. That's read in the background, three at a time, and again only once the issue changed. While it's read
  again the issue stays where it was; one not read yet shows `…` for how long.
- It's drawn again as the issues are fetched, the agents' states change and its times go up, and only the parts that
  changed. Closed issues aren't shown.

### The coordinator, in the flow's pane

The crew's coordinator [gives out the ready issues](working-together.md#loops), [merges and runs
commands](working-together.md#a-step-that-code-does), and [asks you](working-together.md#no-outcome-reported) when it
can't tell. The flow's pane shows it in three parts. But for your answers, they only show: nothing in them changes how
an issue moves.

| Part | What it shows |
|---|---|
| The coordinator asks you | First in the pane, in the warning colour, while it has a question for you: what it asks, about which issues and agent, how long ago, and its answers, a button each. Once you press one, the box says which until it's done, then goes |
| Coordinator | Under the graph: a block for each repository where something runs or waits, then what isn't about a repository. With nothing to say, or with [the crew paused](working-together.md#pausing-the-crew), it's one line that says so |
| What the coordinator did | After the issues, one line once you fold it: the last 20 things, the newest first: when, what, the issue, the step it went from and to, the agent, and why. They come from [the crew's log](#the-crews-log), so they're there after Emacs restarts. With `agent-workspace-log-days` 0, this part isn't there |

```
╭─ Coordinator · 3 of 4 steps running ──────────────────────────────────────╮
│ agent-workspace   ▶ publish   batch of 3 · 4m   8ma4  k5pu  kcmd          │
│                   then        fyn5 · x2p1 alone (no-batch)                │
│ ───────────────────────────────────────────────────────────────────────── │
│ agent-workflow    ▶ publish   batch of 2 · 1m   q7d2  w9f4                │
│                   ✗ batch of 4 failed, so it was split.                   │
│                   The other half goes next: r3c8  t5e1                    │
│ ───────────────────────────────────────────────────────────────────────── │
│ agent-ui          ▶ merge     <1m               a1b6                      │
│ ───────────────────────────────────────────────────────────────────────── │
│ Idle: doom, agent-panel                                                   │
╰───────────────────────────────────────────────────────────────────────────╯

Waits for a worker: d2k7, h8s3 · no worker is free
Tries again: ken · at 10:52, after: its session didn't start
```

- **Its title** says how many steps run, of [how many at most](agents.md#the-coordinators-options). A
  [batch](working-together.md#once-for-several-issues) is one.
- **`▶`** is what runs there: the merge or the command, `batch of 3` when it's for several issues, for how long, and the
  issues.
- **`✗`** says that a batch failed and was split, of how many issues it was, and which are still to run. It goes once the
  last half is over.
- **`then`** (`next`, with nothing running there) is the repository's queue, in its order, with the step when it isn't the
  one that runs. It doesn't say which will go together: that's settled as their step starts. After an issue:
  - `alone (no-batch)`: [its label](working-together.md#once-for-several-issues) keeps it out of batches;
  - `after a1b`: it waits for an issue outside this block, that [holds a repository it
    needs](working-together.md#steps-that-run-at-the-same-time), or [reads one](working-together.md#what-the-tests-read);
  - `waits for the limit`: as many steps run as may. A line at the end says how many that is, and what sets it
    (`steps_at_once in .agent-workspace/crew.json: 4`);
  - nothing: it waits for those before it in the block.
- **An issue that holds several repositories** is in each one's block, and names the others (`also in agent-ui`). A step
  that holds none has a block of its own (`no repository`), and so has one that holds all (`every repository`).
- **Idle** names the repositories, the project's and those its roles list, where nothing runs or waits.
- In a pane too narrow for the columns, a repository's name is on a line of its own, its lines under it.

Under the blocks, a line for each of these:

| Line | When |
|---|---|
| `Waits for a worker`, `Waits for ken` | Ready issues that it gives to no agent, and why |
| `Reminded` | An agent that [ended its turn with no outcome](working-together.md#no-outcome-reported), and when it was reminded. It goes once the agent's issue moves on |
| `Tries again` | An agent it tries again after a failure, when, and what failed |

`RET` or a click on an issue reads it, and on an agent's name opens its pane.

A ready issue waits because:

- **no worker is free:** `no worker is free`;
- **a limit holds:** its role has [as many workers as it may](agents.md#the-pools-limits), or the crew as many agents:
  `3 builders run already, and max_per_role is 3`;
- **the last place is kept:** `2 of the pool's 3 places are taken, and the last is kept for a role with no worker busy`;
- **its agent can't have it now:** it's assigned to one that's busy, that gets another issue first, or that isn't in the
  crew: `it's assigned to ken, who isn't free`;
- **it's a fixed agent's:** assigned to one, it waits until you give it (`t`): `it's assigned to ada, who isn't a
  worker: it gets only what you give it`;
- **you hold the agent it's assigned to:** `it's assigned to ada, who is held`. `h` releases it;
- **you're looking at the only one left:** `no worker is free yet: ada's step has just ended, and its chat is on screen`.
  It takes it [after a minute](agents.md#a-minute-to-look);
- **the loop is off** of every worker free for it: `the loop of every free worker is off`. `L` turns it on;
- **its branch is in use:** another agent still works on it, or has changes there it hasn't committed.

These are the coordinator's own reasons, not a guess of the pane's. Several issues that wait for the same reason are one
line.

What the coordinator did says:

| What | When |
|---|---|
| `moved` | An issue went on to its next step, or was closed, by its agent, or by you |
| `gave` | It gave a ready issue to an agent, and why to that one |
| `merged`, `ran` | It merged an issue's branch, or ran a step's command, and where the issue went |
| `returned` | An issue went back to a step it had been at, or its agent handed it back |
| `reminded`, `asked` | It reminded an agent of its issue, or asked you something |
| `failed` | A merge, a command, an agent or `bd` failed |

In a pane too narrow for the columns, the issue, the step and the agent start the last one, `Why`.

### Scaling, in the flow's pane

While [scaling](agents.md#scaling) is on, the flow's pane has three parts for it. They come and go at once as `enabled`
changes in [the crew's settings](agents.md#its-options-for-scaling). A project without flows has the bar and the pane
for them alone.

| Part | What it shows |
|---|---|
| Scaling now | Under the graph: what scaling waits for, a row for each role whose issues wait, and one for the idle workers (`workers`): the role, the agent it's about, what it waits for, and until when. No other role is listed. With nothing to wait for, or with [the crew paused](working-together.md#pausing-the-crew), it's one line that says so |
| Scaling's settings | Under a line, right before What scaling did, the [options](agents.md#its-options-for-scaling) it goes by, as in force: every general one, those left at their defaults too, then a row for each role that differs. Folded, the line alone |
| What scaling did | At the bottom, one line once you fold it: the last 20 things, the newest first: when, what (`added`, `woken`, `started again`, `removed`, `kept` when one that should go stays, `failed`, `held` by a limit), the agent, its role, and why. They come from [the crew's log](agents.md#in-the-crews-log), so they're there after Emacs restarts |

Scaling now has a row for:

- **the idle workers:** the one that goes next, and when, also while another works: `linus has been
  idle for 6m: it goes after down_to_one_after_minutes (10)`, until `22:46`. Once it's time, that it goes at the next
  look, or why it stays: `but it stays: its hand is raised`. [`status`](command-line.md#status) gives the same reason;
- **issues waiting:** when one more worker comes, or why none does: the work is held up further on, or a worker is about
  to be free, say;
- **a limit** that stops a worker the role needs, in the warning colour, the last place too;
- **a worker that didn't start:** when the next try is.

It's what scaling itself decided at its last look, drawn again after each: a moment after a change, and every minute.

Scaling's settings lists the general ones first, by their names in `crew.json`: `max_agents`, `max_per_role`,
`add_after_minutes`, `down_to_one_after_minutes`, `down_to_zero_after_minutes`, `max_test_suites` and `exclude_roles`
(`none` when no role is excluded). Then the roles that differ, each with only the values that aren't the general ones:

| Column | What it is |
|---|---|
| Min | Its `min`, when it isn't `0` |
| Max | The most agents of it, when it isn't `max_per_role`: its `max` in `roles`, or its role file's `max:` when that's lower |
| Add after | Its own `add_after_minutes` |

A `–` means the general setting holds. A value of [the role's own](agents.md#a-roles-own-options) that equals the general
one changes nothing, so it isn't shown. When no role differs, a line says so. A role that never scales (the lead, one
without labels, an excluded one) has no row. After you edit `crew.json`, `gR` reads it and the new values show. In a pane
too narrow for the columns, a role's own values are together in one, and the general settings are a line each when
they don't fit either.

### Moving an issue on from a step of yours

`x` follows an outcome of the issue's step, when that step is yours and no agent has the issue: a fix that waits at
`open`, say. It works in the flow's pane, in the issue list and in the issue reader.

| Its step has | `x` asks |
|---|---|
| One outcome | To confirm, saying where the issue goes: `Move a1b on to build, for the builders?` |
| Several | Which one, each with where it leads: `changes: back to build, for the builders` |

- It then changes the issue in Beads, as you: its labels, its status and its assignee, as the flow says. A free worker
  can then be given it, in the next role. The Activity panel says it, with why.
- Work sent back goes to any free worker, in that step's role. You're asked for a note saying what it needs; leave it
  empty for none. An outcome that reruns your own step keeps the issue there, and its note says so even if you write
  nothing: `Again at approve`.
- An outcome that ends the flow closes the issue, with a reason you're asked for.
- From a shell, or for the lead when you ask it: [`agent-workspace move`](command-line.md#move).
- Where the next role has several labels and the issue has none of them, you pick one.
- An issue that another open one blocks moves too, and the message says what still blocks it.
- `bd` is asked in the background, before the question and again for the move: Emacs is yours meanwhile, and the echo
  area says when the issue has moved. Until then, `x` on the same issue is refused.

It changes nothing, and says why, when:

- the issue is at an agent's step, or in no flow;
- an agent has it: that agent is asking you, so [answer it](#raised-hands);
- the outcome leads to another flow: that takes another issue, filed or found, linked to this one;
- the issue changed while you were asked;
- you were in another buffer, or in the minibuffer, by the time `bd` answered: you aren't asked there. Press `x` again.

## The monitors

The project's [monitors](monitors.md) have a bar of their own on the stage, after the pulse's and [the
flow](#the-flow)'s, while the project has any. It opens like the pulse's pane: what each monitor does, and what it did
lately.

<p align="center">
  <img src="images/monitors.png" width="480" alt="The monitors' pane on the stage: each monitor, its status, when it fires, what it does (a long message wrapped whole), its last firing and its next; then the recent firings, each with its agent and its outcome">
</p>

```text
▸ ▌∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3
▸ ◎  monitors · 3 on · 1 paused           stuck-on-issue fired 10m ago: linus moved · next: standup 09:00
```

- Folded, it shows how many monitors are on, then those off and paused, and those not trusted (in the warning colour)
  or refused (in the error colour), if any. Its icon is the feed's for a monitor (`◎` in a terminal), where an agent's avatar is, so it
  isn't read as an agent: its name starts in the agents' names' column.
- On its right: the last firing and its outcome (`linus moved`, `linus didn't move`, `told you`, `failed: ...`; one
  with no agent to watch, what it did), then the next firing: a schedule's, or an event's next try. Both if they fit,
  else the last firing alone.
- It's always in view, after the pulse and the flow, before the [Activity panel](#the-activity-panel): when the agents'
  bars are more than fit, the pulse, the monitors and the Activity panel keep the stage's last rows. With no monitor (no
  [starter](monitors.md#the-starters), none of the project's), there's no bar; those turned off still count.
- `RET`, `TAB` or a click on its bar opens its pane in place, the bars above it, its line as the pane's header line.
  `TAB` in it folds it again; selecting an agent, opening the pulse or killing its pane's buffer folds it too.
- `j` and `k` on the bars reach it: after the flow, before the Activity panel. `M-]` and `M-[` skip it.
- It isn't an agent: on its bar or in its pane, the keys that act on one say so, and do nothing.

Its pane, drawn with Agent UI's components as the pulse's is:

| Part | What it shows |
|---|---|
| Toolbar | Its buttons: Pause all (while one is on), Resume all (while one is paused), Reload |
| Monitors | Each monitor but the temporary ones, a row: its name, its status (`on`, `off`, `paused`, `not trusted`, `refused`), its buttons (Pause or Resume, Fire, Open), when it fires (`stalled 20m`, `daily at 09:00`), what it does (`send to ada: ...` with its message whole, every line, wrapped onto as many lines as it needs), how long ago it last fired and its outcome (one waiting for it: `watching linus`), when it next fires, and where it comes from (`starter`, `starter, :when changed by project`: a column only when some come from a starter or a local file) |
| Temporary monitors | Only while there are some: each [temporary monitor](monitors.md#temporary-monitors), a row as above, with how it ends (`once, until 18:30`) and who made it (the agent, or `shell`) after when it fires. With no other monitor, there's no Monitors part |
| Not running | Only when some don't run: each monitor not trusted or refused, temporary or not, and why |
| Recent firings | The last 15, the newest first: when, the monitor, its agent (its avatar and name), what it did (`by you:` before one you fired; a message it sent whole, every line, as the Monitors' Do has it; wrapped as it needs), its outcome. Those waiting for their outcome, then the crew's log's |

On a monitor's row (a temporary one's and in Recent firings too, on any of a wrapped row's lines), its keys act on it;
elsewhere, they ask which.

| Key | Action |
|---|---|
| `RET` | Its file |
| `x` | Fire it now, as its `:when` would ([Firing one by hand](monitors.md#firing-one-by-hand)) |
| `p` | Pause it, or resume it |
| `gr` | Read the monitors' files again |
| `?` | The keys |

Its buttons, a click or `RET` on one, do the same: a row's Pause or Resume, Fire and Open on its monitor (Pause and
Fire on one that's on, Resume on one paused, Open on each), and the toolbar's Pause all, Resume all and Reload on all
of them ([Pausing](monitors.md#pausing)).

- It's drawn again as a monitor changes (read, paused, fired, its outcome known), and as the times it shows change.
  Its bar comes and goes as the first monitor's file is made and the last one's removed.
- `agent-workspace-monitors-bar` nil: no bar.

## The Activity panel

The Activity panel is the crew's chat and all it does, in one place: its feed, every line of what you say and the
agents answer, and of what the crew does, with a compose line under it that stays in view. It's a bar on the stage after
every agent's, and it opens like an agent's pane.

```text
▸ ≡  activity · 1 hand raised                            12:04 ada (builder) ↳ Fixed the lexer, and its tests pass
```

- Folded, its bar shows the hands raised, the crew's questions to you and the events waiting for their agents, if any,
  and on its right the feed's latest line. Its icon (`≡` in a terminal) stands where an agent's avatar is, so it isn't read as an agent: its name
  starts in the agents' names' column.
- It's always the last bar, and always in view, after the pulse's, the monitors' and the extensions', while the crew
  has agents.
- `RET`, `TAB` or a click on its bar opens it in place, the bars above it, its line as the feed's header line: the
  feed's filter after its name, its keys on the right. `TAB` in the feed (not on a thread) folds it again; selecting an
  agent, opening the pulse or the monitors, or killing the feed's buffer folds it too.
- `V` in the feed or on its bar shows it full size, in the stage's whole place, the bars' too. `V` again, or `1`, gives
  the stage back, the panel open there.
- `#` anywhere in the app opens it, the cursor in its compose line (`#ada ` in it, on ada). Where the stage has no room
  for it (a frame too low), it opens full size.
- `j` and `k` on the bars reach it: after the monitors and the extensions' panes, before the first agent. `M-]` and `M-[` skip it.
- It isn't an agent: on its bar, the keys that act on one say so, and do nothing.
- The crew keeps it open, folded or full size ([The saved crew](agents.md#the-saved-crew)).

<p align="center">
  <img src="images/activity.png" width="480" alt="The Activity panel full size: your messages and the agents' answers, messages between agents, issues claimed and closed, a monitor firing, a raised hand with its buttons, an issue offered to a free agent, and the compose line">
</p>

| Key | Action |
|---|---|
| `RET` | Send (in the compose line). On a line of the feed: an issue's, read the issue; another's, its agent's pane (a long result's, its agent gone: as `TAB`) |
| `TAB` | Complete a `#` name, role or `all` (in the compose line) |
| `M-p` / `M-n` | Your previous / next message (in the compose line) |
| `i`, `a` or `#` (in the feed) | Go to the compose line |
| `F` (in the feed) | Filter it: all, talk, activity, hands, issues, messages, monitors, or an agent's |
| `V` (in the feed, on its bar) | Full size, or the stage again |
| `TAB` (in the feed) | On a [thread](working-together.md#agents-asking-each-other), fold or unfold it; on a long result, show it whole or fold it; elsewhere, fold the panel |
| `x` (on a thread) | Stop it, or let it go again |
| `E` (in the feed, anywhere in the app) | The [events waiting](working-together.md#the-inbox), in the feed's place; `q` gives the feed back |
| `1`, `s`, `gr`, `q` / `Q`, `?` (in the feed) | As anywhere in the app |
| `#` (in the issues, on a bar, in a session after its prefix) | Talk to the agent you're on |

Each line of the feed has its time, then its agent's avatar, name and role, and what it says:

```text
 12:01 ▌K ken (reviewer)       ◆ claimed demo-6
 12:03 ▌E eve (tester)         joined · .agent-shell/worktrees/eve ⑂ agent/eve
 12:04 ▌A ada (builder)        ↳ Fixed the lexer, and its tests pass
```

The coordinator's lines start with its robot (`▌☻` in a terminal) and its name, in the colour of
[its lane](#the-coordinators-lane) in the minimap (the face `agent-workspace-coordinator`). The panel's bar shows its
name in that colour too, when the latest line is its own.

Once an agent has left the crew, its lines have its avatar and name in grey. The role is kept with the line, so it's
still there then. A line kept without one (from before roles were kept) shows the role of the crew's agent of that name,
or the name alone.

Each line is talk, yours and the agents' answers, or the crew's activity:

- talk: your messages, from the compose line and those you type in an agent's session or answer on its canvas (`you →
  ada`, before its answer; one queued while the agent works shows once it's sent), and the first lines of each agent's
  answers;
- hands: raised hands, with their buttons, and the crew's questions to you, with a button for each answer: an agent that
  [reported no outcome](working-together.md#no-outcome-reported);
- issues: the issues an agent files, claims, labels, hands on and closes, as the issues show them after its `bd`
  commands and turns (your own changes, and what was there when the app opened, aren't shown), and the ready issues
  offered to a free agent. An agent that takes an issue while it holds another (both in progress, assigned to it) gets
  a line in the warning colour, once: `linus (builder) ◆ holds 2 issues: demo-3, demo-7`. An agent holds one issue at a time
  ([What an agent is told](getting-started.md#what-an-agent-is-told));
- messages: the agents' messages to each other and the events from outside, while they wait (with their buttons: Send
  now, Steer, Drop) and once delivered ([Working together](working-together.md));
- monitors: each [monitor](monitors.md) firing, and whether it helped;
- the crew's changes: an agent joining, going home, started again, renamed, leaving, stuck. One
  [made for one job](agents.md#made-for-one-job) says who made it (`ivy (tester) made by ken for one job:
  Reproduce demo-a1b`), and as it leaves, its result (`left the crew, its job done: ...`);
- the rest: a merge, a loop paused, the events paused.

A one-job agent's result is folded to its first lines when it's long (`▸ more`): `TAB` on it shows it whole, and folds
it again.

`F` shows one of these alone: talk, activity (all but talk), hands, issues, messages or monitors; or an agent's lines,
and those to it, an agent that left the crew too (`ivy's (left)`). With the cursor on its last
line, the feed follows new lines. Anywhere else (scrolled up, a line clicked), it stays put, the cursor on the same
line.

In the compose line:

- `#ada fix the test` goes to ada, `#builders ...` to the first free builder, and `#all ...` to everyone awake. A
  message without `#` goes to the selected agent (`→ ada` before it).
- An agent that's working gets your message after its turn, and the feed says so.
- A `#` at the start of a message lists the agents (with their role and state), the roles and `all` as soon as it's
  typed (with Corfu), narrowed as you type. `TAB` completes it. A `#` further on is just text.
- Typing `#ada `, taking ada from the list, or sending her a message selects ada, the panel staying open.
- The compose line shows one line of text. When what you write needs more (a long line wrapping, or new lines), it grows
  into the feed, up to 5 lines or half the panel, and scrolls past that. It shrinks back as you delete, and is one line
  again once the message is sent.
- A feed following its last line keeps it in view, and resizing the frame or the app keeps the compose line's height.

The feed is kept per project on this machine, in `.agent-shell/agent-workspace/room.jsonl`: its last 500 entries.
Other packages can read its lines as they come, each with its group ([Lisp](lisp.md#the-activity-panel)).

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-compose-lines` | `1` | The lines of text the compose line shows, at least |
| `agent-workspace-compose-max-lines` | `5` | The most lines it grows to (half the panel at most) |
| `agent-workspace-room-kept` | `500` | How many of the feed's entries are kept, per project |

## Keys

The app's keys are plain Emacs bindings in its buffers' maps (`agent-workspace-keymaps`). Every view has the app's
keys, below, and its own on top: a view's own key wins where both have one. The Activity panel's feed, the inbox's view
and an agent's canvas have keys of their own only.

| Key | Where | Action |
|---|---|---|
| `j` / `k` | the issues | The next / previous issue (or folded section) |
| `RET` (or `l`, `o`) | the issues | Read the issue [below the list](#an-issue-below-the-list-or-in-the-stages-place) (on an epic's heading, the epic; on a section's heading, fold or open it) |
| `n` / `p` | the issue | The next / previous issue in the list's order |
| `l` / `r` | the issue | Back / forward through the links followed |
| `RET` / `TAB` | the issue | Follow the link (an issue, a commit, a file, a URL) / fold or open the section |
| `c` / `t` / `#` / `e` | the issue | Comment on it / give it to an agent / ask the lead about it / edit it (`agent-workspace-issue-edit-function`) |
| `d` / `gr` | the issue | Its branch's changes / read it again |
| `o` / `q` | the issue | Move it to the stage's place, or back below the list / close it (in the stage's place, the stage again) |
| `TAB` | the issues | Fold the section, or open it (on its heading); on an issue, fold its section |
| `t` | the issues | Give the issue to an agent, on a [branch of its own](agents.md#its-branches), in a [fresh session](working-together.md#work-handed-on-through-issues) if its own had a turn: now if it's free, after its turn if it's working |
| `x` | the issues, the issue, the flow | [Move the issue on](#moving-an-issue-on-from-a-step-of-yours) from a step of yours |
| `S` | the issues, the issue, the flow | [Stop](working-together.md#a-step-that-takes-too-long) the issue's merge or command, while it runs, for [all the issues it runs for](working-together.md#once-for-several-issues) |
| `gr` | the issues | Read the issues again, their counts said in the echo area |
| `j` / `k` | a bar | The next / previous agent, the cursor in its pane; after the last, [the pulse](#the-pulse), [the flow](#the-flow), [the monitors](#the-monitors), then [the Activity panel](#the-activity-panel) |
| `RET` / `TAB` | a bar | Its pane / open or fold it |
| `TAB` / `gr` | the pulse | Fold it / read it again |
| `RET` / `o` / `TAB` / `gr` | the flow | Read the issue, unfold or fold the box, open what a check found, or the agent of a row of scaling's / all the work it's part of / fold the pane / read it again |
| `TAB` / `gr` | the monitors | Fold them / read their files again |
| `TAB` / `V` / `F` | the Activity panel | Fold it / full size, or the stage again / filter its feed |
| `RET` / `x` / `p` | the monitors | On a monitor: its file / fire it now / pause or resume it |
| `j` / `k` | the minimap | The next / previous lane |
| `RET` / `o` / `d` | the minimap | Its agent's pane (on the coordinator's lane, the flow's) / the file it's in, or was last in / its branch's changes |
| `c` | anywhere | A new agent, or the agents a [crew](roles.md#crews) lacks; on a ready issue, an agent for it |
| `C-u c` | anywhere | A new agent, asking its [model](agents.md#its-model-and-its-mode) (any kind's), permission mode and colour too |
| `i` / `K` / `r` | anywhere | Interrupt it / kill it (gone home) / restart it fresh |
| `X` | anywhere | [Forget it](agents.md#what-you-do-to-one): out of the crew (asked first) |
| `Z` | anywhere | Put it to sleep, or wake it |
| `e` | anywhere | Change its name, colour, role, permission mode, [model](agents.md#its-model-and-its-mode) (another kind's: its kind too) or effort |
| `d` / `M` | anywhere | Its [branch](agents.md#its-branches)'s changes / merge its branch |
| `b` | anywhere | The [branches waiting to be merged](#the-branches-to-merge), in the stage's place (`q` back) |
| `s` | anywhere | [The crew's pulse](#the-pulse): its pane open on the stage, the cursor in it |
| `v` | anywhere | Its Agent UI, the cursor in its first view; there, the next view |
| `V` | anywhere | Its Agent UI full size, the session keeping its last lines; again: back. On the Activity panel's bar, the panel full size |
| `I` | anywhere | Its issue |
| `L` | anywhere | A worker's [loop](working-together.md#loops) on or off: once free, the coordinator gives it the next ready issue |
| `*` | anywhere | Mark it a [favourite](#favourites), first on the stage, or unmark it |
| `p` | anywhere | [Pin it](agents.md#pinning-one), so that scaling never removes it, or unpin it. In the issue read and on the monitors, `p` is their own |
| `h` | anywhere | [Hold a worker](agents.md#holding-one), so that it takes no new issue and its chat stays, or release it. On the flow's chart, `h` moves it left |
| `a` / `A` | anywhere | The next [raised hand](#raised-hands) / answer it |
| `f` + a letter | anywhere | The agent whose name starts with it |
| `M-]` / `M-[` | everywhere | The next / previous agent on the stage, from the selected one, in its bars' order, the cursor in its session |
| `` M-` `` | everywhere | The agent selected before this one; again: back |
| `M-*` | everywhere | The next [favourite](#favourites), from the selected one, in the order marked, wrapping, the cursor in its session |
| `#` | anywhere | Talk to it in the [Activity panel](#the-activity-panel), opened, the agent selected |
| `1` | anywhere | The stage, in place of what's in its place (the Activity panel full size, the branches, an issue) |
| `m` | anywhere | Show or hide the minimap |
| `P` | anywhere | Pause the crew's events, or let them go again ([The inbox](working-together.md#the-inbox)) |
| `gp` / `gP` | anywhere | [Pause the whole crew](working-together.md#pausing-the-crew): nothing new starts / Pause now: those at work are interrupted too, asked first |
| `go` | anywhere | Resume the crew |
| `T` | anywhere | May its agents message each other: off, ask me, on ([Agents asking each other](working-together.md#agents-asking-each-other)) |
| `E` | anywhere | The events waiting, in the Activity panel's feed's place: reorder, drop, send now, steer into a turn, turn a source off |
| `gr` / `gR` | anywhere | Lay the app out again / read `crew.json` again |
| `gf` | anywhere | Add a [starter flow](roles.md#the-starter-flows) to the project |
| `q` / `Q` | anywhere | Leave / close |
| `?` | anywhere | [A menu of the keys of where you are](#the-keys-menu), a key in it running its command |

"Anywhere" is the issues, the issue read, the bars, the pulse, the flow, the monitors, the minimap and the branches'
view. The agent a key acts on is the one you're on: the issue's, the bar's, the lane's, the branch's, else the selected
one. On the pulse, the flow, the monitors and the Activity panel's bar, a key that acts on an agent says it isn't one.
The Activity panel's feed has `s` too.

"Everywhere" is every window of the app, in its frame: anywhere's, the Activity panel's feed and its compose line, the
events, an
agent's session (no prefix, in insert state too) and its canvas and panels. Elsewhere, a popup in the app's frame
included, these keys are what they were (yours, Emacs's). They're in `agent-workspace-mode-map`. In a terminal, `M-]`
and `M-[` are `ESC ]` and `ESC [`, which start the terminal's escape sequences (a mouse click, focus, a colour's
answer): the app leaves them unbound there, `` M-` `` and `M-*` still its own; in a session, your prefix's `]` and `[`
do the same.

### The keys' menu

`?` opens a menu of the keys of where you are (the issues, the issue read, a bar, the pulse, the flow, the monitors, the
minimap, the Activity panel's feed, the branches, the events, an agent's session after your prefix), as magit's menus:
across the bottom of the app's frame, its full width, in columns.

| Column | Its keys |
|---|---|
| Here | The view's own: `j` / `k`, `RET`, `TAB`, `t`, `x`, `S`, `gr` in the issues; `n` / `p`, `l` / `r`, `RET`, `TAB`, `c`, `t`, `x`, `S`, `#`, `e`, `d`, `gr`, `o`, `q` in the issue; `j` / `k`, `RET`, `o`, `d` in the minimap; `TAB`, `gr` in the pulse; `TAB`, `RET`, `o`, `x`, `S`, `gr` in the flow; `TAB`, `RET`, `x`, `p`, `gr` in the monitors |
| The agent | `i`, `r`, `Z`, `K`, `X`, `e`, `d`, `M`, `I`, `L`, `*`, `p`, `v`, `V`, `#` |
| Hands | `a`, `A` |
| The app | `c`, `b`, `s`, `1` / `2`, `R`, `m`, `M-]` / `M-[`, `` M-` ``, `M-*`, `f`, `P`, `E`, `T`, `gp`, `gP`, `go`, `gr`, `gR`, `gf`, `q`, `Q` |

A key in it does what it does there, on the issue or agent you're on. `q`, `?` or `C-g` close it; `q` again then does
what `q` does there (leave the app, the stage again in the branches, close the issue). Its keys are read from the view's
own: a key you bind there shows, one the view hasn't doesn't, nor one that's off (`P` and `E` without the inbox, `T`
while agents don't talk). Other menus (magit's) open where `transient-display-buffer-action` puts them.

### In an agent's session

The app's keys work in an agent's own session too, after a prefix you bind to `agent-workspace-session-map`:

```elisp
(with-eval-after-load 'agent-shell
  (define-key agent-shell-mode-map (kbd "C-c w") agent-workspace-session-map))
```

| Key | Action |
|---|---|
| `C-c w` + a key | The app's key, for this agent |
| `C-c w ]` / `C-c w [` | The next / previous agent |
| `M-]` / `M-[` / `` M-` `` / `M-*` | As in the app, without the prefix: the next / previous agent on the stage / the one selected before / the next favourite |
| `C-c w TAB` | Open or fold its pane |
| `v` / `V` (in its canvas or panels, on the stage) | As in the app |
| A click on a tab (its canvas or a panel full size) | Show it |

### With the mouse

| Action | What it does |
|---|---|
| A click on a bar or a pane's header line | Select its agent |
| A click on an issue's id | Read it below the list, as `RET` (an epic's id, the epic; one that blocks an issue, that one) |
| A click on a section's `▾` or `▸` | Fold or open it, as `TAB` |
| A click elsewhere in the issue list | Move the cursor there: no agent is selected |
| A click on a link in an issue | Follow it, as `RET` |
| `mouse-3` on a bar or a header line | Its actions |
| A click on a raised hand's button (the Activity panel's feed, a bar, a header line) | Answer it |
| A click on the mode line's tally | Open its crew's app |
| A click on an agent's name in the mode line of a file of its worktree | Select it |

### With evil

The package binds no Vim states. `M-]`, `M-[`, `` M-` `` and `M-*` need none: evil's states don't bind them, so they work
in every state, insert state too. To have the app's keys in evil's normal and motion states, over evil's own (`c`,
`q`, `j`, `k`), bind each view's keys there once they're bound (`agent-workspace-keymap-bindings`), and type in the
compose line in insert state:

```elisp
(defun my/agent-workspace-evil-keys ()
  "The app's keys in evil's normal and motion states too."
  (dolist (variable agent-workspace-keymaps)
    (unless (eq variable 'agent-workspace-compose-mode-map)
      (let ((map (symbol-value variable)))
        (pcase-dolist (`(,keys . ,command) (agent-workspace-keymap-bindings map))
          (evil-define-key* '(normal motion) map keys command)))))
  (evil-set-initial-state 'agent-workspace-compose-mode 'insert)
  (evil-define-key* '(normal insert) agent-workspace-compose-mode-map
    (kbd "RET") #'agent-workspace-compose-send))

(with-eval-after-load 'evil
  (with-eval-after-load 'agent-workspace-app-keys
    (my/agent-workspace-evil-keys)
    (add-hook 'agent-workspace-keys-bound-hook #'my/agent-workspace-evil-keys)))
```

It runs again each time the keys are bound: the package reinstalled or reloaded, or, by the hook,
[another package's pane](lisp.md#an-extensions-pane) added once the app is loaded. `agent-workspace-keymap-bindings` is
a map's own keys without evil's: evil keeps a state's keys in the map itself, under `<normal-state>`, and a walk of the
map that bound those again would nest them a state deeper each time, till `?` and binding a key took minutes.

## The minimap

The minimap is under the issues. It shows what each agent did over the last 15 minutes, a line each, in the crew's
order, then what the crew's coordinator did.

```text
 CREW  15 minutes                           where now
 ▌A ⚙ ↻ ≡≡≡++>++++>+++> │ ⚙  src/lexer.el:214
 ▌K ⚙   ··············· │ ○  at the desk
 ▌S ⌕   ··≡≡≡+++>!!!!!! │ !  wants to use npm i…
 ⚠ ada + sam: src/lexer.el
 ▌☻ >   ·······→··>>>>> │ ⚙  k4cr at publish
```

| Key | Action |
|---|---|
| `RET` (on an agent's line) | Select its agent |
| `RET` (on the coordinator's line) | Open [the flow's pane](#the-flow) |
| `o` | Open the file it's in, in its worktree at its line (once its turn is over, the one it was last in) |
| `d` | Its branch's changes |
| `RET` or `d` (on a `⚠`) | Both agents' changes to that file |
| `j` / `k` | The next / previous lane |
| `m` (anywhere in the app) | Show or hide the minimap; the crew keeps your choice |

- Each lane starts with the agent's avatar and its role's icon (`▶` for a role without one). The icon is dimmed with the
  avatar: waking, asleep, gone home. It's dimmed alone for a [worker](agents.md#workers) with no issue whose session
  worked on one: the icon of the role it last had. Hover either for the agent's name and role, `ada · builder`.
- A `⚠` in the icon's place: the agent rests behind your branch, which it can't follow, as on its bar. Hover it for
  why.
- A `↻` after the icon: the worker [loops](working-together.md#loops), as on its bar. Once free, it's given the next
  ready issue. The `↻` is in the agent's colour, dimmed with its icon; hover it for what it means. An agent that
  doesn't loop has two blank columns there, so the bars still line up. `L` on a lane turns its loop on or off, and the
  lane shows it at once.
- A `➀` in the `↻`'s place: the agent was [made for one job](agents.md#made-for-one-job), as on its bar. Hover it for
  who made it and the job's first line.
- A `⏸` in the `↻`'s place: you [hold](agents.md#holding-one) the worker, still at work. At rest, its state says it:
  `⏸ held`.
- The last line is always [the coordinator's](#the-coordinators-lane), with no agents too.
- While [the crew is paused](working-together.md#pausing-the-crew), its header says so in place of `15 minutes` and
  `where now`: `CREW ⏸ pausing: 2 finishing`, then `CREW ⏸ paused 12m`. Hover it for since when and who still finishes;
  a click resumes the crew, asking first.
- With [scaling](agents.md#scaling) on, its header shows `⇅` and how many agents the crew has of `max_agents`:

  ```text
   CREW ⇅ 5/8  15 minutes                     where now
   CREW ⏸ paused 12m  ⇅ 5/8
  ```

  - The count is in the warning colour while a limit keeps issues waiting, or keeps the pool below its
    [`min`](agents.md#a-roles-own-options). While the crew is paused, `⇅` and the count are dimmed: scaling is on, but
    does nothing until Resume.
  - Hover it for the limits, what they hold back now, and the last thing scaling did, with why. [The flow's
    pane](#scaling-in-the-flows-pane) says more.
  - In a narrow window `where now` goes first, then the minutes. The pause then says only `paused` or `pausing`.
- A cell is a minute. It shows what the agent did most then: a magnifying glass when it read and searched, a pencil
  when it edited, a play when it ran a command, a hand when it asked you. In a terminal they're `≡`, `+`, `>` and `!`
  (as in the examples here). `·` means nothing.
  - Each tool call counts once, however long it takes in that minute. A minute it waited on its
    [background work](agents.md#waiting-on-its-background-work) counts as a command more.
  - A hand raised shows whatever else it did. Otherwise what it did as often goes edit, command, read.
- A command that only reads counts as reading, not as a command: `cat`, `sed -n`, `grep`, `git log`, `bd show`,
  `cd src && rg x | head`. Each command in it has to be one of `agent-workspace-reading-commands`. One that writes into
  a file (`>`), runs a substitution (`$(...)`) or is left in the background is a command.
- After the bar comes the agent's state. While it works, the file and line it's in this turn follow. While its hand is
  raised, what it asks you follows. Otherwise (before its turn touches a file, done, at the desk), its state is in
  words, dimmed; waiting, what on: `⧖ 2 commands`.
- An agent that did nothing in those minutes has a lane of `·`.
- `⚠` marks a file changed on two branches, committed there or uncommitted in two worktrees: they'll conflict when you
  merge. Agents on one branch (a reviewer on its builder's) count as one.
- No `⚠` between two agents when one's branch contains all the other's commits (a builder that merged another's branch):
  nothing can clash. It shows again once the other changes that file, uncommitted, or commits again. With three agents
  or more on a file, the `⚠` names only those that conflict with another.
- An agent's changed files are checked again when its turn ends and when its branch changes. A branch it leaves no
  longer counts as its.
- Every cell is one column, so the bars line up from lane to lane. A nerd icon is drawn small enough to fit one: about
  0.6 of the text's height. Without nerd icons (or their font) a cell is the terminal's glyph, and a glyph your font
  lacks gives way to one it has.
- A line too long for the window ends in `…`. But when fewer than 12 columns are left after the bar, too few for
  `1 command` or `working`, a lane drops the words rather than cut them to a stub. More minutes take their place, as
  many in every lane, the bars still lined up, and the state's glyph ends the line. Hover over the cells or the glyph for
  the words. The header then says how many minutes the lanes show, without `where now`.
- The minimap is as tall as its lines, with half a line of space above and below (a blank line below, in a terminal).
  With no agents, it's `No agents yet.` and the coordinator's lane.
- Past 10 agents, their lanes scroll (`j`, `k` or the wheel). The `⚠` lines and the coordinator's lane stay in sight.
- It's drawn again as the agents and the coordinator do things, and once a minute while a lane has something, only while
  it's shown.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-minimap` | `t` | nil hides the minimap in new crews |
| `agent-workspace-minimap-lines` | `10` | The most agents' lanes shown before they scroll, here and under treemacs |
| `agent-workspace-activity-minutes` | `15` | The minutes a lane shows, a cell each, beside its words |
| `agent-workspace-minimap-words-width` | `12` | The fewest columns a lane shows its words in; with fewer, it shows more minutes instead |
| `agent-workspace-reading-commands` | `cat`, `grep`, `git log`... | The commands that only read: running one is reading, not a command |

Each agent's activity is kept as long as the longest lane can show: `agent-workspace-activity-minutes` and
`agent-workspace-minimap-words-width` more, 27 minutes.

### The coordinator's lane

The coordinator is the part of the crew that isn't an agent: it gives the issues out and does
[the merges](working-together.md#a-merge) and [the commands](working-together.md#a-command). Its lane starts with a robot,
in a grey of its own (the face `agent-workspace-coordinator`), then has a console in the same grey (`>` in a terminal),
where an agent's has its role's icon. It lines up with the agents'. After the bar, it says what it does now, the first of
these that holds:

| Its state | Its words | When |
|---|---|---|
| A hand, in the warning colour | `asks you: k4cr, no outcome` | It [asks you](working-together.md#no-outcome-reported) something, till you answer |
| At work | `k4cr at publish`, `3 at publish, fyn5 at merge` | It does a step, or several at once. `3 at publish`: a command that runs [for 3 issues](working-together.md#once-for-several-issues) |
| At work | `publish 2, merge 1, load 1` | Several at once, with no room to name them: how many of each step, one that runs for several issues counted once |
| A pause, dimmed | `paused` | The crew is paused, and no step of its is still running |
| At the desk, dimmed | `3 issues wait: no worker is free` | Issues are ready, and it can give them to nobody |
| At the desk, dimmed | `issues unknown` | The issues couldn't be read |
| At the desk, dimmed | `nothing to do` | None of these |

- Hover over the lane for all of it: the whole question first, if it asks you one, or which issues wait. At work,
  there's a line for each repository: which issues run there, at which step, and which wait for it (`agent-workspace:
  8ma4, k5pu, kcmd at publish; fyn5 waits`). A step that holds no repository has its own line, and one that runs alone
  is under `every repository`.
- A cell shows a hand for a minute it asked you, a play for one it ran a step in, a paper plane for one it gave an issue
  in (`!`, `>` and `→` in a terminal). Of several in a minute, the first of these shows. A step that runs for several
  minutes fills each of them.
- The cells come from [the crew's log](#the-crews-log), so they're still there after a restart. With no log kept
  (`agent-workspace-log-days` at `0`), they start with Emacs.
- `RET` opens [the flow's pane](#the-flow), which says more. With no pane to open (no flows in the project, or no agents
  in the crew yet), it says why. `o`, `d` and `L` are for an agent's lane: here they only say so.

## The crew under treemacs

Once you've left the app, the minimap shows under treemacs, while treemacs shows the crew's project. It's as wide as
treemacs. Without treemacs, there's nothing there.

At treemacs's usual 35 columns there's no room for where each agent is, so a lane shows more minutes instead (21 there),
and its state's glyph at the edge. Hover over a lane's cells or its glyph for what the minimap would say after it. [The
coordinator's lane](#the-coordinators-lane) is the last here too.

```text
 CREW · demo                 ▶1 !1
 ▌A ⚙ ↻ ≡≡≡++>++++>+++>>+++>> │ ⚙
 ▌S ⌕   ········≡≡≡+++>!!!!!! │ !
 ▌☻ >   ·············→··>>>>> │ ⚙
```

| Key | Action |
|---|---|
| `RET` or a click (on a lane) | Open the app with that agent selected; on the coordinator's, with the flow's pane open |
| A click on its header | Open the app |
| A click on the mode line's tally | Open the app |

- It's as tall as the minimap, and padded alike. It shows at most 10 agents' lanes, then they scroll with the wheel, the
  coordinator's staying in sight.
- It goes when treemacs closes or shows another project. It isn't shown in the crew's own frame, where the minimap shows
  it all.
- While [the crew is paused](working-together.md#pausing-the-crew), its header says so in place of the project's name:
  `CREW ⏸ paused 12m`. A click there still opens the app.
- With [scaling](agents.md#scaling) on, its header has the minimap's `⇅` and count too: `CREW ⇅ 5/8 · demo`, or
  `CREW ⏸ paused 12m  ⇅ 5/8`. Too narrow for it all, the project's name is cut, then goes.
- Meanwhile, the mode line of the frames not showing the crew says what needs you: hands raised, done, stuck (`!1 ✓1`).
  It says nothing while agents only work. While the crew is paused, a `⏸` comes first, in the crew's own frame too.

| Option | Default | What it does |
|---|---|---|
| `agent-workspace-mode-line-tally` | `needs-you` | `all` counts the working agents too; nil shows nothing, a pause's `⏸` neither |
| `agent-workspace-sidebar` | `t` | nil keeps the crew from treemacs |

## Raised hands

When several agents wait for you, you can answer them from one place. A raised hand's options are buttons under it in
the Activity panel's feed, on its agent's bar and on its pane's header line.

| Key | Action |
|---|---|
| `a` | The next raised hand, across the crew |
| `A` | Answer it |

- A permission's options are agent-shell's own: Allow, Always allow, Reject. They're pressed as they are.
- A question on the agent's canvas (a choice) has its options, answered as its canvas's own Answer button does.
- A question in the agent's session (agent-shell's form, as Claude Code's AskUserQuestion asks), one question with
  one answer to pick, has its options. A button picks it and submits the form, as its own Submit does.
- Such a question with a free answer (its "Other") takes your own words too: type them at `A`'s prompt, or call
  `agent-workspace-hand-answer-text` ([Lisp](lisp.md#raised-hands)).
- A question asked as a permission (Qwen Code's ask_user_question), one question, has its options and takes your own
  words, sent as its answer. agent-shell's own Submit sends none. Other kinds' questions: [What holds, kind by
  kind](roles.md#what-holds-kind-by-kind).
- Anything else (several questions, a field to fill) has "Go to it", which opens the agent's pane at the question: its
  view, with the cursor on it.
- From elsewhere (a chat on your phone, your own command), a hand's questions, one or several, each with its options,
  are read with `agent-workspace-hand-questions`, answered at once with `agent-workspace-hand-answer-questions`, or
  declined with `agent-workspace-hand-decline-questions` ([Lisp](lisp.md#raised-hands)).
- An agent that runs several commands at once may ask for several permissions. Each has its own line and buttons in the
  feed, and a button answers its own request, in any order. The bar, the header line and `A` have the latest one's. The
  hand stays raised until all are answered. Rejecting one interrupts the agent's turn, which refuses the others too.
- When you answer from the feed, it says what you picked: "→ Allow (you)".
- A hand answered in its session leaves the feed.
- While its question or its permission in its session waits, the agent's hand stays raised, even if it goes on with
  another tool call, or you send it a prompt meanwhile (one steered into its turn included). It's working again once
  that's answered.
- Asking for several at once (two permissions), its hand is raised for the latest one. Once that's answered, it's
  raised for the one before, until none waits.

## The branches to merge

`b` in the app lists every branch waiting to be merged, in the stage's place. The issues and the minimap stay. `q` gives
the stage back, as killing its buffer does.

<p align="center">
  <img src="images/branches.png" width="640" alt="The branches to merge, in the stage's place: each agent's branch, ahead and behind, whether it merges cleanly, its agent's state">
</p>

```text
 BRANCHES TO MERGE   demo → main                                        4
  Agent   Branch                        Ahead Behind  Merges     Now
▸ ▌K ken  feat/demo-6-tokens-numbers        3      0  cleanly    done, have a look
  ▌K ken  fix/demo-2-parser-recover         1      4  conflicts  done, have a look
  ▌A ada  feat/demo-1-strings-escapes       2      0  cleanly    demo-1
  ▌M mia  feat/demo-9-comments              1      2  cleanly    forgotten
```

| Key | Action |
|---|---|
| `j` / `k` | The next / previous branch |
| `RET` | Its commits, in Magit's log (`main..feat/demo-6-…`); without Magit, `git log`'s |
| `d` / `M` | Its changes / merge it, as on a bar, without asking which; a forgotten agent's branch is deleted once merged |
| `D` | Delete it, once you say so, after showing its commits; never one an agent is on |
| `gr` / `q` | Work it out again / the stage again |

- It lists each agent's branches with commits your branch hasn't, in the stage's order, the one it's on first. Then come
  those kept from agents you've forgotten, dimmed.
- Each row shows how far the branch is ahead of your branch and behind it, and whether it would merge cleanly or with
  conflicts. That's worked out with `git merge-tree`, without touching your checkout (git 2.38 or later; with an older
  git, it says nothing there).
- It's worked out as it opens, on `gr`, after `RET`, `d`, `M` or `D`, and when an agent's turn ends while it's shown;
  never on a timer.
- Merging works as from a bar ([Merging](agents.md#merging)).
