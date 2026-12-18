;;; agent-workspace-activity.el --- What each agent did, minute by minute  -*- lexical-binding: t; -*-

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

;; What each agent of a crew did, minute by minute: the minimap's data.
;;
;; From agent-shell's events, never polled: each tool call's kind (read,
;; edit, run, search...) and where (its locations: a file, a line, taken
;; relative to the agent's worktree, so every agent is on the same map of the
;; project); a hand raised (asked you).  Kept in memory, for the longest
;; strip of minutes a lane shows (`agent-workspace--activity-kept'), a
;; minute a bucket of what it did; and where it was last, and when: where
;; it is in its turn while it works (`agent-workspace-activity-where').  Its
;; waits on its background work after its turn (the waiting state), from its
;; state's changes: each minute of one counts as a command run, work in its
;; lane.  Never saved.
;;
;; Each agent's changed files: the files it writes (agent-shell's
;; file-write), and at its turn's end and whenever its branch changes its
;; branch's changes against the main checkout's branch and its uncommitted
;; files (git, in its worktree; a branch it leaves, its files dropped at
;; once).  A file changed on two branches means a merge conflict later:
;; `agent-workspace-conflicts' (agents on one branch, a reviewer on its
;; builder's, count as one).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace--stalls-tool-call "agent-workspace-stalls")
(declare-function agent-workspace--stalls-answered "agent-workspace-stalls")
(defvar agent-workspace-minimap-words-width)

(declare-function agent-shell-subscribe-to "agent-shell")

;; ====== VARIABLES ======

(defcustom agent-workspace-activity-minutes 15
  "How many minutes a lane of the minimap shows, a cell each.
A lane too narrow for its agent's words shows more, as many as fit
\(see `agent-workspace-minimap-words-width'); each agent's activity is
kept for the most it can show (`agent-workspace--activity-kept')."
  :type 'natnum
  :group 'agent-workspace)

(defvar agent-workspace--activity (make-hash-table :test #'eq :weakness 'key)
  "Each agent's activity:
a plist, :minutes ((MINUTE . KINDS)...), the latest first, MINUTE a
minute's number (`float-time' / 60), KINDS what it did then (read, edit,
run, asked); :location (FILE . LINE), where it was last, in this turn or
one before; :located, when (a `float-time'); :changed, the files it
changed (relative to its worktree); :waits ((START . END)...), its waits
on its background work, the latest first, END nil while it waits.")

(defconst agent-workspace--tool-kinds
  '(("read" . read) ("search" . read) ("fetch" . read) ("think" . read)
    ("edit" . edit) ("delete" . edit) ("move" . edit)
    ("execute" . run))
  "A tool call's kind (ACP's) as an activity.")

;; ====== RECORDING IT ======

(defun agent-workspace--minute (&optional time)
  "TIME's minute (default: now): its number."
  (floor (or time (float-time)) 60))

(defun agent-workspace-activity (agent)
  "AGENT's activity (see `agent-workspace--activity')."
  (gethash agent agent-workspace--activity))

(defun agent-workspace--activity-kept ()
  "How many minutes of each agent's activity are kept: 27 by default.
The longest strip a lane shows: a lane too narrow for its words shows
cells in their place, and drops them only when they'd get fewer than
`agent-workspace-minimap-words-width' columns, so its strip is at most
that many longer than `agent-workspace-activity-minutes'."
  (+ agent-workspace-activity-minutes agent-workspace-minimap-words-width))

