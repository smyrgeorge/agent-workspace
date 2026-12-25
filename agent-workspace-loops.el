;;; agent-workspace-loops.el --- Loops: an agent taking the next ready issue  -*- lexical-binding: t; -*-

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

;; Loops: an agent that, once free, takes the next ready issue of its role by
;; itself, or naps and says so.
;;
;; On for a new agent whose role has labels, in a project whose issues Beads
;; tracks (`agent-workspace-loop', agent-workspace.el: said in the
;; room as it joins); off for the others.  L turns an agent's on or off (its
;; bar shows ↻).  A crew started again from crew.json brings a looping agent
;; back awake: it takes the next ready issue (one put to sleep stays asleep).
;; With `agent-workspace-loop' nil, a new agent doesn't loop, and one started
;; again comes back asleep, still looping: reopening never starts work by
;; itself, waking it does.
;;
;; Free: at rest (at the desk, done or napping), nothing queued for it, and no
;; issue in progress of its own (bd): the one it had is closed, or handed over.
;; A turn that ended with its issue still in progress is done, for you to
;; look: it waits (closed later, by it or you, it's free).  A raised hand
;; isn't at rest.  Free, it takes the next issue: one you gave it first (t:
;; sent to it at once, or after its turn), else the next ready one its role's
;; labels say, P0 first, then P1..., claimed as itself (bd ready --claim, as
;; BEADS_ACTOR): atomic, so two looping agents never get the same one.  Its
;; branch for it is opened in its worktree (`agent-workspace-give': none
;; while its worktree has changes not committed, a failure: nothing claimed),
;; its session starts again for it (a fresh context per issue; not if it had
;; no turn yet), then it's given the issue as t gives one: "Work on ID:
;; TITLE".
;;
;; An issue you give (t, an offer's button, bin/agent-workspace give:
;; issues.el), looping or not, gets a fresh session the same way: its
;; session started again if it had a turn, none on that issue (one given
;; back to the session that worked on it keeps it), the room saying so
;; ("started again, fresh: given ID").  Not while it works, waits on its
;; background work, or has a prompt queued or text typed: once it rests,
;; its loop taking nothing meanwhile.  Text typed at its prompt as you
;; give it: refused, nothing given.
;;
;; None left: it naps, "napping: nothing to do" (☾), said once in the room
;; and to `agent-workspace-nap-functions' (a notification), not again until it
;; took an issue.  It wakes when one comes: its project's .beads changing
;; (file-notify, debounced), a look every `agent-workspace-loop-check' minutes
;; (none while one runs: its answer is as new), or another part calling
;; `agent-workspace-loop-wake'.  A look that finds nothing says nothing.
;; The same watch, while the crew's app is open (an agent looping or not),
;; fetches its issue list again as .beads changes (issues.el).
;; A napping agent is free: a message to it starts a turn, and it naps
;; again after, quietly, if nothing came.
;;
;; Its branch still used by another agent (its turn on the issue not over,
;; changes not committed there, a command running in its worktree of another
;; repository: `agent-workspace--issue-held'): no failure.  The issue is
;; given back and left for later, said once, and it takes the next ready one.
;; Each look after (.beads changing, an agent's turn or background work
;; ending, every few minutes) asks again whether it's free, without claiming
;; it; with none but such issues left, it doesn't nap.  Its give-back
;; failing (bd's error, or no answer in time) is said in the room and tried
;; again until it's made (issues.el, `agent-workspace--give-back-failed'):
;; the issue isn't taken for one it works on meanwhile.
;;
;; A failure: its turn stopped on an error, its session didn't start, its
;; worktree had changes not committed (no branch for the issue), or bd
;; failed.  It tries again `agent-workspace-loop-retry' seconds later: the same
;; issue again, in its session (a fresh one if it had none, or no issue); bd
;; again.  After `agent-workspace-loop-failures' in a row it stops: stuck,
;; saying why.  A turn that ends without an error breaks the row.  Its loop
;; turned on again (L twice, or bin/agent-workspace loop NAME on, off first or
;; not) starts it again: on with the issue it holds, else the next; r, Z twice
;; or bin/agent-workspace wake too, fresh, waiting for you if it holds one.  (A
;; turn that ends with its issue in progress isn't one: it waits for you.)

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'filenotify)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-shell--input "agent-shell")
(declare-function agent-workspace--app "agent-workspace-app")
(declare-function agent-workspace--background-p "agent-workspace-background")
(declare-function agent-workspace--bd-give-back "agent-workspace-issues")
(declare-function agent-workspace--bd-now "agent-workspace-issues")
(declare-function agent-workspace--give-back-answered "agent-workspace-issues")
(declare-function agent-workspace--give-back-args "agent-workspace-issues")
(declare-function agent-workspace--give-back-end "agent-workspace-issues")
(declare-function agent-workspace--give-back-of "agent-workspace-issues")
(declare-function agent-workspace--current "agent-workspace-app")
(declare-function agent-workspace--flow-bd "agent-workspace-flow-prompt")
(declare-function agent-workspace--issues-refresh-soon "agent-workspace-issues")
(declare-function agent-workspace--start "agent-workspace-session")
(declare-function agent-workspace-once-p "agent-workspace-once")
(declare-function agent-workspace-paused-p "agent-workspace-pause")
(declare-function agent-workspace--issue-held "agent-workspace-worktree")
(declare-function agent-workspace-room-post "agent-workspace-room")
(declare-function agent-workspace-send "agent-workspace-session")

(defvar agent-shell--state)

;; agent-workspace.el's; saved.el's, loaded after.
(defvar agent-workspace-loop)
(defvar agent-workspace--crew-loading)

;; ====== VARIABLES ======

(defcustom agent-workspace-loop-failures 3
  "Failures in a row after which a looping agent stops: stuck, saying why."
  :type 'natnum
  :group 'agent-workspace)

(defcustom agent-workspace-loop-retry 30
  "Seconds a looping agent waits after a failure, before it tries again.
Those between two tries at giving an issue back too, bd failing."
  :type 'number
  :group 'agent-workspace)

(defcustom agent-workspace-loop-check 5
  "Minutes between two looks at the project's issues for its napping agents.

Minutes between two looks at the project's issues for its napping agents
\(besides one each time its .beads changes).  nil: none."
  :type '(choice number (const nil))
  :group 'agent-workspace)

(defvar agent-workspace-nap-functions nil
  "Called with a looping agent that found no issue left for it: it naps.
Once, until it takes an issue again.")

(defconst agent-workspace--loop-debounce 1.0
  "Seconds after the last change to a project's .beads:
when its looping agents look (a burst of changes: one look).")

(defvar agent-workspace--loop-runs (make-hash-table :test #'eq :weakness 'key)
  "A looping agent's run, a plist:
:failures (in a row), :busy (its bd command running), :again (a look
asked for meanwhile), :timer (its next try, after a failure), :stopped
\(too many failures), :napped (its nap said), :paused (its role without
labels: said), :held (the issues left for later, their branch used by
another agent: (ID TYPE TITLE LABELS) each).")

(defvar agent-workspace--loop-turned (make-hash-table :test #'eq :weakness 'key)
  "An agent to its session that had a turn, and the issues it had one on.
\(BUFFER ID...): its next issue needs a fresh session, unless it's one of
those (given back to the session that worked on it).")

(defvar agent-workspace--loop-given (make-hash-table :test #'eq :weakness 'key)
  "An agent given an issue by you while it wasn't at rest, its session used.
\(ID TITLE TIMER): its session starts again, fresh, and gets the issue
once it rests (TIMER: its next look, while what it would lose holds it).")

(defconst agent-workspace--loop-given-every 3
  "Seconds between two looks at an agent given an issue, at rest but held.
Held by what a fresh session would lose: text typed at its prompt, a
prompt queued.")

(defvar agent-workspace--loop-watches (make-hash-table :test #'equal)
  "A project to its watch, while its app is open or an agent of it loops:
a plist, :notify (file-notify's descriptors and their files), :timer
\(its look every few minutes, while one loops), :soon (a look to come,
.beads changed).")

(defvar agent-workspace--loop-starting nil
  "Non-nil while a loop starts its agent's session:
its run goes on (one you start begins it again).")

;; ====== ITS RUN ======

(defun agent-workspace-loop-p (agent)
  "Non-nil if AGENT loops."
  (agent-workspace-agent-loop agent))

(defun agent-workspace--loop-get (agent key)
  "KEY of AGENT's run."
  (plist-get (gethash agent agent-workspace--loop-runs) key))

(defun agent-workspace--loop-put (agent key value)
  "KEY of AGENT's run now VALUE."
  (puthash agent (plist-put (gethash agent agent-workspace--loop-runs) key value)
           agent-workspace--loop-runs))

(defun agent-workspace--loop-cancel (agent)
  "AGENT's try again to come, cancelled."
  (when-let* ((timer (agent-workspace--loop-get agent :timer)))
    (cancel-timer timer)
    (agent-workspace--loop-put agent :timer nil)))

(defun agent-workspace--loop-reset (agent)
  "AGENT's run begun again: no failures, not stopped, its nap to be said."
  (agent-workspace--loop-cancel agent)
  (dolist (key '(:failures :stopped :napped :held :paused))
    (agent-workspace--loop-put agent key nil)))

(defun agent-workspace--loop-active-p (agent)
  "Non-nil if AGENT's loop runs:
on, AGENT in its crew, its session running, not stopped, its crew not
paused."
  (and (agent-workspace-agent-loop agent)
       (not (agent-workspace-paused-p (agent-workspace-agent-project agent)))
       (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))
       (agent-workspace-live-p agent)
       (not (agent-workspace--loop-get agent :stopped))))

(defun agent-workspace--loop-queued-p (agent)
  "Non-nil if a message waits for AGENT's next turn (agent-shell's queue)."
  (when-let* ((buffer (agent-workspace-agent-buffer agent)))
    (and (buffer-live-p buffer)
         (local-variable-p 'agent-shell--state buffer)
         (map-elt (buffer-local-value 'agent-shell--state buffer) :pending-prompts))))

(defun agent-workspace--loop-typed-p (agent)
  "Non-nil if text is typed at AGENT's prompt, not sent:
a fresh session would lose it.  Asked of an `agent-shell' buffer only:
elsewhere `agent-shell--input' looks for a shell, and offers to make one
\(asking: a GUI Emacs waits for the answer)."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((fboundp 'agent-shell--input)))
    (with-current-buffer buffer
      (and (derived-mode-p 'agent-shell-mode)
           (condition-case nil (agent-shell--input) (error nil))))))

(defun agent-workspace--loop-at-rest-p (agent)
  "Non-nil if AGENT rests:
at the desk, done or napping, nothing queued, nothing typed at its
prompt (you're writing to it: its loop waits), nothing of it in the
background (waiting on it, or looking for it as its turn ended:
background.el), no issue you gave it waiting for its session to start
again (`agent-workspace--loop-give')."
  (and (memq (agent-workspace-agent-state agent) '(desk done nap))
       (not (gethash agent agent-workspace--loop-given))
       (agent-workspace--loop-idle-p agent)))

(defun agent-workspace--loop-idle-p (agent)
  "Non-nil if AGENT's session would lose nothing, started again now.
Nothing of it in the background, nothing queued, nothing typed at its
prompt.  Its state asked apart."
  (not (or (agent-workspace--background-p agent)
           (agent-workspace--loop-queued-p agent)
           (agent-workspace--loop-typed-p agent))))

(defun agent-workspace--loop-used-p (agent)
  "Non-nil if AGENT's session had a turn: its next issue needs a fresh one."
  (let ((buffer (agent-workspace-agent-buffer agent)))
    (and buffer (eq (car (gethash agent agent-workspace--loop-turned)) buffer))))

(defun agent-workspace--loop-fresh-p (agent id)
  "Non-nil if issue ID, given AGENT, needs a fresh session.
Its session had a turn, none on ID: ID coming back to the session that
worked on it keeps that session, its work there."
  (and (agent-workspace--loop-used-p agent)
       (not (member id (cdr (gethash agent agent-workspace--loop-turned))))))

(defun agent-workspace--loop-turn (agent)
  "AGENT's turn starts: its session noted as used, on its issue if it has one."
  (let* ((buffer (agent-workspace-agent-buffer agent))
         (turned (gethash agent agent-workspace--loop-turned))
         (issues (and (eq (car turned) buffer) (cdr turned)))
         (issue (agent-workspace-agent-issue agent)))
    (puthash agent (cons buffer (if (and issue (not (member issue issues))) (cons issue issues) issues))
             agent-workspace--loop-turned)))

(defun agent-workspace--loop-labels (agent)
  "AGENT's role's labels: the issues it's for."
  (plist-get (agent-workspace-role agent) :labels))

(defun agent-workspace--loop-beads-p (project)
  "Non-nil if PROJECT's issues are tracked with Beads (bd there to take them)."
  (and (executable-find "bd") (file-directory-p (expand-file-name ".beads" project))))

(defun agent-workspace--loop-say (agent kind text)
  "TEXT said in AGENT's room, an entry of KIND."
  (agent-workspace-room-post (agent-workspace-agent-project agent)
                             :kind kind :agent (agent-workspace-agent-name agent) :text text))

;; ====== BD ======

(defun agent-workspace--loop-line (text)
  "TEXT's first line that isn't empty, or \"no output\"."
  (or (seq-find (lambda (line) (not (string-empty-p line)))
                (mapcar #'string-trim (split-string (or text "") "\n")))
      "no output"))

(defun agent-workspace--loop-bd (agent args callback)
  "Run bd with ARGS as AGENT (BEADS_ACTOR its name), in its project.

Run bd with ARGS as AGENT (BEADS_ACTOR its name), in its project, in the
background; CALLBACK with (ok . JSON) or (error . WHY)."
  (let* ((default-directory (agent-workspace-agent-project agent))
         (process-environment (cons (concat "BEADS_ACTOR=" (agent-workspace-agent-name agent))
                                    process-environment))
         (output (generate-new-buffer " *agent-workspace loop bd*"))
         (errors (make-pipe-process :name "agent-workspace-loop-bd errors" :noquery t
                                    :buffer (generate-new-buffer " *agent-workspace loop bd errors*"))))
    (cl-flet ((done ()
                (let ((why (with-current-buffer (process-buffer errors) (buffer-string))))
                  (delete-process errors)
                  (kill-buffer (process-buffer errors))
                  (kill-buffer output)
                  why)))
      (condition-case err
          (make-process
           :name "agent-workspace-loop-bd" :buffer output :stderr errors
           :command (cons "bd" args) :connection-type 'pipe :noquery t
           :sentinel
           (lambda (process _event)
             (unless (process-live-p process)
               (let* ((text (with-current-buffer output (buffer-string)))
                      (why (done)))
                 (funcall callback
                          (if (eql (process-exit-status process) 0)
                              (condition-case nil
                                  (cons 'ok (json-parse-string text :object-type 'alist :array-type 'list
                                                               :null-object nil :false-object nil))
                                (error (cons 'error (concat "bd answered no JSON: "
                                                            (agent-workspace--loop-line text)))))
                            (cons 'error (format "bd %s failed: %s" (car args)
                                                 (agent-workspace--loop-line
                                                  (if (string-blank-p why) text why))))))))))
        (error
         (done)
         (funcall callback (cons 'error (concat "bd: " (error-message-string err)))))))))

;; ====== TAKING THE NEXT ISSUE ======

(defun agent-workspace--loop-soon (agent)
  "AGENT looks for its next issue in a moment.

AGENT looks for its next issue in a moment (once `agent-shell' is done
with its turn: a message queued for it goes first)."
  (run-at-time 0 nil #'agent-workspace--loop-look agent))

(defun agent-workspace--loop-answered (agent)
  "AGENT's bd command answered (and its answer used):
nothing running for it now.  Non-nil if a look was asked for meanwhile:
done now."
  (agent-workspace--loop-put agent :busy nil)
  (when (agent-workspace--loop-get agent :again)
    (agent-workspace--loop-put agent :again nil)
    (agent-workspace--loop-look agent)
    t))

(defun agent-workspace--loop-safely (agent function)
  "Call FUNCTION, AGENT's loop going on: an error in it, a failure."
  (condition-case err
      (funcall function)
    (error (agent-workspace--loop-failed agent (error-message-string err)))))

(defun agent-workspace--loop-look (agent &optional poll)
  "AGENT, looping and at rest, looks for its next issue:
free, it takes one or naps; its issue still in progress, it waits (for
you to look).  POLL: its look every few minutes, nothing while its bd
command runs."
  (cond
   ((not (and (agent-workspace--loop-active-p agent) (agent-workspace--loop-at-rest-p agent))))
   ;; Its bd command running: it looks again once that answers (.beads
   ;; changed meanwhile: its answer may be old). Not for its look every
   ;; few minutes, which knows of no change: that one's answer is as new,
   ;; and a bd slower than those looks never left it idle, each look
   ;; started as the one before answered.
   ((agent-workspace--loop-get agent :busy)
    (unless poll (agent-workspace--loop-put agent :again t)))
   ;; A try again to come, after a failure: it waits for it.
   ((agent-workspace--loop-get agent :timer))
   ((eq (agent-workspace-agent-state agent) 'nap) (agent-workspace--loop-claim agent))
   (t
    (agent-workspace--loop-put agent :busy t)
    (agent-workspace--loop-bd
     agent (list "list" "--status" "in_progress" "--assignee" (agent-workspace-agent-name agent)
                 "--json" "--limit" "0")
     (lambda (answer)
       ;; Its answer used even when another look was asked for meanwhile
       ;; (.beads changing, its look every few minutes), then that one:
       ;; thrown away instead, a bd slower than those never got anywhere.
       (unwind-protect
           (progn
             (agent-workspace--loop-put agent :busy nil)
             (when (and (agent-workspace--loop-active-p agent)
                        (agent-workspace--loop-at-rest-p agent))
               (agent-workspace--loop-safely
                agent
                (lambda ()
                  (pcase (if (eq (car answer) 'ok)
                             ;; Not those it gave back, bd failing: still
                             ;; its in bd until a next try is made.
                             (cons 'ok (seq-remove (lambda (issue)
                                                     (agent-workspace--give-back-of agent (alist-get 'id issue)))
                                                   (cdr answer)))
                           answer)
                    (`(error . ,why) (agent-workspace--loop-failed agent why))
                    (`(ok . ,(and doing (pred consp)))
                     ;; Its issue still in progress: it waits. One it claimed
                     ;; itself noted as its issue.
                     (unless (seq-find (lambda (issue) (equal (alist-get 'id issue) (agent-workspace-agent-issue agent)))
                                       doing)
                       (agent-workspace--note-issue agent (alist-get 'id (car doing)) (alist-get 'title (car doing)))))
                    (_
                     ;; Free: the issue it had is done (closed, or handed over).
                     (when (agent-workspace-agent-issue agent)
                       (agent-workspace--note-issue agent nil))
                     (agent-workspace--loop-claim agent)))))))
         ;; A claim it started is busy now: its own answer looks again.
         (unless (agent-workspace--loop-get agent :busy)
           (agent-workspace--loop-answered agent))))))))

(defun agent-workspace--loop-held (agent)
  "The issues AGENT left for later whose branch is still used, or nil.
Those free now are forgotten: ready for it again.  One it can't ask
about (git failing) stays."
  (agent-workspace--loop-put
   agent :held
   (seq-filter (lambda (held)
                 (condition-case nil
                     (apply #'agent-workspace--issue-held agent held)
                   (error t)))
               (agent-workspace--loop-get agent :held)))
  (agent-workspace--loop-get agent :held))

(defun agent-workspace--loop-next (agent issues)
  "The first of ISSUES, ready (bd's), AGENT can claim, none left for later.
One handed back to it first, else one nobody has.  Those left for later
that are no longer ready (closed, taken) are forgotten; not one whose
give-back bd hasn't made yet."
  (let* ((held (seq-filter (lambda (held)
                             (or (seq-some (lambda (issue) (equal (alist-get 'id issue) (car held))) issues)
                                 (agent-workspace--give-back-of agent (car held))))
                           (agent-workspace--loop-get agent :held)))
         (free (seq-remove (lambda (issue) (assoc (alist-get 'id issue) held)) issues)))
    (agent-workspace--loop-put agent :held held)
    (or (seq-find (lambda (issue) (equal (alist-get 'assignee issue) (agent-workspace-agent-name agent))) free)
        (seq-find (lambda (issue) (member (alist-get 'assignee issue) '(nil ""))) free))))

(defun agent-workspace--loop-claim (agent)
  "AGENT, free, claims the next ready issue of its role's labels.

AGENT, free, claims the next ready issue of its role's labels (bd, as
itself): one handed back to it first (open, assigned to it: bd ready
--claim skips those), else the first nobody has; takes it, or naps if
there's none.  With issues left for later (`agent-workspace--loop-held'),
the ready ones listed and the first other claimed by its id: bd ready
--claim can't leave one out.  Its worktree with changes not committed (no
branch for an issue there): found as it takes one (its branch not
opened), the issue given back, a failure; not before each look (git
status on Emacs's thread, for every napping agent at each change)."
  (if-let* ((labels (agent-workspace--loop-labels agent)))
      (progn
        (when (agent-workspace--loop-get agent :paused)
          (agent-workspace--loop-put agent :paused nil)
          (agent-workspace--loop-say agent 'note (format "▶ goes on: its role, %s, has labels again"
                                                         (agent-workspace-agent-role agent))))
        (let* ((held (agent-workspace--loop-held agent))
               (filters (list "--label-any" (string-join labels ",") "--exclude-type" "epic" "--json"))
               (claimed
                (lambda (answer)
                  (unwind-protect
                      (agent-workspace--loop-safely
                       agent
                       (lambda ()
                         (let ((issue (and (eq (car answer) 'ok) (car (cdr answer)))))
                           (cond
                            ((not (and (agent-workspace--loop-active-p agent) (agent-workspace--loop-at-rest-p agent)))
                             ;; No longer free (its loop turned off, given a message,
                             ;; put to sleep, its crew closed): the issue claimed for
                             ;; it given back.
                             (when issue (agent-workspace--bd-give-back agent (alist-get 'id issue))))
                            ;; Listed, then claimed by another first: the next.
                            ((and held (eq (car answer) 'error) (string-search "already claimed" (cdr answer)))
                             (agent-workspace--loop-put agent :again t))
                            ((eq (car answer) 'error) (agent-workspace--loop-failed agent (cdr answer)))
                            (issue (agent-workspace--loop-take agent (alist-get 'id issue) (alist-get 'title issue)
                                                               (alist-get 'issue_type issue) (alist-get 'labels issue)))
                            (t (agent-workspace--loop-nap agent))))))
                    (agent-workspace--loop-answered agent)))))
          (agent-workspace--loop-put agent :busy t)
          (agent-workspace--loop-bd
           agent (append (if held
                             (list "ready" "--limit" "0")
                           (list "ready" "--assignee" (agent-workspace-agent-name agent)))
                         filters)
           (lambda (answer)
             (let ((next (and (eq (car answer) 'ok)
                              (if held (agent-workspace--loop-next agent (cdr answer)) (cadr answer)))))
               (condition-case err
                   (cond
                    ((eq (car answer) 'error) (funcall claimed answer))
                    ;; Handed back to it, or the first not left for later:
                    ;; claimed (in progress, its).
                    (next (agent-workspace--loop-bd
                           agent (list "update" (alist-get 'id next) "--claim" "--json") claimed))
                    (held (funcall claimed '(ok)))
                    (t (agent-workspace--loop-bd agent (append (list "ready" "--claim") filters) claimed)))
                 (error (funcall claimed (cons 'error (error-message-string err))))))))))
    ;; Its role without labels now (its file being edited, broken, gone from
    ;; the branch checked out): paused, its loop kept.
    (agent-workspace--loop-pause agent)))

(defun agent-workspace--loop-pause (agent)
  "AGENT's role has no labels now: it naps, its loop on, said once;
its next look, its role's labels back, goes on
\(`agent-workspace--loop-claim')."
  (unless (eq (agent-workspace-agent-state agent) 'nap)
    (agent-workspace--set-state agent 'nap))
  (unless (agent-workspace--loop-get agent :paused)
    (agent-workspace--loop-put agent :paused t)
    (agent-workspace--loop-say agent 'note (format "⏸ paused: its role, %s, has no labels now; goes on once it has"
                                                   (agent-workspace-agent-role agent)))))

(defun agent-workspace--loop-take (agent id title &optional type labels)
  "AGENT takes issue ID (its TITLE, TYPE, LABELS), claimed for it:
its branch for it, its session fresh (if it had a turn), then given it
as t gives one.  Its branch not opened (changes there since): the issue
given back, a failure.  Its branch still used by another agent (one
handing the issue on, its turn not over yet): the issue given back, no
failure: left for later, said once, and it looks for the next one."
  ;; Claimed anew: an older give-back of it, not made yet, isn't to be.
  (agent-workspace--give-back-end agent id)
  (if-let* ((why (agent-workspace--loop-or-back
                  agent id (lambda () (agent-workspace--issue-held agent id type title labels)))))
      (progn
        (agent-workspace--loop-back agent id)
        (agent-workspace--loop-put agent :held (cons (list id type title labels) (agent-workspace--loop-get agent :held)))
        (agent-workspace--loop-say agent 'note (format "leaves %s for later: %s" id why))
        ;; Once this claim's answer is done with (`agent-workspace--loop-answered').
        (agent-workspace--loop-put agent :again t))
    (agent-workspace--loop-take-1 agent id title type)))

(defun agent-workspace--loop-back (agent id)
  "Issue ID, claimed for AGENT, given back before anything else is done.
Its next look finds it ready: given back in the background, it could find
nothing and nap, its failures never adding up, or take ID as no longer
ready (`agent-workspace--loop-next').  bd failing: said, and tried again
in the background (`agent-workspace--give-back-failed')."
  (agent-workspace--give-back-answered
   agent id (agent-workspace--bd-now (agent-workspace-agent-project agent) (agent-workspace-agent-name agent)
                                     (agent-workspace--give-back-args agent id))))

(defun agent-workspace--loop-or-back (agent id function)
  "FUNCTION's value; an error in it: issue ID, AGENT's, given back, then it."
  (condition-case err
      (funcall function)
    (error (agent-workspace--loop-back agent id)
           (signal (car err) (cdr err)))))

(defun agent-workspace--loop-take-1 (agent id title &optional type)
  "`agent-workspace--loop-take' (AGENT, ID, TITLE, TYPE), its branch free."
  (let ((woke (eq (agent-workspace-agent-state agent) 'nap)))
    (agent-workspace--loop-put agent :napped nil)
    (agent-workspace--loop-or-back agent id (lambda () (agent-workspace-give agent id title type)))
    (agent-workspace--loop-say agent 'issue (format "%s %s: %s" (if woke "woke up, took" "took") id title))
    (when (agent-workspace--loop-used-p agent)
      (let ((agent-workspace--loop-starting t)
            (agent-workspace--issue-prompt-follows t))
        (agent-workspace--start agent)))
    ;; Its session not started: stuck, a failure (tried again).
    (when (agent-workspace-live-p agent)
      (agent-workspace--loop-prompt agent))))

(defun agent-workspace--loop-prompt (agent)
  "AGENT given its issue, as t gives one: \"Work on ID: TITLE\".
Not sent, a failure."
  (condition-case err
      (agent-workspace-send agent (agent-workspace--issue-prompt-to agent (agent-workspace-agent-issue agent)
                                                                   (agent-workspace-agent-issue-title agent))
                            :submit t)
    (error (agent-workspace--loop-failed agent (concat "its prompt: " (error-message-string err))))))

(defun agent-workspace--loop-nap (agent)
  "AGENT, free, found no issue for it: it naps, said once.
One left for later: there's something to do still, it stays as it is."
  (unless (agent-workspace--loop-get agent :held)
    (unless (eq (agent-workspace-agent-state agent) 'nap)
      (agent-workspace--set-state agent 'nap))
    (unless (agent-workspace--loop-get agent :napped)
      (agent-workspace--loop-put agent :napped t)
      (agent-workspace--loop-say agent 'note (concat "☾ " (agent-workspace-state-text agent)))
      (run-hook-with-args 'agent-workspace-nap-functions agent))))

;; ====== AN ISSUE YOU GIVE ======

(defun agent-workspace--loop-given-id (agent)
  "The issue given AGENT that waits for its session to start again, or nil."
  (car (gethash agent agent-workspace--loop-given)))

(defun agent-workspace--loop-rested (agent)
  "AGENT at rest, its turn's end's look at its background work finding none.
Its loop looks for its next issue; an issue you gave it meanwhile gets
its fresh session.  Both waited for that look (background.el)."
  (when (agent-workspace-agent-loop agent)
    (agent-workspace--loop-soon agent))
  (when (gethash agent agent-workspace--loop-given)
    (run-at-time 0 nil #'agent-workspace--loop-give-due agent)))

(defun agent-workspace--loop-give-ready-p (agent)
  "Non-nil if AGENT's session can start again now, losing nothing.
At the desk, done, napping or stuck, and idle
\(`agent-workspace--loop-idle-p')."
  (and (memq (agent-workspace-agent-state agent) '(desk done nap stuck))
       (agent-workspace--loop-idle-p agent)))

(defun agent-workspace--loop-give (agent id title)
  "AGENT, given issue ID (its TITLE) by you, needs a fresh session for it.
Started again, then sent \"Work on ID: TITLE\", as its loop takes one:
now if it rests (`sent'), else once it does (`queued'): its turn over,
nothing of it left in the background, queued or typed at its prompt.
A user error, ID given back, if its session didn't start now."
  (if (agent-workspace--loop-give-ready-p agent)
      (progn (agent-workspace--loop-give-start agent id title t)
             'sent)
    (puthash agent (list id title nil) agent-workspace--loop-given)
    'queued))

(defun agent-workspace--loop-give-start (agent id title &optional now)
  "AGENT's session started again, fresh, for issue ID; then sent it.
TITLE, its title.  The room says it: \"started again, fresh: given ID\".
Its session not started (AGENT stuck, saying why): ID given back, a user
error if NOW (given now), else said in the room."
  (if (let ((agent-workspace--issue-prompt-follows t))
        (agent-workspace-restart agent (concat "given " id)))
      (condition-case err
          (agent-workspace-send agent (agent-workspace--issue-prompt-to agent id title) :submit t)
        (error (if now
                   (signal (car err) (cdr err))
                 (agent-workspace--loop-say agent 'note (format "didn't get %s: %s" id (error-message-string err))))))
    (agent-workspace--give-back agent)
    (if now
        (user-error "%s not given to %s: its session didn't start" id (agent-workspace-agent-name agent))
      (agent-workspace--loop-say agent 'note (format "gave %s back: its session didn't start" id)))))

(defun agent-workspace--loop-give-due (agent)
  "AGENT, given an issue while it wasn't at rest: started again for it if it is.
Out of its crew, asleep, gone home, or the issue no longer its (given
back, closed): no more.  Working, its hand raised, waiting on its
background work: its next state looks again.  At rest, but text typed at
its prompt or a prompt queued: looked at again in a few seconds."
  (pcase-let ((`(,id ,title ,timer) (gethash agent agent-workspace--loop-given)))
    (when timer
      (cancel-timer timer))
    (cond
     ((not id))
     ((not (and (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))
                (agent-workspace-live-p agent)
                (equal id (agent-workspace-agent-issue agent))))
      (remhash agent agent-workspace--loop-given))
     ((agent-workspace--loop-give-ready-p agent)
      (remhash agent agent-workspace--loop-given)
      (agent-workspace--loop-give-start agent id title))
     ((memq (agent-workspace-agent-state agent) '(desk done nap stuck))
      (puthash agent (list id title (run-at-time agent-workspace--loop-given-every nil
                                                 #'agent-workspace--loop-give-due agent))
               agent-workspace--loop-given))
     (t (puthash agent (list id title nil) agent-workspace--loop-given)))))

;; ====== FAILURES ======

(defun agent-workspace--loop-failed (agent why)
  "AGENT's loop failed, WHY:
it tries again in a moment, or stops after too many in a row."
  (let ((n (1+ (or (agent-workspace--loop-get agent :failures) 0))))
    (agent-workspace--loop-put agent :failures n)
    (if (>= n agent-workspace-loop-failures)
        (agent-workspace--loop-stop agent n why)
      (agent-workspace--loop-cancel agent)
      (agent-workspace--loop-say agent 'note (format "↻ tries again in %ss: %d of %d failures in a row"
                                                     agent-workspace-loop-retry n agent-workspace-loop-failures))
      (agent-workspace--loop-put agent :timer (run-at-time agent-workspace-loop-retry nil
                                                           #'agent-workspace--loop-retry agent)))))

(defun agent-workspace--loop-stuck (agent)
  "AGENT, looping, got stuck (its turn's error, its session not started):
a failure, if it still is.  Run once its error is set."
  (when (and (eq (agent-workspace-agent-state agent) 'stuck)
             (agent-workspace-agent-loop agent)
             (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))
             (not (agent-workspace--loop-get agent :stopped))
             (not (agent-workspace--loop-get agent :timer)))
    (agent-workspace--loop-failed agent (car (split-string (or (agent-workspace-agent-error agent) "an error")
                                                           "\n")))))

(defun agent-workspace--loop-retry (agent)
  "AGENT tries again after a failure:
stuck, the same issue again in its session (started again if it has
none); at rest, it looks again."
  (agent-workspace--loop-put agent :timer nil)
  (when (and (agent-workspace-agent-loop agent)
             (memq agent (agent-workspace-agents (agent-workspace-agent-project agent)))
             (not (agent-workspace--loop-get agent :stopped)))
    (pcase (agent-workspace-agent-state agent)
      ('stuck
       ;; Its session started again if it has none, or no issue (then, at
       ;; the desk, it looks).
       (unless (and (agent-workspace-agent-issue agent) (buffer-live-p (agent-workspace-agent-buffer agent)))
         (let ((agent-workspace--loop-starting t)
               (agent-workspace--issue-prompt-follows t))
           (agent-workspace--start agent)))
       (when (and (agent-workspace-agent-issue agent) (agent-workspace-live-p agent))
         (agent-workspace--loop-prompt agent)))
      ((or 'desk 'done 'nap) (agent-workspace--loop-look agent)))))

(defun agent-workspace--loop-start-again (agent)
  "AGENT, stuck, its loop turned on by you: tried again now, as after a failure.
The issue it holds gone on with, if it's still in progress and its (bd
asked, waited for: it may have been stuck for long); else the next one."
  (when-let* ((id (agent-workspace-agent-issue agent))
              (name (agent-workspace-agent-name agent))
              (shown (agent-workspace--flow-bd (agent-workspace-agent-project agent) name "show" id "--json"))
              ;; bd not saying: still its.
              ((consp shown)))
    (unless (and (equal (alist-get 'status (car shown)) "in_progress")
                 (equal (alist-get 'assignee (car shown)) name))
      (agent-workspace--note-issue agent nil)))
  (agent-workspace--loop-retry agent))

(defun agent-workspace--loop-stop (agent n why)
  "AGENT stops looping after N failures in a row, the last WHY:
stuck, saying so (its loop stays on; what starts it again: the top of
this file)."
  (let ((text (format "stopped looping, %d failures in a row: %s" n why)))
    (agent-workspace--loop-cancel agent)
    (agent-workspace--loop-put agent :stopped t)
    (setf (agent-workspace-agent-error agent) text)
    (if (eq (agent-workspace-agent-state agent) 'stuck)
        (progn (agent-workspace--changed agent 'state)
               (agent-workspace--loop-say agent 'stuck (concat "stuck: " text)))
      ;; Said by the room as it's stuck.
      (agent-workspace--set-state agent 'stuck))
    (agent-workspace--loop-watch-update (agent-workspace-agent-project agent))))

;; ====== WATCHING ITS ISSUES ======

(defun agent-workspace--loop-look-all (project &optional poll)
  "PROJECT's looping agents at rest look for their next issue.

PROJECT's looping agents at rest look for their next issue (a nap that
finds nothing says nothing).  POLL: their look every few minutes
\(`agent-workspace--loop-look')."
  (dolist (agent (agent-workspace-agents project))
    (when (and (agent-workspace--loop-active-p agent) (agent-workspace--loop-at-rest-p agent))
      (agent-workspace--loop-look agent poll))))

(defun agent-workspace--loop-changed (project)
  "PROJECT's .beads changed, by anyone:
its looping agents look in a moment, and its app's issue list is fetched
again (a burst of changes: once each)."
  (when-let* ((watch (gethash project agent-workspace--loop-watches)))
    (agent-workspace--loop-notify project watch)
    ;; The list's own timer: a crew agent's bd command, also in the burst,
    ;; puts it sooner, its fetch noted as that agent's (the room says what
    ;; it did), and fetches once.
    (agent-workspace--issues-refresh-soon project nil agent-workspace--loop-debounce)
    (when-let* ((timer (plist-get watch :soon)))
      (cancel-timer timer))
    (puthash project (plist-put watch :soon (run-at-time agent-workspace--loop-debounce nil
                                                         #'agent-workspace--loop-look-all project))
             agent-workspace--loop-watches)))

(defun agent-workspace--loop-notify-event (project entry event)
  "EVENT of ENTRY, one of PROJECT's .beads watches (DESCRIPTOR . FILE).

EVENT of ENTRY, one of PROJECT's .beads watches (DESCRIPTOR . FILE): its
.beads changed.  ENTRY ended (its file removed or replaced): forgotten at
once, as its descriptor, a number with kqueue, is then given to the next
watch made, another project's maybe; its file watched again once
file-notify is done with it.  One ended by us, forgotten already:
nothing."
  (if (not (eq (nth 1 event) 'stopped))
      (agent-workspace--loop-changed project)
    (when-let* ((watch (gethash project agent-workspace--loop-watches))
                ((memq entry (plist-get watch :notify))))
      (plist-put watch :notify (delq entry (plist-get watch :notify)))
      (run-at-time 0 nil #'agent-workspace--loop-changed project))))

(defun agent-workspace--loop-notify (project watch)
  "WATCH's file-notify watches of PROJECT's .beads.

WATCH's file-notify watches of PROJECT's .beads (the folder: files made
there; its last-touched: what bd changes), added where missing or gone."
  (let* ((beads (expand-file-name ".beads" project))
         (watches (seq-filter (lambda (entry) (file-notify-valid-p (car entry))) (plist-get watch :notify))))
    (dolist (file (list beads (expand-file-name "last-touched" beads)))
      (when (and (file-exists-p file) (not (rassoc file watches)))
        (let ((entry (cons nil file)))
          (when-let* ((descriptor (condition-case nil
                                      (file-notify-add-watch
                                       file '(change)
                                       (lambda (event) (agent-workspace--loop-notify-event project entry event)))
                                    (error nil))))
            (setcar entry descriptor)
            (push entry watches)))))
    (puthash project (plist-put watch :notify watches) agent-workspace--loop-watches)))

(defun agent-workspace--loop-watch-update (project)
  "PROJECT's .beads watched while needed, looked at every few minutes.

PROJECT's .beads watched while its app is open (its issue list fetched
again as it changes) or an agent of it loops (its session running), one
watch for both; looked at every few minutes while one loops.  Neither:
not watched."
  (let* ((key (agent-workspace--root project))
         (looping (seq-some #'agent-workspace--loop-active-p (agent-workspace-agents key)))
         (watch (gethash key agent-workspace--loop-watches))
         (timer (plist-get watch :timer)))
    (cond
     ((not (or looping (agent-workspace--app key)))
      (agent-workspace--loop-unwatch key))
     ((and looping (not timer))
      (let ((minutes agent-workspace-loop-check))
        (puthash key (plist-put watch :timer (and (numberp minutes) (> minutes 0)
                                                  (run-at-time (* 60 minutes) (* 60 minutes)
                                                               #'agent-workspace--loop-look-all key 'poll)))
                 agent-workspace--loop-watches)))
     ((and timer (not looping))
      (cancel-timer timer)
      (puthash key (plist-put watch :timer nil) agent-workspace--loop-watches))
     ((not watch)
      (puthash key (list :timer nil) agent-workspace--loop-watches)))
    (when (and (not watch) (gethash key agent-workspace--loop-watches))
      (agent-workspace--loop-notify key (gethash key agent-workspace--loop-watches)))))

(defun agent-workspace--loop-unwatch (project)
  "PROJECT's .beads no longer watched."
  (when-let* ((watch (gethash project agent-workspace--loop-watches)))
    (dolist (entry (plist-get watch :notify))
      (condition-case nil (file-notify-rm-watch (car entry)) (error nil)))
    (dolist (key '(:timer :soon))
      (when-let* ((timer (plist-get watch key)))
        (cancel-timer timer)))
    (remhash project agent-workspace--loop-watches)))

;; ====== ITS HOOKS ======

(defun agent-workspace--loop-state-h (agent old new)
  "AGENT's state changed from OLD to NEW:
its turn's end, a look (that or its background work's end, one for the
looping agents that left an issue for later too: it may have let go of its
branch); stuck, a failure.  In
`agent-workspace-state-change-functions'."
  (when (and (memq old '(working hand waiting)) (not (memq new '(working hand))))
    (dolist (other (remq agent (agent-workspace-agents (agent-workspace-agent-project agent))))
      (when (agent-workspace--loop-get other :held)
        (agent-workspace--loop-soon other))))
  (when (eq new 'working)
    (agent-workspace--loop-turn agent))
  ;; After `agent-shell' is done with its turn, as its loop's look: a
  ;; message queued for it goes first.
  (when (gethash agent agent-workspace--loop-given)
    (run-at-time 0 nil #'agent-workspace--loop-give-due agent))
  (when (agent-workspace-agent-loop agent)
    (when (memq new '(working hand asleep home))
      (agent-workspace--loop-cancel agent))
    (when (and (memq old '(working hand)) (memq new '(desk done)))
      ;; A turn that ended without an error: the row of failures broken.
      (agent-workspace--loop-put agent :failures nil)
      (agent-workspace--loop-put agent :stopped nil))
    (pcase new
      ((or 'desk 'done) (agent-workspace--loop-soon agent))
      ;; Its error is set after: read then.
      ('stuck (unless (agent-workspace--loop-get agent :stopped)
                (run-at-time 0 nil #'agent-workspace--loop-stuck agent))))
    (agent-workspace--loop-watch-update (agent-workspace-agent-project agent))))

(defun agent-workspace--loop-changed-h (agent what)
  "AGENT's WHAT changed: a session you started, its run begun again;
gone from its crew, its run ended.  In
`agent-workspace-change-functions'."
  (pcase what
    ('session
     (unless agent-workspace--loop-starting
       (agent-workspace--loop-reset agent)))
    ((or 'forgotten 'closed)
     (agent-workspace--loop-cancel agent)
     (agent-workspace--loop-watch-update (agent-workspace-agent-project agent)))))

(defun agent-workspace--loop-closing-h (project)
  "PROJECT's crew closing: its issues no longer watched.
In `agent-workspace-closing-functions'."
  (agent-workspace--loop-unwatch (agent-workspace--root project)))

(defun agent-workspace--loop-created-h (agent what)
  "AGENT just made (c, a crew, bin/agent-workspace new, Lisp; WHAT: `created'):
its loop on, said in the room after it joined, with
`agent-workspace-loop', if its role has labels and its project's issues
are Beads'.  Not one made for one job (once.el), nor one started again
from crew.json: its loop as crew.json says.  In
`agent-workspace-change-functions'."
  (when (and (eq what 'created)
             agent-workspace-loop
             (not (bound-and-true-p agent-workspace--crew-loading))
             (not (agent-workspace-agent-loop agent))
             (not (agent-workspace-once-p agent))
             (agent-workspace--loop-labels agent)
             (agent-workspace--loop-beads-p (agent-workspace-agent-project agent)))
    (agent-workspace-loop-set agent t)))

;; After the others: the room says it joined first, crew.json keeps it.

;; ====== WHAT YOU DO ======

(defun agent-workspace-loop-set (agent on &optional why)
  "Turn AGENT's loop ON (non-nil) or off (WHY: said in the room).
On, once free it takes the next ready issue of its role's labels (now,
if it is); off, it no longer does (a napping one is at the desk).  On for
a stuck one, its loop on already or not: started again
\(`agent-workspace--loop-start-again').  Return ON."
  (let* ((on (and on t))
         (project (agent-workspace-agent-project agent))
         (changed (not (eq on (agent-workspace-agent-loop agent))))
         (again (and on (eq (agent-workspace-agent-state agent) 'stuck))))
    (when (and on changed)
      (when (agent-workspace-once-p agent)
        (user-error "%s was made for one job: it doesn't loop" (agent-workspace-agent-name agent)))
      (unless (agent-workspace--loop-labels agent)
        (user-error "%s's role, %s, has no labels: no issue is its to take"
                    (agent-workspace-agent-name agent) (agent-workspace-agent-role agent)))
      (unless (agent-workspace--loop-beads-p project)
        (user-error "%s doesn't track its issues with Beads: a loop takes them"
                    (file-name-nondirectory (directory-file-name project)))))
    (when (or changed again)
      (setf (agent-workspace-agent-loop agent) on)
      (agent-workspace--loop-reset agent)
      (when changed
        (agent-workspace--changed agent 'loop))
      (agent-workspace--loop-say
       agent 'note (cond ((not on) (concat "stopped looping" (if why (concat ": " why) "")))
                         (changed (format "↻ loops: once free, takes the next ready %s issue"
                                          (string-join (agent-workspace--loop-labels agent) " or ")))
                         (t "↻ loops again")))
      (cond (again (agent-workspace--loop-start-again agent))
            (on (agent-workspace--loop-soon agent))
            ((eq (agent-workspace-agent-state agent) 'nap) (agent-workspace--set-state agent 'desk)))
      (agent-workspace--loop-watch-update project))
    on))

(defun agent-workspace-loop-here ()
  "Turn the agent's loop on or off (L):
looping, once free it takes the next ready issue of its role by itself,
or naps."
  (interactive)
  (let* ((agent (agent-workspace--current))
         (name (agent-workspace-agent-name agent)))
    (if (agent-workspace-loop-set agent (not (agent-workspace-agent-loop agent)))
        (message "%s loops: once free, it takes the next ready %s issue%s" name
                 (string-join (agent-workspace--loop-labels agent) " or ")
                 (if (agent-workspace-live-p agent) "" " (once woken: s)"))
      (message "%s no longer loops" name))))

(defun agent-workspace-loop-wake (agent)
  "Wake AGENT if it naps:
it looks for its next issue now, as when its project's issues change
\(one ready, it takes it; none, it naps on, saying nothing).  For other
parts (the inbox).  Non-nil if it was napping."
  (when (and (eq (agent-workspace-agent-state agent) 'nap)
             (agent-workspace--loop-active-p agent))
    (agent-workspace--loop-look agent)
    t))

;; Looping, it takes its issues itself: never offered one in the room
;; (handover.el).

(provide 'agent-workspace-loops)

;;; agent-workspace-loops.el ends here
