;;; agent-workspace-flow-prompt-tests.el --- Tests for Agent workspace: flow prompt  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-prompt.el: an agent told, with its issue, its step in
;; the issue's flow and each outcome's bd command; the steps after it while
;; it keeps the issue; sent back to the one who did it; another flow's issue;
;; the same given by the user as taken by a loop; without a flow, nothing.
;; Issues and histories on the stand-in bd, the commands told run on it.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-flow-prompt--agent (project name role)
  "An agent NAME of ROLE in PROJECT's crew (a record: no session)."
  (let ((agent (agent-workspace--make-agent :name name :role role :project project :state 'desk)))
    (puthash project (append (gethash project agent-workspace--crews) (list agent)) agent-workspace--crews)
    agent))

(defmacro agent-workspace-test-flow-prompt (flows &rest body)
  "BODY in a project, `project', with FLOWS, its issues on the stand-in bd.
Its crew: ken and kim, builders, ada and rex, reviewers."
  (declare (indent 1))
  `(agent-workspace-test-with-stand-in-bd
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "flow-prompt-") t))))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace-agents-talk t))
       (agent-workspace-test--call "git" "init" "-q")
       (agent-workspace-test-stand-in-bd-init)
       (agent-workspace-test-flows ,flows
         (let ((ken (agent-workspace-test-flow-prompt--agent project "ken" "builder"))
               (kim (agent-workspace-test-flow-prompt--agent project "kim" "builder"))
               (ada (agent-workspace-test-flow-prompt--agent project "ada" "reviewer"))
               (rex (agent-workspace-test-flow-prompt--agent project "rex" "reviewer")))
           (ignore ken kim ada rex)
           ,@body)))))

(defvar agent-workspace-test-flow-prompt--minute 0 "The minutes past 9:00 of the last bd command run.")

(defun agent-workspace-test-flow-prompt--bd (actor &rest args)
  "Bd run with ARGS as ACTOR, a minute after the one before.
Its history says the second: in one, what came first isn't told."
  (let ((process-environment
         (append (list (concat "BEADS_ACTOR=" actor)
                       (format-time-string "STAND_IN_BD_NOW=%FT%TZ"
                                           (+ (float-time (date-to-time "2026-12-24T09:00:00Z"))
                                              (* 60 (cl-incf agent-workspace-test-flow-prompt--minute)))
                                           t))
                 process-environment)))
    (apply #'agent-workspace-test--call "bd" args)))

(defun agent-workspace-test-flow-prompt--command (told outcome)
  "The bd update command TOLD gives for OUTCOME, as arguments, or nil."
  (when (string-match (format "^- %s: .*?: bd \\(update .*\\)$" (regexp-quote outcome)) told)
    (split-string-and-unquote (match-string 1 told))))

(defun agent-workspace-test-flow-prompt--follow (agent told outcome)
  "AGENT runs the command TOLD gives for OUTCOME."
  (let ((command (agent-workspace-test-flow-prompt--command told outcome)))
    (should command)
    (apply #'agent-workspace-test-flow-prompt--bd (agent-workspace-agent-name agent) command)))

(defun agent-workspace-test-flow-prompt--issue (id)
  "Issue ID now: its status, its assignee, its labels sorted."
  (let ((issue (car (json-parse-string (with-output-to-string
                                         (with-current-buffer standard-output
                                           (call-process "bd" nil t nil "show" id "--json")))
                                       :object-type 'alist :array-type 'list))))
    (list (alist-get 'status issue) (alist-get 'assignee issue) (sort (copy-sequence (alist-get 'labels issue)) #'string<))))

(defun agent-workspace-test-flow-prompt--built (labels)
  "Issue demo-1 of LABELS, filed, built by ken, handed to the reviewers.
Taken by ada."
  (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" labels)
  (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--claim")
  (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--remove-label" "build" "--add-label" "review"
                                        "--status" "open" "--assignee" "")
  (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim"))

;; ====== TESTS ======

(ert-deftest agent-workspace-flow-prompt/a-reviewer-s-steps ()
  "The ticket's reviewer: review, the user's approve, and publish, told at
once, each with its own outcomes; the commands followed move the issue."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1" "Lexer")))
      (should (string-prefix-p "Work on demo-1: Lexer\n\nIt's in the flow ticket, at its step review (a guess:" told))
      (let ((review (string-search "\n\nreview, your step now:\n- done: on to approve, the user's step" told))
            (approve (string-search "\n\napprove, the user's step: ask them which outcome it is" told))
            (publish (string-search "\n\npublish, your step then:\n- published: " told)))
        (should (< review approve (string-search "\n- approved: on to publish, yours too" told)
                   (string-search "\n- changes: back to build" told) publish
                   (string-search "\n- red: back to build" told))))
      ;; Not the steps it doesn't get to.
      (should-not (string-search "\n\nbuild" told))
      (should-not (string-search "\n\nready" told))
      ;; Kept through the user's step.
      (agent-workspace-test-flow-prompt--follow ada told "done")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("in_progress" "ada" ("flow:ticket" "review" "step:approve"))))
      (agent-workspace-test-flow-prompt--follow ada told "approved")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("in_progress" "ada" ("flow:ticket" "review" "step:publish"))))
      ;; Given at publish: publish alone, no guess.
      (let ((then (agent-workspace--issue-prompt-to ada "demo-1" "Lexer")))
        (should (string-search "at its step publish. " then))
        (should (string-search "\n\npublish, your step now:\n- published: " then))
        (should-not (string-search "approve" then)))
      ;; Its own steps' labels gone with it.
      (agent-workspace-test-flow-prompt--follow ada told "red")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("open" "ken" ("build" "flow:ticket")))))))

(ert-deftest agent-workspace-flow-prompt/changes-to-the-one-who-built-it ()
  "Changes asked: the issue ken's again, by the name he goes by now; he's
out of the crew: any builder's; bd's history not read: to find out."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "- changes: back to build, to ken, who did it: " told))
      (agent-workspace-test-flow-prompt--follow ada told "done")
      (agent-workspace-test-flow-prompt--follow ada told "changes")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" "ken" ("build" "flow:ticket")))))
    ;; Built again, by kim: hers.
    (agent-workspace-test-flow-prompt--bd "kim" "update" "demo-1" "--assignee" "kim" "--status" "in_progress")
    (agent-workspace-test-flow-prompt--bd "kim" "update" "demo-1" "--remove-label" "build" "--add-label" "review"
                                          "--status" "open" "--assignee" "")
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim")
    (should (string-search "to kim, who did it" (agent-workspace--issue-prompt-to ada "demo-1")))
    ;; Renamed.
    (setf (agent-workspace-agent-name kim) "liz")
    (cl-letf (((symbol-function 'agent-workspace-log-entries)
               (lambda (_project) (list (list :time 1 :kind 'renamed :from "kim" :agent "liz")))))
      (should (string-search "to liz, who did it" (agent-workspace--issue-prompt-to ada "demo-1"))))
    ;; Gone home.
    (setf (agent-workspace-agent-name kim) "kim"
          (agent-workspace-agent-state kim) 'home)
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "to the builders (the one who did it isn't in the crew)" told))
      (should (equal (cadr (member "--assignee" (agent-workspace-test-flow-prompt--command told "changes"))) "")))
    ;; Its history not read.
    (cl-letf* ((now (symbol-function 'agent-workspace--bd-now))
               ((symbol-function 'agent-workspace--bd-now)
                (lambda (project actor args)
                  (if (equal (car args) "history") '(1 . "") (funcall now project actor args)))))
      (should (string-search "to the builder who did it (its notes or bd history demo-1 say who"
                             (agent-workspace--issue-prompt-to ada "demo-1"))))))

(ert-deftest agent-workspace-flow-prompt/built-before-its-flow-label ()
  "Put in its flow at the review: changes go to the one who built it before."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "build")
    (agent-workspace-test-flow-prompt--bd "sam" "update" "demo-1" "--add-label" "flow:ticket")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "- changes: back to build, to ken, who did it: " told))
      (agent-workspace-test-flow-prompt--follow ada told "done")
      (agent-workspace-test-flow-prompt--follow ada told "changes")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" "ken" ("build" "flow:ticket")))))))

(ert-deftest agent-workspace-flow-prompt/a-step-label-not-needed ()
  "Filed with a step: label its step doesn't need: gone as it's handed on,
to a step with one of its own or without, and by the commands of the steps
after; the rest of what's told is as without it."
  (let ((jobs '(("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                ("review" :name "review" :needs ("build") :role "reviewer"
                 :outcomes (("ok" . continue) ("changes" rerun "build")))
                ("approve" :name "approve" :needs ("review") :role "user"
                 :outcomes (("approved" . continue) ("changes" rerun "build"))))))
    (agent-workspace-test-flow-prompt
        `(("short" :name "short" :jobs ,jobs)
          ("long" :name "long"
           :jobs (,@jobs ("merge" :name "merge" :needs ("approve") :role "reviewer" :outcomes (("merged" . end))))))
      (cl-flet ((filed (id labels actor)
                  (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" labels)
                  (agent-workspace-test-flow-prompt--bd actor "update" id "--claim")))
        ;; The review needs a label of its own: that one alone.
        (filed "demo-1" "flow:long,build,step:build" "ken")
        (agent-workspace-test-flow-prompt--follow ken (agent-workspace--issue-prompt-to ken "demo-1") "done")
        (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" nil ("flow:long" "review" "step:review"))))
        ;; It needs none.
        (filed "demo-2" "flow:short,build,step:build" "ken")
        (agent-workspace-test-flow-prompt--follow ken (agent-workspace--issue-prompt-to ken "demo-2") "done")
        (should (equal (agent-workspace-test-flow-prompt--issue "demo-2") '("open" nil ("flow:short" "review"))))
        ;; Kept through the user's step: that step's commands too.
        (filed "demo-3" "flow:short,review,step:review" "ada")
        (filed "demo-4" "flow:short,review" "ada")
        (let ((told (agent-workspace--issue-prompt-to ada "demo-3")))
          (should (string-search "\n- ok: on to approve, the user's step, the issue still yours: bd update demo-3 \
--remove-label step:review --add-label step:approve" told))
          (should (string-search "bd update demo-3 --remove-label review --remove-label step:approve \
--remove-label step:review --add-label build" told))
          (should (equal (string-replace "demo-3" "demo-4" (string-replace " --remove-label step:review" "" told))
                         (agent-workspace--issue-prompt-to ada "demo-4"))))))))

(ert-deftest agent-workspace-flow-prompt/a-choice-forward ()
  "The workspace change's review: ok to merge, kept, past the user's step;
ask to it. Its builder hands on to the reviewers, open and nobody's."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Change" "--labels" "flow:workspace-change,build")
    (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ken "demo-1")))
      (should (string-search "at its step build. " told))
      (should (string-search "\n\nbuild, your step now:\n- done: on to review, to the reviewers: " told))
      (should-not (string-search "decide" told))
      (agent-workspace-test-flow-prompt--follow ken told "done")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("open" nil ("flow:workspace-change" "review" "step:review")))))
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "\n- ok: on to merge, yours too" told))
      (should (string-search "\n- ask: on to decide, the user's step" told))
      ;; The last: no job needs it.
      (should (string-search "\n\nmerge, your step then:\n- done: the issue is finished: bd close demo-1" told))
      (agent-workspace-test-flow-prompt--follow ada told "ok")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("in_progress" "ada" ("flow:workspace-change" "review" "step:merge")))))))

