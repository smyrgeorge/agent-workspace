;;; agent-workspace-scaling-remove.el --- The agents scaling removes, and why one stays  -*- lexical-binding: t; -*-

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

;; With scaling on (scaling.el), the agents its decisions no longer need
;; (scaling-decide.el) taken out of the crew, nothing of theirs lost.
;;
;; WHO GOES
;; Any agent but a lead's and a pinned one (pins.el), yours too, once it has
;; been idle for long enough itself, no issue ready for its role, which has
;; more than its min: the one idle the longest first, one a look
;; (scaling-act.el).  Never the crew's last one: with no agent, a crew isn't
;; scaled.
;;
;; WHO STAYS (`agent-workspace--scaling-stays', then
;; `agent-workspace--scaling-work', slower: git and the system's processes)
;; - One with something unfinished: an issue, its hand raised, a prompt, an
;;   event or a message waiting, an answer it waits for, a one-job agent or a
;;   temporary monitor it made, its background work.
;; - One you're in a conversation with: the cursor in its session, text typed
;;   there, or you wrote to it since it last took an issue or started, and
;;   haven't seen its answer, or its turn ended less than an hour ago.
;; - One whose worktree, or its worktree of another repository, has changes
;;   not committed, a commit no other branch holds, or a command running.
;; The role's next one, idle for long enough too, goes instead.  Kept by its
;; worktree, it's looked at again in 5 minutes.
;;
;; CHECKED AGAIN RIGHT BEFORE
;; Once one may go, the issues are fetched again, and all of it is decided
;; and checked anew on them: an issue given to it meanwhile, in Emacs or not,
;; keeps it.
;;
;; WHAT BECOMES OF ITS WORK
;; Its worktrees go; its branches with commits the main branch hasn't stay.
;; Work sent back to an agent no longer in the crew (its issue open, ready,
;; assigned to it) is unassigned: any agent of its role takes it.
;;
;; Each is said in the room: who went and why, its branches that stay, an
;; issue unassigned.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-worktree)
(require 'agent-workspace-repositories)
(require 'agent-workspace-pins)
(require 'agent-workspace-scaling-decide)
(require 'agent-workspace-scaling-act)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--background-p "agent-workspace-background")
(declare-function agent-workspace--bd "agent-workspace-issues")
(declare-function agent-workspace--folder-command "agent-workspace-background")
(declare-function agent-workspace--inbox-for "agent-workspace-inbox")
(declare-function agent-workspace--issues-refresh "agent-workspace-issues")
(declare-function agent-workspace--loop-get "agent-workspace-loops")
(declare-function agent-workspace--loop-queued-p "agent-workspace-loops")
(declare-function agent-workspace--loop-typed-p "agent-workspace-loops")
(declare-function agent-workspace--messages-load "agent-workspace-messages")
(declare-function agent-workspace--monitors-state "agent-workspace-monitors")
(declare-function agent-workspace--once-get "agent-workspace-once")
(declare-function agent-workspace--process-table "agent-workspace-session")
(declare-function agent-workspace--process-tree "agent-workspace-session")
(declare-function agent-workspace--session-process "agent-workspace-session")
(declare-function agent-workspace-crew-members "agent-workspace-saved")
(declare-function agent-workspace-crew-save "agent-workspace-saved")
(declare-function agent-workspace-inbox "agent-workspace-inbox")
(declare-function agent-workspace-issues-data "agent-workspace-issues")
(declare-function agent-workspace-log-entries "agent-workspace-log")
(declare-function agent-workspace-once-p "agent-workspace-once")
(defvar agent-workspace--awaiting-answer)
(defvar agent-workspace--event-turns)
(defvar agent-workspace--loop-given)
(defvar agent-workspace--messages-waiting)

;; ====== VARIABLES ======

(defconst agent-workspace--scaling-talk-seconds 3600
  "Seconds after its turn's end that an agent you wrote to is still talked with.")

(defconst agent-workspace--scaling-recheck 300
  "Seconds before an agent its worktree keeps is looked at again.")

(defvar agent-workspace--scaling-talked (make-hash-table :test #'eq :weakness 'key)
  "The agents you wrote to since they last took an issue or started.
An agent to t.")

(defvar agent-workspace--scaling-kept (make-hash-table :test #'eq :weakness 'key)
  "The agents their worktrees keep.
An agent to when it's looked at again, a `float-time', and why it's kept,
in words: (TIME . WHY).")

(defvar agent-workspace--scaling-left (make-hash-table :test #'equal)
  "The agents scaling removed in this Emacs: a project's root to their names.
The crew's log knows them longer, unless it's off.")

;; ====== WHY ONE STAYS ======

(defun agent-workspace--scaling-heard-h (project entry)
  "ENTRY posted in PROJECT's room: whom you write to noted.
A message of yours, to one agent or all.  Called by
`agent-workspace-room-post'."
  (when (eq (plist-get entry :kind) 'you)
    (let ((to (plist-get entry :to)))
      (dolist (agent (agent-workspace-agents project))
        (when (member to (list "all" (agent-workspace-agent-name agent)))
          (puthash agent t agent-workspace--scaling-talked))))))

(defun agent-workspace--scaling-remove-changed-h (agent what)
  "AGENT's WHAT changed: what's kept of it forgotten where that ends it.
Its conversation with you, as it takes an issue or starts anew; its
worktree looked at again as it did something.  In
`agent-workspace-change-functions'."
  (when (or (eq what 'session)
            (and (eq what 'issue) (agent-workspace-agent-issue agent)))
    (remhash agent agent-workspace--scaling-talked))
  (when (memq what '(state issue))
    (remhash agent agent-workspace--scaling-kept)))

(defun agent-workspace--scaling-cursor-p (agent)
  "Non-nil if the cursor is in AGENT's session, on a visible frame."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer)))
    (seq-some (lambda (frame)
                (and (frame-visible-p frame)
                     (eq (window-buffer (frame-selected-window frame)) buffer)))
              (frame-list))))

(defun agent-workspace--scaling-talking (agent now)
  "Why AGENT is in a conversation with you at NOW, in words, or nil."
  (cond ((agent-workspace--scaling-cursor-p agent) "the cursor is in its session")
        ((agent-workspace--loop-typed-p agent) "its prompt has text typed, not sent")
        ((not (gethash agent agent-workspace--scaling-talked)) nil)
        ((eq (agent-workspace-agent-state agent) 'done) "you haven't seen its answer yet")
        ((< (- now (agent-workspace--scaling-rested-since agent now)) agent-workspace--scaling-talk-seconds)
         "you wrote to it a moment ago")))

(defun agent-workspace--scaling-message (agent)
  "Why a message keeps AGENT, in words, or nil."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (its (list name (concat "#" (agent-workspace-agent-role agent)))))
    (agent-workspace--messages-load project)
    (cond ((or (agent-workspace--inbox-for agent (agent-workspace-inbox project))
               (gethash agent agent-workspace--event-turns))
           "an event is queued for it")
          ((agent-workspace--loop-queued-p agent) "a prompt waits in its queue")
          ((or (gethash agent agent-workspace--awaiting-answer)
               (seq-some (lambda (message)
                           (or (member (plist-get message :to) its) (equal (plist-get message :from) name)))
                         (gethash (agent-workspace--root project) agent-workspace--messages-waiting)))
           "a message of its waits")
          ((seq-some (lambda (other)
                       (seq-some (lambda (entry) (equal (plist-get (plist-get entry :message) :from) name))
                                 (gethash other agent-workspace--awaiting-answer)))
                     (agent-workspace-agents project))
           "it waits for another agent's answer"))))

(defun agent-workspace--scaling-stays (agent data now)
  "Why AGENT isn't removed at NOW, in words, or nil if nothing holds it.
DATA: the issues as fetched.  From what Emacs knows: its worktree's
apart (`agent-workspace--scaling-work')."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (agents (agent-workspace-agents project))
         (state (agent-workspace-agent-state agent)))
    (cond
     ((agent-workspace-pinned-p agent) "it's pinned")
     ((plist-get (agent-workspace-role agent) :leads) "it leads the crew")
     ((agent-workspace-once-p agent) "it was made for one job")
     ((null (cdr (seq-remove #'agent-workspace-once-p agents))) "it's the crew's last agent")
     ((eq state 'hand) "its hand is raised")
     ((agent-workspace--background-p agent) "its background work runs")
     ((not (memq state agent-workspace--scaling-rest)) "it isn't at rest")
     ((agent-workspace--scaling-holds-p agent data) "it holds an issue")
     ((or (agent-workspace--loop-get agent :busy) (gethash agent agent-workspace--loop-given)) "it's taking an issue")
     ((agent-workspace--scaling-message agent))
     ((seq-some (lambda (other) (eq (agent-workspace--once-get other :maker) agent)) agents)
      "an agent it made for one job is at work")
     ((seq-some (lambda (monitor) (and (plist-get monitor :temporary) (equal (plist-get monitor :made-by) name)))
                (plist-get (agent-workspace--monitors-state project) :monitors))
      "a temporary monitor it made runs")
     ((agent-workspace--scaling-talking agent now)))))

(defun agent-workspace--scaling-lone-commit-p (dir &optional branch)
  "Non-nil if the worktree DIR's HEAD holds a commit on no branch.
BRANCH, one that goes with its agent, isn't counted; nor may it hold one."
  (let ((default-directory dir))
    (not (string-empty-p
          (apply #'agent-workspace--git
                 `("rev-list" "--max-count=1" "HEAD" ,@(and branch (list (concat "refs/heads/" branch)))
                   "--not" ,@(and branch (list (concat "--exclude=" branch))) "--branches"))))))

(defun agent-workspace--scaling-command (agent)
  "A command running in AGENT's worktrees, in words, or nil.
Not its session's own processes (its agent's, its shell buffer's): what
those run is its background work.  A user error when what runs isn't
known: its own can't be told from the others."
  (let* ((buffer (agent-workspace-agent-buffer agent))
         (roots (delq nil (mapcar (lambda (process) (and (process-live-p process) (process-id process)))
                                  (delq nil (cons (agent-workspace--session-process buffer)
                                                  (and buffer
                                                       (seq-filter (lambda (process) (eq (process-buffer process) buffer))
                                                                   (process-list))))))))
         (table (and roots
                     (or (agent-workspace--process-table)
                         (user-error "What runs in its worktree is unknown: the system lists no process"))))
         (own (mapcan (lambda (pid) (mapcar #'car (agent-workspace--process-tree pid table))) roots)))
    (seq-some (lambda (dir)
                (and dir (file-directory-p dir) (agent-workspace--folder-command dir own)))
              (list (agent-workspace--worktree-live agent) (agent-workspace--repositories-dir agent)))))

(defun agent-workspace--scaling-work (agent)
  "Why AGENT's worktrees keep it, in words, or nil if nothing there does.
Changes not committed, a commit no other branch holds, a command running;
git failing, or the system listing no process, too: what they hold isn't
known."
  (condition-case err
      (let* ((project (agent-workspace-agent-project agent))
             (own (agent-workspace-branch (agent-workspace-agent-name agent)))
             (branch (let ((default-directory project)) (and (agent-workspace--branch-p own) own)))
             (dir (agent-workspace--worktree-live agent)))
        (or (and dir
                 (cond ((agent-workspace--changes dir) "its worktree has changes not committed")
                       ((agent-workspace--scaling-lone-commit-p dir branch)
                        "its worktree has a commit no other branch holds")))
            (seq-some (lambda (worktree)
                        (let ((dir (plist-get worktree :worktree))
                              (name (plist-get worktree :name)))
                          (cond ((agent-workspace--changes dir)
                                 (format "its worktree of %s has changes not committed" name))
                                ((agent-workspace--scaling-lone-commit-p dir)
                                 (format "its worktree of %s has a commit no other branch holds" name)))))
                      (agent-workspace-agent-repositories agent))
            (when-let* ((command (agent-workspace--scaling-command agent)))
              (concat "a command runs in its worktree, " command))))
    (error (error-message-string err))))

;; ====== ONE FEWER ======

(defun agent-workspace--scaling-repositories-remove (agent)
  "AGENT's worktrees of other repositories removed, its branches with work kept.
Those that stay, in words: (\"feat/x (agent-ui)\").  Nothing uncommitted is
there (`agent-workspace--scaling-work'); one git doesn't remove is said by
`agent-workspace--repositories-tidy', as it leaves."
  (delq nil
        (mapcar (lambda (worktree)
                  (let ((repository (plist-get worktree :repository))
                        (branch (plist-get worktree :branch)))
                    (condition-case nil
                        (progn
                          (agent-workspace--repository-remove repository (plist-get worktree :worktree))
                          (and branch
                               (not (agent-workspace--branch-drop repository branch))
                               (format "%s (%s)" branch (plist-get worktree :name))))
                      (error nil))))
                (agent-workspace-agent-repositories agent))))

(defun agent-workspace--scaling-remove (project agent decision)
  "AGENT out of PROJECT's crew, DECISION, its role's, saying why; said."
  (let* ((name (agent-workspace-agent-name agent))
         (root (agent-workspace--root project))
         (stay (append (mapcar #'car (plist-get (agent-workspace-worktree-work agent) :commits))
                       (agent-workspace--scaling-repositories-remove agent))))
    (agent-workspace--scaling-did project 'removed (agent-workspace-agent-role agent) name
                                  (concat (agent-workspace--scaling-why decision name)
                                          (and stay (format "; not merged yet, kept: %s" (string-join stay ", ")))))
    (push name (gethash root agent-workspace--scaling-left))
    (condition-case err
        (agent-workspace-forget agent 'tidy)
      (error (agent-workspace--scaling-say project name "its worktree is still there: %s" (error-message-string err))))
    ;; Emacs stopped right after: it isn't started again.
    (agent-workspace-crew-save project)))

(defun agent-workspace--scaling-leave (project decisions now)
  "One agent of PROJECT that DECISIONS let go removed at NOW: non-nil if one was.
One that may go is first checked again on the issues fetched anew: asked
for, and nobody goes at this look."
  (let* ((data (agent-workspace-issues-data project))
         (asked (agent-workspace--scaling-get project :leaving))
         (going (cl-loop for decision in decisions
                         when (eq (plist-get decision :action) 'remove)
                         append (cl-loop for name in (plist-get decision :agents)
                                         for agent = (agent-workspace-agent name project)
                                         when (and agent
                                                   (<= (or (car (gethash agent agent-workspace--scaling-kept)) 0) now)
                                                   (not (agent-workspace--scaling-stays agent data now)))
                                         collect (cons agent decision)))))
    (cond
     ((not going)
      (agent-workspace--scaling-put project :leaving nil)
      nil)
     ((and asked (>= (or (plist-get data :started) 0) asked))
      (agent-workspace--scaling-put project :leaving nil)
      (seq-some (pcase-lambda (`(,agent . ,decision))
                  (if-let* ((why (agent-workspace--scaling-work agent)))
                      (progn (puthash agent (cons (+ now agent-workspace--scaling-recheck) why)
                                      agent-workspace--scaling-kept)
                             nil)
                    (agent-workspace--scaling-remove project agent decision)
                    t))
                going))
     ;; Not asked yet, or bd didn't answer since.
     ((or (not asked) (>= (- now asked) agent-workspace--scaling-every))
      (agent-workspace--scaling-put project :leaving now)
      (agent-workspace--issues-refresh project)
      nil))))

;; ====== WORK SENT BACK TO ONE THAT LEFT ======

(defun agent-workspace--scaling-left-names (project)
  "The names of the agents PROJECT's crew had, by its log and this Emacs."
  (append (gethash (agent-workspace--root project) agent-workspace--scaling-left)
          (delete-dups (delq nil (mapcar (lambda (entry) (plist-get entry :agent))
                                         (agent-workspace-log-entries project))))))

(defun agent-workspace--scaling-returned (project)
  "PROJECT's ready issues of its roles' assigned to an agent that left it.
Nobody takes one: an issue handed back is its agent's alone.  One of
somebody who never was in the crew is theirs."
  (let ((members (agent-workspace-crew-members project)))
    (when-let* ((theirs (seq-filter (lambda (issue)
                                      (and (plist-get issue :role)
                                           (not (member (plist-get issue :assignee) '(nil "")))
                                           (not (assoc (plist-get issue :assignee) members))))
                                    (plist-get (agent-workspace-issues-data project) :ready)))
                (left (agent-workspace--scaling-left-names project)))
      (seq-filter (lambda (issue) (member (plist-get issue :assignee) left)) theirs))))

(defun agent-workspace--scaling-pass-on (project now)
  "PROJECT's issues sent back to an agent that left unassigned at NOW, by bd.
In the background, each said.  bd failing: said, tried again in 10
minutes.  One given to another, or taken, meanwhile is left as it is."
  (let* ((returned (agent-workspace--scaling-returned project))
         (tries (seq-filter (lambda (try) (seq-some (lambda (issue) (equal (plist-get issue :id) (car try))) returned))
                            (agent-workspace--scaling-get project :passed))))
    (dolist (issue returned)
      (let* ((id (plist-get issue :id))
             (name (plist-get issue :assignee)))
        (when (<= (or (cdr (assoc id tries)) 0) now)
          (setf (alist-get id tries nil nil #'equal) (+ now agent-workspace--scaling-retry))
          (agent-workspace--bd
           project (list "update" id (concat "--if-assignee=" name) "--if-status=open" "--assignee=" "--json")
           (lambda (answer)
             (agent-workspace--scaling-say
              project nil
              (if (eq answer 'error)
                  "couldn't unassign %s, sent back to %s, who left the crew: if it's still so, tried again in 10m for any %s"
                "%s was sent back to %s, who left the crew: any %s takes it")
              id name (plist-get issue :role))
             (agent-workspace--issues-refresh project))))))
    (agent-workspace--scaling-put project :passed tries)))

(provide 'agent-workspace-scaling-remove)

;;; agent-workspace-scaling-remove.el ends here
