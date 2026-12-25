;;; agent-workspace-pause.el --- Pause, Pause now and Resume  -*- lexical-binding: t; -*-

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

;; A whole crew paused, and resumed.  Three commands, in the app and in the
;; shell (agent-workspace pause, pause --now, resume):
;;
;;   Pause      (gp)  nothing new starts.  An agent at work finishes its
;;                    turn, handing its issue on as it would, then goes to
;;                    sleep; one at rest goes to sleep at once.
;;   Pause now  (gP)  the turns running are interrupted too, with the
;;                    commands they run (asked first, naming them).  Each
;;                    keeps its issue, its branch and its files.  During a
;;                    Pause: those still finishing.
;;   Resume     (go)  the agents the pause put to sleep are woken, those it
;;                    interrupted told to go on with their issue.  One that
;;                    slept before stays asleep.
;;
;; While paused, no loop takes an issue (loops.el), scaling does nothing
;; (scaling-act.el), no monitor fires (monitors.el), and the messages
;; between agents and the events from outside wait (inbox.el): each asks
;; `agent-workspace-paused-p'.  No switch of theirs is changed, so Resume
;; has nothing to put back.  A lead is neither interrupted nor put to
;; sleep.
;;
;; WHAT YOU DO GOES THROUGH
;; A message you write to an agent the pause put to sleep, or an issue you
;; give it, wakes it; one you wake or make is awake.  It does that, takes
;; nothing else, and goes back to sleep: a while after its turn
;; (`agent-workspace--pause-linger'), as you may be talking to it.
;;
;; WHERE IT'S KEPT
;; In .agent-shell/agent-workspace/pause.json, this machine's: a pause lasts
;; until you resume, after an Emacs restarted too.  Its agents then come back
;; asleep (saved.el).  Each agent it holds has an entry there, its :how:
;; finishing (at work as the crew was paused), slept (put to sleep, or yours
;; made meanwhile), interrupted (with its issue), or asleep (it slept before,
;; and you woke it: it stays asleep at Resume).

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-look)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--app "agent-workspace-app")
;; A struct slot, no defun to find.
(declare-function agent-workspace--app-project "agent-workspace-app" t t)
(declare-function agent-workspace--background-p "agent-workspace-background")
(declare-function agent-workspace--flow-bd "agent-workspace-flow-prompt")
(declare-function agent-workspace--here "agent-workspace-app")
(declare-function agent-workspace--inbox-again "agent-workspace-inbox")
(declare-function agent-workspace--inbox-deliver "agent-workspace-inbox")
(declare-function agent-workspace--inbox-held-back-p "agent-workspace-inbox")
(declare-function agent-workspace--inbox-waiting "agent-workspace-inbox")
(declare-function agent-workspace-event-text "agent-workspace-inbox")
(declare-function agent-workspace--loop-beads-p "agent-workspace-loops")
(declare-function agent-workspace--loop-get "agent-workspace-loops")
(declare-function agent-workspace--loop-queued-p "agent-workspace-loops")
(declare-function agent-workspace--loop-soon "agent-workspace-loops")
(declare-function agent-workspace--loop-typed-p "agent-workspace-loops")
(declare-function agent-workspace--loop-used-p "agent-workspace-loops")
(declare-function agent-workspace--loop-watch-update "agent-workspace-loops")
(declare-function agent-workspace--monitors-soon "agent-workspace-monitors")
(declare-function agent-workspace--once-get "agent-workspace-once")
(declare-function agent-workspace--process-table "agent-workspace-session")
(declare-function agent-workspace--pulse-duration "agent-workspace-pulse")
(declare-function agent-workspace--queued "agent-workspace-session")
(declare-function agent-workspace--redraw "agent-workspace-app")
(declare-function agent-workspace--scaling-cursor-p "agent-workspace-scaling-remove")
(declare-function agent-workspace--scaling-soon "agent-workspace-scaling-act")
(declare-function agent-workspace--stop "agent-workspace-session")
(declare-function agent-workspace-once-p "agent-workspace-once")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace-send "agent-workspace-session")

(defvar agent-workspace--event-turns)
(defvar agent-workspace--loop-given)
(defvar agent-workspace--loop-starting)
(defvar agent-workspace--sent)
(defvar agent-workspace--crew-loading)

;; ====== VARIABLES ======

(defconst agent-workspace--pause-file ".agent-shell/agent-workspace/pause.json"
  "Where a project's crew's pause is kept, relative to its folder.")

