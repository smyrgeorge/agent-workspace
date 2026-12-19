;;; agent-workspace-activity-pane.el --- The Activity panel: the crew's chat and what it does  -*- lexical-binding: t; -*-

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

;; The crew's Activity panel on its stage, as its pulse and its monitors
;; are (pulse.el, monitors-pane.el): a bar that opens into its pane.
;;
;; A bar on the stage after every agent's, the pulse's and the monitors',
;; last, always in view (stage.el), while the crew has agents.
;; "≡  activity", an icon where an agent's avatar is, so it isn't read as
;; one; the hands raised and the events waiting, if any; on its right its
;; latest line ("12:04 ada ↳ Fixed the lexer…"), cut to fit.  RET, TAB
;; or a click opens its pane in place.  It isn't an agent: the keys that
;; act on one say so on its bar (app.el's `agent-workspace--current'); j
;; and k on the bars reach it, M-] and M-[ skip it.
;;
;; Its pane is the crew's room (room.el): its feed, every line of what the
;; crew says and does, its filter on its header line (F), and its compose
;; line under it.  V shows it full size, the stage's whole place, its bars
;; too; V again (or 1) the stage again, the panel open there.  TAB on a
;; line that isn't a thread's folds it.  # anywhere in the app opens it,
;; the cursor in its compose line; E shows the events waiting in its feed's
;; place, q gives the feed back.
;;
;; Open, folded or full size, kept in crew.json's layout (saved.el).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)
(require 'agent-workspace-stage)
(require 'agent-workspace-room)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--favourites "agent-workspace-favourites")
(declare-function agent-workspace--inbox-waiting "agent-workspace-inbox")

(declare-function agent-ui-even-glyphs "agent-ui-core")

;; ====== VARIABLES ======

(defconst agent-workspace--activity-pane-help
  "The crew's Activity: RET, TAB or a click opens it"
  "What the Activity panel's line says on hover, where its parts say nothing else.")

;; ====== ITS BAR ======

(defun agent-workspace--activity-pane-bar-buffer (project)
  "PROJECT's Activity panel's bar (made the first time): a bar, its keys a bar's."
  (let ((root (agent-workspace--root project)))
    (or (seq-find (lambda (buffer)
                    (and (equal (buffer-local-value 'agent-workspace--activity-pane-of buffer) root)
                         (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-bar-mode)))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer
                              (format " *bar · activity · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-bar-mode)
          (setq agent-workspace--activity-pane-of root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

;; ====== ITS LINE ======

(defun agent-workspace--activity-pane-waits (project)
  "What waits for you in PROJECT's crew, in words, or nil if nothing does.
\"2 hands raised · 3 events waiting\": its hands raised (in the warning
face), its events queued for their agents (E shows them)."
  (let* ((sep (propertize " · " 'face 'agent-workspace-label))
         (hands (seq-count (lambda (agent) (eq (agent-workspace-agent-state agent) 'hand))
                           (agent-workspace-agents project)))
         (waiting (if (fboundp 'agent-workspace--inbox-waiting) (length (agent-workspace--inbox-waiting project)) 0))
         (parts (delq nil (list (and (> hands 0)
                                     (propertize (format "%d %s raised" hands (if (= hands 1) "hand" "hands"))
                                                 'face 'warning 'help-echo "a: the next hand; A: answer it"))
                                (and (> waiting 0)
                                     (propertize (format "%d %s waiting" waiting (if (= waiting 1) "event" "events"))
                                                 'face 'shadow 'help-echo "Events waiting for their agents: E shows them"))))))
    (and parts (string-join parts sep))))

(defun agent-workspace--activity-pane-latest (project)
  "PROJECT's room's latest line, short, or nil if it has none.
\"12:04 ada ↳ Fixed the lexer…\": its time, its agent's name in its
colour (\"you → ada\" for yours; a monitor's name), its text's first
lines."
  (when-let* ((entry (car (last (buffer-local-value 'agent-workspace--room-entries
                                                    (agent-workspace--room-feed project))))))
    (let* ((name (plist-get entry :agent))
           (agent (and name (agent-workspace-agent name project)))
           (kind (plist-get entry :kind))
           (who (cond ((eq kind 'monitor) (propertize (or (plist-get entry :monitor) "monitor") 'face 'shadow))
                      ((eq kind 'you) (concat (propertize "you" 'face 'bold) (propertize " → " 'face 'shadow)
                                              (or (plist-get entry :to) "")))
                      (agent (agent-workspace-agent-name-text agent))
                      (name (propertize name 'face 'shadow))))
           (text (agent-workspace--first-lines (or (plist-get entry :text) ""))))
      (concat (propertize (or (plist-get entry :time) "") 'face 'shadow) " "
              (if who (concat who " ") "")
              (if (eq kind 'reply) (propertize "↳ " 'face 'shadow) "")
              (pcase kind
                ('hand (propertize text 'face 'warning))
                ('stuck (propertize text 'face 'error))
                (_ text))))))

(defun agent-workspace--activity-pane-line (project width &optional open folded gutter)
  "PROJECT's Activity panel's line, WIDTH columns.

PROJECT's Activity panel's line, WIDTH columns: its pane's header line
\(OPEN: its pane shown, tinted brighter) or its bar (FOLDED: ▸): \"▸ ≡
activity · 1 hand raised\", its icon (two columns) and name where an
agent's bar has its avatar and name (GUTTER: two blanks before its name,
as the agents' names have with a favourite's star among them), then what
waits for you (`agent-workspace--activity-pane-waits').  Open, its feed's
filter after its name, and its keys on its right; folded, its latest line
\(`agent-workspace--activity-pane-latest'), cut to fit."
  (let* ((sep (propertize " · " 'face 'agent-workspace-label))
         (waits (agent-workspace--activity-pane-waits project))
         (filter (and open
                      (buffer-local-value 'agent-workspace--room-filter (agent-workspace--room-feed project))))
         (left (concat (if folded "▸" "▾") " "
                       (agent-workspace-glyph 'activity) " "
                       (if gutter "  " "")
                       (propertize "activity" 'face 'bold)
                       (if open
                           (concat sep (propertize (agent-workspace--room-filter-text filter)
                                                   'face (if filter 'warning 'shadow)
                                                   'help-echo "What the feed shows: F filters it"))
                         "")
                       (if waits (concat sep waits) "")))
         (room (- width (string-width left) 4))
         (right (if open
                    (let ((keys (propertize (if (when-let* ((app (agent-workspace--app project)))
                                                  (eq (agent-workspace--app-view app) 'activity))
                                                "F filter · V the stage · # write"
                                              "F filter · V full size · # write")
                                            'face 'shadow)))
                      (if (<= (string-width keys) room) keys ""))
                  (if-let* ((latest (agent-workspace--activity-pane-latest project))
                            ((> room 10)))
                      (agent-workspace--fit latest room)
                    "")))
         (line (agent-workspace--at-right left (concat right " ") width t)))
    (agent-ui-even-glyphs (agent-workspace--tint line 'shadow (if open 0.3 0.14)))))

(defun agent-workspace--activity-pane-line-of (project width &optional open folded)
  "PROJECT's Activity panel's line, WIDTH columns.
See `agent-workspace--activity-pane-line' (OPEN, FOLDED)."
  (agent-workspace--activity-pane-line project width open folded
                                       (and (fboundp 'agent-workspace--favourites)
                                            (agent-workspace--favourites project) t)))

(defun agent-workspace--activity-pane-header (project width)
  "PROJECT's feed's header line, WIDTH columns: its panel's line, open.
Clicked, the panel opens (it is: the cursor in it)."
  (agent-workspace--percent-escaped
   (agent-workspace--clickable (agent-workspace--activity-pane-line-of project width t nil)
                               agent-workspace-line-map t agent-workspace--activity-pane-help)))

;; ====== ON THE STAGE ======

(defun agent-workspace--activity-pane-show (window project open)
  "PROJECT's Activity panel in WINDOW, on its stage.
Stage.el's `agent-workspace--stack' stacks it.  OPEN: its pane, the
room's feed in WINDOW and its compose line split off below it
\(`agent-workspace--room-show'): the compose line's window, or nil;
else its bar, nil."
  (if open
      (agent-workspace--room-show window project)
    (set-window-dedicated-p window nil)
    (set-window-parameter window 'agent-workspace-side nil)
    (set-window-parameter window 'agent-workspace-room nil)
    (set-window-display-table window nil)
    (dolist (parameter '(mode-line-format tab-line-format header-line-format))
      (set-window-parameter window parameter 'none))
    (set-window-fringes window 0 0)
    (set-window-margins window 0 0)
    (set-window-buffer window (agent-workspace--activity-pane-bar-buffer project))
    (agent-workspace--bar-draw window)
    nil))

(defun agent-workspace--activity-pane-place (app area)
  "APP's Activity panel full size in window AREA, the stage's, if it is.
Its view `activity' (V): the room's feed and compose line in all of AREA,
nil returned.  Else AREA, for the stage.  Called as APP is laid out."
  (if (not (eq (agent-workspace--app-view app) 'activity))
      area
    (agent-workspace--room-show area (agent-workspace--app-project app))
    nil))

(defun agent-workspace--activity-pane-redraw (app)
  "APP's Activity panel drawn again where it's shown: its bar, its header.
Called as APP is drawn again (app.el's `agent-workspace--redraw'), and
as its room changes."
  (when-let* ((project (agent-workspace--app-project app))
              ((agent-workspace--shown-p app)))
    (agent-workspace--room-header-stale project)
    (let ((root (agent-workspace--root project)))
      (dolist (window (window-list (agent-workspace--app-frame app) 'nomini))
        (with-current-buffer (window-buffer window)
          (when (and (equal agent-workspace--activity-pane-of root)
                     (derived-mode-p 'agent-workspace-bar-mode))
            (agent-workspace--bar-draw window)))))))

;; ====== OPENED, FOLDED, FULL SIZE ======

(defun agent-workspace--activity-pane-open (app &optional go)
  "APP's Activity panel opened on its stage, every other pane folded.
The stage shown if something was in its place (the branches, an issue);
full size, it stays so.  GO: the cursor in its feed."
  (let ((project (agent-workspace--app-project app)))
    (unless (agent-workspace-agents project)
      (user-error "No agents yet: c makes one"))
    (puthash app t agent-workspace--activity-pane-opened)
    (remhash app agent-workspace--pulse-opened)
    (remhash app agent-workspace--monitors-opened)
    (setf (agent-workspace--app-open app) nil)
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
      (pcase (agent-workspace--app-view app)
        ('stage (agent-workspace--retile app))
        ('activity (unless (get-buffer-window (agent-workspace--room-buffer project))
                     (agent-workspace-layout app)))
        (_ (setf (agent-workspace--app-view app) 'stage)
           (agent-workspace-layout app)))
      (agent-workspace--redraw app)
      (when-let* ((go)
                  (window (get-buffer-window (agent-workspace--room-buffer project))))
        (select-window window)))))

(defun agent-workspace--activity-pane-bring (app)
  "APP's Activity panel shown, its feed and its compose line, if they aren't.
Opened on its stage; full size where the stage has no room for them (a
frame too low, no agents yet).  The compose line's window, or nil if
there's no room for it even so."
  (let* ((project (agent-workspace--app-project app))
         (compose (agent-workspace--compose-buffer project)))
    (unless (or (get-buffer-window compose) (not (agent-workspace-agents project)))
      (agent-workspace--activity-pane-open app))
    (unless (get-buffer-window compose)
      (setf (agent-workspace--app-view app) 'activity)
      (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
        (agent-workspace-layout app)))
    (get-buffer-window compose)))

(defun agent-workspace--activity-pane-toggle (app)
  "APP's Activity panel opened (the cursor in it), or folded (all folded).
Full size, folded on the stage."
  (if (not (agent-workspace--activity-pane-open-p app))
      (agent-workspace--activity-pane-open app (not (derived-mode-p 'agent-workspace-issues-mode)))
    (let ((project (agent-workspace--app-project app)))
      (remhash app agent-workspace--activity-pane-opened)
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
      (if (eq (agent-workspace--app-view app) 'activity)
          (progn (setf (agent-workspace--app-view app) 'stage)
                 (agent-workspace-layout app))
        (agent-workspace--retile app))
      (when-let* ((window (get-buffer-window (agent-workspace--activity-pane-bar-buffer project))))
        (select-window window)))))

(defun agent-workspace--activity-pane-killed (app)
  "APP's room's feed killed: its Activity panel folded, as TAB folds it.
The stage again if it was full size; the cursor, if it was in it, on
its bar.  Nothing if it wasn't shown.  Called from the feed's
`kill-buffer-hook' (room.el)."
  (when (or (agent-workspace--activity-pane-open-p app)
            (eq (agent-workspace--app-view app) 'activity))
    (let ((project (agent-workspace--app-project app)))
      (remhash app agent-workspace--activity-pane-opened)
      (when (eq (agent-workspace--app-view app) 'activity)
        (setf (agent-workspace--app-view app) 'stage))
      (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
      (agent-workspace--view-killed app (agent-workspace--activity-pane-bar-buffer project)))))

(defun agent-workspace--activity-pane-app ()
  "The app of the Activity panel here (its bar, its feed), or of the app here."
  (or (agent-workspace--app (or agent-workspace--activity-pane-of agent-workspace--room-project))
      (agent-workspace--here-or-error)))

(defun agent-workspace-activity-pane-open ()
  "The crew's Activity panel opened on the stage, the cursor in its feed.
Its chat and what it does: see `agent-workspace-room-post'."
  (interactive)
  (agent-workspace--activity-pane-open (agent-workspace--activity-pane-app) t))

(defun agent-workspace-activity-pane-full ()
  "The Activity panel full size, the stage's whole place, its bars too (V).
Full size already: the stage again, the panel open there.  The cursor
in its feed."
  (interactive)
  (let* ((app (agent-workspace--activity-pane-app))
         (project (agent-workspace--app-project app)))
    (unless (agent-workspace-agents project)
      (user-error "No agents yet: c makes one"))
    (puthash app t agent-workspace--activity-pane-opened)
    (remhash app agent-workspace--pulse-opened)
    (remhash app agent-workspace--monitors-opened)
    (setf (agent-workspace--app-open app) nil
          (agent-workspace--app-view app) (if (eq (agent-workspace--app-view app) 'activity) 'stage 'activity))
    (agent-workspace--run-hook agent-workspace--layout-handlers 'agent-workspace-layout-functions project)
    (with-selected-frame (if (agent-workspace--shown-p app) (agent-workspace--app-frame app) (selected-frame))
      (agent-workspace-layout app)
      (agent-workspace--redraw app)
      (when-let* ((window (get-buffer-window (agent-workspace--room-buffer project))))
        (select-window window)))))

(provide 'agent-workspace-activity-pane)

;;; agent-workspace-activity-pane.el ends here
