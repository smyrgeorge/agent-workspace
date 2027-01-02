;;; agent-workspace.el --- A crew of coding agents on one project  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-5
;; URL: https://github.com/smyrgeorge/agent-workspace
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (agent-shell "0.99.0") (agent-ui "0.1.0"))
;; Keywords: tools, convenience

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; The agent workspace: a crew of coding agents on one project, each with
;; a name, a role, a colour and a state, run from one app in Emacs.  Each
;; agent is an agent-shell session in its own git worktree, on a branch of
;; its own for each piece of work; its role (a Markdown file: its tools,
;; its permission mode, its instructions) says what it does and may do.
;; The app shows the crew's issues (Beads') beside a stage where every
;; agent has a pane, an Activity panel where they talk and what they do
;; shows, and raised hands (a permission, a question) answered from one
;; place.  The crew's coordinator gives each free worker the next ready
;; issue, and moves it on to the next role as its part ends; agents take
;; events from outside (bin/agent-workspace, the shell's way in).
;;
;; Setup:
;;
;;   (require 'agent-workspace)
;;   (server-start)          ; bin/agent-workspace reaches Emacs through it
;;   (agent-workspace-mode 1)
;;
;; M-x agent-workspace-open opens the current project's crew (C-u: in the
;; window you're in).  `agent-workspace-mode' ties it to Emacs: its agents'
;; worktrees named, the app's buffers shown where they belong, every session
;; told what it is in a crew, the crews' agents stopped as Emacs quits.  Only
;; this file is loaded with Emacs; the rest the first time it's used.  It needs
;; bd (Beads: the crew's issues) and git.  See the README for more.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;; ====== OPTIONS ======

(defgroup agent-workspace nil
  "A crew of coding agents on one project, run from one app."
  :group 'tools
  :prefix "agent-workspace-")

;; WHO AN AGENT WORKS WITH
;; You, always. Its crew's other agents, and events from outside, only while
;; these say so (both on by default): each one off, refused, its keys
;; saying so, what was left queued kept and not delivered.
(defcustom agent-workspace-agents-talk t
  "Non-nil: the crew's agents talk to each other:
their messages (as the crew's switch says: the option
`agent-workspace-talk', T) and their issues handed on from role to role
\(a role's hands-to).  nil: they never do, each works only with you: a
message refused, T off, a role's hands-to ignored (it's told to hand
nothing on), messages left queued not delivered (see AGENTS ASKING EACH
OTHER and WORK HANDED ON THROUGH ISSUES below)."
  :type 'boolean
  :group 'agent-workspace)

(defcustom agent-workspace-outside-events t
  "Non-nil:
events from outside (bin/agent-workspace send from the shell or a
script, --from SOURCE) reach the crew, through its inbox.  nil: refused,
nothing but you prompts an agent; events left queued not delivered (see
THE INBOX below)."
  :type 'boolean
  :group 'agent-workspace)

;; ITS PERMISSION MODE
;; Claude Code's (`agent-workspace-modes'): an agent's own (e, C-u c), else
;; its role's (its file's mode:; the starters have none), else
;; `agent-workspace-permission-mode': auto, Claude deciding what needs your OK. The bar
;; shows it.
(defcustom agent-workspace-permission-mode "auto"
  "The permission mode an agent starts in (Claude Code's id)
when neither you (e, c with a prefix argument) nor its role (mode:)
chose one.  auto: Claude decides what needs your OK.  nil: Claude Code's
own default."
  :type '(choice (const :tag "Claude Code's" nil) string)
  :group 'agent-workspace)

;; AGENTS
;; An agent of a project's crew (agent-workspace-core.el): a name
;; ("ada": a lowercase letter, then lowercase letters, digits or -), a role
;; ("builder"), a colour (one of the theme's ANSI faces, its role's or a free
;; one by default: `agent-workspace-colours'), an agent kind (its role's kind:,
;; else `agent-workspace-kind'; one of `agent-workspace-kinds': claude-code,
;; codex, gemini-cli...), its session, its worktree, its state and the issue
;; you gave it.
(defcustom agent-workspace-kind 'claude-code
  "The kind of agent a role without kind: runs:
a key of `agent-workspace-kinds' (agent-shell's identifier: claude-code,
codex...)."
  :type 'symbol
  :group 'agent-workspace)

;; MAKING ONE
;; M-x agent-workspace-new (agent-workspace-new.el; the app's c) asks
;; its role or a crew, "Role or crew:" (a row of columns each: its icon, what
;; it does, how many run of its max, its model, mode, labels with their ready
;; issues, hands-to, the role it replaced; fewer in a narrow minibuffer; one
;; at its max dimmed, refused; grouped under dividers: local, project,
;; starters, then the crews (see CREWS below), then the role and crew files
;; left out, refused naming file and line), then, a role picked, its name:
;; left empty, one from `agent-workspace-names' whose initial no agent has;
;; C-u: its model, permission mode and colour too. A crew picked: the agents
;; it lacks made at once, nothing more asked. c on a ready issue makes an
;; agent for it: no crews offered there. From Lisp:
;;   (agent-workspace-create :role "builder" :name "ada" :issue "proj-a1b")
;; (an issue's id: its worktree on the issue's branch, see ITS BRANCHES; its
;; first message, "Work on proj-a1b: TITLE"); from the shell, bin/agent-workspace new --role builder [--name ada] [--prompt TEXT]
;; (agent-workspace-request.el), replying JSON. A step failing says
;; which: its worktree not made, nothing is; its session not started, it's
;; stuck saying why.

;; WHAT YOU DO TO ONE
;; It's interrupted, killed (gone home: the issue you gave it, still in
;; progress and its, goes back to open), restarted fresh, put to sleep, woken,
;; renamed, recoloured, forgotten (out of the crew). Only you prompt it
;; (`agent-workspace-send').

;; ROLES
;; What each kind of agent does and may do (agent-workspace-roles.el):
;; a Markdown file each, NAME.md, as Claude Code's own agents are: a front
;; matter (its tools allowed without asking, its tools denied, its model,
;; permission mode, effort, labels, how many may run, whether it leads, icon,
;; colour), then its instructions. The starters ship in starters/roles/ (scribe,
;; investigator, builder, reviewer, tester, documenter, triager, planner,
;; designer, security, profiler, lead); a project's own, in its
;; .agent-workspace/roles/ (committed), and yours for it, in its
;; .agent-shell/agent-workspace/roles/ (out of git), add to them; a later
;; one replaces one of the same name: starter < project < local (M-x
;; agent-workspace-copy-role copies a starter, or a project's role into your
;; local ones, to change it there). Its tools and permission mode are
;; enforced by Claude Code (its options), not only told. Its tools, deny and
;; instructions may name {main} (the main checkout), {main-branch}, {name},
;; {project}, {command}, {agent-workflow} and what packages add
;; (`agent-workspace-role-placeholders'), filled in as its session starts:
;; the reviewer's rules name its two merges exactly, no * before merge. A
;; file's problems
;; are warnings naming its file and line (an error leaves the role out: no
;; description, a name, mode, max, colour or tool that isn't one); M-x
;; agent-workspace-check-roles lists them all.

;; CREWS
;; The agents a crew should have, made at once (agent-workspace-crews.el): a
;; Markdown file each, NAME.md, its front matter as a role's: a description and
;; its agents (roles with counts: agents: scribe, builder 2, reviewer). Its
;; roles a worker can take make that many workers (see LOOPS), its others an
;; agent of the role each. It may name
;; the flows it works by (flows: build): picked, it offers to add those the
;; project lacks (agent-workspace-flow-starters.el).
;; The starters ship in starters/crews/: small
;; (scribe, builder: you review), full (scribe, builder, reviewer), extended
;; (full, with two builds at once); a project's own go in
;; its .agent-workspace/crews/ (committed), yours in its
;; .agent-shell/agent-workspace/crews/ (out of git), a later one replacing
;; one of the same name: starter < project < local. In c's menu, after the
;; roles: a row each, its icon, name, description, its agents, and what it
;; would add here (+ scribe, worker 2), or, dimmed and refused, nothing to
;; add. Picked, it makes as many as it counts, less the crew's workers and its
;; agents of each other role (asleep and gone home ones counting, and those crew.json keeps
;; while the crew isn't running), no name asked, as c makes one with its
;; name left empty; the room says who was made ("crew full: +
;; scribe ada, worker ken, worker rex"). It only adds: an agent beyond its count,
;; or of a role it doesn't list, stays as it is. A file's problems are
;; warnings naming file and line; an error leaves it out (a role that isn't
;; the project's, a count that isn't one, over its role's max:); M-x
;; agent-workspace-check-roles lists them too.
;; From the shell, bin/agent-workspace crew NAME, replying JSON with the
;; agents made.
(defcustom agent-workspace-crews-directory ".agent-workspace/crews"
  "Where a project keeps its own crew files, committed:
shared with whoever works on it."
  :type 'string
  :group 'agent-workspace)

(defcustom agent-workspace-local-crews-directory ".agent-shell/agent-workspace/crews"
  "Where a project keeps your own crew files, out of git.

Where a project keeps your own crew files, out of git (.agent-shell/ is
ignored): relative to its main checkout.  They replace the project's and
the starters of the same name."
  :type 'string
  :group 'agent-workspace)

;; ITS STATES
;; waking up, at the desk (waiting for you), working (its turn's time counted
;; from its start), hand raised (a permission, a question: agent-shell's, or
;; one waiting on its Agent UI canvas), done (until you look: its session
;; shown), napping (its loop is on and nothing is ready for it: see LOOPS), stuck
;; (an error), asleep, gone home. They follow its session's events, never
;; polled.

;; LOOPS
;; (agent-workspace-coordinator-dispatch.el) A worker's loop is a switch: on,
;; the coordinator gives it issues; off, it gets only what you give it, as an
;; agent with a role of its own (a lead, a scribe) always does. On for a new
;; worker (in a project whose issues Beads tracks); L turns one's on or
;; off (↻ on its bar; kept in crew.json). Once free (its turn ended, the issue
;; it had closed or handed over: still in progress, it's reminded, then you're
;; asked: agent-workspace-coordinator-unfinished.el), it's given the next
;; issue: one you gave it first, else the next ready one, of any role with
;; labels that doesn't lead, within the pool's limits
;; (agent-workspace-coordinator-pool.el), claimed for it (two never get the
;; same one), on its branch (see ITS BRANCHES), its session fresh for it. None
;; left: it naps (☾ "napping: nothing to do"), said once in the room and
;; notified, and wakes when one comes (.beads changing; a look every
;; `agent-workspace-loop-check' minutes). A failure (its turn's error, its
;; session not started, bd failing, changes not committed in its worktree:
;; nothing claimed) is tried again
;; `agent-workspace-loop-retry' seconds later (not an issue whose branch
;; another agent still uses: left for later, the next one given); after
;; `agent-workspace-loop-failures' in a row it stops, stuck, saying why. A
;; crew started again brings a looping worker back awake: it's given the next
;; ready issue (one you put to sleep stays asleep).
(defcustom agent-workspace-loop t
  "Non-nil: the coordinator gives issues without you:
a new worker has its loop on from the start (said in the room), and a crew
started again brings its looping workers back awake.
nil: a new worker's loop is off (L turns it on), and a crew started again
brings its looping workers back asleep: reopening never starts work by
itself, waking one does."
  :type 'boolean
  :group 'agent-workspace)

;; ITS WORKTREE
;; Always its own (agent-workspace-worktree.el):
;; .agent-shell/worktrees/NAME of its project (ada), made with it on the
;; branch agent/NAME (from the main checkout's HEAD), locked with its name as
;; the reason ("agent ada, crew of doom"), kept when it stops (started again
;; on the branch it's on), moved when it's renamed (e; not while it works),
;; not when its role changes. One of its named otherwise in
;; .agent-shell/worktrees (ROLE-NAME, as they were named before) is moved
;; there as its session starts, its work with it. A project that isn't a git
;; repository, or has no commit, has no crew. .agent-shell/ is kept out of
;; git (the repository's info/exclude, if no .gitignore does it). Forgetting
;; an agent removes its worktree and branches when they hold nothing the
;; main checkout hasn't; else you're shown what they hold (each of its
;; branches) and asked.

;; ITS BRANCHES
;; A branch of its own for each piece of work, in its worktree, made as the
;; work starts (worktree.el); its bar shows the one it's on. An issue given to
;; it (t, the room's offer, the coordinator, :issue: `agent-workspace-give',
;; core.el) gets TYPE/ID-SLUG (fix/proj-18-minimaps-dividers-dont-line: fix/ a
;; bug, feat/ a feature, else its type, task/...; then its title's first 4
;; words, small ones dropped), from the main checkout's branch as it is
;; then; the agent never renames it (it's told so, session.el). One of the
;; issue's there already (TYPE/ID-..., any type, any words: given back, its
;; title changed since) checked out again, taken from another agent at rest. Given while it works, as the
;; issue's prompt starts its next turn. Its worktree with changes not
;; committed takes none: refused, saying which branch has them (as its turn
;; starts: it stays, said). A prompt of yours at rest (the room, #, its
;; session: agent-shell's input-submitted) gets a branch named from its first
;; words (lowercase, an "Area: " dropped, at most 48 characters), where it is
;; (no file changes); not a / command, nor what it's only told (a merge, an
;; event). Between pieces of work it rests on
;; agent/NAME at the main branch's tip, fast-forwarded there again as its
;; session and each turn start (agent-workspace-rest-follows-main; one with
;; commits of its own there or changes not committed stays, said once and
;; marked held, a ⚠ on its line and lane, until it's free):
;; nothing is merged from it (one with work from before keeps it, merged as
;; before). A
;; branch it leaves holding nothing (a question, an investigation) is
;; deleted. Each is noted as its agent's in the repository's config
;; (branch.BRANCH.agent-workspace-agent).
;; M-x agent-workspace-review (d): a branch's changes in magit
;; (MAIN...BRANCH); M-x agent-workspace-merge (M): merged into the main
;; checkout, always with a merge commit naming it (--no-ff, never a
;; fast-forward), the agent told, the branch deleted and the agent back at
;; rest (not while it works or has changes not committed: M again later).
;; Both on the branch it's on, or asked which when others of its hold work.
;; b in the app: the branches waiting to be merged, in the stage's place
;; (agent-workspace-worktree-branches.el; the issues, minimap and room stay):
;; each crew agent's with commits the main branch hasn't (in the stage's
;; order, the one it's on first), then those kept from forgotten agents
;; (noted as theirs; dimmed). A row: its agent, the branch (cut with … to
;; fit), its commits ahead of the main branch and behind it, whether it
;; merges cleanly or with conflicts (git merge-tree: no checkout touched;
;; nothing said with a git older than 2.38), its agent's state. RET its
;; commits, d its changes (both where you came from, as d on a bar), M merges
;; it (asking nothing; a forgotten agent's the same way, deleted once merged,
;; nobody told), D deletes it (asked, its commits shown; never one checked
;; out), gr again, q the stage back as it was. Worked out as it opens, on gr,
;; after RET, d, M or D, and at an agent's turn's end while it's shown; never
;; on a timer.

;; ITS NAME ON IT, IN EMACS
;; (agent-workspace-worktree-names.el) Its worktree's files belong to the
;; project "PROJECT · NAME"; their mode line shows the agent ("▌A ada ·
;; builder", in its colour; a click selects it) and their tab starts with its
;; avatar. A worktree a forgotten agent left shows its name dimmed.

;; ITS SESSION
;; agent-shell's (agent-workspace-session.el), in its worktree, its
;; buffer "ada · builder". Its role's model, tools and MCP servers, its
;; permission mode (see ITS PERMISSION MODE above); in its system prompt, after what every session is told, who it is
;; and how it works, then its role's instructions; in its environment its name
;; (BEADS_ACTOR, AGENT_WORKSPACE_AGENT), the project
;; (AGENT_WORKSPACE_PROJECT) and its issues (BEADS_DIR).

;; CLOSING A CREW
;; `agent-workspace-close' (and quitting Emacs) stops every agent at once,
;; asking nothing, and leaves no process of theirs: what hasn't exited
;; `agent-workspace-exit-timeout' seconds later is killed. Their worktrees stay.

;; THE ROOM, IN THE ACTIVITY PANEL
;; One chat for the whole crew, and all it does (agent-workspace-room.el),
;; in the Activity panel (agent-workspace-room-pane.el): a bar last on
;; the stage, after the pulse's and the monitors' (its latest line on its
;; right; hands raised, events waiting), RET, TAB or a click opening it in
;; place as a pane's; V there full size, the stage's whole place (V again,
;; or 1, the stage); open, folded or full size, crew.json keeps it. Its feed:
;; each agent's turns (their answers' first lines), the issues it files,
;; claims, labels, hands on and closes (as they change, fetched before and
;; after: never yours, nor what was there as the app opened), the ready ones
;; offered, the crew's changes (an agent joining, going home, started again,
;; stuck), raised hands, messages between agents and events, monitors
;; firing, merges, your messages (the compose line's, and those typed in an
;; agent's session or answered on its canvas: you → ada; what the app sends
;; an agent isn't yours). Each line talk (yours, the answers) or the crew's
;; activity, in groups (`agent-workspace-room-kinds'); F filters it: all,
;; talk, activity, hands, issues, messages, monitors, an agent's. RET on an
;; issue's line reads the issue, on another opens its agent's pane. Its
;; compose line: #ada to ada, #builders to the first free builder, #all to
;; everyone, no # to the selected agent; busy, it gets it after its turn; #
;; at its start offers the agents, roles and all as it's typed (with Corfu;
;; TAB completes it), M-p / M-n your messages; a line of text
;; (`agent-workspace-compose-lines'), growing into the feed as its text needs,
;; up to 5 (`agent-workspace-compose-max-lines') or half the panel. # in the
;; app talks to the agent there, the panel opened. Kept per project, per
;; machine, in .agent-shell/agent-workspace/room.jsonl.

;; RAISED HANDS, ANSWERED FROM ONE PLACE
;; (agent-workspace-hands.el) A permission's options are agent-shell's
;; own buttons, pressed as they are; a question on an agent's canvas (a
;; choice) its options, answered as its Answer button does; anything else,
;; "go to it". They're buttons under the hand in the room, on its agent's bar
;; and header line; A picks one, a goes to the next hand.

;; THE INBOX
;; Events from outside for an agent, a role or everyone
;; (agent-workspace-inbox.el): bin/agent-workspace send --to ada|#builder
;; |#all [--from ci] TEXT. Queued, kept in .agent-shell/agent-workspace/
;; inbox.jsonl (a restart keeps them), delivered when the agent is free (never
;; waking one asleep), one at a time, as data from its source, never
;; instructions; the turn it starts runs in its own mode (or
;; `agent-workspace-event-mode''s: plan, it reads and investigates, editing
;; asks you, its own mode back after). In the room:
;; queued ([Send now] [Drop]), delivered, dropped; ✉N on its agent's bar; P
;; pauses them all. Limits: 20 an hour from a source, 100 a day for an agent.
;; E lists them in the Activity panel's feed's place: RET sends one now, d
;; drops it, M-up / M-down move it, o turns its source off for its agent or
;; everyone (kept in crew.json), q the feed again. None delivered in `agent-workspace-inbox-quiet-hours'.
;; Only with `agent-workspace-outside-events' (E and P: while messages use
;; it too).

;; AGENTS ASKING EACH OTHER
;; A direct message for a question (agent-workspace-messages.el), from
;; an agent's shell: bin/agent-workspace send --to ken TEXT. T in the app: may
;; they, off / ask me (each waits in the room for [Send] [Edit] [Drop]) / on,
;; kept in crew.json; on for a new crew (`agent-workspace-talk'); a role's
;; talks-to: names the roles it may message without your OK while it asks.
;; Through the inbox: delivered when free, framed as from the sender
;; (data, not your instructions); the reply goes back to the sender, as an
;; answer. In the room, each exchange a thread: TAB folds it, x stops it (or
;; lets it go again), [Answer] answers for the agent it's for. A thread waits
;; for your OK after 5 messages without you; an agent sends at most 10 an
;; hour. Each agent is told its crew and how to message (what it may without
;; your OK, never waiting on another agent). Only with
;; `agent-workspace-agents-talk'.

;; THE CREW FROM THE SHELL
;; (agent-workspace-request.el) bin/agent-workspace status: the crew
;; as JSON, each agent's state in its bar's words, loop, issue, branch,
;; changed files, raised hand and events waiting, then the files two agents
;; changed, the room's offers still standing and the talk setting. give
;; ISSUE --to NAME, wake NAME, sleep NAME and loop NAME on|off do what t, Z
;; and L do, said in the room by who did them ("shell gave proj-a1b to
;; grace"). From an agent's shell (AGENT_WORKSPACE_AGENT) those four are
;; refused unless its role leads (leads: true in its file: the starter
;; lead, which answers about the crew and runs it on your word, never
;; starting work by itself, its context saying so: session.el); status
;; answers anyone. new too, but an agent whose role names the roles it may
;; make (spawns: tester) makes one of them for one job (new --once), at most
;; `agent-workspace-spawn-limit' at once.

;; WORK HANDED ON THROUGH ISSUES
;; (agent-workspace-handover.el) A role's hands-to: names where its
;; finished issues go (investigator -> builder -> reviewer, a reviewer's
;; changes back to the builder): roles in order, the first the crew has an
;; agent of; any: every role with labels, the agent picking; returns-to:
;; where work goes back. Every agent is told the project's roles and their
;; labels. Each agent is told how: the label changed to
;; the next role's, the issue open and unassigned, notes for them; given back
;; for changes, nobody's. The first free agent of
;; that role gets it (t, or the coordinator). The room says each hand-over. Only
;; with `agent-workspace-agents-talk': without it, an agent whose role hands
;; on is told to hand nothing on, only to tell you. A ready issue of a role
;; is still offered to its first free agent, for you to give.

;; THE SAVED CREW What the crew is, not its state, saved per project on this
;; machine, not committed: .agent-shell/agent-workspace/crew.json, beside the
;; room and the inbox (agent-workspace-saved.el), JSON, read as data, never
;; evaluated. Each agent's name, role, colour (its model, mode and effort when
;; not its role's), whether it's asleep, whether it loops, its open panels by name
;; (never their data); the layout; never its branch (its worktree keeps the one
;; it's on). Written when the crew changes (a panel opened or closed too), one
;; agent a line; closing the crew leaves it as it was. `agent-workspace-open'
;; with no crew running starts it again from there: every agent fresh, in its
;; worktree, its role as it is now, its panels opened again there, asleep ones
;; asleep, looping ones awake taking ready issues (asleep with
;; `agent-workspace-loop' nil), the others waiting for you; one that can't
;; start stuck, saying why; a panel whose file is gone skipped, said; a wrong
;; agent left out, said by its place and name; a file that isn't JSON or isn't
;; a crew said, nothing started. gR reads it again (after an edit), asking
;; before it starts or forgets one, or turns a loop on.

;; THE APP M-x agent-workspace-open, from inside a project (outside one, asked
;; which): its crew's own workspace, "crew · PROJECT" (a persp-mode one if it's
;; on; agent-workspace-app.el); C-u, or M-x agent-workspace-open-here: in the
;; window you're in. A project that can't have a crew (not a git repository, no
;; commit yet) says why (`agent-workspace-no-crew-function' can offer
;; more). The first time, the stage is empty: c makes an agent, or a crew (see
;; CREWS). Two columns: - the issues
;; (agent-workspace-issues.el), on the left: those that wait for you, when
;; there are any, by the step they're at, the most recent first in each; in
;; progress, ready and blocked, each by the role they're for (those at a step
;; the coordinator does under automatic) then by epic (its heading, its issues
;; under it, those of none last), deferred, done today, each its type
;; before its id (its icon, `agent-workspace-issue-types'; its first letter in
;; a terminal);
;; moving onto one selects no agent; RET (or a click on its id) on one
;; reads it below the list (agent-workspace-issues-reader.el: its labels, who
;; holds it, its sections, its story, links; j and k in the list showing
;; the next; o moving it to the stage's place and back,
;; `agent-workspace-issue-view-place' where it's read first; q closing
;; it); - the stage
;; (agent-workspace-app-stage.el): every agent a pane, its favourites first (in
;; the order marked: a star before their names), then in role order; the
;; selected one's open (its session; below it its Agent UI, as in any session's pane
;; (agent-ui-pane.el): its canvases (its own, ask...) and panels laid out to
;; use the room; v into them (again: the next), V Agent UI taking the whole
;; pane; a question there takes no focus, its hand says it), the others folded
;; to a bar (◫2: its panels). Its line (a bar, the open pane's header line)
;; shows first on its right its context used, 20% (agent-shell's colours:
;; yellow from 60%, red from 85%; its tokens and cost on hover), drawn again as
;; agent-shell reports it. It arranges itself (`agent-workspace-frame-p': a
;; window manager of yours can leave its frame alone).  q leaves it (the crew
;; goes on: see THE CREW UNDER TREEMACS below); Q, its workspace killed, or
;; quitting Emacs close it at once: every agent exits, no question asked.
;;
;; THE CREW UNDER TREEMACS (agent-workspace-app-sidebar.el)
;; Once you've left the app, while treemacs shows the crew's project (in any
;; frame but the crew's), its lanes are under treemacs: a line an agent (its
;; avatar and role's icon, its last minutes that fit, its state), then the
;; coordinator's, CREW · PROJECT and the tally over them; RET or a click on a
;; lane: the app, that agent selected (the coordinator's: the flow's pane). treemacs hidden, or on another project: the mode line
;; shows the crew's hands raised, done and stuck (` !1 ✓1 `; nothing for
;; working agents), a click opening the app. `agent-workspace-sidebar' nil:
;; never under treemacs; `agent-workspace-minimap-lines' its most lanes, as
;; the minimap's; `agent-workspace-mode-line-tally': needs-you, all (working
;; too) or nil.
;;
;; Keys (agent-workspace-app-keys.el: Emacs's; evil's states yours to add):
;;   the issues   j / k the next / previous issue, RET (l, o, a click) the
;;                issue below the list (on an epic's heading, the epic), t
;;                give it to an agent, c a new agent (for it), gr read them
;;                again
;;   the issue    n / p the next / previous issue, l / r back and forward
;;                through the links, RET follow one, TAB fold a section, c
;;                comment, t give it, # ask the lead, e edit it
;;                (`agent-workspace-issue-edit-function'), d its branch's
;;                changes, gr again, o below the list / in the stage's
;;                place, q close it
;;   the bars     j / k the next / previous agent (the cursor in its pane),
;;                RET its pane, TAB open or fold
;;   both         c a new agent, i interrupt, K kill (gone home), X forget
;;                (out of the crew, asked first), r restart
;;                fresh, Z sleep or wake, e edit (name, colour, role, mode,
;;                model, effort), d its branch's changes, M merge its branch, b the
;;                branches to merge (see ITS BRANCHES), v its
;;                Agent UI (the cursor there; again: the next view), V
;;                Agent UI full size (again: back), I its issue, L its
;;                loop on or off, * mark or unmark a favourite (first on the
;;                stage), p pin or unpin it (scaling never removes a pinned
;;                one), h hold or release it (held, its chat stays:
;;                holds.el), a the next raised hand, A answer it, f + a
;;                letter the agent whose name starts with it, gr lay the app
;;                out again, gR read crew.json again, gp pause the crew, gP
;;                pause it now (turns interrupted), go resume it
;;                (agent-workspace-pause.el), q leave, Q close, ? the
;;                keys of where you are (its own first), then the app's
;;   its session  the same after a prefix of yours
;;                (`agent-workspace-session-map'), and ] / [
;;                the next / previous agent; a click on its header line or a
;;                bar selects it, mouse-3 its actions
;;   its canvas,  v / V as above; a click on a tab shows it
;;   its panels
;;   everywhere   M-] / M-[ the next / previous agent on the stage (from the
;;                selected one, in its bars' order), M-` the one selected
;;                before it (again: back), M-* the next favourite (from the
;;                selected one, in the order marked, wrapping), the cursor in
;;                its pane: in each of the above, an agent's session too
;;                (`agent-workspace-mode-map'); M-] / M-[ not in a terminal,
;;                where they start its escape sequences

;; WHAT AN AGENT IS TOLD
(defcustom agent-workspace-system-prompt t
  "Non-nil: a crew's agent is told what it is as its session starts.
Who it is and how it works in its crew, then its role's instructions
\(`agent-workspace-agent-context'): after agent-shell's system prompt
for an agent that takes one, else first in its first message.  nil: tell
it yourself, with `agent-workspace-agent-context'."
  :type 'boolean
  :group 'agent-workspace)

;; ITS PERMISSIONS
(defcustom agent-workspace-session-rules-function nil
  "Function answering an agent's permission requests by its role's rules.
For an agent other than Claude Code (which takes its tools as options):
called in its session's buffer as it starts, with its rules, a plist
\(:tools RULES :deny RULES) in Claude Code's syntax.  nil: none, its
requests asked of you."
  :type '(choice (const :tag "None" nil) function)
  :group 'agent-workspace)

;; ITS KEYS IN AN AGENT'S SESSION
(defvar agent-workspace-session-map (make-sparse-keymap)
  "The app's keys in an agent's session, after a prefix of yours.
Bind it in `agent-shell-mode-map': (define-key agent-shell-mode-map
\(kbd \"C-c w\") agent-workspace-session-map).  Its keys are bound once
the rest of the agent workspace is loaded; ? lists them there.")

(defvar agent-workspace-mode-map (make-sparse-keymap)
  "The app's keys everywhere in it, a session too: M-], M-[, M-\\=`, M-*.
On in every buffer while `agent-workspace-mode' is, each key bound only
in the app's own windows, in its frame.  Its keys are bound once the rest
of the agent workspace is loaded (agent-workspace-app-keys.el).")

;; ====== AN EXTENSION'S PANE ON THE STAGE ======

;; Another package's pane, a bar on the stage as the monitors'
;; (agent-workspace-extra-pane.el): added here, so that adding one as
;; Emacs starts loads nothing.
(defvar agent-workspace--extra-panes nil
  "The panes other packages add to every app's stage: ((NAME . PANE)...).
In the stage's order.  PANE is a plist, see `agent-workspace-pane-add'.")

(declare-function agent-workspace--extra-added "agent-workspace-extra-pane")
(declare-function agent-workspace--extra-removed "agent-workspace-extra-pane")

(defun agent-workspace-pane-add (name &rest pane)
  "Add a pane NAME (a symbol) to every crew's app, a bar on its stage.
The bar comes after the monitors', before the Activity panel's; its key
opens the pane, the keys of the pulse's bar work on it.  Added again, it's
replaced.  PANE is a plist:

:title     its name on its bar, \"Machines\"
:icon      the letter in its icon, \"M\"
:mode      its buffer's major mode, derived from `special-mode'.  The
           variable MODE-map holds its own keys, bound before the pane is
           added; the app's keys go under them
:key       the key that opens it anywhere in the app, \"H\"
:command   what that key runs: your command, which calls
           (agent-workspace-pane-open NAME)
:label     what ? says of that key, \"the machines\"
:labels    what ? says of its own keys: ((COMMAND . \"cancel it\")...)
:line      a function of the project: the rest of its line, (LEFT .
           RIGHT), two strings, RIGHT cut to what fits
:components  a function of the project and of Agent UI's context: the
           components it shows
:shown, :hidden  functions of the project: its pane now in a window, no
           longer in any.  Read what it shows only between the two

Call `agent-workspace-pane-changed' when what it shows changes.  Added
once the app is loaded, `agent-workspace-keys-bound-hook' is run."
  (declare (indent 1))
  (setq agent-workspace--extra-panes
        (append (assq-delete-all name agent-workspace--extra-panes) (list (cons name pane))))
  (when (featurep 'agent-workspace-parts)
    (agent-workspace--extra-added name)))

(defun agent-workspace-pane-remove (name)
  "Remove the pane NAME from every crew's app, its key unbound."
  (when-let* ((pane (alist-get name agent-workspace--extra-panes)))
    (setq agent-workspace--extra-panes (assq-delete-all name agent-workspace--extra-panes))
    (when (featurep 'agent-workspace-parts)
      (agent-workspace--extra-removed name pane))))

;; ====== WHERE IT IS ======

(defconst agent-workspace--directory
  (file-name-directory (or load-file-name buffer-file-name))
  "Agent workspace's folder, this file's: its command's, skill's and starters'.")

(defconst agent-workspace-command
  (expand-file-name "bin/agent-workspace" agent-workspace--directory)
  "The command bin/agent-workspace, its full path.
What you and your scripts run from the shell, and what a crew's agent
runs to see its crew and message another.")

(defconst agent-workspace-skill
  (expand-file-name "skills/agent-workspace/SKILL.md" agent-workspace--directory)
  "The agent-workspace skill: how a crew works, for its agents.
Its references/ beside it: writing an issue, a role, a monitor, a flow.")

;; ====== ITS PARTS, LOADED WHEN NEEDED ======

;; Only this file is loaded with Emacs; the rest (agent-workspace-parts.el)
;; the first time a command is used, or bin/agent-workspace asks.  What
;; asks whether there's a crew (`agent-workspace-frame-p',
;; `agent-workspace-agents'...) isn't autoloaded: ask it once
;; `agent-workspace-core' is loaded (`featurep'), or it loads it all.
(dolist (fn '(agent-workspace-request agent-workspace-select agent-workspace-pane-open))
  (autoload fn "agent-workspace-parts"))
(dolist (command '(agent-workspace-open agent-workspace-open-here agent-workspace-new
                   agent-workspace-check-roles agent-workspace-copy-role agent-workspace-add-flow))
  (autoload command "agent-workspace-parts" nil t))
;; Those this file calls, for the byte-compiler (the autoloads above are made
;; as it loads).
(declare-function agent-workspace--place-blocks "agent-workspace-place" (place blocks))
(declare-function agent-workspace--quit-h "agent-workspace-session" ())
(declare-function agent-workspace--shades-start "agent-workspace-shades" ())
(declare-function agent-workspace--shades-stop "agent-workspace-shades" ())
(declare-function map-elt "map" (map key &optional default testfn))
(declare-function map-nested-elt "map" (map keys &optional default))
(defvar agent-shell--state)

;; ====== WHAT EVERY AGENT IS TOLD ======
;; Worked out as its session starts, kept in its config
;; (:agent-workspace-context, agent-workspace-session.el): its system prompt
;; has it after agent-shell's, for an agent that takes one.  One that takes
;; none: its new session's first message, before what's typed or sent.

(defvar-local agent-workspace--context-pending nil
  "In a crew's agent's new session, its agent taking no system prompt:
what it's told, until its first message goes.")

(defun agent-workspace--new-session-a (&rest args)
  "A new session (ARGS, `agent-shell--initiate-new-session''s) starting.
A crew's agent's, its agent taking no system prompt: what it's told
waits for its first message."
  (with-current-buffer (or (plist-get args :shell-buffer) (current-buffer))
    (when (boundp 'agent-shell--state)
      (setq agent-workspace--context-pending
            (and (not (map-elt agent-shell--state :supports-system-prompt))
                 (map-nested-elt agent-shell--state '(:agent-config :agent-workspace-context)))))))

(defun agent-workspace--content-blocks-a (blocks)
  "A message's content BLOCKS, what its agent is told first if it waits.
See `agent-workspace--context-pending'.  Its agent on another machine: the
folders BLOCKS name are those there (agent-workspace-place.el)."
  (let ((blocks (if-let* ((place (bound-and-true-p agent-workspace--session-place)))
                    (agent-workspace--place-blocks place blocks)
                  blocks)))
    (if-let* ((text agent-workspace--context-pending))
        (progn
          (setq agent-workspace--context-pending nil)
          (vconcat (vector `((type . "text")
                             (text . ,(concat "What follows is this session's system prompt from Emacs \
\(your agent takes none from it): follow it for the whole session.  Your first \
task comes after it.\n\n<system-prompt>\n" text "\n</system-prompt>"))))
                   blocks))
      blocks)))

(defun agent-workspace--kill-emacs-h ()
  "Emacs quits: the crews' agents stop with it, asking nothing."
  (when (featurep 'agent-workspace-session)
    (agent-workspace--quit-h)))

;; ====== THE MODE ======
;; As Agent UI's: the mode on, what it ties to Emacs once its parts are
;; loaded (however they are: a command, bin/agent-workspace), each hook and
;; advice on what isn't its own (Emacs's, Agent UI's, agent-shell's,
;; projectile's, persp-mode's); its own hooks are yours, its parts' own
;; handlers called first where each runs.

(defvar agent-workspace--mode-started nil
  "Non-nil once `agent-workspace--mode-start' tied its parts to Emacs.")

(defvar agent-workspace--display-rule)
(defvar agent-workspace--saved-dashboard-functions nil
  "Agent UI's dashboard functions as they were before the mode set its own:
\((VARIABLE . VALUE)...).")

(defconst agent-workspace--dashboard-functions
  '((agent-ui-dashboard-name-function . agent-workspace--panel-name)
    (agent-ui-trust-root-function . agent-workspace--panel-trust-root)
    (agent-ui-dashboard-display-function . agent-workspace--panel-display))
  "Agent UI's dashboard functions the mode sets:
an agent's panels (a project dashboard it opens) run in its worktree,
named after it, trusted as its project, shown in its pane on the stage.
Each falls back to Agent UI's for anything else.")

(defconst agent-workspace--mode-hooks
  '((agent-shell-incoming-notification-functions agent-workspace--flow-parts-notified)
    (agent-ui-canvas-hook agent-workspace--canvas-made-h)
    (agent-ui-canvas-hook agent-workspace--canvas-no-focus-h 90)
    (agent-ui-changed-hook agent-workspace--canvas-emptied-h)
    (agent-ui-display-functions agent-workspace--display-canvas-h)
    (agent-ui-pane-change-functions agent-workspace--agent-ui-change)
    (agent-ui-pane-views-functions agent-workspace--pane-views)
    (agent-ui-dashboard-open-hook agent-workspace--panel-opened-h)
    (agent-ui-question-waiting-functions agent-workspace--question-waiting)
    (enable-theme-functions agent-workspace--theme-h)
    (disable-theme-functions agent-workspace--theme-h)
    (server-after-make-frame-hook agent-workspace--shades-start)
    (window-size-change-functions agent-workspace--resized-h)
    (window-state-change-functions agent-workspace--sidebar-state-h)
    (window-size-change-functions agent-workspace--compose-resized-h 90)
    (persp-before-kill-functions agent-workspace--workspace-killed-h)
    (persp-before-switch-functions agent-workspace--workspace-switch-h)
    (persp-activated-functions agent-workspace--workspace-shown-h))
  "The hooks on what isn't its own the mode adds, once its parts are loaded:
\((HOOK FUNCTION DEPTH)...).")

(defconst agent-workspace--mode-advice
  '((agent-shell-prompt-queue-remove :around agent-workspace--queue-removed-a)
    (agent-shell-busy-submit-reroute-queue-to-steer :around agent-workspace--reroute-a)
    (agent-shell--send-request :around agent-workspace--steer-request-a)
    (agent-shell--prompt-queue-confirm-kill-emacs :around agent-workspace--no-question-a)
    (projectile-default-project-name :around agent-workspace--projectile-name-a)
    (project-name :around agent-workspace--project-name-a)
    (treemacs--do-follow-project :after agent-workspace--sidebar-sync-all))
  "The advice on what isn't its own the mode adds, once its parts are loaded:
\((FUNCTION HOW ADVICE)...).  Added before what it advises is loaded too.")

(defconst agent-workspace--mode-line-entries
  '((:eval (agent-workspace--tally-mode-line)) (:eval (agent-workspace-mode-line)))
  "The mode line's entries the mode adds (`mode-line-misc-info'):
the crew's tally, an agent's name on its worktree.")

(defun agent-workspace--mode-start ()
  "Its parts loaded, the rest of `agent-workspace-mode' on (see above)."
  (setq agent-workspace--mode-started t)
  (add-to-list 'display-buffer-alist agent-workspace--display-rule)
  (pcase-dolist (`(,hook ,function ,depth) agent-workspace--mode-hooks)
    (add-hook hook function depth))
  (pcase-dolist (`(,function ,how ,advice) agent-workspace--mode-advice)
    (advice-add function how advice))
  (dolist (entry agent-workspace--mode-line-entries)
    (add-to-list 'mode-line-misc-info entry t))
  (pcase-dolist (`(,variable . ,function) agent-workspace--dashboard-functions)
    (unless (eq (symbol-value variable) function)
      (setf (alist-get variable agent-workspace--saved-dashboard-functions) (symbol-value variable))
      (set variable function)))
  (agent-workspace--shades-start))

(defun agent-workspace--mode-stop ()
  "What `agent-workspace--mode-start' tied to Emacs, untied."
  (when agent-workspace--mode-started
    (setq agent-workspace--mode-started nil)
    (setq display-buffer-alist (delete agent-workspace--display-rule display-buffer-alist))
    (pcase-dolist (`(,hook ,function) agent-workspace--mode-hooks)
      (remove-hook hook function))
    (pcase-dolist (`(,function ,_ ,advice) agent-workspace--mode-advice)
      (advice-remove function advice))
    (dolist (entry agent-workspace--mode-line-entries)
      (setq mode-line-misc-info (delete entry mode-line-misc-info)))
    (pcase-dolist (`(,variable . ,function) agent-workspace--dashboard-functions)
      (when (and (eq (symbol-value variable) function)
                 (assq variable agent-workspace--saved-dashboard-functions))
        (set variable (alist-get variable agent-workspace--saved-dashboard-functions))))
    (setq agent-workspace--saved-dashboard-functions nil)
    (agent-workspace--shades-stop)))

(defun agent-workspace--after-load (&optional _file)
  "Once its parts are loaded, the rest of `agent-workspace-mode' on.
In `after-load-functions' while the mode is on, until done (FILE a file
just loaded)."
  (when (and (featurep 'agent-workspace-parts) (not agent-workspace--mode-started))
    (agent-workspace--mode-start))
  (when agent-workspace--mode-started
    (remove-hook 'after-load-functions #'agent-workspace--after-load)))

;;;###autoload
(define-minor-mode agent-workspace-mode
  "Tie the agent workspace to Emacs, `agent-shell' and Agent UI.
A crew's agent is told what it is (`agent-workspace-system-prompt'); its
app's buffers are shown where they belong, its agents' canvases and
panels on their panes, its agents' names on their worktrees; the crews'
agents stop as Emacs quits, asking nothing.

Its parts are loaded the first time it's used: not with Emacs.  What they
tie to Emacs is tied once they are."
  :global t
  :group 'agent-workspace
  :keymap agent-workspace-mode-map
  (if agent-workspace-mode
      (progn
        (advice-add 'agent-shell--initiate-new-session :before #'agent-workspace--new-session-a)
        (advice-add 'agent-shell--prompt-content-blocks :filter-return #'agent-workspace--content-blocks-a)
        (add-hook 'kill-emacs-hook #'agent-workspace--kill-emacs-h)
        (add-hook 'after-load-functions #'agent-workspace--after-load)
        (agent-workspace--after-load))
    (advice-remove 'agent-shell--initiate-new-session #'agent-workspace--new-session-a)
    (advice-remove 'agent-shell--prompt-content-blocks #'agent-workspace--content-blocks-a)
    (remove-hook 'kill-emacs-hook #'agent-workspace--kill-emacs-h)
    (remove-hook 'after-load-functions #'agent-workspace--after-load)
    (agent-workspace--mode-stop)))

(defun agent-workspace-unload-function ()
  "Agent workspace unloaded (`unload-feature'): its mode off, its hooks gone.
nil: the rest of the unloading as usual."
  (agent-workspace-mode -1)
  nil)

(provide 'agent-workspace)

;;; agent-workspace.el ends here
