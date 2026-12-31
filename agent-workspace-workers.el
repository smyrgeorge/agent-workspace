;;; agent-workspace-workers.el --- Agents that take the role of each issue  -*- lexical-binding: t; -*-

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

;; A worker is an agent with no role of its own.  Free, it can be given an
;; issue of any role that has labels and doesn't lead: it takes the role of
;; the step that issue is at, and its session starts again, fresh, with that
;; role's prompt, tools, model, mode, effort, kind and repositories.  Once the issue
;; leaves it (handed on, closed, given back), it has no role: its session
;; stays, to read and to talk to, until its next issue.
;;
;; The same however the issue comes: from the coordinator
;; (coordinator-dispatch.el), from you (t, bin/agent-workspace give: issues.el)
;; or taken by the worker as you asked it to (request-take.el).  An issue no
;; worker can take is refused, saying why.
;;
;; Three roles, which may differ for a moment (core.el, A WORKER):
;;
;; - its own (`agent-workspace-agent-role'), its issue's: it changes as that
;;   issue becomes its, or leaves it;
;; - the one it takes, from the moment an issue is claimed for it: its branch
;;   and its worktrees there are made for that one;
;; - its session's (`agent-workspace-session-role'), the one it started with.
;;   An agent hands its issue on in the middle of a turn: the rest of it has
;;   the same rules, and its log's lines the role the work was done in.
;;
;; How many of a role there may be at once is the pool's to say
;; (coordinator-pool.el).  crew.json keeps that an agent is a worker, and its
;; role while it holds an issue (saved.el).
;;
;; AN AGENT THAT BECOMES ONE
;; Before workers, an agent with a role took the ready issues of that role, its
;; loop on.  Such an agent of a crew.json from then becomes a worker as its crew
;; starts from it (saved.el), if a worker can take its role.  It keeps its name,
;; its colour, its pin, its worktrees with what's in them, and its conversation;
;; the issue it holds too, and its role until that leaves it.  A model, a mode,
;; an effort or a kind given it by hand goes: a worker has its role's.  The room says so,
;; once: it's a worker from then on.  Every other agent stays as it was, its loop
;; off: it gets only what you give it.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-coordinator-pool)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--coordinator-queue-role "agent-workspace-coordinator")
(declare-function agent-workspace--flow-of "agent-workspace-flows")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace-issues-data "agent-workspace-issues")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-room-post "agent-workspace-room")

;; ====== THE ROLES A WORKER CAN TAKE ======

(defun agent-workspace--worker-roles (project)
  "The roles of PROJECT a worker can take, their names, in order.
Those with labels, but one that leads."
  (seq-keep (lambda (role)
              (and (plist-get (cdr role) :labels) (not (plist-get (cdr role) :leads)) (car role)))
            (agent-workspace-roles project)))

(defun agent-workspace--takes-role-p (agent role)
  "Non-nil if AGENT takes issues for ROLE: its own role, or any a worker can."
  (if (agent-workspace-worker-p agent)
      (member role (agent-workspace--worker-roles (agent-workspace-agent-project agent)))
    (equal (agent-workspace-agent-role agent) role)))

