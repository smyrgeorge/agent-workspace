;;; agent-workspace-names.el --- An agent's name on its worktree  -*- lexical-binding: t; -*-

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

;; An agent's name on its worktree, in Emacs.
;;
;; A worktree's files belong to the project "PROJECT · NAME" (projectile's
;; and project.el's name for it, so a workspace made for it says it too).
;; Their mode line shows the agent: its avatar and name in its colour, its
;; role ("▌A ada · builder"); a click selects it.  Their tab starts with its
;; avatar (`agent-workspace-tab-prefix').  A file's agent is found from its
;; worktree's folder (ROLE-NAME) through the crew, so it's there asleep or
;; gone home too; a worktree left by a forgotten agent shows its name (its
;; lock's reason says it; else its branch, agent/NAME, at rest) dimmed.
;; Mode lines and tabs ask at each redisplay: a buffer keeps its file's
;; agent until its crew changes or an agent's worktree moves.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--percent-escaped "agent-workspace-look")
(declare-function agent-workspace--select-from-anywhere "agent-workspace-app")
(declare-function agent-workspace--worktree-agent-name "agent-workspace-worktree")
(defvar agent-workspace-worktrees-directory)

(declare-function project-root "project")

;; ====== VARIABLES ======

(defvar agent-workspace-select-function #'agent-workspace--select-from-anywhere
  "Called with an agent to select it (a click on its name in a mode line).
The app sets it; meanwhile the agent's session is shown.")

(defvar agent-workspace-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'agent-workspace-mode-line-select)
    map)
  "Keys on an agent's name in a mode line.")

;; ====== A FILE'S AGENT ======

(defun agent-workspace-worktree-of (file)
  "If FILE is in an agent's worktree:
\(PROJECT NAME), the main checkout's folder and the agent's name; the
outermost, for a worktree's own .agent-shell/."
  (let ((file (expand-file-name file)))
    (when (string-match (concat "\\`\\(.*?/\\)"
                                (regexp-quote (file-name-as-directory agent-workspace-worktrees-directory))
                                "\\([^/]+\\)\\(?:/\\|\\'\\)")
                        file)
      (let ((project (match-string 1 file))
            (folder (match-string 2 file)))
        (list project (agent-workspace--worktree-name project folder))))))