(ert-deftest agent-workspace-flow-prompt/another-flow-s-issue ()
  "An outcome leading to other flows: each one's labels, to file or found
filed, blocked at a step of the user's; linked, and this one closed."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Alert" "--labels" "flow:alert,investigation")
    (let* ((ivy (agent-workspace-test-flow-prompt--agent project "ivy" "investigator"))
           (told (agent-workspace--issue-prompt-to ivy "demo-1"))
           (line (lambda (outcome)
                   (and (string-match (format "^- %s: .*$" outcome) told) (match-string 0 told)))))
      (let ((fix (funcall line "fix")))
        (should (string-search "--labels flow:ticket,step:open --status blocked --deps related:demo-1" fix))
        (should (string-search "bd update OTHER --add-label flow:ticket --add-label step:open --status blocked" fix))
        (should (string-search "bd dep add OTHER demo-1 --type related" fix))
        (should (string-suffix-p "then this one is finished: bd close demo-1 --reason \"...\"" fix)))
      ;; Its tester's one step: the role's label says it.
      (should (string-search "--labels flow:verify,test --deps" (funcall line "verify")))
      (should (string-search "flow:ticket,step:open" (funcall line "both")))
      (should (string-search "flow:verify,test" (funcall line "both")))
      (should (equal (funcall line "nothing") "- nothing: the issue is finished: bd close demo-1 --reason \"...\"")))))

