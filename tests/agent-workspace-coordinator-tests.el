;;; agent-workspace-coordinator-tests.el --- Tests for Agent workspace: the coordinator  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-coordinator.el: where an issue goes by its step's outcome,
;; worked out with nothing changed, in a flow and in one made in memory from
;; the roles; and the move made, one guarded bd command run as who reports
;; it, tried again when the issue changed at the same step, left alone when
;; someone else moved it; an issue given back, a renamed agent's, a merged
;; branch's.  Issues on the stand-in bd.  And which ready issue goes to which
;; free agent, with why for each that goes to none: no bd, no agent started.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defvar agent-workspace-test-coordinator--minute 0 "The minutes past 9:00 of the last bd command run.")

(defun agent-workspace-test-coordinator--bd (actor &rest args)
  "Bd run with ARGS as ACTOR, a minute after the one before."
  (let ((process-environment
         (append (list (concat "BEADS_ACTOR=" actor)
                       (format-time-string "STAND_IN_BD_NOW=%FT%TZ"
                                           (+ (float-time (date-to-time "2026-12-24T09:00:00Z"))
                                              (* 60 (cl-incf agent-workspace-test-coordinator--minute)))
                                           t))
                 process-environment)))
    (apply #'agent-workspace-test--call "bd" args)))

(defun agent-workspace-test-coordinator--json (&rest args)
  "Bd's JSON for ARGS, alists."
  (json-parse-string (with-output-to-string
                       (with-current-buffer standard-output
                         (apply #'call-process "bd" nil t nil (append args '("--json")))))
                     :object-type 'alist :array-type 'list))

(defun agent-workspace-test-coordinator--shown ()
  "Issue demo-1 now, bd's alist."
  (car (agent-workspace-test-coordinator--json "show" "demo-1")))

(defun agent-workspace-test-coordinator--now ()
  "Issue demo-1 now: its status, its assignee, its labels sorted, its notes."
  (let ((issue (agent-workspace-test-coordinator--shown)))
    (list (alist-get 'status issue) (alist-get 'assignee issue)
          (sort (copy-sequence (alist-get 'labels issue)) #'string<) (alist-get 'notes issue))))

(defun agent-workspace-test-coordinator--out (project outcome &rest more)
  "The move of demo-1 in PROJECT by OUTCOME, as it's now, with MORE."
  (apply #'agent-workspace-coordinator-work-out project
         (agent-workspace--issue (agent-workspace-test-coordinator--shown)) outcome
         :events (agent-workspace-test-coordinator--json "history" "demo-1" "--events") more))

(defun agent-workspace-test-coordinator--of (move &rest keys)
  "What MOVE has at KEYS, a list."
  (mapcar (lambda (key) (plist-get move key)) keys))

(defun agent-workspace-test-coordinator--made (move &optional meanwhile)
  "What came of MOVE, made in the background, and the bd commands it ran.
\(RESULT . ((ACTOR COMMAND)...)).  MEANWHILE: called before each update or
close, with how many came before it."
  (let ((result nil) (asked nil) (writes 0))
    (agent-workspace-coordinator-make
     move (lambda (got) (setq result got))
     (lambda (project actor args callback)
       (push (list actor (car args)) asked)
       (when (and meanwhile (member (car args) '("update" "close")))
         (funcall meanwhile writes)
         (cl-incf writes))
       (agent-workspace--bd-ask project actor args callback)))
    ;; Emacs isn't held: nothing came yet.
    (should-not result)
    (should (agent-workspace-test-wait-for (lambda () result)))
    (cons result (nreverse asked))))

(defun agent-workspace-test-coordinator--error (&rest args)
  "The user error `agent-workspace-test-coordinator--out' gives for ARGS.
Its quotes straight, whatever the terminal."
  (let ((text-quoting-style 'grave))
    (cadr (should-error (apply #'agent-workspace-test-coordinator--out args) :type 'user-error))))

(defmacro agent-workspace-test-coordinator (flows roles crew &rest body)
  "BODY in a project, `project', with FLOWS and ROLES (nil: the tests' own).
CREW: its agents, (NAME ROLE) each.  Its issues are on the stand-in bd."
  (declare (indent 3))
  `(agent-workspace-test-with-stand-in-bd
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "coordinator-") t))))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (roles (or ,roles agent-workspace-test-flows--roles)))
       (puthash project (mapcar (pcase-lambda (`(,name ,role))
                                  (agent-workspace--make-agent :name name :role role :project project :state 'desk))
                                ,crew)
                agent-workspace--crews)
       (agent-workspace-test--call "git" "init" "-q")
       (agent-workspace-test-git-user)
       (agent-workspace-test-stand-in-bd-init)
       (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) ,flows))
                 ((symbol-function 'agent-workspace-roles) (lambda (&optional _) roles)))
         ,@body))))

(defconst agent-workspace-test-coordinator--crew '(("ken" "builder") ("bob" "builder") ("ada" "reviewer"))
  "Two builders and a reviewer.")

(defconst agent-workspace-test-coordinator--chain
  '(("builder" :labels ("build") :hands-to ("tester" "reviewer"))
    ("tester" :labels ("test") :hands-to ("reviewer") :returns-to ("builder"))
    ("reviewer" :labels ("review") :returns-to ("builder"))
    ("router" :labels ("triage") :hands-to ("any"))
    ("scribe" :labels ("words"))
    ("lead"))
  "Roles that hand on in each way, one that hands nothing on, one without labels.")

(defun agent-workspace-test-coordinator--file (labels &optional holder)
  "Issue demo-1 filed with LABELS, HOLDER's in progress."
  (agent-workspace-test-coordinator--bd "sam" "create" "--title" "Lexer" "--labels" labels)
  (when holder
    (agent-workspace-test-coordinator--bd holder "update" "demo-1" "--claim")))

(defun agent-workspace-test-coordinator--reviewed ()
  "Issue demo-1, built by ken in the flow ticket, ada's at review."
  (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
  (agent-workspace-test-coordinator--bd "ken" "update" "demo-1" "--remove-label" "build" "--add-label"
                                        "review,step:review" "--status" "open" "--assignee" "")
  (agent-workspace-test-coordinator--bd "ada" "update" "demo-1" "--claim"))

;; ====== WORKED OUT, IN A FLOW ======

(ert-deftest agent-workspace-coordinator/on ()
  "On to the next step: its labels, open, nobody's, the note, and why;
nothing changed by working it out."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:ticket,build,docs" "ken")
    (let* ((before (list (agent-workspace-test-coordinator--shown)
                         (agent-workspace-test-coordinator--json "history" "demo-1" "--events")))
           (move (agent-workspace-test-coordinator--out project "done" :by "ken" :notes " Built. ")))
      (should (equal (agent-workspace-test-coordinator--of move :does :flow :from :to :role :add :remove :status :assignee :note :reason)
                     '(on "ticket" "build" "review" "reviewer" ("review" "step:review") ("build") "open" "" "Built." nil)))
      (should (equal (plist-get move :why)
                     "done at build, of the flow ticket, leads on to review, for the reviewers"))
      (should (equal before (list (agent-workspace-test-coordinator--shown)
                                  (agent-workspace-test-coordinator--json "history" "demo-1" "--events")))))))

(ert-deftest agent-workspace-coordinator/back ()
  "Sent back: nobody's, for any agent of the step's role, the one who did it
in the crew or not."
  (dolist (crew '((("ken" "builder") ("bob" "builder") ("ada" "reviewer"))
                  (("bob" "builder") ("ada" "reviewer"))))
    (agent-workspace-test-coordinator agent-workspace-test-flows--data nil crew
      (agent-workspace-test-coordinator--reviewed)
      (agent-workspace-test-coordinator--bd "ada" "update" "demo-1" "--add-label" "step:publish"
                                            "--remove-label" "step:review")
      (let ((move (agent-workspace-test-coordinator--out project "red" :by "ada" :notes "A test fails.")))
        (should (equal (agent-workspace-test-coordinator--of move :does :to :add :remove :status :assignee :note)
                       '(back "build" ("build") ("review" "step:publish") "open" "" "A test fails.")))
        (should (string-suffix-p "leads back to build, for the builders" (plist-get move :why)))
        (should (equal (agent-workspace--coordinator-said move) "sent demo-1 back to the builders"))))))

(ert-deftest agent-workspace-coordinator/a-step-of-yours ()
  "On to a step of the user's: blocked, nobody's, its role's label kept."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--reviewed)
    (let ((move (agent-workspace-test-coordinator--out project "done" :by "ada")))
      (should (equal (agent-workspace-test-coordinator--of move :does :to :role :add :remove :status :assignee :note)
                     '(on "approve" "user" ("step:approve") ("step:review") "blocked" "" nil)))
      (should (string-suffix-p "on to approve, a step of yours" (plist-get move :why))))))

(ert-deftest agent-workspace-coordinator/a-step-that-code-does ()
  "On to a command or to a merge: open, nobody's, at its step: label, and why
names it; a workflow's step is still named as one."
  (pcase-dolist (`(,labels ,outcome ,to ,add ,remove ,whose)
                 '(("flow:shipped,review" "approved" "publish" ("step:publish") ("review")
                    "the command scripts/publish.sh, which the coordinator runs")
                   ("flow:shipped,step:publish" "done" "merge" ("step:merge") ("step:publish")
                    "the merge, which the coordinator does")
                   ("flow:scanned,build" "done" "scan" ("step:scan") ("build")
                    "the workflow scan, which no agent takes")))
    (agent-workspace-test-coordinator
        (list agent-workspace-test-flows--shipped
              '("scanned" :name "scanned"
                :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                       ("scan" :name "scan" :needs ("build") :workflow "scan" :outcomes (("done" . continue))))))
        nil agent-workspace-test-coordinator--crew
      (agent-workspace-test-coordinator--file labels "ada")
      (let ((move (agent-workspace-test-coordinator--out project outcome :by "ada" :notes "Fine.")))
        (should (equal (agent-workspace-test-coordinator--of move :does :to :role :add :remove :pick :status :assignee :note)
                       (list 'on to nil add remove nil "open" "" "Fine.")))
        (should (string-suffix-p (format " leads on to %s, %s" to whose) (plist-get move :why)))
        ;; And made.
        (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved))
        (should (equal (agent-workspace-test-coordinator--now)
                       (list "open" nil (cons (car (split-string labels ",")) add) "Fine.")))))))

(ert-deftest agent-workspace-coordinator/kept ()
  "The next step is of the role that has it, or the same again: the agent
that reports it keeps the issue; another who reports it doesn't."
  (agent-workspace-test-coordinator
      '(("two" :name "two"
         :jobs (("look" :name "look" :role "reviewer" :outcomes (("ok" . continue) ("more" rerun "look")))
                ("merge" :name "merge" :needs ("look") :role "reviewer" :outcomes (("done" . end))))))
      nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:two,review,step:look" "ada")
    (should (equal (agent-workspace-test-coordinator--of (agent-workspace-test-coordinator--out project "ok" :by "ada")
                                                         :to :add :remove :status :assignee)
                   '("merge" ("step:merge") ("step:look") "in_progress" "ada")))
    (should (equal (agent-workspace-test-coordinator--of (agent-workspace-test-coordinator--out project "ok")
                                                         :to :status :assignee)
                   '("merge" "open" "")))
    (should (equal (agent-workspace-test-coordinator--of
                    (agent-workspace-test-coordinator--out project "more" :by "ada" :notes "Slow.")
                    :to :add :remove :status :assignee :note)
                   '("look" nil nil "in_progress" "ada" "Again at look: Slow.")))))

(ert-deftest agent-workspace-coordinator/the-end ()
  "The end: closed, with the notes as the reason, else the outcome."
  (agent-workspace-test-coordinator '(("alone" :name "alone" :jobs (("build" :name "build" :role "builder" :outcomes (("done" . end))))))
      nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:alone,build" "ken")
    (should (equal (agent-workspace-test-coordinator--of (agent-workspace-test-coordinator--out project "done" :notes "Merged.")
                                                         :does :to :add :remove :status :reason :note :why)
                   '(end nil nil nil "closed" "Merged." nil "done at build ends the flow alone")))
    (should (equal (plist-get (agent-workspace-test-coordinator--out project "done") :reason) "done"))))

(ert-deftest agent-workspace-coordinator/another-flow ()
  "On to other flows: the labels, the status and the link of each issue
filed, this one closed; worked out only: making it is refused."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:alert,investigation")
    (let ((move (agent-workspace-test-coordinator--out project "both")))
      (should (equal (agent-workspace-test-coordinator--of move :does :to :status) '(flow nil "closed")))
      (should (equal (plist-get move :others)
                     '((:flow "ticket" :job "open" :role "user" :labels ("flow:ticket" "step:open") :status "blocked"
                              :link "related")
                       (:flow "verify" :job "reproduce" :role "tester" :labels ("flow:verify" "test") :status "open"
                              :link "related"))))
      (should-error (agent-workspace-coordinator-make move #'ignore (lambda (&rest _) (ert-fail "bd asked")))
                    :type 'user-error))))

(defun agent-workspace-test-coordinator--filed (&rest labels)
  "The issues filed for demo-1's outcome, one for each of LABELS: demo-2 on.
Then demo-1's own history has it at investigate, ivy's."
  (agent-workspace-test-coordinator--file "flow:alert,investigation" "ivy")
  (dolist (its labels)
    (agent-workspace-test-coordinator--bd "ivy" "create" "--title" "Fix" "--labels" its)))

(defun agent-workspace-test-coordinator--states (&rest ids)
  "Issues IDS now: each its status, its labels sorted, whom it's linked to."
  (mapcar (lambda (id)
            (let ((issue (car (agent-workspace-test-coordinator--json "show" id))))
              (list (alist-get 'status issue) (sort (copy-sequence (alist-get 'labels issue)) #'string<)
                    (mapcar (lambda (dep) (cons (alist-get 'id dep) (alist-get 'dependency_type dep)))
                            (alist-get 'dependencies issue)))))
          ids))

(defconst agent-workspace-test-coordinator--both
  '(("blocked" ("flow:ticket" "step:open") (("demo-1" . "related")))
    ("open" ("area" "flow:verify" "test") (("demo-1" . "related")))
    ("closed" ("flow:alert" "investigation") nil))
  "demo-2, demo-3 and demo-1, gone on as both of its outcome's issues.")

(ert-deftest agent-workspace-coordinator/another-flow-filed ()
  "The issues filed: each linked, with its flow's labels and its status,
those of the project's own kept; then this one closed, with why."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil '(("ivy" "investigator") ("ken" "builder"))
    (agent-workspace-test-coordinator--filed "" "area")
    (let ((move (agent-workspace-test-coordinator--out project "both" :by "ivy" :filed '("demo-2" "demo-3") :notes "Copied twice")))
      (should (equal (plist-get move :why) "both at investigate, of the flow alert, goes on as demo-2, at open of the \
flow ticket, and demo-3, at reproduce of the flow verify"))
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved)))
    (should (equal (agent-workspace-test-coordinator--states "demo-2" "demo-3" "demo-1") agent-workspace-test-coordinator--both))
    (should (equal (alist-get 'close_reason (agent-workspace-test-coordinator--shown)) "Copied twice"))))

(ert-deftest agent-workspace-coordinator/another-flow-stopped-halfway ()
  "bd failing after any one of its commands: said, this one still open; the
same move made again goes on from there, to the same end, and an issue
already in its flow isn't touched."
  (dotimes (stop 5)
    (agent-workspace-test-coordinator agent-workspace-test-flows--data nil '(("ivy" "investigator") ("ken" "builder"))
      (agent-workspace-test-coordinator--filed "" "area")
      (cl-flet ((out () (agent-workspace-test-coordinator--out project "both" :by "ivy" :filed '("demo-2" "demo-3"))))
        (let ((writes 0) (result nil))
          (agent-workspace-coordinator-make
           (out) (lambda (got) (setq result got))
           (lambda (project actor args callback)
             (if (and (member (car args) '("dep" "update" "close")) (= (cl-incf writes) (1+ stop)))
                 (funcall callback '(1 . "Error: the disk is full"))
               (agent-workspace--bd-ask project actor args callback))))
          (should (agent-workspace-test-wait-for (lambda () result)))
          (should (eq (plist-get result :state) (if (= stop 0) 'failed 'halfway)))
          (should (string-search "the disk is full" (plist-get result :why)))
          (should (equal (car (agent-workspace-test-coordinator--now)) "in_progress")))
        ;; Taken by a builder meanwhile, the first one: left as it is.
        (when (= stop 4)
          (agent-workspace-test-coordinator--bd "sam" "update" "demo-3" "--status" "in_progress" "--assignee" "tom"))
        (should (eq (plist-get (car (agent-workspace-test-coordinator--made (out))) :state) 'moved))
        (should (equal (agent-workspace-test-coordinator--states "demo-2" "demo-3" "demo-1")
                       (if (< stop 4) agent-workspace-test-coordinator--both
                         (cl-destructuring-bind (one two three) agent-workspace-test-coordinator--both
                           (list one (cons "in_progress" (cdr two)) three)))))))))

(ert-deftest agent-workspace-coordinator/another-flow-refused ()
  "Issues that don't fit: too few, itself, one not there, another's, one in
another flow, one filed for an outcome that leads to none: nothing changes."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil '(("ivy" "investigator") ("ken" "builder"))
    (agent-workspace-test-coordinator--filed "" "" "flow:verify,test")
    (agent-workspace-test-coordinator--bd "ken" "update" "demo-3" "--claim")
    (cl-flet ((all () (agent-workspace-test-coordinator--states "demo-1" "demo-2" "demo-3" "demo-4"))
              (error-of (outcome &rest filed) (agent-workspace-test-coordinator--error project outcome :by "ivy" :filed filed)))
      (let ((before (all)))
        (should (string-prefix-p "both goes on as 2 issues, not 1: name them in this order, one at open of the flow ticket"
                                 (error-of "both" "demo-2")))
        (should (string-prefix-p "demo-1 can't go on as itself" (error-of "fix" "demo-1")))
        (should (string-search "leads to no other flow" (error-of "nothing" "demo-2")))
        (pcase-dolist (`(,id ,why) '(("demo-9" "demo-9: ") ("demo-3" "demo-3 is ken's")
                                     ("demo-4" "demo-4 is in the flow verify already")))
          (let ((made (car (agent-workspace-test-coordinator--made
                            (agent-workspace-test-coordinator--out project "fix" :by "ivy" :filed (list "demo-2" id))))))
            (should (eq (plist-get made :state) 'failed))
            (should (string-prefix-p why (plist-get made :why)))))
        (should (equal (all) before))))))

(ert-deftest agent-workspace-coordinator/another-flow-needed-first ()
  "Of several filed, one that needs another comes after it."
  (should (equal (mapcar (lambda (issue) (alist-get 'id issue))
                         (agent-workspace--coordinator-in-order
                          '(((id . "a") (dependencies ((id . "b") (dependency_type . "blocks"))))
                            ((id . "b") (dependencies ((id . "c") (dependency_type . "blocks"))
                                                      ((id . "z") (dependency_type . "blocks"))))
                            ((id . "c") (dependencies ((id . "a") (dependency_type . "related")))))))
                 '("c" "b" "a"))))

(ert-deftest agent-workspace-coordinator/handed-back ()
  "hand-back, in a flow and in none, at any step: in its queue again, open
and nobody's, its labels as they were, with the notes."
  (dolist (labels '("flow:ticket,build" "build" "docs"))
    (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
      (agent-workspace-test-coordinator--file labels "ken")
      (let ((move (agent-workspace-test-coordinator--out project "hand-back" :by "ken" :notes "No database here")))
        (should (eq (plist-get move :does) 'hand-back))
        (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved)))
      (should (equal (agent-workspace-test-coordinator--now)
                     (list "open" nil (sort (split-string labels ",") #'string<) "No database here"))))))

(ert-deftest agent-workspace-coordinator/in-no-flow-by-its-holder-s-role ()
  "In no flow, given to an agent of another role than its label's: at that
agent's step, and neither role's label stays."
  (agent-workspace-test-coordinator nil agent-workspace-test-coordinator--chain
      '(("tom" "tester") ("ken" "builder") ("ada" "reviewer"))
    (agent-workspace-test-coordinator--file "build" "tom")
    (let ((move (agent-workspace-test-coordinator--out project "done" :by "tom")))
      (should (equal (agent-workspace-test-coordinator--of move :from :to :add :remove)
                     '("tester" "reviewer" ("review") ("build")))))
    ;; Moved by you, it's at its holder's step all the same.
    (agent-workspace-test-coordinator--bd "tom" "update" "demo-1" "--claim")
    (let ((move (agent-workspace-test-coordinator--out project "done")))
      (should (equal (agent-workspace-test-coordinator--of move :from :to) '("tester" "reviewer"))))))

(ert-deftest agent-workspace-coordinator/refused ()
  "No such outcome: those it has named; a flow that can't be followed, one
closed, none of its labels a role's: why."
  (pcase-dolist (`(,labels ,status ,why)
                 '(("flow:ticket,review,step:approve" "open" "demo-1 has no outcome nope at approve: it has approved, changes")
                   ("flow:ticket,step:paint" "open" "demo-1's flow can't be followed: step:paint")
                   ("flow:ticket,docs" "open" "demo-1 is at none of its flow's steps")
                   ("flow:ticket,build" "closed" "demo-1 is closed")
                   ("docs" "open" "demo-1 is in no flow, and none of its labels is a role's")))
    (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
      (agent-workspace-test-coordinator--file labels)
      (agent-workspace-test-coordinator--bd "sam" "update" "demo-1" "--status" status)
      (should (string-prefix-p why (agent-workspace-test-coordinator--error project "nope"))))))

(ert-deftest agent-workspace-coordinator/several-steps ()
  "An outcome that leads to several steps: which must be said."
  (agent-workspace-test-coordinator
      '(("fan" :name "fan"
         :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                ("review" :name "review" :needs ("build") :role "reviewer" :outcomes (("ok" . end)))
                ("test" :name "test" :needs ("build") :role "tester" :outcomes (("ok" . end))))))
      nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:fan,build")
    (should (equal (agent-workspace-test-coordinator--error project "done")
                   "done at build of demo-1 leads to review, test: say which"))
    (should (string-suffix-p "not to nope" (agent-workspace-test-coordinator--error project "done" :to "nope")))
    (should (equal (plist-get (agent-workspace-test-coordinator--out project "done" :to "test") :add) '("test")))))

(ert-deftest agent-workspace-coordinator/a-label-to-pick ()
  "The next role has several labels: the first, those to pick from said; the
one given; the issue's own, with nothing to pick."
  (dolist (case '(("flow:ticket,step:open" nil ("build") ("build" "app"))
                  ("flow:ticket,step:open" "app" ("app") ("build" "app"))
                  ("flow:ticket,step:open,app" nil nil nil)))
    (agent-workspace-test-coordinator agent-workspace-test-flows--data '(("builder" :labels ("build" "app")))
        agent-workspace-test-coordinator--crew
      (agent-workspace-test-coordinator--file (car case))
      (should (equal (agent-workspace-test-coordinator--of
                      (agent-workspace-test-coordinator--out project "done" :label (nth 1 case)) :add :pick)
                     (nthcdr 2 case)))
      (should (string-search "nope is no label of the builders"
                             (agent-workspace-test-coordinator--error project "done" :label "nope"))))))

;; ====== THE FLOW IN MEMORY ======

(defmacro agent-workspace-test-coordinator-in-memory (crew &rest body)
  "BODY in a project without flow files, of the chain's roles and CREW.
Agent workflow isn't there, and no file is written there but bd's."
  (declare (indent 1))
  `(agent-workspace-test-coordinator nil agent-workspace-test-coordinator--chain ,crew
     (cl-letf (((symbol-function 'agent-workspace--flows-reader-p) (lambda () (ert-fail "Agent workflow asked for"))))
       ,@body
       (should (equal (directory-files project nil directory-files-no-dot-files-regexp) '(".beads" ".git"))))))

(ert-deftest agent-workspace-coordinator/in-memory-done ()
  "Done: to the first role of its hands-to the crew has, as it is then."
  (pcase-dolist (`(,crew ,to ,label) '(((("ken" "builder") ("ada" "reviewer")) "reviewer" "review")
                                       ((("ken" "builder") ("ada" "reviewer") ("tim" "tester")) "tester" "test")))
    (agent-workspace-test-coordinator-in-memory crew
      (agent-workspace-test-coordinator--file "build,docs" "ken")
      (let ((move (agent-workspace-test-coordinator--out project "done" :by "ken" :notes "Built.")))
        (should (equal (agent-workspace-test-coordinator--of move :does :flow :from :to :add :remove :status :assignee :note)
                       `(on nil "builder" ,to (,label) ("build") "open" "" "Built.")))
        (should (equal (plist-get move :why)
                       (format "done at builder leads on to %s, for the %ss (the hands-to of the role builder)" to to)))))))

(ert-deftest agent-workspace-coordinator/in-memory-the-end ()
  "A role with no hands-to: done closes the issue."
  (dolist (labels '("review" "words"))
    (agent-workspace-test-coordinator-in-memory '(("ada" "reviewer"))
      (agent-workspace-test-coordinator--file labels)
      (should (equal (agent-workspace-test-coordinator--of (agent-workspace-test-coordinator--out project "done")
                                                           :does :to :status)
                     '(end nil "closed"))))))

(ert-deftest agent-workspace-coordinator/in-memory-changes ()
  "Changes: only a role with a returns-to has it; to any
of that role, not to the one who made it."
  (agent-workspace-test-coordinator-in-memory agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "build" "bob")
    (should (equal (agent-workspace-test-coordinator--error project "changes")
                   "demo-1 has no outcome changes at builder: it has done"))
    (agent-workspace-test-coordinator--bd "bob" "update" "demo-1" "--remove-label" "build" "--add-label" "review"
                                          "--status" "open" "--assignee" "")
    (agent-workspace-test-coordinator--bd "ada" "update" "demo-1" "--claim")
    (let ((move (agent-workspace-test-coordinator--out project "changes" :by "ada" :notes "Slow.")))
      (should (equal (agent-workspace-test-coordinator--of move :does :to :add :remove :status :assignee :note)
                     '(back "builder" ("build") ("review") "open" "" "Slow.")))
      ;; And made.
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved))
      (should (equal (agent-workspace-test-coordinator--now) '("open" nil ("build") "Slow."))))))

(ert-deftest agent-workspace-coordinator/in-memory-any ()
  "Hands-to any: an outcome for each other role with labels, by its name."
  (agent-workspace-test-coordinator-in-memory agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "triage")
    (let ((names (agent-workspace-test-coordinator--error project "done")))
      (should (equal (sort (split-string (string-remove-prefix "demo-1 has no outcome done at router: it has " names) ", ")
                           #'string<)
                     '("builder" "duplicate" "reviewer" "scribe" "tester"))))
    (should (equal (agent-workspace-test-coordinator--of (agent-workspace-test-coordinator--out project "builder")
                                                         :does :to :add :remove)
                   '(on "builder" ("build") ("triage"))))
    ;; One the crew hasn't.
    (should (equal (agent-workspace-test-coordinator--error project "tester")
                   "demo-1 stays with the routers: tester leads to a role the crew has no agent of (tester)"))))

(defconst agent-workspace-test-coordinator--router '(("rio" "router") ("ken" "builder"))
  "A crew that routes issues, and has no reviewer.")

(ert-deftest agent-workspace-coordinator/into-a-flow ()
  "Hands-to any, in a project with flows: an outcome for each step an issue
may start at, none for another.  Its labels are that step's, every other
role's and step's off, its own beside them; open and nobody's, blocked at a
step of the user's; its role in the crew or not."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data agent-workspace-test-coordinator--chain
      agent-workspace-test-coordinator--router
    (agent-workspace-test-coordinator--file "triage,words,area" "rio")
    (let ((names (agent-workspace-test-coordinator--error project "done")))
      (dolist (name '("ticket/open" "ticket/build" "verify/reproduce" "audit/scan" "builder"))
        (should (string-match-p (format "[ ,]%s\\(?:,\\|\\'\\)" name) names)))
      (should-not (string-search "ticket/review" names)))
    (let ((move (agent-workspace-test-coordinator--out project "ticket/open" :by "rio")))
      (should (equal (agent-workspace-test-coordinator--of move :does :flow :from :to :role :status :assignee)
                     '(into "ticket" "router" "open" "user" "blocked" ""))))
    (let ((move (agent-workspace-test-coordinator--out project "verify/reproduce" :by "rio")))
      (should (equal (agent-workspace-test-coordinator--of move :role :add) '("tester" ("flow:verify" "test")))))
    (let* ((move (agent-workspace-test-coordinator--out project "ticket/build" :by "rio" :notes "Clear."))
           (made (agent-workspace-test-coordinator--made move)))
      (should (equal (plist-get move :why)
                     "ticket/build at router puts it in the flow ticket, at build, for the builders"))
      (should (eq (plist-get (car made) :state) 'moved))
      ;; One command.
      (should (equal (seq-filter (lambda (asked) (equal (cadr asked) "update")) (cdr made)) '(("rio" "update"))))
      (should (equal (agent-workspace-test-coordinator--now) '("open" nil ("area" "build" "flow:ticket") "Clear."))))
    ;; In its flow, that says where it goes.
    (should (string-search "has no outcome ticket/build at build"
                           (agent-workspace-test-coordinator--error project "ticket/build")))))

(ert-deftest agent-workspace-coordinator/into-a-flow-at-its-own-step ()
  "Put at a step of the router's own role, even one named as its role: its
labels changed, and it keeps the issue, in progress."
  (agent-workspace-test-coordinator
      '(("sort" :name "sort" :jobs (("router" :name "router" :role "router" :outcomes (("done" . continue))))))
      agent-workspace-test-coordinator--chain agent-workspace-test-coordinator--router
    (agent-workspace-test-coordinator--file "triage" "rio")
    (let ((move (agent-workspace-test-coordinator--out project "sort/router" :by "rio")))
      (should (string-suffix-p "; rio keeps it" (plist-get move :why)))
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved)))
    (should (equal (agent-workspace-test-coordinator--now) '("in_progress" "rio" ("flow:sort" "triage") nil)))))

(ert-deftest agent-workspace-coordinator/a-duplicate ()
  "Closed, linked to the one that stays open, which nothing else changes;
that one not named, named with another, itself, closed: refused, nothing
changed.  No other role has the outcome."
  (agent-workspace-test-coordinator nil agent-workspace-test-coordinator--chain agent-workspace-test-coordinator--router
    (agent-workspace-test-coordinator--file "triage" "rio")
    (dolist (title '("The lexer" "Old"))
      (agent-workspace-test-coordinator--bd "sam" "create" "--title" title "--labels" "build"))
    (agent-workspace-test-coordinator--bd "sam" "close" "demo-3")
    (dolist (filed '(nil ("demo-2" "demo-3") ("demo-1")))
      (should (string-prefix-p "demo-1 is a duplicate of which other issue?"
                               (agent-workspace-test-coordinator--error project "duplicate" :filed filed))))
    (let ((result (car (agent-workspace-test-coordinator--made
                        (agent-workspace-test-coordinator--out project "duplicate" :by "rio" :filed '("demo-3"))))))
      (should (equal (agent-workspace-test-coordinator--of result :state :why)
                     '(failed "demo-3 is closed: name the one that stays open"))))
    (should (equal (car (agent-workspace-test-coordinator--now)) "in_progress"))
    (let ((move (agent-workspace-test-coordinator--out project "duplicate" :by "rio" :notes "Same crash." :filed '("demo-2"))))
      (should (equal (agent-workspace-test-coordinator--of move :does :to :status :of) '(duplicate nil "closed" "demo-2")))
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved)))
    (let ((issue (agent-workspace-test-coordinator--shown)))
      (should (equal (list (alist-get 'status issue) (alist-get 'close_reason issue))
                     '("closed" "Duplicate of demo-2: Same crash.")))
      (should (equal (mapcar (lambda (dep) (list (alist-get 'id dep) (alist-get 'dependency_type dep)))
                             (alist-get 'dependencies issue))
                     '(("demo-2" "duplicates")))))
    (let ((other (car (agent-workspace-test-coordinator--json "show" "demo-2"))))
      (should (equal (list (alist-get 'status other) (alist-get 'labels other)) '("open" ("build"))))))
  (agent-workspace-test-coordinator-in-memory agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "build")
    (should (string-search "has no outcome duplicate" (agent-workspace-test-coordinator--error project "duplicate")))))

(ert-deftest agent-workspace-coordinator/a-duplicate-stopped-halfway ()
  "Linked, not closed: halfway; the same again closes it, linked once."
  (agent-workspace-test-coordinator nil agent-workspace-test-coordinator--chain agent-workspace-test-coordinator--router
    (agent-workspace-test-coordinator--file "triage" "rio")
    (agent-workspace-test-coordinator--bd "sam" "create" "--title" "The lexer" "--labels" "build")
    (let ((result nil)
          (move (agent-workspace-test-coordinator--out project "duplicate" :by "rio" :filed '("demo-2"))))
      (agent-workspace-coordinator-make
       move (lambda (got) (setq result got))
       (lambda (project actor args callback)
         (if (equal (car args) "close") (funcall callback '(1 . "Error: disk full"))
           (agent-workspace--bd-ask project actor args callback))))
      (should (agent-workspace-test-wait-for (lambda () result)))
      (should (eq (plist-get result :state) 'halfway))
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'moved))
      (let ((issue (agent-workspace-test-coordinator--shown)))
        (should (equal (alist-get 'status issue) "closed"))
        (should (= (length (alist-get 'dependencies issue)) 1))))))

(ert-deftest agent-workspace-coordinator/in-memory-none-in-the-crew ()
  "None of the roles it names in the crew: said, the issue not closed."
  (agent-workspace-test-coordinator-in-memory '(("ken" "builder"))
    (agent-workspace-test-coordinator--file "build")
    (should (equal (agent-workspace-test-coordinator--error project "done")
                   "demo-1 stays with the builders: done leads to a role the crew has no agent of (tester, reviewer)")))
  (agent-workspace-test-coordinator-in-memory '(("ada" "reviewer"))
    (agent-workspace-test-coordinator--file "review")
    (should (string-suffix-p "(builder)" (agent-workspace-test-coordinator--error project "changes")))))

(ert-deftest agent-workspace-coordinator/in-no-flow-beside-flows ()
  "In no flow in a project with flows: its role's keys, and with none, no
outcome; its flow files there and Agent workflow not: the same."
  (dolist (flows (list agent-workspace-test-flows--data nil))
    (agent-workspace-test-coordinator flows agent-workspace-test-coordinator--chain agent-workspace-test-coordinator--crew
      (unless flows
        (make-directory ".agent-workspace/flows/" t)
        (write-region "" nil ".agent-workspace/flows/ticket.yml" nil 'silent))
      (agent-workspace-test-coordinator--file "words")
      (should (equal (agent-workspace-test-coordinator--error project "done")
                     "demo-1 has no outcome at scribe: it stays there, in no flow, and its role hands nothing on"))
      (agent-workspace-test-coordinator--bd "sam" "update" "demo-1" "--add-label" "build" "--remove-label" "words")
      (should (equal (plist-get (agent-workspace-test-coordinator--out project "done") :to) "reviewer")))))

;; ====== MADE ======

(ert-deftest agent-workspace-coordinator/made ()
  "One bd command, as the one who reports it, after a look; Emacs not held."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
    (let* ((made (agent-workspace-test-coordinator--made
                  (agent-workspace-test-coordinator--out project "done" :by "ken" :notes "Built."))))
      (should (equal (cdr made) '(("ken" "show") ("ken" "update"))))
      (should (equal (agent-workspace-test-coordinator--of (car made) :state :why) '(moved nil)))
      (should (equal (plist-get (plist-get (car made) :move) :to) "review"))
      (should (equal (agent-workspace-test-coordinator--now)
                     '("open" nil ("flow:ticket" "review" "step:review") "Built.")))
      ;; Its history says who.
      (should (equal (alist-get 'actor (car (agent-workspace-test-coordinator--json "history" "demo-1" "--events")))
                     "ken")))))

(ert-deftest agent-workspace-coordinator/closed ()
  "An end: one bd close, guarded by the revision."
  (agent-workspace-test-coordinator-in-memory agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "review" "ada")
    (let ((move (agent-workspace-test-coordinator--out project "done" :by "ada" :notes "Merged.")))
      (should (equal (agent-workspace--coordinator-args move)
                     (list "close" "demo-1" (concat "--if-revision=" (alist-get 'revision (agent-workspace-test-coordinator--shown)))
                           "--reason=Merged.")))
      (should (equal (cdr (agent-workspace-test-coordinator--made move)) '(("ada" "show") ("ada" "close"))))
      (should (equal (alist-get 'close_reason (agent-workspace-test-coordinator--shown)) "Merged.")))))

(ert-deftest agent-workspace-coordinator/changed-at-the-same-step ()
  "A note added as it's moved: read again and tried once more; changing
again: left alone."
  (dolist (times '(1 2))
    (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
      (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
      (let ((made (agent-workspace-test-coordinator--made
                   (agent-workspace-test-coordinator--out project "done" :by "ken" :notes "Built.")
                   (lambda (n)
                     (when (< n times)
                       (agent-workspace-test-coordinator--bd "sam" "update" "demo-1" "--append-notes" "Look."))))))
        (should (= (seq-count (lambda (asked) (equal (cadr asked) "update")) (cdr made)) 2))
        (if (= times 1)
            (progn
              (should (eq (plist-get (car made) :state) 'moved))
              (should (equal (agent-workspace-test-coordinator--now)
                             '("open" nil ("flow:ticket" "review" "step:review") "Look.\nBuilt."))))
          (should (equal (agent-workspace-test-coordinator--of (car made) :state :why)
                         '(changed "demo-1 changed again as it was moved")))
          (should (equal (agent-workspace-test-coordinator--now)
                         '("in_progress" "ken" ("build" "flow:ticket") "Look.\nLook."))))))))

(ert-deftest agent-workspace-coordinator/moved-by-someone-else ()
  "Another's, moved or closed by then, or as it's moved: left alone, and
said; its labels alone changed before it's looked at, too."
  (pcase-dolist (`(,why . ,args) '(("demo-1 is bob's now" "update" "demo-1" "--assignee" "bob")
                                   ("demo-1 is at check now" "update" "demo-1" "--add-label" "step:check" "--status" "blocked")
                                   ("demo-1 is closed" "close" "demo-1" "--force")))
    (dolist (as-moved '(nil t))
      (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
        (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
        (let* ((move (agent-workspace-test-coordinator--out project "done" :by "ken" :notes "Built."))
               (theirs nil)
               (change (lambda (&rest _)
                         (apply #'agent-workspace-test-coordinator--bd "sam" args)
                         (setq theirs (agent-workspace-test-coordinator--now))))
               (made (progn (unless as-moved (funcall change))
                            (agent-workspace-test-coordinator--made move (and as-moved change)))))
          (should (equal (agent-workspace-test-coordinator--of (car made) :state :why) (list 'changed why)))
          (should (equal (agent-workspace-test-coordinator--now) theirs))))))
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
    (let ((move (agent-workspace-test-coordinator--out project "done" :by "ken")))
      (agent-workspace-test-coordinator--bd "sam" "update" "demo-1" "--add-label" "step:check")
      (should (eq (plist-get (car (agent-workspace-test-coordinator--made move)) :state) 'changed)))))

(ert-deftest agent-workspace-coordinator/bd-failing ()
  "bd refusing, not answering, or not there: said, by what's known of it."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
    (let* ((move (agent-workspace-test-coordinator--out project "done" :by "ken"))
           (before (agent-workspace-test-coordinator--now))
           (came (lambda (command answer)
                   (let (result)
                     (agent-workspace-coordinator-make
                      move (lambda (got) (setq result got))
                      (lambda (project actor args callback)
                        (funcall callback (if (equal (car args) command) answer
                                            (agent-workspace--bd-now project actor args)))))
                     (agent-workspace-test-coordinator--of result :state :why)))))
      (should (equal (funcall came "update" '(1 . "Error updating demo-1: disk I/O error")) '(failed "disk I/O error")))
      (should (equal (funcall came "update" '(timeout . "")) '(unknown "bd didn't answer in time")))
      (should (equal (funcall came "show" '(timeout . "")) '(failed "bd didn't answer in time")))
      (should (equal (funcall came "show" nil) '(failed "no bd, or no Beads in this project")))
      (should (equal (agent-workspace-test-coordinator--now) before)))))

;; ====== BY WHAT BECOMES OF ITS AGENT OR ITS BRANCH ======

(defmacro agent-workspace-test-coordinator--answering (answer &rest body)
  "BODY with bd's writes answered by ANSWER, a function of the arguments.
nil from it: by the stand-in bd.  `ran' has the commands run, the last first."
  (declare (indent 1))
  `(let ((bd-ask (symbol-function 'agent-workspace--bd-ask))
         (bd-now (symbol-function 'agent-workspace--bd-now))
         (ran nil))
     (cl-flet ((answer (args)
                 (push args ran)
                 (and (member (car args) '("update" "close")) (funcall ,answer args))))
       (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                  (lambda (project actor args callback)
                    (if-let* ((result (answer args)))
                        (progn (funcall callback result) #'ignore)
                      (funcall bd-ask project actor args callback))))
                 ((symbol-function 'agent-workspace--bd-now)
                  (lambda (project actor args) (or (answer args) (funcall bd-now project actor args)))))
         ,@body))))

(defun agent-workspace-test-coordinator--told (function &rest args)
  "What FUNCTION, called with ARGS and a callback, calls it with, a list."
  (let ((told nil))
    (apply function (append args (list (lambda (&rest got) (setq told got)))))
    (should (agent-workspace-test-wait-for (lambda () told)))
    told))

(ert-deftest agent-workspace-coordinator/given-back ()
  "An issue given back: open, nobody's, its labels as they were.  Not one
that's another's, or not in progress, by now; bd failing: its result."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (agent-workspace-test-coordinator--file "flow:ticket,build" "ken")
    (cl-flet ((back (name) (car (agent-workspace-test-coordinator--told
                                 #'agent-workspace-coordinator-give-back project name "demo-1")))
              (now () (seq-take (agent-workspace-test-coordinator--now) 3)))
      (agent-workspace-test-coordinator--answering (lambda (_) '(1 . "Error updating demo-1: disk I/O error"))
        (should (equal (back "ken") '(1 . "Error updating demo-1: disk I/O error"))))
      (should (equal (car (back "bob")) 13))
      (should (equal (now) '("in_progress" "ken" ("build" "flow:ticket"))))
      (should (equal (car (back "ken")) 0))
      (should (equal (now) '("open" nil ("build" "flow:ticket"))))
      ;; Assigned to him, not in progress: handed back to him since.
      (agent-workspace-test-coordinator--bd "ada" "update" "demo-1" "--assignee" "ken")
      (should (equal (car (back "ken")) 13))
      (should (equal (now) '("open" "ken" ("build" "flow:ticket")))))))

(ert-deftest agent-workspace-coordinator/renamed ()
  "ken's issues in progress are kim's.  Not one zoe took since they were
listed; one bd fails to change is said, the others still changed."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (dotimes (_ 4) (agent-workspace-test-coordinator--file "build"))
    (dolist (id '("demo-1" "demo-2" "demo-3"))
      (agent-workspace-test-coordinator--bd "ken" "update" id "--claim"))
    (agent-workspace-test-coordinator--bd "ada" "update" "demo-4" "--assignee" "ken")
    (let ((taken nil))
      (agent-workspace-test-coordinator--answering
          (lambda (args)
            (unless taken
              (setq taken t)
              (agent-workspace-test-coordinator--bd "zoe" "update" "demo-2" "--assignee" "zoe"))
            (when (equal (cadr args) "demo-3") '(1 . "disk I/O error")))
        (should (equal (agent-workspace-coordinator-rename project "ken" "kim") '(("demo-3" 1 . "disk I/O error"))))))
    (should (equal (mapcar (lambda (id)
                             (let ((issue (car (agent-workspace-test-coordinator--json "show" id))))
                               (list (alist-get 'status issue) (alist-get 'assignee issue))))
                           '("demo-1" "demo-2" "demo-3" "demo-4"))
                   '(("in_progress" "kim") ("in_progress" "zoe") ("in_progress" "ken") ("open" "ken"))))
    ;; Its issues not listed: none changed.
    (cl-letf (((symbol-function 'agent-workspace--bd-now) (lambda (&rest _) '(timeout . ""))))
      (should-not (agent-workspace-coordinator-rename project "ken" "kim")))))

(ert-deftest agent-workspace-coordinator/merged ()
  "A merged branch's issue closed, whoever has it, changed as it's closed
too; left if it's closed or blocked; bd failing or not answering: failed,
unless its write was made."
  (agent-workspace-test-coordinator agent-workspace-test-flows--data nil agent-workspace-test-coordinator--crew
    (dotimes (_ 4) (agent-workspace-test-coordinator--file "build"))
    (agent-workspace-test-coordinator--bd "ken" "update" "demo-1" "--claim")
    (agent-workspace-test-coordinator--bd "ada" "update" "demo-2" "--status" "blocked")
    (cl-flet ((merged (id) (agent-workspace-test-coordinator--told
                            #'agent-workspace-coordinator-merged project id "Merged b into main"))
              (of (id key) (alist-get key (car (agent-workspace-test-coordinator--json "show" id)))))
      (dolist (result '((1 . "disk full") (timeout . "") (13 . "revision mismatch")))
        (agent-workspace-test-coordinator--answering (lambda (_) result)
          (should (equal (merged "demo-1") (list 'failed result)))
          (should (= (seq-count (lambda (args) (equal (car args) "close")) ran) (if (eql (car result) 13) 2 1)))))
      (should (equal (of "demo-1" 'status) "in_progress"))
      ;; A note added in between: closed all the same.
      (let ((noted nil))
        (agent-workspace-test-coordinator--answering
            (lambda (_)
              (unless noted
                (setq noted t)
                (agent-workspace-test-coordinator--bd "ken" "update" "demo-1" "--append-notes" "Look.")
                nil))
          (should (equal (merged "demo-1") '(closed nil)))
          (should (equal (mapcar #'car (reverse ran)) '("show" "close" "show" "close")))))
      (should (equal (of "demo-1" 'close_reason) "Merged b into main"))
      (should (equal (merged "demo-1") '(left nil)))
      (should (equal (merged "demo-2") '(left nil)))
      (should (equal (of "demo-2" 'status) "blocked"))
      ;; Its write made: bd stopped after it, or run again after it.
      (pcase-dolist (`(,id . ,result) '(("demo-3" timeout . "") ("demo-4" 13 . "revision mismatch")))
        (agent-workspace-test-coordinator--answering
            (lambda (_) (agent-workspace-test-coordinator--bd "sam" "close" id) result)
          (should (equal (merged id) '(closed nil))))))))

(ert-deftest agent-workspace-coordinator/the-real-bd ()
  "End to end on the real bd: a move made, one refused by its revision, a
close."
  (skip-unless (executable-find "bd"))
  (let* ((project (file-name-as-directory
                   (file-truename (make-temp-file (agent-workspace-test-tmp-file "coordinator-bd-") t))))
         (default-directory project)
         (agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--logs (make-hash-table :test #'equal)))
    (agent-workspace-test--call "git" "init" "-q")
    (agent-workspace-test-git-user)
    (agent-workspace-test-bd-init)
    (puthash project (list (agent-workspace--make-agent :name "ada" :role "reviewer" :project project :state 'desk))
             agent-workspace--crews)
    (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore)
              ((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-flows--roles)))
      (let* ((id (alist-get 'id (agent-workspace-test-coordinator--json "create" "--title" "Lexer" "--labels" "build")))
             (shown (lambda () (car (agent-workspace-test-coordinator--json "show" id))))
             (out (lambda (&rest more)
                    (apply #'agent-workspace-coordinator-work-out project (agent-workspace--issue (funcall shown)) "done" more)))
             (made (agent-workspace-test-coordinator--made
                    (funcall out :by "ken" :notes "Built.")
                    (lambda (n)
                      (when (= n 0)
                        (agent-workspace-test--call "bd" "update" id "--append-notes" "Look."))))))
        (should (eq (plist-get (car made) :state) 'moved))
        (should (equal (mapcar #'cadr (cdr made)) '("show" "update" "show" "update")))
        (should (equal (alist-get 'labels (funcall shown)) '("review")))
        (should (equal (alist-get 'notes (funcall shown)) "Look.\nBuilt."))
        (should (eq (plist-get (car (agent-workspace-test-coordinator--made (funcall out :by "ada" :notes "Merged."))) :state)
                    'moved))
        (should (equal (alist-get 'status (funcall shown)) "closed")))
      ;; Given back, renamed, merged.
      (let* ((id (alist-get 'id (agent-workspace-test-coordinator--json "create" "--title" "Parser" "--labels" "build")))
             (now (lambda ()
                    (let ((issue (car (agent-workspace-test-coordinator--json "show" id))))
                      (list (alist-get 'status issue) (or (alist-get 'assignee issue) ""))))))
        (agent-workspace-test-coordinator--bd "ada" "update" id "--claim")
        (should-not (agent-workspace-coordinator-rename project "ada" "ann"))
        (should (equal (funcall now) '("in_progress" "ann")))
        (should (equal (caar (agent-workspace-test-coordinator--told
                              #'agent-workspace-coordinator-give-back project "ada" id))
                       13))
        (should (equal (caar (agent-workspace-test-coordinator--told
                              #'agent-workspace-coordinator-give-back project "ann" id))
                       0))
        (should (equal (funcall now) '("open" "")))
        (agent-workspace-test-coordinator--bd "ann" "update" id "--claim")
        (should (equal (agent-workspace-test-coordinator--told
                        #'agent-workspace-coordinator-merged project id "Merged b into main")
                       '(closed nil)))
        (should (equal (car (funcall now)) "closed"))))))

;; ====== WHICH READY ISSUE GOES TO WHICH AGENT ======

(defmacro agent-workspace-test-coordinator--matching (flows crew &rest body)
  "BODY in the project \"/p/\" with FLOWS and CREW, no process run.
CREW: its agents, (NAME MINUTES . SLOTS) each: a worker free for MINUTES (nil:
not known), looping, at the desk, unless SLOTS, a plist, says otherwise:
:state, :issue and :role, its issue's, :off, its loop's, :fixed, a role of
its own."
  (declare (indent 2))
  `(let* ((project "/p/")
          (agent-workspace--crews (make-hash-table :test #'equal))
          (agent-workspace--queue-rested (make-hash-table :test #'eq))
          (agent-workspace--issues-left (make-hash-table :test #'eq))
          (buffer (generate-new-buffer " *a session*"))
          (paused nil))
     (unwind-protect
         (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) ,flows))
                   ((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-flows--roles))
                   ((symbol-function 'agent-workspace--root) #'identity)
                   ((symbol-function 'agent-workspace-paused-p) (lambda (_) paused))
                   ((symbol-function 'call-process) (lambda (&rest args) (error "Run: %S" args)))
                   ((symbol-function 'make-process) (lambda (&rest args) (error "Run: %S" args))))
           (puthash project
                    (mapcar (pcase-lambda (`(,name ,minutes . ,slots))
                              (let* ((fixed (plist-get slots :fixed))
                                     (agent (agent-workspace--make-agent
                                             :name name :role (or fixed (plist-get slots :role))
                                             :project project :buffer buffer
                                             :state (or (plist-get slots :state) 'desk) :issue (plist-get slots :issue)
                                             :loop (not (or fixed (plist-get slots :off))))))
                                (agent-workspace--worker-set agent (not fixed))
                                (when minutes
                                  (puthash agent (- 1766512800.0 (* 60 minutes)) agent-workspace--queue-rested))
                                agent))
                            ,crew)
                    agent-workspace--crews)
           ,@body)
       (kill-buffer buffer))))

(defun agent-workspace-test-coordinator--ready (id labels &optional assignee priority type)
  "Issue ID with LABELS, open, as bd ready gives it.
ASSIGNEE's, of PRIORITY (2) and TYPE (a task)."
  (agent-workspace--issue `((id . ,id) (title . "Lexer") (status . "open") (labels . ,labels) (assignee . ,assignee)
                            (priority . ,(or priority 2)) (issue_type . ,(or type "task")))))

(defun agent-workspace-test-coordinator--match (issues &optional held)
  "What comes of ISSUES, HELD: (((ID . NAME)...) . ((ID REASON WHY)...))."
  (let ((match (agent-workspace-coordinator-match "/p/" issues held)))
    (cons (mapcar (pcase-lambda (`(,issue . ,agent)) (cons (plist-get issue :id) (agent-workspace-agent-name agent)))
                  (plist-get match :pairs))
          (mapcar (lambda (waiting)
                    (list (plist-get (plist-get waiting :issue) :id) (plist-get waiting :reason) (plist-get waiting :why)))
                  (plist-get match :waiting)))))

(ert-deftest agent-workspace-coordinator/match ()
  "Each issue to one worker, whatever its role, the first ones listed first,
each to the worker free longest; one not known since when last, equals as in
the crew.  The pool's last place not to a role that has one busy."
  (agent-workspace-test-coordinator--matching nil
      '(("new" nil) ("ken" 5) ("bob" 40) ("ada" 1) ("ann" 1))
    (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("build") nil 0)
                        (agent-workspace-test-coordinator--ready "demo-2" '("review") nil 0)
                        (agent-workspace-test-coordinator--ready "demo-3" '("build") "" 1)
                        (agent-workspace-test-coordinator--ready "demo-4" '("build") nil 1)
                        (agent-workspace-test-coordinator--ready "demo-5" '("build") nil 1))))
      (should (equal (agent-workspace-test-coordinator--match issues)
                     '((("demo-1" . "bob") ("demo-2" . "ken") ("demo-3" . "ada") ("demo-4" . "ann"))
                       ("demo-5" limit
                        "4 of the pool's 5 places are taken, and the last is kept for a role with no worker busy"))))
      (should (equal (plist-get (car (plist-get (agent-workspace-coordinator-match project issues) :waiting)) :role)
                     "builder"))
      ;; One with none busy gets it, though it's the last listed.
      (should (equal (cdr (assoc "demo-6" (car (agent-workspace-test-coordinator--match
                                                (append issues (list (agent-workspace-test-coordinator--ready
                                                                      "demo-6" '("test") nil 3)))))))
                     "new"))
      (should (equal (agent-workspace-test-coordinator--match nil) '(nil))))))

(ert-deftest agent-workspace-coordinator/one-held-gets-none ()
  "One you hold gets no issue, however long it's free; one assigned to it says
so.  Nobody else free: just that.  One in its minute to look gets none either,
and is said if there's no other."
  (agent-workspace-test-coordinator--matching nil
      '(("ken" 5) ("bob" 400))
    (let ((bob (agent-workspace-agent "bob" project))
          (ken (agent-workspace-agent "ken" project))
          (issue (list (agent-workspace-test-coordinator--ready "demo-1" '("build"))))
          (his (list (agent-workspace-test-coordinator--ready "demo-2" '("build") "bob"))))
      (should (equal (agent-workspace-test-coordinator--match issue) '((("demo-1" . "bob")))))
      (agent-workspace--hold-set bob t "builder")
      (should (equal (agent-workspace-test-coordinator--match issue) '((("demo-1" . "ken")))))
      (should (equal (agent-workspace-test-coordinator--match his)
                     '(nil ("demo-2" off "it's assigned to bob, who is held"))))
      (puthash ken (list :until (+ (float-time) 60)) agent-workspace--looks)
      (unwind-protect
          (should (equal (agent-workspace-test-coordinator--match issue)
                         '(nil ("demo-1" role "no worker is free yet: ken's step has just ended, and its chat is on screen"))))
        (remhash ken agent-workspace--looks))
      (agent-workspace--hold-set ken t)
      (should (equal (agent-workspace-test-coordinator--match issue) '(nil ("demo-1" role "no worker is free")))))))

(ert-deftest agent-workspace-coordinator/waiting-each-reason ()
  "The ready issues that go to nobody, each with why, of those the app has.
Not one an agent holds or is being given, nor one about to be given; one
whose worker waits for its next try waits too; git's word of a branch counts."
  (agent-workspace-test-coordinator--matching nil
      '(("ken" 5) ("bob" 5 :state working :issue "demo-5" :role "builder"))
    (let* ((ready (list (agent-workspace-test-coordinator--ready "demo-1" '("review"))
                        (agent-workspace-test-coordinator--ready "demo-2" '("test"))
                        (agent-workspace-test-coordinator--ready "demo-3" '("build"))
                        (agent-workspace-test-coordinator--ready "demo-5" '("build"))
                        (agent-workspace-test-coordinator--ready "demo-6" '("build") "bob")))
           (agent-workspace--dispatch-runs (make-hash-table :test #'eq))
           (agent-workspace--dispatch-looks (make-hash-table :test #'equal))
           (ken (agent-workspace-agent "ken" project))
           (waiting (lambda ()
                      (mapcar (lambda (waiting)
                                (list (plist-get (plist-get waiting :issue) :id) (plist-get waiting :reason)
                                      (plist-get waiting :why)))
                              (agent-workspace-coordinator-waiting project))))
           (full '("demo-3" limit "all 2 of the pool's places are taken"))
           (bobs '("demo-6" assignee "it's assigned to bob, who isn't free")))
      (cl-letf (((symbol-function 'agent-workspace-issues-data) (lambda (_) (list :ready ready)))
                ((symbol-function 'agent-workspace--log-write) #'ignore)
                ((symbol-function 'agent-workspace--room-say) #'ignore))
        (should (equal (funcall waiting)
                       (list '("demo-2" role "the workers that are free get other issues") full bobs)))
        ;; ken gets the next one then.
        (agent-workspace--dispatch-look-put project :held '(("demo-1" "ken" "task/demo-1 is bob's: it's working on it")))
        (should (equal (funcall waiting) (list '("demo-1" branch "task/demo-1 is bob's: it's working on it") full bobs)))
        (agent-workspace--dispatch-look-put project :held nil)
        ;; Nobody the coordinator may give one to: not everyone.
        (agent-workspace--dispatch-failed ken "bd is broken")
        (should (equal (funcall waiting)
                       (append (mapcar (lambda (id) (list id 'role "no worker is free")) '("demo-1" "demo-2" "demo-3"))
                               (list bobs))))
        (agent-workspace--dispatch-cancel ken)
        (setq paused t)
        (should (equal (delete-dups (mapcar #'cadr (funcall waiting))) '(paused)))))))

(ert-deftest agent-workspace-coordinator/match-changes-nothing ()
  "The crew, the issues and what's known of them are as they were.
No process is run: `agent-workspace-test-coordinator--matching' refuses it."
  (agent-workspace-test-coordinator--matching agent-workspace-test-flows--data
      '(("ken" 5) ("bob" nil) ("ada" 1 :off t))
    (let* ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("flow:ticket" "build"))
                         (agent-workspace-test-coordinator--ready "demo-2" '("review"))
                         (agent-workspace-test-coordinator--ready "demo-3" '("build") "bob")))
           (held '(("demo-1" "ken" "used")))
           (now (lambda () (list (format "%S" (agent-workspace-agents project)) (format "%S" issues) (format "%S" held)
                                 (hash-table-count agent-workspace--queue-rested)
                                 (hash-table-count agent-workspace--issues-left)
                                 (hash-table-count agent-workspace--worker-taking))))
           (before (funcall now)))
      (should (plist-get (agent-workspace-coordinator-match project issues held) :pairs))
      (should (equal (funcall now) before)))))

(ert-deftest agent-workspace-coordinator/match-assigned ()
  "One assigned to ken goes to ken alone, before a more urgent one, though bob
has been free longer; while he can't have it, to nobody, saying why.  Assigned
to an agent with a role of its own, it waits for you."
  (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("review") nil 0)
                      (agent-workspace-test-coordinator--ready "demo-2" '("build") "ken")
                      (agent-workspace-test-coordinator--ready "demo-3" '("test") "ken"))))
    (agent-workspace-test-coordinator--matching nil '(("ken" 5) ("bob" 40))
      (should (equal (agent-workspace-test-coordinator--match issues)
                     '((("demo-1" . "bob") ("demo-2" . "ken"))
                       ("demo-3" assignee "it's assigned to ken, who gets another issue first"))))
      ;; His next one, when that one's branch can't be had.
      (should (equal (agent-workspace-test-coordinator--match issues '(("demo-2" "ken" "task/demo-2 is ada's")))
                     '((("demo-1" . "bob") ("demo-3" . "ken")) ("demo-2" branch "task/demo-2 is ada's")))))
    (agent-workspace-test-coordinator--matching nil '(("ken" nil :state working) ("bob" 40))
      (should (equal (agent-workspace-test-coordinator--match (cdr issues))
                     '(nil ("demo-2" assignee "it's assigned to ken, who isn't free")
                           ("demo-3" assignee "it's assigned to ken, who isn't free")))))
    (agent-workspace-test-coordinator--matching nil '(("ken" 5 :off t) ("bob" 40))
      (should (equal (cadr (agent-workspace-test-coordinator--match (cdr issues)))
                     '("demo-2" off "it's assigned to ken, whose loop is off"))))
    ;; With a role of its own, its issue's even; and nobody's of the crew.
    (dolist (role '("lead" "builder"))
      (agent-workspace-test-coordinator--matching nil `(("ken" 5 :fixed ,role) ("bob" 40))
        (should (equal (agent-workspace-test-coordinator--match
                        (list (nth 1 issues) (agent-workspace-test-coordinator--ready "demo-4" '("build") "sam")))
                       '(nil ("demo-2" off "it's assigned to ken, who isn't a worker: it gets only what you give it")
                             ("demo-4" assignee "it's assigned to sam, who isn't in the crew"))))))))

(ert-deftest agent-workspace-coordinator/match-one-left-with-changes ()
  "The one ken left with changes not committed is his before a more urgent one,
though bob has been free longer; after one assigned to him."
  (agent-workspace-test-coordinator--matching nil '(("ken" 5) ("bob" 40))
    (puthash (agent-workspace-agent "ken" project) '("demo-3" . t) agent-workspace--issues-left)
    (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("review") nil 0)
                        (agent-workspace-test-coordinator--ready "demo-2" '("test") nil 1)
                        (agent-workspace-test-coordinator--ready "demo-3" '("build")))))
      (should (equal (agent-workspace-test-coordinator--match issues)
                     '((("demo-1" . "bob") ("demo-3" . "ken"))
                       ("demo-2" role "the workers that are free get other issues"))))
      (should (equal (car (agent-workspace-test-coordinator--match
                           (cons (agent-workspace-test-coordinator--ready "demo-4" '("build") "ken") issues)
                           '(("demo-3" "bob" "ken has changes not committed"))))
                     '(("demo-4" . "ken") ("demo-1" . "bob")))))))

(ert-deftest agent-workspace-coordinator/match-one-after-the-other ()
  "One worker gets, one after the other: those assigned to it, the one it left,
then bd's order, equals as listed; never another's."
  (agent-workspace-test-coordinator--matching nil '(("ken" 5))
    (let ((ken (agent-workspace-agent "ken" project))
          (alists (mapcar (pcase-lambda (`(,id ,priority ,assignee))
                            `((id . ,id) (title . "Lexer") (status . "open") (labels "build") (priority . ,priority)
                              (assignee . ,assignee) (issue_type . "task")))
                          '(("demo-9" 0 nil) ("demo-2" 1 "bob") ("demo-7" 1 nil) ("demo-3" 1 nil) ("demo-5" 2 "ken")
                            ("demo-4" 2 nil) ("demo-8" 3 "ken") ("demo-1" 3 nil))))
          (got nil))
      (puthash ken '("demo-4" . t) agent-workspace--issues-left)
      (while-let ((pair (car (car (agent-workspace-test-coordinator--match
                                   (mapcar #'agent-workspace--issue alists))))))
        (should (equal (cdr pair) "ken"))
        (push (car pair) got)
        (setq alists (seq-remove (lambda (issue) (equal (alist-get 'id issue) (car pair))) alists)))
      (should (equal (nreverse got) '("demo-5" "demo-8" "demo-4" "demo-9" "demo-7" "demo-3" "demo-1")))
      (should-not (car (agent-workspace-test-coordinator--match (mapcar #'agent-workspace--issue alists)))))))

(ert-deftest agent-workspace-coordinator/match-nobody-free ()
  "No worker free: at work, asleep, stuck, its hand raised, on an issue still,
a message on its way to it, or none in the crew; one made for one job doesn't
count, though it's free, nor an agent with a role, though it's the issue's."
  (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("build"))))
        (nobody '(nil ("demo-1" role "no worker is free")))
        (none '(nil ("demo-1" role "the crew has no worker"))))
    (dolist (slots '((:state working) (:state hand) (:state waiting) (:state waking) (:state asleep) (:state stuck)
                     (:state done :issue "demo-2" :role "builder")))
      (agent-workspace-test-coordinator--matching nil `(("ken" 5 ,@slots) ("ada" 5 :fixed "builder"))
        (should (equal (agent-workspace-test-coordinator--match issues) nobody))))
    (dolist (state '(desk done nap))
      (agent-workspace-test-coordinator--matching nil `(("ken" 5 :state ,state))
        (should (equal (agent-workspace-test-coordinator--match issues) '((("demo-1" . "ken")))))
        (cl-letf (((symbol-function 'agent-workspace--queued-p) #'always))
          (should (equal (agent-workspace-test-coordinator--match issues) nobody)))
        (cl-letf (((symbol-function 'agent-workspace-once-p) #'always))
          (should (equal (agent-workspace-test-coordinator--match issues) nobody)))))
    (dolist (crew '((("ada" 5 :fixed "builder")) (("ken" 5 :state home) ("ada" 5 :fixed "lead"))))
      (agent-workspace-test-coordinator--matching nil crew
        (should (equal (agent-workspace-test-coordinator--match issues) none))))))

(ert-deftest agent-workspace-coordinator/match-loops-off ()
  "The loop of every free worker off: it says that; one on, though free for
less, gets it; one on but at work isn't free."
  (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("build"))))
        (off '(nil ("demo-1" off "the loop of every free worker is off"))))
    (agent-workspace-test-coordinator--matching nil '(("ken" 5 :off t) ("bob" 40 :off t))
      (should (equal (agent-workspace-test-coordinator--match issues) off)))
    (agent-workspace-test-coordinator--matching nil '(("ken" 5) ("bob" 40 :off t))
      (should (equal (agent-workspace-test-coordinator--match issues) '((("demo-1" . "ken"))))))
    (agent-workspace-test-coordinator--matching nil '(("ken" nil :state working) ("bob" 40 :off t))
      (should (equal (agent-workspace-test-coordinator--match issues) off)))))

(ert-deftest agent-workspace-coordinator/match-branch-held ()
  "Its branch another's still: it waits, saying so, and bob gets the next one;
or another free worker, who can have it, gets it."
  (let ((issues (list (agent-workspace-test-coordinator--ready "demo-1" '("build"))
                      (agent-workspace-test-coordinator--ready "demo-2" '("review"))))
        (held '(("demo-1" "bob" "task/demo-1 is ada's: it's working on it"))))
    (agent-workspace-test-coordinator--matching nil '(("bob" 40))
      (should (equal (agent-workspace-test-coordinator--match issues held)
                     '((("demo-2" . "bob")) ("demo-1" branch "task/demo-1 is ada's: it's working on it")))))
    (agent-workspace-test-coordinator--matching nil '(("bob" 40) ("ken" 5))
      (should (equal (agent-workspace-test-coordinator--match issues held)
                     '((("demo-1" . "ken") ("demo-2" . "bob"))))))))

(ert-deftest agent-workspace-coordinator/match-paused ()
  "The crew paused: nothing goes to anyone, whatever else would keep it."
  (agent-workspace-test-coordinator--matching nil '(("ken" 5))
    (setq paused t)
    (should (equal (agent-workspace-test-coordinator--match
                    (list (agent-workspace-test-coordinator--ready "demo-1" '("build"))
                          (agent-workspace-test-coordinator--ready "demo-2" '("build") "sam")))
                   '(nil ("demo-1" paused "the crew is paused") ("demo-2" paused "the crew is paused"))))))

(ert-deftest agent-workspace-coordinator/match-steps ()
  "In a flow, an issue goes to its step's role.  One no agent does is left out:
an epic, a step of the user's, one that code does, one for no role."
  (agent-workspace-test-coordinator--matching
      (append agent-workspace-test-flows--data (list agent-workspace-test-flows--shipped))
      '(("ken" 5) ("ada" 40))
    (should (equal (agent-workspace-test-coordinator--match
                    (list (agent-workspace-test-coordinator--ready "demo-1" '("build") nil 0 "epic")
                          (agent-workspace-test-coordinator--ready "demo-2" '("flow:ticket" "step:approve" "review"))
                          (agent-workspace-test-coordinator--ready "demo-3" '("flow:shipped" "step:merge"))
                          (agent-workspace-test-coordinator--ready "demo-4" '("flow:shipped" "step:publish"))
                          (agent-workspace-test-coordinator--ready "demo-5" '("words"))
                          (agent-workspace-test-coordinator--ready "demo-6" '("flow:ticket" "step:publish" "review"))
                          (agent-workspace-test-coordinator--ready "demo-7" '("flow:ticket" "build"))))
                   '((("demo-6" . "ada") ("demo-7" . "ken")))))))

(provide 'agent-workspace-coordinator-tests)

;;; agent-workspace-coordinator-tests.el ends here
