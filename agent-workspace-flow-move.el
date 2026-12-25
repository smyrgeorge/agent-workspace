;;; agent-workspace-flow-move.el --- An issue moved on from a step of yours  -*- lexical-binding: t; -*-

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

;; x on an issue in the flow's pane, the issue list or the reader: an
;; outcome of its step followed, when that step is yours and no agent holds
;; it.  A fix an investigation filed waits at open, say: x, a yes, and it's
;; the builders'.
;;
;; One outcome: it says where the issue goes, and asks.  Several: which, each
;; with where it leads.  Then bd's update as you: the labels, the status and
;; the assignee the flow says, worked out by what the agents' commands are
;; made from (`agent-workspace--flow-target'), so the two agree.  Sent back,
;; it's the agent's that did that step, with a note if you write one; your
;; own step again, the note says so, as an agent's does
;; (`agent-workspace--flow-again-words'); at an end, it's closed, with a
;; reason.
;;
;; Its labels and history are asked of bd as you press it: the list's may be
;; from before.  The change is made only if the issue's status and assignee
;; are still those (bd's --if-status, --if-assignee): one an agent took
;; while you were asked stays that agent's.
;;
;; An agent that holds it at a step of yours asks you: answer that agent,
;; which then moves it on itself.  An outcome that leads to another flow
;; needs an issue filed or found: said, nothing changed.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-flow-prompt)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--bd-now "agent-workspace-issues")
(declare-function agent-workspace--bd-why "agent-workspace-issues")
(declare-function agent-workspace--flow-again-words "agent-workspace-flows")
(declare-function agent-workspace--flow-job "agent-workspace-flows")
(declare-function agent-workspace--flow-ways "agent-workspace-flows")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--issue-agent "agent-workspace-issues")
(declare-function agent-workspace--issue-role "agent-workspace-issues")
(declare-function agent-workspace--issues-refresh-soon "agent-workspace-issues")
(declare-function agent-workspace--reader-fetch-now "agent-workspace-reader")
(declare-function agent-workspace--reader-here "agent-workspace-reader")
(declare-function agent-workspace--reader-prefix "agent-workspace-reader")
(declare-function agent-workspace--reader-shown "agent-workspace-reader")
(declare-function agent-workspace--role-labels "agent-workspace-handover")
(declare-function agent-workspace--short-id "agent-workspace-issues")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-issue-flow "agent-workspace-flows")
(declare-function agent-workspace--flow-done "agent-workspace-flows")
(defvar agent-workspace--flow-pane-of)
(defvar agent-workspace--issues-project)
(defvar agent-workspace--reader-id)

;; ====== THE ISSUE, AND WHETHER IT'S YOURS TO MOVE ======