(defconst agent-workspace--pause-linger 120
  "Seconds an agent you wrote to while its crew is paused stays awake.
Counted from its last turn's end; longer while the cursor is in its
session, or text is typed at its prompt.")

(defconst agent-workspace--pause-again 5
  "Seconds before an agent kept awake by you is looked at again.
The cursor in its session, or text typed at its prompt.")

(defvar agent-workspace--pauses (make-hash-table :test #'equal)
  "A project to its crew's pause, a plist, or :none; missing, not read yet.
:since, a `float-time'; :now, non-nil once Pause now was used; :pausing,
non-nil while an agent still finishes; :agents, an entry each: :name,
:how (see the top of this file), :issue and :title (what it was on),
:queued (prompts that waited in the session interrupted), :yours
\(non-nil while it's awake for you).")

(defvar agent-workspace--pause-timers (make-hash-table :test #'equal)
  "A project to its paused crew's timers, a plist.
:soon, a look in a moment; :look, one later; :minute, one each minute,
its duration said again.")

(defvar agent-workspace--pause-own nil
  "Non-nil while the pause itself stops or starts an agent, not you.")

;; ====== ITS STATE, KEPT ======

(defun agent-workspace--pause-path (project)
  "PROJECT's pause.json's path."
  (expand-file-name agent-workspace--pause-file project))

(defun agent-workspace--pause-read (project)
  "PROJECT's crew's pause as its pause.json has it, or nil: not paused.
The Emacs that wrote it is gone: an agent finishing then was interrupted,
and none is awake for you."
  (let ((file (agent-workspace--pause-path project)))
    (when (file-exists-p file)
      (condition-case err
          (let ((read (with-temp-buffer
                        (let ((coding-system-for-read 'utf-8))
                          (insert-file-contents file))
                        (json-parse-buffer :object-type 'plist :array-type 'list :null-object nil :false-object nil))))
            (list :since (if (numberp (plist-get read :since)) (plist-get read :since) (float-time))
                  :now (plist-get read :now)
                  :agents (seq-keep (lambda (entry)
                                      (when-let* ((how (pcase (plist-get entry :how)
                                                         ((or "finishing" "interrupted") 'interrupted)
                                                         ("slept" 'slept))))
                                        (list :name (plist-get entry :name) :how how :issue (plist-get entry :issue)
                                              :title (plist-get entry :title) :queued (plist-get entry :queued))))
                                    (plist-get read :agents))))
        ;; There, but not to be read: paused all the same, until you resume.
        (error (display-warning 'agent-workspace (format "%s: %s: the crew is taken as paused" file
                                                         (error-message-string err)))
               (list :since (float-time)))))))

(defun agent-workspace--pause (project)
  "PROJECT's crew's pause (see `agent-workspace--pauses'), or nil.
Read from its file the first time."
  (when project
    (let* ((key (agent-workspace--root project))
           (pause (gethash key agent-workspace--pauses :unread)))
      (when (eq pause :unread)
        (setq pause (puthash key (or (agent-workspace--pause-read key) :none) agent-workspace--pauses))
        (unless (eq pause :none)
          (agent-workspace--pause-minutes key)))
      (and (consp pause) pause))))

(defun agent-workspace-paused-p (project)
  "Non-nil if PROJECT's crew is paused, or pausing."
  (and (agent-workspace--pause project) t))

(defun agent-workspace--pause-save (project)
  "PROJECT's crew's pause written to its pause.json; not paused: it's gone."
  (let ((file (agent-workspace--pause-path (agent-workspace--root project)))
        (pause (agent-workspace--pause project)))
    (if (not pause)
        (when (file-exists-p file) (delete-file file))
      (make-directory (file-name-directory file) t)
      (let ((coding-system-for-write 'utf-8-unix)
            (or-null (lambda (value) (or value :null))))
        (write-region
         (concat (json-serialize
                  (list :since (plist-get pause :since)
                        :now (if (plist-get pause :now) t :false)
                        :agents (vconcat
                                 (mapcar (lambda (entry)
                                           (list :name (plist-get entry :name)
                                                 :how (symbol-name (plist-get entry :how))
                                                 :issue (funcall or-null (plist-get entry :issue))
                                                 :title (funcall or-null (plist-get entry :title))
                                                 :queued (vconcat (plist-get entry :queued))))
                                         (plist-get pause :agents)))))
                 "\n")
         nil file nil 'silent)))))

(defun agent-workspace--pause-entry (agent)
  "AGENT's entry in its crew's pause, or nil."
  (seq-find (lambda (entry) (equal (plist-get entry :name) (agent-workspace-agent-name agent)))
            (plist-get (agent-workspace--pause (agent-workspace-agent-project agent)) :agents)))

(defun agent-workspace--pause-note (agent &rest keys)
  "KEYS (a plist) set in AGENT's entry, made if it has none; kept.
Its crew is paused."
  (let* ((project (agent-workspace-agent-project agent))
         (pause (agent-workspace--pause project))
         (entry (agent-workspace--pause-entry agent)))
    (unless entry
      (setq entry (list :name (agent-workspace-agent-name agent) :how 'slept))
      (plist-put pause :agents (append (plist-get pause :agents) (list entry))))
    (cl-loop for (key value) on keys by #'cddr
             do (plist-put entry key value))
    (agent-workspace--pause-save project)
    entry))

(defun agent-workspace--pause-forget (agent)
  "AGENT's entry gone from its crew's pause: Resume leaves it as it is."
  (when-let* ((entry (agent-workspace--pause-entry agent))
              (pause (agent-workspace--pause (agent-workspace-agent-project agent))))
    (plist-put pause :agents (delq entry (plist-get pause :agents)))
    (agent-workspace--pause-save (agent-workspace-agent-project agent))))

(defun agent-workspace--pause-timer (project key &optional timer)
  "PROJECT's timer KEY cancelled, TIMER (nil: none) in its place."
  (let* ((root (agent-workspace--root project))
         (timers (gethash root agent-workspace--pause-timers)))
    (when (timerp (plist-get timers key))
      (cancel-timer (plist-get timers key)))
    (puthash root (plist-put timers key timer) agent-workspace--pause-timers)))

(defun agent-workspace--pause-timers-stop (project)
  "PROJECT's paused crew's timers cancelled."
  (dolist (key '(:soon :look :minute))
    (agent-workspace--pause-timer project key)))

;; ====== WHO WORKS STILL ======

(defun agent-workspace--pause-exempt-p (agent)
  "Non-nil if a pause leaves AGENT alone: its role leads the crew."
  (and (plist-get (agent-workspace-role agent) :leads) t))

(defun agent-workspace--pause-held (project)
  "PROJECT's agents a pause holds: every one but a lead."
  (seq-remove #'agent-workspace--pause-exempt-p (agent-workspace-agents project)))

(defun agent-workspace--pause-job-p (agent)
  "Non-nil if AGENT was made for one job whose result it hasn't given."
  (and (agent-workspace-once-p agent) (not (agent-workspace--once-get agent :done))))

(defun agent-workspace--pause-result-due-p (agent)
  "Non-nil if AGENT, at rest, waits for a one-job agent it made.
That one runs, or its result is about to be given to AGENT."
  (let ((project (agent-workspace-agent-project agent)))
    (or (seq-some (lambda (other)
                    (and (eq (agent-workspace--once-get other :maker) agent)
                         (agent-workspace-live-p other)
                         (not (eq (agent-workspace-agent-state other) 'stuck))))
                  (agent-workspace-agents project))
        (and (not (agent-workspace--inbox-held-back-p project))
             (seq-some (lambda (event)
                         (and (equal (plist-get event :to) (agent-workspace-agent-name agent))
                              (not (agent-workspace--pause-holds-p project event))))
                       (agent-workspace--inbox-waiting project))))))

(defun agent-workspace--pause-prompts (agent)
  "The prompts AGENT's session was sent, still to be submitted.
Those in `agent-shell''s queue; a session that had no turn yet, those the
app sent it as it started too."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (delete-dups
       (append (and (not (agent-workspace--loop-used-p agent)) (reverse agent-workspace--sent))
               (seq-filter #'stringp (agent-workspace--queued)))))))

(defun agent-workspace--pause-at-work-p (agent)
  "Non-nil if AGENT works still: it goes to sleep once it's done.
In a turn, its hand raised, waking up or waiting on its background work;
stuck, its loop trying again; at rest, but a prompt, an issue
you gave it or a result on its way to it, or its one job not over."
  (pcase (agent-workspace-agent-state agent)
    ((or 'waking 'working 'hand 'waiting) t)
    ('stuck (and (agent-workspace-agent-loop agent)
                 (or (agent-workspace-agent-issue agent) (agent-workspace--loop-get agent :timer))
                 (not (agent-workspace--loop-get agent :stopped))))
    ((or 'desk 'done 'nap)
     (and (or (agent-workspace--background-p agent)
              (agent-workspace--pause-prompts agent)
              (gethash agent agent-workspace--loop-given)
              (gethash agent agent-workspace--event-turns)
              ;; Done: it leaves in a moment.  Not done, not reminded: it's
              ;; about to be.
              (and (agent-workspace-once-p agent)
                   (or (agent-workspace--once-get agent :done)
                       (not (or (agent-workspace--once-get agent :reminded)
                                (agent-workspace--once-get agent :interrupted)))))
              (agent-workspace--pause-result-due-p agent))
          t))))

(defun agent-workspace--pause-kept (agent)
  "Why AGENT, at rest, isn't put to sleep yet, or nil.
Seconds: looked at again then; t: until it did something for you."
  (let ((ended (gethash agent agent-workspace--turn-ends)))
    (cond ((agent-workspace--loop-typed-p agent) agent-workspace--pause-again)
          ((not (plist-get (agent-workspace--pause-entry agent) :yours)) nil)
          ;; You woke it, or made it: it waits for your word.
          ((not ended) t)
          ((agent-workspace--scaling-cursor-p agent) agent-workspace--pause-again)
          ((< (- (float-time) ended) agent-workspace--pause-linger)
           (max 1 (- agent-workspace--pause-linger (- (float-time) ended)))))))

(defun agent-workspace--pause-finishing (project)
  "PROJECT's agents still finishing what they were at as it was paused."
  (seq-filter (lambda (agent)
                (and (eq (plist-get (agent-workspace--pause-entry agent) :how) 'finishing)
                     (not (memq (agent-workspace-agent-state agent) '(asleep home)))))
              (agent-workspace--pause-held project)))

(defun agent-workspace--pause-names (agents)
  "AGENTS' names, as the room says them: \"ken, ada\"."
  (mapconcat #'agent-workspace-agent-name agents ", "))

;; ====== PUT TO SLEEP, INTERRUPTED ======

(defun agent-workspace--pause-stop (agent state table)
  "AGENT's session stopped by the pause, AGENT then in STATE.
TABLE: the processes now (`agent-workspace--process-table')."
  (let ((agent-workspace--pause-own t))
    (agent-workspace--stop agent state table)))

(defun agent-workspace--pause-sleep (agent table)
  "AGENT, at rest, put to sleep by its crew's pause; TABLE: the processes now.
Asleep before the pause (you woke it): as it was, Resume leaves it.  Its
one job not over: it gets it again at Resume."
  (let ((how (plist-get (agent-workspace--pause-entry agent) :how)))
    (if (eq how 'asleep)
        (agent-workspace--pause-forget agent)
      (agent-workspace--pause-note
       agent :yours nil
       :how (if (or (eq how 'interrupted) (agent-workspace--pause-job-p agent)) 'interrupted 'slept))))
  (agent-workspace--pause-stop agent 'asleep table))

(defun agent-workspace--pause-left (agent)
  "AGENT, at work, noted as interrupted: its issue, the prompts it'd have got.
Not its issue's own prompt nor its one job's, sent again at Resume; an
event's neither, queued again (`agent-workspace--pause-interrupt')."
  (let* ((issue (agent-workspace-agent-issue agent))
         (event (plist-get (gethash agent agent-workspace--event-turns) :event))
         (again (delq nil (list (and issue (agent-workspace-issue-prompt issue))
                                (and (agent-workspace-once-p agent) (agent-workspace--once-get agent :prompt))
                                (and event (agent-workspace-event-text event)))))
         (before (agent-workspace--pause-entry agent)))
    (agent-workspace--pause-note
     agent :how 'interrupted :yours nil
     :issue (or issue (plist-get before :issue))
     :title (if issue (agent-workspace-agent-issue-title agent) (plist-get before :title))
     :queued (append (plist-get before :queued)
                     (seq-remove (lambda (prompt) (seq-some (lambda (text) (string-prefix-p text prompt)) again))
                                 (agent-workspace--pause-prompts agent))))))

(defun agent-workspace--pause-interrupt (agent table)
  "AGENT, at work, interrupted: its session stopped, its commands with it.
Its issue, branch and files kept; an event it was at (another agent's
message) queued again.  TABLE: the processes now."
  (let* ((turn (gethash agent agent-workspace--event-turns))
         (event (and (plist-get turn :sent) (plist-get turn :event))))
    (agent-workspace--pause-left agent)
    (agent-workspace--pause-stop agent 'asleep table)
    (when event
      (agent-workspace--inbox-again (agent-workspace-agent-project agent) event))))

;; ====== LOOKING AT IT ======

(defun agent-workspace--pause-look (project)
  "PROJECT's paused crew looked at: each agent whose work is over, asleep.
One kept awake by you looked at again later.  The last one finishing
asleep: said."
  (when-let* ((pause (agent-workspace--pause project)))
    (let ((later nil) (table nil))
      (dolist (agent (agent-workspace--pause-held project))
        (cond
         ((agent-workspace--pause-at-work-p agent))
         ((memq (agent-workspace-agent-state agent) '(asleep home)))
         ;; Stuck, nothing trying it again: left as it is, for you.
         ((eq (agent-workspace-agent-state agent) 'stuck)
          (when (memq (plist-get (agent-workspace--pause-entry agent) :how) '(finishing slept asleep))
            (agent-workspace--pause-forget agent)))
         (t
          (let ((kept (agent-workspace--pause-kept agent)))
            (cond ((numberp kept) (push kept later))
                  (kept)
                  (t (condition-case err
                         (agent-workspace--pause-sleep
                          agent (or table (setq table (agent-workspace--process-table))))
                       (error (message "%s not put to sleep: %s" (agent-workspace-agent-name agent)
                                       (error-message-string err))))))))))
      (agent-workspace--pause-timer
       project :look (and later (run-at-time (apply #'min later) nil #'agent-workspace--pause-look
                                             (agent-workspace--root project))))
      (when (and (plist-get pause :pausing) (not (agent-workspace--pause-finishing project)))
        (plist-put pause :pausing nil)
        (agent-workspace-room-post project :kind 'note :text "⏸ paused: those finishing are done, and sleep now")))
    (agent-workspace--pause-show project)))

(defun agent-workspace--pause-soon (project)
  "PROJECT's paused crew looked at in a moment; once for a burst."
  (let ((root (agent-workspace--root project)))
    (unless (plist-get (gethash root agent-workspace--pause-timers) :soon)
      (agent-workspace--pause-timer
       root :soon (run-at-time 0 nil (lambda ()
                                       (agent-workspace--pause-timer root :soon)
                                       (agent-workspace--pause-look root)))))))

(defun agent-workspace--pause-minutes (project)
  "PROJECT's paused crew looked at each minute: how long it has lasted, said."
  (let ((root (agent-workspace--root project)))
    (agent-workspace--pause-timer root :minute (run-at-time 60 60 #'agent-workspace--pause-look root))))

(defun agent-workspace--pause-show (project)
  "What says PROJECT's crew's pause drawn again: header and mode lines, app."
  (force-mode-line-update t)
  (when-let* ((app (agent-workspace--app project)))
    (agent-workspace--redraw app)))

;; ====== PAUSE, PAUSE NOW ======

(cl-defun agent-workspace-crew-pause (project &key now by)
  "Pause PROJECT's crew: nothing new starts, those at work finish, then sleep.
NOW: those at work are interrupted, the crew paused already or not.  BY:
who asks, as the Activity panel says it (an agent's name, \"shell\");
nil, you.  A user error if no crew runs there.  Return its state
\(`agent-workspace-crew-pause-state')."
  (let ((project (agent-workspace--root project)))
    (unless (agent-workspace-agents project)
      (user-error "No crew runs in %s: nothing to pause" (abbreviate-file-name project)))
    (let* ((was (agent-workspace--pause project))
           (held (agent-workspace--pause-held project))
           (working (seq-filter #'agent-workspace--pause-at-work-p held))
           (pause (or was (list :since (float-time) :now nil :pausing nil :agents nil))))
      (when (or now (not was))
        (puthash project pause agent-workspace--pauses)
        (if now
            (let ((table (agent-workspace--process-table)))
              (plist-put pause :now t)
              (plist-put pause :pausing nil)
              (dolist (agent working)
                (agent-workspace--pause-interrupt agent table))
              ;; Stuck: its session may run a command still.
              (dolist (agent held)
                (when (and (eq (agent-workspace-agent-state agent) 'stuck) (agent-workspace-live-p agent))
                  (agent-workspace--pause-stop agent 'stuck table))))
          (dolist (agent working)
            (agent-workspace--pause-note agent :how 'finishing :issue (agent-workspace-agent-issue agent)
                                         :title (agent-workspace-agent-issue-title agent)))
          (plist-put pause :pausing (and working t)))
        (agent-workspace--pause-save project)
        (agent-workspace--pause-minutes project)
        (when (or working (not was))
          (agent-workspace-room-post
           project :kind 'note :agent by
           :text (cond ((not now) (concat "⏸ Pause: nothing new starts"
                                          (if working
                                              (format "; finishing: %s" (agent-workspace--pause-names working))
                                            "")))
                       (working (format "⏸ Pause now: interrupted %s" (agent-workspace--pause-names working)))
                       (t "⏸ Pause now: nobody was working"))))
        (agent-workspace--loop-watch-update project)
        (agent-workspace--pause-look project)))
    (agent-workspace-crew-pause-state project)))

(defun agent-workspace-crew-pause-state (project)
  "PROJECT's crew's pause, a plist, or nil if it isn't paused.
:state, `pausing' (an agent still finishes) or `paused'; :since, a
`float-time'; :finishing, the names of those still finishing."
  (when-let* ((pause (agent-workspace--pause project)))
    (let ((finishing (mapcar #'agent-workspace-agent-name (agent-workspace--pause-finishing project))))
      (list :state (if finishing 'pausing 'paused)
            :since (plist-get pause :since)
            :finishing finishing))))

(defun agent-workspace-crew-pause-interrupts (project)
  "Whom Pause now would interrupt in PROJECT's crew now, for a question first.
A plist, or nil if nobody works: :names, those at work, whether the crew
is paused or not; :typed, those of them whose prompt has text typed and
not sent, which is lost.  Example: (:names (\"ken\" \"ada\") :typed (\"ada\"))."
  (when-let* ((working (seq-filter #'agent-workspace--pause-at-work-p (agent-workspace--pause-held project))))
    (list :names (mapcar #'agent-workspace-agent-name working)
          :typed (mapcar #'agent-workspace-agent-name (seq-filter #'agent-workspace--loop-typed-p working)))))

;; ====== RESUME ======

(defun agent-workspace--pause-doing (project entries)
  "The issues in progress in PROJECT, asked of bd if one of ENTRIES has one.
\((ID . ASSIGNEE)...), or `unknown': bd didn't say."
  (if (not (and (seq-some (lambda (entry) (plist-get entry :issue)) entries)
                (agent-workspace--loop-beads-p project)))
      'unknown
    (let ((issues (agent-workspace--flow-bd project nil "list" "--status" "in_progress" "--json" "--limit" "0")))
      (if (eq issues 'error)
          'unknown
        (mapcar (lambda (issue) (cons (alist-get 'id issue) (alist-get 'assignee issue))) issues)))))

(defun agent-workspace--pause-prompt (agent entry issue)
  "What AGENT, interrupted, is sent to go on, by its ENTRY, or nil: nothing.
ISSUE: the one it was on, if it's still its."
  (let ((job (and (agent-workspace--pause-job-p agent) (agent-workspace--once-get agent :prompt)))
        (queued (plist-get entry :queued)))
    (when (or issue job queued)
      (string-join
       (append (cond (job (list job))
                     (issue (list (agent-workspace--issue-prompt-to agent issue (plist-get entry :title)))))
               (list "The user paused the crew while you worked, and your turn was interrupted; now the crew goes on. \
This is a fresh session: you don't remember that turn. Your branch and your files are as you left them, with what \
you hadn't committed: see where the work stands first, then go on from there.")
               (when queued
                 (cons "These messages waited for that turn to end:" queued)))
       "\n\n"))))

(defun agent-workspace--pause-go-on (agent entry doing)
  "AGENT, interrupted, goes on with what its ENTRY says it was at.
Woken, if it isn't awake.  DOING: the issues in progress
\(`agent-workspace--pause-doing').  Its issue no longer its (closed,
another's): it's only woken.  Non-nil if it's awake."
  (let* ((id (plist-get entry :issue))
         (issue (and id
                     (or (eq doing 'unknown)
                         (equal (cdr (assoc id doing)) (agent-workspace-agent-name agent)))
                     id)))
    ;; Its worktree is as it was: its issue's branch opened only if it got
    ;; another issue meanwhile.
    (cond ((not (equal issue (or (agent-workspace-agent-issue agent) issue)))
           (if issue
               (agent-workspace-give agent issue (plist-get entry :title))
             (agent-workspace--note-issue agent nil)))
          (issue (agent-workspace--note-issue agent issue (plist-get entry :title))))
    (when (or (agent-workspace-live-p agent)
              (let ((agent-workspace--issue-prompt-follows (and issue t)))
                (agent-workspace-wake agent)))
      (if-let* ((prompt (agent-workspace--pause-prompt agent entry issue)))
          (agent-workspace-send agent prompt :submit t)
        (unless (or id (agent-workspace-agent-loop agent))
          (agent-workspace-room-post (agent-workspace-agent-project agent) :kind 'note
                                     :agent (agent-workspace-agent-name agent)
                                     :text "was interrupted with no issue: write to it to go on")))
      t)))

(defun agent-workspace--pause-wake (agent entry doing)
  "AGENT, held by the pause, as ENTRY says, awake again.  Non-nil if it is.
DOING: the issues in progress.  Not woken (its role runs as many as it
allows, its branch taken): said in the room."
  (condition-case err
      (let ((agent-workspace--pause-own t))
        (pcase (plist-get entry :how)
          ((and 'interrupted (guard (not (memq (agent-workspace-agent-state agent) '(home stuck)))))
           (agent-workspace--pause-go-on agent entry doing))
          ((and 'slept (guard (eq (agent-workspace-agent-state agent) 'asleep)))
           (agent-workspace-wake agent))))
    (error
     (agent-workspace-room-post (agent-workspace-agent-project agent) :kind 'note
                                :agent (agent-workspace-agent-name agent)
                                :text (concat "not resumed: " (error-message-string err)))
     nil)))

(defun agent-workspace-crew-resume (project &optional by)
  "Resume PROJECT's crew: its loops, scaling and monitors as they were.
The agents the pause put to sleep woken, those it interrupted told to go
on.  BY: who asks (see `agent-workspace-crew-pause').  A user error if it
isn't paused.  Return the names of the agents woken."
  (let* ((project (agent-workspace--root project))
         (pause (or (agent-workspace--pause project) (user-error "The crew is not paused")))
         (entries (plist-get pause :agents))
         (interrupted (seq-filter (lambda (entry) (eq (plist-get entry :how) 'interrupted)) entries))
         (doing (agent-workspace--pause-doing project interrupted)))
    (puthash project :none agent-workspace--pauses)
    (agent-workspace--pause-timers-stop project)
    (agent-workspace--pause-save project)
    (agent-workspace-room-post project :kind 'note :agent by
                               :text (format "▶ Resume: the crew goes on, paused %s"
                                             (agent-workspace--pause-lasted pause)))
    ;; Those interrupted first: a role with room for few runs them.
    (let ((woken (seq-filter
                  (lambda (entry)
                    (when-let* ((agent (agent-workspace-agent (plist-get entry :name) project)))
                      (agent-workspace--pause-wake agent entry doing)))
                  (append interrupted (seq-difference entries interrupted #'eq)))))
      (dolist (agent (agent-workspace-agents project))
        (when (and (agent-workspace-agent-loop agent) (agent-workspace-live-p agent))
          (agent-workspace--loop-soon agent)))
      (agent-workspace--loop-watch-update project)
      (agent-workspace--inbox-deliver project)
      (agent-workspace--scaling-soon project)
      (agent-workspace--monitors-soon project)
      (agent-workspace--pause-show project)
      (mapcar (lambda (entry) (plist-get entry :name)) woken))))

;; ====== WHAT YOU DO MEANWHILE ======

(defun agent-workspace--pause-slept-p (agent)
  "Non-nil if AGENT sleeps because its crew is paused."
  (and (eq (agent-workspace-agent-state agent) 'asleep)
       (agent-workspace--pause-entry agent)
       t))

(defun agent-workspace--pause-rouse (agent &optional follows)
  "AGENT, asleep because its crew is paused, woken for what you send it.
FOLLOWS: that's its issue's prompt (`agent-workspace--issue-prompt-follows').
Awake, or asleep for another reason: as it is."
  (when (agent-workspace--pause-slept-p agent)
    (let ((agent-workspace--issue-prompt-follows follows))
      (agent-workspace-wake agent))))

(defun agent-workspace--pause-holds-p (project event)
  "Non-nil if PROJECT's crew's pause keeps EVENT waiting until Resume.
All but a one-job agent's result, or its end: its maker, still finishing,
waits for it."
  (and (agent-workspace-paused-p project)
       (not (member (plist-get event :kind) '("result" "job-ended")))))

(defun agent-workspace--pause-heard-h (project entry)
  "ENTRY posted in PROJECT's room: an agent you wrote to stays awake a while.
Called by `agent-workspace-room-post'."
  (when (and (eq (plist-get entry :kind) 'you) (agent-workspace-paused-p project))
    (dolist (agent (agent-workspace--pause-held project))
      (when (and (member (plist-get entry :to) (list "all" (agent-workspace-agent-name agent)))
                 (agent-workspace-live-p agent))
        (agent-workspace--pause-note agent :yours t)))))

;; ====== ITS HOOKS ======

(defun agent-workspace--pause-rested (agent)
  "AGENT at rest, its turn's end's look at its background work finding none.
Called by background.el, no state changing then."
  (when (agent-workspace-paused-p (agent-workspace-agent-project agent))
    (agent-workspace--pause-soon (agent-workspace-agent-project agent))))

(defun agent-workspace--pause-state-h (agent old new)
  "AGENT went from OLD to NEW while its crew is paused.
Woken by you: awake for you.  Put to sleep by you: asleep after Resume
too, unless it was interrupted.  Gone home: no longer the pause's.  In
`agent-workspace-state-change-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    (when (and (memq agent (agent-workspace-agents project))
               (not agent-workspace--pause-own)
               (agent-workspace-paused-p project)
               (not (agent-workspace--pause-exempt-p agent)))
      (pcase new
        ('waking
         (when (and (memq old '(asleep home stuck)) (not agent-workspace--loop-starting))
           (agent-workspace--pause-note
            agent :yours t
            :how (or (plist-get (agent-workspace--pause-entry agent) :how)
                     (if (eq old 'asleep) 'asleep 'slept)))))
        ('asleep
         (if (eq (plist-get (agent-workspace--pause-entry agent) :how) 'interrupted)
             (agent-workspace--pause-note agent :yours nil)
           (agent-workspace--pause-forget agent)))
        ('home (agent-workspace--pause-forget agent))))))

(defun agent-workspace--pause-changed-h (agent what)
  "AGENT's WHAT changed while its crew is paused: looked at in a moment.
One made: yours, unless an agent made it for its job.  In
`agent-workspace-change-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    ;; Its crew closed (none of its agents left): kept as it closed.
    (when (and (memq what '(created state session issue loop role forgotten))
               (agent-workspace-agents project)
               (agent-workspace-paused-p project))
      (pcase what
        ('created
         (unless (or (bound-and-true-p agent-workspace--crew-loading) (agent-workspace--pause-exempt-p agent))
           (if (agent-workspace--once-get agent :maker)
               (agent-workspace--pause-note agent :how 'finishing)
             (agent-workspace--pause-note agent :how 'slept :yours t))))
        ('forgotten (agent-workspace--pause-forget agent)))
      (agent-workspace--pause-soon project))))

(defun agent-workspace--pause-renamed-h (agent was)
  "AGENT renamed from WAS: its entry in its crew's pause too.
In `agent-workspace-renamed-functions'."
  (let ((project (agent-workspace-agent-project agent)))
    (when-let* ((entry (seq-find (lambda (entry) (equal (plist-get entry :name) was))
                                 (plist-get (agent-workspace--pause project) :agents))))
      (plist-put entry :name (agent-workspace-agent-name agent))
      (agent-workspace--pause-save project))))

(defun agent-workspace--pause-closing-h (project)
  "PROJECT's crew closing, paused: kept so, read again as it opens.
An agent still at work is interrupted.  In
`agent-workspace-closing-functions'."
  (when (agent-workspace--pause project)
    (dolist (agent (agent-workspace--pause-held project))
      (cond ((agent-workspace--pause-at-work-p agent) (agent-workspace--pause-left agent))
            ((eq (plist-get (agent-workspace--pause-entry agent) :how) 'finishing)
             (agent-workspace--pause-note agent :how 'slept))))
    (agent-workspace--pause-timers-stop project))
  (remhash (agent-workspace--root project) agent-workspace--pauses))

(defun agent-workspace--pause-restored (project name role asleep)
  "Non-nil if the agent NAME of ROLE of PROJECT's crew.json comes back asleep.
Its crew is paused, and its role doesn't lead.  ASLEEP: it was asleep
there; else it's noted as the pause's, woken at Resume."
  (when (and (agent-workspace-paused-p project)
             (not (plist-get (funcall agent-workspace-role-function project role) :leads)))
    (let ((pause (agent-workspace--pause project)))
      (unless (or asleep
                  (seq-find (lambda (entry) (equal (plist-get entry :name) name)) (plist-get pause :agents)))
        (plist-put pause :agents (append (plist-get pause :agents) (list (list :name name :how 'slept))))
        (agent-workspace--pause-save project)))
    t))

;; ====== WHAT YOU SEE ======

(defvar agent-workspace-pause-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'agent-workspace-pause-click)
    map)
  "Keys on the pause in the minimap's header line: a click resumes, asked.")

(defun agent-workspace--pause-lasted (pause)
  "How long PAUSE has lasted: \"12m\"."
  (agent-workspace--pulse-duration (- (float-time) (plist-get pause :since))))

(defun agent-workspace--pause-hover (state)
  "What hovering the pause in STATE says: since when, who still finishes."
  (let* ((since (seconds-to-time (plist-get state :since)))
         (today (equal (format-time-string "%F" since) (format-time-string "%F"))))
    (concat "Paused since " (format-time-string (if today "%H:%M" "%a %d %b, %H:%M") since)
            (if-let* ((finishing (plist-get state :finishing)))
                (concat ".  Still finishing: " (string-join finishing ", "))
              ""))))

(defun agent-workspace--pause-text (project &optional click short)
  "PROJECT's crew's pause as a header line says it, or nil if not paused.
\"⏸ pausing: 2 finishing\", then \"⏸ paused 12m\"; SHORT: \"⏸ pausing\",
\"⏸ paused\".  CLICK: a click on it resumes the crew, asked first."
  (when-let* ((state (agent-workspace-crew-pause-state project))
              (finishing (length (plist-get state :finishing))))
    (let ((text (concat (agent-workspace-glyph 'pause 'warning)
                        (propertize (cond ((> finishing 0)
                                           (if short "pausing" (format "pausing: %d finishing" finishing)))
                                          (short "paused")
                                          (t (concat "paused " (agent-workspace--pause-lasted state))))
                                    'face 'warning)))
          (hover (agent-workspace--pause-hover state)))
      (if click
          (propertize text 'help-echo (concat hover ".  Click: Resume") 'mouse-face 'mode-line-highlight
                      'local-map agent-workspace-pause-map)
        (propertize text 'help-echo hover)))))

(defun agent-workspace--pause-mark (project)
  "The ⏸ a mode line says beside PROJECT's crew's tally, or nil if not paused."
  (when-let* ((state (agent-workspace-crew-pause-state project)))
    (propertize (string-trim-right (agent-workspace-glyph 'pause 'warning))
                'help-echo (agent-workspace--pause-hover state))))

;; ====== ITS COMMANDS ======

(defun agent-workspace--pause-here ()
  "The project whose crew a command is about: the app's here, else the folder's."
  (or (when-let* ((app (agent-workspace--here)))
        (agent-workspace--app-project app))
      (agent-workspace-project)
      (user-error "No crew here")))

(defun agent-workspace--pause-say (state)
  "STATE, a crew's pause, said in the echo area."
  (message (if-let* ((finishing (plist-get state :finishing)))
               (format "Pausing: %s still finishing" (string-join finishing ", "))
             "The crew is paused")))

(defun agent-workspace-pause ()
  "Pause: nothing new starts in the crew, until you resume it.
Each agent at work finishes its turn and hands its issue on, then goes to
sleep; those at rest sleep at once."
  (interactive)
  (agent-workspace--pause-say (agent-workspace-crew-pause (agent-workspace--pause-here))))

(defun agent-workspace-pause-now ()
  "Pause now: the crew paused, the turns running interrupted, asked first.
Each keeps its issue, its branch and its files, and goes on at Resume."
  (interactive)
  (let* ((project (agent-workspace--pause-here))
         (interrupts (agent-workspace-crew-pause-interrupts project))
         (typed (plist-get interrupts :typed)))
    (when (or (not interrupts)
              (y-or-n-p (format "Pause now: interrupt %s, with the commands they run%s? "
                                (string-join (plist-get interrupts :names) ", ")
                                (if typed
                                    (format " (the text typed at %s's prompt, not sent, is lost)"
                                            (string-join typed ", "))
                                  ""))))
      (agent-workspace--pause-say (agent-workspace-crew-pause project :now t)))))

(defun agent-workspace-resume ()
  "Resume: the crew paused goes on, as it was.
The agents the pause put to sleep are woken; those it interrupted go on
with their issue."
  (interactive)
  (let ((woken (agent-workspace-crew-resume (agent-workspace--pause-here))))
    (message "The crew goes on%s" (if woken (concat ": woken " (string-join woken ", ")) ""))))

(defun agent-workspace-pause-click (event)
  "Resume the crew whose pause was clicked (EVENT), asked first."
  (interactive "e")
  (let ((window (posn-window (event-start event)))
        ;; Asked in the echo area, as from a key: not in a dialog box.
        (use-dialog-box nil))
    (when (window-live-p window)
      (with-selected-window window
        (when (y-or-n-p "Resume the crew? ")
          (agent-workspace-resume))))))

(provide 'agent-workspace-pause)

;;; agent-workspace-pause.el ends here
