;;; agent-workspace-flow-parts.el --- The parts inside a flow's step, from its agent's commands  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace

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

;; What's inside a flow's step (flows.el): the parts: its flow file lists,
;; each a name and the regexp of the commands that are it (the build's
;; suite, its merge).  Found in the commands its agent runs, as its
;; session's tool calls come (stalls.el passes them on): the agent reports
;; nothing, and nothing here stops, changes or approves a command.
;;
;; A part runs while its command does, then is done, or failed, as it ends:
;; - a command its agent waits for, by its tool call's last update;
;; - one left running in the background (Claude Code's run_in_background),
;;   whose tool call is over at once, by the SDK's task_notification, which
;;   its adapter passes on when asked to as its session starts
;;   (`agent-workspace--claude-raw-messages', session.el): its tool call's
;;   id, and whether it failed.  Another kind's, or a session started before
;;   that was asked: once none of its agent's commands is left (its processes
;;   say it: background.el), over, how not known.
;; Its turn cut off, or its session stopped: stopped.
;;
;; Kept in the crew's log (log.el) as it ends, a command line with its :part,
;; whatever its time, and :ended, unless it was done: "failed", "stopped" or
;; "unknown".  The ones running are in memory only: they end with Emacs.
;;
;; Which step of its issue a part is of is worked out as it's shown
;; (`agent-workspace--flow-parts-put'): the last one begun by then that
;; lists it.  So a label bd hasn't shown yet as the command starts puts it
;; nowhere wrong.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--flow-job "agent-workspace-flows")
(declare-function agent-workspace--flow-of "agent-workspace-flows")
(declare-function agent-workspace--flow-place "agent-workspace-flows")
(declare-function agent-workspace--issues-buffer "agent-workspace-issues")
(declare-function agent-workspace--log-member-p "agent-workspace-log")
(declare-function agent-workspace--log-open "agent-workspace-log")
(declare-function agent-workspace--log-write "agent-workspace-log")
(declare-function agent-workspace--stall-background-p "agent-workspace-stalls")
(declare-function agent-workspace--stall-command "agent-workspace-stalls")
(declare-function agent-workspace--tool-command "agent-workspace-activity")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-log-entries "agent-workspace-log")
(defvar agent-workspace--agent)
(defvar agent-workspace--issues-data)
(defvar agent-workspace--log-turn-issues)

;; ====== VARIABLES ======

