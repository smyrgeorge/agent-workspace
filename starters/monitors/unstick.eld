;;; unstick.eld --- Starter monitor: report a stalled agent to the lead -*- mode: lisp-data -*-
;;
;; An agent holding an issue with no progress for 20 minutes (no tool call,
;; no change of state, no commit), or a command run far past its usual time,
;; is reported to the crew's lead: who stalled and on what is added under
;; the text.  The starter lead acts on it by a standing permission
;; (starters/roles/lead.md) that takes only a message naming this monitor:
;; hence the text's first words.  Tried 3 times, 15 minutes apart, then
;; you're told.  With no lead in the crew, you're told at once instead.
;;
;; A starter: every crew has it, trusted, the package's own.  A file of its
;; name in a project's .agent-workspace/monitors/ (for the team) or in its
;; .agent-shell/agent-workspace/monitors/ (for you alone) replaces it, or
;; changes part of it:
;;   (agent-workspace-monitor :version 1 :extends t :when (:stalled 30))
;; or turns it off:
;;   (agent-workspace-monitor :version 1 :off t)
(agent-workspace-monitor
 :version 1
 :when (:stalled 20)
 :do (:send "Monitor unstick: an agent has stalled (below). Check it, then nudge it or stop its hung command, as your role allows, and tell the user what you found and what you did."
            :to "#lead")
 :tries 3 :cooldown 15
 :then (:tell-user))
