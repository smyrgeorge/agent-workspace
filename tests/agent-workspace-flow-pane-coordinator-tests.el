;;; agent-workspace-flow-pane-coordinator-tests.el --- Tests for Agent workspace: the coordinator in the flow's pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-pane-coordinator.el, and what flow-pane.el does with it:
;; what the coordinator asks you, first, answered there; what it does now and
;; waits for, a block per repository, under the graph, or a line; the last 20
;; things it did, from the log's file, listed until folded; its questions on
;; the flow's bar.  RET and a click on an issue, an agent, a question, an
;; answer.  Drawn in narrow panes and wide ones, as text and in a graphical
;; frame; no process run, and only what changed drawn.
;;
;; Why a ready issue goes to nobody is coordinator-tests.el's, too.

;;; Code:

(require 'agent-workspace-flow-pane-scaling-helper)

(defvar agent-workspace--activity-pane-shown)

;; ====== HELPERS ======

(defconst agent-workspace-test-flow-coordinator--flows
  '(("ship" :name "ship" :file "/p/ship.yml"
     :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer"
             :outcomes (("approved" . continue) ("changes" rerun "build")))
            ("publish" :name "publish" :needs ("review") :kind run :command "make publish"
             :outcomes (("done" . continue) ("failed" rerun "build")))
            ("merge" :name "merge" :needs ("publish") :kind merge
             :outcomes (("done" . end) ("failed" rerun "build"))))))
  "A flow whose last two steps the coordinator does.")

