;;; agent-workspace-flow-parts-tests.el --- Tests for Agent workspace: the parts inside a flow's step  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-parts.el: a command that a part of its step matches,
;; running, done, failed, stopped, in the background too, and its line in the
;; crew's log; one that matches nothing, nothing; the parts of an issue's
;; steps, each time they ran, in the issue reader.

;;; Code:

(require 'agent-workspace-test-helper)

(declare-function agent-workflow-jobs-components "agent-workflow-jobs")

;; ====== HELPERS ======

(defconst agent-workspace-test-flow-parts--now 1797600000.0
  "The tests' now: a `float-time'.")

(defconst agent-workspace-test-flow-parts--flows
  '(("change" :name "change"
     :jobs (("build" :name "build" :role "builder" :parts (("suite" . "run\\.sh all") ("merge" . "^git merge "))
             :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer"
             :outcomes (("ok" . continue) ("changes" rerun "build"))))))
  "A flow whose build has two parts.")

(defmacro agent-workspace-test-flow-parts (&rest body)
  "BODY in the project \"/p/\", its flow change, its agent `ken', a builder.
On p-1, at build.  `written': the crew's log, the newest first; `said', what
`agent-workspace-change-functions' heard."
  (declare (indent 0))
  `(let* ((agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key))
          (agent-workspace--flow-parts (make-hash-table :test #'eq :weakness 'key))
          (agent-workspace--flow-parts-over (make-hash-table :test #'eq :weakness 'key))
          (labels '("build" "flow:change"))
          (written nil) (said nil)
          (ken (agent-workspace--make-agent :name "ken" :role "builder" :colour "blue" :state 'working
                                            :issue "p-1" :project "/p/")))
     (ignore labels said)
     (agent-workspace-test-flows agent-workspace-test-flow-parts--flows
       (with-temp-buffer
         (setq-local agent-workspace--issues-data nil)
         (let ((issues (current-buffer)))
           (cl-letf (((symbol-function 'agent-workspace--issues-buffer)
                      (lambda (_project)
                        (with-current-buffer issues
                          (setq agent-workspace--issues-data
                                (and labels (list :issues (list (list :id "p-1" :labels labels))))))
                        issues))
                     ((symbol-function 'agent-workspace-agents) (lambda (&optional _project) (list ken)))
                     ((symbol-function 'agent-workspace--in-crew-p) #'always)
                     ((symbol-function 'agent-workspace--log-open) #'ignore)
                     ((symbol-function 'agent-workspace--log-write)
                      (lambda (_project entry) (push entry written)))
                     ((symbol-function 'agent-workspace--log-agent)
                      (lambda (_agent kind &rest keys) (push (append (list :kind kind) keys) written)))
                     ((symbol-function 'agent-workspace-log-entries) (lambda (_project) written))
                     ((symbol-function 'agent-workspace--changed) (lambda (_agent what) (push what said))))
             ,@body))))))

(defun agent-workspace-test-flow-parts--call (agent id seconds command &optional status &rest input)
  "AGENT's tool call ID, SECONDS after the tests' now, running COMMAND.
STATUS, ACP's; INPUT, more of its raw input: (run_in_background . t)."
  (agent-workspace--stalls-tool-call
   agent `((:tool-call-id . ,id)
           (:tool-call . ((:kind . "execute") (:status . ,(or status "pending"))
                          (:title . ,(or command "Terminal"))
                          (:raw-input . ,(append (and command `((command . ,command))) input)))))
   (+ agent-workspace-test-flow-parts--now seconds)))

(defun agent-workspace-test-flow-parts--runs ()
  "The parts that ran or run: (PART STATE SINCE UNTIL) each, after the tests' now."
  (cl-flet ((after (time) (and time (round (- time agent-workspace-test-flow-parts--now)))))
    (mapcar (lambda (run) (list (plist-get run :part) (plist-get run :state)
                                (after (plist-get run :since)) (after (plist-get run :until))))
            (agent-workspace-flow-part-runs "/p/"))))

(defun agent-workspace-test-flow-parts--notified (agent id status)
  "AGENT's session told by its adapter that its background command ID is STATUS."
  (with-temp-buffer
    (setq-local agent-workspace--agent agent)
    (agent-workspace--flow-parts-notified
     `((:state . ((:buffer . ,(current-buffer))))
       (:acp-notification . ((method . "_claude/sdkMessage")
                             (params . ((message . ((type . "system") (subtype . "task_notification")
                                                    (tool_use_id . ,id) (status . ,status)))))))))))

;; ====== AS ITS COMMANDS RUN ======

(ert-deftest agent-workspace-flow-parts/runs-then-done ()
  "Its command matched, a part runs from then; its last update, it's done and
logged, however short; another update of it starts none again."
  (agent-workspace-test-flow-parts
    (agent-workspace-test-flow-parts--call ken "t1" 0 nil)
    (should-not (agent-workspace-test-flow-parts--runs))
    (agent-workspace-test-flow-parts--call ken "t1" 1 "tests/run.sh all")
    (should (equal (agent-workspace-test-flow-parts--runs) '(("suite" running 1 nil))))
    (should-not written)
    (agent-workspace-test-flow-parts--call ken "t1" 5 "tests/run.sh all" "completed")
    (should (equal (agent-workspace-test-flow-parts--runs) '(("suite" done 1 5))))
    (should (equal written '((:time 1797600005 :kind command :agent "ken" :role "builder" :issue "p-1"
                                    :command "tests/run.sh all" :seconds 4 :part "suite"))))
    (should (equal said '(part part)))
    (agent-workspace-test-flow-parts--call ken "t1" 6 "tests/run.sh all" "completed")
    (should (= (length written) 1))
    ;; Over 10 seconds: one line, not its stalls' too.
    (agent-workspace-test-flow-parts--call ken "t2" 10 "git merge main")
    (agent-workspace-test-flow-parts--call ken "t2" 40 "git merge main" "failed")
    (should (equal (car written) '(:time 1797600040 :kind command :agent "ken" :role "builder" :issue "p-1"
                                         :command "git merge main" :seconds 30 :part "merge" :ended "failed")))
    (should (= (length written) 2))))

(ert-deftest agent-workspace-flow-parts/matching-nothing-changes-nothing ()
  "A command no part matches: nothing runs, nothing's said; logged only as its
stalls log it.  Its case minded, ^ a line's start; one still being written
that stops matching is none."
  (agent-workspace-test-flow-parts
    (dolist (command '("ls" "grep 'git merge ' docs" "tests/RUN.SH ALL"))
      (agent-workspace-test-flow-parts--call ken command 0 command)
      (agent-workspace-test-flow-parts--call ken command 3 command "completed"))
    (should-not (agent-workspace-test-flow-parts--runs))
    (should-not said)
    (should-not written)
    (agent-workspace-test-flow-parts--call ken "long" 0 "sleep 60")
    (agent-workspace-test-flow-parts--call ken "long" 60 "sleep 60" "completed")
    (should (equal written '((:kind command :command "sleep 60" :seconds 60))))
    (should-not said)
    (agent-workspace-test-flow-parts--call ken "t1" 70 "git merge ")
    (agent-workspace-test-flow-parts--call ken "t1" 70 "git merge-base main HEAD")
    (should-not (seq-filter (lambda (run) (eq (nth 1 run) 'running)) (agent-workspace-test-flow-parts--runs)))
    ;; In no flow: none.  Its issue not fetched yet: its role's steps' parts.
    (setq labels '("build"))
    (should-not (agent-workspace--flow-part-of ken "tests/run.sh all"))
    (setq labels nil)
    (should (equal (agent-workspace--flow-part-of ken "tests/run.sh all") "suite"))))

(ert-deftest agent-workspace-flow-parts/in-the-background ()
  "Left running in the background, its tool call over at once: it runs until
its adapter says how it ended; not of another's, nor of another message."
  (agent-workspace-test-flow-parts
    (cl-letf (((symbol-function 'float-time) (lambda (&rest _) (+ agent-workspace-test-flow-parts--now 700))))
      (dolist (id '("t1" "t2" "t3"))
        (agent-workspace-test-flow-parts--call ken id 0 "tests/run.sh all")
        (agent-workspace-test-flow-parts--call ken id 0 "tests/run.sh all" nil '(run_in_background . t))
        (agent-workspace-test-flow-parts--call ken id 1 "tests/run.sh all" "completed" '(run_in_background . t)))
      ;; Its turn's end isn't its.
      (agent-workspace--flow-parts-state-h ken 'working 'waiting)
      (should (equal (mapcar #'cadr (agent-workspace-test-flow-parts--runs)) '(running running running)))
      (should-not written)
      (should (agent-workspace-test-flow-parts--notified ken "other" "completed"))
      (should-not written)
      (should (agent-workspace-test-flow-parts--notified ken "t1" "failed"))
      (should (agent-workspace-test-flow-parts--notified ken "t2" "completed"))
      (should (agent-workspace-test-flow-parts--notified ken "t3" "stopped"))
      (should (equal (mapcar (lambda (entry) (list (plist-get entry :ended) (plist-get entry :seconds))) written)
                     '(("stopped" 700) (nil 700) ("failed" 700))))
      ;; Not an agent's session, or not such a message: left to others.
      (should-not (agent-workspace-test-flow-parts--notified nil "t1" "completed"))
      (should-not (agent-workspace--flow-parts-notified
                   `((:state . ((:buffer . ,(current-buffer))))
                     (:acp-notification . ((method . "session/update")))))))))

(ert-deftest agent-workspace-flow-parts/its-end-not-said ()
  "Nothing says how a background command ended: over once none of its agent's
commands is left, how not known; said meanwhile, as it's said."
  (agent-workspace-test-flow-parts
    (let ((agent-workspace--flow-parts-grace 0.01))
      (dolist (said-too '(nil t))
        (setq written nil)
        (let ((id (format "t%s" said-too)))
          (agent-workspace-test-flow-parts--call ken id 0 "tests/run.sh all" nil '(run_in_background . t))
          (agent-workspace-test-flow-parts--call ken id 1 "tests/run.sh all" "completed" '(run_in_background . t))
          (agent-workspace--flow-parts-none-left ken)
          (should-not written)
          (when said-too
            (agent-workspace-test-flow-parts--notified ken id "completed"))
          (should (agent-workspace-test-wait-for (lambda () written)))
          (sleep-for 0.05)
          (should (equal (mapcar (lambda (entry) (plist-get entry :ended)) written)
                         (list (unless said-too "unknown")))))))))

(ert-deftest agent-workspace-flow-parts/cut-off-or-refused ()
  "Its turn cut off, a part it waited for is stopped, one in the background
isn't, until its session is; its permission refused, it never ran; allowed,
it starts then."
  (agent-workspace-test-flow-parts
    (agent-workspace-test-flow-parts--call ken "t1" 0 "git merge main")
    (agent-workspace-test-flow-parts--call ken "t2" 0 "tests/run.sh all" nil '(run_in_background . t))
    (agent-workspace--flow-parts-state-h ken 'working 'hand)
    (should-not written)
    (agent-workspace--flow-parts-state-h ken 'working 'desk)
    (should (equal (mapcar (lambda (entry) (list (plist-get entry :part) (plist-get entry :ended))) written)
                   '(("merge" "stopped"))))
    (agent-workspace--flow-parts-state-h ken 'desk 'asleep)
    (should (equal (plist-get (car written) :part) "suite"))
    (setq written nil)
    (agent-workspace-test-flow-parts--call ken "t3" 0 "git merge main")
    (agent-workspace--stalls-answered ken '((:tool-call-id . "t3") (:option-id . "reject"))
                                      (+ agent-workspace-test-flow-parts--now 5))
    (should-not (agent-workspace-test-flow-parts--runs))
    (agent-workspace-test-flow-parts--call ken "t3" 6 "git merge main" "failed")
    (should-not written)
    (agent-workspace-test-flow-parts--call ken "t4" 0 "git merge main")
    (agent-workspace--stalls-answered ken '((:tool-call-id . "t4") (:option-id . "allow"))
                                      (+ agent-workspace-test-flow-parts--now 60))
    (agent-workspace-test-flow-parts--call ken "t4" 62 "git merge main" "completed")
    (should (equal (agent-workspace-test-flow-parts--runs) '(("merge" done 60 62))))))

(ert-deftest agent-workspace-flow-parts/claude-code-asked ()
  "Claude Code's adapter is asked for its background tasks' ends, whatever its
role's rules; what you asked it for too kept."
  (let ((ours '((type . "system") (subtype . "task_notification"))))
    (cl-flet ((asked (meta)
                (map-nested-elt (agent-workspace--claude-code-rules (list (cons :session-meta meta)) nil)
                                '(:session-meta claudeCode emitRawSDKMessages))))
      (should (equal (asked nil) (vector ours)))
      (should (equal (asked '((claudeCode (emitRawSDKMessages . [((type . "result"))]))))
                     (vector '((type . "result")) ours)))
      (should (eq (asked '((claudeCode (emitRawSDKMessages . t)))) t)))))

;; ====== THE PARTS OF AN ISSUE'S STEPS ======

(defun agent-workspace-test-flow-parts--run (part state since until)
  "PART's run in STATE, from SINCE to UNTIL."
  (list :issue "p-1" :part part :state state :since since :until until))

(ert-deftest agent-workspace-flow-parts/each-in-its-step ()
  "A run is of the last step begun by then that lists its part; each time a
round; those not run yet to come in the step it's at, unless it's closed."
  (let* ((flow (cdar agent-workspace-test-flow-parts--flows))
         (steps '((:job "build" :since 100) (:job "review" :since 200) (:job "build" :since 300)))
         (runs (list (agent-workspace-test-flow-parts--run "suite" 'failed 110 120)
                     (agent-workspace-test-flow-parts--run "suite" 'done 130 140)
                     ;; Of no step that lists it: the build before.
                     (agent-workspace-test-flow-parts--run "merge" 'done 210 211)
                     ;; Begun in the second its step did.
                     (agent-workspace-test-flow-parts--run "suite" 'running 299 nil)
                     (agent-workspace-test-flow-parts--run "gone" 'done 310 311)))
         (parts (lambda (closed)
                  (mapcar (lambda (step)
                            (mapcar (lambda (part) (list (plist-get part :part) (plist-get part :round) (plist-get part :state)))
                                    (plist-get step :parts)))
                          (agent-workspace--flow-parts-put flow steps runs closed)))))
    (should (equal (funcall parts nil)
                   '((("suite" 1 failed) ("suite" 2 done) ("merge" 1 done)) nil
                     (("suite" 1 running) ("merge" nil to-come)))))
    (should (equal (car (last (funcall parts t))) '(("suite" 1 running))))
    ;; Put again, with what ran since: those before replaced.
    (let ((before (agent-workspace--flow-parts-put flow steps nil nil)))
      (should (equal (agent-workspace--flow-parts-put flow before runs nil)
                     (agent-workspace--flow-parts-put flow steps runs nil))))))

(ert-deftest agent-workspace-flow-parts/in-words ()
  "The part a step is in: the one running, else how the last one ended."
  (cl-flet ((words (&rest states)
              (agent-workspace--flow-part-words
               (list :parts (cl-loop for (part state) in states collect (list :part part :state state))))))
    (should-not (words '("suite" to-come)))
    (should (equal (words '("suite" running) '("merge" to-come)) "suite"))
    (should (equal (words '("suite" done) '("merge" to-come)) "suite done"))
    (should (equal (words '("suite" done) '("suite" failed)) "suite failed"))
    (should (equal (words '("suite" running) '("merge" stopped)) "suite"))
    (should (equal (words '("suite" unknown)) "suite over"))))

(ert-deftest agent-workspace-flow-parts/in-the-reader ()
  "The issue reader's step has its parts under it: its own name until the
first, each run with its time, one failed and run again both, then those to
come; its folded line, the part it's in."
  (skip-unless (require 'agent-workflow-jobs nil t))
  (agent-workspace-test-flow-parts
    (let* ((start (float-time (encode-time (iso8601-parse "2026-12-18T09:00:00Z"))))
           (event (lambda (minute actor type value)
                    `((event_type . ,type) (actor . ,actor) (new_value . ,value)
                      (created_at . ,(format "2026-12-18T09:%02d:00Z" minute)))))
           (entry (lambda (from to part &optional ended)
                    (list :time (+ start (* 60 to)) :kind 'command :issue "p-1" :seconds (* 60 (- to from))
                          :part part :ended ended)))
           (drawn (lambda ()
                    (let ((at (agent-workspace-issue-flow
                               "/p/" (list :id "p-1" :status 'in_progress :assignee "ken" :labels labels
                                           :created "2026-12-18T09:00:00Z")
                               :events (list (funcall event 5 "ken" "claimed" "{\"assignee\":\"ken\",\"status\":\"in_progress\"}")
                                             (funcall event 0 "sam" "created" ""))
                               :runs (agent-workspace-flow-part-runs "/p/"))))
                      (list (substring-no-properties (agent-workspace--reader-flow-summary at))
                            (mapcar (lambda (step) (list (plist-get step :name) (plist-get step :status) (plist-get step :seconds)))
                                    (plist-get (car (plist-get (car (agent-workflow-jobs-components
                                                                     (agent-workspace--reader-flow-jobs
                                                                      at (cdar agent-workspace-test-flow-parts--flows))))
                                                               :steps))
                                               :steps)))))))
      (should (equal (funcall drawn)
                     '("● build · ken" (("build" "running" nil) ("suite" "pending" nil) ("merge" "pending" nil)))))
      (setq written (list (funcall entry 40 50 "suite" "failed")))
      (should (equal (funcall drawn)
                     '("● build · ken · suite failed"
                       (("build" "done" 2100.0) ("suite" "failed" 600.0) ("merge" "pending" nil)))))
      (puthash ken (list (list :id "t" :part "suite" :issue "p-1" :start (+ start 3300))) agent-workspace--flow-parts)
      (should (equal (funcall drawn)
                     '("● build · ken · suite"
                       (("build" "done" 2100.0) ("suite" "failed" 600.0) ("suite r2" "running" nil) ("merge" "pending" nil)))))
      (clrhash agent-workspace--flow-parts)
      (setq written (append (list (funcall entry 68 69 "merge") (funcall entry 55 67 "suite")) written))
      (should (equal (funcall drawn)
                     '("● build · ken · merge done"
                       (("build" "done" 2100.0) ("suite" "failed" 600.0) ("suite r2" "done" 720.0)
                        ("merge" "done" 60.0))))))))

(provide 'agent-workspace-flow-parts-tests)

;;; agent-workspace-flow-parts-tests.el ends here
