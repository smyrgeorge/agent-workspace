# Emacs Lisp interface

The app and `bin/agent-workspace` are built on functions your own code can call too: a command of yours, a hook, a
script run by `emacsclient`. An agent is an `agent-workspace-agent` structure, kept in its project's crew while Emacs
runs. A project is its git repository's main checkout, a folder.

The functions and hooks here are Agent workspace's public interface: their names and arguments are kept. An
[extension](README.md#extensions), a package of its own such as
[Agent workspace Telegram](https://github.com/smyrgeorge/agent-workspace-telegram), builds on them alone, never on an
internal `agent-workspace--` function, which changes without notice.

## Loading

Only `agent-workspace.el` is loaded with Emacs. These are autoloaded from it, so calling one loads the rest: the
commands `agent-workspace-open`, `agent-workspace-open-here`, `agent-workspace-new`, `agent-workspace-check-roles`,
`agent-workspace-copy-role` and `agent-workspace-add-flow`, and the functions `agent-workspace-select` and `agent-workspace-request` (what
`bin/agent-workspace` calls). `agent-workspace-mode`, the options in `agent-workspace.el`, `agent-workspace-command`
and `agent-workspace-session-map` are there with Emacs.

What asks whether there's a crew (`agent-workspace-agents`, `agent-workspace-frame-p`...) isn't autoloaded, so asking
never loads the agent workspace: check `(featurep 'agent-workspace-core)` first (no crew without it). For the rest,
`(require 'agent-workspace-parts)` first.

```elisp
;; The agents of this project's crew, nil while the agent workspace isn't loaded.
(and (featurep 'agent-workspace-core) (agent-workspace-agents))
```

## The mode

`agent-workspace-mode` is a global minor mode ([Setting it up](getting-started.md#setting-it-up)). It ties the agent
workspace to Emacs, agent-shell and Agent UI once its parts are loaded, however they are: a command,
`bin/agent-workspace`. Turned off, it unties all of it. Unloading the package (`unload-feature`) turns it off.

## Crews and agents

| Function | What it does |
|---|---|
| `(agent-workspace-project &optional DIRECTORY)` | The project of DIRECTORY (default: `default-directory`): its git repository's main checkout, from one of its worktrees too, or nil. In an agent's buffer, its crew's project. |
| `(agent-workspace-crews)` | The projects with a crew in this Emacs. |
| `(agent-workspace-agents &optional PROJECT)` | PROJECT's crew (default: the current project's): its agents, in the order they were made. |
| `(agent-workspace-agents-by-role &optional PROJECT)` | PROJECT's crew by role: its agents in its roles' order, those of a role as they were made. An order that doesn't change as they work. |
| `(agent-workspace-agent NAME &optional PROJECT)` | The agent named NAME in PROJECT's crew, or nil. |
| `(agent-workspace-buffer-agent &optional BUFFER)` | The agent of BUFFER (default: the current one): its session, or an app buffer drawing it. nil for any other. |
| `(agent-workspace-file-agent &optional FILE)` | The agent whose worktree FILE (default: the buffer's file) is in, or nil. |
| `(agent-workspace-read-agent PROMPT &optional PROJECT)` | An agent of PROJECT's crew, read in the minibuffer, the buffer's own agent offered first. |
| `(agent-workspace-crew-members PROJECT)` | PROJECT's crew, running or not: `((NAME . ROLE)...)`, the agents running, then those its saved crew keeps. |
| `(agent-workspace-live-p AGENT)` | Non-nil if AGENT's session runs (not asleep, not gone home). |
| `(agent-workspace-state-text AGENT)` | Its state in words: `"working on demo-a1b"`, `"wants to run npm install"`, `"at the desk"`. |
| `(agent-workspace-role AGENT)` | Its role, a plist: `:name`, `:description`, `:instructions`, `:model`, `:mode`, `:tools`, `:deny`, `:labels`, `:hands-to`, `:kind`... |
| `(agent-workspace-role-filled AGENT)` | Its role with its placeholders filled in (`{main}`, `{name}`...). |
| `(agent-workspace-model-of AGENT)` | The model it runs: its own, else its role's; nil, its agent's default. |
| `(agent-workspace-mode-of AGENT)` | The permission mode its session starts in: its own, else `agent-workspace-role-mode`'s for its role and kind; nil, its agent's own default. |
| `(agent-workspace-role-mode ROLE KIND)` | The mode a role's agents of a kind start in, none chosen of their own: its `mode`, else the kind's `:asking-mode` if the role has `deny` the kind doesn't hold itself, else the kind's (`agent-workspace-permission-mode` for Claude Code); nil, its agent's own default. |
| `(agent-workspace-kind-holds KIND &optional DENY)` | How a kind holds a role's tools and deny: `own` (itself: its `:rules`), `asked` (its agents start in its `:asking-mode`, and its permission requests are answered by them: a kind without `:rules`, or a rule of `DENY` they don't hold, its `:holds`), or nil. |
| `(agent-workspace-buffer-name AGENT)` | Its session's buffer's name: `"ada · builder"`. |

An agent's fields are read with `agent-workspace-agent-` and the field's name: `name`, `role` (its role's name),
`colour`, `kind` (a key of `agent-workspace-kinds`), `model` and `mode` (its own, when not its role's), `project`,
`worktree`, `branch` (the one its worktree is on: `agent/ada` at rest), `buffer` (its session's, while it runs),
`state`, `since` (when its turn started, a `float-time`), `ask` (its raised hand: a plist, its `:kind` `permission` or
`question`, its `:title`), `error` (why it's stuck), `issue` and `issue-title` (the issue it works on), and `loop`.
Change them only through the functions below.

An agent's `state` is one of `agent-workspace-states`: `waking`, `desk` (at the desk), `working`, `hand` (hand
raised), `done`, `waiting` (on its background work), `nap` (napping), `stuck`, `asleep`, `home` (gone home).

```elisp
;; Every agent of this crew whose hand is raised, and what it wants.
(seq-keep (lambda (agent)
            (and (eq (agent-workspace-agent-state agent) 'hand)
                 (cons (agent-workspace-agent-name agent) (agent-workspace-state-text agent))))
          (agent-workspace-agents))
```

## Making and running them

| Function | What it does |
|---|---|
| `(agent-workspace-create &key role name colour model mode kind prompt issue issue-title issue-type project once maker)` | Makes an agent in PROJECT's crew (default: the current project's) and starts it: ROLE and NAME required; COLOUR (default: its role's while free, else a free one), MODEL and MODE (default: its role's), KIND (default: its role's, else `agent-workspace-kind`). Its worktree is made, and its session starts there. PROMPT, if given, is its first message. ISSUE (with ISSUE-TITLE, ISSUE-TYPE) is the issue it's for: claimed in `bd` as it, its branch opened, and `Work on ID: TITLE` its first message unless PROMPT. ONCE: it's [made for one job](agents.md#made-for-one-job), PROMPT (required), by the agent MAKER (nil: you). Returns the agent. A user error, nothing made, if its role, name or worktree won't do; its session not starting, it's stuck. |
| `(agent-workspace-send AGENT TEXT &key submit no-branch steer)` | Puts TEXT in AGENT's prompt; SUBMIT: sends it. Working, it gets it after its turn; waking up, once it's ready. STEER, with SUBMIT: into the turn it works on instead, if it can take it now (`agent-workspace-steerable-p`), else as without; STEER a function: called with no argument if its agent declines it (agent-shell has interrupted the turn then). NO-BRANCH: it's no work of its own (it's told something), so no branch is made for it at rest. Returns `sent`, `queued`, `steered` or `inserted`. Sent this way, it's the app's message, not yours. |
| `(agent-workspace-steerable-p AGENT)` | Non-nil if a prompt can be steered into AGENT's turn now: it works, in a turn its session runs, with no permission's question or form waiting in it, and its agent can steer. |
| `(agent-workspace-give-issue AGENT ID TITLE &optional TYPE)` | Gives issue ID to AGENT, as `t` does: claimed in `bd` as AGENT, its branch opened, then `Work on ID: TITLE` sent now, or after its turn (`queued` then). In a fresh session if AGENT's had a turn, none on ID: started again first, once it rests. A user error, nothing given, if AGENT is asleep or gone, another agent has it, `bd` doesn't claim it in time (`agent-workspace-claim-timeout`), or its branch can't be opened; to start again, if text is typed at its prompt, or another issue given it waits for its turn's end. |
| `(agent-workspace-give AGENT ISSUE &optional TITLE TYPE)` | Notes ISSUE as AGENT's and opens its branch, nothing claimed or sent (what `agent-workspace-give-issue` does first). nil ISSUE: none. |
| `(agent-workspace-issue-prompt ISSUE &optional TITLE)` | The message giving an issue: `"Work on demo-a1b: TITLE"`. |
| `(agent-workspace-interrupt AGENT)` | Interrupts its turn, its raised hands refused. |
| `(agent-workspace-kill AGENT)` | Ends its session: it's gone home, its worktree kept. The issue you gave it, still in progress and its, goes back. |
| `(agent-workspace-restart AGENT &optional WHY)` | Starts it again, with a fresh session: its buffer, or nil if it didn't start. WHY is said with it in the Activity panel: `ada started again, fresh: 10m idle` |
| `(agent-workspace-sleep AGENT)` | Puts it to sleep: its session stopped, it stays in the crew. |
| `(agent-workspace-wake AGENT)` | Wakes it (asleep, gone home or stuck): a fresh session. A user error if it's awake, or its role has no room. |
| `(agent-workspace-forget AGENT &optional WORKTREE)` | Takes it out of its crew. Its worktree and branches: WORKTREE `keep`, `remove`, or `tidy` (the worktree removed, the branches with work not merged kept); nil: removed when they hold nothing the main checkout hasn't, else you're asked. |
| `(agent-workspace-recolour AGENT COLOUR)` | Gives it COLOUR, one of `agent-workspace-colours`. |
| `(agent-workspace-colour-face COLOUR)` | COLOUR's face, its foreground the colour: `agent-workspace-colour-orange` for one of the agent workspace's own, else the theme's ANSI face (`ansi-color-blue`). `(agent-workspace-agent-face AGENT)`: an agent's. |
| `(agent-workspace-rename AGENT NAME)` | Renames it: its session, its worktree and its rest branch too. Not while it works. |
| `(agent-workspace-set-role AGENT ROLE)` | Gives it ROLE: its worktree moved after it. Not while it works. |
| `(agent-workspace-loop-set AGENT ON &optional WHY)` | Turns its loop ON (non-nil) or off. ON for a stuck one starts it again, its loop on already or not. WHY is said in the Activity panel. |
| `(agent-workspace-loop-p AGENT)` | Non-nil if it loops. |
| `(agent-workspace-close &optional PROJECT)` | Closes PROJECT's crew at once: every agent exits, asking nothing, no process of theirs left. Their worktrees and branches stay. Returns their processes. |
| `(agent-workspace-close-all)` | Closes every crew, as Emacs quits. |

```elisp
;; A builder for an issue, from your own command.
(agent-workspace-create :role "builder" :name "ada" :issue "demo-a1b" :issue-title "Lexer: string escapes")

;; Tell every awake agent of this crew something, after its turn.
(dolist (agent (seq-filter #'agent-workspace-live-p (agent-workspace-agents)))
  (agent-workspace-send agent "The main branch moved: rebase before you merge." :submit t :no-branch t))
```

### Raised hands

| Function | What it does |
|---|---|
| `(agent-workspace-hand-options AGENT)` | Its raised hand's options: `((LABEL . PRESS)...)`, PRESS a function of no argument answering it so; nil if its hand isn't raised. |
| `(agent-workspace-hand-answer AGENT LABEL &optional KEY)` | Answers its raised hand with its option LABEL, said in the Activity panel. KEY: only if it's still that hand, else a user error. |
| `(agent-workspace-hand-answer-text AGENT TEXT &optional KEY)` | Answers its question in its session with TEXT, as its free answer (its "Other"), submitted and said in the Activity panel; or its one question asked as a permission (Qwen Code's). A user error, nothing answered, if it takes none: a permission, a question on its canvas, several questions, a select with no free answer. |
| `(agent-workspace-hand-takes-text-p AGENT)` | Non-nil if its raised hand takes your own words, as `agent-workspace-hand-answer-text` gives them. |
| `(agent-workspace-hand-key AGENT)` | Its raised hand's key, a string no other hand has; nil if its hand isn't raised. Given to the functions above and below as KEY, they answer only that hand. |
| `(agent-workspace-hand-questions AGENT)` | Its raised hand's questions, one or several: its question in its session (agent-shell's form), or its questions asked as a permission (Qwen Code's). A plist each: `:key`, `:title` (its header), `:question`, `:type` (`single-select`, `multi-select`, `string`, `number`, `integer`, `boolean`), `:options` (each `:label`, `:value`, `:description`, `:recommended`), `:multiple` (several options picked) and `:free` (your own words taken). nil if it asks none. |
| `(agent-workspace-hand-answer-questions AGENT ANSWERS &optional KEY)` | Answers its raised hand's questions all at once, submitted as its form's Submit does, said in the Activity panel. ANSWERS: `((KEY . ANSWER)...)`, a question's `:key` and an option's label or value, else your own words; for a multi-select, a list of them. A user error, nothing answered, if a question is left unanswered, an answer isn't one it takes, or with KEY, if it's no longer that hand. |
| `(agent-workspace-hand-decline-questions AGENT &optional KEY)` | Declines its raised hand's questions, answering none: its form's Decline pressed (questions asked as a permission: its Cancel), said in the Activity panel. A user error, nothing sent, if it asks none, or with KEY, if it's no longer that hand. |

```elisp
;; Allow what sam asks, from anywhere.
(agent-workspace-hand-answer (agent-workspace-agent "sam") "Allow")

;; Answer ada's question (Claude Code's AskUserQuestion) in your own words.
(agent-workspace-hand-answer-text (agent-workspace-agent "ada") "Neither: rebase it first")

;; ada asks two questions: their keys, headers and options...
(agent-workspace-hand-questions (agent-workspace-agent "ada"))
;; => ((:key "question_0" :title "Next" :question "Restore or rebuild?" :type single-select
;;      :options ((:label "Rebuild (Recommended)" :value "Rebuild (Recommended)" :recommended t) ...)
;;      :multiple nil :free t)
;;     (:key "question_1" :title "Branches" :question "Which branches?" :type multi-select ...))

;; ...answered at once: an option for the first, two and your own words for the second.
(let ((ada (agent-workspace-agent "ada")))
  (agent-workspace-hand-answer-questions
   ada '(("question_0" . "Rebuild (Recommended)") ("question_1" "main" "next" "a branch of mine"))
   (agent-workspace-hand-key ada)))
```

## Branches

| Function | What it does |
|---|---|
| `(agent-workspace-review AGENT &optional BRANCH)` | Shows what BRANCH (default: the one it's on) changed since it left the main checkout's branch: in Magit, else as a diff. A command. |
| `(agent-workspace-merge AGENT &optional BRANCH)` | Merges BRANCH (default: the one it's on) into the main checkout's branch, always with a merge commit; the branch deleted, AGENT back at rest, its issue closed (`agent-workspace-close-on-merge`). A command. |
| `(agent-workspace-agent-branches AGENT)` | Its branches: the one it's on, `agent/NAME`, and those of its work. |
| `(agent-workspace-branches-to-merge PROJECT &optional MAIN)` | The branches waiting to be merged into MAIN (default: the main checkout's branch), as the branches' view lists them. |
| `(agent-workspace-issue-branch ISSUE &optional TYPE TITLE)` | The branch made for ISSUE: `"fix/demo-a1b-lexer-escapes"`. |
| `(agent-workspace-branch NAME)` | The branch the agent NAME rests on: `"agent/NAME"`. |
| `(agent-workspace-main-branch PROJECT)` | The branch PROJECT's main checkout is on, or its commit. |
| `(agent-workspace-worktree-directory PROJECT NAME ROLE)` | The worktree of the agent NAME of ROLE: `.agent-shell/worktrees/ROLE-NAME`. |
| `(agent-workspace-agent-repositories AGENT)` | Its worktrees of other repositories, there now: a plist each, `:name` (its repository's folder's), `:repository`, `:worktree`, `:branch`. |
| `(agent-workspace-repository-worktree AGENT NAME)` | Its worktree of its role's repository NAME, where it is or will be; nil if its role lists none so named. |
| `(agent-workspace-repositories-directory PROJECT NAME ROLE)` | Where the agent NAME of ROLE has its worktrees of other repositories: `.agent-shell/repositories/ROLE-NAME`. |
| `(agent-workspace-no-crew-reason &optional DIRECTORY)` | Why DIRECTORY's project can have no crew (no such folder, not a git repository, no commit yet), or nil if it can. |
| `(agent-workspace-conflicts &optional PROJECT)` | The files of PROJECT's crew changed on two branches or more, neither containing the other's commits: `((FILE AGENT...)...)`, the minimap's [`⚠`](the-app.md#the-minimap). Runs no git. |

## The app

| Function | What it does |
|---|---|
| `(agent-workspace-open &optional HERE)` | Opens the crew of the project you're in, in its own workspace (persp-mode), else the selected frame; HERE: in the window you're in. Starts its saved crew. A command; returns the app. |
| `(agent-workspace-open-here)` | `(agent-workspace-open t)`. A command. |
| `(agent-workspace-select AGENT &optional GO)` | Selects AGENT in its app: its pane opens, the others fold, the issue list's cursor on its issue. GO: the cursor in its pane. |
| `(agent-workspace-leave)` | Leaves the app, back where you came from. The crew goes on. A command. |
| `(agent-workspace-quit)` | Closes the app and its crew at once. A command. |
| `(agent-workspace-frame-p &optional FRAME)` | Non-nil if FRAME (default: the selected one) shows a crew's app. Code that lays out windows (a tiling window manager) can leave such a frame alone. |
| `(agent-workspace-workspace-name PROJECT)` | The name of its crew's workspace: `"crew · demo"`. |
| `(agent-workspace-issues-data PROJECT)` | Its issues, as its app's issue list last fetched them: a plist, as `agent-workspace-issues-fetched-functions` is given it ([Hooks](#hooks)), `:prefix` the project's issue prefix (`"demo-"`). nil if its app isn't open or fetched none yet; nothing run for it. |
| `(agent-workspace-issues-ready PROJECT)` | Its ready issues, as its app's issue list last fetched them (each with its `:role`), or `none`. |
| `(agent-workspace-mode-line)` | In a buffer of an agent's worktree, the agent for its mode line: `"▌A ada · builder"`; else nil. The mode adds it to `mode-line-misc-info`. |
| `(agent-workspace-tab-prefix BUFFER)` | BUFFER's tab's start, if it visits a file of an agent's worktree: its avatar and a space; else nil. For a tab bar of yours. |
| `(agent-workspace-project-name ROOT)` | ROOT's project name if it's an agent's worktree: `"demo · ada"`. |
| `(agent-workspace-log-entries PROJECT)` | Its crew's log ([the pulse's](the-app.md#the-crews-log)), the newest first: plists, each its `:time` (seconds) and `:kind` (`open`, `close`, `state`, `renamed`, `usage`, `command`, `scaling`), then `:agent`, `:role`, `:state`, `:issue`, `:from`, `:tokens`, `:cost`, `:currency`; a command's `:command`, `:seconds`, and, if it was a part of a step, `:part` and how it `:ended` (`failed`, `stopped`, `unknown`; nil, done); what [scaling](agents.md#scaling) did, its `:action` (`added`, `woken`, `started`, `removed`, `failed`, `held`) and `:why`. While it's read, what's read so far. |
| `(agent-workspace-keymap-bindings MAP)` | MAP's own keys, a prefix's too, not its parent's nor evil's states': `(([113] . agent-workspace-branches-quit) ...)`. To bind in Vim's states ([With evil](the-app.md#with-evil)). |

```elisp
;; Open ada's crew with her selected, her pane focused.
(let ((agent (agent-workspace-agent "ada" "~/src/demo/")))
  (let ((default-directory (agent-workspace-agent-project agent)))
    (agent-workspace-open))
  (agent-workspace-select agent t))
```

## Roles and crews

| Function | What it does |
|---|---|
| `(agent-workspace-roles &optional PROJECT)` | PROJECT's roles: an alist of a name and its role (a plist, its `:origin` `starter`, `project` or `local`, and what it `:replaces`), the starters, the project's and yours. |
| `(agent-workspace-roles-left-out &optional PROJECT)` | Its role files left out for their errors: `((NAME :file FILE :origin ORIGIN :message MESSAGE :error TEXT)...)`. |
| `(agent-workspace-role-problems &optional PROJECT)` | What's wrong with its role files: `(error\|warning MESSAGE)` each. |
| `(agent-workspace-role-read FILE)` | Reads the role FILE: `(ROLE . PROBLEMS)`, ROLE nil if it has errors. |
| `(agent-workspace-role-count PROJECT ROLE &optional ALL)` | How many agents of ROLE run in its crew; ALL: asleep and gone home too. |
| `(agent-workspace-crew-specs &optional PROJECT)` | Its crew files: an alist of a name and its crew (a plist, its `:agents` `((ROLE . COUNT)...)`, its `:flows` the names of those it works by). |
| `(agent-workspace-crew-make PROJECT NAME)` | Makes what its crew lacks of the crew file NAME. Returns `(MADE FAILED TEXT)`: the agents made, those not made `((ROLE . WHY)...)`, and what the Activity panel was told. |
| `(agent-workspace-check-roles &optional PROJECT)` | Reads every role, crew and flow file again and lists their problems in a buffer. A command; returns the problems. |

What a role may name in braces, filled in as its agent's session starts ([What it may name](roles.md#what-it-may-name)),
is `agent-workspace-role-placeholders` *(variable)*: an alist of a name and a function of the agent, returning its value
(a string, not quoted) or nil (a `tools` or `deny` entry naming it is then left out). A name ending in a colon takes an
argument, `{NAME:ARG}`, its function called with the agent and ARG, as `worktree:` is (`{worktree:agent-ui}`). Add your
own, or a package's:

```elisp
(with-eval-after-load 'agent-workspace-session
  (add-to-list 'agent-workspace-role-placeholders
               (cons "my-tool" (lambda (_agent) (bound-and-true-p my-tool-command)))))
```

## Flows

A project's [flows](working-together.md#flows), and where its issues are in them. Without Agent workflow there are none:
an issue's steps are its roles'.

| Function | What it does |
|---|---|
| `(agent-workspace-flows &optional PROJECT)` | PROJECT's flows: an alist of a name and its flow, a plist as [Agent workflow gives it](https://github.com/smyrgeorge/agent-workflow/blob/main/docs/lisp.md#flows). Read again once a file changed. |
| `(agent-workspace-flow-problems &optional PROJECT)` | What's wrong with its flow files: `(error\|warning MESSAGE)` each. |
| `(agent-workspace-flow-findings &optional PROJECT)` | All that [the checks of its flows](working-together.md#the-flows-checked) find, the worst first: its problems, and information, which isn't one. A plist each: `:level` (`error`, `warning`, `info`), `:flow`, `:step` (or nil), `:what`, `:file`, `:line`. |
| `(agent-workspace-flows-why-none &optional PROJECT)` | Why it has no flows, in words (`no flow files in .agent-workspace/flows/`), or nil if it has some. |
| `(agent-workspace-flow-starts PROJECT NAME)` | How a new issue is filed in its flow NAME, for each step one may start at: `(JOB :labels LABELS :role-labels LABELS :status STATUS)`, as [`flows`](command-line.md#flows) says it. |
| `(agent-workspace-starter-flows)` | The [starter flows](roles.md#the-starter-flows), as `agent-workspace-flows` gives a project's. None is a project's until added. |
| `(agent-workspace-add-flow NAME &optional PROJECT)` | Shows the starter flow NAME, then copies it to PROJECT's flows if you agree. A command; returns its file, or nil if you declined. |
| `(agent-workspace-flow-draft &optional PROJECT)` | First flows for a crew that has none, from its roles, as [`flows draft`](command-line.md#flows-draft) says them: a plist, `:starters` (names), `:drafts` `((NAME . TEXT)...)`, `:roles` and `:unsettled` (sentences). Writes nothing. |
| `(agent-workspace-issue-flow-read PROJECT ID CALLBACK)` | Reads issue ID from `bd`, in the background, then calls CALLBACK with where it is, as below, or with the symbol `error`. |
| `(agent-workspace-issue-flow PROJECT ISSUE &key events linked log runs)` | The same from what you have: ISSUE, an issue plist; EVENTS, `bd history ID --events`' JSON (without it, only where it is now); LINKED, the issues it's linked to; LOG, `(agent-workspace-log-entries PROJECT)`, for what its steps cost; RUNS, `(agent-workspace-flow-part-runs PROJECT)`, for their parts. |
| `(agent-workspace-flow-part-runs PROJECT)` | The [parts of its steps](working-together.md#whats-inside-a-step) its crew's commands were or are, the oldest first: plists, each its `:issue`, `:part`, `:state`, `:since` and `:until`, as in a step's `:parts`. |

Where an issue is, a plist:

- `:flow`, its flow's name, nil in none; `:problem`, why not, if its labels name one all the same.
- `:job`, its step; `:role`, the step's role (`"user"` for yours); `:guess`, non-nil if no label says which of its role's
  steps; `:round`.
- `:state`: `waiting`, `working`, `user` (waiting for you), `returned` (sent back, not taken again yet) or `closed`.
  `:returned` stays non-nil once it's taken again.
- `:off`, why it's off its flow's path, in words, or nil.
- `:steps`, those so far, the oldest first, the one it's at last. Each has `:job`, `:role`, `:workflow`, `:round`,
  `:state` (`done`, `back` if it sent the work back, or the issue's for the last), `:agent`, `:labels` (those
  of its role that the issue had there), `:since`, `:started` (taken), `:until`, `:outcomes` (the names of those leading
  where it went), `:reason` (of one that sent the work back, or was done again: the note added to the issue in
  the same change), `:returned`, `:off`, `:tokens`, `:cost` and `:currency`.
- A step whose flow names [its parts](working-together.md#whats-inside-a-step) has `:parts`, each time one ran, then
  those to come: `:part`, `:state` (`running`, `done`, `failed`, `stopped`, `unknown`: over, how not known; `to-come`),
  `:round`, `:since` and `:until`.
- `:to-come`, the steps that may follow, each `:job`, `:role`, `:workflow` and `:round`. In no flow, the role it's handed
  to next.
- `:ways`, where its step's outcomes lead: `(OUTCOME on|back JOB...)`, `(OUTCOME flow (FLOW JOB)...)` or
  `(OUTCOME end)`.
- `:leads-to` and `:comes-from`, the issues tied to it by a flow's outcome: each `:id`, `:title`, `:status`, `:flow`,
  `:job`, `:outcome` and `:from`, the step whose outcome it was.
- `:before`, for an issue that got its `flow:` label after it was filed: the steps of that flow it did before, as in
  `:steps`, which has none of them.

```elisp
;; Say where an issue is.
(agent-workspace-issue-flow-read
 "~/src/demo/" "demo-a1b"
 (lambda (at)
   (unless (eq at 'error)
     (message "%s: %s, %s" (or (plist-get at :flow) "no flow") (or (plist-get at :job) (plist-get at :role))
              (plist-get at :state)))))
```

## The Activity panel

The [Activity panel](the-app.md#the-activity-panel)'s feed is the crew's room: each entry a plist, its `:kind` talk
(yours, the agents' answers) or the crew's activity, in groups defined once, here. A package showing the crew's
activity elsewhere (a chat, a notification) reads the same entries as they're posted, with
`agent-workspace-room-post-functions` ([Hooks](#hooks)), and sorts them as the panel's filters do.

| Function or variable | What it does |
|---|---|
| `(agent-workspace-room-post PROJECT &rest ENTRY)` | Posts ENTRY in its room: a plist, `:kind` (`note`, `you`, `reply`, `issue`, `joined`, `home`, `stuck`, `hand`...), `:agent` (its name), `:role` (the agent's: put there for you, kept once it leaves), `:text`, `:to`; an issue's line its `:issue-id`; a monitor's or an issue's its `:level` (`warning`, `error`: an agent holding two issues is a `warning`); `:fold` `t`, its text folded to its first lines when it's long, `TAB` showing it whole. Returns it, with its `:time`. |
| `(agent-workspace-room-group ENTRY)` | ENTRY's group: `talk` (`you`, `reply`), `hand`, `issue` (`issue`, `offer`), `message` (`event`, `event-done`), `monitor`, `crew` (`joined`, `home`, `restarted`, `renamed`, `left`, `stuck`) or `note` (the rest). Its `:kind` a symbol, or a string as read back from `room.jsonl`. |
| `(agent-workspace-room-activity-p ENTRY)` | Non-nil if ENTRY is the crew's activity, not talk: what the panel shows filtered to activity. |
| `agent-workspace-room-kinds` | Each kind and its group: `((you . talk) (reply . talk) (hand . hand) ...)`. A kind not in it is a `note`. |
| `(agent-workspace-activity-pane-open)` | Opens the crew's Activity panel on its stage, the cursor in its feed. A command. |
| `(agent-workspace-activity-pane-full)` | The Activity panel full size, in the stage's place (`V`); full size already, the stage again. A command. |

```elisp
;; The crew's activity, without the talk, to a log of your own.
(add-hook 'agent-workspace-room-post-functions
          (lambda (project entry)
            (when (agent-workspace-room-activity-p entry)
              (my-log project (agent-workspace-room-group entry) (plist-get entry :text)))))
```

## Messages and the inbox

| Function | What it does |
|---|---|
| `(agent-workspace-inbox-add PROJECT TO TEXT &key from steer)` | Queues an event from FROM (a source's name, default `"shell"`) for TO: an agent's name, `"#ROLE"` or `"#all"`. STEER: one not free but working gets it in its turn now, unless events are paused or quiet. Returns the events, each with its `:state` (`"queued"`, `"delivered"` or `"steered"`). Refused while `agent-workspace-outside-events` is nil. |
| `(agent-workspace-inbox-steer PROJECT ID)` | Steers its queued event ID into its agent's turn now (`[Steer]`); a user error if no agent of it can take it. |
| `(agent-workspace-inbox PROJECT)` | Its queued events, the oldest first. |
| `(agent-workspace-inbox-count AGENT)` | How many events wait for AGENT. |
| `(agent-workspace-inbox-paused-p PROJECT)` | Non-nil if its events are paused (`P`). |
| `(agent-workspace-recipients PROJECT TEXT)` | Who TEXT goes to in its crew, as the Activity panel's compose line sends it, and the message left: `(AGENTS . MESSAGE)`, or `(nil . WHY)`. `#NAME` an agent, `#ROLEs` its first free one, `#all` every agent awake, no `#` the one selected in its app: `"#ken fix it"` is `((ken) . "fix it")`. |
| `(agent-workspace-message-send SENDER TO TEXT &optional STEER)` | A message from the agent SENDER to TO (an agent's name, `"#ROLE"`), as `T` says: refused, waiting for your OK, or queued. STEER: steered into its agent's turn if it works, once you let it if it waits for your OK. |
| `(agent-workspace-talk-mode PROJECT)` | Whether its agents may message each other now: `off`, `ask` or `on`. |

```elisp
;; CI's verdict for the builders, from a script run by emacsclient.
(let ((default-directory "~/src/demo/"))
  (agent-workspace-inbox-add (agent-workspace-project) "#builder" "The build broke on main" :from "ci"))
```

## The saved crew

| Function | What it does |
|---|---|
| `(agent-workspace-crew-read PROJECT)` | Reads its `crew.json` (JSON, never evaluated) over [the project's crew](agents.md#the-projects-crew): `(CREW . PROBLEMS)`, CREW a plist (`:agents`, `:layout`, `:messages`, `:settings`), nil without a file or with a `crew.json` that isn't a crew. |
| `(agent-workspace-crew-saved PROJECT)` | The agents of its saved crew not running, as `crew.json` keeps them. |
| `(agent-workspace-crew-save &optional PROJECT)` | Writes its `crew.json` now, if it changed. |
| `(agent-workspace-crew-save-project &optional PROJECT)` | Saves its crew as it is as [the project's crew](agents.md#the-projects-crew), in `.agent-workspace/crew.json`; a user error if it doesn't run, or if that file isn't JSON. That file's [options for scaling](agents.md#its-options-for-scaling) stay as they are. A command; returns what it wrote: `(:file FILE :agents NAMES :keys KEYS :changed BOOL)`. |
| `(agent-workspace-crew-setting PROJECT PACKAGE KEY &optional DEFAULT)` | Your package's setting KEY for its crew (symbols), kept in its `crew.json`'s `"settings"`, else the project's crew's, or DEFAULT if neither says. A string, a number or `t`; `false` and `null` are nil, an array a vector, an object a plist. |
| `(agent-workspace-crew-setting-set PROJECT PACKAGE KEY VALUE)` | Sets it: a string, a number, `t`, nil (`false`), a vector or a plist. Written with the crew while it runs (in a moment, only if it changed); else at once, the rest of the file as it was. |
| `(agent-workspace-crew-setting-remove PROJECT PACKAGE KEY)` | Removes it from `crew.json`: the project's crew's again, else its default. A package left without a setting goes from the file. |
| `(agent-workspace-scaling-options &optional PROJECT)` | Its [options for scaling](agents.md#its-options-for-scaling), all layers merged: a plist, `:enabled` (non-nil if scaling is on), `:add-after-minutes`, `:max-agents`..., `:exclude-roles` (names) and `:roles` (`(("reviewer" :max 2 :min 1))`, each role's [own](agents.md#a-roles-own-options) alone). What's wrong in them is shown as warnings. |
| `(agent-workspace-scaling-decisions &optional PROJECT)` | Which of its roles need one more agent, or one fewer, now ([What scaling decides](agents.md#what-scaling-decides)), scaling on or off: a plist a role, `:role`, `:action` (`add` a new one, `wake` the one `:agent` names, `remove` one of those `:agents` names, or `stay`), `:why` (in words) and `:limit` (the limit that stops an agent it needs: `max`, `roles`, `max-per-role` or `max-agents`, else nil), with `:held` (that limit in words). One that stays only for now has `:until`: when what it waits for is over, a `float-time`, or t when nobody knows; one with an idle agent has `:agents` too, the one that goes then. With `:agents`, `:whys` says why of each: `(("linus" . "linus has been idle for ..."))`. Starts and removes nobody, runs nothing. |
| `(agent-workspace-scaled-p AGENT)` | Non-nil if [scaling](agents.md#scaling) added it to its crew. |
| `(agent-workspace-pin AGENT ON)` | [Pins](agents.md#pinning-one) it (ON non-nil) or unpins it. A user error for one made for one job. |
| `(agent-workspace-pinned-p AGENT)` | Non-nil if it's pinned: scaling never removes it. |
| `(agent-workspace-crew-pause PROJECT &key NOW BY)` | [Pauses its crew](working-together.md#pausing-the-crew); NOW: those at work interrupted, not asked. BY: who asks, as the Activity panel says it. Returns its state, as `agent-workspace-crew-pause-state`. A user error if no crew runs there. |
| `(agent-workspace-crew-resume PROJECT &optional BY)` | Resumes it: the names of the agents woken. A user error if it isn't paused. |
| `(agent-workspace-crew-pause-state PROJECT)` | Its pause, or nil: `(:state STATE :since TIME :finishing NAMES)`, STATE `pausing` or `paused`, TIME a `float-time`. |
| `(agent-workspace-crew-pause-interrupts PROJECT)` | Whom Pause now would interrupt, to ask first: `(:names NAMES :typed NAMES)`, `:typed` those whose prompt has text typed and not sent, which is lost. nil if nobody works. |
| `(agent-workspace-paused-p PROJECT)` | Non-nil if its crew is paused, or pausing. |

`messages` in the settings is the crew's own: its `talk` and `sources_off` are in CREW's `:messages`
(`(:talk ask :sources-off (("ci" . "#reviewer")))`), not among the packages' settings.

A package keeps its settings for a crew in the crew's `crew.json`, by package, beside what the crew keeps there. Set by
hand, they're read again with `gR`; each change, yours or by hand, is said to `agent-workspace-crew-setting-functions`:

```elisp
;; "settings": {"my-bot": {"mode": "quiet"}} in its crew.json: "quiet"; "loud" when it doesn't say.
(agent-workspace-crew-setting project 'my-bot 'mode "loud")
(agent-workspace-crew-setting-set project 'my-bot 'mode "quiet")

(add-hook 'agent-workspace-crew-setting-functions
          (lambda (project package key)
            (when (and (eq package 'my-bot) (eq key 'mode))
              (my-bot-apply-mode project (agent-workspace-crew-setting project 'my-bot 'mode "loud")))))
```

## Monitors

| Function | What it does |
|---|---|
| `(agent-workspace-monitors &optional PROJECT)` | Its [monitors](monitors.md)' statuses, a plist each (`:name`, `:origin`, `:layers`, `:origin-text`, `:status`, `:why`, `:when-text`, `:do-text`, `:last`, `:next`...): the starters, the project's, your local ones. With its crew not open, as their files are now. |
| `(agent-workspace-monitor-pause PROJECT NAME)`, `(agent-workspace-monitor-resume PROJECT NAME)` | Pauses or resumes the monitor NAME, kept in its `crew.json`. |
| `(agent-workspace-monitors-pause-all &optional PROJECT)`, `(agent-workspace-monitors-resume-all &optional PROJECT)` | Pauses every monitor that's on, or resumes every paused one, `crew.json` written once; those off, not trusted or refused left as they are. The names of those it changed. |
| `(agent-workspace-monitor-pending PROJECT NAME)` | The monitor NAME's firings waiting for their outcome, the oldest first, as its log will have them: plists as a status's `:last`, their `:outcome` nil. nil with its crew not open. |
| `(agent-workspace-monitor-fire PROJECT NAME)` | Fires the monitor NAME now, as its `:when` would: a schedule once, an event for each agent it's on. How many times it fired. |
| `(agent-workspace-trust-monitor PROJECT NAME)` | Asks you whether the monitor NAME may run, as Agent UI asks of a dashboard. |
| `(agent-workspace-monitors-reload &optional PROJECT)` | Reads its monitors' files again. |
| `(agent-workspace-monitor-run MONITOR COMMAND CALLBACK &key TIMEOUT)` | From a monitor's function: runs COMMAND without waiting, CALLBACK given its output. |

## The pulse

The [pulse](the-app.md#the-pulse)'s figures, for a package showing them elsewhere (a chat, a dashboard), its app
shown or not:

| Function | What it does |
|---|---|
| `(agent-workspace-pulse-figures PROJECT)` | Its figures now, what its bar and its pane show, its pane shown or not: a plist, `:today`, `:week`, `:claimed`, `:filed`, `:roles` (the flow by role), `:bottleneck`, `:stalls`, `:raised`, `:returns` (the work sent back), `:costs`... (its docstring says each). nil without a pulse. |
| `(agent-workspace-pulse-read PROJECT &optional CALLBACK)` | Reads the bd histories its pane reads while it's shown, its app shown or not: when its ready issues became ready, the work sent back over the week. In the background; CALLBACK, once they're in, with how many came in. Non-nil if a reading runs; nil (CALLBACK not called) if none is needed or there's no pulse. |
| `(agent-workspace-no-pulse-reason PROJECT)` | Why it has no pulse now, in words (`"its app isn't open in Emacs"`), or nil if it has one. |

```elisp
;; The role whose ready issues wait longest: now, then once the histories it lacks are read.
(let* ((project (agent-workspace-project))
       (say (lambda (&rest _)
              (let ((row (plist-get (agent-workspace-pulse-figures project) :bottleneck)))
                (message "Bottleneck: %s" (if row (plist-get row :role) "none"))))))
  (if-let* ((why (agent-workspace-no-pulse-reason project)))
      (message "No pulse: %s" why)
    (funcall say)
    (agent-workspace-pulse-read project say)))
```

## What agents are told

With `agent-workspace-system-prompt` set to nil, a crew's agent is told nothing of its crew. This gives the text to
tell it yourself:

| Function | What it does |
|---|---|
| `(agent-workspace-agent-context)` | What the crew's agent whose session starts is told: who it is and how it works (an agent but a lead, that it holds one issue at a time), then what `agent-workspace-context-functions` add, then its role's instructions. nil for any other session. |

`agent-workspace-agent-context` knows its agent only while its session starts (its config is being made, and
`agent-shell--start` called): call it from code that runs then, such as a kind's `:config` function
(`agent-workspace-kinds`), not later. agent-shell sends the system prompt once the agent has answered, after that:
the agent workspace keeps its own text in the session's config for that reason.

```elisp
;; Tell a crew's Claude Code agents what they are in their config's system prompt,
;; as the agent workspace does itself.
(setq agent-workspace-system-prompt nil)
(with-eval-after-load 'agent-workspace-session
  (setf (alist-get 'claude-code agent-workspace-kinds)
        (list :claude-code t
              :config (lambda ()
                        (let ((config (agent-shell-anthropic-make-claude-code-config))
                              (crew (agent-workspace-agent-context)))
                          (when crew
                            (setf (alist-get :system-prompt config)
                                  (string-join (delq nil (list agent-shell-system-prompt crew)) "\n\n")))
                          config)))))
```

## Hooks

These hooks are yours: the agent workspace's own handlers aren't on them, and run before them.

| Hook | Called |
|---|---|
| `agent-workspace-change-functions` | With an agent and what changed, a symbol: `created`, `state`, `renamed`, `role`, `unmoved` (a rename or role change failed), `colour`, `settings` (its model or mode), `issue`, `branch`, `held` (resting behind the main branch, unable to follow it, or no longer), `panels`, `canvas` (one closed or emptied), `loop`, `session` (a new one started), `usage`, `activity`, `part` (a command of its [that's a part of its step](working-together.md#whats-inside-a-step) began or ended), `favourite` (marked or unmarked), `pinned` (or unpinned), `forgotten`, `closed` (its crew closed). |
| `agent-workspace-state-change-functions` | With an agent, its old state and its new one, when its state changes (before `agent-workspace-change-functions`). |
| `agent-workspace-hand-functions` | With an agent that raised its hand, its `ask` set: for each request, a second one while the first still waits too. |
| `agent-workspace-session-functions` | With an agent and its session's buffer, once its session started. |
| `agent-workspace-nap-functions` | With a looping agent that found no issue left for it: it naps. Once, until it takes an issue again. |
| `agent-workspace-renamed-functions` | With an agent just renamed and its name before. |
| `agent-workspace-moving-functions` | With an agent whose worktree is about to move (renamed, or given a role), its session stopped: close what's open there, to open again once it's `renamed` (or given a `role`), or where it was if it's `unmoved`. |
| `agent-workspace-closing-functions` | With a project as its crew closes, before any agent stops. |
| `agent-workspace-open-functions` | With a project as its app opens anew, until one returns non-nil. |
| `agent-workspace-layout-functions` | With a project when its app's layout changes: an agent selected, a pane opened or folded. |
| `agent-workspace-crew-setting-functions` | With a project, a package and a key (symbols) each time a package's [setting for the crew](#the-saved-crew) changes: set, removed, or changed by hand in `crew.json` and read again (`gR`, the crew opened). |
| `agent-workspace-issues-fetched-functions` | With a project and its issues as just fetched: a plist, `:doing`, `:ready`, `:blocked`, `:deferred`, `:done` (issue plists, for the list), `:issues` (every one as `bd` has it), `:updated` (when each open one last changed, `((ID . TIME)...)`), `:links` (what each open one depends on, but its parent, `((ID (OTHER . TYPE)...)...)`), `:actor` (the agent whose `bd` command led to the fetch), `:started`, `:error`, `:prefix` (the project's issue prefix). |
| `agent-workspace-event-given-functions` | With an agent and the event being given to it, just before its prompt is sent (or queued after its turn). |
| `agent-workspace-context-functions` | With the agent whose session starts: a paragraph more it's told, or nil. |
| `agent-workspace-event-text-functions` | With an event, until one returns its text as its agent is told it. |
| `agent-workspace-room-event-line-functions` | With a project and a room entry of kind `event`, until one returns its buttons' line. |
| `agent-workspace-room-post-functions` | With a project and an entry just posted in its room (as `agent-workspace-room-post` takes it, with its `:time`). |
| `agent-workspace-offer-skip-functions` | With an agent, until one returns non-nil: it's never offered an issue in the Activity panel. |
| `agent-workspace-monitor-functions` | With a project and a [monitor](monitors.md)'s status, each time it changes: read, its last firing found in the crew's log (read after it), removed (its `:status` `removed`), paused, trusted, fired, its outcome known, you told. |
| `agent-workspace-monitor-tell-functions` | With a project, a text and a monitor's status, to tell you (a monitor's `(:tell-user)`, its `:then` after its last try), until one returns non-nil. None does: the echo area. |

For example, a message when an agent raises its hand or gets stuck (swap in your notification tool of choice), the
app opened on it with a click of yours:

```elisp
(add-hook 'agent-workspace-state-change-functions
          (lambda (agent _old new)
            (when (memq new '(hand stuck))
              (message "%s (%s) %s" (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)
                       (agent-workspace-state-text agent)))))
```

A turn's end, from agent-shell's own events:

```elisp
(add-hook 'agent-workspace-session-functions
          (lambda (agent buffer)
            (agent-shell-subscribe-to
             :shell-buffer buffer :event 'turn-complete
             :on-event (lambda (_event)
                         (message "%s finished" (agent-workspace-agent-name agent))))))
```

A line more every crew's agent is told:

```elisp
(add-hook 'agent-workspace-context-functions
          (lambda (_agent) "Run the tests with make test before you hand an issue on."))
```