(defvar agent-workspace--flow-parts (make-hash-table :test #'eq :weakness 'key)
  "The parts each agent's commands are, running: an agent to a list.
A plist each: :id, its tool call's; :command, its command line; :text, as
the crew's log has it; :part; :issue; :start, a `float-time'; :background,
non-nil once it's left running in the background; :refused, once its
permission was.")

(defvar agent-workspace--flow-parts-over (make-hash-table :test #'eq :weakness 'key)
  "The ids of each agent's last tool calls that were parts, over.
Another update of one starts no part again.")

(defconst agent-workspace--flow-parts-grace 5
  "The seconds a background command's end is waited for once its process is gone.
Its adapter says it, and how it ended, a moment after.")

(defconst agent-workspace--flow-parts-slack 2
  "The seconds a part may start before its step: bd's times are whole seconds.")

;; ====== WHICH PART A COMMAND IS ======

(defun agent-workspace--flow-parts-issue (agent)
  "The issue AGENT's commands are for: its own, else its turn's, or nil."
  (or (agent-workspace-agent-issue agent) (gethash agent agent-workspace--log-turn-issues)))

(defun agent-workspace--flow-parts-listed (agent)
  "The parts AGENT's commands may be, ((PART . REGEXP)...).
Those of the step its issue is at, as its labels were last fetched, then
those of its role's other steps in that flow (it may have just moved on).
Its issue not fetched: of its role's steps in every flow."
  (let* ((project (agent-workspace-agent-project agent))
         (flows (agent-workspace-flows project)))
    ;; Most projects' flows list none: nothing more to look for.
    (when (seq-some (lambda (flow) (seq-some (lambda (job) (plist-get (cdr job) :parts)) (plist-get (cdr flow) :jobs)))
                    flows)
      (let* ((id (agent-workspace--flow-parts-issue agent))
             (issue (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                              (plist-get (buffer-local-value 'agent-workspace--issues-data
                                                             (agent-workspace--issues-buffer project))
                                         :issues)))
             (flow (car (agent-workspace--flow-of project (plist-get issue :labels))))
             (at (and flow (plist-get (agent-workspace--flow-place project flow (plist-get issue :labels)) :job))))
        (append (and at (plist-get (agent-workspace--flow-job flow at) :parts))
                (cl-loop for its in (cond (flow (list flow)) ((not issue) (mapcar #'cdr flows)))
                         append (cl-loop for (_ . job) in (plist-get its :jobs)
                                         when (equal (plist-get job :role) (agent-workspace-agent-role agent))
                                         append (plist-get job :parts))))))))

(defun agent-workspace--flow-part-of (agent command)
  "The part AGENT's COMMAND is: the first listed whose regexp matches, or nil.
\"suite\" for \"tests/run.sh all\", with suite: \"tests/run\\\\.sh all\"."
  (let ((case-fold-search nil))
    (car (seq-find (lambda (part) (string-match-p (cdr part) command)) (agent-workspace--flow-parts-listed agent)))))

;; ====== AS ITS COMMANDS RUN ======

(defun agent-workspace--flow-parts-set (agent runs)
  "AGENT's parts running now RUNS, said to `agent-workspace-change-functions'."
  (if runs (puthash agent runs agent-workspace--flow-parts) (remhash agent agent-workspace--flow-parts))
  (agent-workspace--changed agent 'part))

(defun agent-workspace--flow-part-end (agent run &optional ended now)
  "RUN, a part of AGENT's, over at NOW: written in its crew's log.
ENDED how, unless it was done: \"failed\", \"stopped\", \"unknown\"."
  (let ((now (or now (float-time)))
        (project (agent-workspace-agent-project agent)))
    (when (agent-workspace--log-member-p agent)
      (agent-workspace--log-open project)
      (agent-workspace--log-write
       project (append (list :time (round now) :kind 'command :agent (agent-workspace-agent-name agent)
                             :role (agent-workspace-agent-role agent) :issue (plist-get run :issue)
                             :command (plist-get run :text) :seconds (round (- now (plist-get run :start)))
                             :part (plist-get run :part))
                       (and ended (list :ended ended)))))
    (agent-workspace--flow-part-drop agent run)))

(defun agent-workspace--flow-part-drop (agent run)
  "RUN, a part of AGENT's, no longer running, nor to run again."
  (puthash agent (seq-take (cons (plist-get run :id) (gethash agent agent-workspace--flow-parts-over)) 20)
           agent-workspace--flow-parts-over)
  (agent-workspace--flow-parts-set agent (remq run (gethash agent agent-workspace--flow-parts))))

(defun agent-workspace--flow-parts-tool-call (agent data now)
  "AGENT's tool call updated at NOW, DATA (agent-shell's): the part it is.
Its command one that a part of its step matches, it runs from then; its
last update, it's over.  Non-nil if that ended a part: its line is in the
crew's log.  Called by stalls.el, for a tool call that executes."
  (let* ((id (alist-get :tool-call-id data))
         (tool-call (alist-get :tool-call data))
         (command (agent-workspace--tool-command tool-call))
         (status (map-elt tool-call :status))
         (runs (gethash agent agent-workspace--flow-parts))
         (run (seq-find (lambda (run) (equal (plist-get run :id) id)) runs)))
    ;; Its command line comes after its first update, maybe in pieces.
    (when (and command (agent-workspace--flow-parts-issue agent)
               (not (member id (gethash agent agent-workspace--flow-parts-over)))
               (not (plist-get run :background))
               (not (equal command (plist-get run :command))))
      (let ((part (agent-workspace--flow-part-of agent command)))
        (when (or run part)
          (let ((new (and part (append (list :id id :command command :text (agent-workspace--stall-command tool-call)
                                             :part part :issue (agent-workspace--flow-parts-issue agent)
                                             :start (or (plist-get run :start) now))
                                       (and (plist-get run :refused) (list :refused t))))))
            (agent-workspace--flow-parts-set agent (append (and new (list new)) (remq run runs)))
            (setq run new)))))
    (when run
      (cond
       ((and (plist-get run :refused) (member status '("completed" "failed")))
        (agent-workspace--flow-part-drop agent run)
        t)
       ((equal status "failed") (agent-workspace--flow-part-end agent run "failed" now) t)
       ;; Its tool call over at once, it runs on.
       ((agent-workspace--stall-background-p tool-call) (plist-put run :background t) nil)
       ((equal status "completed") (agent-workspace--flow-part-end agent run nil now) t)))))

(defun agent-workspace--flow-parts-answered (agent data now)
  "AGENT's permission answered at NOW, DATA (agent-shell's).
The part its tool call is starts then; refused, it never ran."
  (when-let* ((run (seq-find (lambda (run) (equal (plist-get run :id) (alist-get :tool-call-id data)))
                             (gethash agent agent-workspace--flow-parts))))
    (plist-put run :start now)
    ;; ACP's options: reject, reject_once, reject-always...
    (when (or (alist-get :cancelled data)
              (string-prefix-p "reject" (format "%s" (alist-get :option-id data))))
      (plist-put run :refused t))))

(defun agent-workspace--flow-parts-notified (args)
  "A command left in the background over: the part it was too.
ARGS as `agent-shell-incoming-notification-functions' gives them.  Claude
Code's SDK's message, task_notification, passed on by claude-agent-acp:
its tool call's id, its status (completed, failed, stopped).  Non-nil,
claimed, for an agent's session: we asked for it."
  (when-let* (((equal (map-nested-elt args '(:acp-notification method)) "_claude/sdkMessage"))
              (message (map-nested-elt args '(:acp-notification params message)))
              ((equal (map-elt message 'subtype) "task_notification"))
              (buffer (map-nested-elt args '(:state :buffer)))
              ((buffer-live-p buffer))
              (agent (buffer-local-value 'agent-workspace--agent buffer)))
    (when-let* ((run (seq-find (lambda (run) (equal (plist-get run :id) (map-elt message 'tool_use_id)))
                               (gethash agent agent-workspace--flow-parts))))
      (agent-workspace--flow-part-end agent run (pcase (map-elt message 'status)
                                                  ("completed" nil)
                                                  ("failed" "failed")
                                                  (_ "stopped"))))
    t))

(defun agent-workspace--flow-parts-none-left (agent)
  "None of AGENT's commands runs any more, by its processes.
Its parts in the background over, how not known, unless its adapter says
it in a moment.  Called by background.el."
  (when-let* ((runs (seq-filter (lambda (run) (plist-get run :background)) (gethash agent agent-workspace--flow-parts)))
              (now (float-time)))
    (run-at-time agent-workspace--flow-parts-grace nil
                 (lambda ()
                   (dolist (run runs)
                     (when (memq run (gethash agent agent-workspace--flow-parts))
                       (agent-workspace--flow-part-end agent run "unknown" now)))))))

(defun agent-workspace--flow-parts-state-h (agent _old new)
  "AGENT's state NEW: its turn over, the parts it was waiting for stopped.
Its session stopped, or a new one starting: those in the background too.
In `agent-workspace-state-change-functions'."
  (unless (memq new '(working hand))
    (dolist (run (gethash agent agent-workspace--flow-parts))
      (when (or (memq new '(asleep home waking)) (not (plist-get run :background)))
        (agent-workspace--flow-part-end agent run "stopped")))))

;; ====== THE PARTS OF AN ISSUE'S STEPS ======

(defun agent-workspace-flow-part-runs (project)
  "Every part PROJECT's crew's commands were or are, the oldest first.
A plist each: :issue, :part, :state (running, done, failed, stopped, or
unknown: over, how not known), :since, and :until once over.  From its log,
and those running now."
  (seq-sort-by
   (lambda (run) (plist-get run :since)) #'<
   (append
    (cl-loop for entry in (agent-workspace-log-entries project)
             when (and (eq (plist-get entry :kind) 'command) (plist-get entry :part))
             collect (list :issue (plist-get entry :issue) :part (plist-get entry :part)
                           :state (pcase (plist-get entry :ended)
                                    ('nil 'done) ("failed" 'failed) ("stopped" 'stopped) (_ 'unknown))
                           :since (- (plist-get entry :time) (or (plist-get entry :seconds) 0))
                           :until (plist-get entry :time)))
    (cl-loop for agent in (agent-workspace-agents project)
             append (cl-loop for run in (gethash agent agent-workspace--flow-parts)
                             unless (plist-get run :refused)
                             collect (list :issue (plist-get run :issue) :part (plist-get run :part)
                                           :state 'running :since (plist-get run :start)))))))

(defun agent-workspace--flow-parts-put (flow steps runs closed)
  "STEPS, an issue's in FLOW (oldest first), with the parts each went through.
RUNS: the issue's (`agent-workspace-flow-part-runs').  A step whose job
lists parts gets :parts, a plist each: :part, :state, :since and :until as
RUNS has them, :round, how many times it ran in that step by then; then,
unless CLOSED, those the last step hasn't come to yet, :state to-come.  A
run is of the last step begun by then that lists its part; none: left out."
  (let ((placed (make-vector (length steps) nil)))
    (dolist (run runs)
      (when-let* ((at (cl-loop for step in steps for i from 0
                               when (and (plist-get step :since)
                                         (<= (plist-get step :since)
                                             (+ (plist-get run :since) agent-workspace--flow-parts-slack))
                                         (assoc (plist-get run :part)
                                                (plist-get (agent-workspace--flow-job flow (plist-get step :job)) :parts)))
                               maximize i)))
        (push run (aref placed at))))
    (cl-loop for (step . after) on steps for i from 0
             for listed = (plist-get (agent-workspace--flow-job flow (plist-get step :job)) :parts)
             for its = (let ((rounds nil))
                         (mapcar (lambda (run)
                                   (cl-incf (alist-get (plist-get run :part) rounds 0 nil #'equal))
                                   (list :part (plist-get run :part) :state (plist-get run :state)
                                         :round (alist-get (plist-get run :part) rounds nil nil #'equal)
                                         :since (plist-get run :since) :until (plist-get run :until)))
                                 (reverse (aref placed i))))
             ;; Since when it's at it not known: nor what ran there.
             for parts = (and (plist-get step :since)
                              (append its
                                      (and (not after) (not closed)
                                           (cl-loop for (part . _) in listed
                                                    unless (seq-find (lambda (run) (equal (plist-get run :part) part))
                                                                     its)
                                                    collect (list :part part :state 'to-come)))))
             ;; STEPS may have some already, put with fewer RUNS.
             collect (if (or parts (plist-member step :parts))
                         (plist-put (copy-sequence step) :parts parts)
                       step))))

(defun agent-workspace--flow-part-words (step)
  "The part STEP (an issue's last, with its :parts) is in, in words, or nil.
\"suite\" while it runs, then \"suite done\", \"suite failed\", \"suite
stopped\", or \"suite over\" (how not known) until the next one starts; nil
before its first."
  (when-let* ((runs (seq-remove (lambda (part) (eq (plist-get part :state) 'to-come)) (plist-get step :parts)))
              (part (or (seq-find (lambda (part) (eq (plist-get part :state) 'running)) (reverse runs))
                        (car (last runs)))))
    (concat (plist-get part :part)
            (pcase (plist-get part :state)
              ('running "") ('unknown " over") (state (format " %s" state))))))

(provide 'agent-workspace-flow-parts)

;;; agent-workspace-flow-parts.el ends here
