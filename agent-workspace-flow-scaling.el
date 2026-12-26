;;; agent-workspace-flow-scaling.el --- Scaling, in the flow's pane  -*- lexical-binding: t; -*-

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

;; What scaling (scaling-act.el) waits for, the settings it goes by and what
;; it did, as three parts of the flow's pane (flow-pane.el), which draws
;; them, while the project's crew.json has scaling on: "Scaling now", a row
;; for each role that has something to say, or one line; "Scaling's
;; settings", a line, under it until it's folded the crew's limits and a row
;; for each role that can scale; "What scaling did", a line, the last things
;; it did under it likewise.  What acts on a row is the flow's pane's: RET or
;; a click opens its agent.
;;
;; NOW, FROM ITS OWN LOOKS
;; What it waits for is what its last look decided (its :decisions in the
;; variable `agent-workspace--scaling-runs'), never worked out again here:
;; the two can't disagree.  Why an agent that may go stays is asked as it is
;; at a look (scaling-remove.el).
;;
;; ITS SETTINGS, AS IN FORCE
;; The merged options scaling itself decides by (scaling.el), a role's own
;; over the crew's, read as they're drawn: an edited crew.json's after gR.
;; A role's max is the one that holds, its role file's if that's lower.
;;
;; What it did are the scaling lines of the crew's log (log.el), kept after
;; Emacs restarts.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-look)
(require 'agent-workspace-log)
(require 'agent-workspace-pulse)
(require 'agent-workspace-scaling)
(require 'agent-workspace-scaling-act)
(require 'agent-workspace-scaling-decide)
(require 'agent-workspace-scaling-remove)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--flow-pane-spot "agent-workspace-flow-pane")
(declare-function agent-workspace-issues-data "agent-workspace-issues")
(declare-function agent-workspace-paused-p "agent-workspace-pause")

;; ====== VARIABLES ======

(defconst agent-workspace--flow-scaling-most 20
  "The things scaling did that the flow's pane lists, at most.")

(defconst agent-workspace--flow-scaling-columns '("Role" "Min" "Max" "Add after" "To 1 after" "To 0 after")
  "The columns of a role's values in scaling's settings.")

(defconst agent-workspace--flow-scaling-actions
  '((added "added") (woken "woken") (started "started again") (removed "removed")
    (failed "failed" error) (held "held" warning))
  "What scaling does, as the flow's pane says it: (ACTION WORDS FACE) each.")

;; ====== WHAT IT DID ======

(defun agent-workspace--flow-scaling-read (project)
  "The last things scaling did in PROJECT, the newest first, from its log.
Its scaling lines (`agent-workspace-log-entries'),
`agent-workspace--flow-scaling-most' at most, each :agent by the name it
goes by now: one added as ada, renamed bea since, bea."
  (let ((names (make-hash-table :test #'equal))
        (found nil)
        (count 0))
    (cl-loop for entry in (agent-workspace-log-entries project)
             while (< count agent-workspace--flow-scaling-most)
             do (let ((name (plist-get entry :agent)))
                  (pcase (plist-get entry :kind)
                    ;; Newest first: it holds for the older ones alone, a new
                    ;; agent given the name since left as it is.
                    ('renamed (puthash (plist-get entry :from) (gethash name names name) names))
                    ('scaling
                     (cl-incf count)
                     (push (if name (plist-put (copy-sequence entry) :agent (gethash name names name)) entry)
                           found)))))
    (nreverse found)))

;; ====== IN WORDS ======

(defun agent-workspace--flow-scaling-time (time now)
  "TIME (a `float-time') as a clock says it, with its date if not NOW's day.
\"22:36\", \"2026-12-24 22:36\"."
  (format-time-string (if (equal (agent-workspace--pulse-day time) (agent-workspace--pulse-day now))
                          "%H:%M"
                        "%Y-%m-%d %H:%M")
                      time))

;; ====== NOW ======

