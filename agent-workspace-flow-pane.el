;;; agent-workspace-flow-pane.el --- The project's flow on the stage  -*- lexical-binding: t; -*-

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

;; The project's flows (flows.el) on its stage, and its open issues on
;; their steps: a bar after the pulse's that opens into its pane.  Only in
;; a project with flows, or with scaling on (scaling.el): what that waits for,
;; its settings and what it did are in its pane too (flow-pane-scaling.el),
;; alone in one without flows.
;;
;; Folded, how the work moves: the issues moving (an agent on them), those
;; waiting for you, those sent back, those queued, those blocked; on its
;; right the one that has waited for you longest.  Each issue is counted
;; once.  Then its flows' errors and warnings, how many; the coordinator's
;; questions to you, how many, if there are; with scaling on, the crew's
;; agents of max_agents.
;;
;; Its pane: what the coordinator asks you, if it does, answered there; what
;; waits for you, across the flows, the longest first; the flows as one
;; graph (Agent UI's), each with its steps, the issues at each under it, and
;; the arrows its outcomes make, those that end it to its end box, those to
;; another flow dashed, a legend saying what both mean under the graph;
;; folded, a flow is a box with its issues' count; what the coordinator does
;; and waits for (flow-pane-coordinator.el);
;; what scaling waits for; what the checks of the flows find, if anything
;; (errors, warnings, information); every issue in a flow, a row each; the
;; open issues in no flow, listed under a line; what the coordinator did,
;; scaling's settings, then what it did, likewise.  All of it shows until you
;; fold it.
;;
;; RET reads an issue at its Flow section, opens a finding's file at its line
;; or the agent of a row of scaling's or the coordinator's, answers a question
;; of the coordinator's or goes to it in the Activity panel, or folds or
;; unfolds a flow or a line's list, kept so while Emacs runs.
;; An issue another's outcome led to says which (its From), o or RET there
;; its whole chain (flow-chain.el); that other one, closed since, is asked of
;; bd, all of them at once, while the pane is open.
;; In a graphical frame the graph is a chart to move and zoom (Agent UI's
;; viewport), first in the pane but for those questions, as wide as it and
;; about half as high, fitted.  It only shows: nothing on it moves an issue.
;; As text, what waits for you is before it.
;; The graph is drawn still: Agent UI's own buttons fold a graph on a canvas
;; only, so the pane has its own, a row of them under the picture; as text,
;; the graph's lines are.
;;
;; Where an issue is comes from its labels at once, and how it came there
;; (since when, sent back) from bd's history of it: read in the background
;; while the app is shown, again only once it changed.  While it's read
;; again, the issue stays where it was: new labels with an old history
;; would put it off its flow's path for a moment.  Drawn again, only the
;; parts that changed are.  The issue list's own that wait for you
;; (issues.el) have their time from here too, in a project without flows as
;; well: the histories of those labelled human are read with the others.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-app-look)
(require 'agent-workspace-app-stage)
(require 'agent-workspace-issues)
(require 'agent-workspace-issues-reader)
(require 'agent-workspace-flows)
(require 'agent-workspace-flow-parts)
(require 'agent-workspace-flow-chain)
(require 'agent-workspace-flow-pane-coordinator)
(require 'agent-workspace-flow-pane-scaling)
(require 'agent-workspace-stalls)
(require 'agent-workspace-pulse)
(require 'agent-workspace-scaling)
(require 'agent-workspace-scaling-act)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(defvar agent-workspace--roles-checked)
(defvar agent-workspace--room-entries)
(defvar agent-workspace--room-filter)
(declare-function agent-workspace--activity-pane-open "agent-workspace-room-pane")
(declare-function agent-workspace--favourites "agent-workspace-favourites")
(declare-function agent-workspace--room-feed "agent-workspace-room")
(declare-function agent-workspace--room-shown-p "agent-workspace-room")
(declare-function agent-workspace-question "agent-workspace-coordinator-questions")
(declare-function agent-workspace-question-answer "agent-workspace-coordinator-questions")
(declare-function agent-workspace-questions "agent-workspace-coordinator-questions")
(declare-function agent-workspace-room-filter "agent-workspace-room")
(declare-function agent-workspace-steps-going "agent-workspace-coordinator-steps")

(declare-function agent-ui-button-row "agent-ui-core")
(declare-function agent-ui-even-glyphs "agent-ui-core")
(declare-function agent-ui-render "agent-ui-core")

;; ====== VARIABLES ======

(defconst agent-workspace--flow-pane-help
  "The project's flow: RET, TAB or a click opens it"
  "What the flow's line says on hover, where its parts say nothing else.")

(defconst agent-workspace--flow-pane-at-once 3
  "The bd history commands the flow runs at once.")

(defconst agent-workspace--flow-pane-step-issues 8
  "The issues the graph shows on a step, at most; the table has them all.")

(defvar agent-workspace-flow-mode-map (make-sparse-keymap)
  "Keys in the flow's pane (set in agent-workspace-app-keys.el).")

(defvar agent-workspace-flow-spot-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'agent-workspace-flow-click)
    (define-key map [mouse-2] #'agent-workspace-flow-click)
    map)
  "Keys on an issue or a box in the flow's pane: a click does what RET does.")

(defvar agent-workspace--flow-pane-folded (make-hash-table :test #'equal)
  "What's folded in each project's flow: its root to a list.
The names of its flows shown as a box, `outside', the issues in no flow a
line, `coordinator', what the coordinator did a line, `scaling-settings',
scaling's settings a line, and `scaling', what scaling did a line.  What
isn't in it shows whole: everything at first, and a flow added since.
Kept while Emacs runs, its app closed or not.")

;; In the flow's pane's buffer: its data, its bar's too.
(defvar-local agent-workspace--flow-pane-history nil
  "In the flow's pane: the issues' histories read, a table:
an issue's id to (STAMP . EVENTS), STAMP the issue as it was then
\(`agent-workspace--flow-pane-stamp': read again once it's another),
EVENTS bd's JSON.")
(defvar-local agent-workspace--flow-pane-places nil
  "In the flow's pane: where each issue is, as last worked out, a table:
its id to (KEY . AT), KEY what AT (`agent-workspace-issue-flow') is from.")
(defvar-local agent-workspace--flow-pane-sources nil
  "In the flow's pane: the issues others may have come from, a table.
Of those the issue list doesn't have (closed before today), an id to its
issue plist, or to `reading' while bd is asked, or `gone'.")
(defvar-local agent-workspace--flow-pane-queue nil
  "In the flow's pane: the histories to read, ((ID . STAMP)...).")
(defvar-local agent-workspace--flow-pane-reading nil
  "In the flow's pane: the ids of those being read.")
(defvar-local agent-workspace--flow-pane-kept nil
  "In the flow's pane: its figures as last worked out, its bar's too.
See the function `agent-workspace--flow-pane-figures'.")
(defvar-local agent-workspace--flow-pane-did 'unread
  "In the flow's pane: the last things scaling did, as read from the log.
`unread', to read again.  See the function `agent-workspace--flow-pane-did'.")
(defvar-local agent-workspace--flow-pane-coordinator-did 'unread
  "In the flow's pane: the last things the coordinator did, as `flow-pane-did'.
See the function `agent-workspace--flow-pane-coordinator-did'.")
(defvar-local agent-workspace--flow-pane-drawn nil
  "In the flow's pane: the parts it shows, in order, (KEY LOOK CONTENT) each.
LOOK, the width and the kind of frame it's drawn for.")
(defvar-local agent-workspace--flow-pane-header nil
  "In the flow's pane: its header line as made, (WIDTH . TEXT).")
(defvar-local agent-workspace--flow-pane-timer nil
  "In the flow's pane: its drawing to come as a time it shows changes.")
(defvar-local agent-workspace--flow-pane-soon nil
  "In the flow's pane: its drawing to come (a timer), histories coming in.")

;; ====== ITS BUFFERS ======

(define-derived-mode agent-workspace-flow-mode special-mode "Flow"
  "A project's flows and its issues on their steps, in their pane on the stage."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil)
  (add-hook 'kill-buffer-hook #'agent-workspace--flow-pane-killed-h nil t))

(defun agent-workspace--flow-pane-killed-h ()
  "The flow's pane killed (C-x k, any `kill-buffer'): folded as TAB folds it.
The cursor, if it was in it, on its bar.  Nothing while its app closes,
or it's folded.  Its timers dropped.  In its `kill-buffer-hook'."
  (dolist (timer (list agent-workspace--flow-pane-timer agent-workspace--flow-pane-soon))
    (when (timerp timer)
      (cancel-timer timer)))
  (when-let* ((app (agent-workspace--app agent-workspace--flow-pane-of))
              ((agent-workspace--flow-pane-open-p app))
              (project (agent-workspace--app-project app)))
    (remhash app agent-workspace--flow-pane-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (agent-workspace--view-killed app (agent-workspace--flow-pane-bar-buffer project))))

(defun agent-workspace--flow-pane-find (project mode)
  "PROJECT's flow's buffer in MODE (its pane's or its bar's), if it's made."
  (let ((root (agent-workspace--root project)))
    (seq-find (lambda (buffer)
                (and (equal (buffer-local-value 'agent-workspace--flow-pane-of buffer) root)
                     (eq (buffer-local-value 'major-mode buffer) mode)))
              (agent-workspace--app-buffers project))))

(defun agent-workspace--flow-pane-buffer (project)
  "PROJECT's flow's pane (made the first time): its data too."
  (or (agent-workspace--flow-pane-find project 'agent-workspace-flow-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format "*flow · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-flow-mode)
          (setq agent-workspace--flow-pane-of root
                default-directory root
                agent-workspace--flow-pane-history (make-hash-table :test #'equal)
                agent-workspace--flow-pane-places (make-hash-table :test #'equal))
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--flow-pane-bar-buffer (project)
  "PROJECT's flow's bar (made the first time): a bar, its keys a bar's."
  (or (agent-workspace--flow-pane-find project 'agent-workspace-bar-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format " *bar · flow · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-bar-mode)
          (setq agent-workspace--flow-pane-of root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

;; ====== THE HISTORIES IT READS ======

(defun agent-workspace--flow-pane-data (project)
  "PROJECT's issues as last fetched (issues.el), or nil: none, or bd failed."
  (let ((data (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project))))
    (and (not (plist-get data :error)) data)))

(defun agent-workspace--flow-pane-open-issues (data)
  "DATA's issues that aren't closed (DATA: the issues as fetched)."
  (seq-remove (lambda (issue) (eq (plist-get issue :status) 'closed)) (plist-get data :issues)))

(defun agent-workspace--flow-pane-stamp (data issue)
  "ISSUE of DATA as it is now, to tell once it changed: (UPDATED . ISSUE).
UPDATED, when it last changed as bd writes it, to the second: a change in
the second of the one before shows in ISSUE's labels, status or assignee."
  (cons (alist-get (plist-get issue :id) (plist-get data :updated) nil nil #'equal) issue))

(defun agent-workspace--flow-pane-read (buffer)
  "The histories BUFFER's flow (its pane's) lacks read: bd, in the background.
Those of the open issues in a flow, and of those that wait for you in the
issue list (alone, with no flow's bar), not read since they last changed;
the others' forgotten.  While its app is shown.
Its role files checked once (`agent-workspace--roles-checked')."
  (let ((agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
    (with-current-buffer buffer
      (when-let* ((project agent-workspace--flow-pane-of)
                  (data (agent-workspace--flow-pane-data project)))
        (let* ((on (agent-workspace--flow-pane-on-p project))
               (yours (mapcar (lambda (issue) (plist-get issue :id)) (plist-get data :yours)))
               (issues (cl-loop for issue in (agent-workspace--flow-pane-open-issues data)
                                when (or (member (plist-get issue :id) yours)
                                         (and on (car (agent-workspace--flow-of project (plist-get issue :labels)))))
                                collect (cons (plist-get issue :id) (agent-workspace--flow-pane-stamp data issue)))))
          (dolist (table (list agent-workspace--flow-pane-history agent-workspace--flow-pane-places))
            (dolist (id (hash-table-keys table))
              (unless (assoc id issues)
                (remhash id table))))
          (setq agent-workspace--flow-pane-queue
                (seq-remove (pcase-lambda (`(,id . ,stamp))
                              (or (equal (car (gethash id agent-workspace--flow-pane-history)) stamp)
                                  ;; Being read: looked at again once it's in.
                                  (member id agent-workspace--flow-pane-reading)))
                            issues))
          (agent-workspace--flow-pane-read-sources buffer project data)
          (agent-workspace--flow-pane-read-next buffer))))))

(defun agent-workspace--flow-pane-read-yours (project)
  "The histories of PROJECT's issues that wait for you read, where they lack."
  (agent-workspace--flow-pane-read (agent-workspace--flow-pane-buffer project)))

(defun agent-workspace--flow-pane-yours-since (project issue)
  "Since when ISSUE, one of PROJECT's issue list's :yours, waits for you.
At a step of yours, since it came to it, as the flow's pane has it.  Else
since it got the label human, the last time; since it was created, if its
history doesn't say.  nil while its history isn't read.  Nothing run for it."
  (when-let* ((pane (agent-workspace--flow-pane-find project 'agent-workspace-flow-mode))
              (data (agent-workspace--flow-pane-data project))
              (id (plist-get issue :id))
              (its (seq-find (lambda (other) (equal (plist-get other :id) id)) (plist-get data :issues))))
    (with-current-buffer pane
      (let* ((read (gethash id agent-workspace--flow-pane-history))
             (stamp (agent-workspace--flow-pane-stamp data its))
             (now (equal (car read) stamp)))
        (if (stringp (plist-get issue :step))
            ;; Being read again: where it was, if that's the step it's at.
            (let ((at (if now
                          (agent-workspace--flow-pane-place project its stamp (agent-workspace-flows project))
                        (cdr (gethash id agent-workspace--flow-pane-places)))))
              (and (equal (plist-get at :job) (plist-get issue :step))
                   (plist-get (car (last (plist-get at :steps))) :since)))
          (or (plist-get (car (last (seq-filter (lambda (change) (member "human" (plist-get change :added)))
                                                (agent-workspace--flow-changes (cdr read)))))
                         :time)
              (and now (agent-workspace--reader-time (plist-get its :created)))))))))

(defun agent-workspace--flow-pane-sources ()
  "The flow's pane's table of the issues others may have come from.
Made the first time: a pane from before the package was loaded again too."
  (or agent-workspace--flow-pane-sources
      (setq agent-workspace--flow-pane-sources (make-hash-table :test #'equal))))

(defun agent-workspace--flow-pane-linked (data id)
  "The ids of the issues that may have led to DATA's issue ID, by its links.
As its chain has them (`agent-workspace--chain-sources')."
  (agent-workspace--chain-sources (cdr (assoc id (plist-get data :links)))))

(defun agent-workspace--flow-pane-read-sources (buffer project data)
  "The issues that those of DATA's in a flow may have come from, asked of bd.
Those the open issues of PROJECT are linked to that DATA doesn't have, once
each, in one command; only of a flow another's outcome leads to, and with
BUFFER's pane open."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--flow-pane-open-p app))
              ((agent-workspace--shown-p app)))
    (let* ((flows (agent-workspace-flows project))
           (led (seq-filter (lambda (name)
                              (seq-some (lambda (from) (agent-workspace--flows-lead-p flows (car from) name)) flows))
                            (mapcar #'car flows)))
           (known (mapcar (lambda (issue) (plist-get issue :id)) (plist-get data :issues)))
           (sources (agent-workspace--flow-pane-sources))
           (ids (seq-uniq
                 (cl-loop for issue in (agent-workspace--flow-pane-open-issues data)
                          for flow = (car (agent-workspace--flow-of project (plist-get issue :labels)))
                          when (and flow (member (plist-get flow :name) led))
                          append (seq-remove (lambda (id) (or (member id known) (gethash id sources)))
                                             (agent-workspace--flow-pane-linked data (plist-get issue :id)))))))
      ;; One opened again is the list's; closed, it's asked again.
      (dolist (id known)
        (remhash id sources))
      (when ids
        (dolist (id ids)
          (puthash id 'reading sources))
        (agent-workspace--bd
         project (append '("show") ids '("--json"))
         (lambda (json)
           (when (buffer-live-p buffer)
             (dolist (id ids)
               (if (eq json 'error)
                   ;; bd failing: asked again with the next fetch.
                   (remhash id sources)
                 (puthash id (if-let* ((alist (seq-find (lambda (alist) (equal (alist-get 'id alist) id)) json)))
                                 (agent-workspace--issue alist)
                               'gone)
                          sources)))
             (agent-workspace--flow-pane-draw-soon buffer))))))))

(defun agent-workspace--flow-pane-from (project data id at flows)
  "The ids of the issues that led to DATA's issue ID, AT its step.
Among those its links say it may be from: an outcome of FLOWS (PROJECT's)
leads from the step their labels say to where it is.  Called in the flow's
pane."
  (seq-filter
   (lambda (other)
     (when-let* ((issue (or (seq-find (lambda (issue) (equal (plist-get issue :id) other)) (plist-get data :issues))
                            (gethash other (agent-workspace--flow-pane-sources))))
                 ((consp issue)))
       (agent-workspace--flow-led flows (agent-workspace-issue-flow project issue) at)))
   (agent-workspace--flow-pane-linked data id)))

(defun agent-workspace--flow-pane-read-next (buffer)
  "The next histories in BUFFER's queue (its flow's pane's) read.
`agent-workspace--flow-pane-at-once' at once, while its app is shown;
drawn as they come in, once for a few."
  (with-current-buffer buffer
    (when-let* ((project agent-workspace--flow-pane-of)
                (app (agent-workspace--app project))
                ((agent-workspace--shown-p app)))
      (while (and agent-workspace--flow-pane-queue
                  (< (length agent-workspace--flow-pane-reading) agent-workspace--flow-pane-at-once))
        (pcase-let ((`(,id . ,stamp) (pop agent-workspace--flow-pane-queue)))
          (push id agent-workspace--flow-pane-reading)
          (agent-workspace--bd
           project (list "history" id "--events" "--json")
           (lambda (json)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (setq agent-workspace--flow-pane-reading (delete id agent-workspace--flow-pane-reading))
                 ;; bd failing (its database locked): where its labels say,
                 ;; read again with the next fetch.
                 (unless (eq json 'error)
                   (puthash id (cons stamp json) agent-workspace--flow-pane-history)
                   ;; Changed while it was read: again.
                   (when-let* ((data (agent-workspace--flow-pane-data project))
                               (issue (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                                                (agent-workspace--flow-pane-open-issues data)))
                               (now (agent-workspace--flow-pane-stamp data issue))
                               ((not (equal now stamp))))
                     (push (cons id now) agent-workspace--flow-pane-queue)))
                 (agent-workspace--flow-pane-read-next buffer)
                 (agent-workspace--flow-pane-draw-soon buffer))))))))))

(defun agent-workspace--flow-pane-place (project issue stamp flows)
  "Where ISSUE of PROJECT is in its flow: `agent-workspace-issue-flow's plist.
With its history, if it was read at its STAMP; while that's read again,
where it was, if still in that flow; else by its labels alone.
Kept until ISSUE, FLOWS (the project's) or its history changes.  Called in
the flow's pane."
  (let* ((id (plist-get issue :id))
         (read (gethash id agent-workspace--flow-pane-history))
         (kept (gethash id agent-workspace--flow-pane-places))
         (events (and (equal (car read) stamp) (cdr read)))
         (key (list issue events flows)))
    (cond
     ((equal key (car kept)) (cdr kept))
     ((and kept (not events)
           (or (member id agent-workspace--flow-pane-reading) (assoc id agent-workspace--flow-pane-queue))
           (eq (nth 2 (car kept)) flows)
           (member (concat "flow:" (plist-get (cdr kept) :flow)) (plist-get issue :labels)))
      (cdr kept))
     (t (let ((at (agent-workspace-issue-flow project issue :events events)))
          (puthash id (cons key at) agent-workspace--flow-pane-places)
          at)))))

;; ====== ITS FIGURES ======

(defun agent-workspace--flow-pane-kind (at &optional blocked)
  "How the issue AT its step (`agent-workspace-issue-flow') is counted.
yours, waiting for you, as the issue list has it too
\(`agent-workspace--flow-yours-p'); blocked, BLOCKED non-nil (the issue, its
:blocked-by the open ones it waits for) and no agent on it, sent back or not,
or at a step of yours; back, sent
back to this step, taken again or not; moving, an agent on it; queued,
nobody yet."
  (cond ((agent-workspace--flow-yours-p at (plist-get blocked :blocked-by)) 'yours)
        ((and blocked (not (eq (plist-get at :state) 'working))) 'blocked)
        ((plist-get at :returned) 'back)
        ((eq (plist-get at :state) 'working) 'moving)
        (t 'queued)))

(defun agent-workspace--flow-pane-runs (project flows)
  "What PROJECT's crew's commands were of its steps' parts.
\(`agent-workspace-flow-part-runs'); nil, its log not looked at, if none of
FLOWS lists any."
  (when (seq-some (lambda (flow) (seq-some (lambda (job) (plist-get (cdr job) :parts)) (plist-get (cdr flow) :jobs)))
                  flows)
    (agent-workspace-flow-part-runs project)))

(defun agent-workspace--flow-pane-part (flows issue at runs)
  "The part ISSUE, AT its step in its flow, is in, in words, or nil.
\"suite\", \"suite failed\" (`agent-workspace--flow-part-words'), while an
agent is on it.  FLOWS, the project's; RUNS, its parts' runs."
  (when (memq (plist-get at :state) '(working returned))
    (agent-workspace--flow-part-words
     (car (last (agent-workspace--flow-parts-put
                 (cdr (assoc (plist-get at :flow) flows)) (plist-get at :steps)
                 (seq-filter (lambda (run) (equal (plist-get run :issue) (plist-get issue :id))) runs)
                 nil))))))

(defun agent-workspace--flow-pane-row (project issue at stalls &optional part blocked)
  "ISSUE of PROJECT, AT its step in its flow, as its pane shows it: a plist.
:id, :title, :flow, :job (nil: at none of its flow's), :kind
\(`agent-workspace--flow-pane-kind'), :blocked-by, the ids of the open
issues it waits for, if it's blocked, :agent, the name of who has it, or
nil, :part, the part of the step it's in, PART, :since, when it came to the
step (nil: not known, or not yet), :round, :guess, :off (nil until its
history is read), and :stalled, for how many seconds its agent's work has,
among STALLS, or nil.  BLOCKED, ISSUE with what it waits for, or nil
\(`agent-workspace--flow-pane-blocked')."
  (list :id (plist-get issue :id) :title (plist-get issue :title)
        :flow (plist-get at :flow) :job (plist-get at :job)
        :kind (agent-workspace--flow-pane-kind at blocked)
        :blocked-by (plist-get blocked :blocked-by)
        :agent (if-let* ((agent (agent-workspace--issue-agent project issue)))
                   (agent-workspace-agent-name agent)
                 (and (not (string-empty-p (or (plist-get issue :assignee) ""))) (plist-get issue :assignee)))
        :part part
        :since (plist-get (car (last (plist-get at :steps))) :since)
        :round (plist-get at :round) :guess (plist-get at :guess)
        ;; Its history not read yet, how it came there isn't known.
        :off (and (plist-get (car (last (plist-get at :steps))) :since) (plist-get at :off))
        :stalled (plist-get (seq-find (lambda (stall) (equal (plist-get stall :issue) (plist-get issue :id))) stalls)
                            :seconds)))

(defun agent-workspace--flow-pane-blocked (data issue at)
  "DATA's ISSUE, AT its step, with what it waits for (:blocked-by), or nil.
Among the issue list's blocked ones (`agent-workspace--issues-parse'); or at
a step of yours, an agent on it, and another open issue blocks it; or by its
own status, one that the list has waiting for you, as it's labelled human:
nobody takes it at an agent's step."
  (or (seq-find (lambda (other) (equal (plist-get other :id) (plist-get issue :id))) (plist-get data :blocked))
      (when-let* (((eq (plist-get at :state) 'user))
                  (blockers (agent-workspace--issue-blockers
                             issue (mapcar (lambda (other) (plist-get other :id))
                                           (agent-workspace--flow-pane-open-issues data)))))
        (append (list :blocked-by blockers) issue))
      (and (eq (plist-get issue :status) 'blocked) issue)))

(defun agent-workspace--flow-pane-longest-first (rows)
  "ROWS, those longest at their step first, those not known since when last."
  (seq-sort-by (lambda (row) (or (plist-get row :since) most-positive-fixnum)) #'< rows))

(defun agent-workspace--flow-pane-figures (project)
  "PROJECT's flows and its open issues in them, now: a plist.
:flows, as `agent-workspace-flows' has them; :rows, its open issues in one
\(`agent-workspace--flow-pane-row'), by flow, then step, then the longest
there, each with :from, the ids of those that led to it; :moving, :yours,
:back, :queued and :blocked, how many of :rows are each; :waiting, those
that wait for you, the longest first; :outside, the open issues in no flow,
\(ISSUE . PROBLEM) each, PROBLEM why, if its labels name one (nil with no
flow's file); :findings,
what the checks of its flows find, the worst first
\(`agent-workspace-flow-findings'); :known, non-nil once the issues are
fetched; :now.  Called in the flow's pane.  Its role files checked once
\(`agent-workspace--roles-checked')."
  (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
         (data (agent-workspace--flow-pane-data project))
         (flows (agent-workspace-flows project))
         (now (float-time))
         (stalls (agent-workspace--stalls project now))
         (runs (agent-workspace--flow-pane-runs project flows))
         (findings (agent-workspace-flow-findings project))
         (rows nil) (outside nil))
    (dolist (issue (agent-workspace--flow-pane-open-issues data))
      (let ((of (agent-workspace--flow-of project (plist-get issue :labels))))
        (if (not (car of))
            (push (cons issue (cdr of)) outside)
          (let ((at (agent-workspace--flow-pane-place
                     project issue (agent-workspace--flow-pane-stamp data issue) flows)))
            (push (append (agent-workspace--flow-pane-row
                           project issue at stalls
                           (and runs (agent-workspace--flow-pane-part flows issue at runs))
                           (agent-workspace--flow-pane-blocked data issue at))
                          (list :from (agent-workspace--flow-pane-from project data (plist-get issue :id) at flows)))
                  rows)))))
    (let* ((rows (agent-workspace--flow-pane-longest-first (nreverse rows)))
           (count (lambda (kind) (seq-count (lambda (row) (eq (plist-get row :kind) kind)) rows))))
      (list :flows flows
            :rows (cl-loop for (name . flow) in flows
                           append (cl-loop for job in (append (mapcar #'car (plist-get flow :jobs)) '(nil))
                                           append (seq-filter (lambda (row) (and (equal (plist-get row :flow) name)
                                                                                 (equal (plist-get row :job) job)))
                                                              rows)))
            :moving (funcall count 'moving) :yours (funcall count 'yours)
            :back (funcall count 'back) :queued (funcall count 'queued)
            :blocked (funcall count 'blocked)
            :waiting (seq-filter (lambda (row) (eq (plist-get row :kind) 'yours)) rows)
            ;; With scaling alone, no flows: that's all it shows.
            :outside (and (or flows findings) (nreverse outside))
            :findings findings
            :known (and data t) :now now))))

(defun agent-workspace--flow-pane-figures-of (project &optional again)
  "PROJECT's flow's figures, as last worked out; AGAIN (or none yet), now."
  (with-current-buffer (agent-workspace--flow-pane-buffer project)
    (or (and (not again) agent-workspace--flow-pane-kept)
        (setq agent-workspace--flow-pane-kept (agent-workspace--flow-pane-figures project)))))

;; ====== ITS LINE ======

(defun agent-workspace--flow-pane-levels (figures)
  "The errors and the warnings among FIGURES' findings, in words, a list.
\(\"1 error\" \"2 warnings\"), none of them left out; information isn't
counted."
  (cl-loop for (level . word) in '((error . "error") (warning . "warning"))
           for n = (seq-count (lambda (finding) (eq (plist-get finding :level) level)) (plist-get figures :findings))
           when (> n 0)
           collect (propertize (format "%d %s%s" n word (if (= n 1) "" "s")) 'face level
                               'help-echo "of the flows' files: its pane lists them")))

(defun agent-workspace--flow-pane-counts (figures)
  "FIGURES' issues, how many of each kind, in words.
\"4 moving · 2 waiting · 1 sent back\", none of them left out; \"nothing
moving\" with no issue in a flow.  After them, its flows' errors and
warnings: \"4 moving · 1 warning\"."
  (let ((parts (cl-loop for (key words face help) in
                        '((:moving "moving" nil "an agent on each")
                          (:yours "waiting" warning "waiting for you: its pane has them first")
                          (:back "sent back" warning "sent back to a step they had been at")
                          (:queued "queued" shadow "at an agent's step, nobody on them yet")
                          (:blocked "blocked" shadow "nobody can go on with them yet: its pane says what blocks them"))
                        ;; Figures from before the package was loaded again may lack one.
                        for n = (or (plist-get figures key) 0)
                        when (> n 0)
                        collect (propertize (format "%d %s" n words) 'face face
                                            'help-echo (format "%d %s, %s" n (if (= n 1) "issue" "issues") help)))))
    (string-join (append (cond (parts)
                               ((plist-get figures :known) (list (propertize "nothing moving" 'face 'shadow)))
                               (t (list (propertize "…" 'face 'shadow))))
                         (agent-workspace--flow-pane-levels figures))
                 (propertize " · " 'face 'agent-workspace-label))))

(defun agent-workspace--flow-pane-longest (figures prefix)
  "The issue of FIGURES that has waited for you longest, in words, or nil.
\"◆ a1b waits for you at approve, 2h\", PREFIX left out of its id."
  (when-let* ((row (car (plist-get figures :waiting))))
    (propertize (concat "◆ " (substring-no-properties (agent-workspace--short-id (plist-get row :id) prefix))
                        " waits for you at " (plist-get row :job)
                        (if (plist-get row :since)
                            (concat ", " (agent-workspace--flow-pane-for row (plist-get figures :now) t))
                          ""))
                'face 'warning
                'help-echo (plist-get row :title))))

(defun agent-workspace--flow-pane-questions (project)
  "The coordinator's questions to you in PROJECT, how many, or nil: none.
\"2 questions\", in the warning colour."
  (when-let* ((n (length (agent-workspace-questions project)))
              ((> n 0)))
    (propertize (format "%d %s" n (if (= n 1) "question" "questions")) 'face 'warning
                'help-echo "of the coordinator's to you: its pane lists them")))

(defun agent-workspace--flow-pane-line (figures width prefix &optional open folded gutter scaling questions)
  "The flow's line from FIGURES, WIDTH columns.
Its pane's header line (OPEN: its pane the open one, tinted brighter) or
its bar (FOLDED: ▸): \"▸ ⇶  flow · 4 moving · 2 waiting · 1 sent back\", its
icon and name where an agent's bar has its avatar and name (GUTTER: two
blanks before its name, as the agents' names have with a favourite's star
among them); on its right the issue that has waited for you longest
\(`agent-workspace--flow-pane-longest', PREFIX left out of its id), if it
fits.  SCALING, the crew's count while scaling is on
\(`agent-workspace--scaling-text'), after the issues': \"⇅ 5/8\"; alone,
if FIGURES are of no flow.  QUESTIONS, the coordinator's to you
\(`agent-workspace--flow-pane-questions'), before it."
  (let* ((left (concat (if folded "▸" "▾") " "
                       (agent-workspace-glyph 'flow) " "
                       (if gutter "  " "")
                       (propertize "flow" 'face 'bold)
                       (propertize " · " 'face 'agent-workspace-label)
                       (string-join
                        (delq nil (list (unless (and scaling (not (or (plist-get figures :flows)
                                                                      (plist-get figures :findings))))
                                          (agent-workspace--flow-pane-counts figures))
                                        questions scaling))
                        (propertize " · " 'face 'agent-workspace-label))))
         (longest (agent-workspace--flow-pane-longest figures prefix))
         (right (if (and longest (<= (+ (string-width left) (string-width longest) 4) width)) longest "")))
    (agent-ui-even-glyphs (agent-workspace--tint (agent-workspace--at-right left (concat right " ") width t)
                                                 'shadow (if open 0.3 0.14)))))

(defun agent-workspace--flow-pane-line-of (project width &optional open folded)
  "PROJECT's flow's line, WIDTH columns, its figures as last worked out.
See `agent-workspace--flow-pane-line' (OPEN, FOLDED)."
  (agent-workspace--flow-pane-line (agent-workspace--flow-pane-figures-of project) width
                                   (agent-workspace--reader-prefix project) open folded
                                   (and (fboundp 'agent-workspace--favourites)
                                        (agent-workspace--favourites project) t)
                                   (agent-workspace--scaling-text project)
                                   (agent-workspace--flow-pane-questions project)))

(defun agent-workspace--flow-pane-header-line ()
  "The flow's pane's header line: its line (in its window's width).
Made again once its figures change (`agent-workspace--flow-pane-redraw')."
  (when-let* ((project agent-workspace--flow-pane-of))
    (let ((width (window-total-width)))
      (unless (eql (car agent-workspace--flow-pane-header) width)
        (setq agent-workspace--flow-pane-header
              (cons width (agent-workspace--percent-escaped
                           (agent-workspace--clickable
                            (agent-workspace--flow-pane-line-of project width t nil)
                            agent-workspace-line-map t agent-workspace--flow-pane-help)))))
      (cdr agent-workspace--flow-pane-header))))

;; ====== ITS GRAPH ======

(defun agent-workspace--flow-pane-spot (text spot help)
  "TEXT, what RET and a click act on: SPOT.
\(issue ID KEY), (chain ID), (fold WHAT), (file FILE LINE), (question ID),
\(answer ID LABEL), a question's, or (agent NAME KEY); KEY telling two about
one issue or agent apart, an issue's left out where there's no other.  HELP,
what hovering it says."
  (propertize text 'agent-workspace-flow-spot spot 'mouse-face 'highlight
              'keymap agent-workspace-flow-spot-map 'help-echo help))

(defun agent-workspace--flow-pane-for (row now &optional coarse)
  "How long ROW has been at its step by NOW: \"2h 5m\"; COARSE, \"2h\".
\"…\" when it isn't known, or not yet."
  (if-let* ((since (plist-get row :since)))
      (agent-workspace--pulse-duration (max 0 (- now since)) coarse)
    "…"))

(defun agent-workspace--flow-pane-node (row now prefix)
  "ROW's issue as a node of the graph, by NOW, PREFIX left out of its id.
\"● a1b · ada · suite · 2h\" (the part of the step it's in, if any): ● an
agent on it, ◆ waiting for you, ↩ sent back, ⊘ blocked, ○ nobody on it;
its agent's work stalled, ⧗ and for how long after it."
  (pcase-let ((`(,mark ,status) (pcase (plist-get row :kind)
                                  ('yours '("◆" "warning")) ('back '("↩" "warning")) ('moving '("●" "active"))
                                  ('blocked '("⊘" "none"))
                                  (_ '("○" "none"))))
              (id (plist-get row :id)))
    (list :id (concat "issue:" id)
          :label (agent-workspace--flow-pane-spot
                  (string-join
                   (delq nil (list (concat mark " " (substring-no-properties (agent-workspace--short-id id prefix)))
                                   (plist-get row :agent)
                                   (plist-get row :part)
                                   (and (plist-get row :since) (agent-workspace--flow-pane-for row now t))
                                   (when-let* ((stalled (plist-get row :stalled)))
                                     (concat "⧗ stalled " (agent-workspace--pulse-duration stalled)))))
                   " · ")
                  (list 'issue id) (format "%s: RET reads it" (plist-get row :title)))
          :status (if (plist-get row :stalled) "warning" status))))

(defun agent-workspace--flow-pane-nodes (rows id now prefix)
  "ROWS, a step's issues, as nodes, by NOW, PREFIX left out of their ids.
More than `agent-workspace--flow-pane-step-issues', the rest a node saying
how many, named after ID, the step's."
  (let ((more (- (length rows) agent-workspace--flow-pane-step-issues)))
    (append (mapcar (lambda (row) (agent-workspace--flow-pane-node row now prefix))
                    (seq-take rows agent-workspace--flow-pane-step-issues))
            (and (> more 0) (list (list :id (concat id "/more") :label (format "%d more" more)))))))

(defun agent-workspace--flow-pane-waits-p (job)
  "Non-nil if JOB, an agent-workflow workflow's, waits for you.
It's approved, or a step of it is, or asks."
  (or (plist-get job :approve)
      (seq-some (lambda (step) (or (plist-get step :approve) (eq (plist-get step :kind) 'ask)))
                (plist-get job :steps))))

(defun agent-workspace--flow-pane-workflow (workflow id)
  "WORKFLOW's jobs under the step ID: (NODES . EDGES), as its file has them.
WORKFLOW, a plist of agent-workflow's.  One that waits for you is ◆."
  (let ((name (lambda (job) (concat id "/" job)))
        (jobs (plist-get workflow :jobs)))
    (cons (cl-loop for (job . spec) in jobs
                   collect (if (agent-workspace--flow-pane-waits-p spec)
                               (list :id (funcall name job) :label (concat "◆ " job) :status "warning")
                             (list :id (funcall name job) :label job)))
          (cl-loop for (job . spec) in jobs
                   append (mapcar (lambda (need) (list :from (funcall name need) :to (funcall name job)))
                                  (plist-get spec :needs))
                   append (cl-loop for (outcome . then) in (plist-get spec :outcomes)
                                   when (eq (car-safe then) 'rerun)
                                   collect (list :from (funcall name job) :to (funcall name (cadr then))
                                                 :label outcome :back t))))))

(defun agent-workspace--flow-pane-step (flow job rows now prefix)
  "FLOW's JOB, ROWS the issues at it, for the graph: (STEP GROUP-P EDGES).
STEP a node, \"build · builder\", or a group (GROUP-P) round its issues, or
its workflow's jobs; EDGES, those jobs' own.  A step of yours is ◆, in the
warning colour.  NOW and PREFIX, as `agent-workspace--flow-pane-node' has
them."
  (let* ((id (concat (plist-get flow :name) "/" job))
         (spec (agent-workspace--flow-job flow job))
         (yours (equal (plist-get spec :role) "user"))
         (inner (when-let* ((workflow (cdr (assoc (plist-get spec :workflow) (plist-get flow :workflows)))))
                  (agent-workspace--flow-pane-workflow workflow id)))
         (nodes (append (agent-workspace--flow-pane-nodes rows id now prefix) (car inner)))
         (step (list :id id
                     :label (cond (yours (concat "◆ " job " · you"))
                                  (t (concat job " · " (or (agent-workspace--flow-own-doer spec)
                                                           (plist-get spec :role)))))
                     :status (cond (yours "warning") (rows "active") (t "none")))))
    (list (if nodes (append step (list :nodes nodes)) step) (and nodes t) (cdr inner))))

(defun agent-workspace--flow-pane-end-id (name)
  "The id of the end box of the flow NAME: \"ticket//end\", no step's."
  (concat name "//end"))

(defun agent-workspace--flow-pane-end (flow)
  "FLOW's end box, a list of one node; nil if none of its outcomes ends it."
  (when (cl-loop for (job . _) in (plist-get flow :jobs)
                 thereis (cl-loop for (_ does . _) in (agent-workspace--flow-ways flow job)
                                  thereis (eq does 'end)))
    (list (list :id (agent-workspace--flow-pane-end-id (plist-get flow :name)) :label "✓ end" :status "ok"))))

(defun agent-workspace--flow-pane-group (flow rows folded now prefix)
  "FLOW as a group of the graph, ROWS its issues: (GROUP . EDGES).
Its steps, each with its issues, its end box, if it can end, and the issues
at none of its steps, off its path; FOLDED, a box with their count.  EDGES,
its workflows' jobs' own.  In the warning colour if one waits for you.  NOW
and PREFIX, as `agent-workspace--flow-pane-node' has them."
  (let* ((name (plist-get flow :name))
         (steps (mapcar (pcase-lambda (`(,job . ,_))
                          (agent-workspace--flow-pane-step
                           flow job
                           ;; Folded, its issues aren't seen: not drawn again as they move.
                           (unless folded (seq-filter (lambda (row) (equal (plist-get row :job) job)) rows))
                           now prefix))
                        (plist-get flow :jobs)))
         (lost (unless folded (seq-remove (lambda (row) (plist-get row :job)) rows)))
         (lost-id (concat name "//lost")))
    (cons (list :id (concat "flow:" name)
                :label (agent-workspace--flow-pane-spot name (list 'fold name)
                                                        (or (plist-get flow :description) "RET folds or unfolds it"))
                :count (and rows (length rows))
                :status (cond ((seq-some (lambda (row) (eq (plist-get row :kind) 'yours)) rows) "warning")
                              (rows "active")
                              (t "none"))
                :nodes (append (cl-loop for (step group) in steps unless group collect step)
                               (agent-workspace--flow-pane-end flow))
                :groups (append (cl-loop for (step group) in steps when group collect step)
                                (and lost
                                     (list (list :id lost-id :label "at none of its steps" :status "warning"
                                                 :nodes (agent-workspace--flow-pane-nodes lost lost-id now prefix))))))
          (seq-mapcat #'caddr steps))))

(defun agent-workspace--flow-pane-edges (flows)
  "The arrows between the steps of FLOWS, and to their ends, as outcomes lead.
Each with its outcome's name, if its step has several; two that lead to
the same step, one arrow (\"conflict, red\").  One that leads to another
flow goes to its step there, and none to the end, though the issue closes.
One that returns work to an earlier step says so (:back): the steps are
drawn in the flow's order, whichever have issues.  One to another
flow is dashed: the issue closes, new ones start there
\(`agent-workspace--flow-pane-legend')."
  (let ((arrows nil))
    (pcase-dolist (`(,name . ,flow) flows)
      (pcase-dolist (`(,job . ,spec) (plist-get flow :jobs))
        (pcase-dolist (`(,outcome ,does . ,targets) (agent-workspace--flow-ways flow job))
          ;; The end is no target of its way's.
          (dolist (target (if (eq does 'end) '(end) targets))
            (when-let* ((to (pcase does
                              ('end (agent-workspace--flow-pane-end-id name))
                              ('flow (pcase-let* ((`(,other ,at) target)
                                                  (there (cdr (assoc other flows))))
                                       (cond ((not there) nil)
                                             ((agent-workspace--flow-job there at) (concat other "/" at))
                                             (t (concat "flow:" other)))))
                              (_ (concat name "/" target))))
                        (ends (cons (concat name "/" job) to)))
              (unless (assoc ends arrows)
                (push (list ends (append (and (eq does 'back) (list :back t))
                                         ;; One to a step of its own flow isn't.
                                         (and (eq does 'flow) (not (equal (car target) name)) (list :line "dashed"))))
                      arrows))
              (when (or (cdr (plist-get spec :outcomes)) (eq does 'flow))
                (push outcome (cddr (assoc ends arrows)))))))))
    (mapcar (pcase-lambda (`((,from . ,to) ,looks . ,outcomes))
              (append (list :from from :to to)
                      looks
                      (and outcomes (list :label (string-join (reverse outcomes) ", ")))))
            (nreverse arrows))))

(defun agent-workspace--flow-pane-chart-lines (window)
  "How many lines high the chart is in WINDOW: 48% of it, 5 at least.
In a window of 50 lines, 24."
  (max 5 (floor (* 0.48 (window-body-height window t)) (window-font-height window))))

(defun agent-workspace--flow-pane-chart-context (project figures)
  "What PROJECT's chart does besides moving and zooming, for Agent UI.
A click on a flow's title, or its box, folds or unfolds it; one on an
issue reads it, as in the tables, its title (FIGURES' rows have it) said
over it.  A step, or how many more it has, is no button."
  (cl-flet ((issue (id)
              (and (string-prefix-p "issue:" id) (string-remove-prefix "issue:" id))))
    (list :id "flows"
          :fold (lambda (id)
                  (when (string-prefix-p "flow:" id)
                    (lambda ()
                      (agent-workspace--flow-pane-act project (list 'fold (string-remove-prefix "flow:" id))))))
          :click (lambda (id)
                   (when-let* ((issue (issue id)))
                     (lambda () (agent-workspace--flow-pane-act project (list 'issue issue)))))
          :help (lambda (id)
                  (format "%s: a click reads it"
                          (plist-get (seq-find (lambda (row) (equal (plist-get row :id) (issue id)))
                                               (plist-get figures :rows))
                                     :title))))))

(defun agent-workspace--flow-pane-graph (figures folded prefix &optional lines)
  "FIGURES' flows as one graph, Agent UI's: a component.
Each with its steps, those named in FOLDED a box with its issues' count;
PREFIX left out of the issues' ids.  LINES: a chart so many lines high, to
move and zoom."
  (let* ((flows (plist-get figures :flows))
         (groups (mapcar (pcase-lambda (`(,name . ,flow))
                           (agent-workspace--flow-pane-group
                            flow (seq-filter (lambda (row) (equal (plist-get row :flow) name)) (plist-get figures :rows))
                            (member name folded) (plist-get figures :now) prefix))
                         flows)))
    (append (list :type "graph" :id "flows"
                  :groups (mapcar #'car groups)
                  :edges (append (agent-workspace--flow-pane-edges flows) (seq-mapcat #'cdr groups))
                  :folded (cl-loop for (name . _) in flows
                                   when (member name folded) collect (concat "flow:" name)))
            (and lines (list :viewport lines)))))

(defun agent-workspace--flow-pane-end-shown-p (graph)
  "Non-nil if GRAPH shows an end box: a flow's that can end, unfolded."
  (cl-loop for group in (plist-get graph :groups)
           for id = (plist-get group :id)
           for end = (agent-workspace--flow-pane-end-id (string-remove-prefix "flow:" id))
           thereis (and (not (member id (plist-get graph :folded)))
                        (seq-some (lambda (node) (equal (plist-get node :id) end)) (plist-get group :nodes)))))

(defun agent-workspace--flow-pane-legend (graph)
  "What GRAPH's end boxes and dashed arrows mean, a component.
A line for each of the two it shows; nil if neither.  A folded flow's end
isn't shown."
  (when-let* ((lines (delq nil (list (and (agent-workspace--flow-pane-end-shown-p graph)
                                          "✓ end: the issue closes")
                                     (and (seq-some (lambda (edge) (plist-get edge :line)) (plist-get graph :edges))
                                          "╌▷ to another flow: the issue closes, and new ones linked to it start there")))))
    (list :type "text" :id "legend" :face "muted" :text (string-join lines "\n"))))

(defun agent-workspace--flow-pane-buttons (figures folded)
  "A button for each of FIGURES' flows, folding or unfolding its box.
\"▾ ticket  4\", those in FOLDED \"▸ ticket  4\".  Under the graph's
picture, one character to the keyboard."
  (mapcar (pcase-lambda (`(,name . ,_))
            (let ((n (seq-count (lambda (row) (equal (plist-get row :flow) name)) (plist-get figures :rows)))
                  (open (not (member name folded))))
              (agent-workspace--flow-pane-spot
               (concat (propertize (if open "▾ " "▸ ") 'face 'shadow) name
                       (if (> n 0) (propertize (format "  %d" n) 'face 'bold) ""))
               (list 'fold name) (if open "RET folds it" "RET unfolds it"))))
          (plist-get figures :flows)))

;; ====== ITS TABLES ======

(defun agent-workspace--flow-pane-cells (id title cells)
  "CELLS, the table's row of issue ID, TITLE on hover: each acts on it."
  (mapcar (lambda (cell)
            (agent-workspace--flow-pane-spot cell (list 'issue id) (format "%s: RET reads it" title)))
          cells))

(defun agent-workspace--flow-pane-id (id prefix)
  "ID as the pane's tables show it, PREFIX left out."
  (substring-no-properties (agent-workspace--short-id id prefix)))

(defun agent-workspace--flow-pane-from-cell (row prefix)
  "ROW's cell saying which issues led to it: \"ui3c\", PREFIX left out.
What RET or a click there does: its chain read."
  (if-let* ((from (plist-get row :from)))
      (agent-workspace--flow-pane-spot
       (mapconcat (lambda (id) (agent-workspace--flow-pane-id id prefix)) from ", ")
       (list 'chain (plist-get row :id))
       (format "It came from %s: RET shows all that work" (string-join from ", ")))
    (propertize "–" 'face 'shadow)))

(defun agent-workspace--flow-pane-with-from (table rows prefix)
  "TABLE, of ROWS, with a From column if one of them came from another issue.
After its third column; PREFIX, left out of the ids."
  (if (not (seq-some (lambda (row) (plist-get row :from)) rows))
      table
    (cl-flet ((with (cells cell) (append (take 3 cells) (list cell) (nthcdr 3 cells))))
      (map-merge 'plist table
                 (list :columns (with (plist-get table :columns) "From")
                       :align (with (plist-get table :align) "left")
                       :rows (cl-mapcar (lambda (cells row) (with cells (agent-workspace--flow-pane-from-cell row prefix)))
                                        (plist-get table :rows) rows))))))

(defun agent-workspace--flow-pane-step-text (row)
  "ROW's step in its table: \"review r2\", \"build?\" (a guess), or \"none\"."
  (if-let* ((job (plist-get row :job)))
      (concat job
              (if (> (or (plist-get row :round) 1) 1) (format " r%d" (plist-get row :round)) "")
              (if (plist-get row :guess) (propertize "?" 'face 'shadow 'help-echo "A guess: no step: label says") ""))
    (propertize "none" 'face 'warning)))

(defun agent-workspace--flow-pane-state (row &optional prefix)
  "ROW's state in words: \"moving · suite\", \"waits for you\", \"stalled 22m\"...
\"blocked by a1b\", PREFIX left out of the ids; \"blocked\", by no issue."
  (concat (pcase (plist-get row :kind)
            ('yours (propertize "waits for you" 'face 'warning))
            ('back (propertize "sent back" 'face 'warning))
            ('moving "moving")
            ('blocked (propertize (if-let* ((by (plist-get row :blocked-by)))
                                      (concat "blocked by "
                                              (mapconcat (lambda (id) (agent-workspace--flow-pane-id id prefix)) by ", "))
                                    "blocked")
                                  'face 'shadow))
            (_ (propertize "queued" 'face 'shadow)))
          (if (plist-get row :part) (concat " · " (plist-get row :part)) "")
          (if-let* ((stalled (plist-get row :stalled)))
              (propertize (concat " · " (string-trim-right (agent-workspace-glyph 'stalled 'warning))
                                  " stalled " (agent-workspace--pulse-duration stalled))
                          'face 'warning)
            "")
          (if (plist-get row :off) (propertize (concat " · off its path: " (plist-get row :off)) 'face 'warning) "")))

(defun agent-workspace--flow-pane-waiting-box (figures prefix)
  "What waits for you, from FIGURES: a box, its table, or nil if nothing does.
The longest waiting first: the issue (PREFIX left out), its flow, its
step, the issue it came from if any did, for how long, its title."
  (when-let* ((rows (plist-get figures :waiting)))
    (agent-workspace--pulse-box
     "waiting-box" (format "Waiting for you · %d" (length rows))
     (agent-workspace--flow-pane-with-from
      (list :type "table" :id "waiting" :fill "Title"
            :columns '("Issue" "Flow" "Step" "For" "Title") :align '("left" "left" "left" "right" "left")
            :rows (mapcar (lambda (row)
                            (agent-workspace--flow-pane-cells
                             (plist-get row :id) (plist-get row :title)
                             (list (agent-workspace--flow-pane-id (plist-get row :id) prefix) (plist-get row :flow)
                                   (concat "◆ " (agent-workspace--flow-pane-step-text row))
                                   (propertize (agent-workspace--flow-pane-for row (plist-get figures :now)) 'face 'warning)
                                   (plist-get row :title))))
                          rows))
      rows prefix))))

(defun agent-workspace--flow-pane-findings-box (figures)
  "What the checks of the flows find, from FIGURES: a box, its table.
A row each, the worst first: its level, its flow, its step, what it is, its
file and line; information muted all along.  nil if they find nothing."
  (when-let* ((findings (plist-get figures :findings)))
    (agent-workspace--pulse-box
     "findings-box" (format "Checks · %d" (length findings))
     (list :type "table" :id "findings" :fill "What"
           :columns '("Level" "Flow" "Step" "What" "Where")
           :rows (mapcar
                  (lambda (finding)
                    (pcase-let* (((map :level :flow :step :what :file :line) finding)
                                 (info (eq level 'info)))
                      (mapcar (lambda (cell)
                                (agent-workspace--flow-pane-spot
                                 (if info (propertize cell 'face 'shadow) cell)
                                 (list 'file file line)
                                 (format "%s:%d: RET opens it" (abbreviate-file-name file) line)))
                              (list (if info "information" (propertize (symbol-name level) 'face level))
                                    flow (or step (propertize "–" 'face 'shadow)) what
                                    (format "%s:%d" (file-name-nondirectory file) line)))))
                  findings)))))

(defun agent-workspace--flow-pane-issues-box (figures agents prefix)
  "The open issues in a flow, from FIGURES: a box, its table.
A row each, by flow and step: the issue (PREFIX left out), its flow, its
step, the issue it came from if any did, who has it (of AGENTS, the
crew), for how long it's been there, its state, its title; none, a line
saying so."
  (let ((rows (plist-get figures :rows)))
    (agent-workspace--pulse-box
     "issues-box" (format "Issues in a flow · %d" (length rows))
     (if rows
         (agent-workspace--flow-pane-with-from
          (list :type "table" :id "issues" :fill "Title"
                :columns '("Issue" "Flow" "Step" "Agent" "For" "State" "Title")
                :align '("left" "left" "left" "left" "right" "left" "left")
                :rows (mapcar (lambda (row)
                                (agent-workspace--flow-pane-cells
                                 (plist-get row :id) (plist-get row :title)
                                 (list (agent-workspace--flow-pane-id (plist-get row :id) prefix) (plist-get row :flow)
                                       (agent-workspace--flow-pane-step-text row)
                                       (if (plist-get row :agent)
                                           (agent-workspace--pulse-agent-label (plist-get row :agent) agents)
                                         (propertize "–" 'face 'shadow))
                                       (agent-workspace--flow-pane-for row (plist-get figures :now))
                                       (agent-workspace--flow-pane-state row prefix) (plist-get row :title))))
                              rows))
          rows prefix)
       (list :type "text" :id "issues" :face "muted"
             :text (if (plist-get figures :known) "None: an issue's flow: label puts it in one." "…"))))))

(defun agent-workspace--flow-pane-outside-box (figures prefix)
  "The open issues in no flow, from FIGURES: a box, its table.
The issue (PREFIX left out), its status, its title, after why it's in none
if its labels name one."
  (let ((outside (plist-get figures :outside)))
    (agent-workspace--pulse-box
     "outside-box" (format "In no flow · %d" (length outside))
     (list :type "table" :id "outside" :fill "Title" :columns '("Issue" "Status" "Title")
           :rows (mapcar (pcase-lambda (`(,issue . ,problem))
                           (agent-workspace--flow-pane-cells
                            (plist-get issue :id) (plist-get issue :title)
                            (list (agent-workspace--flow-pane-id (plist-get issue :id) prefix)
                                  (string-replace "_" " " (symbol-name (plist-get issue :status)))
                                  (concat (if problem (propertize (concat problem " · ") 'face 'warning) "")
                                          (plist-get issue :title)))))
                         outside)))))

(defun agent-workspace--flow-pane-outside-line (figures open)
  "The line of FIGURES' open issues in no flow: \"▾ 12 open issues in no flow\".
OPEN, they're listed under it."
  (let ((n (length (plist-get figures :outside))))
    (agent-workspace--flow-pane-spot
     (concat " " (propertize (if open "▾ " "▸ ") 'face 'shadow)
             (format "%d open %s in no flow" n (if (= n 1) "issue" "issues")))
     '(fold outside) (if open "RET folds them" "RET lists them"))))

;; ====== SCALING ======

(defun agent-workspace--flow-pane-did (project)
  "The last things scaling did in PROJECT, from its log, the newest first.
As last read (`agent-workspace--flow-scaling-read'), again after a look of
scaling's.  Called in the flow's pane."
  (when (eq agent-workspace--flow-pane-did 'unread)
    (setq agent-workspace--flow-pane-did (agent-workspace--flow-scaling-read project)))
  agent-workspace--flow-pane-did)

(defun agent-workspace--flow-pane-scaling (project folded width)
  "PROJECT's scaling as its flow's pane shows it: (NOW . REST), or nil if off.
NOW, a component; REST, its parts as `agent-workspace--flow-pane-parts' has
them: a line, and its settings unless `scaling-settings' is in FOLDED; a
line, and what it did unless `scaling' is.  WIDTH, the pane's.  Called in
the flow's pane."
  (when (agent-workspace--scaling-on-p project)
    (let ((agents (agent-workspace-agents project))
          (now (float-time))
          (settings (not (memq 'scaling-settings folded)))
          (did (not (memq 'scaling folded))))
      (cons (agent-workspace--flow-scaling-now project agents now)
            (append
             (list (cons 'scaling-settings (agent-workspace--flow-scaling-settings-line settings)))
             (and settings
                  (list (cons 'scaling-settings-list (agent-workspace--flow-scaling-settings project width))))
             (list (cons 'scaling-did (agent-workspace--flow-scaling-did-line did)))
             (and did
                  (list (cons 'scaling-did-list
                              (agent-workspace--flow-scaling-did
                               (agent-workspace--flow-pane-did project)
                               (agent-workspace--log-reading-p project) agents now)))))))))

;; ====== THE COORDINATOR ======

(defun agent-workspace--flow-pane-coordinator-did (project)
  "The last things the coordinator did in PROJECT, the newest first.
From its log, as last read (`agent-workspace--flow-coordinator-read'),
again once it did another.  Called in the flow's pane."
  (when (eq agent-workspace--flow-pane-coordinator-did 'unread)
    (setq agent-workspace--flow-pane-coordinator-did (agent-workspace--flow-coordinator-read project)))
  agent-workspace--flow-pane-coordinator-did)

(defun agent-workspace--flow-pane-coordinator (project folded prefix width)
  "PROJECT's coordinator, as its flow's pane shows it: (ASKS NOW . REST).
ASKS, what it asks you, or nil, a content that
`agent-workspace--flow-pane-parts' has; NOW, what it does, a component;
REST, its parts, as there: a line, and what it did unless `coordinator' is
in FOLDED; nil with no log kept.  PREFIX, left out of the ids; WIDTH, the
pane's.  Called in the flow's pane."
  (let ((agents (agent-workspace-agents project))
        (now (float-time))
        (did (not (memq 'coordinator folded))))
    (cl-list*
     (agent-workspace--flow-coordinator-asks project agents now prefix width)
     (agent-workspace--flow-coordinator-now project agents now prefix width)
     (unless (zerop agent-workspace-log-days)
       (cons (cons 'coordinator-did (agent-workspace--flow-coordinator-did-line did))
             (and did
                  (list (cons 'coordinator-did-list
                              (agent-workspace--flow-coordinator-did
                               (agent-workspace--flow-pane-coordinator-did project)
                               (agent-workspace--log-reading-p project) agents now prefix width)))))))))

;; ====== DRAWN ======

(defun agent-workspace--flow-pane-parts (figures folded agents prefix &optional chart scaling coordinator)
  "The flow's pane from FIGURES, its parts in order: (KEY . CONTENT) each.
CONTENT a component of Agent UI, a text, (row BUTTON...), or (warning .
COMPONENT), a box whose border is in the warning colour.  FOLDED:
what's folded (`agent-workspace--flow-pane-folded'); AGENTS, the crew;
PREFIX, the project's issue prefix, left out of the ids; CHART, in a
graphical frame, how many lines high its graph is, a picture, first then;
SCALING, scaling's parts (`agent-workspace--flow-pane-scaling'), or nil;
COORDINATOR, the coordinator's (`agent-workspace--flow-pane-coordinator').
Its flows all left out for their errors: no graph, nor issues in one."
  (let* ((waiting (agent-workspace--flow-pane-waiting-box figures prefix))
         (findings (agent-workspace--flow-pane-findings-box figures))
         (flows (plist-get figures :flows))
         (graph (and flows (agent-workspace--flow-pane-graph figures folded prefix chart)))
         (legend (and graph (agent-workspace--flow-pane-legend graph))))
    (append
     (and (car coordinator) (list (cons 'coordinator-asks (car coordinator))))
     (and waiting (not chart) (list (cons 'waiting waiting)))
     (and graph (list (cons 'graph graph)))
     (and legend (list (cons 'legend legend)))
     ;; As text, the graph's own lines are what RET acts on.
     (and flows chart (list (cons 'buttons (cons 'row (agent-workspace--flow-pane-buttons figures folded)))))
     (and waiting chart (list (cons 'waiting waiting)))
     (and coordinator (list (cons 'coordinator-now (cadr coordinator))))
     (and scaling (list (cons 'scaling-now (car scaling))))
     (and findings (list (cons 'findings findings)))
     (and flows (list (cons 'issues (agent-workspace--flow-pane-issues-box figures agents prefix))))
     (and (plist-get figures :outside)
          (cons (cons 'outside (agent-workspace--flow-pane-outside-line figures (not (memq 'outside folded))))
                (unless (memq 'outside folded)
                  (list (cons 'outside-list (agent-workspace--flow-pane-outside-box figures prefix))))))
     (cddr coordinator)
     (cdr scaling))))

(defun agent-workspace--flow-pane-warned (box)
  "BOX, a box as text, its border and its title in the warning colour."
  (let* ((lines (split-string box "\n"))
         (last (1- (length lines))))
    (string-join
     (seq-map-indexed
      (lambda (line at)
        (if (memq at (list 0 last)) (propertize line 'face 'warning)
          (let ((line (copy-sequence line)))
            (dolist (pos (list 0 (1- (length line))) line)
              (put-text-property pos (1+ pos) 'face 'warning line)))))
      lines)
     "\n")))

(defun agent-workspace--flow-pane-text (key content ctx)
  "The part KEY's CONTENT drawn for CTX (Agent UI's), a blank line after it.
Each line all along what RET acts on there, the first its text has: one
that wraps, or a graph's, whose arrows name other boxes.  But a cell that
shows an issue's chain, or an agent, keeps its own; in what the coordinator
asks and does, each issue and answer does.  Beside an answer, never pressed
by mistake, its question."
  (let ((own (memq key '(coordinator-asks coordinator-now)))
        (text (agent-ui-even-glyphs
               (cond ((stringp content) content)
                     ((eq (car content) 'row) (agent-ui-button-row (cdr content) (plist-get ctx :width) " "))
                     ;; Still: Agent UI's own buttons would fold nothing here.
                     ((eq (car content) 'warning)
                      (agent-workspace--flow-pane-warned (agent-ui-render (cdr content) (append '(:still t) ctx))))
                     (t (agent-ui-render content (append '(:still t) ctx)))))))
    (with-temp-buffer
      (insert text "\n\n")
      (unless (eq key 'buttons)
        (goto-char (point-min))
        (while (not (eobp))
          (when-let* ((at (text-property-not-all (line-beginning-position) (line-end-position)
                                                 'agent-workspace-flow-spot nil)))
            (let ((spot (get-text-property at 'agent-workspace-flow-spot))
                  (end (line-end-position))
                  (pos (line-beginning-position)))
              (when (eq (car spot) 'answer)
                (setq spot (list 'question (cadr spot))))
              (while (< pos end)
                (let ((next (next-single-property-change pos 'agent-workspace-flow-spot nil end)))
                  (unless (or (memq (car-safe (get-text-property pos 'agent-workspace-flow-spot)) '(chain agent))
                              (and own (get-text-property pos 'agent-workspace-flow-spot)))
                    (put-text-property pos next 'agent-workspace-flow-spot spot))
                  (setq pos next)))))
          (forward-line 1)))
      (put-text-property (point-min) (point-max) 'agent-workspace-flow-part key)
      (buffer-string))))

(defun agent-workspace--flow-pane-put (parts look ctx)
  "PARTS put in the current buffer, only those that changed drawn, for CTX.
LOOK: what they're drawn for, one drawn for another drawn again.  The
others' text isn't touched, so a cursor there stays.  Above them a blank
line, of no part, as the pulse's pane has."
  (let ((inhibit-read-only t)
        (before agent-workspace--flow-pane-drawn)
        (drawn nil))
    (goto-char (point-min))
    (if (or (eobp) (get-text-property (point) 'agent-workspace-flow-part))
        (insert "\n")
      (forward-line 1))
    (cl-flet ((cut ()
                (delete-region (point) (next-single-property-change (point) 'agent-workspace-flow-part nil (point-max)))
                (pop before)))
      (pcase-dolist (`(,key . ,content) parts)
        ;; Those before it that are no more.
        (while (and before (not (eq (caar before) key)) (assq key before))
          (cut))
        (let ((part (list key look content)))
          (if (and before (equal-including-properties (car before) part))
              (progn (goto-char (next-single-property-change (point) 'agent-workspace-flow-part nil (point-max)))
                     (pop before))
            (let ((text (agent-workspace--flow-pane-text key content ctx)))
              (when (eq (caar before) key)
                (cut))
              (insert text)))
          (push part drawn)))
      (while before
        (cut)))
    (setq agent-workspace--flow-pane-drawn (nreverse drawn))))

(defun agent-workspace--flow-pane-where (pos)
  "Where POS is in the flow's pane, to find it again once drawn again.
\(PART SPOT LINE COLUMN), LINE in its part."
  (save-excursion
    (goto-char pos)
    (let ((part (get-text-property (point) 'agent-workspace-flow-part)))
      (list part (get-text-property (point) 'agent-workspace-flow-spot)
            (count-lines (or (text-property-any (point-min) (point-max) 'agent-workspace-flow-part part) (point-min))
                         (line-beginning-position))
            (- (point) (line-beginning-position))))))

(defun agent-workspace--flow-pane-found (where)
  "The position of WHERE (`agent-workspace--flow-pane-where'), drawn again.
On the same issue or box of its part, if it's there still; else on the
same line of the part; the start, that part gone."
  (pcase-let ((`(,part ,spot ,line ,column) where))
    (if-let* ((start (and part (text-property-any (point-min) (point-max) 'agent-workspace-flow-part part))))
        (save-excursion
          (let* ((end (next-single-property-change start 'agent-workspace-flow-part nil (point-max)))
                 (at (and spot (cl-loop for pos = start then (next-single-property-change
                                                              pos 'agent-workspace-flow-spot nil end)
                                        while (< pos end)
                                        when (equal (get-text-property pos 'agent-workspace-flow-spot) spot)
                                        return pos))))
            (cond ((not at) (goto-char start) (forward-line line))
                  ;; Several on the row of buttons: at its start.
                  ((eq part 'buttons) (goto-char at) (setq column nil))
                  (t (goto-char at) (forward-line 0)))
            (if column
                (min (+ (point) column) (line-end-position) (1- end))
              (point))))
      (point-min))))

(defun agent-workspace--flow-pane-draw (buffer)
  "BUFFER's flow (its pane's) drawn, if a window shows it: what changed.
From its figures as last worked out, in its window's width; the cursor
kept on its issue or box, and on its row of the window.  At its top, it
stays there: what comes to wait for you shows."
  (with-current-buffer buffer
    (when-let* ((window (get-buffer-window buffer t)))
      (agent-workspace--in-drawing-frame
        (let* ((project agent-workspace--flow-pane-of)
               (ctx (agent-workspace--pulse-context window))
               (look (list (plist-get ctx :width) (plist-get ctx :graphic)))
               (folded (gethash project agent-workspace--flow-pane-folded))
               (figures (agent-workspace--flow-pane-figures-of project))
               (ctx (append (list :viewport (agent-workspace--flow-pane-chart-context project figures)) ctx))
               (parts (agent-workspace--flow-pane-parts
                       figures folded
                       (agent-workspace-agents project) (agent-workspace--reader-prefix project)
                       (and (plist-get ctx :graphic) (agent-workspace--flow-pane-chart-lines window))
                       (agent-workspace--flow-pane-scaling project folded (plist-get ctx :width))
                       (agent-workspace--flow-pane-coordinator project folded (agent-workspace--reader-prefix project)
                                                               (plist-get ctx :width)))))
          (unless (equal-including-properties (mapcar (pcase-lambda (`(,key . ,content)) (list key look content)) parts)
                                              agent-workspace--flow-pane-drawn)
            (let* ((point (window-point window))
                   ;; At first, in a graphical frame: on the chart, its keys there.
                   (chart (and (not agent-workspace--flow-pane-drawn) (plist-get ctx :graphic)))
                   (where (agent-workspace--flow-pane-where point))
                   (top (= (window-start window) (point-min)))
                   ;; The chart scrolled partly out: a line higher than others.
                   (scrolled (and (eq (get-text-property (window-start window) 'agent-workspace-flow-part) 'graph)
                                  (window-vscroll window t)))
                   (above (count-lines (min point (window-start window)) (save-excursion (goto-char point) (pos-bol)))))
              (agent-workspace--flow-pane-put parts look ctx)
              (goto-char (cond (chart (or (text-property-any (point-min) (point-max) 'agent-workspace-flow-part 'graph)
                                          (point-min)))
                               ((= point (point-min)) (point-min))
                               (t (agent-workspace--flow-pane-found where))))
              (set-window-point window (point))
              (set-window-start window (if top (point-min) (save-excursion (forward-line (- above)) (point))) t)
              ;; Unless it's lower than that now (the window's less high).
              (when (and scrolled
                         (< scrolled (* (agent-workspace--flow-pane-chart-lines window) (window-font-height window)))
                         (eq (get-text-property (window-start window) 'agent-workspace-flow-part) 'graph))
                (set-window-vscroll window scrolled t)))))))))

(defun agent-workspace--flow-pane-draw-soon (buffer)
  "BUFFER's flow (its pane's) worked out and drawn again in a moment:
once for a few histories coming in.  The issue list too, if how long one
waits for you is known now."
  (with-current-buffer buffer
    (unless (timerp agent-workspace--flow-pane-soon)
      (setq agent-workspace--flow-pane-soon
            (run-at-time 0.3 nil (lambda ()
                                   (when (buffer-live-p buffer)
                                     (with-current-buffer buffer
                                       (setq agent-workspace--flow-pane-soon nil))
                                     (when-let* ((app (agent-workspace--app
                                                       (buffer-local-value 'agent-workspace--flow-pane-of buffer))))
                                       (agent-workspace--flow-pane-redraw app)
                                       (agent-workspace--issues-yours-look
                                        (agent-workspace--issues-buffer (agent-workspace--app-project app)))))))))))

;; ====== DRAWN AGAIN ======

(defun agent-workspace--flow-pane-next (figures agents &optional going)
  "Seconds until a time FIGURES' pane shows changes, or nil if none can.
Its minutes rounded, as `agent-workspace--pulse-duration' says them, those
of GOING too, what else has a :since: the steps the coordinator does, what
it asked you; or a stall of AGENTS' work."
  (let ((now (plist-get figures :now)))
    (when-let* ((next (delq nil (cons (agent-workspace--stalls-next agents now)
                                      (mapcar (lambda (row)
                                                (when-let* ((since (plist-get row :since)))
                                                  (- 60 (mod (- now since 30) 60))))
                                              (append going (plist-get figures :rows)))))))
      (max 1 (apply #'min next)))))

(defun agent-workspace--flow-pane-schedule (app pane)
  "APP's flow drawn again as a time it shows changes, PANE its pane's.
While its pane is shown: its bar's one time, the longest wait's, is
drawn with the app.  The timer before dropped."
  (with-current-buffer pane
    (when (timerp agent-workspace--flow-pane-timer)
      (cancel-timer agent-workspace--flow-pane-timer))
    (setq agent-workspace--flow-pane-timer
          (when-let* (((get-buffer-window pane (agent-workspace--app-frame app)))
                      (next (agent-workspace--flow-pane-next agent-workspace--flow-pane-kept
                                                             (agent-workspace-agents (agent-workspace--app-project app))
                                                             (append
                                                              (agent-workspace-steps-going (agent-workspace--app-project app))
                                                              (mapcar (lambda (question)
                                                                        (list :since (plist-get question :asked)))
                                                                      (agent-workspace-questions
                                                                       (agent-workspace--app-project app)))))))
            (run-at-time next nil
                         (lambda ()
                           (when (buffer-live-p pane)
                             (with-current-buffer pane
                               (setq agent-workspace--flow-pane-timer nil))
                             (agent-workspace--flow-pane-redraw app))))))))

(defun agent-workspace--flow-pane-redraw (app)
  "APP's flow's figures worked out again, drawn again where it's shown.
Its bar, its pane's header line and its pane (what changed of it); again
as a time it shows changes.  Called as APP is drawn again (app.el's
`agent-workspace--redraw')."
  (when-let* ((project (agent-workspace--app-project app))
              ((agent-workspace--shown-p app))
              ((agent-workspace--flow-pane-on-p project))
              (pane (agent-workspace--flow-pane-buffer project)))
    (agent-workspace--flow-pane-figures-of project t)
    (agent-workspace--flow-pane-schedule app pane)
    (with-current-buffer pane
      (setq agent-workspace--flow-pane-header nil))
    (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
      (let ((buffer (window-buffer window)))
        (cond ((eq buffer pane)
               (agent-workspace--flow-pane-draw pane)
               (force-mode-line-update))
              ((equal (buffer-local-value 'agent-workspace--flow-pane-of buffer) (agent-workspace--root project))
               (agent-workspace--bar-draw window)))))))

(defun agent-workspace--flow-pane-log-read (project)
  "PROJECT's crew's log all read: its flow drawn again.
Its steps' parts done are in it, and what the coordinator and scaling did."
  (agent-workspace--flow-pane-did-again project)
  (when-let* ((app (agent-workspace--app project)))
    (agent-workspace--flow-pane-redraw app)))

(defun agent-workspace--flow-pane-did-again (project)
  "What scaling and the coordinator did in PROJECT read again as it's next shown."
  (when-let* ((pane (agent-workspace--flow-pane-find project 'agent-workspace-flow-mode)))
    (with-current-buffer pane
      (setq agent-workspace--flow-pane-did 'unread
            agent-workspace--flow-pane-coordinator-did 'unread))))

(defun agent-workspace--flow-pane-coordinator-changed (project)
  "PROJECT's coordinator did something, or waits for another thing.
Its flow, its bar too, drawn again in a moment, once for several.  Nothing
if it was never shown."
  (when-let* ((pane (agent-workspace--flow-pane-find project 'agent-workspace-flow-mode)))
    (with-current-buffer pane
      (setq agent-workspace--flow-pane-coordinator-did 'unread))
    (agent-workspace--flow-pane-draw-soon pane)))

(defun agent-workspace--flow-pane-scaling-looked (project)
  "PROJECT's scaling looked, or a setting of its changed: its flow drawn again.
The stage tiled again if its bar came or went (scaling turned on or off, no
flows).  Nothing drawn while its app isn't shown."
  (agent-workspace--flow-pane-did-again project)
  (when-let* ((app (agent-workspace--app project))
              ((not agent-workspace--closing))
              ((agent-workspace--shown-p app)))
    (with-selected-frame (agent-workspace--app-frame app)
      (unless (equal (agent-workspace--plan app) (agent-workspace--app-plan app))
        (agent-workspace--retile app))
      (agent-workspace--flow-pane-redraw app))))

(defun agent-workspace--flow-pane-fetched-h (project data)
  "PROJECT's issues just fetched (DATA): its flow drawn again, or its bar put up.
The histories it lacks read, those of what waits for you in a project without
flows too.  The stage tiled again if its bar came or
went (the first flow's file made, the last one's gone).  In
`agent-workspace-issues-fetched-functions'."
  (when-let* (((not (plist-get data :error)))
              (app (agent-workspace--app project))
              ((agent-workspace--shown-p app)))
    (unless (equal (agent-workspace--plan app) (agent-workspace--app-plan app))
      (with-selected-frame (agent-workspace--app-frame app)
        (agent-workspace--retile app)))
    (let ((on (agent-workspace--flow-pane-on-p project)))
      ;; Read first: an issue being read again stays where it was.
      (when (or on (plist-get data :yours))
        (agent-workspace--flow-pane-read (agent-workspace--flow-pane-buffer project)))
      (when on
        (agent-workspace--flow-pane-redraw app)))))

;; ====== ON THE STAGE ======

(defun agent-workspace--flow-pane-show (window project open)
  "PROJECT's flow in WINDOW, on its stage (`agent-workspace--stack').
OPEN: its pane, its line its header line; else its bar.  The histories it
lacks read, its figures worked out anew: what changed while the app wasn't
shown too."
  (let ((buffer (agent-workspace--flow-pane-buffer project)))
    (agent-workspace--flow-pane-read buffer)
    (agent-workspace--flow-pane-figures-of project t)
    (set-window-dedicated-p window nil)
    (set-window-parameter window 'agent-workspace-side nil)
    (set-window-display-table window nil)
    (dolist (parameter '(mode-line-format tab-line-format))
      (set-window-parameter window parameter 'none))
    (set-window-fringes window 0 0)
    (set-window-margins window 0 0)
    (if (not open)
        (progn (set-window-buffer window (agent-workspace--flow-pane-bar-buffer project))
               (set-window-parameter window 'header-line-format 'none)
               (agent-workspace--bar-draw window))
      (set-window-buffer window buffer)
      (set-window-parameter window 'header-line-format '(:eval (agent-workspace--flow-pane-header-line)))
      (agent-workspace--flow-pane-draw buffer))))

(defun agent-workspace--flow-pane-open (app &optional go)
  "APP's flow's pane opened on its stage, every other pane folded.
The stage shown if something was in its place (the Activity panel full
size, the branches, an issue).  GO: the cursor in its pane."
  (let ((project (agent-workspace--app-project app)))
    (unless (agent-workspace--flow-pane-on-p project)
      (user-error "No flows in %s, and scaling is off" agent-workspace-flows-directory))
    (agent-workspace--fold-panels app)
    (puthash app t agent-workspace--flow-pane-opened)
    (setf (agent-workspace--app-open app) nil)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
      (if (eq (agent-workspace--app-view app) 'stage)
          (agent-workspace--retile app)
        (setf (agent-workspace--app-view app) 'stage)
        (agent-workspace-layout app))
      (agent-workspace--redraw app)
      (when-let* ((go)
                  (window (get-buffer-window (agent-workspace--flow-pane-buffer project))))
        (select-window window)))))

(defun agent-workspace--flow-pane-toggle (app)
  "APP's flow's pane opened (the cursor in it), or folded (every pane folded)."
  (if (not (agent-workspace--flow-pane-open-p app))
      (agent-workspace--flow-pane-open app (not (derived-mode-p 'agent-workspace-issues-mode)))
    (let ((project (agent-workspace--app-project app)))
      (remhash app agent-workspace--flow-pane-opened)
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
      (agent-workspace--retile app)
      (when-let* ((window (get-buffer-window (agent-workspace--flow-pane-bar-buffer project))))
        (select-window window)))))

;; ====== ITS KEYS ======

(defun agent-workspace--flow-pane-agent (project name)
  "NAME, the agent of a row of PROJECT's flow's pane, selected: its pane.
One that left the crew, or none (nil: a limit, say): said."
  (cond ((not name) (message "This line is about no agent"))
        ((agent-workspace-agent name project)
         (agent-workspace-select (agent-workspace-agent name project) t))
        (t (message "%s left the crew" name))))

(defun agent-workspace--flow-pane-question (project id)
  "The coordinator's question ID in PROJECT's Activity panel, the cursor on it.
Where it's answered.  The feed's filter off if it hides it.  Said if it's
closed."
  (unless (agent-workspace-question id)
    (user-error "That question is closed"))
  (let* ((feed (agent-workspace--room-feed project))
         (its (lambda (entry) (equal (plist-get entry :question) id)))
         (entry (seq-find its (buffer-local-value 'agent-workspace--room-entries feed))))
    (with-current-buffer feed
      (when (and entry (not (agent-workspace--room-shown-p entry agent-workspace--room-filter)))
        (agent-workspace-room-filter nil)))
    (agent-workspace--activity-pane-open (agent-workspace--app project) t)
    (with-current-buffer feed
      (if-let* ((at (and entry (text-property-any (point-min) (point-max) 'agent-workspace-entry entry))))
          (progn (goto-char at)
                 (when-let* ((window (get-buffer-window feed)))
                   (set-window-point window at)))
        (message "The question is no longer in the feed")))))

(defun agent-workspace--flow-pane-answer (id label)
  "The coordinator's question ID answered with LABEL, one of its answers'.
As its button in the Activity panel does; why it isn't done, said."
  (agent-workspace-question-answer id label (lambda (why) (when why (message "\"%s\" not done: %s" label why)))))

(defun agent-workspace--flow-pane-fold (project what)
  "WHAT in PROJECT's flow folded, or unfolded if it is; drawn again.
A flow's name, `outside': the issues in no flow, `coordinator': what the
coordinator did, `scaling-settings': scaling's settings, or `scaling': what
scaling did."
  (let* ((root (agent-workspace--root project))
         (folded (gethash root agent-workspace--flow-pane-folded)))
    (puthash root (if (member what folded) (remove what folded) (cons what folded))
             agent-workspace--flow-pane-folded)
    (agent-workspace--flow-pane-draw (agent-workspace--flow-pane-buffer project))))

(defun agent-workspace--flow-pane-file (file line)
  "FILE, a flow's, opened at its LINE, in another window."
  (unless (file-exists-p file)
    (user-error "No %s any more" (abbreviate-file-name file)))
  (pop-to-buffer (find-file-noselect file))
  (goto-char (point-min))
  (forward-line (1- line)))

(defun agent-workspace--flow-pane-act (project spot)
  "Do what RET or a click on SPOT does in PROJECT's flow's pane.
SPOT as `agent-workspace--flow-pane-spot' has it; nil: a user error."
  (pcase spot
    (`(issue ,id . ,_) (agent-workspace--reader-show-section project id 'flow))
    (`(chain ,id) (agent-workspace--reader-show-section project id 'chain))
    (`(fold ,what) (agent-workspace--flow-pane-fold project what))
    (`(file ,file ,line) (agent-workspace--flow-pane-file file line))
    (`(agent ,name ,_) (agent-workspace--flow-pane-agent project name))
    (`(question ,id) (agent-workspace--flow-pane-question project id))
    (`(answer ,id ,label) (agent-workspace--flow-pane-answer id label))
    (_ (user-error "No issue or flow here"))))

(defun agent-workspace-flow-visit ()
  "The issue at point read, at its Flow section; on a box, it's folded.
A flow's box or its button, the line of the issues in no flow, that of
what the coordinator did, of scaling's settings or of what it did: folded,
or unfolded if it is.  On the issue one came from, the whole chain.  What a
check of the flows found: its file opened, at its line.  A row of
scaling's, or an agent's name in one of the coordinator's: its agent's
pane.  A question of the coordinator's: its line in the Activity panel; one
of its answers: answered so (RET, a click, in the flow's pane)."
  (interactive)
  (agent-workspace--flow-pane-act (or agent-workspace--flow-pane-of (user-error "Not in the flow's pane"))
                                  (get-text-property (point) 'agent-workspace-flow-spot)))

(defun agent-workspace-flow-chain ()
  "The issue at point read at its Chain section (o, in the flow's pane):
the issues its work came from, and those it led to."
  (interactive)
  (pcase (get-text-property (point) 'agent-workspace-flow-spot)
    (`(,(or 'issue 'chain) ,id . ,_)
     (agent-workspace--reader-show-section (or agent-workspace--flow-pane-of (user-error "Not in the flow's pane"))
                                           id 'chain))
    (_ (user-error "No issue here"))))

(defun agent-workspace-flow-click (event)
  "A click (EVENT) on an issue or a box in the flow's pane: as RET there."
  (interactive "e")
  (posn-set-point (event-start event))
  (agent-workspace-flow-visit))

(defun agent-workspace-flow-refresh ()
  "The flow read again: its issues, and their histories (gr in its pane)."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (with-current-buffer (agent-workspace--flow-pane-buffer project)
      (clrhash agent-workspace--flow-pane-history)
      (clrhash (agent-workspace--flow-pane-sources)))
    (agent-workspace--issues-refresh project)))

(provide 'agent-workspace-flow-pane)

;;; agent-workspace-flow-pane.el ends here