(defun agent-workspace--worktree-name (project folder)
  "The name of the agent whose worktree is FOLDER (ROLE-NAME) in PROJECT:
its crew's agent there, else a forgotten agent's (its lock's reason, else
its branch agent/NAME: `agent-workspace--worktree-agent-name'), else
FOLDER."
  (or (when-let* ((agent (seq-find (lambda (agent)
                                     (equal folder (file-name-nondirectory
                                                    (directory-file-name
                                                     (or (agent-workspace-agent-worktree agent)
                                                         (concat (agent-workspace-agent-role agent) "-"
                                                                 (agent-workspace-agent-name agent)))))))
                                   (condition-case nil (agent-workspace-agents project) (error nil)))))
        (agent-workspace-agent-name agent))
      (agent-workspace--worktree-agent-name
       (expand-file-name folder (expand-file-name agent-workspace-worktrees-directory project)))
      folder))

(defvar agent-workspace--names-tick 0
  "Counted up when an agent's worktree moves (renamed, given a role).
A buffer's file's agent, kept (`agent-workspace--buffer-where'), is then
worked out again.")

(defvar-local agent-workspace--where-kept nil
  "The buffer's file's agent as last worked out: a plist.
Its :where (`agent-workspace--buffer-where' says), and what it holds
for: its :file, :tick (`agent-workspace--names-tick'), :root (its
project as the crews' key) and :crew (that crew's agents then).")

(defun agent-workspace--buffer-where (buffer)
  "BUFFER's file's agent, if it's in an agent's worktree, else nil.
\(PROJECT NAME AGENT): PROJECT and NAME as `agent-workspace-worktree-of'
says, AGENT the crew's agent NAME, nil for a forgotten agent's worktree
or a crew not open: (\"/home/me/demo/\" \"ada\" #s(agent-workspace-agent
...)).

Worked out once, then kept in BUFFER until its file changes, its crew
does (opened or closed, an agent made or forgotten) or an agent's
worktree moves: its mode line and its tab ask at each redisplay, and
working it out reads a forgotten agent's git files, and its project's
true name when its crew isn't open."
  (when-let* (((buffer-live-p buffer))
              (file (buffer-file-name buffer)))
    (let ((kept (buffer-local-value 'agent-workspace--where-kept buffer)))
      (unless (and (equal (plist-get kept :file) file)
                   (eql (plist-get kept :tick) agent-workspace--names-tick)
                   (eq (plist-get kept :crew)
                       (and (plist-get kept :root)
                            (gethash (plist-get kept :root) agent-workspace--crews))))
        (setq kept (agent-workspace--file-where file))
        (with-current-buffer buffer
          (setq agent-workspace--where-kept kept)))
      (plist-get kept :where))))

(defun agent-workspace--file-where (file)
  "FILE's agent, worked out: `agent-workspace--where-kept' for it."
  (let* ((where (agent-workspace-worktree-of file))
         (root (and where (agent-workspace--root (car where)))))
    (list :file file :tick agent-workspace--names-tick :root root
          :crew (and root (gethash root agent-workspace--crews))
          :where (and where
                      (list (car where) (cadr where) (agent-workspace-agent (cadr where) root))))))

(defun agent-workspace--names-changed-h (_agent what)
  "Count `agent-workspace--names-tick' up if WHAT moved an agent's worktree.
In `agent-workspace-change-functions': files' agents worked out again."
  (when (memq what '(renamed role unmoved))
    (cl-incf agent-workspace--names-tick)))

(defun agent-workspace-file-agent (&optional file)
  "The agent whose worktree FILE (default: the buffer's) is in, or nil."
  (when-let* ((file (or file buffer-file-name))
              (where (agent-workspace-worktree-of file)))
    (agent-workspace-agent (cadr where) (car where))))

(defun agent-workspace-project-name (root)
  "The project name of ROOT if it's an agent's worktree: \"doom · ada\"."
  (when-let* ((where (agent-workspace-worktree-of (file-name-as-directory root))))
    (format "%s · %s" (file-name-nondirectory (directory-file-name (car where))) (cadr where))))

(defun agent-workspace--projectile-name-a (fn root)
  "ROOT's name, as projectile's FN gives it:
an agent's worktree's is \"PROJECT · NAME\"."
  (or (agent-workspace-project-name root) (funcall fn root)))

(defun agent-workspace--project-name-a (fn project)
  "PROJECT's name, as project.el's FN gives it:
an agent's worktree's is \"PROJECT · NAME\"."
  (or (condition-case nil (agent-workspace-project-name (project-root project)) (error nil))
      (funcall fn project)))



;; ====== ITS NAME SHOWN ======

(defun agent-workspace-avatar (agent &optional dimmed)
  "AGENT's avatar as text: \"▌A\", in its colour (DIMMED: the shadow face's).
AGENT may be a name only (a forgotten agent's)."
  (let ((name (if (stringp agent) agent (agent-workspace-agent-name agent))))
    (propertize (concat "▌" (upcase (substring name 0 1)))
                'face (if (or dimmed (stringp agent))
                          'shadow
                        (list :foreground (face-foreground (agent-workspace-agent-face agent) nil t)
                              :weight 'bold)))))

(defun agent-workspace--name-text (agent)
  "AGENT's name in its colour."
  (propertize (agent-workspace-agent-name agent)
              'face (list :foreground (face-foreground (agent-workspace-agent-face agent) nil t))))

(defun agent-workspace-mode-line ()
  "In a buffer of an agent's worktree, the agent for its mode line:
\"▌A ada · builder\"; a forgotten agent's name, dimmed. Else nil. A % in
it (its role's name) doubled, as itself: the mode line's text."
  (when-let* ((where (agent-workspace--buffer-where (current-buffer))))
    (agent-workspace--percent-escaped
     (if-let* ((agent (nth 2 where)))
         (concat " "
                 (propertize (concat (agent-workspace-avatar agent) " " (agent-workspace--name-text agent)
                                     (propertize " · " 'face 'agent-workspace-label)
                                     (propertize (agent-workspace-agent-role agent) 'face 'agent-workspace-label))
                             'help-echo (format "%s's worktree (%s, %s): click to select %s"
                                                (agent-workspace-agent-name agent)
                                                (agent-workspace-agent-role agent)
                                                (agent-workspace-state-text agent)
                                                (agent-workspace-agent-name agent))
                             'mouse-face 'mode-line-highlight
                             'local-map agent-workspace-mode-line-map)
                 " ")
       (concat " "
               (propertize (concat (agent-workspace-avatar (cadr where)) " " (cadr where))
                           'face 'shadow
                           'help-echo (format "%s's worktree: no longer in the crew" (cadr where)))
               " ")))))


(defun agent-workspace-mode-line-select (event)
  "Select the agent whose name was clicked (EVENT) in a mode line."
  (interactive "e")
  (when-let* ((agent (with-current-buffer (window-buffer (posn-window (event-start event)))
                       (agent-workspace-file-agent))))
    (funcall agent-workspace-select-function agent)))

(defun agent-workspace--show-session (agent)
  "Show AGENT's session, if it runs."
  (if (agent-workspace-live-p agent)
      (pop-to-buffer (agent-workspace-agent-buffer agent))
    (message "%s is %s" (agent-workspace-agent-name agent) (agent-workspace-state-text agent))))

(defun agent-workspace-tab-prefix (buffer)
  "BUFFER's tab's start if it visits a file of an agent's worktree:
the agent's avatar (a forgotten one's dimmed), then a space.  Else nil."
  (when-let* ((where (agent-workspace--buffer-where buffer)))
    (concat (agent-workspace-avatar (or (nth 2 where) (cadr where))) " ")))

(provide 'agent-workspace-names)

;;; agent-workspace-names.el ends here
