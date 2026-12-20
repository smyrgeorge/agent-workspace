;;; agent-workspace-favourites.el --- Favourite agents: first on the stage, a key through them  -*- lexical-binding: t; -*-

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

;; Favourite agents: the few you talk to most, first and easy to reach.
;;
;; * on an agent's bar (anywhere in the app, its session after your prefix)
;; marks it a favourite, or unmarks it.  Favourites come first on the stage,
;; in the order you marked them, then the others in the crew's order (role
;; order, then as they were made): the minimap, j / k and M-] / M-[ follow
;; the stage.  A favourite's line has a star before its name, the other
;; lines a blank as wide, their names lined up (none when the crew has no
;; favourite).  M-* anywhere in the app, an agent's session too, goes to the
;; next favourite, the cursor in its session: again, the one after,
;; wrapping.
;;
;; Kept per project in crew.json (saved.el), as "favourites", their names in
;; the order marked, only once you've marked or unmarked one.  Until then the
;; project crew file's favourites (.agent-workspace/crew.json, committed),
;; else (a new crew, an older crew.json) the crew's lead: the agents whose
;; role leads.  Unmarked, it stays so: an empty list is a list.  An agent
;; forgotten drops out; one renamed stays a favourite.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-look)
(require 'agent-workspace-app)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--minimap-soon "agent-workspace-minimap")

;; ====== ITS STATE ======

(defvar agent-workspace--favourites (make-hash-table :test #'equal)
  "The favourites marked, per project: its root to their names.
In the order marked.  A project not in it has none marked or unmarked yet:
its project crew file's are its favourites, else its lead
\(`agent-workspace--favourite-names').")

(defvar agent-workspace--favourites-project (make-hash-table :test #'equal)
  "The favourites of a project's project crew file: its root to their names.
Its crew's while none is marked or unmarked here; a project not in it,
its file says none.")

(defun agent-workspace--favourite-list (project)
  "PROJECT's favourites as a list of names, or :lead.
Those marked here (* on a bar, crew.json's \"favourites\"), else its
project crew file's (.agent-workspace/crew.json's), else :lead: none
said, its lead is a favourite."
  (let ((root (agent-workspace--root project)))
    (gethash root agent-workspace--favourites
             (gethash root agent-workspace--favourites-project :lead))))

(defun agent-workspace--favourite-names (project)
  "The names of PROJECT's favourite agents, in the order marked.
Those marked (* on a bar, crew.json's \"favourites\"), else its project
crew file's, else, none said, its leads': (\"ada\") for a crew whose lead
is ada."
  (let ((marked (agent-workspace--favourite-list project)))
    (if (listp marked)
        marked
      (mapcar #'agent-workspace-agent-name
              (seq-filter (lambda (agent) (plist-get (agent-workspace-role agent) :leads))
                          (agent-workspace-agents project))))))

(defun agent-workspace--favourites (project)
  "PROJECT's favourite agents in its crew now, in the order marked.
See `agent-workspace--favourite-names'."
  (delq nil (mapcar (lambda (name) (agent-workspace-agent name project))
                    (agent-workspace--favourite-names project))))

(defun agent-workspace--favourite-p (agent)
  "Non-nil if AGENT is one of its crew's favourites."
  (member (agent-workspace-agent-name agent)
          (agent-workspace--favourite-names (agent-workspace-agent-project agent))))

(defun agent-workspace--stage-ordered (project)
  "PROJECT's agents in the stage's order:
its favourites first, in the order marked, then the others in the crew's
order (`agent-workspace--ordered').  Favourites ken then ada, a crew
of ada (builder), ken (builder) and sam (scribe): ken, ada, sam."
  (let ((favourites (agent-workspace--favourites project)))
    (append favourites (seq-remove (lambda (agent) (memq agent favourites))
                                   (agent-workspace--ordered project)))))

(defun agent-workspace--favourites-saved (project)
  "PROJECT's favourites as crew.json keeps them:
their names in the order marked, or :lead, none marked or unmarked yet
\(crew.json says nothing: its lead is a favourite)."
  (gethash (agent-workspace--root project) agent-workspace--favourites :lead))

(defun agent-workspace--favourites-load (project crew)
  "PROJECT's favourites as CREW (its crew.json, as read) has them.
Its :favourites, else its :project-favourites (its project crew file's),
else (none there, or no CREW) its lead.  Non-nil if they changed."
  (let* ((key (agent-workspace--root project))
         (was (agent-workspace--favourite-list key)))
    (if (plist-member crew :favourites)
        (puthash key (plist-get crew :favourites) agent-workspace--favourites)
      (remhash key agent-workspace--favourites))
    (if (plist-member crew :project-favourites)
        (puthash key (plist-get crew :project-favourites) agent-workspace--favourites-project)
      (remhash key agent-workspace--favourites-project))
    (not (equal was (agent-workspace--favourite-list key)))))

(defun agent-workspace--favourites-redraw (project)
  "PROJECT's favourites changed, not by a key: its app drawn again.
Its stage tiled again in their order, every line drawn again (the
stars), its minimap."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app)))
    (with-selected-frame (agent-workspace--app-frame app)
      (agent-workspace--retile app)
      (agent-workspace--redraw app)))
  (when (fboundp 'agent-workspace--minimap-soon)
    (agent-workspace--minimap-soon project)))

;; ====== ITS STAR ======

(defun agent-workspace--favourite-mark (agent)
  "What AGENT's line has before its name, two columns or none.
A star in its colour if it's a favourite (★ in a terminal); blanks as
wide if another of its crew is, the names lined up; nothing if its crew
has none."
  (let ((favourites (agent-workspace--favourites (agent-workspace-agent-project agent))))
    (cond ((memq agent favourites)
           (propertize (agent-workspace-glyph 'favourite (if (agent-workspace-dim-p agent)
                                                              'shadow
                                                            (agent-workspace--fg agent)))
                       'help-echo "A favourite: first on the stage (* unmarks it, M-* goes through them)"))
          (favourites "  ")
          (t ""))))

;; ====== CHANGING ======

(defun agent-workspace--favourite-set (agent on)
  "AGENT marked a favourite (ON non-nil), last in the order, or unmarked.
From then on its crew's favourites are the ones marked: its lead stays
one only if it was."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (names (remove name (agent-workspace--favourite-names project))))
    (puthash (agent-workspace--root project) (if on (append names (list name)) names) agent-workspace--favourites)
    (agent-workspace--changed agent 'favourite)))

(defun agent-workspace--favourites-changed-h (agent what)
  "AGENT forgotten (WHAT): out of its crew's favourites.
In `agent-workspace-change-functions'."
  (when (eq what 'forgotten)
    (let* ((key (agent-workspace--root (agent-workspace-agent-project agent)))
           (marked (gethash key agent-workspace--favourites :lead)))
      (when (listp marked)
        (puthash key (remove (agent-workspace-agent-name agent) marked) agent-workspace--favourites)))))

(defun agent-workspace--favourites-renamed-h (agent was)
  "AGENT renamed from WAS: still a favourite if it was, in its place.
One of the project crew file's: those marked here from then on.  In
`agent-workspace-renamed-functions'."
  (let* ((key (agent-workspace--root (agent-workspace-agent-project agent)))
         (marked (agent-workspace--favourite-list key)))
    (when (and (listp marked) (member was marked))
      (puthash key (mapcar (lambda (name) (if (equal name was) (agent-workspace-agent-name agent) name)) marked)
               agent-workspace--favourites))))

;; ====== THE COMMANDS ======

(defun agent-workspace-favourite-here ()
  "Mark the agent a favourite, or unmark it (*).
Favourites come first on the stage, in the order marked, a star before
their names; M-* goes through them.  crew.json keeps them."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (on (not (agent-workspace--favourite-p agent))))
    (agent-workspace--favourite-set agent on)
    (message (if on "%s is a favourite: first on the stage, M-* goes to it" "%s is no longer a favourite")
             (agent-workspace-agent-name agent))))

(defun agent-workspace-favourite-next (&optional n)
  "The next favourite agent selected (N: that many), the cursor in its session.
From the selected one, in the order marked, wrapping; the selected one
not a favourite, the first.  M-* anywhere in the app, an agent's session
too."
  (interactive "p")
  (let* ((n (or n 1))
         (app (agent-workspace--here-or-error))
         (favourites (or (agent-workspace--favourites (agent-workspace--app-project app))
                         (user-error "No favourite agent: * on a bar marks one")))
         (i (or (cl-position (agent-workspace--app-selected app) favourites)
                (if (< n 0) 0 -1))))
    (agent-workspace-select (nth (mod (+ i n) (length favourites)) favourites) t)))

(provide 'agent-workspace-favourites)

;;; agent-workspace-favourites.el ends here
