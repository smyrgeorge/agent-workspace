;;; agent-workspace-flow-chain.el --- An issue's work followed across flows  -*- lexical-binding: t; -*-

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

;; An issue's chain: the issues tied to it by their flows' outcomes, over any
;; number of flows.  An investigation, the fixes it led to, what they led to.
;;
;; Two issues are tied when one is linked to the other as an outcome links
;; the issue it leads to (`agent-workspace--chain-sources'), and an outcome
;; of a step the other went through leads to a step of its flow, that it went
;; through or came before one it did (`agent-workspace--flow-led').  Linked
;; otherwise, they aren't.  It's worked out from the histories of both, the
;; same way from whichever issue it's asked for, so each of a chain shows the
;; same tree.
;;
;; It's read from bd in the background, from one issue outwards: the issues
;; as bd show has them, their histories, then the issues that depend on those
;; found to be of the chain.  Each issue is read once, so a loop of links
;; ends.  One whose link or flow can't tie it isn't read at all, and a
;; history is read again only once its issue changed.
;;
;; The issue reader's Chain section draws it as a tree.  Read only while
;; that's shown: not with the section folded, nor the reader in no window.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--bd "agent-workspace-issues")
(declare-function agent-workspace--fit "agent-workspace-look")
(declare-function agent-workspace--flow-leads "agent-workspace-flows")
(declare-function agent-workspace--flow-of "agent-workspace-flows")
(declare-function agent-workspace--flow-ways "agent-workspace-flows")
(declare-function agent-workspace--issue "agent-workspace-issues")
(declare-function agent-workspace--reader-draw "agent-workspace-reader")
(declare-function agent-workspace--reader-flow-named "agent-workspace-reader-flow")
(declare-function agent-workspace--reader-flow-summary "agent-workspace-reader-flow")
(declare-function agent-workspace--reader-link "agent-workspace-reader")
(declare-function agent-workspace--reader-status-glyph "agent-workspace-reader")
(declare-function agent-workspace--short-id "agent-workspace-issues")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-issue-flow "agent-workspace-flows")
(defvar agent-workspace--reader-data)
(defvar agent-workspace--reader-folded)
(defvar agent-workspace--reader-id)
(defvar agent-workspace--reader-project)

;; ====== VARIABLES ======

(defconst agent-workspace--chain-at-once 3
  "The bd history commands a chain's reading runs at once.")

