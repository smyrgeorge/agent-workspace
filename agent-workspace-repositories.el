;;; agent-workspace-repositories.el --- A role's other repositories, an agent's worktree of each  -*- lexical-binding: t; -*-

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

;; A role's other repositories: those its work changes besides its
;; project, each with the label that selects it (a role file's
;; repositories:, roles.el: agent-ui: ~/dev/agent-ui).  An agent of it given
;; an issue (t, give, its loop, :issue as it's made) gets a worktree of each
;; repository the issue's labels name, as its own worktree goes on the
;; issue's branch (worktree.el's `agent-workspace--issue-branch-go': now, or
;; as its next turn starts):
;;
;; - in .agent-shell/repositories/ROLE-NAME/NAME of its project, NAME its
;;   repository's folder's (agent-ui): out of every repository's files
;;   (.agent-shell/ is kept out of the project's git);
;; - on the issue's branch there, named as in the project (TYPE/ID-WORDS):
;;   one of the issue's there already, whatever its words, else made from
;;   the branch the repository's checkout is on (main);
;; - locked with the agent's name, as its own worktree is.
;;
;; One per repository per agent, as its own worktree is: the next issue
;; naming it moves it to that issue's branch, the branch it leaves deleted
;; if it holds nothing the repository's main branch hasn't.  The issue's
;; branch checked out in another agent's (the issue handed on), that agent
;; at rest or on another issue, with nothing uncommitted there and no
;; command running in it: that worktree is removed first, its branch kept.
;; An agent that can't edit gets one only where the issue's branch is there
;; already.  One that can't be had (its repository not there, changes not
;; committed, its branch held): the issue isn't given, nothing changed.
;;
;; A label added to its issue since, naming another of them: its worktree
;; of it made as the crew's issues are next fetched, it told where; one
;; that can't be had, it told why, tried again at the next fetch.
;;
;; The issue's prompt says where they are (`agent-workspace--issue-prompt-to',
;; core.el); status lists them (`agent-workspace-agent-repositories'); a
;; role's tools, deny and instructions name one as {worktree:NAME}
;; (session.el), filled in as its session starts, whatever its issue.
;;
;; Once its issue is no longer its (closed, handed on, given back; as its
;; turn ends, if it's in one), and when it's forgotten: each worktree not on
;; its issue's branch that holds nothing its repository's main branch hasn't
;; and nothing uncommitted is removed, its branch deleted, said.  Another
;; is kept, said once.  Renamed, or given another role: moved with it.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-worktree)

(declare-function agent-workspace--folder-command "agent-workspace-background")
(declare-function agent-workspace-send "agent-workspace-session")

;; ====== VARIABLES ======

(defconst agent-workspace--repositories-directory ".agent-shell/repositories"
  "Where agents' worktrees of other repositories go, in their project.
\(.agent-shell/ is kept out of its git: see
`agent-workspace--keep-out-of-git'.)")

(defvar agent-workspace--repositories-labels (make-hash-table :test #'eq :weakness 'key)
  "Each agent's issue's labels, as bd said them when it was given it.
\(ISSUE . LABELS): which of its role's repositories it gets a worktree of.")

(defvar agent-workspace--repositories-said (make-hash-table :test #'eq :weakness 'key)
  "Why each agent's worktrees of other repositories were kept: ((DIR . WHY)...).
Not said again until it changes.")

(defvar agent-workspace--repositories-later (make-hash-table :test #'eq :weakness 'key)
  "Agents whose worktrees of other repositories are tidied as their turn ends.")

(defvar agent-workspace--repositories-refused (make-hash-table :test #'eq :weakness 'key)
  "Why each agent's worktrees for labels added to its issue weren't made.
\(ISSUE . WHY), said once; tried again as its issues are next fetched.")

;; ====== A ROLE'S REPOSITORIES ======

(defun agent-workspace--repositories-of (agent)
  "AGENT's role's repositories, their paths expanded.
A plist each: :label, :name (its folder's name) and :path, its folder (a
relative one from AGENT's project's main checkout): (:label \"agent-ui\"
:name \"agent-ui\" :path \"/home/me/dev/agent-ui/\")."
  (let ((project (agent-workspace-agent-project agent)))
    (mapcar (lambda (repository)
              (plist-put (copy-sequence repository) :path
                         (file-name-as-directory (expand-file-name (plist-get repository :path) project))))
            (plist-get (agent-workspace-role agent) :repositories))))

(defun agent-workspace-repositories-directory (project name role)
  "Where the agent NAME, of ROLE, of PROJECT's crew has its other worktrees.
Its worktrees of its role's other repositories, each in a folder named as
its repository's: .agent-shell/repositories/ROLE-NAME/."
  (file-name-as-directory
   (expand-file-name (concat role "-" name)
                     (expand-file-name agent-workspace--repositories-directory project))))

(defun agent-workspace--repositories-dir (agent)
  "AGENT's folder of worktrees of other repositories."
  (agent-workspace-repositories-directory (agent-workspace-agent-project agent)
                                          (agent-workspace-agent-name agent)
                                          (agent-workspace-agent-role agent)))

(defun agent-workspace-repository-worktree (agent name)
  "AGENT's worktree of its role's repository NAME, there or to come.
NAME is its folder's name (\"agent-ui\"); nil if its role lists none so
named: \"/p/.agent-shell/repositories/maintainer-grace/agent-ui/\"."
  (when (seq-find (lambda (repository) (equal (plist-get repository :name) name))
                  (plist-get (agent-workspace-role agent) :repositories))
    (file-name-as-directory (expand-file-name name (agent-workspace--repositories-dir agent)))))

(defun agent-workspace--worktree-placeholder (agent name)
  "{worktree:NAME} in AGENT's role: its worktree of the repository NAME.
Its folder, ~/ for your home folder, or nil if its role lists no
repository NAME (see `agent-workspace-role-placeholders')."
  (when-let* ((dir (agent-workspace-repository-worktree agent name)))
    (abbreviate-file-name (directory-file-name dir))))

;; ====== ITS WORKTREES, THERE ======

(defun agent-workspace--worktree-repository (dir)
  "The main checkout of the repository whose worktree DIR is, or nil.
Its folder, read from its git files, git not run: its .git file's
gitdir:, then the commondir there (\"/home/me/dev/agent-ui/\").  nil
for a main checkout (its .git a folder), or not a worktree."
  (when-let* ((commondir (agent-workspace--worktree-file dir "commondir"))
              (gitdir (agent-workspace--worktree-git-path dir "")))
    (let ((common (directory-file-name (expand-file-name (string-trim commondir) gitdir))))
      (file-name-as-directory (if (equal (file-name-nondirectory common) ".git")
                                  (file-name-directory common)
                                common)))))

(defun agent-workspace-agent-repositories (agent)
  "AGENT's worktrees of other repositories, there now.
A plist each: :name (its folder's, its repository's: \"agent-ui\"),
:repository (that repository's main checkout), :worktree and :branch
\(nil: none checked out).  Read from their git files, git not run."
  (let ((dir (agent-workspace--repositories-dir agent)))
    (when (file-directory-p dir)
      (seq-keep (lambda (name)
                  (let ((worktree (file-name-as-directory (expand-file-name name dir))))
                    (when-let* ((repository (agent-workspace--worktree-repository worktree)))
                      (list :name name :repository repository :worktree worktree
                            :branch (agent-workspace--worktree-head worktree)))))
                (directory-files dir nil directory-files-no-dot-files-regexp)))))

;; ====== AN ISSUE'S ======

(defun agent-workspace--issue-labels (project id)
  "Issue ID of PROJECT's labels, as bd shows them now.
A user error if bd can't say."
  (let ((default-directory project))
    (with-temp-buffer
      (let* ((status (process-file "bd" nil (list t nil) nil "show" id "--json"))
             (data (and (eql status 0)
                        (condition-case nil
                            (json-parse-string (buffer-string) :object-type 'alist :array-type 'list)
                          (json-error nil))))
             ;; A list of issues, as bd shows them; one alone too.
             (issue (if (and (consp (car-safe data)) (consp (caar data))) (car data) data)))
        (unless (consp issue)
          (user-error "%s's labels unknown (bd show %s failed): its worktrees of other repositories need them"
                      id id))
        (alist-get 'labels issue)))))

(defun agent-workspace--repositories-given (agent issue)
  "AGENT given ISSUE: its labels noted, if its role has other repositories.
They say which it gets a worktree of: bd asked now, a user error if it
can't say.  A refusal for labels added before (A LABEL ADDED) forgotten."
  (remhash agent agent-workspace--repositories-refused)
  (if (plist-get (agent-workspace-role agent) :repositories)
      (puthash agent (cons issue (agent-workspace--issue-labels (agent-workspace-agent-project agent) issue))
               agent-workspace--repositories-labels)
    (remhash agent agent-workspace--repositories-labels)))

(defun agent-workspace--issue-branch-p (branch issue)
  "Non-nil if BRANCH is ISSUE's: TYPE/ISSUE or TYPE/ISSUE-WORDS."
  (string-match-p (concat "\\`[^/]+/" (regexp-quote issue) "\\(?:-\\|\\'\\)") branch))

(defun agent-workspace--repositories-plan (agent issue &optional type title labels)
  "The worktrees of other repositories AGENT gets for ISSUE.
One of each repository of its role that ISSUE's labels, noted when it was
given it (`agent-workspace--repositories-given'), or LABELS, name: its
plist (`agent-workspace--repositories-of') with :dir, its worktree's
folder, and :branch, the issue's there (one there already, whatever its
words; else as it'd be named, of TYPE, titled TITLE:
`agent-workspace-issue-branch').  An agent that can't edit: only where
the issue's branch is there already."
  (when-let* ((labels (or labels
                          (when-let* ((noted (gethash agent agent-workspace--repositories-labels))
                                      ((equal (car noted) issue)))
                            (cdr noted)))))
    (let ((edits (agent-workspace-edits-p agent))
          (dir (agent-workspace--repositories-dir agent))
          seen plan)
      (dolist (repository (agent-workspace--repositories-of agent))
        (let ((path (plist-get repository :path)))
          (when (and (member (plist-get repository :label) labels)
                     (not (member path seen)))
            (push path seen)
            ;; One not there: refused as it's checked, saying so.
            (let* ((there (file-directory-p path))
                   (branch (if there
                               (agent-workspace--issue-branch-there path issue type title)
                             (agent-workspace-issue-branch issue type title))))
              (when (or edits (and there (member branch (agent-workspace--branches path))))
                (push (append repository
                              (list :dir (file-name-as-directory (expand-file-name (plist-get repository :name) dir))
                                    :branch branch))
                      plan))))))
      (nreverse plan))))

(defun agent-workspace--repositories-where (plan)
  "Where PLAN's worktrees are, as an agent is told: their repository's, at.
PLAN: `agent-workspace--repositories-plan''s.  \"~/dev/agent-ui's at
~/p/.agent-shell/repositories/maintainer-grace/agent-ui\", joined by
\"; \"."
  (mapconcat (lambda (item)
               (format "%s's at %s"
                       (abbreviate-file-name (directory-file-name (plist-get item :path)))
                       (abbreviate-file-name (directory-file-name (plist-get item :dir)))))
             plan "; "))

(defun agent-workspace--repositories-prompt (agent issue)
  "What ISSUE's prompt to AGENT adds: where its other worktrees are, or \"\"."
  (if-let* ((plan (agent-workspace--repositories-plan agent issue)))
      (format "\n\nIts changes to other repositories go in your worktrees of them, each on its branch: %s."
              (agent-workspace--repositories-where plan))
    ""))

;; ====== MADE, MOVED TO AN ISSUE'S BRANCH ======

(defun agent-workspace--same-dir-p (a b)
  "Non-nil if the folders A and B are the same, by their true names."
  (equal (file-name-as-directory (file-truename a)) (file-name-as-directory (file-truename b))))

(defun agent-workspace--repository-holder (agent item)
  "Where ITEM's branch is checked out, if not in AGENT's worktree of it.
ITEM: one of `agent-workspace--repositories-plan''s.  (DIR . OTHER),
OTHER the agent of AGENT's crew whose worktree DIR is, or nil (your own,
its repository's main checkout); nil if nowhere else."
  (when-let* ((holder (agent-workspace--branch-holder (plist-get item :path) (plist-get item :branch)))
              ((not (agent-workspace--same-dir-p holder (plist-get item :dir)))))
    (cons holder
          (seq-find (lambda (other)
                      (agent-workspace--same-dir-p
                       holder (expand-file-name (plist-get item :name) (agent-workspace--repositories-dir other))))
                    (remq agent (agent-workspace-agents (agent-workspace-agent-project agent)))))))

(defun agent-workspace--repository-at-work-p (agent branch)
  "Non-nil if AGENT, whose worktree of a repository is on BRANCH, uses it.
In a turn (working, its hand raised) on BRANCH's issue, or on none known:
the one it just handed on, maybe.  On another issue: no longer, unless
that one waits for its next turn (`agent-workspace--branch-next')."
  (and (memq (agent-workspace-agent-state agent) '(working hand))
       (or (gethash agent agent-workspace--branch-next)
           (not (agent-workspace-agent-issue agent))
           (agent-workspace--issue-branch-p branch (agent-workspace-agent-issue agent)))))

(defun agent-workspace--repository-held (item dir other)
  "Why ITEM's branch can't be taken from OTHER's worktree DIR now, or nil.
ITEM: one of `agent-workspace--repositories-plan''s.  OTHER at work on it,
changes not committed there, a command still running there, or what runs
there not known."
  (when-let* ((why (cond
                    ((agent-workspace--repository-at-work-p other (plist-get item :branch)) "it's working on it")
                    ((agent-workspace--changes dir) "its worktree has changes not committed")
                    ((condition-case err
                         (when-let* ((command (agent-workspace--folder-command dir)))
                           (format "a command still runs in its worktree (%s)" command))
                       (user-error (error-message-string err)))))))
    (format "%s of %s is %s's: %s" (plist-get item :branch) (plist-get item :name)
            (agent-workspace-agent-name other) why)))

(defun agent-workspace--repositories-held (agent plan)
  "Why a branch of PLAN can't be taken from another agent for AGENT, or nil.
PLAN: `agent-workspace--repositories-plan''s.  A repository not there:
none, `agent-workspace--repositories-blocker' says so."
  (seq-some (lambda (item)
              (when-let* (((file-exists-p (expand-file-name ".git" (plist-get item :path))))
                          (holder (agent-workspace--repository-holder agent item))
                          (other (cdr holder)))
                (agent-workspace--repository-held item (car holder) other)))
            plan))

(defun agent-workspace--repositories-blocker (agent plan)
  "Why AGENT can't have the worktrees of PLAN now, or nil.
PLAN: `agent-workspace--repositories-plan''s.  A repository not there, or
its project itself; its worktree, on another branch, with changes not
committed; the issue's branch checked out elsewhere, but in another
agent's worktree it no longer uses (it's taken from it:
`agent-workspace--repository-held')."
  (let ((project (agent-workspace-agent-project agent))
        (name (agent-workspace-agent-name agent)))
    (seq-some
     (lambda (item)
       (let* ((path (plist-get item :path))
              (repository (plist-get item :name))
              (shown (abbreviate-file-name (directory-file-name path)))
              (dir (plist-get item :dir))
              (there (file-exists-p dir))
              (head (and there (agent-workspace--worktree-head dir)))
              (branch (plist-get item :branch)))
         (cond
          ((not (file-exists-p (expand-file-name ".git" path)))
           (format "%s: not a git repository (its role's repositories:)" shown))
          ((agent-workspace--same-dir-p path project)
           (format "%s is the project: its own worktree has it (its role's repositories:)" shown))
          ((agent-workspace-no-crew-reason path)
           (format "%s: %s" shown (agent-workspace-no-crew-reason path)))
          ((and there (not (when-let* ((of (agent-workspace--worktree-repository dir)))
                             (agent-workspace--same-dir-p of path))))
           (format "%s is there, not a worktree of %s" (abbreviate-file-name (directory-file-name dir)) shown))
          ((and there (not (equal head branch)) (agent-workspace--changes dir))
           (format "%s's worktree of %s has changes not committed, on %s" name repository (or head "no branch")))
          (t
           (pcase-let ((`(,holder . ,other) (agent-workspace--repository-holder agent item)))
             (cond
              ((not holder) nil)
              ((not other)
               (format "%s of %s is checked out in %s" branch repository
                       (abbreviate-file-name (directory-file-name holder))))
              (t (agent-workspace--repository-held item holder other))))))))
     plan)))

(defun agent-workspace--repository-lock (repository dir reason)
  "REPOSITORY's worktree DIR locked with REASON, if it isn't."
  (unless (plist-get (agent-workspace--worktree-entry repository dir) :locked)
    (let ((default-directory repository))
      (agent-workspace--git "worktree" "lock" "--reason" reason (directory-file-name dir)))))

(defun agent-workspace--repository-remove (repository dir &optional branch)
  "REPOSITORY's worktree DIR removed (nothing uncommitted there), BRANCH deleted.
BRANCH: unless another worktree has it."
  (let ((default-directory repository))
    (agent-workspace--worktree-unlock repository dir)
    (agent-workspace--git "worktree" "remove" (directory-file-name dir))
    (when (and branch
               (agent-workspace--branch-p branch)
               (not (agent-workspace--branch-holder repository branch)))
      (agent-workspace--git "branch" "-D" branch))))

(defun agent-workspace--repositories-dir-drop (dir)
  "DIR, a folder of an agent's worktrees of other repositories, gone if empty."
  (when (and (file-directory-p dir) (directory-empty-p dir))
    (delete-directory dir)))

(defun agent-workspace--repository-switch (agent item main)
  "AGENT's worktree of ITEM's repository on ITEM's branch.
ITEM: one of `agent-workspace--repositories-plan''s.  The branch made
from MAIN if it isn't there.  The branch it leaves deleted if it holds
nothing MAIN hasn't, else kept, said."
  (let* ((path (plist-get item :path))
         (dir (plist-get item :dir))
         (branch (plist-get item :branch))
         (old (agent-workspace--worktree-head dir)))
    (unless (equal old branch)
      (let ((default-directory dir))
        (if (agent-workspace--branch-p branch)
            (agent-workspace--git "switch" "--quiet" branch)
          (agent-workspace--git "switch" "--quiet" "--no-track" "-c" branch main)))
      (when (and old (not (equal old main)))
        (if (agent-workspace--ahead-p path old main)
            (agent-workspace--branch-say
             agent (format "keeps %s of %s: it holds commits %s hasn't" old (plist-get item :name) main))
          (let ((default-directory path))
            (agent-workspace--git "branch" "-D" old)))))))

(defun agent-workspace--repositories-open (agent plan)
  "AGENT's worktrees of PLAN made, or moved to their issue's branch.
PLAN: `agent-workspace--repositories-plan''s, checked
\(`agent-workspace--repositories-blocker').  Each made from the branch
its repository's checkout is on, locked with AGENT's name.  One whose
branch another agent has, no longer using it: that agent's worktree of it
removed first, the branch kept."
  (let ((reason (agent-workspace-worktree-reason agent))
        (project (agent-workspace-agent-project agent)))
    (dolist (item plan)
      (let* ((path (plist-get item :path))
             (dir (plist-get item :dir))
             (branch (plist-get item :branch))
             (main (agent-workspace-main-branch path))
             (default-directory path))
        (when-let* ((holder (car (agent-workspace--repository-holder agent item))))
          (agent-workspace--repository-remove path holder)
          (agent-workspace--repositories-dir-drop (file-name-directory (directory-file-name holder))))
        (if (file-exists-p (expand-file-name ".git" dir))
            (agent-workspace--repository-switch agent item main)
          (agent-workspace--keep-out-of-git project)
          ;; Its parent made first: git finds a worktree by its path's parent.
          (make-directory (file-name-directory (directory-file-name dir)) t)
          ;; Its folder gone while git lists it: locked, it's never pruned.
          (when (agent-workspace--worktree-entry path dir)
            (agent-workspace--worktree-unlock path dir)
            (agent-workspace--git "worktree" "prune"))
          (if (agent-workspace--branch-p branch)
              (agent-workspace--git "worktree" "add" (directory-file-name dir) branch)
            (agent-workspace--git "worktree" "add" "-b" branch (directory-file-name dir) main)))
        (agent-workspace--repository-lock path dir reason)))))

(defun agent-workspace--repositories-go (agent issue type title)
  "Check AGENT's worktrees of other repositories for ISSUE (TYPE, TITLE).
Return a function making them (`agent-workspace--repositories-open'),
called once its own worktree is on the issue's branch; a user error,
nothing changed, if one can't be had."
  (when-let* ((plan (agent-workspace--repositories-plan agent issue type title)))
    (when-let* ((why (agent-workspace--repositories-blocker agent plan)))
      (user-error "%s" why))
    (lambda () (agent-workspace--repositories-open agent plan))))

;; ====== A LABEL ADDED ======
;; A label added to the issue an agent holds, naming one of its role's
;; repositories none of its labels did: its worktree of it made as its
;; crew's issues are next fetched (an agent's bd command, .beads changing),
;; while it works too (its own worktree isn't touched), and it's told where
;; (after its turn, if it's in one).  One that can't be had: nothing made,
;; it's told why once, and it's tried again at each fetch while the issue
;; is its.  A label removed changes nothing.

(defun agent-workspace--repositories-make (agent plan)
  "AGENT's worktrees of PLAN made now: nil, else why not.
PLAN: `agent-workspace--repositories-plan''s.  Checked first
\(`agent-workspace--repositories-blocker'): one that can't be had, none
made.  git failing midway: its error's message."
  (or (agent-workspace--repositories-blocker agent plan)
      (condition-case err
          (progn (agent-workspace--repositories-open agent plan) nil)
        (error (error-message-string err)))))

(defun agent-workspace--repositories-tell (agent text)
  "AGENT told TEXT if its session runs, after its turn if it's in one.
No work of its own: the turn it starts makes no branch.  Not sent: said."
  (when (agent-workspace-live-p agent)
    (condition-case err
        (agent-workspace-send agent text :submit t :no-branch t)
      (error (agent-workspace--branch-say
              agent (format "wasn't told of its worktrees: %s" (error-message-string err)))))))

(defun agent-workspace--repositories-added (agent issue added)
  "AGENT's worktrees for ADDED, labels its ISSUE got since it was given it.
ISSUE: a plist, as fetched (`agent-workspace--issue').  Its worktrees of
the repositories of its role ADDED name and its labels didn't: made on
the issue's branch, the labels noted, AGENT told where (\"Your issue
demo-a1b got the label ui. Its changes to other repositories go in your
worktrees of them...\").  One that can't be had
\(`agent-workspace--repositories-make'): nothing made or noted, AGENT
told why once, tried again at the next fetch.  None named: noted."
  (let* ((id (plist-get issue :id))
         (had (cdr (gethash agent agent-workspace--repositories-labels)))
         (old (seq-keep (lambda (repository)
                          (and (member (plist-get repository :label) had) (plist-get repository :path)))
                        (agent-workspace--repositories-of agent)))
         (plan (seq-remove (lambda (item) (member (plist-get item :path) old))
                           (agent-workspace--repositories-plan agent id (plist-get issue :type)
                                                               (plist-get issue :title) (append had added))))
         (labels (seq-uniq (mapcar (lambda (item) (plist-get item :label)) plan)))
         (label (format "%s %s" (if (cdr labels) "labels" "label") (string-join labels ", ")))
         (names (mapconcat (lambda (item) (plist-get item :name)) plan ", "))
         (why (and plan (agent-workspace--repositories-make agent plan))))
    (cond
     (why
      (unless (equal (gethash agent agent-workspace--repositories-refused) (cons id why))
        (puthash agent (cons id why) agent-workspace--repositories-refused)
        (agent-workspace--branch-say agent (format "gets no worktree of %s yet, for %s's %s: %s" names id label why))
        (agent-workspace--repositories-tell
         agent (format "Your issue %s got the %s, but you get no worktree of %s yet: %s. \
You get it once that changes, and you're told." id label names why))))
     (t
      (puthash agent (cons id (append had added)) agent-workspace--repositories-labels)
      (remhash agent agent-workspace--repositories-refused)
      (when plan
        (agent-workspace--branch-say agent (format "has its worktree of %s now: %s got the %s" names id label))
        (agent-workspace--repositories-tell
         agent (format "Your issue %s got the %s. Its changes to other repositories go in your worktrees of them, \
each on its branch: %s." id label (agent-workspace--repositories-where plan))))))))

(defun agent-workspace--repositories-fetched-h (project data)
  "PROJECT's issues just fetched (DATA): labels added to agents' issues.
Each agent whose issue, given it (its labels noted then:
`agent-workspace--repositories-given'), has labels since: its worktrees
of the repositories they name (`agent-workspace--repositories-added').
Not by a fetch started before it got the issue, nor while the issue's
branch waits for its next turn (`agent-workspace--branch-next'): a fetch
after it.  In `agent-workspace-issues-fetched-functions', after
`agent-workspace--issues-mine-h'."
  (when-let* ((started (plist-get data :started))
              ((not (plist-get data :error))))
    (dolist (agent (agent-workspace-agents project))
      (when-let* ((id (agent-workspace-agent-issue agent))
                  (noted (gethash agent agent-workspace--repositories-labels))
                  ((equal (car noted) id))
                  ((> started (gethash agent agent-workspace--issue-noted 0)))
                  ((not (gethash agent agent-workspace--branch-next)))
                  (issue (seq-find (lambda (issue) (equal (plist-get issue :id) id)) (plist-get data :issues)))
                  ((not (eq (plist-get issue :status) 'closed)))
                  (added (seq-difference (plist-get issue :labels) (cdr noted))))
        (agent-workspace--repositories-added agent issue added)))))

;; ====== NO LONGER NEEDED ======

(defun agent-workspace--repositories-tidy (agent &optional all)
  "AGENT's worktrees of other repositories it no longer needs, removed.
Each not on its issue's branch (ALL: every one, AGENT forgotten) that
holds nothing its repository's main branch hasn't and nothing
uncommitted: removed, its branch deleted, said.  Another is kept, said
once.  A failure is said, never signalled."
  (let ((issue (and (not all) (agent-workspace-agent-issue agent)))
        (said (gethash agent agent-workspace--repositories-said)))
    (dolist (worktree (agent-workspace-agent-repositories agent))
      (let ((dir (plist-get worktree :worktree))
            (branch (plist-get worktree :branch))
            (name (plist-get worktree :name)))
        (unless (and issue branch (agent-workspace--issue-branch-p branch issue))
          (condition-case err
              (let* ((repository (plist-get worktree :repository))
                     (main (agent-workspace-main-branch repository))
                     (why (cond ((agent-workspace--changes dir) "it has changes not committed")
                                ((not branch) "it's on no branch")
                                ((agent-workspace--ahead-p repository branch main)
                                 (format "%s holds commits %s hasn't" branch main)))))
                (cond
                 ((not why)
                  (agent-workspace--repository-remove repository dir branch)
                  (setq said (assoc-delete-all dir said))
                  (agent-workspace--branch-say
                   agent (format "removed its worktree of %s: %s holds nothing %s hasn't" name branch main)))
                 ((not (equal why (cdr (assoc dir said))))
                  (setf (alist-get dir said nil nil #'equal) why)
                  (agent-workspace--branch-say
                   agent (format "keeps its worktree of %s, %s: %s" name
                                 (abbreviate-file-name (directory-file-name dir)) why)))))
            (error
             (agent-workspace--branch-say
              agent (format "couldn't tidy its worktree of %s: %s" name (error-message-string err))))))))
    (puthash agent said agent-workspace--repositories-said)
    (agent-workspace--repositories-dir-drop (agent-workspace--repositories-dir agent))))

(defun agent-workspace--repositories-changed-h (agent what)
  "AGENT's WHAT changed: its issue, or it's forgotten.
Its issue: its worktrees of other repositories tidied, as its turn ends
if it's in one; forgotten: all of them
\(`agent-workspace--repositories-tidy').  In
`agent-workspace-change-functions'."
  (pcase what
    ('issue
     (if (agent-workspace--in-turn-p agent)
         (puthash agent t agent-workspace--repositories-later)
       (remhash agent agent-workspace--repositories-later)
       (agent-workspace--repositories-tidy agent)))
    ('forgotten
     (remhash agent agent-workspace--repositories-later)
     (agent-workspace--repositories-tidy agent t)
     (remhash agent agent-workspace--repositories-said))))

(defun agent-workspace--repositories-state-h (agent old new)
  "AGENT went from OLD to NEW: its turn over, its tidy put off done.
In `agent-workspace-state-change-functions'."
  (when (and (memq old '(working hand))
             (not (memq new '(working hand)))
             (gethash agent agent-workspace--repositories-later))
    (remhash agent agent-workspace--repositories-later)
    (agent-workspace--repositories-tidy agent)))

;; ====== RENAMED, ANOTHER ROLE ======

(defun agent-workspace--repositories-move-blocker (agent name role)
  "Why AGENT's worktrees of other repositories can't go to NAME and ROLE's.
nil if they can: a folder there already (a forgotten agent's, kept)."
  (let* ((project (agent-workspace-agent-project agent))
         (to (agent-workspace-repositories-directory project name role)))
    (when (and (file-exists-p to)
               (not (agent-workspace--same-dir-p to (agent-workspace--repositories-dir agent))))
      (format "%s is there already" (file-relative-name (directory-file-name to) project)))))

(defun agent-workspace--repositories-move (agent name role)
  "AGENT's worktrees of other repositories moved to NAME and ROLE's folder.
Each locked again, naming NAME and ROLE.  git failing midway: those
moved put back, the error signalled."
  (let* ((project (agent-workspace-agent-project agent))
         (from (agent-workspace--repositories-dir agent))
         (to (agent-workspace-repositories-directory project name role))
         (reason (format "agent %s (%s), crew of %s" name role
                         (file-name-nondirectory (directory-file-name project))))
         (old-reason (agent-workspace-worktree-reason agent))
         moved)
    (unless (agent-workspace--same-dir-p from to)
      (condition-case err
          (dolist (worktree (agent-workspace-agent-repositories agent))
            (let ((repository (plist-get worktree :repository))
                  (old (plist-get worktree :worktree))
                  (dir (expand-file-name (plist-get worktree :name) to)))
              (make-directory to t)
              ;; git won't move a locked worktree.
              (agent-workspace--worktree-unlock repository old)
              (let ((default-directory repository))
                (agent-workspace--git "worktree" "move" (directory-file-name old) dir))
              (push (list repository old dir) moved)
              (agent-workspace--repository-lock repository dir reason)))
        (error
         (pcase-dolist (`(,repository ,old ,dir) moved)
           (condition-case nil
               (let ((default-directory repository))
                 (agent-workspace--worktree-unlock repository dir)
                 (agent-workspace--git "worktree" "move" dir (directory-file-name old))
                 (agent-workspace--repository-lock repository old old-reason))
             (error nil)))
         (agent-workspace--repositories-dir-drop to)
         (signal (car err) (cdr err))))
      (agent-workspace--repositories-dir-drop from))))

(provide 'agent-workspace-repositories)

;;; agent-workspace-repositories.el ends here
