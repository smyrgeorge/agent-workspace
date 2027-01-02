;;; agent-workspace-app-theme.el --- The app in a new theme's colours  -*- lexical-binding: t; -*-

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

;; Every open app drawn again once a theme is enabled or disabled.
;;
;; The app's lines carry colours worked out as they're drawn: a tint blended
;; from the theme's background, an avatar's SVG, a badge made readable on its
;; tint.  A face follows a theme by itself, these don't: each part of the app
;; (its bars, header lines, panes, issue list, feed, issue reader, minimap, its
;; lanes under treemacs) kept the old theme's until something else drew it
;; again, in an idle crew perhaps never.
;;
;; A part in no window isn't drawn for nobody: what it kept is dropped, so
;; that it's drawn whole as it's next shown.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-app-stage)
(require 'agent-workspace-app-sidebar)
(require 'agent-workspace-issues)
(require 'agent-workspace-issues-reader)
(require 'agent-workspace-minimap)
(require 'agent-workspace-room)
(require 'agent-workspace-pulse)
(require 'agent-workspace-flow-pane)
(require 'agent-workspace-monitors-pane)
(require 'agent-workspace-extra-pane)
(require 'agent-workspace-worktree-branches)
(require 'agent-workspace-shades)

(defvar agent-workspace--theme-timer nil
  "The open apps to be drawn again, a theme enabled or disabled: its timer.")

(defun agent-workspace--theme-forget (project)
  "What PROJECT's app's buffers keep of what they drew, dropped.
Their header lines as made, and what the panes compare with to draw only
what changed: the same figures in another theme's colours."
  (dolist (buffer (agent-workspace--app-buffers project))
    (with-current-buffer buffer
      (setq agent-workspace--room-header-kept nil
            agent-workspace--pulse-header nil
            agent-workspace--pulse-drawn nil
            agent-workspace--flow-pane-header nil
            ;; Its parts still named, each to be drawn again in its place: with
            ;; none, the pane is a new one, the cursor sent to its chart.
            agent-workspace--flow-pane-drawn (mapcar (lambda (part) (list (car part) 'theme nil))
                                                     agent-workspace--flow-pane-drawn)
            agent-workspace--monitors-header nil
            agent-workspace--monitors-drawn nil
            agent-workspace--extra-header nil
            agent-workspace--extra-drawn nil))))

(defun agent-workspace--theme-draw (app)
  "APP's parts drawn again, each once; one in no window, as it's next shown."
  (let ((project (agent-workspace--app-project app)))
    (agent-workspace--theme-forget project)
    ;; Its header lines, and shown, its bars, panes and issue list.
    (agent-workspace--redraw app)
    (unless (agent-workspace--shown-p app)
      (agent-workspace--issues-redraw project))
    (agent-workspace--minimap-draw project)
    ;; There with the app left too.
    (agent-workspace--sidebar-draw project)
    (when (agent-workspace--branches-shown project)
      (agent-workspace--branches-draw project))
    (when-let* ((reader (agent-workspace--reader-shown project)))
      (agent-workspace--reader-draw reader))
    ;; Not `agent-workspace--room-redraw-soon': with the feed in no window it
    ;; draws the panel's bar, drawn above.
    (when-let* ((feed (seq-find (lambda (buffer)
                                  (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-room-mode))
                                (agent-workspace--app-buffers project))))
      (if (get-buffer-window feed t)
          (agent-workspace--room-redraw project)
        (agent-workspace--room-went-stale feed)))
    ;; The line below the feed: who it goes to, in their colour.
    (agent-workspace--compose-prompt-draw project)))

(defun agent-workspace--theme-draw-all ()
  "Every open app drawn again (`agent-workspace--theme-draw').
In the shades of the agents' colours for the theme in use."
  (agent-workspace--shades-update)
  (mapc #'agent-workspace--theme-draw (hash-table-values agent-workspace--apps))
  (force-mode-line-update t))

(defun agent-workspace--theme-h (&rest _)
  "Every open app drawn again in the theme's colours, once.
After all that follows a theme's change: its faces customised for it,
another theme disabled.  In `enable-theme-functions' and
`disable-theme-functions'."
  (unless (memq agent-workspace--theme-timer timer-list)
    (setq agent-workspace--theme-timer (run-at-time 0 nil #'agent-workspace--theme-draw-all))))

(provide 'agent-workspace-app-theme)

;;; agent-workspace-app-theme.el ends here
