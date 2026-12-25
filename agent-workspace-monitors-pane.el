;;; agent-workspace-monitors-pane.el --- The monitors' bar and pane on the stage  -*- lexical-binding: t; -*-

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

;; The crew's monitors (monitors.el) on its stage, as its pulse is
;; (pulse.el): a bar that opens into its pane.
;;
;; A bar on the stage after the pulse's, last, always in view: the stage's
;; last row when the bars are more than fit (stage.el).  Only while the
;; project has monitors.  "◎ monitors", an icon where an agent's avatar
;; is, so it isn't read as one: folded, how many monitors are on, off
;; and paused (and not trusted or refused, standing out); on its right the
;; last firing and its outcome ("unstick fired 10m ago: linus moved"),
;; then what fires next ("next: standup 09:00"), both if they fit, else
;; the last firing alone.  RET, TAB or a click opens its pane in place, as
;; the pulse's.  It isn't an agent: the keys that act on one say so on it
;; (app.el's `agent-workspace--current'); j and k on the bars reach it,
;; M-] and M-[ skip it.
;;
;; Its pane, drawn with Agent UI's components: a toolbar (Pause all while
;; one is on, Resume all while one is paused, Reload), the monitors (each
;; its status, its buttons, when, what it does, when it last fired and
;; its outcome, when it fires next, where it comes from when some aren't
;; the project's own), the temporary ones in a box of their own while
;; there are some (how each ends and who made it too), those of both that
;; don't run and why, then the recent firings (when, the monitor, its
;; agent, what it did, the outcome: those waiting for theirs, then the
;; crew's log's).  Its keys: RET opens the monitor's file, x fires it now,
;; p pauses or resumes it, gr reads them again, ? lists the keys; on a
;; monitor's row, or one picked.  Its
;; buttons, Agent UI's (a click or RET), do the same: a row's Pause or
;; Resume, Fire and Open on its monitor.  They put no prompt into a
;; session, as on a canvas: the pane's `agent-ui-action-function' runs
;; its own commands.
;;
;; Drawn again as a monitor's status changes (its handler of
;; `agent-workspace-monitor-functions'), the stage laid out again if its
;; bar came or went; and as its times change (a timer, while its app is
;; shown).  `agent-workspace-monitors-bar' nil: no bar.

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
(require 'agent-workspace-monitors)
(require 'agent-workspace-pulse)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--favourites "agent-workspace-favourites")

(declare-function agent-ui-render "agent-ui-core")
(declare-function agent-ui-even-glyphs "agent-ui-core")

(defvar agent-ui-action-function)
(defvar agent-ui-answer-function)

;; ====== VARIABLES ======

(defcustom agent-workspace-monitors-bar t
  "Non-nil: a crew's app shows its monitors' bar on the stage, last.

Non-nil: a crew's app shows its monitors' bar on the stage after every
agent's and the pulse's (its last row when they're more than fit), when
the project has monitors: how many are on and paused, the last firing
and its outcome, what fires next.  RET or TAB opens its pane: the
monitors and their recent firings.  nil: no bar.  Set with `setopt' or
Customize while an app runs, it's laid out again at once."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'agent-workspace--pulse-relayout-all)
           (agent-workspace--pulse-relayout-all)))
  :group 'agent-workspace)

(defconst agent-workspace--monitors-help
  "The crew's monitors: RET, TAB or a click opens their pane"
  "What the monitors' line says on hover, where its parts say nothing else.")

(defconst agent-workspace--monitors-firings 15
  "The recent firings the monitors' pane shows, at most.")

(defvar agent-workspace-monitors-mode-map (make-sparse-keymap)
  "Keys in the monitors' pane (set in agent-workspace-keys.el).")

;; In the monitors' pane's buffer: what it shows, its bar's too.
(defvar-local agent-workspace--monitors-kept nil
  "In the monitors' pane: their figures as last worked out, its bar's too.
See the function `agent-workspace--monitors-figures'.")
(defvar-local agent-workspace--monitors-drawn nil
  "In the monitors' pane: what it shows, (WIDTH GRAPHIC COMPONENTS):
drawn again only when that changes.")
(defvar-local agent-workspace--monitors-header nil
  "In the monitors' pane: its header line as made, (WIDTH . TEXT).")
(defvar-local agent-workspace--monitors-timer nil
  "In the monitors' pane: its drawing to come as a time it shows changes.")
(defvar-local agent-workspace--monitors-drawing-soon nil
  "In the monitors' pane: its drawing to come (a timer), a monitor changed.")

;; ====== ITS BUFFERS ======

(define-derived-mode agent-workspace-monitors-mode special-mode "Monitors"
  "The crew's monitors and their firings, in their pane on the stage."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              ;; Its buttons, Agent UI's, run its own commands: pressed,
              ;; one would put its prompt into a canvas's session, and
              ;; there's none here.  Hovered, each says what it does
              ;; (`agent-ui-action-help'), not a prompt.
              agent-ui-action-function #'agent-workspace--monitors-press
              agent-ui-answer-function #'agent-workspace--monitors-press)
  (add-hook 'kill-buffer-hook #'agent-workspace--monitors-killed-h nil t))

(defun agent-workspace--monitors-killed-h ()
  "The monitors' pane killed (C-x k, any `kill-buffer'): folded as TAB folds it.
The cursor, if it was in it, on its bar.  Nothing while its app closes,
or it's folded.  Its timers dropped.  In its `kill-buffer-hook'."
  (dolist (timer (list agent-workspace--monitors-timer agent-workspace--monitors-drawing-soon))
    (when (timerp timer)
      (cancel-timer timer)))
  (when-let* ((app (agent-workspace--app agent-workspace--monitors-of))
              ((agent-workspace--monitors-open-p app))
              (project (agent-workspace--app-project app)))
    (remhash app agent-workspace--monitors-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (agent-workspace--view-killed app (agent-workspace--monitors-bar-buffer project))))

(defun agent-workspace--monitors-find (project mode)
  "PROJECT's monitors' buffer in MODE (their pane's or their bar's), if made."
  (let ((root (agent-workspace--root project)))
    (seq-find (lambda (buffer)
                (and (equal (buffer-local-value 'agent-workspace--monitors-of buffer) root)
                     (eq (buffer-local-value 'major-mode buffer) mode)))
              (agent-workspace--app-buffers project))))

(defun agent-workspace--monitors-buffer (project)
  "PROJECT's monitors' pane (made the first time): what it shows too."
  (or (agent-workspace--monitors-find project 'agent-workspace-monitors-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format "*monitors · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-monitors-mode)
          (setq agent-workspace--monitors-of root
                default-directory root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--monitors-bar-buffer (project)
  "PROJECT's monitors' bar (made the first time): a bar, its keys a bar's."
  (or (agent-workspace--monitors-find project 'agent-workspace-bar-mode)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format " *bar · monitors · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-bar-mode)
          (setq agent-workspace--monitors-of root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

;; ====== WHAT IT SHOWS ======

(defun agent-workspace--monitors-any-p (project)
  "Non-nil if PROJECT's crew has monitors: their files, read as it opened."
  (and (plist-get (agent-workspace--monitors-state project) :monitors) t))

(defun agent-workspace--monitors-pending (monitor)
  "MONITOR's firings waiting for their outcome, as its log will have them.
Plists, as `agent-workspace--monitor-entry-firing' gives them: :outcome
nil, its agent's name the one watched."
  (mapcar (lambda (firing)
            (let ((event (plist-get firing :event)))
              (list :time (plist-get firing :fired)
                    :agent (agent-workspace-agent-name (plist-get firing :watch))
                    :issue (plist-get event :issue) :event (plist-get event :kind) :try (plist-get firing :try)
                    :did (plist-get firing :did) :did-whole (plist-get firing :did-whole)
                    :outcome nil :error nil :by-you (plist-get event :by-you))))
          (plist-get monitor :pending)))

(defun agent-workspace-monitor-pending (project name)
  "PROJECT's monitor NAME's firings waiting for their outcome, oldest first.
Plists, as a status's :last (`agent-workspace-monitors'), as its crew's
log will have them once their outcome is known: :time, :agent (the one
watched), :issue, :event, :try, :did, :did-whole, :by-you, and :outcome
and :error nil.  nil if it has none, or its crew isn't open."
  (when-let* ((monitor (agent-workspace--monitor-get project name)))
    (agent-workspace--monitors-pending monitor)))

(defun agent-workspace--monitors-row (monitor)
  "MONITOR (its crew's, as it keeps it) as its pane shows it, a plist.
:name, :status and :why, :origin-text, :when-text, :last and :next as
`agent-workspace-monitors' gives them (not whether it's trusted: its
status says, and asking costs); :do-text, its message's text whole, not
cut (\"send to ada: Monitor unstick: an agent has stalled (below)...\" to
its end); :pending, its firings waiting for their outcome
\(`agent-workspace--monitors-pending'); :temporary, :ends-text and
:made-by, how a temporary one ends (\"once, until 18:30\") and the agent
that made it (nil: the shell)."
  (list :name (plist-get monitor :name)
        :status (plist-get monitor :status)
        :why (plist-get monitor :why)
        :origin-text (agent-workspace--monitor-origin-text monitor)
        :temporary (plist-get monitor :temporary)
        :ends-text (agent-workspace--monitor-ends-text monitor)
        :made-by (plist-get monitor :made-by)
        :when-text (agent-workspace--monitor-when-text (plist-get monitor :when))
        :do-text (agent-workspace--monitor-do-text (plist-get monitor :do) t)
        :last (plist-get monitor :last)
        :next (and (eq (plist-get monitor :status) 'on)
                   (or (plist-get monitor :due) (agent-workspace--monitor-next-try monitor)))
        :pending (agent-workspace--monitors-pending monitor)))

(defun agent-workspace--monitors-tally (monitors)
  "How many of MONITORS (rows) have each status, a plist.
\(:on 3 :off 0 :paused 1 :untrusted 0 :refused 0)."
  (mapcan (lambda (status)
            (list (intern (format ":%s" status))
                  (seq-count (lambda (monitor) (eq (plist-get monitor :status) status)) monitors)))
          (list 'on 'off 'paused 'untrusted 'refused)))

(defun agent-workspace--monitors-figures (project now)
  "PROJECT's monitors as their bar and pane show them, at NOW: a plist.

:monitors, each as its pane shows it (`agent-workspace--monitors-row');
:on, :off, :paused, :untrusted and :refused, how many; :firings, the
recent firings, the newest first, (NAME . FIRING) each, those waiting
for their outcome and the crew's log's, `agent-workspace--monitors-firings'
at most; :last, the newest of them; :next, the first to fire, (NAME .
TIME); :log-reading, non-nil while the crew's log is read; :now."
  (let* ((root (agent-workspace--root project))
         (monitors (mapcar #'agent-workspace--monitors-row
                           (plist-get (agent-workspace--monitors-state root) :monitors)))
         (logged (cl-loop for entry in (agent-workspace-log-entries root)
                          when (eq (plist-get entry :kind) 'monitor)
                          collect (cons (plist-get entry :monitor) (agent-workspace--monitor-entry-firing entry))))
         (firings (seq-take (seq-sort-by (lambda (pair) (or (plist-get (cdr pair) :time) 0)) #'>
                                         (append (cl-loop for monitor in monitors
                                                          append (mapcar (lambda (firing)
                                                                           (cons (plist-get monitor :name) firing))
                                                                         (plist-get monitor :pending)))
                                                 logged))
                            agent-workspace--monitors-firings))
         (next (car (seq-sort-by #'cdr #'<
                                 (cl-loop for monitor in monitors
                                          when (plist-get monitor :next)
                                          collect (cons (plist-get monitor :name) (plist-get monitor :next)))))))
    (append (list :monitors monitors)
            (agent-workspace--monitors-tally monitors)
            (list :firings firings :last (car firings) :next next
                  :log-reading (agent-workspace--log-reading-p root)
                  :now now))))

(defun agent-workspace--monitors-figures-of (project &optional again)
  "PROJECT's monitors' figures, as last worked out; AGAIN (or none yet), now."
  (with-current-buffer (agent-workspace--monitors-buffer project)
    (or (and (not again) agent-workspace--monitors-kept)
        (setq agent-workspace--monitors-kept (agent-workspace--monitors-figures project (float-time))))))

;; ====== IN WORDS ======

(defun agent-workspace--monitors-ago (time now)
  "TIME (a `float-time') as long before NOW: \"10m ago\", \"2h ago\"."
  (concat (agent-workspace--pulse-duration (max 0 (- now time)) t) " ago"))

(defun agent-workspace--monitors-at-time (time now)
  "TIME (a `float-time') as a clock says it, on NOW's day or another.
\"09:00\" on NOW's day, \"Mon 09:00\" on another."
  (format-time-string (if (equal (agent-workspace--pulse-day time) (agent-workspace--pulse-day now))
                          "%H:%M"
                        "%a %H:%M")
                      time))

(defun agent-workspace--monitors-outcome (firing)
  "FIRING's outcome in words, in its face: \"linus moved\", \"failed: ...\".
Waiting for it (:outcome nil): \"watching linus\"."
  (let ((agent (plist-get firing :agent)))
    (pcase (plist-get firing :outcome)
      ('nil (propertize (if agent (format "watching %s" agent) "…") 'face 'shadow))
      ('moved (propertize (format "%s moved" agent) 'face 'success))
      ('still (propertize (format "%s didn't move" agent) 'face 'warning))
      ('gone (propertize (format "%s left the crew" agent) 'face 'shadow))
      ('done "done")
      ('failed (propertize (if (plist-get firing :error) (concat "failed: " (plist-get firing :error)) "failed")
                           'face 'error))
      ('told (propertize "told you" 'face 'warning))
      ('unknown (propertize "not known: the crew closed" 'face 'shadow))
      (outcome (format "%s" outcome)))))

(defun agent-workspace--monitors-counts (figures)
  "FIGURES' monitors on, off, paused, not trusted and refused, in words.
\"3 on · 1 paused\"; those off, paused, not trusted or refused only if
any, the last two standing out: \"2 on · 1 not trusted · 1 refused\"."
  (let ((sep (propertize " · " 'face 'agent-workspace-label)))
    (string-join
     (cl-loop for (key words face help) in '((:on "on" nil "on: they fire")
                                             (:off "off" shadow "off: a file of its name turns it off")
                                             (:paused "paused" shadow "paused: p in their pane resumes one")
                                             (:untrusted "not trusted" warning
                                                         "not trusted yet: M-x agent-workspace-trust-monitor")
                                             (:refused "refused" error "refused: their files are wrong"))
              for n = (plist-get figures key)
              when (or (eq key :on) (> n 0))
              collect (propertize (format "%d %s" n words) 'face face
                                  'help-echo (format "%d %s %s" n (if (= n 1) "monitor" "monitors") help)))
     sep)))

(defun agent-workspace--monitors-last-text (figures)
  "FIGURES' last firing in words, or nil if none.
\"unstick fired 10m ago: linus moved\"; one with no agent to watch, what
it did: \"nightly fired 2h ago: started review-12\"."
  (when-let* ((last (plist-get figures :last)))
    (let ((firing (cdr last)))
      (propertize (concat (car last) " fired "
                          (agent-workspace--monitors-ago (plist-get firing :time) (plist-get figures :now))
                          ": "
                          (if (eq (plist-get firing :outcome) 'done)
                              (or (plist-get firing :did) "done")
                            (agent-workspace--monitors-outcome firing)))
                  'help-echo (format "The last firing: %s%s" (car last)
                                     (if (plist-get firing :did) (concat ", " (plist-get firing :did)) ""))))))

(defun agent-workspace--monitors-next-text (figures)
  "FIGURES' next firing in words, nil if none: \"next: standup 09:00\"."
  (when-let* ((next (plist-get figures :next)))
    (propertize (format "next: %s %s" (car next) (agent-workspace--monitors-at-time (cdr next) (plist-get figures :now)))
                'face 'shadow
                'help-echo "The next firing: a schedule's, or an event's next try")))

;; ====== ITS LINE ======

(defun agent-workspace--monitors-line (figures width &optional open folded gutter)
  "The monitors' line from FIGURES, WIDTH columns.

The monitors' line from FIGURES, WIDTH columns: their pane's header line
\(OPEN: their pane the open one, tinted brighter) or their bar (FOLDED:
▸): \"▸ ◎  monitors · 3 on · 1 paused\", its icon (the monitor glyph,
two columns) and name where an agent's bar has its avatar and name
\(GUTTER: two blanks before its name, as the agents' names have with a
favourite's star among them); on its right the last firing and its
outcome, then the next firing (`agent-workspace--monitors-last-text',
`agent-workspace--monitors-next-text'): both if they fit, else the last
firing, cut to fit."
  (let* ((sep (propertize " · " 'face 'agent-workspace-label))
         (left (concat (if folded "▸" "▾") " "
                       (agent-workspace-glyph 'monitor) " "
                       (if gutter "  " "")
                       (propertize "monitors" 'face 'bold)
                       sep
                       (agent-workspace--monitors-counts figures)))
         (last (agent-workspace--monitors-last-text figures))
         (next (agent-workspace--monitors-next-text figures))
         (room (- width (string-width left) 4))
         (right (cond ((and last next (<= (+ (string-width last) 3 (string-width next)) room))
                       (concat last sep next))
                      (last (agent-workspace--fit last (max 10 room)))
                      ((and next (<= (string-width next) room)) next)
                      (t "")))
         (line (agent-workspace--at-right left (concat right " ") width t)))
    (agent-ui-even-glyphs (agent-workspace--tint line 'shadow (if open 0.3 0.14)))))

(defun agent-workspace--monitors-line-of (project width &optional open folded)
  "PROJECT's monitors' line, WIDTH columns, their figures as last worked out.
See `agent-workspace--monitors-line' (OPEN, FOLDED)."
  (agent-workspace--monitors-line (agent-workspace--monitors-figures-of project) width open folded
                                  (and (fboundp 'agent-workspace--favourites)
                                       (agent-workspace--favourites project) t)))

(defun agent-workspace--monitors-header-line ()
  "The monitors' pane's header line: their line (in its window's width).
Made again once their figures change (`agent-workspace--monitors-redraw')."
  (when-let* ((project agent-workspace--monitors-of))
    (let ((width (window-total-width)))
      (if (eql (car agent-workspace--monitors-header) width)
          (cdr agent-workspace--monitors-header)
        (cdr (setq agent-workspace--monitors-header
                   (cons width (agent-workspace--percent-escaped
                                (agent-workspace--clickable
                                 (agent-workspace--monitors-line-of project width t nil)
                                 agent-workspace-line-map t agent-workspace--monitors-help)))))))))

;; ====== ITS PANE ======

(defun agent-workspace--monitors-name (name)
  "NAME, a monitor's, in its pane: bold, its row's monitor for its keys."
  (propertize name 'face 'bold 'agent-workspace-monitor name))

(defun agent-workspace--monitors-cells (name cells)
  "CELLS, a table's row of the monitor NAME, each cell its monitor's.
Its `agent-workspace-monitor' NAME, as its name's: a row wrapped onto
several lines (its Do, its Did, its Why) has it on each, for its keys
\(`agent-workspace--monitors-rows').  A cell of buttons as it is: its
labels have it (`agent-workspace--monitors-buttons')."
  (mapcar (lambda (cell) (if (stringp cell) (propertize cell 'agent-workspace-monitor name) cell)) cells))

(defun agent-workspace--monitors-buttons (monitor)
  "MONITOR's buttons (a row) in its pane: a table's cell of Agent UI's.
Pause and Fire on one on, Resume on one paused, Open on each: one off,
not trusted or refused has Open alone.  Each a prompt for the pane's
`agent-workspace--monitors-press', the verb and the monitor's name:
\(:button \"Pause\" :prompt \"pause unstick\" :help ...).  Its label
its monitor's, as its row's cells (`agent-workspace--monitors-cells')."
  (let ((name (plist-get monitor :name)))
    (mapcar (pcase-lambda (`(,label ,verb ,help))
              (list :button (propertize label 'agent-workspace-monitor name)
                    :prompt (concat verb " " name)
                    :help help))
            (append (pcase (plist-get monitor :status)
                      ('on '(("Pause" "pause" "pause it: it fires nothing until resumed (p)")
                             ("Fire" "fire" "fire it now, as its :when would (x)")))
                      ('paused '(("Resume" "resume" "resume it: it fires again (p)"))))
                    '(("Open" "open" "open its file (RET)"))))))

(defun agent-workspace--monitors-status (monitor)
  "MONITOR's status in words, in its face.
On, off, paused, not trusted, refused."
  (pcase (plist-get monitor :status)
    ('on (propertize "on" 'face 'success))
    ('off (propertize "off" 'face 'shadow 'help-echo (plist-get monitor :why)))
    ('paused (propertize "paused" 'face 'shadow 'help-echo "p resumes it"))
    ('untrusted (propertize "not trusted" 'face 'warning 'help-echo (plist-get monitor :why)))
    ('refused (propertize "refused" 'face 'error 'help-echo (plist-get monitor :why)))
    (status (format "%s" status))))

(defun agent-workspace--monitors-maker (monitor agents)
  "Who made MONITOR (a row), a temporary one: its agent's avatar and name.
One of AGENTS, the crew; \"shell\", dimmed, when no agent did."
  (if (plist-get monitor :made-by)
      (agent-workspace--pulse-agent-label (plist-get monitor :made-by) agents)
    (propertize "shell" 'face 'shadow)))

(defun agent-workspace--monitors-table (id title monitors now &optional more last-more)
  "A box of MONITORS (rows) at NOW, ID its table's, TITLE before its counts.
Nil if there are none.  A monitor a row: its name, its status (a paused
one marked so), its buttons (`agent-workspace--monitors-buttons': beside
its status, kept when a narrow pane leaves the last columns out), when
it fires, what it does (its message whole, wrapped onto as many lines as
it needs, the row as tall), when it last fired and its outcome (one
waiting for it, watching its agent), when it fires next.  MORE, columns
after when it fires, and LAST-MORE, columns at the end: (NAME .
FUNCTION) each, FUNCTION giving a monitor's cell."
  (when monitors
    (let ((dash (propertize "–" 'face 'shadow)))
      (agent-workspace--pulse-box
       (concat id "-box")
       (format "%s · %d · %s" title (length monitors)
               (agent-workspace--monitors-counts (agent-workspace--monitors-tally monitors)))
       (list :type "table" :id id :fill "Do"
             :columns (append '("Monitor" "Status" "" "When") (mapcar #'car more)
                              '("Do" "Last fired" "Outcome" "Next") (mapcar #'car last-more))
             :align (append '("left" "left" "left" "left") (mapcar (lambda (_) "left") more)
                            '("left" "right" "left" "right") (mapcar (lambda (_) "left") last-more))
             :rows (mapcar
                    (lambda (monitor)
                      (let ((last (or (car (last (plist-get monitor :pending))) (plist-get monitor :last)))
                            (cell (lambda (column) (funcall (cdr column) monitor))))
                        (agent-workspace--monitors-cells
                         (plist-get monitor :name)
                         (append
                          (list (agent-workspace--monitors-name (plist-get monitor :name))
                                (agent-workspace--monitors-status monitor)
                                (agent-workspace--monitors-buttons monitor)
                                (plist-get monitor :when-text))
                          (mapcar cell more)
                          (list (plist-get monitor :do-text)
                                (if last (agent-workspace--monitors-ago (plist-get last :time) now) dash)
                                (if last (agent-workspace--monitors-outcome last) dash)
                                (if (plist-get monitor :next)
                                    (agent-workspace--monitors-at-time (plist-get monitor :next) now)
                                  dash))
                          (mapcar cell last-more)))))
                    monitors))))))

(defun agent-workspace--monitors-table-box (figures)
  "The monitors that stay, from FIGURES: a box, or nil if none.
Its table (`agent-workspace--monitors-table'), with where each comes
from, last (\"starter, :when changed by project\"): that column only when
one comes from a starter or a file of yours, not all from the project's
own."
  (let ((monitors (seq-remove (lambda (monitor) (plist-get monitor :temporary)) (plist-get figures :monitors))))
    (agent-workspace--monitors-table
     "monitors" "Monitors" monitors (plist-get figures :now) nil
     (and (seq-some (lambda (monitor) (not (equal (or (plist-get monitor :origin-text) "project") "project")))
                    monitors)
          (list (cons "From" (lambda (monitor)
                               (propertize (or (plist-get monitor :origin-text) "") 'face 'shadow))))))))

(defun agent-workspace--monitors-temporary-box (figures agents)
  "The temporary monitors, from FIGURES: a box, or nil if none.
Its table (`agent-workspace--monitors-table'), with how each ends
\(\"once, until 18:30\") and who made it (one of AGENTS, the crew, or
\"shell\"), after when it fires: kept in a narrow pane."
  (agent-workspace--monitors-table
   "temporary" "Temporary monitors"
   (seq-filter (lambda (monitor) (plist-get monitor :temporary)) (plist-get figures :monitors))
   (plist-get figures :now)
   (list (cons "Ends" (lambda (monitor) (or (plist-get monitor :ends-text) "")))
         (cons "Made by" (lambda (monitor) (agent-workspace--monitors-maker monitor agents))))))

(defun agent-workspace--monitors-idle-box (figures)
  "The monitors that don't run and why, from FIGURES: a box, or nil if none.
Not trusted yet, or refused (its file wrong, or calling what waits)."
  (when-let* ((idle (seq-filter (lambda (monitor) (memq (plist-get monitor :status) '(untrusted refused)))
                                (plist-get figures :monitors))))
    (agent-workspace--pulse-box
     "idle-box" (format "Not running · %d" (length idle))
     (list :type "table" :id "idle" :fill "Why"
           :columns '("Monitor" "Status" "Why")
           :rows (mapcar (lambda (monitor)
                           (agent-workspace--monitors-cells
                            (plist-get monitor :name)
                            (list (agent-workspace--monitors-name (plist-get monitor :name))
                                  (agent-workspace--monitors-status monitor)
                                  (or (plist-get monitor :why) ""))))
                         idle)))))

(defun agent-workspace--monitors-firings-box (figures agents)
  "The recent firings, from FIGURES: a box, its table.
The newest first: when, the monitor, its agent (one of AGENTS, the crew:
its avatar and name), what it did (\"by you:\" before one you fired; a
message it sent whole, every line, as the Do column has it, cut only in
a firing logged before it was kept; wrapped onto as many lines as it
needs, the row as tall), its outcome; none, a line saying so."
  (let ((firings (plist-get figures :firings))
        (now (plist-get figures :now))
        (reading (if (plist-get figures :log-reading) " · reading the log…" "")))
    (agent-workspace--pulse-box
     "firings-box" (concat (if firings (format "Recent firings · the last %d" (length firings)) "Recent firings")
                           reading)
     (if firings
         (list :type "table" :id "firings" :fill "Did"
               :columns '("When" "Monitor" "Agent" "Did" "Outcome")
               :rows (mapcar (pcase-lambda (`(,name . ,firing))
                               (agent-workspace--monitors-cells
                                name
                                (list (propertize (agent-workspace--monitors-at-time (plist-get firing :time) now)
                                                  'face 'shadow)
                                      (agent-workspace--monitors-name name)
                                      (if (plist-get firing :agent)
                                          (agent-workspace--pulse-agent-label (plist-get firing :agent) agents)
                                        (propertize "–" 'face 'shadow))
                                      (concat (if (plist-get firing :by-you) (propertize "by you: " 'face 'shadow) "")
                                              (or (plist-get firing :did-whole) (plist-get firing :did) ""))
                                      (agent-workspace--monitors-outcome firing))))
                             firings))
       (list :type "text" :id "firings" :face "muted"
             :text (if (plist-get figures :log-reading)
                       "…"
                     "None yet: each firing shows here, and in the Activity panel."))))))

(defun agent-workspace--monitors-toolbar (figures)
  "The monitors' pane's toolbar, from FIGURES: Agent UI's text, its buttons.
Pause all while one is on, Resume all while one is paused, Reload; each
a prompt for the pane's `agent-workspace--monitors-press': \"pause-all\",
\"resume-all\", \"reload\"."
  (list :type "text" :id "toolbar" :text ""
        :actions (append (and (> (or (plist-get figures :on) 0) 0)
                              '((:label "Pause all" :prompt "pause-all"
                                        :help "pause every monitor that's on")))
                         (and (> (or (plist-get figures :paused) 0) 0)
                              '((:label "Resume all" :prompt "resume-all"
                                        :help "resume every paused monitor")))
                         '((:label "Reload" :prompt "reload" :help "read the monitors' files again (gr)")))))

(defun agent-workspace--monitors-components (figures agents)
  "The monitors' pane from FIGURES, as Agent UI's components (plists).
Its toolbar (`agent-workspace--monitors-toolbar'), the monitors
\(`agent-workspace--monitors-table-box'), the temporary ones
\(`agent-workspace--monitors-temporary-box'), those that don't run
\(`agent-workspace--monitors-idle-box'), the recent firings
\(`agent-workspace--monitors-firings-box', AGENTS the crew)."
  (delq nil (list (agent-workspace--monitors-toolbar figures)
                  (agent-workspace--monitors-table-box figures)
                  (agent-workspace--monitors-temporary-box figures agents)
                  (agent-workspace--monitors-idle-box figures)
                  (agent-workspace--monitors-firings-box figures agents))))

(defun agent-workspace--monitors-rows ()
  "Each line of the current buffer holding a monitor's row, its monitor's.
The `agent-workspace-monitor' property of its cells (its name's, or a
cell's wrapped onto it: `agent-workspace--monitors-cells'), all along
the line, for its keys (`agent-workspace--monitors-at')."
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (let* ((start (line-beginning-position))
             (end (line-end-position))
             (at (text-property-not-all start end 'agent-workspace-monitor nil)))
        (when at
          (put-text-property start end 'agent-workspace-monitor (get-text-property at 'agent-workspace-monitor))))
      (forward-line 1))))

(defun agent-workspace--monitors-draw (buffer)
  "BUFFER's monitors (their pane's) drawn, if a window shows it and it changed.
Their components (`agent-workspace--monitors-components') from their
figures as last worked out, drawn by Agent UI in its window's width, a
blank line between them, its glyphs evened; each row naming a monitor
its monitor's (`agent-workspace--monitors-rows'); the cursor and the
window's start kept."
  (with-current-buffer buffer
    (when-let* ((window (get-buffer-window buffer t)))
      (agent-workspace--in-drawing-frame
        (let* ((project agent-workspace--monitors-of)
               (ctx (agent-workspace--pulse-context window))
               (components (agent-workspace--monitors-components (agent-workspace--monitors-figures-of project)
                                                                 (agent-workspace-agents project)))
               (drawn (list (plist-get ctx :width) (plist-get ctx :graphic) components)))
          (unless (equal-including-properties drawn agent-workspace--monitors-drawn)
            (let ((inhibit-read-only t)
                  (point (window-point window))
                  (start (window-start window)))
              (erase-buffer)
              (insert "\n" (agent-ui-even-glyphs
                            (mapconcat (lambda (component) (agent-ui-render component ctx)) components "\n\n"))
                      "\n")
              (agent-workspace--monitors-rows)
              (setq agent-workspace--monitors-drawn drawn)
              (goto-char (min point (point-max)))
              (set-window-start window (min start (point-max)) t)
              (set-window-point window (point)))))))))

;; ====== DRAWN AGAIN ======

(defun agent-workspace--monitors-ago-next (age)
  "Seconds until AGE (seconds) said as long ago changes.
As `agent-workspace--monitors-ago' says it, rounded: its minutes under an
hour, its hours under a day, else its days.  10 seconds, in 20; 2 hours,
in an hour."
  (let ((unit (cond ((< age 3570) 60) ((< age 86370) 3600) (t 86400))))
    (max 1 (- unit (mod (+ age 30) unit)))))

(defun agent-workspace--monitors-next-tick (figures)
  "Seconds until a time FIGURES shows as long ago changes, or nil if none.
Each monitor's last firing (`agent-workspace--monitors-ago-next'): the
recent firings say their time of day, which doesn't change."
  (when-let* ((now (plist-get figures :now))
              (times (delq nil (mapcar (lambda (monitor)
                                         (plist-get (or (car (last (plist-get monitor :pending)))
                                                        (plist-get monitor :last))
                                                    :time))
                                       (plist-get figures :monitors)))))
    (apply #'min (mapcar (lambda (time) (agent-workspace--monitors-ago-next (max 0 (- now time)))) times))))

(defun agent-workspace--monitors-tick-schedule (app pane)
  "APP's monitors drawn again as a time they show changes, PANE their pane's.
The timer before dropped, none while nothing shows a time."
  (with-current-buffer pane
    (when (timerp agent-workspace--monitors-timer)
      (cancel-timer agent-workspace--monitors-timer))
    (setq agent-workspace--monitors-timer
          (when-let* ((next (agent-workspace--monitors-next-tick agent-workspace--monitors-kept)))
            (run-at-time next nil
                         (lambda ()
                           (when (buffer-live-p pane)
                             (with-current-buffer pane
                               (setq agent-workspace--monitors-timer nil))
                             (agent-workspace--monitors-redraw app))))))))

(defun agent-workspace--monitors-redraw (app)
  "APP's monitors' figures worked out again, drawn again where they're shown.
Their bar, their pane's header line and their pane (only if what it
shows changed); again as a time they show changes.  Called as APP is
drawn again (app.el's `agent-workspace--redraw')."
  (when-let* ((project (agent-workspace--app-project app))
              ((agent-workspace--monitors-on-p project))
              ((agent-workspace--shown-p app))
              (pane (agent-workspace--monitors-buffer project)))
    (agent-workspace--monitors-figures-of project t)
    (agent-workspace--monitors-tick-schedule app pane)
    (with-current-buffer pane
      (setq agent-workspace--monitors-header nil))
    (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
      (let ((buffer (window-buffer window)))
        (cond ((eq buffer pane)
               (agent-workspace--monitors-draw pane)
               (force-mode-line-update))
              ((equal (buffer-local-value 'agent-workspace--monitors-of buffer) project)
               (agent-workspace--bar-draw window)))))))

(defun agent-workspace--monitors-update (project)
  "PROJECT's monitors changed: their bar and pane drawn again.
The stage laid out again instead if their bar came or went (the first
monitor's file made, the last one's gone), or their pane is to fold."
  (when-let* ((app (agent-workspace--app project))
              ((not agent-workspace--closing))
              ((agent-workspace--shown-p app)))
    (with-selected-frame (agent-workspace--app-frame app)
      (if (equal (agent-workspace--plan app) (agent-workspace--app-plan app))
          (agent-workspace--monitors-redraw app)
        (agent-workspace--retile app)
        (agent-workspace--monitors-redraw app)))))

(defun agent-workspace--monitors-pane-h (project _monitor)
  "A monitor of PROJECT changed: its bar and pane drawn again in a moment.
Once for a burst of changes (a firing's several: fired, said, settled);
while its app is shown (laid out again, they're drawn anew).  In
`agent-workspace-monitor-functions'."
  (when-let* ((app (agent-workspace--app project))
              ((not agent-workspace--closing))
              ((agent-workspace--shown-p app)))
    (with-current-buffer (agent-workspace--monitors-buffer project)
      (unless (timerp agent-workspace--monitors-drawing-soon)
        (let ((pane (current-buffer)))
          (setq agent-workspace--monitors-drawing-soon
                (run-at-time 0 nil (lambda ()
                                     (when (buffer-live-p pane)
                                       (with-current-buffer pane
                                         (setq agent-workspace--monitors-drawing-soon nil))
                                       (agent-workspace--monitors-update project))))))))))

;; ====== ON THE STAGE ======

(defun agent-workspace--monitors-show (window project open)
  "PROJECT's monitors in WINDOW, on its stage.
Stage.el's `agent-workspace--stack' stacks them.  OPEN: their pane,
their line its header line; else their bar.  Their figures worked out
anew: what changed while the app wasn't shown too."
  (agent-workspace--monitors-figures-of project t)
  (set-window-dedicated-p window nil)
  (set-window-parameter window 'agent-workspace-side nil)
  (set-window-display-table window nil)
  (dolist (parameter '(mode-line-format tab-line-format))
    (set-window-parameter window parameter 'none))
  (set-window-fringes window 0 0)
  (set-window-margins window 0 0)
  (if (not open)
      (progn (set-window-buffer window (agent-workspace--monitors-bar-buffer project))
             (set-window-parameter window 'header-line-format 'none)
             (agent-workspace--bar-draw window))
    (let ((buffer (agent-workspace--monitors-buffer project)))
      (set-window-buffer window buffer)
      (set-window-parameter window 'header-line-format '(:eval (agent-workspace--monitors-header-line)))
      (agent-workspace--monitors-draw buffer))))

(defun agent-workspace--monitors-open (app &optional go)
  "APP's monitors' pane opened on its stage, every other pane folded.
The stage shown if something was in its place (the Activity panel full
size, the branches, an issue).  GO: the cursor in its pane."
  (let ((project (agent-workspace--app-project app)))
    (unless (bound-and-true-p agent-workspace-monitors-bar)
      (user-error "The monitors' bar is off: agent-workspace-monitors-bar"))
    (unless (agent-workspace--monitors-on-p project)
      (user-error "No monitors in %s" agent-workspace--monitors-directory))
    (agent-workspace--fold-panels app)
    (puthash app t agent-workspace--monitors-opened)
    (setf (agent-workspace--app-open app) nil)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
      (if (eq (agent-workspace--app-view app) 'stage)
          (agent-workspace--retile app)
        (setf (agent-workspace--app-view app) 'stage)
        (agent-workspace-layout app))
      (agent-workspace--redraw app)
      (when-let* ((go)
                  (window (get-buffer-window (agent-workspace--monitors-buffer project))))
        (select-window window)))))

(defun agent-workspace--monitors-toggle (app)
  "APP's monitors' pane opened (the cursor in it), or folded (all folded)."
  (if (not (agent-workspace--monitors-open-p app))
      (agent-workspace--monitors-open app (not (derived-mode-p 'agent-workspace-issues-mode)))
    (remhash app agent-workspace--monitors-opened)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions
                               (agent-workspace--app-project app))
    (agent-workspace--retile app)
    (when-let* ((window (get-buffer-window (agent-workspace--monitors-bar-buffer (agent-workspace--app-project app)))))
      (select-window window))))

;; ====== ITS KEYS ======

(defun agent-workspace--monitors-project ()
  "The project of the monitors' pane, or of the app here."
  (or agent-workspace--monitors-of
      (agent-workspace--app-project (agent-workspace--here-or-error))))

(defun agent-workspace--monitors-at ()
  "The monitor at point in the monitors' pane, its name, or nil."
  (get-text-property (point) 'agent-workspace-monitor))

(defun agent-workspace--monitors-pick (prompt project)
  "The monitor at point, its name; else one of PROJECT's read with PROMPT."
  (or (agent-workspace--monitors-at)
      (completing-read prompt (or (mapcar (lambda (monitor) (plist-get monitor :name))
                                          (agent-workspace-monitors project))
                                  (user-error "No monitors"))
                       nil t)))

(defun agent-workspace--monitors-visit (project name)
  "PROJECT's monitor NAME's file opened: its last one (RET, a row's Open)."
  (pop-to-buffer (find-file-noselect (agent-workspace--monitor-file project name))))

(defun agent-workspace-monitors-visit ()
  "The monitor's file opened, the one at point or picked (RET in their pane)."
  (interactive)
  (let ((project (agent-workspace--monitors-project)))
    (agent-workspace--monitors-visit project (agent-workspace--monitors-pick "Open the monitor: " project))))

(defun agent-workspace--monitors-fire (project name)
  "PROJECT's monitor NAME fired now, said in the echo area (x, a row's Fire)."
  (let ((times (agent-workspace-monitor-fire project name)))
    (message "Monitor %s fired%s: its outcome in the Activity panel" name (if (> times 1) (format " %d times" times) ""))))

(defun agent-workspace-monitors-fire ()
  "The monitor fired now, the one at point or picked (x in their pane).
As its :when would: see `agent-workspace-monitor-fire'."
  (interactive)
  (let ((project (agent-workspace--monitors-project)))
    (agent-workspace--monitors-fire project (agent-workspace--monitors-pick "Fire the monitor now: " project))))

(defun agent-workspace--monitors-pause (project name pause)
  "PROJECT's monitor NAME paused (PAUSE non-nil) or resumed, said so.
In the echo area.  p, a row's Pause or Resume."
  (if pause
      (agent-workspace-monitor-pause project name)
    (agent-workspace-monitor-resume project name))
  (message "Monitor %s %s" name (if pause "paused: it fires nothing until resumed" "resumed")))

(defun agent-workspace-monitors-pause ()
  "The monitor paused, or resumed if it is: the one at point or picked (p).
See `agent-workspace-monitor-pause', `agent-workspace-monitor-resume'."
  (interactive)
  (let* ((project (agent-workspace--monitors-project))
         (name (agent-workspace--monitors-pick "Pause or resume the monitor: " project)))
    (agent-workspace--monitors-pause project name (not (member name (agent-workspace--monitors-paused project))))))

(defun agent-workspace-monitors-refresh ()
  "The monitors read again from their files, drawn again (gr in their pane)."
  (interactive)
  (let ((project (agent-workspace--monitors-project)))
    (agent-workspace-monitors-reload project)
    (agent-workspace--monitors-update project)))

(defun agent-workspace--monitors-press (prompt &rest _)
  "A button of the monitors' pane pressed, PROMPT saying which: its command.

A button of the monitors' pane pressed (a click or RET), PROMPT saying
which: on a monitor's row, \"pause unstick\", \"resume unstick\", \"fire
unstick\" or \"open unstick\" (`agent-workspace--monitors-buttons'),
that monitor paused, resumed, fired or its file opened, as p, x and RET
do; on its toolbar (`agent-workspace--monitors-toolbar'), \"pause-all\"
or \"resume-all\", every monitor on paused or every one paused resumed
\(`agent-workspace-monitors-pause-all'), or \"reload\", as gr.  The pane's
`agent-ui-action-function', run in it, and its `agent-ui-answer-function'."
  (let* ((project (agent-workspace--monitors-project))
         (space (string-search " " prompt))
         (name (and space (substring prompt (1+ space)))))
    (pcase (substring prompt 0 space)
      ("pause" (agent-workspace--monitors-pause project name t))
      ("resume" (agent-workspace--monitors-pause project name nil))
      ("fire" (agent-workspace--monitors-fire project name))
      ("open" (agent-workspace--monitors-visit project name))
      ("pause-all" (agent-workspace--monitors-all-said (agent-workspace-monitors-pause-all project) t))
      ("resume-all" (agent-workspace--monitors-all-said (agent-workspace-monitors-resume-all project) nil))
      ("reload" (agent-workspace-monitors-refresh))
      (_ (user-error "Not a button of the monitors' pane: %s" prompt)))))

(provide 'agent-workspace-monitors-pane)

;;; agent-workspace-monitors-pane.el ends here
