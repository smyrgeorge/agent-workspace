;;; restart-long-running.eld --- Starter monitor: the lead and the scribe started again, fresh, after 10 minutes at rest -*- mode: lisp-data -*-
;;
;; The roles that never loop through issues, the lead and the scribe, keep
;; one conversation for as long as they run, and each of their turns reads
;; all of it again: it only grows, and so does what each turn costs.  Once
;; at the desk or done 10 minutes since its last turn ended, each is started
;; again, fresh, as r does: its worktree, branch and issue stay, its
;; conversation goes.  The room says it, with why: "ada started again,
;; fresh: 10m idle".  Not while something would be lost (its hand raised,
;; an event or a prompt queued for it, its background work, text typed at
;; its prompt): it waits for its next rest.  What matters goes in issues and
;; notes, as a restart loses the rest.  Agents that loop start each issue
;; in a fresh session already.
;;
;; A starter: every crew has it, trusted, the package's own.  A file of its
;; name in a project's .agent-workspace/monitors/ (for the team) or in its
;; .agent-shell/agent-workspace/monitors/ (for you alone) replaces it, or
;; changes part of it:
;;   (agent-workspace-monitor :version 1 :extends t :when (:idle 30 :agents ("#lead")))
;; or turns it off:
;;   (agent-workspace-monitor :version 1 :off t)
(agent-workspace-monitor
 :version 1
 :when (:idle 10 :agents ("#lead" "#scribe"))
 :do (:restart))
