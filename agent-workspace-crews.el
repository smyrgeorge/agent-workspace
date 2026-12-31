;;; agent-workspace-crews.el --- Crews: the agents a crew should have  -*- lexical-binding: t; -*-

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

;; Crews: the agents a crew should have, made at once.
;;
;; A crew file is a Markdown file, NAME.md, read as a role file is (its front
;; matter: roles.el) and placed as roles are: the starters here, in crews/
;; (small, full, extended); a project's own in its .agent-workspace/crews/
;; (committed: `agent-workspace-crews-directory'), and yours for it in its
;; .agent-shell/agent-workspace/crews/ (out of git:
;; `agent-workspace-local-crews-directory'); a later one replaces one of the
;; same name (starter < project < local).
;;
;;   ---
;;   name: full                      its file's name, if given
;;   description: write, build, review and merge
;;   agents: scribe, builder 2, reviewer
;;                                   its roles, each with how many (none: 1);
;;                                   a YAML list too (  - builder 2)
;;   flows: build                    the flows it works by, if any
;;   ---
;;   Anything after it: notes for you, not read.
;;
;; Picked (in c's menu, new.el; bin/agent-workspace crew NAME, request.el),
;; it makes what the crew lacks of it.  Its roles a worker can take (those with
;; labels, but one that leads) make that many workers, which take the issues of
;; every such role (workers.el): scribe, builder 2, reviewer is a scribe and
;; three workers.  Each of its other roles makes agents of that role.  Less
;; those the crew has already, its workers, its agents of the role (asleep and
;; gone home ones too, and those crew.json keeps while the crew doesn't run:
;; saved.el).  Each is made as c makes one with its name left empty, one after
;; another (each in the crew before the next one's name is picked), a worker's
;; loop on as any new one's (coordinator-dispatch.el).  It only adds: an agent
;; beyond its count, of a role it doesn't list, or there already is left alone.
;; One whose worktree can't be made isn't made, said; one whose session doesn't
;; start is stuck, saying why; the others go on.  The room says what was made
;; ("crew full: + scribe ada, worker ken, worker rex").  Not saved in crew.json:
;; the crew is still just its agents.
;;
;; flows: names flows of the project or starters (flow-starters.el).  Picked
;; in c's menu, those the project lacks are offered, once its agents are made;
;; the command offers none.
;;
;; A problem names the file and line: an error leaves the crew out (c's menu
;; lists it under left out, refused), a warning doesn't. Errors, as a role
;; file's: no front matter or not closed, a line not a key, no description
;; (or an empty one), a name (its file's) not a lowercase letter then
;; lowercase letters, digits or -, a name: not its file's; and no agents, a
;; role that isn't one of the project's, a count that isn't a whole number
;; above 0, more agents of a role than its max: allows.  Warnings: an unknown
;; key (loop:, of older crew files: a new worker's loop is on already), a key
;; or a role given twice, a flow there isn't (without Agent workflow, there
;; are none: not checked).  M-x agent-workspace-check-roles lists them with the
;; roles'.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--front-matter-read "agent-workspace-roles")
(declare-function agent-workspace--roles-read "agent-workspace-roles")
(declare-function agent-workspace--problem-warn "agent-workspace-roles")
(declare-function agent-workspace--starters-p "agent-workspace-roles")
(declare-function agent-workspace--flow-names "agent-workspace-flow-starters")
(declare-function agent-workspace--flows-reader-p "agent-workspace-flows")
(defvar agent-workspace--roles-quiet)

;; Their own parts', loaded after.
(declare-function agent-workspace-pool-name "agent-workspace-new")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace--once-lasting-members "agent-workspace-once")
(declare-function agent-workspace--crew-workers "agent-workspace-saved")
(declare-function agent-workspace--worker-roles "agent-workspace-workers")

;; ====== VARIABLES ======

;; agent-workspace.el's.
(defvar agent-workspace-crews-directory)
(defvar agent-workspace-local-crews-directory)

(defvar agent-workspace-starter-crews-directory
  (expand-file-name "starters/crews/" agent-workspace--directory)
  "The starter crews, shipped with the package.")

(defconst agent-workspace--crew-keys '("name" "description" "agents" "flows")
  "A crew file's keys.")

(defvar agent-workspace--crew-specs-cache (make-hash-table :test #'equal)
  "A project's crew files, as last read: project to (STAMP (CREWS .
PROBLEMS) LEFT-OUT), STAMP its roles as read then (`eq': read again, its
crews are checked again), the flows they may name, and the crew files with
their modification times.")

;; ====== A CREW FILE ======

(defun agent-workspace-crew-spec-read (file roles &optional flows)
  "Read the crew FILE, against ROLES and FLOWS.

Read the crew FILE, against ROLES (its project's: an alist of a name and
its role): (CREW . PROBLEMS).  CREW is a plist, :name, :file, :description,
:agents ((ROLE . COUNT)..., in its file's order), :flows (the names of
those it works by); nil if FILE has errors.  FLOWS: the names of the flows
there are; nil, those FILE names aren't checked.  PROBLEMS, as
`agent-workspace-role-read' gives them."
  (let* ((name (file-name-sans-extension (file-name-nondirectory file)))
         (shown (abbreviate-file-name file))
         (case-fold-search nil)
         (crew (list :name name :file file))
         (problems nil)
         ;; Its agents, the last first: ((ROLE COUNT . LINE)...); how many
         ;; it listed (some maybe wrong).
         (agents nil)
         (listed 0))
    (cl-flet ((problem (level n format &rest args)
                (let ((what (apply #'format format args)))
                  (push (list level (format "%s:%d: %s" shown n what) file n what) problems))))
      (unless (string-match-p "\\`[a-z][a-z0-9-]*\\'" name)
        (problem 'error 1 "its name %s (its file's): a lowercase letter, then lowercase letters, digits or -"
                 name))
      (pcase-let
          ((`(,closed ,seen ,_)
            (agent-workspace--front-matter-read
             file
             :keys agent-workspace--crew-keys
             :list-keys '("agents" "flows")
             :problem #'problem
             :store
             (lambda (key value n)
               (pcase key
                 ("name"
                  (unless (equal value name)
                    (problem 'error n "its name is %s, its file's %s: they must agree" value name)))
                 ("description"
                  (if (string-empty-p value)
                      (problem 'error n "description: empty: say what it's for")
                    (setq crew (plist-put crew :description value))))
                 ("flows"
                  (setq crew (plist-put crew :flows (seq-uniq (mapcar #'car value))))
                  (when flows
                    (pcase-dolist (`(,flow . ,n) value)
                      (unless (member flow flows)
                        (problem 'warning n "flows %s: no such flow (%s): not offered"
                                 flow (string-join flows ", "))))))
                 ("agents"
                  (setq agents nil listed (length value))
                  ;; ROLE, ROLE N or ROLE: N.
                  (pcase-dolist (`(,item . ,n) value)
                    (string-match "\\`\\([^ \t:]*\\):?[ \t]*\\(.*\\)\\'" item)
                    (let ((role (match-string 1 item))
                          (count (match-string 2 item)))
                      (cond
                       ((not (assoc role roles))
                        (problem 'error n "agents %s: no such role (%s)"
                                 role (string-join (mapcar #'car roles) ", ")))
                       ((not (or (string-empty-p count) (string-match-p "\\`[1-9][0-9]*\\'" count)))
                        (problem 'error n "agents %s %s: %s isn't a count, a whole number above 0" role count count))
                       (t
                        (let ((count (if (string-empty-p count) 1 (string-to-number count)))
                              (max (plist-get (cdr (assoc role roles)) :max)))
                          (when (and max (> count max))
                            (problem 'error n "agents %s %d: more than the role allows (max: %d)" role count max))
                          (when-let* ((before (assoc role agents)))
                            (problem 'warning n "agents %s given twice (line %d too): the last is used"
                                     role (cddr before))
                            (setq agents (delq before agents)))
                          (push (cons role (cons count n)) agents))))))))))))
        (when closed
          (unless (assoc "description" seen)
            (problem 'error 1 "no description: say what it's for (description: ...)"))
          (when (= listed 0)
            (problem 'error (or (cdr (assoc "agents" seen)) 1)
                     "no agents: its roles, each with how many (agents: scribe, builder 2)")))))
    (setq crew (plist-put crew :agents (mapcar (lambda (agent) (cons (car agent) (cadr agent)))
                                               (reverse agents))))
    (setq problems (nreverse problems))
    (cons (unless (assq 'error problems) crew) problems)))

(defun agent-workspace-crew-size (crew)
  "How many agents CREW (a crew file's) has."
  (apply #'+ (mapcar #'cdr (plist-get crew :agents))))

(defun agent-workspace-crew-agents-text (agents)
  "AGENTS ((ROLE . COUNT)...) as a crew file says them: \"scribe, builder 2\".
ROLE nil: workers, \"worker 3\"."
  (mapconcat (pcase-lambda (`(,role . ,count))
               (concat (or role "worker") (if (= count 1) "" (format " %d" count))))
             agents ", "))

;; ====== A PROJECT'S CREWS ======

(defun agent-workspace--crew-places (project)
  "Where PROJECT's crew files come from, in order.

Where PROJECT's crew files come from, in order (a later one's replace an
earlier one's of the same name): ((ORIGIN . FOLDER)...), ORIGIN starter
\(unless it turns them off), project or local."
  (append (when (agent-workspace--starters-p project)
            (list (cons 'starter agent-workspace-starter-crews-directory)))
          (when project
            (list (cons 'project (expand-file-name agent-workspace-crews-directory project))
                  (cons 'local (expand-file-name agent-workspace-local-crews-directory project))))))

(defun agent-workspace--crew-files (project)
  "PROJECT's crew files, in order: the starters, its own, then your local ones:
\((ORIGIN . FILE)...)."
  (seq-mapcat (lambda (place)
                (when (file-directory-p (cdr place))
                  (mapcar (lambda (file) (cons (car place) file))
                          ;; Files it can read: a dangling link, a folder or
                          ;; one it can't read named *.md isn't one.
                          (seq-filter (lambda (file) (and (file-regular-p file) (file-readable-p file)))
                                      (directory-files (cdr place) t "\\`[^.].*\\.md\\'")))))
              (agent-workspace--crew-places project)))

(defun agent-workspace--crew-specs-read (project)
  "PROJECT's crews and their problems, read again if a file changed.

PROJECT's crews and their problems, read again if a file changed, or its
roles or the names of its flows did: (CREWS . PROBLEMS), CREWS an alist of
a name and its crew, the smallest first, whatever their origin (those of a
size as they're read: the starters, the project's, your local ones; c's
menu groups them by origin),
each crew's :origin where its file is (starter, project, local), its
:replaces the origin of the one of its name it replaced.  New
problems are shown as warnings."
  (let* ((files (agent-workspace--crew-files project))
         (roles (agent-workspace--roles-read project))
         (times (mapcar (lambda (file)
                          (cons (cdr file) (file-attribute-modification-time (file-attributes (cdr file)))))
                        files))
         (flows (and (agent-workspace--flows-reader-p) (agent-workspace--flow-names project)))
         (stamp (cons flows times))
         (key (or project ""))
         (cached (gethash key agent-workspace--crew-specs-cache)))
    (if (and cached (eq (car (car cached)) roles) (equal (cdr (car cached)) stamp))
        (cadr cached)
      (let (crews problems left-out)
        (dolist (file files)
          (pcase-let ((`(,crew . ,found) (agent-workspace-crew-spec-read (cdr file) (car roles) flows)))
            (setq problems (append problems found))
            (if crew
                (let* ((name (plist-get crew :name))
                       (replaced (alist-get name crews nil nil #'equal)))
                  (setq crew (plist-put crew :origin (car file)))
                  (when replaced
                    (setq crew (plist-put crew :replaces (plist-get replaced :origin))))
                  (setf (alist-get name crews nil nil #'equal) crew))
              (pcase-let ((`(,_ ,message ,_ ,n ,what) (assq 'error found)))
                (push (list (file-name-base (cdr file)) :file (cdr file) :origin (car file) :message message
                            :error (format "line %d: %s" n what))
                      left-out)))))
        ;; By size: sort is stable, those of a size kept as they're read.
        (setq crews (sort (nreverse crews)
                          (lambda (a b) (< (agent-workspace-crew-size (cdr a)) (agent-workspace-crew-size (cdr b))))))
        (unless agent-workspace--roles-quiet
          (dolist (problem problems)
            (unless (member problem (cdr (cadr cached)))
              (agent-workspace--problem-warn problem))))
        (let ((value (cons crews problems)))
          (puthash key (list (cons roles stamp) value (nreverse left-out)) agent-workspace--crew-specs-cache)
          value)))))

(defun agent-workspace-crew-specs (&optional project)
  "PROJECT's crews (default: the current project's):
an alist of a name and its crew (`agent-workspace-crew-spec-read'), the
starters, the project's own and your local ones, the smallest first."
  (car (agent-workspace--crew-specs-read (or project (agent-workspace-project)))))

(defun agent-workspace-crew-specs-left-out (&optional project)
  "PROJECT's crew files left out for their errors.

PROJECT's crew files left out for their errors (default: the current
project's), as `agent-workspace-roles-left-out' gives role files."
  (let ((project (or project (agent-workspace-project))))
    (agent-workspace--crew-specs-read project)
    (nth 2 (gethash (or project "") agent-workspace--crew-specs-cache))))

(defun agent-workspace-crew-spec-problems (&optional project)
  "What's wrong with PROJECT's crew files: (error|warning MESSAGE) each."
  (cdr (agent-workspace--crew-specs-read (or project (agent-workspace-project)))))

;; ====== MAKING WHAT THE CREW LACKS ======

(cl-defun agent-workspace-crew-missing
    (project crew &optional (members (agent-workspace--once-lasting-members project)))
  "What PROJECT's crew lacks of CREW (a crew file's):
\((ROLE . COUNT)...), in its file's order, each COUNT above 0: its count
less the crew's agents of that role, running or not (asleep, gone home,
kept in crew.json while the crew doesn't run): MEMBERS, as
`agent-workspace--once-lasting-members' gives them (default: read now).
Its roles a worker can take are one, ROLE nil, where the first of them is: as
many workers as they count, less the crew's."
  (let ((roles (mapcar #'cdr members))
        (pool (agent-workspace--worker-roles project))
        (workers nil))
    (seq-keep (pcase-lambda (`(,role . ,count))
                (let ((lacks (cond
                              ((not (member role pool))
                               (cons role (- count (seq-count (lambda (its) (equal its role)) roles))))
                              ((not workers)
                               (setq workers t)
                               (cons nil (- (cl-loop for (its . n) in (plist-get crew :agents)
                                                     when (member its pool) sum n)
                                            (agent-workspace--crew-workers project)))))))
                  (and lacks (> (cdr lacks) 0) lacks)))
              (plist-get crew :agents))))

(defun agent-workspace--crew-spec (project name)
  "PROJECT's crew NAME;
a user error if there's none, or its file was left out (saying why)."
  (or (alist-get name (agent-workspace-crew-specs project) nil nil #'equal)
      (when-let* ((out (assoc name (agent-workspace-crew-specs-left-out project))))
        (user-error "Left out: %s (M-x agent-workspace-check-roles lists every problem)"
                    (plist-get (cdr out) :message)))
      (user-error "No crew %s: %s" name
                  (let ((names (mapcar #'car (agent-workspace-crew-specs project))))
                    (if names (string-join names ", ") "none")))))

(defun agent-workspace-crew-make (project name &optional then)
  "Make what PROJECT's crew lacks of the crew NAME (see the top of this file).

Make what PROJECT's crew lacks of the crew NAME (see the top of this
file), each agent as c makes one with its name left empty (a worker's loop
on as any new one's: coordinator-dispatch.el); the room says what was made.
Return (MADE FAILED TEXT): the agents made (a stuck one too), in order, those
not made ((ROLE . WHY)...), ROLE \"worker\" for one of those, and what the
room was told (nil: nothing to add, nothing said).

THEN, a function: their worktrees are made in the background, Emacs not
waiting for them, all in the crew at once, in order, each started once its
own is there.  THEN is called with that list once the last is made; the
one returned holds those being made, and those refused at once."
  (let* ((project (agent-workspace--root project))
         (crew (agent-workspace--crew-spec project name))
         (left 1)
         (made nil)
         (failed nil)
         ;; Those you took out of the crew meanwhile: you know.
         (gone nil))
    (cl-flet* ((result ()
                 (let ((made (reverse made)) (failed (reverse failed)))
                   (list made (append failed (reverse gone)) (agent-workspace--crew-made-text name made failed))))
               (over ()
                 (when (zerop (setq left (1- left)))
                   (let ((result (result)))
                     (when (nth 2 result)
                       (agent-workspace-room-post project :kind 'note :text (nth 2 result)))
                     (when then
                       (funcall then result)))))
               (done (agent why)
                 (when why
                   (setq made (delq agent made))
                   (if (eq why 'left)
                       (push (cons (agent-workspace-role-text agent)
                                   (format "%s left the crew before it was made" (agent-workspace-agent-name agent)))
                             gone)
                     (push (cons (agent-workspace-role-text agent) why) failed)))
                 (over)))
      ;; All in the crew before any starts: each told the whole crew.
      (agent-workspace--together
       (lambda ()
         (pcase-dolist (`(,role . ,count) (agent-workspace-crew-missing project crew))
           (dotimes (_ count)
             (condition-case err
                 (progn (push (agent-workspace-create :project project :role role :worker (not role)
                                                      :name (agent-workspace-pool-name project (or role "worker"))
                                                      :then (and then #'done))
                              made)
                        (when then (setq left (1+ left))))
               (error (push (cons (or role "worker") (error-message-string err)) failed)))))))
      (let ((now (result)))
        (over)
        now))))

(defun agent-workspace--crew-made-text (name made failed)
  "What the room is told of the crew NAME's agents MADE and FAILED, or nil.
As `agent-workspace-crew-make' has them."
  (when (or made failed)
    (concat (format "crew %s: " name)
            (string-join
             (append (and made
                          (list (concat "+ " (mapconcat (lambda (agent)
                                                          (format "%s %s" (agent-workspace-role-text agent)
                                                                  (agent-workspace-agent-name agent)))
                                                        made ", "))))
                     (mapcar (lambda (failure) (format "%s not made: %s" (car failure) (cdr failure))) failed))
             "; "))))

(provide 'agent-workspace-crews)

;;; agent-workspace-crews.el ends here
