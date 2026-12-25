# Agent workspace documentation

Agent workspace has several coding agents work on one project at once, as a crew. Each has a name, a role, a colour and
a state, and works in its own git worktree, on a branch of its own for each piece of work. Each is an
[agent-shell](https://github.com/xenodium/agent-shell) session, and its role, a Markdown file, says what it does and
may do. One app in Emacs shows the project's issues, a stage with a pane per agent, and an Activity panel where the
crew talks to you.

![The crew's app: the issues and the minimap on the left; the stage beside them, ada's pane open, the other agents folded to bars, then the pulse's, the monitors' and the Activity panel's bars](images/app.png)

## Contents

- [Getting started](getting-started.md): the model, installing it, turning it on, its keys, a first crew, from a
  shell, what an agent is told, and the skill its agents read.
- [The app](the-app.md): opening, leaving and closing it, the issues, the stage, every key, in an agent's session, the
  minimap, the crew under treemacs and in the mode line, the Activity panel, raised hands, and the branches to merge.
- [Agents](agents.md): making one, its session, permission mode, worktree, colour and name, its states, its branches
  and merging them, what you do to one, its panels, its name on its worktree, the saved crew, and closing a crew.
- [Roles and crews](roles.md): the starter roles, a role file and its keys, what it may name, where roles live, what
  the check refuses, agents other than Claude Code, and crew files.
- [Working together](working-together.md): loops on ready issues, work handed on through issues, flows, agents asking each
  other, the lead, and the inbox for events from outside.
- [Monitors](monitors.md): files that act on the crew by themselves, on a schedule or when something happens in it:
  when, what they do, their tries and telling you, what they did, trusting them, pausing them.
- [The command line](command-line.md): every `bin/agent-workspace` operation, its JSON reply, exit statuses, the
  environment, and what an agent may run.
- [Customization](customization.md): every user option, grouped, with its default.
- [Emacs Lisp interface](lisp.md): crews and agents, making and running them, the app, roles, the inbox, what agents
  are told, and hooks.

## Extensions

Packages of their own, built on the [Emacs Lisp interface](lisp.md) alone, each installed and turned on if you want it:

- [Agent workspace Telegram](https://github.com/smyrgeorge/agent-workspace-telegram): the crew in a Telegram group,
  through a bot of yours that Emacs runs. A topic per agent, where you talk to it and answer its raised hands, and
  topics for the crew's agents, issues, monitors, activity and pulse.
