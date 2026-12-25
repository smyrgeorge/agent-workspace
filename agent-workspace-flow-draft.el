;;; agent-workspace-flow-draft.el --- A first flow, drafted from a crew's roles  -*- lexical-binding: t; -*-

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

;; A crew that works by its roles' hands-to and returns-to, moved to flows:
;; the flow files those two make, as text, for the lead to finish with the
;; user (bin/agent-workspace flows draft; the skill's moving-to-flows.md has
;; the steps).  It reads, and writes nothing.
;;
;; A role of the crew that takes issues (it has labels) is a step, named
;; after its first label.  It leads to the first role of its hands-to that
;; the crew has, as its issues go now, and back to the first of its
;; returns-to.  Roles that no hand-over ties are flows of their own.
;;
;; What it can't know is said beside the draft, a sentence each: where the
;; user approves, which only the roles' instructions say; where issues start;
;; a hands-to: any; several roles named.
;;
;; A crew of starter roles alone, moving as a starter flow does: that flow's
;; name, in place of a draft (flow-starters.el).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--flow-crew-roles "agent-workspace-flow-starters")
(declare-function agent-workspace--flow-files "agent-workspace-flows")
(declare-function agent-workspace--flow-job "agent-workspace-flows")
(declare-function agent-workspace--flow-leads-to "agent-workspace-flow-starters")
(declare-function agent-workspace--flow-ways "agent-workspace-flows")
(declare-function agent-workspace--flows-need "agent-workspace-flow-starters")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-starter-flows "agent-workspace-flow-starters")
(defvar agent-workspace-flows-directory)

;; ====== THE CREW'S HAND-OVERS ======

(defun agent-workspace--draft-moves (project)
  "How PROJECT's crew hands its issues on: a plist for each role with labels.
:role, its name; :spec, its file as read; :next and :back, the first role
of its hands-to and of its returns-to that the crew has, or nil; :any,
non-nil if its hands-to is any; :others, those of its hands-to the crew has
too, which get nothing while it has the first."
  (let* ((roles (agent-workspace-roles project))
         (mine (seq-filter (lambda (name) (plist-get (cdr (assoc name roles)) :labels))
                           (agent-workspace--flow-crew-roles project))))
    (mapcar (lambda (name)
              (let* ((spec (cdr (assoc name roles)))
                     (named (lambda (key)
                              (seq-filter (lambda (other) (and (member other mine) (not (equal other name))))
                                          (plist-get spec key))))
                     (any (and (member "any" (plist-get spec :hands-to)) t))
                     (next (and (not any) (funcall named :hands-to))))
                (list :role name :spec spec :next (car next) :back (car (funcall named :returns-to))
                      :any any :others (cdr next))))
            mine)))

;; ====== THE STARTER FLOWS THAT MATCH ======

