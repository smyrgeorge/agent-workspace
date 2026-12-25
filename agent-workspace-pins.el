;;; agent-workspace-pins.el --- Agents scaling never removes  -*- lexical-binding: t; -*-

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

;; A pinned agent stays in its crew: scaling never removes it
;; (scaling-remove.el).
;;
;; p on an agent's bar (anywhere in the app, its session after your prefix)
;; pins it, or unpins it; agent-workspace pin NAME on|off does from a shell.
;; A pin follows its name, on its bar and its pane's header line.  Not for an
;; agent made for one job: it leaves once that's done.
;;
;; Kept in crew.json (saved.el), on the agent: "pinned": true.  The project's
;; committed crew (.agent-workspace/crew.json) can pin one too; your own
;; crew.json's word goes over it, its "pinned": false too, written once you
;; unpin one the project pins.  Pinned with scaling off too: it holds once
;; it's on.

;;; Code:

(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-look)
(require 'agent-workspace-app)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-once-p "agent-workspace-once")

(defvar agent-workspace--pinned (make-hash-table :test #'eq :weakness 'key)
  "The pinned agents: an agent to t.")

(defun agent-workspace-pinned-p (agent)
  "Non-nil if AGENT is pinned: scaling never removes it."
  (gethash agent agent-workspace--pinned))

(defun agent-workspace--pinned-set (agent on)
  "AGENT pinned (ON non-nil), or not; nobody told."
  (if on
      (puthash agent t agent-workspace--pinned)
    (remhash agent agent-workspace--pinned)))

(defun agent-workspace-pin (agent on)
  "Pin AGENT (ON non-nil), so that scaling never removes it, or unpin it.
Kept in crew.json.  A user error for an agent made for one job."
  (when (and on (agent-workspace-once-p agent))
    (user-error "%s was made for one job: it leaves once that's done, pinned or not"
                (agent-workspace-agent-name agent)))
  (unless (eq (and on t) (agent-workspace-pinned-p agent))
    (agent-workspace--pinned-set agent on)
    (agent-workspace--changed agent 'pinned)))

(defun agent-workspace--pin-mark (agent)
  "The pin after AGENT's name, two columns, or nil if it isn't pinned."
  (when (agent-workspace-pinned-p agent)
    (propertize (agent-workspace-glyph 'pin (if (agent-workspace-dim-p agent) 'shadow (agent-workspace--fg agent)))
                'help-echo "Pinned: scaling never removes it (p unpins it)")))

(defun agent-workspace-pin-here ()
  "Pin the agent, or unpin it (p): scaling never removes a pinned one.
A pin follows its name.  crew.json keeps it."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (on (not (agent-workspace-pinned-p agent))))
    (agent-workspace-pin agent on)
    (message (if on "%s is pinned: scaling never removes it" "%s is no longer pinned: scaling may remove it once it's idle")
             (agent-workspace-agent-name agent))))

(provide 'agent-workspace-pins)

;;; agent-workspace-pins.el ends here
