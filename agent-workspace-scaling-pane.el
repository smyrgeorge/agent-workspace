;;; agent-workspace-scaling-pane.el --- Scaling's bar and pane on the stage  -*- lexical-binding: t; -*-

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

;; What scaling (scaling-act.el) waits for and what it did, on the crew's
;; stage, as its monitors are (monitors-pane.el): a bar that opens into its
;; pane.
;;
;; A bar on the stage after the flow's, before the monitors', while the
;; project's crew.json has scaling on: "⇅  scaling · 5/8 · 22:36 removed
;; linus", the crew's agents of max_agents and the last thing it did; on its
;; right a limit that holds it back, or that the crew is paused.  RET, TAB or
;; a click opens its pane in place.  It isn't an agent: the keys that act on
;; one say so on it (app.el's `agent-workspace--current'); j and k on the
;; bars reach it, M-] and M-[ skip it.
;;
;; Its pane, drawn with Agent UI's components: what it waits for now, a line
;; for each role that has something to say, then the last things it did.  RET
;; or a click on a line opens its agent.
;;
;; NOW, FROM ITS OWN LOOKS
;; What it waits for is what its last look decided (its :decisions in the
;; variable `agent-workspace--scaling-runs'), never worked out again here:
;; the two can't disagree.  Why an agent that may go stays is asked as it is
;; at a look (scaling-remove.el).
;;
;; What it did are the scaling lines of the crew's log (log.el), kept after
;; Emacs restarts.
;;
;; Drawn again after each look (one a minute, one a moment after a change),
;; as the log is read, and as the app is drawn again.  No timer of its own.
;; Folded, only its line is made; its app not shown, nothing is.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)
(require 'agent-workspace-stage)
(require 'agent-workspace-log)
(require 'agent-workspace-pulse)
(require 'agent-workspace-scaling)
(require 'agent-workspace-scaling-decide)
(require 'agent-workspace-scaling-act)
(require 'agent-workspace-scaling-remove)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--favourites "agent-workspace-favourites")
(declare-function agent-workspace-issues-data "agent-workspace-issues")
(declare-function agent-workspace-paused-p "agent-workspace-pause")

(declare-function agent-ui-render "agent-ui-core")
(declare-function agent-ui-even-glyphs "agent-ui-core")

;; ====== VARIABLES ======

(defconst agent-workspace--scaling-pane-help
  "Scaling: RET, TAB or a click opens its pane"
  "What scaling's line says on hover, where its parts say nothing else.")

(defconst agent-workspace--scaling-pane-most 20
  "The things scaling did that its pane lists, at most.")

(defconst agent-workspace--scaling-pane-actions
  '((added "added") (woken "woken") (started "started again") (removed "removed")
    (failed "failed" error) (held "held" warning))
  "What scaling does, as its pane says it: (ACTION WORDS FACE) each.")

(defvar agent-workspace-scaling-mode-map (make-sparse-keymap)
  "Keys in scaling's pane (set in agent-workspace-keys.el).")

(defvar agent-workspace-scaling-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'agent-workspace-scaling-click)
    (define-key map [mouse-2] #'agent-workspace-scaling-click)
    map)
  "Keys on a line of scaling's pane that has an agent: a click, as RET.")

;; In scaling's pane's buffer: what it shows, its bar's too.
(defvar-local agent-workspace--scaling-pane-entries 'unread
  "In scaling's pane: the last things it did, as last read from the log.
See the function `agent-workspace--scaling-pane-entries'.")
(defvar-local agent-workspace--scaling-pane-drawn nil
  "In scaling's pane: what it shows, (WIDTH GRAPHIC COMPONENTS):
drawn again only when that changes.")
(defvar-local agent-workspace--scaling-pane-header nil
  "In scaling's pane: its header line as made, (WIDTH . TEXT).")

;; ====== ITS BUFFERS ======

(define-derived-mode agent-workspace-scaling-mode special-mode "Scaling"
  "What scaling waits for and what it did, in its pane on the stage."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil)
  (add-hook 'kill-buffer-hook #'agent-workspace--scaling-pane-killed-h nil t))

(defun agent-workspace--scaling-pane-killed-h ()
  "Scaling's pane killed (C-x k, any `kill-buffer'): folded as TAB folds it.
The cursor, if it was in it, on its bar.  Nothing while its app closes, or
it's folded.  In its `kill-buffer-hook'."
  (when-let* ((app (agent-workspace--app agent-workspace--scaling-pane-of))
              ((agent-workspace--scaling-pane-open-p app))
              (project (agent-workspace--app-project app)))
    (remhash app agent-workspace--scaling-pane-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (agent-workspace--view-killed app (agent-workspace--scaling-pane-bar-buffer project))))

(defun agent-workspace--scaling-pane-made (project mode name)
  "PROJECT's scaling's buffer in MODE, its pane's or its bar's.
Made the first time, named by NAME, a format of its folder's name."
  (let ((root (agent-workspace--root project)))
    (or (seq-find (lambda (buffer)
                    (and (equal (buffer-local-value 'agent-workspace--scaling-pane-of buffer) root)
                         (eq (buffer-local-value 'major-mode buffer) mode)))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer
                              (format name (file-name-nondirectory (directory-file-name root))))
          (funcall mode)
          (setq agent-workspace--scaling-pane-of root
                default-directory root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--scaling-pane-buffer (project)
  "PROJECT's scaling's pane (made the first time): what it shows too."
  (agent-workspace--scaling-pane-made project 'agent-workspace-scaling-mode "*scaling · %s*"))

(defun agent-workspace--scaling-pane-bar-buffer (project)
  "PROJECT's scaling's bar (made the first time): a bar, its keys a bar's."
  (agent-workspace--scaling-pane-made project 'agent-workspace-bar-mode " *bar · scaling · %s*"))

;; ====== WHAT IT DID ======

(defun agent-workspace--scaling-pane-read (project)
  "The last things scaling did in PROJECT, the newest first, from its log.
Its scaling lines (`agent-workspace-log-entries'),
`agent-workspace--scaling-pane-most' at most, each :agent by the name it
goes by now: one added as ada, renamed bea since, bea."
  (let ((names (make-hash-table :test #'equal))
        (found nil)
        (count 0))
    (cl-loop for entry in (agent-workspace-log-entries project)
             while (< count agent-workspace--scaling-pane-most)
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

(defun agent-workspace--scaling-pane-entries (project &optional again)
  "The last things scaling did in PROJECT, as last read; AGAIN, read now.
See `agent-workspace--scaling-pane-read'."
  (with-current-buffer (agent-workspace--scaling-pane-buffer project)
    (when (or again (eq agent-workspace--scaling-pane-entries 'unread))
      (setq agent-workspace--scaling-pane-entries (agent-workspace--scaling-pane-read project)))
    agent-workspace--scaling-pane-entries))

;; ====== IN WORDS ======

(defun agent-workspace--scaling-pane-time (time now)
  "TIME (a `float-time') as a clock says it, with its date if not NOW's day.
\"22:36\", \"2026-12-24 22:36\"."
  (format-time-string (if (equal (agent-workspace--pulse-day time) (agent-workspace--pulse-day now))
                          "%H:%M"
                        "%Y-%m-%d %H:%M")
                      time))

(defun agent-workspace--scaling-pane-did (entry)
  "ENTRY, a scaling line of the log, in a few words: \"removed linus\"."
  (let ((agent (plist-get entry :agent)))
    (pcase (plist-get entry :action)
      ('failed (if agent (concat agent " didn't start") (format "no %s started" (plist-get entry :role))))
      (action (format "%s %s" (or (cadr (assq action agent-workspace--scaling-pane-actions)) action)
                      (or agent (plist-get entry :role)))))))

(defun agent-workspace--scaling-pane-last (project now)
  "The last thing scaling did in PROJECT, at NOW, or nil: \"22:36 removed linus\".
Not a limit that holds it: that's no action.  With no log kept, what this
Emacs saw it do last."
  (if-let* ((entry (seq-find (lambda (entry) (not (eq (plist-get entry :action) 'held)))
                             (agent-workspace--scaling-pane-entries project))))
      (propertize (concat (agent-workspace--scaling-pane-time (plist-get entry :time) now) " "
                          (agent-workspace--scaling-pane-did entry))
                  'help-echo (format "The last thing scaling did: %s" (plist-get entry :why)))
    (when-let* ((did (agent-workspace--scaling-get project :did)))
      (propertize (concat (agent-workspace--scaling-pane-time (car did) now) " "
                          (car (split-string (cdr did) " by scaling: ")))
                  'help-echo (concat "The last thing scaling did: " (cdr did))))))

(defun agent-workspace--scaling-pane-held (project)
  "The limit that holds PROJECT's scaling back, in words, or nil if none does.
\"no builder added: the crew has 3 builders, and max_per_role is 3\"; of
several roles, the first, then how many more: \"... (+1)\"."
  (when-let* ((held (agent-workspace--scaling-get project :held)))
    (propertize (format "no %s added: %s%s" (plist-get (car held) :role)
                        (or (plist-get (car held) :held) (plist-get (car held) :why))
                        (if (cdr held) (format " (+%d)" (length (cdr held))) ""))
                'face 'warning
                'help-echo (mapconcat (lambda (decision)
                                        (format "No %s added: %s" (plist-get decision :role) (plist-get decision :why)))
                                      held "\n"))))

;; ====== ITS LINE ======

(defun agent-workspace--scaling-pane-line-of (project width &optional open folded)
  "PROJECT's scaling's line, WIDTH columns.
Its pane's header line (OPEN: tinted brighter) or its bar (FOLDED: ▸):
\"▸ ⇅  scaling · 5/8 · 22:36 removed linus\", lined up with the agents'
bars, the count in the warning colour while a limit holds; on its right
that limit (`agent-workspace--scaling-pane-held'), or that the crew is
paused, cut to fit."
  (let* ((sep (propertize " · " 'face 'agent-workspace-label))
         (paused (agent-workspace-paused-p project))
         (held (and (not paused) (agent-workspace--scaling-pane-held project)))
         (last (agent-workspace--scaling-pane-last project (float-time)))
         (left (concat (if folded "▸" "▾") " "
                       (agent-workspace-glyph 'scaling (and paused 'shadow)) " "
                       (if (and (fboundp 'agent-workspace--favourites) (agent-workspace--favourites project)) "  " "")
                       (propertize "scaling" 'face 'bold)
                       sep
                       (propertize (format "%d/%d" (length (agent-workspace--scaling-counted project))
                                           (agent-workspace--scaling-most project))
                                   'face (cond (paused 'shadow) (held 'warning))
                                   'help-echo "The crew's agents, of max_agents")
                       (and last (concat sep last))))
         (right (or (and paused (propertize "paused: nobody added or removed until Resume" 'face 'shadow))
                    held
                    ""))
         (right (agent-workspace--fit right (max 10 (- width (string-width left) 4)))))
    (agent-ui-even-glyphs
     (agent-workspace--tint (agent-workspace--at-right left (concat right " ") width t) 'shadow (if open 0.3 0.14)))))

(defun agent-workspace--scaling-pane-header-line ()
  "Scaling's pane's header line: its line (in its window's width).
Made again once it's drawn again (`agent-workspace--scaling-pane-redraw')."
  (when-let* ((project agent-workspace--scaling-pane-of))
    (let ((width (window-total-width)))
      (unless (eql (car agent-workspace--scaling-pane-header) width)
        (setq agent-workspace--scaling-pane-header
              (cons width (agent-workspace--percent-escaped
                           (agent-workspace--clickable
                            (agent-workspace--scaling-pane-line-of project width t nil)
                            agent-workspace-line-map t agent-workspace--scaling-pane-help)))))
      (cdr agent-workspace--scaling-pane-header))))

;; ====== NOW ======

(defun agent-workspace--scaling-pane-going (project decision now)
  "Who goes by DECISION, one of PROJECT's that removes one, at NOW, or nil.
A wait as `agent-workspace--scaling-pane-waits' has them: the first that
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

(defun agent-workspace--scaling-pane-waits (project now)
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
                           ('remove (agent-workspace--scaling-pane-going project decision now))
                           (_ (cond ((plist-get decision :limit)
                                     (list :why (format "no %s added: %s" (plist-get decision :role) why)
                                           :until t :held t))
                                    ((plist-get decision :until)
                                     (list :agent (car (plist-get decision :agents)) :why why
                                           :until (plist-get decision :until))))))))
         (append (list :role (plist-get decision :role)) wait))))
   (agent-workspace--scaling-get project :decisions)))

;; ====== ITS PANE ======

(defun agent-workspace--scaling-pane-cells (agent cells)
  "CELLS, a table's row about AGENT, a name or nil, each marked as its own.
`agent-workspace-scaling-agent' AGENT, or none: each line of a wrapped row
has it, for RET and a click (`agent-workspace--scaling-pane-lines')."
  (mapcar (lambda (cell) (propertize cell 'agent-workspace-scaling-agent (or agent 'none))) cells))

(defun agent-workspace--scaling-pane-agent (name agents)
  "NAME, an agent's or nil, as a cell: its avatar and name, one of AGENTS."
  (if name (agent-workspace--pulse-agent-label name agents) (propertize "–" 'face 'shadow)))

(defun agent-workspace--scaling-pane-now-box (project agents now)
  "What PROJECT's scaling waits for at NOW: a box.  AGENTS: its crew."
  (let ((text (lambda (text) (list :type "text" :id "now" :face "muted" :text text)))
        (unknown (agent-workspace--scaling-get project :unknown))
        (waits (agent-workspace--scaling-pane-waits project now)))
    (agent-workspace--pulse-box
     "now-box" "Now"
     (cond
      ((agent-workspace-paused-p project)
       (funcall text "The crew is paused: scaling adds and removes nobody until Resume (go)."))
      ((not (agent-workspace--scaling-get project :decisions))
       (funcall text "It looks at the queues in a moment."))
      (unknown (funcall text (format "It waits for the issues: %s." unknown)))
      ((not waits) (funcall text "It waits for nothing: no role needs one more agent, or one fewer."))
      (t
       (list :type "table" :id "now" :fill "Waits for"
             :columns '("Role" "Agent" "Waits for" "Until")
             :rows (mapcar
                    (lambda (wait)
                      (agent-workspace--scaling-pane-cells
                       (plist-get wait :agent)
                       (list (plist-get wait :role)
                             (agent-workspace--scaling-pane-agent (plist-get wait :agent) agents)
                             (propertize (plist-get wait :why) 'face (and (plist-get wait :held) 'warning))
                             (pcase (plist-get wait :until)
                               ('next "its next look")
                               ((and time (pred numberp)) (agent-workspace--scaling-pane-time time now))
                               (_ (propertize "–" 'face 'shadow 'help-echo "No time is known"))))))
                    waits)))))))

(defun agent-workspace--scaling-pane-did-box (project agents now)
  "The last things scaling did in PROJECT, at NOW: a box.  AGENTS: its crew."
  (let ((entries (agent-workspace--scaling-pane-entries project))
        (reading (agent-workspace--log-reading-p project)))
    (agent-workspace--pulse-box
     "did-box" (concat (if entries (format "What it did · the last %d" (length entries)) "What it did")
                       (if reading " · reading the log…" ""))
     (if entries
         (list :type "table" :id "did" :fill "Why"
               :columns '("When" "Action" "Agent" "Role" "Why")
               :rows (mapcar
                      (lambda (entry)
                        (pcase-let ((`(,words ,face) (or (cdr (assq (plist-get entry :action)
                                                                    agent-workspace--scaling-pane-actions))
                                                         (list (format "%s" (plist-get entry :action))))))
                          (agent-workspace--scaling-pane-cells
                           (plist-get entry :agent)
                           (list (propertize (agent-workspace--scaling-pane-time (plist-get entry :time) now)
                                             'face 'shadow)
                                 (propertize words 'face face)
                                 (agent-workspace--scaling-pane-agent (plist-get entry :agent) agents)
                                 (or (plist-get entry :role) "")
                                 (or (plist-get entry :why) "")))))
                      entries))
       (list :type "text" :id "did" :face "muted"
             :text (cond (reading "…")
                         ((zerop agent-workspace-log-days)
                          "Not kept: the crew's log is off (agent-workspace-log-days 0).")
                         (t "Nothing yet: each agent it adds or removes shows here.")))))))

(defun agent-workspace--scaling-pane-components (project now)
  "PROJECT's scaling's pane at NOW, as Agent UI's components (plists)."
  (let ((agents (agent-workspace-agents project)))
    (list (agent-workspace--scaling-pane-now-box project agents now)
          (agent-workspace--scaling-pane-did-box project agents now))))

(defun agent-workspace--scaling-pane-lines ()
  "Each line of the current buffer that is a row's, its agent's all along.
One with an agent is clicked, and hovered as `highlight'."
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (let* ((start (line-beginning-position))
             (end (line-end-position))
             (at (text-property-not-all start end 'agent-workspace-scaling-agent nil))
             (agent (and at (get-text-property at 'agent-workspace-scaling-agent))))
        (when agent
          (put-text-property start end 'agent-workspace-scaling-agent agent))
        (when (stringp agent)
          (add-text-properties start end (list 'keymap agent-workspace-scaling-line-map 'mouse-face 'highlight
                                               'help-echo (format "RET or a click: %s's pane" agent)))))
      (forward-line 1))))

(defun agent-workspace--scaling-pane-draw (buffer)
  "BUFFER, scaling's pane, drawn, if a window shows it and it changed.
In its window's width; the cursor and the window's start kept."
  (with-current-buffer buffer
    (when-let* ((window (get-buffer-window buffer t)))
      (agent-workspace--in-drawing-frame
        (let* ((ctx (agent-workspace--pulse-context window))
               (components (agent-workspace--scaling-pane-components agent-workspace--scaling-pane-of (float-time)))
               (drawn (list (plist-get ctx :width) (plist-get ctx :graphic) components)))
          (unless (equal-including-properties drawn agent-workspace--scaling-pane-drawn)
            (let ((inhibit-read-only t)
                  (point (window-point window))
                  (start (window-start window)))
              (erase-buffer)
              (insert "\n" (agent-ui-even-glyphs
                            (mapconcat (lambda (component) (agent-ui-render component ctx)) components "\n\n"))
                      "\n")
              (agent-workspace--scaling-pane-lines)
              (setq agent-workspace--scaling-pane-drawn drawn)
              (goto-char (min point (point-max)))
              (set-window-start window (min start (point-max)) t)
              (set-window-point window (point)))))))))

;; ====== DRAWN AGAIN ======

(defun agent-workspace--scaling-pane-redraw (app)
  "APP's scaling's bar, or its pane and its header line, drawn again.
Only the one its frame shows.  Called as APP is drawn again (app.el's
`agent-workspace--redraw')."
  (when-let* ((project (agent-workspace--app-project app))
              ((agent-workspace--scaling-pane-on-p project))
              ((agent-workspace--shown-p app))
              (pane (agent-workspace--scaling-pane-buffer project)))
    (with-current-buffer pane
      (setq agent-workspace--scaling-pane-header nil))
    (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
      (let ((buffer (window-buffer window)))
        (cond ((eq buffer pane)
               (agent-workspace--scaling-pane-draw pane)
               (with-current-buffer pane (force-mode-line-update)))
              ((equal (buffer-local-value 'agent-workspace--scaling-pane-of buffer) project)
               (agent-workspace--bar-draw window)))))))

(defun agent-workspace--scaling-pane-update (project)
  "PROJECT's scaling looked, was turned on or off, or its log was read.
Its bar and pane drawn again, the log's lines read again; the stage laid
out again if its bar came or went.  Nothing while its app isn't shown."
  (when-let* ((app (agent-workspace--app project))
              ((not agent-workspace--closing))
              ((agent-workspace--shown-p app)))
    (when (agent-workspace--scaling-pane-on-p project)
      (agent-workspace--scaling-pane-entries project t))
    (with-selected-frame (agent-workspace--app-frame app)
      (unless (equal (agent-workspace--plan app) (agent-workspace--app-plan app))
        (agent-workspace--retile app))
      (agent-workspace--scaling-pane-redraw app))))

;; ====== ON THE STAGE ======

(defun agent-workspace--scaling-pane-show (window project open)
  "PROJECT's scaling in WINDOW, on its stage.
Stage.el's `agent-workspace--stack' stacks it.  OPEN: its pane, its line
its header line; else its bar.  The log read again: what changed while the
app wasn't shown too."
  (agent-workspace--scaling-pane-entries project t)
  (set-window-dedicated-p window nil)
  (set-window-parameter window 'agent-workspace-side nil)
  (set-window-display-table window nil)
  (dolist (parameter '(mode-line-format tab-line-format))
    (set-window-parameter window parameter 'none))
  (set-window-fringes window 0 0)
  (set-window-margins window 0 0)
  (if (not open)
      (progn (set-window-buffer window (agent-workspace--scaling-pane-bar-buffer project))
             (set-window-parameter window 'header-line-format 'none)
             (agent-workspace--bar-draw window))
    (let ((buffer (agent-workspace--scaling-pane-buffer project)))
      (with-current-buffer buffer
        (setq agent-workspace--scaling-pane-header nil))
      (set-window-buffer window buffer)
      (set-window-parameter window 'header-line-format '(:eval (agent-workspace--scaling-pane-header-line)))
      (agent-workspace--scaling-pane-draw buffer))))

(defun agent-workspace--scaling-pane-open (app &optional go)
  "APP's scaling's pane opened on its stage, every other pane folded.
The stage shown if something was in its place (the Activity panel full
size, the branches, an issue).  GO: the cursor in its pane."
  (let ((project (agent-workspace--app-project app)))
    (unless (agent-workspace--scaling-pane-on-p project)
      (user-error "Scaling is off: \"enabled\" in crew.json's settings' scaling turns it on"))
    (agent-workspace--fold-panels app)
    (puthash app t agent-workspace--scaling-pane-opened)
    (setf (agent-workspace--app-open app) nil)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
      (if (eq (agent-workspace--app-view app) 'stage)
          (agent-workspace--retile app)
        (setf (agent-workspace--app-view app) 'stage)
        (agent-workspace-layout app))
      (agent-workspace--redraw app)
      (when-let* ((go)
                  (window (get-buffer-window (agent-workspace--scaling-pane-buffer project))))
        (select-window window)))))

(defun agent-workspace--scaling-pane-toggle (app)
  "APP's scaling's pane opened (the cursor in it), or folded (all folded)."
  (if (not (agent-workspace--scaling-pane-open-p app))
      (agent-workspace--scaling-pane-open app (not (derived-mode-p 'agent-workspace-issues-mode)))
    (let ((project (agent-workspace--app-project app)))
      (remhash app agent-workspace--scaling-pane-opened)
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
      (agent-workspace--retile app)
      (when-let* ((window (get-buffer-window (agent-workspace--scaling-pane-bar-buffer project))))
        (select-window window)))))

;; ====== ITS KEYS ======

(defun agent-workspace-scaling-visit ()
  "The agent of the line at point selected, the cursor in its pane.
RET or a click in scaling's pane.  One that left the crew, or a line about
no agent (a limit, one that couldn't be made): said."
  (interactive)
  (let ((project (or agent-workspace--scaling-pane-of (user-error "Not in scaling's pane")))
        (name (get-text-property (point) 'agent-workspace-scaling-agent)))
    (cond ((not name) (user-error "No agent here"))
          ((not (stringp name)) (message "This line is about no agent"))
          ((agent-workspace-agent name project)
           (agent-workspace-select (agent-workspace-agent name project) t))
          (t (message "%s left the crew" name)))))

(defun agent-workspace-scaling-click (event)
  "A click (EVENT) on a line of scaling's pane: as RET there."
  (interactive "e")
  (posn-set-point (event-start event))
  (agent-workspace-scaling-visit))

(provide 'agent-workspace-scaling-pane)

;;; agent-workspace-scaling-pane.el ends here