(defun agent-workspace--crew-worker-p (project role)
  "Non-nil if PROJECT's crew has a worker, not gone home, that can take ROLE."
  (seq-some (lambda (agent)
              (and (agent-workspace-worker-p agent)
                   (not (eq (agent-workspace-agent-state agent) 'home))
                   (agent-workspace--takes-role-p agent role)))
            (agent-workspace-agents project)))

(defun agent-workspace--worker-role-for (project issue)
  "The role a worker has with ISSUE of PROJECT, a plist: (ROLE . WHY).
ROLE nil: no worker can take it, and WHY, in words."
  (let ((role (agent-workspace--coordinator-queue-role project issue)))
    (cond
     ((member role (agent-workspace--worker-roles project)) (list role))
     ((equal (plist-get issue :type) "epic") '(nil . "it's an epic: give one of its issues"))
     ((plist-get (agent-workspace--project-role project role) :leads)
      (cons nil (format "it's for the role %s, which leads the crew: no worker takes it" role)))
     (role (cons nil (format "it's for the role %s, which has no labels: no worker takes it" role)))
     ((car (agent-workspace--flow-of project (plist-get issue :labels)))
      '(nil . "it's at a step no agent does"))
     (t '(nil . "it has no role's label: a worker takes its role from its issue")))))

;; ====== TAKEN WITH AN ISSUE ======

(defun agent-workspace--worker-take (worker issue)
  "WORKER takes the role of ISSUE, bd's alist, being given it.
Return why it can't, in words, or nil.  Its own role changes once ISSUE is
its (`agent-workspace--note-issue')."
  (let ((project (agent-workspace-agent-project worker))
        (issue (agent-workspace--issue issue)))
    (pcase-let ((`(,role . ,why) (agent-workspace--worker-role-for project issue)))
      (or why
          (cdr (agent-workspace--pool-full (agent-workspace--pool project :but worker) role))
          (progn (agent-workspace--worker-taking-put worker (plist-get issue :id) role)
                 nil)))))

(defun agent-workspace--worker-taking-put (worker id role)
  "WORKER takes ROLE with issue ID, not its yet."
  (puthash worker (cons id role) agent-workspace--worker-taking))

(defun agent-workspace--worker-role-noted (worker id)
  "The role WORKER has with issue ID, its from now on, or nil if it isn't known.
The one it takes with it; else the one it has, started again with its crew
holding ID; else ID's, as bd just said it or the app last fetched it."
  (let ((taking (gethash worker agent-workspace--worker-taking))
        (role (agent-workspace-agent-role worker))
        (project (agent-workspace-agent-project worker)))
    (cond
     ((equal (car taking) id) (cdr taking))
     ((and role (member (agent-workspace-agent-issue worker) (list nil id))) role)
     (t (when-let* ((issue (if (equal (plist-get agent-workspace--issue-known :id) id)
                               (when-let* ((said (plist-get agent-workspace--issue-known :issue))
                                           ((consp said)))
                                 (agent-workspace--issue said))
                             (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                                       (plist-get (agent-workspace-issues-data project) :issues)))))
          (car (agent-workspace--worker-role-for project issue)))))))

(defun agent-workspace--worker-settle (worker issues)
  "WORKER, started again with its crew in a role, holds an issue of ISSUES or none.
ISSUES: the project's, plists.  Noted, or its role dropped: crew.json keeps
the role, and bd says which issue it's for."
  (when (and (agent-workspace-agent-role worker)
             (not (agent-workspace-agent-issue worker))
             (not (agent-workspace--giving-id worker)))
    (let ((held (seq-find (lambda (issue)
                            (and (eq (plist-get issue :status) 'in_progress)
                                 (equal (plist-get issue :assignee) (agent-workspace-agent-name worker))))
                          issues)))
      (agent-workspace--note-issue worker (plist-get held :id) (plist-get held :title)))))

;; ====== AN AGENT THAT BECOMES ONE ======

(defun agent-workspace--worker-becomes-p (project role)
  "Non-nil if an agent of ROLE whose loop is on becomes a worker in PROJECT."
  (member role (agent-workspace--worker-roles project)))

(defun agent-workspace--worker-dropped (name kind model mode effort)
  "What NAME, that becomes a worker, no longer has of its own, in words, or nil.
KIND, MODEL, MODE, EFFORT: those given it by hand, strings, nil for none:
\"ada's model opus and mode plan\"."
  (when-let* ((given (seq-keep (pcase-lambda (`(,what . ,value)) (and value (concat what " " value)))
                               (list (cons "kind" kind) (cons "model" model) (cons "mode" mode)
                                     (cons "effort" effort)))))
    (format "%s's %s" name (string-join given " and "))))

(defun agent-workspace--workers-moved-say (project names dropped off)
  "Say in PROJECT's room that the agents NAMES are workers from now on.
DROPPED: what each had of its own and hasn't any more, in words.  OFF: the
names of those that don't become one, whose loop was on.  Nothing if none."
  (when names
    (agent-workspace-room-post
     project :kind 'note
     :text (concat (format "%s now %s: once free, %s given the next ready issue, of any role"
                           (if (cdr names) (concat (string-join names ", ") " are") (concat (car names) " is"))
                           (if (cdr names) "workers" "a worker")
                           (if (cdr names) "each is" "it's"))
                   (and dropped
                        (format ". A worker has its issue's role's kind, model, mode and effort, so %s went"
                                (string-join dropped ", "))))))
  (when off
    (agent-workspace-room-post
     project :kind 'note
     :text (format "the loop of %s is off: only a worker takes the ready issues by itself" (string-join off ", ")))))

(defun agent-workspace--worker-entry-becomes-p (project entry)
  "Non-nil if ENTRY of PROJECT's crew.json, as read, is one that becomes a worker."
  (and (plist-get entry :loop)
       (not (plist-get entry :worker))
       (agent-workspace--worker-becomes-p project (plist-get entry :role))))

(defun agent-workspace--worker-entries-move (project entries)
  "ENTRIES of PROJECT's crew.json, as read, those from before workers moved over.
See the top of this file.  With their role, as bd says which issue it's for
once the issues are fetched (`agent-workspace--worker-settle').  Those whose
role a worker can't take keep it, their loop off; one whose role the project
hasn't got now (its file being edited, say) is left as it is.
Return (ENTRIES . SAY), SAY a function that says it in the room, or nil: none
moved."
  (let ((roles (agent-workspace-roles project)) names dropped off)
    (let ((moved
           (mapcar
            (lambda (entry)
              (pcase-let (((map :name :role :kind :model :mode :effort) entry))
                (cond
                 ((agent-workspace--worker-entry-becomes-p project entry)
                  (push name names)
                  (push (agent-workspace--worker-dropped name (and kind (symbol-name kind)) model mode effort)
                        dropped)
                  (append (list :name name :worker t)
                          (cl-loop for (key value) on entry by #'cddr
                                   unless (memq key '(:name :worker :kind :model :mode :effort)) append (list key value))))
                 ((and (plist-get entry :loop) (not (plist-get entry :worker)) (assoc role roles))
                  (push name off)
                  (plist-put (copy-sequence entry) :loop nil))
                 (t entry))))
            entries)))
      (cons moved
            (when (or names off)
              (lambda ()
                (agent-workspace--workers-moved-say project (nreverse names) (delq nil (nreverse dropped))
                                                    (nreverse off))))))))

(provide 'agent-workspace-workers)

;;; agent-workspace-workers.el ends here