(ert-deftest agent-workspace-flow-prompt/a-step-of-the-user-s-or-a-workflow-s ()
  "Given at the user's first step: asked, then built by the same agent, its
label put on. A workflow's step: no agent's, said."
  (agent-workspace-test-flow-prompt
      (cons '("scanned" :name "scanned"
              :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                     ("scan" :name "scan" :needs ("build") :workflow "scan" :outcomes (("done" . continue)))))
            agent-workspace-test-flows--data)
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Open" "--labels" "flow:ticket,step:open")
    (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ken "demo-1")))
      (should (string-search "\n\nopen, the user's step: ask them" told))
      (should (string-search "\n\nbuild, your step then:\n- done: on to review" told))
      (agent-workspace-test-flow-prompt--follow ken told "done")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("in_progress" "ken" ("build" "flow:ticket")))))
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Scan" "--labels" "flow:scanned,build")
    (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-2" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ken "demo-2")))
      (should (string-search "on to scan, to the workflow scan, which no agent takes: bd update demo-2 \
--remove-label build --add-label step:scan --status open --assignee \"\" --append-notes \"...\". \
Tell the user that it waits for that workflow" told)))))

(ert-deftest agent-workspace-flow-prompt/given-as-taken ()
  "Given by the user (t), or taken by a loop: the same words."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" "flow:ticket,build")
    (let ((sent nil))
      (cl-letf (((symbol-function 'agent-workspace-send) (lambda (_agent text &rest _) (push text sent) 'sent))
                ((symbol-function 'agent-workspace-give)
                 (lambda (agent id &optional title _type)
                   (setf (agent-workspace-agent-issue agent) id
                         (agent-workspace-agent-issue-title agent) title)))
                ((symbol-function 'agent-workspace--live-or-error) #'ignore)
                ((symbol-function 'agent-workspace-live-p) (lambda (_agent) t))
                ((symbol-function 'agent-workspace--loop-fresh-p) #'ignore)
                ((symbol-function 'agent-workspace--loop-used-p) #'ignore)
                ((symbol-function 'agent-workspace--loop-say) #'ignore))
        (agent-workspace-give-issue ken "demo-1" "Lexer" "task")
        (agent-workspace--loop-take-1 ken "demo-1" "Lexer" "task"))
      (should (= (length sent) 2))
      (should (equal (car sent) (cadr sent)))
      (should (string-search "\n\nbuild, your step now:" (car sent))))))

(ert-deftest agent-workspace-flow-prompt/in-no-flow ()
  "In no flow: the prompt as ever, and in a project without flows bd isn't
even asked. In a flow, at none of its steps: said. bd failing: said."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Plain" "--labels" "build")
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Off" "--labels" "flow:ticket,test")
    (should (equal (agent-workspace--issue-prompt-to ken "demo-1" "Plain") "Work on demo-1: Plain"))
    (should (string-search "at none of its steps (ticket has no step of the testers): ask the user which it's at, of open, build"
                           (agent-workspace--issue-prompt-to ken "demo-2")))
    (should (string-search "Its labels couldn't be read (bd show demo-9)" (agent-workspace--issue-prompt-to ken "demo-9"))))
  (agent-workspace-test-flow-prompt nil
    (cl-letf (((symbol-function 'agent-workspace--bd-now) (lambda (&rest _) (ert-fail "bd asked"))))
      (should (equal (agent-workspace--issue-prompt-to ken "demo-1" "Plain") "Work on demo-1: Plain")))))

(defun agent-workspace-test-flow-prompt--asks-first (told why)
  "TOLD, an issue's prompt, says WHY its flow can't be followed, and to ask.
Nothing done with the issue before the user answers, no way on given."
  (should (string-search why told))
  (should (string-search "ask them where this issue goes next" told))
  (should (string-search "Until they answer, merge nothing, close nothing and hand nothing on" told))
  (should-not (string-search "in no flow" told))
  (should-not (string-search "bd update" told)))

(ert-deftest agent-workspace-flow-prompt/labels-that-can-t-be-followed ()
  "A flow or a step there isn't, or several: the reviewer asks the user, and
merges, closes and hands on nothing before. So too a flow there isn't in a
project whose only flow file has errors."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (cl-loop for (labels why) in '(("review,flow:ticket,step:reviewing" "step:reviewing: no such step in ticket (open, build,")
                                   ("review,flow:ticket,step:review,step:publish" "several steps: ")
                                   ("review,flow:ticket,flow:workspace-change" "several flows: ")
                                   ("review,flow:tikcet" "flow:tikcet: no such flow (alert, "))
             for n from 1
             for id = (format "demo-%d" n)
             do (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" labels)
             (agent-workspace-test-flow-prompt--asks-first (agent-workspace--issue-prompt-to ada id "Lexer") why)))
  (agent-workspace-test-flow-prompt nil
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" "review,flow:tikcet")
    (agent-workspace-test-flows-broken "ticket"
      (agent-workspace-test-flow-prompt--asks-first
       (agent-workspace--issue-prompt-to ada "demo-1" "Lexer") "flow:tikcet: no such flow (none without errors)"))
    ;; No flow files: a label like any other.
    (should (equal (agent-workspace--issue-prompt-to ada "demo-1" "Lexer") "Work on demo-1: Lexer"))))

(ert-deftest agent-workspace-flow-prompt/its-file-with-errors ()
  "In a flow whose file has errors, the project's only one or not: its agent
asks the user, and merges, closes and hands on nothing before; bd not
saying its labels, said. An issue in no flow: the prompt as ever."
  (dolist (flows (list nil (assoc-delete-all "ticket" (copy-sequence agent-workspace-test-flows--data))))
    (agent-workspace-test-flow-prompt flows
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" "review,flow:ticket,step:review")
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Plain" "--labels" "review")
      (agent-workspace-test-flows-broken "ticket"
        (let ((told (agent-workspace--issue-prompt-to ada "demo-1" "Lexer")))
          (should (string-prefix-p "Work on demo-1: Lexer\n\n" told))
          (agent-workspace-test-flow-prompt--asks-first
           told "flow:ticket: its file has errors (.agent-workspace/flows/ticket.yml:7: role bulder: no such role"))
        (should (equal (agent-workspace--issue-prompt-to ada "demo-2" "Plain") "Work on demo-2: Plain"))
        (should (string-search "Its labels couldn't be read (bd show demo-9)"
                               (agent-workspace--issue-prompt-to ada "demo-9")))))))

(ert-deftest agent-workspace-flow-prompt/another-flow-s-file-with-errors ()
  "An outcome leading to a flow whose file has errors, alone or with others:
the error told, and to ask, no issue filed nor this one closed, whether
agents may talk or not. The step's other outcomes: as ever."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Alert" "--labels" "flow:alert,investigation")
    (let ((ivy (agent-workspace-test-flow-prompt--agent project "ivy" "investigator"))
          (left (assoc-delete-all "ticket" (copy-sequence agent-workspace-test-flows--data)))
          (line (lambda (outcome told)
                  (and (string-match (format "^- %s: .*$" outcome) told) (match-string 0 told)))))
      (dolist (agent-workspace-agents-talk '(t nil))
        (let ((before (agent-workspace--issue-prompt-to ivy "demo-1"))
              (told (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _project) left)))
                      (agent-workspace-test-flows-broken "ticket" (agent-workspace--issue-prompt-to ivy "demo-1")))))
          (dolist (outcome '("fix" "both"))
            (let ((text (funcall line outcome told)))
              (should (string-search "flow:ticket: its file has errors (.agent-workspace/flows/ticket.yml:7: role bulder:" text))
              (should (string-search "ask them" text))
              (should (string-search "Until they answer, file no issue for it and don't close this one" text))
              (should-not (string-match-p "bd \\(?:create\\|update\\|close\\|dep\\)" text))))
          ;; The one without errors named too, for when they answer.
          (should (string-search "reproduce of the flow verify" (funcall line "both" told)))
          (dolist (outcome '("verify" "nothing"))
            (should (funcall line outcome before))
            (should (equal (funcall line outcome told) (funcall line outcome before)))))))))

(ert-deftest agent-workspace-flow-prompt/agents-may-not-talk ()
  "`agent-workspace-agents-talk' nil: nothing handed on, each outcome that
does the user's; what it keeps, its own still."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (let* ((agent-workspace-agents-talk nil)
           (told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "Hand nothing on to other agents" told))
      (should-not (string-search "the first free agent" told))
      (should (string-search "- done: on to approve, the user's step, the issue still yours: bd update" told))
      (dolist (outcome '("- changes: back to build, " "- red: back to build, " "- published: "))
        (should (string-search (concat outcome "the user's to hand on, not yours: ") told))))))

(ert-deftest agent-workspace-flow-prompt/its-role-s-words ()
  "What a role that hands on is told as its session starts: that a flow comes
first, only in a project with flows; else the same text as without them."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (cl-letf (((symbol-function 'agent-workspace-role)
               (lambda (agent) (cdr (assoc (agent-workspace-agent-role agent) agent-workspace-test-flows--roles))))
              ((symbol-function 'agent-workspace--project-role)
               (lambda (_project name) (cdr (assoc name agent-workspace-test-flows--roles)))))
      (dolist (agent-workspace-agents-talk '(t nil))
        (let ((with (agent-workspace--handover-context ken))
              (without (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore))
                         (agent-workspace--handover-context ken))))
          (should (equal without (agent-workspace--handover-told ken)))
          (should-not (string-search "flow" without))
          (should (string-prefix-p (concat without " An issue in a flow (a flow: label) follows its flow instead") with))))
      ;; One that hands nothing on: nothing.
      (should-not (agent-workspace--handover-context ada)))))

