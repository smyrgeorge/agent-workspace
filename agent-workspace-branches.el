;;; agent-workspace-branches.el --- The branches waiting to be merged  -*- lexical-binding: t; -*-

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

;; The branches waiting to be merged: every crew agent's branch with commits
;; the main checkout's branch hasn't, then those kept from agents forgotten
;; since, in a view of their own in the stage's place (b; q gives the stage
;; back).
;;
;; A row a branch: its agent, its name, its commits ahead of the main branch
;; and behind it, whether it merges cleanly or with conflicts (git merge-tree:
;; no checkout touched), its agent's state.  RET its commits, d its changes, M
;; merges it, D deletes it (asked first), gr again, q back.
;;
;; Worked out (git) as the view opens, on gr, after RET, d, M or D, and once
;; Emacs is idle after an agent's turn's end while it's shown; drawn again
;; from that as agents change (their states), never worked out on a timer or
;; as it's drawn.  A branch's counts and merge are kept by its commit and the
;; main branch's: worked out again only when either moved.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--branch-holder "agent-workspace-worktree")
(declare-function agent-workspace--branch-notes "agent-workspace-worktree")
(declare-function agent-workspace--git "agent-workspace-worktree")
(declare-function agent-workspace--git-lines "agent-workspace-worktree")
(declare-function agent-workspace--reader-find "agent-workspace-reader")
(declare-function agent-workspace--worktree-agent-name "agent-workspace-worktree")
(declare-function agent-workspace--worktrees "agent-workspace-worktree")
(declare-function agent-workspace-agent-branches "agent-workspace-worktree")
(declare-function agent-workspace-avatar "agent-workspace-names")
(declare-function agent-workspace-branch-commits "agent-workspace-worktree")
(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace-merge "agent-workspace-worktree")
(declare-function agent-workspace-merge-kept "agent-workspace-worktree")
(declare-function agent-workspace-review "agent-workspace-worktree")
(declare-function agent-workspace-review-branch "agent-workspace-worktree")

(declare-function agent-ui-even-glyphs "agent-ui-core")

;; ====== WHICH ======

(defun agent-workspace--branch-counts (project main branch)
  "PROJECT's BRANCH against MAIN:
\(AHEAD . BEHIND), the commits BRANCH has that MAIN hasn't and MAIN's it
hasn't; nil if git can't say."
  (let ((default-directory project))
    (when-let* ((line (agent-workspace--git-line "rev-list" "--left-right" "--count" (concat main "..." branch)))
                (counts (split-string line)))
      (cons (string-to-number (nth 1 counts)) (string-to-number (nth 0 counts))))))

