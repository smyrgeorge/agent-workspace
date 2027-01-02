;;; agent-workspace-issues.el --- The app's issues: the work, beside the agents  -*- lexical-binding: t; -*-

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

;; The app's issues, on its left: the work, beside the agents.
;;
;; The project's Beads issues (bd, in the background), each with its type
;; before its id (the Beads panel's icon), its id without the project's
;; issue prefix (pbk.196 for doom-pbk.196): first those that wait for you,
;; when there are any (at a step of yours that nobody holds, or labelled
;; human, bd's label for work that needs a person; not one another open issue
;; blocks), grouped by their state (their step, those nearest the end of their
;; flow first; to do, at none, last), each group's split by epic, the most
;; urgent first (its issues by priority, then the most recent; its epics, and
;; no epic among them, by their first issue), each with its P0 or P1 and for
;; how long (from its history, which flow-pane.el reads); in progress, ready
;; and blocked; deferred (when there are any), done today (who, when).
;; In progress, ready and blocked are drawn by the same code, and there with
;; no issues too, their heading alone: grouped by the role they're for (a role
;; whose labels they have), then automatic (at a step the coordinator does, a
;; merge or a command), then no role; each group's split by epic, their
;; nearest open ancestor of that type, under its heading; by priority.  A row
;; of any of them has, when its issue does, the avatar of the agent on it (the
;; coordinator's, of one it does now), P0 or P1, what blocks it, and who it's
;; assigned to, not in the crew.  A section folds to its heading and count (TAB on it,
;; RET or a click on its ▾ too; DEFERRED and DONE TODAY folded as the app opens,
;; `agent-workspace-issues-folded'), kept so while the app is open; j and k
;; stop on a folded one's heading.  A title on rows of its own when long,
;; `agent-workspace-issues-title-rows' (5) at most, cut with … past them,
;; without the lead it shares with its epic's ("Agent workspace: ").  Waiting
;; for you, in progress and ready, its labels after it (issues-labels.el).
;; Moving the cursor, by a key or a click, never selects an agent: the
;; highlight follows it, the stage stays.  RET on an issue (a click on its
;; id too: an id is the only link of its rows) reads it below the list, or
;; in the stage's place (issues-reader.el: o moves it); while it's shown, moving
;; onto another issue, or a click on it, shows that one.
;; Fetched again when the app opens, gr, after an agent's bd command (that
;; agent noted with what's fetched: the room says what it did, room.el), at
;; the end of each of its turns, and when the project's .beads changes, by
;; anyone (issues-watch.el, while the app is open); asked while a fetch
;; runs, once it's done.  One gr asked for says in the echo area that it
;; ended, with the sections' counts.  Drawn again only when what it shows
;; changed, and while a window shows it: otherwise once one does.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-app-look)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-on-hold-p "agent-workspace-holds")
(declare-function agent-workspace--borrow-ask "agent-workspace-worktree-borrow")
(declare-function agent-workspace--borrow-set "agent-workspace-worktree-borrow")
(defvar agent-workspace--borrows)
(declare-function agent-workspace--flow-missing "agent-workspace-flows")
(declare-function agent-workspace--flow-yours "agent-workspace-flows")
(declare-function agent-workspace--flow-yours-order "agent-workspace-flows")
(declare-function agent-workspace--flow-pane-for "agent-workspace-flow-pane")
(declare-function agent-workspace--flow-pane-read-yours "agent-workspace-flow-pane")
(declare-function agent-workspace--flow-pane-yours-since "agent-workspace-flow-pane")
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace--once-started "agent-workspace-session")
(declare-function agent-workspace--start-asked-p "agent-workspace-session")
(declare-function agent-workspace-send "agent-workspace-session")
(declare-function agent-workspace--reader-show "agent-workspace-issues-reader")
(declare-function agent-workspace--reader-follow-list "agent-workspace-issues-reader")
(declare-function agent-workspace--chain-deps "agent-workspace-flow-chain")
(declare-function agent-workspace-coordinator-give-back "agent-workspace-coordinator")
(declare-function agent-workspace-coordinator-claim-for "agent-workspace-coordinator")
(declare-function agent-workspace-coordinator-rename "agent-workspace-coordinator")
(declare-function agent-workspace--beads-changed "agent-workspace-issues-watch")
(declare-function agent-workspace--needs-fresh-p "agent-workspace-free")
(declare-function agent-workspace--issue-know "agent-workspace-flow-prompt")
(declare-function agent-workspace--labels-after "agent-workspace-issues-labels")
(declare-function agent-workspace--labels-shown "agent-workspace-issues-labels")
(declare-function agent-workspace--beads-p "agent-workspace-issues-watch")
(declare-function agent-workspace--dispatch-soon "agent-workspace-coordinator-dispatch")
(declare-function agent-workspace--give-fresh "agent-workspace-issues-give")
(declare-function agent-workspace--give-later "agent-workspace-issues-give")
(declare-function agent-workspace--give-once-up "agent-workspace-issues-give")
(declare-function agent-workspace--resting-p "agent-workspace-free")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace--given-id "agent-workspace-issues-give")
(declare-function agent-workspace--typed-p "agent-workspace-free")
(declare-function agent-workspace--pause-slept-p "agent-workspace-pause")
(declare-function agent-workspace--pause-rouse "agent-workspace-pause")
(declare-function agent-workspace--branch-say "agent-workspace-worktree")
(declare-function agent-workspace--issue-branch-then "agent-workspace-worktree")
(declare-function agent-workspace--issue-branch-undo "agent-workspace-worktree")
(declare-function agent-workspace--in-turn-p "agent-workspace-core")
(declare-function agent-workspace--steps-at "agent-workspace-coordinator-steps")
(declare-function agent-workspace--steps-mine-p "agent-workspace-coordinator-steps")
(declare-function agent-workspace-steps-going "agent-workspace-coordinator-steps")
(declare-function agent-workspace--worker-settle "agent-workspace-workers")
(declare-function agent-workspace--worker-take "agent-workspace-workers")
(defvar agent-workspace--branch-next)
(defvar agent-workspace-issues-width)
(defvar agent-workspace--roles-checked)

(declare-function agent-shell-subscribe-to "agent-shell")
(declare-function agent-ui-even-glyphs "agent-ui-core")

;; ====== VARIABLES ======

(defvar agent-workspace-issues-mode-map (make-sparse-keymap)
  "Keys in the issue list (set in agent-workspace-app-keys.el).")