(defun agent-workspace--flow-scaling-going (project decision now)
  "Who goes by DECISION, one of PROJECT's that removes one, at NOW, or nil.
A wait as `agent-workspace--flow-scaling-waits' has them: the first that
nothing holds, else the first and why each stays.  nil: they left since."
  (let* ((data (agent-workspace-issues-data project))
         (agents (seq-keep (lambda (name) (agent-workspace-agent name project)) (plist-get decision :agents)))
         (kept (lambda (agent)
                 (when-let* ((kept (gethash agent agent-workspace--scaling-kept))
                             ((> (car kept) now)))
                   kept)))
         (stays (lambda (agent)
                  (or (agent-workspace--scaling-stays agent data now) (cdr (funcall kept agent)))))
         (why (plist-get decision :why)))
    (when agents
      (if-let* ((goes (seq-find (lambda (agent) (not (funcall stays agent))) agents)))
          (list :agent (agent-workspace-agent-name goes) :why why :until 'next)
        (list :agent (agent-workspace-agent-name (car agents))
              :why (concat why ", but it stays: " (funcall stays (car agents))
                           (mapconcat (lambda (agent)
                                        (format "; %s stays: %s" (agent-workspace-agent-name agent)
                                                (funcall stays agent)))
                                      (cdr agents) ""))
              :until (if (agent-workspace--scaling-stays (car agents) data now)
                         t
                       (car (funcall kept (car agents)))))))))

(defun agent-workspace--flow-scaling-waits (project now)
  "What PROJECT's scaling waits for at NOW, by its last look: a plist each.
For each role that has something to say: :role; :agent, the one it's about,
or nil; :why, in words; :until, when that's over, a `float-time', next (at
its next look) or t (nobody knows); :held, non-nil for a limit."
  (seq-keep
   (lambda (decision)
     (let ((why (plist-get decision :why)))
       (when-let* ((wait (pcase (plist-get decision :action)
                           ('add (list :why (concat "one is added: " why) :until 'next))
                           ('wake (list :agent (plist-get decision :agent) :why (concat "it's woken: " why)
                                        :until 'next))
                           ('remove (agent-workspace--flow-scaling-going project decision now))
                           (_ (cond ((plist-get decision :limit)
                                     (list :why (format "no %s added: %s" (plist-get decision :role) why)
                                           :until t :held t))
                                    ((plist-get decision :until)
                                     (list :agent (car (plist-get decision :agents)) :why why
                                           :until (plist-get decision :until))))))))
         (append (list :role (plist-get decision :role)) wait))))
   (agent-workspace--scaling-get project :decisions)))

;; ====== ITS PARTS ======