(defun agent-workspace--did (agent kind &optional location)
  "AGENT did KIND now (read, edit, run, asked), at LOCATION (FILE . LINE).

AGENT did KIND now (read, edit, run, asked), at LOCATION (FILE . LINE),
FILE relative to its worktree; its old minutes forgotten."
  (let* ((activity (agent-workspace-activity agent))
         (minute (agent-workspace--minute))
         (minutes (seq-filter (lambda (entry) (> (car entry) (- minute (agent-workspace--activity-kept))))
                              (plist-get activity :minutes))))
    (if (eql (caar minutes) minute)
        (cl-pushnew kind (cdar minutes))
      (push (list minute kind) minutes))
    (setq activity (plist-put activity :minutes minutes))
    (when location
      (setq activity (plist-put (plist-put activity :location location) :located (float-time))))
    (puthash agent activity agent-workspace--activity)
    (agent-workspace--changed agent 'activity)))

(defun agent-workspace--activity-state-h (agent old new)
  "AGENT's state changed from OLD to NEW: its waits on its background work.
A wait starts as it waits (NEW `waiting') and ends as it no longer does;
those ended before its kept minutes forgotten.  In
`agent-workspace-state-change-functions'."
  (when (or (eq new 'waiting) (eq old 'waiting))
    (let* ((activity (agent-workspace-activity agent))
           (now (float-time))
           (since (* 60 (- (agent-workspace--minute now) (agent-workspace--activity-kept) -1)))
           (waits (seq-filter (lambda (wait) (or (null (cdr wait)) (>= (cdr wait) since)))
                              (plist-get activity :waits))))
      (when (and (eq old 'waiting) waits (null (cdar waits)))
        (setcdr (car waits) now))
      (when (eq new 'waiting)
        (push (cons now nil) waits))
      (puthash agent (plist-put activity :waits waits) agent-workspace--activity))))

(defun agent-workspace-activity-where (agent)
  "Where AGENT is in its turn:
\(FILE . LINE), its last tool call's with a file, if it came in this turn
\(since it started: `agent-workspace-agent-since', a prompt sent); nil
before its turn's first file, and at rest (done, at the desk: no turn).
Where it was last, whatever the turn: its activity's :location."
  (when-let* ((since (agent-workspace-agent-since agent))
              (activity (agent-workspace-activity agent))
              (located (plist-get activity :located))
              ((>= located since)))
    (plist-get activity :location)))

(defun agent-workspace--relative (agent path)
  "PATH relative to AGENT's worktree, if it's in it; else as it is.
In it by its name first, the file system not asked
\(`file-in-directory-p' is, its truenames and inodes: on a busy machine
it once said no, the path kept whole); else by its truename (a link's
name)."
  (let* ((worktree (agent-workspace-agent-worktree agent))
         (dir (and worktree (file-name-as-directory (expand-file-name worktree))))
         (path (and (stringp path) (expand-file-name path worktree))))
    (cond ((not path) nil)
          ((and dir (or (string-prefix-p dir path) (file-in-directory-p path dir)))
           (file-relative-name path dir))
          (t (abbreviate-file-name path)))))

(defun agent-workspace--tool-location (agent tool-call)
  "Where TOOL-CALL is: (FILE . LINE) from its first location, or nil.
FILE relative to AGENT's worktree."
  (when-let* ((locations (map-elt tool-call :locations))
              (first (if (vectorp locations) (and (> (length locations) 0) (aref locations 0)) (car locations)))
              (file (agent-workspace--relative agent (map-elt first 'path))))
    (cons file (map-elt first 'line))))

(defun agent-workspace--activity-event (agent event)
  "AGENT's session emitted EVENT: what it did, recorded.
Its tool calls and permissions answered told to its stalls too
\(stalls.el: its progress, its commands' times)."
  (let ((data (alist-get :data event)))
    (pcase (alist-get :event event)
      ('tool-call-update
       (let* ((tool-call (alist-get :tool-call data))
              (kind (cdr (assoc (map-elt tool-call :kind) agent-workspace--tool-kinds))))
         (agent-workspace--stalls-tool-call agent data)
         (when kind
           (agent-workspace--did agent kind (agent-workspace--tool-location agent tool-call)))))
      ('permission-response
       (agent-workspace--stalls-answered agent data))
      ((or 'permission-request 'elicitation-request)
       (agent-workspace--did agent 'asked))
      ('file-write
       (when-let* ((file (agent-workspace--relative agent (alist-get :path data))))
         (agent-workspace--add-changed agent (list file))
         (agent-workspace--did agent 'edit (cons file nil))))
      ('turn-complete
       (agent-workspace--branch-changes-later agent)))))

(defun agent-workspace--activity-watch (agent buffer)
  "AGENT's session BUFFER followed for what it does.
In `agent-workspace-session-functions'."
  (agent-shell-subscribe-to
   :shell-buffer buffer
   :on-event (lambda (event)
               (when (eq (agent-workspace-agent-buffer agent) buffer)
                 (agent-workspace--activity-event agent event)))))


;; ====== ITS CHANGED FILES ======

(defvar agent-workspace--changes-since (make-hash-table :test #'eq :weakness 'key)
  "An agent whose changed files git works out:
\(RUN . FILES), RUN its latest run's token (an earlier run's answer is
dropped: its worktree may have moved since), FILES those noted meanwhile
\(a file written), kept with git's answer.")

(defun agent-workspace--main-head (project)
  "The branch PROJECT's main checkout is on, read from its .git/HEAD.

The branch PROJECT's main checkout is on, read from its .git/HEAD (git not
run), or nil (a commit checked out, a .git file)."
  (condition-case nil
      (with-temp-buffer
        (insert-file-contents (expand-file-name ".git/HEAD" project))
        (and (looking-at "ref: refs/heads/\\(.+\\)") (match-string 1)))
    (error nil)))

(defun agent-workspace--branch-changes-later (agent)
  "The files AGENT's worktree changed worked out in the background.

The files AGENT's worktree changed worked out in the background (git,
Emacs not waiting: a big worktree takes a while), then noted as all of
them: its branch's against the main checkout's branch, and its uncommitted
ones (relative to its worktree).  Only the latest run's answer is noted."
  (when-let* ((dir (agent-workspace-agent-worktree agent))
              ((file-directory-p dir)))
    (let* ((project (agent-workspace-agent-project agent))
           (main (or (agent-workspace--main-head project)
                     (condition-case nil (agent-workspace-main-branch project) (error nil))))
           (default-directory dir)
           (token (list 'run))
           (left 0)
           (files nil))
      (puthash agent (list token) agent-workspace--changes-since)
      (cl-flet ((run (args parse)
                  (setq left (1+ left))
                  (let ((output (generate-new-buffer " *agent-workspace changes*")))
                    (make-process
                     :name "agent-workspace-changes" :buffer output :noquery t :connection-type 'pipe
                     ;; Its index never locked: the agent's own git (git
                     ;; add, at its turn's start) would fail on it.
                     :command (append '("git" "--no-optional-locks") args)
                     :stderr (get-buffer-create " *agent-workspace changes errors*")
                     :sentinel (lambda (process _event)
                                 (unless (process-live-p process)
                                   ;; Its names NUL-separated (-z): as they
                                   ;; are, unquoted, a rename's two apart.
                                   (let ((lines (with-current-buffer output (split-string (buffer-string) "\0" t))))
                                     (kill-buffer output)
                                     (when (eql 0 (process-exit-status process))
                                       (setq files (append files (funcall parse lines))))
                                     (when (= (setq left (1- left)) 0)
                                       (let ((since (gethash agent agent-workspace--changes-since)))
                                         ;; A later run's answer is the one.
                                         (when (eq (car since) token)
                                           (remhash agent agent-workspace--changes-since)
                                           (agent-workspace--add-changed
                                            agent (delete-dups (append files (cdr since))) t)))))))))))
        (when main
          (run (list "diff" "--name-only" "-z" (concat main "...HEAD")) #'identity))
        (run (list "status" "--porcelain" "-z") #'agent-workspace--status-files)))))

(defun agent-workspace--status-files (fields)
  "The files git status --porcelain -z's FIELDS name:
each entry XY NAME, a rename's (R) or copy's (C) followed by its old
name, a rename's both changed."
  (let ((files nil))
    (while fields
      (let ((entry (pop fields)))
        (when (> (length entry) 3)
          (push (substring entry 3) files)
          (when (memq (aref entry 0) '(?R ?C))
            (let ((old (pop fields)))
              (when (and old (eq (aref entry 0) ?R))
                (push old files)))))))
    (nreverse files)))

(defun agent-workspace--add-changed (agent files &optional replace)
  "FILES among AGENT's changed ones (REPLACE: they're all of them now)."
  ;; git working them out meanwhile: kept with its answer.
  (when-let* ((since (and (not replace) (gethash agent agent-workspace--changes-since))))
    (setcdr since (append files (cdr since))))
  (let* ((activity (agent-workspace-activity agent))
         (changed (if replace files (delete-dups (append files (plist-get activity :changed))))))
    (unless (equal changed (plist-get activity :changed))
      (puthash agent (plist-put activity :changed changed) agent-workspace--activity)
      (agent-workspace--changed agent 'activity))))

(defun agent-workspace--activity-branch-h (agent what)
  "AGENT's worktree on another branch (WHAT: `branch'):
the files of the one it left dropped at once, its changed files worked
out again.  In `agent-workspace-change-functions'."
  (when (eq what 'branch)
    ;; A run under way answers for the branch it left: dropped.
    (remhash agent agent-workspace--changes-since)
    (agent-workspace--add-changed agent nil t)
    (agent-workspace--branch-changes-later agent)))


(defun agent-workspace--apart-p (agents)
  "Non-nil if AGENTS are on two branches or more:
agents on one branch (a reviewer on its builder's) count as one, one on
no branch (a commit checked out) as a branch of its own."
  (let ((branches (mapcar #'agent-workspace-agent-branch agents)))
    (> (+ (length (delete-dups (remq nil branches))) (cl-count nil branches)) 1)))

(defun agent-workspace-conflicts (&optional project)
  "The files of PROJECT's crew changed on two branches or more.

The files of PROJECT's crew changed on two branches or more (committed
there or uncommitted in their worktrees): ((FILE AGENT...) ...), by file,
every agent that changed it.  Agents on one branch count as one: a branch
can't conflict with itself."
  (let ((by-file (make-hash-table :test #'equal)))
    (dolist (agent (agent-workspace-agents project))
      (dolist (file (plist-get (agent-workspace-activity agent) :changed))
        (push agent (gethash file by-file))))
    (sort (cl-loop for file being the hash-keys of by-file using (hash-values agents)
                   when (agent-workspace--apart-p agents) collect (cons file (reverse agents)))
          (lambda (a b) (string< (car a) (car b))))))

;; ====== ITS LANE ======

(defun agent-workspace-activity-lane (agent &optional now count)
  "AGENT's last COUNT minutes up to NOW.

AGENT's last COUNT minutes (default `agent-workspace-activity-minutes')
up to NOW (a `float-time'), the oldest first: what it did in each (a list
of kinds, nil for none).  A minute it waited on its background work in,
run too: (read run), (run).  Those past `agent-workspace--activity-kept'
forgotten: nil."
  (let* ((now (or now (float-time)))
         (minute (agent-workspace--minute now))
         (activity (agent-workspace-activity agent))
         (minutes (plist-get activity :minutes))
         (waits (plist-get activity :waits)))
    (cl-loop for m from (- minute (or count agent-workspace-activity-minutes) -1) to minute
             for kinds = (cdr (assq m minutes))
             collect (if (and (not (memq 'run kinds))
                              (seq-some (lambda (wait) (and (< (car wait) (* 60 (1+ m)))
                                                            (>= (or (cdr wait) now) (* 60 m))))
                                        waits))
                         (append kinds '(run))
                       kinds))))

(provide 'agent-workspace-activity)

;;; agent-workspace-activity.el ends here
