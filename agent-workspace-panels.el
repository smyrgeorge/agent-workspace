;;; agent-workspace-panels.el --- An agent's panels: the dashboards it opens  -*- lexical-binding: t; -*-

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

;; An agent's panels: the project dashboards it opens and keeps open while it
;; works.
;;
;; A panel an agent opens (agent-ui open NAME, from its session) runs in its
;; worktree: its branch's .agent-ui/dashboards/NAME.el (one its branch alone
;; has too; never a file from elsewhere, which Agent UI refuses), its
;; commands there.  It's the agent's own, named "NAME · AGENT" ("tests ·
;; ada"): two agents opening tests get one each; one you open from the main
;; checkout stays its own.
;; Never popped up in a pane: the stage shows it in its agent's pane.  Hidden,
;; it fetches only when its agent reads it and its data is old (Agent UI's
;; agent-ui get).  Its trust is its project's: trusting the project trusts its
;; agents' worktrees; a file changed on an agent's branch is asked about
;; again (Agent UI remembers a file's trust by its content).  Closed when its
;; agent is killed, put to sleep or forgotten, and when its crew closes; kept
;; across a restart, and a rename (opened again in its moved worktree).  Saved
;; with the crew, by name (crew.json's panels, never their data: saved.el),
;; opened again when it starts again.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-ui-trust)
(require 'agent-ui-dashboards)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-worktree-of "agent-workspace-names")

(declare-function agent-ui-error-message "agent-ui-core")

;; ====== WHOSE ======

(defun agent-workspace--panel-agent (canvas)
  "The agent whose panel CANVAS (a project dashboard's) is, or nil."
  (when-let* ((root (plist-get (agent-ui-dashboard-of canvas) :root))
              (where (agent-workspace-worktree-of (file-name-as-directory root))))
    (agent-workspace-agent (cadr where) (car where))))

(defvar agent-workspace--panels (make-hash-table :test #'eq :weakness 'key)
  "Each agent's panels, as last found: (WORKTREE . CANVASES).
Its bar asks for them at each tick, every second in a turn's first
minute: found again only once one opens (its `panels' change, Agent UI's
`agent-ui-dashboard-open-hook') or its worktree moved; one closed is
dropped as it's read.")

(defun agent-workspace-agent-panels (agent)
  "AGENT's open panels: their canvases, by name (none without Agent UI).
Kept (`agent-workspace--panels'): no buffer looked at, no true name
worked out, until one opens."
  (when-let* ((worktree (agent-workspace-agent-worktree agent)))
    (let ((kept (gethash agent agent-workspace--panels)))
      (unless (equal (car kept) worktree)
        (setq kept (cons worktree (agent-workspace--find-panels worktree)))
        (puthash agent kept agent-workspace--panels))
      (seq-filter #'buffer-live-p (cdr kept)))))

(defun agent-workspace--find-panels (worktree)
  "The open panels of WORKTREE (an agent's): their canvases, by name.
Each project dashboard's canvas whose root is WORKTREE, true names
compared."
  (when-let* ((panels (seq-filter #'agent-ui-dashboard-of (buffer-list))))
    (let ((worktree (file-name-as-directory (file-truename worktree))))
      (seq-sort-by
       #'buffer-name #'string<
       (seq-filter (lambda (buffer)
                     (equal (file-name-as-directory
                             (file-truename (plist-get (agent-ui-dashboard-of buffer) :root)))
                            worktree))
                   panels)))))

(defun agent-workspace--panels-changed-h (agent what)
  "AGENT's panels found again at their next read, one opened or closed.
WHAT: `panels'.  In `agent-workspace-change-functions', first: its
other handlers read them."
  (when (eq what 'panels)
    (remhash agent agent-workspace--panels)))

(defun agent-workspace--panel-opened-h ()
  "A project dashboard opened: every agent's panels found again.
One opened in a pane of its own (yours, from an agent's worktree) says
no `panels' change.  In `agent-ui-dashboard-open-hook'
\(`agent-workspace--mode-hooks')."
  (clrhash agent-workspace--panels))

;; ====== AGENT UI, TOLD ======

(defun agent-workspace--panel-name (name root)
  "Panel NAME's canvas's name, of ROOT:
an agent's worktree's \"NAME · AGENT\", else as Agent UI names
it. `agent-ui-dashboard-name-function'."
  (if-let* ((where (agent-workspace-worktree-of (file-name-as-directory root))))
      (format "%s · %s" name (cadr where))
    (agent-ui-dashboard-default-canvas-name name root)))

(defun agent-workspace--panel-trust-root (root)
  "The root whose trust ROOT's panels share: an agent's worktree's project's.
`agent-ui-trust-root-function'."
  (or (car (agent-workspace-worktree-of (file-name-as-directory root))) root))

(defun agent-workspace--panel-display (canvas)
  "A panel's CANVAS opened for an agent:
an agent's of a crew isn't shown (its pane on the stage shows it), any
other as Agent UI shows it (`agent-ui-dashboard-display': beside the
session that opened it, waiting while that's in another workspace).
`agent-ui-dashboard-display-function'."
  (if-let* ((agent (agent-workspace--panel-agent canvas)))
      (progn
        (with-current-buffer canvas
          (add-hook 'kill-buffer-hook #'agent-workspace--panel-closed-h nil t))
        (agent-workspace--changed agent 'panels))
    (if (fboundp 'agent-ui-dashboard-display)
        (agent-ui-dashboard-display canvas)
      (display-buffer canvas))))

(defun agent-workspace--panel-closed-h ()
  "An agent's panel closed: said (its pane, its bar)."
  (when-let* ((agent (agent-workspace--panel-agent (current-buffer))))
    (run-at-time 0 nil #'agent-workspace--changed agent 'panels)))

;; ====== CLOSED WITH IT ======

(defun agent-workspace--close-panels (agent)
  "AGENT's panels closed."
  (dolist (canvas (agent-workspace-agent-panels agent))
    (let ((kill-buffer-query-functions nil))
      (kill-buffer canvas))))

(defun agent-workspace--panels-state-h (agent _old new)
  "AGENT put to sleep or gone home (killed, forgotten, its crew closed):
its panels closed (NEW: its state).  A restart keeps them.  In
`agent-workspace-state-change-functions'."
  (when (memq new '(asleep home))
    (agent-workspace--close-panels agent)))


;; ====== ITS WORKTREE MOVED ======

(defvar agent-workspace--panels-moving (make-hash-table :test #'eq :weakness 'key)
  "An agent whose worktree is moving:
its panels, as crew.json keeps them, to open again once it has.")

(defun agent-workspace--panels-moving-h (agent)
  "AGENT's worktree about to move (a rename, a role changed):
its panels closed, kept to open again.  In
`agent-workspace-moving-functions'."
  (when-let* ((names (agent-workspace-agent-panel-names agent)))
    (puthash agent names agent-workspace--panels-moving)
    (agent-workspace--close-panels agent)))

(defun agent-workspace--panels-moved-h (agent what)
  "AGENT renamed or given a role, its worktree moved:
its panels opened again there, named after it; not moved after all
\(WHAT: `unmoved'), where they were.  In `agent-workspace-change-functions'."
  (when-let* (((memq what '(renamed role unmoved)))
              (names (gethash agent agent-workspace--panels-moving)))
    (remhash agent agent-workspace--panels-moving)
    (agent-workspace-open-panels agent names)))


;; ====== SAVED WITH THE CREW ======

(defun agent-workspace--panel-saved-name (canvas)
  "Panel CANVAS as crew.json keeps it, as agent-ui open takes it: its name.

Panel CANVAS as crew.json keeps it, as agent-ui open takes it: its name.
A panel is one of its project's dashboards, in its worktree's
.agent-ui/dashboards/: Agent UI opens no file from elsewhere."
  (plist-get (agent-ui-dashboard-of canvas) :name))

(defun agent-workspace-agent-panel-names (agent)
  "AGENT's open panels as crew.json keeps them, sorted.

AGENT's open panels as crew.json keeps them, sorted (see
`agent-workspace--panel-saved-name')."
  (sort (mapcar #'agent-workspace--panel-saved-name (agent-workspace-agent-panels agent))
        #'string<))

(defun agent-workspace-set-panels (agent names)
  "AGENT's panels made NAMES (crew.json's, edited):
the ones missing opened, the others closed."
  (dolist (canvas (agent-workspace-agent-panels agent))
    (unless (member (agent-workspace--panel-saved-name canvas) names)
      (let ((kill-buffer-query-functions nil))
        (kill-buffer canvas))))
  (agent-workspace-open-panels
   agent (seq-difference names (agent-workspace-agent-panel-names agent))))

(defun agent-workspace-open-panels (agent names)
  "AGENT's panels NAMES (crew.json's)
opened again, in its worktree, as its session opens one.  One that can't
open (its file gone): skipped, said; the others open.  None without
Agent UI."
  (when (fboundp 'agent-ui-open-dashboard)
    (dolist (name names)
      (condition-case err
          (agent-ui-open-dashboard name (agent-workspace-agent-worktree agent) t)
        (error
         (display-warning 'agent-workspace
                          (format "%s's panel %s: %s: skipped" (agent-workspace-agent-name agent) name
                                  (string-remove-prefix (format "dashboard %s: " name)
                                                        (agent-ui-error-message err)))))))))

(provide 'agent-workspace-panels)

;;; agent-workspace-panels.el ends here
