;;; agent-workspace-background.el --- An agent waiting on its background work  -*- lexical-binding: t; -*-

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

;; An agent waiting on its background work.
;;
;; An agent whose turn ends with work of its own still running in the
;; background (a command, a monitor, a sub-agent: "I'll pick up from here
;; when it finishes") isn't at the desk: it waits on it, saying on what
;; ("2 commands").  It's at the desk again (or done) once none is left, and
;; working once its next turn starts: your prompt, or the task notification
;; that work sends (core.el, TURNS IT STARTS BY ITSELF).  Claude Code's
;; agents only: ACP says nothing of another's background work.
;;
;; - Its commands (Bash's run_in_background, a Monitor's script) are
;;   processes: each a shell Claude Code's Bash tool starts with its shell
;;   snapshot (zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-...), a
;;   child of its claude, itself a child of the agent's process (its ACP
;;   client's).  Its MCP servers are claude's children too, and aren't
;;   counted.  Looked for as its turn ends, then every few seconds while it
;;   waits, by pgrep, in a process of its own: a call takes 40 ms on macOS,
;;   which Emacs doesn't wait for.
;; - Its sub-agents have no process: they run inside Claude Code.  Their
;;   updates come while it rests, claude-agent-acp naming whose
;;   (parentToolUseId).  One is at work from its first update after its
;;   agent's turn's end until its tool call's last update, its agent's next
;;   turn, or `agent-workspace-quiet-turn' seconds without an update.
;;
;; Waiting, it isn't free for an issue (its loop takes none: loops.el), but
;; a message or an event reaches it as one at the desk (a prompt starts its
;; next turn).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-core)

;; session.el's and loops.el's, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--session-process "agent-workspace-session")
(declare-function agent-workspace--loop-soon "agent-workspace-loops")

;; ====== VARIABLES ======

(defconst agent-workspace--background-every 3
  "Seconds between two looks at a waiting agent's commands.")

(defconst agent-workspace--background-shell "shell-snapshots/snapshot-"
  "What the command line of a shell Claude Code's Bash tool starts holds:
the shell snapshot it sources first,
~/.claude/shell-snapshots/snapshot-zsh-1797064719417-sv0h8f.sh.")

(defconst agent-workspace--background-script
  "for p in $(pgrep -P \"$1\"); do pgrep -P \"$p\"; done"
  "A shell script printing the pids of its argument's grandchildren:
an agent's process's (its ACP client's), its claude's children.")

(defvar agent-workspace--background (make-hash-table :test #'eq :weakness 'key)
  "The agents whose background work is followed, to a plist.

The agents whose background work is followed (its look at its turn's
end running, or waiting), to a plist: :commands (how many of its
commands run), :subagents (its sub-agents at work, (ID . HEARD) each:
their tool call's id, when last heard from, a `float-time'), :after (its
state once none is left: desk or done), :said (what its words said,
last), :look (its look's process, running), :timer (its next look's).")

;; ====== WHAT IT WAITS ON ======

(defun agent-workspace--background-p (agent)
  "Non-nil if AGENT's background work is followed:
it waits on it, or its look at its turn's end runs (not free yet)."
  (and (gethash agent agent-workspace--background) t))

(defun agent-workspace--background-words (agent)
  "What AGENT waits on, in words:
\"2 commands\", \"1 sub-agent\", \"1 command, 2 sub-agents\"."
  (let* ((entry (gethash agent agent-workspace--background))
         (commands (or (plist-get entry :commands) 0))
         (subagents (length (plist-get entry :subagents))))
    (or (string-join (delq nil (list (and (> commands 0)
                                          (format "%d command%s" commands (if (= commands 1) "" "s")))
                                     (and (> subagents 0)
                                          (format "%d sub-agent%s" subagents (if (= subagents 1) "" "s")))))
                     ", ")
        "")))

(defun agent-workspace--background-pid (agent)
  "The pid of AGENT's process (its ACP client's), running, or nil."
  (when-let* ((process (agent-workspace--session-process (agent-workspace-agent-buffer agent)))
              ((process-live-p process)))
    (process-id process)))

