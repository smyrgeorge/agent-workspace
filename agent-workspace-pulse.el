;;; agent-workspace-pulse.el --- The crew's pulse: how its work flows  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-5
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

;; The crew's pulse: how the crew does as a whole, and where its work
;; waits, for a crew too big for its bars and the minimap to tell.
;;
;; A bar on the stage after every agent's, always in view: the stage's last
;; row when the bars are more than fit (stage.el).  "∑ pulse", an icon and
;; no avatar: folded, the issues closed today, the median time from claimed
;; to closed (the last 7 days), the agents working, napping and with a hand
;; raised, what the agents cost today (if it fits); on its right, in the
;; warning colour, the worst stall (stalls.el: the agent whose work has
;; moved least for longest), then the worst bottleneck (the role whose
;; ready issues wait longest while none of its agents is free, and when
;; they clear), both if they fit, else the stall alone: it needs you sooner.
;; RET, TAB or a click opens its pane in place, as an agent's, the bars
;; above it; s from anywhere in the app.  It isn't an agent: the keys that
;; act on one say so on it (app.el's `agent-workspace--current'); j and k
;; on the bars reach it, M-] and M-[ skip it.
;;
;; Its pane, drawn with Agent UI's components: the figures (closed today
;; and over 7 days, the busiest day, claimed → closed and filed → closed,
;; their median and p90), the agents stalled (each its issue, what it's on,
;; for how long), the flow by role (its agents busy of all, its
;; issues ready, in progress and closed today, its median, its oldest
;; waiting since it became ready, when its issues clear at its pace, with
;; one more agent too; a row for you: the hands raised, the
;; longest waiting), the agents (one a row, those that need you first:
;; its role, its state in words, its issue, how long it has been in its
;; state by the crew's log, the issues it closed and what it cost today,
;; its loop), waiting on you (the hands raised, how long they
;; waited for an answer, the longest waiting now), who did what hour by
;; hour (working, waiting on you, idle, closed), the issues closed a day
;; over the last 14, the tokens and cost by role, per issue and per day,
;; and the issues sent back to a role that had them before (their labels
;; going back, in bd's history) over the last 7.
;;
;; From bd alone, in the background, never holding Emacs: the issue list's
;; fetch (issues.el, as it opens, gr, after an agent's bd command, when
;; .beads changes) and with it the issues closed over 14 days (bd list,
;; again when one more closed or the day changed); bd history of the ready
;; issues of a role (when each became ready) while its app is shown, and
;; of the issues changed in the last 7 days while its pane is, each read
;; again only once it changed.  The agents' states from the crew, a
;; hand's time as it's raised, their stalls (stalls.el), worked out again
;; as the next one starts or a stall's minutes change (a timer, while its
;; app is shown; its pane shown, as an agent's time in its state changes
;; too).  Their hours, hands, usage and times in their states from the
;; crew's log (log.el), what bd doesn't know.  `agent-workspace-pulse'
;; nil: no pulse.
;;
;; Shown elsewhere (a package's, its app not shown): its figures as its
;; pane has them, `agent-workspace-pulse-figures'; the histories its pane
;; reads, read for it, `agent-workspace-pulse-read'.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'svg)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)
(require 'agent-workspace-stage)
(require 'agent-workspace-issues)
(require 'agent-workspace-reader)
(require 'agent-workspace-log)
(require 'agent-workspace-stalls)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-label-role "agent-workspace-handover")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace--favourites "agent-workspace-favourites")
(declare-function agent-workspace--stage-ordered "agent-workspace-favourites")
(defvar agent-workspace--roles-checked)

(declare-function agent-ui-render "agent-ui-core")
(declare-function agent-ui-context "agent-ui-core")
(declare-function agent-ui-window-columns "agent-ui-core")
(declare-function agent-ui-even-glyphs "agent-ui-core")
(declare-function agent-ui-svg-image "agent-ui-core")
(declare-function agent-ui-color "agent-ui-core")
(declare-function agent-ui-background "agent-ui-core")

;; ====== VARIABLES ======

(defcustom agent-workspace-pulse t
  "Non-nil: a crew's app shows its pulse, a bar on the stage, last.

Non-nil: a crew's app shows its pulse, a bar on the stage after every
agent's (its last row when they're more than fit): the issues closed
today, the median time from claimed to closed, the agents working,
napping and with a hand raised, the worst bottleneck.  RET, TAB or s
opens its pane: the crew's metrics.  nil: no pulse.  Set with `setopt'
or Customize while an app runs, it's laid out again at once."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'agent-workspace--pulse-relayout-all)
           (agent-workspace--pulse-relayout-all)))
  :group 'agent-workspace)

(defconst agent-workspace--pulse-days 14
  "The days the pulse's chart shows, today the last: closed a day.")

(defconst agent-workspace--pulse-week 7
  "The days its figures, medians and issues sent back count, today the last.")

(defconst agent-workspace--pulse-free '(desk done nap)
  "An agent's states in which it's free to take an issue.")

(defconst agent-workspace--pulse-busy '(working hand waiting stuck)
  "An agent's states in which it's busy (its others: free, or not there).")

(defconst agent-workspace--pulse-at-once 3
  "The bd history commands the pulse runs at once.")