(defun agent-workspace--flow-scaling-cells (agent key cells)
  "CELLS, a table's row about AGENT, a name or nil: each acts on it.
KEY tells the row from another about the same agent."
  (let ((spot (list 'agent agent key)))
    (mapcar (lambda (cell)
              (if agent
                  (agent-workspace--flow-pane-spot cell spot (format "RET or a click: %s's pane" agent))
                (propertize cell 'agent-workspace-flow-spot spot)))
            cells)))

(defun agent-workspace--flow-scaling-agent (name agents)
  "NAME, an agent's or nil, as a cell: its avatar and name, one of AGENTS."
  (if name (agent-workspace--pulse-agent-label name agents) (propertize "–" 'face 'shadow)))

(defun agent-workspace--flow-scaling-quiet (project waits)
  "Why PROJECT's scaling has no row to show, in words, or nil: it has WAITS."
  (cond
   ((agent-workspace-paused-p project) "the crew is paused, nobody is added or removed until Resume (go).")
   ((not (agent-workspace--scaling-get project :decisions)) "it looks at the queues in a moment.")
   ((agent-workspace--scaling-get project :unknown)
    (format "it waits for the issues: %s." (agent-workspace--scaling-get project :unknown)))
   ((not waits) "it waits for nothing, no role needs one more agent, or one fewer.")))

(defun agent-workspace--flow-scaling-now (project agents now)
  "What PROJECT's scaling waits for at NOW, a component.  AGENTS: its crew.
A box, its table; with nothing to say, or the crew paused, a muted line."
  (let ((waits (agent-workspace--flow-scaling-waits project now)))
    (if-let* ((quiet (agent-workspace--flow-scaling-quiet project waits)))
        (list :type "text" :id "scaling-now" :face "muted" :text (concat "Scaling now: " quiet))
      (agent-workspace--pulse-box
       "scaling-now-box" "Scaling now"
       (list :type "table" :id "scaling-now" :fill "Waits for"
             :columns '("Role" "Agent" "Waits for" "Until")
             :rows (mapcar
                    (lambda (wait)
                      (agent-workspace--flow-scaling-cells
                       (plist-get wait :agent) (plist-get wait :role)
                       (list (plist-get wait :role)
                             (agent-workspace--flow-scaling-agent (plist-get wait :agent) agents)
                             (propertize (plist-get wait :why) 'face (and (plist-get wait :held) 'warning))
                             (pcase (plist-get wait :until)
                               ('next "its next look")
                               ((and time (pred numberp)) (agent-workspace--flow-scaling-time time now))
                               (_ (propertize "–" 'face 'shadow))))))
                    waits))))))

(defun agent-workspace--flow-scaling-line (text what open help)
  "TEXT, the line that folds WHAT, a part of scaling's: \"▾ What scaling did\".
OPEN, it shows under it; else HELP says on hover what RET does."
  (agent-workspace--flow-pane-spot
   (concat " " (propertize (if open "▾ " "▸ ") 'face 'shadow) text)
   (list 'fold what) (if open "RET folds it" help)))

(defun agent-workspace--flow-scaling-settings-line (open)
  "The line of scaling's settings: \"▾ Scaling's settings\".
OPEN, they show under it."
  (agent-workspace--flow-scaling-line "Scaling's settings" 'scaling-settings open
                                      "RET shows the limits and waiting times it goes by"))

(defun agent-workspace--flow-scaling-value (text own)
  "TEXT, a role's value in scaling's settings: bold if its OWN, else dimmed."
  (propertize text 'face (if own 'bold 'shadow)))

(defun agent-workspace--flow-scaling-settings-row (row options)
  "ROW's role's values in force by OPTIONS, as a table's row.
ROW, its role file's keys and its name, :role.  Its min, its max, its three
waiting times: \"builder\" \"0\" \"3\" \"2m\" \"10m\" \"30m\"."
  (let ((min (agent-workspace--scaling-own row options :min))
        (max (agent-workspace--scaling-role-max row options)))
    (append (list (plist-get row :role)
                  (agent-workspace--flow-scaling-value (number-to-string (or min 0)) min)
                  (agent-workspace--flow-scaling-value
                   (number-to-string max)
                   ;; Under the crew's with none in the options: its file's.
                   (or (agent-workspace--scaling-own row options :max)
                       (< max (plist-get options :max-per-role)))))
            (mapcar (lambda (key)
                      (agent-workspace--flow-scaling-value
                       (format "%sm" (car (agent-workspace--scaling-minutes row options key)))
                       (agent-workspace--scaling-own row options key)))
                    '(:add-after-minutes :down-to-one-after-minutes :down-to-zero-after-minutes)))))

(defun agent-workspace--flow-scaling-settings-table (rows width)
  "ROWS (`agent-workspace--flow-scaling-settings-row') as a table, in a box.
WIDTH, the pane's: too narrow for its columns, some would be left out, so
each role's values are in one, wrapped: \"min 0, max 3, add after 2m...\"."
  (let ((columns agent-workspace--flow-scaling-columns))
    ;; Each column with its blanks and its line, in the box's own border.
    (if (<= (+ 4 (apply #'+ (apply #'cl-mapcar
                                   (lambda (&rest cells) (+ 3 (apply #'max (mapcar #'string-width cells))))
                                   columns rows)))
            width)
        (list :type "table" :id "scaling-settings" :fill "Role" :columns columns
              :align '("left" "right" "right" "right" "right" "right") :rows rows)
      (list :type "table" :id "scaling-settings" :fill "Values" :columns '("Role" "Values")
            :rows (mapcar (lambda (row)
                            (list (car row)
                                  (string-join (cl-mapcar (lambda (column value) (concat (downcase column) " " value))
                                                          (cdr columns) (cdr row))
                                               ", ")))
                          rows)))))

(defun agent-workspace--flow-scaling-settings (project width)
  "The settings PROJECT's scaling goes by, a component: a box.
The crew's limits, the roles excluded if any, then a row for each role that
can scale.  WIDTH, the pane's."
  ;; As `agent-workspace-scaling-options' merges them; what's wrong in them
  ;; is said as they're read, not as they're drawn.
  (let* ((options (car (agent-workspace--scaling-read project)))
         (roles (mapcar (pcase-lambda (`(,role . ,spec)) (append (list :role role) spec))
                        (agent-workspace-roles project)))
         (excluded (seq-filter (lambda (role) (member role (plist-get options :exclude-roles)))
                               (mapcar (lambda (row) (plist-get row :role)) roles)))
         (rows (seq-remove (lambda (row) (agent-workspace--scaling-out row options)) roles)))
    (agent-workspace--pulse-box
     "scaling-settings-box" "In force"
     (list :type "text" :id "scaling-settings-crew"
           :text (concat (format "The crew: max_agents %d, max_test_suites %d."
                                 (plist-get options :max-agents) (plist-get options :max-test-suites))
                         (and excluded (format "\nExcluded, never scaled: %s." (string-join excluded ", ")))))
     (if rows
         (agent-workspace--flow-scaling-settings-table
          (mapcar (lambda (row) (agent-workspace--flow-scaling-settings-row row options)) rows) width)
       (list :type "text" :id "scaling-settings" :face "muted" :text "No role of this project can scale."))
     (and rows
          (list :type "text" :id "scaling-settings-legend" :face "muted"
                :text "Bold: the role's own. Dimmed: the crew's, or the default.")))))

(defun agent-workspace--flow-scaling-did-line (open)
  "The line of what scaling did: \"▾ What scaling did\".
OPEN, it's listed under it."
  (agent-workspace--flow-scaling-line "What scaling did" 'scaling open
                                      (format "RET lists the last %d things it did" agent-workspace--flow-scaling-most)))

(defun agent-workspace--flow-scaling-did (entries reading agents now)
  "ENTRIES, the last things scaling did, at NOW, a component.  AGENTS: the crew.
READING, the crew's log is still being read.  None: a muted line why."
  (if entries
      (agent-workspace--pulse-box
       "scaling-did-box" (format "The last %d%s" (length entries) (if reading " · reading the log…" ""))
       (list :type "table" :id "scaling-did" :fill "Why"
             :columns '("When" "Action" "Agent" "Role" "Why")
             :rows (mapcar
                    (lambda (entry)
                      (pcase-let ((`(,words ,face) (or (cdr (assq (plist-get entry :action)
                                                                  agent-workspace--flow-scaling-actions))
                                                       (list (format "%s" (plist-get entry :action))))))
                        (agent-workspace--flow-scaling-cells
                         (plist-get entry :agent) (list (plist-get entry :time) (plist-get entry :action))
                         (list (propertize (agent-workspace--flow-scaling-time (plist-get entry :time) now)
                                           'face 'shadow)
                               (propertize words 'face face)
                               (agent-workspace--flow-scaling-agent (plist-get entry :agent) agents)
                               (or (plist-get entry :role) "")
                               (or (plist-get entry :why) "")))))
                    entries)))
    (list :type "text" :id "scaling-did" :face "muted"
          :text (cond (reading "…")
                      ((zerop agent-workspace-log-days)
                       "Not kept: the crew's log is off (agent-workspace-log-days 0).")
                      (t "Nothing yet: each agent it adds or removes shows here.")))))

(provide 'agent-workspace-flow-scaling)

;;; agent-workspace-flow-scaling.el ends here
