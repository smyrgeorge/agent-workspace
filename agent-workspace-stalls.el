;;; agent-workspace-stalls.el --- An agent's work stalled  -*- lexical-binding: t; -*-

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

;; An agent whose work has stopped moving, for the crew's pulse to say
;; (pulse.el) before you have to ask.
;;
;; An agent holding an issue, working on it or waiting on its background
;; work, is stalled once it shows no progress for
;; `agent-workspace-stall-minutes' minutes (20): no tool call in its
;; session (its sub-agents' updates are its session's too), no change of
;; its state, no commit on its branch (its worktree's HEAD moved: its
;; reflog's time).  Its hand raised, it waits on you: not stalled; nor at
;; the desk, done, napping, stuck, asleep or gone, nor holding no issue.
;;
;; While a command of its runs (a tool call that executes, not over yet),
;; that command says instead: stalled once it has run 3 times as long as
;; it usually takes (its median over the last 7 days, from the crew's log),
;; never under 5 minutes (the set time, if that's less); a command with no
;; history, the set time.  Its commands that took 10 seconds or more are
;; written in the crew's log (log.el) as they end, timed from their tool
;; call's first update (their permission's answer, if they asked) to its
;; last.  A command left running in the background (Claude Code's
;; run_in_background) has its tool call over at once, its time unknown:
;; it's what its agent is on while it waits on it, stalled by the set time.
;; A command that's a part of its flow's step (flow-parts.el) is written
;; there, whatever its time.
;;
;; From agent-shell's events (activity.el passes on its tool calls and
;; permissions' answers) and the agents' state changes, never polled.  The
;; pulse works the stalls out as it's drawn, and again when the next one
;; starts or a stall's minutes change (`agent-workspace--stalls-next').

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-log)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--worktree-git-path "agent-workspace-worktree")
(declare-function agent-workspace--background-words "agent-workspace-background")
(declare-function agent-workspace--flow-parts-answered "agent-workspace-flow-parts")
(declare-function agent-workspace--flow-parts-tool-call "agent-workspace-flow-parts")

;; ====== VARIABLES ======

