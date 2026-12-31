;;; agent-workspace-flow-prompt-tests.el --- Tests for Agent workspace: flow prompt  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-prompt.el: an agent told, with its issue, its step in
;; the issue's flow and each outcome's command (agent-workspace finish), no
;; label named; the steps after it while it keeps the issue; sent back to any
;; of the step's role; another flow's issue;
;; the same given by the user as by the coordinator; without a flow, nothing.
;; Issues and histories on the stand-in bd, the commands told run on it, as
;; the script's payload has them (request-finish.el).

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
  "The finish command TOLD gives for OUTCOME, as arguments, or nil.
Its issue's id first."
  (when (string-match (format "^- %s: .*agent-workspace finish \\(.*\\)$" (regexp-quote outcome)) told)
    (split-string-and-unquote (match-string 1 told))))

(defun agent-workspace-test-flow-prompt--follow (agent told outcome)
  "AGENT runs the command TOLD gives for OUTCOME: its reply."
  (let* ((command (agent-workspace-test-flow-prompt--command told outcome))
         (options (cdr command))
         (reply nil)
         (process-environment
          (cons (format-time-string "STAND_IN_BD_NOW=%FT%TZ"
                                    (+ (float-time (date-to-time "2026-12-24T09:00:00Z"))
                                       (* 60 (cl-incf agent-workspace-test-flow-prompt--minute)))
                                    t)
                process-environment)))
    (should command)
    (agent-workspace-finish agent (cadr (member "--outcome" options)) (lambda (got) (setq reply got))
                            :id (car command) :notes (cadr (member "--notes" options))
                            :to (cadr (member "--to" options)))
    (should (agent-workspace-test-wait-for (lambda () reply)))
    (should (eq (plist-get reply :ok) t))
    reply))

