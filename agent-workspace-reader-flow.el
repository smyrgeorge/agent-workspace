;;; agent-workspace-reader-flow.el --- An issue's own flow, in the issue reader  -*- lexical-binding: t; -*-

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

;; The issue reader's Flow section: the steps of an issue in one of its
;; project's flows (flows.el), a checklist beside their graph, as Agent
;; workflow draws a run's jobs (`agent-workflow-jobs-components').
;;
;; Each step done says who did it, when, how long it took and what it cost;
;; one that sent the work back, why: the note written as it did.  Each round
;; is a line and a node of its own (build, build r2).  The step it's at says
;; since when, not for how long: nothing draws it again as time passes.  One
;; that waits for the user is ◆, in the warning colour.  Those that may
;; follow are dimmed.
;;
;; A step whose flow lists its parts has them under it, on the checklist, as
;; its agent's commands said (flow-parts.el): first the step's own name, until
;; the first of them, then each time one ran, for how long and whether it
;; failed, then those to come.
;;
;; Worked out once all of bd's answers are in: labels just changed with the
;; history from before them would put the issue off its path for a moment.
;; An issue in no flow has no such section: the line of its roles stays.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--flow-of "agent-workspace-flows")
(declare-function agent-workspace-flow-part-runs "agent-workspace-flow-parts")
(declare-function agent-workspace--flow-part-words "agent-workspace-flow-parts")
(declare-function agent-workspace--flow-ways "agent-workspace-flows")
(declare-function agent-workspace--graphic-p "agent-workspace-look")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--log-reading-p "agent-workspace-log")
(declare-function agent-workspace--pulse-context "agent-workspace-pulse")
(declare-function agent-workspace--pulse-money "agent-workspace-pulse")
(declare-function agent-workspace--pulse-tokens "agent-workspace-pulse")
(declare-function agent-workspace--reader-draw "agent-workspace-reader")
(declare-function agent-workspace--reader-indent "agent-workspace-reader")
(declare-function agent-workspace-issue-flow "agent-workspace-flows")
(declare-function agent-workspace-log-entries "agent-workspace-log")
(defvar agent-workspace--reader-data)
(defvar agent-workspace--reader-id)

(declare-function agent-ui-context "agent-ui-core")
(declare-function agent-ui-even-glyphs "agent-ui-core")
(declare-function agent-ui-render "agent-ui-core")
(declare-function agent-ui-wrap "agent-ui-core")

;; Agent workflow's, when it's installed.
(declare-function agent-workflow-jobs-components "ext:agent-workflow-jobs")