(defun agent-workspace--draft-edges (flow starters)
  "Who hands to whom in FLOW, one of STARTERS: (FROM on|back TO) each.
By its agents' roles, the user's steps passed over: of build-with-approval,
\((\"builder\" on \"reviewer\") (\"reviewer\" back \"builder\"))."
  (let ((edges nil))
    (cl-labels ((lead (from does flow job seen)
                  (let ((role (plist-get (agent-workspace--flow-job flow job) :role)))
                    (cond ((not (equal role "user"))
                           (unless (equal role from) (cl-pushnew (list from does role) edges :test #'equal)))
                          ;; The user's: on to what follows it.
                          ((not (member job seen)) (follow from flow job '(on) (cons job seen))))))
                (follow (from flow job kinds seen)
                  (pcase-dolist (`(,_ ,does . ,targets) (agent-workspace--flow-ways flow job))
                    (dolist (target targets)
                      (cond ((eq does 'flow)
                             (lead from 'on (cdr (assoc (car target) starters)) (cadr target) seen))
                            ((memq does kinds) (lead from does flow target seen)))))))
      (pcase-dolist (`(,job . ,spec) (plist-get flow :jobs))
        (unless (equal (plist-get spec :role) "user")
          (follow (plist-get spec :role) flow job '(on back) nil))))
    (nreverse edges)))

(defun agent-workspace--draft-matches (moves)
  "The starter flows that move issues as MOVES do: lists of names.
Each a way to have them all: ((\"build\") (\"build-with-approval\")) for a
builder and a reviewer, investigate with each for an investigator too.
Those with the fewest steps of the user's first."
  (let* ((starters (agent-workspace-starter-flows))
         (wanted (list (mapcar (lambda (move) (plist-get move :role)) moves)
                       (cl-loop for move in moves
                                for role = (plist-get move :role)
                                when (plist-get move :next) collect (list role 'on (plist-get move :next))
                                when (plist-get move :back) collect (list role 'back (plist-get move :back)))))
         (parts (lambda (flow)
                  (list (seq-remove (lambda (role) (equal role "user"))
                                    (mapcar (lambda (job) (plist-get (cdr job) :role)) (plist-get flow :jobs)))
                        (agent-workspace--draft-edges flow starters))))
         (same (lambda (names)
                 (let ((all (mapcar (lambda (name) (funcall parts (cdr (assoc name starters)))) names)))
                   (and (seq-set-equal-p (car wanted) (seq-mapcat #'car all))
                        (seq-set-equal-p (cadr wanted) (seq-mapcat #'cadr all))))))
         (sending (mapcar #'car (seq-filter (lambda (flow) (agent-workspace--flow-leads-to (cdr flow))) starters)))
         (yours (lambda (name)
                  (seq-count (lambda (job) (equal (plist-get (cdr job) :role) "user"))
                             (plist-get (cdr (assoc name starters)) :jobs)))))
    (unless (seq-some (lambda (move) (plist-get move :any)) moves)
      (cl-loop for base in (seq-sort-by yours #'< (seq-difference (mapcar #'car starters) sending))
               for match = (seq-find same (cons (list base) (mapcar (lambda (name) (list base name)) sending)))
               when match collect match))))

;; ====== THE DRAFT ======

(defun agent-workspace--draft-links (moves)
  "The hand-overs of MOVES that go forward: ((ROLE . NEXT)...).
One that would come round to where it began is left out: it goes back."
  (let ((links nil))
    (dolist (move moves (nreverse links))
      (when-let* ((next (plist-get move :next))
                  ((not (member (plist-get move :role) (agent-workspace--draft-after links next)))))
        (push (cons (plist-get move :role) next) links)))))

(defun agent-workspace--draft-after (links role)
  "ROLE and those its issues go to by LINKS, in order."
  (cl-loop while role collect role do (setq role (cdr (assoc role links)))))

(defun agent-workspace--draft-step-names (moves)
  "The name of the step of each of MOVES' roles: ((ROLE . STEP)...).
Its first label, or its own name where that's no step's, or another's."
  (let ((names nil))
    (dolist (move moves (nreverse names))
      (let ((label (car (plist-get (plist-get move :spec) :labels)))
            (role (plist-get move :role))
            (case-fold-search nil))
        (push (cons role (if (and (string-match-p "\\`[a-z][a-z0-9-]*\\'" label)
                                  (not (rassoc label names))
                                  ;; Kept for the role of that name.
                                  (not (seq-some (lambda (other) (and (not (equal label role))
                                                                      (equal label (plist-get other :role))))
                                                 moves)))
                             label
                           role))
              names)))))

(defun agent-workspace--draft-text (name moves links steps)
  "The file of the flow NAME, whose steps are MOVES', in order.
LINKS (`agent-workspace--draft-links') and STEPS, their names."
  (let ((step (lambda (role) (cdr (assoc role steps))))
        (last (plist-get (car (last moves)) :role)))
    (concat
     (format "name: %s\ndescription: %s\njobs:\n" name
             (if (cdr moves)
                 (format "Work that goes from the %s to the %s." (plist-get (car moves) :role) last)
               (format "The %s's work." last)))
     (mapconcat
      (lambda (move)
        (let* ((role (plist-get move :role))
               (needs (cl-loop for (from . to) in links when (equal to role) collect (funcall step from)))
               (next (plist-get move :next))
               (on (cond ((null next) "end")
                         ((assoc role links) "continue")
                         (t (concat "rerun " (funcall step next)))))
               (back (and (agent-workspace--draft-back-p move links) (funcall step (plist-get move :back)))))
          (concat (format "  %s:\n" (funcall step role))
                  (when needs
                    (format "    needs: %s\n" (if (cdr needs) (format "[%s]" (string-join needs ", ")) (car needs))))
                  (format "    role: %s\n" role)
                  (cond (back (format "    outcomes:\n      ok: %s\n      changes: rerun %s\n" on back))
                        ((not (member on '("end" "continue"))) (format "    outcomes:\n      done: %s\n" on))))))
      moves ""))))

(defun agent-workspace--draft-back-p (move links)
  "Non-nil if MOVE's role has work go back to one before it by LINKS."
  (when-let* ((back (plist-get move :back)))
    (member (plist-get move :role) (agent-workspace--draft-after links back))))

(defun agent-workspace--draft-in-order (moves links)
  "MOVES, each after those that lead to it by LINKS."
  (let ((left moves) (ordered nil))
    (while left
      (let ((next (seq-find (lambda (move)
                              (not (seq-some (lambda (other) (equal (cdr (assoc (plist-get other :role) links))
                                                                    (plist-get move :role)))
                                             left)))
                            left)))
        (push next ordered)
        (setq left (remq next left))))
    (nreverse ordered)))

(defun agent-workspace--draft-flows (project moves links steps)
  "The flows MOVES make, for PROJECT: (NAME . MOVES), each in order.
One for each set of roles that LINKS tie, named after its first step, as no
flow of PROJECT is.  STEPS: the steps' names."
  (let ((taken (mapcar (lambda (file) (file-name-base (car file)))
                       (agent-workspace--flow-files (expand-file-name agent-workspace-flows-directory project)))))
    (mapcar (lambda (group)
              (let* ((first (cdr (assoc (plist-get (cadr group) :role) steps)))
                     (name first))
                (cl-loop for n from 2 while (member name taken) do (setq name (format "%s-%d" first n)))
                (push name taken)
                (cons name (cdr group))))
            (seq-group-by (lambda (move) (car (last (agent-workspace--draft-after links (plist-get move :role)))))
                          (agent-workspace--draft-in-order moves links)))))

;; ====== WHAT IT CAN'T SETTLE ======

(defun agent-workspace--draft-unsettled-move (move links left-out)
  "What MOVE's keys leave open, sentences.
LINKS as `agent-workspace--draft-links' gives them; LEFT-OUT, non-nil if
the draft has no step for it."
  (let* ((role (plist-get move :role))
         (spec (plist-get move :spec))
         (next (plist-get move :next))
         (back (plist-get move :back)))
    (delq nil
          (list
           (when (plist-get move :any)
             (format "%s has hands-to: any, so its file doesn't say where its issues go. %s Which roles does it hand to, and \
when? Or does it file issues of its own, each at another flow's first step?"
                     role (if left-out "The draft leaves it out." "In the draft, the issue closes at its step.")))
           (when (plist-get move :others)
             (format "%s names several roles in hands-to. The draft has the first the crew has, %s, as now, and not %s. Does \
some of its work go there?"
                     role next (string-join (plist-get move :others) ", ")))
           (when (and (plist-get spec :hands-to) (not next) (not (plist-get move :any)))
             (format "%s hands to %s, which the crew doesn't have. In the draft, the issue closes at its step, where now it \
waits for the user. Is there a step of the user's after it?"
                     role (string-join (plist-get spec :hands-to) ", ")))
           (when (and next (not (assoc role links)))
             (format "%s hands to %s, which comes before it. In the draft, that sends the issue back, and nothing ends the \
flow there. Which outcome does?"
                     role next))
           (when (and back (not (agent-workspace--draft-back-p move links)))
             (format "%s has returns-to: %s, which isn't before it, so the draft can't send work back there. Where does it go?"
                     role back))))))

(defun agent-workspace--draft-unsettled-flow (flow links steps)
  "What FLOW, (NAME . MOVES), leaves open: where its issues start.
LINKS and STEPS as `agent-workspace--draft-text' takes them."
  (let* ((led (seq-filter (lambda (move) (rassoc (plist-get move :role) links)) (cdr flow)))
         (names (lambda (moves) (mapconcat (lambda (move) (cdr (assoc (plist-get move :role) steps))) moves ", "))))
    (when led
      (list (format "In the draft %s, a new issue starts only at %s. Is one also filed straight for %s? Then its flow \
starts there, and what comes before is a flow of its own, whose outcome files that issue (flow NAME JOB)."
                    (car flow) (funcall names (seq-difference (cdr flow) led)) (funcall names led))))))

(defun agent-workspace--draft-listed (names)
  "NAMES, each a way to have a crew's flows, in words: \"build + investigate\"."
  (mapconcat (lambda (match) (string-join match " + ")) names ", or "))

(defun agent-workspace-flow-draft (&optional project)
  "The first flows of PROJECT's crew (default: the current project's).
Drafted from the hands-to and returns-to of its roles that take issues.  A
plist: :starters, the starter flows that are those already, by name, or
nil; else :drafts, ((NAME . TEXT)...), each a flow file's text; :roles, the
roles it read, plists as `agent-workspace-roles' gives them; :unsettled,
what those keys don't say, sentences.  Nothing is written.  A user error
without Agent workflow, or if the crew has no role that takes issues."
  (agent-workspace--flows-need)
  (let* ((project (or project (agent-workspace-project) (user-error "Not in a git repository")))
         (moves (or (agent-workspace--draft-moves project)
                    (user-error "No flow to draft: the crew has no agent whose role takes issues (labels:)")))
         (specs (mapcar (lambda (move) (plist-get move :spec)) moves))
         (own (seq-remove (lambda (spec) (eq (plist-get spec :origin) 'starter)) specs))
         (matches (agent-workspace--draft-matches moves))
         (links (agent-workspace--draft-links moves))
         ;; One handing to any role, with no step before it: where its
         ;; issues go isn't known, so it's no part of a flow yet.
         (left-out (seq-filter (lambda (move) (and (plist-get move :any) (not (rassoc (plist-get move :role) links)))) moves))
         (drawn (or (seq-difference moves left-out) moves))
         (steps (agent-workspace--draft-step-names drawn))
         (flows (agent-workspace--draft-flows project drawn links steps))
         (read-them (format "The roles' keys don't say where the user approves, picks or merges. Read the instructions of %s, \
and give each such place a step (role: user)."
                            (string-join (mapcar (lambda (spec) (plist-get spec :name)) specs) ", "))))
    (if (and matches (not own))
        (list :starters (car matches) :drafts nil :roles specs
              :unsettled (when (cdr matches)
                           (list (format "%s moves issues between the same roles, with other steps of the user's. Which one do \
they want?"
                                         (agent-workspace--draft-listed (cdr matches))))))
      (list :starters nil
            :drafts (mapcar (lambda (flow)
                              (cons (car flow) (agent-workspace--draft-text (car flow) (cdr flow) links steps)))
                            flows)
            :roles specs
            :unsettled
            (append (list read-them)
                    (when matches
                      (list (format "Between its roles, the crew moves issues as these starter flows do: %s. But %s isn't a \
starter's file: if its instructions add nothing, one of those may do."
                                    (agent-workspace--draft-listed matches)
                                    (string-join (mapcar (lambda (spec) (plist-get spec :name)) own) ", "))))
                    (seq-mapcat (lambda (move)
                                  (agent-workspace--draft-unsettled-move
                                   move links (and (memq move left-out) (not (memq move drawn)))))
                                moves)
                    (seq-mapcat (lambda (flow) (agent-workspace--draft-unsettled-flow flow links steps)) flows)
                    (list "Each draft's description is made up: say which issues the flow is for."))))))

(provide 'agent-workspace-flow-draft)

;;; agent-workspace-flow-draft.el ends here
