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
| `(agent-workspace-caller PID)` | The agent whose session runs the process PID, or nil: the one whose session's process is PID or an ancestor of it, in any crew. What the process says of itself (`AGENT_WORKSPACE_AGENT`) isn't asked. |
| `(agent-workspace-read-agent PROMPT &optional PROJECT)` | An agent of PROJECT's crew, read in the minibuffer, the buffer's own agent offered first. |
| `(agent-workspace-crew-members PROJECT)` | PROJECT's crew, running or not: `((NAME . ROLE)...)`, the agents running, then those its saved crew keeps. |
| `(agent-workspace-live-p AGENT)` | Non-nil if AGENT's session runs (not asleep, not gone home). |
| `(agent-workspace-state-text AGENT)` | Its state in words: `"working on demo-a1b"`, `"wants to run npm install"`, `"at the desk"`. |
| `(agent-workspace-background-commands PROJECT)` | How many commands its agents left running and [wait on](agents.md#waiting-on-its-background-work), as last counted. |
| `(agent-workspace-role AGENT)` | Its role, a plist: `:name`, `:description`, `:instructions`, `:model`, `:mode`, `:effort`, `:tools`, `:deny`, `:labels`, `:hands-to`, `:kind`... |
| `(agent-workspace-role-filled AGENT &optional ROLE)` | Its role with its placeholders filled in (`{main}`, `{name}`...). ROLE, a role's plist: that one, filled in for it. |
| `(agent-workspace-model-of AGENT)` | The model it runs: its own, else `agent-workspace-role-model`'s for its role and kind; nil, its agent's default. |
| `(agent-workspace-role-model ROLE KIND)` | The model a role's agents of a kind run, none chosen of their own: its `model`, but a Claude Code one only for Claude Code; nil, its agent's own default. |
| `(agent-workspace-offered-models PROJECT KIND)` | The models to pick from for a kind's agents in a project: those its last session there said, else the ones known (`agent-workspace-models` for Claude Code, else its `:models`); nil, none known. |
| `(agent-workspace-offered-modes PROJECT KIND)` | The permission modes to pick from, likewise. Of Claude Code's, only those `crew.json` takes. |
| `(agent-workspace-effort-of AGENT)` | The effort its session starts at: its own, else its role's; nil, its agent's default. |
| `(agent-workspace-mode-of AGENT)` | The permission mode its session starts in: its own, else `agent-workspace-role-mode`'s for its role and kind; nil, its agent's own default. |
| `(agent-workspace-session-modes AGENT)` | The permission modes its session offers, a plist each: `:id`, `:name`, `:description`, `:current` (the one it's in) and `:event` (in it only for the turn an event started). nil if its session doesn't run or offers none. |
| `(agent-workspace-session-mode-set AGENT MODE THEN)` | Gives its session the mode MODE, an `:id` of the ones it offers, as you chose it: for a front end's button you press, not for an agent to call. It lasts for the session: slept, reset or started again, it starts in `agent-workspace-mode-of`'s. Chosen during the turn an event started, it stays after it. THEN is called once the session answered: with nil, or why it kept its mode. A user error, nothing asked, if its session doesn't run, doesn't offer MODE, or is being given another. |
| `(agent-workspace-role-mode ROLE KIND)` | The mode a role's agents of a kind start in, none chosen of their own: its `mode` if the kind is the role's, else the kind's `:asking-mode` if the role is denied what the kind doesn't hold itself (its `deny`, and the `bd` commands every role but a lead's is denied), else the kind's (`agent-workspace-permission-mode` for Claude Code); nil, its agent's own default. |
| `(agent-workspace-kind-holds KIND &optional DENY)` | How a kind holds a role's tools and deny: `own` (itself: its `:rules`), `asked` (its agents start in its `:asking-mode`, and its permission requests are answered by them: a kind without `:rules`, or a rule of `DENY` they don't hold, its `:holds`), or nil. |
| `(agent-workspace-kind-command-regexp KIND)` | What the command line of a command that a kind's agents run matches, upper and lower case told apart: its `:command-regexp`, else a shell's running a command (`zsh -lc make test`). For a package that counts an agent's commands on [another machine](#agents-on-another-machine). |
| `(agent-workspace-buffer-name AGENT)` | Its session's buffer's name: `"ada · builder"`. |

An agent's fields are read with `agent-workspace-agent-` and the field's name: `name`, `role` (its role's name),
`colour`, `kind` (a key of `agent-workspace-kinds`), `model`, `mode` and `effort` (its own, when not its role's), `project`,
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
| `(agent-workspace-create &key role worker name colour model mode effort kind prompt issue issue-title issue-type project once maker borrow then)` | Makes an agent in PROJECT's crew (default: the current project's) and starts it: ROLE and NAME required, or WORKER, non-nil, in place of ROLE: a [worker](agents.md#workers), given no MODEL, MODE, EFFORT, KIND, ISSUE or ONCE; COLOUR (default: its role's while free, else a free one), MODEL, MODE and EFFORT (default: its role's), KIND (default: its role's, else `agent-workspace-kind`). Its worktree is made, and its session starts there. PROMPT, if given, is its first message. ISSUE (with ISSUE-TITLE, ISSUE-TYPE) is the issue it's for: claimed in `bd` as it, its branch opened, and `Work on ID: TITLE` its first message unless PROMPT. BORROW: as `agent-workspace-give-issue` has it. Killed before its worktree is there (THEN), it gives ISSUE back, and woken again it gets neither message. ONCE: it's [made for one job](agents.md#made-for-one-job), PROMPT (required), by the agent MAKER (nil: you). Returns the agent. A user error, nothing made, if its role, name or worktree won't do; its session not starting, it's stuck. THEN, a function: ISSUE is claimed, then its worktree made, in the background, Emacs not waiting for them, the agent in the crew at once, `waking`, its worktree nil; THEN is called with it and WHY: nil once its worktree is there, just before its session starts; why it wasn't made, the agent out of the crew again; or `left`, if it left the crew meanwhile. |
| `(agent-workspace-send AGENT TEXT &key submit no-branch steer late)` | Puts TEXT in AGENT's prompt; SUBMIT: sends it. Working, it gets it after its turn; waking up, once it's ready; if its session doesn't start, or is stopped first, the Activity panel says it didn't get it. LATE, a function, for a TEXT kept until its session is there: called with nil as it's sent, or with why it wasn't (`ada is asleep`). It may be called with nil again, if that session hangs and the next one gets TEXT. STEER, with SUBMIT: into the turn it works on instead, if it can take it now (`agent-workspace-steerable-p`), else as without; STEER a function: called with no argument if its agent declines it (agent-shell has interrupted the turn then). NO-BRANCH: it's no work of its own (it's told something), so no branch is made for it at rest. Returns `sent`, `queued`, `steered` or `inserted`. Sent this way, it's the app's message, not yours. |
| `(agent-workspace-steerable-p AGENT)` | Non-nil if a prompt can be steered into AGENT's turn now: it works, in a turn its session runs, with no permission's question or form waiting in it, and its agent can steer. |
| `(agent-workspace-give-issue AGENT ID TITLE &optional TYPE THEN BORROW)` | Gives issue ID to AGENT, as `t` does: claimed in `bd` as AGENT, its branch opened, then `Work on ID: TITLE` sent now, or after its turn (`queued` then). In a fresh session if AGENT's had a turn, none on ID: started again first, once it rests. A user error, nothing given, if AGENT is asleep or gone, another agent has it, `bd` doesn't claim it in time (`agent-workspace-claim-timeout`), or its branch can't be opened; to start again, if text is typed at its prompt, another issue given it waits for its turn's end, or ID or another issue for AGENT is being given already. THEN, a function: `bd` is asked, and its branch opened, in the background, Emacs not waiting for them, and THEN is called with HOW (`sent`, `queued`, or nil: not given) and WHY it wasn't. Without it, they're waited for and HOW is returned. BORROW: the worktree of yours it [borrows](agents.md#borrowing-a-worktree-of-yours) for ID, as you agreed when `t` asked; without it, a branch checked out there can't be opened. |
| `(agent-workspace-give AGENT ISSUE &optional TITLE TYPE)` | Notes ISSUE as AGENT's and opens its branch, nothing claimed or sent (what `agent-workspace-give-issue` does first). nil ISSUE: none. |
| `(agent-workspace-issue-prompt ISSUE &optional TITLE)` | The message giving an issue: `"Work on demo-a1b: TITLE"`. |
| `(agent-workspace-interrupt AGENT)` | Interrupts its turn, its raised hands refused. |
| `(agent-workspace-kill AGENT)` | Ends its session: it's gone home, its worktree kept. The issue you gave it, still in progress and its, goes back. |
| `(agent-workspace-restart AGENT &optional WHY THEN)` | Starts it again, with a fresh session: its buffer, or nil if it didn't start. If it holds an issue in a [flow](working-together.md#flows), `waking`: `bd` is asked about it first, in the background. So is it if its role runs on [another machine](#agents-on-another-machine): its place there is prepared first. THEN, a function, is called with AGENT once its session started. WHY is said with it in the Activity panel: `ada started again, fresh: 10m idle` |
| `(agent-workspace-sleep AGENT)` | Puts it to sleep: its session stopped, it stays in the crew. |
| `(agent-workspace-wake AGENT &optional THEN)` | Wakes it (asleep, gone home or stuck): a fresh session. THEN, and what it returns: as `agent-workspace-restart`. A user error if it's awake, or its role has no room. |
| `(agent-workspace-forget AGENT &optional WORKTREE THEN)` | Takes it out of its crew. Its worktree and branches: WORKTREE `keep`, `remove`, or `tidy` (the worktree removed, the branches with work not merged kept); nil: removed when they hold nothing the main checkout hasn't, else you're asked. While its worktree is still being made, it goes once it's there, or is kept, and said, if it then holds work that wasn't known (one it had before, moved). THEN, a function: its worktree is removed in the background, Emacs not waiting for it, and THEN is called with AGENT, WHY (what failed, or nil) and the branches `tidy` kept. Work found there that you weren't shown is then kept with its worktree, and said, whatever WORKTREE says. |
| `(agent-workspace-recolour AGENT COLOUR)` | Gives it COLOUR, one of `agent-workspace-colours`. |
| `(agent-workspace-colour-face COLOUR)` | COLOUR's face, its foreground the colour: `agent-workspace-colour-orange` for one of the agent workspace's own, else the theme's ANSI face (`ansi-color-blue`). `(agent-workspace-agent-face AGENT)`: an agent's. |
| `(agent-workspace-rename AGENT NAME)` | Renames it: its session, its worktree and its rest branch too. Not while it works. |
| `(agent-workspace-set-role AGENT ROLE)` | Gives it ROLE: its worktrees stay as they are, and a running session starts again, fresh. Not while it works, nor to a worker: its role comes with its issue. |
| `(agent-workspace-set-kind AGENT KIND MODEL)` | Makes it an agent of KIND, a key of `agent-workspace-kinds`, on MODEL, its own mode and effort dropped: its worktrees stay as they are, and a running session starts again, fresh. Not while it works, nor a worker. |
| `(agent-workspace-worker-p AGENT)` | Non-nil if it's a [worker](agents.md#workers). Its `agent-workspace-agent-role` is the role of the issue it holds, nil with none. |
| `(agent-workspace-role-text AGENT)` | Its role in words, to show: its role's name, or `"worker"` for a worker with no issue. |
| `(agent-workspace-session-role AGENT)` | The role its session started with, whose rules it has. A worker's stays until its session starts again, its issue gone or not. |
| `(agent-workspace-session-deny AGENT)` | What its session is denied, a list of rules in Claude Code's syntax (`"Bash(bd close:*)"`): the `deny` of the role its session started with, filled in, and, unless that role leads, the `bd` commands that change an issue's labels, status or assignee. AGENT nil: what every role but a lead's is denied. For a package that runs a command for a session itself, where the agent's own program doesn't check it. |
| `(agent-workspace-loop-set AGENT ON &optional WHY)` | Turns its [loop](working-together.md#loops) ON (non-nil: the coordinator gives it issues) or off. ON for a stuck one starts it again, its loop on already or not. WHY is said in the Activity panel. |
| `(agent-workspace-loop-p AGENT)` | Non-nil if its loop is on. |
| `(agent-workspace-loop-wake AGENT)` | The coordinator looks for an issue for it now, if it naps. Non-nil if it was napping. |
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

A raised hand may ask several things at once: two permissions, for commands the agent runs side by side. Each has a key,
and the functions with KEY read or answer that one. Without KEY, it's the latest.

| Function | What it does |
|---|---|
| `(agent-workspace-hand-options AGENT &optional KEY)` | Its raised hand's options: `((LABEL . PRESS)...)`, PRESS a function of no argument answering it so; nil if its hand isn't raised. |
| `(agent-workspace-hand-answer AGENT LABEL &optional KEY)` | Answers its raised hand with its option LABEL, said in the Activity panel. KEY: that one's, a user error if it no longer waits. |
| `(agent-workspace-hand-answer-text AGENT TEXT &optional KEY)` | Answers its question in its session with TEXT, as its free answer (its "Other"), submitted and said in the Activity panel; or its one question asked as a permission (Qwen Code's). A user error, nothing answered, if it takes none: a permission, a question on its canvas, several questions, a select with no free answer. |
| `(agent-workspace-hand-takes-text-p AGENT &optional KEY)` | Non-nil if its raised hand takes your own words, as `agent-workspace-hand-answer-text` gives them. |
| `(agent-workspace-hand-key AGENT)` | Its raised hand's key (the latest thing it asks), a string no other has; nil if its hand isn't raised. Given to the functions above and below as KEY, they answer only that. |
| `(agent-workspace-hand-keys AGENT)` | The keys of all it asks that still waits, the oldest first. |
| `(agent-workspace-hand-ask AGENT &optional KEY)` | What it asks, a plist: `:kind` (`permission` or `question`), `:title`, `:tool-kind`...; nil if it doesn't wait. |
| `(agent-workspace-hand-text AGENT &optional KEY)` | What it wants, in words: `"wants to run npm install"`. |
| `(agent-workspace-hand-description AGENT &optional KEY)` | What the step its raised hand asks about does, in the agent's own words ("Run the unit tests"): what it says, not what runs. nil if it gave none, or its hand isn't raised for a permission. |
| `(agent-workspace-hand-questions AGENT &optional KEY)` | Its raised hand's questions, one or several: its question in its session (agent-shell's form), or its questions asked as a permission (Qwen Code's). A plist each: `:key`, `:title` (its header), `:question`, `:type` (`single-select`, `multi-select`, `string`, `number`, `integer`, `boolean`), `:options` (each `:label`, `:value`, `:description`, `:recommended`), `:multiple` (several options picked) and `:free` (your own words taken). nil if it asks none. |
| `(agent-workspace-hand-answer-questions AGENT ANSWERS &optional KEY)` | Answers its raised hand's questions all at once, submitted as its form's Submit does, said in the Activity panel. ANSWERS: `((KEY . ANSWER)...)`, a question's `:key` and an option's label or value, else your own words; for a multi-select, a list of them. A user error, nothing answered, if a question is left unanswered, an answer isn't one it takes, or with KEY, if that one no longer waits. |
| `(agent-workspace-hand-decline-questions AGENT &optional KEY)` | Declines its raised hand's questions, answering none: its form's Decline pressed (questions asked as a permission: its Cancel), said in the Activity panel. A user error, nothing sent, if it asks none, or with KEY, if that one no longer waits. |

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

### What the coordinator does and waits for

| Function | What it does |
|---|---|
| `(agent-workspace-steps-going PROJECT)` | The issues whose [merge](working-together.md#a-merge) or [command](working-together.md#a-command) the coordinator does now, the first begun first, nil if none: a plist each, its `:id`, its `:title`, the step's name, `:job`, `:since`, when it began, `:does`, `merge` or `run`, `:holds`, the folders of the repositories it holds, or t, every one, and `:with`, the ids of the other issues that [its command runs for](working-together.md#once-for-several-issues), nil if none. |
| `(agent-workspace-steps-runs PROJECT)` | What it runs now, the first begun first, nil if nothing: a plist each, one for a [batch](working-together.md#once-for-several-issues), whatever its issues. `:job`, `:since`, `:does` and `:holds`, as above; `:issues`, the ids of its issues not moved on yet; `:now`, of those its command runs for now. After a run for several failed, until what it was for is over: `:failed`, how many issues that was, and `:halves`, the halves still to run after this one, a list of ids each, the next first. `:again`, the ids of those tried again after the others, as they may conflict with one of them. |
| `(agent-workspace-steps-waiting PROJECT)` | The issues that wait for the coordinator to do their step, the next first: a plist each, its `:issue`, the step's name, `:job`, `:after`, what it waits for, `:holds`, the repositories it will hold, as above, and `:alone`, non-nil if it runs alone. `:after` is a list of the ids of the issues that [hold its repositories](working-together.md#steps-that-run-at-the-same-time), or come before it for one; `limit`, as many steps run as may; or nil, it starts in a moment. As the app last fetched them; runs nothing. |
| `(agent-workspace-dispatch-retries PROJECT)` | The agents the coordinator tries again after a failure, the next first: a plist each, its `:agent`, the `:issue` it holds, or nil, `:at`, when, and `:why`, what failed. |
| `(agent-workspace-unfinished-reminded PROJECT)` | The agents [reminded](working-together.md#no-outcome-reported) of the issue they still hold, the latest first: a plist each, its `:agent`, `:issue` and `:at`, when. |

### Commands on another machine

`agent-workspace-runs-on-function` *(variable)* says how a step with a [`runs-on`](working-together.md#on-another-machine)
runs its command. It's nil until a package sets it, such as
[Agent workspace remote](https://github.com/smyrgeorge/agent-workspace-remote): you're asked then, and the command doesn't
run. It's a function of four arguments:

| Argument | What it is |
|---|---|
| COMMAND | The step's command, or a merge's `suite`, as the flow's file has it |
| LABEL | The label the machine must have |
| PROJECT | The project's main checkout |
| VARIABLES | The names of the environment's variables that mean something there too, `("BRANCH" "BRANCHES" "MAIN_BRANCH")`. A command that runs [for several issues](working-together.md#once-for-several-issues) has `AGENT_WORKSPACE_BATCH` there, not `AGENT_WORKSPACE_ISSUE` and `AGENT_WORKSPACE_BRANCH`, and a merge of several has no `BRANCH` there |

It returns a command for bash, which is run here in COMMAND's place, in the folder whose files the machine needs, with
VARIABLES set. A `user-error` says why it can't, and asks you. The command it returns:

- ends with COMMAND's exit status, or with 124 when COMMAND took too long there, 125 when it couldn't run there, or 130
  when you had it stopped there;
- stops COMMAND there when it gets `SIGTERM`, and then ends with 130. It's killed after a minute. `exec` your program, so
  that it's the one that gets the signal.

```elisp
;; Every label is a host that has the same folders.
(setq agent-workspace-runs-on-function
      (lambda (command label _project _variables)
        (format "exec run-over-there %s %s" (shell-quote-argument label) (shell-quote-argument command))))
```

### Agents on another machine

`agent-workspace-agent-runs-on-function` *(variable)* says how an agent whose role has a
[`runs-on`](roles.md#on-another-machine) runs there. It's nil until a package sets it: such an agent is stuck then, and says
why. It's a function of three arguments, called each time a session of the agent is about to start, its worktree there and
on its branch:

| Argument | What it is |
|---|---|
| AGENT | The agent. Its worktree is `agent-workspace-agent-worktree`, its project `agent-workspace-agent-project` |
| LABEL | The label the machine must have, a string |
| ANSWER | A function of one argument, to call once, now or later: the agent's place there, or a string, why it can't run there |

The agent is `waking` until ANSWER is called, and Emacs goes on. With a string, or an error, the agent is stuck and says
that. The function may return a function of no argument, called when the place isn't needed any more before a session started
in it: the agent was put to sleep, killed or started again. An answer after that does nothing.

A place is a plist:

| Key | What it is |
|---|---|
| `:command` | What starts the agent's program there, a list of strings. The program and its arguments are added at its end, and it's run here, a process of Emacs's: its input and output are the agent's |
| `:folders` | Which folder there each folder here is, `((HERE . THERE)...)`, full paths both. A folder that isn't named is the same there. The one deepest in counts: a worktree can have a pair of its own |
| `:ended` | Why the agent's program ended by itself: a function of no argument, called then, twice maybe. It returns why, in words, or nil when it can't say. The agent goes home either way; its bar, the Activity panel and `agent-workspace-agent-error` say it. Not called when you stop the agent |
| `:background-commands` | How many commands the agent left running there: a function called with a function to give the number to, now or later. nil: not known yet; give it when you can't say too, as nothing is asked again before. Without it, the ones under the process here are counted |

- **The environment.** The command has the agent's: `AGENT_WORKSPACE_AGENT`, `AGENT_WORKSPACE_PROJECT`, `BEADS_ACTOR`,
  `BEADS_DIR`, and what its kind's settings add (OpenCode's `OPENCODE_CONFIG_CONTENT` holds what its role is denied). Passing
  on what the program needs there is the command's to do, and so is what to do with a path in it.
- **The folders** are replaced in the agent's session's folder, in what it's told as it starts, in its `tools` and `deny`,
  and in each message sent to it. They're those of its session: another place is asked for as the next one starts.
- **What a command answers the agent** isn't replaced: `(agent-workspace-place-text AGENT TEXT)` is TEXT with its folders as
  those there, or as it is for an agent that runs here.
- **The count** takes the place of the local one: in the agent's `waiting` state, in
  `agent-workspace-background-commands`, and for whether it's free for an issue. It's asked for as the agent's turn ends,
  then every 3 to 30 seconds while it's waiting. While it isn't known, the last one stays, and an agent whose turn just ended
  isn't given an issue.

```elisp
;; Every label is a host that has the same folders, but for your home folder.
(setq agent-workspace-agent-runs-on-function
      (lambda (_agent label answer)
        (funcall answer (list :command (list "run-agent-there" label)
                              :folders (list (cons (expand-file-name "~") "/home/me"))))))
```

### The crew's questions to you

The coordinator asks you what to do when it can't tell: an agent that [reports no
outcome](working-together.md#no-outcome-reported), or [a merge](working-together.md#a-merge) or [a
command](working-together.md#a-command) that waits for you, runs for long, was stopped or failed too often. Each question is in the Activity panel,
with a button for each answer. `agent-workspace-question-functions` ([Hooks](#hooks)) says when one opens and closes, to
show it elsewhere. They aren't saved: after a restart, those that still hold are asked again.

| Function | What it does |
|---|---|
| `(agent-workspace-questions PROJECT)` | Its crew's open questions, the oldest first, a plist each: `:id`, a string no other has; `:project`; `:issue`, an issue's id, and `:agent`, an agent's name, those it's about, or nil; `:issues`, the ids of all the issues it's about, `:issue` the first; `:text`; `:short`, why it asks in a few words (`no outcome`), or nil; `:answers`, a plist each, its `:label` and `:help`; `:asked`, when, a `float-time`; `:answering`, the label of the answer being carried out, or nil. |
| `(agent-workspace-question ID)` | The open question of that id; nil once it's closed. |
| `(agent-workspace-question-answer ID LABEL &optional THEN)` | Answers it with its answer LABEL, as you. It's done in the background, then THEN is called with nil, or with why it wasn't done: the question stays open then. A user error if it's closed, or has no such answer. |
| `(agent-workspace-question-open PROJECT TEXT ANSWERS &key issue issues agent stands short)` | Asks you TEXT; SHORT, why in a few words, is what [the coordinator's lane](the-app.md#the-coordinators-lane) says of it (nil: TEXT). ANSWERS: a plist each, `:label`, `:help` and `:do`, a function called with one to call once it's done, with nil or why it isn't. STANDS: called with ISSUE as each fetch has it, nil once the question no longer holds: it closes. ISSUES, in ISSUE's place: several, for one question; one that moved, or that it no longer holds for, is dropped, and it closes with the last. Returns the question. |

```elisp
;; Give back every issue the crew asks you about.
(dolist (question (agent-workspace-questions default-directory))
  (agent-workspace-question-answer (plist-get question :id) "Give it back"))
```

## Branches

| Function | What it does |
|---|---|
| `(agent-workspace-review AGENT &optional BRANCH)` | Shows what BRANCH (default: the one it's on) changed since it left the main checkout's branch: in Magit, else as a diff. A command. |
| `(agent-workspace-merge AGENT &optional BRANCH)` | Merges BRANCH (default: the one it's on) into the main checkout's branch, always with a merge commit; the branch deleted, AGENT back at rest, its issue closed in the background (`agent-workspace-close-on-merge`). A command. |
| `(agent-workspace-agent-branches AGENT)` | Its branches: the one it's on, `agent/NAME`, and those of its work. |
| `(agent-workspace-branches-to-merge PROJECT &optional MAIN)` | The branches waiting to be merged into MAIN (default: the main checkout's branch), as the branches' view lists them. |
| `(agent-workspace-issue-branch ISSUE &optional TYPE TITLE)` | The branch made for ISSUE: `"fix/demo-a1b-lexer-escapes"`. |
| `(agent-workspace-branch NAME)` | The branch the agent NAME rests on: `"agent/NAME"`. |
| `(agent-workspace-main-branch PROJECT)` | The branch PROJECT's main checkout is on, or its commit. |
| `(agent-workspace-worktree-directory PROJECT NAME)` | Where the worktree of the agent NAME is made: `.agent-shell/worktrees/NAME`. Where an agent's is now: `agent-workspace-agent-worktree`. |
| `(agent-workspace-agent-folder AGENT)` | The folder it works in: its worktree, or one of yours it [borrows](agents.md#borrowing-a-worktree-of-yours). |
| `(agent-workspace-borrowing-p AGENT)` | Non-nil if it works in a worktree of yours it borrows. |
| `(agent-workspace-agent-repositories AGENT)` | Its worktrees of other repositories, there now: a plist each, `:name` (its repository's folder's), `:repository`, `:worktree`, `:branch`. |
| `(agent-workspace-repository-worktree AGENT NAME)` | Its worktree of its role's repository NAME, where it is or will be; nil if its role lists none so named. |
| `(agent-workspace-repositories-directory PROJECT NAME)` | Where the worktrees of other repositories of the agent NAME are made: `.agent-shell/repositories/NAME`. |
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
| `(agent-workspace-log-entries PROJECT)` | Its crew's log ([the pulse's](the-app.md#the-crews-log)), the newest first: plists, each its `:time` (seconds) and `:kind` (`open`, `close`, `state`, `renamed`, `usage`, `command`, `move`, `step`, `coordinator`, `scaling`), then `:agent`, `:role`, `:state`, `:issue`, `:from`, `:tokens`, `:cost`, `:currency`; a command's `:command`, `:seconds`, and, if it was a part of a step, `:part` and how it `:ended` (`failed`, `stopped`, `unknown`; nil, done); an issue's move, its `:outcome`, what that `:does` (`on`, `back`, `end`, `hand-back`...), `:flow`, `:from`, `:to` (nil: closed) and `:why`, its `:agent` `"you"` for `x`; a step the coordinator does, its `:step`, what it `:does` (`merge`, `run`), its `:state` (`started`, `done`, `failed`, `asked`, `left`), `:running` (t: asked about as it goes on) and `:why`; what else the coordinator did, its `:action` (`gave`, `reminded`, `asked`, `failed`), `:step` and `:why`; what [scaling](agents.md#scaling) did, its `:action` (`added`, `woken`, `started`, `removed`, `kept`, `failed`, `held`) and `:why`. While it's read, what's read so far. |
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
| `(agent-workspace-roles &optional PROJECT)` | PROJECT's roles: an alist of a name and its role (a plist, its `:origin` `starter`, `project` or `local`, and what it `:replaces`), the starters unless it [turns them off](roles.md#without-the-starters), the project's and yours. |
| `(agent-workspace-roles-left-out &optional PROJECT)` | Its role files left out for their errors: `((NAME :file FILE :origin ORIGIN :message MESSAGE :error TEXT)...)`. |
| `(agent-workspace-role-problems &optional PROJECT)` | What's wrong with its role files: `(error\|warning MESSAGE)` each. |
| `(agent-workspace-role-read FILE)` | Reads the role FILE: `(ROLE . PROBLEMS)`, ROLE nil if it has errors. |
| `(agent-workspace-role-count PROJECT ROLE &optional ALL)` | How many agents of ROLE run in its crew; ALL: asleep and gone home too. |
| `(agent-workspace-crew-specs &optional PROJECT)` | Its crew files: an alist of a name and its crew (a plist, its `:agents` `((ROLE . COUNT)...)`, its `:flows` the names of those it works by). |
| `(agent-workspace-crew-make PROJECT NAME &optional THEN)` | Makes what its crew lacks of the crew file NAME. Returns `(MADE FAILED TEXT)`: the agents made, those not made `((ROLE . WHY)...)`, and what the Activity panel was told. THEN, a function: their worktrees are made in the background, Emacs not waiting for them, the agents in the crew at once, in order; THEN is called with that list once the last is made. |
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
| `(agent-workspace-add-flow NAME &optional PROJECT)` | Shows the starter flow NAME, then copies it to PROJECT's flows if you agree, asking for the command that tests its merge if it has one. A command; returns its file, or nil if you declined. |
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
- `:steps`, those so far, the oldest first, the one it's at last. Each has `:job`, `:role`, `:workflow` (or `:kind`,
  `merge` or `run`, with its `:suite` or `:command`, and its `:runs-on`: [code does it](working-together.md#a-step-that-code-does)), `:round`,
  `:state` (`done`, `back` if it sent the work back, or the issue's for the last), `:agent`, `:labels` (those
  of its role that the issue had there), `:since`, `:started` (taken), `:until`, `:outcomes` (the names of those leading
  where it went), `:reason` (of one that sent the work back, or was done again: the note added to the issue in
  the same change), `:returned`, `:off`, `:tokens`, `:cost` and `:currency`.
- A step whose flow names [its parts](working-together.md#whats-inside-a-step) has `:parts`, each time one ran, then
  those to come: `:part`, `:state` (`running`, `done`, `failed`, `stopped`, `unknown`: over, how not known; `to-come`),
  `:round`, `:since` and `:until`.
- `:to-come`, the steps that may follow, each `:job`, `:role`, `:workflow` (or `:kind`...) and `:round`. In no flow, the
  role it's handed to next.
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

### An issue's next move

The coordinator works out where an issue goes by the outcome of its step, and makes that move in `bd`. It's plain code,
and keeps nothing between two moves: Beads says where each issue is. `x` and
[`finish`](command-line.md#finish) go through it, and so do an issue an agent gives back, a renamed agent's issues, and
the one a merge with `M` closes. In a project without flow
files, or for an issue in no flow, it follows the roles' `hands-to` and `returns-to`: the outcomes are `done` and
`changes`, or, with `hands-to: any`, each other role's name, `FLOW/STEP` for each step where an issue may start, and
`duplicate`. Every step has `hand-back` too: the issue is in its queue
again.

| Function | What it does |
|---|---|
| `(agent-workspace-coordinator-work-out PROJECT ISSUE OUTCOME &key notes by to label events filed)` | The move ISSUE, an issue plist, makes when its step has OUTCOME, as below. Changes nothing. NOTES, what the next one needs, or why it's closed; BY, who reports it: an agent's name, nil for you; TO, which step, of an outcome that leads to several; LABEL, which of the next role's labels; EVENTS, `bd history ID --events`' JSON: without it, the label an issue sent back had there isn't known; FILED, the ids of the issues filed for an outcome that leads to another flow, or, for `duplicate`, the one that stays open. A user error naming the step's outcomes, if OUTCOME isn't one, or saying which roles the crew lacks. |
| `(agent-workspace-coordinator-make MOVE CALLBACK &optional ASK)` | Makes MOVE in one `bd` command, as who reports it, in the background: only if the issue is still at that step, with the same assignee. Calls CALLBACK with a plist: `:state` (`moved`; `changed`, someone else moved it; `failed`; `halfway`, some of the issues it goes on as were changed, or it's linked as a duplicate, and it isn't closed: make it again; `unknown`, `bd` took too long), `:move`, the one made, and `:why` it isn't. One that leads to another flow puts the issues filed for it there first; a user error without them. ASK runs `bd` in place of the default: `(PROJECT ACTOR ARGS CALLBACK)`. |
| `(agent-workspace-coordinator-give-back PROJECT NAME ID CALLBACK)` | Issue ID, claimed for its agent NAME, open again and nobody's, in the background: only if it's still NAME's in progress. Calls CALLBACK with `bd`'s result, `(STATUS . OUTPUT)`: 13, it's no longer NAME's, and nothing changed. Returns a function that stops it. |
| `(agent-workspace-coordinator-rename PROJECT WAS NAME)` | WAS's issues in progress made NAME's, its new name, waiting for `bd`. One no longer WAS's is left as it is. Returns those `bd` failed to change, each `(ID . RESULT)`. |
| `(agent-workspace-coordinator-merged PROJECT ID REASON CALLBACK)` | Issue ID, its branch merged by you, closed with REASON, whoever has it, in the background: only if it's open or in progress. Calls CALLBACK with STATE (`closed`; `left`, not one to close; `failed`) and, failed, `bd`'s result. |
| `(agent-workspace-coordinator-waiting PROJECT)` | The ready issues the coordinator gives to no agent now, and why, as [the flow's pane](the-app.md#the-coordinator-in-the-flows-pane) shows them: a plist each, its `:issue`, the `:role` it's for, `:reason` (`paused`, `assignee`, `off`, `branch`, `role`) and `:why`, in words. By the issues the app last fetched. Changes nothing, and runs neither `bd` nor git. |
| `(agent-workspace-coordinator-say MOVE)` | Says MOVE, made, in the Activity panel and in the crew's log, with why. |
| `(agent-workspace-coordinator-label PROJECT ISSUE LABEL BY CALLBACK)` | Adds LABEL to ISSUE, an issue plist, as BY, the agent that holds it, and only while it does; said in the Activity panel. Calls CALLBACK with nil, or with why it wasn't added. |
| `(agent-workspace-take AGENT ID ANSWER)` | AGENT is given the issue ID, unless it holds another or another has ID, as [`take`](command-line.md#take) does. ANSWER is called with the reply, a plist. |
| `(agent-workspace-add-repository AGENT NAME ANSWER)` | The label of the repository NAME on the issue AGENT holds, and its worktree of it, as [`repository`](command-line.md#repository) does. ANSWER is called with the reply, a plist. |
| `(agent-workspace-finish AGENT OUTCOME ANSWER &key id notes to filed)` | AGENT's part of its issue is over, with OUTCOME, as [`finish`](command-line.md#finish) does: worked out, made and said. ANSWER is called with the reply, a plist. |
| `(agent-workspace-move PROJECT ID OUTCOME ANSWER &key by notes to filed)` | The issue ID, which nobody works on, moved by OUTCOME of its step, as [`move`](command-line.md#move) does. BY: the lead that does it, nil for you. |

A move, a plist:

- `:outcome`, and `:does`, what it does: `on`, `back`, `end`, `flow`, `into` (put in a flow), `duplicate` or `hand-back`; `:why`,
  a sentence.
- `:of`, for `duplicate`, the issue that stays open.
- `:flow`, its flow's name (`into`: the one it's put in), nil when it follows the roles; `:from` and `:to`, its steps (roles then); `:role`, the next
  one's.
- `:add` and `:remove`, labels; `:pick`, those to choose LABEL from, when nothing says which it gets.
- `:status` and `:assignee`, `""` for nobody. A step of yours: `blocked`, nobody's. Sent back: nobody's
  too. An agent whose own role has the next step keeps the issue.
- `:note`, added to its notes, or `:reason`, why it's closed.
- `:others`, for an outcome that leads to another flow: the issues it goes on as, each `:id` (if filed), `:flow`, `:job`, `:role`, `:labels`,
  `:status` and `:link`.

### Which agent gets a ready issue

| Function | What it does |
|---|---|
| `(agent-workspace-coordinator-match PROJECT ISSUES &optional HELD AGENTS)` | Works out which of PROJECT's ready ISSUES goes to which free agent, and why each of the others goes to none, as below. Changes nothing, and runs neither `bd` nor `git`. ISSUES: issue plists, in the order `bd ready` lists them. HELD: the branches that `git` says an agent can't have yet, `(ID NAME WHY)` each: issue ID's, for the agent NAME. AGENTS: the agents that may get one now; nil: every free one. |
| `(agent-workspace-coordinator-claim-for AGENT ID CALLBACK &optional ASK)` | Issue ID claimed in `bd` for AGENT, as AGENT, in the background. CALLBACK is called with WHY, nil once it's claimed, else why not, and the issue as `bd` has it. ASK runs `bd`, `agent-workspace--bd-ask` by default. It starts nothing: to give an issue, use `agent-workspace-give-issue`. |

The coordinator gives out the ready issues by it, to the [workers](agents.md#workers) whose
[loop](working-together.md#loops) is on. It asks
`git` about the branch of each pair before it claims the issue.

1. An issue assigned to an agent goes to that agent only, before any other issue.
2. An agent gets the issue that it left with changes not committed.
3. Each of the rest, the highest priority first, goes to the worker that has been free longest, unless [a
   limit](agents.md#the-pools-limits) keeps its role from one more.

It returns a plist:

- `:pairs`, `(ISSUE . AGENT)` each. An agent is in one at most.
- `:waiting`, the issues that go to nobody, a plist each: `:issue`; `:role`, the one it's for; `:reason`, and `:why`, the
  same in words.

| `:reason` | Why it goes to nobody |
|---|---|
| `paused` | The crew is paused. |
| `assignee` | The agent it's assigned to isn't free, gets another issue first, or isn't in the crew. |
| `off` | It's assigned to a fixed agent, or to a worker whose loop is off; or the workers that are free have theirs off. |
| `branch` | HELD has it for an agent free for it: another agent still uses its branch, or has changes not committed on it. |
| `limit` | [A limit](agents.md#the-pools-limits) keeps its role from one more worker, or the crew from one more agent. |
| `role` | No worker is free, or those that are get other issues; or no worker takes its role (it leads, or has no labels). |

An issue that no agent does is in neither: an epic, or one at a step of yours or one that code does.

```elisp
;; Say why each ready issue waits, as the issues were last fetched.
(add-hook 'agent-workspace-issues-fetched-functions
          (lambda (project data)
            (dolist (waiting (plist-get (agent-workspace-coordinator-match project (plist-get data :ready)) :waiting))
              (message "%s: %s" (plist-get (plist-get waiting :issue) :id) (plist-get waiting :why)))))
```

### What waits for each role

`(agent-workspace-coordinator-queue PROJECT &optional NOW)` returns what waits for each role, and who is there for it.
It uses what Emacs has already: it runs nothing and changes nothing. [Scaling](agents.md#scaling) decides by it alone.

It returns a plist:

- `:unknown`, why the issues aren't known, in words, or nil. Then only `:agents`, `:running` and `:roles` are there,
  each role its `:role` alone.
- `:agents`, the crew's agents but those gone home, and `:running`, those of them that run.
- `:workers`, its [workers](agents.md#workers). Of them: `:free`, those that would be given an issue now; `:starting`,
  those that start; `:ending`, those about to be free, their issue handed on and their turn ending, `(AGENT . UNTIL)`,
  until when each counts as such, the latest first; `:startable`, those that don't run, and would be given an issue once
  started again; `:idle`, those that do nothing and hold no issue, `(AGENT . SINCE)`, the one idle the longest first.
- `:ready`, the ready issues that nobody has, each with its `:role`, in the order they're given out.
- `:roles`, a plist for each role:

| Key | What it is |
|---|---|
| `:role`, `:labels`, `:leads`, `:max` | Its name, and what its file says |
| `:ready` | The issues ready for it that nobody has, as plists. None that no agent does: an epic, or one at a step of yours or one that code does |
| `:since` | Since when each is ready, `(ID . TIME)`. An issue whose history isn't read yet is left out |
| `:doing` | The issues in progress with its label, each with its `:assignee` |
| `:pace` | The seconds an issue takes, or nil |
| `:agents` | Those of that role now, the workers with an issue of it too, without those made for one job |

`(agent-workspace-coordinator-queue-read PROJECT)` reads the histories that `:since` lacks, in the background.

```elisp
;; Say how many issues wait for each role, and how many workers are free.
(let ((queue (agent-workspace-coordinator-queue "~/src/demo/")))
  (dolist (role (plist-get queue :roles))
    (message "%s: %d ready" (plist-get role :role) (length (plist-get role :ready))))
  (message "%d workers free" (length (plist-get queue :free))))
```

### Agents added, woken and removed

Scaling changes the crew by the first three functions only. `c` and `X` go through them too.

| Function | What it does |
|---|---|
| `(agent-workspace-coordinator-add PROJECT ROLE &key NAME LOOP ...)` | Adds an agent of ROLE, and returns it. ROLE nil, with `:worker t`: a [worker](agents.md#workers). It's in `crew.json` at once. NAME: a free one by default. LOOP: whether the coordinator gives it issues; by default, as `agent-workspace-loop` says. The other keys are `agent-workspace-create`'s. |
| `(agent-workspace-coordinator-wake AGENT)` | Starts AGENT, which doesn't run, again. If it's being removed, that's called off. |
| `(agent-workspace-coordinator-remove AGENT &key ASKED WORKTREE WANTED THEN)` | Removes AGENT, nothing of its work lost. Returns nil if it accepts, else why it refuses, in words: AGENT isn't free. From then on AGENT gets no issue. In the background, it asks `bd` for the issues and checks everything again: AGENT goes, or it stays. WANTED, a function, is called last: nil, it stays too. THEN is called with AGENT, STATE and MORE, as below. ASKED: you ask for it, so it's never refused, and WORKTREE is `agent-workspace-forget`'s. |
| `(agent-workspace-coordinator-stays AGENT &optional NOW)` | Why AGENT would be refused now, in words, or nil. |
| `(agent-workspace-coordinator-leaving-p AGENT)` | Non-nil while AGENT is being removed. |
| `(agent-workspace-coordinator-unassign PROJECT ID NAME CALLBACK)` | Issue ID, open and assigned to NAME, made nobody's, in the background. CALLBACK is called with `bd`'s result, `(STATUS . OUTPUT)`: 13, it's no longer so, and nothing changed. The coordinator does it for the issues that wait for an agent that left. |

| STATE | What came of it | MORE |
|---|---|---|
| `left` | It left the crew, and its worktrees are gone | Its branches with work that stay, or nil |
| `busy` | It stays: it does something, or an issue is ready that it could take | Why |
| `work` | It stays: its worktrees hold work | Why |
| `unknown` | It stays: `bd` didn't say what it holds | Why |
| `failed` | An error | Its message |

## The Activity panel

The [Activity panel](the-app.md#the-activity-panel)'s feed is the crew's room: each entry a plist, its `:kind` talk
(yours, the agents' answers) or the crew's activity, in groups defined once, here. A package showing the crew's
activity elsewhere (a chat, a notification) reads the same entries as they're posted, with
`agent-workspace-room-post-functions` ([Hooks](#hooks)), and sorts them as the panel's filters do.

| Function or variable | What it does |
|---|---|
| `(agent-workspace-room-post PROJECT &rest ENTRY)` | Posts ENTRY in its room: a plist, `:kind` (`note`, `you`, `reply`, `issue`, `joined`, `home`, `stuck`, `hand`...), `:agent` (its name), `:role` (the agent's: put there for you, kept once it leaves), `:text`, `:to`; an issue's line its `:issue-id`; a monitor's or an issue's its `:level` (`warning`, `error`: an agent holding two issues is a `warning`); `:fold` `t`, its text folded to its first lines when it's long, `TAB` showing it whole. Returns it, with its `:time`. |
| `(agent-workspace-room-group ENTRY)` | ENTRY's group: `talk` (`you`, `reply`), `hand` (`hand`, `question`), `issue` (`issue`, `offer`), `message` (`event`, `event-done`), `monitor`, `crew` (`joined`, `home`, `restarted`, `renamed`, `left`, `stuck`) or `note` (the rest). Its `:kind` a symbol, or a string as read back from `room.jsonl`. |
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
| `(agent-workspace-crew-save-project &optional PROJECT)` | Saves its crew as it is as [the project's crew](agents.md#the-projects-crew), in `.agent-workspace/crew.json`; a user error if it doesn't run, or if that file isn't JSON. That file's [options for scaling](agents.md#its-options-for-scaling), and whether it has [the starters](roles.md#without-the-starters), stay as they are. A command; returns what it wrote: `(:file FILE :agents NAMES :keys KEYS :changed BOOL)`. |
| `(agent-workspace-crew-setting PROJECT PACKAGE KEY &optional DEFAULT)` | Your package's setting KEY for its crew (symbols), kept in its `crew.json`'s `"settings"`, else the project's crew's, or DEFAULT if neither says. A string, a number or `t`; `false` and `null` are nil, an array a vector, an object a plist. |
| `(agent-workspace-crew-setting-set PROJECT PACKAGE KEY VALUE)` | Sets it: a string, a number, `t`, nil (`false`), a vector or a plist. Written with the crew while it runs (in a moment, only if it changed); else at once, the rest of the file as it was. |
| `(agent-workspace-crew-setting-remove PROJECT PACKAGE KEY)` | Removes it from `crew.json`: the project's crew's again, else its default. A package left without a setting goes from the file. |
| `(agent-workspace-scaling-options &optional PROJECT)` | Its [options for scaling](agents.md#its-options-for-scaling), all layers merged: a plist, `:enabled` (non-nil if scaling is on), `:add-after-minutes`, `:max-agents`..., `:exclude-roles` (names) and `:roles` (`(("reviewer" :max 2 :min 1))`, each role's [own](agents.md#a-roles-own-options) alone). What's wrong in them is shown as warnings. |
| `(agent-workspace-scaling-decisions &optional PROJECT)` | Which of its roles need one more [worker](agents.md#workers) now, and whether its pool of workers loses one ([What scaling decides](agents.md#what-scaling-decides)), scaling on or off: a plist for each role, then one for the pool, `:role` (nil for the pool), `:action` (`add` a new one, `wake` the one `:agent` names, `remove` one of those `:agents` names, or `stay`), `:why` (in words) and `:limit` (the [limit](agents.md#the-pools-limits) that stops one it needs: `max`, `roles`, `max-per-role`, `max-agents` or `last-place`, else nil), with `:held` (that limit in words). One that stays only for now has `:until`: when what it waits for is over, a `float-time`, or t when nobody knows; the pool with an idle worker has `:agents` too, the one that goes then. With `:agents`, `:whys` says why of each: `(("linus" . "linus has been idle for ..."))`. Starts and removes nobody, runs nothing. |
| `(agent-workspace-scaled-p AGENT)` | Non-nil if [scaling](agents.md#scaling) added it to its crew. |
| `(agent-workspace-pin AGENT ON)` | [Pins](agents.md#pinning-one) it (ON non-nil) or unpins it. A user error for one made for one job. |
| `(agent-workspace-pinned-p AGENT)` | Non-nil if it's pinned: scaling never removes it. |
| `(agent-workspace-hold AGENT ON)` | [Holds](agents.md#holding-one) a worker (ON non-nil) or releases it. A user error for an agent that isn't a worker. |
| `(agent-workspace-on-hold-p AGENT)` | Non-nil if it's held: it's given no issue, and its chat stays. |
| `(agent-workspace-crew-pause PROJECT &key NOW BY)` | [Pauses its crew](working-together.md#pausing-the-crew); NOW: those at work interrupted, not asked. BY: who asks, as the Activity panel says it. Returns its state, as `agent-workspace-crew-pause-state`. A user error if no crew runs there. |
| `(agent-workspace-crew-resume PROJECT &optional BY THEN)` | Resumes it: the names of the agents woken. A user error if it isn't paused. THEN, a function: `bd` is asked about the interrupted agents' issues in the background, Emacs not waiting for it, the crew paused until it has answered; THEN is called with the names of the agents woken, or with nil and why it wasn't resumed. |
| `(agent-workspace-crew-pause-state PROJECT)` | Its pause, or nil: `(:state STATE :since TIME :finishing NAMES)`, STATE `pausing` or `paused`, TIME a `float-time`. |
| `(agent-workspace-crew-pause-interrupts PROJECT)` | Whom Pause now would interrupt, to ask first: `(:names NAMES :typed NAMES)`, `:typed` those whose prompt has text typed and not sent, which is lost. nil if nobody works. |
| `(agent-workspace-paused-p PROJECT)` | Non-nil if its crew is paused, or pausing. |

`messages` in the settings is the crew's own: its `talk` and `sources_off` are in CREW's `:messages`
(`(:talk ask :sources-off (("ci" . "#reviewer")))`), not among the packages' settings.
`scaling`, `coordinator` and `starters` are the crew's too: don't name a package's settings so.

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

## An extension's pane

A package of yours can have a pane of its own on every crew's stage, as the [monitors](the-app.md#the-monitors) have:
a bar after theirs, before the Activity panel's, that opens into its pane. Agent workspace draws it, folds it and
binds its key; the package says what it shows.

| Function | What it does |
|---|---|
| `(agent-workspace-pane-add NAME &rest PANE)` | Adds the pane NAME, a symbol, or replaces it. PANE is a plist, below. It loads nothing: call it as Emacs starts. Added later, the app loaded already, it runs `agent-workspace-keys-bound-hook` ([Hooks](#hooks)). |
| `(agent-workspace-pane-remove NAME)` | Removes it, its key unbound. |
| `(agent-workspace-pane-open NAME)` | Opens it on the stage of the app you're in, the cursor in it: what your `:command` calls. |
| `(agent-workspace-pane-changed PROJECT NAME)` | What it shows changed: its bar and its pane are drawn again in a moment, once for several changes. |
| `(agent-workspace-pane-shown-p PROJECT NAME)` | Non-nil while a window shows it, open. |

| Key of PANE | What it is |
|---|---|
| `:title`, `:icon` | Its name on its bar (`"Gauges"`), and the letter in its icon (`"G"`). |
| `:mode` | Its buffer's major mode, derived from `special-mode`. The variable MODE-map holds its own keys; bind them before you add the pane. The app's keys are bound there too, where it has none of its own. |
| `:key`, `:command`, `:label` | The key that opens it from anywhere in the app, the command it runs, and what `?` says of it. A key a view already has stays the view's. |
| `:labels` | What `?` says of its own keys: `((COMMAND . "reset it")...)`. |
| `:line` | A function of the project: the rest of its line, `(LEFT . RIGHT)`, two strings. RIGHT is cut to what fits. |
| `:components` | A function of the project and of Agent UI's context (`:width`, `:graphic`...): the components it shows. |
| `:shown`, `:hidden` | Functions of the project, called as its pane comes into a window, and once it's in none any more: folded, killed, the app left or closed. Read what it shows only between the two. |

```elisp
(defvar my-gauges-mode-map (make-sparse-keymap))
(define-derived-mode my-gauges-mode special-mode "Gauges" "The gauges' pane.")
(defun my-gauges () "Open the gauges' pane." (interactive) (agent-workspace-pane-open 'gauges))

(agent-workspace-pane-add 'gauges
  :title "Gauges" :icon "G" :mode 'my-gauges-mode
  :key "H" :command 'my-gauges :label "the gauges"
  :line (lambda (_project) (cons "2 up" "all well"))
  :components (lambda (_project _ctx) (list '(:type "text" :text "Nothing to see."))))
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
| `agent-workspace-change-functions` | With an agent and what changed, a symbol: `created`, `state`, `renamed`, `role`, `moved` (its worktree, to the folder of its name, as its session starts), `unmoved` (a move failed), `colour`, `settings` (its kind, model, mode or effort), `mode` (its session's changed, for that session), `issue`, `giving` (an issue is being given to it, `bd` asked, or no longer), `making` (its worktree is long to make), `branch`, `held` (resting behind the main branch, unable to follow it, or no longer), `borrowed` (it borrows a [worktree of yours](agents.md#borrowing-a-worktree-of-yours), or no longer), `panels`, `canvas` (one closed or emptied), `loop`, `session` (a new one started), `usage`, `activity`, `part` (a command of its [that's a part of its step](working-together.md#whats-inside-a-step) began or ended), `favourite` (marked or unmarked), `pinned` (or unpinned), `hold` (held or released, or its [minute to look](agents.md#a-minute-to-look) begun or over), `forgotten`, `closed` (its crew closed). |
| `agent-workspace-state-change-functions` | With an agent, its old state and its new one, when its state changes (before `agent-workspace-change-functions`). |
| `agent-workspace-hand-functions` | With an agent that raised its hand, its `ask` set: for each request, a second one while the first still waits too. |
| `agent-workspace-question-functions` | With one of [the crew's questions to you](#the-crews-questions-to-you) and what became of it, a symbol: `opened` or `closed`. Closed, its `:answered` is the answer's label, nil if it closed by itself. |
| `agent-workspace-session-functions` | With an agent and its session's buffer, once its session started. |
| `agent-workspace-nap-functions` | With a looping worker that found no issue left for it: it naps. Once, until it takes an issue again. |
| `agent-workspace-renamed-functions` | With an agent just renamed and its name before. |
| `agent-workspace-work-elsewhere-functions` | With an agent, until one returns where work of it is that isn't in its worktree, in words (`its last work may still be on buildbox`). Until none does, that worktree isn't switched to another branch, brought to your branch's tip or removed without asking ([Work on another machine](agents.md#work-on-another-machine)). Called often, Emacs waiting: read a file, don't ask a machine. |
| `agent-workspace-repository-elsewhere-functions` | With an agent and one of its [worktrees of other repositories](roles.md#other-repositories), a folder: the same, for work that belongs in that one alone. Until none returns where it is, that worktree isn't switched to another branch or removed, and no other agent takes its branch. |
| `agent-workspace-moving-functions` | With an agent whose worktree is about to move (renamed, or its folder named as before, ROLE-NAME, as its session starts), its session stopped: close what's open there, to open again once it's `renamed` or `moved`, or where it was if it's `unmoved`. |
| `agent-workspace-closing-functions` | With a project as its crew closes, before any agent stops. |
| `agent-workspace-open-functions` | With a project as its app opens anew, until one returns non-nil. |
| `agent-workspace-layout-functions` | With a project when its app's layout changes: an agent selected, a pane opened or folded. |
| `agent-workspace-keys-bound-hook` | With nothing, once the app's keys are bound again as [another package's pane](#an-extensions-pane) is added, the app loaded already: its key and its own map's are bound by then. To bind them in Vim's states too ([With evil](the-app.md#with-evil)). |
| `agent-workspace-crew-setting-functions` | With a project, a package and a key (symbols) each time a package's [setting for the crew](#the-saved-crew) changes: set, removed, or changed by hand in `crew.json` and read again (`gR`, the crew opened). |
| `agent-workspace-issues-fetched-functions` | With a project and its issues as just fetched: a plist, `:yours` (those that wait for you, each its `:step`, or `human` at none), `:doing`, `:ready`, `:blocked`, `:deferred`, `:done` (issue plists, for the list), `:issues` (every one as `bd` has it), `:updated` (when each open one last changed, `((ID . TIME)...)`), `:links` (what each open one depends on, but its parent, `((ID (OTHER . TYPE)...)...)`), `:actor` (the agent whose `bd` command led to the fetch), `:started`, `:error`, `:prefix` (the project's issue prefix). |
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
              (message "%s (%s) %s" (agent-workspace-agent-name agent) (agent-workspace-role-text agent)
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
