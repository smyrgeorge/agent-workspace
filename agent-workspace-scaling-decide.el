;;; agent-workspace-scaling-decide.el --- Which role needs one more agent, or one fewer  -*- lexical-binding: t; -*-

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

;; Whether each role of a crew gets an agent, loses one or stays as it is,
;; and why, by its queues and its options for scaling (scaling.el).  Only
;; decided here: nobody is started or removed (scaling-act.el and
;; scaling-remove.el do).
;;
;; THE RULES, a role at a time (`agent-workspace--scaling-judge')
;; - Never: a role that leads, one without labels, one of exclude_roles.
;; - Its first agent: an issue is ready for it, and none of its agents runs.
;; - One more: its oldest ready issue has waited longer than
;;   add_after_minutes, none of its agents is free to take it or starting,
;;   no role its work goes on to holds the work up, and one more clears its
;;   issues clearly sooner (`agent-workspace--scaling-sooner-p').
;; - Up to its min (the options' roles): it has fewer agents, asleep ones
;;   counted.  No issue nor wait needed, and nobody woken for it.  One a
;;   limit stops changes nothing else: the rules above for its issues hold.
;; - One fewer: no issue is ready for it, and one of its agents has been idle
;;   for down_to_one_after_minutes, with several agents, busy ones counted,
;;   or for down_to_zero_after_minutes, with one.  Each agent's time is its
;;   own: another at work, or idle since later, doesn't hold it.  Never a
;;   pinned one (pins.el), nor one that leaves it with fewer than its min;
;;   the one idle the longest first.
;; The three times are the role's own, where the options' roles has them
;; (`agent-workspace--scaling-minutes').
;;
;; Then all of them together (`agent-workspace--scaling-decide'): the first
;; agents, then those up to a min, then one more of a role, those whose
;; issues have waited longest first, each within its limits; one more goes
;; to a single role at a time, the bottleneck.
;;
;; WOKEN BEFORE ONE IS ADDED
;; An agent that doesn't run clears no issue, so it's no reason to leave them
;; waiting: asleep, or stuck holding no issue, its loop on
;; (`agent-workspace--scaling-startable-p').  A role that needs one gets that
;; one started again (wake), a new one (add) only with none such.  One whose
;; loop is off would take no issue: left as it is.
;;
;; WHAT IT KNOWS
;; `agent-workspace--scaling-facts' reads it, from what Emacs has already:
;; the issue list as last fetched, the pulse's histories (since when each
;; issue is ready) and closed issues (a role's pace), the crew's states,
;; the flows.  No bd command is run or waited for.  What isn't known yet
;; adds nobody: a wait counts once its issue's history is read.
;; `agent-workspace--scaling-decide' works on those facts and a time alone.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)
(require 'agent-workspace-app)
(require 'agent-workspace-issues)
(require 'agent-workspace-pulse)
(require 'agent-workspace-scaling)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--flow-job "agent-workspace-flows")
(declare-function agent-workspace--flow-reached "agent-workspace-flows")
(declare-function agent-workspace--loop-active-p "agent-workspace-loops")
(declare-function agent-workspace--loop-at-rest-p "agent-workspace-loops")
(declare-function agent-workspace--loop-get "agent-workspace-loops")
(declare-function agent-workspace--scaling-tried-until "agent-workspace-scaling-act")
(declare-function agent-workspace-flows "agent-workspace-flows")
(declare-function agent-workspace-once-p "agent-workspace-once")
(declare-function agent-workspace-pinned-p "agent-workspace-pins")
(declare-function agent-workspace-roles "agent-workspace-roles")
(defvar agent-workspace--roles-checked)

;; ====== VARIABLES ======

(defconst agent-workspace--scaling-rest '(desk done nap asleep)
  "An agent's states in which it does nothing: it may be idle.")

(defconst agent-workspace--scaling-sooner-share 0.25
  "The share of the time a role's issues take that one more agent saves.
At least this, or `agent-workspace--scaling-sooner-seconds': clearly
sooner.")

(defconst agent-workspace--scaling-sooner-seconds 3600
  "The seconds one more agent saves that are clearly sooner, whatever share.")

(defconst agent-workspace--scaling-sooner-least 300
  "The seconds one more agent saves, at least, whatever share they are.
The pulse's forecasts are rounded to as much.")

(defvar agent-workspace--scaling-rested (make-hash-table :test #'eq :weakness 'key)
  "Since when each agent does nothing: an agent to a `float-time'.")

;; ====== FREE, AND IDLE SINCE ======

(defun agent-workspace--scaling-holds-p (agent data)
  "Non-nil if AGENT holds an issue: its own, or one of DATA's assigned to it.
DATA: the issues as fetched, those in progress, and those ready (one
handed back to it)."
  (or (agent-workspace-agent-issue agent)
      (seq-some (lambda (issue) (equal (plist-get issue :assignee) (agent-workspace-agent-name agent)))
                (append (plist-get data :doing) (plist-get data :ready)))))

(defun agent-workspace--scaling-free-p (agent data)
  "Non-nil if AGENT's loop would take an issue of its role's queue now.
Its loop on, at rest as its loop has it, holding no issue of DATA's, the
issues as fetched.  Done with its turn, its issue still in progress (it
asked you something in its reply, say), it isn't: its loop waits for you."
  (and (agent-workspace--loop-active-p agent)
       (agent-workspace--loop-at-rest-p agent)
       (not (agent-workspace--scaling-holds-p agent data))))

(defun agent-workspace--scaling-startable-p (agent data)
  "Non-nil if AGENT doesn't run, and once started again takes an issue itself.
Asleep, or stuck (its session didn't start, its loop stopped), its loop on
and holding no issue of DATA's.  Not one its loop tries again in a moment."
  (and (agent-workspace-agent-loop agent)
       (memq (agent-workspace-agent-state agent) '(asleep stuck))
       (not (agent-workspace--loop-get agent :timer))
       (not (agent-workspace--scaling-holds-p agent data))))

(defun agent-workspace--scaling-starting-p (agent)
  "Non-nil if AGENT starts: waking, or tried again by its loop in a moment."
  (pcase (agent-workspace-agent-state agent)
    ('waking t)
    ('stuck (and (not (agent-workspace-agent-issue agent)) (agent-workspace--loop-get agent :timer) t))))

(defun agent-workspace--scaling-up (agents data)
  "How many of AGENTS run: not asleep, nor stuck and to be started again.
DATA: the issues as fetched."
  (seq-count (lambda (agent)
               (not (or (eq (agent-workspace-agent-state agent) 'asleep)
                        (agent-workspace--scaling-startable-p agent data))))
             agents))

(defun agent-workspace--scaling-changed-h (agent what)
  "Keep since when AGENT does nothing, as WHAT (its state, its issue) changes.
Its session started again at rest doesn't begin it anew: it did nothing
before.  An issue taken from it does: until then it held one.  In
`agent-workspace-change-functions'."
  (let ((state (agent-workspace-agent-state agent)))
    (pcase what
      ('state (cond ((memq state agent-workspace--scaling-rest)
                     (agent-workspace--scaling-rested-since agent (float-time)))
                    ((not (eq state 'waking))
                     (remhash agent agent-workspace--scaling-rested))))
      ('issue (when (memq state agent-workspace--scaling-rest)
                (puthash agent (float-time) agent-workspace--scaling-rested))))))

(defun agent-workspace--scaling-rested-since (agent now)
  "Since when AGENT, at rest, does nothing: NOW if it wasn't seen coming to it."
  (or (gethash agent agent-workspace--scaling-rested)
      (puthash agent now agent-workspace--scaling-rested)))

(defun agent-workspace--scaling-idle-since (agent data now)
  "Since when AGENT is idle by NOW, a `float-time', or nil if it isn't.
Idle: at rest, holding no issue, none of DATA's (the issues as fetched) in
progress or ready its own."
  (and (memq (agent-workspace-agent-state agent) agent-workspace--scaling-rest)
       (not (agent-workspace--scaling-holds-p agent data))
       (agent-workspace--scaling-rested-since agent now)))

;; ====== WHAT IT KNOWS ======

(defun agent-workspace--scaling-onward (project)
  "The roles each role's work goes on to in PROJECT: ((ROLE . ROLES)...).
By its flows, if it has some: the roles of the steps after its own, in
the same flow, not back.  Else by its roles' hands-to (\"any\" says
nothing), and theirs in turn.  Two roles whose work goes on to each other:
neither, or each would wait for the other."
  (let* ((roles (agent-workspace-roles project))
         (flows (agent-workspace-flows project))
         (onward
          (mapcar
           (lambda (role)
             (cons role
                   (delete
                    role
                    (if flows
                        (seq-uniq
                         (cl-loop for (_ . flow) in flows
                                  append (cl-loop for (job . spec) in (plist-get flow :jobs)
                                                  when (equal (plist-get spec :role) role)
                                                  append (seq-keep (lambda (to)
                                                                     (plist-get (agent-workspace--flow-job flow to) :role))
                                                                   (agent-workspace--flow-reached flow job '(on))))))
                      (let ((queue (list role)) (reached nil))
                        (while queue
                          (dolist (to (plist-get (cdr (assoc (pop queue) roles)) :hands-to))
                            (when (and (assoc to roles) (not (member to reached)))
                              (push to reached)
                              (setq queue (append queue (list to))))))
                        (nreverse reached))))))
           (mapcar #'car roles))))
    (mapcar (pcase-lambda (`(,role . ,to))
              (cons role (seq-remove (lambda (other) (member role (cdr (assoc other onward)))) to)))
            onward)))

(defun agent-workspace--scaling-unknown (project)
  "Why what waits in PROJECT isn't known, in words, or nil if it is."
  (if (not (agent-workspace--app project))
      "its app isn't open in Emacs"
    (let ((data (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project))))
      (cond ((not data) "its issues aren't fetched yet")
            ((plist-get data :error) "bd didn't give its issues")))))

(defun agent-workspace--scaling-rows (project data agents closed history now)
  "What's to know of each of PROJECT's roles at NOW: a plist each.

DATA: the issues as fetched; AGENTS: its crew, none gone home; CLOSED:
the issues closed over the pulse's days, HISTORY: the histories it read,
nil while either isn't known.

:role, its name; :labels, :leads and :max, as its file has them;
:onward, the roles its work goes on to; :agents, how many it has, asleep
too, those made for one job left out: they take no issue of its queue;
:count, how many with those, what a limit counts, and :up, those of them
that run (`agent-workspace--scaling-up'); :startable, the names of those to
start again before one is added, those asleep first
\(`agent-workspace--scaling-startable-p'); :running, those of :agents that
run, :starting, those starting (`agent-workspace--scaling-starting-p'), and
:free, those whose loop would take an issue now
\(`agent-workspace--scaling-free-p'); :tried-until, when its next try may
be, the last one failed (scaling-act.el), or nil;
:ready, the issues ready for it that nobody has (one handed back to an
agent is that one's alone, one an agent just took is its, though the
issues were fetched before); :since, when the oldest of them became ready,
a `float-time', nil while no history says; :left, those ready and in
progress, an agent running that isn't free on one too, whatever it does (a
talk with you, its loop off); :pace, the seconds one takes, or nil
\(`agent-workspace--pulse-roles'); :idle, how many of :agents are idle
\(`agent-workspace--scaling-idle-since'); :pinned, how many of :agents are
pinned, and :going, the idle ones that aren't, each with since when, the
one idle the longest first: ((\"linus\" . 1766512800.0)...), the order they
go in."
  (let* ((agent-workspace--roles-checked (or agent-workspace--roles-checked t))
         (lasting (seq-remove #'agent-workspace-once-p agents))
         (names (mapcar #'agent-workspace-agent-name lasting))
         (taken (delq nil (mapcar #'agent-workspace-agent-issue agents)))
         (days (agent-workspace--pulse-days-to now agent-workspace--pulse-week))
         (flow (agent-workspace--pulse-roles
                project
                ;; The queue a new agent would take from, and what the crew
                ;; is on: not what you do yourself.
                (list :ready (seq-filter (lambda (issue)
                                           (and (member (plist-get issue :assignee) '(nil ""))
                                                (not (member (plist-get issue :id) taken))))
                                         (plist-get data :ready))
                      :doing (seq-filter (lambda (issue) (member (plist-get issue :assignee) names))
                                         (plist-get data :doing)))
                lasting (agent-workspace--pulse-closed-all closed data) history
                (agent-workspace--pulse-day now) (- (cdr (car days)) (* 12 3600)) now))
         (onward (agent-workspace--scaling-onward project))
         ;; Read since it last changed: an older one doesn't know it was
         ;; handed on, say.
         (read-p (lambda (id)
                   (when-let* ((entry (and history (gethash id history))))
                     (equal (plist-get entry :updated)
                            (or (alist-get id (plist-get data :updated) nil nil #'equal) ""))))))
    (mapcar
     (pcase-lambda (`(,role . ,spec))
       (let* ((row (seq-find (lambda (row) (equal (plist-get row :role) role)) flow))
              (mine (plist-get row :members))
              (ready (or (plist-get row :ready) 0))
              (startable (seq-filter (lambda (agent) (agent-workspace--scaling-startable-p agent data)) mine))
              (running (agent-workspace--scaling-up mine data))
              (idle (seq-keep (lambda (agent)
                                (when-let* ((since (agent-workspace--scaling-idle-since agent data now)))
                                  (cons agent since)))
                              mine))
              (free (seq-count (lambda (agent) (agent-workspace--scaling-free-p agent data)) mine))
              (since (seq-keep (pcase-lambda (`(,id . ,time)) (and (funcall read-p id) time)) (plist-get row :since))))
         (list :role role :labels (plist-get spec :labels) :leads (plist-get spec :leads) :max (plist-get spec :max)
               :onward (cdr (assoc role onward))
               :agents (length mine)
               :count (seq-count (lambda (agent) (equal (agent-workspace-agent-role agent) role)) agents)
               :up (agent-workspace--scaling-up
                    (seq-filter (lambda (agent) (equal (agent-workspace-agent-role agent) role)) agents) data)
               :startable (mapcar #'agent-workspace-agent-name
                                  (seq-sort-by (lambda (agent) (if (eq (agent-workspace-agent-state agent) 'asleep) 0 1))
                                               #'< startable))
               :running running
               :starting (seq-count #'agent-workspace--scaling-starting-p mine)
               :tried-until (agent-workspace--scaling-tried-until project role now)
               :free free
               :ready ready
               :since (and since (apply #'min since))
               :left (+ ready (max (or (plist-get row :working) 0) (- running free)))
               :pace (plist-get row :pace)
               :idle (length idle)
               :pinned (seq-count #'agent-workspace-pinned-p mine)
               :going (seq-sort-by #'cdr #'<
                                   (cl-loop for (agent . since) in idle
                                            unless (agent-workspace-pinned-p agent)
                                            collect (cons (agent-workspace-agent-name agent) since))))))
     (agent-workspace-roles project))))

(defun agent-workspace--scaling-counted (project)
  "PROJECT's agents max_agents counts: all of them but those gone home."
  (seq-remove (lambda (agent) (eq (agent-workspace-agent-state agent) 'home))
              (agent-workspace-agents project)))

(defun agent-workspace--scaling-facts (project now)
  "What PROJECT's crew is decided on at NOW, a plist.
:roles, `agent-workspace--scaling-rows'; :agents, how many the crew has,
all of them but those gone home, and :up, those of them that run
\(`agent-workspace--scaling-up'); :unknown, why its queues aren't known, in
words, nil if they are.  From what Emacs has already: nothing is run."
  (let ((unknown (agent-workspace--scaling-unknown project))
        (agents (agent-workspace--scaling-counted project)))
    (list :unknown unknown
          :agents (length agents)
          :up (agent-workspace--scaling-up agents (agent-workspace-issues-data project))
          :roles (if unknown
                     (mapcar (pcase-lambda (`(,role . ,_)) (list :role role)) (agent-workspace-roles project))
                   (let ((pulse (agent-workspace--pulse-buffer project)))
                     (agent-workspace--scaling-rows
                      project
                      (buffer-local-value 'agent-workspace--issues-data (agent-workspace--issues-buffer project))
                      agents
                      (buffer-local-value 'agent-workspace--pulse-closed pulse)
                      ;; Without the closed ones, a blocker closed
                      ;; yesterday isn't known: no wait is.
                      (and (buffer-local-value 'agent-workspace--pulse-closed-day pulse)
                           (buffer-local-value 'agent-workspace--pulse-history pulse))
                      now))))))

;; ====== IN WORDS ======

(defun agent-workspace--scaling-role-text (role n)
  "N agents of ROLE, in words: \"1 builder\", \"3 builders\"."
  (format "%d %s" n (if (= n 1) role (agent-workspace--pulse-plural role))))

(defun agent-workspace--scaling-ready-text (row)
  "ROW's ready issues, in words: \"1 issue is ready\", \"3 issues are ready\"."
  (let ((n (plist-get row :ready)))
    (if (= n 1) "1 issue is ready" (format "%d issues are ready" n))))

;; ====== A ROLE'S OWN OPTIONS ======

(defun agent-workspace--scaling-own (row options key)
  "ROW's role's own KEY in OPTIONS's roles, or nil."
  (plist-get (cdr (assoc (plist-get row :role) (plist-get options :roles))) key))

(defun agent-workspace--scaling-minutes (row options key)
  "The minutes KEY, a waiting time of OPTIONS, is for ROW's role, and in words.
\(10 . \"add_after_minutes (10)\"), the crew's; the role's own, if it has
one: (2 . \"its add_after_minutes in roles (2)\")."
  (let ((own (agent-workspace--scaling-own row options key))
        (name (string-replace "-" "_" (agent-workspace--scaling-key-name key))))
    (if own
        (cons own (format "its %s in roles (%s)" name own))
      (cons (plist-get options key) (format "%s (%s)" name (plist-get options key))))))

(defun agent-workspace--scaling-past-text (row options)
  "What ROW's oldest issue waited past, if its role's own in OPTIONS, or \"\".
\", past its add_after_minutes in roles (2)\"."
  (if (agent-workspace--scaling-own row options :add-after-minutes)
      (concat ", past " (cdr (agent-workspace--scaling-minutes row options :add-after-minutes)))
    ""))

(defun agent-workspace--scaling-role-max (row options)
  "The most agents ROW's role gets by OPTIONS and its file's max.
Its own max in OPTIONS's roles, else max_per_role; its file's, if lower."
  (let ((most (or (agent-workspace--scaling-own row options :max) (plist-get options :max-per-role))))
    (min most (or (plist-get row :max) most))))

;; ====== A ROLE'S RULES ======

(defun agent-workspace--scaling-out (row options)
  "Why ROW's role never scales by OPTIONS, in words, or nil if it does."
  (cond ((plist-get row :leads) "it leads the crew, and a lead never scales")
        ((not (plist-get row :labels)) "it has no labels, so no issue is ever ready for it")
        ((member (plist-get row :role) (plist-get options :exclude-roles)) "exclude_roles leaves it out")))

(defun agent-workspace--scaling-waited (row now)
  "The seconds ROW's oldest ready issue has waited by NOW, nil if not known."
  (when-let* ((since (plist-get row :since)))
    (max 0 (- now since))))

(defun agent-workspace--scaling-waits-p (row options now)
  "Non-nil if ROW's ready issues wait at NOW, for longer than OPTIONS allow.
More than its add_after_minutes, none of its agents free to take them."
  (when-let* (((> (plist-get row :ready) 0))
              ((= (plist-get row :free) 0))
              (waited (agent-workspace--scaling-waited row now)))
    (> waited (* 60 (car (agent-workspace--scaling-minutes row options :add-after-minutes))))))

(defun agent-workspace--scaling-times (row)
  "When ROW's issues clear with its agents and with one more: (NOW . MORE).
In rounds of an issue each, as `agent-workspace--pulse-clears' counts them,
NOW nil with none of its agents running.  5 issues, 2 agents: (3 . 2)."
  (let ((left (plist-get row :left)) (running (plist-get row :running)))
    (cons (and (> running 0) (agent-workspace--pulse-clears left running 1))
          (agent-workspace--pulse-clears left (1+ running) 1))))

(defun agent-workspace--scaling-sooner-p (row)
  "Non-nil if one more agent clears ROW's issues clearly sooner.

Non-nil if one more agent clears ROW's issues clearly sooner: a quarter of
the time at least, or an hour, and never under 5 minutes.  Its pace not
known, a quarter alone.  None of its agents running: always.

4 issues of 18 minutes, 1 agent: 36 minutes, not 72: yes.  9 issues, 3
agents: 3 rounds with 4 too: no.  2 issues of 4 minutes, 1 agent: 4
minutes sooner: no.  40 issues of 30 minutes, 4 agents: 4 hours, not 5:
yes, by the hour."
  (pcase-let ((`(,now . ,more) (agent-workspace--scaling-times row))
              (pace (plist-get row :pace)))
    (or (not now)
        (let ((saved (- now more)))
          (and (> saved 0)
               (or (>= saved (* agent-workspace--scaling-sooner-share now))
                   (and pace (>= (* pace saved) agent-workspace--scaling-sooner-seconds)))
               (or (not pace) (>= (* pace saved) agent-workspace--scaling-sooner-least)))))))

(defun agent-workspace--scaling-judge (row rows options now &optional unreachable)
  "What ROW's role needs at NOW by OPTIONS alone, its limits apart.
ROWS: every role's (`agent-workspace--scaling-rows').

\(ACTION WHY UNTIL GOING): first, one while none of its agents runs; min,
one up to its min; more, one more; remove, one fewer; stay.  WHY in
words, a sentence without its role.  UNTIL, as
`agent-workspace-scaling-decisions' has it: when what it waits for is
over, a `float-time', t if nobody knows, nil if it waits for nothing.
GOING, those that may go, now or at UNTIL, the first to go first, each with
why: ((\"linus\" . \"linus has been idle for...\")...), nil for none.
UNREACHABLE: a limit stops the one for its min, so by the other rules."
  (let* ((role (plist-get row :role))
         (agents (plist-get row :agents))
         (ready (plist-get row :ready))
         (waited (agent-workspace--scaling-waited row now))
         (add-after (agent-workspace--scaling-minutes row options :add-after-minutes))
         (min (or (agent-workspace--scaling-own row options :min) 0))
         (time #'agent-workspace--pulse-duration)
         (out (agent-workspace--scaling-out row options)))
    (cond
     (out (list 'stay out))
     ;; Issues waiting with none running: its first agent, below.
     ((and (not unreachable)
           (< (plist-get row :count) min)
           (or (= ready 0) (> (plist-get row :running) 0)))
      (list 'min (format "the crew has %s, and its min in roles is %d"
                         (if (= (plist-get row :count) 0) (concat "no " role)
                           (agent-workspace--scaling-role-text role (plist-get row :count)))
                         min)))
     ((= ready 0) (agent-workspace--scaling-judge-down row options now))
     ((= (plist-get row :running) 0)
      (list 'first (concat (agent-workspace--scaling-ready-text row) " for it, and "
                           (if (= agents 0) (concat "the crew has no " role) "none of its agents runs"))))
     ((> (plist-get row :free) 0)
      (list 'stay (format "%s, and %s free to take the next" (agent-workspace--scaling-ready-text row)
                          (if (= (plist-get row :free) 1) (format "1 %s is" role)
                            (format "%s are" (agent-workspace--scaling-role-text role (plist-get row :free)))))))
     ((> (plist-get row :starting) 0)
      (list 'stay (format "%s, and a %s is starting already" (agent-workspace--scaling-ready-text row) role) t))
     ((not waited)
      (list 'stay (format "%s, but since when isn't known yet (bd's history of them isn't read)"
                          (agent-workspace--scaling-ready-text row))
            t))
     ((<= waited (* 60 (car add-after)))
      (list 'stay (format "%s, the oldest for %s: one more comes after %s"
                          (agent-workspace--scaling-ready-text row) (funcall time waited) (cdr add-after))
            (+ (plist-get row :since) (* 60 (car add-after)))))
     (t
      (if-let* ((holding (seq-find (lambda (other)
                                     (and (member (plist-get other :role) (plist-get row :onward))
                                          (agent-workspace--scaling-waits-p other options now)))
                                   rows)))
          (list 'stay (format "the work is held up after it: %s for the %s, the oldest for %s%s"
                              (agent-workspace--scaling-ready-text holding)
                              (agent-workspace--pulse-plural (plist-get holding :role))
                              (funcall time (agent-workspace--scaling-waited holding now))
                              (agent-workspace--scaling-past-text holding options))
                t)
        (pcase-let* ((`(,now-in . ,more-in) (agent-workspace--scaling-times row))
                     (pace (plist-get row :pace))
                     (with (1+ (plist-get row :running)))
                     (estimate (lambda (rounds) (agent-workspace--pulse-estimate (* pace rounds)))))
          (if (agent-workspace--scaling-sooner-p row)
              (list 'more
                    (format "%s, the oldest for %s%s, %s"
                            (agent-workspace--scaling-ready-text row) (funcall time waited)
                            (agent-workspace--scaling-past-text row options)
                            (if pace
                                (format "and they clear in %s with %d, not %s"
                                        (funcall estimate more-in) with (funcall estimate now-in))
                              "and none of its agents is free")))
            (list 'stay
                  (format "%s, the oldest for %s, but one more wouldn't clear them clearly sooner%s"
                          (agent-workspace--scaling-ready-text row) (funcall time waited)
                          (if pace (format " (%s with %d, %s now)" (funcall estimate more-in) with (funcall estimate now-in))
                            ""))
                  t))))))))

(defun agent-workspace--scaling-judge-down (row options now)
  "What ROW's role, no issue ready for it, needs at NOW by OPTIONS.
As `agent-workspace--scaling-judge': remove or stay.  Each of its idle
agents by its own time: those past it may go, else the next one waits."
  (let* ((agents (plist-get row :agents))
         (going (plist-get row :going))
         (min (or (agent-workspace--scaling-own row options :min) 0))
         (to-one (agent-workspace--scaling-minutes row options :down-to-one-after-minutes))
         (to-zero (agent-workspace--scaling-minutes row options :down-to-zero-after-minutes))
         ;; Several: the shorter of the two, if to 0 comes before to 1.
         (after (if (and (> agents 1) (<= (car to-one) (car to-zero))) to-one to-zero))
         (seconds (* 60 (car after)))
         (over (seq-filter (pcase-lambda (`(,_ . ,since)) (>= (- now since) seconds)) going))
         (why (pcase-lambda (format `(,name . ,since))
                (cons name (format format name (agent-workspace--pulse-duration (max 0 (- now since))) (cdr after))))))
    (cond
     ((= agents 0) (list 'stay "no issue is ready for it, and it has no agent"))
     ((= (plist-get row :idle) 0)
      (list 'stay (concat "no issue is ready for it, but "
                          (if (= agents 1) "its agent isn't idle" "none of its agents is idle"))))
     ((<= (plist-get row :count) min)
      (list 'stay (format "no issue is ready for it, but its min in roles is %d" min)))
     ((not going)
      (list 'stay (format "no issue is ready for it, but %s pinned"
                          (cond ((= agents 1) "its agent is")
                                ((>= (plist-get row :pinned) agents) "its agents are all")
                                ((= (plist-get row :idle) 1) "its idle one is")
                                (t "its idle ones are")))))
     (over
      (let ((may (mapcar (apply-partially why "%s has been idle for %s, and it goes after %s") over)))
        (list 'remove (cdar may) nil may)))
     (t
      (let ((next (funcall why "%s has been idle for %s: it goes after %s" (car going))))
        (list 'stay (cdr next) (+ (cdar going) seconds) (list next)))))))

;; ====== THE LIMITS ======

(defun agent-workspace--scaling-limit (row options agents &optional wake)
  "The limit that stops ROW's role from getting one more, or nil.
\(LIMIT . WHY): max, its role file's; roles, its own in OPTIONS;
max-per-role; max-agents, AGENTS being how many the crew has.  Reached or
passed (by agents you added): (max-per-role . \"the crew has 3 builders,
and max_per_role is 3\").  WAKE: for one of the crew's, started again; it
has as many agents after, so those that run are counted, AGENTS too."
  (let* ((role (plist-get row :role))
         (count (plist-get row (if wake :up :count)))
         (own (agent-workspace--scaling-own row options :max))
         (running (if wake " running" ""))
         (has (format "the crew has %s%s" (agent-workspace--scaling-role-text role count) running)))
    (cond
     ((and (plist-get row :max) (>= count (plist-get row :max)))
      (cons 'max (format "%s, and its role file's max is %d" has (plist-get row :max))))
     ((and own (>= count own))
      (cons 'roles (format "%s, and its max in roles is %d" has own)))
     ((and (not own) (>= count (plist-get options :max-per-role)))
      (cons 'max-per-role (format "%s, and max_per_role is %d" has (plist-get options :max-per-role))))
     ((>= agents (plist-get options :max-agents))
      (cons 'max-agents (format "the crew has %d agent%s%s, and max_agents is %d"
                                agents (if (= agents 1) "" "s") running (plist-get options :max-agents)))))))

;; ====== ALL THE ROLES ======

(defun agent-workspace--scaling-decide (facts options now)
  "What each role of FACTS needs at NOW by OPTIONS, a decision each.
FACTS as `agent-workspace--scaling-facts' gives them, OPTIONS as
`agent-workspace-scaling-options'.  The decisions as
`agent-workspace-scaling-decisions' gives them.  Nothing else is looked
at."
  (let* ((rows (plist-get facts :roles))
         (unknown (plist-get facts :unknown))
         (agents (plist-get facts :agents))
         (up (plist-get facts :up))
         (judged (mapcar (lambda (row)
                           (cons row (if unknown (list 'stay unknown t)
                                       (agent-workspace--scaling-judge row rows options now))))
                         rows))
         (wanting (lambda (action)
                    ;; Those that have waited longest first; not known, last.
                    (seq-sort-by (pcase-lambda (`(,row . ,_)) (or (agent-workspace--scaling-waited row now) -1)) #'>
                                 (seq-filter (pcase-lambda (`(,_ . (,does . ,_))) (eq does action)) judged))))
         (bottleneck nil)
         (decided nil))
    ;; Each added counts for the next one's limit.
    (dolist (wanted '(first min more))
      (pcase-dolist (`(,row ,action ,why . ,_) (funcall wanting wanted))
        (let* ((role (plist-get row :role))
               ;; One up to its min may as well sleep: nobody is woken for it.
               (wake (and (not (eq action 'min)) (car (plist-get row :startable))))
               (limit (agent-workspace--scaling-limit row options (if wake up agents) wake))
               (until (plist-get row :tried-until)))
          ;; Its issues still wait: one more, or one woken, in its turn.
          (when (and limit (eq action 'min))
            (setcdr (assq row judged) (agent-workspace--scaling-judge row rows options now t)))
          (push (cond
                 (limit
                  (list :role role :action 'stay :why (format "%s, but %s" why (cdr limit)) :limit (car limit)
                        :held (cdr limit)))
                 ;; Its place is the next role's meanwhile.
                 (until
                  (list :role role :action 'stay :limit nil :until until
                        :why (format "%s, but the last one didn't start: the next try in %s"
                                     why (agent-workspace--pulse-duration (max 60 (- until now))))))
                 ((and bottleneck (eq action 'more))
                  (list :role role :action 'stay :limit nil :until t
                        :why (format "%s, but the %s come first: their issues have waited longer"
                                     (agent-workspace--scaling-ready-text row) (agent-workspace--pulse-plural bottleneck))))
                 (t
                  (unless wake (setq agents (1+ agents)))
                  (when up (setq up (1+ up)))
                  (when (eq action 'more) (setq bottleneck role))
                  (append (list :role role :action (if wake 'wake 'add) :why why :limit nil)
                          (and wake (list :agent wake)))))
                decided))))
    (mapcar (pcase-lambda (`(,row ,action ,why ,until ,going))
              (let ((its (seq-filter (lambda (decision) (equal (plist-get decision :role) (plist-get row :role))) decided)))
                ;; Two, its min stopped: the one that starts an agent, else
                ;; the min's, made first.
                (or (seq-find (lambda (decision) (not (eq (plist-get decision :action) 'stay))) its)
                    (car (last its))
                    (append (list :role (plist-get row :role) :action action :why why :limit nil)
                            (and until (list :until until))
                            ;; Idle: for long enough, or not yet.
                            (and going (list :agents (mapcar #'car going) :whys going))))))
            judged)))

(defun agent-workspace--scaling-why (decision name)
  "Why the agent NAME goes by DECISION, one that removes, in words.
Its own time, not that of the first that may go."
  (or (cdr (assoc name (plist-get decision :whys))) (plist-get decision :why)))

(defun agent-workspace-scaling-decisions (&optional project)
  "Which of PROJECT's roles need one more agent, or one fewer, and why.

Which of PROJECT's roles (default: the current project's) need one more
agent, or one fewer, now, by its queues and its options for scaling
\(`agent-workspace-scaling-options'), scaling on or off.  Nobody is
started or removed.

A plist for each role, in the roles' order: :role, its name; :action, add
\(a new agent), wake (:agent, the name of one of its, not running, to start
again), remove (one agent, one of :agents, the names of those idle for long
enough, each by its own time, the one idle the longest first, :whys saying
why of each: ((NAME . WHY)...)) or stay; :why, in words; :limit, the
limit that stops an agent it needs, or nil: max (its role file's), roles
\(its own in the options), max-per-role or max-agents, :held saying it in
words; :until, while it stays only for now, when what it waits for is over,
a `float-time' (t: nobody knows): its issues have waited long enough, its
next try, or an agent of it has been idle long enough, :agents then that
one:

  (:role \"reviewer\" :action stay :limit max-per-role
   :held \"the crew has 3 reviewers, and max_per_role is 3\"
   :why \"4 issues are ready, the oldest for 25m, and they clear in ~40m
with 4, not ~1h, but the crew has 3 reviewers, and max_per_role is 3\")

From what Emacs has already: bd isn't run.  Since when an issue waits is
known once its history is read, as it is while the app is shown; for one
that isn't, `agent-workspace-pulse-read' reads it."
  (let ((project (agent-workspace--root (or project (agent-workspace-project)
                                            (user-error "No project here: a git repository has one"))))
        (now (float-time)))
    (agent-workspace--scaling-decide (agent-workspace--scaling-facts project now)
                                     (agent-workspace-scaling-options project) now)))

(provide 'agent-workspace-scaling-decide)

;;; agent-workspace-scaling-decide.el ends here