(defun agent-workspace--flow-move-here ()
  "The issue x acts on here: (PROJECT . ID), or a user error.
The one read, the one at point in the flow's pane or in the issue list."
  (cond
   ((derived-mode-p 'agent-workspace-reader-mode) (agent-workspace--reader-here))
   ((derived-mode-p 'agent-workspace-flow-mode)
    (pcase (get-text-property (point) 'agent-workspace-flow-spot)
      (`(,(or 'issue 'chain) ,id) (cons agent-workspace--flow-pane-of id))
      (_ (user-error "No issue here"))))
   ((derived-mode-p 'agent-workspace-issues-mode)
    (cons agent-workspace--issues-project
          (plist-get (or (get-text-property (point) 'agent-workspace-issue)
                         (get-text-property (point) 'agent-workspace-epic)
                         (user-error "No issue here"))
                     :id)))
   (t (user-error "No issue here"))))

(defun agent-workspace--flow-move-refused (project issue at id)
  "Why ISSUE of PROJECT, AT its step, isn't yours to move on, or nil.
AT: `agent-workspace-issue-flow's.  ID: the issue's, as it's shown."
  (let ((job (plist-get at :job))
        (role (plist-get at :role))
        (agent (agent-workspace--issue-agent project issue)))
    (cond
     ((plist-get at :problem) (format "%s's flow can't be followed: %s" id (plist-get at :problem)))
     ((not (plist-get at :flow)) (format "%s is in no flow" id))
     ((eq (plist-get at :state) 'closed) (format "%s is closed" id))
     ((not job) (format "%s is at none of its flow's steps: %s" id (plist-get at :off)))
     ((not (equal role "user"))
      (format "%s is at %s, %s: only an issue at a step of yours is moved on" id job
              (if role (format "a step of the %ss" role) "a workflow's step")))
     (agent
      (let ((name (agent-workspace-agent-name agent)))
        (format "%s has %s, and asks you at %s: answer %s, who then moves it on" name id job name))))))

;; ====== WHERE ITS OUTCOMES LEAD ======

(defun agent-workspace--flow-move-choices (project flow job steps)
  "Where an issue of PROJECT, at JOB of FLOW, may go: plists.
STEPS: its steps so far, for who did one (`agent-workspace-issue-flow').
One for each step its outcomes lead to: :outcome, :does
\(`agent-workspace--flow-ways'), :to, the step, and :target, what moves it
there (`agent-workspace--flow-target'); of a flow's, :to its (FLOW JOB)s."
  (seq-mapcat
   (pcase-lambda (`(,outcome ,does . ,targets))
     (if (memq does '(on back))
         (mapcar (lambda (to)
                   (list :outcome outcome :does does :to to
                         :target (agent-workspace--flow-target project flow job to (eq does 'back) steps)))
                 targets)
       (list (list :outcome outcome :does does :to targets))))
   (agent-workspace--flow-ways flow job)))

(defun agent-workspace--flow-move-whose (flow choice)
  "Whose the step of FLOW is that CHOICE leads to, in words.
\"for the builders\", \"for ken, who did it\", \"a step of yours\"."
  (pcase-let (((map :role :doer) (plist-get choice :target)))
    (cond ((not role)
           (format "the workflow %s, which no agent takes"
                   (plist-get (agent-workspace--flow-job flow (plist-get choice :to)) :workflow)))
          ((equal role "user") "a step of yours")
          ((stringp doer) (format "for %s, who did it" doer))
          (t (format "for the %ss" role)))))

(defun agent-workspace--flow-move-others (choice)
  "The steps of other flows CHOICE leads to: \"check of the flow ticket\"."
  (mapconcat (pcase-lambda (`(,name ,job)) (format "%s of the flow %s" job name)) (plist-get choice :to) ", and "))

(defun agent-workspace--flow-move-label (flow choice)
  "CHOICE, of FLOW, as one of several: \"changes: back to build, for ken...\"."
  (concat (plist-get choice :outcome) ": "
          (pcase (plist-get choice :does)
            ('end "close it")
            ('flow (concat "another issue, at " (agent-workspace--flow-move-others choice)))
            (does (format "%s to %s, %s" (if (eq does 'back) "back" "on") (plist-get choice :to)
                          (agent-workspace--flow-move-whose flow choice))))))

(defun agent-workspace--flow-move-no-other (id job choice)
  "A user error: CHOICE, of issue ID's step JOB, leads to another flow."
  (user-error "%s goes on from %s as another issue, at %s: file it or find it, link the two, \
then close %s. Nothing changed"
              id job (agent-workspace--flow-move-others choice) id))

(defun agent-workspace--flow-move-pick (flow job choices id)
  "The one of CHOICES of FLOW's step JOB you follow for issue ID, or nil.
One: asked to confirm, where it goes said.  Several: which."
  (if (cdr choices)
      (let* ((labels (mapcar (lambda (choice) (cons (agent-workspace--flow-move-label flow choice) choice)) choices))
             (picked (completing-read
                      (format "%s, at %s: " id job)
                      (lambda (string predicate action)
                        ;; In the flow's order.
                        (if (eq action 'metadata)
                            '(metadata (display-sort-function . identity) (cycle-sort-function . identity))
                          (complete-with-action action labels string predicate)))
                      nil t)))
        (cdr (assoc picked labels)))
    (let ((choice (car choices)))
      (when (eq (plist-get choice :does) 'flow)
        (agent-workspace--flow-move-no-other id job choice))
      (and (y-or-n-p (pcase (plist-get choice :does)
                       ('end (format "%s ends at %s: close it? " id job))
                       (does (format "%s to %s, %s? "
                                     (if (eq does 'back) (format "Send %s back" id) (format "Move %s on" id))
                                     (plist-get choice :to) (agent-workspace--flow-move-whose flow choice)))))
           choice))))

;; ====== MOVED ======

(defun agent-workspace--flow-move-labels (project issue choice id)
  "The labels of CHOICE's role that ISSUE of PROJECT gets, a list.
Those of that role it has already; else those it had at that step; else the
role's one, or the one you pick when it has several.  ID: as it's shown."
  (pcase-let* (((map :role :labels :had) (plist-get choice :target))
               (its (agent-workspace--role-labels project role)))
    (or (seq-intersection its (plist-get issue :labels))
        had
        (if (cdr its)
            (list (completing-read (format "Which of the %ss' labels for %s: " role id) its nil t nil nil (car its)))
          labels))))

(defun agent-workspace--flow-move-args (project issue choice id)
  "Bd update's arguments that move ISSUE of PROJECT as CHOICE says.
Open, and nobody's, or the agent's that did the step it's sent back to;
blocked at a step of yours.  Only if it's still as ISSUE has it.  ID: as
it's shown."
  (pcase-let* (((map :role :left :step :doer) (plist-get choice :target))
               (labels (plist-get issue :labels))
               (yours (equal role "user")))
    (append (list "update" (plist-get issue :id)
                  (format "--if-status=%s" (plist-get issue :status))
                  (format "--if-assignee=%s" (or (plist-get issue :assignee) "")))
            (agent-workspace--flow-relabel-args
             ;; Another's now: the labels of the role that had it go too.
             (seq-intersection (append (unless yours
                                         (agent-workspace--role-labels
                                          project (agent-workspace--issue-role project labels)))
                                       left)
                               labels)
             (append (and role (not yours) (agent-workspace--flow-move-labels project issue choice id)) step))
            (list (concat "--status=" (if yours "blocked" "open"))
                  (concat "--assignee=" (if (stringp doer) doer ""))))))

(defun agent-workspace--flow-move-note (job choice note)
  "The note CHOICE, followed from JOB, adds to the issue, or nil for none.
NOTE: what you wrote, maybe nothing.  JOB again: that, which its history
counts the round by, then NOTE."
  (let ((note (string-trim note))
        (again (and (equal (plist-get choice :to) job) (agent-workspace--flow-again-words job))))
    (cond ((string-empty-p note) again)
          (again (concat again ": " note))
          (t note))))

(defun agent-workspace--flow-move-run (project args id)
  "Bd run in PROJECT with ARGS, as you, or a user error: ID isn't moved."
  (pcase (agent-workspace--bd-now project nil args)
    (`(0 . ,_) t)
    (`(timeout . ,_) (user-error "%s: bd didn't answer in time; gr shows whether it moved" id))
    (`(13 . ,_) (user-error "%s not moved: it changed while you were asked" id))
    (`(,_ . ,output) (user-error "%s not moved: %s" id (agent-workspace--bd-why output)))
    (_ (user-error "%s not moved: no bd, or no Beads in this project" id))))

(defun agent-workspace--flow-move-blockers (issue)
  "The ids of the issues not closed that ISSUE (bd show's alist) waits on."
  (cl-loop for dep in (alist-get 'dependencies issue)
           when (and (equal (alist-get 'dependency_type dep) "blocks")
                     (not (equal (alist-get 'status dep) "closed")))
           collect (alist-get 'id dep)))

(defun agent-workspace--flow-move-again (project id)
  "PROJECT's issues fetched again, and issue ID in the reader if it's read."
  (agent-workspace--issues-refresh-soon project nil 0)
  (when-let* ((buffer (agent-workspace--reader-shown project))
              ((equal (buffer-local-value 'agent-workspace--reader-id buffer) id)))
    (agent-workspace--reader-fetch-now buffer)))

(defun agent-workspace--flow-move-asked (project &rest args)
  "Bd's JSON for ARGS, asked in PROJECT as you, or a user error."
  (pcase (apply #'agent-workspace--flow-bd project nil args)
    ('error (user-error "Bd didn't answer: bd %s, in the project, says why" (string-join args " ")))
    ('nil (user-error "No bd, or no Beads in this project"))
    (json json)))

(defun agent-workspace-flow-follow ()
  "Move the issue here on from a step of yours, as its flow says (x).
In the flow's pane, the issue list and the reader.  Its step has one
outcome: you confirm it; several: you pick one.  Then its labels, its
status and its assignee are changed in bd, as you: a fix waiting at open is
the builders' now.  Sent back, it's the agent's that did that step; at an
end, it's closed, with a reason you're asked.  A user error, nothing
changed: it's at no step of yours, in no flow, an agent has it (answer that
agent), or the outcome leads to another flow."
  (interactive)
  (pcase-let* ((`(,project . ,full) (agent-workspace--flow-move-here))
               (id (substring-no-properties
                    (agent-workspace--short-id full (agent-workspace--reader-prefix project full))))
               (shown (car (agent-workspace--flow-move-asked project "show" full "--json")))
               (issue (agent-workspace--issue shown))
               (at (agent-workspace-issue-flow project issue)))
    (when-let* ((why (agent-workspace--flow-move-refused project issue at id)))
      (user-error "%s" why))
    (let* ((job (plist-get at :job))
           (flow (cdr (assoc (plist-get at :flow) (agent-workspace-flows project)))))
      ;; Who did the step it would go back to, its history says.
      (when (seq-some (lambda (way) (eq (nth 1 way) 'back)) (agent-workspace--flow-ways flow job))
        (setq at (agent-workspace-issue-flow
                  project issue :events (agent-workspace--flow-move-asked project "history" full "--events" "--json"))))
      (if-let* ((choice (agent-workspace--flow-move-pick
                         flow job (agent-workspace--flow-move-choices project flow job (agent-workspace--flow-done at)) id)))
          (progn
            (pcase (plist-get choice :does)
              ('flow (agent-workspace--flow-move-no-other id job choice))
              ('end
               (let* ((outcome (plist-get choice :outcome))
                      (reason (read-string (format "Reason for closing %s (default %s): " id outcome) nil nil outcome)))
                 (agent-workspace--flow-move-run project (list "close" full (concat "--reason=" reason)) id)
                 (message "%s closed" id)))
              (does
               (let* ((args (agent-workspace--flow-move-args project issue choice id))
                      (note (agent-workspace--flow-move-note
                             job choice
                             (cond ((equal (plist-get choice :to) job)
                                    (read-string (format "Why %s is at %s again (may be empty): " id job)))
                                   ((eq does 'back) (read-string (format "What %s needs (empty: no note): " id)))
                                   (t ""))))
                      (blockers (agent-workspace--flow-move-blockers shown)))
                 (agent-workspace--flow-move-run
                  project (append args (when note (list (concat "--append-notes=" note)))) id)
                 (message "%s is at %s now, %s%s" id (plist-get choice :to)
                          (agent-workspace--flow-move-whose flow choice)
                          (if blockers (format "; still blocked by %s" (string-join blockers ", ")) "")))))
            (agent-workspace--flow-move-again project full))
        (message "%s stays at %s" id job)))))

(provide 'agent-workspace-flow-move)

;;; agent-workspace-flow-move.el ends here