(defun agent-workspace--branch-merges (project main branch)
  "How PROJECT's BRANCH would merge into MAIN:
`cleanly' or `conflicts' (git merge-tree --write-tree: merged in git's
objects, no checkout touched); nil if git can't say (one older than
2.38: no --write-tree)."
  (let ((default-directory project))
    (pcase (process-file "git" nil nil nil "merge-tree" "--write-tree" main branch)
      (0 'cleanly)
      (1 'conflicts))))

(defvar agent-workspace--branch-known (make-hash-table :test #'equal)
  "A project's branches as last worked out:
a table of (BRANCH COMMIT MAIN MAIN-COMMIT) to (AHEAD BEHIND MERGES),
only those it had then.")

(defun agent-workspace--branch-tips (project)
  "PROJECT's branches and the commit each is at: ((NAME . COMMIT)...)."
  (let ((default-directory project))
    (delq nil (mapcar (lambda (line)
                        (and (string-match "\\`\\([0-9a-f]+\\) refs/heads/\\(.+\\)\\'" line)
                             (cons (match-string 2 line) (match-string 1 line))))
                      (agent-workspace--git-lines "for-each-ref" "--format=%(objectname) %(refname)"
                                                  "refs/heads/")))))

(defun agent-workspace--branch-to-merge (project main branch agent name &optional tips known)
  "PROJECT's BRANCH, of AGENT (nil: forgotten) named NAME, as a row:
a plist (:branch :agent :name :ahead :behind :merges); nil if it has
nothing MAIN hasn't. TIPS (`agent-workspace--branch-tips') and KNOWN
\(two tables, the last work-out's and this one's: see
`agent-workspace--branch-known'): counts and merge taken from the last
if neither BRANCH nor MAIN moved, kept in this one."
  (let* ((key (and tips (list branch (cdr (assoc branch tips)) main (or (cdr (assoc main tips)) main))))
         (was (and key (gethash key (car known))))
         (counts (if was (cons (nth 0 was) (nth 1 was)) (agent-workspace--branch-counts project main branch)))
         (merges (cond (was (nth 2 was))
                       ((and counts (> (car counts) 0)) (agent-workspace--branch-merges project main branch)))))
    (when (and key counts)
      (puthash key (list (car counts) (cdr counts) merges) (cdr known)))
    (when (and counts (> (car counts) 0))
      (list :branch branch :agent agent :name name :ahead (car counts) :behind (cdr counts)
            :merges merges))))

(defun agent-workspace-branches-to-merge (project &optional main)
  "PROJECT's branches waiting to be merged into MAIN.

PROJECT's branches waiting to be merged into MAIN (its main checkout's
branch): each crew agent's with commits MAIN hasn't, in the stage's order,
the one it's on first (`agent-workspace-agent-branches'); then those noted
as the work of agents no longer in the crew (forgotten, their branches
kept), by name.  Rows, as `agent-workspace--branch-to-merge' has them.  git
asked once for the branches, worktrees and notes; a branch's counts and
merge only if it or MAIN moved since it was last worked out."
  (let* ((main (or main (agent-workspace-main-branch project)))
         (key (agent-workspace--root project))
         (tips (agent-workspace--branch-tips project))
         (there (mapcar #'car tips))
         (worktrees (agent-workspace--worktrees project))
         (notes (agent-workspace--branch-notes project there))
         (known (cons (or (gethash key agent-workspace--branch-known) (make-hash-table :test #'equal))
                      (make-hash-table :test #'equal)))
         (agents (agent-workspace--ordered project))
         (names (mapcar #'agent-workspace-agent-name agents))
         (theirs nil)
         (rows nil))
    (dolist (agent agents)
      (dolist (branch (agent-workspace-agent-branches agent there worktrees notes))
        (push branch theirs)
        (when-let* ((row (agent-workspace--branch-to-merge project main branch agent
                                                           (agent-workspace-agent-name agent) tips known)))
          (push row rows))))
    (pcase-dolist (`(,branch . ,name) (seq-sort-by #'cdr #'string< notes))
      (unless (or (member name names) (member branch theirs))
        (when-let* ((row (agent-workspace--branch-to-merge project main branch nil name tips known)))
          (push row rows))))
    (puthash key (cdr known) agent-workspace--branch-known)
    (nreverse rows)))

;; ====== ITS VIEW ======

(defvar agent-workspace-branches-mode-map (make-sparse-keymap)
  "Keys in the branches' view (set in agent-workspace-keys.el).")

(defvar-local agent-workspace--branches-project nil "In the branches' view: its project.")
(defvar-local agent-workspace--branches-rows nil
  "In the branches' view:
its rows as last worked out (see `agent-workspace-branches-to-merge').")
(defvar-local agent-workspace--branches-main nil
  "In the branches' view: the main checkout's branch, as last worked out.")
(defvar-local agent-workspace--branches-worked nil
  "In the branches' view: non-nil once it's been worked out.")
(defvar-local agent-workspace--branches-back nil
  "In the branches' view: what q goes back to, (VIEW . BUFFER):
the app's view b came from, the buffer the cursor was in.")
(defvar-local agent-workspace--branches-hl nil
  "In the branches' view: the row at point's highlight and its ▸.")

(define-derived-mode agent-workspace-branches-mode special-mode "Branches"
  "A crew's branches waiting to be merged."
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              header-line-format '(:eval (agent-workspace--branches-header)))
  (add-hook 'post-command-hook #'agent-workspace--branches-highlight nil t)
  (add-hook 'kill-buffer-hook #'agent-workspace--branches-killed-h nil t))

(defun agent-workspace--branches-find (project)
  "PROJECT's branches' view, if it's been made."
  (let ((root (agent-workspace--root project)))
    (seq-find (lambda (buffer) (equal (buffer-local-value 'agent-workspace--branches-project buffer) root))
              (agent-workspace--app-buffers project))))

(defun agent-workspace--branches-buffer (project)
  "PROJECT's branches' view (made the first time)."
  (or (agent-workspace--branches-find project)
      (let ((root (agent-workspace--root project)))
        (with-current-buffer (generate-new-buffer
                              (format "*branches · %s*" (file-name-nondirectory (directory-file-name root))))
          (agent-workspace-branches-mode)
          (setq agent-workspace--branches-project root
                default-directory root)
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

(defun agent-workspace--branches-header ()
  "The branches' view's header line:
the project, its main branch, how many branches wait."
  (when agent-workspace--branches-project
    (agent-workspace--percent-escaped
     (agent-workspace--at-right
      (concat " " (propertize "BRANCHES TO MERGE" 'face 'bold) "   "
              (propertize (concat (file-name-nondirectory (directory-file-name agent-workspace--branches-project))
                                  " → " (or agent-workspace--branches-main ""))
                          'face 'shadow))
      (concat (number-to-string (length agent-workspace--branches-rows)) " ")
      (window-total-width)))))

(defun agent-workspace--branches-agent (row)
  "ROW's agent, while it's in its crew; nil: forgotten."
  (when-let* ((agent (plist-get row :agent)))
    (and (memq agent (agent-workspace-agents (agent-workspace-agent-project agent))) agent)))

(defun agent-workspace--branches-now (row)
  "ROW's Now: its agent's state in its bar's words, or forgotten.
Working, its issue alone: \"demo-1\".  Waiting, in a sentence (no glyph
says it here): \"waiting on 2 commands\"."
  (if-let* ((agent (agent-workspace--branches-agent row)))
      (if (eq (agent-workspace-agent-state agent) 'waiting)
          (agent-workspace-state-text agent)
        (agent-workspace-state-words agent))
    (propertize "forgotten" 'face 'shadow)))

(defun agent-workspace--branches-who (row)
  "ROW's agent: its avatar and name (a forgotten one's dimmed)."
  (if-let* ((agent (agent-workspace--branches-agent row)))
      (concat (agent-workspace-agent-avatar agent) " " (agent-workspace-agent-name-text agent))
    (concat (agent-workspace-avatar (plist-get row :name) t) " "
            (propertize (plist-get row :name) 'face 'shadow))))

(defun agent-workspace--pad (text width &optional left)
  "TEXT padded with spaces to WIDTH columns, on its right.

TEXT padded with spaces to WIDTH columns, on its right (LEFT: on its
left, lined up to the right)."
  (let ((pad (make-string (max 0 (- width (string-width text))) ?\s)))
    (if left (concat pad text) (concat text pad))))

(defun agent-workspace--branches-lines (rows width)
  "ROWS drawn WIDTH columns wide, every column lined up.

ROWS drawn WIDTH columns wide, every column lined up (a branch's name cut
with … to fit): the columns' heads, a line a row (the row on it, as its
`agent-workspace-branch-row' property), the keys.  None: a line saying so."
  (if (not rows)
      (list (propertize "  Nothing to merge: no branch of the crew has commits its main branch hasn't." 'face 'shadow)
            ""
            (propertize "  gr again · q back" 'face 'shadow))
    (let* ((whos (mapcar #'agent-workspace--branches-who rows))
           (nows (mapcar #'agent-workspace--branches-now rows))
           (who-w (apply #'max 5 (mapcar #'string-width whos)))
           (now-w (min 18 (apply #'max 3 (mapcar #'string-width nows))))
           ;; The columns but the branch's, and the gaps between them.
           (fixed (+ 2 who-w 2 2 5 1 6 2 9 2 now-w))
           (branch-w (max 8 (min (apply #'max 6 (mapcar (lambda (row) (string-width (plist-get row :branch))) rows))
                                 (- width fixed)))))
      (append
       (list (propertize (concat "  " (agent-workspace--pad "Agent" who-w) "  " (agent-workspace--pad "Branch" branch-w)
                                 "  Ahead Behind  " (agent-workspace--pad "Merges" 9) "  Now")
                         'face 'shadow))
       (cl-mapcar
        (lambda (row who now)
          (let ((line (concat "  " (agent-workspace--pad who who-w) "  "
                              (agent-workspace--pad (agent-workspace--fit (plist-get row :branch) branch-w) branch-w)
                              "  " (agent-workspace--pad (number-to-string (plist-get row :ahead)) 5 t)
                              " " (agent-workspace--pad (number-to-string (plist-get row :behind)) 6 t)
                              "  " (agent-workspace--pad (pcase (plist-get row :merges)
                                                           ('cleanly (propertize "cleanly" 'face 'success))
                                                           ('conflicts (propertize "conflicts" 'face 'warning))
                                                           (_ ""))
                                                         9)
                              "  " (agent-workspace--fit now now-w))))
            ;; A forgotten agent's, dimmed (its Merges keeps its colour).
            (unless (agent-workspace--branches-agent row)
              (add-face-text-property 0 (length line) 'shadow t line))
            (propertize line 'agent-workspace-branch-row row)))
        rows whos nows)
       (list (propertize "  RET its commits · d review · M merge · D delete · q back" 'face 'shadow))))))

(defun agent-workspace--branches-goto (branch)
  "The cursor on BRANCH's row; non-nil if it's there."
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-branch-row branch
                                                   (lambda (branch row) (equal branch (plist-get row :branch))))))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace--branches-draw (project)
  "PROJECT's branches' view drawn again from its rows as last worked out.

PROJECT's branches' view drawn again from its rows as last worked out
\(nothing run), the cursor on the branch it was on (it gone: the row now in
its place)."
  (when-let* ((buffer (agent-workspace--branches-find project)))
    (with-current-buffer buffer
      (agent-workspace--in-drawing-frame
        (let* ((window (get-buffer-window buffer t))
               (pos (if window (window-point window) (point)))
               (branch (plist-get (get-text-property pos 'agent-workspace-branch-row) :branch))
               (line (line-number-at-pos pos))
               ;; In a terminal its last column is kept for a $.
               (width (if window
                          (- (window-body-width window) (if (agent-workspace--graphic-p) 0 1))
                        100))
               (inhibit-read-only t))
          (erase-buffer)
          (dolist (text (agent-workspace--branches-lines agent-workspace--branches-rows width))
            (let ((row (get-text-property 0 'agent-workspace-branch-row text)))
              (insert (if row (propertize (agent-ui-even-glyphs text) 'agent-workspace-branch-row row) text)
                      (propertize "\n" 'agent-workspace-branch-row row))))
          (unless (and branch (agent-workspace--branches-goto branch))
            (goto-char (point-min))
            (forward-line (1- line))
            (unless (get-text-property (point) 'agent-workspace-branch-row)
              (goto-char (point-min))
              (agent-workspace-branches-next (max 1 (1- line)))))
          (when window (set-window-point window (point)))
          (agent-workspace--branches-highlight))))))

(defun agent-workspace--branches-work-out (project)
  "PROJECT's branches to merge worked out again (git), its view drawn again."
  (when-let* ((buffer (agent-workspace--branches-find project)))
    (let* ((main (agent-workspace-main-branch project))
           (rows (agent-workspace-branches-to-merge project main)))
      (with-current-buffer buffer
        (setq agent-workspace--branches-rows rows
              agent-workspace--branches-main main
              agent-workspace--branches-worked t)))
    (agent-workspace--branches-draw project)))

(defun agent-workspace--branches-highlight ()
  "The row at point highlighted, ▸ before it."
  (let* ((window (get-buffer-window (current-buffer) t))
         (pos (if window (window-point window) (point))))
    (unless agent-workspace--branches-hl
      (setq agent-workspace--branches-hl (cons (make-overlay 1 1) (make-overlay 1 1)))
      (overlay-put (car agent-workspace--branches-hl) 'face 'hl-line)
      (overlay-put (cdr agent-workspace--branches-hl) 'display "▸"))
    (if (get-text-property pos 'agent-workspace-branch-row)
        (save-excursion
          (goto-char pos)
          (move-overlay (car agent-workspace--branches-hl) (line-beginning-position) (1+ (line-end-position)))
          (move-overlay (cdr agent-workspace--branches-hl) (line-beginning-position) (1+ (line-beginning-position))))
      (move-overlay (car agent-workspace--branches-hl) 1 1)
      (move-overlay (cdr agent-workspace--branches-hl) 1 1))))

(defun agent-workspace--branches-shown (project)
  "PROJECT's branches' view, if it's shown: its app's view, in a window."
  (when-let* ((app (agent-workspace--app project))
              ((eq (agent-workspace--app-view app) 'branches))
              (buffer (agent-workspace--branches-find project))
              ((get-buffer-window buffer t)))
    buffer))

;; ====== ITS PLACE IN THE APP ======

(defun agent-workspace--branches-place (app area anew)
  "APP's branches' view in window AREA, the stage's place.

APP's branches' view in window AREA, the stage's place (the issue list
and the minimap stay).  Worked out if it's shown ANEW (the app
shown again) or never was; else drawn again (laid out anew: a border
dragged, a popup gone)."
  (let* ((project (agent-workspace--app-project app))
         (buffer (agent-workspace--branches-buffer project)))
    (set-window-dedicated-p area nil)
    (set-window-buffer area buffer)
    (set-window-parameter area 'header-line-format nil)
    (dolist (parameter '(mode-line-format tab-line-format))
      (set-window-parameter area parameter 'none))
    (set-window-display-table area nil)
    (if (or anew (not (buffer-local-value 'agent-workspace--branches-worked buffer)))
        (agent-workspace--branches-work-out project)
      (agent-workspace--branches-draw project))))

;; ====== ITS COMMANDS ======

(defun agent-workspace-branches ()
  "The crew's branches waiting to be merged, in the stage's place.

The crew's branches waiting to be merged, in the stage's place (b; q
gives it back): each agent's with commits the main branch hasn't, then those
kept from agents forgotten; RET its commits, d its changes, M merges it, D
deletes it, gr again."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app))
         (from (window-buffer (selected-window)))
         (buffer (agent-workspace--branches-buffer project)))
    (unless (eq (agent-workspace--app-view app) 'branches)
      (with-current-buffer buffer
        (setq agent-workspace--branches-back (cons (agent-workspace--app-view app) from))))
    (agent-workspace--branches-work-out project)
    (setf (agent-workspace--app-view app) 'branches)
    (agent-workspace-layout app)
    (when-let* ((window (get-buffer-window buffer)))
      (select-window window))))

(defun agent-workspace-branches-quit ()
  "The branches' view closed (q):
the stage back in the branches' place, as it was (the Activity panel
full size, or the issue reader, if b came from there), the cursor where
it was."
  (interactive)
  (let* ((project agent-workspace--branches-project)
         (app (or (agent-workspace--app project) (user-error "The crew's app is closed"))))
    (setf (agent-workspace--app-view app) (agent-workspace--branches-view-back project agent-workspace--branches-back))
    (agent-workspace--view-closed app (cdr agent-workspace--branches-back))))

(defun agent-workspace--branches-view-back (project back)
  "PROJECT's app's view q gives back from the branches, b come from BACK.
\(VIEW . BUFFER), see `agent-workspace--branches-back': the Activity
panel full size; the issue reader, unless it was killed since; else the
stage."
  (pcase (car back)
    ('activity 'activity)
    ((and 'reader (guard (agent-workspace--reader-find project))) 'reader)
    (_ 'stage)))

(defun agent-workspace--branches-killed-h ()
  "The branches' view killed (C-x k, any `kill-buffer'): closed as q closes it.
The cursor, if it was in it, where b was.  Nothing while its app closes,
or it isn't the app's view.  In its `kill-buffer-hook'."
  (when-let* ((project agent-workspace--branches-project)
              (app (agent-workspace--app project))
              ((eq (agent-workspace--app-view app) 'branches)))
    (setf (agent-workspace--app-view app) (agent-workspace--branches-view-back project agent-workspace--branches-back))
    (agent-workspace--view-killed app (cdr agent-workspace--branches-back))))

(defun agent-workspace-branches-next (&optional n)
  "The next branch in the view (N: that many; back if negative)."
  (interactive "p")
  (let ((n (or n 1)))
    (dotimes (_ (abs n))
      (let ((pos (save-excursion
                   (forward-line (if (> n 0) 1 -1))
                   (and (get-text-property (point) 'agent-workspace-branch-row) (point)))))
        (when pos (goto-char pos))))))

(defun agent-workspace-branches-previous (&optional n)
  "The previous branch in the view (N: that many back)."
  (interactive "p")
  (agent-workspace-branches-next (- (or n 1))))

(defun agent-workspace--branches-row ()
  "The row at point (see `agent-workspace--branch-to-merge'), or a user error."
  (or (get-text-property (point) 'agent-workspace-branch-row) (user-error "No branch here")))

(defun agent-workspace--branches-agent-at ()
  "In the branches' view, the agent whose branch is at point.

In the branches' view, the agent whose branch is at point, while it's in
its crew; else nil."
  (and (derived-mode-p 'agent-workspace-branches-mode)
       (when-let* ((row (get-text-property (point) 'agent-workspace-branch-row)))
         (agent-workspace--branches-agent row))))

(defun agent-workspace-branches-commits ()
  "RET:
the branch here's commits the main branch hasn't (MAIN..BRANCH), in
magit's log (else git log's), where you came from (the app left, the
crew going on, as d does).  The view worked out again."
  (interactive)
  (let ((row (agent-workspace--branches-row))
        (project agent-workspace--branches-project))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (unwind-protect
        (agent-workspace-branch-commits project (plist-get row :branch) (plist-get row :name))
      (agent-workspace--branches-work-out project))))

(defun agent-workspace-branches-review ()
  "The branch here's changes (d):
those since it left the main branch (MAIN...BRANCH), in magit, where you
came from (as d on a bar: the app left, the crew going on); a forgotten
agent's too.  The view worked out again."
  (interactive)
  (let ((row (agent-workspace--branches-row))
        (project agent-workspace--branches-project))
    (when (agent-workspace-frame-p) (agent-workspace-leave t))
    (unwind-protect
        (if-let* ((agent (agent-workspace--branches-agent row)))
            (agent-workspace-review agent (plist-get row :branch))
          (agent-workspace-review-branch project (plist-get row :branch) (plist-get row :name)))
      (agent-workspace--branches-work-out project))))

(defun agent-workspace-branches-merge ()
  "M: the branch here merged into your checkout, asking nothing:
a crew agent's as M on its bar does (`agent-workspace-merge': a merge
commit naming it, its agent told and back at rest), a forgotten agent's
the same way, no agent told, deleted once merged
\(`agent-workspace-merge-kept').  The view worked out again."
  (interactive)
  (let ((row (agent-workspace--branches-row))
        (project agent-workspace--branches-project))
    (unwind-protect
        (if-let* ((agent (agent-workspace--branches-agent row)))
            (agent-workspace-merge agent (plist-get row :branch))
          (agent-workspace-merge-kept project (plist-get row :branch)))
      (agent-workspace--branches-work-out project))))

(defun agent-workspace--holder-text (project dir)
  "Where PROJECT's worktree DIR is, for a sentence:
\"your checkout\", \"ada's worktree\" (its agent's, forgotten too), else
its folder."
  (cond ((equal (file-name-as-directory (file-truename dir)) (file-name-as-directory (file-truename project)))
         "your checkout")
        ((agent-workspace--worktree-agent-name dir)
         (format "%s's worktree" (agent-workspace--worktree-agent-name dir)))
        (t (abbreviate-file-name dir))))

(defun agent-workspace-branches-delete ()
  "D:
the branch here deleted, whatever it holds, once you say so, shown its
commits the main branch hasn't; never one checked out in a worktree (an
agent on it: said).  The view worked out again."
  (interactive)
  (let* ((row (agent-workspace--branches-row))
         (project agent-workspace--branches-project)
         (branch (plist-get row :branch))
         (main (or agent-workspace--branches-main (agent-workspace-main-branch project))))
    (when-let* ((holder (agent-workspace--branch-holder project branch)))
      (user-error "%s is checked out in %s: not deleted" branch (agent-workspace--holder-text project holder)))
    (unwind-protect
        (let* ((default-directory project)
               (commits (agent-workspace--git-lines "log" "--oneline" (concat main ".." branch)))
               (shown (seq-take commits 10)))
          (when (y-or-n-p (format "%s has %d commit%s %s hasn't:\n%s%s\nDelete it, and them? "
                                  branch (length commits) (if (= (length commits) 1) "" "s") main
                                  (mapconcat (lambda (line) (concat "  " line)) shown "\n")
                                  (if (> (length commits) 10) (format "\n  … and %d more" (- (length commits) 10)) "")))
            (agent-workspace--git "branch" "-D" branch)
            (message "Deleted %s" branch)))
      (agent-workspace--branches-work-out project))))

(defun agent-workspace-branches-refresh ()
  "The branches to merge worked out again (gr)."
  (interactive)
  (agent-workspace--branches-work-out agent-workspace--branches-project))

;; ====== KEPT UP TO DATE ======

(defvar agent-workspace--branches-soon (make-hash-table :test #'equal)
  "A project's branches' view to work out once Emacs is idle: its timer.")

(defun agent-workspace--branches-turn-end-h (agent old new)
  "AGENT's turn ended (from OLD, working or its hand raised, to NEW, neither):
its crew's branches' view, shown, worked out again once Emacs is idle
\(not in agent-shell's event; turns ending together: once).  In
`agent-workspace-state-change-functions'."
  (when (and (memq old '(working hand)) (not (memq new '(working hand))))
    (let ((project (agent-workspace--root (agent-workspace-agent-project agent))))
      (when (and (agent-workspace--branches-shown project)
                 (not (gethash project agent-workspace--branches-soon)))
        (puthash project (run-with-idle-timer 0.3 nil #'agent-workspace--branches-idle project)
                 agent-workspace--branches-soon)))))

(defun agent-workspace--branches-idle (project)
  "PROJECT's branches' view worked out, if it's still shown.

PROJECT's branches' view worked out, if it's still shown (Emacs idle
after a turn's end)."
  (remhash project agent-workspace--branches-soon)
  (when (agent-workspace--branches-shown project)
    ;; From a timer: git failing mustn't stop the others.
    (with-demoted-errors "Branches to merge: %S"
      (agent-workspace--branches-work-out project))))


(defun agent-workspace--branches-changed-h (agent what)
  "AGENT's WHAT changed, one its row shows (its state, issue, name, colour):
its crew's branches' view, shown, drawn again (nothing worked out).  Not
as it does something, nor as its context's usage changes (`activity',
`usage': at each of its tool calls).  In
`agent-workspace-change-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    (when (and (memq what '(state issue renamed unmoved colour forgotten))
               (agent-workspace--branches-shown project))
      (agent-workspace--branches-draw project))))


(provide 'agent-workspace-branches)

;;; agent-workspace-branches.el ends here
