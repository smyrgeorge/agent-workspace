;;; agent-workspace-stalls-tests.el --- Tests for Agent workspace: stalls  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-stalls.el: an agent's work stalled.  No progress for
;; the set time (a tool call, its state, a commit on its branch), a
;; command run much longer than it usually takes (its history in the
;; crew's log), never with a hand raised, at rest or with no issue; its
;; commands timed from agent-shell's events stood in for, and written in
;; the log; when the stalls next change.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defconst agent-workspace-test-stalls--now 1797600000.0
  "The tests' now: a `float-time'.")

(defun agent-workspace-test-stalls--agent (name state &optional issue)
  "An agent NAME in STATE, holding ISSUE, of no crew."
  (agent-workspace--make-agent :name name :role "builder" :colour "blue" :state state :issue issue
                               :issue-title (and issue (concat "Issue " issue)) :project "/nowhere/"))

(defun agent-workspace-test-stalls--tool (agent id kind status at &rest keys)
  "AGENT's tool call ID of KIND (ACP's) updated with STATUS, AT a time.
KEYS: its :title, :command, :raw-input."
  (agent-workspace--stalls-tool-call
   agent `((:tool-call-id . ,id)
           (:tool-call . ((:kind . ,kind) (:status . ,status)
                          (:title . ,(plist-get keys :title))
                          (:command . ,(plist-get keys :command))
                          (:raw-input . ,(plist-get keys :raw-input)))))
   at))

(defun agent-workspace-test-stalls--minutes (n)
  "N minutes after the tests' now."
  (+ agent-workspace-test-stalls--now (* 60 n)))

(defun agent-workspace-test-stalls--history (&rest runs)
  "The crew's log's entries, newest first: RUNS ((COMMAND SECONDS DAYS-AGO)...)."
  (mapcar (pcase-lambda (`(,command ,seconds ,ago))
            (list :time (- agent-workspace-test-stalls--now (* ago 86400)) :kind 'command
                  :agent "ada" :role "builder" :command command :seconds seconds))
          runs))

(defmacro agent-workspace-test-stalls (&rest body)
  "BODY with no agent's progress known, the set time 20 minutes, the crew's
log `entries' (bound in BODY, nil) and what it's written (`written',
newest first)."
  (declare (indent 0))
  `(let ((agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key))
         (agent-workspace-stall-minutes 20)
         (entries nil)
         (written nil))
     (ignore entries written)
     (cl-letf (((symbol-function 'agent-workspace-log-entries) (lambda (_project) entries))
               ((symbol-function 'agent-workspace--log-member-p) #'always)
               ((symbol-function 'agent-workspace--log-agent)
                (lambda (agent kind &rest keys)
                  (push (append (list :kind kind :agent (agent-workspace-agent-name agent)) keys) written))))
       ,@body)))

(defun agent-workspace-test-stalls--worktree (name)
  "A git repository with a commit and a worktree of it, NAME: its folder."
  (let* ((dir (file-name-as-directory (file-truename (make-temp-file (agent-workspace-test-tmp-file "aws-") t))))
         (worktree (expand-file-name name dir))
         (default-directory dir))
    (write-region "hello\n" nil "README")
    (dolist (args `(("init" "-q" "-b" "main") ("add" ".")
                    ("-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first")
                    ("worktree" "add" "-q" "-b" ,(concat "agent/" name) ,worktree)))
      (with-temp-buffer
        (unless (eql 0 (apply #'call-process "git" nil t nil args))
          (error "git %S: %s" args (buffer-string)))))
    (file-name-as-directory worktree)))

;; ====== NO PROGRESS ======

