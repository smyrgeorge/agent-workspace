;;; agent-workspace-request.el --- The shell's way in: bin/agent-workspace  -*- lexical-binding: t; -*-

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

;; The shell's way in: bin/agent-workspace.
;;
;; bin/agent-workspace writes its request in a folder of its own (`request':
;; its operation, then the shell's folder; `payload': JSON) and has Emacs
;; answer it (emacsclient: `agent-workspace-request'), the reply JSON in
;; `reply'.  For your scripts: an agent made from the shell.
;;
;;   new  {"role": "builder", "name": "ada", "prompt": "..."}  (name, prompt:
;;        optional) -> {"ok": true, "name", "role", "worktree", "branch",
;;        "state"}; "once": true too: made for one job, its prompt
;;        (required), its maker the agent that asked (once.el)
;;   done {"result": "..."} -> {"ok": true, "name", "to" (its maker, or
;;        null: the Activity panel)}: the job of the one-job agent whose
;;        session sent it, done; from anywhere else, refused
;;   crew {"name": "full"} -> {"ok": true, "made": [{"name", "role",
;;        "worktree", "branch", "state"}...]}: what the crew lacks of the
;;        crew file full made (crews.el), none if it lacks nothing; those not
;;        made (their worktree), "failed": [{"role", "error"}...] too.  An
;;        unknown crew: {"ok": false, "error"} naming the crews there are
;;   crew-save {} -> {"ok": true, "file", "agents": ["ada"...], "keys":
;;        ["agents", "favourites", "layout", "settings"], "changed"}: the
;;        crew as it is saved as the project's, in .agent-workspace/crew.json
;;        (saved.el), for you to commit; "changed" false if it held it
;;        already.  Refused while no crew runs
;;   send {"to": "ada" | "#builder" | "#all", "from": "ci", "text": "...",
;;        "steer": true} (from: optional, "shell"; steer: optional, into the
;;        turn its agent works on) -> {"ok": true, "events": [{"id", "to",
;;        "state": "queued" | "delivered" | "steered"}]} (inbox.el); with "agent": "ada"
;;        (from her shell, AGENT_WORKSPACE_AGENT, no from): her message
;;        (messages.el), its state "waiting" too, for your OK.  Refused
;;        ({"ok": false, "error"}) while events from outside are off
;;        (`agent-workspace-outside-events'), or for an agent's message,
;;        while agents may not talk (`agent-workspace-agents-talk')
;;
;; The crew seen, then run, as you do in the app:
;;
;;   status {} -> {"ok": true, "project", "agents": [{"name", "role",
;;        "state", "words" (as its bar says them), "time" (its turn's),
;;        "loop", "pinned", "issue", "issue_title", "branch", "worktree",
;;        "repositories" ([{"name", "repository", "worktree", "branch"}...]:
;;        its worktrees of other repositories), "changed" (its files),
;;        "asking" ({"kind", "title", "words"}: its raised hand), "events"
;;        (waiting for it)}...], "conflicts": [{"file",
;;        "agents"}...] (the minimap's ⚠), "offers": [{"issue", "title",
;;        "to", "role"}...] (the room's, still standing), "talk", "pause"
;;        (null: not paused, else as pause's reply), "scaling" ({"on": false},
;;        or {"on": true, "stopped" (why it does nothing now), "agents",
;;        "max_agents", "roles": [{"role", "scales", "action" (add, wake,
;;        remove, stay), "why", "agent", "may_leave", "until", "limit",
;;        "limit_why", "min", "max", "add_after_minutes",
;;        "down_to_one_after_minutes", "down_to_zero_after_minutes"}...]},
;;        every role: scaling-act.el)}
;;   flows {"name": "ticket"} (name: optional, all without) -> {"ok": true,
;;        "project", "flows": [{"name", "description", "steps": [{"name",
;;        "role" ("user": yours), "workflow", "start" (null, or how a new
;;        issue is filed there: {"labels", "role_labels", "status"})}...]}
;;        ...], "why" (none: why, in words), "problems" (its flow files',
;;        in words)} (flows.el); from any agent's session, without asking
;;        (session.el)
;;   flows {"name": "draft"} -> {"ok": true, "project", "starters" (the
;;        starter flows that are the crew's already, by name), "drafts":
;;        [{"name", "file", "text"}...], "roles": [{"name", "file",
;;        "origin"}...], "unsettled" (what the roles' keys don't say, in
;;        words)} (flow-draft.el)
;;   monitors {} -> {"ok": true, "project", "monitors": [{"name", "file",
;;        "origin" (starter, project, local), "from" (in words: "starter,
;;        :when changed by project"), "layers" ([{"origin", "file", "how"
;;        (null, replaces, extends, off), "keys"}...]: its files), "off"
;;        (the file that turned it off), "status" (on, off, paused,
;;        untrusted, refused), "why" (not on), "trusted",
;;        "paused", "when", "do", "then" (in words), "tries", "cooldown",
;;        "last" ({"time", "agent", "issue", "event", "try", "did",
;;        "outcome", "error"}: its last firing), "next" (when it next fires,
;;        seconds since the epoch), "warnings", "temporary", "ends" (in
;;        words: "once, until 18:30"), "until" (seconds since the epoch),
;;        "made_by"}...] (monitors.el)
;;   monitor {"action": "add", "name": "wait-barbara", "when": "agent-rest
;;        barbara", "send": "...", "to": "ada" | "#builder", "once": true,
;;        "for": 30, "until": "18:30"} (or "tell_user": "..." for send; once,
;;        for, until: at least one) -> {"ok": true, "monitor": {...}, as
;;        monitors says it}: a temporary monitor, made as its maker's (the
;;        agent's, or the shell's).  "when": every MINUTES, daily HH:MM,
;;        stalled MINUTES, hand MINUTES, stuck, issue-closed ID, agent-rest
;;        NAME, check MINUTES COMMAND; a check only from a lead or the shell;
;;        "until": HH:MM, a date (its end), or a date and a time.
;;        {"action": "remove", "name": "wait-barbara"} -> {"ok": true,
;;        "name", "removed": true}: by its maker, a lead or the shell
;;   give {"issue": "proj-a1b", "to": "grace"} -> {"ok": true, "name", ...,
;;        "issue", "prompt": "sent" | "queued"}: as t does
;;        (`agent-workspace-give-issue')
;;   wake {"name": "linus"}, sleep {"name": "linus"} -> {"ok": true, "name",
;;        ...}: as Z does
;;   loop {"name": "linus", "on": true} -> {"ok": true, "name", ..., "loop"}:
;;        as L does (`agent-workspace-loop-set')
;;   pin {"name": "linus", "on": true} -> {"ok": true, "name", ..., "pinned"}:
;;        as p does (`agent-workspace-pin')
;;   pause {"now": true} -> {"ok": true, "pause": {"state": "pausing" |
;;        "paused", "since" (seconds since the epoch), "finishing": [names]}}:
;;        as gp does, gP with "now" (not asked), `agent-workspace-crew-pause'
;;   resume {} -> {"ok": true, "woken": [names]}: as go does
;;   suite {} -> {"ok": true, "max": 2}: the most test suites its agents run
;;        at once (scaling.el), as it asks.  The script does the rest,
;;        the places files of its own: a suite waits, and gives its place
;;        back, without Emacs too
;;
;; Each may name its project: "project": "~/src/demo" in its payload
;; (--project DIR), a folder in it (an agent's worktree too), relative to
;; the shell's folder, instead of the shell's folder.  Its reply then says
;; the project it used, "project", after "ok".  A folder whose project can
;; have no crew: "No crew here (/home/you/notes): not a git repository...".
;;
;; give, wake, sleep, loop, pin, pause and resume come with "agent" too: from
;; an agent's shell (AGENT_WORKSPACE_AGENT), its name, and they're refused unless its role
;; leads (leads: true, roles.el); from yours or a script's, none, and they
;; all work.  Each said in the room, by who did it: "linus woke ken", "shell
;; gave proj-a1b to grace".  new, crew and crew-save alike, but new with
;; "once": an agent whose role names that role (spawns: roles.el) may, within
;; its limits (once.el, WHO MAKES ONE).  An agent made for one job makes none.
;;
;; WHO ASKS
;; Not what its shell says (AGENT_WORKSPACE_AGENT can be unset or changed)
;; but where a request comes from: the script sends its process's id, and
;; the agent whose session's process is one of its ancestors sent it (a
;; command its session ran), whatever its shell says.  None: yours, or a
;; script's (your terminal in an agent's worktree too), its shell's word
;; taken.  An agent's send is its message, never an event --from a source
;; (no way round the crew's switch, a thread stopped, its limit).

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace-crew-make "agent-workspace-crews")
(declare-function agent-workspace-crew-save-project "agent-workspace-saved")
(declare-function agent-workspace-no-crew-reason "agent-workspace-worktree")
(declare-function agent-workspace--held "agent-workspace-worktree")
(declare-function agent-workspace-agent-repositories "agent-workspace-repositories")
(declare-function agent-workspace-pool-name "agent-workspace-new")
(declare-function agent-workspace-once-done "agent-workspace-once")
(declare-function agent-workspace--once-check-maker "agent-workspace-once")
(declare-function agent-workspace--once-refuse-maker "agent-workspace-once")
(declare-function agent-workspace-once-maker-name "agent-workspace-once")
(declare-function agent-workspace-once-p "agent-workspace-once")
(declare-function agent-workspace-scaled-p "agent-workspace-scaling")
(declare-function agent-workspace--pause-slept-p "agent-workspace-pause")
(declare-function agent-workspace-crew-pause-state "agent-workspace-pause")
(declare-function agent-workspace-crew-pause "agent-workspace-pause")
(declare-function agent-workspace-crew-resume "agent-workspace-pause")

(declare-function agent-workspace-inbox-add "agent-workspace-inbox")
(declare-function agent-workspace-inbox-count "agent-workspace-inbox")
(declare-function agent-workspace-message-send "agent-workspace-messages")
(declare-function agent-workspace-talk-mode "agent-workspace-messages")
(declare-function agent-workspace--ordered "agent-workspace-app")
(declare-function agent-workspace-state-words "agent-workspace-look")
(declare-function agent-workspace-time "agent-workspace-look")
(declare-function agent-workspace-activity "agent-workspace-activity")
(declare-function agent-workspace-conflicts "agent-workspace-activity")
(declare-function agent-workspace--issues-data "agent-workspace-handover")
(declare-function agent-workspace--still-ready "agent-workspace-handover")
(declare-function agent-workspace--bd-now "agent-workspace-issues")
(declare-function agent-workspace--bd-why "agent-workspace-issues")
(declare-function agent-workspace-give-issue "agent-workspace-issues")
(declare-function agent-workspace-loop-set "agent-workspace-loops")
(declare-function agent-workspace-pin "agent-workspace-pins")
(declare-function agent-workspace-pinned-p "agent-workspace-pins")
(declare-function agent-workspace-scaling-options "agent-workspace-scaling")
(declare-function agent-workspace--scaling-status "agent-workspace-scaling-act")
(declare-function agent-workspace-flow-draft "agent-workspace-flow-draft")
(declare-function agent-workspace-flow-problems "agent-workspace-flows")
(declare-function agent-workspace-flow-starts "agent-workspace-flows")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-flows-why-none "agent-workspace-flows")
(declare-function agent-workspace-monitors "agent-workspace-monitors")
(declare-function agent-workspace-monitor-add "agent-workspace-monitors")
(declare-function agent-workspace-monitor-remove "agent-workspace-monitors")
(declare-function agent-workspace--monitor-read "agent-workspace-monitors")
(declare-function agent-workspace--monitor-time "agent-workspace-monitors")
(declare-function agent-workspace--monitor-time-of-day "agent-workspace-monitors")
(declare-function agent-workspace--monitor-next-time-of-day "agent-workspace-monitors")
(defvar agent-workspace-flows-directory)
(defvar agent-workspace--monitors-local-directory)
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace--room-redraw-soon "agent-workspace-room")
(defvar agent-workspace--offered)
(declare-function agent-workspace--ready-given "agent-workspace-handover")
(declare-function agent-workspace--session-process "agent-workspace-session")

;; ====== WHO ASKS ======

(defvar agent-workspace--request-from nil
  "While a request is answered:
the agent whose session sent it (`agent-workspace--request-caller'), or
nil (your shell, a script).")

(defun agent-workspace--pid-ancestors (pid)
  "PID and its ancestors' ids, itself first (at most 64)."
  (let ((pids nil))
    (while (and (natnump pid) (> pid 1) (not (memq pid pids)) (< (length pids) 64))
      (push pid pids)
      (setq pid (alist-get 'ppid (condition-case nil (process-attributes pid) (error nil)))))
    (nreverse pids)))

(defun agent-workspace--agent-pid (agent)
  "The id of AGENT's session's process (its ACP client's), or nil."
  (when-let* ((process (agent-workspace--session-process (agent-workspace-agent-buffer agent)))
              ((process-live-p process)))
    (process-id process)))

(defun agent-workspace--request-caller (pid)
  "The agent whose session ran the command that sent a request (see WHO ASKS):
of every crew's, the one whose session's process is an ancestor of PID
\(the script's); nil if none."
  (when-let* ((ancestors (and pid (agent-workspace--pid-ancestors pid))))
    (seq-find (lambda (agent) (memq (agent-workspace--agent-pid agent) ancestors))
              (apply #'append (mapcar #'agent-workspace-agents (agent-workspace-crews))))))

(defun agent-workspace--request-new (directory payload)
  "Make an agent in DIRECTORY's project, as PAYLOAD (a plist) says:
the reply, a plist."
  (let* ((default-directory (file-name-as-directory directory))
         (project (or (agent-workspace-project)
                      (user-error "No crew here: %s" (agent-workspace-no-crew-reason))))
         (role (plist-get payload :role))
         (name (plist-get payload :name))
         (prompt (plist-get payload :prompt))
         (once (eq (plist-get payload :once) t))
         (maker (agent-workspace--request-asker project payload)))
    (when maker
      (agent-workspace--once-check-maker maker role once))
    (unless (stringp role)
      (user-error "new: Which role? --role ROLE"))
    (when (and once (not (and (stringp prompt) (not (string-empty-p (string-trim prompt))))))
      (user-error "%s" "new: --once needs --prompt TEXT: the one job it's made for"))
    (let ((agent (agent-workspace-create
                  :project project :role role
                  :name (if (and (stringp name) (not (string-empty-p name)))
                            name
                          (agent-workspace-pool-name project role))
                  :prompt (and (stringp prompt) (not (string-empty-p prompt)) prompt)
                  :once once
                  :maker (and once maker))))
      (cons :ok (cons t (agent-workspace--request-agent agent))))))

(defun agent-workspace--request-done (payload)
  "The job of the agent whose session asks, done, as PAYLOAD (a plist) says.
Its :result given (`agent-workspace-once-done').  The agent is told by
where the request comes from alone, never by its shell's word.  The
reply, a plist."
  (let ((agent (or agent-workspace--request-from
                   (user-error "%s" "done: only from the session of an agent made for one job (new --once)"))))
    (list :ok t
          :name (agent-workspace-agent-name agent)
          :to (agent-workspace--request-or-null
               (agent-workspace-once-done agent (plist-get payload :result))))))

(defun agent-workspace--request-agent (agent)
  "AGENT as a reply says it: a plist."
  (list :name (agent-workspace-agent-name agent)
        :role (agent-workspace-agent-role agent)
        :worktree (agent-workspace--request-or-null
                   (and (agent-workspace-agent-worktree agent)
                        (directory-file-name (agent-workspace-agent-worktree agent))))
        ;; None checked out (a rebase, a commit): null, not {}.
        :branch (agent-workspace--request-or-null (agent-workspace-agent-branch agent))
        :state (symbol-name (agent-workspace-agent-state agent))))

(defun agent-workspace--request-crew (directory payload)
  "Make what DIRECTORY's project's crew lacks of the crew file PAYLOAD (a plist)
names: the reply, a plist."
  (let* ((default-directory (file-name-as-directory directory))
         (project (or (agent-workspace-project)
                      (user-error "No crew here: %s" (agent-workspace-no-crew-reason))))
         (name (plist-get payload :name)))
    (agent-workspace--request-actor project payload)
    (when-let* ((asker (agent-workspace--request-asker project payload)))
      (agent-workspace--once-refuse-maker asker))
    (unless (and (stringp name) (not (string-empty-p name)))
      (user-error "crew: Which one? crew NAME"))
    (pcase-let ((`(,made ,failed ,_) (agent-workspace-crew-make project name)))
      (append (list :ok t :made (vconcat (mapcar #'agent-workspace--request-agent made)))
              (and failed
                   (list :failed (vconcat (mapcar (lambda (failure) (list :role (car failure) :error (cdr failure)))
                                                  failed))))))))

(defun agent-workspace--request-crew-save (directory payload)
  "Save DIRECTORY's project's crew as the project's, as PAYLOAD (a plist) asks.
In its project crew file (`agent-workspace-crew-save-project'): the
reply, a plist."
  (let ((project (agent-workspace--request-project directory)))
    (agent-workspace--request-actor project payload)
    (let ((saved (agent-workspace-crew-save-project project)))
      (list :ok t
            :file (plist-get saved :file)
            :agents (vconcat (plist-get saved :agents))
            :keys (vconcat (plist-get saved :keys))
            :changed (if (plist-get saved :changed) t :false)))))

(defun agent-workspace--request-send (directory payload)
  "Queue an event in DIRECTORY's project, as PAYLOAD (a plist) says:
the reply, a plist."
  (let* ((default-directory (file-name-as-directory directory))
         (project (or (agent-workspace-project)
                      (user-error "No crew here: %s" (agent-workspace-no-crew-reason))))
         (to (plist-get payload :to))
         (from (plist-get payload :from))
         ;; Its session's agent, whatever its shell says; else as it says.
         (sender (or agent-workspace--request-from
                     (and (stringp (plist-get payload :agent))
                          (agent-workspace-agent (plist-get payload :agent) project)))))
    (unless (and (stringp to) (not (string-empty-p to)))
      (user-error "send: To whom? --to NAME, --to #ROLE or --to #all"))
    (when (and agent-workspace--request-from (stringp from) (not (string-empty-p from)))
      (user-error "%s" (format "send: --from is for scripts outside the agents' sessions; from %s's, a send is its message"
                               (agent-workspace-agent-name agent-workspace--request-from))))
    ;; Its message goes to its own crew: the reply would name a project it
    ;; never reached.
    (when (and agent-workspace--request-from (agent-workspace--request-named payload)
               (not (equal (agent-workspace-agent-project agent-workspace--request-from)
                           (agent-workspace--root project))))
      (user-error "%s" (format "send: from %s's session, a send is its message to its own crew; --project names another project, %s"
                               (agent-workspace-agent-name agent-workspace--request-from)
                               (directory-file-name project))))
    (list :ok t
          :events (vconcat
                   (mapcar (lambda (event)
                             (list :id (plist-get event :id) :to (plist-get event :to)
                                   :state (plist-get event :state)))
                           (if sender
                               ;; From an agent's shell: its message.
                               (agent-workspace-message-send sender to (plist-get payload :text)
                                                             (eq (plist-get payload :steer) t))
                             (agent-workspace-inbox-add project to (plist-get payload :text)
                                                        :from (if (and (stringp from) (not (string-empty-p from)))
                                                                  from
                                                                "shell")
                                                        :steer (eq (plist-get payload :steer) t))))))))

;; ====== THE CREW SEEN ======

(defun agent-workspace--request-project (directory &optional named)
  "DIRECTORY's project, its crew's: a user error if it has none.
NAMED: DIRECTORY was named with --project, and the error names it:
\"No crew here (/home/you/notes): not a git repository: ...\"."
  (let ((default-directory (file-name-as-directory directory)))
    (or (agent-workspace-project)
        (user-error "No crew here%s: %s"
                    (if named (format " (%s)" (directory-file-name directory)) "")
                    (agent-workspace-no-crew-reason)))))

(defun agent-workspace--request-named (payload)
  "The folder PAYLOAD's \"project\" names (--project DIR), or nil."
  (when-let* ((named (plist-get payload :project))
              ((stringp named))
              ((not (string-empty-p named))))
    named))

(defun agent-workspace--request-or-null (value)
  "VALUE as JSON has it: nil, null."
  (or value :null))

(defun agent-workspace--request-agent-status (agent)
  "AGENT as status says it: a plist."
  (let ((ask (agent-workspace-agent-ask agent))
        (activity (and (fboundp 'agent-workspace-activity) (agent-workspace-activity agent))))
    (list :name (agent-workspace-agent-name agent)
          :role (agent-workspace-agent-role agent)
          :state (symbol-name (agent-workspace-agent-state agent))
          :words (substring-no-properties (agent-workspace-state-words agent))
          :time (agent-workspace--request-or-null (agent-workspace-time agent))
          :loop (if (agent-workspace-agent-loop agent) t :false)
          :once (if (agent-workspace-once-p agent) t :false)
          :made_by (agent-workspace--request-or-null (agent-workspace-once-maker-name agent))
          :scaled (if (agent-workspace-scaled-p agent) t :false)
          :pinned (if (agent-workspace-pinned-p agent) t :false)
          :issue (agent-workspace--request-or-null (agent-workspace-agent-issue agent))
          :issue_title (agent-workspace--request-or-null (agent-workspace-agent-issue-title agent))
          :branch (agent-workspace--request-or-null (agent-workspace-agent-branch agent))
          :held (agent-workspace--request-or-null
                 (and (fboundp 'agent-workspace--held) (agent-workspace--held agent)))
          :worktree (agent-workspace--request-or-null
                     (and (agent-workspace-agent-worktree agent)
                          (directory-file-name (agent-workspace-agent-worktree agent))))
          :repositories (vconcat (mapcar (lambda (worktree)
                                           (list :name (plist-get worktree :name)
                                                 :repository (directory-file-name (plist-get worktree :repository))
                                                 :worktree (directory-file-name (plist-get worktree :worktree))
                                                 :branch (agent-workspace--request-or-null
                                                          (plist-get worktree :branch))))
                                         (agent-workspace-agent-repositories agent)))
          :changed (vconcat (plist-get activity :changed))
          :asking (if (and ask (eq (agent-workspace-agent-state agent) 'hand))
                      (list :kind (symbol-name (plist-get ask :kind))
                            :title (agent-workspace--request-or-null (plist-get ask :title))
                            :words (agent-workspace--ask-text ask))
                    :null)
          :events (if (fboundp 'agent-workspace-inbox-count) (agent-workspace-inbox-count agent) 0))))

(defun agent-workspace--request-offers (project)
  "PROJECT's room's offers still standing.

PROJECT's room's offers still standing (their buttons shown: the issue
still ready for the role it was offered for, its agent in the crew), the
oldest first: plists."
  (let (offers)
    ;; The latest first: pushed, the oldest first.
    (pcase-dolist (`((,id ,role ,_) . ,name)
                   (and (boundp 'agent-workspace--offered)
                        (gethash (agent-workspace--root project) agent-workspace--offered)))
      (when-let* ((issue (agent-workspace--still-ready project id name))
                  ((equal (plist-get issue :role) role))
                  ((agent-workspace-agent name project)))
        (push (list :issue id :title (agent-workspace--request-or-null (plist-get issue :title))
                    :to name :role (agent-workspace--request-or-null role))
              offers)))
    offers))

(defun agent-workspace--request-scaling-role (role)
  "ROLE, one of `agent-workspace--scaling-status', as status says it: a plist."
  (let ((or-null (lambda (key) (agent-workspace--request-or-null (plist-get role key))))
        (until (plist-get role :until)))
    (list :role (plist-get role :role)
          :scales (if (plist-get role :scales) t :false)
          :action (symbol-name (plist-get role :action))
          :why (plist-get role :why)
          :agent (funcall or-null :agent)
          :may_leave (vconcat (plist-get role :may-leave))
          ;; t: it waits, nobody knows until when.
          :until (if (numberp until) (round until) :null)
          :limit (if-let* ((limit (plist-get role :limit)))
                     (string-replace "-" "_" (symbol-name limit))
                   :null)
          :limit_why (funcall or-null :held)
          :min (funcall or-null :min)
          :max (funcall or-null :max)
          :add_after_minutes (funcall or-null :add-after-minutes)
          :down_to_one_after_minutes (funcall or-null :down-to-one-after-minutes)
          :down_to_zero_after_minutes (funcall or-null :down-to-zero-after-minutes))))

(defun agent-workspace--request-scaling (project)
  "PROJECT's scaling as status says it, a plist; off, that alone."
  (if-let* ((scaling (agent-workspace--scaling-status project)))
      (list :on t
            :stopped (agent-workspace--request-or-null (plist-get scaling :stopped))
            :agents (plist-get scaling :agents)
            :max_agents (plist-get scaling :max-agents)
            :roles (vconcat (mapcar #'agent-workspace--request-scaling-role (plist-get scaling :roles))))
    (list :on :false)))

(defun agent-workspace--request-status (directory)
  "DIRECTORY's project's crew as it is: the reply, a plist."
  (let ((project (agent-workspace--request-project directory)))
    (list :ok t
          :project (directory-file-name project)
          :agents (vconcat (mapcar #'agent-workspace--request-agent-status
                                   (if (fboundp 'agent-workspace--ordered)
                                       (agent-workspace--ordered project)
                                     (agent-workspace-agents project))))
          :conflicts (vconcat (mapcar (lambda (conflict)
                                        (list :file (car conflict)
                                              :agents (vconcat (mapcar #'agent-workspace-agent-name (cdr conflict)))))
                                      (agent-workspace-conflicts project)))
          :offers (vconcat (agent-workspace--request-offers project))
          :talk (symbol-name (agent-workspace-talk-mode project))
          :pause (agent-workspace--request-pause-state project)
          :scaling (agent-workspace--request-scaling project))))

;; ====== ITS FLOWS ======

(defun agent-workspace--request-flow (project flow)
  "PROJECT's FLOW, a plist, as flows says it: a plist."
  (let ((starts (agent-workspace-flow-starts project (plist-get flow :name))))
    (list :name (plist-get flow :name)
          :description (agent-workspace--request-or-null (plist-get flow :description))
          :steps (vconcat
                  (mapcar (pcase-lambda (`(,job . ,spec))
                            (let ((start (cdr (assoc job starts))))
                              (list :name job
                                    :role (agent-workspace--request-or-null (plist-get spec :role))
                                    :workflow (agent-workspace--request-or-null (plist-get spec :workflow))
                                    :start (if start
                                               (list :labels (vconcat (plist-get start :labels))
                                                     :role_labels (vconcat (plist-get start :role-labels))
                                                     :status (plist-get start :status))
                                             :null))))
                          (plist-get flow :jobs))))))

(defun agent-workspace--request-flow-draft (project)
  "The flows drafted from PROJECT's crew: flows draft's reply, a plist."
  (let ((draft (agent-workspace-flow-draft project)))
    (list :ok t
          :project (directory-file-name project)
          :starters (vconcat (plist-get draft :starters))
          :drafts (vconcat (mapcar (pcase-lambda (`(,name . ,text))
                                     (list :name name
                                           :file (concat agent-workspace-flows-directory name ".yml")
                                           :text text))
                                   (plist-get draft :drafts)))
          :roles (vconcat (mapcar (lambda (role)
                                    (list :name (plist-get role :name)
                                          :file (plist-get role :file)
                                          :origin (symbol-name (plist-get role :origin))))
                                  (plist-get draft :roles)))
          :unsettled (vconcat (plist-get draft :unsettled)))))

(defun agent-workspace--request-flows (directory payload)
  "DIRECTORY's project's flows, or the one PAYLOAD (a plist) names.
The reply, a plist.  A project without flows: none, and why, whatever
PAYLOAD names; one there isn't among some: a user error."
  (let* ((project (agent-workspace--request-project directory))
         (flows (agent-workspace-flows project))
         (name (plist-get payload :name)))
    (when (and flows (stringp name) (not (string-empty-p name)))
      (setq flows (list (or (assoc name flows)
                            (user-error "No flow %s here; flows: %s" name (string-join (mapcar #'car flows) ", "))))))
    (list :ok t
          :project (directory-file-name project)
          :flows (vconcat (mapcar (lambda (flow) (agent-workspace--request-flow project (cdr flow))) flows))
          :why (agent-workspace--request-or-null (agent-workspace-flows-why-none project))
          :problems (vconcat (mapcar #'cadr (agent-workspace-flow-problems project))))))

;; ====== ITS MONITORS ======

(defun agent-workspace--request-monitor (monitor)
  "MONITOR's status (`agent-workspace-monitors'') as monitors says it: a plist.
Its words as the room says them; its times in seconds since the epoch."
  (let ((last (plist-get monitor :last))
        (next (plist-get monitor :next)))
    (list :name (plist-get monitor :name)
          :file (plist-get monitor :file)
          :origin (symbol-name (plist-get monitor :origin))
          :from (plist-get monitor :origin-text)
          :layers (vconcat (mapcar (lambda (layer)
                                     (list :origin (symbol-name (plist-get layer :origin))
                                           :file (plist-get layer :file)
                                           :how (if-let* ((how (plist-get layer :how))) (symbol-name how) :null)
                                           :keys (vconcat (mapcar (lambda (key) (substring (symbol-name key) 1))
                                                                  (plist-get layer :keys)))))
                                   (plist-get monitor :layers)))
          :off (agent-workspace--request-or-null (plist-get monitor :off))
          :status (symbol-name (plist-get monitor :status))
          :why (agent-workspace--request-or-null (plist-get monitor :why))
          :trusted (if (plist-get monitor :trusted) t :false)
          :paused (if (plist-get monitor :paused) t :false)
          :when (plist-get monitor :when-text)
          :do (plist-get monitor :do-text)
          :then (if (plist-get monitor :then) "tell you" :null)
          :tries (plist-get monitor :tries)
          :cooldown (plist-get monitor :cooldown)
          :last (if last
                    (cl-loop for key in '(:time :agent :issue :event :try :did :outcome :error)
                             for value = (plist-get last key)
                             append (list key (cond ((null value) :null)
                                                    ((and (symbolp value) (not (eq value t))) (symbol-name value))
                                                    (t value))))
                  :null)
          :next (if next (round next) :null)
          :warnings (vconcat (plist-get monitor :warnings))
          :temporary (if (plist-get monitor :temporary) t :false)
          :ends (agent-workspace--request-or-null (plist-get monitor :ends-text))
          :until (if (plist-get monitor :until) (round (plist-get monitor :until)) :null)
          :made_by (agent-workspace--request-or-null (plist-get monitor :made-by)))))

(defun agent-workspace--request-monitors (directory)
  "DIRECTORY's project's monitors as they are: the reply, a plist."
  (let ((project (agent-workspace--request-project directory)))
    (list :ok t
          :project (directory-file-name project)
          :monitors (vconcat (mapcar #'agent-workspace--request-monitor (agent-workspace-monitors project))))))

;; ====== A TEMPORARY MONITOR ======

(defun agent-workspace--request-maker (project payload)
  "Who asks, of PROJECT: an agent, or nil.
Who makes or removes a temporary monitor.
The agent whose session sent the request, else the one PAYLOAD's :agent
names (its shell's word); nil: your shell, a script.  A user error if it
names no agent of the crew."
  (let ((name (if agent-workspace--request-from
                  (agent-workspace-agent-name agent-workspace--request-from)
                (plist-get payload :agent))))
    (when (and (stringp name) (not (string-empty-p name)))
      (or (if agent-workspace--request-from
              (and (equal (agent-workspace-agent-project agent-workspace--request-from)
                          (agent-workspace--root project))
                   agent-workspace--request-from)
            (agent-workspace-agent name project))
          (user-error "%s" (format "%s isn't in this crew" name))))))

(defun agent-workspace--request-monitor-when (text)
  "TEXT, monitor add's \"when\", as a monitor's :when.
\"agent-rest barbara\": (:agent-rest \"barbara\"); \"check 5 make test\":
\(:check \"make test\" :every 5).  A user error saying what it takes."
  (let* ((text (string-trim (or text "")))
         (words (split-string text "[ \t]+" t))
         (arg (cadr words))
         (minutes (and arg (string-match-p "\\`[0-9]+\\'" arg) (string-to-number arg)))
         (one (= (length words) 2)))
    (or (pcase (car words)
          ("every" (and minutes one (list :every minutes)))
          ("daily" (and one (list :daily arg)))
          ("stalled" (and minutes one (list :stalled minutes)))
          ("hand" (and minutes one (list :hand minutes)))
          ("stuck" (and (= (length words) 1) (list :stuck)))
          ("issue-closed" (and one (list :issue-closed arg)))
          ("agent-rest" (and one (list :agent-rest arg)))
          ("check" (and minutes
                        (string-match "\\`check[ \t]+[0-9]+[ \t]+\\(\\(?:.\\|\n\\)+\\)\\'" text)
                        (list :check (match-string 1 text) :every minutes))))
        (user-error "%s" (format "monitor add --when: every MINUTES, daily HH:MM, stalled MINUTES, hand MINUTES, stuck, issue-closed ID, agent-rest NAME or check MINUTES COMMAND, not \"%s\"" text)))))

(defun agent-workspace--request-monitor-until (text now)
  "TEXT, monitor add's \"until\", as a `float-time' after NOW.
\"18:30\": the next 18:30; \"2026-12-20\": that day's end; \"2026-12-20
18:30\" (or a T between).  A user error if it's none of them."
  (cond ((agent-workspace--monitor-time-of-day text)
         (agent-workspace--monitor-next-time-of-day text now))
        ((string-match "\\`\\([0-9]\\{4\\}\\)-\\([0-9][0-9]\\)-\\([0-9][0-9]\\)\\'" text)
         (float-time (encode-time (list 0 0 0 (1+ (string-to-number (match-string 3 text)))
                                        (string-to-number (match-string 2 text))
                                        (string-to-number (match-string 1 text)) nil -1 nil))))
        ((when-let* (((string-match "\\`\\([0-9]\\{4\\}-[0-9][0-9]-[0-9][0-9]\\)[ T]\\([0-9]?[0-9]:[0-5][0-9]\\)\\'"
                                    text))
                     (day (match-string 1 text))
                     ;; Its own match: the day taken first.
                     (time (agent-workspace--monitor-time-of-day (match-string 2 text))))
           (agent-workspace--monitor-time (format "%sT%02d:%02d:00" day (car time) (cdr time)))))
        (t (user-error "%s" (format "monitor add --until: HH:MM, a date (2026-12-20) or both (2026-12-20 18:30), not \"%s\"" text)))))

(defun agent-workspace--request-monitor-add (directory payload)
  "A temporary monitor made in DIRECTORY's project, as PAYLOAD says.
Its maker the agent that asked (`agent-workspace--request-maker'), else
the shell: a check only from a lead or the shell; an agent's message to
an agent or a role, never #all.  The reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (maker (agent-workspace--request-maker project payload))
         (now (float-time))
         (when (agent-workspace--request-monitor-when (plist-get payload :when)))
         (send (plist-get payload :send))
         (tell (plist-get payload :tell_user))
         (to (and (stringp (plist-get payload :to)) (not (string-empty-p (plist-get payload :to)))
                  (plist-get payload :to)))
         (minutes (plist-get payload :for))
         (until (plist-get payload :until)))
    (unless (and (stringp (plist-get payload :name)) (not (string-empty-p (plist-get payload :name))))
      (user-error "%s" "monitor add: its name? --name NAME"))
    (when (and maker (eq (car when) :check) (not (plist-get (agent-workspace-role maker) :leads)))
      (user-error "%s" (format "only a lead or your shell makes a monitor with a check: %s's role, %s, doesn't lead"
                               (agent-workspace-agent-name maker) (agent-workspace-agent-role maker))))
    (when (and send tell) (user-error "%s" "monitor add: --send or --tell-user, not both"))
    (unless (or send tell)
      (user-error "%s" "monitor add: what does it do? --send TEXT [--to NAME|#ROLE], or --tell-user TEXT"))
    (when (and tell to) (user-error "%s" "monitor add: --to goes with --send"))
    (when (and maker (equal to "#all"))
      (user-error "%s" "monitor add: an agent's monitor sends to an agent or a role, not #all"))
    (when (and minutes until) (user-error "%s" "monitor add: --for or --until, not both"))
    (when (and minutes (not (and (natnump minutes) (> minutes 0))))
      (user-error "%s" "monitor add --for: minutes above 0"))
    (unless (or (eq (plist-get payload :once) t) minutes until)
      (user-error "%s" "monitor add: how does it end? --once, --for MINUTES or --until WHEN"))
    (let ((status (agent-workspace-monitor-add
                   project (plist-get payload :name)
                   :when when
                   :do (cond (tell (list :tell-user tell))
                             (to (list :send send :to to))
                             (t (list :send send)))
                   :once (eq (plist-get payload :once) t)
                   :until (cond (minutes (+ now (* 60 minutes)))
                                ((stringp until) (agent-workspace--request-monitor-until until now)))
                   :made-by (and maker (agent-workspace-agent-name maker)))))
      (list :ok t :monitor (agent-workspace--request-monitor status)))))

(defun agent-workspace--request-monitor-remove (directory payload)
  "DIRECTORY's project's temporary monitor PAYLOAD names removed.
By its maker, a lead or the shell (`agent-workspace--request-maker').  The
reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (maker (agent-workspace--request-maker project payload))
         (name (plist-get payload :name))
         (file (and (stringp name)
                    (expand-file-name (concat name ".el")
                                      (expand-file-name agent-workspace--monitors-local-directory project)))))
    (unless (and (stringp name) (not (string-empty-p name)))
      (user-error "%s" "monitor remove: which one? agent-workspace monitor remove NAME"))
    (when-let* ((maker)
                ((not (plist-get (agent-workspace-role maker) :leads)))
                ((file-exists-p file))
                (made-by (plist-get (agent-workspace--monitor-read file) :made-by))
                ((not (equal made-by (agent-workspace-agent-name maker)))))
      (user-error "%s" (format "only its maker (%s), a lead or your shell removes monitor %s" made-by name)))
    (agent-workspace-monitor-remove project name (and maker (agent-workspace-agent-name maker)))
    (list :ok t :name name :removed t)))

;; ====== THE CREW RUN ======

(defun agent-workspace--request-asker (project payload)
  "The agent of PROJECT's crew that asks, or nil: your shell, a script.
The one whose session sent the request (`agent-workspace--request-from'),
else the one PAYLOAD's :agent names (its shell's word).  A user error if
it isn't in the crew."
  (let ((name (if agent-workspace--request-from
                  (agent-workspace-agent-name agent-workspace--request-from)
                (plist-get payload :agent))))
    (when (and (stringp name) (not (string-empty-p name)))
      ;; The agent that sent it, itself: one of this crew (another
      ;; project's of the same name isn't its lead).
      (or (if agent-workspace--request-from
              (and (equal (agent-workspace-agent-project agent-workspace--request-from)
                          (agent-workspace--root project))
                   agent-workspace--request-from)
            (agent-workspace-agent name project))
          ;; "%s": its apostrophes kept straight, for scripts.
          (user-error "%s" (format "only a lead runs the crew: %s isn't in it" name))))))

(defun agent-workspace--request-actor (project payload)
  "Who runs PROJECT's crew: the agent that asks, its name, else \"shell\".
The agent as PAYLOAD and its session say (`agent-workspace--request-asker'):
a user error unless its role leads."
  (if-let* ((agent (agent-workspace--request-asker project payload)))
      (if (plist-get (agent-workspace-role agent) :leads)
          (agent-workspace-agent-name agent)
        (user-error "%s" (format "only a lead runs the crew: %s's role, %s, doesn't lead"
                                 (agent-workspace-agent-name agent) (agent-workspace-agent-role agent))))
    "shell"))

(defun agent-workspace--request-target (project payload key what)
  "The agent of PROJECT's crew PAYLOAD's KEY names:
a user error if none (WHAT: the operation, its usage)."
  (let ((name (plist-get payload key)))
    (unless (and (stringp name) (not (string-empty-p name)))
      (user-error "%s" what))
    (or (agent-workspace-agent name project)
        (user-error "No agent %s in this crew%s" name
                    (if-let* ((names (mapcar #'agent-workspace-agent-name (agent-workspace-agents project))))
                        (concat "; agents: " (string-join names ", "))
                      "")))))

(defun agent-workspace--request-said (project actor kind target text)
  "What ACTOR did to the agent TARGET, TEXT, said in PROJECT's room:
an entry of KIND."
  (when (fboundp 'agent-workspace-room-post)
    (agent-workspace-room-post project :kind kind :agent actor :to (agent-workspace-agent-name target)
                               :text text)))

(defun agent-workspace--request-issue (project actor id)
  "Issue ID of PROJECT as bd shows it (as ACTOR):
a plist, :id, :title, :type, :status.  A user error if bd doesn't know
it, it's closed, an epic, or there's no bd or Beads there."
  (let ((result (agent-workspace--bd-now project actor (list "show" id "--json"))))
    (pcase result
      ('nil (user-error "%s" (format "%s doesn't track its issues with Beads: no issue to give"
                                     (file-name-nondirectory (directory-file-name project)))))
      (`(timeout . ,_) (user-error "%s not given: bd didn't answer" id))
      (`(0 . ,output)
       (let* ((data (condition-case nil
                        (with-temp-buffer
                          (insert output)
                          (goto-char (point-min))
                          ;; Its JSON, after anything bd said on stderr.
                          (when (re-search-forward "^[[{]" nil t)
                            (json-parse-string (buffer-substring (match-beginning 0) (point-max))
                                               :object-type 'plist :array-type 'list
                                               :null-object nil :false-object nil)))
                      (error nil)))
              (issue (if (and (consp data) (not (keywordp (car data)))) (car data) data)))
         (unless (and (consp issue) (equal (plist-get issue :id) id))
           (user-error "No issue %s here" id))
         (when (equal (plist-get issue :status) "closed")
           (user-error "%s is closed" id))
         (when (equal (plist-get issue :issue_type) "epic")
           (user-error "%s is an epic: give one of its issues" id))
         (list :id id :title (plist-get issue :title) :type (plist-get issue :issue_type)
               :status (plist-get issue :status))))
      (`(,_ . ,output)
       (if (string-match-p "not found" output)
           (user-error "No issue %s here" id)
         (user-error "%s: %s" id (agent-workspace--bd-why output)))))))

(defun agent-workspace--request-give (directory payload)
  "Give an issue to an agent of DIRECTORY's project, as PAYLOAD (a plist)
says, as t does: the reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload))
         (id (plist-get payload :issue))
         (agent (agent-workspace--request-target project payload :to "give: to whom? give ISSUE --to NAME"))
         (name (agent-workspace-agent-name agent)))
    (unless (and (stringp id) (not (string-empty-p id)))
      (user-error "give: Which issue? give ISSUE --to NAME"))
    (unless (or (agent-workspace-live-p agent) (agent-workspace--pause-slept-p agent))
      (user-error "%s not given to %s: %s is %s" id name name (agent-workspace-state-text agent)))
    (let* ((issue (agent-workspace--request-issue project actor id))
           (how (agent-workspace-give-issue agent id (plist-get issue :title) (plist-get issue :type))))
      (agent-workspace--ready-given project id name)
      (agent-workspace--request-said project actor 'issue agent (format "gave %s to %s" id name))
      (append (list :ok t) (agent-workspace--request-agent agent)
              (list :issue id :prompt (if (eq how 'queued) "queued" "sent"))))))

(defun agent-workspace--request-wake (directory payload)
  "Wake an agent of DIRECTORY's project, as PAYLOAD (a plist) says.
One asleep or gone home, as Z does, or stuck: the reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload))
         (agent (agent-workspace--request-target project payload :name "wake: whom? wake NAME")))
    (agent-workspace-wake agent)
    (agent-workspace--request-said project actor 'note agent (format "woke %s" (agent-workspace-agent-name agent)))
    (cons :ok (cons t (agent-workspace--request-agent agent)))))

(defun agent-workspace--request-sleep (directory payload)
  "Put an agent of DIRECTORY's project to sleep, as PAYLOAD (a plist)
says, as Z does: the reply, a plist.  Not one that doesn't run, nor the
lead asking (its own session would end with its command)."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload))
         (agent (agent-workspace--request-target project payload :name "sleep: whom? sleep NAME"))
         (name (agent-workspace-agent-name agent)))
    (unless (agent-workspace-live-p agent)
      (user-error "%s is %s" name (agent-workspace-state-text agent)))
    (when (equal actor name)
      (user-error "%s" (format "%s can't put itself to sleep: its session would end with this command" name)))
    (agent-workspace-sleep agent)
    (agent-workspace--request-said project actor 'note agent (format "put %s to sleep" name))
    (cons :ok (cons t (agent-workspace--request-agent agent)))))

(defun agent-workspace--request-loop (directory payload)
  "Turn the loop of an agent of DIRECTORY's project on or off, as PAYLOAD.

Turn the loop of an agent of DIRECTORY's project on or off, as PAYLOAD
\(a plist, :on) says, as L does: the reply, a plist.  On for a stuck one,
its loop on already or not: started again.  Said in the room only if it
did something."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload))
         (agent (agent-workspace--request-target project payload :name "loop: whose? loop NAME on|off"))
         (name (agent-workspace-agent-name agent))
         (on (plist-get payload :on))
         (changed (not (eq (and on t) (and (agent-workspace-agent-loop agent) t)))))
    (unless (plist-member payload :on)
      (user-error "loop: On or off? loop NAME on|off"))
    (when (or changed (and on (eq (agent-workspace-agent-state agent) 'stuck)))
      (agent-workspace-loop-set agent on)
      (agent-workspace--request-said project actor 'note agent
                                     (if changed
                                         (format "turned %s's loop %s" name (if on "on" "off"))
                                       (format "started %s's loop again" name))))
    (append (list :ok t) (agent-workspace--request-agent agent)
            (list :loop (if (agent-workspace-agent-loop agent) t :false)))))

(defun agent-workspace--request-pin (directory payload)
  "Pin an agent of DIRECTORY's project or unpin it, as PAYLOAD.
As p does: PAYLOAD, a plist, its :on.  The reply, a plist.  Said in the
room only if it changed."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload))
         (agent (agent-workspace--request-target project payload :name "pin: whom? pin NAME on|off"))
         (was (agent-workspace-pinned-p agent)))
    (unless (plist-member payload :on)
      (user-error "pin: On or off? pin NAME on|off"))
    (agent-workspace-pin agent (plist-get payload :on))
    (unless (eq was (agent-workspace-pinned-p agent))
      (agent-workspace--request-said project actor 'note agent
                                     (format (if was "unpinned %s" "pinned %s") (agent-workspace-agent-name agent))))
    (append (list :ok t) (agent-workspace--request-agent agent)
            (list :pinned (if (agent-workspace-pinned-p agent) t :false)))))

(defun agent-workspace--request-pause-state (project)
  "PROJECT's crew's pause as a reply says it: a plist, or null, not paused."
  (if-let* ((state (agent-workspace-crew-pause-state project)))
      (list :state (symbol-name (plist-get state :state))
            :since (round (plist-get state :since))
            :finishing (vconcat (plist-get state :finishing)))
    :null))

(defun agent-workspace--request-pause (directory payload)
  "Pause DIRECTORY's project's crew, as PAYLOAD (a plist) asks.
Its :now: those at work interrupted.  The reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload)))
    (agent-workspace-crew-pause project :now (eq (plist-get payload :now) t) :by actor)
    (list :ok t :pause (agent-workspace--request-pause-state project))))

(defun agent-workspace--request-resume (directory payload)
  "Resume DIRECTORY's project's crew, as PAYLOAD (a plist) asks.
The reply, a plist."
  (let* ((project (agent-workspace--request-project directory))
         (actor (agent-workspace--request-actor project payload)))
    (list :ok t :woken (vconcat (agent-workspace-crew-resume project actor)))))

(defun agent-workspace--request-suite (directory)
  "How many test suites DIRECTORY's project's crew runs at once: the reply."
  (list :ok t
        :max (plist-get (agent-workspace-scaling-options (agent-workspace--request-project directory))
                        :max-test-suites)))

(defun agent-workspace-request (dir)
  "Answer bin/agent-workspace's request in DIR (see the top of this file):
its reply written to DIR/reply.  Return t."
  (let* ((lines (split-string (with-temp-buffer
                                (insert-file-contents (expand-file-name "request" dir))
                                (buffer-string))
                              "\n"))
         (op (nth 0 lines))
         (directory (nth 1 lines))
         (pid (and (nth 2 lines) (string-match-p "\\`[0-9]+\\'" (nth 2 lines)) (string-to-number (nth 2 lines))))
         (agent-workspace--request-from (condition-case nil (agent-workspace--request-caller pid) (error nil)))
         (payload-file (expand-file-name "payload" dir))
         (reply
          (condition-case err
              (let* ((payload (when (file-exists-p payload-file)
                                (with-temp-buffer
                                  (let ((coding-system-for-read 'utf-8))
                                    (insert-file-contents payload-file))
                                  (json-parse-buffer :object-type 'plist :null-object nil
                                                     :false-object nil))))
                     ;; --project DIR: that folder's project's crew, DIR
                     ;; relative to the shell's folder.
                     (project (when-let* ((named (agent-workspace--request-named payload)))
                                (agent-workspace--request-project (expand-file-name named directory) t)))
                     (directory (or project directory))
                     (reply (pcase op
                              ("new" (agent-workspace--request-new directory payload))
                              ("done" (agent-workspace--request-done payload))
                              ("crew" (agent-workspace--request-crew directory payload))
                              ("crew-save" (agent-workspace--request-crew-save directory payload))
                              ("send" (agent-workspace--request-send directory payload))
                              ("status" (agent-workspace--request-status directory))
                              ("flows" (if (equal (plist-get payload :name) "draft")
                                           (agent-workspace--request-flow-draft
                                            (agent-workspace--request-project directory))
                                         (agent-workspace--request-flows directory payload)))
                              ("monitors" (agent-workspace--request-monitors directory))
                              ("monitor" (pcase (plist-get payload :action)
                                           ("add" (agent-workspace--request-monitor-add directory payload))
                                           ("remove" (agent-workspace--request-monitor-remove directory payload))
                                           (_ (user-error "%s" "monitor: add or remove"))))
                              ("give" (agent-workspace--request-give directory payload))
                              ("wake" (agent-workspace--request-wake directory payload))
                              ("sleep" (agent-workspace--request-sleep directory payload))
                              ("loop" (agent-workspace--request-loop directory payload))
                              ("pin" (agent-workspace--request-pin directory payload))
                              ("pause" (agent-workspace--request-pause directory payload))
                              ("resume" (agent-workspace--request-resume directory payload))
                              ("suite" (agent-workspace--request-suite directory))
                              (_ (list :ok :false
                                       :error (format "unknown operation %S; operations: %s" op
                                                      "new, done, crew, crew-save, send, status, flows, monitors, monitor, give, wake, sleep, loop, pin, pause, resume, suite"))))))
                ;; Named: the reply says the project it used (status's and
                ;; monitors' say it already).
                (if (and project (eq (plist-get reply :ok) t) (not (plist-member reply :project)))
                    (append (list :ok t :project (directory-file-name project)) (cddr reply))
                  reply))
            (json-parse-error (list :ok :false :error (format "not JSON: %s" (error-message-string err))))
            (error (list :ok :false :error (error-message-string err))))))
    (let ((coding-system-for-write 'utf-8-unix))
      (with-temp-file (expand-file-name "reply" dir)
        (insert (json-serialize reply) "\n")))
    t))

(provide 'agent-workspace-request)

;;; agent-workspace-request.el ends here
