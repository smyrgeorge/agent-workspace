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
;; issue prefix (pbk.196 for doom-pbk.196): in progress (each with the avatar
;; and state of the agent on it), ready (grouped by the role they're for: a
;; role whose labels they have; a role nobody in the crew has, flagged; then
;; by epic, their nearest open ancestor of that type, under its heading),
;; blocked (by what), done today (who, when).  A section folds to its
;; heading and count (TAB on it, RET too; DONE TODAY folded as the app opens,
;; `agent-workspace-issues-folded'), kept so while the app is open; j and k
;; stop on a folded one's heading.  A title on rows of its own when long,
;; `agent-workspace-issues-title-rows' (3) at most, cut with … past them,
;; without the lead it shares with its epic's ("Agent workspace: ").
;; Moving onto an issue in progress selects its agent.  RET on an issue (a
;; click too) shows it below the list, between it and the minimap, as bd
;; show has it; q there closes it (AN ISSUE, BELOW THE LIST).
;; Fetched again when the app opens, gr, after an agent's bd command (that
;; agent noted with what's fetched: the room says what it did, room.el), at
;; the end of each of its turns, and when the project's .beads changes, by
;; anyone (loops.el's watch, while the app is open); asked while a fetch
;; runs, once it's done.  Drawn again only when what it shows changed, and
;; while a window shows it: otherwise once one does.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-look)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--project-role "agent-workspace-roles")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-send "agent-workspace-session")
(declare-function agent-workspace--minimap-window "agent-workspace-minimap")
(declare-function agent-workspace--minimap-size "agent-workspace-minimap")
(defvar agent-workspace-issues-width)
(defvar agent-workspace--roles-checked)

(declare-function agent-shell-subscribe-to "agent-shell")
(declare-function agent-ui-even-glyphs "agent-ui-core")

;; ====== VARIABLES ======

(defvar agent-workspace-issues-mode-map (make-sparse-keymap)
  "Keys in the issue list (set in agent-workspace-keys.el).")

(defvar agent-workspace-issues-fetched-functions nil
  "Called with a project and its issues as just fetched.

Called with a project and its issues as just fetched (a plist: :doing
:ready :blocked :done, issue plists, for the list; :issues, every one as bd
has it, the open ones and those done today; :actor, the agent whose bd
command led to the fetch, its name; :started, when the fetch began, a
`float-time'; :error).")

(defvar-local agent-workspace--issues-project nil "In the issue list: its project.")
(defvar-local agent-workspace--issues-data nil
  "In the issue list: its issues as last fetched, a plist:
:doing :ready :blocked :done (issue plists), :error.")
(defvar-local agent-workspace--issues-pending nil
  "In the issue list: the fetch running, a plist:
:processes (its bd commands), :timer (its timeout).")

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

(defcustom agent-workspace-issues-folded '(done)
  "The issue list's sections folded as the app opens: their heading alone.

The issue list's sections folded as the app opens, each to its heading
and its count (\"▸ DONE TODAY  10\"): `doing' (IN PROGRESS), `ready',
`blocked', `done' (DONE TODAY).  TAB on a section's heading folds it or
opens it, and the list keeps it so while the app is open, through each
fetch.  nil: every section open."
  :type '(set (const :tag "In progress" doing) (const :tag "Ready" ready)
              (const :tag "Blocked" blocked) (const :tag "Done today" done))
  :group 'agent-workspace)

(defcustom agent-workspace-issues-title-rows 3
  "The rows an issue's title takes in the issue list at most.

The rows an issue's title takes in the issue list at most: a long one
wraps at its words onto the next, then is cut with … on its last.  1:
each title on its issue's row alone.  Set with `setopt' or Customize
while the app runs, its list is drawn again at once (with `setq', as it's
next drawn: gr)."
  :type 'natnum
  :initialize #'custom-initialize-default
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'agent-workspace--issues-redraw-all)
           (agent-workspace--issues-redraw-all)))
  :group 'agent-workspace)

(defcustom agent-workspace-issue-view-share 0.4
  "The share of the app's left column an issue opened below the list takes.

The share of the app's left column (the issue list, the minimap under
it) an issue opened with RET takes, between them, a fraction: 0.4, 15
rows of 38.  Less if the list would keep fewer than 10 rows; a longer
issue scrolls."
  :type 'number
  :group 'agent-workspace)

(defconst agent-workspace--issues-least-rows 10
  "The rows the issue list keeps, an issue open below it.")

(defvar agent-workspace-issue-view-mode-map (make-sparse-keymap)
  "Keys in the issue below the list (set in agent-workspace-keys.el).")

(defvar-local agent-workspace--issue-view-project nil
  "In the issue below the list: its project.")
(defvar-local agent-workspace--issue-view-id nil
  "In the issue below the list: its id, in full (\"doom-pbk.196\").")
(defvar-local agent-workspace--issue-view-data nil
  "In the issue below the list: the issue as bd show has it, an alist;
`error' when bd didn't answer; nil until it's fetched.")
(defvar-local agent-workspace--issue-view-fetch nil
  "In the issue below the list: the fetch running, a plist:
:id, the issue's; :process, its bd show.")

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
           :command (cons "bd" args) :connection-type 'pipe :noquery t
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
      (when (timerp agent-workspace--issues-timer) (cancel-timer agent-workspace--issues-timer))
      (setq agent-workspace--issues-timer nil)))
  (dolist (process (process-list))
    (when (equal (process-get process 'agent-workspace-project) (agent-workspace--root project))
      (delete-process process))))

(defun agent-workspace--issues-refresh (project)
  "PROJECT's issues fetched again (bd, in the background), then drawn."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project))))
    (if (not (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project))))
        (with-current-buffer buffer
          (setq agent-workspace--issues-data (list :error "This project doesn't track its issues with Beads."))
          (agent-workspace--issues-redraw project))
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
                 (fetch (list :processes nil :timer nil)))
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
                              (when agent-workspace--issues-again
                                (setq agent-workspace--issues-again nil)
                                (agent-workspace--issues-refresh project)))))))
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

