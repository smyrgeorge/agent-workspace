;;; agent-workspace-reader-flow-tests.el --- Tests for Agent workspace: an issue's flow in its reader  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-reader-flow.el: the Flow section of the issue reader, an
;; issue's steps in its flow as a checklist and a graph: its rounds, who,
;; when, how long, the cost, why it was sent back; one waiting for the user;
;; what an issue in no flow has instead; the cursor kept as it grows.  In the
;; app, below the list and in the stage's place: agent-workspace-app-tests.el.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-reader-flow--back
  '((0 "sam" "label_added" :comment "Added label: build")
    (0 "sam" "label_added" :comment "Added label: flow:change")
    (0 "sam" "created")
    (5 "ken" "claimed" :new_value "{\"assignee\":\"ken\",\"status\":\"in_progress\"}")
    (30 "ken" "status_changed" :new_value "{\"assignee\":\"\",\"status\":\"open\"}")
    (30 "ken" "label_added" :comment "Added label: review")
    (30 "ken" "label_removed" :comment "Removed label: build")
    (40 "ada" "claimed" :new_value "{\"assignee\":\"ada\",\"status\":\"in_progress\"}")
    (60 "ada" "status_changed" :old_value "{\"notes\":\"Built.\"}"
        :new_value "{\"assignee\":\"ken\",\"status\":\"open\",\"notes\":\"Built.\\nada, 2026-12-18: Misses the escapes.\\n\\nMore of it.\"}")
    (60 "ada" "label_added" :comment "Added label: build")
    (60 "ada" "label_removed" :comment "Removed label: review")
    (65 "ken" "claimed" :new_value "{\"assignee\":\"ken\",\"status\":\"in_progress\"}"))
  "The history of an issue reviewed, sent back once, and being built again.
Its events, oldest first: (MINUTES ACTOR TYPE FIELD VALUE...).")

(defconst agent-workspace-test-reader-flow--flows
  '(("change" :name "change"
     :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer"
             :outcomes (("ok" . continue) ("changes" rerun "build")))
            ("approve" :name "approve" :needs ("review") :role "user"
             :outcomes (("approved" . continue) ("no" rerun "build")))
            ("merge" :name "merge" :needs ("approve") :role "reviewer" :outcomes (("done" . continue))))))
  "A flow with a review that sends back and a step of the user's.")

(defun agent-workspace-test-reader-flow--time (minutes)
  "MINUTES past 9:00 on 2026-12-18, as bd writes it."
  (format "2026-12-18T%02d:%02d:00Z" (+ 9 (/ minutes 60)) (% minutes 60)))

(defun agent-workspace-test-reader-flow--data (status labels events)
  "The reader's data of p-1, of STATUS and LABELS, all of it fetched.
EVENTS as `agent-workspace-test-reader-flow--back' has them."
  (agent-workspace--reader-flow-fetched
   nil "/p/" "p-1"
   (list :issue `((id . "p-1") (title . "Lex it") (status . ,status) (labels . ,labels) (issue_type . "task")
                  (description . "The lexer.") (created_at . ,(agent-workspace-test-reader-flow--time 0)))
         :events (mapcar (pcase-lambda (`(,minutes ,actor ,type . ,fields))
                           (append `((event_type . ,type) (actor . ,actor)
                                     (created_at . ,(agent-workspace-test-reader-flow--time minutes)))
                                   (cl-loop for (key value) on fields by #'cddr
                                            collect (cons (intern (substring (symbol-name key) 1)) value))))
                         (reverse events)))))

