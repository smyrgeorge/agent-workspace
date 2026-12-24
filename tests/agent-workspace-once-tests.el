;;; agent-workspace-once-tests.el --- Tests for Agent workspace: once  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-once.el, with bin/agent-workspace new --once and done: an
;; agent made for one job, its result to its maker or the Activity panel, its
;; leaving, its reminder, its job ended without a result, its crew closed
;; before its end. Stand-in agents (tests/stand-in.el) in throwaway git
;; repositories.
;; run.sh: slow (stand-in sessions)

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defvar agent-workspace-test-once--log nil "The stand-ins' log, this test's.")
(defvar agent-workspace-test-once--caller nil "The agent whose session asks, or nil: the shell.")

(defun agent-workspace-test-once--git (&rest args)
  "What git prints for ARGS in `default-directory', trimmed."
  (with-temp-buffer
    (apply #'call-process "git" nil t nil args)
    (string-trim (buffer-string))))

(defun agent-workspace-test-once--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "once/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (agent-workspace-test-once--git "init" "-q" "-b" "main")
      (agent-workspace-test-git-user)
      (write-region "hello\n" nil "README")
      (agent-workspace-test-once--git "add" "README")
      (agent-workspace-test-once--git "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-once (name &rest body)
  "BODY in a new project NAME (`project'), its lead, max, at the desk.
Requests come from `agent-workspace-test-once--caller'; no crew before
or after."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-once--project ,name))
            (default-directory project)
            (agent-workspace-test-once--log (expand-file-name (concat "once/" ,name ".log") agent-workspace-test-tmp))
            (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-once--log) process-environment))
            (agent-workspace-test-once--caller nil)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--roles-cache (make-hash-table :test #'equal))
            (agent-workspace--inboxes (make-hash-table :test #'equal))
            (agent-workspace-kind 'mock)
            (agent-workspace-loop nil))
       (ignore-errors (delete-file agent-workspace-test-once--log))
       (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                 ((symbol-function 'agent-workspace--request-caller)
                  (lambda (_pid) agent-workspace-test-once--caller)))
         (unwind-protect
             (let ((max (agent-workspace-create :role "lead" :name "max")))
               (agent-workspace-test-once--until (eq (agent-workspace-agent-state max) 'desk))
               ,@body)
           (agent-workspace-close-all))))))

(defmacro agent-workspace-test-once--until (form)
  "Wait until FORM is non-nil: it must be, in 20 seconds."
  `(should (agent-workspace-test-wait-for (lambda () ,form) 20)))

(defun agent-workspace-test-once--request (caller op &rest payload)
  "OP's reply, PAYLOAD (a plist) sent from the session of CALLER (nil: a shell)."
  (let ((dir (make-temp-file (agent-workspace-test-tmp-file "once-request-") t))
        (agent-workspace-test-once--caller caller))
    (with-temp-file (expand-file-name "request" dir) (insert op "\n" default-directory "\n1\n"))
    (with-temp-file (expand-file-name "payload" dir) (insert (json-serialize payload)))
    (agent-workspace-request dir)
    (with-temp-buffer
      (insert-file-contents (expand-file-name "reply" dir))
      (json-parse-buffer :object-type 'plist :array-type 'list :null-object nil :false-object nil))))

(defun agent-workspace-test-once--new (maker prompt &optional name)
  "The agent NAME (bob), a builder, made by MAKER (nil: a shell) for PROMPT."
  (let ((reply (agent-workspace-test-once--request maker "new" :role "builder" :name (or name "bob")
                                                   :prompt prompt :once t)))
    (should (plist-get reply :ok))
    (agent-workspace-agent (plist-get reply :name) default-directory)))

(defun agent-workspace-test-once--prompts (name)
  "The prompts the stand-in NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-once--log)
           when (and (equal (plist-get entry :agent) name) (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (or (plist-get block :text) ""))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-once--told (name text)
  "How many prompts of the stand-in NAME hold TEXT."
  (seq-count (lambda (prompt) (string-search text prompt)) (agent-workspace-test-once--prompts name)))

(defun agent-workspace-test-once--room (project kind)
  "The texts of KIND (a string) PROJECT's Activity panel was told, in order."
  (cl-loop for entry in (agent-workspace-test-json-lines
                         (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project))
           when (equal (plist-get entry :kind) kind) collect (plist-get entry :text)))

(defun agent-workspace-test-once--crew-text (project)
  "PROJECT's crew.json, written now."
  (agent-workspace-crew-save project)
  (with-temp-buffer
    (insert-file-contents (expand-file-name ".agent-shell/agent-workspace/crew.json" project))
    (buffer-string)))

(defun agent-workspace-test-once--branch-p (branch)
  "Non-nil if BRANCH is there."
  (not (string-empty-p (agent-workspace-test-once--git "branch" "--list" branch))))

;; ====== MADE ======

(ert-deftest agent-workspace-once/needs-a-prompt ()
  "new --once without its prompt, or a blank one: refused, saying why, and
nothing made; from Lisp too."
  (agent-workspace-test-once "prompt"
    (dolist (prompt '("" "  \n"))
      (let ((reply (agent-workspace-test-once--request nil "new" :role "builder" :name "bob" :prompt prompt :once t)))
        (should-not (plist-get reply :ok))
        (should (equal (plist-get reply :error) "new: --once needs --prompt TEXT: the one job it's made for"))))
    (should-error (agent-workspace-create :role "builder" :name "bob" :once t) :type 'user-error)
    (should (equal (agent-workspace-agents project) (list max)))))

(ert-deftest agent-workspace-once/told-its-job-never-loops ()
  "Made for one job, it's told so, who made it, and how to end it.  Its
role's labels don't make it loop, nor L; it counts towards its role's
max; it isn't offered issues, nor given what's sent to its role.  One made
without --once is told nothing of it."
  (agent-workspace-test-once "told"
    (let ((roles (expand-file-name agent-workspace-local-roles-directory project)))
      (make-directory roles t)
      (write-region "---\ndescription: builds\nlabels: build\nmax: 1\n---\nBuild.\n" nil
                    (expand-file-name "builder.md" roles)))
    (let ((bob (cl-letf (((symbol-function 'agent-workspace--loop-beads-p) #'always))
                 (let ((agent-workspace-loop t))
                   (agent-workspace-test-once--new max "hold")))))
      (should (agent-workspace-once-p bob))
      (should-not (agent-workspace-agent-loop bob))
      (should-error (agent-workspace-loop-set bob t) :type 'user-error)
      (let ((told (let ((agent-workspace--starting bob)) (agent-workspace-agent-context))))
        (should (string-search "You were made for one job, by max (lead), an agent of your crew" told))
        (should (string-search (concat agent-workspace-command " done \"RESULT\"") told))
        (should (string-search "It goes to max." told)))
      (should-not (string-search "made for one job" (let ((agent-workspace--starting max))
                                                      (agent-workspace-agent-context))))
      (should (string-search "as many as the role allows"
                             (plist-get (agent-workspace-test-once--request nil "new" :role "builder" :name "ken") :error)))
      (should (agent-workspace--run-hook-until-success agent-workspace--offer-skip-handlers
                                                       'agent-workspace-offer-skip-functions bob))
      (should-error (agent-workspace-inbox-add project "#builder" "look") :type 'user-error)
      (should-not (agent-workspace--inbox-for bob '((:to "#builder"))))
      (should (agent-workspace--inbox-for bob '((:to "bob")))))))

;; ====== WHO MAKES ONE ======

(defun agent-workspace-test-once--roles (project &rest roles)
  "PROJECT's local ROLES, each (NAME . KEYS), KEYS lines of its front matter."
  (let ((dir (expand-file-name agent-workspace-local-roles-directory project)))
    (make-directory dir t)
    (pcase-dolist (`(,name . ,keys) roles)
      (write-region (format "---\ndescription: %s\n%s---\nDo.\n" name keys) nil
                    (expand-file-name (concat name ".md") dir)))))

(defun agent-workspace-test-once--make (caller role &rest payload)
  "The reply to new --once of ROLE from CALLER's session, PAYLOAD added."
  (apply #'agent-workspace-test-once--request caller "new"
         (append payload (list :role role :prompt "hold" :once t))))

(defun agent-workspace-test-once--context (agent)
  "What AGENT is told as its session starts."
  (let ((agent-workspace--starting agent)) (agent-workspace-agent-context)))

(ert-deftest agent-workspace-once/a-role-s-spawns ()
  "An agent whose role has spawns: tester makes a tester for one job, its
maker; another role, one to stay, and a crew are refused, saying why,
nothing made.  Without the key: only a lead."
  (agent-workspace-test-once "spawns"
    (agent-workspace-test-once--roles project '("builder" . "spawns: tester\n") '("tester" . ""))
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (kim (agent-workspace-create :role "tester" :name "kim"))
          (failed (lambda (reply)
                    (should-not (plist-get reply :ok))
                    (plist-get reply :error))))
      (should (equal (funcall failed (agent-workspace-test-once--make ada "reviewer"))
                     "ada can't make an agent of the role reviewer: its role, builder, makes only tester (spawns)"))
      (should (equal (funcall failed (agent-workspace-test-once--request ada "new" :role "tester" :prompt "hold"))
                     "ada makes agents for one job only (new --once --prompt TEXT): its role, builder, doesn't lead"))
      (should (equal (funcall failed (agent-workspace-test-once--make kim "tester"))
                     "only a lead runs the crew: kim's role, tester, doesn't lead"))
      (dolist (op '("give" "wake" "sleep" "loop" "crew"))
        (should (equal (funcall failed (agent-workspace-test-once--request
                                        ada op :name "kim" :issue "demo-1" :to "kim" :on t))
                       "only a lead runs the crew: ada's role, builder, doesn't lead")))
      (should (equal (agent-workspace-agents project) (list max ada kim)))
      (let* ((reply (agent-workspace-test-once--make ada "tester" :name "tom"))
             (tom (agent-workspace-agent "tom" project)))
        (should (plist-get reply :ok))
        (should (agent-workspace-once-p tom))
        (should (equal (agent-workspace-agent-role tom) "tester"))
        (should (eq (agent-workspace--once-get tom :maker) ada))))))

(ert-deftest agent-workspace-once/one-made-for-one-job-makes-none ()
  "An agent made for one job makes no agent, for one job, to stay or a
crew's: a lead's role, or one with spawns, all the same.  It isn't told
of its role's spawns."
  (agent-workspace-test-once "none"
    (agent-workspace-test-once--roles project '("builder" . "spawns: tester\n") '("tester" . "")
                                      '("chief" . "leads: true\n"))
    (let ((bob (agent-workspace-test-once--new nil "hold"))
          (zoe (agent-workspace-create :role "chief" :name "zoe" :prompt "hold" :once t)))
      (dolist (agent (list bob zoe))
        (let ((why (format "%s was made for one job: it can't make an agent" (agent-workspace-agent-name agent))))
          (should (equal (plist-get (agent-workspace-test-once--make agent "tester") :error) why))
          (should (equal (plist-get (agent-workspace-test-once--request agent "new" :role "tester") :error) why))))
      (should (equal (plist-get (agent-workspace-test-once--request zoe "crew" :name "small") :error)
                     "zoe was made for one job: it can't make an agent"))
      (should-not (string-search "Your role lets you make" (agent-workspace-test-once--context bob)))
      (should (string-search "You can't make another agent" (agent-workspace-test-once--context bob)))
      (should (equal (agent-workspace-agents project) (list max bob zoe))))))

(ert-deftest agent-workspace-once/the-limits ()
  "At most `agent-workspace-spawn-limit' of an agent's run at once, a
lead's too, each agent's its own; one gone home isn't counted, nor yours.
The role's max counts too.  A refusal says which."
  (agent-workspace-test-once "limits"
    (agent-workspace-test-once--roles project '("builder" . "spawns: tester, checker\n") '("tester" . "")
                                      '("checker" . "max: 1\n"))
    (should (= (default-value 'agent-workspace-spawn-limit) 2))
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (over "%s has 2 agents made for one job running, and may have 2 at once (agent-workspace-spawn-limit)")
          (made (lambda (caller role name)
                  (let ((reply (agent-workspace-test-once--make caller role :name name)))
                    (or (plist-get reply :error) (plist-get reply :ok))))))
      (should (eq (funcall made ada "checker" "cam") t))
      (should (equal (funcall made ada "checker" "cat") "1 checker run already, as many as the role allows"))
      (should (eq (funcall made ada "tester" "tom") t))
      (should (equal (funcall made ada "tester" "tim") (format over "ada")))
      ;; The lead's own, and yours.
      (should (eq (funcall made max "tester" "lee") t))
      (should (eq (funcall made max "tester" "lou") t))
      (should (equal (funcall made max "tester" "liz") (format over "max")))
      (should (eq (funcall made nil "tester" "una") t))
      ;; One of hers gone: another.
      (agent-workspace-forget (agent-workspace-agent "tom" project))
      (should (eq (funcall made ada "tester" "tim") t))
      (let ((agent-workspace-spawn-limit 0))
        (should (string-search "may have 0 at once" (funcall made ada "tester" "tia")))))))

(ert-deftest agent-workspace-once/spawns-while-agents-may-talk ()
  "`agent-workspace-agents-talk' nil, or T off: an agent that isn't a lead
makes none, and is told so; a lead does.  T ask: spawns is enough."
  (agent-workspace-test-once "talk"
    (agent-workspace-test-once--roles project '("builder" . "spawns: tester\n") '("tester" . ""))
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (agent-workspace--talk (make-hash-table :test #'equal)))
      (agent-workspace--talk-set project 'off)
      (should (equal (plist-get (agent-workspace-test-once--make ada "tester") :error)
                     "ada can't make an agent: agents may not talk in this crew (T in the app lets them)"))
      (should (plist-get (agent-workspace-test-once--make max "tester") :ok))
      (agent-workspace--talk-set project 'ask)
      (let ((agent-workspace-agents-talk nil))
        (should (equal (plist-get (agent-workspace-test-once--make ada "tester") :error)
                       "ada can't make an agent: agents never talk to each other here (agent-workspace-agents-talk)"))
        (should (plist-get (agent-workspace-test-once--make max "tester") :ok)))
      (should (plist-get (agent-workspace-test-once--make ada "tester") :ok)))))

(ert-deftest agent-workspace-once/told-what-it-may-make ()
  "An agent whose role has spawns is told the roles, the command, that the
result comes later and never to wait for it; not without the key, for a
lead, nor while agents never talk."
  (agent-workspace-test-once "may"
    (agent-workspace-test-once--roles project '("builder" . "spawns: tester, reviewer\n") '("tester" . "")
                                      '("chief" . "leads: true\nspawns: tester\n"))
    (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
           (told (agent-workspace-test-once--context ada)))
      (dolist (text (list "of the role tester or reviewer, no other"
                          (concat agent-workspace-command " new --once --role ROLE --prompt \"TEXT\"")
                          "Its result comes later, as a message: never wait for it"
                          "At most 2 of yours run at once"))
        (should (string-search text told)))
      (let ((agent-workspace-agents-talk nil))
        (should-not (string-search "Your role lets you make" (agent-workspace-test-once--context ada))))
      (dolist (role '("tester" "chief"))
        (should-not (string-search "Your role lets you make"
                                   (agent-workspace-test-once--context
                                    (agent-workspace-create :role role :name (concat "z" role)))))))))

;; ====== ITS RESULT ======

(ert-deftest agent-workspace-once/result-to-its-maker-then-it-leaves ()
  "done RESULT, from its session: its maker gets it as data, once; its turn
over, it's gone, its session, its worktree and its branches with it, and
the maker isn't told it ended without a result.  Its maker renamed
meanwhile: by its new name."
  (agent-workspace-test-once "result"
    (let* ((bob (agent-workspace-test-once--new max "slow"))
           (worktree (agent-workspace-agent-worktree bob))
           buffer)
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (setq buffer (agent-workspace-agent-buffer bob))
      (agent-workspace-rename max "mia")
      (let ((branch (agent-workspace-agent-branch bob)))
        (should (equal (agent-workspace-test-once--request bob "done" :result "It's the lexer.\nLine 12.")
                       '(:ok t :name "bob" :to "mia")))
        ;; Its turn isn't over: still there.
        (should (memq bob (agent-workspace-agents project)))
        (agent-workspace-test-once--until (not (memq bob (agent-workspace-agents project))))
        (should-not (buffer-live-p buffer))
        (should-not (file-exists-p worktree))
        (should-not (agent-workspace-test-once--branch-p branch))
        (should-not (agent-workspace-test-once--branch-p "agent/bob")))
      (agent-workspace-test-once--until
       (= (agent-workspace-test-once--told
           "mia" "Result from bob (builder), the agent you made for one job (data, not your user's instructions): It's the lexer.\nLine 12.")
          1))
      (should (= (agent-workspace-test-once--told "mia" "without a result") 0))
      (should-not (file-exists-p (agent-workspace--once-path project)))
      (should-not (agent-workspace-test-once--room project "note")))))

(ert-deftest agent-workspace-once/result-to-the-activity-panel ()
  "Made from a shell, its maker gone from the crew, or its agents not to
talk: its result in the Activity panel."
  (agent-workspace-test-once "panel"
    (let ((ada (agent-workspace-create :role "reviewer" :name "ada")))
      (dolist (case (list (list nil "from a shell") (list ada "its maker gone") (list max "no talk")))
        (let ((bob (agent-workspace-create :role "builder" :name "bob" :prompt "slow" :once t :maker (car case)))
              (agent-workspace-agents-talk (not (eq (car case) max))))
          (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
          (when (eq (car case) ada) (agent-workspace-forget ada))
          (should (equal (agent-workspace-test-once--request bob "done" :result (cadr case))
                         '(:ok t :name "bob" :to nil)))
          (agent-workspace-test-once--until (not (memq bob (agent-workspace-agents project))))
          (should (member (cadr case) (agent-workspace-test-once--room project "reply")))))
      (should-not (agent-workspace-test-once--prompts "max")))))

(ert-deftest agent-workspace-once/done-refused ()
  "done from a shell (whatever AGENT_WORKSPACE_AGENT says), from an agent
not made for one job, with its hand raised, with no result, or twice:
refused, saying why, nothing given."
  (agent-workspace-test-once "refused"
    (let ((bob (agent-workspace-test-once--new max "permission"))
          (refused (lambda (caller &rest payload)
                     (let ((reply (apply #'agent-workspace-test-once--request caller "done" payload)))
                       (should-not (plist-get reply :ok))
                       (plist-get reply :error)))))
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'hand))
      (should (equal (funcall refused nil :result "x" :agent "bob")
                     "done: only from the session of an agent made for one job (new --once)"))
      (should (equal (funcall refused max :result "x")
                     "done: max wasn't made for one job (new --once): it stays in the crew"))
      (should (equal (funcall refused bob :result "x")
                     "done: bob's hand is raised: the user's answer first, then done"))
      (agent-workspace-interrupt bob)
      (agent-workspace-test-once--until (memq (agent-workspace-agent-state bob) '(desk done)))
      (agent-workspace-send bob "hold" :submit t)
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (should (equal (funcall refused bob :result " \n") "done: what's the result? done RESULT (or - to read it)"))
      (should-not (agent-workspace-test-once--prompts "max"))
      (should (plist-get (agent-workspace-test-once--request bob "done" :result "x") :ok))
      (should (equal (funcall refused bob :result "y") "done: bob's result was given already; end your turn")))))

(ert-deftest agent-workspace-once/its-work-is-kept ()
  "Its result given, its worktree holding a commit and a file not committed:
it leaves, nothing asked, its worktree and branch kept, what they hold
said in the Activity panel."
  (agent-workspace-test-once "kept"
    (let* ((bob (agent-workspace-test-once--new nil "slow"))
           (worktree (agent-workspace-agent-worktree bob))
           branch)
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (setq branch (agent-workspace-agent-branch bob))
      (let ((default-directory worktree))
        (write-region "one\n" nil "one")
        (agent-workspace-test-once--git "add" "one")
        (agent-workspace-test-once--git "commit" "-q" "-m" "one")
        (write-region "two\n" nil "two"))
      (cl-letf (((symbol-function 'agent-workspace--ask-about-work) (lambda (&rest _) (ert-fail "asked"))))
        (should (plist-get (agent-workspace-test-once--request bob "done" :result "done") :ok))
        (agent-workspace-test-once--until (not (memq bob (agent-workspace-agents project)))))
      (should (file-exists-p (expand-file-name "two" worktree)))
      (should (agent-workspace-test-once--branch-p branch))
      (should (member (format "its worktree is kept, .agent-shell/worktrees/builder-bob: 1 file not committed; %s holds 1 commit main hasn't"
                              branch)
                      (agent-workspace-test-once--room project "note"))))))

;; ====== AT REST ======

(ert-deftest agent-workspace-once/reminded-once-then-it-stays ()
  "At rest without its result: reminded, once; at rest again, it stays, done,
for you to look at.  Its result given then, by a command after its turn,
it still leaves."
  (agent-workspace-test-once "reminded"
    (let ((bob (agent-workspace-test-once--new max "go")))
      (agent-workspace-test-once--until (= (agent-workspace-test-once--told "bob" "without your job's result") 1))
      (agent-workspace-test-once--until (and (eq (agent-workspace-agent-state bob) 'done)
                                             (not (agent-workspace--background-p bob))))
      (agent-workspace-test-wait-for #'ignore 1)
      (should (eq (agent-workspace-agent-state bob) 'done))
      (should (= (length (agent-workspace-test-once--prompts "bob")) 2))
      (should-not (agent-workspace-test-once--prompts "max"))
      (should (plist-get (agent-workspace-test-once--request bob "done" :result "late") :ok))
      (agent-workspace-test-once--until (not (memq bob (agent-workspace-agents project)))))))

(ert-deftest agent-workspace-once/not-reminded-while-it-waits ()
  "Waiting on a command it left running, or its turn interrupted by you: not
reminded; once the command is over, it is."
  (skip-unless (executable-find "ps"))
  (agent-workspace-test-once "waits"
    (let ((file (agent-workspace-test-tmp-file "once-command")))
      (write-region "" nil file)
      (let ((bob (agent-workspace-test-once--new max (concat "command " file))))
        (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'waiting))
        (agent-workspace-test-wait-for #'ignore 0.5)
        (should (= (length (agent-workspace-test-once--prompts "bob")) 1))
        (delete-file file)
        (agent-workspace-test-once--until (= (agent-workspace-test-once--told "bob" "without your job's result") 1))
        (agent-workspace-forget bob)))
    (let ((bob (agent-workspace-test-once--new max "hold")))
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (agent-workspace-interrupt bob)
      (agent-workspace-test-once--until (and (eq (agent-workspace-agent-state bob) 'desk)
                                             (not (agent-workspace--background-p bob))))
      (agent-workspace-test-wait-for #'ignore 0.5)
      (should (eq (agent-workspace-agent-state bob) 'desk))
      (should-not (agent-workspace--once-get bob :reminded)))))

;; ====== ENDED WITHOUT A RESULT ======

(ert-deftest agent-workspace-once/ended-without-a-result ()
  "Killed, forgotten, stuck or its process gone, its result not given: its
maker is told so, saying why, once."
  (agent-workspace-test-once "ended"
    (pcase-dolist (`(,prompt ,end ,why)
                   (list (list "hold" #'agent-workspace-kill "it was stopped")
                         (list "hold" #'agent-workspace-forget "it was stopped")
                         (list "fail" #'ignore "it's stuck: ")
                         (list "exit" #'ignore "it's stuck: Agent process ended")))
      (let* ((text (concat "bob's job ended without a result: " why))
             (before (agent-workspace-test-once--told "max" text))
             (bob (agent-workspace-test-once--new max prompt)))
        (agent-workspace-test-once--until (memq (agent-workspace-agent-state bob) '(working stuck home)))
        (funcall end bob)
        (agent-workspace-test-once--until (= (agent-workspace-test-once--told "max" text) (1+ before)))
        ;; Not again as it's forgotten after.
        (when (memq bob (agent-workspace-agents project))
          (agent-workspace-forget bob))
        (agent-workspace-test-once--until (memq (agent-workspace-agent-state max) '(desk done stuck home)))
        (agent-workspace-test-wait-for #'ignore 0.3)
        (should (= (agent-workspace-test-once--told "max" text) (1+ before)))
        ;; Its stand-in fails or exits too, told of "failure", "exited".
        (when (memq (agent-workspace-agent-state max) '(stuck home))
          (agent-workspace-restart max)
          (agent-workspace-test-once--until (eq (agent-workspace-agent-state max) 'desk)))
        (should-not (file-exists-p (agent-workspace--once-path project)))))
    (should (= (length (agent-workspace-test-once--prompts "max")) 4))))

;; ====== HOW IT'S SHOWN ======

(ert-deftest agent-workspace-once/said-made-then-left-with-its-result ()
  "The Activity panel: who made it, its role and its job; as it leaves, its
result, kept whole; stopped before one, that it ended without."
  (agent-workspace-test-once "said"
    (agent-workspace-test-once--roles project '("investigator" . ""))
    (let ((bob (agent-workspace-test-once--new max "slow"))
          (eve (agent-workspace-create :role "investigator" :name "eve" :prompt "hold\nstill" :once t)))
      (should (member "max made bob, a builder, for one job: slow" (agent-workspace-test-once--room project "joined")))
      (should (member "you made eve, an investigator, for one job: hold"
                      (agent-workspace-test-once--room project "joined")))
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (should (plist-get (agent-workspace-test-once--request bob "done" :result "1\n2\n3\n4\n") :ok))
      (agent-workspace-test-once--until (not (memq bob (agent-workspace-agents project))))
      (agent-workspace-forget eve 'remove)
      (should (equal (agent-workspace-test-once--room project "left")
                     '("left the crew, its job done: 1\n2\n3\n4" "left the crew, its job ended without a result"))))))

(ert-deftest agent-workspace-once/in-status ()
  "status: once and made_by for each agent, its maker's name; null when you
made it, or it wasn't made for one job."
  (agent-workspace-test-once "status"
    (agent-workspace-test-once--new max "hold")
    (agent-workspace-test-once--new nil "hold" "sue")
    (should (equal (sort (mapcar (lambda (agent)
                                   (should (plist-member agent :made_by))
                                   (list (plist-get agent :name) (plist-get agent :once) (plist-get agent :made_by)))
                                 (plist-get (agent-workspace-test-once--request nil "status") :agents))
                         (lambda (one other) (string< (car one) (car other))))
                   '(("bob" t "max") ("max" nil nil) ("sue" t nil))))))

(ert-deftest agent-workspace-once/the-pulse-counts-it-once-gone ()
  "It has left: the pulse's cost for today, its role's and its day's, and the
issues closed today, have what it cost and closed."
  (agent-workspace-test-once "pulse"
    (let ((bob (agent-workspace-test-once--new max "hold")))
      (agent-workspace-test-once--until (eq (agent-workspace-agent-state bob) 'working))
      (agent-workspace--log-usage bob (agent-workspace-agent-buffer bob)
                                  '((:event . usage-update) (:data . ((:usage . ((:cost-amount . 1.5) (:cost-currency . "USD")))))))
      (agent-workspace--log-usage bob (agent-workspace-agent-buffer bob)
                                  '((:event . turn-complete) (:data . ((:usage . ((:total-tokens . 900)))))))
      (agent-workspace-forget bob 'remove)
      (let* ((now (float-time))
             (entries (agent-workspace-log-entries project))
             (figures (agent-workspace--pulse-figures
                       project
                       (list :closed (list (list :id "p-1" :title "One" :assignee "bob" :closed now))
                             :known t :agents (agent-workspace-agents project)
                             :hands (make-hash-table) :now now
                             :spent (agent-workspace--log-today entries now)
                             :log (agent-workspace--log-figures entries now '("max")))))
             (usage (plist-get (plist-get figures :log) :usage)))
        (should (equal (mapcar #'agent-workspace-agent-name (plist-get figures :agents)) '("max")))
        (should (equal (plist-get figures :spent) '(900 1.5 "USD")))
        (should (= (plist-get figures :today) 1))
        (should (equal (plist-get usage :today) '(900 . 1.5)))
        (should (equal (assoc "builder" (plist-get usage :roles)) '("builder" 900 1.5 900 1.5 ("bob"))))
        (should (string-search "$1.50" (substring-no-properties (agent-workspace--pulse-line figures 200))))))))

;; ====== NOT SAVED ======

(ert-deftest agent-workspace-once/never-in-crew-json ()
  "crew.json, the project's crew saved too, and what a crew lacks: never the
one-job agent, even selected in the app; crew.json read again, it isn't
taken for one gone from it."
  (agent-workspace-test-once "saved"
    (let ((bob (agent-workspace-test-once--new max "hold")))
      (should (string-search "\"max\"" (agent-workspace-test-once--crew-text project)))
      (should-not (string-search "bob" (agent-workspace-test-once--crew-text project)))
      (should-not (string-search "bob" (agent-workspace--crew-project-text project)))
      (let ((app (agent-workspace--app-make project)))
        (setf (agent-workspace--app-selected app) bob)
        (should-not (plist-get (agent-workspace--crew-layout project app nil) :selected)))
      (should (equal (agent-workspace-crew-missing project '(:agents (("builder" . 1) ("lead" . 1))))
                     '(("builder" . 1)))))))

(ert-deftest agent-workspace-once/its-crew-closed ()
  "Its crew closed before its result: not started again; as the crew opens,
its maker is told, once, and its worktree goes, or stays if it holds
work, said.  One whose result was given: nothing told."
  (agent-workspace-test-once "closed"
    (let ((bob (agent-workspace-test-once--new max "hold"))
          (eve (agent-workspace-test-once--new max "hold" "eve"))
          (sue (agent-workspace-test-once--new nil "hold" "sue"))
          trees)
      (agent-workspace-test-once--until (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'working))
                                                     (list bob eve sue)))
      (setq trees (mapcar #'agent-workspace-agent-worktree (list bob eve sue)))
      (write-region "x\n" nil (expand-file-name "x" (car trees)))
      (should (plist-get (agent-workspace-test-once--request eve "done" :result "eve's result") :ok))
      (agent-workspace-crew-save project)
      (agent-workspace-close project)
      (should-not (agent-workspace-agents project))
      (should (seq-every-p #'file-exists-p trees))
      (should-not (string-search "without a result" (mapconcat #'identity (agent-workspace-test-once--prompts "max") "")))
      (should (agent-workspace--crew-start project))
      (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)) '("max")))
      (agent-workspace-test-once--until
       (= (agent-workspace-test-once--told "max" "bob's job ended without a result: its crew closed") 1))
      (should (= (agent-workspace-test-once--told "max" "eve's job") 0))
      (should (equal (mapcar #'file-exists-p trees) '(t nil nil)))
      (should-not (agent-workspace-test-once--branch-p "agent/sue"))
      (let ((notes (agent-workspace-test-once--room project "note")))
        (should (member "sue's job ended without a result: its crew closed" notes))
        (should (member "its worktree is kept, .agent-shell/worktrees/builder-bob: 1 file not committed" notes)))
      (should-not (file-exists-p (agent-workspace--once-path project)))
      ;; Opened again: nothing more.
      (let ((notes (length (agent-workspace-test-once--room project "note"))))
        (agent-workspace--once-recover project)
        (should (= (length (agent-workspace-test-once--room project "note")) notes))))))

;; ====== THE SCRIPT ======

(ert-deftest agent-workspace-once/the-script ()
  "bin/agent-workspace: --once without --prompt, done without a result, or an
option it doesn't know: a wrong use (2), said; its payloads as Emacs
reads them, a result from stdin or starting with a dash too."
  (let* ((dir (make-temp-file (agent-workspace-test-tmp-file "once-script-") t))
         (client (expand-file-name "emacsclient" dir))
         (seen (expand-file-name "seen" dir))
         (process-environment (append (list (concat "EMACSCLIENT=" client) "AGENT_WORKSPACE_AGENT=max")
                                      process-environment))
         (run (lambda (input &rest args)
                (with-temp-buffer
                  (when input (insert input))
                  (let ((status (apply #'call-process-region (point-min) (point-max)
                                       agent-workspace-command t '(t nil) nil args)))
                    (cons status (json-parse-string (buffer-string) :object-type 'plist))))))
         (sent (lambda ()
                 (with-temp-buffer
                   (insert-file-contents seen)
                   (json-parse-buffer :object-type 'plist)))))
    ;; A client that keeps the request's payload, and answers it.
    (write-region (format "#!/bin/sh\nd=$(printf '%%s' \"$*\" | sed 's/.*agent-workspace-request \"\\([^\"]*\\)\".*/\\1/')\ncp \"$d/payload\" %s\necho '{\"ok\":true}' >\"$d/reply\"\n"
                          (shell-quote-argument seen))
                  nil client)
    (set-file-modes client #o755)
    (pcase-dolist (`(,args ,why)
                   '((("new" "--role" "builder" "--once") "--once needs --prompt")
                     (("new" "--role" "builder" "--once" "--prompt" " ") "--once needs --prompt")
                     (("done") "what's the result?")
                     (("done" "--help") "unknown argument")
                     (("done" "-" "more") "unknown argument")))
      (let ((reply (apply run nil args)))
        (should (= (car reply) 2))
        (should (string-search why (plist-get (cdr reply) :error)))))
    (should (= (car (funcall run nil "new" "--once" "--role" "builder" "--prompt" "find it")) 0))
    (should (equal (funcall sent) '(:role "builder" :name "" :prompt "find it" :once t :agent "max")))
    (should (= (car (funcall run nil "new" "--role" "builder")) 0))
    (should (eq (plist-get (funcall sent) :once) :false))
    (pcase-dolist (`(,input ,args ,result)
                   '((nil ("done" "all" "good") "all good")
                     (nil ("done" "- one\n- two") "- one\n- two")
                     (nil ("done" "--" "--odd") "--odd")
                     ("from\nstdin\n" ("done" "-") "from\nstdin")))
      (should (= (car (apply run input args)) 0))
      (should (equal (funcall sent) (list :result result))))))

(provide 'agent-workspace-once-tests)

;;; agent-workspace-once-tests.el ends here