(defun agent-workspace-test-flow-prompt--issue (id)
  "Issue ID now: its status, its assignee, its labels sorted."
  (let ((issue (car (json-parse-string (with-output-to-string
                                         (with-current-buffer standard-output
                                           (call-process "bd" nil t nil "show" id "--json")))
                                       :object-type 'alist :array-type 'list))))
    (list (alist-get 'status issue) (alist-get 'assignee issue) (sort (copy-sequence (alist-get 'labels issue)) #'string<))))

(defun agent-workspace-test-flow-prompt--built (labels &optional step)
  "Issue demo-1 of LABELS, filed, built by ken, handed to the reviewers.
Taken by ada.  STEP: that step: label too, \"step:publish\"."
  (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" labels)
  (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--claim")
  (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--remove-label" "build" "--add-label"
                                        (if step (concat "review," step) "review") "--status" "open" "--assignee" "")
  (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim"))

(defun agent-workspace-test-flow-prompt--line (told outcome)
  "TOLD's line of OUTCOME."
  (and (string-match (format "^- %s: .*$" (regexp-quote outcome)) told) (match-string 0 told)))

;; ====== TESTS ======

(defun agent-workspace-test-flow-prompt--no-labels (told)
  "TOLD names no label, status or assignee to change, nor bd to do it with."
  (should-not (string-match-p "--\\(?:add\\|remove\\)-label\\|--status\\|--assignee\\|--labels\\|bd \\(?:update\\|close\\|dep\\)" told)))

(ert-deftest agent-workspace-flow-prompt/a-reviewer-s-steps ()
  "The ticket's reviewer: review, its outcomes each with its command, no
label named; the user's approve isn't its step: the issue waits there,
nobody's; then publish. The commands followed move the issue."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1" "Lexer")))
      (should (string-prefix-p "Work on demo-1: Lexer\n\nIt's in the flow ticket, at its step review (a guess:" told))
      (should (string-search "\n\nreview, your step now:\n- done: on to approve, the user's step: it waits there for them, \
no longer yours, when this step's work is done: " told))
      (should (string-search (concat (agent-workspace--shell-quote agent-workspace-command)
                                     " finish demo-1 --outcome done --notes \"...\"\n")
                             told))
      (should (string-search "\n\nAt any step:\n- hand-back: when you can't go on with it" told))
      (agent-workspace-test-flow-prompt--no-labels told)
      ;; Not the steps it doesn't get to.
      (dolist (step '("build" "approve" "publish" "ready"))
        (should-not (string-search (concat "\n\n" step) told)))
      (agent-workspace-test-flow-prompt--follow ada told "done"))
    (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                   '("blocked" nil ("flow:ticket" "review" "step:approve"))))
    ;; The user's x, then given at publish: no guess.
    (agent-workspace-test-flow-prompt--bd "sam" "update" "demo-1" "--remove-label" "step:approve" "--add-label" "step:publish"
                                          "--status" "open")
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim")
    (let ((then (agent-workspace--issue-prompt-to ada "demo-1" "Lexer")))
      (should (string-search "at its step publish. " then))
      (should (string-search "\n\npublish, your step now:\n- published: " then))
      (should-not (string-search "approve" then))
      ;; Its own steps' labels gone with it.
      (agent-workspace-test-flow-prompt--follow ada then "red"))
    (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                   '("open" nil ("build" "flow:ticket"))))))

(ert-deftest agent-workspace-flow-prompt/handed-back ()
  "hand-back, at any step: in its queue again, open and nobody's."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (agent-workspace-test-flow-prompt--follow ada (agent-workspace--issue-prompt-to ada "demo-1") "hand-back")
    (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" nil ("flow:ticket" "review"))))))

(ert-deftest agent-workspace-flow-prompt/changes-to-any-builder ()
  "Changes asked: the issue is any builder's, whoever built it."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build" "step:publish")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "- red: back to build, to the builders, when build must be done again: " told))
      (should-not (string-search "who did it" told))
      (agent-workspace-test-flow-prompt--follow ada told "red")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" nil ("build" "flow:ticket")))))))

(ert-deftest agent-workspace-flow-prompt/a-step-label-not-needed ()
  "Filed with a step: label its step doesn't need: gone as it's handed on,
to a step with one of its own or without, and by the user's step too; what's
told is as without it."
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
        ;; To a step of the user's.
        (filed "demo-3" "flow:short,review,step:review" "ada")
        (filed "demo-4" "flow:short,review" "ada")
        (let ((told (agent-workspace--issue-prompt-to ada "demo-3")))
          (should (equal (string-replace "demo-3" "demo-4" told) (agent-workspace--issue-prompt-to ada "demo-4")))
          (agent-workspace-test-flow-prompt--follow ada told "ok")
          (should (equal (agent-workspace-test-flow-prompt--issue "demo-3")
                         '("blocked" nil ("flow:short" "review" "step:approve")))))))))

(ert-deftest agent-workspace-flow-prompt/a-choice-forward ()
  "The workspace change's review: ok to merge, kept, past the user's step;
ask to that one. Its builder hands on to the reviewers, open and nobody's."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Change" "--labels" "flow:workspace-change,build")
    (agent-workspace-test-flow-prompt--bd "ken" "update" "demo-1" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ken "demo-1")))
      (should (string-search "at its step build. " told))
      (should (string-search "\n\nbuild, your step now:\n- done: on to review, to the reviewers, when" told))
      (should-not (string-search "decide" told))
      (agent-workspace-test-flow-prompt--follow ken told "done")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("open" nil ("flow:workspace-change" "review" "step:review")))))
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--claim")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "\n- ok: on to merge, yours too" told))
      (should (string-search "\n- ask: on to decide, the user's step" told))
      ;; The last: no job needs it.
      (should (string-search "\n\nmerge, your step then:\n- done: when nothing is left to do: the issue is finished, and closes" told))
      (agent-workspace-test-flow-prompt--follow ada told "ok")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                     '("in_progress" "ada" ("flow:workspace-change" "review" "step:merge")))))))

(ert-deftest agent-workspace-flow-prompt/another-flow-s-issue ()
  "An outcome leading to other flows: the issues to file, or found filed,
with no label nor link, then named, one or several, each in its order."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Alert" "--labels" "flow:alert,investigation")
    (let* ((ivy (agent-workspace-test-flow-prompt--agent project "ivy" "investigator"))
           (told (agent-workspace--issue-prompt-to ivy "demo-1")))
      (let ((fix (agent-workspace-test-flow-prompt--line told "fix")))
        (should (string-search "when it goes on as an issue at open of the flow ticket. Look first for one filed already \
(linked to demo-1, or bd list --label flow:ticket)" fix))
        (should (string-search "no label of a role, a flow or a step, nor a link to demo-1" fix))
        (should (string-search "(several filed: a --filed for each)" fix))
        (should (string-suffix-p " finish demo-1 --outcome fix --filed NEW-ID --notes \"...\"" fix)))
      (let ((both (agent-workspace-test-flow-prompt--line told "both")))
        (should (string-search "an issue at open of the flow ticket and an issue at reproduce of the flow verify" both))
        (should (string-search "(a --filed for each, in that order)" both))
        (should (string-suffix-p " --outcome both --filed NEW-ID-1 --filed NEW-ID-2 --notes \"...\"" both)))
      (should (string-search "the issue is finished, and closes" (agent-workspace-test-flow-prompt--line told "nothing")))
      (agent-workspace-test-flow-prompt--no-labels told))))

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
      (should (string-search "on to scan, to the workflow scan, which no agent takes, when" told))
      (should (string-search "waits at scan for the workflow scan, which no agent takes, and end"
                             (plist-get (agent-workspace-test-flow-prompt--follow ken told "done") :next)))
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-2") '("open" nil ("flow:scanned" "step:scan")))))))

(ert-deftest agent-workspace-flow-prompt/a-step-that-code-does ()
  "On to a command or a merge: nobody's, the issue open there, said; given at
one: handed back, the coordinator does it."
  (agent-workspace-test-flow-prompt
      (list agent-workspace-test-flows--shipped
            '("plain" :name "plain"
              :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
                     ("merge" :name "merge" :needs ("build") :kind merge :outcomes (("done" . continue))))))
    (agent-workspace-test-flow-prompt--built "flow:shipped,build")
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "\n- approved: on to publish, to the command scripts/publish.sh, which the coordinator runs, when this step's \
work is done: " told))
      (agent-workspace-test-flow-prompt--follow ada told "approved")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-1") '("open" nil ("flow:shipped" "step:publish")))))
    (let ((told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "\n\npublish, the command scripts/publish.sh, which the coordinator runs, once the issue is open and \
nobody's: do nothing of it, and hand it back: " told))
      (should-not (string-search "\n- failed: " told)))
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Plain" "--labels" "flow:plain,step:merge")
    (should (string-search "\n\nmerge, the merge, which the coordinator does, once the issue is open and nobody's: do nothing of it, \
and hand it back: " (agent-workspace--issue-prompt-to ada "demo-2")))))

(ert-deftest agent-workspace-flow-prompt/given-as-taken ()
  "Given by the user (t), or by the coordinator: the same words."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Lexer" "--labels" "flow:ticket,build")
    (let ((sent nil))
      (cl-letf (((symbol-function 'agent-workspace-send) (lambda (_agent text &rest _) (push text sent) 'sent))
                ((symbol-function 'agent-workspace--live-or-error) #'ignore)
                ((symbol-function 'agent-workspace-live-p) (lambda (_agent) t))
                ((symbol-function 'agent-workspace--needs-fresh-p) #'ignore)
                ((symbol-function 'agent-workspace--used-p) #'ignore)
                ((symbol-function 'agent-workspace--room-say) #'ignore))
        (agent-workspace-give-issue ken "demo-1" "Lexer" "task")
        (agent-workspace--start-issue-opened ken "demo-1" "Lexer"))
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
  (should-not (string-search " finish " told)))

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
              (should-not (string-match-p "bd create\\| finish " text))))
          ;; The one without errors named too, for when they answer.
          (should (string-search "reproduce of the flow verify" (funcall line "both" told)))
          (dolist (outcome '("verify" "nothing"))
            (should (funcall line outcome before))
            (should (equal (funcall line outcome told) (funcall line outcome before)))))))))

(ert-deftest agent-workspace-flow-prompt/agents-may-not-talk ()
  "`agent-workspace-agents-talk' nil: nothing handed on, each outcome that
does the user's, its command run all the same, for its notes; what it
keeps, or goes to the user, its own still."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (agent-workspace-test-flow-prompt--built "flow:ticket,build")
    (let ((agent-workspace-agents-talk nil))
      (should (string-search "- done: on to approve, the user's step: it waits"
                             (agent-workspace--issue-prompt-to ada "demo-1"))))
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-1" "--add-label" "step:publish")
    (let* ((agent-workspace-agents-talk nil)
           (told (agent-workspace--issue-prompt-to ada "demo-1")))
      (should (string-search "Hand nothing on to other agents" told))
      (should-not (string-search "the first free agent" told))
      (should (string-search "- red: back to build, the user's to hand on, not yours: to the builders, when" told))
      (should (string-search "run its command all the same" told)))))

(ert-deftest agent-workspace-flow-prompt/its-role-s-words ()
  "What a role that hands on is told as its session starts: that a flow comes
first, only in a project with flows; else the same text as without them."
  (agent-workspace-test-flow-prompt agent-workspace-test-flows--data
    (cl-letf (((symbol-function 'agent-workspace-role)
               (lambda (agent) (cdr (assoc (agent-workspace-agent-role agent) agent-workspace-test-flows--roles))))
              ((symbol-function 'agent-workspace--project-role)
               (lambda (_project name) (cdr (assoc name agent-workspace-test-flows--roles))))
              ;; Its checkout's path may say "flow".
              (agent-workspace-command "agent-workspace"))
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

(ert-deftest agent-workspace-flow-prompt/sent-back-with-the-label-it-had ()
  "Sent back to a role of several labels: with the one it had there, or
those, as they were last. Its history not saying: the first."
  (agent-workspace-test-flow-prompt-several
    (cl-flet ((round-trip (id)
                (agent-workspace-test-flow-prompt--bd "ivy" "update" id "--claim")
                (agent-workspace-test-flow-prompt--follow ivy (agent-workspace--issue-prompt-to ivy id) "done")
                (should (equal (agent-workspace-test-flow-prompt--issue id)
                               '("open" nil ("flow:look-into" "review"))))
                (agent-workspace-test-flow-prompt--bd "ada" "update" id "--claim")
                (let ((told (agent-workspace--issue-prompt-to ada id)))
                  (should (string-search "- changes: back to look, to the investigators, when" told))
                  (agent-workspace-test-flow-prompt--follow ada told "changes"))))
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Down" "--labels" "flow:look-into,incident,step:look")
      ;; Twice: as it was the round before too.
      (dotimes (_ 2)
        (round-trip "demo-1")
        (should (equal (agent-workspace-test-flow-prompt--issue "demo-1")
                       '("open" nil ("flow:look-into" "incident" "step:look")))))
      ;; Changed while there, and two of them.
      (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Slow" "--labels"
                                            "flow:look-into,investigation,step:look")
      (agent-workspace-test-flow-prompt--bd "sam" "update" "demo-2" "--remove-label" "investigation"
                                            "--add-label" "incident" "--add-label" "outage")
      (round-trip "demo-2")
      (should (equal (agent-workspace-test-flow-prompt--issue "demo-2")
                     '("open" nil ("flow:look-into" "incident" "outage" "step:look")))))
    ;; Filed at the review: it was never at look.
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Late" "--labels" "flow:look-into,review")
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-3" "--claim")
    (agent-workspace-test-flow-prompt--follow ada (agent-workspace--issue-prompt-to ada "demo-3") "changes")
    (should (equal (agent-workspace-test-flow-prompt--issue "demo-3")
                   '("open" nil ("flow:look-into" "investigation" "step:look"))))))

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
  "Done again by the agent that has it, which keeps the issue, in words its
history counts a round by."
  (agent-workspace-test-flow-prompt agent-workspace-test-flow-prompt--again
    (agent-workspace-test-flow-prompt--built "flow:short,build")
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Long" "--labels" "flow:long,review,step:review")
    (agent-workspace-test-flow-prompt--bd "ada" "update" "demo-2" "--claim")
    (dolist (case '(("demo-1" "again" "review") ("demo-2" "again" "review")))
      (pcase-let* ((`(,id ,outcome ,job) case)
                   (told (agent-workspace--issue-prompt-to ada id))
                   (before (agent-workspace-test-flow-prompt--issue id)))
        (should (string-search (format "\n- %s: back to %s, which you do again, the issue still yours, when" outcome job) told))
        (dotimes (_ 2)
          (agent-workspace-test-flow-prompt--follow ada told outcome))
        (should (equal (agent-workspace-test-flow-prompt--issue id) before))
        (let* ((issue (agent-workspace--issue (car (agent-workspace--flow-bd project nil "show" id "--json"))))
               (at (agent-workspace-issue-flow
                    project issue :events (agent-workspace--flow-bd project nil "history" id "--events" "--json"))))
          (should (equal (plist-get at :round) 3))
          (should (eq (plist-get at :state) 'working)))))
    (should (string-search "\n- red: back to merge, which you do again" (agent-workspace--issue-prompt-to ada "demo-2")))
    ;; Held at the user's step, or at a workflow's.
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Approve" "--labels" "flow:short,step:approve")
    (should (string-search "\n- unsure: back to approve, which you ask the user again, the issue still yours"
                           (agent-workspace--issue-prompt-to ada "demo-3")))
    (agent-workspace-test-flow-prompt--bd "sam" "create" "--title" "Scan" "--labels" "flow:short,step:scan")
    (should (string-search "\n- flaky: back to scan, which the user runs again, the issue still yours"
                           (agent-workspace--issue-prompt-to ada "demo-4")))))

(ert-deftest agent-workspace-flow-prompt/done-again-agents-may-not-talk ()
  "Nothing handed on: the step is still the agent's to do again."
  (agent-workspace-test-flow-prompt agent-workspace-test-flow-prompt--again
    (agent-workspace-test-flow-prompt--built "flow:short,build")
    (let ((agent-workspace-agents-talk nil))
      (should (string-search "\n- again: back to review, which you do again" (agent-workspace--issue-prompt-to ada "demo-1"))))))

(provide 'agent-workspace-flow-prompt-tests)

;;; agent-workspace-flow-prompt-tests.el ends here