(defmacro agent-workspace-test-reader-flow (&rest body)
  "BODY in the project \"/p/\", its flow change; no crew, no log."
  (declare (indent 0))
  `(progn
     (skip-unless (require 'agent-workflow-jobs nil t))
     (agent-workspace-test-flows agent-workspace-test-reader-flow--flows
       (cl-letf (((symbol-function 'agent-workspace-log-entries) #'ignore)
                 ((symbol-function 'agent-workspace--log-reading-p) #'ignore)
                 ((symbol-function 'agent-workspace--reader-prefix) (lambda (&rest _) "p-"))
                 ((symbol-function 'agent-workspace--reader-holder) #'ignore)
                 ((symbol-function 'agent-workspace--reader-story-text) (lambda (&rest _) "   the story")))
         ,@body))))

(defun agent-workspace-test-reader-flow--drawn (data width &optional folded)
  "DATA as the reader draws it WIDTH wide, as plain text, FOLDED folded."
  (with-temp-buffer
    (setq-local agent-workspace--reader-folded folded)
    (substring-no-properties (agent-workspace--reader-text "/p/" "p-1" data width nil))))

(defun agent-workspace-test-reader-flow--words (text)
  "TEXT on one line, its columns' border and its runs of blanks one blank."
  (string-join (split-string text "[ \n│]+" t) " "))

(ert-deftest agent-workspace-reader-flow/sent-back-once-both-rounds ()
  "Sent back once: both rounds as jobs, who, their times and why it went back."
  (agent-workspace-test-reader-flow
    (let* ((data (agent-workspace-test-reader-flow--data "in_progress" '("build" "flow:change")
                                                         agent-workspace-test-reader-flow--back))
           (jobs (agent-workspace--reader-flow-jobs (plist-get data :flow)
                                                    (cdar agent-workspace-test-reader-flow--flows))))
      (should (equal (mapcar (lambda (job) (mapcar (lambda (key) (plist-get job key)) '(:name :status :who :needs :to :reason)))
                             jobs)
                     '(("build" done "ken" nil nil nil)
                       ("review" back "ada" ("build") "build" "Misses the escapes.")
                       ("build" running "ken" ("review") nil nil)
                       ("review" nil "reviewer" ("build") nil nil)
                       ("approve" nil "you" ("review") nil nil)
                       ("merge" nil "reviewer" ("approve") nil nil))))
      ;; Built from 5 to 30, reviewed from 40 to 60.
      (should (equal (mapcar (lambda (job) (- (plist-get job :ended) (plist-get job :started))) (seq-take jobs 2))
                     '(1500.0 1200.0)))
      ;; The one it's at says since when: no time of it counts.
      (should-not (plist-get (nth 2 jobs) :started))
      (should (string-prefix-p "since " (plist-get (nth 2 jobs) :detail)))
      (dolist (width '(80 40))
        (let ((words (agent-workspace-test-reader-flow--words (agent-workspace-test-reader-flow--drawn data width))))
          (dolist (part '("▾ Flow · change" "✓ build" "25m 00s ken" "20m 00s ada" "● build r2" "○ review r2"
                          "review ↩ ─▶ build r2 ●"))
            (should (string-search part words)))
          ;; Beside the graph, a line of the checklist is cut by the graph's.
          (when (= width 40)
            (should (string-search "↩ build: Misses the escapes." words)))
          ;; Its roles' line is what an issue in no flow has.
          (should-not (string-search "closed ○" words)))))))

(ert-deftest agent-workspace-reader-flow/done-again-both-rounds ()
  "A step that reran itself: both rounds drawn, and why."
  (agent-workspace-test-reader-flow
    (cl-letf (((symbol-function 'agent-workspace-flows)
               (lambda (&optional _)
                 '(("own" :name "own" :jobs (("review" :name "review" :role "reviewer"
                                              :outcomes (("ok" . end) ("again" rerun "review")))))))))
      (let ((words (agent-workspace-test-reader-flow--words
                    (agent-workspace-test-reader-flow--drawn
                     (agent-workspace-test-reader-flow--data
                      "in_progress" '("review" "flow:own")
                      '((0 "sam" "label_added" :comment "Added label: review")
                        (0 "sam" "label_added" :comment "Added label: flow:own")
                        (0 "sam" "created")
                        (5 "ada" "claimed" :new_value "{\"assignee\":\"ada\",\"status\":\"in_progress\"}")
                        (30 "ada" "updated" :old_value "{}" :new_value "{\"notes\":\"Again at review: New tests.\"}")))
                     40))))
        (dolist (part '("● review r2" "↩ review: New tests."))
          (should (string-search part words)))))))

(ert-deftest agent-workspace-reader-flow/side-by-side-when-wide ()
  "The graph beside the checklist where both fit, else under it."
  (agent-workspace-test-reader-flow
    (let ((data (agent-workspace-test-reader-flow--data "in_progress" '("build" "flow:change")
                                                        agent-workspace-test-reader-flow--back)))
      (should (string-match-p "✓ build .*│ build ✓" (agent-workspace-test-reader-flow--drawn data 80)))
      (should-not (string-search "│" (agent-workspace-test-reader-flow--drawn data 40)))
      (dolist (width '(80 40 30))
        (dolist (line (split-string (agent-workspace--reader-flow-body
                                     (plist-get data :flow) (cdar agent-workspace-test-reader-flow--flows) width nil)
                                    "\n"))
          (should (<= (string-width line) width)))))))

(ert-deftest agent-workspace-reader-flow/waiting-for-the-user ()
  "A step of the user's stands out: ◆, asked by whom; its folded line too."
  (agent-workspace-test-reader-flow
    (let* ((data (agent-workspace-test-reader-flow--data
                  "in_progress" '("review" "flow:change" "step:approve")
                  (append (seq-take agent-workspace-test-reader-flow--back 8)
                          '((50 "ada" "label_added" :comment "Added label: step:approve")))))
           (words (agent-workspace-test-reader-flow--words (agent-workspace-test-reader-flow--drawn data 80))))
      (should (string-search "◆ approve" words))
      (should (string-search "asked by ada" words))
      (should (string-search "approve ◆ ─▶ merge ○" words))
      (should (string-search "▸ Flow · change ◆ approve · waits for you\n"
                             (replace-regexp-in-string "  +" " " (agent-workspace-test-reader-flow--drawn data 80 '(flow)))))
      (should (equal (get-text-property 0 'face (agent-workspace--reader-flow-summary (plist-get data :flow)))
                     'warning)))))

(ert-deftest agent-workspace-reader-flow/what-a-step-cost-and-why ()
  "A step's cost: money, else its tokens; why it went back: its note's first
paragraph without who wrote it, else the one outcome that leads there."
  (should (equal (agent-workspace--reader-flow-cost '(:tokens 12000 :cost 0.42 :currency "USD")) "$0.42"))
  (should (equal (agent-workspace--reader-flow-cost '(:tokens 12000 :cost 0)) "12k tokens"))
  (should-not (agent-workspace--reader-flow-cost nil))
  (should (equal (agent-workspace--reader-flow-reason
                  '(:reason "ada, 2026-12-18 10:20: Too slow:\nsee the log.\n\nMore." :outcomes ("changes")))
                 "Too slow:\nsee the log."))
  (should (equal (agent-workspace--reader-flow-reason '(:outcomes ("changes"))) "changes"))
  (should-not (agent-workspace--reader-flow-reason '(:outcomes ("conflict" "red")))))

(ert-deftest agent-workspace-reader-flow/in-no-flow-the-line-of-its-roles ()
  "In no flow, or without Agent workflow's drawing: its roles' line, no Flow
section; a flow there isn't, said."
  (agent-workspace-test-reader-flow
    (cl-letf (((symbol-function 'agent-workspace-label-role)
               (lambda (_project label) (and (equal label "build") "builder")))
              ((symbol-function 'agent-workspace--project-role) #'ignore))
      (let* ((plain (agent-workspace-test-reader-flow--data "open" '("build") nil))
             (text (agent-workspace-test-reader-flow--drawn plain 80)))
        (should-not (plist-get plain :flow))
        (should (string-search "builder ● ─▶" text))
        (should (string-search "in no flow: no flow: label" text))
        (should-not (string-search "Flow ·" text))
        ;; Closed, or its project without flows: none missed.
        (should-not (string-search "in no flow" (agent-workspace-test-reader-flow--drawn
                                                 (agent-workspace-test-reader-flow--data "closed" '("build") nil) 80)))
        (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore))
          (should-not (string-search "in no flow" (agent-workspace-test-reader-flow--drawn plain 80)))))
      (let ((text (agent-workspace-test-reader-flow--drawn
                   (agent-workspace-test-reader-flow--data "open" '("build" "flow:chnge") nil) 80)))
        (should (string-search "builder ● ─▶" text))
        (should (string-search "in no flow: flow:chnge: no such flow (change)" text))
        (should-not (string-search "Flow ·" text)))
      ;; Its file with errors, the project's only one.
      (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore))
        (agent-workspace-test-flows-broken "change"
          (let ((text (agent-workspace-test-reader-flow--drawn
                       (agent-workspace-test-reader-flow--data "open" '("build" "flow:change") nil) 200)))
            (should (string-search "builder ● ─▶" text))
            (should (string-search "flow:change: its file has errors (.agent-workspace/flows/change.yml:7: role bulder" text))
            (should-not (string-search "Flow ·" text)))))
      (cl-letf (((symbol-function 'agent-workflow-jobs-components) nil))
        (let ((text (agent-workspace-test-reader-flow--drawn
                     (agent-workspace-test-reader-flow--data "open" '("build" "flow:change") nil) 80)))
          (should (string-search "builder ● ─▶" text))
          (should-not (string-search "Flow ·" text)))))))

(ert-deftest agent-workspace-reader-flow/the-cursor-kept-as-it-grows ()
  "Drawn again with more steps: the cursor on the line it was on, in a
section under the flow, in the flow, and above it."
  (agent-workspace-test-reader-flow
    (let ((before (agent-workspace-test-reader-flow--data "open" '("review" "flow:change")
                                                          (seq-take agent-workspace-test-reader-flow--back 7)))
          (after (agent-workspace-test-reader-flow--data "in_progress" '("build" "flow:change")
                                                         agent-workspace-test-reader-flow--back)))
      (with-temp-buffer
        (agent-workspace-reader-mode)
        (setq agent-workspace--reader-project "/p/" agent-workspace--reader-id "p-1")
        (pcase-dolist (`(,line ,there) '(("The lexer" "The lexer") ("the story" "the story")
                                         ("✓ build" "✓ build") ("[review" "[build")))
          (setq agent-workspace--reader-data before)
          (agent-workspace--reader-draw (current-buffer))
          (goto-char (point-min))
          (search-forward line)
          (goto-char (+ 2 (match-beginning 0)))
          (let ((column (current-column))
                (lines (line-number-at-pos (point-max))))
            (setq agent-workspace--reader-data after)
            (agent-workspace--reader-draw (current-buffer))
            (should (> (line-number-at-pos (point-max)) lines))
            (should (= (current-column) column))
            (should (string-search there (buffer-substring (line-beginning-position) (line-end-position))))))))))

(provide 'agent-workspace-reader-flow-tests)

;;; agent-workspace-reader-flow-tests.el ends here