(defun agent-workspace--issues-drawn (data)
  "What of DATA, the issues as fetched, the issue list draws:
its sections, its error, its issue prefix; not who led to the fetch,
nor when it began.  nil for DATA nil (none fetched yet)."
  (and data (mapcar (lambda (key) (plist-get data key)) '(:error :doing :ready :blocked :done :prefix))))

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
        :blocks (seq-keep (lambda (dep) (and (equal (alist-get 'type dep) "blocks")
                                             (alist-get 'depends_on_id dep)))
                          (alist-get 'dependencies alist))))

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

(defun agent-workspace--issues-parse (project answers)
  "ANSWERS (bd's: :all, :ready, :done) as PROJECT's list's sections.
Each issue knows its epic (:epic, see `agent-workspace--issue-epic') and
the lead its title shares with it (:lead, `agent-workspace--issue-lead'),
a ready one its role (:role).  Its role files checked once a second at
most for them all (`agent-workspace--roles-checked')."
  (if (seq-some (lambda (key) (eq (plist-get answers key) 'error)) '(:all :ready :done))
      (list :error "bd didn't answer: bd list, in the project, shows why.")
    (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
           (all (mapcar #'agent-workspace--issue (plist-get answers :all)))
           (done (mapcar (lambda (alist) (agent-workspace--issue alist 'closed)) (plist-get answers :done)))
           (fetched (append all done))
           (open-ids (mapcar (lambda (issue) (plist-get issue :id)) all))
           (ready-ids (mapcar (lambda (alist) (alist-get 'id alist)) (plist-get answers :ready)))
           (work (lambda (issue) (not (equal (plist-get issue :type) "epic"))))
           (by-priority (lambda (issues) (seq-sort-by (lambda (issue) (or (plist-get issue :priority) 9)) #'< issues)))
           (epic-and-lead (lambda (issue)
                            (let ((epic (agent-workspace--issue-epic issue all)))
                              (plist-put (plist-put issue :epic epic)
                                         :lead (agent-workspace--issue-lead issue epic fetched))))))
      (list :issues (mapcar #'agent-workspace--issue (append (plist-get answers :all) (plist-get answers :done)))
            :doing (mapcar epic-and-lead (seq-filter (lambda (issue) (eq (plist-get issue :status) 'in_progress)) all))
            :ready (funcall by-priority
                            (mapcar (lambda (issue)
                                      (plist-put (plist-put (funcall epic-and-lead issue) :status 'ready)
                                                 :role (agent-workspace--issue-role project (plist-get issue :labels))))
                                    (seq-filter (lambda (issue) (and (funcall work issue)
                                                                     (member (plist-get issue :id) ready-ids)
                                                                     (eq (plist-get issue :status) 'open)))
                                                all)))
            :blocked (mapcar (lambda (issue)
                               (plist-put (plist-put (funcall epic-and-lead issue) :status 'blocked)
                                          :blocked-by (seq-filter (lambda (id) (member id open-ids))
                                                                  (plist-get issue :blocks))))
                             ;; Open but not ready (blocked by another), or
                             ;; bd's blocked status. Deferred, pinned and
                             ;; hooked left out: not work to take now.
                             (seq-filter (lambda (issue) (and (funcall work issue)
                                                              (or (eq (plist-get issue :status) 'blocked)
                                                                  (and (eq (plist-get issue :status) 'open)
                                                                       (not (member (plist-get issue :id) ready-ids))))))
                                         all))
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

(defun agent-workspace--issues-mine-h (project data)
  "PROJECT's issues just fetched (DATA):
each agent's issue no longer its, forgotten: closed (or gone from bd),
handed on or given back (unassigned), or another's (assigned to it),
whether it loops or not; not by a fetch started before it got the issue
\(its claim maybe not in yet).  In
`agent-workspace-issues-fetched-functions', before the rest."
  (when-let* ((started (plist-get data :started))
              ((not (plist-get data :error))))
    (let ((issues (plist-get data :issues)))
      (dolist (agent (agent-workspace-agents project))
        (when-let* ((id (agent-workspace-agent-issue agent))
                    ((> started (gethash agent agent-workspace--issue-noted 0))))
          (let ((issue (seq-find (lambda (issue) (equal (plist-get issue :id) id)) issues)))
            (when (or (not issue)
                      (eq (plist-get issue :status) 'closed)
                      (not (equal (plist-get issue :assignee) (agent-workspace-agent-name agent))))
              (agent-workspace--note-issue agent nil))))))))


(defun agent-workspace--ago (time)
  "How long ago TIME (an ISO 8601 string) was: \"now\", \"5m\", \"2h\"."
  (let ((m (floor (- (float-time) (float-time (date-to-time time))) 60)))
    (cond ((< m 1) "now") ((< m 60) (format "%dm" m)) (t (format "%dh" (/ m 60))))))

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
  "ISSUE's rows (one, more when its title is long), WIDTH wide:
its agent's avatar (PROJECT's agent on it), its type
\(`agent-workspace-type-glyph', a column of its own), its id, its title
without the lead it shares with its epic's (:lead); on the right its
agent's state, what blocks it, its priority, or when it was done; its
title on `agent-workspace-issues-title-rows' rows at most, each after
the first under its start.  DEEPER: that many columns further in (under
its epic's heading), its other rows too.  PREFIX: the project's issue
prefix (\"doom-\"), left out of its id and its blockers'
\(`agent-workspace--short-id')."
  (let* ((status (plist-get issue :status))
         (agent (and (memq status '(in_progress closed)) (agent-workspace--issue-agent project issue)))
         (avatar (if agent (agent-workspace-agent-avatar agent) "  "))
         (type (agent-workspace-type-glyph (plist-get issue :type) (eq status 'closed)))
         (id (propertize (agent-workspace--short-id (plist-get issue :id) prefix)
                         'face (if (eq status 'closed) 'shadow 'link)))
         (title-face (if (memq status '(closed blocked)) 'shadow 'default))
         (right (pcase status
                  ('in_progress (if agent (agent-workspace-state-glyph agent)
                                  (propertize (or (plist-get issue :assignee) "") 'face 'shadow)))
                  ('blocked (propertize (concat "⊘ " (mapconcat (lambda (id) (agent-workspace--short-id id prefix))
                                                                (plist-get issue :blocked-by) " "))
                                        'face 'shadow))
                  ('ready (if (eql (plist-get issue :priority) 1) (propertize "P1" 'face 'warning)
                            (if (eql (plist-get issue :priority) 0) (propertize "P0" 'face 'error) "")))
                  (_ (propertize (concat (or (plist-get issue :assignee) "") " "
                                         (if (plist-get issue :closed) (agent-workspace--ago (plist-get issue :closed)) ""))
                                 'face 'shadow))))
         (tail (agent-ui-even-glyphs (concat right " ")))
         (end (if (agent-workspace--graphic-p) (list (string-pixel-width tail)) (+ 2 (string-width tail))))
         (lead (make-string (1+ (or deeper 0)) ?\s))
         (indent (+ (length lead) 2 1 1 1 (string-width id) 1))
         (titles (agent-workspace--wrap-title (substring (plist-get issue :title) (length (plist-get issue :lead)))
                                              (max 8 (- width indent (string-width tail) 1))
                                              (max 8 (- width indent 1))))
         (first (concat lead avatar " " type " " id " " (propertize (car titles) 'face title-face)
                        (propertize " " 'display `(space :align-to (- right ,end)))
                        tail)))
    (cons first
          (mapcar (lambda (title) (concat (make-string indent ?\s) (propertize title 'face title-face)))
                  (cdr titles)))))

(defun agent-workspace--by-epic (issues)
  "ISSUES (a role group's, ready, by priority) by their epic (:epic):
\((EPIC . ITS-ISSUES)...), the epics in the order of their first issue (a P1
brings its epic up), those of none (EPIC nil) last; each epic's issues in
their order."
  (let ((groups nil))
    (dolist (issue issues)
      (let* ((epic (plist-get issue :epic))
             (group (assoc (plist-get epic :id) groups)))
        (if group
            (push issue (cddr group))
          (push (cl-list* (plist-get epic :id) epic (list issue)) groups))))
    (let ((groups (mapcar (lambda (group) (cons (cadr group) (reverse (cddr group)))) (nreverse groups))))
      (append (seq-filter #'car groups) (seq-remove #'car groups)))))

(defun agent-workspace--issues-lines (project data width &optional folded)
  "PROJECT's issue list's lines from DATA, WIDTH wide:
each carrying its issue (and its agent); in READY, each role group's
split by epic (`agent-workspace--by-epic'), under their headings (each
carrying its epic), when it has one.  Ids without DATA's :prefix, the
project's issue prefix (`agent-workspace--short-id').  Each section's
heading carries its section (`doing', `ready', `blocked', `done'), ▾
before it; one in FOLDED, its heading alone, ▸ before it, its count
kept: \"▸ DONE TODAY  10\"."
  (let ((lines nil)
        (prefix (plist-get data :prefix)))
    (cl-flet* ((head (section title count)
                 ;; Non-nil if SECTION is open: its lines to come.
                 (push (propertize
                        (agent-workspace--at-right (concat " "
                                                           (propertize (if (memq section folded) "▸" "▾")
                                                                       'face 'shadow)
                                                           " " (propertize title 'face '(shadow bold)))
                                                   (propertize (format "%s " count) 'face 'shadow)
                                                   width)
                        'agent-workspace-section section)
                       lines)
                 (not (memq section folded)))
               (add (issue &optional deeper)
                 (let ((agent (and (eq (plist-get issue :status) 'in_progress)
                                   (agent-workspace--issue-agent project issue))))
                   (dolist (line (agent-workspace--issue-lines project issue width deeper prefix))
                     (push (propertize line 'agent-workspace-issue issue 'agent-workspace-agent agent) lines))))
               ;; An epic's heading in a role group: its icon (the epic
               ;; type's), id and title (cut to fit), how many of its
               ;; issues the group has; nil, "no epic".
               (epic-head (epic count role)
                 (push (propertize
                        (agent-workspace--at-right
                         (if epic
                             (concat "    " (agent-workspace-type-glyph "epic") " "
                                     (propertize (agent-workspace--short-id (plist-get epic :id) prefix)
                                                 'face 'shadow)
                                     " "
                                     (propertize (or (plist-get epic :title) "") 'face 'bold))
                           (concat "    " (propertize "no epic" 'face 'shadow)))
                         (propertize (format "%d " count) 'face 'shadow)
                         width)
                        'agent-workspace-epic epic 'agent-workspace-role role)
                       lines))
               (note (text) (push (propertize (concat "   " text) 'face 'shadow) lines)))
      (if-let* ((error (plist-get data :error)))
          (note error)
        (let ((doing (plist-get data :doing)))
          (when (head 'doing "IN PROGRESS" (length doing))
            (mapc #'add doing)
            (unless doing (note "nobody on an issue")))
          (push "" lines))
        (let* ((ready (plist-get data :ready))
               (crew-roles (delete-dups (mapcar #'agent-workspace-agent-role (agent-workspace-agents project)))))
          (dolist (role (and (head 'ready "READY" (length ready))
                             (append (mapcar #'car (agent-workspace-roles project)) '(nil))))
            (let ((issues (seq-filter (lambda (issue) (equal (plist-get issue :role) role)) ready)))
              (when issues
                (push (propertize
                       (concat "  "
                               (if role
                                   (concat (agent-workspace-glyph (let ((spec (agent-workspace--project-role project role)))
                                                                    (cons (and (plist-get spec :icon)
                                                                               (concat "nf-" (plist-get spec :icon)))
                                                                          (or (plist-get spec :glyph) "·")))
                                                                  'shadow)
                                           (propertize (format "%ss  %d" role (length issues)) 'face 'shadow)
                                           (if (member role crew-roles) ""
                                             (propertize "  nobody in the crew takes these" 'face 'warning)))
                                 (propertize (format "for any role  %d" (length issues)) 'face 'shadow)))
                       'agent-workspace-role role)
                      lines)
                ;; Under their epics, 2 columns further in; with none at
                ;; all, as they are.
                (let ((groups (agent-workspace--by-epic issues)))
                  (if (not (caar groups))
                      (mapc #'add issues)
                    (pcase-dolist (`(,epic . ,its) groups)
                      (epic-head epic (length its) role)
                      (dolist (issue its) (add issue 2))))))))
          (push "" lines))
        (when-let* ((blocked (plist-get data :blocked)))
          (when (head 'blocked "BLOCKED" (length blocked))
            (mapc #'add blocked))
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
column), the region kept (its mark found again, still active).  No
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
                 (epic (and (not issue) (get-text-property pos 'agent-workspace-epic)
                            (cons (plist-get (get-text-property pos 'agent-workspace-epic) :id)
                                  (get-text-property pos 'agent-workspace-role))))
                 (section (get-text-property pos 'agent-workspace-section))
                 (start (and window (line-number-at-pos (window-start window))))
                 (width (if window (max 20 (1- (window-body-width window))) (1- agent-workspace-issues-width)))
                 (inhibit-read-only t))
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
                                    'agent-workspace-section (get-text-property 0 'agent-workspace-section line)))))
            (goto-char (point-min))
            (unless (or (and issue (agent-workspace--issues-goto-id issue))
                        (and epic (agent-workspace--issues-goto-epic epic))
                        (and section (agent-workspace--issues-goto-section section)))
              (unless (and (agent-workspace--app-selected app)
                           (agent-workspace--issues-goto-agent (agent-workspace--app-selected app)))
                (goto-char (point-min))
                ;; On the first issue, or IN PROGRESS's heading folded.
                (unless (agent-workspace--issues-stop-start-p)
                  (agent-workspace-issue-next 1))))
            ;; Where it was in its issue's rows; the mark too.
            (when-let* ((at (and place (agent-workspace--issues-place-find place))))
              (goto-char at))
            (when-let* ((at (and mark (agent-workspace--issues-place-find mark))))
              (set-marker (mark-marker) at))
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
Buffer-local in `window-buffer-change-functions', added as it went stale
\(`agent-workspace--issues-redraw')."
  (when (and agent-workspace--issues-stale
             agent-workspace--issues-project
             ;; Run too for the buffer a window showed before.
             (eq (window-buffer window) (current-buffer)))
    (agent-workspace--issues-redraw agent-workspace--issues-project)))

(defun agent-workspace--issues-goto-id (id)
  "The cursor on issue ID; non-nil if it's there."
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-issue id
                                                   (lambda (id issue) (equal id (plist-get issue :id))))))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace--issues-goto-epic (epic)
  "The cursor on EPIC's heading, (ID . ROLE): its id's, in its role's group;
non-nil if it's there."
  (goto-char (point-min))
  (let ((found nil))
    (while (and (not found) (not (eobp)))
      (let ((heading (get-text-property (point) 'agent-workspace-epic)))
        (if (and heading (equal (plist-get heading :id) (car epic))
                 (equal (get-text-property (point) 'agent-workspace-role) (cdr epic)))
            (setq found t)
          (forward-line 1))))
    found))

(defun agent-workspace--issues-goto-section (section)
  "The cursor on SECTION's heading (`doing', `ready', `blocked', `done');
non-nil if it's there."
  (goto-char (point-min))
  (when-let* ((match (text-property-search-forward 'agent-workspace-section section #'eq)))
    (goto-char (prop-match-beginning match))))

(defun agent-workspace--issues-goto-agent (agent)
  "The issue list's cursor on AGENT's issue in progress, if it has one."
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
on an issue in progress, its agent selected (its pane opens).  The
highlight follows."
  (let ((agent (get-text-property (point) 'agent-workspace-agent)))
    (when (and agent (not (eq agent (agent-workspace--app-selected
                                     (agent-workspace--app agent-workspace--issues-project)))))
      (agent-workspace-select agent)))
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
  "RET on an issue: it shown below the list, the cursor in it.

RET on an issue (one in progress too): it shown below the list, between
it and the minimap, as bd show has it, the cursor in it; q there closes
it.  On an epic's heading, the epic; on a section's heading, it folded
or opened (`agent-workspace-issue-fold')."
  (interactive)
  (let ((issue (or (get-text-property (point) 'agent-workspace-issue)
                   (get-text-property (point) 'agent-workspace-epic))))
    (cond (issue (agent-workspace--issue-view-show agent-workspace--issues-project (plist-get issue :id)))
          ((get-text-property (point) 'agent-workspace-section) (agent-workspace-issue-fold)))))

(defun agent-workspace-issue-click (event)
  "A click in the issue list (EVENT): the cursor there, then what RET does.
On an issue in progress, its agent selected first, as moving onto it
does."
  (interactive "e")
  (mouse-set-point event)
  (with-current-buffer (window-buffer (posn-window (event-end event)))
    (agent-workspace--issues-moved)
    (agent-workspace-issue-open)))

(defun agent-workspace-issue-fold ()
  "TAB on a section's heading: the section folded to it, or opened.

TAB on a section's heading (IN PROGRESS, READY, BLOCKED, DONE TODAY):
the section folded to its heading and its count, ▸ before it, or opened
again, ▾.  In a section (on an issue): that section folded, the cursor
on its heading.  Kept so while the app is open, through each fetch;
`agent-workspace-issues-folded' says which are folded as it opens."
  (interactive)
  (let ((section (save-excursion
                   (forward-line 0)
                   (while (and (not (get-text-property (point) 'agent-workspace-section))
                               (= (forward-line -1) 0)))
                   (get-text-property (point) 'agent-workspace-section))))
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

;; ====== AN ISSUE, BELOW THE LIST ======
;; RET on an issue (a click too): it shown below the list, between it and
;; the minimap, as bd show has it (bd show ID --json), wrapped, read-only;
;; one at a time, RET on another showing that one there.  Laid out again
;; (gr, a resize, R), it stays; fetched again with the list, as it is now;
;; gone from bd (deleted), closed.  q there closes it, the list and the
;; minimap getting their rows back.

(define-derived-mode agent-workspace-issue-view-mode special-mode "Issue"
  "An issue of a crew's, below its issue list, as bd show has it."
  (buffer-disable-undo)
  (setq-local truncate-lines nil
              ;; A side window is narrower than its frame: wrapped all the same.
              truncate-partial-width-windows nil
              word-wrap t
              mode-line-format nil
              tab-line-exclude t
              cursor-in-non-selected-windows nil
              header-line-format '(:eval (agent-workspace--issue-view-header))))

(defun agent-workspace--issue-view-buffer (project &optional make)
  "PROJECT's issue below its list, its buffer; nil, none is open.
MAKE: made if there's none, one of its app's own buffers."
  (let ((root (agent-workspace--root project)))
    (or (seq-find (lambda (buffer) (equal (buffer-local-value 'agent-workspace--issue-view-project buffer) root))
                  (agent-workspace--app-buffers project))
        (when make
          (with-current-buffer (generate-new-buffer
                                (format "*issue · %s*" (file-name-nondirectory (directory-file-name root))))
            (agent-workspace-issue-view-mode)
            (setq agent-workspace--issue-view-project root
                  default-directory root)
            (agent-workspace--app-buffer-add project (current-buffer))
            (current-buffer))))))

(defun agent-workspace--issue-view-window (project)
  "The window showing PROJECT's issue below its list, in its app, or nil."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (buffer (agent-workspace--issue-view-buffer project)))
    (get-buffer-window buffer (agent-workspace--app-frame app))))

(defun agent-workspace--issue-view-rows (project)
  "The rows PROJECT's issue below its list would take, or nil: no room.

The rows PROJECT's issue below its list would take, as its left column
is now (the list, the minimap under it, without it):
`agent-workspace-issue-view-share' of the column, fewer if the list would
keep fewer than `agent-workspace--issues-least-rows'.  nil under 4 (a
frame too low), or with its list not shown.  A column of 38 rows, the
minimap's 4 of them: 15."
  (when-let* ((app (agent-workspace--app project))
              ((agent-workspace--shown-p app))
              (list (get-buffer-window (agent-workspace--issues-buffer project) (agent-workspace--app-frame app))))
    (let* ((minimap (and (fboundp 'agent-workspace--minimap-window) (agent-workspace--minimap-window project)))
           (rows (min (round (* agent-workspace-issue-view-share
                                (+ (window-total-height list) (if minimap (window-total-height minimap) 0))))
                      (- (window-total-height list) agent-workspace--issues-least-rows))))
      (and (>= rows 4) rows))))

(defun agent-workspace--issue-view-place (app)
  "APP's issue open below its list, if it has one and there's room for it.

APP's issue open below its list (RET), if it has one and there's room
for it (`agent-workspace--issue-view-rows'): between the list and the
minimap, drawn.  Called as APP is laid out, after the minimap's place."
  (when-let* ((project (agent-workspace--app-project app))
              (buffer (agent-workspace--issue-view-buffer project))
              (rows (agent-workspace--issue-view-rows project))
              (window (display-buffer-in-side-window
                       buffer '((side . left) (slot . 1) (dedicated . t)
                                (window-parameters . ((no-delete-other-windows . t)
                                                      (mode-line-format . none) (tab-line-format . none)))))))
    ;; Split off the minimap's window (slot 2, after it), the whole column
    ;; giving its rows: the minimap as tall as its lines again, then this
    ;; one ROWS tall, the list giving or taking the rest.
    (when-let* ((minimap (and (fboundp 'agent-workspace--minimap-window)
                              (agent-workspace--minimap-window project))))
      (agent-workspace--minimap-size minimap project))
    (window-preserve-size window nil nil)
    (let ((delta (window-resizable window (- rows (window-total-height window)))))
      (unless (zerop delta)
        (window-resize window delta)))
    (window-preserve-size window nil t)
    (agent-workspace--issue-view-draw buffer)
    window))

(defun agent-workspace--issue-view-show (project id)
  "Issue ID of PROJECT's shown below its issue list, the cursor in it.

Issue ID of PROJECT's shown below its issue list (its window made, the
app laid out again), the cursor in it; fetched (bd show), drawn as it
comes.  One shown there before: replaced.  A user error if the frame is
too low for it."
  (let ((app (agent-workspace--app project)))
    (unless (or (agent-workspace--issue-view-window project)
                (agent-workspace--issue-view-rows project))
      (user-error "No room for the issue below the list: the frame is too low (%d rows)"
                  (window-total-height (frame-root-window))))
    (with-current-buffer (agent-workspace--issue-view-buffer project t)
      (unless (equal id agent-workspace--issue-view-id)
        (agent-workspace--issue-view-stop)
        (setq agent-workspace--issue-view-id id
              agent-workspace--issue-view-data nil)))
    (if-let* ((window (agent-workspace--issue-view-window project)))
        (agent-workspace--issue-view-draw (window-buffer window))
      (agent-workspace-layout app))
    (agent-workspace--issue-view-fetch project)
    (when-let* ((window (agent-workspace--issue-view-window project)))
      (select-window window))))

(defun agent-workspace--issue-view-stop ()
  "The current buffer's fetch stopped (the issue below the list's)."
  (when-let* ((fetch agent-workspace--issue-view-fetch))
    (setq agent-workspace--issue-view-fetch nil)
    (when (process-live-p (plist-get fetch :process))
      (delete-process (plist-get fetch :process)))))

(defun agent-workspace--issue-view-fetch (project &optional gone)
  "PROJECT's issue below its list fetched (bd show), drawn if it changed.

PROJECT's issue below its list fetched (bd show, in the background),
drawn if it changed.  GONE non-nil (the issues just fetched have it no
more): closed if bd has it no more either (deleted).  bd failing
otherwise: the issue as drawn, or saying so if it has none."
  (when-let* ((buffer (agent-workspace--issue-view-buffer project))
              (id (buffer-local-value 'agent-workspace--issue-view-id buffer)))
    (with-current-buffer buffer
      (agent-workspace--issue-view-stop)
      (let ((fetch (list :id id)))
        (setq agent-workspace--issue-view-fetch fetch)
        (plist-put
         fetch :process
         (agent-workspace--bd
          project (list "show" id "--json")
          (lambda (json)
            (when (and (buffer-live-p buffer)
                       (eq (buffer-local-value 'agent-workspace--issue-view-fetch buffer) fetch))
              (with-current-buffer buffer
                (setq agent-workspace--issue-view-fetch nil)
                ;; A list of one, bd show --json's; an issue alone, too.
                (let ((issue (and (consp json) (consp (car json)) (if (consp (caar json)) (car json) json))))
                  (cond (issue
                         (unless (equal issue agent-workspace--issue-view-data)
                           (setq agent-workspace--issue-view-data issue)
                           (agent-workspace--issue-view-draw buffer)))
                        (gone (agent-workspace--issue-view-close project))
                        ((not agent-workspace--issue-view-data)
                         (setq agent-workspace--issue-view-data 'error)
                         (agent-workspace--issue-view-draw buffer))))
                (when (buffer-live-p buffer)
                  (force-mode-line-update)))))))))))

(defun agent-workspace--issue-view-fetched-h (project data)
  "PROJECT's issues just fetched (DATA): its issue below the list too.

PROJECT's issues just fetched (DATA): its issue below the list fetched
again, as it is now; not among them (deleted?), closed if bd has it no
more.  In `agent-workspace-issues-fetched-functions'."
  (when-let* (((not (plist-get data :error)))
              (buffer (agent-workspace--issue-view-buffer project))
              (id (buffer-local-value 'agent-workspace--issue-view-id buffer)))
    (agent-workspace--issue-view-fetch
     project (not (seq-find (lambda (issue) (equal (plist-get issue :id) id)) (plist-get data :issues))))))

(defun agent-workspace--issue-view-close (project)
  "PROJECT's issue below its list closed:
its fetch stopped, its buffer gone, its app laid out again where it's
shown (the list and the minimap their rows back)."
  (when-let* ((buffer (agent-workspace--issue-view-buffer project)))
    (with-current-buffer buffer
      (agent-workspace--issue-view-stop))
    (let ((kill-buffer-query-functions nil))
      (kill-buffer buffer))
    (when-let* ((app (agent-workspace--app project))
                ((agent-workspace--shown-p app)))
      (with-selected-frame (agent-workspace--app-frame app)
        (agent-workspace-layout app)))))

(defun agent-workspace-issue-view-quit ()
  "Close the issue below the list (q there), the cursor back in the list.
The list and the minimap get their rows back."
  (interactive)
  (let ((project (or agent-workspace--issue-view-project
                     (agent-workspace--app-project (agent-workspace--here-or-error)))))
    (agent-workspace--issue-view-close project)
    (when-let* ((window (get-buffer-window (agent-workspace--issues-buffer project))))
      (select-window window))))

(defun agent-workspace--issue-view-header ()
  "The header line of the issue below the list: ISSUE, its id, ⟳ fetching."
  (when agent-workspace--issue-view-id
    (agent-workspace--percent-escaped
     (concat " " (propertize "ISSUE" 'face 'bold) "  " (propertize agent-workspace--issue-view-id 'face 'shadow)
             (if agent-workspace--issue-view-fetch (propertize "  ⟳" 'face 'shadow) "")))))

(defun agent-workspace--issue-view-lines (text &optional face)
  "TEXT a column in, in FACE, its lines wrapped by Emacs at its words:
a list item's rows (\"- \", \"1. \") under its text, past its marker."
  (mapconcat (lambda (line)
               (string-match "\\`[ \t]*\\(?:[-*+]\\|[0-9]+[.)]\\)?[ \t]*" line)
               (apply #'propertize line
                      'line-prefix " " 'wrap-prefix (make-string (1+ (string-width (match-string 0 line))) ?\s)
                      (and face (list 'face face))))
             (split-string text "\n")
             "\n"))

(defun agent-workspace--issue-view-text (issue id)
  "ISSUE, ID's, as the view below the list shows it: a string.

ISSUE, ID's, as the view below the list shows it: its title, its type,
status, priority and assignee, its labels; then its description,
acceptance criteria, design and notes, each under its heading, when it
has them.  ISSUE: bd show's alist; `error', bd didn't answer; nil, it's
being fetched."
  (cl-flet ((field (key)
              (when-let* ((value (alist-get key issue))
                          ((stringp value))
                          ((not (string-blank-p value))))
                (string-trim-right value))))
    (pcase issue
      ('nil (propertize (format "\n   Fetching %s…\n" id) 'face 'shadow))
      ('error (propertize (format "\n   bd didn't answer: bd show %s, in the project, says why.\n" id)
                          'face 'shadow))
      (_
       (concat
        "\n"
        (agent-workspace--issue-view-lines (or (field 'title) id) 'bold) "\n"
        (agent-workspace--issue-view-lines
         (concat (agent-workspace-type-glyph (alist-get 'issue_type issue) (equal (alist-get 'status issue) "closed"))
                 " "
                 (mapconcat #'identity
                            (delq nil (list (field 'issue_type)
                                            (and (field 'status) (string-replace "_" " " (field 'status)))
                                            (and (numberp (alist-get 'priority issue))
                                                 (format "P%d" (alist-get 'priority issue)))
                                            (field 'assignee)))
                            (propertize " · " 'face 'shadow))))
        "\n"
        (if-let* ((labels (alist-get 'labels issue)))
            (concat (agent-workspace--issue-view-lines (string-join labels ", ") 'shadow) "\n")
          "")
        (mapconcat (pcase-lambda (`(,key . ,heading))
                     (if-let* ((text (field key)))
                         (concat "\n" (agent-workspace--issue-view-lines heading '(shadow bold)) "\n"
                                 (agent-workspace--issue-view-lines text) "\n")
                       ""))
                   '((description . "DESCRIPTION") (acceptance_criteria . "ACCEPTANCE CRITERIA")
                     (design . "DESIGN") (notes . "NOTES"))
                   ""))))))

(defun agent-workspace--issue-view-draw (buffer)
  "BUFFER's issue drawn (the issue below the list's), as it's fetched.
The cursor and the window's start kept where they were for the same
issue drawn again; another, at its start."
  (with-current-buffer buffer
    (let* ((window (get-buffer-window buffer t))
           (same (equal (get-text-property (point-min) 'agent-workspace-issue-view-id) agent-workspace--issue-view-id))
           (point (if window (window-point window) (point)))
           (start (and window (window-start window)))
           (inhibit-read-only t))
      (erase-buffer)
      (insert (propertize (agent-workspace--issue-view-text agent-workspace--issue-view-data
                                                            agent-workspace--issue-view-id)
                          'agent-workspace-issue-view-id agent-workspace--issue-view-id))
      (goto-char (if same (min point (point-max)) (point-min)))
      (when window
        (set-window-start window (if same (min start (point-max)) (point-min)) t)
        (set-window-point window (point))))))

;; ====== GIVING ONE ======

(defvar agent-workspace-claim-timeout 10
  "Seconds bd may take to claim an issue you give an agent:
longer, it's stopped and nothing is given.")

(defvar agent-workspace-bd-tries 3
  "Times bd is run for a claim when it fails for a moment (below).")

(defun agent-workspace--bd-for-a-moment-p (result)
  "Non-nil if bd's RESULT, (STATUS . OUTPUT), is a failure for a moment:
its database locked by another bd (a crew's loops run it all the time), or
failing with nothing said (seen on a busy machine).  Not exit status 13:
an --if- condition not met, its answer."
  (pcase result
    (`(,(and (pred integerp) status (guard (not (memq status '(0 13))))) . ,output)
     (or (string-empty-p (string-trim output)) (string-match-p "locked" output)))))

(defun agent-workspace--bd-now (project actor args)
  "Run bd with ARGS in PROJECT as ACTOR (BEADS_ACTOR), waiting for it.

Run bd with ARGS in PROJECT as ACTOR (BEADS_ACTOR), waiting for it, at
most `agent-workspace-claim-timeout' seconds: (STATUS . OUTPUT), STATUS
its exit status, or `timeout' (stopped); OUTPUT what it printed, only its
standard output when it succeeded (its JSON, no warning of its mixed in),
its errors first when it failed.  nil without bd or Beads there.
Run again, a moment after, when it fails for a moment
\(`agent-workspace--bd-for-a-moment-p'), `agent-workspace-bd-tries' times
at most, within those seconds: ARGS are ones that can be (a claim, an
assignee, a list)."
  (when (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project)))
    (let ((end (+ (float-time) agent-workspace-claim-timeout))
          (tries agent-workspace-bd-tries)
          result)
      (while (progn
               (setq result
                     (with-temp-buffer
                       (let* ((default-directory project)
                              (process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment))
                              (errors (generate-new-buffer " *agent-workspace-bd-errors*" t))
                              (stderr (make-pipe-process :name "agent-workspace-bd-now errors" :buffer errors
                                                         :noquery t :sentinel #'ignore))
                              ;; Its sentinel not waited for: Emacs runs one
                              ;; only while no output waits to be read, any
                              ;; process's, and waiting for one that has
                              ;; exited reads its own and returns (another's
                              ;; kept it from running till the deadline).
                              (process (make-process :name "agent-workspace-bd-now" :buffer (current-buffer)
                                                     :command (cons "bd" args)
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

(defun agent-workspace--bd-claim (agent id)
  "Issue ID claimed in bd for AGENT, as AGENT (BEADS_ACTOR its name), now:
in progress and AGENT's, so no looping agent takes it while its prompt
waits for its turn to end.  nil once claimed (AGENT's already too), or with
nothing to claim it in (no bd, its project's issues not tracked by Beads);
else why not, in bd's words (another agent has it)."
  (pcase (agent-workspace--bd-now (agent-workspace-agent-project agent) (agent-workspace-agent-name agent)
                                  (list "update" id "--claim"))
    (`(timeout . ,_) (format "bd didn't answer in %ss" agent-workspace-claim-timeout))
    (`(0 . ,_) nil)
    (`(,_ . ,output) (agent-workspace--bd-why output))))

(defun agent-workspace--bd-renamed-h (agent was)
  "AGENT renamed from WAS:
the issues in progress assigned to WAS, AGENT's now in bd (as WAS, its
claims' holder), before its loop looks for its own; a failure said in
its room.  In `agent-workspace-renamed-functions'."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (doing (agent-workspace--bd-now project was (list "list" "--status" "in_progress" "--assignee" was
                                                         "--json" "--limit" "0"))))
    ;; A fetch started before its issues are its new name's (it says the
    ;; old one): not taken to say its issue is another's.
    (puthash agent (float-time) agent-workspace--issue-noted)
    (when (eql (car doing) 0)
      (dolist (issue (condition-case nil
                         (json-parse-string (cdr doing) :object-type 'alist :array-type 'list
                                            :null-object nil :false-object nil)
                       (error nil)))
        (let* ((id (alist-get 'id issue))
               (done (agent-workspace--bd-now project was (list "update" id "--assignee" name))))
          (unless (eql (car done) 0)
            (let ((text (format "couldn't take %s over, still %s's: %s" id was
                                (if (eq (car done) 'timeout) "bd didn't answer"
                                  (agent-workspace--bd-why (cdr done))))))
              (message "%s %s" name text)
              (when (fboundp 'agent-workspace-room-post)
                (agent-workspace-room-post project :kind 'note :agent name :text text)))))))
    (puthash agent (float-time) agent-workspace--issue-noted)))


(defun agent-workspace--bd-give-back (agent id)
  "Issue ID, claimed for AGENT:
open again, unassigned, if it's still AGENT's and in progress (bd as
AGENT, in the background; nothing without bd or Beads in its project).
bd failing is said in the room, in its words; not the issue no longer
AGENT's (closed, someone else's: bd's 13)."
  (let* ((project (agent-workspace-agent-project agent))
         (name (agent-workspace-agent-name agent))
         (default-directory project)
         (process-environment (cons (concat "BEADS_ACTOR=" name) process-environment)))
    (when (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project)))
      (let ((output (generate-new-buffer " *agent-workspace give back*")))
        (condition-case err
            (make-process
             :name "agent-workspace-give-back" :buffer output :noquery t :connection-type 'pipe
             :command (list "bd" "update" id (concat "--if-assignee=" name) "--if-status=in_progress"
                            "--status=open" "--assignee=")
             :sentinel (lambda (process _event)
                         (unless (process-live-p process)
                           (let ((status (process-exit-status process))
                                 (text (with-current-buffer output (buffer-string))))
                             (kill-buffer output)
                             (unless (memq status '(0 13))
                               (agent-workspace--give-back-failed
                                project name id
                                (or (seq-find (lambda (line) (not (string-empty-p line)))
                                              (mapcar #'string-trim (split-string text "\n")))
                                    (format "bd failed (%s)" status))))))))
          (error
           (kill-buffer output)
           (agent-workspace--give-back-failed project name id (error-message-string err))))))))

(defun agent-workspace--give-back-failed (project name id why)
  "Issue ID not given back for the agent NAME of PROJECT, WHY:
said in its room (and as a message)."
  (let ((text (format "couldn't give %s back: %s" id why)))
    (message "%s %s" name text)
    (when (fboundp 'agent-workspace-room-post)
      (agent-workspace-room-post project :kind 'note :agent name :text text))))

(defun agent-workspace-give-issue (agent id title &optional type)
  "Issue ID (its TITLE, TYPE: bd's issue_type)
given to AGENT by you (t, an offer's button): claimed in bd as AGENT at
once, so no looping agent takes it meanwhile; its branch for it
\(`agent-workspace-give'); then sent \"Work on ID: TITLE\", now if AGENT
is free, after its turn if it's working (`queued' then). A user error,
nothing given: AGENT asleep or gone, the claim refused (another agent
has it), its branch not opened (changes not committed: the claim given
back)."
  (agent-workspace--live-or-error agent)
  (when-let* ((why (agent-workspace--bd-claim agent id)))
    (user-error "%s not given to %s: %s" id (agent-workspace-agent-name agent) why))
  (condition-case err
      (agent-workspace-give agent id title type)
    (error
     (agent-workspace--bd-give-back agent id)
     (signal (car err) (cdr err))))
  (agent-workspace-send agent (agent-workspace-issue-prompt id title) :submit t))

(declare-function agent-workspace--ready-given "agent-workspace-handover")

(defun agent-workspace-issue-give ()
  "Give the issue at point to an agent.

Give the issue at point to an agent (the selected one offered first, then
its role's): free, it takes it now; working, after its turn.  Claimed for it
in bd at once, its branch for it first (`agent-workspace-give-issue'):
refused if another agent has it, or its worktree has changes not
committed."
  (interactive)
  (let* ((issue (or (get-text-property (point) 'agent-workspace-issue)
                    (when-let* ((epic (get-text-property (point) 'agent-workspace-epic)))
                      (user-error "%s is an epic: give one of its issues" (plist-get epic :id)))
                    (user-error "No issue here")))
         (project agent-workspace--issues-project)
         (app (agent-workspace--app project))
         (agents (agent-workspace--ordered project))
         (selected (agent-workspace--app-selected app))
         (agents (append (and selected (list selected))
                         (seq-filter (lambda (a) (equal (agent-workspace-agent-role a) (plist-get issue :role))) agents)
                         agents))
         (names (delete-dups (mapcar #'agent-workspace-agent-name agents))))
    (unless (memq (plist-get issue :status) '(ready blocked))
      (user-error "%s isn't waiting for anyone" (plist-get issue :id)))
    (unless names (user-error "No agents yet: c makes one"))
    (let* ((name (completing-read (format "Give %s to: " (plist-get issue :id)) names nil t nil nil (car names)))
           (agent (agent-workspace-agent name project))
           (how (agent-workspace-give-issue agent (plist-get issue :id) (plist-get issue :title)
                                            (plist-get issue :type))))
      ;; Its until fetched again: offered to no other agent meanwhile.
      (agent-workspace--ready-given project (plist-get issue :id) name)
      (message (if (eq how 'queued) "%s gets %s after its turn (busy)" "%s works on %s")
               name (plist-get issue :id))
      (agent-workspace-select agent))))

(defun agent-workspace-issue-type (project id)
  "PROJECT's issue ID's type (bd's issue_type: \"bug\"...), as last fetched.

PROJECT's issue ID's type (bd's issue_type: \"bug\"...), as last fetched,
or nil."
  (when-let* ((buffer (and (agent-workspace--app project) (agent-workspace--issues-buffer project)))
              (data (buffer-local-value 'agent-workspace--issues-data buffer)))
    (plist-get (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                         (append (plist-get data :doing) (plist-get data :ready)
                                 (plist-get data :blocked) (plist-get data :done)))
               :type)))

(defun agent-workspace-issues-ready (project)
  "PROJECT's ready issues, as its app's issue list last fetched them.

PROJECT's ready issues, as its app's issue list last fetched them (each
with its :role), or `none' if it fetched none (no app, not yet, bd
failing): nothing run for it."
  (let ((data (and (agent-workspace--app project)
                   (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project)))))
    (if (or (not data) (plist-get data :error)) 'none (plist-get data :ready))))

(defun agent-workspace-issues-refresh ()
  "The issues fetched again (a fetch still running stopped first: it may hang).

The issues fetched again (a fetch still running stopped first: it may
hang), the project's issue prefix too, the app laid out again."
  (interactive)
  (let* ((app (agent-workspace--here-or-error))
         (project (agent-workspace--app-project app)))
    (agent-workspace--issues-fetch-stop (agent-workspace--issues-buffer project))
    (with-current-buffer (agent-workspace--issues-buffer project)
      ;; Its prefix too: bd rename-prefix changes it.
      (setq agent-workspace--issues-again nil
            agent-workspace--issues-prefix nil))
    (agent-workspace--issues-refresh project)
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