(defconst agent-workspace--pulse-paced 3
  "The issues a role claimed and closed over the week, at least, for its pace.
Fewer: the pulse doesn't say when its queue clears.")

(defconst agent-workspace--pulse-help
  "The crew's pulse: RET, TAB or a click opens it (s, anywhere in the app)"
  "What the pulse's line says on hover, where its parts say nothing else.")

(defvar agent-workspace-pulse-mode-map (make-sparse-keymap)
  "Keys in the pulse's pane (set in agent-workspace-keys.el).")

(defvar agent-workspace--pulse-hands (make-hash-table :test #'eq :weakness 'key)
  "When each agent's hand was raised: an agent to a `float-time'.")

;; In the pulse's pane's buffer: its data, its bar's too.
(defvar-local agent-workspace--pulse-closed nil
  "In the pulse's pane: the issues closed over its days, as last fetched.
Plists (`agent-workspace--pulse-closed-plist'); nil before they've come.")
(defvar-local agent-workspace--pulse-closed-day nil
  "In the pulse's pane: the day its closed issues were fetched, \"2026-12-18\".")
(defvar-local agent-workspace--pulse-fetch nil
  "In the pulse's pane: its bd list running, or nil.")
(defvar-local agent-workspace--pulse-again nil
  "In the pulse's pane: a fetch asked for while one ran: done once it's over.")
(defvar-local agent-workspace--pulse-history nil
  "In the pulse's pane: the issues' histories read, a table:
an issue's id to a plist: :updated, when it last changed as bd writes it
\(read again once it's another); :returns, its work sent back
\(`agent-workspace--pulse-returns'); :ready, when it became ready
\(`agent-workspace--pulse-readiness').")
(defvar-local agent-workspace--pulse-queue nil
  "In the pulse's pane: the histories to read, ((ID . UPDATED)...).")
(defvar-local agent-workspace--pulse-reading nil
  "In the pulse's pane: its bd history commands not called back yet.
Each until its callback runs: one that ended may not have been yet.")
(defvar-local agent-workspace--pulse-total 0
  "In the pulse's pane: the histories this reading has to read, all told.")
(defvar-local agent-workspace--pulse-all nil
  "In the pulse's pane: t while `agent-workspace-pulse-read' reads.
Every history it lacks read, its app shown or not, its pane folded or not.
`ready' while `agent-workspace--pulse-read-ready' does: as t, but with its
pane folded the ready issues' alone.")
(defvar-local agent-workspace--pulse-waiters nil
  "In the pulse's pane: what to call once its histories are in.
\((FUNCTION . N)...), N how many came in since it was asked for, the
newest first (`agent-workspace-pulse-read').")
(defvar-local agent-workspace--pulse-kept nil
  "In the pulse's pane: its figures as last worked out, its bar's too.
See the function `agent-workspace--pulse-figures'.")
(defvar-local agent-workspace--pulse-drawn nil
  "In the pulse's pane: what it shows, (WIDTH GRAPHIC COMPONENTS):
drawn again only when that changes.")
(defvar-local agent-workspace--pulse-header nil
  "In the pulse's pane: its header line as made, (WIDTH . TEXT).")
(defvar-local agent-workspace--pulse-soon nil
  "In the pulse's pane: its drawing to come (a timer), histories coming in.")
(defvar-local agent-workspace--pulse-timer nil
  "In the pulse's pane: its drawing to come as what it shows changes.
A timer: as its stalls change, or (its pane shown) an agent's time in
its state.")

;; ====== ITS BUFFERS ======

(define-derived-mode agent-workspace-pulse-mode special-mode "Pulse"
  "The crew's pulse: its metrics, in its pane on the stage."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil)
  (add-hook 'kill-buffer-hook #'agent-workspace--pulse-killed-h nil t))

(defun agent-workspace--pulse-killed-h ()
  "The pulse's pane killed (C-x k, any `kill-buffer'): folded as TAB folds it.
The cursor, if it was in it, on its bar.  Nothing while its app closes,
or it's folded.  Its timer dropped.  In its `kill-buffer-hook'."
  (when (timerp agent-workspace--pulse-timer)
    (cancel-timer agent-workspace--pulse-timer))
  (when-let* ((app (agent-workspace--app agent-workspace--pulse-of))
              ((agent-workspace--pulse-open-p app))
              (project (agent-workspace--app-project app)))
    (remhash app agent-workspace--pulse-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (agent-workspace--view-killed app (agent-workspace--pulse-bar-buffer project))))

(defun agent-workspace--pulse-find (project mode)
  "PROJECT's pulse's buffer in MODE (its pane's or its bar's), if it's made."
  (let ((root (agent-workspace--root project)))
    (seq-find (lambda (buffer)
                (and (equal (buffer-local-value 'agent-workspace--pulse-of buffer) root)
                     (eq (buffer-local-value 'major-mode buffer) mode)))
              (agent-workspace--app-buffers project))))

(defun agent-workspace--pulse-buffer (project)
  "PROJECT's pulse's pane (made the first time): its data too."
  (or (agent-workspace--pulse-find project 'agent-workspace-pulse-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format "*pulse · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-pulse-mode)
          (setq agent-workspace--pulse-of root
                default-directory root
                agent-workspace--pulse-history (make-hash-table :test #'equal))
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--pulse-bar-buffer (project)
  "PROJECT's pulse's bar (made the first time): a bar, its keys a bar's."
  (or (agent-workspace--pulse-find project 'agent-workspace-bar-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format " *bar · pulse · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-bar-mode)
          (setq agent-workspace--pulse-of root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--pulse-shown (project)
  "PROJECT's pulse's pane, if a window of its app shows it."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (buffer (agent-workspace--pulse-find project 'agent-workspace-pulse-mode))
              ((get-buffer-window buffer (agent-workspace--app-frame app))))
    buffer))

;; ====== ITS DATA ======

(defun agent-workspace--pulse-closed-plist (alist)
  "BD's ALIST of a closed issue as the pulse keeps it: a plist.
:id, :title, :labels, :assignee; :created, :started (claimed), :closed,
`float-time's (nil when it has none); :updated, as bd writes it."
  (list :id (alist-get 'id alist) :title (or (alist-get 'title alist) "")
        :labels (alist-get 'labels alist) :assignee (alist-get 'assignee alist)
        :created (agent-workspace--reader-time (alist-get 'created_at alist))
        :started (agent-workspace--reader-time (alist-get 'started_at alist))
        :closed (agent-workspace--reader-time (alist-get 'closed_at alist))
        :updated (alist-get 'updated_at alist)))

(defun agent-workspace--pulse-day (time)
  "TIME's day (a `float-time', nil now), here: \"2026-12-18\"."
  (format-time-string "%Y-%m-%d" time))

(defun agent-workspace--pulse-days-to (now n)
  "The N days to NOW's, oldest first: ((DAY . NOON)...).
DAY as `agent-workspace--pulse-day' writes it, NOON its noon, a
`float-time'.  3 days to the 18th: the 16th, the 17th, the 18th."
  (let ((today (decode-time now)))
    (cl-loop for back from (1- n) downto 0
             collect (let ((noon (float-time (encode-time (list 0 0 12 (- (nth 3 today) back) (nth 4 today)
                                                                (nth 5 today) nil -1 nil)))))
                       (cons (agent-workspace--pulse-day noon) noon)))))

(defun agent-workspace--pulse-fetch (buffer)
  "The issues closed over the pulse's days fetched again, BUFFER its pane's:
bd, in the background; then drawn.  Asked while a fetch runs, once it's
done.  bd failing, what it had kept."
  (with-current-buffer buffer
    (if (process-live-p agent-workspace--pulse-fetch)
        (setq agent-workspace--pulse-again t)
      (let ((project agent-workspace--pulse-of)
            (day (agent-workspace--pulse-day nil)))
        (setq agent-workspace--pulse-again nil
              agent-workspace--pulse-fetch
              (agent-workspace--bd
               project
               ;; A day more than its days: bd's day may be another time zone's.
               (list "list" "--json" "--brief" "--status" "closed" "--closed-after"
                     (car (car (agent-workspace--pulse-days-to (float-time) (1+ agent-workspace--pulse-days))))
                     "--limit" "0")
               (lambda (json)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq agent-workspace--pulse-fetch nil)
                     (unless (eq json 'error)
                       (setq agent-workspace--pulse-closed (mapcar #'agent-workspace--pulse-closed-plist json)
                             agent-workspace--pulse-closed-day day))
                     (if agent-workspace--pulse-again
                         (agent-workspace--pulse-fetch buffer)
                       (agent-workspace--pulse-changed project)))))))))))

(defun agent-workspace--pulse-stale-p (buffer data)
  "Non-nil if BUFFER's closed issues (the pulse's pane's) need fetching again:
none yet, fetched another day, or DATA (the issues just fetched) has one
done today they lack."
  (with-current-buffer buffer
    (or (not (equal agent-workspace--pulse-closed-day (agent-workspace--pulse-day nil)))
        (let ((ids (make-hash-table :test #'equal)))
          (dolist (issue agent-workspace--pulse-closed)
            (puthash (plist-get issue :id) t ids))
          (seq-some (lambda (issue) (not (gethash (plist-get issue :id) ids))) (plist-get data :done))))))

(defun agent-workspace--pulse-fetched-h (project data)
  "PROJECT's issues just fetched (DATA): its pulse drawn again.
Its issues closed over its days fetched again if one more closed (or the
day changed).  In `agent-workspace-issues-fetched-functions'."
  (when-let* (((not (plist-get data :error)))
              ((agent-workspace--app project))
              ((agent-workspace--pulse-on-p project)))
    (let ((buffer (agent-workspace--pulse-buffer project)))
      (when (agent-workspace--pulse-stale-p buffer data)
        (agent-workspace--pulse-fetch buffer))
      (agent-workspace--pulse-changed project))))

(defun agent-workspace--pulse-state-h (agent old new)
  "AGENT's state changed from OLD to NEW: when its hand was raised kept.
In `agent-workspace-state-change-functions'."
  (cond ((and (eq new 'hand) (not (eq old 'hand)))
         (puthash agent (float-time) agent-workspace--pulse-hands))
        ((eq old 'hand) (remhash agent agent-workspace--pulse-hands))))

;; ====== SENT BACK ======

(defun agent-workspace--pulse-returns (project events)
  "The times an issue's work went back to a role that had it before.
From EVENTS (bd history's, the issue's): ((TIME FROM TO)...), oldest
first, TIME a `float-time', FROM the role it was with, TO the role whose
label it was given again (a label of PROJECT's roles').  Labels build,
then review, then build again: one, from reviewer to builder."
  (let (roles returns)
    (dolist (event (agent-workspace--reader-by-time events))
      (when-let* ((comment (alist-get 'comment event))
                  ((stringp comment))
                  ((string-match "\\`Added label: \\(.+\\)\\'" comment))
                  (role (agent-workspace-label-role project (match-string 1 comment)))
                  ((not (equal role (car roles)))))
        (when (member role roles)
          (push (list (agent-workspace--reader-time (alist-get 'created_at event)) (car roles) role) returns))
        (push role roles)))
    (nreverse returns)))

;; ====== READY SINCE ======

(defun agent-workspace--pulse-new-status (value)
  "The status an event's VALUE (its new value, bd's JSON) sets, or nil.
\"open\" for {\"assignee\":\"\",\"status\":\"open\"} (an agent's issue
released); nil for {\"notes\":\"...\"}."
  (when (and (stringp value) (string-prefix-p "{" value))
    (condition-case nil
        (alist-get 'status (json-parse-string value :object-type 'alist :null-object nil :false-object nil))
      (json-error nil))))

(defun agent-workspace--pulse-readiness (events)
  "What EVENTS (bd history's, an issue's) say of when it became ready.
A plist: :opened, when it was last opened (filed, reopened, its status
set back to open: released by its agent, no longer blocked or deferred),
a `float-time'; :labelled, when each label was last added, ((LABEL .
TIME)...); :unblocked, the blocks dependencies it lost, each the issue
it waited on and when, ((ID . TIME)...).  Filed at 9:00, claimed at
10:00, released at 11:00, a note at 12:00: :opened 11:00."
  (let (opened labelled blockers removed)
    (dolist (event (agent-workspace--reader-by-time events))
      (when-let* ((time (agent-workspace--reader-time (alist-get 'created_at event))))
        (let ((text (or (alist-get 'comment event) (alist-get 'new_value event) "")))
          (pcase (alist-get 'event_type event)
            ((or "created" "reopened") (setq opened time))
            ((or "status_changed" "updated")
             (when (equal (agent-workspace--pulse-new-status text) "open")
               (setq opened time)))
            ("label_added"
             (when (string-match "\\`Added label: \\(.+\\)\\'" text)
               (setf (alist-get (match-string 1 text) labelled nil nil #'equal) time)))
            ;; "Added dependency: ISSUE blocks BLOCKER".
            ("dependency_added"
             (when (string-match "\\`Added dependency: [^ ]+ blocks \\([^ ]+\\)\\'" text)
               (push (match-string 1 text) blockers)))
            ;; Its type unsaid: a blocker's when one was added, whatever the
            ;; order bd lists those of one second in.
            ("dependency_removed"
             (when (string-match "\\`Removed dependency on \\([^ ]+\\)\\'" text)
               (push (cons (match-string 1 text) time) removed)))))))
    (list :opened opened :labelled (nreverse labelled)
          :unblocked (nreverse (seq-filter (lambda (pair) (member (car pair) blockers)) removed)))))

(defun agent-workspace--pulse-ready-since (issue labels closes ready)
  "When ISSUE, a ready one, became ready for its role, a `float-time'.

When ISSUE, a ready one, became ready for its role (LABELS, the role's
labels), a `float-time', nil if nothing says.  The latest of: when it
was last opened (READY's, else when it was filed), a label of LABELS
added (handed on to the role), its blockers closed, a blocker it no
longer waits on dropped before it closed.  READY: what its history
says (`agent-workspace--pulse-readiness'), nil while it's unread;
CLOSES: when each issue closed, a table of ids to `float-time's.

Filed at 9:00, blocked by one closed at 11:00, a note at 12:00: 11:00.
A blocker closed before the pulse's days (not in CLOSES) is older than
what else it knows: left out."
  (let ((times (append
                (list (or (plist-get ready :opened) (agent-workspace--reader-time (plist-get issue :created))))
                (seq-keep (pcase-lambda (`(,label . ,time)) (and (member label labels) time))
                          (plist-get ready :labelled))
                (seq-keep (lambda (id) (gethash id closes)) (plist-get issue :blocks))
                (seq-keep (pcase-lambda (`(,id . ,time))
                            (let ((closed (gethash id closes)))
                              (and (or (not closed) (> closed time)) time)))
                          (plist-get ready :unblocked)))))
    (when-let* ((times (delq nil times)))
      (apply #'max times))))

;; ====== HISTORIES READ ======

(defun agent-workspace--pulse-waiting (data)
  "The ids of DATA's ready issues of a role (DATA: the issues as fetched)."
  (seq-keep (lambda (issue) (and (plist-get issue :role) (plist-get issue :id))) (plist-get data :ready)))

(defun agent-workspace--pulse-to-read (project closed data since)
  "The issues whose history the pulse reads, ((ID . UPDATED)...).
First DATA's ready ones of a role (DATA: the issues as fetched): when
each became ready.  Then those whose history says what was sent back
since SINCE, a `float-time': those of CLOSED (the pulse's) closed
since, and DATA's open ones changed since, each with a label of one of
PROJECT's roles.  UPDATED: when it last changed, as bd writes it."
  (let* ((updated (plist-get data :updated))
         (ready (mapcar (lambda (id) (cons id (or (alist-get id updated nil nil #'equal) "")))
                        (agent-workspace--pulse-waiting data)))
         (open (seq-keep (lambda (issue)
                           (when-let* (((not (eq (plist-get issue :status) 'closed)))
                                       ((not (assoc (plist-get issue :id) ready)))
                                       (changed (alist-get (plist-get issue :id) updated nil nil #'equal))
                                       (time (agent-workspace--reader-time changed))
                                       ((>= time since))
                                       ((agent-workspace--issue-role project (plist-get issue :labels))))
                             (cons (plist-get issue :id) changed)))
                         (plist-get data :issues)))
         (done (seq-keep (lambda (issue)
                           (when (and (plist-get issue :closed) (>= (plist-get issue :closed) since)
                                      (agent-workspace--issue-role project (plist-get issue :labels)))
                             (cons (plist-get issue :id) (or (plist-get issue :updated) ""))))
                         closed)))
    (append ready done open)))

(defun agent-workspace--pulse-read (buffer)
  "The histories BUFFER's pulse (its pane's) lacks read: bd, in the background.
Those of the issues `agent-workspace--pulse-to-read' gives, not read
since they last changed; the others forgotten.  While its app is shown;
its pane folded, the ready issues' alone (see
`agent-workspace--pulse-read-next')."
  (with-current-buffer buffer
    (when-let* ((project agent-workspace--pulse-of)
                (data (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project)))
                ((not (plist-get data :error))))
      (let* ((since (cdr (car (agent-workspace--pulse-days-to (float-time) agent-workspace--pulse-week))))
             ;; From the week's first day's start, not its noon.
             (since (- since (* 12 3600)))
             (issues (agent-workspace--pulse-to-read project agent-workspace--pulse-closed data since))
             (table agent-workspace--pulse-history)
             ;; Being read: not again.
             (reading (mapcar (lambda (process) (process-get process 'agent-workspace-pulse-issue))
                              agent-workspace--pulse-reading)))
        (dolist (id (hash-table-keys table))
          (unless (assoc id issues)
            (remhash id table)))
        (setq agent-workspace--pulse-queue
              (seq-remove (lambda (issue) (or (equal (plist-get (gethash (car issue) table) :updated) (cdr issue))
                                              (member (car issue) reading)))
                          issues))
        (agent-workspace--pulse-read-next buffer)
        ;; What it reads, all told: those it dropped (its pane folded) not.
        (setq agent-workspace--pulse-total (+ (length agent-workspace--pulse-queue)
                                              (length agent-workspace--pulse-reading)))))))

(defun agent-workspace--pulse-read-next (buffer)
  "The next histories in BUFFER's queue (its pulse's pane's) read.
`agent-workspace--pulse-at-once' at once, while its app is shown; each
drawn as it comes (in a moment: once for a few).  Its pane folded, the
ready issues' alone, for its bar's bottleneck: the others dropped from
its queue, read once it's opened.  While `agent-workspace-pulse-read'
reads, all of them, its app shown or not; none left, what it was given
called (`agent-workspace--pulse-read-done')."
  (with-current-buffer buffer
    (when-let* ((project agent-workspace--pulse-of)
                (app (agent-workspace--app project))
                ((or agent-workspace--pulse-all (agent-workspace--shown-p app))))
      (unless (or (eq agent-workspace--pulse-all t) (agent-workspace--pulse-shown project))
        (let ((ready (agent-workspace--pulse-waiting
                      (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project)))))
          (setq agent-workspace--pulse-queue
                (seq-filter (lambda (issue) (member (car issue) ready)) agent-workspace--pulse-queue))))
      (while (and agent-workspace--pulse-queue
                  (< (length agent-workspace--pulse-reading) agent-workspace--pulse-at-once))
        (pcase-let* ((`(,id . ,updated) (pop agent-workspace--pulse-queue))
                     (process nil))
          (setq process
                (agent-workspace--bd
                 project (list "history" id "--events" "--json")
                 (lambda (json)
                   (when (buffer-live-p buffer)
                     (with-current-buffer buffer
                       ;; Read only now, not as its process ends: one
                       ;; ended, its callback still to come, isn't in yet
                       ;; (another's would say all are in).
                       (setq agent-workspace--pulse-reading (delq process agent-workspace--pulse-reading))
                       ;; bd failing (its database locked): read again next time.
                       (unless (eq json 'error)
                         (puthash id (list :updated updated
                                           :returns (agent-workspace--pulse-returns project json)
                                           :ready (agent-workspace--pulse-readiness json))
                                  agent-workspace--pulse-history)
                         (dolist (waiter agent-workspace--pulse-waiters)
                           (cl-incf (cdr waiter))))
                       (agent-workspace--pulse-read-next buffer)
                       (agent-workspace--pulse-draw-soon buffer))))))
          (process-put process 'agent-workspace-pulse-issue id)
          (push process agent-workspace--pulse-reading)))
      (unless (or agent-workspace--pulse-queue agent-workspace--pulse-reading)
        (agent-workspace--pulse-read-done buffer)))))

(defun agent-workspace--pulse-read-done (buffer)
  "BUFFER's histories (its pulse's pane's) all in: what was waiting called.
Each function `agent-workspace-pulse-read' was given, the oldest first,
with how many came in since; one failing said, the others called."
  (with-current-buffer buffer
    (let ((waiters (reverse agent-workspace--pulse-waiters)))
      (setq agent-workspace--pulse-all nil
            agent-workspace--pulse-waiters nil)
      (dolist (waiter waiters)
        (with-demoted-errors "The pulse's histories read, but what was waiting for them failed: %S"
          (funcall (car waiter) (cdr waiter)))))))

(defun agent-workspace--pulse-reading-p (buffer)
  "Non-nil while BUFFER's pulse (its pane's) reads histories.
\(DONE . ALL): how many of this reading's it has read."
  (with-current-buffer buffer
    (let ((left (+ (length agent-workspace--pulse-queue) (length agent-workspace--pulse-reading))))
      (and (> left 0) (cons (max 0 (- agent-workspace--pulse-total left)) agent-workspace--pulse-total)))))

(defun agent-workspace-pulse-read (project &optional callback)
  "The bd histories PROJECT's pulse lacks read now, in the background.

The bd histories PROJECT's pulse lacks read now, in the background, as
its pane reads them while it's shown, but its app shown or not: those
of its ready issues of a role (when each became ready), and of those
closed or changed over its week with a role's label (the work sent
back), each not read since it last changed.  Its figures
\(`agent-workspace-pulse-figures') have them as they come in, their
:reading saying how many are in.  For a package showing the pulse
elsewhere, its app not shown.

CALLBACK, a function, called once they're all in, with how many came
in: 0 if bd failed for each (each read again the next time).  Its app
closed meanwhile, never called.

Non-nil if a reading runs; nil, CALLBACK not called, if none is needed,
or PROJECT has no pulse (`agent-workspace-no-pulse-reason')."
  (unless (agent-workspace-no-pulse-reason project)
    (let ((pane (agent-workspace--pulse-buffer project)))
      (with-current-buffer pane
        (setq agent-workspace--pulse-all t)
        (agent-workspace--pulse-read pane)
        (if (not (agent-workspace--pulse-reading-p pane))
            (setq agent-workspace--pulse-all nil)
          (when callback
            (push (cons callback 0) agent-workspace--pulse-waiters))
          t)))))

(defun agent-workspace--pulse-read-ready (project)
  "The histories of PROJECT's ready issues of a role read, its app shown or not.
Those alone, not read since they last changed, in the background: since
when each is ready.  Nothing without a pulse."
  (unless (agent-workspace-no-pulse-reason project)
    (let ((pane (agent-workspace--pulse-buffer project)))
      (with-current-buffer pane
        (unless agent-workspace--pulse-all
          (setq agent-workspace--pulse-all 'ready))
        (agent-workspace--pulse-read pane)
        (unless (agent-workspace--pulse-reading-p pane)
          (setq agent-workspace--pulse-all nil))))))

;; ====== ITS FIGURES ======

(defun agent-workspace--pulse-percentile (values p)
  "VALUES' quantile P, VALUES numbers, P 0.5 their median; nil for none.
Between the two nearest, as numpy's: (1 2 3 4) at 0.5 is 2.5, at 0.9 3.7."
  (when values
    (let* ((sorted (vconcat (sort (copy-sequence values) #'<)))
           (at (* p (1- (length sorted))))
           (below (floor at))
           (above (min (1+ below) (1- (length sorted)))))
      (+ (aref sorted below) (* (- at below) (- (aref sorted above) (aref sorted below)))))))

(defun agent-workspace--pulse-duration (seconds &optional coarse)
  "SECONDS as the pulse says a time: \"15m\", \"1h 4m\", \"9h\", \"2d 3h\".
Under a minute \"<1m\".  COARSE: its first unit alone, \"1h\", \"2d\"."
  (let ((m (round seconds 60)))
    (cond ((< m 1) "<1m")
          ((< m 60) (format "%dm" m))
          ((< m 1440) (if (or coarse (zerop (% m 60)))
                          (format "%dh" (/ m 60))
                        (format "%dh %dm" (/ m 60) (% m 60))))
          (t (let ((h (/ m 60)))
               (if (or coarse (zerop (% h 24)))
                   (format "%dd" (/ h 24))
                 (format "%dd %dh" (/ h 24) (% h 24))))))))

(defun agent-workspace--pulse-spread (issues from)
  "ISSUES' times from FROM (`:started' or `:created') to closed:
\(MEDIAN . P90) in seconds, or nil if none has both."
  (when-let* ((times (seq-keep (lambda (issue)
                                 (when-let* ((start (plist-get issue from))
                                             (end (plist-get issue :closed)))
                                   (max 0 (- end start))))
                               issues)))
    (cons (agent-workspace--pulse-percentile times 0.5) (agent-workspace--pulse-percentile times 0.9))))

(defun agent-workspace--pulse-clears (issues agents pace)
  "When ISSUES clear with AGENTS on them, each issue taking PACE: seconds.
An agent takes one at a time, so they clear in ISSUES / AGENTS rounds
\(rounded up) of PACE (a role's median claimed → closed, seconds).
4 issues, 18 minutes each: 1 agent, 72 minutes; 2, 36; 3, 36 still."
  (* (ceiling issues agents) pace))

(defun agent-workspace--pulse-estimate (seconds)
  "SECONDS as the pulse forecasts a time: \"~1h 10m\", \"~35m\".
To the nearest 5 minutes, 5 at least: 72 minutes, \"~1h 10m\"."
  (concat "~" (agent-workspace--pulse-duration (* 300 (max 1 (round seconds 300))))))

(defun agent-workspace--pulse-clears-text (row)
  "When ROW's (a role's of the flow) issues clear, in words, or nil.
\"~1h 10m\"; with one more agent too, \"~1h 10m, ~35m with 2\"; none of
its agents running, with one alone, \"~1h 10m with 1\"."
  (when-let* ((parts (delq nil (list (when-let* ((seconds (plist-get row :clears)))
                                       (agent-workspace--pulse-estimate seconds))
                                     (when-let* ((more (plist-get row :clears-with)))
                                       (format "%s with %d" (agent-workspace--pulse-estimate (cdr more))
                                               (car more)))))))
    (string-join parts ", ")))

(defun agent-workspace--pulse-closed-all (closed data)
  "The closed issues the pulse counts: CLOSED (its own, over its days)
and DATA's done today (the issue list's: closed since CLOSED was
fetched), each once."
  (let ((ids (make-hash-table :test #'equal)))
    (dolist (issue closed)
      (puthash (plist-get issue :id) t ids))
    (append closed
            (seq-keep (lambda (issue)
                        (unless (gethash (plist-get issue :id) ids)
                          (list :id (plist-get issue :id) :title (plist-get issue :title)
                                :labels (plist-get issue :labels) :assignee (plist-get issue :assignee)
                                :created (agent-workspace--reader-time (plist-get issue :created))
                                :closed (agent-workspace--reader-time (plist-get issue :closed)))))
                      (plist-get data :done)))))

(defun agent-workspace--pulse-roles (project data agents closed history today week now)
  "The flow by PROJECT's role: a plist each, in its roles' order.
:role its name, :spec its role (its icon, its colour); :members its
AGENTS, :agents and :busy how many, all and busy; :ready,
:working and :done its issues ready, in progress (DATA's, the issue
list's) and closed TODAY (of CLOSED); :median claimed → closed over the
WEEK (its first day); :oldest the seconds its oldest ready issue has
waited by NOW, since it became ready for the role
\(`agent-workspace--pulse-ready-since', from HISTORY, the histories
read); :waiting, non-nil if its ready ones wait with none of its agents
free; :clears, the seconds its ready and in-progress issues take to clear
with its agents running (not asleep, not gone home) at its pace, its
median, nil without `agent-workspace--pulse-paced' issues claimed and
closed over the week (`agent-workspace--pulse-clears'); :clears-with,
\(N . SECONDS) with one more, N agents, if its ready ones wait and it
runs fewer than its max; :running, its agents running, and :pace, both as
these count them; :since, when each ready issue became ready, ((ID .
TIME)...).  A role with none of these left out."
  (let (;; Each issue's role worked out once, not once a role.
        (roles (make-hash-table :test #'eq))
        (closes (make-hash-table :test #'equal)))
    (dolist (issue (append closed (plist-get data :doing)))
      (puthash issue (agent-workspace--issue-role project (plist-get issue :labels)) roles))
    (dolist (issue closed)
      (puthash (plist-get issue :id) (plist-get issue :closed) closes))
    (seq-keep
     (pcase-lambda (`(,role . ,spec))
       (let* ((mine (seq-filter (lambda (agent) (equal (agent-workspace-agent-role agent) role)) agents))
              (states (mapcar #'agent-workspace-agent-state mine))
              (running (seq-count (lambda (state) (not (memq state '(asleep home)))) states))
              (of-role (lambda (issue) (equal (gethash issue roles) role)))
              (ready (seq-filter (lambda (issue) (equal (plist-get issue :role) role)) (plist-get data :ready)))
              (working (seq-count of-role (plist-get data :doing)))
              (done (seq-count (lambda (issue) (and (funcall of-role issue)
                                                    (equal (agent-workspace--pulse-day (plist-get issue :closed)) today)))
                               closed))
              (since (seq-keep (lambda (issue)
                                 (when-let* ((time (agent-workspace--pulse-ready-since
                                                    issue (plist-get spec :labels) closes
                                                    (and history
                                                         (plist-get (gethash (plist-get issue :id) history) :ready)))))
                                   (cons (plist-get issue :id) time)))
                               ready))
              ;; Its pace: those claimed and closed over the week.
              (paced (seq-filter (lambda (issue) (and (funcall of-role issue) (plist-get issue :started)
                                                      (>= (plist-get issue :closed) week)))
                                 closed))
              (median (car (agent-workspace--pulse-spread paced :started)))
              (pace (and (>= (length paced) agent-workspace--pulse-paced) median))
              (left (+ (length ready) working)))
         (when (or mine ready (> working 0) (> done 0))
           (list :role role :spec spec :members mine :agents (length mine)
                 :busy (seq-count (lambda (state) (memq state agent-workspace--pulse-busy)) states)
                 :ready (length ready) :working working :done done
                 :median median
                 :clears (and pace (> left 0) (> running 0) (agent-workspace--pulse-clears left running pace))
                 :clears-with (and pace ready
                                   (< running (or (plist-get spec :max) most-positive-fixnum))
                                   (cons (1+ running) (agent-workspace--pulse-clears left (1+ running) pace)))
                 :running running :pace pace :since since
                 :oldest (and since (max 0 (- now (apply #'min (mapcar #'cdr since)))))
                 :waiting (and ready mine
                               (not (seq-some (lambda (state) (memq state agent-workspace--pulse-free)) states))
                               t)))))
     (agent-workspace-roles project))))

(defun agent-workspace--pulse-crew (agents closed today log now &optional doing)
  "The agents' rows of the pulse's agents table: a plist each.

AGENTS in the stage's order: those that need you first (a hand raised,
stuck), then those working (waiting on their background work too), then
the rest, each group in AGENTS' order.  Each :agent; :issues, the issues
it holds, ((ID . TITLE)...): the one given it, then those of DOING (the
issues in progress) assigned to it, each once; :closed, the ids of
CLOSED (the issues closed) it closed TODAY (its name their assignee);
:seconds, how long it has been in its state by NOW, from LOG (the crew's
log's figures, `agent-workspace--log-figures'; nil while it's read), nil
if it doesn't say; :tokens and :cost, its usage today by LOG, nil if none.

ada at the desk, rex with a hand raised, ken working: rex, ken, ada."
  (let ((logged (plist-get log :agents)))
    (seq-sort-by
     (lambda (row) (pcase (agent-workspace-agent-state (plist-get row :agent))
                     ((or 'hand 'stuck) 0)
                     ((or 'working 'waiting) 1)
                     (_ 2)))
     #'<
     (mapcar (lambda (agent)
               (let* ((name (agent-workspace-agent-name agent))
                      (row (cdr (assoc name logged))))
                 (list :agent agent
                       ;; Those it claimed itself too, beside the one given it.
                       :issues (seq-uniq
                                (append (when-let* ((id (agent-workspace-agent-issue agent)))
                                          (list (cons id (agent-workspace-agent-issue-title agent))))
                                        (seq-keep (lambda (issue)
                                                    (and (equal (plist-get issue :assignee) name)
                                                         (cons (plist-get issue :id) (plist-get issue :title))))
                                                  doing))
                                (lambda (one other) (equal (car one) (car other))))
                       :closed (seq-keep (lambda (issue)
                                           (and (equal (plist-get issue :assignee) name)
                                                (equal (agent-workspace--pulse-day (plist-get issue :closed)) today)
                                                (plist-get issue :id)))
                                         closed)
                       ;; Its log's last state another (not written yet): not said.
                       :seconds (and (eq (plist-get row :state) (agent-workspace-agent-state agent))
                                     (plist-get row :since)
                                     (max 0 (- now (plist-get row :since))))
                       :tokens (plist-get row :tokens) :cost (plist-get row :cost))))
             agents))))

(defun agent-workspace--pulse-figures (project inputs)
  "PROJECT's pulse's figures from INPUTS, a plist: what its bar and pane show.

INPUTS: :closed, the issues closed over its days; :known, non-nil once
they're fetched; :data, the issues as the list last fetched them;
:agents, the crew; :stage, the crew in the stage's order (default
:agents'); :hands, when each hand was raised (a table);
:history, the histories read (a table, see
`agent-workspace--pulse-history'); :reading, (DONE . ALL) while it reads
them; :stalls, the agents stalled (`agent-workspace--stalls'); :log,
its log's figures (`agent-workspace--log-figures'), nil while its pane
isn't shown; :spent, today's usage by its log,
\(TOKENS COST CURRENCY); :log-reading, non-nil while its log is read;
:now, a `float-time'.

A plist: :today and :week, the issues closed today and over the week;
:busiest, its busiest day (LABEL . COUNT); :claimed and :filed, claimed →
closed and filed → closed over the week, (MEDIAN . P90) in seconds;
:days, ((LABEL . COUNT)...) over its days, oldest first; :known, non-nil
once its closed issues are fetched; :working, :nap, :hand, the agents
so (working: waiting on its background work too); :roles, the flow by
role (`agent-workspace--pulse-roles');
:bottleneck, the worst of them waiting, or nil; :stalls, the agents
stalled, the longest first, as INPUTS has them; :you, (:hands N
:longest SECONDS); :raised, the hands raised now, ((AGENT . SECONDS)...),
the longest waiting first; :agents, the crew; :crew, its rows of the
agents table, those that need you first (`agent-workspace--pulse-crew');
:specs, PROJECT's roles,
\((NAME . SPEC)...); :returns, the work sent back over the week, ((TIME ID
TITLE FROM TO)...), newest first; :reading, as INPUTS has it; :log,
:spent and :log-reading, as INPUTS has them; :cost-days, ((LABEL .
COST)...) over its days; :costs, the 10 issues that
cost the most over the week, ((ID TITLE TOKENS COST NAMES)...), ID nil
for the turns on none, NAMES the agents whose turns they were."
  (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
         (now (plist-get inputs :now))
         (data (plist-get inputs :data))
         (agents (plist-get inputs :agents))
         (closed (seq-filter (lambda (issue) (plist-get issue :closed))
                             (agent-workspace--pulse-closed-all (plist-get inputs :closed) data)))
         (today (agent-workspace--pulse-day now))
         (days (agent-workspace--pulse-days-to now agent-workspace--pulse-days))
         (week-days (last days agent-workspace--pulse-week))
         ;; The week's first day, from its start.
         (week (- (cdr (car week-days)) (* 12 3600)))
         (in-week (seq-filter (lambda (issue) (>= (plist-get issue :closed) week)) closed))
         (counts (make-hash-table :test #'equal))
         (roles (agent-workspace--pulse-roles project data agents closed (plist-get inputs :history)
                                              today week now))
         (hands (seq-filter (lambda (agent) (eq (agent-workspace-agent-state agent) 'hand)) agents))
         (titles (make-hash-table :test #'equal)))
    (dolist (issue closed)
      (cl-incf (gethash (agent-workspace--pulse-day (plist-get issue :closed)) counts 0)))
    (dolist (issue (append (plist-get data :issues) closed))
      (puthash (plist-get issue :id) (plist-get issue :title) titles))
    (list :today (gethash today counts 0)
          :week (length in-week)
          :busiest (let ((best (seq-reduce (lambda (best day)
                                             (if (> (gethash (car day) counts 0) (gethash (car best) counts 0)) day best))
                                           week-days (car week-days))))
                     (and (> (gethash (car best) counts 0) 0)
                          (cons (agent-workspace--pulse-day-label (cdr best)) (gethash (car best) counts))))
          :claimed (agent-workspace--pulse-spread in-week :started)
          :filed (agent-workspace--pulse-spread in-week :created)
          :days (mapcar (lambda (day) (cons (agent-workspace--pulse-day-label (cdr day)) (gethash (car day) counts 0)))
                        days)
          :known (plist-get inputs :known)
          :working (seq-count (lambda (agent) (memq (agent-workspace-agent-state agent) '(working waiting))) agents)
          :nap (seq-count (lambda (agent) (eq (agent-workspace-agent-state agent) 'nap)) agents)
          :hand (length hands)
          :roles roles
          :bottleneck (car (seq-sort-by (lambda (row) (or (plist-get row :oldest) 0)) #'>
                                        (seq-filter (lambda (row) (plist-get row :waiting)) roles)))
          :stalls (plist-get inputs :stalls)
          :agents agents
          :crew (agent-workspace--pulse-crew (or (plist-get inputs :stage) agents) closed today
                                             (and (not (plist-get inputs :log-reading)) (plist-get inputs :log))
                                             now (plist-get data :doing))
          :specs (agent-workspace-roles project)
          :raised (seq-sort-by #'cdr #'>
                               (mapcar (lambda (agent)
                                         (cons agent (- now (or (gethash agent (plist-get inputs :hands)) now))))
                                       hands))
          :you (list :hands (length hands)
                     :longest (and hands
                                   (apply #'max (mapcar (lambda (agent)
                                                          (- now (or (gethash agent (plist-get inputs :hands)) now)))
                                                        hands))))
          :returns (when-let* ((history (plist-get inputs :history)))
                     (seq-sort-by #'car #'>
                                  (cl-loop for id being the hash-keys of history using (hash-values entry)
                                           append (cl-loop for (time from to) in (plist-get entry :returns)
                                                           when (and time (>= time week))
                                                           collect (list time id (gethash id titles "") from to)))))
          :reading (plist-get inputs :reading)
          :log (plist-get inputs :log)
          :spent (plist-get inputs :spent)
          :log-reading (plist-get inputs :log-reading)
          :cost-days (let ((costs (plist-get (plist-get (plist-get inputs :log) :usage) :days)))
                       (mapcar (lambda (day) (cons (agent-workspace--pulse-day-label (cdr day))
                                                   (or (cdr (assoc (car day) costs)) 0)))
                               days))
          :costs (mapcar (pcase-lambda (`(,id ,tokens ,cost ,names))
                           (list id (and id (gethash id titles "")) tokens cost names))
                         (seq-take (plist-get (plist-get (plist-get inputs :log) :usage) :issues) 10)))))

(defun agent-workspace--pulse-day-label (time)
  "TIME's day as the pulse names it: \"Tue 15\"."
  (format "%s %d" (format-time-string "%a" time) (nth 3 (decode-time time))))

(defun agent-workspace--pulse-inputs (project)
  "What PROJECT's pulse's figures are worked out from, now.
INPUTS for `agent-workspace--pulse-figures'.  Hands raised before it saw
them taken as raised now."
  (let ((buffer (agent-workspace--pulse-buffer project))
        (agents (agent-workspace-agents project))
        (now (float-time))
        (entries (agent-workspace-log-entries project)))
    (dolist (agent agents)
      (when (and (eq (agent-workspace-agent-state agent) 'hand)
                 (not (gethash agent agent-workspace--pulse-hands)))
        (puthash agent now agent-workspace--pulse-hands)))
    (with-current-buffer buffer
      (list :closed agent-workspace--pulse-closed
            :known (and agent-workspace--pulse-closed-day t)
            :data (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project))
            :agents agents :hands agent-workspace--pulse-hands :history agent-workspace--pulse-history
            :stage (if (fboundp 'agent-workspace--stage-ordered) (agent-workspace--stage-ordered project) agents)
            :reading (agent-workspace--pulse-reading-p buffer)
            :stalls (agent-workspace--stalls project now)
            ;; Its hours worked out only for its pane.
            :log (and (agent-workspace--pulse-shown project)
                      (agent-workspace--log-figures-of project now (mapcar #'agent-workspace-agent-name agents)))
            :spent (agent-workspace--log-today entries now)
            :log-reading (agent-workspace--log-reading-p project)
            :now now))))

(defun agent-workspace--pulse-figures-of (project &optional again)
  "PROJECT's pulse's figures, as last worked out; AGAIN (or none yet), now."
  (with-current-buffer (agent-workspace--pulse-buffer project)
    (or (and (not again) agent-workspace--pulse-kept)
        (setq agent-workspace--pulse-kept
              (agent-workspace--pulse-figures project (agent-workspace--pulse-inputs project))))))

(defun agent-workspace-no-pulse-reason (project)
  "Why PROJECT has no pulse now, in words, or nil if it has one.
\"its crew isn't open in Emacs\", \"its app isn't open in Emacs\", \"the
pulse is off in Emacs (agent-workspace-pulse)\" or \"its crew has no
agents\"."
  (cond ((not (member (agent-workspace--root project) (agent-workspace-crews))) "its crew isn't open in Emacs")
        ((not (agent-workspace--app project)) "its app isn't open in Emacs")
        ((not agent-workspace-pulse) "the pulse is off in Emacs (agent-workspace-pulse)")
        ((not (agent-workspace-agents project)) "its crew has no agents")))

(defun agent-workspace-pulse-figures (project)
  "PROJECT's pulse's figures now: what its bar and its pane show.

PROJECT's pulse's figures now, worked out afresh: what its bar and its
pane show, its pane shown or not (its log's figures: the hours and the
cost).  The histories it reads as they are: read the rest with
`agent-workspace-pulse-read'.  nil if it has no pulse
\(`agent-workspace-no-pulse-reason').

A plist: :today and :week, the issues closed today and over the week;
:busiest, its busiest day (LABEL . COUNT); :claimed and :filed, claimed
→ closed and filed → closed over the week, (MEDIAN . P90) in seconds;
:days, ((LABEL . COUNT)...) over its days, oldest first; :known, non-nil
once its closed issues are fetched; :working, :nap, :hand, how many
agents are so (working: waiting on its background work too); :roles,
the flow by role, a plist each, in its roles' order (:role, :spec,
:members, :agents, :busy, :ready, :working, :done, :median, :oldest,
:waiting, :clears, :clears-with, :running, :pace, :since); :bottleneck,
the worst of them waiting, or nil; :stalls, the agents stalled, the
longest first (:agent, :issue, :on, :seconds, :command, :usual); :you,
\(:hands N :longest
SECONDS); :raised, the hands raised now, ((AGENT . SECONDS)...), the
longest waiting first; :agents, the crew; :crew, its rows of the agents
table, those that need you first (:agent, :issues, :closed, :seconds,
:tokens, :cost); :specs, PROJECT's roles, ((NAME . SPEC)...); :returns,
the work sent back over the week, ((TIME ID TITLE FROM TO)...), newest
first; :reading, (DONE . ALL) while it reads bd's histories; :log, its
log's figures (:hours, :hands, :usage, :agents); :spent, today's usage,
\(TOKENS COST CURRENCY); :log-reading, non-nil while its log is read;
:cost-days, ((LABEL . COST)...) over its days; :costs, the 10 issues
that cost the most over the week, ((ID TITLE TOKENS COST NAMES)...), ID
nil for the turns on none, NAMES the agents whose turns they were.  A
day's LABEL: \"Tue 15\"."
  (unless (agent-workspace-no-pulse-reason project)
    (let ((inputs (agent-workspace--pulse-inputs project)))
      (unless (plist-get inputs :log)
        (setq inputs (plist-put inputs :log (agent-workspace--log-figures-of
                                             project (plist-get inputs :now)
                                             (mapcar #'agent-workspace-agent-name (plist-get inputs :agents))))))
      (agent-workspace--pulse-figures project inputs))))

;; ====== ITS LINE ======

(defun agent-workspace--pulse-money (cost currency)
  "COST in CURRENCY as the pulse says it: \"$12.40\", \"3.10 EUR\"."
  (if (member currency '(nil "USD"))
      (format "$%.2f" cost)
    (format "%.2f %s" cost currency)))

(defun agent-workspace--pulse-tokens (n)
  "N tokens, short: \"950\", \"12k\", \"1.2M\", \"3.4B\"."
  (cond ((< n 1000) (format "%d" n))
        ((< n 999500) (format "%dk" (round n 1000)))
        ((< n 999500000) (format "%.1fM" (/ n 1e6)))
        (t (format "%.1fB" (/ n 1e9)))))

(defun agent-workspace--pulse-plural (role)
  "ROLE's agents, said of them all: \"reviewers\"; \"security\" as it is."
  (if (string-match-p "[sy]\\'" role) role (concat role "s")))

(defun agent-workspace--pulse-states (figures)
  "FIGURES' agents working, napping and with a hand raised: \"▶14 ☾6 !3\".
Each its glyph and count, none of them left out; nil if none."
  (let ((parts (cl-loop for (key glyph face words) in '((:working working nil "working")
                                                        (:nap nap shadow "napping")
                                                        (:hand hand warning "with a hand raised"))
                        for n = (plist-get figures key)
                        when (> n 0)
                        collect (propertize (agent-workspace--glyph-figure (agent-workspace-glyph glyph face)
                                                                           (propertize (number-to-string n) 'face face))
                                            'help-echo (format "%d %s %s" n (if (= n 1) "agent" "agents") words)))))
    (and parts (string-join parts " "))))

(defun agent-workspace--pulse-bottleneck (row)
  "ROW's (a role's of the flow) bottleneck in words.
\"⚠ reviewers: 5 waiting, oldest 2h, clears in ~1h 10m\", in the warning
colour; when its issues clear said if its pace is known (see
`agent-workspace--pulse-roles'), with one more agent on hover."
  (let ((role (plist-get row :role))
        (clears (plist-get row :clears))
        (more (plist-get row :clears-with)))
    (propertize (concat (string-trim-right (agent-workspace-glyph 'bottleneck 'warning))
                        (format " %s: %d waiting, oldest %s"
                                (agent-workspace--pulse-plural role) (plist-get row :ready)
                                (agent-workspace--pulse-duration (or (plist-get row :oldest) 0) t))
                        (if clears (concat ", clears in " (agent-workspace--pulse-estimate clears)) ""))
                'face 'warning
                'help-echo (concat (format "The worst bottleneck: the %s's ready issues wait the longest, none of its agents free"
                                           role)
                                   (if more
                                       (format "; with %d %s, they'd clear in %s"
                                               (car more) (if (= (car more) 1) role (agent-workspace--pulse-plural role))
                                               (agent-workspace--pulse-estimate (cdr more)))
                                     "")))))

(defconst agent-workspace--pulse-stall-on 40
  "The columns its bar gives what a stalled agent is on, at most.")

(defun agent-workspace--pulse-stall (stall)
  "STALL (`agent-workspace--stall''s plist) in words, for the pulse's bar.
\"⧗ linus: stalled 22m, tests/run.sh all\", in the warning colour, what
it's on cut to `agent-workspace--pulse-stall-on' columns."
  (let ((name (agent-workspace-agent-name (plist-get stall :agent)))
        (on (plist-get stall :on))
        (time (agent-workspace--pulse-duration (plist-get stall :seconds))))
    (propertize (concat (string-trim-right (agent-workspace-glyph 'stalled 'warning))
                        (format " %s: stalled %s" name time)
                        (if (string-empty-p on) "" (concat ", " (agent-workspace--fit on agent-workspace--pulse-stall-on))))
                'face 'warning
                'help-echo (if (plist-get stall :command)
                               (format "%s's command has run %s on %s, much longer than it usually takes"
                                       name time (plist-get stall :issue))
                             (format "%s has made no progress on %s for %s: no tool call, no commit"
                                     name (plist-get stall :issue) time)))))

(defconst agent-workspace--pulse-beat
  '((0.08 . 0.55) (0.32 . 0.55) (0.42 . 0.3) (0.52 . 0.8) (0.62 . 0.18) (0.72 . 0.55) (0.92 . 0.55))
  "The pulse's avatar's heartbeat: its points, shares of its width and height.")

(defun agent-workspace--pulse-avatar ()
  "The pulse's avatar, two columns as an agent's (`agent-workspace-agent-avatar').
In the GUI a heartbeat cut out of a box in the text's colour (no agent's:
it isn't one), the shape of an agent's; in a terminal ▌∿."
  (let ((text (concat (propertize "▌" 'face 'shadow) (propertize "∿" 'face 'bold))))
    (if (not (and (agent-workspace--graphic-p) (image-type-available-p 'svg)
                  (fboundp 'agent-ui-svg-image)))
        text
      (let* ((cw (frame-char-width)) (lh (frame-char-height))
             (w (* 2 cw))
             (bg (agent-ui-background))
             (svg (svg-create w lh)))
        (svg-rectangle svg 1 1 (- w 2) (- lh 2) :rx 3.5 :fill (agent-ui-color 'default))
        (svg-polyline svg (mapcar (pcase-lambda (`(,x . ,y)) (cons (+ 1 (* x (- w 2))) (* y lh)))
                                  agent-workspace--pulse-beat)
                      :fill "none" :stroke bg :stroke-width (max 1.4 (/ lh 11.0))
                      :stroke-linejoin "round" :stroke-linecap "round")
        (propertize text 'display (agent-ui-svg-image svg))))))

(defun agent-workspace--pulse-line (figures width &optional open folded gutter)
  "The pulse's line from FIGURES, WIDTH columns.
Its pane's header line (OPEN: its pane the open one, tinted brighter) or
its bar (FOLDED: ▸): \"▸ ∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3 ·
$12.40\", its avatar (`agent-workspace--pulse-avatar') and name where an
agent's bar has its own (GUTTER: two blanks before its name, as the agents'
names have with a favourite's star among them), what the agents cost today
only if it fits whole; on its right the worst stall
\(`agent-workspace--pulse-stall'), then the worst bottleneck
\(`agent-workspace--pulse-bottleneck'): both if they fit beside the rest,
else the stall alone (it needs you sooner); nothing when none."
  (let* ((sep (propertize " · " 'face 'agent-workspace-label))
         (claimed (plist-get figures :claimed))
         (states (agent-workspace--pulse-states figures))
         (bottleneck (plist-get figures :bottleneck))
         (stall (car (plist-get figures :stalls)))
         (spent (plist-get figures :spent))
         (cost (and spent (> (nth 1 spent) 0)
                    (concat sep (propertize (agent-workspace--pulse-money (nth 1 spent) (nth 2 spent))
                                            'help-echo (format "Spent today: %s, %s tokens"
                                                               (agent-workspace--pulse-money (nth 1 spent) (nth 2 spent))
                                                               (agent-workspace--pulse-tokens (nth 0 spent)))))))
         (left (concat (if folded "▸" "▾") " "
                       (agent-workspace--pulse-avatar) " "
                       (if gutter "  " "")
                       (propertize "pulse" 'face 'bold)
                       sep
                       (propertize (agent-workspace--glyph-figure (agent-workspace-glyph 'done 'success)
                                                                  (format "%d today" (plist-get figures :today)))
                                   'help-echo "The issues closed today")
                       (if claimed
                           (concat sep (propertize (agent-workspace--glyph-figure (agent-workspace-glyph 'timer)
                                                                                  (agent-workspace--pulse-duration (car claimed)))
                                                   'help-echo "Claimed → closed: the median over the last 7 days"))
                         "")
                       (if states (concat sep states) "")))
         (warnings (delq nil (list (and stall (agent-workspace--pulse-stall stall))
                                   (and bottleneck (agent-workspace--pulse-bottleneck bottleneck)))))
         (right (concat (string-join warnings "  ") " "))
         (right (if (and (cdr warnings) (> (+ (string-width left) (string-width right) 3) width))
                    (concat (car warnings) " ")
                  right))
         (left (if (and cost (<= (+ (string-width left) (string-width cost) (string-width right) 3) width))
                   (concat left cost)
                 left))
         (line (agent-workspace--at-right left right width t)))
    (agent-ui-even-glyphs (agent-workspace--tint line 'shadow (if open 0.3 0.14)))))

(defun agent-workspace--pulse-line-of (project width &optional open folded)
  "PROJECT's pulse's line, WIDTH columns, its figures as last worked out.
See `agent-workspace--pulse-line' (OPEN, FOLDED)."
  (agent-workspace--pulse-line (agent-workspace--pulse-figures-of project) width open folded
                               (and (fboundp 'agent-workspace--favourites) (agent-workspace--favourites project) t)))

(defun agent-workspace--pulse-header-line ()
  "The pulse's pane's header line: its line (in its window's width).
Made again once its figures change (`agent-workspace--pulse-redraw')."
  (when-let* ((project agent-workspace--pulse-of))
    (let ((width (window-total-width)))
      (if (eql (car agent-workspace--pulse-header) width)
          (cdr agent-workspace--pulse-header)
        (cdr (setq agent-workspace--pulse-header
                   (cons width (agent-workspace--percent-escaped
                                (agent-workspace--clickable
                                 (agent-workspace--pulse-line-of project width t nil)
                                 agent-workspace-line-map t agent-workspace--pulse-help)))))))))

;; ====== ITS PANE ======

;; ITS LOOK
;; As agent-workflow's run pane: its figures as tiles on top, each part in a
;; box titled with what it is and how many (Agent UI's panel); the agents
;; as their avatars and names in their colours, the roles their icons and
;; names in theirs, what's secondary muted.  A table as wide as its box
;; (Agent UI's fill), its line under the header reaching the border: its
;; text column widened, a table of figures the room spread.

(defconst agent-workspace--pulse-hour-states
  '(:working "success" :waiting\ on\ you "warning" :idle "muted" :closed "faint")
  "The colours of an agent's hours in the pulse's heatmap (Agent UI's).")

(defun agent-workspace--pulse-box (id title &rest children)
  "A box: Agent UI's panel ID, TITLE in its border, CHILDREN (nil left out)."
  (list :id id :type "panel" :title title :children (delq nil children)))

(defun agent-workspace--pulse-agent (name agents)
  "The agent named NAME among AGENTS (the crew), or nil."
  (seq-find (lambda (agent) (equal (agent-workspace-agent-name agent) name)) agents))

(defun agent-workspace--pulse-agent-label (name agents)
  "The agent NAME as the pulse names it: its avatar, its name in its colour.
One of AGENTS (the crew); one gone from it, its name muted, where an
avatar and its blank would be: \"▌A ada\", \"   ken\"."
  (if-let* ((agent (agent-workspace--pulse-agent name agents)))
      (concat (agent-workspace-agent-avatar agent) " " (agent-workspace-agent-name-text agent))
    (concat "   " (propertize name 'face 'shadow))))

(defun agent-workspace--pulse-avatars (names agents)
  "NAMES' avatars (of AGENTS, the crew), a blank between them: \"▌A ▌K\".
One gone from the crew, its name muted."
  (mapconcat (lambda (name)
               (if-let* ((agent (agent-workspace--pulse-agent name agents)))
                   (agent-workspace-agent-avatar agent)
                 (propertize name 'face 'shadow)))
             names " "))

(defun agent-workspace--pulse-role-label (role specs &optional mark)
  "ROLE (its name) as the pulse names it: its icon and name in its colour.
Its SPECS (the project's roles, (NAME . SPEC)...) say them (its file's
icon: and colour:); one not there, its name alone.  MARK: after it (the
bottleneck's ⚠)."
  (if-let* ((spec (cdr (assoc role specs))))
      (let ((face (when-let* ((colour (plist-get spec :colour))
                              (face (agent-workspace-colour-face colour))
                              ((facep face)))
                    (list :foreground (face-foreground face nil t))))
            (icon (plist-get spec :icon)))
        (concat (agent-workspace-glyph (cons (and icon (concat "nf-" (string-remove-prefix "nf-" icon)))
                                             (or (plist-get spec :glyph) "▶"))
                                       face)
                (propertize role 'face (if face (list face 'bold) 'bold))
                (or mark "")))
    (concat (or role "–") (or mark ""))))

(defun agent-workspace--pulse-tiles (figures)
  "FIGURES on top of the pulse's pane, as tiles (Agent UI's stats).
The issues closed today (and over 7 days), claimed → closed and filed →
closed (median, p90), the hands waiting on you (the longest), what the
turns cost today (its tokens).  The agents busy are the flow's, and
the bar's."
  (let* ((known (plist-get figures :known))
         (spread (lambda (label pair)
                   (append (list :label label :good "none"
                                 :value (if pair (agent-workspace--pulse-duration (car pair)) (if known "–" "…")))
                           (and pair (list :change (concat "p90 " (agent-workspace--pulse-duration (cdr pair))))))))
         (hands (plist-get (plist-get figures :you) :hands))
         (longest (plist-get (plist-get figures :you) :longest))
         (spent (plist-get figures :spent)))
    (list :type "stats" :id "figures"
          :figures (list (list :label "Closed today" :value (plist-get figures :today) :good "none"
                               :face (if (> (plist-get figures :today) 0) "success" "muted")
                               :change (if known (format "%d in 7 days" (plist-get figures :week)) "…"))
                         (funcall spread "Claimed → closed" (plist-get figures :claimed))
                         (funcall spread "Filed → closed" (plist-get figures :filed))
                         (append (list :label "Waiting on you" :value hands :good "none"
                                       :face (if (> hands 0) "warning" "muted"))
                                 (and longest (list :change (concat "longest " (agent-workspace--pulse-duration longest)))))
                         (append (list :label "Spent today" :good "none"
                                       :value (agent-workspace--pulse-money (or (nth 1 spent) 0) (nth 2 spent)))
                                 (and spent (> (nth 0 spent) 0)
                                      (list :change (concat (agent-workspace--pulse-tokens (nth 0 spent)) " tokens"))))))))

(defun agent-workspace--pulse-stalls-box (figures prefix)
  "The agents stalled, from FIGURES: a box, its table.
An agent a row, the longest stalled first: its avatar and name, its
issue (PREFIX left out of its id), for how long, what it's on (a command
run long: the command, and how long it usually takes); none, a line
saying so."
  (let ((stalls (plist-get figures :stalls))
        (agents (plist-get figures :agents)))
    (agent-workspace--pulse-box
     "stalls-box" (format "Stalled · %s" (pcase (length stalls) (0 "none") (1 "1 agent") (n (format "%d agents" n))))
     (if stalls
         (list :type "table" :id "stalls" :nowrap t :fill "On"
               :columns '("Agent" "Issue" "For" "On")
               :align '("left" "left" "right" "left")
               :rows (mapcar (lambda (stall)
                               (list (agent-workspace--pulse-agent-label
                                      (agent-workspace-agent-name (plist-get stall :agent)) agents)
                                     (substring-no-properties (agent-workspace--short-id (plist-get stall :issue) prefix))
                                     (propertize (agent-workspace--pulse-duration (plist-get stall :seconds))
                                                 'face 'warning)
                                     (concat (plist-get stall :on)
                                             (when-let* ((usual (plist-get stall :usual)))
                                               (propertize (concat " · usually " (agent-workspace--pulse-duration usual))
                                                           'face 'shadow)))))
                             stalls))
       (list :type "text" :id "stalls" :face "muted"
             :text (if (> agent-workspace-stall-minutes 0)
                       (format "None: no agent's work has stalled (%d minutes without progress)."
                               agent-workspace-stall-minutes)
                     "None told: agent-workspace-stall-minutes is 0."))))))

(defun agent-workspace--pulse-flow-box (figures)
  "The flow by role, from FIGURES: a box, its table.
A role a row: its icon and name in its colour (⚠ the bottleneck's), its
agents' avatars and how many are busy, its issues ready, in progress and
done today, its median, its oldest waiting, when its issues clear (with
one more agent too, `agent-workspace--pulse-clears-text').  The hands
raised are Waiting on you's (`agent-workspace--pulse-you-box'), not a
row here: issues, not hands, are ready.  As wide as its box, the room
spread over its columns."
  (let* ((rows (plist-get figures :roles))
         (specs (plist-get figures :specs))
         (bottleneck (plist-get figures :bottleneck))
         (dash (propertize "–" 'face 'shadow)))
    (agent-workspace--pulse-box
     "flow-box" (format "Flow by role · %d %s" (length rows) (if (= (length rows) 1) "role" "roles"))
     (list :type "table" :id "flow" :fill t
           :columns '("Role" "Agents" "Ready" "Working" "Done today" "Median" "Oldest waiting" "Clears in")
           :align '("left" "left" "right" "right" "right" "right" "right" "right")
           :rows (mapcar (lambda (row)
                           (list (agent-workspace--pulse-role-label
                                  (plist-get row :role) specs
                                  (and (eq row bottleneck)
                                       (concat " " (string-trim-right (agent-workspace-glyph 'bottleneck 'warning)))))
                                 (if (plist-get row :members)
                                     (concat (agent-workspace--pulse-avatars
                                              (mapcar #'agent-workspace-agent-name (plist-get row :members))
                                              (plist-get row :members))
                                             " "
                                             (propertize (format "%d/%d" (plist-get row :busy) (plist-get row :agents))
                                                         'face 'shadow))
                                   (propertize "none" 'face 'shadow))
                                 (plist-get row :ready) (plist-get row :working) (plist-get row :done)
                                 (if (plist-get row :median) (agent-workspace--pulse-duration (plist-get row :median)) dash)
                                 (if (plist-get row :oldest)
                                     (propertize (agent-workspace--pulse-duration (plist-get row :oldest))
                                                 'face (if (eq row bottleneck) 'warning 'default))
                                   dash)
                                 (or (agent-workspace--pulse-clears-text row) dash)))
                         rows)))))

(defun agent-workspace--pulse-state-label (agent)
  "AGENT's state as the pulse's agents table says it: its glyph, its words.
\"▶ working on proj-a1b\", \"⧖ waiting on 1 command\", \"! wants to run
npm install\" (`agent-workspace-state-text'), in its state's face."
  (let ((face (agent-workspace-state-face agent))
        (text (agent-workspace-state-text agent)))
    (concat (agent-workspace-glyph (agent-workspace-agent-state agent) face)
            (if face (propertize text 'face face) text))))

(defun agent-workspace--pulse-crew-box (figures prefix)
  "The agents, from FIGURES: a box, its table.
An agent a row, those that need you first (`agent-workspace--pulse-crew'):
its avatar and name, its role (its icon and name in its colour), its state
in words, the issues it holds (PREFIX left out of their ids, their titles
on hover; more than one, in the warning colour), how
long it has been in its state (the crew's log), how many issues it
closed today (their ids on hover), what it cost today (its tokens on
hover), its loop.  The log not read yet, \"…\" for what it says."
  (let* ((rows (plist-get figures :crew))
         (specs (plist-get figures :specs))
         (log (and (not (plist-get figures :log-reading)) (plist-get figures :log)))
         (currency (plist-get (plist-get log :usage) :currency))
         (dash (propertize "–" 'face 'shadow))
         (needs (seq-count (lambda (row) (memq (agent-workspace-agent-state (plist-get row :agent)) '(hand stuck)))
                           rows)))
    (agent-workspace--pulse-box
     "crew-box" (concat (format "Agents · %d" (length rows))
                        (if (> needs 0) (format " · %d %s you" needs (if (= needs 1) "needs" "need")) "")
                        (if (plist-get figures :log-reading) " · reading the log…" ""))
     (if (not rows)
         (list :type "text" :id "crew" :face "muted" :text "No agents in the crew.")
       (list :type "table" :id "crew" :nowrap t :fill "State"
             :columns '("Agent" "Role" "State" "Issue" "In state" "Closed today" "Cost today" "Loop")
             :align '("left" "left" "left" "left" "right" "right" "right" "left")
             :rows (mapcar
                    (lambda (row)
                      (let* ((agent (plist-get row :agent))
                             (issues (plist-get row :issues))
                             (closed (plist-get row :closed))
                             (cost (plist-get row :cost))
                             (tokens (plist-get row :tokens)))
                        (list (concat (agent-workspace-agent-avatar agent) " " (agent-workspace-agent-name-text agent))
                              (agent-workspace--pulse-role-label (agent-workspace-agent-role agent) specs)
                              (agent-workspace--pulse-state-label agent)
                              (if issues
                                  (apply #'propertize
                                         (mapconcat (lambda (issue)
                                                      (substring-no-properties
                                                       (agent-workspace--short-id (car issue) prefix)))
                                                    issues ", ")
                                         'help-echo (mapconcat (pcase-lambda (`(,id . ,title))
                                                                 (if title (format "%s: %s" id title) id))
                                                               issues "\n")
                                         ;; One issue at a time, its agents are told.
                                         (and (cdr issues) '(face warning)))
                                dash)
                              (cond ((not log) "…")
                                    ((plist-get row :seconds) (agent-workspace--pulse-duration (plist-get row :seconds)))
                                    (t dash))
                              (if closed
                                  (propertize (number-to-string (length closed))
                                              'help-echo (concat "Closed today: "
                                                                 (mapconcat (lambda (id)
                                                                              (substring-no-properties
                                                                               (agent-workspace--short-id id prefix)))
                                                                            closed ", ")))
                                "0")
                              (cond ((not log) "…")
                                    ((or cost tokens)
                                     (propertize (agent-workspace--pulse-money (or cost 0) currency)
                                                 'help-echo (format "Today: %s tokens"
                                                                    (agent-workspace--pulse-tokens (or tokens 0)))))
                                    (t dash))
                              (if (agent-workspace-agent-loop agent)
                                  (concat (agent-workspace-glyph 'loop) "on")
                                (propertize "off" 'face 'shadow)))))
                    rows))))))

(defun agent-workspace--pulse-you-box (figures)
  "Waiting on you, from FIGURES: a box.
The hands raised today and over 7 days, how long they waited for an
answer (median, p90); the hands raised now, each its agent, what it
asks, how long it has waited."
  (let* ((log (plist-get figures :log))
         (hands (plist-get log :hands))
         (answered (plist-get hands :answered))
         (raised (plist-get figures :raised))
         (agents (plist-get figures :agents)))
    (agent-workspace--pulse-box
     "you-box" (format "Waiting on you · %s"
                       (pcase (length raised) (0 "no hands now") (1 "1 hand now") (n (format "%d hands now" n))))
     (list :type "stats" :id "you"
           :figures (list (list :label "Raised today" :value (if log (plist-get hands :today) "…") :good "none")
                          (list :label "Raised, 7 days" :value (if log (plist-get hands :week) "…") :good "none")
                          (append (list :label "Answered in" :good "none"
                                        :value (if answered (agent-workspace--pulse-duration (car answered)) (if log "–" "…")))
                                  (and answered (list :change (concat "p90 " (agent-workspace--pulse-duration (cdr answered))))))))
     (when raised
       (list :type "table" :id "hands" :columns '("Agent" "Asks" "Waiting") :nowrap t :fill "Asks"
             :align '("left" "left" "right")
             :rows (mapcar (pcase-lambda (`(,agent . ,seconds))
                             (list (agent-workspace--pulse-agent-label (agent-workspace-agent-name agent) agents)
                                   (agent-workspace-state-text agent)
                                   (propertize (agent-workspace--pulse-duration seconds) 'face 'warning)))
                           raised))))))

(defun agent-workspace--pulse-hours (figures width)
  "Who did what hour by hour, from FIGURES, drawn as text WIDTH wide.
Agent UI's heatmap as text (its blocks, in a terminal as in the GUI): an
agent a row, its avatar and name in its colour, the last 24 hours its
columns (since its log began, if later), each hour's cell what it spent
the most of it on (working, waiting on you, idle, closed:
`agent-workspace--pulse-hour-states'), a legend under them; nil if
nothing's logged."
  (when-let* ((hours (plist-get (plist-get figures :log) :hours))
              ((seq-some (lambda (row) (seq-some #'identity row)) (plist-get hours :values))))
    (agent-ui-render (list :type "heatmap"
                           :rows (mapcar (lambda (name) (agent-workspace--pulse-agent-label name (plist-get figures :agents)))
                                         (plist-get hours :rows))
                           :columns (plist-get hours :columns) :values (plist-get hours :values)
                           :states agent-workspace--pulse-hour-states)
                     (agent-ui-context :width (max 20 width)))))

(defun agent-workspace--pulse-hours-box (figures width)
  "Who did what hour by hour, from FIGURES: a box WIDTH wide, its text.
See `agent-workspace--pulse-hours'.  Titled with the hours it shows: the
last 24, or since its log began, \"Who did what · since 21:00\"."
  (agent-workspace--pulse-box
   "hours-box" (concat "Who did what · "
                       (if-let* ((since (plist-get (plist-get (plist-get figures :log) :hours) :since)))
                           (format-time-string "since %H:%M" since)
                         "the last 24 hours")
                       (if (plist-get figures :log-reading) " · reading the log…" ""))
   (if-let* ((text (agent-workspace--pulse-hours figures (- width 4))))
       (list :type "text" :id "hours" :text text)
     (list :type "text" :id "hours" :face "muted"
           :text (if (plist-get figures :log) "Nothing logged in the last 24 hours." "…")))))

(defun agent-workspace--pulse-charts (figures)
  "Closed a day and cost a day, from FIGURES: two boxes side by side, bars.
The last 14 days each; their titles the busiest day, the cost over them."
  (let* ((busiest (plist-get figures :busiest))
         (currency (plist-get (plist-get (plist-get figures :log) :usage) :currency))
         (total (apply #'+ (mapcar #'cdr (plist-get figures :cost-days)))))
    (list :type "panel" :id "charts" :layout "row" :border :false
          :children
          (list (agent-workspace--pulse-box
                 "days-box" (concat (format "Closed a day · %d days" agent-workspace--pulse-days)
                                    (if busiest (format " · busiest %s: %d" (car busiest) (cdr busiest)) ""))
                 (list :type "chart" :id "days" :kind "bar"
                       :labels (mapcar #'car (plist-get figures :days)) :values (mapcar #'cdr (plist-get figures :days))))
                (agent-workspace--pulse-box
                 "cost-days-box" (format "Cost a day · %s in %d days"
                                         (agent-workspace--pulse-money total currency) agent-workspace--pulse-days)
                 (list :type "chart" :id "cost-days" :kind "bar"
                       :labels (mapcar #'car (plist-get figures :cost-days))
                       :values (mapcar (lambda (day) (/ (round (* 100 (cdr day))) 100.0))
                                       (plist-get figures :cost-days))))))))

(defun agent-workspace--pulse-cost-boxes (figures prefix)
  "The tokens and cost, from FIGURES: two boxes.
By role (a table: its agents' avatars, today, over 7 days, then all of
them), per issue (a table: the 10 that cost the most over 7 days, the
avatars of the agents whose turns they were, PREFIX left out of their
ids, their titles whole, wrapped)."
  (let* ((usage (plist-get (plist-get figures :log) :usage))
         (currency (plist-get usage :currency))
         (money (lambda (cost) (agent-workspace--pulse-money cost currency)))
         (roles (plist-get usage :roles))
         (agents (plist-get figures :agents))
         (specs (plist-get figures :specs))
         (reading (if (plist-get figures :log-reading) " · reading the log…" ""))
         (none (lambda (id) (list :type "text" :id id :face "muted"
                                  :text (if usage "No turns logged in the last 7 days." "…")))))
    (list
     (agent-workspace--pulse-box
      "cost-roles-box"
      (concat "Tokens and cost by role"
              (if roles (format " · %s today" (funcall money (apply #'+ (mapcar #'caddr roles)))) "")
              reading)
      (if roles
          (list :type "table" :id "cost-roles" :fill t
                :columns '("Role" "Agents" "Tokens today" "Cost today" "Tokens, 7 days" "Cost, 7 days")
                :align '("left" "left" "right" "right" "right" "right")
                :rows (append
                       (mapcar (pcase-lambda (`(,role ,tokens-today ,cost-today ,tokens ,cost ,names))
                                 (list (agent-workspace--pulse-role-label role specs)
                                       (agent-workspace--pulse-avatars names agents)
                                       (agent-workspace--pulse-tokens tokens-today) (funcall money cost-today)
                                       (agent-workspace--pulse-tokens tokens) (funcall money cost)))
                               roles)
                       (list (list (propertize "all" 'face 'bold) ""
                                   (agent-workspace--pulse-tokens (apply #'+ (mapcar #'cadr roles)))
                                   (funcall money (apply #'+ (mapcar #'caddr roles)))
                                   (agent-workspace--pulse-tokens (apply #'+ (mapcar #'cadddr roles)))
                                   (funcall money (apply #'+ (mapcar (lambda (row) (nth 4 row)) roles)))))))
        (funcall none "cost-roles")))
     (agent-workspace--pulse-box
      "cost-issues-box" "Cost per issue · the last 7 days"
      (if-let* ((costs (plist-get figures :costs)))
          ;; Its titles whole, wrapped: a title is what tells the issues apart.
          (list :type "table" :id "cost-issues" :fill "Title"
                :columns '("Issue" "Agents" "Tokens" "Cost" "Title")
                :align '("left" "left" "right" "right" "left")
                :rows (mapcar (pcase-lambda (`(,id ,title ,tokens ,cost ,names))
                                (list (if id (substring-no-properties (agent-workspace--short-id id prefix))
                                        (propertize "–" 'face 'shadow))
                                      (agent-workspace--pulse-avatars names agents)
                                      (agent-workspace--pulse-tokens tokens) (funcall money cost)
                                      (if id title (propertize "on no issue" 'face 'shadow))))
                              costs))
        (funcall none "cost-issues"))))))

(defun agent-workspace--pulse-returns-box (figures prefix)
  "The work sent back over the week, from FIGURES: a box, its table.
When, the issue (PREFIX left out of its id), from which role to which
\(their icons and colours), its title."
  (let ((returns (plist-get figures :returns))
        (reading (plist-get figures :reading))
        (specs (plist-get figures :specs)))
    (agent-workspace--pulse-box
     "returns-box" (format "Sent back · the last %d days%s" agent-workspace--pulse-week
                           (if reading (format " · reading bd's history: %d of %d" (car reading) (cdr reading)) ""))
     (if returns
         (list :type "table" :id "returns" :nowrap t :fill "Title"
               :columns '("When" "Issue" "From → to" "Title")
               :rows (mapcar (pcase-lambda (`(,time ,id ,title ,from ,to))
                               (list (propertize (format-time-string "%a %H:%M" time) 'face 'shadow)
                                     (substring-no-properties (agent-workspace--short-id id prefix))
                                     (concat (agent-workspace--pulse-role-label from specs) " → "
                                             (agent-workspace--pulse-role-label to specs))
                                     title))
                             returns))
       (list :type "text" :id "returns" :face "muted"
             :text (if (or reading (not (plist-get figures :known)))
                       "…"
                     (format "Nothing sent back in the last %d days." agent-workspace--pulse-week)))))))

(defun agent-workspace--pulse-components (figures prefix &optional width)
  "The pulse's pane from FIGURES, as Agent UI's components (plists).
Its tiles on top (`agent-workspace--pulse-tiles'), then its boxes: the
agents stalled, the flow by role, the agents, waiting on you, who did
what hour by hour (drawn WIDTH wide, 100 if nil), closed and cost a day
side by side, the tokens and cost by role and per issue, sent back.
PREFIX: the project's issue prefix, left out of the ids."
  (append (list (agent-workspace--pulse-tiles figures)
                (agent-workspace--pulse-stalls-box figures prefix)
                (agent-workspace--pulse-flow-box figures)
                (agent-workspace--pulse-crew-box figures prefix)
                (agent-workspace--pulse-you-box figures)
                (agent-workspace--pulse-hours-box figures (or width 100))
                (agent-workspace--pulse-charts figures))
          (agent-workspace--pulse-cost-boxes figures prefix)
          (list (agent-workspace--pulse-returns-box figures prefix))))

(defun agent-workspace--pulse-context (window)
  "The context Agent UI draws the pulse's pane in, for WINDOW."
  (let ((frame (window-frame window)))
    (agent-ui-context :width (max 20 (agent-ui-window-columns window))
                      :graphic (display-graphic-p frame)
                      :colors (display-color-cells frame)
                      :char-width (window-font-width window)
                      :line-height (window-font-height window))))

(defun agent-workspace--pulse-draw (buffer)
  "BUFFER's pulse (its pane's) drawn, if a window shows it and it changed.
Its components (`agent-workspace--pulse-components') from its figures as
last worked out, drawn by Agent UI in its window's width, a blank line
between them, its glyphs evened as Agent UI's canvas does (a nerd icon
drawn wider than its column pushed the rest of its table's row right:
`agent-ui-even-glyphs'); the cursor and the window's start kept.  An
avatar changed alone (its badge, dimmed), drawn again too."
  (with-current-buffer buffer
    (when-let* ((window (get-buffer-window buffer t)))
      (agent-workspace--in-drawing-frame
        (let* ((project agent-workspace--pulse-of)
               (ctx (agent-workspace--pulse-context window))
               (components (agent-workspace--pulse-components (agent-workspace--pulse-figures-of project)
                                                              (agent-workspace--reader-prefix project)
                                                              (plist-get ctx :width)))
               (drawn (list (plist-get ctx :width) (plist-get ctx :graphic) components)))
          (unless (equal-including-properties drawn agent-workspace--pulse-drawn)
            (let ((inhibit-read-only t)
                  (point (window-point window))
                  (start (window-start window)))
              (erase-buffer)
              (insert "\n" (agent-ui-even-glyphs
                            (mapconcat (lambda (component) (agent-ui-render component ctx)) components "\n\n"))
                      "\n")
              (setq agent-workspace--pulse-drawn drawn)
              (goto-char (min point (point-max)))
              (set-window-start window (min start (point-max)) t)
              (set-window-point window (point)))))))))

(defun agent-workspace--pulse-draw-soon (buffer)
  "BUFFER's pulse (its pane's) worked out and drawn again in a moment:
once for a few histories coming in."
  (with-current-buffer buffer
    (unless (timerp agent-workspace--pulse-soon)
      (setq agent-workspace--pulse-soon
            (run-at-time 0.3 nil (lambda ()
                                   (when (buffer-live-p buffer)
                                     (with-current-buffer buffer
                                       (setq agent-workspace--pulse-soon nil))
                                     (when-let* ((app (agent-workspace--app
                                                       (buffer-local-value 'agent-workspace--pulse-of buffer))))
                                       (agent-workspace--pulse-redraw app)))))))))

;; ====== DRAWN AGAIN ======

(defun agent-workspace--pulse-crew-next (rows)
  "Seconds until a time in its state of ROWS (the agents table's) changes.
As `agent-workspace--pulse-duration' says it, its minutes rounded: at
30s, 1m 30s...  A row at 10s, in 20s; nil if no row has one."
  (when-let* ((times (delq nil (mapcar (lambda (row) (plist-get row :seconds)) rows))))
    (apply #'min (mapcar (lambda (seconds) (- 60 (mod (- seconds 30) 60))) times))))

(defun agent-workspace--pulse-schedule (app pane)
  "APP's pulse drawn again as what it shows next changes, PANE its pane's.
As its stalls do: one starts, or a stall's minutes go up
\(`agent-workspace--stalls-next'); as an agent's time in its state does
\(`agent-workspace--pulse-crew-next': its figures have them while its
pane is shown).  The timer before dropped, none while nothing can change."
  (with-current-buffer pane
    (when (timerp agent-workspace--pulse-timer)
      (cancel-timer agent-workspace--pulse-timer))
    (let ((next (delq nil (list (agent-workspace--stalls-next (agent-workspace-agents (agent-workspace--app-project app))
                                                              (float-time))
                                (agent-workspace--pulse-crew-next (plist-get agent-workspace--pulse-kept :crew))))))
      (setq agent-workspace--pulse-timer
            (when next
              (run-at-time (apply #'min next) nil
                           (lambda ()
                             (when (buffer-live-p pane)
                               (with-current-buffer pane
                                 (setq agent-workspace--pulse-timer nil))
                               (agent-workspace--pulse-redraw app)))))))))

(defun agent-workspace--pulse-redraw (app)
  "APP's pulse's figures worked out again, drawn again where it's shown:
its bar, its pane's header line and its pane (only if what it shows
changed); again as its stalls or (its pane shown) an agent's time in its
state next change.  Called as APP is drawn again
\(app.el's `agent-workspace--redraw')."
  (when-let* ((project (agent-workspace--app-project app))
              ((agent-workspace--pulse-on-p project))
              ((agent-workspace--shown-p app))
              (pane (agent-workspace--pulse-buffer project)))
    (agent-workspace--pulse-figures-of project t)
    (agent-workspace--pulse-schedule app pane)
    (with-current-buffer pane
      (setq agent-workspace--pulse-header nil))
    (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
      (let ((buffer (window-buffer window)))
        (cond ((eq buffer pane)
               (agent-workspace--pulse-draw pane)
               (force-mode-line-update))
              ((equal (buffer-local-value 'agent-workspace--pulse-of buffer) project)
               (agent-workspace--bar-draw window)))))))

(defun agent-workspace--pulse-changed (project)
  "PROJECT's pulse's data changed: drawn again.
Its app shown, the histories it lacks read (`agent-workspace--pulse-read':
its pane folded, the ready issues')."
  (when-let* ((app (agent-workspace--app project)))
    (agent-workspace--pulse-redraw app)
    (when (and (agent-workspace--pulse-on-p project) (agent-workspace--shown-p app))
      (agent-workspace--pulse-read (agent-workspace--pulse-buffer project)))))

(defun agent-workspace--pulse-relayout-all ()
  "Every app shown laid out again (`agent-workspace-pulse' set)."
  (dolist (app (hash-table-values agent-workspace--apps))
    (when (agent-workspace--shown-p app)
      (with-selected-frame (agent-workspace--app-frame app)
        (agent-workspace-layout app)))))

;; ====== ON THE STAGE ======

(defun agent-workspace--pulse-show (window project open)
  "PROJECT's pulse in WINDOW, on its stage (stage.el's `agent-workspace--stack').
OPEN: its pane, its line its header line; else its bar.  The histories it
lacks read (`agent-workspace--pulse-read': folded, the ready issues')."
  (set-window-dedicated-p window nil)
  (set-window-parameter window 'agent-workspace-side nil)
  (set-window-display-table window nil)
  (dolist (parameter '(mode-line-format tab-line-format))
    (set-window-parameter window parameter 'none))
  (set-window-fringes window 0 0)
  (set-window-margins window 0 0)
  (let ((buffer (agent-workspace--pulse-buffer project)))
    (if (not open)
        (progn (set-window-buffer window (agent-workspace--pulse-bar-buffer project))
               (set-window-parameter window 'header-line-format 'none)
               (agent-workspace--bar-draw window))
      (set-window-buffer window buffer)
      (set-window-parameter window 'header-line-format '(:eval (agent-workspace--pulse-header-line)))
      (agent-workspace--pulse-draw buffer))
    (agent-workspace--pulse-read buffer)))

(defun agent-workspace--pulse-open (app &optional go)
  "APP's pulse's pane opened on its stage, every other pane folded.
The stage shown if something was in its place (the Activity panel full
size, the branches, an issue); the issues closed over its days fetched
if it has none yet.  GO: the cursor in its pane."
  (let ((project (agent-workspace--app-project app)))
    (unless (bound-and-true-p agent-workspace-pulse)
      (user-error "The pulse is off: agent-workspace-pulse"))
    (unless (agent-workspace-agents project)
      (user-error "No agents yet: c makes one"))
    (agent-workspace--fold-panels app)
    (puthash app t agent-workspace--pulse-opened)
    (setf (agent-workspace--app-open app) nil)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (let ((buffer (agent-workspace--pulse-buffer project)))
      (unless (or (buffer-local-value 'agent-workspace--pulse-closed buffer)
                  (process-live-p (buffer-local-value 'agent-workspace--pulse-fetch buffer)))
        (agent-workspace--pulse-fetch buffer))
      (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
        (if (eq (agent-workspace--app-view app) 'stage)
            (agent-workspace--retile app)
          (setf (agent-workspace--app-view app) 'stage)
          (agent-workspace-layout app))
        (agent-workspace--redraw app)
        (when-let* ((go)
                    (window (get-buffer-window buffer)))
          (select-window window))))))

(defun agent-workspace--pulse-toggle (app)
  "APP's pulse's pane opened (the cursor in it), or folded (every pane folded)."
  (if (not (agent-workspace--pulse-open-p app))
      (agent-workspace--pulse-open app (not (derived-mode-p 'agent-workspace-issues-mode)))
    (remhash app agent-workspace--pulse-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions
                               (agent-workspace--app-project app))
    (agent-workspace--retile app)
    (when-let* ((window (get-buffer-window (agent-workspace--pulse-bar-buffer (agent-workspace--app-project app)))))
      (select-window window))))

(defun agent-workspace-pulse-open ()
  "The crew's pulse, its pane open on the stage, the cursor in it (s).
Its metrics: the issues closed, how long they take, the flow by role,
where the work waits, what was sent back."
  (interactive)
  (agent-workspace--pulse-open (agent-workspace--here-or-error) t))

(defun agent-workspace-pulse-refresh ()
  "The crew's pulse read again: its issues, those closed over its days (gr)."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (agent-workspace--pulse-fetch (agent-workspace--pulse-buffer project))
    (agent-workspace--issues-refresh project)))

(provide 'agent-workspace-pulse)

;;; agent-workspace-pulse.el ends here
