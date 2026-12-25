# Getting started

Agent workspace has several coding agents work on one project at once, as a **crew**. Each agent is an
[agent-shell](https://github.com/xenodium/agent-shell) session in a git worktree of its own, with a name, a role, a
colour and a state. One app in Emacs shows the project's issues, a stage with a pane per agent, and an Activity panel
where the crew talks to you. From a shell, one command does the same: `bin/agent-workspace`.

![The crew's app: the issues and the minimap on the left; the stage beside them, ada's pane open, the other agents folded to bars, then the pulse's, the monitors' and the Activity panel's bars](images/app.png)

## The model

- A **crew** is a project's agents. A project has one crew, run in one Emacs at a time.
- An **agent** has a name (`ada`), a role (`builder`), a colour and a state (at the desk, working, hand raised...). Its
  session runs in its own worktree, `.agent-shell/worktrees/builder-ada`, in the buffer `ada · builder`. Each piece
  of its work gets a branch of its own there: `feat/demo-a1b-lexer-string-escapes` for an issue.
- A **role** is a Markdown file, `NAME.md`: its front matter says what its agents may do (their tools, what they're
  denied, their model and permission mode), which issues they take (`labels`), and where they hand them when done
  (`hands-to`). The text after it is their instructions.
- A **crew file** lists the agents a crew should have: `agents: scribe, builder 2, reviewer`. Picking it makes those
  the crew lacks.
- The **issues** are the project's [Beads](https://github.com/gastownhall/beads) issues, read and written with `bd`.
  An agent takes one you give it, or, when it **loops**, the next ready issue its role's labels say.
- The **app** shows the issues on the left (with the **minimap** under them), and the **stage** beside them: a pane per
  agent, the selected one open, and the **Activity panel**, the crew's chat and all it does, its bar last.
- You review each branch and merge it, or the crew's reviewer does. Agents never push.

## Requirements

| What | Used for |
|---|---|
| Emacs 29.1 or later, running as a server | Everything. `bin/agent-workspace` reaches it through `emacsclient`. |
| [agent-shell](https://github.com/xenodium/agent-shell) 0.99.0 or later | The agents' sessions. |
| [Agent UI](https://github.com/smyrgeorge/agent-ui) 0.1.0 or later | Each agent's canvas and panels, on its pane; a question on its canvas as a raised hand. Not on MELPA yet. |
| `git` | Every agent's worktree and branches, and merging them. A project needs a first commit. |
| [Beads](https://github.com/gastownhall/beads)' `bd` | The crew's issues: the issue list, giving an issue, loops, work handed on. Without it, agents work on what you tell them. |
| `bash` and `emacsclient` | `bin/agent-workspace`. |
| An agent agent-shell runs | Claude Code by default; others with a role's `kind` ([Agents other than Claude Code](roles.md#agents-other-than-claude-code)). |

Optional, used when they're there:

| What | Used for |
|---|---|
| [Magit](https://magit.vc) | A branch's changes and commits. Without it, `git diff` and `git log` in a buffer. |
| [treemacs](https://github.com/Alexander-Miller/treemacs) | The crew's lanes under treemacs once you've left the app ([The crew under treemacs](the-app.md#the-crew-under-treemacs)). |
| [persp-mode](https://github.com/Bad-ptr/persp-mode.el) | The app in a workspace of its own. Without it, in the selected frame, your windows given back as you leave. |
| [nerd-icons](https://github.com/rainstormstudio/nerd-icons.el) and its font | The icons of roles, states and issue types. Without them, plain glyphs, as in a terminal. |
| [Corfu](https://github.com/minad/corfu) | The Activity panel's `#` list popping up as you type. `TAB` completes without it. |
| projectile or project.el | The projects offered when you open the app outside one. |

## Installing

Agent workspace isn't on MELPA yet, and neither is Agent UI: install both from their repositories. Whichever way you
use, the package's `bin/` and `starters/` folders must be installed with its Lisp files: the command, and the starter
roles and crews, live there.

With Emacs's built-in `package-vc` (Emacs 29.1 or later), Agent UI first:

```elisp
(package-vc-install "https://github.com/smyrgeorge/agent-ui")
(package-vc-install "https://github.com/smyrgeorge/agent-workspace")
```

This installs agent-shell from your package archives.

With `use-package` and its `:vc` keyword (built in from Emacs 30):

```elisp
(use-package agent-ui
  :vc (:url "https://github.com/smyrgeorge/agent-ui" :rev :newest)
  :config (agent-ui-mode 1))

(use-package agent-workspace
  :vc (:url "https://github.com/smyrgeorge/agent-workspace" :rev :newest)
  :config
  (require 'server)
  (unless (server-running-p) (server-start))
  (agent-workspace-mode 1))
```

With [straight.el](https://github.com/radian-software/straight.el):

```elisp
(straight-use-package
 '(agent-ui :type git :host github :repo "smyrgeorge/agent-ui"
            :files (:defaults "bin" "assets" "skills")))
(straight-use-package
 '(agent-workspace :type git :host github :repo "smyrgeorge/agent-workspace"
                   :files (:defaults "bin" "skills" "docs" "starters")))
```

With Doom Emacs, in `packages.el`:

```elisp
(package! agent-ui
  :recipe (:host github :repo "smyrgeorge/agent-ui"
           :files (:defaults "bin" "assets" "skills")))
(package! agent-workspace
  :recipe (:host github :repo "smyrgeorge/agent-workspace"
           :files (:defaults "bin" "skills" "docs" "starters")))
```

## Setting it up

```elisp
(require 'agent-workspace)
(server-start)            ; bin/agent-workspace reaches Emacs through its server
(agent-workspace-mode 1)
```

Loading the package changes nothing by itself. `agent-workspace-mode` is a global minor mode that ties the agent
workspace to Emacs, agent-shell and Agent UI, and turning it off removes it again:

- **A crew's agent is told what it is**, in its system prompt, or first in its first message for an agent that takes
  none ([What an agent is told](#what-an-agent-is-told)).
- **The app's buffers are shown where they belong**: a file opened from the app goes where you came from, the app left
  (a rule of `display-buffer-alist`). An agent's canvases and panels go on its pane on the stage.
- **Its mode line entries**: the crew's tally in the frames not showing it, and an agent's name on the files of its
  worktree ([Its name on its worktree](agents.md#its-name-on-its-worktree)).
- **The crew under treemacs**, once you've left the app, while treemacs shows its project.
- **agent-shell's queue and steering**, so the Activity panel tells your messages from the app's; projectile's and
  project.el's name for an agent's worktree, `demo · ada`.
- **The crews' agents stop as Emacs quits**, asking nothing, and no process of theirs is left.

Emacs must run a server: the command talks to it through `emacsclient`. Without one, the command fails with exit
status 3 and says so.

Only `agent-workspace.el` is loaded with Emacs, so Emacs's start doesn't wait for it. The rest, its parts
(`agent-workspace-parts.el`), is loaded the first time it's used: `M-x agent-workspace-open`, `M-x agent-workspace-new`,
or a request from `bin/agent-workspace`. What the mode ties to Emacs is tied once they are.

Turn on Agent UI as well, `(agent-ui-mode 1)` ([its setup](https://github.com/smyrgeorge/agent-ui#setup)): it gives
each agent its canvas, to show its plan and ask its questions on.

### Keys

The app's keys are plain Emacs bindings in its buffers: `c`, `t`, `j`, `k`, `?`... ([Keys](the-app.md#keys)). With
evil, add them to its normal and motion states yourself ([With evil](the-app.md#with-evil)).

In an agent's own session, the same keys work after a prefix you bind. `agent-workspace-session-map` holds them:

```elisp
(with-eval-after-load 'agent-shell
  (define-key agent-shell-mode-map (kbd "C-c w") agent-workspace-session-map))
```

`C-c w ]` is then the next agent, `C-c w ?` lists the keys. Bind a key for opening the app too:

```elisp
(global-set-key (kbd "C-c a w") #'agent-workspace-open)
```

## A first crew

In a git repository with a commit, whose issues Beads tracks (`bd init`):

1. `M-x agent-workspace-open`. The app opens, in a workspace of its own named `crew · demo` with persp-mode, else in
   the selected frame. The issues are on the left. The stage is empty, and says so.
2. `c`. "Role or crew:" lists the roles, a row each (what it does, how many run, its model, its
   mode, the issues it takes), then the crews. Pick the crew `full`: a scribe, a builder and a reviewer are made at
   once, each named from `agent-workspace-names` (in a new project: the scribe `ada`, the builder `grace`, the
   reviewer `linus`), each in its own worktree. The builder and the reviewer loop: their roles have labels.
   With [Agent workflow](https://github.com/smyrgeorge/agent-workflow) installed, you're then asked whether to add the
   flow `build`, which says the way an issue goes from the builder to merged. Say yes, and commit its file, or no: the
   crew works either way ([The starter flows](roles.md#the-starter-flows)).
3. `#` opens the Activity panel on the stage, the cursor in its compose line, at its bottom:
   `#scribe we need string escapes in the lexer`. The scribe writes the issue with you, with `bd`, labelled for the
   builders.
4. The issue shows under **Ready**, for the builders. The builder, free and looping, takes it: it claims it as itself,
   its worktree goes on the branch `feat/demo-a1b-lexer-string-escapes`, and its fresh session gets
   `Work on demo-a1b: Lexer: string escapes`. The issue moves to **In progress**, with the builder on it.
5. When it wants to run a command its role doesn't allow, it raises its hand: the Activity panel, its bar and its
   pane's header line show the options as buttons. `a` goes to the next raised hand, `A` answers it.
6. Done, the builder hands the issue to the reviewers. The reviewer reviews its branch, tries the merge with the whole
   suite in a worktree of its own, then merges it into the main branch and closes the issue. Changes asked go back to
   the builder.

![The crew's app: the issues and the minimap on the left; the stage beside them, ada's pane open, the other agents folded to bars, then the pulse's, the monitors' and the Activity panel's bars](images/app.png)

With the crew `small` there's no reviewer: the builder tells you its work is ready. `d` shows its branch's changes, and
`M` merges it into your checkout, closing its issue. To approve each change before the reviewer merges it, add the flow
`build-with-approval` with `gf`.

`q` leaves the app: the crew goes on, its lanes under treemacs and what needs you in the mode line. `Q` closes it at
once: every agent exits. Its worktrees stay, and the crew is saved in `.agent-shell/agent-workspace/crew.json`:
`M-x agent-workspace-open` starts it again.

## From a shell

The same crew from a shell. The examples call `bin/agent-workspace` by its name alone: its full path is in
`agent-workspace-command` ([The command line](command-line.md)).

```sh
agent-workspace crew full                # the agents of the crew file full the crew lacks, made
agent-workspace status                   # each agent's state, issue, branch, raised hand, as JSON
agent-workspace give demo-a1b --to grace # as t: claimed as grace, sent now or after her turn
agent-workspace loop grace off           # as L
```

`crew full`'s reply lists the agents it made:

```json
{"ok":true,"made":[{"name":"ada","role":"scribe","worktree":"/home/you/src/demo/.agent-shell/worktrees/scribe-ada","branch":"agent/ada","state":"waking"},
                   {"name":"grace","role":"builder","worktree":"...","branch":"agent/grace","state":"waking"},
                   {"name":"linus","role":"reviewer","worktree":"...","branch":"agent/linus","state":"waking"}]}
```

## What an agent is told

A crew's agent is told, in its system prompt, after agent-shell's (`agent-shell-system-prompt`):

- who it is: `You are grace, the builder in a crew of coding agents the user runs at once on demo, from Emacs`;
- that it works for you: its work comes from you, in its session, the Activity panel or an issue you give it;
- where it works: its own worktree, never your checkout; on the branch made for it, never switching, making or renaming
  one; its `bd` commands run as itself (`BEADS_ACTOR`);
- that it holds one issue at a time: the one the crew gave it (its loop, or you with `t` or `give`). It never claims
  another itself (`bd update --claim`, `bd ready --claim`) while it holds one. When another must come first, it says
  so, in its answer or with its hand raised: it finishes the one it holds or hands it back, and the crew gives it the
  next, in a fresh session on a branch of its own. The Activity panel says it when an agent holds two anyway;
- the project's roles and the labels of the issues each is for;
- where [the agent-workspace skill](#the-skill) is, and to read its part on issues before it files one;
- how it hands an issue on, if its role does ([Work handed on through issues](working-together.md#work-handed-on-through-issues)),
  and, in a project with [flows](working-together.md#flows), that an issue in one follows it instead (its step and what
  comes next are told with the issue);
- if it holds an issue in a flow as its session starts again (restarted, or woken): which, its step, and where each
  outcome leads;
- its crew, and how to message another agent, while agents may talk
  ([Agents asking each other](working-together.md#agents-asking-each-other));
- the roles it may make agents of for one job, if its role does ([An agent for one
  job](working-together.md#an-agent-for-one-job)), how, and never to wait for their result;
- if it's [made for one job](agents.md#made-for-one-job): that, who made it, and how to end it with its result;
- then its role's instructions.

A lead is told instead that it runs the crew on your word, and never starts work by itself
([The lead](working-together.md#the-lead)), and nothing of holding one issue: it takes none. Its
environment has its name (`BEADS_ACTOR`,
`AGENT_WORKSPACE_AGENT`), the project (`AGENT_WORKSPACE_PROJECT`) and its issues (`BEADS_DIR`: it works in a worktree).

`agent-workspace-system-prompt` (`t`) turns this on. An agent whose kind takes no system prompt from Emacs is told it
first in its first message, the one the crew sends it or the one you type, as a block of its own. Set it to nil to tell
agents yourself, with `(agent-workspace-agent-context)`, called while an agent's session starts
([Emacs Lisp interface](lisp.md#what-agents-are-told)).

### The skill

`skills/agent-workspace/SKILL.md` in the package's folder (`agent-workspace-skill`) explains to agents how a crew works:
roles, loops, how an issue moves from role to role, flows, and the command. So you can ask any agent of a crew how it
works. An agent reads the rest only when it needs it:

| Its reference | For |
|---|---|
| `references/writing-issues.md` | Filing an issue: its flow, its labels and status, its links. The starters that file issues follow it |
| `references/roles.md` | Writing a role or a crew file |
| `references/monitors.md` | Writing a monitor, or making a temporary one |
| `references/flows.md` | Writing a flow |
| `references/moving-to-flows.md` | Moving a crew to flows, when you ask the lead ([Moving a crew to flows](roles.md#moving-a-crew-to-flows)) |

Every role's agents read it, and the docs and starters it points to, without asking for your OK, whatever their `tools`.
A package installed without its `skills/` folder tells them nothing of it: keep it in your recipe's `:files`.

## Next steps

- [The app](the-app.md): every key, the Activity panel, the minimap, the branches to merge.
- [Roles and crews](roles.md): writing your own.
- [Working together](working-together.md): loops, handing work on, the lead, the inbox.
- [Customization](customization.md): the options.
