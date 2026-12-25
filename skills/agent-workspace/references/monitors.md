# Writing a monitor

Everything on them, every key, event and action: [Monitors](../../../docs/monitors.md).

## A temporary one, from your shell

To know when something happens, don't wait or poll: make a temporary monitor, and end your turn. Its message starts your
next one, and it goes away by itself.

```sh
agent-workspace monitor add --name wait-ken --when "agent-rest ken" --send "ken is free" --to ada --once
agent-workspace monitor add --name wait-fix --when "issue-closed demo-a1b" --send "demo-a1b is closed" --to ada --once
agent-workspace monitor remove wait-ken
```

- `--when`: `"agent-rest NAME"`, `"issue-closed ID"`, `"every MINUTES"`, `"daily HH:MM"`, `"stalled MINUTES"`,
  `"hand MINUTES"`, `"stuck"`, and, from a lead or the user's shell only, `"check MINUTES COMMAND"` (fires once COMMAND
  exits 0).
- `--send TEXT` goes to `--to` (an agent, or `'#ROLE'`): yourself, to be told. `--tell-user TEXT` tells the user.
- It ends after it fires (`--once`), after `--for MINUTES`, or at `--until WHEN`.

## One that stays

A file, `.agent-workspace/monitors/NAME.el` for the project, committed; `.agent-shell/agent-workspace/monitors/NAME.el`
for the user alone. It holds one form, read as data:

```elisp
;;; nudge.el --- Monitor: nudge a stalled agent -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :version 1
 :when (:stalled 20)
 :do (:send "You've shown no progress for 20 minutes. If a command is stuck, stop it and say why.")
 :tries 3 :cooldown 15
 :then (:tell-user))
```

| Key | What |
|---|---|
| `:when` | A schedule (`(:every MINUTES)`, `(:daily "HH:MM")`), or what happens: `(:stalled MINUTES)`, `(:hand MINUTES)`, `(:stuck)`, `(:idle MINUTES)`, `(:leftover MINUTES)`, `(:agent-rest NAME)`, `(:issue-closed ID)`, `(:check COMMAND :every MINUTES)` |
| `:do` | `(:send TEXT)`, to the event's agent, or `:to` a name, `"#ROLE"` or `"#all"`; `(:workflow NAME :issue ID)`; `(:restart)`; `(:tell-user TEXT)`; or a function |
| `:tries`, `:cooldown` | How many times while it lasts (1), and the minutes between (15) |
| `:then` | `(:tell-user)`: the user is told if the last try didn't help |
| `:extends`, `:off` | `t`: only the keys given change in the one of the same name, or it's turned off |

- **A schedule, a check and an issue closed have no agent of their own:** their `:send` needs `:to`.
- **Prefer data to a function.** A function is code: it runs in the user's Emacs, which freezes while it does, and only
  once they trust the file. One that needs a command's output uses `agent-workspace-monitor-run`, which doesn't wait.
- **To change a starter** (`starters/monitors/` of the package), write a file of its name with `:extends t` and the keys
  that change, or `:off t`.
- `agent-workspace monitors` says each one's status, and why one is refused.