(ert-deftest agent-workspace-stalls/no-progress-for-the-set-time ()
  "An agent holding an issue, working, with no tool call for the set time
\(20 minutes) is stalled: since its last tool call, on what it was (its
title).  A tool call, a change of its state, a commit on its branch move
it again.  The set time 0: never."
  (agent-workspace-test-stalls
    (let ((ada (agent-workspace-test-stalls--agent "ada" 'working "p-1")))
      (agent-workspace-test-stalls--tool ada "t1" "read" "completed" agent-workspace-test-stalls--now
                                         :title "Read lexer.el")
      (should-not (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 19)))
      (let ((stall (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 21))))
        (should (eq (plist-get stall :agent) ada))
        (should (equal (plist-get stall :issue) "p-1"))
        (should (equal (plist-get stall :on) "Read lexer.el"))
        (should (= (plist-get stall :seconds) (* 21 60)))
        (should-not (plist-get stall :command)))
      ;; A sub-agent's update is a tool call of its session's too.
      (agent-workspace-test-stalls--tool ada "t2" "search" "in_progress" (agent-workspace-test-stalls--minutes 15)
                                         :title "Grep lexer")
      (should-not (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 30)))
      (should (equal (plist-get (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 36)) :on)
                     "Grep lexer"))
      ;; Its state changed (a hand raised and answered): it moved.
      (cl-letf (((symbol-function 'float-time) (lambda (&rest _) (agent-workspace-test-stalls--minutes 40))))
        (agent-workspace--stalls-state-h ada 'hand 'working))
      (should-not (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 59)))
      (should (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 61)))
      (let ((agent-workspace-stall-minutes 0))
        (should-not (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 600))))
      ;; Its issue's title when no tool call said what it's on.
      (let ((ken (agent-workspace-test-stalls--agent "ken" 'working "p-2")))
        (agent-workspace--stalls-get ken agent-workspace-test-stalls--now)
        (should (equal (plist-get (agent-workspace--stall ken (agent-workspace-test-stalls--minutes 25)) :on)
                       "Issue p-2"))))))

(ert-deftest agent-workspace-stalls/a-commit-is-progress ()
  "A commit on its branch (its worktree's HEAD moved: its reflog's time,
read from its files) is progress: no tool call for 25 minutes, a commit 10
minutes ago, not stalled."
  (agent-workspace-test-stalls
    (let* ((worktree (agent-workspace-test-stalls--worktree "ada"))
           (now (float-time))
           (ada (agent-workspace-test-stalls--agent "ada" 'working "p-1"))
           (reflog (agent-workspace--worktree-git-path worktree "logs/HEAD")))
      (setf (agent-workspace-agent-worktree ada) worktree)
      (should (file-exists-p reflog))
      (agent-workspace--stalls-get ada (- now (* 25 60)))
      (set-file-times reflog (seconds-to-time (- now (* 10 60))))
      (should (< (abs (- (agent-workspace--stalls-committed ada) (- now 600))) 1))
      (should-not (agent-workspace--stall ada now))
      (set-file-times reflog (seconds-to-time (- now (* 22 60))))
      (should (< (abs (- (plist-get (agent-workspace--stall ada now) :seconds) (* 22 60))) 1))
      ;; No worktree, or not one: no commit known.
      (setf (agent-workspace-agent-worktree ada) temporary-file-directory)
      (should-not (agent-workspace--stalls-committed ada))
      (should (< (abs (- (plist-get (agent-workspace--stall ada now) :seconds) (* 25 60))) 1)))))

(ert-deftest agent-workspace-stalls/never-with-a-hand-at-rest-or-no-issue ()
  "Its hand raised, it waits on you: never stalled; nor at the desk, done,
napping, stuck, asleep, gone, waking, nor working on no issue.  Waiting
on its background work, it is: on the command it left running there, else
on what it waits on."
  (agent-workspace-test-stalls
    (let ((late (agent-workspace-test-stalls--minutes 90)))
      (dolist (state '(hand desk done nap stuck asleep home waking))
        (let ((agent (agent-workspace-test-stalls--agent "ada" state "p-1")))
          (agent-workspace--stalls-get agent agent-workspace-test-stalls--now)
          (should-not (agent-workspace--stall agent late))))
      (let ((agent (agent-workspace-test-stalls--agent "ada" 'working)))
        (agent-workspace--stalls-get agent agent-workspace-test-stalls--now)
        (should-not (agent-workspace--stall agent late)))
      (let ((rex (agent-workspace-test-stalls--agent "rex" 'waiting "p-3"))
            (tim (agent-workspace-test-stalls--agent "tim" 'waiting "p-4")))
        ;; The test run it left running in the background: its tool call
        ;; over at once.
        (agent-workspace-test-stalls--tool rex "b1" "execute" "completed" agent-workspace-test-stalls--now
                                           :title "Run the tests" :command "tests/run.sh all"
                                           :raw-input '((command . "tests/run.sh all") (run_in_background . t)))
        (let ((stall (agent-workspace--stall rex (agent-workspace-test-stalls--minutes 22))))
          (should (equal (plist-get stall :on) "tests/run.sh all"))
          (should (= (plist-get stall :seconds) (* 22 60)))
          (should-not (plist-get stall :command)))
        (agent-workspace--stalls-get tim agent-workspace-test-stalls--now)
        (cl-letf (((symbol-function 'agent-workspace--background-words) (lambda (_) "1 sub-agent")))
          (should (equal (plist-get (agent-workspace--stall tim (agent-workspace-test-stalls--minutes 22)) :on)
                         "waiting on 1 sub-agent")))))))

;; ====== ITS COMMANDS ======

(ert-deftest agent-workspace-stalls/a-command-run-longer-than-usual ()
  "A command running: stalled once it has run 3 times its median over the
last 7 days (the crew's log's, one before left out), never under 5
minutes; one with no history, after the set time; the one run longest.
Its blanks one space: the same command."
  (agent-workspace-test-stalls
    (setq entries (agent-workspace-test-stalls--history
                   '("tests/run.sh all" 280 1) '("tests/run.sh all" 300 2) '("tests/run.sh all" 320 3)
                   '("tests/run.sh all" 9000 8) '("make compile" 20 1)))
    (should (= (agent-workspace--stall-usual "/nowhere/" "tests/run.sh all" agent-workspace-test-stalls--now) 300))
    (should-not (agent-workspace--stall-usual "/nowhere/" "make lint" agent-workspace-test-stalls--now))
    (should (= (agent-workspace--stall-limit 300) 900))
    (should (= (agent-workspace--stall-limit 20) 300))
    (should (= (agent-workspace--stall-limit nil) 1200))
    (let ((agent-workspace-stall-minutes 3))
      (should (= (agent-workspace--stall-limit 20) 180)))
    (let ((ada (agent-workspace-test-stalls--agent "ada" 'working "p-1"))
          (ken (agent-workspace-test-stalls--agent "ken" 'working "p-2"))
          (rob (agent-workspace-test-stalls--agent "rob" 'working "p-3")))
      (agent-workspace-test-stalls--tool ada "c1" "execute" "in_progress" agent-workspace-test-stalls--now
                                         :title "Run the tests" :command "tests/run.sh   all\n")
      (should-not (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 14)))
      (let ((stall (agent-workspace--stall ada (agent-workspace-test-stalls--minutes 16))))
        (should (equal (plist-get stall :on) "tests/run.sh all"))
        (should (= (plist-get stall :seconds) (* 16 60)))
        (should (= (plist-get stall :usual) 300))
        (should (plist-get stall :command)))
      ;; No history: the set time, whatever came before.
      (agent-workspace-test-stalls--tool ken "c2" "execute" "in_progress" (agent-workspace-test-stalls--minutes -1)
                                         :command "make lint")
      (should-not (agent-workspace--stall ken (agent-workspace-test-stalls--minutes 16)))
      (should (equal (plist-get (agent-workspace--stall ken (agent-workspace-test-stalls--minutes 21)) :on)
                     "make lint"))
      ;; Usually 20 seconds: stalled at 5 minutes, not before.
      (agent-workspace-test-stalls--tool rob "c3" "execute" "in_progress" (agent-workspace-test-stalls--minutes 1)
                                         :command "make compile")
      (should-not (agent-workspace--stall rob (agent-workspace-test-stalls--minutes 5)))
      (should (agent-workspace--stall rob (agent-workspace-test-stalls--minutes 7)))
      ;; Two at once: the one run longest past its limit.
      (agent-workspace-test-stalls--tool rob "c4" "execute" "in_progress" (agent-workspace-test-stalls--minutes 2)
                                         :command "make compile")
      (should (= (plist-get (agent-workspace--stall rob (agent-workspace-test-stalls--minutes 8)) :seconds) (* 7 60)))
      ;; The crew: the longest first.
      (cl-letf (((symbol-function 'agent-workspace-agents) (lambda (&rest _) (list ada ken rob))))
        (should (equal (mapcar (lambda (stall) (agent-workspace-agent-name (plist-get stall :agent)))
                               (agent-workspace--stalls nil (agent-workspace-test-stalls--minutes 21)))
                       '("ken" "ada" "rob")))))))

(ert-deftest agent-workspace-stalls/its-commands-timed-and-logged ()
  "A command's time, from its tool call's first update to its last, written
in the crew's log if 10 seconds or more (its blanks one space, its command
line the latest it was given: \"Terminal\" first, then it); from its
permission's answer if it asked; one left running in the background
not (its tool call over at once): what it's on.  Its turn over, its
commands forgotten; a turn starting, what it left running before; a hand
answered keeps it.  agent-shell's events reach it through activity.el."
  (agent-workspace-test-stalls
    (let ((ada (agent-workspace-test-stalls--agent "ada" 'working "p-1"))
          (start agent-workspace-test-stalls--now))
      (agent-workspace-test-stalls--tool ada "c1" "execute" "pending" start :command "make  test")
      (agent-workspace-test-stalls--tool ada "c1" "execute" "in_progress" (+ start 5) :command "make  test")
      (should (equal (mapcar #'cadr (plist-get (agent-workspace--stalls-get ada) :commands)) '("make test")))
      (agent-workspace-test-stalls--tool ada "c1" "execute" "completed" (+ start 30) :command "make  test")
      (should-not (plist-get (agent-workspace--stalls-get ada) :commands))
      (should (equal written '((:kind command :agent "ada" :command "make test" :seconds 30))))
      ;; Its command line after its first update, as Claude Code sends it:
      ;; "Terminal" first.
      (agent-workspace-test-stalls--tool ada "c0" "execute" "pending" start :title "Terminal")
      (agent-workspace-test-stalls--tool ada "c0" "execute" "in_progress" (+ start 2) :title "Run the linter"
                                         :command "make lint")
      (should (equal (mapcar #'cadr (plist-get (agent-workspace--stalls-get ada) :commands)) '("make lint")))
      (agent-workspace-test-stalls--tool ada "c0" "execute" "completed" (+ start 12) :command "make lint")
      (should (equal (car written) '(:kind command :agent "ada" :command "make lint" :seconds 12)))
      (setq written (cdr written))
      ;; Quick: not written.
      (agent-workspace-test-stalls--tool ada "c2" "execute" "in_progress" start :command "git status")
      (agent-workspace-test-stalls--tool ada "c2" "execute" "failed" (+ start 5) :command "git status")
      (should (= (length written) 1))
      ;; Asked first: from its answer.
      (agent-workspace-test-stalls--tool ada "c3" "execute" "pending" start :command "npm install")
      (agent-workspace--stalls-answered ada '((:tool-call-id . "c3")) (+ start 100))
      (agent-workspace-test-stalls--tool ada "c3" "execute" "completed" (+ start 130) :command "npm install")
      (should (equal (car written) '(:kind command :agent "ada" :command "npm install" :seconds 30)))
      ;; In the background: its tool call over at once, not written.
      (agent-workspace-test-stalls--tool ada "b1" "execute" "pending" start :command "tests/run.sh all")
      (agent-workspace-test-stalls--tool ada "b1" "execute" "completed" (+ start 60) :command "tests/run.sh all"
                                         :raw-input '((command . "tests/run.sh all") (run_in_background . t)))
      (should (= (length written) 2))
      (should-not (plist-get (agent-workspace--stalls-get ada) :commands))
      (should (equal (plist-get (agent-workspace--stalls-get ada) :left) (cons "tests/run.sh all" start)))
      ;; Not a command: progress alone.
      (agent-workspace-test-stalls--tool ada "e1" "edit" "in_progress" (+ start 70) :title "Edit lexer.el")
      (should-not (plist-get (agent-workspace--stalls-get ada) :commands))
      (should (= (plist-get (agent-workspace--stalls-get ada) :heard) (+ start 70)))
      ;; A hand answered: its turn goes on, what it left running kept.
      (agent-workspace--stalls-state-h ada 'hand 'working)
      (should (plist-get (agent-workspace--stalls-get ada) :left))
      ;; Its turn over: its commands running forgotten (cut off), what it
      ;; left running kept for its wait; its next turn forgets that.
      (agent-workspace-test-stalls--tool ada "c4" "execute" "in_progress" start :command "make lint")
      (agent-workspace--stalls-state-h ada 'working 'waiting)
      (should-not (plist-get (agent-workspace--stalls-get ada) :commands))
      (should (plist-get (agent-workspace--stalls-get ada) :left))
      (agent-workspace--stalls-state-h ada 'waiting 'working)
      (should-not (plist-get (agent-workspace--stalls-get ada) :left))
      ;; Through activity.el, as agent-shell sends it.
      (cl-letf (((symbol-function 'agent-workspace--changed) #'ignore)
                (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key)))
        (agent-workspace--activity-event
         ada '((:event . tool-call-update)
               (:data . ((:tool-call-id . "c5")
                         (:tool-call . ((:kind . "execute") (:status . "in_progress") (:command . "make deps")))))))
        (should (equal (mapcar #'cadr (plist-get (agent-workspace--stalls-get ada) :commands)) '("make deps")))
        (agent-workspace--activity-event
         ada '((:event . permission-response) (:data . ((:tool-call-id . "c5")))))
        (should (equal (mapcar #'cadr (plist-get (agent-workspace--stalls-get ada) :commands)) '("make deps")))))))

(ert-deftest agent-workspace-stalls/a-parts-short-runs-left-out ()
  "A part of a flow's step is logged whatever its time: its runs under 10
seconds don't make what it usually takes."
  (agent-workspace-test-stalls
    (setq entries (agent-workspace-test-stalls--history '("make test" 2 1) '("make test" 600 1) '("make test" 3 2)))
    (should (= (agent-workspace--stall-usual "/nowhere/" "make test" agent-workspace-test-stalls--now) 600))))

(ert-deftest agent-workspace-stalls/when-they-next-change ()
  "Seconds until the stalls change: one becoming stalled (the set time
after its last progress; a command at 5 minutes, then at its limit), a
stall's minutes going up; nil when no agent holds an issue at work."
  (agent-workspace-test-stalls
    (let ((ada (agent-workspace-test-stalls--agent "ada" 'working "p-1"))
          (ken (agent-workspace-test-stalls--agent "ken" 'working "p-2"))
          (rex (agent-workspace-test-stalls--agent "rex" 'desk "p-3"))
          (now (agent-workspace-test-stalls--minutes 10)))
      (should-not (agent-workspace--stalls-next (list rex) now))
      (agent-workspace--stalls-get ada agent-workspace-test-stalls--now)
      (should (= (agent-workspace--stalls-next (list ada rex) now) 600))
      ;; Stalled 21 minutes 30 seconds: its next minute.
      (should (= (agent-workspace--stalls-next (list ada) (+ (agent-workspace-test-stalls--minutes 21) 30)) 30))
      ;; A command of 8 minutes, no history: at 5 minutes, then at 20.
      (agent-workspace-test-stalls--tool ken "c1" "execute" "in_progress" (agent-workspace-test-stalls--minutes 8)
                                         :command "make lint")
      (should (= (agent-workspace--stalls-next (list ken) now) 180))
      (should (= (agent-workspace--stalls-next (list ken) (agent-workspace-test-stalls--minutes 14)) 840))
      (should (= (agent-workspace--stalls-next (list ada ken) now) 180)))))

(provide 'agent-workspace-stalls-tests)

;;; agent-workspace-stalls-tests.el ends here
