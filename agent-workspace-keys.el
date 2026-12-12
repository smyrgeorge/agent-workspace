;;; agent-workspace-keys.el --- The app's keys  -*- lexical-binding: t; -*-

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

;; The app's keys, in its buffers: those every one of them has
;; (`agent-workspace-app-keys': c makes an agent, ? lists them...), then
;; each view's own on top (j/k, RET...): a view's wins where both have one
;; (gr refreshes the issues, d in the minimap).  Plain Emacs bindings in
;; the views' maps (`agent-workspace-keymaps'); Vim's states, yours to add
;; from them (evil: `evil-define-key*' over each map's
;; `agent-workspace-keymap-bindings', evil's own maps in it left out).  In an
;; agent's own session, the same after a prefix of yours:
;; `agent-workspace-session-map' (bind it in `agent-shell-mode-map').

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; The views whose maps it binds.
(require 'agent-workspace-stage)
(require 'agent-workspace-issues)
(require 'agent-workspace-room)
(require 'agent-workspace-inbox)
(require 'agent-workspace-branches)
(require 'agent-workspace-minimap)
(require 'agent-workspace-sidebar)

(defconst agent-workspace-app-keys
  '(("c" . agent-workspace-new-here) ("i" . agent-workspace-interrupt-here)
    ("K" . agent-workspace-kill-here) ("X" . agent-workspace-forget-here)
    ("r" . agent-workspace-restart-here)
    ("Z" . agent-workspace-sleep-here) ("e" . agent-workspace-edit)
    ("d" . agent-workspace-review-here) ("M" . agent-workspace-merge-here)
    ("v" . agent-workspace-panels-here) ("V" . agent-workspace-full-here) ("I" . agent-workspace-issue-here)
    ("L" . agent-workspace-loop-here)
    ("a" . agent-workspace-next-hand) ("A" . agent-workspace-answer) ("f" . agent-workspace-jump)
    ("gr" . agent-workspace-layout) ("gR" . agent-workspace-crew-reload) ("q" . agent-workspace-leave)
    ("Q" . agent-workspace-quit) ("?" . agent-workspace-help)
    ("#" . agent-workspace-talk) ("1" . agent-workspace-view-stage) ("2" . agent-workspace-view-room)
    ("m" . agent-workspace-minimap-toggle) ("P" . agent-workspace-inbox-pause)
    ("T" . agent-workspace-talk-cycle) ("E" . agent-workspace-inbox-view)
    ("b" . agent-workspace-branches))
  "The keys every buffer of the app has: ((KEY . COMMAND)...), `kbd' syntax.")

(defun agent-workspace-app-commands ()
  "The commands every buffer of the app has keys for: ? tells them apart."
  (mapcar #'cdr agent-workspace-app-keys))

(defconst agent-workspace--view-keys
  '((agent-workspace-issues-mode-map
     app ("j" . agent-workspace-issue-next) ("k" . agent-workspace-issue-previous)
     ("<down>" . agent-workspace-issue-next) ("<up>" . agent-workspace-issue-previous)
     ("RET" . agent-workspace-issue-open) ("<return>" . agent-workspace-issue-open)
     ("l" . agent-workspace-issue-open) ("o" . agent-workspace-issue-open)
     ("TAB" . agent-workspace-issue-fold) ("<tab>" . agent-workspace-issue-fold)
     ("t" . agent-workspace-issue-give) ("gr" . agent-workspace-issues-refresh))
    ;; The minimap, under the issues: RET its agent, o the file it's in, d
    ;; its changes (on a ⚠: both agents').
    (agent-workspace-minimap-mode-map
     app ("j" . agent-workspace-minimap-next) ("k" . agent-workspace-minimap-previous)
     ("<down>" . agent-workspace-minimap-next) ("<up>" . agent-workspace-minimap-previous)
     ("RET" . agent-workspace-minimap-select) ("<return>" . agent-workspace-minimap-select)
     ("o" . agent-workspace-minimap-open) ("d" . agent-workspace-minimap-diff))
    (agent-workspace-bar-mode-map
     app ("j" . agent-workspace-next) ("k" . agent-workspace-previous)
     ("<down>" . agent-workspace-next) ("<up>" . agent-workspace-previous)
     ("RET" . agent-workspace-go) ("<return>" . agent-workspace-go)
     ("TAB" . agent-workspace-toggle) ("<tab>" . agent-workspace-toggle))
    ;; The stage's hint (no agents yet; every pane folded): j/k, nowhere to
    ;; go, nothing said.
    (agent-workspace-hint-mode-map
     app ("j" . ignore) ("k" . ignore) ("<down>" . ignore) ("<up>" . ignore))
    ;; An agent's canvas or panel, in its pane on the stage.
    (agent-workspace-side-mode-map
     nil ("v" . agent-workspace-panels-here) ("V" . agent-workspace-full-here))
    ;; The inbox's view (E).
    (agent-workspace-inbox-mode-map
     nil ("RET" . agent-workspace-inbox-view-send-now) ("<return>" . agent-workspace-inbox-view-send-now)
     ("d" . agent-workspace-inbox-view-drop) ("o" . agent-workspace-inbox-view-source-off)
     ("M-<up>" . agent-workspace-inbox-view-up) ("M-<down>" . agent-workspace-inbox-view-down)
     ("M-k" . agent-workspace-inbox-view-up) ("M-j" . agent-workspace-inbox-view-down)
     ("q" . agent-workspace-inbox-view-quit) ("Q" . agent-workspace-quit)
     ("?" . agent-workspace-help))
    ;; The branches to merge (b), in the stage's place.
    (agent-workspace-branches-mode-map
     app ("j" . agent-workspace-branches-next) ("k" . agent-workspace-branches-previous)
     ("<down>" . agent-workspace-branches-next) ("<up>" . agent-workspace-branches-previous)
     ("RET" . agent-workspace-branches-commits) ("<return>" . agent-workspace-branches-commits)
     ("d" . agent-workspace-branches-review) ("M" . agent-workspace-branches-merge)
     ("D" . agent-workspace-branches-delete) ("gr" . agent-workspace-branches-refresh)
     ("q" . agent-workspace-branches-quit))
    ;; The room: its feed.
    (agent-workspace-room-mode-map
     nil ("RET" . agent-workspace-room-open) ("<return>" . agent-workspace-room-open)
     ("F" . agent-workspace-room-filter) ("i" . agent-workspace-room-compose)
     ("TAB" . agent-workspace-room-fold) ("<tab>" . agent-workspace-room-fold)
     ("x" . agent-workspace-room-stop)
     ("a" . agent-workspace-room-compose) ("#" . agent-workspace-room-compose)
     ("1" . agent-workspace-view-stage) ("2" . agent-workspace-view-room)
     ("gr" . agent-workspace-layout) ("q" . agent-workspace-leave)
     ("Q" . agent-workspace-quit) ("?" . agent-workspace-help))
    ;; The crew under treemacs: RET on a lane, the app with its agent selected.
    (agent-workspace-sidebar-mode-map
     nil ("RET" . agent-workspace-sidebar-open) ("<return>" . agent-workspace-sidebar-open))
    ;; Its compose line: RET sends, M-p and M-n its history.
    (agent-workspace-compose-mode-map
     nil ("RET" . agent-workspace-compose-send) ("M-p" . agent-workspace-compose-previous)
     ("M-n" . agent-workspace-compose-next) ("TAB" . completion-at-point)))
  "Each view's keys: (MAP APP (KEY . COMMAND)...), MAP a variable;
APP non-nil: the app's keys (`agent-workspace-app-keys') under its own.")

(defun agent-workspace--bind (map keys)
  "KEYS ((KEY . COMMAND)...) bound in MAP."
  (pcase-dolist (`(,key . ,command) keys)
    (define-key map (kbd key) command)))

(pcase-dolist (`(,variable ,app . ,keys) agent-workspace--view-keys)
  (let ((map (symbol-value variable)))
    (when app
      (agent-workspace--bind map agent-workspace-app-keys))
    (agent-workspace--bind map keys)))

(defconst agent-workspace-keymaps (mapcar #'car agent-workspace--view-keys)
  "The app's views' maps (variables), each its keys bound:
to add Vim's states from (`agent-workspace-keymap-bindings').")

;; Evil binds a map's keys in a state in a map of its own, in the map under
;; an event named for the state (<normal-state>): walked into, its keys would
;; be bound in the state again under that event, one state deeper each time
;; the keys are bound (each time this file loads: a reinstall, a reload),
;; till looking a key up (? listing them, `define-key') takes minutes.
(defun agent-workspace-keymap-bindings (map)
  "MAP's own bindings, a prefix's keys too: ((KEYS . COMMAND)...).
KEYS is a vector, as `define-key' takes it: in the branches' view, q is
\[113], bound to `agent-workspace-branches-quit', and gr [103 114], to
`agent-workspace-branches-refresh'.  Not its parent's (`special-mode-map's),
nor those of evil's states, which evil keeps in MAP (under
<normal-state>...): to bind in them, the same each time."
  (let (bindings)
    (named-let walk ((keymap map) (prefix []))
      (map-keymap-internal
       (lambda (event binding)
         (let ((keys (vconcat prefix (vector event))))
           (cond ((and (symbolp event) (string-suffix-p "-state" (symbol-name event))))
                 ((keymapp binding) (walk binding keys))
                 (binding (push (cons keys binding) bindings)))))
       keymap))
    (nreverse bindings)))

;; In an agent's session, after a prefix of yours (agent-workspace.el's
;; `agent-workspace-session-map', made with Emacs: bound before the rest
;; loads): the app's keys, ] and [ for the next agent and the one before.
(agent-workspace--bind agent-workspace-session-map
                       (append '(("]" . agent-workspace-next) ("[" . agent-workspace-previous)
                                 ("TAB" . agent-workspace-toggle) ("<tab>" . agent-workspace-toggle))
                               agent-workspace-app-keys))

(provide 'agent-workspace-keys)

;;; agent-workspace-keys.el ends here