(defvar-local agent-workspace--chain-nodes nil
  "In the reader: the issues read for a chain, a table of id to node.
See `agent-workspace--chain-node'.  Kept: a history is read again only once
its issue changed.")
(defvar-local agent-workspace--chain-known nil
  "In the reader: the chains read, a table of an issue's id to its chain.
A chain as `agent-workspace--chain-of' has it, every issue of it to the
same one; or `error', bd failing.")
(defvar-local agent-workspace--chain-due nil
  "In the reader: the id of the issue whose chain is to be read, or nil.
Read as it's drawn, once its section is shown.")
(defvar-local agent-workspace--chain-reading nil
  "In the reader: the reading running, its token, or nil.")

;; ====== WHAT TIES TWO ISSUES ======

(defun agent-workspace--flows-lead-p (flows from to)
  "Non-nil if an outcome of a step of FROM leads to TO.
Names of two of FLOWS, or twice the same."
  (let ((flow (cdr (assoc from flows))))
    (seq-some (pcase-lambda (`(,job . ,_))
                (seq-some (pcase-lambda (`(,_ ,does . ,targets)) (and (eq does 'flow) (assoc to targets)))
                          (agent-workspace--flow-ways flow job)))
              (plist-get flow :jobs))))

(defun agent-workspace--flow-led (flows from to)
  "The outcome of the issue at FROM that leads to the one at TO, or nil.
\(OUTCOME STEP), STEP the one of FROM's it's of: (\"fix\" \"investigate\").
FROM and TO, where each is in its flow, of FLOWS
\(`agent-workspace-issue-flow'): by the steps each went through."
  (cl-flet ((jobs (at) (seq-uniq (seq-keep (lambda (step) (plist-get step :job)) (plist-get at :steps)))))
    (when-let* ((flow (cdr (assoc (plist-get from :flow) flows)))
                (name (plist-get to :flow)))
      (cl-loop for job in (or (jobs to) '(nil))
               thereis (car (agent-workspace--flow-leads flows flow (jobs from) name job))))))

(defun agent-workspace--chain-deps (alist)
  "The issues ALIST (bd's, of one) depends on, but its parent: (ID . TYPE) each.
As bd show has them, the issues themselves, or bd list, their ids."
  (seq-keep (lambda (dep)
              (let ((type (or (alist-get 'dependency_type dep) (alist-get 'type dep))))
                (unless (equal type "parent-child")
                  (cons (or (alist-get 'depends_on_id dep) (alist-get 'id dep)) type))))
            (alist-get 'dependencies alist)))

(defun agent-workspace--chain-sources (deps)
  "The ids of those of DEPS that may have led to the issue depending on them.
DEPS, (ID . TYPE) each, as `agent-workspace--chain-deps' has them.  By their
links: the issue an outcome leads to is `related' to the one it's from, as
its agent is told (`agent-workspace--flow-other-told'), or `discovered-from'
it.  Not `blocks', which only waits for it, nor `relates-to', which bd
writes on either issue."
  (seq-keep (pcase-lambda (`(,id . ,type)) (and (member type '("related" "discovered-from")) id)) deps))

(defun agent-workspace--chain-near (project flows flow deps dependents)
  "The ids of the issues a chain may go on to from one in FLOW (its name).
Of DEPS, those it depends on, the ones that may have led to it; of
DEPENDENTS, those that depend on it, the ones it may have led to: bd's
alists.  By their links (`agent-workspace--chain-sources'), and by
PROJECT's FLOWS: an outcome leads from the one's to the other's."
  (cl-flet ((near (others lead-p)
              (seq-mapcat
               (lambda (other)
                 (when-let* ((its (car (agent-workspace--flow-of project (alist-get 'labels other))))
                             ((funcall lead-p (plist-get its :name))))
                   (agent-workspace--chain-sources
                    (list (cons (alist-get 'id other) (alist-get 'dependency_type other))))))
               others)))
    (append (near deps (lambda (name) (agent-workspace--flows-lead-p flows name flow)))
            (near dependents (lambda (name) (agent-workspace--flows-lead-p flows flow name))))))

;; ====== A CHAIN ======

(defun agent-workspace--chain-node (alist events)
  "An issue read for a chain, a plist, from ALIST (bd show's) and EVENTS.
:issue, its plist; :stamp, to tell once it changed; :deps, what it depends
on (`agent-workspace--chain-deps'); :linked, those as bd has them; :events,
its history, bd's JSON."
  (let ((issue (agent-workspace--issue alist)))
    (list :issue issue :stamp (cons (alist-get 'updated_at alist) issue)
          :deps (agent-workspace--chain-deps alist) :linked (alist-get 'dependencies alist)
          :events events)))

(defun agent-workspace--chain-older-p (a b)
  "Non-nil if the issue plist A was filed before B; at once, by their ids."
  (let ((one (or (plist-get a :created) "")) (other (or (plist-get b :created) "")))
    (if (equal one other)
        (string< (plist-get a :id) (plist-get b :id))
      (string< one other))))

(defun agent-workspace--chain-ties (project nodes)
  "What ties NODES' issues of PROJECT, a table of id to node: (TIES . PLACES).
TIES, (FROM TO OUTCOME STEP) each: FROM's OUTCOME, of its STEP, led to TO.
PLACES, a table of each id to where it is (`agent-workspace-issue-flow')."
  (let ((flows (agent-workspace-flows project))
        (places (make-hash-table :test #'equal))
        (ties nil))
    (maphash (lambda (id node)
               (puthash id (agent-workspace-issue-flow project (plist-get node :issue) :events (plist-get node :events))
                        places))
             nodes)
    (maphash
     (lambda (id node)
       (dolist (other (agent-workspace--chain-sources (plist-get node :deps)))
         (when-let* (((gethash other nodes))
                     (led (agent-workspace--flow-led flows (gethash other places) (gethash id places))))
           (push (append (list other id) led) ties))))
     nodes)
    (cons ties places)))

(defun agent-workspace--chain-members (id ties)
  "The ids of the issues TIES tie to issue ID, over any number, ID first."
  (let ((queue (list id)) (members (list id)))
    (while queue
      (let ((at (pop queue)))
        (pcase-dolist (`(,from ,to . ,_) ties)
          (when-let* ((other (cond ((equal from at) to) ((equal to at) from)))
                      ((not (member other members))))
            (push other members)
            (push other queue)))))
    (nreverse members)))

(defun agent-workspace--chain-of (project id nodes)
  "Issue ID of PROJECT's chain among NODES (a table of id to node), a plist.
:issues, those in it, a table of each id to (ISSUE . PLACE), its plist and
where it is; :ties, theirs (`agent-workspace--chain-ties')."
  (pcase-let* ((`(,ties . ,places) (agent-workspace--chain-ties project nodes))
               (issues (make-hash-table :test #'equal)))
    (dolist (member (agent-workspace--chain-members id ties))
      (when-let* ((node (gethash member nodes)))
        (puthash member (cons (plist-get node :issue) (gethash member places)) issues)))
    (list :issues issues :ties (seq-filter (lambda (tie) (gethash (car tie) issues)) ties))))

(defun agent-workspace--chain-tree (chain)
  "CHAIN's issues as a tree, top down: a plist each.
:id; :last, for each level it's under, non-nil if that branch ends there,
the outermost first (nil: where the work began); :again, non-nil if it's
shown above already (several led to it, or a loop): what it led to isn't
repeated.  The issues of a level the oldest first.  Began nowhere, all of
it a loop: from its oldest."
  (let* ((issues (plist-get chain :issues))
         (order (lambda (ids)
                  (seq-sort (lambda (a b)
                              (agent-workspace--chain-older-p (car (gethash a issues)) (car (gethash b issues))))
                            (seq-uniq ids))))
         (ids (funcall order (hash-table-keys issues)))
         (ties (plist-get chain :ties))
         (rows nil) (seen nil))
    (cl-labels ((walk (id last)
                  (let ((again (member id seen)))
                    (push (list :id id :last last :again (and again t)) rows)
                    (unless again
                      (push id seen)
                      (cl-loop for (child . more) on (funcall order (seq-keep (lambda (tie) (and (equal (car tie) id) (nth 1 tie)))
                                                                              ties))
                               do (walk child (append last (list (not more)))))))))
      (dolist (id ids)
        (unless (seq-some (lambda (tie) (equal (nth 1 tie) id)) ties)
          (walk id nil)))
      (dolist (id ids)
        (unless (member id seen)
          (walk id nil))))
    (nreverse rows)))

;; ====== READ ======

(defun agent-workspace--chain-read (project ids nodes wanted callback)
  "The chain of the first of IDS, an issue of PROJECT, read in the background.
IDS, it and those known to be in its chain, read at once.  NODES, a table of
id to node (`agent-workspace--chain-node'): what was read before, a history
read again only if its issue changed; what's read put there.  WANTED, called
before each command: nil, no more are run, and CALLBACK gets nil.  CALLBACK
called once, with the chain (`agent-workspace--chain-of'), or with the
symbol `error' if bd failed."
  (let ((id (car ids))
        (flows (agent-workspace-flows project))
        ;; What this reading read, and whose dependents it asked for.
        (read (make-hash-table :test #'equal))
        (asked nil))
    (cl-labels
        ((bd (args then)
           (if (funcall wanted)
               (agent-workspace--bd project (append args '("--json")) then)
             (funcall callback nil)))
         ;; TODO's issues, then their histories.
         (issues (todo)
           (bd (append '("show") todo)
               (lambda (json)
                 (cond ((and (consp json) (consp (car json))) (histories json))
                       ;; One known before may be gone since: from it alone.
                       ((cdr todo) (if (hash-table-empty-p read) (issues (list id)) (funcall callback 'error)))
                       (t (funcall callback 'error))))))
         (histories (alists)
           (let ((queue nil) (running 0) (over nil))
             (dolist (alist alists)
               (let* ((new (agent-workspace--chain-node alist nil))
                      (its (plist-get (plist-get new :issue) :id))
                      (had (gethash its nodes)))
                 (if (and had (equal (plist-get had :stamp) (plist-get new :stamp)))
                     (put its (plist-put new :events (plist-get had :events)))
                   (push (cons its new) queue))))
             (setq queue (nreverse queue))
             (cl-labels
                 ((next ()
                    (cond
                     (over)
                     ((and (not queue) (= running 0)) (setq over t) (onwards))
                     ((and queue (not (funcall wanted))) (setq over t) (funcall callback nil))
                     (t (while (and queue (< running agent-workspace--chain-at-once))
                          (pcase-let ((`(,its . ,new) (pop queue)))
                            (cl-incf running)
                            (agent-workspace--bd
                             project (list "history" its "--events" "--json")
                             (lambda (json)
                               (cl-decf running)
                               ;; bd failing: where its labels say, its
                               ;; history read again the next time.
                               (put its (if (eq json 'error) (plist-put new :stamp nil) (plist-put new :events json)))
                               (next)))))))))
               (next))))
         (put (its node)
           (puthash its node nodes)
           (puthash its node read))
         ;; The issues that depend on those now known to be in the chain,
         ;; then the ones not read yet.
         (onwards ()
           (let* ((chain (agent-workspace--chain-of project id read))
                  (members (hash-table-keys (plist-get chain :issues)))
                  (new (seq-difference members asked)))
             (if (not new)
                 (funcall callback chain)
               (setq asked (append new asked))
               (bd (append '("dep" "list") new '("--direction" "up"))
                   (lambda (json)
                     (if (eq json 'error)
                         (funcall callback 'error)
                       (let* ((near (lambda (member)
                                      (agent-workspace--chain-near
                                       project flows (plist-get (cdr (gethash member (plist-get chain :issues))) :flow)
                                       (plist-get (gethash member read) :linked) json)))
                              (todo (seq-remove (lambda (its) (gethash its read)) (seq-uniq (seq-mapcat near new)))))
                         (if todo (issues todo) (onwards))))))))))
      (issues ids))))

;; ====== IN THE ISSUE READER ======

(defun agent-workspace--chain-near-p (project data)
  "Non-nil if DATA's issue (the reader's), of PROJECT, may be in a chain.
It's in a flow, and linked to an issue that may have led to it, or it to."
  (when-let* ((issue (plist-get data :issue))
              (flow (car (agent-workspace--reader-flow-named project issue))))
    (agent-workspace--chain-near project (agent-workspace-flows project) (plist-get flow :name)
                                 (alist-get 'dependencies issue)
                                 (let ((dependents (plist-get data :dependents)))
                                   (and (consp dependents) dependents)))))

(defun agent-workspace--chain-row (chain row id prefix width)
  "ROW of CHAIN's tree as the reader draws it, WIDTH columns at most.
\"├─ ◐ c2d  build: ● review · ada  Lex the escapes\": its status, its id (a
link, PREFIX left out), its flow, where it is in it, its title.  ID, the
issue read: its own bold, marked ◂."
  (pcase-let* ((its (plist-get row :id))
               (`(,issue . ,at) (gethash its (plist-get chain :issues)))
               (last (plist-get row :last))
               (closed (eq (plist-get issue :status) 'closed))
               (step (plist-get (car (last (plist-get at :steps))) :job)))
    (agent-workspace--fit
     (concat "   "
             (propertize (concat (mapconcat (lambda (over) (if over "   " "│  ")) (butlast last) "")
                                 (cond ((not last) "") ((car (last last)) "└─ ") (t "├─ ")))
                         'face 'shadow)
             (agent-workspace--reader-status-glyph (symbol-name (plist-get issue :status))) " "
             (agent-workspace--reader-link (agent-workspace--short-id its prefix) 'issue its)
             (if (equal its id) (propertize " ◂" 'face 'warning) "")
             "  " (propertize (concat (plist-get at :flow) ": ") 'face 'shadow)
             (cond ((plist-get row :again) (propertize "shown above" 'face 'shadow))
                   (closed (concat (propertize "done" 'face 'success)
                                   (if step (propertize (concat ", at " step) 'face 'shadow) "")))
                   (t (agent-workspace--reader-flow-summary at)))
             (if (plist-get row :again)
                 ""
               (concat "  " (propertize (plist-get issue :title)
                                        'face (cond ((equal its id) 'bold) (closed 'shadow))))))
     width)))

(defun agent-workspace--chain-section (project data id prefix width folded)
  "The Chain section of DATA's issue ID, of PROJECT: (TITLE SUMMARY BODY).
Its chain as a tree, WIDTH wide, PREFIX left out of the ids; FOLDED, its
body not drawn.  nil if it's in none, or can't be.  In the reader."
  (when (agent-workspace--chain-near-p project data)
    (let ((chain (and agent-workspace--chain-known (gethash id agent-workspace--chain-known))))
      (pcase chain
        ('nil (list "Chain" "" (propertize "   Reading the issues it's linked to…" 'face 'shadow)))
        ('error (list "Chain (bd didn't answer)" "" (propertize "   gr reads it again" 'face 'shadow)))
        (_
         (let* ((issues (hash-table-values (plist-get chain :issues)))
                (done (seq-count (lambda (issue) (eq (plist-get (car issue) :status) 'closed)) issues)))
           (when (cdr issues)
             (list (format "Chain · %d of %d done" done (length issues)) ""
                   (if folded
                       ""
                     (mapconcat (lambda (row) (agent-workspace--chain-row chain row id prefix width))
                                (agent-workspace--chain-tree chain) "\n"))))))))))

(defun agent-workspace--chain-wanted-p (buffer id)
  "Non-nil if BUFFER, the reader, shows issue ID's Chain section now.
In a window, and not folded."
  (and (buffer-live-p buffer)
       (get-buffer-window buffer t)
       (with-current-buffer buffer
         (and (equal agent-workspace--reader-id id)
              (not (memq 'chain agent-workspace--reader-folded))))))

(defun agent-workspace--chain-read-due (buffer)
  "The chain of BUFFER's issue (the reader's) read, if it's due and shown.
Called as it's drawn: folded or in no window, it stays due."
  (with-current-buffer buffer
    (when-let* ((id agent-workspace--chain-due)
                ((agent-workspace--chain-wanted-p buffer id))
                (project agent-workspace--reader-project)
                (data agent-workspace--reader-data))
      (setq agent-workspace--chain-due nil)
      (when (agent-workspace--chain-near-p project data)
        (unless agent-workspace--chain-nodes
          (setq agent-workspace--chain-nodes (make-hash-table :test #'equal)
                agent-workspace--chain-known (make-hash-table :test #'equal)))
        (when (> (hash-table-count agent-workspace--chain-nodes) 200)
          (clrhash agent-workspace--chain-nodes)
          (clrhash agent-workspace--chain-known))
        (when (consp (plist-get data :events))
          ;; Its own history, just read.
          (puthash id (agent-workspace--chain-node (plist-get data :issue) (plist-get data :events))
                   agent-workspace--chain-nodes))
        (let ((token (list id))
              (known (gethash id agent-workspace--chain-known)))
          (setq agent-workspace--chain-reading token)
          (agent-workspace--chain-read
           project (cons id (and (consp known) (remove id (hash-table-keys (plist-get known :issues)))))
           agent-workspace--chain-nodes
           (lambda () (agent-workspace--chain-wanted-p buffer id))
           (lambda (chain) (agent-workspace--chain-got buffer id token chain))))))))

(defun agent-workspace--chain-got (buffer id token chain)
  "CHAIN, issue ID's, read for BUFFER, the reader: kept, and drawn.
TOKEN, its reading's: one a later one replaced changes nothing.  CHAIN nil,
no longer shown as it was read: due again.  bd failing: the one known kept."
  (when (and (buffer-live-p buffer)
             (eq token (buffer-local-value 'agent-workspace--chain-reading buffer)))
    (with-current-buffer buffer
      (setq agent-workspace--chain-reading nil)
      (cond ((not chain)
             (when (equal agent-workspace--reader-id id)
               (setq agent-workspace--chain-due id)))
            ((eq chain 'error)
             (unless (consp (gethash id agent-workspace--chain-known))
               (puthash id 'error agent-workspace--chain-known)))
            (t (dolist (member (hash-table-keys (plist-get chain :issues)))
                 (puthash member chain agent-workspace--chain-known))))
      (when (and chain (equal agent-workspace--reader-id id))
        (agent-workspace--reader-draw buffer)))))

(provide 'agent-workspace-flow-chain)

;;; agent-workspace-flow-chain.el ends here
