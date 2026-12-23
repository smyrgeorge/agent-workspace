;;; leftover-background.eld --- Starter monitor: a looping agent asked to stop what it left running -*- mode: lisp-data -*-
;;
;; A looping agent whose turn is over, holding no issue, but still waiting
;; on what it left running in the background (a command, a watcher: "I'll
;; pick up from here when it finishes") isn't at rest, so its loop takes
;; no next issue.  Once it has waited 5 minutes, it's asked to stop it
;; unless it's still needed, and to say which.  It never stops a process
;; itself: the agent decides.  The turn the ask starts doesn't end it:
;; waiting again after it, the agent is asked again once that wait has
;; lasted 5 minutes, 10 minutes after the last ask at the soonest.  After
;; 3 asks with it still waiting, you're told, once, and it's asked no more
;; until it rests (at the desk, done or napping), turns its loop off or
;; takes an issue.
;;
;; A starter: every crew has it, trusted, the package's own.  A file of its
;; name in a project's .agent-workspace/monitors/ (for the team) or in its
;; .agent-shell/agent-workspace/monitors/ (for you alone) replaces it, or
;; changes part of it:
;;   (agent-workspace-monitor :version 1 :extends t :when (:leftover 15))
;; or turns it off:
;;   (agent-workspace-monitor :version 1 :off t)
(agent-workspace-monitor
 :version 1
 :when (:leftover 5)
 :do (:send "Monitor leftover-background: your turn is over, but you left something running in the background, and it keeps your loop from taking your next issue. Stop it unless it's still needed, and say which.")
 :tries 3 :cooldown 10
 :then (:tell-user))