(defconst agent-workspace--reader-flow-column 30
  "The columns the checklist and the graph need each to be side by side.
Narrower (below the issue list), the graph is under the checklist.")

;; ====== WHERE THE ISSUE IS ======

(defun agent-workspace--reader-flow-named (project issue)
  "The flow the labels of ISSUE (bd show's alist) put it in: (FLOW . PROBLEM).
As `agent-workspace--flow-of' has it for PROJECT.  nil without Agent
workflow's drawing of jobs too (one from before it had it)."
  (when-let* (((consp issue))
              (named (agent-workspace--flow-of project (alist-get 'labels issue)))
              ((require 'agent-workflow-jobs nil t))
              ((fboundp 'agent-workflow-jobs-components)))
    named))

(defun agent-workspace--reader-flow-read (project data)
  "Where the issue of DATA (the reader's) is in its flow, or nil: in none.
As `agent-workspace-issue-flow' has it, from what bd answered and
PROJECT's crew's log."
  (let ((issue (plist-get data :issue))
        (events (plist-get data :events)))
    (when (agent-workspace--reader-flow-named project issue)
      (agent-workspace-issue-flow project (agent-workspace--issue issue)
                                  :events (and (consp events) events)
                                  :log (agent-workspace-log-entries project)
                                  :runs (agent-workspace-flow-part-runs project)))))

(defun agent-workspace--reader-flow-again (buffer project id)
  "Issue ID's flow in BUFFER, PROJECT's reader, worked out and drawn again.
Once PROJECT's log is read, what its steps cost in it; nothing if BUFFER
shows another issue by then."
  (when (and (buffer-live-p buffer)
             (equal (buffer-local-value 'agent-workspace--reader-id buffer) id))
    (if (agent-workspace--log-reading-p project)
        (run-at-time 0.3 nil #'agent-workspace--reader-flow-again buffer project id)
      (with-current-buffer buffer
        (setq agent-workspace--reader-data
              (plist-put (copy-sequence agent-workspace--reader-data) :flow
                         (agent-workspace--reader-flow-read project agent-workspace--reader-data))))
      (agent-workspace--reader-draw buffer))))

(defun agent-workspace--reader-flow-fetched (buffer project id data)
  "DATA, all of issue ID's as bd answered, with where it is in its flow.
BUFFER, PROJECT's reader, draws it again once PROJECT's log is read, if it
still is."
  (let ((at (agent-workspace--reader-flow-read project data)))
    (when (and at (agent-workspace--log-reading-p project))
      (run-at-time 0.3 nil #'agent-workspace--reader-flow-again buffer project id))
    (plist-put (copy-sequence data) :flow at)))

;; ====== ITS STEPS AS JOBS ======

(defun agent-workspace--reader-flow-time (time)
  "TIME (a `float-time') as a step says it: \"09:05\", \"18 Dec 09:05\"."
  (string-trim-left
   (format-time-string (if (equal (format-time-string "%F" time) (format-time-string "%F")) "%H:%M" "%e %b %H:%M")
                       time)))

(defun agent-workspace--reader-flow-cost (step)
  "What STEP cost, in words (\"$0.42\", \"12k tokens\"), or nil: not known."
  (let ((cost (plist-get step :cost))
        (tokens (plist-get step :tokens)))
    (cond ((and cost (> cost 0)) (agent-workspace--pulse-money cost (plist-get step :currency)))
          ((and tokens (> tokens 0)) (concat (agent-workspace--pulse-tokens tokens) " tokens")))))

(defun agent-workspace--reader-flow-reason (step)
  "Why STEP sent the work back, in words, or nil.
Its note's first paragraph, without the \"NAME, DATE:\" it starts with; no
note: the outcome's name (\"changes\"), if only one leads there."
  (let ((reason (string-trim (replace-regexp-in-string
                              "\\`[[:alnum:]][^,:\n]\\{0,30\\}?,? [0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\(?: [0-9:]\\{4,8\\}\\)?:"
                              "" (or (plist-get step :reason) ""))))
        (outcomes (plist-get step :outcomes)))
    (cond ((not (string-empty-p reason)) (car (split-string reason "\n[ \t]*\n")))
          ((and outcomes (not (cdr outcomes))) (car outcomes)))))

(defun agent-workspace--reader-flow-name (step)
  "STEP's name: its job, or its role where its flow has no step of it."
  (or (plist-get step :job) (plist-get step :role) "?"))

(defun agent-workspace--reader-flow-whose (step)
  "Whose STEP is, no agent having it: \"you\", \"workflow scan\", \"reviewer\"."
  (cond ((equal (plist-get step :role) "user") "you")
        ((plist-get step :workflow) (concat "workflow " (plist-get step :workflow)))
        (t (plist-get step :role))))

(defun agent-workspace--reader-flow-parts (step)
  "STEP's parts as its own steps to draw, plists like a job's, or nil.
First STEP's own name, from when it was taken to its first part, or since
then; then each time a part ran, \"suite\", then \"suite r2\"; then those to
come, pending."
  (when-let* ((parts (plist-get step :parts))
              (from (or (plist-get step :started) (plist-get step :since))))
    (let ((first (seq-find (lambda (part) (plist-get part :since)) parts))
          (since (lambda (time) (concat "since " (agent-workspace--reader-flow-time time)))))
      (append
       (cond (first (list (list :name (agent-workspace--reader-flow-name step) :status 'done
                                :started from :ended (max from (plist-get first :since)))))
             ((eq (plist-get step :state) 'working)
              (list (list :name (agent-workspace--reader-flow-name step) :status 'running :detail (funcall since from)))))
       (mapcar (lambda (part)
                 (let ((round (plist-get part :round))
                       (state (plist-get part :state)))
                   (append
                    (list :name (if (> (or round 1) 1) (format "%s r%d" (plist-get part :part) round) (plist-get part :part))
                          :status (pcase state
                                    ((or 'done 'failed 'running) state) ('to-come 'pending) (_ 'cancelled)))
                    (pcase state
                      ('to-come nil)
                      ('running (list :detail (funcall since (plist-get part :since))))
                      ((or 'done 'failed)
                       (list :started (plist-get part :since) :ended (plist-get part :until)
                             :detail (concat (if (eq state 'failed) "failed · " "")
                                             (agent-workspace--reader-flow-time (plist-get part :since)))))
                      (_ (list :detail (concat (if (eq state 'stopped) "stopped" "over, how isn't known") " · "
                                               (agent-workspace--reader-flow-time (plist-get part :since)))))))))
               parts)))))

(defun agent-workspace--reader-flow-job (step before after)
  "STEP, one the issue went through or is at, as a job to draw.
A plist, `agent-workflow-jobs-components's.  BEFORE and AFTER, the steps
around it, or nil."
  (let* ((state (or (plist-get step :state) 'done))
         (yours (equal (plist-get step :role) "user"))
         (agent (plist-get step :agent))
         (from (or (plist-get step :started) (plist-get step :since)))
         (over (memq state '(done back closed)))
         (clock (and from (agent-workspace--reader-flow-time from)))
         (since (if clock (concat " since " clock) "")))
    (append
     (list :name (agent-workspace--reader-flow-name step)
           :status (pcase state ('back 'back) ('working 'running) ('user 'waiting) ((or 'waiting 'returned) 'queued) (_ 'done))
           :who (cond ((eq state 'user) nil)
                      ((and agent (not yours)) agent)
                      (t (agent-workspace--reader-flow-whose step)))
           :detail (string-join
                    (delq nil
                          (list (pcase state
                                  ('user (concat "waits for you" since))
                                  ('working (and clock (string-trim-left since)))
                                  ('waiting (concat "not taken yet" since))
                                  ('returned (concat "sent back, not taken yet" since))
                                  (_ clock))
                                (and yours agent (concat "asked by " agent))
                                (and over (agent-workspace--reader-flow-cost step))
                                (and (not over) (plist-get step :guess) "a guess")
                                (and (plist-get step :off) (concat "off its path: " (plist-get step :off)))))
                    " · "))
     (and before (list :needs (list (agent-workspace--reader-flow-name before))))
     (when-let* ((parts (agent-workspace--reader-flow-parts step))) (list :steps parts))
     (and over from (plist-get step :until) (list :started from :ended (plist-get step :until)))
     (and (eq state 'back) after
          (list :to (agent-workspace--reader-flow-name after)
                :reason (agent-workspace--reader-flow-reason step))))))

(defun agent-workspace--reader-flow-jobs (at flow)
  "The steps of AT (`agent-workspace-issue-flow's) in FLOW, as jobs to draw.
Those it went through, each after the one before it, then those to come,
each after those whose outcomes lead to it."
  (let* ((steps (plist-get at :steps))
         (to-come (plist-get at :to-come))
         (ahead (cons (plist-get at :job) (mapcar (lambda (step) (plist-get step :job)) to-come))))
    (append
     (cl-loop for (step after) on steps
              for before = nil then last
              for last = step
              collect (agent-workspace--reader-flow-job step before after))
     (mapcar (lambda (step)
               (list :name (agent-workspace--reader-flow-name step)
                     :who (agent-workspace--reader-flow-whose step)
                     :needs (seq-filter
                             (lambda (job)
                               (and job
                                    (seq-some (pcase-lambda (`(,_ ,does . ,targets))
                                                (and (eq does 'on) (member (plist-get step :job) targets)))
                                              (agent-workspace--flow-ways flow job))))
                             ahead)))
             to-come))))

;; ====== DRAWING ======

(defun agent-workspace--reader-flow-summary (at)
  "Where AT's issue is, on a line.
\"● review r2 · ada\", \"● build · ken · suite\", \"◆ approve · waits for you\"."
  (let* ((step (car (last (plist-get at :steps))))
         (round (plist-get at :round))
         (sep (propertize " · " 'face 'shadow)))
    (cond
     ((eq (plist-get at :state) 'closed) (concat (propertize "✓" 'face 'success) " closed"))
     ((not (or (plist-get at :job) (plist-get at :role))) (propertize (or (plist-get at :off) "") 'face 'warning))
     (t
      (concat (pcase (plist-get at :state)
                ('user (propertize "◆ " 'face 'warning)) (_ "● "))
              (agent-workspace--reader-flow-name at)
              (if (and round (> round 1)) (format " r%d" round) "")
              sep
              (pcase (plist-get at :state)
                ('user (propertize "waits for you" 'face 'warning))
                ('working (concat (or (plist-get step :agent) "working")
                                  (if-let* ((part (agent-workspace--flow-part-words step))) (concat sep part) "")))
                ('returned (propertize "sent back, not taken yet" 'face 'warning))
                (_ "not taken yet")))))))

(defun agent-workspace--reader-flow-context (window width)
  "The context Agent UI draws the steps in, WIDTH wide, for WINDOW (or nil)."
  (if window
      (plist-put (agent-workspace--pulse-context window) :width width)
    (agent-ui-context :width width :graphic (agent-workspace--graphic-p))))

(defun agent-workspace--reader-flow-body (at flow width window)
  "AT, where an issue is in FLOW, drawn WIDTH columns wide for WINDOW.
The checklist of its steps beside their graph, or above it where that's too
narrow; before them, why it's at none of them."
  (let* ((jobs (agent-workspace--reader-flow-jobs at flow))
         (off (plist-get at :off))
         (inner (- width 3))
         (lines nil))
    (when (and off (not (equal off (plist-get (car (last (plist-get at :steps))) :off))))
      (push (propertize (agent-ui-wrap (concat "Off its path: " off) inner) 'face 'warning) lines))
    (when jobs
      (push (agent-ui-even-glyphs
             (agent-ui-render (list :type "panel" :id "flow" :layout "row" :border :false
                                    :min-width agent-workspace--reader-flow-column
                                    :children (agent-workflow-jobs-components jobs))
                              (agent-workspace--reader-flow-context window inner)))
            lines))
    (agent-workspace--reader-indent (string-join (nreverse lines) "\n"))))

(defun agent-workspace--reader-flow-section (project data width window folded)
  "The Flow section of DATA's issue, of PROJECT: (TITLE SUMMARY BODY), or nil.
WIDTH wide, for WINDOW; FOLDED, its body not drawn.  nil in no flow: its
labels name none, or one there isn't."
  (when-let* ((flow (car (agent-workspace--reader-flow-named project (plist-get data :issue)))))
    (let* ((at (plist-get data :flow))
           (at (and (equal (plist-get at :flow) (plist-get flow :name)) at)))
      (list (concat "Flow · " (plist-get flow :name)
                    (if (eq (plist-get data :events) 'error) " (bd's history didn't answer)" ""))
            (and at (agent-workspace--reader-flow-summary at))
            (cond (folded "")
                  (at (agent-workspace--reader-flow-body at flow width window))
                  (t (propertize "   Fetching its steps…" 'face 'shadow)))))))

(provide 'agent-workspace-reader-flow)

;;; agent-workspace-reader-flow.el ends here