;; ====== A ROLE OF SEVERAL LABELS ======

(defconst agent-workspace-test-flow-prompt--looked
  '(("look-into" :name "look-into"
     :jobs (("look" :name "look" :role "investigator" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("look") :role "reviewer"
             :outcomes (("ok" . continue) ("changes" rerun "look") ("new" flow ("look-into" "look"))))
            ("again" :name "again" :needs ("review") :role "investigator" :outcomes (("done" . continue))))))
  "A flow of the investigator's, sent back to it, and led to anew.")

(defmacro agent-workspace-test-flow-prompt-several (&rest body)
  "BODY in a project with that flow, its investigator's labels three.
Its crew: ivy, an investigator, too."
  (declare (indent 0))
  `(let ((agent-workspace-test-flows--roles
          '(("investigator" :labels ("investigation" "incident" "outage")) ("reviewer" :labels ("review")))))
     (agent-workspace-test-flow-prompt agent-workspace-test-flow-prompt--looked
       (let ((ivy (agent-workspace-test-flow-prompt--agent project "ivy" "investigator")))
         (ignore ivy)
         ,@body))))

(defun agent-workspace-test-flow-prompt--line (told outcome)
  "TOLD's line of OUTCOME."
  (and (string-match (format "^- %s: .*$" (regexp-quote outcome)) told) (match-string 0 told)))

(ert-deftest agent-workspace-flow-prompt/sent-back-with-the-label-it-had ()
  "Sent back to a role of several labels: with the one it had there, or
those, as they were last; not told to pick. Its history not saying: the
first, all of them told."
  (agent-workspace-test-flow-prompt-several
    (cl-flet ((round-trip (id)
                (agent-workspace-test-flow-prompt--bd "ivy" "update" id "--claim")
                (agent-workspace-test-flow-prompt--follow ivy (agent-workspace--issue-prompt-to ivy id) "done")
                (should (equal (agent-workspace-test-flow-prompt--issue id)
                               '("open" nil ("flow:look-into" "review"))))
                (agent-workspace-test-flow-prompt--bd "ada" "update" id "--claim")
                (let ((told (agent-workspace--issue-prompt-to ada id)))
                  (should (string-search "- changes: back to look, to ivy, who did it: bd update" told))
                  (agent-workspace-test-flow-prompt--follow ada told "changes"))))
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Down" "--labels" "flow:look-into,incident,step:look")
      ;; Twice: as it was the round before too.
      (dotimes (_ 2)
        (round-trip "demo-1")
        (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                       '("open" "ivy" ("flow:look-into" "incident" "step:look")))))
      ;; Changed while there, and two of them.
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Slow" "--labels"
                                            "flow:look-into,investigation,step:look")
      (agent-workspace-test-flow-prompt--bd "sam" "update" "demo-2" "--remove-label" "investigation"
                                            "--add-label" "incident" "--add-label" "outage")
      (round-trip "demo-2")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-2")
                     '("open" "ivy" ("flow:look-into" "incident" "outage" "step:look")))))
    ;; Filed at the review: it was never at look.
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Late" "--labels" "flow:look-into,review")
    (let ((changes (agent-workspace-test-flow-prompt--line (agent-workspace--issue-prompt-to ada "demo-3") "changes")))
      (should (string-search "its label the one that fits of investigation, incident, outage" changes))
      (should (string-search "--add-label investigation --add-label step:look" changes)))))

(ert-deftest agent-workspace-flow-prompt/the-labels-to-pick-from ()
  "Handed on to a role of several labels, or filed in a flow at its step:
all of them told, the command with the first."
  (agent-workspace-test-flow-prompt-several
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Down" "--labels" "flow:look-into,review")
    (let* ((told (agent-workspace--issue-prompt-to ada "demo-1"))
           (ok (agent-workspace-test-flow-prompt--line told "ok"))
           (new (agent-workspace-test-flow-prompt--line told "new")))
      (should (string-search "on to again, to the investigators, its label the one that fits of investigation, \
incident, outage (the first is in the command): bd update demo-1 --remove-label review --add-label investigation" ok))
      (should (string-search "an issue at look of the flow look-into, its label the one that fits of investigation, \
incident, outage (the first is in the command). Look first" new))
      (should (string-search "--labels flow:look-into,investigation,step:look" new)))))

(ert-deftest agent-workspace-flow-prompt/one-label-no-pick ()
  "Roles of one label: nothing of picking, in any flow's words."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Alert" "--labels" "flow:alert,investigation")
    (let ((ivy (agent-workspace-test-flow-prompt--agent project "ivy" "investigator")))
      (dolist (told (list (agent-workspace--issue-prompt-to ada "demo-1") (agent-workspace--issue-prompt-to ivy "demo-2")))
        (should-not (string-search "the one that fits" told)))
      (should (equal (agent-workspace-test-flow-prompt--line (agent-workspace--issue-prompt-to ada "demo-1") "changes")
                     "- changes: back to build, to ken, who did it: bd update demo-1 --remove-label review \
--remove-label step:approve --add-label build --status open --assignee ken --append-notes \"...\"")))))

;; Steps done again: an agent's, its role's one step or one of two, the
;; user's and a workflow's.
(defconst agent-workspace-test-flow-prompt--again
  '(("short" :name "short"
     :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer"
             :outcomes (("ok" . continue) ("again" rerun "review")))
            ("approve" :name "approve" :needs ("review") :role "user"
             :outcomes (("approved" . continue) ("unsure" rerun "approve")))
            ("scan" :name "scan" :needs ("approve") :workflow "scan" :outcomes (("done" . end) ("flaky" rerun "scan")))))
    ("long" :name "long"
     :jobs (("review" :name "review" :role "reviewer" :outcomes (("ok" . continue) ("again" rerun "review")))
            ("merge" :name "merge" :needs ("review") :role "reviewer" :outcomes (("done" . end) ("red" rerun "merge"))))))
  "Flows whose steps rerun themselves.")

(ert-deftest agent-workspace-flow-prompt/a-step-that-reruns-itself ()
  "Done again by the agent that has it, which keeps the issue: a note alone,
in words its history counts a round by; never an update of nothing."
  (agent-workspace-test-flow-prompt agent-workspace-test-flow-prompt--again
    (agent-workspace-test-flow-prompt--built "flow:short,build")
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Long" "--labels" "flow:long,review,step:review")
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-2" "--claim")
    (dolist (case '(("demo-1" "again" "review") ("demo-2" "again" "review")))
      (pcase-let* ((`(,id ,outcome ,job) case)
                   (told (agent-workspace--issue-prompt-to ada id))
                   (before (agent-workspace-test-flow-prompt--issue id)))
        (should (string-search (format "\n- %s: back to %s, which you do again, the issue still yours, \
the note's first words kept (they count the new round): \
bd update %s --append-notes \"Again at %s: ...\"" outcome job id job)
                               told))
        ;; Every command changes something.
        (should-not (string-match-p "bd update [^ \n]+\\(?:\n\\|\\'\\)" told))
        (dotimes (_ 2)
          (agent-workspace-test-flow-prompt--follow ada told outcome))
        (should (equal (agent-workspace-test-flow-prompt--issue id) before))
        (let* ((issue (agent-workspace--issue (car (agent-workspace--flow-bd project nil "show" id "--json"))))
               (at (agent-workspace-issue-flow
                    project issue :events (agent-workspace--flow-bd project nil "history" id "--events" "--json"))))
          (should (equal (plist-get at :round) 3))
          (should (eq (plist-get at :state) 'working)))))
    ;; The steps after, while it keeps the issue: the user's, a workflow's.
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "\n- unsure: back to approve, which you ask the user again, the issue still yours, \
the note's first words kept (they count the new round): \
bd update demo-1 --append-notes \"Again at approve: ...\"" told)))
    (should (string-search "\n- red: back to merge, which you do again" (agent-workspace--issue-prompt-to ada "demo-2")))
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Scan" "--labels" "flow:short,step:scan")
    (should (string-search "\n- flaky: back to scan, which the user runs again, the issue still yours, \
the note's first words kept (they count the new round): \
bd update demo-3 --append-notes \"Again at scan: ...\"" (agent-workspace--issue-prompt-to ada "demo-3")))))

(ert-deftest agent-workspace-flow-prompt/done-again-agents-may-not-talk ()
  "Nothing handed on: the step is still the agent's to do again."
  (agent-workspace-test-flow-prompt agent-workspace-test-flow-prompt--again
    (agent-workspace-test-flow-prompt--built "flow:short,build")
    (let ((agent-workspace-agents-talk nil))
      (should (string-search "\n- again: back to review, which you do again" (agent-workspace--issue-prompt-to ada "demo-1"))))))

(provide 'agent-workspace-flow-prompt-tests)

;;; agent-workspace-flow-prompt-tests.el ends here
