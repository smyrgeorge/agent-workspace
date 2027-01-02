;;; agent-workspace-parts.el --- Agent workspace's parts, loaded together  -*- lexical-binding: t; -*-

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

;; Every part of the agent workspace, in order: each can use what the
;; ones before it define.  Required the first time it's used (a command,
;; bin/agent-workspace asking), not with Emacs.
;;
;; Found in their own folder first, as Agent UI's parts: in a long
;; `load-path', finding each one took longer than loading some of them.

;;; Code:

(let ((load-path (cons (file-name-directory (or load-file-name buffer-file-name))
                       load-path)))
  (require 'agent-workspace)
  ;; Agent UI whole: canvases, panes, questions, dashboards (loaded with
  ;; agent-shell otherwise: not yet when bin/agent-workspace asks first).
  (require 'agent-ui)
  (require 'agent-ui-parts)
  (require 'agent-workspace-core)
  (require 'agent-workspace-worktree)
  (require 'agent-workspace-worktree-borrow)
  (require 'agent-workspace-worktree-repositories)
  (require 'agent-workspace-session)
  (require 'agent-workspace-start)
  (require 'agent-workspace-place)
  (require 'agent-workspace-background)
  (require 'agent-workspace-roles)
  (require 'agent-workspace-crews)
  (require 'agent-workspace-worktree-names)
  (require 'agent-workspace-new)
  (require 'agent-workspace-request)
  (require 'agent-workspace-app-look)
  (require 'agent-workspace-app-stage)
  (require 'agent-workspace-app)
  (require 'agent-workspace-favourites)
  (require 'agent-workspace-pins)
  (require 'agent-workspace-holds)
  (require 'agent-workspace-issues)
  (require 'agent-workspace-issues-labels)
  (require 'agent-workspace-room)
  (require 'agent-workspace-hands)
  (require 'agent-workspace-coordinator-questions)
  (require 'agent-workspace-inbox)
  (require 'agent-workspace-worktree-branches)
  (require 'agent-workspace-issues-reader)
  (require 'agent-workspace-issues-reader-flow)
  (require 'agent-workspace-messages)
  (require 'agent-workspace-handover)
  (require 'agent-workspace-panels)
  (require 'agent-workspace-minimap-activity)
  (require 'agent-workspace-minimap)
  (require 'agent-workspace-minimap-coordinator)
  (require 'agent-workspace-log)
  (require 'agent-workspace-log-issues)
  (require 'agent-workspace-flows)
  (require 'agent-workspace-flow-parts)
  (require 'agent-workspace-flow-chain)
  (require 'agent-workspace-flow-starters)
  (require 'agent-workspace-flow-draft)
  (require 'agent-workspace-flow-prompt)
  (require 'agent-workspace-coordinator)
  (require 'agent-workspace-coordinator-pool)
  (require 'agent-workspace-workers)
  (require 'agent-workspace-coordinator-unfinished)
  (require 'agent-workspace-request-finish)
  (require 'agent-workspace-request-take)
  (require 'agent-workspace-flow-move)
  (require 'agent-workspace-coordinator-batches)
  (require 'agent-workspace-coordinator-steps)
  (require 'agent-workspace-stalls)
  (require 'agent-workspace-pulse)
  (require 'agent-workspace-pulse-time)
  (require 'agent-workspace-monitors)
  (require 'agent-workspace-monitors-pane)
  (require 'agent-workspace-extra-pane)
  (require 'agent-workspace-flow-pane)
  (require 'agent-workspace-room-pane)
  (require 'agent-workspace-app-sidebar)
  (require 'agent-workspace-shades)
  (require 'agent-workspace-app-theme)
  (require 'agent-workspace-free)
  (require 'agent-workspace-issues-watch)
  (require 'agent-workspace-issues-give)
  (require 'agent-workspace-coordinator-start)
  (require 'agent-workspace-coordinator-dispatch)
  (require 'agent-workspace-saved)
  (require 'agent-workspace-coordinator-queue)
  (require 'agent-workspace-coordinator-agents)
  (require 'agent-workspace-scaling)
  (require 'agent-workspace-scaling-decide)
  (require 'agent-workspace-scaling-act)
  (require 'agent-workspace-scaling-remove)
  (require 'agent-workspace-flow-pane-scaling)
  (require 'agent-workspace-flow-pane-coordinator)
  (require 'agent-workspace-once)
  (require 'agent-workspace-pause)
  (require 'agent-workspace-app-keys)
  (require 'agent-workspace-app-menu))

(provide 'agent-workspace-parts)

;;; agent-workspace-parts.el ends here