(defcustom agent-workspace-stall-minutes 20
  "Minutes without progress after which an agent's work is stalled.

An agent holding an issue, working or waiting on its background work,
with no tool call, no sub-agent's update and no commit for so long is
stalled: the crew's pulse says so, the worst on its bar.  A command it
runs is stalled once it runs 3 times as long as it usually takes (never
under 5 minutes, or this, if less); one with no history, after this
long.  0: no stall told."
  :type 'natnum
  :group 'agent-workspace)

(defconst agent-workspace--stall-factor 3
  "How many times its usual time a command runs before it's stalled.")

(defconst agent-workspace--stall-least 300
  "The least seconds a command with a history runs before it's stalled.
`agent-workspace-stall-minutes' instead, if that's less.")

(defconst agent-workspace--stall-days 7
  "The days a command's usual time is worked out over, up to now.")

(defconst agent-workspace--stall-logged 10
  "The least seconds a command takes to be written in the crew's log.")

(defconst agent-workspace--stall-width 200
  "The characters of a command kept: to know it again, and to say it.")

(defvar agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key)
  "Each agent's progress, a plist.
:heard, when it last moved (a tool call's update, its state changed), a
`float-time'; :last, its last tool call's title; :commands, its commands
running, ((ID COMMAND START)...), the latest first, ID their tool call's,
START when they started (their permission answered); :left, the command it
left running in the background last in its turn, (COMMAND . START).")

;; ====== ITS PROGRESS ======

(defun agent-workspace--stalls-get (agent &optional now)
  "AGENT's progress (see `agent-workspace--stalls-progress').
Made the first time, as of NOW (a `float-time', default now): an agent
followed only since (this file loaded while it worked) counts from then."
  (or (gethash agent agent-workspace--stalls-progress)
      (puthash agent (list :heard (or now (float-time))) agent-workspace--stalls-progress)))

(defun agent-workspace--stall-command (tool-call)
  "What TOOL-CALL (agent-shell's) runs, to say it and know it again, or nil.
Its command (else its title), each run of blanks one space, cut to
`agent-workspace--stall-width' characters: \"tests/run.sh  all\\n\" is
\"tests/run.sh all\"."
  (when-let* ((text (or (map-elt tool-call :command) (map-elt tool-call :title)))
              ((stringp text))
              (text (string-trim (replace-regexp-in-string "[ \t\n\r]+" " " text)))
              ((not (string-empty-p text))))
    (truncate-string-to-width text agent-workspace--stall-width)))

(defun agent-workspace--stall-background-p (tool-call)
  "Non-nil if TOOL-CALL leaves its command running in the background.
Its raw input's run_in_background is true (Claude Code's Bash)."
  (let ((input (map-elt tool-call :raw-input)))
    (and (consp input) (eq (alist-get 'run_in_background input) t))))

(defun agent-workspace--stalls-tool-call (agent data &optional now)
  "AGENT's session sent a tool call's update, DATA (agent-shell's): progress.

AGENT's session sent a tool call's update, DATA (agent-shell's :data, its
:tool-call-id and :tool-call), at NOW (a `float-time', default now):
progress, its title its last.  Its commands followed: one that executes
runs from its first update to its last (completed, failed), its command
the latest it was given, then is written in the crew's log if it took
`agent-workspace--stall-logged' seconds or more; one left running in the
background is what it's on while it waits.  Called by activity.el, for
any tool call's update."
  (let* ((now (or now (float-time)))
         (progress (agent-workspace--stalls-get agent now))
         (tool-call (alist-get :tool-call data))
         (title (map-elt tool-call :title)))
    (setq progress (plist-put progress :heard now))
    (when (stringp title)
      (setq progress (plist-put progress :last title)))
    (when-let* ((id (alist-get :tool-call-id data))
                ((equal (map-elt tool-call :kind) "execute"))
                (command (agent-workspace--stall-command tool-call)))
      (let* ((commands (plist-get progress :commands))
             (running (assoc id commands))
             ;; A part of its flow's step over: in the log already.
             (logged (agent-workspace--flow-parts-tool-call agent data now)))
        (cond ((agent-workspace--stall-background-p tool-call)
               (setq progress (plist-put (plist-put progress :commands (remq running commands))
                                         :left (cons command (if running (nth 2 running) now)))))
              ((member (map-elt tool-call :status) '("completed" "failed"))
               (setq progress (plist-put progress :commands (remq running commands)))
               (when-let* ((running)
                           ((not logged))
                           (seconds (- now (nth 2 running)))
                           ((>= seconds agent-workspace--stall-logged))
                           ((agent-workspace--log-member-p agent)))
                 (agent-workspace--log-agent agent 'command :command (nth 1 running) :seconds (round seconds))))
              ;; Its command line may come after its first update (Claude
              ;; Code's says "Terminal" alone): the latest kept.
              (running (setf (nth 1 running) command))
              (t (setq progress (plist-put progress :commands (cons (list id command now) commands)))))))
    (puthash agent progress agent-workspace--stalls-progress)))

(defun agent-workspace--stalls-answered (agent data &optional now)
  "AGENT's permission answered, DATA (agent-shell's): its command timed anew.
The command its tool call (DATA's :tool-call-id) runs, if it's one, from
NOW (a `float-time', default now): the time it waited for your answer
isn't its own.  Called by activity.el."
  (agent-workspace--flow-parts-answered agent data (or now (float-time)))
  (when-let* ((running (assoc (alist-get :tool-call-id data)
                              (plist-get (agent-workspace--stalls-get agent now) :commands))))
    (setf (nth 2 running) (or now (float-time)))))

(defun agent-workspace--stalls-state-h (agent old new)
  "AGENT's state changed from OLD to NEW: progress.
A turn starting (not its hand answered: its turn goes on) forgets the
command it left running in a turn before; its turn over (a turn cut off
mid-command ends none), its commands running.  In
`agent-workspace-state-change-functions'."
  (let ((progress (plist-put (agent-workspace--stalls-get agent) :heard (float-time))))
    (unless (memq new '(working hand))
      (setq progress (plist-put progress :commands nil)))
    (when (and (eq new 'working) (not (eq old 'hand)))
      (setq progress (plist-put progress :left nil)))
    (puthash agent progress agent-workspace--stalls-progress)))

(defun agent-workspace--stalls-committed (agent)
  "When AGENT's branch last moved, a `float-time', or nil.
Its worktree's HEAD's (a commit, a checkout, a reset): its reflog's time,
read from its files, git not run."
  (when-let* ((dir (agent-workspace-agent-worktree agent))
              (reflog (agent-workspace--worktree-git-path dir "logs/HEAD"))
              (attributes (file-attributes reflog)))
    (float-time (file-attribute-modification-time attributes))))

;; ====== STALLED ======

(defun agent-workspace--stalls-since (agent progress now)
  "When AGENT last made progress, a `float-time', by NOW: from PROGRESS.
Its last tool call's update or state's change; its branch's last commit,
if later, read only once the first is `agent-workspace-stall-minutes'
old (its files read, as rarely as can be)."
  (let ((heard (plist-get progress :heard)))
    (if (< (- now heard) (* 60 agent-workspace-stall-minutes))
        heard
      (max heard (or (agent-workspace--stalls-committed agent) 0)))))

(defun agent-workspace--stall-usual (project command now)
  "How long COMMAND usually takes in PROJECT's crew, seconds, or nil.
Its median over the `agent-workspace--stall-days' days up to NOW (a
`float-time'), from the crew's log: those of its runs that took
`agent-workspace--stall-logged' seconds or more; nil if none did."
  (let ((since (- now (* agent-workspace--stall-days 86400))))
    (car (agent-workspace--log-spread
          (cl-loop for entry in (agent-workspace-log-entries project)
                   when (and (eq (plist-get entry :kind) 'command)
                             (>= (plist-get entry :time) since)
                             (equal (plist-get entry :command) command)
                             (numberp (plist-get entry :seconds))
                             ;; A part of a flow's step is logged whatever its time.
                             (>= (plist-get entry :seconds) agent-workspace--stall-logged))
                   collect (plist-get entry :seconds))))))

(defun agent-workspace--stall-limit (usual)
  "The seconds a command runs before it's stalled, USUAL its usual time.
3 times USUAL (`agent-workspace--stall-factor'), never under
`agent-workspace--stall-least' (5 minutes; the set time, if less); USUAL
nil (no history), the set time, `agent-workspace-stall-minutes'.  A
command usually 4 minutes: 12 minutes; usually 20 seconds: 5."
  (let ((set (* 60 agent-workspace-stall-minutes)))
    (if usual
        (max (* agent-workspace--stall-factor usual) (min agent-workspace--stall-least set))
      set)))

(defun agent-workspace--stall-on (agent progress)
  "What AGENT, stalled, is on, in words, from PROGRESS (its own).
Waiting on its background work: the command it left running there
\(\"tests/run.sh all\"), else what it waits on (\"1 sub-agent\");
working: its last tool call's title; else its issue's title."
  (or (and (eq (agent-workspace-agent-state agent) 'waiting)
           (or (car (plist-get progress :left))
               (when-let* ((words (agent-workspace--background-words agent))
                           ((not (string-empty-p words))))
                 (concat "waiting on " words))))
      (plist-get progress :last)
      (agent-workspace-agent-issue-title agent)
      ""))

(defun agent-workspace--stall (agent &optional now)
  "AGENT's stall by NOW (a `float-time', default now), or nil.

AGENT's stall by NOW, or nil while its work moves.  A plist: :agent
AGENT; :issue, its issue's id; :on, what it's on
\(`agent-workspace--stall-on', or the command running); :seconds, how long
it has made no progress (its command run); :command, non-nil if it's a
command run past its limit (`agent-workspace--stall-limit'), :usual, how
long that usually takes (nil: no history).

Stalled: holding an issue, working or waiting on its background work,
no progress for `agent-workspace-stall-minutes' (its last tool call's
update, its state's change, its branch's commit); while a command of its
runs, the one run longest past its limit instead.  Never with its hand
raised, at the desk, done, napping, stuck, asleep or gone, or with no
issue: (:agent ada :issue \"p-1\" :on \"tests/run.sh all\" :seconds
1320.0 :command t)."
  (when-let* (((> agent-workspace-stall-minutes 0))
              ((memq (agent-workspace-agent-state agent) '(working waiting)))
              (issue (agent-workspace-agent-issue agent)))
    (let* ((now (or now (float-time)))
           (progress (agent-workspace--stalls-get agent now))
           (set (* 60 agent-workspace-stall-minutes))
           (least (min agent-workspace--stall-least set)))
      (if-let* ((commands (plist-get progress :commands)))
          (car (seq-sort-by
                (lambda (stall) (plist-get stall :seconds)) #'>
                (seq-keep (pcase-lambda (`(,_ ,command ,start))
                            ;; Under the least of limits: its history not read.
                            (when (>= (- now start) least)
                              ;; No history (nil): the set time.
                              (let ((usual (agent-workspace--stall-usual (agent-workspace-agent-project agent)
                                                                         command now)))
                                (when (>= (- now start) (agent-workspace--stall-limit usual))
                                  (list :agent agent :issue issue :on command :seconds (- now start)
                                        :usual usual :command t)))))
                          commands)))
        (let ((since (agent-workspace--stalls-since agent progress now)))
          (when (>= (- now since) set)
            (list :agent agent :issue issue :on (agent-workspace--stall-on agent progress)
                  :seconds (- now since))))))))

(defun agent-workspace--stalls (&optional project now)
  "PROJECT's crew's stalls by NOW (a `float-time'), the longest first.
Each `agent-workspace--stall''s plist."
  (let ((now (or now (float-time))))
    (seq-sort-by (lambda (stall) (plist-get stall :seconds)) #'>
                 (delq nil (mapcar (lambda (agent) (agent-workspace--stall agent now))
                                   (agent-workspace-agents project))))))

(defun agent-workspace--stalls-next (agents now)
  "Seconds from NOW until AGENTS' stalls change, or nil if none can.
The first of: one becoming stalled (holding an issue, at work), a
stall's minutes going up.  At least a second."
  (let ((set (* 60 agent-workspace-stall-minutes))
        next)
    (dolist (agent agents)
      (when-let* (((> set 0))
                  ((memq (agent-workspace-agent-state agent) '(working waiting)))
                  ((agent-workspace-agent-issue agent)))
        (let* ((progress (agent-workspace--stalls-get agent now))
               (stall (agent-workspace--stall agent now))
               (least (min agent-workspace--stall-least set))
               (in (cond (stall (- 60 (mod (plist-get stall :seconds) 60)))
                         ((plist-get progress :commands)
                          (apply #'min (mapcar (pcase-lambda (`(,_ ,command ,start))
                                                 (- (if (< (- now start) least)
                                                        (+ start least)
                                                      (+ start (agent-workspace--stall-limit
                                                                (agent-workspace--stall-usual
                                                                 (agent-workspace-agent-project agent) command now))))
                                                    now))
                                               (plist-get progress :commands))))
                         (t (- (+ (agent-workspace--stalls-since agent progress now) set) now)))))
          (setq next (min (or next in) in)))))
    (and next (max next 1))))

(provide 'agent-workspace-stalls)

;;; agent-workspace-stalls.el ends here