(defvar agent-workspace-issues-fetched-functions nil
  "Called with a project and its issues as just fetched.

Called with a project and its issues as just fetched (a plist: :yours
:doing :ready :blocked :deferred :done, issue plists, for the list; :issues,
every one as bd has it, the open ones and those done today; :updated,
when each open one last changed, ((ID . TIME)...), TIME as bd writes it;
:links, what each open one depends on, but its parent, ((ID (OTHER
. TYPE)...)...), TYPE bd's (\"related\");
:actor, the agent whose bd command led to the fetch, its name; :started,
when the fetch began, a `float-time'; :error; :prefix, the project's
issue prefix and its \"-\").")

(defvar-local agent-workspace--issues-project nil "In the issue list: its project.")
(defvar-local agent-workspace--issues-data nil
  "In the issue list: its issues as last fetched, a plist:
:yours :doing :ready :blocked :deferred :done (issue plists), :error.")
(defvar-local agent-workspace--issues-pending nil
  "In the issue list: the fetch running, a plist:
:processes (its bd commands), :timer (its timeout), :asked (non-nil: gr
asked for it, its end said in the echo area).")

(defvar agent-workspace-issues-timeout 30
  "Seconds a fetch of the issues may take:
longer (bd hanging: a lock, a prompt), it's stopped, the list says so,
and the next refresh fetches again.")
(defvar-local agent-workspace--issues-again nil
  "In the issue list: a fetch asked for while one ran: done once it's over.")
(defvar-local agent-workspace--issues-actor nil
  "In the issue list:
the agent whose bd command asks for the next fetch, its name.")
(defvar-local agent-workspace--issues-stale nil
  "In the issue list: drawn again once a window shows it.
Non-nil when it was to be drawn while no window showed it.")
(defvar-local agent-workspace--issues-hl nil "In the issue list: its highlight.")
(defvar-local agent-workspace--issues-timer nil "In the issue list: a fetch to come.")
(defvar-local agent-workspace--issues-yours-drawn nil
  "In the issue list: how long those that wait for you have, as last drawn.
\((ID . WAITED)...), WAITED in words: \"2h\".")
(defvar-local agent-workspace--issues-yours-timer nil
  "In the issue list: its next look at how long those that wait for you have.")
(defvar-local agent-workspace--issues-prefix nil
  "In the issue list: its project's issue prefix, as bd has it.
Its issue prefix and its \"-\" (\"doom-\"), \"\" if it has none, nil
until bd has said (fetched with the issues, once, and again on gr).")

(defcustom agent-workspace-issues-short-ids t
  "Non-nil: the issue list shows ids without the project's issue prefix.

Non-nil: the issue list shows an id without the prefix all the project's
ids start with (bd's issue prefix and its \"-\"): pbk.196 for
doom-pbk.196, in every section, its epics' headings and what blocks an
issue; its full id on hover.  An id that doesn't start with it is shown
in full.  What the list does with an issue uses its full id.  nil: every
id in full."
  :type 'boolean
  :group 'agent-workspace)

(defcustom agent-workspace-issues-folded '(deferred done)
  "The issue list's sections folded as the app opens: their heading alone.

The issue list's sections folded as the app opens, each to its heading
and its count (\"▸ DONE TODAY (10)\"): `yours' (WAITING FOR YOU), `doing' (IN
PROGRESS), `ready', `blocked', `deferred', `done' (DONE TODAY).  TAB on a
section's heading folds it or opens it, and the list keeps it so while
the app is open, through each fetch.  nil: every section open."
  :type '(set (const :tag "Waiting for you" yours)
              (const :tag "In progress" doing) (const :tag "Ready" ready)
              (const :tag "Blocked" blocked) (const :tag "Deferred" deferred)
              (const :tag "Done today" done))
  :group 'agent-workspace)

(defun agent-workspace--issues-set-look (symbol value)
  "Set SYMBOL, an option of the issue list's look, to VALUE.
Every open app's list drawn again with it."
  (set-default symbol value)
  (agent-workspace--issues-redraw-all))

(defcustom agent-workspace-issues-title-rows 5
  "The rows an issue's title takes in the issue list at most.

The rows an issue's title takes in the issue list at most: a long one
wraps at its words onto the next, then is cut with … on its last.  1:
each title on its issue's row alone.  Set with `setopt' or Customize
while the app runs, its list is drawn again at once (with `setq', as it's
next drawn: gr)."
  :type 'natnum
  :initialize #'custom-initialize-default
  :set #'agent-workspace--issues-set-look
  :group 'agent-workspace)

(defvar-local agent-workspace--issues-folded nil
  "In the issue list: its sections folded, `done' and the like.
`agent-workspace-issues-folded' as the app opened, then as TAB left
them.")

(define-derived-mode agent-workspace-issues-mode special-mode "Issues"
  "A crew's issues: the work, beside its agents."
  ;; Drawn again and again: no undo kept of it.
  (buffer-disable-undo)
  (setq-local truncate-lines t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              header-line-format '(:eval (agent-workspace--issues-header)))
  (add-hook 'post-command-hook #'agent-workspace--issues-moved nil t))

(defvar agent-workspace-issues-link-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'agent-workspace-issue-click)
    (define-key map [mouse-2] #'agent-workspace-issue-click)
    (define-key map (kbd "RET") #'agent-workspace-issue-follow)
    (define-key map [return] #'agent-workspace-issue-follow)
    map)
  "Keys on a link in the issue list (an id, a section's ▾ or ▸):
a click follows it, RET too.  Elsewhere a click only moves the cursor.")

(defun agent-workspace--issues-link (text link help)
  "TEXT as a link of the issue list: a click on it follows LINK.
LINK: (issue . ID), that issue read below the list; (section . SECTION),
that section folded or opened.  HELP: what hovering it says, its
issue's full id and what a click does, for an id."
  (let ((text (copy-sequence text)))
    (add-text-properties 0 (length text)
                         (list 'agent-workspace-issues-link link
                               'mouse-face 'highlight
                               'keymap agent-workspace-issues-link-map
                               'help-echo help)
                         text)
    text))

(defun agent-workspace--issues-id-link (id prefix face)
  "Issue ID as the issue list shows it, in FACE, a link reading it.
Without PREFIX (`agent-workspace--short-id'): \"pbk.199\" for
\"doom-pbk.199\" (PREFIX \"doom-\"); its full id on hover, and what a
click does."
  (agent-workspace--issues-link (propertize (agent-workspace--short-id id prefix) 'face face)
                                (cons 'issue id)
                                (format "%s: mouse-1 reads it" id)))

(defun agent-workspace--issues-buffer (project)
  "PROJECT's issue list (made the first time)."
  (let ((name (format "*issues · %s*" (file-name-nondirectory (directory-file-name project)))))
    (or (seq-find (lambda (buffer) (equal (buffer-local-value 'agent-workspace--issues-project buffer)
                                          (agent-workspace--root project)))
                  (agent-workspace--app-buffers project))
        (with-current-buffer (generate-new-buffer name)
          (agent-workspace-issues-mode)
          (setq agent-workspace--issues-project (agent-workspace--root project)
                default-directory (agent-workspace--root project)
                agent-workspace--issues-folded (copy-sequence agent-workspace-issues-folded))
          (agent-workspace--app-buffer-add project (current-buffer))
          (current-buffer)))))

;; ====== FETCHING ======

(defun agent-workspace--bd-command (args)
  "The command running bd with ARGS: (\"bd\" \"list\" \"--json\").
bd show read-only, (\"bd\" \"show\" \"demo-1\" \"--readonly\"): else it writes
the .beads/last-touched that's watched (agent-workspace-issues-watch.el),
and the issue the reader shows was fetched again for its own fetch,
without end."
  (append '("bd") args (when (equal (car args) "show") '("--readonly"))))

(defun agent-workspace--bd (dir args callback)
  "Run bd with ARGS in DIR, in the background;
CALLBACK with its JSON (a list of alists), or the symbol `error' and its
output.  The process, marked with its project
\(`agent-workspace--issues-stop')."
  (let* ((output (generate-new-buffer " *agent-workspace bd*"))
         (default-directory dir)
         (process
          (make-process
           :name "agent-workspace-bd" :buffer output
           :command (agent-workspace--bd-command args) :connection-type 'pipe :noquery t
           :stderr (get-buffer-create " *agent-workspace bd errors*")
           :sentinel (lambda (process _event)
                       (unless (process-live-p process)
                         (let ((text (with-current-buffer output (buffer-string))))
                           (kill-buffer output)
                           (funcall callback
                                    (if (eql (process-exit-status process) 0)
                                        (condition-case nil
                                            (json-parse-string text :object-type 'alist :array-type 'list
                                                               :null-object nil :false-object nil)
                                          (error 'error))
                                      'error))))))))
    (process-put process 'agent-workspace-project (agent-workspace--root dir))
    process))

(defun agent-workspace--issues-stop (project)
  "PROJECT's issue list fetching nothing more:
its refresh to come cancelled, its bd commands running stopped (its app
closing)."
  (when-let* ((buffer (seq-find (lambda (buffer) (buffer-local-value 'agent-workspace--issues-project buffer))
                                (agent-workspace--app-buffers project))))
    (agent-workspace--issues-fetch-stop buffer)
    (with-current-buffer buffer
      (dolist (timer (list agent-workspace--issues-timer agent-workspace--issues-yours-timer))
        (when (timerp timer) (cancel-timer timer)))
      (setq agent-workspace--issues-timer nil
            agent-workspace--issues-yours-timer nil)))
  (dolist (process (process-list))
    (when (equal (process-get process 'agent-workspace-project) (agent-workspace--root project))
      (delete-process process))))

(defun agent-workspace--issues-refresh (project &optional asked)
  "PROJECT's issues fetched again (bd, in the background), then drawn.
ASKED: the user asked for it (gr), so its end is said in the echo area
\(`agent-workspace--issues-say-refreshed')."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project))))
    (if (not (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project))))
        (with-current-buffer buffer
          (setq agent-workspace--issues-data (list :error "This project doesn't track its issues with Beads."))
          (agent-workspace--issues-redraw project)
          (when asked (agent-workspace--issues-say-refreshed agent-workspace--issues-data)))
      (with-current-buffer buffer
        (if agent-workspace--issues-pending
            ;; What it fetches may be from before: fetched again after it.
            (setq agent-workspace--issues-again t)
          (let* ((answers (list :all nil :ready nil :done nil))
                 ;; Its prefix asked once: each bd run costs a few
                 ;; tenths of a second, and a crew's fetches are many.
                 (prefix (not agent-workspace--issues-prefix))
                 (left (if prefix 4 3))
                 (today (format-time-string "%Y-%m-%d"))
                 (actor agent-workspace--issues-actor)
                 (started (float-time))
                 (fetch (list :processes nil :timer nil :asked asked)))
            (setq agent-workspace--issues-pending fetch
                  agent-workspace--issues-actor nil)
            (cl-flet ((got (key)
                        (lambda (json)
                          (setq answers (plist-put answers key json))
                          (when (and (= (cl-decf left) 0)
                                     (buffer-live-p buffer)
                                     ;; Not one stopped (timed out, gr).
                                     (eq (buffer-local-value 'agent-workspace--issues-pending buffer) fetch))
                            (cancel-timer (plist-get fetch :timer))
                            ;; Role files checked once for all of it, not
                            ;; for each issue.
                            (let ((agent-workspace--roles-checked (or agent-workspace--roles-checked t)))
                              (with-current-buffer buffer
                                (when prefix
                                  (setq agent-workspace--issues-prefix
                                        (agent-workspace--issues-prefix-of (plist-get answers :prefix))))
                                (let ((drawn (agent-workspace--issues-drawn agent-workspace--issues-data)))
                                  (setq agent-workspace--issues-pending nil
                                        agent-workspace--issues-data
                                        (append (agent-workspace--issues-parse project answers)
                                                (list :actor actor :started started
                                                      :prefix agent-workspace--issues-prefix)))
                                  ;; Most of bd's writes change nothing it
                                  ;; shows (a note, a claim's lease): its
                                  ;; header alone made again, its ⟳ gone.
                                  (if (equal drawn (agent-workspace--issues-drawn agent-workspace--issues-data))
                                      (force-mode-line-update)
                                    (agent-workspace--issues-redraw project)))
                                (agent-workspace--run-hook agent-workspace--issues-fetched-handlers 'agent-workspace-issues-fetched-functions
                                                    project agent-workspace--issues-data)
                                (when asked (agent-workspace--issues-say-refreshed agent-workspace--issues-data))
                                (when agent-workspace--issues-again
                                  (setq agent-workspace--issues-again nil)
                                  (agent-workspace--issues-refresh project))))))))
              (plist-put fetch :timer (run-at-time agent-workspace-issues-timeout nil
                                                   #'agent-workspace--issues-timed-out project fetch))
              (plist-put fetch :processes
                         (append
                          (list (agent-workspace--bd project '("list" "--json" "--limit" "0") (got :all))
                                (agent-workspace--bd project '("ready" "--json" "--limit" "0") (got :ready))
                                (agent-workspace--bd project (list "list" "--json" "--status" "closed"
                                                                   "--closed-after" today "--limit" "0")
                                                     (got :done)))
                          (and prefix
                               (list (agent-workspace--bd project '("config" "get" "issue_prefix" "--json")
                                                          (got :prefix)))))))))))))

(defun agent-workspace--issues-say-refreshed (data)
  "Say in the echo area that the refresh gr asked for ended, as DATA has it.
\"Issues refreshed: 1 in progress, 2 ready, 3 blocked, 3 deferred\", before
them \"2 waiting for you\" if any do; with an :error, \"Issues not
refreshed: \" and it."
  (message "%s"
           (if-let* ((error (plist-get data :error)))
               (concat "Issues not refreshed: " error)
             (format "Issues refreshed: %s%d in progress, %d ready, %d blocked, %d deferred"
                     (if-let* ((yours (plist-get data :yours))) (format "%d waiting for you, " (length yours)) "")
                     (length (plist-get data :doing)) (length (plist-get data :ready))
                     (length (plist-get data :blocked)) (length (plist-get data :deferred))))))

(defun agent-workspace--issues-drawn (data)
  "What of DATA, the issues as fetched, the issue list draws:
its sections, its error, its issue prefix; not who led to the fetch,
nor when it began.  nil for DATA nil (none fetched yet)."
  (and data (mapcar (lambda (key) (plist-get data key)) '(:error :yours :doing :ready :blocked :deferred :done :prefix))))

(defun agent-workspace--issues-prefix-of (answer)
  "The issue prefix bd's ANSWER says, and its \"-\".
ANSWER: bd's JSON for `bd config get issue_prefix --json', or `error'.
\"doom-\" for ((key . \"issue_prefix\") (value . \"doom\")); \"\" with
none set; nil when bd failed (asked again with the next fetch)."
  (unless (eq answer 'error)
    (let ((value (and (consp answer) (alist-get 'value answer))))
      (if (and (stringp value) (not (string-empty-p (string-remove-suffix "-" value))))
          (concat (string-remove-suffix "-" value) "-")
        ""))))

(defun agent-workspace--short-id (id prefix)
  "ID as the issue list shows it: without PREFIX, the project's.
\"pbk.196\" for \"doom-pbk.196\" (PREFIX \"doom-\"), its full id on hover;
ID itself when it doesn't start with PREFIX, PREFIX is nil or \"\", or
`agent-workspace-issues-short-ids' is nil."
  (if (and agent-workspace-issues-short-ids
           prefix
           (not (string-empty-p prefix))
           (string-prefix-p prefix id)
           (> (length id) (length prefix)))
      (propertize (substring id (length prefix)) 'help-echo id)
    id))

(defun agent-workspace--issues-fetch-stop (buffer)
  "The fetch BUFFER's issue list runs, stopped:
its bd commands killed, its answers never used.  Non-nil if there was
one."
  (with-current-buffer buffer
    (when-let* ((fetch agent-workspace--issues-pending))
      (setq agent-workspace--issues-pending nil)
      (when (timerp (plist-get fetch :timer)) (cancel-timer (plist-get fetch :timer)))
      (dolist (process (plist-get fetch :processes))
        (when (process-live-p process) (delete-process process)))
      t)))

(defun agent-workspace--issues-timed-out (project fetch)
  "PROJECT's FETCH still running after `agent-workspace-issues-timeout':
stopped, the list says so; one asked for meanwhile, started."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project)))
              ((eq (buffer-local-value 'agent-workspace--issues-pending buffer) fetch)))
    (agent-workspace--issues-fetch-stop buffer)
    (with-current-buffer buffer
      (setq agent-workspace--issues-data
            (list :error (format "bd didn't answer in %ss: gr fetches again." agent-workspace-issues-timeout)))
      (agent-workspace--issues-redraw project)
      (when (plist-get fetch :asked) (agent-workspace--issues-say-refreshed agent-workspace--issues-data))
      (when agent-workspace--issues-again
        (setq agent-workspace--issues-again nil)
        (agent-workspace--issues-refresh project)))))

(defun agent-workspace--issues-refresh-soon (project &optional actor delay)
  "PROJECT's issues fetched again in a moment (a burst of bd commands: once).

PROJECT's issues fetched again in a moment, DELAY seconds (default 0.5)
after the last ask of a burst: once.  ACTOR: the agent whose bd command
asks for it, its name (the last one's goes with what's fetched)."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project))))
    (with-current-buffer buffer
      (when actor (setq agent-workspace--issues-actor actor))
      (when (timerp agent-workspace--issues-timer) (cancel-timer agent-workspace--issues-timer))
      (setq agent-workspace--issues-timer
            (run-at-time (or delay 0.5) nil #'agent-workspace--issues-refresh project)))))

(defun agent-workspace--issue (alist &optional status)
  "Bd's ALIST as an issue plist (STATUS: its section's)."
  (list :id (alist-get 'id alist)
        :title (or (alist-get 'title alist) "")
        :status (or status (intern (or (alist-get 'status alist) "open")))
        :assignee (alist-get 'assignee alist)
        :created-by (alist-get 'created_by alist)
        :created (alist-get 'created_at alist)
        :labels (alist-get 'labels alist)
        :priority (alist-get 'priority alist)
        :type (alist-get 'issue_type alist)
        :parent (alist-get 'parent alist)
        :closed (alist-get 'closed_at alist)
        :revision (alist-get 'revision alist)
        :blocks (seq-keep (lambda (dep) (and (equal (alist-get 'type dep) "blocks")
                                             (alist-get 'depends_on_id dep)))
                          (alist-get 'dependencies alist))))

(defun agent-workspace--issue-blockers (issue open)
  "The ids of the issues ISSUE waits for among OPEN, the open ones' ids."
  (seq-filter (lambda (id) (member id open)) (plist-get issue :blocks)))

(defun agent-workspace--issue-role (project labels)
  "The first of PROJECT's roles whose labels LABELS has, or nil."
  (car (seq-find (lambda (role) (seq-intersection (plist-get (cdr role) :labels) labels))
                 (agent-workspace-roles project))))

(defun agent-workspace--issue-epic (issue open)
  "ISSUE's epic:
its nearest ancestor of type epic (its parent, or its parent's
parent... for a subtask) among OPEN (the open issues, as fetched), as
\(:id ID :title TITLE); nil if it has none open."
  (let ((seen nil)
        (parent (plist-get issue :parent))
        (epic nil))
    (while (and parent (not epic) (not (member parent seen)))
      (push parent seen)
      (let ((up (seq-find (lambda (other) (equal (plist-get other :id) parent)) open)))
        (if (equal (plist-get up :type) "epic")
            (setq epic (list :id parent :title (plist-get up :title)))
          (setq parent (plist-get up :parent)))))
    epic))

(defun agent-workspace--issue-lead (issue epic issues)
  "The lead ISSUE's title shares with its epic's, or nil.
The title of EPIC (ISSUE's, `agent-workspace--issue-epic'), or with none
open, of ISSUE's parent among ISSUES (those fetched), up to its first
\": \" (30 characters at most), when ISSUE's title starts with it and
goes on after it: \"Agent workspace: \" for \"Agent workspace: its
issue list\", of the epic \"Agent workspace: enhancements\"."
  (when-let* ((parent (plist-get issue :parent))
              (of (or (plist-get epic :title)
                      (plist-get (seq-find (lambda (other) (equal (plist-get other :id) parent)) issues) :title)))
              ((string-match "\\`[^:\n]\\{1,30\\}: " of))
              (lead (match-string 0 of))
              ((string-prefix-p lead (plist-get issue :title)))
              ((not (string-blank-p (substring (plist-get issue :title) (length lead))))))
    lead))

(defun agent-workspace--issues-by-priority (issues)
  "ISSUES by priority, P0 first, those of one in their order, of none last."
  (seq-sort-by (lambda (issue) (or (plist-get issue :priority) 9)) #'< issues))

(defun agent-workspace--issues-parse (project answers)
  "ANSWERS (bd's: :all, :ready, :done) as PROJECT's list's sections.
Each issue knows its epic (:epic, see `agent-workspace--issue-epic') and
the lead its title shares with it (:lead, `agent-workspace--issue-lead'),
one in progress, ready, blocked or waiting for you the role its labels are
for (:role), one waiting for you its step (:step, `human' at none:
`agent-workspace--flow-yours'), one in progress, ready or blocked the open
issues that block it (:blocked-by) and whether it's at a step the coordinator
does (:automatic, `agent-workspace--steps-at'), whoever has it; an
open one in no flow of a project with some, why (:no-flow,
`agent-workspace--flow-missing').  Its role files checked once a second
at most for them all
\(`agent-workspace--roles-checked')."
  (if (seq-some (lambda (key) (eq (plist-get answers key) 'error)) '(:all :ready :done))
      (list :error "bd didn't answer: bd list, in the project, shows why.")
    (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
           (all (mapcar #'agent-workspace--issue (plist-get answers :all)))
           (done (mapcar (lambda (alist) (agent-workspace--issue alist 'closed)) (plist-get answers :done)))
           (fetched (append all done))
           (open-ids (mapcar (lambda (issue) (plist-get issue :id)) all))
           (ready-ids (mapcar (lambda (alist) (alist-get 'id alist)) (plist-get answers :ready)))
           (work (lambda (issue) (not (equal (plist-get issue :type) "epic"))))
           (epic-and-lead (lambda (issue)
                            (let ((epic (agent-workspace--issue-epic issue all)))
                              (plist-put (plist-put issue :epic epic)
                                         :lead (agent-workspace--issue-lead issue epic fetched)))))
           (no-flow (lambda (issue)
                      (if-let* ((why (agent-workspace--flow-missing project issue)))
                          (plist-put issue :no-flow why)
                        issue)))
           (listed (lambda (issue) (funcall epic-and-lead (funcall no-flow issue))))
           (for-role (lambda (issue)
                       (plist-put issue :role (agent-workspace--issue-role project (plist-get issue :labels)))))
           ;; What the list draws of each in progress, ready or blocked.
           (placed (lambda (issue)
                     (plist-put (plist-put issue :blocked-by (agent-workspace--issue-blockers issue open-ids))
                                :automatic (consp (agent-workspace--steps-at project issue)))))
           ;; Which section each one nobody has goes in: (ISSUE . SECTION).
           ;; For you or not, first: bd's status is blocked at every step of
           ;; yours, and bd ready lists what's labelled human. Pinned and
           ;; hooked left out: not work to take now.
           (sections
            (cl-loop for issue in all
                     when (memq (plist-get issue :status) '(open blocked))
                     collect (cons issue
                                   (cond ((agent-workspace--flow-yours project issue nil)
                                          (if (agent-workspace--issue-blockers issue open-ids) 'blocked 'yours))
                                         ((not (funcall work issue)) nil)
                                         ((eq (plist-get issue :status) 'blocked) 'blocked)
                                         ((member (plist-get issue :id) ready-ids) 'ready)
                                         ;; Blocked by another.
                                         (t 'blocked)))))
           (in-section (lambda (section)
                         (cl-loop for (issue . its) in sections
                                  when (eq its section)
                                  collect (plist-put (funcall for-role (funcall listed issue)) :status section)))))
      (list :issues (mapcar #'agent-workspace--issue (append (plist-get answers :all) (plist-get answers :done)))
            ;; When each open one last changed: its history read again
            ;; (pulse.el). Out of the issues' plists, which the list
            ;; compares to draw again (a note changes it).
            :updated (mapcar (lambda (alist) (cons (alist-get 'id alist)
                                                   (or (alist-get 'updated_at alist) (alist-get 'created_at alist))))
                             (plist-get answers :all))
            ;; What each open one depends on, but its parent: the issue its
            ;; work came from (flow-pane.el).
            :links (seq-keep (lambda (alist)
                               (when-let* ((deps (agent-workspace--chain-deps alist)))
                                 (cons (alist-get 'id alist) deps)))
                             (plist-get answers :all))
            :doing (mapcar (lambda (issue) (funcall placed (funcall for-role (funcall listed issue))))
                           (seq-filter (lambda (issue) (eq (plist-get issue :status) 'in_progress)) all))
            :yours (mapcar (lambda (issue)
                             (plist-put issue :step (agent-workspace--flow-yours project issue nil)))
                           (funcall in-section 'yours))
            :ready (agent-workspace--issues-by-priority (mapcar placed (funcall in-section 'ready)))
            :blocked (mapcar placed (funcall in-section 'blocked))
            ;; Its status alone says so: bd gives it to one deferred until a
            ;; date too.
            :deferred (agent-workspace--issues-by-priority
                               (mapcar listed
                                       (seq-filter (lambda (issue) (and (funcall work issue)
                                                                        (eq (plist-get issue :status) 'deferred)))
                                                   all)))
            :done (seq-sort-by (lambda (issue) (or (plist-get issue :closed) "")) #'string>
                               (mapcar epic-and-lead done))))))

;; ====== DRAWING ======

(defun agent-workspace--issue-agent (project issue)
  "The agent of PROJECT's crew on ISSUE:
its assignee, else the one given it (an agent's issue lags behind bd's:
one handed on and claimed by another is the other's)."
  (let ((agents (agent-workspace-agents project)))
    (or (seq-find (lambda (agent) (equal (agent-workspace-agent-name agent) (plist-get issue :assignee))) agents)
        (seq-find (lambda (agent) (equal (agent-workspace-agent-issue agent) (plist-get issue :id))) agents))))

(defun agent-workspace--issue-row-agent (project issue)
  "The agent of PROJECT's crew whose avatar ISSUE's row has, or nil.
The one on it, in progress or done; ready or blocked, only the one it's
assigned to (one that handed it on may still be noted as on it).  None on
one the coordinator does: that has the coordinator's."
  (when-let* (((memq (plist-get issue :status) '(in_progress ready blocked closed)))
              ((not (agent-workspace--steps-mine-p issue)))
              (agent (agent-workspace--issue-agent project issue))
              ((or (memq (plist-get issue :status) '(in_progress closed))
                   (equal (agent-workspace-agent-name agent) (plist-get issue :assignee)))))
    agent))

(defun agent-workspace--issues-mine-h (project data)
  "PROJECT's issues just fetched (DATA):
each agent's issue no longer its, forgotten: closed (or gone from bd),
handed on or given back (unassigned), or another's (assigned to it),
whether it loops or not; not by a fetch started before it got the issue
\(its claim maybe not in yet).  A worker started again with its crew: the
issue it holds, noted.  In `agent-workspace-issues-fetched-functions',
before the rest."
  (when-let* ((started (plist-get data :started))
              ((not (plist-get data :error))))
    (let ((issues (plist-get data :issues)))
      (dolist (agent (agent-workspace-agents project))
        (when-let* ((id (or (agent-workspace-agent-issue agent)
                            ;; Its crew started again: noted by none yet.
                            (plist-get (gethash agent agent-workspace--borrows) :issue)))
                    ((> started (gethash agent agent-workspace--issue-noted 0))))
          (let ((issue (seq-find (lambda (issue) (equal (plist-get issue :id) id)) issues)))
            (when (or (not issue)
                      (eq (plist-get issue :status) 'closed)
                      (not (equal (plist-get issue :assignee) (agent-workspace-agent-name agent))))
              (agent-workspace--note-issue agent nil)))))
      ;; Its crew started again: which issue a worker's role is for.
      (dolist (agent (agent-workspace-agents project))
        (when (and (agent-workspace-worker-p agent)
                   (> started (gethash agent agent-workspace--issue-noted 0)))
          (agent-workspace--worker-settle agent issues))))))

(defun agent-workspace--ago (time)
  "How long ago TIME (an ISO 8601 string) was: \"now\", \"5m\", \"2h\"."
  (let ((m (floor (- (float-time) (float-time (date-to-time time))) 60)))
    (cond ((< m 1) "now") ((< m 60) (format "%dm" m)) (t (format "%dh" (/ m 60))))))

(defun agent-workspace--issues-yours (project data)
  "DATA's issues that wait for you in PROJECT, by state: ((STATE ISSUE...)...).
STATE: the step of yours they're at (\"approve\"), in the order of
`agent-workspace--flow-yours-order', whatever the issues; \"to do\", those at
none, last.  In each, by priority, then the last that came to wait first,
those not known since when after them.  Each issue with :since, when it came
to its step, or got the label human (nil: not known yet), and :waited, how
long ago that is, in words: \"2h\"."
  (when-let* ((yours (plist-get data :yours)))
    (let* ((now (float-time))
           (groups (seq-group-by (lambda (issue) (plist-get issue :step))
                                 (mapcar (lambda (issue)
                                           (let ((issue (append (list :since (agent-workspace--flow-pane-yours-since
                                                                              project issue))
                                                                issue)))
                                             (append (list :waited (agent-workspace--flow-pane-for issue now t)) issue)))
                                         yours)))
           ;; A step no longer in the flows (their files changed since the
           ;; fetch), after the others.
           (steps (seq-uniq (append (agent-workspace--flow-yours-order project)
                                    (sort (seq-filter #'stringp (mapcar #'car groups)) #'string<)))))
      (cl-loop for step in (append steps '(human))
               for issues = (cdr (assoc step groups))
               when issues
               collect (cons (if (stringp step) step "to do")
                             (agent-workspace--issues-by-priority
                              (seq-sort-by (lambda (issue) (or (plist-get issue :since) 0)) #'> issues)))))))

(defun agent-workspace--issues-yours-times (project data)
  "How long DATA's issues that wait for you in PROJECT have, as they're drawn.
\((ID . WAITED)...), in the order of `agent-workspace--issues-yours'."
  (mapcar (lambda (issue) (cons (plist-get issue :id) (plist-get issue :waited)))
          (seq-mapcat #'cdr (agent-workspace--issues-yours project data))))

(defun agent-workspace--issues-yours-look (buffer)
  "BUFFER's issue list drawn again if how long one waits for you changed.
Its time passing, or its history read (flow-pane.el).  Looked at again in a
minute, while there are any."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (timerp agent-workspace--issues-yours-timer)
        (cancel-timer agent-workspace--issues-yours-timer))
      (setq agent-workspace--issues-yours-timer nil)
      (when-let* ((project agent-workspace--issues-project)
                  ((agent-workspace--app project))
                  ((plist-get agent-workspace--issues-data :yours)))
        (if (equal (agent-workspace--issues-yours-times project agent-workspace--issues-data)
                   agent-workspace--issues-yours-drawn)
            (agent-workspace--issues-yours-look-later)
          (agent-workspace--issues-redraw project))))))

(defun agent-workspace--issues-yours-look-later ()
  "In the issue list: how long those that wait for you have, looked at in 60s."
  (when (timerp agent-workspace--issues-yours-timer)
    (cancel-timer agent-workspace--issues-yours-timer))
  (setq agent-workspace--issues-yours-timer
        (and (plist-get agent-workspace--issues-data :yours)
             (run-at-time 60 nil #'agent-workspace--issues-yours-look (current-buffer)))))

(defun agent-workspace--wrap-title (text first rest &optional rows)
  "TEXT on ROWS rows at most (`agent-workspace-issues-title-rows'):
the words that fit in FIRST columns, then on each row after those that
fit in REST, the last cut with … if longer still.  No space to cut at
\(wide characters, CJK): cut where the row's columns end.  \"Fix the
parser's recovery\", 10 and 30: (\"Fix the\" \"parser's recovery\");
on 1 row, (\"Fix the p…\")."
  (let ((rows (max 1 (or rows agent-workspace-issues-title-rows)))
        (width first)
        (lines nil))
    (while (and (> rows 1) (> (string-width text) width))
      (let ((cut (let ((pos nil) (start 0))
                   (while (and (string-match " " text start)
                               (<= (string-width text 0 (match-beginning 0)) width))
                     (setq pos (match-beginning 0) start (1+ (match-beginning 0))))
                   (or pos (length (truncate-string-to-width text width))))))
        (push (substring text 0 cut) lines)
        (setq text (string-trim-left (substring text cut))
              width rest
              rows (1- rows))))
    (nreverse (cons (agent-workspace--fit text width) lines))))

(defun agent-workspace--issue-lines (project issue width &optional deeper prefix)
  "ISSUE's rows (one, more when its title is long or it has labels), WIDTH wide:
the avatar of PROJECT's agent on it (`agent-workspace--issue-row-agent'),
the coordinator's if it does its step now, else nothing, no blank kept; its
type (`agent-workspace-type-glyph'), its id (a link: a click reads it), its
title without the lead it shares with its epic's (:lead): \"  ▌A f p-1 Fix
the parser\", \"  f p-1 Fix the parser\".  On the right, in progress, ready or
blocked, what it has of: its priority, P0 or P1; the open issues that block
it, their ids links too; the name of one it's assigned to with no avatar on
the row, not in the crew: \"P1 p-2 zoe\"; those that the coordinator's
command runs for too, \"with p-3 p-4\".  Waiting for you, its P0 or P1,
then for how long (\"P0 2h\"); deferred, its priority; done, by whom and
when.  Before that, the flow's glyph, in the warning face, if it's in none
of its project's flows (:no-flow, why: said under the mouse).  Its title on
`agent-workspace-issues-title-rows' rows at most, each after the first under
its start; in progress, ready or blocked, to a blank before the list's edge,
the first too with nothing on its right.  Then its labels
\(`agent-workspace--labels-shown'), from the title's last word on, on more
rows when they need them.
DEEPER: that many columns further in (under its epic's heading), its
other rows too.  PREFIX: the project's issue prefix (\"doom-\"), left
out of its id and its blockers' (`agent-workspace--short-id')."
  (let* ((status (plist-get issue :status))
         ;; In one of the three lists drawn alike.
         (alike (memq status '(in_progress ready blocked)))
         (agent (agent-workspace--issue-row-agent project issue))
         (mine (agent-workspace--steps-mine-p issue))
         ;; Those its command runs for too.
         (with (and mine (plist-get (seq-find (lambda (step) (equal (plist-get step :id) (plist-get issue :id)))
                                              (agent-workspace-steps-going project))
                                    :with)))
         (avatar (cond (agent (concat (agent-workspace-agent-avatar agent) " "))
                       (mine (concat (agent-workspace--coordinator-avatar) " "))
                       (t "")))
         (type (agent-workspace-type-glyph (plist-get issue :type) (eq status 'closed)))
         (id (agent-workspace--issues-id-link (plist-get issue :id) prefix
                                              (if (eq status 'closed) 'shadow 'link)))
         (title-face (if (memq status '(closed deferred)) 'shadow 'default))
         (priority (pcase (plist-get issue :priority)
                     (0 (propertize "P0" 'face 'error))
                     (1 (propertize "P1" 'face 'warning))
                     (_ "")))
         (right (pcase status
                  ((guard alike)
                   (string-join
                    (seq-remove #'string-empty-p
                                `(,priority
                                  ,@(mapcar (lambda (id) (agent-workspace--issues-id-link id prefix 'shadow))
                                            (plist-get issue :blocked-by))
                                  ,(if with (agent-workspace--issue-with with prefix) "")
                                  ,(if (or agent mine) ""
                                     (propertize (or (plist-get issue :assignee) "") 'face 'shadow))))
                    " "))
                  ;; Under its state's heading already.
                  ('yours (concat priority (if (string-empty-p priority) "" " ")
                                  (propertize (plist-get issue :waited) 'face 'shadow)))
                  ('deferred priority)
                  (_ (propertize (concat (or (plist-get issue :assignee) "") " "
                                         (if (plist-get issue :closed) (agent-workspace--ago (plist-get issue :closed)) ""))
                                 'face 'shadow))))
         (no-flow (if-let* ((why (plist-get issue :no-flow)))
                      (propertize (agent-workspace-glyph 'flow 'warning) 'help-echo (concat "in no flow: " why))
                    ""))
         (tail (agent-ui-even-glyphs (concat no-flow right " ")))
         (end (if (agent-workspace--graphic-p) (list (string-pixel-width tail)) (+ 2 (string-width tail))))
         (lead (make-string (+ 2 (or deeper 0)) ?\s))
         (indent (+ (length lead) (string-width avatar) 1 1 (string-width id) 1))
         ;; In these three, to where a glyph on the right ends, a blank after
         ;; it: WIDTH is one short of the window's, a terminal's last column
         ;; kept for a $, which the GUI doesn't have.
         (edge (if (and alike (agent-workspace--graphic-p)) width (1- width)))
         (bare (and alike (string-empty-p (concat no-flow right))))
         (least (if bare 1 8))
         ;; A blank before what's on the right: a terminal's starts a column
         ;; sooner.
         (first-room (max least (if bare (- edge indent)
                                  (- width indent (string-width tail)
                                     (if (or (agent-workspace--graphic-p) (string-empty-p (concat no-flow right))) 1 2)))))
         (room (max least (- edge indent)))
         (rows (agent-workspace--labels-after
                (mapcar (lambda (row) (propertize row 'face title-face))
                        (agent-workspace--wrap-title
                         (substring (plist-get issue :title) (length (plist-get issue :lead))) first-room room))
                (agent-workspace--labels-shown project issue) first-room room))
         (first (concat lead avatar type " " id " " (car rows)
                        (unless bare
                          (concat (propertize " " 'display `(space :align-to (- right ,end)))
                                  tail)))))
    (cons first
          (mapcar (lambda (row) (concat (make-string indent ?\s) row)) (cdr rows)))))

(defun agent-workspace--issue-with (ids prefix)
  "IDS, the issues that one's command runs with, for its row: \"with 3 4 +2\".
Links, two of them at most; all of them under the mouse on the words.
PREFIX left out."
  (cl-flet ((words (text)
              (propertize text 'face 'shadow 'help-echo (concat "one command runs for it and for " (string-join ids ", ")))))
    (concat (words "with") " "
            (mapconcat (lambda (id) (agent-workspace--issues-id-link id prefix 'shadow)) (take 2 ids) " ")
            (if (nthcdr 2 ids) (concat " " (words (format "+%d" (- (length ids) 2)))) ""))))

(defun agent-workspace--by-epic (issues &optional none-in-order)
  "ISSUES (a group's, in their section's order) by their epic (:epic):
\((EPIC . ITS-ISSUES)...), the epics in the order of their first issue (a P1
brings its epic up), those of none (EPIC nil) last, or with NONE-IN-ORDER by
their first issue too; each epic's issues in their order."
  (let ((groups nil))
    (dolist (issue issues)
      (let* ((epic (plist-get issue :epic))
             (group (assoc (plist-get epic :id) groups)))
        (if group
            (push issue (cddr group))
          (push (cl-list* (plist-get epic :id) epic (list issue)) groups))))
    (let ((groups (mapcar (lambda (group) (cons (cadr group) (reverse (cddr group)))) (nreverse groups))))
      (if none-in-order groups
        (append (seq-filter #'car groups) (seq-remove #'car groups))))))

(defun agent-workspace--issues-lines (project data width &optional folded)
  "PROJECT's issue list's lines from DATA, WIDTH wide:
each carrying its issue (and its agent).  WAITING FOR YOU, if any do, is
grouped by state (`agent-workspace--issues-yours'), each group under its
heading, a badge in its step's colour and its count
\(`agent-workspace--step-badge'), split by epic as below, but the most
urgent first: those of no epic aren't always last.  IN PROGRESS, READY and
BLOCKED are drawn alike, with no issues their heading alone: grouped by the
role the issue's labels are for (:role), in the roles' order, whoever has it,
each group under its heading (carrying its role): \"⚙ builders  2\"; then
those at a step the coordinator does (:automatic), \"> automatic  1\",
carrying `automatic' for its role; those of no role last, \"no role  1\".
Each group's split by epic (`agent-workspace--by-epic'), under their
headings (each carrying its epic, and its role or its state), when it has
one; each epic's by priority.  Ids without DATA's :prefix, the project's
issue prefix (`agent-workspace--short-id'), each a link reading its issue.
Each section's heading carries its section (`yours', `doing',
`ready', `blocked', `deferred', `done'), ▾ before it, its count after it:
\"▾ READY (3)\", the ▾ at the line's start, so its name is in line with what's
under it.  Under it, two indentations: 2 columns, and 2 more under an epic's
heading.  One in FOLDED, its heading alone, ▸ before it, its count
kept: \"▸ DONE TODAY (10)\"; the ▾ or ▸ a link folding or opening it."
  (let ((lines nil)
        (prefix (plist-get data :prefix))
        (roles (mapcar #'car (agent-workspace-roles project)))
        (steps (and (plist-get data :yours) (agent-workspace--flow-yours-order project))))
    (cl-flet* ((head (section title count)
                 ;; Non-nil if SECTION is open: its lines to come.
                 (push (propertize
                        (concat (agent-workspace--issues-link
                                 (propertize (if (memq section folded) "▸" "▾") 'face 'shadow)
                                 (cons 'section section)
                                 (format "%s: mouse-1 %s it" title
                                         (if (memq section folded) "opens" "folds")))
                                " " (propertize title 'face '(shadow bold))
                                " " (propertize (format "(%s)" count) 'face 'shadow))
                        'agent-workspace-section section)
                       lines)
                 (not (memq section folded)))
               (add (issue &optional deeper)
                 (let ((agent (and (not (eq (plist-get issue :status) 'closed))
                                   (agent-workspace--issue-row-agent project issue))))
                   (dolist (line (agent-workspace--issue-lines project issue width deeper prefix))
                     (push (propertize line 'agent-workspace-issue issue 'agent-workspace-agent agent) lines))))
               ;; ISSUES by the role they're for: ((ROLE . ITS-ISSUES)...), none
               ;; empty, each's by priority; `automatic' after the roles, no
               ;; role's last. A role with no file any more (since they were
               ;; fetched), after the others.
               (by-role (issues)
                 (let ((groups (seq-group-by (lambda (issue)
                                               (if (plist-get issue :automatic) 'automatic (plist-get issue :role)))
                                             (agent-workspace--issues-by-priority issues))))
                   (seq-keep (lambda (role) (assoc role groups))
                             (append (seq-uniq (append roles (seq-filter #'stringp (mapcar #'car groups))))
                                     '(automatic nil)))))
               ;; STATE's heading, in WAITING FOR YOU: a step's colour by its
               ;; place in the flows, whichever have issues now.
               (state-head (state count)
                 (push (concat "  " (agent-workspace--step-badge
                                     state
                                     (if (equal state "to do") 'agent-workspace-step-to-do
                                       (nth (mod (or (seq-position steps state) (length steps))
                                                 (length agent-workspace--step-faces))
                                            agent-workspace--step-faces))
                                     count))
                       lines))
               ;; A role's group's heading: its icon, name and count.
               (role-head (role count)
                 (push (propertize
                        (concat "  "
                                (cond ((eq role 'automatic) (agent-workspace-glyph 'automatic 'shadow))
                                      (role
                                       (let ((spec (agent-workspace--project-role project role)))
                                         (agent-workspace-glyph (cons (and (plist-get spec :icon)
                                                                           (concat "nf-" (plist-get spec :icon)))
                                                                      (or (plist-get spec :glyph) "·"))
                                                                'shadow)))
                                      (t ""))
                                (propertize (format "%s  %d" (cond ((eq role 'automatic) "automatic")
                                                                 (role (concat role "s"))
                                                                 (t "no role"))
                                                    count) 'face 'shadow))
                        'agent-workspace-role role)
                       lines))
               ;; An epic's heading in a group, ROLE's or STATE's: its icon
               ;; (the epic type's), id and title (cut to fit), how many of
               ;; its issues the group has; nil, "no epic".
               (epic-head (epic count role state)
                 (push (propertize
                        (agent-workspace--at-right
                         (if epic
                             (concat "  " (agent-workspace-type-glyph "epic") " "
                                     (agent-workspace--issues-id-link (plist-get epic :id) prefix 'shadow)
                                     " "
                                     (propertize (or (plist-get epic :title) "") 'face 'bold))
                           (concat "  " (propertize "no epic" 'face 'shadow)))
                         (propertize (format "%d " count) 'face 'shadow)
                         width)
                        'agent-workspace-epic epic 'agent-workspace-role role 'agent-workspace-state state)
                       lines))
               ;; A group's ISSUES (ROLE's, or in WAITING FOR YOU STATE's)
               ;; under their epics, 2 columns further in; with no epic at
               ;; all, as they are.
               (add-by-epic (issues role &optional state)
                 (let ((groups (agent-workspace--by-epic issues state)))
                   (if (not (seq-some #'car groups))
                       (mapc #'add issues)
                     (pcase-dolist (`(,epic . ,its) groups)
                       (epic-head epic (length its) role state)
                       (dolist (issue its) (add issue 2))))))
               (note (text) (push (propertize (concat "  " text) 'face 'shadow) lines)))
      (if-let* ((error (plist-get data :error)))
          (note error)
        (when-let* ((yours (agent-workspace--issues-yours project data)))
          (when (head 'yours "WAITING FOR YOU" (length (plist-get data :yours)))
            (pcase-dolist (`(,state . ,issues) yours)
              (state-head state (length issues))
              (add-by-epic issues nil state)))
          (push "" lines))
        (pcase-dolist (`(,section ,title ,issues) `((doing "IN PROGRESS" ,(plist-get data :doing))
                                                    (ready "READY" ,(plist-get data :ready))
                                                    (blocked "BLOCKED" ,(plist-get data :blocked))))
          (when (head section title (length issues))
            (pcase-dolist (`(,role . ,its) (by-role issues))
              (role-head role (length its))
              (add-by-epic its role)))
          (push "" lines))
        (when-let* ((deferred (plist-get data :deferred)))
          (when (head 'deferred "DEFERRED" (length deferred))
            (mapc #'add deferred))
          (push "" lines))
        (let ((done (plist-get data :done)))
          (when (head 'done "DONE TODAY" (length done))
            (mapc #'add (seq-take done 8))
            (when (> (length done) 8)
              (note (format "… and %d more" (- (length done) 8))))))))
    (nreverse lines)))

(defun agent-workspace--issues-header ()
  "The issue list's header line: the project, the crew's tally."
  (when agent-workspace--issues-project
    (agent-workspace--percent-escaped
     (agent-workspace--at-right
      (concat " " (propertize "ISSUES" 'face 'bold) "  "
              (propertize (file-name-nondirectory (directory-file-name agent-workspace--issues-project))
                          'face 'shadow)
              (if agent-workspace--issues-pending (propertize "  ⟳" 'face 'shadow) ""))
      (concat (or (agent-workspace-tally (agent-workspace-agents agent-workspace--issues-project)) "") " ")
      (window-total-width)))))

(defun agent-workspace--issues-place (pos)
  "Where POS is in the issue list, to find again once it's drawn anew:
\(ID . OFFSET), OFFSET from the start of its issue's rows; nil, on none."
  (when-let* ((id (plist-get (get-text-property pos 'agent-workspace-issue) :id)))
    (let ((start pos))
      (while (and (> start (point-min))
                  (equal (plist-get (get-text-property (1- start) 'agent-workspace-issue) :id) id))
        (setq start (1- start)))
      (cons id (- pos start)))))

(defun agent-workspace--issues-place-find (place)
  "PLACE (`agent-workspace--issues-place') in the issue list as it's now:
its position, within its issue's rows; nil, its issue gone."
  (save-excursion
    (when (agent-workspace--issues-goto-id (car place))
      (let ((start (point))
            (end (or (next-single-property-change (point) 'agent-workspace-issue) (point-max))))
        ;; Its rows' text is one stretch (rows: the newlines between too).
        (while (and (< end (point-max))
                    (equal (plist-get (get-text-property end 'agent-workspace-issue) :id) (car place)))
          (setq end (or (next-single-property-change end 'agent-workspace-issue) (point-max))))
        (min (+ start (cdr place)) (max start (1- end)))))))

(defun agent-workspace--issues-redraw (project)
  "PROJECT's issue list drawn again, the cursor on the issue.

PROJECT's issue list drawn again, its sections folded as they were
\(`agent-workspace--issues-folded'), the cursor on the issue (or the
epic's or section's heading) it was on, where it was in it (its line and
column), the region kept (its mark found again, still active), or
dropped, its mark on no issue's rows (a heading) or its issue gone.  No
window showing it: drawn once one does (`agent-workspace--issues-shown-h'),
not for nobody now, as bd's writes and the crew's changes come."
  (when-let* ((app (agent-workspace--app project))
              (buffer (agent-workspace--issues-buffer project)))
    (with-current-buffer buffer
      (setq agent-workspace--issues-stale (not (get-buffer-window buffer t)))
      (if agent-workspace--issues-stale
          (add-hook 'window-buffer-change-functions #'agent-workspace--issues-shown-h nil t)
        (agent-workspace--in-drawing-frame
          (let* ((window (get-buffer-window buffer t))
                 (pos (if window (window-point window) (point)))
                 (place (agent-workspace--issues-place pos))
                 (mark (and (mark t) (agent-workspace--issues-place (mark t))))
                 ;; Drawn from a timer: the region not deactivated after.
                 (deactivate-mark nil)
                 (issue (plist-get (get-text-property pos 'agent-workspace-issue) :id))
                 (epic (and (not issue) (agent-workspace--issues-epic-at pos)))
                 (section (get-text-property pos 'agent-workspace-section))
                 (start (and window (line-number-at-pos (window-start window))))
                 (width (if window (max 20 (1- (window-body-width window))) (1- agent-workspace-issues-width)))
                 (inhibit-read-only t))
            (setq agent-workspace--issues-yours-drawn
                  (agent-workspace--issues-yours-times project agent-workspace--issues-data))
            (agent-workspace--issues-yours-look-later)
            (erase-buffer)
            (if (not agent-workspace--issues-data)
                (insert (propertize "\n   Fetching the issues…\n" 'face 'shadow))
              (dolist (line (agent-workspace--issues-lines project agent-workspace--issues-data width
                                                           agent-workspace--issues-folded))
                (insert (agent-ui-even-glyphs line)
                        (propertize "\n" 'agent-workspace-issue (get-text-property 0 'agent-workspace-issue line)
                                    'agent-workspace-agent (get-text-property 0 'agent-workspace-agent line)
                                    'agent-workspace-epic (get-text-property 0 'agent-workspace-epic line)
                                    'agent-workspace-role (get-text-property 0 'agent-workspace-role line)
                                    'agent-workspace-state (get-text-property 0 'agent-workspace-state line)
                                    'agent-workspace-section (get-text-property 0 'agent-workspace-section line)))))
            (goto-char (point-min))
            (unless (or (and issue (agent-workspace--issues-goto-id issue))
                        (and epic (agent-workspace--issues-goto-epic epic))
                        (and section (agent-workspace--issues-goto-section section)))
              (unless (and (agent-workspace--app-selected app)
                           (agent-workspace--issues-goto-agent (agent-workspace--app-selected app)))
                (goto-char (point-min))
                ;; On the first issue, or the first section's heading folded.
                (unless (agent-workspace--issues-stop-start-p)
                  (agent-workspace-issue-next 1))))
            ;; Where it was in its issue's rows; the mark too.
            (when-let* ((at (and place (agent-workspace--issues-place-find place))))
              (goto-char at))
            (if-let* ((at (and mark (agent-workspace--issues-place-find mark))))
                (set-marker (mark-marker) at)
              ;; Left at the top by `erase-buffer': no region from there, nor
              ;; its text in the primary selection.  A command named: Evil
              ;; leaves its visual state only for one, and a timer has none.
              (let ((select-active-regions nil)
                    (this-command (or this-command 'agent-workspace--issues-redraw)))
                (deactivate-mark)))
            (when window
              (set-window-start window (save-excursion (goto-char (point-min)) (forward-line (1- (or start 1))) (point)) t)
              (set-window-point window (point)))
            (agent-workspace--issues-highlight)))))))

(defun agent-workspace--issues-redraw-all ()
  "Every open app's issue list drawn again (an option of its look set)."
  (dolist (project (hash-table-keys agent-workspace--apps))
    (agent-workspace--issues-redraw project)))

(defun agent-workspace--issues-shown-h (window)
  "The issue list now shown in WINDOW: drawn, if it's stale.
The histories of those that came to wait for you meanwhile read.
Buffer-local in `window-buffer-change-functions', added as it went stale
\(`agent-workspace--issues-redraw')."
  (when (and agent-workspace--issues-stale
             agent-workspace--issues-project
             ;; Run too for the buffer a window showed before.
             (eq (window-buffer window) (current-buffer)))
    (agent-workspace--issues-redraw agent-workspace--issues-project)
    (when (plist-get agent-workspace--issues-data :yours)
      (agent-workspace--flow-pane-read-yours agent-workspace--issues-project))))

(defun agent-workspace--issues-goto-id (id)
  "The cursor on issue ID; non-nil if it's there."
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-issue id
                                                   (lambda (id issue) (equal id (plist-get issue :id))))))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace--issues-epic-at (pos)
  "The epic's heading at POS in the issue list, (ID GROUP SECTION), or nil.
GROUP: its role's, or in WAITING FOR YOU its state's, as an epic can have a
heading in several: (\"p-1\" \"builder\" blocked), (\"p-1\" \"to do\" yours)."
  (when-let* ((epic (get-text-property pos 'agent-workspace-epic)))
    (list (plist-get epic :id)
          (or (get-text-property pos 'agent-workspace-state) (get-text-property pos 'agent-workspace-role))
          (agent-workspace--issues-section-at pos))))

(defun agent-workspace--issues-goto-epic (epic)
  "The cursor on EPIC's heading; non-nil if it's there.
EPIC: as `agent-workspace--issues-epic-at' has it."
  (goto-char (point-min))
  (let ((found nil))
    (while (and (not found) (not (eobp)))
      (if (equal (agent-workspace--issues-epic-at (point)) epic)
          (setq found t)
        (forward-line 1)))
    found))

(defun agent-workspace--issues-section-at (pos)
  "The section POS is in, in the issue list: `blocked' and the like, or nil.
That of the nearest section's heading, on its line or above."
  (save-excursion
    (goto-char pos)
    (forward-line 0)
    (while (and (not (get-text-property (point) 'agent-workspace-section))
                (= (forward-line -1) 0)))
    (get-text-property (point) 'agent-workspace-section)))

(defun agent-workspace--issues-goto-section (section)
  "The cursor on SECTION's heading; non-nil if it's there.
SECTION: `yours', `doing', `ready', `blocked', `deferred' or `done'."
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-section section #'eq)))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace--issues-goto-agent (agent)
  "The issue list's cursor on AGENT's issue, if it has one.
The one in progress, else one ready or blocked that's assigned to it."
  (when-let* ((app (agent-workspace--app (agent-workspace-agent-project agent)))
              (buffer (agent-workspace--issues-buffer (agent-workspace-agent-project agent))))
    (with-current-buffer buffer
      (let ((pos (point)))
        (goto-char (point-min))
        (if-let* ((match (text-property-search-forward 'agent-workspace-agent agent #'eq)))
            (progn (goto-char (prop-match-beginning match))
                   (when-let* ((window (get-buffer-window buffer t)))
                     (set-window-point window (point)))
                   (agent-workspace--issues-highlight)
                   t)
          (goto-char pos)
          nil)))))

(defun agent-workspace--issues-highlight ()
  "The issue at point highlighted: its rows; a section's heading, its row."
  (let* ((window (get-buffer-window (current-buffer) t))
         (pos (if window (window-point window) (point))))
    (unless (overlayp agent-workspace--issues-hl)
      (setq agent-workspace--issues-hl (make-overlay 1 1))
      (overlay-put agent-workspace--issues-hl 'face 'hl-line))
    (cond ((get-text-property pos 'agent-workspace-issue)
           (move-overlay agent-workspace--issues-hl
                         (or (previous-single-property-change (1+ pos) 'agent-workspace-issue) (point-min))
                         (or (next-single-property-change pos 'agent-workspace-issue) (point-max))))
          ((get-text-property pos 'agent-workspace-section)
           (save-excursion
             (goto-char pos)
             (move-overlay agent-workspace--issues-hl (line-beginning-position) (line-beginning-position 2))))
          (t (move-overlay agent-workspace--issues-hl 1 1)))))

(defun agent-workspace--issues-agent-at ()
  "In the issue list, the agent on the issue at point, or nil."
  (and (derived-mode-p 'agent-workspace-issues-mode)
       (get-text-property (point) 'agent-workspace-agent)))

(defun agent-workspace--issues-moved ()
  "After a command in the issue list:
the highlight on the issue at point; the issue reader, shown, on it too
\(`agent-workspace--reader-follow-list').  Its agent isn't selected."
  (when-let* ((issue (or (get-text-property (point) 'agent-workspace-issue)
                         (get-text-property (point) 'agent-workspace-epic)))
              ((fboundp 'agent-workspace--reader-follow-list)))
    (agent-workspace--reader-follow-list agent-workspace--issues-project (plist-get issue :id)))
  (agent-workspace--issues-highlight))

;; ====== ITS COMMANDS ======

(defun agent-workspace--issues-stop-at (pos)
  "What j and k stop on at POS in the issue list, or nil:
its issue (a plist), or its folded section's heading (`done')."
  (or (get-text-property pos 'agent-workspace-issue)
      (car (memq (get-text-property pos 'agent-workspace-section) agent-workspace--issues-folded))))

(defun agent-workspace--issues-stop-start-p ()
  "Non-nil if the line here is the first of what j and k stop on.
An issue's first row (its others aren't), a folded section's heading."
  (when-let* ((stop (agent-workspace--issues-stop-at (line-beginning-position))))
    (or (= (line-beginning-position) (point-min))
        (not (eq stop (agent-workspace--issues-stop-at (1- (line-beginning-position))))))))

(defun agent-workspace-issue-next (&optional n)
  "The next issue in the list (N: that many; back if negative).
A folded section's heading counts as one: j stops on it, TAB opens it."
  (interactive "p")
  (let ((n (or n 1)))
    (dotimes (_ (abs n))
      (let ((start (point))
            (here (agent-workspace--issues-stop-at (point)))
            (found nil))
        ;; Line by line: an issue's rows and a heading start a line each.
        (while (and (not found) (= (forward-line (if (> n 0) 1 -1)) 0) (not (eobp)))
          (setq found (and (agent-workspace--issues-stop-start-p)
                           (not (eq (agent-workspace--issues-stop-at (point)) here)))))
        (unless found (goto-char start))))))

(defun agent-workspace-issue-previous (&optional n)
  "The previous issue in the list (N: that many back)."
  (interactive "p")
  (agent-workspace-issue-next (- (or n 1))))

(defun agent-workspace-issue-open ()
  "RET on an issue: it read below the list, the cursor in it.

RET on an issue (one in progress too): it read below the list, or in
the stage's place (`agent-workspace--reader-show': where
`agent-workspace-issue-view-place' says, then where o there moved it),
the cursor in it; q there closes it.  On an epic's heading, the epic; on
a section's heading, it folded or opened (`agent-workspace-issue-fold')."
  (interactive)
  (let ((issue (or (get-text-property (point) 'agent-workspace-issue)
                   (get-text-property (point) 'agent-workspace-epic))))
    (cond (issue (agent-workspace--reader-show agent-workspace--issues-project (plist-get issue :id) t))
          ((get-text-property (point) 'agent-workspace-section) (agent-workspace-issue-fold)))))

(defun agent-workspace-issue-follow ()
  "RET on a link in the issue list: it followed.
An id (an issue's, an epic's, one blocking an issue): that issue read
below the list, as RET on its row reads it; a section's ▾ or ▸: it
folded or opened."
  (interactive)
  (agent-workspace--issues-follow (get-text-property (point) 'agent-workspace-issues-link)))

(defun agent-workspace--issues-follow (link)
  "LINK of the issue list followed (`agent-workspace--issues-link').
nil, not on one: what RET does (`agent-workspace-issue-open')."
  (pcase link
    (`(issue . ,id) (agent-workspace--reader-show agent-workspace--issues-project id t))
    (`(section . ,_) (agent-workspace-issue-fold))
    (_ (agent-workspace-issue-open))))

(defun agent-workspace-issue-click (event)
  "A click on a link in the issue list (EVENT): the cursor there, it followed.
On an id, its issue read below the list, as RET reads it.  On a
section's ▾ or ▸, it folded or opened.  The region the press left (Evil's
`evil-mouse-drag-region') dropped first.  Elsewhere in the list (bound
over all of it: a map's bindings copied before ids were its only links)
only the cursor there, as Emacs's own `mouse-set-point'."
  (interactive "e")
  (mouse-set-point event)
  (with-current-buffer (window-buffer (posn-window (event-end event)))
    (when-let* ((link (get-text-property (point) 'agent-workspace-issues-link)))
      (deactivate-mark)
      ;; Here: the list's `post-command-hook' may not run (below).
      (agent-workspace--issues-moved)
      (agent-workspace--issues-follow link)))
  ;; The issue read, the cursor in it: its buffer current as the command
  ;; ends, as after RET, so the list's `post-command-hook' doesn't take
  ;; the reader back to the row's issue (a blocker's id clicked).
  (set-buffer (window-buffer (selected-window))))

(defun agent-workspace-issue-fold ()
  "TAB on a section's heading: the section folded to it, or opened.

TAB on a section's heading (WAITING FOR YOU, READY, BLOCKED, DONE TODAY):
the section folded to its heading and its count, ▸ before it, or opened
again, ▾.  In a section (on an issue): that section folded, the cursor
on its heading.  Kept so while the app is open, through each fetch;
`agent-workspace-issues-folded' says which are folded as it opens."
  (interactive)
  (let ((section (agent-workspace--issues-section-at (point))))
    (unless section (user-error "Not in a section of the issue list: TAB on its heading folds it"))
    (setq agent-workspace--issues-folded
          (if (memq section agent-workspace--issues-folded)
              (remq section agent-workspace--issues-folded)
            (cons section agent-workspace--issues-folded)))
    (agent-workspace--issues-redraw agent-workspace--issues-project)
    (when-let* (((agent-workspace--issues-goto-section section))
                (window (get-buffer-window (current-buffer) t)))
      (set-window-point window (point)))
    (agent-workspace--issues-highlight)))

;; ====== GIVING ONE ======

(defvar agent-workspace-claim-timeout 10
  "Seconds bd may take to claim an issue you give an agent:
longer, it's stopped, then asked whether it claimed it: given on if it
did, nothing given if it didn't (`agent-workspace--bd-claim').")

(defvar agent-workspace-bd-tries 3
  "Times bd is run for a claim when it fails for a moment (below).")

(defun agent-workspace--bd-for-a-moment-p (result)
  "Non-nil if bd's RESULT, (STATUS . OUTPUT), is a failure for a moment:
its database locked by another bd (the coordinator, the crew's agents), or
failing with nothing said (seen on a busy machine).  Not exit status 13:
an --if- condition not met, its answer."
  (pcase result
    (`(,(and (pred integerp) status (guard (not (memq status '(0 13))))) . ,output)
     (or (string-empty-p (string-trim output)) (string-match-p "locked" output)))))

(defun agent-workspace--bd-now (project actor args)
  "Run bd with ARGS in PROJECT as ACTOR (BEADS_ACTOR), waiting for it.

Run bd with ARGS in PROJECT as ACTOR (BEADS_ACTOR; nil: as you, whoever
bd takes you for), waiting for it, at most
`agent-workspace-claim-timeout' seconds: (STATUS . OUTPUT), STATUS its
exit status, or `timeout' (stopped); OUTPUT what it printed, only its
standard output when it succeeded (its JSON, no warning of its mixed in),
its errors first when it failed.  nil without bd or Beads there.
Run again, a moment after, when it fails for a moment
\(`agent-workspace--bd-for-a-moment-p'), `agent-workspace-bd-tries' times
at most, within those seconds: ARGS are ones that can be (a claim, an
assignee, a list).  Without bd's backup after a write (BD_BACKUP_ENABLED
false): the next bd that writes makes it."
  (when (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project)))
    (let ((end (+ (float-time) agent-workspace-claim-timeout))
          (tries agent-workspace-bd-tries)
          result)
      (while (progn
               (setq result
                     (with-temp-buffer
                       (let* ((default-directory project)
                              (process-environment (agent-workspace--bd-environment actor))
                              (errors (generate-new-buffer " *agent-workspace-bd-errors*" t))
                              (stderr (make-pipe-process :name "agent-workspace-bd-now errors" :buffer errors
                                                         :noquery t :sentinel #'ignore))
                              ;; Its sentinel not waited for: Emacs runs one
                              ;; only while no output waits to be read, any
                              ;; process's, and waiting for one that has
                              ;; exited reads its own and returns (another's
                              ;; kept it from running till the deadline).
                              (process (make-process :name "agent-workspace-bd-now" :buffer (current-buffer)
                                                     :command (agent-workspace--bd-command args)
                                                     :connection-type 'pipe :noquery t :stderr stderr
                                                     :sentinel #'ignore)))
                         (unwind-protect
                             (progn
                               ;; Its errors' pipe read too as it runs (one
                               ;; Emacs was busy for as it exited waited
                               ;; till the deadline).
                               (while (and (process-live-p process) (< (float-time) end))
                                 (accept-process-output process 0.05)
                                 (when (process-live-p stderr)
                                   (accept-process-output stderr 0)))
                               (if (process-live-p process)
                                   (progn (delete-process process) (cons 'timeout ""))
                                 ;; It's not live as soon as it exits, maybe
                                 ;; before what it said is read (a busy
                                 ;; machine: bd's answer lost, run again):
                                 ;; read to its end, then its errors.
                                 (accept-process-output process 0)
                                 (let ((until (+ (float-time) 0.5)))
                                   (while (and (process-live-p stderr) (< (float-time) until))
                                     (accept-process-output stderr 0.05)))
                                 (let ((status (process-exit-status process)))
                                   (cons status (if (eql status 0)
                                                    (buffer-string)
                                                  (concat (with-current-buffer errors (buffer-string))
                                                          (buffer-string)))))))
                           (delete-process stderr)
                           (kill-buffer errors)))))
               (and (agent-workspace--bd-for-a-moment-p result)
                    (> (setq tries (1- tries)) 0)
                    (< (+ (float-time) 0.3) end)))
        (sleep-for 0.3))
      result)))

(defun agent-workspace--bd-why (output)
  "The first line of bd's OUTPUT, its \"Error updating ID: \" left out."
  (let ((line (or (seq-find (lambda (line) (not (string-empty-p line)))
                            (mapcar #'string-trim (split-string output "\n")))
                  "bd failed")))
    ;; "Error updating demo-1: issue already claimed by ken"
    (if (string-match "\\`Error updating [^ ]+: \\(.+\\)" line) (match-string 1 line) line)))

(defun agent-workspace--bd-environment (actor)
  "The environment bd runs in as ACTOR (nil: as you), without its backup.
bd backs its whole database up after a write, at most every 15 minutes,
before it exits: 10 s and more for a crew's database.  The next bd that
writes makes it."
  (append (and actor (list (concat "BEADS_ACTOR=" actor)))
          '("BD_BACKUP_ENABLED=false")
          process-environment))

(defun agent-workspace--bd-run (project actor args seconds callback)
  "Run bd with ARGS in PROJECT as ACTOR, once, in the background.
CALLBACK with its result, as `agent-workspace--bd-now' returns it; not done
in SECONDS, it's stopped: (timeout . \"\").  Return a function that stops
it, CALLBACK then never called."
  (let* ((default-directory project)
         (process-environment (agent-workspace--bd-environment actor))
         (output (generate-new-buffer " *agent-workspace-bd-ask*" t))
         (errors (generate-new-buffer " *agent-workspace-bd-ask-errors*" t))
         (timers nil)
         (ended nil)
         (process nil)
         (stderr nil))
    (cl-labels
        ((end ()
           ;; First: the sentinels run as the two are deleted do nothing.
           (setq ended t)
           (mapc #'cancel-timer timers)
           (dolist (each (list process stderr))
             (when each (delete-process each)))
           (kill-buffer output)
           (kill-buffer errors))
         (answer (status)
           (unless ended
             (let ((text (if (eq status 'timeout) ""
                           (concat (unless (eql status 0) (with-current-buffer errors (buffer-string)))
                                   (with-current-buffer output (buffer-string))))))
               (end)
               (funcall callback (cons status text)))))
         (exited () (answer (process-exit-status process)))
         ;; Its errors come by a pipe of their own, read to its end too, but
         ;; not waited for long: what bd left running may hold it open.
         (look (&rest _)
           (unless (or ended (process-live-p process))
             (if (process-live-p stderr)
                 (push (run-at-time 0.5 nil #'exited) timers)
               (exited))))
         (late ()
           (unless ended
             (if (process-live-p process)
                 (answer 'timeout)
               ;; Exited, its sentinel not run yet (Emacs busy).
               (accept-process-output process 0)
               (exited)))))
      (condition-case err
          (setq stderr (make-pipe-process :name "agent-workspace-bd-ask errors" :buffer errors
                                          :noquery t :sentinel #'look)
                process (make-process :name "agent-workspace-bd-ask" :buffer output
                                      :command (agent-workspace--bd-command args)
                                      :connection-type 'pipe :noquery t :stderr stderr :sentinel #'look)
                timers (list (run-at-time (max 0 seconds) nil #'late)))
        (error
         (with-current-buffer errors (insert (error-message-string err)))
         (answer 1)))
      (lambda () (unless ended (end))))))

(defun agent-workspace--bd-ask (project actor args callback)
  "Run bd with ARGS in PROJECT as ACTOR, in the background.
CALLBACK with what `agent-workspace--bd-now' would return: run again when it
fails for a moment, stopped after `agent-workspace-claim-timeout' seconds in
all; nil without bd or Beads there (called at once then).  Return a function
that stops it, CALLBACK then never called."
  (if (not (agent-workspace--beads-p project))
      (progn (funcall callback nil) #'ignore)
    (let ((end (+ (float-time) agent-workspace-claim-timeout))
          (tries agent-workspace-bd-tries)
          (stop #'ignore))
      (cl-labels
          ((try () (setq stop (agent-workspace--bd-run project actor args (- end (float-time)) #'answered)))
           (answered (result)
             (if (and (agent-workspace--bd-for-a-moment-p result)
                      (> (setq tries (1- tries)) 0)
                      (< (+ (float-time) 0.3) end))
                 (let ((timer (run-at-time 0.3 nil #'try)))
                   (setq stop (lambda () (cancel-timer timer))))
               (funcall callback result))))
        (try))
      (lambda () (funcall stop)))))

(defun agent-workspace--bd-issue (result)
  "The first issue of bd's RESULT, (STATUS . OUTPUT), as an alist, or nil.
nil too if bd failed, or its OUTPUT isn't an issue's JSON."
  (pcase result
    (`(0 . ,output)
     ;; [{"id": "demo-1", "status": "in_progress", "assignee": "ada", ...}]
     (let ((issues (condition-case nil
                       (json-parse-string output :object-type 'alist :array-type 'list
                                          :null-object nil :false-object nil)
                     (error nil))))
       (and (consp (car-safe issues)) (consp (caar issues)) (car issues))))))

(defun agent-workspace--bd-claim (agent id)
  "Issue ID claimed in bd for AGENT, waited for: nil once it is, else why not.
As `agent-workspace-coordinator-claim-for' does it in the background."
  (let ((why nil))
    (agent-workspace-coordinator-claim-for
     agent id (lambda (said _issue) (setq why said))
     (lambda (project actor args callback)
       (funcall callback (agent-workspace--bd-now project actor args))))
    why))

(defun agent-workspace--holds-p (agent id)
  "Non-nil if AGENT holds issue ID, as the agent workspace knows it now:
given it (its issue), or in progress and AGENT's as its issue list last
fetched it (claimed by itself)."
  (or (equal (agent-workspace-agent-issue agent) id)
      (seq-some (lambda (issue) (and (equal (plist-get issue :id) id)
                                     (equal (plist-get issue :assignee) (agent-workspace-agent-name agent))))
                (plist-get (agent-workspace-issues-data (agent-workspace-agent-project agent)) :doing))))

(defun agent-workspace--bd-renamed-h (agent was)
  "AGENT renamed from WAS:
the issues in progress assigned to WAS, AGENT's now in bd
\(`agent-workspace-coordinator-rename'), before the coordinator looks
at what it holds; a failure said in its room.  In
`agent-workspace-renamed-functions'."
  (let ((project (agent-workspace-agent-project agent))
        (name (agent-workspace-agent-name agent)))
    ;; A fetch started before its issues are its new name's (it says the
    ;; old one), ended meanwhile too: not taken to say its issue is another's.
    (puthash agent 1.0e+INF agent-workspace--issue-noted)
    (unwind-protect
        (pcase-dolist (`(,id . ,result) (agent-workspace-coordinator-rename project was name))
          (let ((text (format "couldn't take %s over, still %s's: %s" id was
                              (if (eq (car result) 'timeout) "bd didn't answer"
                                (agent-workspace--bd-why (cdr result))))))
            (message "%s %s" name text)
            (when (fboundp 'agent-workspace-room-post)
              (agent-workspace-room-post project :kind 'note :agent name :text text))))
      (puthash agent (float-time) agent-workspace--issue-noted))))


(defvar agent-workspace-loop-retry)

(defvar agent-workspace--give-backs nil
  "The issues being given back, a plist each, until bd says how it is.
:agent, :id, :said (bd failed: said in the room), :timer (its next try),
:stop (a function: its bd running, stopped), :then (called once, its first
try over, however it went).")

(defun agent-workspace--give-back-of (agent id)
  "The give-back of issue ID claimed for AGENT, not made yet, or nil.
AGENT's by its name, which its claim in bd has: one made since with the
name of an agent gone too."
  (seq-find (lambda (entry)
              (let ((other (plist-get entry :agent)))
                (and (equal (plist-get entry :id) id)
                     (equal (agent-workspace-agent-name other) (agent-workspace-agent-name agent))
                     (equal (agent-workspace-agent-project other) (agent-workspace-agent-project agent)))))
            agent-workspace--give-backs))

(defun agent-workspace--give-back-end (agent id)
  "Issue ID no longer to be given back for AGENT: its next try cancelled.
Its bd running stopped.  Non-nil if it was to be."
  (when-let* ((entry (agent-workspace--give-back-of agent id)))
    ;; Out first: its bd's sentinel, run as it's stopped, then does nothing.
    (setq agent-workspace--give-backs (delq entry agent-workspace--give-backs))
    (when-let* ((timer (plist-get entry :timer)))
      (cancel-timer timer))
    (when-let* ((stop (plist-get entry :stop)))
      (funcall stop))
    (agent-workspace--give-back-tried entry)
    t))

(defun agent-workspace--give-back-tried (entry)
  "ENTRY, one of `agent-workspace--give-backs', tried: its :then called, once."
  (when-let* ((then (plist-get entry :then)))
    (plist-put entry :then nil)
    (run-at-time 0 nil then)))

(defun agent-workspace--bd-give-back (agent id &optional then)
  "Issue ID, claimed for AGENT:
open again, unassigned, if it's still AGENT's and in progress
\(`agent-workspace-coordinator-give-back': in the background; nothing
without bd or Beads in its project).
bd failing, or not done in `agent-workspace-claim-timeout' seconds, is
said in the room, in its words, and it's tried again
\(`agent-workspace--give-back-failed'); not the issue no longer AGENT's
\(closed, someone else's: bd's 13).  THEN, a function, is called once its
first try is over, however it went."
  (agent-workspace--give-back-end agent id)
  (let ((entry (list :agent agent :id id :said nil :timer nil :stop nil :then then)))
    (push entry agent-workspace--give-backs)
    (agent-workspace--give-back-run entry)))

(defun agent-workspace--give-back-run (entry)
  "ENTRY, one of `agent-workspace--give-backs', tried in the background."
  (let ((agent (plist-get entry :agent))
        (id (plist-get entry :id)))
    (plist-put entry :timer nil)
    (let ((stop (agent-workspace-coordinator-give-back
                 (agent-workspace-agent-project agent) (agent-workspace-agent-name agent) id
                 (lambda (result)
                   (when (memq entry agent-workspace--give-backs)
                     (plist-put entry :stop nil)
                     (agent-workspace--give-back-answered agent id result))))))
      (when (memq entry agent-workspace--give-backs)
        (plist-put entry :stop stop)))))

(defun agent-workspace--give-back-answered (agent id result)
  "Issue ID's give-back for AGENT run, RESULT bd's: (STATUS . OUTPUT).
As `agent-workspace--bd-now' has it.  Made, or no longer AGENT's: done
with, the coordinator looking again if it took more than one try.
Else tried again."
  (pcase result
    ((or 'nil `(,(or 0 13) . ,_))
     (let ((said (plist-get (agent-workspace--give-back-of agent id) :said)))
       (agent-workspace--give-back-end agent id)
       (when (and said (eql (car result) 0))
         (agent-workspace--branch-say agent (format "gave %s back" id))
         (agent-workspace--beads-changed (agent-workspace-agent-project agent)))))
    (`(timeout . ,_)
     (agent-workspace--give-back-failed agent id (format "bd didn't answer in %ss" agent-workspace-claim-timeout)))
    (`(,_ . ,output) (agent-workspace--give-back-failed agent id (agent-workspace--bd-why output)))))

(defun agent-workspace--give-back-failed (agent id why)
  "Issue ID not given back for AGENT, WHY: said once in its room.
Tried again every `agent-workspace-loop-retry' seconds, in the
background, AGENT still in its crew or not, until it's made or ID is no
longer AGENT's; or AGENT is given ID again (`agent-workspace--bd-claim',
`agent-workspace--start-issue')."
  (let ((entry (or (agent-workspace--give-back-of agent id)
                   (car (push (list :agent agent :id id :said nil :timer nil :stop nil :then nil)
                              agent-workspace--give-backs)))))
    (unless (plist-get entry :said)
      (plist-put entry :said t)
      (agent-workspace--branch-say agent (format "couldn't give %s back, tries again every %ss: %s"
                                                 id agent-workspace-loop-retry why)))
    (when-let* ((timer (plist-get entry :timer)))
      (cancel-timer timer))
    (plist-put entry :timer (run-at-time agent-workspace-loop-retry nil #'agent-workspace--give-back-run entry))
    (agent-workspace--give-back-tried entry)))

(defun agent-workspace-give-issue (agent id title &optional type then borrow)
  "Issue ID (its TITLE, TYPE: bd's issue_type)
given to AGENT by you (t, an offer's button): claimed in bd as AGENT at
once, so no other agent is given it meanwhile; its branch for it
\(`agent-workspace-give'); then sent \"Work on ID: TITLE\", now if AGENT
is free, after its turn if it's working (`queued' then).  Its session
had a turn, none on ID: it starts again first, fresh, as for each
issue the coordinator gives (issues-give.el); ID given back to the session that
worked on it keeps it.

THEN, a function: bd is asked, then its branch opened, in the background,
Emacs never waiting for them, AGENT \"being given ID\" meanwhile; then THEN
is called with HOW and WHY: `sent' or `queued', and nil; or nil and why ID
wasn't given.  Without THEN, they're waited for: HOW returned, a user
error for WHY.

BORROW: the worktree of yours ID's branch is checked out in, which you let
it borrow (`agent-workspace--borrow-ask': its session starts again there).

Not given: AGENT gone or asleep by then, the claim refused (another agent
has it) or not made, bd not answering in time
\(`agent-workspace-coordinator-claim-for'), its branch not opened (changes not
committed: the claim given back).  A user error at once, bd not asked:
AGENT asleep or gone; its session to start again, but text typed at its
prompt, not sent, that it would lose; ID being given already, to it or
another; or another issue being given to it, or given it and waiting for
its turn's end.  Text typed at its prompt meanwhile is left to you: ID is
sent once it's gone (`queued').  Asleep because its crew is paused, it's
woken for it."
  (agent-workspace--give-check agent id)
  (if then
      (agent-workspace--give-ask agent id title type then borrow)
    (let ((answer nil))
      (agent-workspace--give-ask agent id title type (lambda (how why) (setq answer (list how why))) borrow)
      (while (not answer)
        (accept-process-output nil 0.05))
      (or (car answer) (user-error "%s" (cadr answer))))))

(defun agent-workspace--give-check (agent id)
  "A user error if AGENT can't be given issue ID now, bd not asked.
On hold, it's given none: its chat would go."
  (when (agent-workspace-on-hold-p agent)
    (user-error "%s not given: %s is held: release it first (h)" id (agent-workspace-agent-name agent)))
  (unless (or (agent-workspace--pause-slept-p agent) (agent-workspace--start-asked-p agent))
    (agent-workspace--live-or-error agent))
  (let ((name (agent-workspace-agent-name agent)))
    (when-let* ((other (agent-workspace--giving-id agent)))
      (if (equal other id)
          (user-error "%s is being given to %s already" id name)
        (user-error "%s not given to %s: it's being given %s" id name other)))
    (when-let* ((other (seq-find (lambda (other) (equal (agent-workspace--giving-id other) id))
                                 (agent-workspace-agents (agent-workspace-agent-project agent)))))
      (user-error "%s not given to %s: it's being given to %s already" id name (agent-workspace-agent-name other)))
    (when-let* ((waiting (agent-workspace--given-id agent)))
      (user-error "%s not given to %s: it gets %s once its turn ends, given it already" id name waiting))
    (when (and (agent-workspace--needs-fresh-p agent id) (agent-workspace--typed-p agent))
      (user-error "%s not given to %s: its prompt has text typed, not sent, that its fresh session would lose: \
send it or clear it first" id name))))

(defun agent-workspace--give-ask (agent id title type then &optional borrow)
  "Issue ID (its TITLE, TYPE) given to AGENT, or not.
A worker's role with it asked of bd first.  THEN called with HOW and WHY, as
`agent-workspace-give-issue' says; BORROW as it has it."
  (agent-workspace--giving-put agent id)
  (if (not (agent-workspace-worker-p agent))
      (agent-workspace--give-claim agent id title type then borrow)
    (agent-workspace--bd-ask
     (agent-workspace-agent-project agent) (agent-workspace-agent-name agent) (list "show" id "--json")
     (lambda (result)
       (if-let* ((why (if-let* ((issue (agent-workspace--bd-issue result)))
                          (agent-workspace--worker-take agent issue)
                        (format "its role isn't known, bd show %s failed" id))))
           (agent-workspace--give-end
            agent then nil (format "%s not given to %s, a worker: %s" id (agent-workspace-agent-name agent) why))
         (agent-workspace--give-claim agent id title type then borrow))))))

(defun agent-workspace--give-claim (agent id title type then &optional borrow)
  "Issue ID (its TITLE, TYPE) claimed for AGENT, then given it, or not.
THEN called with HOW and WHY, as `agent-workspace-give-issue' says; BORROW
as it has it."
  (agent-workspace-coordinator-claim-for
   agent id
   (lambda (why issue)
     (if why
         (agent-workspace--give-end
          agent then nil (format "%s not given to %s: %s" id (agent-workspace-agent-name agent) why))
       (agent-workspace--issue-know
        agent id issue
        (lambda (known)
          ;; Its session starting again, bd asked first: once it's there.
          (agent-workspace--once-started
           agent (lambda () (agent-workspace--give-now agent id title type known then borrow)))))))))

(defun agent-workspace--give-end (agent then how why)
  "AGENT no longer being given an issue: THEN called with HOW and WHY.
Not given, its loop on: the coordinator looks for its next one."
  (agent-workspace--giving-put agent nil)
  (when (and (not how) (agent-workspace-agent-loop agent))
    (agent-workspace--dispatch-soon (agent-workspace-agent-project agent)))
  (funcall then how why))

(defun agent-workspace--give-now (agent id title type known then &optional borrow)
  "Issue ID (its TITLE, TYPE), claimed for AGENT, given it.
KNOWN: what bd said of it (`agent-workspace--issue-known').  Its branch
opened in the background, then AGENT sent it: THEN called with HOW and WHY,
as `agent-workspace-give-issue' says.  Not given, ID given back: AGENT
asleep or gone since, its branch not opened, its session not started.
BORROW: as `agent-workspace-give-issue' has it."
  (condition-case err
      (let ((agent-workspace--issue-known known))
        (agent-workspace--give-still agent id)
        (agent-workspace--borrow-set agent borrow)
        (agent-workspace--giving-for agent "opening its branch")
        (agent-workspace--issue-branch-then
         agent id type title
         (lambda (failed _)
           ;; Started again meanwhile, bd asked first: once it's there.
           (agent-workspace--once-started
            agent (lambda () (agent-workspace--give-branched agent id title type known then failed))))))
    (error (agent-workspace--give-end agent then nil (error-message-string err)))))

(defun agent-workspace--give-branched (agent id title type known then failed)
  "Issue ID (its TITLE, TYPE) given to AGENT, its branch opened, or FAILED: why.
KNOWN and THEN: as `agent-workspace--give-now' has them."
  (agent-workspace--giving-put agent nil)
  (pcase-let ((`(,how . ,why)
               (condition-case err
                   (let ((agent-workspace--issue-known known))
                     (when failed
                       (agent-workspace--bd-give-back agent id)
                       (user-error "%s" failed))
                     (agent-workspace--give-still agent id)
                     (list (agent-workspace--give-opened agent id title type)))
                 (error (cons nil (error-message-string err))))))
    (unless how
      (agent-workspace--issue-branch-undo agent id))
    (agent-workspace--give-end agent then how why)))

(defun agent-workspace--give-still (agent id)
  "An error, issue ID given back, if AGENT is asleep or gone by now."
  (unless (or (agent-workspace--pause-slept-p agent) (agent-workspace-live-p agent))
    ;; Its issue already, asleep: still its.
    (unless (and (equal (agent-workspace-agent-issue agent) id)
                 (eq (agent-workspace-agent-state agent) 'asleep))
      (agent-workspace--bd-give-back agent id))
    ;; Its state alone: it's being given ID still.
    (user-error "%s not given to %s: it's %s now" id (agent-workspace-agent-name agent)
                (agent-workspace--state-text agent))))

(defun agent-workspace--give-opened (agent id title type)
  "Issue ID (its TITLE, TYPE) given to AGENT, its branch open: `sent' or `queued'.
An error, ID given back, if its session didn't start."
  ;; Its turn started meanwhile, on the branch it was on: at its next one.
  (when (agent-workspace--in-turn-p agent)
    (puthash agent (list id type title) agent-workspace--branch-next))
  (agent-workspace--note-issue agent id title)
  (when (agent-workspace--pause-slept-p agent)
    (condition-case err
        (progn (agent-workspace--pause-rouse agent t)
               (unless (agent-workspace--start-asked-p agent)
                 (agent-workspace--live-or-error agent)))
      (error (agent-workspace--give-back agent)
             (signal (car err) (cdr err)))))
  (cond
   ;; Woken for it, on another machine: once its place there is prepared.
   ((agent-workspace--start-asked-p agent)
    (agent-workspace--give-once-up agent id title)
    'sent)
   ((agent-workspace--needs-fresh-p agent id)
    (agent-workspace--give-fresh agent id title))
   ;; Sent now, the text you're typing at its prompt would go with it.
   ((and (agent-workspace--typed-p agent) (agent-workspace--resting-p agent))
    (agent-workspace--give-later agent id title t))
   (t
    (agent-workspace-send agent (agent-workspace--issue-prompt-to agent id title) :submit t))))

(defun agent-workspace--give-refused (agent why)
  "An issue you gave AGENT in the background wasn't given, WHY: said.
In the echo area and in its room: you may look elsewhere by then."
  (message "%s" why)
  (agent-workspace-room-post (agent-workspace-agent-project agent)
                             :kind 'note :agent (agent-workspace-agent-name agent) :text why))

(declare-function agent-workspace--ready-given "agent-workspace-handover")

(defun agent-workspace-issue-give ()
  "Give the issue at point to an agent.

Give the issue at point to an agent (the selected one offered first, then
its role's, then the workers with none): free, it takes it now; working,
after its turn.  Claimed for it
in bd at once, its branch for it first (`agent-workspace-give-issue'), bd
and git asked in the background: refused, said, if another agent has it, or
its worktree has changes not committed.  Its branch checked out in a
worktree of yours: you're asked whether the agent may borrow that one."
  (interactive)
  (agent-workspace--issue-give-to
   agent-workspace--issues-project
   (or (get-text-property (point) 'agent-workspace-issue)
       (when-let* ((epic (get-text-property (point) 'agent-workspace-epic)))
         (user-error "%s is an epic: give one of its issues" (plist-get epic :id)))
       (user-error "No issue here"))))

(defun agent-workspace--issue-give-to (project issue)
  "PROJECT's ISSUE given to an agent you pick (see `agent-workspace-issue-give').
ISSUE: a plist, as the list has it (:id :title :type :status :role);
ready, blocked, waiting for you or open."
  (when (equal (plist-get issue :type) "epic")
    (user-error "%s is an epic: give one of its issues" (plist-get issue :id)))
  (let* ((app (agent-workspace--app project))
         (agents (agent-workspace--ordered project))
         (selected (agent-workspace--app-selected app))
         (agents (append (and selected (list selected))
                         (seq-filter (lambda (a) (equal (agent-workspace-agent-role a) (plist-get issue :role)))
                                     (seq-filter #'agent-workspace-agent-role agents))
                         (seq-remove #'agent-workspace-agent-role agents)
                         agents))
         (names (delete-dups (mapcar #'agent-workspace-agent-name agents))))
    (unless (memq (plist-get issue :status) '(ready blocked yours open))
      (user-error "%s isn't waiting for anyone" (plist-get issue :id)))
    (unless names (user-error "No agents yet: c makes one"))
    (let* ((name (completing-read (format "Give %s to: " (plist-get issue :id)) names nil t nil nil (car names)))
           (agent (agent-workspace-agent name project))
           (id (plist-get issue :id))
           (borrow (progn (agent-workspace--give-check agent id)
                          (agent-workspace--borrow-ask project id (plist-get issue :type) (plist-get issue :title) agent))))
      (agent-workspace-give-issue
       agent id (plist-get issue :title) (plist-get issue :type)
       (lambda (how why)
         (if why
             (agent-workspace--give-refused agent why)
           ;; Its until fetched again: offered to no other agent meanwhile.
           (agent-workspace--ready-given project id name)
           (message (if (eq how 'queued) "%s gets %s after its turn (busy)" "%s works on %s") name id)))
       borrow)
      (agent-workspace-select agent))))

(defun agent-workspace-issue-type (project id)
  "PROJECT's issue ID's type (bd's issue_type: \"bug\"...), as last fetched.

PROJECT's issue ID's type (bd's issue_type: \"bug\"...), as last fetched,
or nil."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project)))
              (data (buffer-local-value 'agent-workspace--issues-data buffer)))
    (plist-get (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                         (append (plist-get data :yours) (plist-get data :doing) (plist-get data :ready)
                                 (plist-get data :blocked) (plist-get data :deferred)
                                 (plist-get data :done)))
               :type)))

(defun agent-workspace-issues-data (project)
  "PROJECT's issues, as its app's issue list last fetched them.

PROJECT's issues, as its app's issue list last fetched them: a plist, as
`agent-workspace-issues-fetched-functions' is given it (:yours, :doing,
:ready, :blocked, :deferred, :done, :issues, :updated, :actor, :started,
:error), and :prefix, the project's issue prefix and its \"-\"
\(\"demo-\").  Its :error set if bd failed; nil if its app isn't open,
or fetched none yet.  Nothing run for it."
  (and (agent-workspace--app project)
       (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project))))

(defun agent-workspace-issues-ready (project)
  "PROJECT's ready issues, as its app's issue list last fetched them.

PROJECT's ready issues, as its app's issue list last fetched them (each
with its :role), or `none' if it fetched none (no app, not yet, bd
failing): nothing run for it."
  (let ((data (agent-workspace-issues-data project)))
    (if (or (not data) (plist-get data :error)) 'none (plist-get data :ready))))

(defun agent-workspace-issues-refresh ()
  "The issues fetched again (a fetch still running stopped first: it may hang).

The issues fetched again (a fetch still running stopped first: it may
hang), the project's issue prefix too, the app laid out again.  The echo
area says when they're in, with each section's count."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (agent-workspace--issues-fetch-stop (agent-workspace--issues-buffer project))
    (with-current-buffer (agent-workspace--issues-buffer project)
      ;; Its prefix too: bd rename-prefix changes it.
      (setq agent-workspace--issues-again nil
            agent-workspace--issues-prefix nil))
    (agent-workspace--issues-refresh project t)
    (agent-workspace-layout app)))

;; ====== AN AGENT'S BD COMMANDS ======

(defun agent-workspace--bd-command-p (command)
  "Non-nil if COMMAND, an agent's shell command, may run bd:
bd in it, a word of its own (on any of its lines, in a variable)."
  (string-match-p "\\(?:^\\|[^[:alnum:]_-]\\)bd\\(?:$\\|[^[:alnum:]_-]\\)" command))

(defun agent-workspace--issues-watch (agent buffer)
  "AGENT's session BUFFER followed:
a command of its with bd in it, done, fetches its crew's issues again,
noted as AGENT's; its turn's end too (bd run otherwise: a script, a
variable).  In `agent-workspace-session-functions'."
  (agent-shell-subscribe-to
   :shell-buffer buffer
   :event 'tool-call-update
   :on-event (lambda (event)
               (let* ((tool-call (map-nested-elt event '(:data :tool-call)))
                      (command (map-elt tool-call :command)))
                 (when (and (member (map-elt tool-call :status) '("completed" "failed"))
                            (stringp command)
                            (agent-workspace--bd-command-p command))
                   (agent-workspace--issues-refresh-soon (agent-workspace-agent-project agent)
                                                         (agent-workspace-agent-name agent))))))
  (agent-shell-subscribe-to
   :shell-buffer buffer
   :event 'turn-complete
   :on-event (lambda (_event)
               (agent-workspace--issues-refresh-soon (agent-workspace-agent-project agent)))))


(defun agent-workspace--issues-changed-h (agent what)
  "AGENT's issue or state changed:
the list's states drawn again, its issues fetched again when given one
\(WHAT: `issue')."
  (when (eq what 'issue)
    (agent-workspace--issues-refresh-soon (agent-workspace-agent-project agent))))


(provide 'agent-workspace-issues)

;;; agent-workspace-issues.el ends here