(defmacro agent-workspace-test-flow-coordinator (name &rest body)
  "BODY in a project NAME, as `agent-workspace-test-flow-scaling' makes it.
Scaling off, its flow ship, its issues' prefix p-, its flow's pane open,
drawn 100 columns wide: `pane'.  What the coordinator does is as BODY says:
it never looks itself."
  (declare (indent 1))
  `(agent-workspace-test-flow-scaling ,name
     (let ((agent-workspace--steps (make-hash-table :test #'equal))
           (agent-workspace--dispatch-runs (make-hash-table :test #'eq))
           (agent-workspace--dispatch-looks (make-hash-table :test #'equal))
           (agent-workspace--unfinished (make-hash-table :test #'eq))
           (agent-workspace--questions nil)
           (agent-workspace--activity-pane-shown nil)
           (agent-workspace-question-functions nil)
           (pane (format "*flow · %s*" ,name))
           (bar (format " *bar · flow · %s*" ,name)))
       (ignore bar pane)
       (cl-letf (((symbol-function 'agent-workspace--steps-soon) #'ignore)
                 ((symbol-function 'agent-workspace--dispatch-soon) #'ignore)
                 ((symbol-function 'agent-workspace--dispatch-look) #'ignore)
                 ((symbol-function 'agent-workflow-merge-branch) #'ignore)
                 ((symbol-function 'agent-workspace--pulse-context)
                  (lambda (_) (agent-ui-context :width 100 :colors 256))))
         (setq flows agent-workspace-test-flow-coordinator--flows)
         (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
         (agent-workspace-test-flow-coordinator--issues project)
         (agent-workspace-test-flow-scaling--on bar "RET")
         (unwind-protect (progn ,@body)
           (maphash (lambda (_ run) (when (timerp (plist-get run :timer)) (cancel-timer (plist-get run :timer))))
                    agent-workspace--dispatch-runs))))))

(defun agent-workspace-test-flow-coordinator--issue (id labels &optional assignee status)
  "Issue ID with LABELS, a space between two, as bd lists it.
ASSIGNEE's, or nobody's; STATUS: open."
  `((id . ,id) (title . ,(concat "Title of " id)) (status . ,(or status "open")) (issue_type . "task")
    (priority . 2) (labels . ,(split-string labels)) (assignee . ,assignee)))

(defun agent-workspace-test-flow-coordinator--issues (project &rest issues)
  "ISSUES, as bd lists them, those PROJECT's app fetched, the open ones ready."
  (with-current-buffer (agent-workspace--issues-buffer project)
    (setq agent-workspace--issues-prefix "p-"
          agent-workspace--issues-data
          (agent-workspace--issues-parse
           project (list :all issues :done nil
                         :ready (seq-filter (lambda (issue) (equal (alist-get 'status issue) "open")) issues)))))
  (agent-workspace--redraw (agent-workspace--app project)))

(defun agent-workspace-test-flow-coordinator--rows (project)
  "What PROJECT's coordinator says of no repository: (WHAT ISSUES AGENT WHY)."
  (mapcar (lambda (row) (mapcar (lambda (key) (plist-get row key)) '(:what :issues :agent :why)))
          (agent-workspace--flow-coordinator-rows project (float-time))))

(defun agent-workspace-test-flow-coordinator--lines (pane key)
  "The lines of PANE's part KEY, each its blanks and borders one space, or nil.
Those of a line across, or empty, left out."
  (with-current-buffer pane
    (when-let* ((start (text-property-any (point-min) (point-max) 'agent-workspace-flow-part key)))
      (seq-remove
       #'string-empty-p
       (mapcar (lambda (line) (string-trim (replace-regexp-in-string "[ │─╭╮╰╯]+" " " line)))
               (split-string (buffer-substring-no-properties
                              start (next-single-property-change start 'agent-workspace-flow-part nil (point-max)))
                             "\n"))))))

(defun agent-workspace-test-flow-coordinator--part (pane key)
  "PANE's part KEY as text, its blanks and borders each one space, or nil."
  (with-current-buffer pane
    (when-let* ((start (text-property-any (point-min) (point-max) 'agent-workspace-flow-part key)))
      (replace-regexp-in-string
       "[ │\n]+" " " (buffer-substring-no-properties
                      start (next-single-property-change start 'agent-workspace-flow-part nil (point-max)))))))

(defun agent-workspace-test-flow-coordinator--did (pane)
  "What the coordinator did by PANE: (WHAT ISSUE STEP AGENT WHY) each."
  (with-current-buffer pane
    (mapcar (lambda (row)
              (list (plist-get row :what) (car (plist-get row :issues)) (plist-get row :step)
                    (plist-get row :agent) (plist-get row :why)))
            (agent-workspace--flow-pane-coordinator-did default-directory))))

(defun agent-workspace-test-flow-coordinator--at (pane key text)
  "The cursor on TEXT in PANE's part KEY, its window selected."
  (select-window (get-buffer-window pane))
  (goto-char (text-property-any (point-min) (point-max) 'agent-workspace-flow-part key))
  (search-forward text)
  (goto-char (match-beginning 0)))

(defun agent-workspace-test-flow-coordinator--settled (pane)
  "Wait until PANE has no drawing to come of what changed."
  (should (agent-workspace-test-wait-for
           (lambda () (not (timerp (buffer-local-value 'agent-workspace--flow-pane-soon (get-buffer pane))))))))

(defun agent-workspace-test-flow-coordinator--step (project id job does since &rest holds)
  "PROJECT's coordinator at work on issue ID, its step JOB, SINCE.  DOES: which.
Alone, or, given what it HOLDS, folders, beside those at work already."
  (agent-workspace--steps-put
   project :works (append (and holds (agent-workspace--steps-get project :works))
                          (list (list :project project :id id :title id :job job :since since :does does
                                      :holds (or holds t))))))

;; ====== NOW ======

(defmacro agent-workspace-test-flow-coordinator-two (name &rest body)
  "BODY in a project NAME, as `agent-workspace-test-flow-coordinator' makes it.
Its roles list the repositories lib and other, `dirs' their true folders;
its flow's steps lib, other, both and own hold them, and the project's own.
`issue' makes an issue, `now' gives the lines of what the coordinator does."
  (declare (indent 1))
  `(agent-workspace-test-flow-coordinator ,name
     (let* ((issue #'agent-workspace-test-flow-coordinator--issue)
            (roles (agent-workspace-roles project))
            (dirs (mapcar (lambda (name) (file-name-as-directory (file-truename (agent-workspace-test-tmp-file name))))
                          '("lib" "other")))
            (now (lambda ()
                   (agent-workspace--redraw app)
                   (agent-workspace-test-flow-coordinator--lines pane 'coordinator-now))))
       (ignore issue now)
       (setq flows (list (list "ship" :name "ship"
                               :jobs (append (plist-get (cdar agent-workspace-test-flow-coordinator--flows) :jobs)
                                             (mapcar (pcase-lambda (`(,job . ,holds))
                                                       (list job :name job :needs '("review") :kind 'run :command "true"
                                                             :holds holds :outcomes '(("done" . end))))
                                                     '(("lib" "lib") ("other" "other") ("both" "lib" "other")
                                                       ("own" "project")))))))
       (cl-letf (((symbol-function 'agent-workspace-roles)
                  (lambda (&optional _)
                    (cons (list "keeper" :repositories
                                (cl-mapcar (lambda (name dir) (list :label name :name name :path dir)) '("lib" "other") dirs))
                          roles))))
         ,@body))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-a-block-per-repository ()
  "Steps in two repositories, issues waiting in both: each has its block, what
runs there and its own queue in order, one that holds both in each, naming
the other.  What an issue waits for is said when it isn't in the block: the
limit, and what sets it, or an issue elsewhere."
  (agent-workspace-test-flow-coordinator-two "blocks"
    (agent-workspace-test-flow-coordinator--issues
     project
     (funcall issue "p-1" "flow:ship step:lib" "coordinator" "in_progress")
     (funcall issue "p-2" "flow:ship step:other" "coordinator" "in_progress")
     (funcall issue "p-3" "flow:ship step:lib")
     (funcall issue "p-4" "flow:ship step:other")
     (funcall issue "p-5" "flow:ship step:both")
     (funcall issue "p-6" "flow:ship step:lib no-batch")
     (funcall issue "p-7" "flow:ship step:own"))
    (agent-workspace-test-flow-coordinator--step project "p-1" "lib" 'run (- (float-time) 720) (car dirs))
    (agent-workspace-test-flow-coordinator--step project "p-2" "other" 'run (float-time) (cadr dirs))
    (should (equal (funcall now)
                   '("Coordinator · 2 of 2 steps running"
                     "lib ▶ lib 12m 1"
                     "then 3" "then both 5 also in other, after 2" "then 6 alone (no-batch)"
                     "other ▶ other <1m 2"
                     "then 4" "then both 5 also in lib, after 1"
                     "blocks next own 7 waits for the limit"
                     "The limit: as many steps run as may at once (agent-workspace-steps-at-once: 2)")))
    ;; The project's own limit, and the file that says it.
    (agent-workspace-crew-setting-set project 'coordinator 'steps_at_once 1)
    (let ((lines (funcall now)))
      (should (equal (car lines) "Coordinator · 2 of 1 steps running"))
      (should (equal (car (last lines)) "The limit: as many steps run as may at once (steps_at_once in crew.json: 1)")))
    (agent-workspace-crew-setting-remove project 'coordinator 'steps_at_once)
    (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
      (agent-workspace--redraw app)
      (should (string-search "until Resume (go), but 1's lib and 2's other go on."
                             (agent-workspace-test-flow-coordinator--part pane 'coordinator-now))))
    ;; Its place free, one starts; a queue with nothing running; the rest idle.
    (agent-workspace--steps-put project :works (cdr (agent-workspace--steps-get project :works)))
    (agent-workspace-test-flow-coordinator--issues
     project (funcall issue "p-3" "flow:ship step:lib") (funcall issue "p-5" "flow:ship step:lib"))
    (should (equal (funcall now)
                   '("Coordinator · 1 of 2 steps running"
                     "other ▶ other <1m 2"
                     "lib next lib 3 starts in a moment · 5"
                     "Idle: blocks")))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-steps-of-several-repositories-or-none ()
  "A step that holds two is in both blocks; one that holds none, or all, has a
block of its own.  While one holds all, none is idle.  A long queue: how many
more."
  (agent-workspace-test-flow-coordinator-two "several"
    (agent-workspace-test-flow-coordinator--issues project)
    (apply #'agent-workspace-test-flow-coordinator--step project "p-1" "both" 'run (float-time) dirs)
    (plist-put (car (agent-workspace--steps-get project :works)) :holds dirs)
    (agent-workspace-test-flow-coordinator--step project "p-2" "merge" 'merge (float-time) 'none)
    (plist-put (cadr (agent-workspace--steps-get project :works)) :holds nil)
    (should (equal (funcall now)
                   '("Coordinator · 2 of 2 steps running"
                     "lib ▶ both <1m 1 also in other"
                     "other ▶ both <1m 1 also in lib"
                     "no repository ▶ merge <1m 2"
                     "Idle: several")))
    (agent-workspace-test-flow-coordinator--step project "p-1" "publish" 'run (float-time))
    (apply #'agent-workspace-test-flow-coordinator--issues project
           (cl-loop for n from 2 to 12 collect (funcall issue (format "p-%d" n) "flow:ship step:publish")))
    (should (equal (funcall now)
                   '("Coordinator · 1 of 2 steps running"
                     "every repository ▶ publish <1m 1"
                     "then 2 · 3 · 4 · 5 · 6 · 7 · 8 · 9"
                     "and 3 more")))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-a-batch-once-and-split ()
  "A batch is one line, of how many, for how long, with its issues.  Failed, its
block says so, of how many, and the halves still to run, until the last is
over."
  (agent-workspace-test-flow-coordinator-two "batch"
    (agent-workspace-test-flow-coordinator--issues project)
    (let* ((works (mapcar (lambda (id) (list :project project :id id :title id :job "lib" :since (- (float-time) 240)
                                             :does 'run :holds (list (car dirs))))
                          '("p-1" "p-2" "p-3" "p-4")))
           (batch (list :project project :works works :halves (list works) :job "lib" :holds (list (car dirs))))
           (lines (lambda () (seq-subseq (funcall now) 1 -1))))
      (dolist (work works) (plist-put work :batch batch))
      (agent-workspace--steps-put project :works works)
      (should (equal (funcall lines) '("lib ▶ lib batch of 4 · 4m 1 2 3 4")))
      (cl-letf (((symbol-function 'agent-workspace-room-post) #'ignore))
        (agent-workspace--batch-split batch "true" works "exit status 1")
        (should (equal (funcall lines)
                       '("lib ▶ lib batch of 2 · 4m 1 2" "✗ batch of 4 failed, so it was split."
                         "The other half goes next: 3 4")))
        (agent-workspace--batch-split batch "true" (seq-take works 2) "exit status 1"))
      (should (equal (funcall lines)
                     '("lib ▶ lib 4m 1" "✗ batch of 4 failed, so it was split." "Still to run: 2, then 3 4")))
      (agent-workspace--batch-ended batch)
      (agent-workspace--batch-ended batch)
      (should (equal (funcall lines)
                     '("lib ▶ lib batch of 2 · 4m 3 4" "✗ batch of 4 failed, so it was split." "The last of it runs now.")))
      ;; Over, its issues being moved on.
      (agent-workspace--batch-ended batch)
      (agent-workspace--steps-put project :works (nthcdr 2 works))
      (should (equal (funcall lines) '("lib ▶ lib batch of 2 · 4m 3 4"))))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-nothing-to-say ()
  "Nothing to say: a line; the crew paused: a line, a row waiting or not;
its issues not known: why.  The part is under the graph and its legend."
  (agent-workspace-test-flow-coordinator "quiet"
    (let ((now (lambda () (agent-workspace-test-flow-coordinator--part pane 'coordinator-now))))
      (should (equal (seq-take (agent-workspace-test-flow-scaling--parts pane) 3) '(graph legend coordinator-now)))
      (should (equal (string-trim (funcall now)) "Coordinator now: it has nothing to do, and waits for nothing."))
      (agent-workspace-test-flow-coordinator--issues
       project (agent-workspace-test-flow-coordinator--issue "p-1" "flow:ship review"))
      (should (string-search "the crew has no worker" (funcall now)))
      (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
        (agent-workspace--redraw app)
        (should (equal (string-trim (funcall now))
                       "Coordinator now: the crew is paused, it gives, merges and runs nothing until Resume (go)."))
        (agent-workspace-test-flow-coordinator--step project "p-2" "merge" 'merge (float-time))
        (agent-workspace--redraw app)
        (should (string-search "until Resume (go), but 2's merge goes on." (funcall now)))
        (agent-workspace--steps-put project :works nil))
      (agent-workspace-test-flow-coordinator--issues project)
      (cl-letf (((symbol-function 'agent-workspace--queue-unknown) (lambda (_) "bd didn't give its issues")))
        (agent-workspace--redraw app)
        (should (string-search "it waits for the issues: bd didn't give its issues." (funcall now)))))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-a-step-and-those-after-it ()
  "The step it does, for how long, drawn again as its minutes change; with none
at work, the next one starts.  One it asked about isn't in the queue."
  (agent-workspace-test-flow-coordinator "steps"
    (let ((issue #'agent-workspace-test-flow-coordinator--issue)
          (now (lambda ()
                 (agent-workspace--redraw app)
                 (agent-workspace-test-flow-coordinator--lines pane 'coordinator-now))))
      (agent-workspace-test-flow-coordinator--issues
       project
       (funcall issue "p-1" "flow:ship step:merge" "coordinator" "in_progress")
       (funcall issue "p-2" "flow:ship step:merge")
       (funcall issue "p-3" "flow:ship step:publish")
       (funcall issue "p-4" "flow:ship step:merge"))
      (let ((own (agent-workspace--flow-true-folder project)))
        (agent-workspace-test-flow-coordinator--step project "p-1" "merge" 'merge (- (float-time) 720) own))
      (should (equal (funcall now)
                     '("Coordinator · 1 of 2 steps running"
                       "steps ▶ merge 12m 1" "then 2 · 4"
                       "every repository next publish 3 after 1")))
      (with-current-buffer pane
        (should (<= (agent-workspace--flow-pane-next agent-workspace--flow-pane-kept nil
                                                     (agent-workspace-steps-going project))
                    60)))
      ;; Its own of before Emacs stopped first.
      (agent-workspace--steps-put project :works nil)
      (should (equal (seq-take (funcall now) 2)
                     '("Coordinator · 0 of 2 steps running" "steps next merge 1 starts in a moment · 2 · 4")))
      (agent-workspace-question-open project "Merge it?" nil :issue "p-1" :agent "coordinator")
      (should (equal (nth 1 (funcall now)) "steps next merge 2 starts in a moment · 4")))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-each-reason-an-issue-waits ()
  "Each ready issue that goes to nobody, why, as the coordinator says it, under
the blocks: those for one reason, one line."
  (agent-workspace-test-flow-coordinator "waits"
    (let ((issue #'agent-workspace-test-flow-coordinator--issue)
          (ken (agent-workspace-agent "ken" project)))
      (agent-workspace--worker-set ken t)
      (agent-workspace-test-flow-coordinator--issues
       project
       (funcall issue "p-1" "flow:ship review")
       (funcall issue "p-2" "flow:ship build")
       (funcall issue "p-3" "flow:ship review")
       (funcall issue "p-4" "flow:ship build" "ken")
       (funcall issue "p-5" "flow:ship build" "zoe"))
      (setf (agent-workspace-agent-issue ken) "p-9")
      (should (equal (agent-workspace-test-flow-coordinator--rows project)
                     '((waits ("p-1" "p-2" "p-3") nil "no worker is free")
                       (waits ("p-4") "ken" "it's assigned to ken, who isn't free")
                       (waits ("p-5") "zoe" "it's assigned to zoe, who isn't in the crew"))))
      (agent-workspace--redraw app)
      (let ((lines (agent-workspace-test-flow-coordinator--lines pane 'coordinator-now)))
        (should (equal (seq-take lines 3)
                       '("Coordinator · 0 of 2 steps running" "Idle: waits"
                         "Waits for a worker: 1, 2, 3 · no worker is free")))
        (should (string-match-p "\\`Waits for .*ken: 4 · it's assigned to ken, who isn't free\\'" (nth 3 lines)))
        (should (equal (nth 4 lines) "Waits for zoe: 5 · it's assigned to zoe, who isn't in the crew")))
      ;; Free, his loop off.
      (setf (agent-workspace-agent-issue ken) nil)
      (should (equal (take 2 (agent-workspace-test-flow-coordinator--rows project))
                     '((waits ("p-1" "p-2" "p-3") nil "the loop of every free worker is off")
                       (waits ("p-4") "ken" "it's assigned to ken, whose loop is off"))))
      ;; On, git having said that p-2's branch is another's.
      (setf (agent-workspace-agent-loop ken) t)
      (agent-workspace--dispatch-look-put project :held '(("p-2" "ken" "task/p-2 is ada's: it's working on it")))
      (should (equal (nth 1 (agent-workspace-test-flow-coordinator--rows project))
                     '(waits ("p-2") nil "task/p-2 is ada's: it's working on it")))
      ;; More than a line names; no step of the coordinator's in its flows.
      (setf (agent-workspace-agent-issue ken) "p-99")
      (setq flows (list (list "ship" :name "ship"
                              :jobs (take 2 (plist-get (cdar agent-workspace-test-flow-coordinator--flows) :jobs)))))
      (apply #'agent-workspace-test-flow-coordinator--issues project
             (cl-loop for n from 1 to 11 collect (funcall issue (format "p-%d" n) "flow:ship review")))
      (should (equal (agent-workspace-test-flow-coordinator--lines pane 'coordinator-now)
                     '("Coordinator" "Waits for a worker: 1, 2, 3, 4, 5, 6, 7, 8 and 3 more · no worker is free"))))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-a-limit-and-the-last-place ()
  "An issue that waits for its role's limit, or for the pool's last place, says
which, in the pane too, a worker free or not."
  (agent-workspace-test-flow-coordinator "limits"
    (let* ((issue #'agent-workspace-test-flow-coordinator--issue)
           (workers (mapcar (lambda (name)
                              (let ((worker (agent-workspace-create :worker t :name name)))
                                (setf (agent-workspace-agent-loop worker) t)
                                worker))
                            '("ada" "bea" "cid")))
           (busy (lambda (worker role)
                   (setf (agent-workspace-agent-issue worker) (concat "p-" (agent-workspace-agent-name worker))
                         (agent-workspace-agent-role worker) role)))
           (now (lambda () (agent-workspace--redraw app)
                  (agent-workspace-test-flow-coordinator--part pane 'coordinator-now)))
           (last "2 of the pool's 3 places are taken, and the last is kept for a role with no worker busy"))
      ;; Their panes took the stage: the flow's again.
      (agent-workspace-test-flow-scaling--on bar "RET")
      (funcall busy (nth 0 workers) "builder")
      (funcall busy (nth 1 workers) "builder")
      (agent-workspace-test-flow-coordinator--issues
       project (funcall issue "p-1" "flow:ship build") (funcall issue "p-2" "flow:ship build"))
      (should (equal (agent-workspace-test-flow-coordinator--rows project)
                     `((waits ("p-1" "p-2") nil ,last))))
      (should (string-search (concat "Waits for a worker: 1, 2 · " (substring last 0 40)) (funcall now)))
      ;; Scaling's max_per_role, and a role's own: ken is a builder too.
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (agent-workspace-crew-setting-set project 'scaling 'max_per_role 2)
      (should (string-search "3 builders run already, and max_per_role is 2" (funcall now)))
      (agent-workspace-crew-setting-set project 'scaling 'roles '(:builder (:max 1)))
      (should (string-search "3 builders run already, and its max in roles is 1" (funcall now)))
      ;; The crew's: 3 workers, lea and ken, none of them free.
      (agent-workspace-crew-setting-set project 'scaling 'max_agents 5)
      (funcall busy (nth 2 workers) "tester")
      (agent-workspace-test-flow-coordinator--issues project (funcall issue "p-3" "flow:ship review"))
      (should (string-search "no worker is free: the crew has 5 agents, and max_agents is 5" (funcall now))))))

(ert-deftest agent-workspace-flow-pane-coordinator/now-reminders-and-retries ()
  "An agent it reminded, until it's asked about, or the issue isn't its; one it
tries again, when and after what."
  (agent-workspace-test-flow-coordinator "again"
    (let* ((ken (agent-workspace-agent "ken" project))
           (clock (lambda (time) (agent-workspace--flow-scaling-time time (float-time))))
           (now #'agent-workspace-test-flow-coordinator--rows))
      (agent-workspace--note-issue ken "p-1" "Title of p-1")
      (cl-letf (((symbol-function 'agent-workspace-send) #'ignore))
        (agent-workspace--unfinished-remind ken '(:id "p-1" :title "Lexer") '(:job "build")))
      (should (equal (funcall now project)
                     `((reminded ("p-1") "ken"
                        ,(format "at %s: its turn ended with no outcome reported" (funcall clock (float-time)))))))
      (agent-workspace-test-flow-coordinator--settled pane)
      (should (string-match-p " Reminded: .*ken · 1 · at [0-9:]+: its turn ended"
                              (agent-workspace-test-flow-coordinator--part pane 'coordinator-now)))
      (let ((question (agent-workspace-question-open project "What now?" nil :issue "p-1" :agent "ken")))
        (should-not (funcall now project))
        (agent-workspace--question-close question))
      (should (equal (caar (funcall now project)) 'reminded))
      ;; Another issue, then that one again: not reminded of it since.
      (agent-workspace--note-issue ken nil)
      (agent-workspace--note-issue ken "p-1" "Title of p-1")
      (should-not (funcall now project))
      (let ((agent-workspace-loop-retry 600))
        (agent-workspace--dispatch-failed ken "bd is broken"))
      (should (equal (funcall now project)
                     `((retried ("p-1") "ken"
                        ,(format "at %s, after: bd is broken" (funcall clock (+ (float-time) 600)))))))
      (agent-workspace-test-flow-coordinator--settled pane)
      (should (string-match-p " Tries again: .*ken · 1 · at [0-9:]+, after: bd is broken"
                              (agent-workspace-test-flow-coordinator--part pane 'coordinator-now)))
      ;; Tried, or no longer to be: gone from the pane by itself.
      (agent-workspace--dispatch-cancel ken)
      (agent-workspace-test-flow-coordinator--settled pane)
      (should (string-search "it has nothing to do" (agent-workspace-test-flow-coordinator--part pane 'coordinator-now))))))

;; ====== WHAT IT ASKS ======

(ert-deftest agent-workspace-flow-pane-coordinator/asks-first-and-answered-there ()
  "With no question, no box.  With one, it's first in the pane, in the warning
colour: its text, its issues, its agent, since when, its answers.  One pressed
answers it, once, and the box goes; beside it, RET goes to the question."
  (agent-workspace-test-flow-coordinator "asks"
    (let* ((done nil) (then nil)
           (lines (lambda ()
                    (agent-workspace-test-flow-coordinator--settled pane)
                    (agent-workspace-test-flow-coordinator--lines pane 'coordinator-asks)))
           (press (lambda () (call-interactively (key-binding (kbd "RET")))))
           (answer (lambda (label) (list :label label :help (concat "Does " label)
                                         :do (lambda (callback) (push label done) (setq then callback))))))
      (should-not (funcall lines))
      (let ((question (agent-workspace-question-open
                       project "ken holds p-1.\n\nWhat  now?" (list (funcall answer "Run it again") (funcall answer "Leave it"))
                       :issues '("p-1" "p-2") :agent "ken")))
        (plist-put question :asked (- (float-time) 360))
        (let ((lines (funcall lines)))
          (should (equal (car lines) "The coordinator asks you · 1"))
          (should (string-match-p "\\`1, 2 · .*ken · ken holds p-1\\. What now\\? asked 6m ago\\'" (nth 1 lines)))
          (should (equal (nth 2 lines) "[Run it again] [Leave it]")))
        (should (equal (seq-take (agent-workspace-test-flow-scaling--parts pane) 2) '(coordinator-asks graph)))
        (should (equal (agent-workspace-test-flow-coordinator--lines pane 'coordinator-now)
                       '("Coordinator now: it waits for your answer.")))
        (with-current-buffer pane
          (goto-char (text-property-any (point-min) (point-max) 'agent-workspace-flow-part 'coordinator-asks))
          (dolist (at (list (point) (pos-bol 2) (1- (pos-eol 2))))
            (should (eq (get-text-property at 'face) 'warning))))
        ;; The line's border isn't an answer.
        (agent-workspace-test-flow-coordinator--at pane 'coordinator-asks "[Run it again]")
        (should (equal (get-text-property (pos-bol) 'agent-workspace-flow-spot) (list 'question (plist-get question :id))))
        (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
        (funcall press)
        (should (equal done '("Run it again")))
        (should (member "→ Run it again…" (funcall lines)))
        ;; Not done: it can be answered again.
        (funcall then "bd is locked")
        (agent-workspace-test-flow-coordinator--settled pane)
        (agent-workspace-test-flow-coordinator--at pane 'coordinator-asks "[Leave it]")
        (funcall press)
        (should-error (funcall press))
        (funcall then nil)
        (should (equal done '("Leave it" "Run it again")))
        (should (equal (plist-get question :answered) "Leave it"))
        (should-not (funcall lines))
        (should (eq (car (agent-workspace-test-flow-scaling--parts pane)) 'graph))))))

;; ====== WHAT IT DID ======

(defun agent-workspace-test-flow-coordinator--log (now)
  "A log's entries, each kind of thing the coordinator did, by NOW, oldest first."
  (let ((time (- now 5000)))
    (mapcar (lambda (entry) (append (list :time (cl-incf time)) entry))
            '((:kind move :agent "ada" :issue "p-1" :outcome "done" :does on :from "build" :to "review" :why "Built")
              (:kind coordinator :action gave :agent "rex" :issue "p-1" :step "review" :why "it's the reviewer free the longest")
              (:kind state :agent "rex" :state working)
              (:kind coordinator :action reminded :agent "rex" :issue "p-1" :step "review" :why "its turn ended")
              (:kind coordinator :action asked :agent "rex" :issue "p-1" :step "review" :why "What now?")
              (:kind move :agent "you" :issue "p-1" :outcome "changes" :does back :from "review" :to "build" :why "More\nto do")
              (:kind move :agent "ada" :issue "p-1" :outcome "hand-back" :from "build" :to "build" :why "Can't")
              (:kind step :agent "coordinator" :issue "p-2" :step "publish" :does run :state started :why "running")
              (:kind step :agent "coordinator" :issue "p-2" :step "publish" :does run :state done :why "p-2, at publish: Ran")
              (:kind move :agent "coordinator" :issue "p-2" :outcome "done" :does on :from "publish" :to "merge" :why "Ran it")
              (:kind step :agent "coordinator" :issue "p-2" :step "merge" :does merge :state failed :why "p-2 failed at merge: no")
              (:kind move :agent "coordinator" :issue "p-2" :outcome "failed" :does back :from "merge" :to "build" :why "Log:")
              (:kind step :agent "coordinator" :issue "p-3" :step "merge" :does merge :state failed :why "p-3 failed at merge: no")
              (:kind step :agent "coordinator" :issue "p-3" :step "merge" :state asked :why "p-3 failed 3 times")
              (:kind move :agent "coordinator" :issue "p-3" :outcome "failed" :does back :from "merge" :to "build" :why "You said")
              (:kind step :agent "coordinator" :issue "p-4" :step "merge" :does merge :state done :why "p-4, at merge: Merged")
              (:kind move :agent "coordinator" :issue "p-4" :outcome "done" :does end :from "merge" :why "Merged x into main")
              (:kind coordinator :action failed :why "bd list failed")
              (:kind renamed :agent "bea" :from "ada")))))

(ert-deftest agent-workspace-flow-pane-coordinator/did-each-thing ()
  "Every kind of thing it did, newest first, from the log's file: a step and
the move after it one row; one you were asked about in between, its own.
An agent renamed since, by its name now; a reason's first line."
  (agent-workspace-test-flow-coordinator "did"
    (agent-workspace-test-flow-scaling--log project (agent-workspace-test-flow-coordinator--log (round (float-time))))
    (agent-workspace-log-entries project)
    (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project)))))
    (should (equal (agent-workspace-test-flow-coordinator--did pane)
                   '((failed nil nil nil "bd list failed")
                     (merged "p-4" "merge → closed" "coordinator" "Merged x into main")
                     (returned "p-3" "merge → build" "coordinator" "You said")
                     (asked "p-3" "merge" "coordinator" "p-3 failed 3 times")
                     (failed "p-3" "merge" "coordinator" "p-3 failed at merge: no")
                     (returned "p-2" "merge → build" "coordinator" "p-2 failed at merge: no")
                     (ran "p-2" "publish → merge" "coordinator" "Ran it")
                     (returned "p-1" "build" "bea" "Can't")
                     (returned "p-1" "review → build" "you" "More")
                     (asked "p-1" "review" "rex" "What now?")
                     (reminded "p-1" "review" "rex" "its turn ended")
                     (gave "p-1" "review" "rex" "it's the reviewer free the longest")
                     (moved "p-1" "build → review" "bea" "Built"))))
    (let ((text (agent-workspace-test-flow-coordinator--part pane 'coordinator-did-list)))
      (should (string-search "The last 13" text))
      (should (string-search " merged 4 merge → closed – Merged x into main " text))
      (should (string-search " returned 1 review → build you More " text)))
    ;; Another thing done shows by itself.
    (agent-workspace--coordinator-log project 'gave :agent "ken" :issue "p-7" :step "build" :why "it's assigned to it")
    (agent-workspace-test-flow-coordinator--settled pane)
    (should (string-search " gave 7 build " (agent-workspace-test-flow-coordinator--part pane 'coordinator-did-list)))))

(ert-deftest agent-workspace-flow-pane-coordinator/did-a-step-as-it-ends ()
  "A merge that ends now, its lines in memory as they're written, is listed as
one read from the log's file is."
  (agent-workspace-test-flow-coordinator "ends"
    (agent-workspace-test-flow-coordinator--step project "p-1" "merge" 'merge (float-time))
    (agent-workspace--steps-say project "p-1" "merge" "started" "merging it")
    (agent-workspace--steps-say project "p-1" "merge" "done" "p-1, at merge: Merged")
    (agent-workspace-test-flow-coordinator--settled pane)
    (should (equal (agent-workspace-test-flow-coordinator--did pane)
                   '((merged "p-1" "merge" "coordinator" "p-1, at merge: Merged"))))
    (agent-workspace-coordinator-say
     (list :project project :issue '(:id "p-1") :by "coordinator" :outcome "done" :does 'end :flow "ship" :from "merge"
           :status "closed" :why "Merged it"))
    (agent-workspace-test-flow-coordinator--settled pane)
    (should (equal (agent-workspace-test-flow-coordinator--did pane)
                   '((merged "p-1" "merge → closed" "coordinator" "Merged it"))))))

(ert-deftest agent-workspace-flow-pane-coordinator/did-the-last-20-listed-until-folded ()
  "The last 20, the first of a pair not cut from its second; there after the
log is read anew, as Emacs starts again.  Folded and listed again by RET and
a click, kept so; folded, the log isn't read."
  (agent-workspace-test-flow-coordinator "twenty"
    (let* ((now (round (float-time)))
           (entries (append
                     (list (list :time (- now 9001) :kind 'coordinator :action 'gave :agent "ken" :issue "p-0" :why "why 0")
                           (list :time (- now 9000) :kind 'step :agent "coordinator" :issue "p-1" :step "merge" :does 'merge
                                 :state 'done :why "p-1, at merge: Merged")
                           (list :time (- now 9000) :kind 'move :agent "coordinator" :issue "p-1" :outcome "done" :does 'end
                                 :from "merge" :why "why 1"))
                     (cl-loop for n from 2 to 20
                              collect (list :time (- now (* 60 (- 60 n))) :kind 'coordinator :action 'gave :agent "ken"
                                            :issue (format "p-%d" n) :step "build" :why (format "why %d" n)))))
           (read (symbol-function 'agent-workspace--flow-coordinator-read))
           (reads 0)
           (did (lambda () (agent-workspace-test-flow-coordinator--part pane 'coordinator-did-list))))
      (dotimes (_ 2)
        (agent-workspace-test-flow-scaling--log project entries)
        (agent-workspace-log-entries project)
        (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project)))))
        (let ((rows (agent-workspace-test-flow-coordinator--did pane)))
          (should (= (length rows) 20))
          (should (equal (car rows) '(gave "p-20" "build" "ken" "why 20")))
          (should (equal (car (last rows)) '(merged "p-1" "merge → closed" "coordinator" "why 1"))))
        (should (< (string-search "why 20" (funcall did)) (string-search "why 19" (funcall did))
                   (string-search "why 2 " (funcall did)))))
      (agent-workspace-test-flow-scaling--fold pane 'coordinator-did)
      (should-not (funcall did))
      (should (string-search "▸ What the coordinator did" (agent-workspace-test-flow-coordinator--part pane 'coordinator-did)))
      (cl-letf (((symbol-function 'agent-workspace--flow-coordinator-read)
                 (lambda (&rest args) (cl-incf reads) (apply read args))))
        (agent-workspace--coordinator-log project 'gave :agent "ken" :issue "p-21" :why "why 21")
        (agent-workspace-test-flow-coordinator--settled pane)
        (agent-workspace-test-flow-scaling--on pane "TAB")
        (agent-workspace-test-flow-scaling--on bar "RET")
        (should-not (funcall did))
        (should (= reads 0)))
      (agent-workspace-test-flow-coordinator--at pane 'coordinator-did "What the coord")
      (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
      (agent-workspace-flow-click (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0)))
      (should (string-search "why 21" (funcall did))))))

(ert-deftest agent-workspace-flow-pane-coordinator/did-nothing-yet-or-no-log ()
  "Nothing in the log: a line says so.  No log kept: no part, what it does now
there still."
  (agent-workspace-test-flow-coordinator "none"
    (should (string-search "Nothing yet:" (agent-workspace-test-flow-coordinator--part pane 'coordinator-did-list)))
    (let ((agent-workspace-log-days 0))
      (agent-workspace--redraw app)
      (should (memq 'coordinator-now (agent-workspace-test-flow-scaling--parts pane)))
      (should-not (memq 'coordinator-did (agent-workspace-test-flow-scaling--parts pane)))
      (should-not (memq 'coordinator-did-list (agent-workspace-test-flow-scaling--parts pane))))))

;; ====== THE BAR ======

(ert-deftest agent-workspace-flow-pane-coordinator/its-questions-on-the-bar ()
  "The questions open, how many, in the warning colour, as they come and go;
none: the bar as it was.  In a project with scaling alone too."
  (agent-workspace-test-flow-coordinator "bar"
    (agent-workspace-test-flow-scaling--on pane "TAB")
    (let* ((line (lambda () (agent-workspace-test-flow-coordinator--settled pane)
                   (with-current-buffer bar (buffer-string))))
           (before (funcall line))
           (first (agent-workspace-question-open project "One?" nil :issue "p-1")))
      (should-not (string-search "question" before))
      (let* ((text (funcall line)) (at (string-search "1 question" text)))
        (should (string-match-p "flow · nothing moving · 1 question " text))
        (should (memq 'warning (flatten-tree (list (get-text-property at 'face text))))))
      (let ((second (agent-workspace-question-open project "Two?" nil :issue "p-2")))
        (should (string-search "· 2 questions " (funcall line)))
        (setq flows nil)
        (agent-workspace-crew-setting-set project 'scaling 'enabled t)
        (should (string-match-p "flow · 2 questions · ⇅ +2/8" (funcall line)))
        (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
        (setq flows agent-workspace-test-flow-coordinator--flows)
        (agent-workspace--flow-pane-scaling-looked project)
        (agent-workspace--question-close first)
        (agent-workspace--question-close second))
      (should (equal-including-properties (funcall line) before)))))

;; ====== RET, A CLICK ======

(ert-deftest agent-workspace-flow-pane-coordinator/ret-on-an-issue-and-an-agent ()
  "RET on an issue reads it, elsewhere on its line the first; on an agent's
name, its pane, in both parts, in a narrow pane too; a click as RET."
  (agent-workspace-test-flow-coordinator "ret"
    (let ((issue #'agent-workspace-test-flow-coordinator--issue)
          (did nil))
      (agent-workspace-test-flow-coordinator--issues
       project (funcall issue "p-1" "flow:ship review") (funcall issue "p-2" "flow:ship review")
       (funcall issue "p-3" "flow:ship build" "ken"))
      (agent-workspace--coordinator-log project 'gave :agent "ken" :issue "p-5" :step "build" :why "it's free")
      (cl-letf (((symbol-function 'agent-workspace--reader-show-section)
                 (lambda (_ id section) (push (list id section) did)))
                ((symbol-function 'agent-workspace-select)
                 (lambda (agent &rest _) (push (agent-workspace-agent-name agent) did))))
        (dolist (width '(100 45 30))
          (cl-letf (((symbol-function 'agent-workspace--pulse-context)
                     (lambda (_) (agent-ui-context :width width :colors 256))))
            (agent-workspace--redraw app)
            (agent-workspace-test-flow-coordinator--settled pane)
            (setq did nil)
            (pcase-dolist (`(,key ,text) '((coordinator-now "Waits") (coordinator-now "2 ·")
                                           (coordinator-now "ken") (coordinator-now "assigned to")
                                           (coordinator-did-list "gave") (coordinator-did-list "ken")))
              (agent-workspace-test-flow-coordinator--at pane key text)
              (call-interactively (key-binding (kbd "RET"))))
            (should (equal (nreverse did) '(("p-1" flow) ("p-2" flow) "ken" ("p-3" flow) ("p-5" flow) "ken")))
            (setq did nil)
            (agent-workspace-test-flow-coordinator--at pane 'coordinator-now "ken")
            (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
            (agent-workspace-flow-click (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0)))
            (should (equal did '("ken")))))))))

(ert-deftest agent-workspace-flow-pane-coordinator/ret-on-a-question-goes-to-it ()
  "RET on a question's text: the Activity panel, the cursor on its line, its
filter off if it hides it.  Closed since: said."
  (agent-workspace-test-flow-coordinator "question"
    (setq agent-workspace--activity-pane-shown t)
    (agent-workspace--retile app)
    (agent-workspace-question-open project "Merge it?" (list (list :label "Yes" :do #'ignore)) :issue "p-1" :agent "coordinator")
    (agent-workspace-room-post project :kind 'note :agent "ken" :text "a later line")
    (agent-workspace-test-flow-coordinator--settled pane)
    (with-current-buffer (agent-workspace--room-feed project)
      (setq agent-workspace--room-filter "ken"))
    (agent-workspace-test-flow-coordinator--at pane 'coordinator-asks "Merge it?")
    (let ((id (cadr (get-text-property (point) 'agent-workspace-flow-spot))))
      (call-interactively (key-binding (kbd "RET")))
      (should (eq (window-buffer) (agent-workspace--room-feed project)))
      (with-current-buffer (window-buffer)
        (should-not agent-workspace--room-filter)
        (should (equal (plist-get (get-text-property (window-point) 'agent-workspace-entry) :question) id)))
      (agent-workspace--question-close (agent-workspace-question id))
      (should-error (agent-workspace--flow-pane-question project id) :type 'user-error))))

;; ====== DRAWN ======

(ert-deftest agent-workspace-flow-pane-coordinator/in-every-width-and-frame ()
  "At every width no line is wider and nothing is left out, as text and in a
graphical frame: too narrow for its columns, a repository's name is above
what's in it, and what a row of what it did says is in the last."
  (agent-workspace-test-flow-coordinator "widths"
    (let ((did '((:time 0.0 :what returned :issues ("p-4") :step "review → build" :agent "ken" :why "Its tests fail")))
          (runs '((:job "publish" :since 0.0 :does run :holds ("/dev/agent-lib/") :issues ("p-1a" "p-2b") :now ("p-1a")
                        :failed 2 :halves (("p-2b")))))
          (waits '((:issue (:id "p-3c" :labels ("no-batch")) :job "merge" :after limit :holds ("/dev/agent-lib/"))))
          (rows '((:what waits :issues ("p-5e" "p-6f") :why "no reviewer is free")))
          (agents (agent-workspace-agents project))
          (kinds nil))
      (cl-letf (((symbol-function 'agent-workspace--flow-coordinator-rows) (lambda (&rest _) rows))
                ((symbol-function 'agent-workspace-steps-runs) (lambda (_) runs))
                ((symbol-function 'agent-workspace-steps-waiting) (lambda (_) waits))
                ((symbol-function 'agent-workspace-questions)
                 (lambda (_) '((:id "q" :issues ("p-1") :agent "ken" :text "What of this one" :asked 0.0
                                    :answers ((:label "Run it") (:label "Leave it")))))))
        (cl-loop
         for width from 24 to 120
         do (dolist (graphic '(nil t))
              (let ((ctx (agent-ui-context :width width :graphic graphic :colors 256)))
                (pcase-dolist (`(,key ,part . ,words)
                               `((coordinator-now ,(agent-workspace--flow-coordinator-now project agents 0.0 "p-" width)
                                                  "agent-lib" "publish" "1a" "batch of 2" "split" "2b" "merge" "3c" "no-batch"
                                                  "limit" "Idle" "widths" "5e" "6f" "reviewer" "free")
                                 (coordinator-asks ,(agent-workspace--flow-coordinator-asks project agents 0.0 "p-" width)
                                                   "ken" "What" "one" "asked" "ago" "[Run it]" "[Leave it]")
                                 (coordinator-did-list ,(agent-workspace--flow-coordinator-did did nil agents 0.0 "p-" width)
                                                       "returned" "4" "review" "build" "ken" "tests" "fail")))
                  (let ((text (agent-workspace--flow-pane-text key part ctx)))
                    (dolist (line (split-string text "\n"))
                      (should (<= (string-width line) width)))
                    (dolist (word words)
                      (should (string-search word text)))
                    (cl-pushnew (list key (and (string-search "Agent" text) t) (and (string-search "Why" text) t)
                                      (and (string-match-p "agent-lib +▶" text) t))
                                kinds :test #'equal)))))))
      ;; What it did: its columns; its first ones and the last; one alone.
      ;; Now: in columns, and not.
      (should (= (seq-count (lambda (kind) (eq (car kind) 'coordinator-did-list)) kinds) 3))
      (should (= (seq-count (lambda (kind) (eq (car kind) 'coordinator-now)) kinds) 2)))))

(ert-deftest agent-workspace-flow-pane-coordinator/its-lines-in-columns-and-not ()
  "In a wide pane a repository's lines are under one another, wrapped ones too;
in a narrow one they're under its name."
  (let ((blocks (list (list "lib" (list "▶ publish" "4m" "a1") (list "then" nil "b2 · c3 · d4 · e5 · f6 · g7 · h8 · i9 · j10"))
                      (list "agent-ui" (list "▶ merge" "batch of 2 · 1m" "k1  l2")))))
    (should (equal (agent-workspace--flow-coordinator-laid blocks 65)
                   (list (concat "lib        ▶ publish   4m                a1\n"
                                 "           then        b2 · c3 · d4 · e5 · f6 · g7 · h8 · i9 ·\n"
                                 "                       j10")
                         "agent-ui   ▶ merge     batch of 2 · 1m   k1  l2")))
    (should (equal (agent-workspace--flow-coordinator-laid blocks 30)
                   (list "lib\n  ▶ publish  4m  a1\n  then  b2 · c3 · d4 · e5 · f6\n  · g7 · h8 · i9 · j10"
                         "agent-ui\n  ▶ merge  batch of 2 · 1m  k1\n  l2")))))

(ert-deftest agent-workspace-flow-pane-coordinator/drawn-from-memory-only-what-changed ()
  "Its parts are drawn with no process run, whatever they show; of the pane,
only those that changed are drawn.  Nothing is worked out for a pane that
isn't shown."
  (agent-workspace-test-flow-coordinator "memory"
    (let* ((issue #'agent-workspace-test-flow-coordinator--issue)
           (text (symbol-function 'agent-workspace--flow-pane-text))
           (rows (symbol-function 'agent-workspace--flow-coordinator-rows))
           (drawn nil) (worked 0)
           (ken (agent-workspace-agent "ken" project)))
      (agent-workspace-test-flow-coordinator--issues
       project (funcall issue "p-1" "flow:ship review") (funcall issue "p-2" "flow:ship step:merge")
       (funcall issue "p-3" "flow:ship step:merge no-batch"))
      (agent-workspace-test-flow-coordinator--settled pane)
      (cl-letf (((symbol-function 'agent-workspace--flow-pane-text)
                 (lambda (key &rest args) (push key drawn) (apply text key args)))
                ((symbol-function 'agent-workspace--flow-coordinator-rows)
                 (lambda (&rest args) (cl-incf worked) (apply rows args)))
                ((symbol-function 'make-process) (lambda (&rest args) (error "Run: %S" args)))
                ((symbol-function 'call-process) (lambda (&rest args) (error "Run: %S" args)))
                ((symbol-function 'process-file) (lambda (&rest args) (error "Run: %S" args))))
        (agent-workspace--redraw app)
        (should-not drawn)
        (let ((agent-workspace-loop-retry 600)) (agent-workspace--dispatch-failed ken "bd is broken"))
        (agent-workspace-question-open project "What now?" nil :issue "p-1")
        (agent-workspace-test-flow-coordinator--settled pane)
        (should (equal (sort (delete-dups drawn) #'string<) '(coordinator-asks coordinator-did-list coordinator-now))))
      ;; Folded: its bar alone is drawn.
      (cl-letf (((symbol-function 'agent-workspace--flow-coordinator-rows)
                 (lambda (&rest args) (cl-incf worked) (apply rows args))))
        (agent-workspace-test-flow-scaling--on pane "TAB")
        (setq worked 0)
        (agent-workspace--redraw app)
        (agent-workspace--dispatch-cancel ken)
        (agent-workspace-test-flow-coordinator--settled pane)
        (should (= worked 0))))))

(provide 'agent-workspace-flow-pane-coordinator-tests)

;;; agent-workspace-flow-pane-coordinator-tests.el ends here
