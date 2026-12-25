;;; agent-workspace-flows-tests.el --- Tests for Agent workspace: flows  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flows.el: a project's flows read (Agent workflow's reader
;; stood in for by its data, but for one test on it, skipped without it),
;; and an issue matched to its flow and step: its rounds, off its path, a
;; role with two steps, the user's steps, what it cost, the issues its flow
;; led to; without flows, its roles.  Issues and their histories written
;; here as bd's; the background read on the stand-in bd.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defconst agent-workspace-test-flows--dir (expand-file-name "fixtures/flows/" agent-workspace-test-dir)
  "The flow files: ticket and workspace-change.")

(defun agent-workspace-test-flows--time (minutes)
  "MINUTES past 9:00 on the day the tests' issues are filed, as bd writes it."
  (format-time-string "%FT%TZ" (+ (float-time (date-to-time "2026-12-24T09:00:00Z")) (* 60 minutes)) t))

(defun agent-workspace-test-flows--at (minutes)
  "MINUTES past 9:00, a `float-time'."
  (float-time (date-to-time (agent-workspace-test-flows--time minutes))))

(defun agent-workspace-test-flows--events (&rest changes)
  "CHANGES as bd's history, the newest first: (MINUTES ACTOR WHAT...) each.
WHAT: created, claimed, closed, reopened, \"+LABEL\", \"-LABEL\", or
\(STATUS ASSIGNEE).  Those of one change in one second, its status first:
the order bd lists them in isn't theirs."
  (let (events)
    (pcase-dolist (`(,minutes ,actor . ,whats) changes)
      (dolist (what whats)
        (push `((actor . ,actor) (created_at . ,(agent-workspace-test-flows--time minutes))
                ,@(pcase what
                    ('claimed `((event_type . "claimed")
                                (new_value . ,(format "{\"assignee\":%S,\"status\":\"in_progress\"}" actor))))
                    ((pred symbolp) `((event_type . ,(symbol-name what)) (new_value . "")))
                    (`(,status ,assignee)
                     `((event_type . "status_changed")
                       (new_value . ,(format "{\"assignee\":%S,\"notes\":\"x\",\"status\":%S}" assignee status))))
                    ((pred (string-prefix-p "+"))
                     `((event_type . "label_added") (comment . ,(concat "Added label: " (substring what 1)))))
                    (_ `((event_type . "label_removed") (comment . ,(concat "Removed label: " (substring what 1)))))))
              events)))
    events))

(defun agent-workspace-test-flows--issue (status labels &rest changes)
  "Where the issue p-1 of STATUS and LABELS is, by CHANGES, its history's."
  (agent-workspace-issue-flow "/p/" (list :id "p-1" :status status :labels labels
                                          :created (agent-workspace-test-flows--time 0))
                              :events (apply #'agent-workspace-test-flows--events changes)))

(defun agent-workspace-test-flows--steps (at &rest keys)
  "AT's steps, each its job and the values of KEYS."
  (mapcar (lambda (step) (mapcar (lambda (key) (plist-get step key)) (cons :job keys))) (plist-get at :steps)))

(defun agent-workspace-test-flows--next (at)
  "The jobs to come of AT."
  (mapcar (lambda (step) (plist-get step :job)) (plist-get at :to-come)))

(defconst agent-workspace-test-flows--reviewed
  '((0 "sam" created "+build" "+flow:ticket")
    (5 "ken" claimed)
    (30 "ken" ("open" "") "+review" "-build")
    (40 "ada" claimed)
    (50 "ada" "+step:approve"))
  "A ticket built, reviewed, and waiting for the user, ada having it.")

;; ====== THE STEPS ======

(ert-deftest agent-workspace-flows/sent-back-and-handed-on-again ()
  "Handed on, sent back by the user, handed on again: a step a round each."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review")
                     (append agent-workspace-test-flows--reviewed
                             '((60 "ada" ("open" "ken") "+build" "-review" "-step:approve")
                               (65 "ken" claimed)
                               (80 "ken" ("open" "") "+review" "-build")
                               (90 "ada" claimed))))))
      (should (equal (agent-workspace-test-flows--steps at :round :state :agent :outcomes)
                     '(("build" 1 done "ken" ("done")) ("review" 1 done "ada" ("done"))
                       ("approve" 1 back "ada" ("changes")) ("build" 2 done "ken" ("done"))
                       ("review" 2 working "ada" nil))))
      (should (plist-get (nth 3 (plist-get at :steps)) :returned))
      (should-not (seq-some (lambda (step) (plist-get step :off)) (plist-get at :steps)))
      (let ((build (car (plist-get at :steps))))
        (should (equal (mapcar (lambda (key) (plist-get build key)) '(:since :started :until))
                       (mapcar #'agent-workspace-test-flows--at '(0 5 30)))))
      (should (equal (list (plist-get at :flow) (plist-get at :job) (plist-get at :state) (plist-get at :round))
                     '("ticket" "review" working 2)))
      (should-not (plist-get at :returned))
      (should (equal (plist-get at :to-come)
                     '((:job "approve" :role "user" :round 2) (:job "publish" :role "reviewer" :round 1)))))))

(ert-deftest agent-workspace-flows/sent-back-with-its-reason ()
  "Why it was sent back: what the same change added to its notes; notes
another wrote, or written later, aren't it."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (cl-flet ((reason (minutes actor)
                (let* ((labels '("flow:ticket" "build"))
                       (events (cons `((event_type . "updated") (actor . ,actor)
                                       (created_at . ,(agent-workspace-test-flows--time minutes))
                                       (old_value . "{\"notes\":\"Built.\"}")
                                       (new_value . "{\"notes\":\"Built.\\nMisses the escapes.\"}"))
                                     (apply #'agent-workspace-test-flows--events
                                            (append agent-workspace-test-flows--reviewed
                                                    '((60 "ada" "+build" "-review" "-step:approve"))))))
                       (at (agent-workspace-issue-flow
                            "/p/" (list :id "p-1" :status 'open :labels labels
                                        :created (agent-workspace-test-flows--time 0))
                            :events events)))
                  (should (equal (agent-workspace-test-flows--steps at :state)
                                 '(("build" done) ("review" done) ("approve" back) ("build" returned))))
                  (mapcar (lambda (step) (plist-get step :reason)) (plist-get at :steps)))))
      (should (equal (reason 60 "ada") '(nil nil "Misses the escapes." nil)))
      (should (equal (reason 60 "sam") '(nil nil nil nil)))
      (should (equal (reason 62 "ada") '(nil nil nil nil))))))

(ert-deftest agent-workspace-flows/a-step-done-again ()
  "A note in the words its agent is told is a round more of its step; not
another note, nor one of a step it isn't at or that doesn't rerun itself."
  (agent-workspace-test-flows
      '(("own" :name "own"
         :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                ("review" :name "review" :needs ("build") :role "reviewer"
                 :outcomes (("ok" . continue) ("again" rerun "review"))))))
    (cl-flet ((at (note labels &rest changes)
                (agent-workspace-issue-flow
                 "/p/" (list :id "p-1" :status 'in_progress :labels labels
                             :created (agent-workspace-test-flows--time 0))
                 :events (cons `((event_type . "updated") (actor . "ada")
                                 (created_at . ,(agent-workspace-test-flows--time 60))
                                 (old_value . "{\"notes\":\"Built.\"}")
                                 (new_value . ,(json-serialize `((notes . ,(concat "Built.\n" note))))))
                               (apply #'agent-workspace-test-flows--events changes)))))
      (let* ((review '("flow:own" "review"))
             (changes '((0 "sam" created "+flow:own" "+review") (10 "ada" claimed)))
             (again (apply #'at "Again at review: The tests changed." review changes)))
        (should (equal (agent-workspace-test-flows--steps again :state :round :agent :outcomes :reason)
                       '(("review" back 1 "ada" ("again") "The tests changed.")
                         ("review" working 2 "ada" nil nil))))
        (should (equal (plist-get (car (plist-get again :steps)) :until) (agent-workspace-test-flows--at 60)))
        (should (equal (plist-get (cadr (plist-get again :steps)) :started) (agent-workspace-test-flows--at 60)))
        (should-not (plist-get again :off))
        (should (equal (plist-get (apply #'at "Again at review" review changes) :round) 2))
        (dolist (note '("Read it again." "Again at build: No." "Not Again at review: No." "Again at reviews: No."))
          (should (equal (plist-get (apply #'at note review changes) :round) 1)))
        ;; Its build has no such outcome.
        (should (equal (plist-get (at "Again at build: No." '("flow:own" "build")
                                      '(0 "sam" created "+flow:own" "+build") '(10 "ada" claimed))
                                  :round)
                       1))))))

(ert-deftest agent-workspace-flows/sent-back-not-taken-yet ()
  "Sent back: returned till it's taken again, working then, still said returned."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let* ((back '((60 "ada" ("open" "ken") "+build" "-review" "-step:approve")))
           (at (apply #'agent-workspace-test-flows--issue 'open '("flow:ticket" "build")
                      (append agent-workspace-test-flows--reviewed back)))
           (taken (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "build")
                         (append agent-workspace-test-flows--reviewed back '((61 "ken" claimed))))))
      (should (equal (list (plist-get at :job) (plist-get at :state) (plist-get at :returned) (plist-get at :round))
                     '("build" returned t 2)))
      ;; Given back to the one who made it, not on it yet.
      (should (equal (plist-get (car (last (plist-get at :steps))) :agent) "ken"))
      (should-not (plist-get (car (last (plist-get at :steps))) :started))
      (should (equal (list (plist-get taken :state) (plist-get taken :returned)) '(working t))))))

(ert-deftest agent-workspace-flows/a-claim-in-the-second-it-was-handed-on ()
  "Claimed in the very second it was handed on: the claim is the next step's."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review")
                                                 '(0 "sam" created "+build" "+flow:ticket")
                                                 '(5 "ken" claimed)
                                                 '(30 "ada" claimed)
                                                 '(30 "ken" ("open" "") "+review" "-build"))))
      (should (equal (agent-workspace-test-flows--steps at :agent :started)
                     `(("build" "ken" ,(agent-workspace-test-flows--at 5))
                       ("review" "ada" ,(agent-workspace-test-flows--at 30))))))))

(ert-deftest agent-workspace-flows/off-its-path ()
  "Moved, closed or begun where its flow doesn't say: said, its steps going on."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    ;; Its reviewer publishes without the user's approval.
    (let ((at (agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review" "step:publish")
                                                 '(0 "sam" created "+build" "+flow:ticket")
                                                 '(30 "ken" "+review" "-build")
                                                 '(40 "ada" "+step:publish"))))
      (should (equal (plist-get at :off) "review doesn't lead to publish"))
      ;; Never claimed: done by the one who moved it on.
      (should (equal (agent-workspace-test-flows--steps at :agent) '(("build" "ken") ("review" "ada") ("publish" nil)))))
    ;; Sent back by a review with no outcome that does: off, and sent back.
    (let ((at (agent-workspace-test-flows--issue 'open '("flow:ticket" "build")
                                                 '(0 "sam" created "+build" "+flow:ticket")
                                                 '(30 "ken" "+review" "-build")
                                                 '(40 "ada" "+build" "-review"))))
      (should (equal (list (plist-get at :off) (plist-get at :state) (plist-get at :round))
                     '("review doesn't lead to build" returned 2))))
    ;; A role its flow has no step of.
    (let ((at (agent-workspace-test-flows--issue 'open '("flow:ticket" "test")
                                                 '(0 "sam" created "+build" "+flow:ticket")
                                                 '(30 "ken" "+test" "-build"))))
      (should (equal (list (plist-get at :flow) (plist-get at :job) (plist-get at :role) (plist-get at :off))
                     '("ticket" nil "tester" "ticket has no step of the testers"))))
    (let ((at (agent-workspace-test-flows--issue 'open '("flow:workspace-change" "review" "step:merge")
                                                 '(0 "sam" created "+review" "+flow:workspace-change" "+step:merge"))))
      (should (equal (plist-get at :off) "it started at merge: workspace-change starts at build")))
    (let ((at (agent-workspace-test-flows--issue 'closed '("flow:ticket" "build")
                                                 '(0 "sam" created "+build" "+flow:ticket")
                                                 '(30 "sam" closed))))
      (should (equal (list (plist-get at :state) (plist-get at :off) (plist-get at :to-come))
                     '(closed "closed at build, which leads to review" nil))))))

(ert-deftest agent-workspace-flows/a-role-with-two-steps ()
  "The step: label says which; without it, a guess: what follows its last step."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((labelled (agent-workspace-test-flows--issue 'open '("flow:ticket" "review" "step:publish"))))
      (should (equal (plist-get labelled :job) "publish"))
      (should-not (plist-get labelled :guess)))
    (let ((first (agent-workspace-test-flows--issue 'open '("flow:ticket" "review"))))
      (should (equal (list (plist-get first :job) (plist-get first :guess)) '("review" t))))
    ;; Approved, its step: label taken off, none put on.
    (let ((after (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review")
                        (append agent-workspace-test-flows--reviewed '((60 "ada" "-step:approve"))))))
      (should (equal (list (plist-get after :job) (plist-get after :guess) (plist-get after :off))
                     '("publish" t nil)))
      (should (equal (plist-get after :ways)
                     '(("published" flow ("ticket" "check")) ("conflict" back "build") ("red" back "build")))))
    ;; A label of no matter moves nothing.
    (let ((same (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review" "urgent")
                       (append (butlast agent-workspace-test-flows--reviewed) '((60 "ada" "+urgent"))))))
      (should (equal (agent-workspace-test-flows--steps same) '(("build") ("review")))))))

(ert-deftest agent-workspace-flows/waiting-for-the-user ()
  "At a step of the user's: waiting for them, held by an agent or blocked."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((held (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review" "step:approve")
                       agent-workspace-test-flows--reviewed))
          (blocked (agent-workspace-test-flows--issue 'blocked '("flow:ticket" "step:open")
                                                      '(0 "sam" created "+flow:ticket" "+step:open" ("blocked" "")))))
      (should (equal (list (plist-get held :job) (plist-get held :state)) '("approve" user)))
      (should (equal (plist-get (car (last (plist-get held :steps))) :agent) "ada"))
      (should (equal (list (plist-get blocked :job) (plist-get blocked :state) (plist-get blocked :off))
                     '("open" user nil)))
      (should (equal (agent-workspace-test-flows--next blocked) '("build" "review" "approve" "publish"))))))

(ert-deftest agent-workspace-flows/a-choice-forward ()
  "An outcome that goes on past a step: on its path, that step not among its own."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (agent-workspace-test-flows--issue 'closed '("flow:workspace-change" "review" "step:merge")
                                                 '(0 "sam" created "+build" "+flow:workspace-change")
                                                 '(30 "ken" "+review" "-build" "+step:review")
                                                 '(40 "ada" "-step:review" "+step:merge")
                                                 '(50 "ada" closed))))
      (should (equal (agent-workspace-test-flows--steps at :outcomes)
                     '(("build" ("done")) ("review" ("ok")) ("merge" ("done")))))
      (should-not (plist-get at :off)))))

(ert-deftest agent-workspace-flows/opened-again ()
  "Closed, then opened again: another round of the step it's at."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (agent-workspace-test-flows--issue 'open '("flow:verify" "test")
                                                 '(0 "sam" created "+test" "+flow:verify")
                                                 '(5 "ken" claimed) '(9 "ken" closed) '(20 "sam" reopened))))
      (should (equal (agent-workspace-test-flows--steps at :round :state)
                     '(("reproduce" 1 done) ("reproduce" 2 waiting))))
      (should-not (plist-get at :off)))))

(ert-deftest agent-workspace-flows/a-workflow-s-step ()
  "A workflow's step has no role: its step: label says it."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (agent-workspace-test-flows--issue 'open '("flow:audit" "step:scan"))))
      (should (equal (list (plist-get at :job) (plist-get at :state)) '("scan" waiting)))
      (should (equal (plist-get (car (plist-get at :steps)) :workflow) "scan")))
    (should (equal (plist-get (agent-workspace-test-flows--issue 'open '("flow:audit")) :off)
                   "no label says its step in audit"))))

;; ====== PUT IN ITS FLOW AFTER IT WAS FILED ======

(ert-deftest agent-workspace-flows/triaged-into-its-flow ()
  "Its steps begin as it gets its flow: label: the triage is none of them."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    ;; The tester stands for the triager: a role the flow has no step of.
    (let ((at (agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "build")
                                                 '(0 "sam" created "+test")
                                                 '(5 "tess" claimed)
                                                 '(10 "tess" ("open" "") "-test" "+build" "+flow:ticket")
                                                 '(20 "ken" claimed))))
      (should (equal (agent-workspace-test-flows--steps at :round :state :agent :since :off)
                     `(("build" 1 working "ken" ,(agent-workspace-test-flows--at 10) nil))))
      (should-not (or (plist-get at :off) (plist-get at :returned) (plist-get at :before))))))

(ert-deftest agent-workspace-flows/put-in-its-flow-later ()
  "Built and reviewed before its flow: label: not rounds of the flow's, but
known, for the work sent back."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((built '((0 "sam" created "+build")
                   (5 "ken" claimed)
                   (30 "ken" ("open" "") "+review" "-build")
                   (40 "ada" claimed))))
      ;; Sent back by its roles, then put in the flow at its second build.
      (let ((at (apply #'agent-workspace-test-flows--issue 'open '("flow:ticket" "build")
                       (append built '((50 "ada" ("open" "ken") "+build" "-review") (60 "sam" "+flow:ticket"))))))
        (should (equal (agent-workspace-test-flows--steps at :round :state :agent :off)
                       '(("build" 1 waiting "ken" nil))))
        (should (equal (mapcar (lambda (step) (plist-get step :job)) (plist-get at :before)) '("build" "review" "build"))))
      ;; Put in it at its review: a build led there, so it's on its path.
      (let ((at (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review")
                       (append built '((50 "sam" "+flow:ticket"))))))
        (should (equal (agent-workspace-test-flows--steps at :round :state :agent :off)
                       '(("review" 1 working "ada" nil))))
        (should-not (plist-get at :off))
        (should (equal (mapcar (lambda (step) (plist-get step :agent)) (plist-get at :before)) '("ken" "ada"))))
      ;; Put in it past the user's approval: off its path, as ever.
      (let ((at (apply #'agent-workspace-test-flows--issue 'in_progress '("flow:ticket" "review" "step:publish")
                       (append (butlast built) '((50 "sam" "+flow:ticket" "+step:publish"))))))
        (should (string-prefix-p "it started at publish: " (plist-get at :off)))))))

(ert-deftest agent-workspace-flows/out-of-its-flow-for-a-while ()
  "Its flow: label taken off, then put on again: who had it meanwhile did
none of its flow's steps."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let ((at (apply #'agent-workspace-test-flows--issue 'open '("flow:ticket" "review")
                     (append (butlast agent-workspace-test-flows--reviewed)
                             '((50 "sam" ("open" "") "-flow:ticket" "-review" "+test")
                               (55 "tess" claimed)
                               (60 "tess" ("open" "") "+flow:ticket" "+review" "-test"))))))
      (should (equal (agent-workspace-test-flows--steps at :round :agent :off)
                     '(("build" 1 "ken" nil) ("review" 1 "ada" nil))))
      (should-not (plist-get at :before)))))

;; ====== IN NO FLOW ======

(ert-deftest agent-workspace-flows/unknown-labels ()
  "A flow: or step: there isn't: said, the issue in no flow, by its roles."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (pcase-dolist (`(,labels ,problem)
                   '((("flow:deploy" "build")
                      "flow:deploy: no such flow (alert, ticket, verify, workspace-change, audit)")
                     (("flow:verify" "step:paint" "build") "step:paint: no such step in verify (reproduce)")
                     (("flow:verify" "flow:ticket" "build") "several flows: verify, ticket")
                     (("flow:ticket" "step:open" "step:check" "build") "several steps: open, check")))
      (let ((at (agent-workspace-test-flows--issue 'open labels)))
        (should (equal (plist-get at :problem) problem))
        (should-not (plist-get at :flow))
        (should (equal (plist-get at :role) "builder"))))))

(ert-deftest agent-workspace-flows/by-its-roles ()
  "In no flow, or a project without: its roles' steps, then by hands-to."
  (dolist (flows (list nil agent-workspace-test-flows--data))
    (agent-workspace-test-flows flows
      (let ((at (agent-workspace-test-flows--issue 'open '("build")
                                                   '(0 "sam" created "+build")
                                                   '(30 "ken" "+review" "-build")
                                                   '(40 "ada" "+build" "-review"))))
        (should-not (or (plist-get at :flow) (plist-get at :problem) (plist-get at :off)))
        (should (equal (mapcar (lambda (step) (list (plist-get step :role) (plist-get step :round) (plist-get step :state)))
                               (plist-get at :steps))
                       '(("builder" 1 done) ("reviewer" 1 back) ("builder" 2 returned))))
        (should (equal (plist-get at :to-come) '((:job nil :role "reviewer" :round 2)))))))
  ;; A flow: label where there are none is a label like any other.
  (agent-workspace-test-flows nil
    (should-not (plist-get (agent-workspace-test-flows--issue 'open '("build" "flow:ticket")) :problem))))

;; ====== ITS COST, ITS LINKS ======

(ert-deftest agent-workspace-flows/what-its-steps-cost ()
  "Each step's usage by its agent, a turn's end after its hand-over too; none
for one begun before the log."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let* ((usage (lambda (minutes agent tokens cost &optional issue)
                    (list :time (agent-workspace-test-flows--at minutes) :kind 'usage :agent agent
                          :issue (or issue "p-1") :tokens tokens :cost cost :currency "EUR")))
           (log (reverse (list (list :time (agent-workspace-test-flows--at 1) :kind 'open)
                               (funcall usage 10 "kim" 100 1.0)
                               (list :time (agent-workspace-test-flows--at 12) :kind 'renamed :agent "ken" :from "kim")
                               (funcall usage 20 "ken" 5 9.0 "p-2")
                               ;; Its turn's end, handed on a minute before.
                               (funcall usage 31 "ken" 200 0.5)
                               (funcall usage 45 "ada" 50 0.25))))
           (costs (lambda (log)
                    (let ((at (agent-workspace-issue-flow
                               "/p/" (list :id "p-1" :status 'in_progress :labels '("flow:ticket" "review" "step:approve"))
                               :events (apply #'agent-workspace-test-flows--events agent-workspace-test-flows--reviewed)
                               :log log)))
                      (agent-workspace-test-flows--steps at :tokens :cost :currency)))))
      (should (equal (funcall costs log)
                     '(("build" 300 1.5 "EUR") ("review" 50 0.25 "EUR") ("approve" nil nil nil))))
      ;; The log's days gone by: what's left of the build's isn't its cost.
      (should (equal (funcall costs (seq-take log 2))
                     '(("build" nil nil nil) ("review" 50 0.25 "EUR") ("approve" nil nil nil)))))))

(ert-deftest agent-workspace-flows/the-issues-it-led-to ()
  "Issues a flow's outcome ties name each other; others linked don't."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (let* ((alert '(:id "p-1" :title "Alert" :status closed :labels ("flow:alert" "investigation")))
           (fix '(:id "p-2" :title "Fix" :status in_progress :labels ("flow:ticket" "build")))
           (check '(:id "p-3" :title "Check" :status blocked :labels ("flow:ticket" "step:check")))
           (publish '(:id "p-4" :title "Publish" :status closed :labels ("flow:ticket" "review" "step:publish")))
           (other '(:id "p-5" :title "Other" :status open :labels ("build")))
           (tied (lambda (issue key &rest linked)
                   (mapcar (lambda (link) (mapcar (lambda (key) (plist-get link key)) '(:id :flow :job :outcome :from)))
                           (plist-get (agent-workspace-issue-flow "/p/" issue :linked linked) key)))))
      (should (equal (funcall tied alert :leads-to fix other) '(("p-2" "ticket" "build" "fix" "investigate"))))
      (should (equal (funcall tied fix :comes-from alert other publish) '(("p-1" "alert" "investigate" "fix" "investigate"))))
      ;; Of one flow: only the step its outcome names.
      (should (equal (funcall tied publish :leads-to fix check) '(("p-3" "ticket" "check" "published" "publish"))))
      (should-not (funcall tied publish :comes-from fix check))
      (should (equal (funcall tied check :comes-from publish fix) '(("p-4" "ticket" "publish" "published" "publish"))))
      (should-not (funcall tied check :leads-to publish fix)))))

;; ====== READ ======

(defmacro agent-workspace-test-flows--project (&rest body)
  "BODY in a new project, `project', with the four first starters.
`warnings', those shown."
  `(agent-workspace-test-with-four-starters
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "flows-") t))))
            (default-directory project)
            (agent-workspace--flows-cache (make-hash-table :test #'equal))
            (warnings nil))
       (agent-workspace-test--call "git" "init" "-q")
       (cl-letf (((symbol-function 'display-warning)
                  (lambda (_type message &rest _) (push message warnings))))
         ,@body))))

(defun agent-workspace-test-flows--write (project name text)
  "TEXT written as PROJECT's flow NAME."
  (let ((file (expand-file-name (concat ".agent-workspace/flows/" name ".yml") project)))
    (make-directory (file-name-directory file) t)
    (write-region text nil file nil 'silent)))

(ert-deftest agent-workspace-flows/the-files-read ()
  "With Agent workflow itself: the files read, kept, read again once changed;
their problems listed with the roles'."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-flows--project
   (should-not (agent-workspace-flows project))
   (dolist (name '("ticket" "workspace-change"))
     (agent-workspace-test-flows--write
      project name (with-temp-buffer
                     (insert-file-contents (expand-file-name (concat name ".yml") agent-workspace-test-flows--dir))
                     (buffer-string))))
   (let ((flows (agent-workspace-flows project)))
     (dolist (name '("ticket" "workspace-change"))
       (let ((expected (plist-get (cdr (assoc name agent-workspace-test-flows--data)) :jobs)))
         (should (equal (mapcar #'car (plist-get (cdr (assoc name flows)) :jobs)) (mapcar #'car expected)))
         (pcase-dolist (`(,job . ,spec) expected)
           (dolist (key '(:needs :role :outcomes))
             (should (equal (plist-get (agent-workspace--flow-job (cdr (assoc name flows)) job) key)
                            (plist-get spec key)))))))
     (should-not (agent-workspace-flow-problems project))
     (should (eq (agent-workspace-flows project) flows)))
   (should-not warnings)
   (should-not (agent-workspace-check-roles project))
   ;; A role there isn't: left out, said once, and listed.
   (agent-workspace-test-flows--write project "broken" "description: Broken.\njobs:\n  paint:\n    role: painter\n")
   (should-not (assoc "broken" (agent-workspace-flows project)))
   (agent-workspace-flows project)
   (should (= (length warnings) 1))
   (let ((problems (agent-workspace-check-roles project)))
     (should (equal (mapcar #'car problems) '(error)))
     (should (string-search "broken.yml:4: role painter: no such role" (cadr (car problems)))))
   (with-current-buffer "*agent-workspace roles*"
     (should (string-search ".agent-workspace/flows/broken.yml:4: error: role painter" (buffer-string))))))

(ert-deftest agent-workspace-flows/a-role-without-labels ()
  "With Agent workflow itself: a step whose role has no labels, a warning
with its line, its flow kept; none for a step of the user's, a workflow's
or a role's with labels; gone once the role gets labels."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-flows--project
   (let ((workflow (expand-file-name ".agent-workflow/workflows/scan.yml" project))
         (role (expand-file-name ".agent-workspace/roles/scribe.md" project))
         (said (concat "change.yml:%d: step %s: its role, scribe, has no labels, "
                       "so no agent takes an issue there")))
     (make-directory (file-name-directory workflow) t)
     (write-region "name: scan\njobs:\n  scan:\n    steps:\n      - run: ls\n" nil workflow nil 'silent)
     ;; An outcome named as a later step, and one named role, aren't it.
     (agent-workspace-test-flows--write
      project "change"
      (concat "description: A change.\njobs:\n  build:\n    role: builder\n    outcomes:\n      write: goto write\n"
              "      role: end\n  # Its words.\n  write:\n    needs: build\n    outcomes:\n      role: continue\n"
              "    role: scribe\n  scan:\n    needs: write\n    workflow: scan\n  approve:\n    needs: scan\n"
              "    role: user\n  polish: {needs: approve, role: scribe}\n"))
     (let ((problems (agent-workspace-flow-problems project)))
       (should (equal (mapcar #'car problems) '(warning warning)))
       (should (string-suffix-p (format said 13 "write") (cadr (nth 0 problems))))
       (should (string-suffix-p (format said 20 "polish") (cadr (nth 1 problems)))))
     (should (assoc "change" (agent-workspace-flows project)))
     (should (= (length warnings) 2))
     (should (equal (mapcar #'car (agent-workspace-check-roles project)) '(warning warning)))
     (with-current-buffer "*agent-workspace roles*"
       (should (string-search ".agent-workspace/flows/change.yml:13: warning: step write: its role, scribe"
                              (buffer-string))))
     (should (seq-some (lambda (problem) (string-suffix-p (format said 13 "write") problem))
                       (plist-get (agent-workspace--request-flows project nil) :problems)))
     (make-directory (file-name-directory role) t)
     (write-region "---\ndescription: Writes.\nlabels: words\n---\nWrite.\n" nil role nil 'silent)
     (should-not (agent-workspace-flow-problems project))
     (should-not (agent-workspace-check-roles project)))))

(defun agent-workspace-test-flows--found (flows &optional left-out)
  "What the graph of FLOWS has wrong: (LEVEL FILE:LINE WHAT) each.
FLOWS, ((NAME . JOBS)...), JOBS its file's lines under jobs:, written in a
new project and read by Agent workflow; LEFT-OUT, a flow with an error
there too, its own problem not among them."
  (agent-workspace-test-flows--project
   (pcase-dolist (`(,name . ,jobs) flows)
     (agent-workspace-test-flows--write project name (concat "description: One.\njobs:\n" (string-join jobs "\n") "\n")))
   (when left-out
     (agent-workspace-test-flows--write project left-out "description: One.\njobs:\n  a: {role: painter}\n"))
   (cl-loop for finding in (agent-workspace-flow-findings project)
            unless (eq (plist-get finding :level) 'error)
            collect (list (plist-get finding :level)
                          (format "%s:%d" (file-name-nondirectory (plist-get finding :file)) (plist-get finding :line))
                          (plist-get finding :step)
                          (car (split-string (plist-get finding :what) "[,:]"))))))

(ert-deftest agent-workspace-flows/checked-as-one-graph ()
  "With Agent workflow itself: a step no outcome leads to, one no path ends
from, a flow connected to no other, within a flow and across two; none for
a loop with a way out, a starting step, a flow alone."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (let ((unled "no other step's outcome leads to it")
        (endless "every way from it leads round a loop")
        (alone "not connected to another flow")
        (loop '("  build: {role: builder}"
                "  review: {needs: build, role: reviewer, outcomes: {ok: continue, changes: rerun build}}")))
    (cl-flet ((found (&rest flows) (agent-workspace-test-flows--found flows)))
      ;; A loop with a way out, a flow alone; a second step that starts.
      (should-not (found (cons "one" loop)))
      (should-not (found (cons "one" (append loop '("  check: {role: user}")))))
      ;; A step skipped by all: by a goto, by an end; its own rerun leads
      ;; no issue to it.
      (should (equal (found '("one" "  build: {role: builder, outcomes: {done: goto merge}}"
                              "  audit: {needs: build, role: reviewer, outcomes: {ok: continue, again: rerun audit}}"
                              "  merge: {needs: audit, role: reviewer}"))
                     `((warning "one.yml:4" "audit" ,unled))))
      (should (equal (found '("one" "  build: {role: builder, outcomes: {done: end}}" "  merge:" "    needs: build"
                              "    role: reviewer"))
                     `((warning "one.yml:4" "merge" ,unled))))
      ;; Led to from another flow alone.
      (should-not (found '("one" "  build: {role: builder, outcomes: {done: flow two merge}}")
                         '("two" "  build: {role: builder, outcomes: {done: end}}" "  merge: {needs: build, role: reviewer}")))
      ;; No way out, in a flow; a step that leads into the loop, too.
      (should (equal (found '("one" "  plan: {role: user}" "  build: {needs: plan, role: builder}"
                              "  review: {needs: build, role: reviewer, outcomes: {changes: rerun build, again: rerun review}}"))
                     `((warning "one.yml:3" "plan" ,endless) (warning "one.yml:4" "build" ,endless)
                       (warning "one.yml:5" "review" ,endless))))
      ;; Across two; one of several issues that ends is a way out.
      (should (equal (found '("one" "  build: {role: builder, outcomes: {done: flow two}}")
                            '("two" "  check: {role: reviewer, outcomes: {bad: flow one}}"))
                     `((warning "one.yml:3" "build" ,endless) (warning "two.yml:3" "check" ,endless))))
      (should-not (found '("one" "  build: {role: builder, outcomes: {done: [flow two, flow two close]}}")
                         '("two" "  check: {role: reviewer, outcomes: {bad: flow one}}" "  close: {role: user}")))
      ;; Connected or not: its own flow named isn't another; one way is enough.
      (should (equal (found (cons "one" loop) '("three" "  a: {role: builder, outcomes: {ok: end, more: flow three}}")
                            '("two" "  a: {role: builder}") '("four" "  a: {role: builder, outcomes: {ok: flow two}}"))
                     `((info "one.yml:1" nil ,alone) (info "three.yml:1" nil ,alone))))
      ;; A flow left out for an error may lead anywhere, and end.
      (should-not (agent-workspace-test-flows--found
                   '(("one" "  build: {role: builder, outcomes: {done: flow two}}" "  merge: {needs: build, role: reviewer}")) "two"))
      (should (equal (agent-workspace-test-flows--found
                      '(("one" "  build: {role: builder, outcomes: {again: rerun build}}")) "two")
                     `((warning "one.yml:3" "build" ,endless)))))))

(ert-deftest agent-workspace-flows/its-findings ()
  "With Agent workflow itself: every problem of the flows' files, the errors
first, with its flow, step, file and line, then information, which is no
problem: not shown as a warning, nor listed with them.  A flow with
warnings is followed as ever; its files gone, nothing is found."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-flows--project
   (cl-flet ((found () (mapcar (lambda (finding) (mapcar (lambda (key) (plist-get finding key)) '(:level :flow :step :line)))
                               (agent-workspace-flow-findings project))))
     (should-not (found))
     (agent-workspace-test-flows--write
      project "change" (concat "jobs:\n  build:\n    role: builder\n    outcomes:\n      done: end\n"
                               "  audit:\n    needs: build\n    colour: red\n    role: reviewer\n"))
     (agent-workspace-test-flows--write project "other" "description: Alone.\njobs:\n  build: {role: builder}\n")
     (should (equal (found) '((warning "change" nil 1) (warning "change" "audit" 8) (warning "change" "audit" 6)
                              (info "change" nil 1) (info "other" nil 1))))
     (should (equal (plist-get (nth 2 (agent-workspace-flow-findings project)) :what)
                    "no other step's outcome leads to it, so no issue gets there"))
     ;; Information: no problem of the flows.
     (should (= (length warnings) 3))
     (should (equal (mapcar #'car (agent-workspace-flow-problems project)) '(warning warning warning)))
     (should (equal (mapcar #'car (agent-workspace-check-roles project)) '(warning warning warning)))
     (with-current-buffer "*agent-workspace roles*"
       (should (string-search ".agent-workspace/flows/change.yml:6: warning: step audit: no other step's outcome"
                              (buffer-string)))
       (should-not (string-search "not connected" (buffer-string))))
     ;; Its issues move on as before.
     (dolist (name '("change" "other"))
       (let ((of (agent-workspace--flow-of project (list "build" (concat "flow:" name)))))
         (should (equal (plist-get (car of) :name) name))
         (should-not (cdr of))
         (should-not (agent-workspace--flow-missing
                      project (list :id "p-1" :status 'open :type "task" :labels (list "build" (concat "flow:" name)))))))
     ;; An error: first.
     (agent-workspace-test-flows--write project "other" "description: Alone.\njobs:\n  build:\n    role: painter\n")
     (should (equal (found) '((error "other" "build" 4) (warning "change" nil 1) (warning "change" "audit" 8))))
     (delete-directory (expand-file-name ".agent-workspace/flows" project) t)
     (should-not (found)))))

(ert-deftest agent-workspace-flows/the-job-a-line-is-in ()
  "Each line of a flow's file to its job; none before the jobs, or after."
  (let ((file (agent-workspace-test-tmp-file "line-job.yml")))
    (make-directory (file-name-directory file) t)
    (write-region (concat "name: one\njobs:\n  # The first.\n  build:\n    role: builder\n\n  \"review\":\n"
                          "    needs: build\n    outcomes:\n      merge: end\n  last: {role: user}\ndescription: One.\n")
                  nil file nil 'silent)
    (should (equal (mapcar (lambda (line) (agent-workspace--flow-line-job file line)) (number-sequence 1 12))
                   '(nil nil nil "build" "build" "build" "review" "review" "review" "review" "last" nil)))
    (should (equal (mapcar (lambda (job) (agent-workspace--flow-job-line file job)) '("build" "review" "last" "nope"))
                   '(4 7 11 1)))
    (should-not (agent-workspace--flow-line-job (concat file ".gone") 4))))

(ert-deftest agent-workspace-flows/its-steps-parts-read ()
  "A step's parts, in order, its commands' regexps; a wrong one, a problem
with its line, its flow left out."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-flows--project
   (let ((text (concat "description: A change.\njobs:\n  build:\n    role: builder\n"
                       "    parts:\n      suite: %s\n      merge: ^git merge\n")))
     (agent-workspace-test-flows--write project "change" (format text "make (check|test)"))
     (should (equal (mapcar #'car (plist-get (agent-workspace--flow-job
                                              (cdr (assoc "change" (agent-workspace-flows project))) "build")
                                             :parts))
                    '("suite" "merge")))
     (should-not (agent-workspace-flow-problems project))
     (agent-workspace-test-flows--write project "change" (format text "'make \\(test'"))
     (should-not (assoc "change" (agent-workspace-flows project)))
     (should (string-search "change.yml:6: " (format "%S" (agent-workspace-flow-problems project)))))))

(ert-deftest agent-workspace-flows/how-a-new-issue-is-filed ()
  "Its labels and status at each step it may start at: step: only when its
role's label doesn't say which, blocked at a step of the user's."
  (agent-workspace-test-flows agent-workspace-test-flows--data
    (cl-flet ((starts (name)
                (mapcar (pcase-lambda (`(,job . ,start)) (list job (plist-get start :labels) (plist-get start :status)))
                        (agent-workspace-flow-starts "/p/" name))))
      (should (equal (starts "ticket")
                     '(("open" ("flow:ticket" "step:open") "blocked") ("build" ("build" "flow:ticket") "open")
                       ("check" ("flow:ticket" "step:check") "blocked")
                       ("ready" ("review" "flow:ticket" "step:ready") "open"))))
      (should (equal (starts "alert") '(("investigate" ("investigation" "flow:alert") "open"))))
      (should (equal (starts "verify") '(("reproduce" ("test" "flow:verify") "open"))))
      (should (equal (starts "workspace-change") '(("build" ("build" "flow:workspace-change") "open"))))
      (should (equal (starts "audit") '(("scan" ("flow:audit" "step:scan") "open"))))
      (should-not (starts "nope"))
      ;; Filed so, an issue is at that step, on its path, no guess.
      (pcase-dolist (`(,name . ,_) agent-workspace-test-flows--data)
        (pcase-dolist (`(,job ,labels ,status) (starts name))
          (let ((at (apply #'agent-workspace-test-flows--issue (intern status) labels
                           (list (append '(0 "sam" created) (mapcar (lambda (label) (concat "+" label)) labels))))))
            (should (equal (list (plist-get at :flow) (plist-get at :job) (plist-get at :guess) (plist-get at :off))
                           (list name job nil nil)))))))))

(ert-deftest agent-workspace-flows/an-issue-its-flow-missing ()
  "An open issue for a role, with no flow: label or an unknown one: why; one
in a flow, for no role, an epic or closed, and all without flows: nil."
  (cl-flet ((missing (status type &rest labels)
              (agent-workspace--flow-missing "/p/" (list :id "p-1" :status status :type type :labels labels))))
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (dolist (status '(open in_progress blocked))
        (should (equal (missing status "task" "build") "no flow: label")))
      (should (string-prefix-p "flow:tikcet: no such flow (" (missing 'open "task" "build" "flow:tikcet")))
      (should-not (missing 'open "task" "build" "flow:ticket"))
      (should-not (missing 'open "task" "urgent"))
      (should-not (missing 'open "task"))
      (should-not (missing 'open "epic" "build"))
      (should-not (missing 'closed "task" "build")))
    (agent-workspace-test-flows nil
      (should-not (missing 'open "task" "build"))
      (should-not (missing 'open "task" "build" "flow:ticket")))))

(ert-deftest agent-workspace-flows/its-file-with-errors ()
  "An issue whose flow's file has errors: why, with the first error's line,
the project's only flow or not, and named beside another flow; one of a
flow with no file: said too; another flow's issue: as ever."
  (cl-flet ((why (&rest labels)
              (agent-workspace--flow-missing "/p/" (list :id "p-1" :status 'open :type "task" :labels labels))))
    (let ((broken "flow:ticket: its file has errors (.agent-workspace/flows/ticket.yml:7: role bulder: no such role (builder, user))"))
      (agent-workspace-test-flows-broken "ticket"
        (agent-workspace-test-flows nil
          (should (equal (why "review" "flow:ticket" "step:review") broken))
          (should (equal (why "review" "flow:nope") "flow:nope: no such flow (none without errors)"))
          (should-not (why "review")))
        (agent-workspace-test-flows (assoc-delete-all "ticket" (copy-sequence agent-workspace-test-flows--data))
          (should (equal (why "review" "flow:ticket" "step:review") broken))
          (should (equal (why "review" "flow:alert" "flow:ticket") broken))
          (should-not (why "investigation" "flow:alert"))
          (should (string-prefix-p "flow:nope: no such flow (" (why "review" "flow:nope"))))))))

(ert-deftest agent-workspace-flows/a-role-renamed ()
  "With Agent workflow itself: the starter flow with an approval, a role in it
misspelt, then put right."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-flows--project
   (let ((text (with-temp-buffer
                 (insert-file-contents (expand-file-name "build-with-approval.yml" agent-workspace-starter-flows-directory))
                 (buffer-string)))
         (labels '("review" "flow:build-with-approval" "step:review")))
     (agent-workspace-test-flows--write project "build-with-approval" (string-replace "role: builder" "role: bulder" text))
     (should-not (agent-workspace-flows project))
     (should (string-match-p (concat "\\`flow:build-with-approval: its file has errors "
                                     "(\\.agent-workspace/flows/build-with-approval\\.yml:[0-9]+: role bulder: no such role")
                             (cdr (agent-workspace--flow-of project labels))))
     (agent-workspace-test-flows--write project "build-with-approval" text)
     (should (equal (plist-get (car (agent-workspace--flow-of project labels)) :name) "build-with-approval"))
     (should-not (cdr (agent-workspace--flow-of project labels))))))

(ert-deftest agent-workspace-flows/without-agent-workflow ()
  "Flow files without Agent workflow, or one that reads none: no flows, no
problem, nothing said; without flow files, it isn't even loaded."
  (agent-workspace-test-flows--project
   (let ((asked nil) (there nil) (require (symbol-function 'require)))
     (cl-letf (((symbol-function 'require)
                (lambda (feature &rest args)
                  (if (eq feature 'agent-workflow) (progn (setq asked t) there) (apply require feature args))))
               ((symbol-function 'agent-workflow-flows) nil))
       (should-not (agent-workspace-flows project))
       (should (equal (agent-workspace-flows-why-none project) "no flow files in .agent-workspace/flows/"))
       (should-not asked)
       (agent-workspace-test-flows--write project "ticket" "jobs:\n  build:\n    role: painter\n")
       (dolist (installed '(nil t))
         (setq there installed)
         (should-not (agent-workspace-flows project))
         (should-not (agent-workspace--flow-of project '("build" "flow:ticket")))
         (should (string-search (if installed "too old" "isn't installed") (agent-workspace-flows-why-none project)))
         (should-not (agent-workspace-check-roles project)))
       (should asked)
       (should-not warnings)))))

(ert-deftest agent-workspace-flows/read-in-the-background ()
  "An issue asked of bd: its steps, its links, what it cost; bd failing said."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-flows--project
     (agent-workspace-test-stand-in-bd-init)
     (agent-workspace-test-flows agent-workspace-test-flows--data
       (let ((agent-workspace--logs (make-hash-table :test #'equal))
             (answer nil))
         (agent-workspace-test--call "bd" "create" "--title" "Alert" "--labels" "flow:alert,investigation")
         (agent-workspace-test--call "bd" "update" "demo-1" "--claim")
         (agent-workspace-test--call "bd" "create" "--title" "Fix" "--labels" "flow:ticket,build")
         ;; Linked, as bd dep add does: the stand-in has no such command.
         (let* ((file (expand-file-name ".beads/stand-in.json" project))
                (db (with-temp-buffer (insert-file-contents file) (json-parse-buffer)))
                (fix (seq-find (lambda (issue) (equal (gethash "id" issue) "demo-2")) (gethash "issues" db))))
           (puthash "links" [(:type "discovered-from" :id "demo-1")] fix)
           (write-region (json-serialize db) nil file nil 'silent))
         (agent-workspace-issue-flow-read project "demo-1" (lambda (at) (setq answer at)))
         (should-not answer)
         (should (agent-workspace-test-wait-for (lambda () answer)))
         (should (equal (list (plist-get answer :flow) (plist-get answer :job) (plist-get answer :state))
                        '("alert" "investigate" working)))
         (should (equal (mapcar (lambda (link) (plist-get link :id)) (plist-get answer :leads-to)) '("demo-2")))
         (setq answer nil)
         (agent-workspace-issue-flow-read project "demo-9" (lambda (at) (setq answer at)))
         (should (agent-workspace-test-wait-for (lambda () answer)))
         (should (eq answer 'error)))))))

(provide 'agent-workspace-flows-tests)

;;; agent-workspace-flows-tests.el ends here