(defun agent-workspace--background-shell-p (pid)
  "Non-nil if PID (a string, pgrep's) is a shell of Claude Code's Bash.
It runs (not a zombie), and its command line holds its shell snapshot:
not an MCP server's."
  (when-let* (((string-match-p "\\`[0-9]+\\'" pid))
              (attributes (process-attributes (string-to-number pid))))
    (and (not (member (alist-get 'state attributes) '("Z" "X")))
         (string-search agent-workspace--background-shell (or (alist-get 'args attributes) "")))))

;; ====== FOLLOWED ======

(defun agent-workspace--background-turn-end (agent)
  "AGENT's turn is over, it rests (at the desk, done):
its commands still running looked for, in the background; any, it waits
on them.  Claude Code's agents only.  Called by
`agent-workspace--turn-over'."
  (when (and (memq (agent-workspace-agent-state agent) '(desk done))
             (agent-workspace-kind-claude-code-p (agent-workspace-agent-kind agent))
             (executable-find "pgrep"))
    (agent-workspace--background-forget agent)
    (puthash agent (list :commands 0 :subagents nil) agent-workspace--background)
    (agent-workspace--background-look agent)))

(defun agent-workspace--background-look (agent)
  "AGENT's commands looked for: pgrep, in a process of its own.
Its process gone: none."
  (when-let* ((entry (gethash agent agent-workspace--background)))
    (plist-put entry :timer nil)
    (if-let* ((pid (agent-workspace--background-pid agent)))
        (let ((default-directory temporary-file-directory))
          (plist-put entry :look
                     (make-process
                      :name "agent-workspace-background"
                      :buffer (generate-new-buffer " *agent-workspace-background*")
                      :command (list "sh" "-c" agent-workspace--background-script "sh" (number-to-string pid))
                      :connection-type 'pipe
                      :noquery t
                      :sentinel (lambda (process _event)
                                  (unless (process-live-p process)
                                    (agent-workspace--background-looked agent process))))))
      (agent-workspace--background-counted agent 0))))

(defun agent-workspace--background-looked (agent process)
  "AGENT's look, PROCESS, ended: its commands counted in what it printed."
  (let ((buffer (process-buffer process)))
    (when-let* ((entry (gethash agent agent-workspace--background))
                ((eq (plist-get entry :look) process)))
      (plist-put entry :look nil)
      (agent-workspace--background-counted
       agent (seq-count #'agent-workspace--background-shell-p
                        (and (buffer-live-p buffer)
                             (with-current-buffer buffer (split-string (buffer-string)))))))
    (when (buffer-live-p buffer)
      (kill-buffer buffer))))

(defun agent-workspace--background-counted (agent commands)
  "AGENT's COMMANDS counted (how many of them run).
It waits while any of them or of its sub-agents is at work."
  (when-let* ((entry (gethash agent agent-workspace--background)))
    (plist-put entry :commands commands)
    (agent-workspace--background-update agent)))

(defun agent-workspace--background-subagent (agent event)
  "The id of AGENT's sub-agent EVENT, an update of its session, is of.

The id of AGENT's sub-agent EVENT, an update of its session, is of (its
tool call's: claude-agent-acp's parentToolUseId), or nil.  An update of
a followed sub-agent's tool call itself (its end) needn't name it."
  (let ((data (alist-get :data event)))
    (or (alist-get 'parentToolUseId (alist-get 'claudeCode (alist-get :meta data)))
        (when-let* ((id (alist-get :tool-call-id data))
                    ((assoc id (plist-get (gethash agent agent-workspace--background) :subagents))))
          id))))

(defun agent-workspace--background-heard (agent event)
  "AGENT's session sent EVENT (an update), as it rests.

AGENT's session sent EVENT (an update), as it rests (at the desk, done,
napping, waiting), not late after its turn's end: one of its sub-agents'
\(`agent-workspace--background-subagent'), it waits on it, until its
tool call's last update (completed, failed).  Non-nil if EVENT is a
sub-agent's: not its agent at work.  Claude Code's agents only."
  (when-let* (((agent-workspace-kind-claude-code-p (agent-workspace-agent-kind agent)))
              ((memq (agent-workspace-agent-state agent) '(desk done nap waiting)))
              ((>= (- (float-time) (gethash agent agent-workspace--turn-ends 0))
                   agent-workspace--turn-late))
              (id (agent-workspace--background-subagent agent event)))
    (let* ((entry (or (gethash agent agent-workspace--background)
                      (puthash agent (list :commands 0 :subagents nil) agent-workspace--background)))
           (data (alist-get :data event))
           (over (and (equal (alist-get :tool-call-id data) id)
                      (member (alist-get :status (alist-get :tool-call data)) '("completed" "failed"))))
           (others (seq-remove (lambda (subagent) (equal (car subagent) id)) (plist-get entry :subagents))))
      (plist-put entry :subagents (if over others (cons (cons id (float-time)) others)))
      (agent-workspace--background-update agent)
      t)))

(defun agent-workspace--background-update (agent)
  "AGENT's background work as now known.

AGENT's background work as now known (its sub-agents quiet
`agent-workspace-quiet-turn' seconds no longer at work): at rest with
some of it at work, it waits on it, looked at again in a few seconds;
waiting, said again if its counts changed; none left, no longer
followed, and back at the desk (or done, if you haven't looked since its
turn's end).  Its look at its turn's end finding none: its loop looks for
its next issue (it waited for that look)."
  (when-let* ((entry (gethash agent agent-workspace--background)))
    (plist-put entry :subagents
               (seq-filter (lambda (subagent) (< (- (float-time) (cdr subagent)) agent-workspace-quiet-turn))
                           (plist-get entry :subagents)))
    (let ((state (agent-workspace-agent-state agent))
          (words (agent-workspace--background-words agent)))
      (cond
       ((and (string-empty-p words) (eq state 'waiting))
        (agent-workspace--background-forget agent)
        (agent-workspace--set-state agent (or (plist-get entry :after) 'desk)))
       ((string-empty-p words)
        (agent-workspace--background-forget agent)
        (when (and (agent-workspace-agent-loop agent) (memq state '(desk done)))
          (agent-workspace--loop-soon agent)))
       ((eq state 'waiting)
        (unless (equal words (plist-get entry :said))
          (plist-put entry :said words)
          (agent-workspace--changed agent 'state))
        (agent-workspace--background-soon agent))
       ((memq state '(desk done nap))
        (plist-put entry :after (if (eq state 'done) 'done 'desk))
        (plist-put entry :said words)
        (agent-workspace--set-state agent 'waiting)
        (agent-workspace--background-soon agent))
       (t (agent-workspace--background-forget agent))))))

(defun agent-workspace--background-soon (agent)
  "AGENT's background work looked at again in a few seconds.

AGENT's background work looked at again in
`agent-workspace--background-every' seconds, unless a look is running
or to come."
  (when-let* ((entry (gethash agent agent-workspace--background))
              ((not (or (plist-get entry :look) (plist-get entry :timer)))))
    (plist-put entry :timer (run-at-time agent-workspace--background-every nil
                                         #'agent-workspace--background-look agent))))

(defun agent-workspace--background-forget (agent)
  "AGENT's background work no longer followed: its look stopped."
  (when-let* ((entry (gethash agent agent-workspace--background)))
    (remhash agent agent-workspace--background)
    (when-let* ((timer (plist-get entry :timer)))
      (cancel-timer timer))
    (when-let* ((look (plist-get entry :look)))
      (delete-process look))))

(defun agent-workspace--background-seen (agent)
  "You looked at AGENT, waiting: once none of its work is left, at the desk."
  (when-let* ((entry (gethash agent agent-workspace--background)))
    (plist-put entry :after 'desk)))

(defun agent-workspace--background-state-h (agent _old new)
  "AGENT now in NEW: no longer at rest, its background work not followed.

AGENT now in NEW: no longer at rest (working, its hand raised, stuck,
asleep...), its background work no longer followed (its next turn's end
looks again).  In `agent-workspace-state-change-functions'."
  (unless (memq new '(desk done nap waiting))
    (agent-workspace--background-forget agent)))

(provide 'agent-workspace-background)

;;; agent-workspace-background.el ends here
