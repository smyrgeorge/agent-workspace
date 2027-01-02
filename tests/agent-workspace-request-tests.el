;;; agent-workspace-request-tests.el --- Tests for Agent workspace: request  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-request.el's status, give, wake, sleep and loop,
;; with cmd/agent-workspace: the crew seen and run from the shell, as its
;; keys do (t, Z, L), said in the room by who did it; from an agent's shell
;; only if its role leads. Status read from agents as records; the actions on
;; stand-in agents (tests/stand-in.el) in throwaway git
;; repositories, bd tracking their issues where an issue is given or a loop
;; turned on (skipped without bd).
;; run.sh: slow (stand-in sessions, bd)

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

(defconst agent-workspace-test-awq-script agent-workspace-command)

;; ====== HELPERS ======

(defvar agent-workspace-test-request--log nil "The stand-ins' log, this test's.")

(defun agent-workspace-test-request--project (name &optional beads)
  "A git repository NAME in the temp folder, with a commit (BEADS: its
issues tracked by bd): its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awq/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (if beads
          (agent-workspace-test-bd-init "--quiet" "--skip-agents" "--prefix" "demo")
        (call-process "git" nil nil nil "init" "-q" "-b" "main")
        (agent-workspace-test-git-user)
        (write-region "hello\n" nil "README")
        (call-process "git" nil nil nil "add" "README")
        (call-process "git" nil nil nil "commit" "-q" "-m" "first")))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-request (name beads agents &rest body)
  "BODY in a new project NAME (`project'; BEADS: its issues tracked by bd,
skipped without it) whose AGENTS ((NAME ROLE)...; no ROLE: a worker),
stand-ins, are at the desk, their loop off, each bound to its name; no crew,
inbox or app before or after."
  (declare (indent 3))
  `(progn
     ,@(when beads '((skip-unless (executable-find "bd"))))
     (agent-workspace-test-with-reset
       (let* ((project (agent-workspace-test-request--project ,name ,beads))
              (default-directory project)
              (agent-workspace-test-request--log (expand-file-name (concat "awq/" ,name ".log") agent-workspace-test-tmp))
              (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-request--log) process-environment))
              (agent-workspace--crews (make-hash-table :test #'equal))
              (agent-workspace--apps (make-hash-table :test #'equal))
              (agent-workspace--roles-cache (make-hash-table :test #'equal))
              (agent-workspace--inboxes (make-hash-table :test #'equal))
              (agent-workspace--inbox-sent (make-hash-table :test #'equal))
              ;; A worker's: it has no role to say it.
              (agent-workspace-kind 'mock)
              ;; Its agents start with their loop off, each test turning it
              ;; on as it says: a new one looping from the start has its
              ;; own tests (agent-workspace-coordinator-dispatch-tests.el).
              (agent-workspace-loop nil)
              (agent-workspace-loop-retry 0.2)
              (agent-workspace-loop-check nil))
         (ignore-errors (delete-file agent-workspace-test-request--log))
         (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
           (unwind-protect
               (let ,(mapcar (lambda (agent)
                               `(,(intern (car agent))
                                 ,(if (cdr agent)
                                      `(agent-workspace-create :role ,(cadr agent) :name ,(car agent) :kind 'mock)
                                    `(agent-workspace-create :worker t :name ,(car agent)))))
                             agents)
                 ;; Not every test reads every agent.
                 (ignore ,@(mapcar (lambda (agent) (intern (car agent))) agents))
                 (should (agent-workspace-test-wait-for (lambda () (seq-every-p (lambda (agent)
                                                                   (eq (agent-workspace-agent-state agent) 'desk))
                                                                 (agent-workspace-agents project)))
                                         20))
                 ,@body)
             (when (agent-workspace--app project) (agent-workspace--close-app project))
             (agent-workspace-close-all)))))))

(defun agent-workspace-test-request--request (op &optional payload)
  "OP's reply (parsed: null :null, false :false) as bin/agent-workspace gets
it, PAYLOAD its JSON, from `default-directory'."
  (let ((dir (make-temp-file (agent-workspace-test-tmp-file "awq-request-") t)))
    (with-temp-file (expand-file-name "request" dir)
      (insert op "\n" default-directory "\n"))
    (when payload
      (with-temp-file (expand-file-name "payload" dir) (insert payload)))
    (pcase (agent-workspace-request dir)
      ;; Its reply comes once bd has answered, as the script waits for it.
      ('later (should (agent-workspace-test-wait-for (lambda () (file-exists-p (expand-file-name "reply" dir))) 20)))
      (answered (should (eq answered t))))
    (with-temp-buffer
      (insert-file-contents (expand-file-name "reply" dir))
      (json-parse-buffer :object-type 'plist :array-type 'list))))

(defun agent-workspace-test-request--error (op payload)
  "OP's error as its reply says it, refused."
  (let ((reply (agent-workspace-test-request--request op payload)))
    (should (eq (plist-get reply :ok) :false))
    (plist-get reply :error)))

(defun agent-workspace-test-request--room (project)
  "What PROJECT's room said, kept: (AGENT KIND TO TEXT) each, in order."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (cl-loop for line in (split-string (buffer-string) "\n" t)
                 for entry = (json-parse-string line :object-type 'plist :null-object nil)
                 collect (list (plist-get entry :agent) (plist-get entry :kind)
                               (plist-get entry :to) (plist-get entry :text)))))))

(defun agent-workspace-test-request--said (project)
  "What PROJECT's room said someone did to an agent: (AGENT KIND TO TEXT)
each, a note or an issue with a :to."
  (seq-filter (lambda (entry) (and (member (nth 1 entry) '("note" "issue")) (nth 2 entry)))
              (agent-workspace-test-request--room project)))

(defun agent-workspace-test-request--issue (project title &rest args)
  "An issue of PROJECT: TITLE, a task unless ARGS say (bd create's). Its id."
  (let ((default-directory project))
    (with-temp-buffer
      (unless (eql 0 (apply #'call-process "bd" nil (list t nil) nil "create" "--title" title "--json"
                            (or args '("--type" "task" "--labels" "build"))))
        (error "bd create: %s" (buffer-string)))
      (alist-get 'id (json-parse-string (buffer-string) :object-type 'alist)))))

(defun agent-workspace-test-request--bd-issue (project id)
  "Issue ID of PROJECT as bd shows it: an alist."
  (let ((default-directory project))
    (car (json-parse-string (with-output-to-string
                              (with-current-buffer standard-output
                                (call-process "bd" nil (list t nil) nil "show" id "--json")))
                            :object-type 'alist :array-type 'list))))

(defun agent-workspace-test-request--prompts (name)
  "The prompts the stand-in NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-request--log)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (plist-get block :text))
                              (plist-get (plist-get entry :params) :prompt) "")))

;; ====== STATUS ======

(defmacro agent-workspace-test-request--records (&rest body)
  "BODY in a new project (`project'), its crew records with no session,
nothing waiting for them: ada, a builder working on demo-1 (a loop of
hers), changed files; linus, a reviewer, his hand raised, one of her files
changed; sam, a builder asleep."
  (declare (indent 0))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-request--project "status"))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--roles-cache (make-hash-table :test #'equal))
            (agent-workspace--inboxes (make-hash-table :test #'equal))
            (agent-workspace--inbox-sent (make-hash-table :test #'equal))
            (agent-workspace--offered (make-hash-table :test #'equal))
            (agent-workspace--talk (make-hash-table :test #'equal))
            (agent-workspace-outside-events t)
            (agent-workspace-agents-talk t)
            (agent-workspace-talk 'ask)
            (worktrees (expand-file-name ".agent-shell/worktrees/" project))
            (ada (agent-workspace--make-agent
                  :name "ada" :role "builder" :colour "blue" :project project :state 'working
                  :since (- (float-time) 330) :issue "demo-1" :issue-title "the lexer" :loop t
                  :branch "task/demo-1-the-lexer" :worktree (expand-file-name "ada/" worktrees)))
            (linus (agent-workspace--make-agent
                    :name "linus" :role "reviewer" :colour "green" :project project :state 'hand
                    :since (- (float-time) 40) :branch "agent/linus"
                    :worktree (expand-file-name "linus/" worktrees)
                    :ask '(:kind permission :title "npm install" :tool-kind "execute" :key "k1")))
            (sam (agent-workspace--make-agent
                  :name "sam" :role "builder" :colour "yellow" :project project :state 'asleep
                  :branch "agent/sam" :worktree (expand-file-name "sam/" worktrees))))
       (puthash project (list sam linus ada) agent-workspace--crews)
       (agent-workspace--add-changed ada '("src/lexer.el" "README"))
       (agent-workspace--add-changed linus '("src/lexer.el"))
       (ignore ada linus sam)
       ,@body)))

(ert-deftest agent-workspace-request/status ()
  "status: each agent of the crew in the stage's order: its state and its
words as its bar says them, its turn's time, loop, whether it's made for one
job and by whom, issue, branch, why it's held behind main at rest (null: it
isn't), worktree, whether that's one of yours it borrows, its worktrees of
other repositories (none here), changed files, its raised hand, the events waiting for it; then the files
two agents changed (the minimap's ⚠), the room's offers still standing (not
one whose issue isn't ready any more, nor one for another role now) and the
talk setting. From an agent's shell too, any role's."
  (agent-workspace-test-request--records
    (agent-workspace-inbox-add project "linus" "the build broke" :from "ci")
    (agent-workspace-inbox-add project "linus" "again" :from "ci")
    (agent-workspace--talk-set project 'on)
    (puthash project '((("demo-4" "builder" nil) . "ada")
                       (("demo-3" "reviewer" nil) . "linus")
                       (("demo-2" "reviewer" nil) . "linus")
                       (("demo-2" "builder" nil) . "sam"))
             agent-workspace--offered)
    (cl-letf (((symbol-function 'agent-workspace-issues-data)
               (lambda (_project)
                 (list :ready (list (list :id "demo-2" :title "review the lexer" :role "reviewer")
                                    (list :id "demo-4" :title "the parser" :role "reviewer"))))))
      (let ((reply (agent-workspace-test-request--request "status" "{}")))
        (should (equal (plist-get reply :ok) t))
        (should (equal (plist-get reply :project) (directory-file-name project)))
        (should (equal (plist-get reply :agents)
                       (list (list :name "sam" :role "builder" :state "asleep" :words "asleep" :time :null
                                   :loop :false :once :false :made_by :null :scaled :false :pinned :false :on_hold :false :issue :null :issue_title :null
                                   :branch "agent/sam" :held :null
                                   :worktree (expand-file-name ".agent-shell/worktrees/sam" project) :borrowed :false
                                   :repositories nil
                                   :changed nil :asking :null :events 0)
                             (list :name "ada" :role "builder" :state "working" :words "demo-1"
                                   :time "5m" :loop t :once :false :made_by :null :scaled :false :pinned :false :on_hold :false :issue "demo-1" :issue_title "the lexer"
                                   :branch "task/demo-1-the-lexer" :held :null
                                   :worktree (expand-file-name ".agent-shell/worktrees/ada" project) :borrowed :false
                                   :repositories nil
                                   :changed '("src/lexer.el" "README") :asking :null :events 0)
                             (list :name "linus" :role "reviewer" :state "hand" :words "wants to run npm install"
                                   :time "40s" :loop :false :once :false :made_by :null :scaled :false :pinned :false :on_hold :false :issue :null :issue_title :null
                                   :branch "agent/linus" :held :null
                                   :worktree (expand-file-name ".agent-shell/worktrees/linus" project) :borrowed :false
                                   :repositories nil
                                   :changed '("src/lexer.el")
                                   :asking '(:kind "permission" :title "npm install" :words "wants to run npm install")
                                   :events 2))))
        (should (equal (plist-get reply :conflicts) '((:file "src/lexer.el" :agents ("linus" "ada")))))
        (should (equal (plist-get reply :offers)
                       '((:issue "demo-2" :title "review the lexer" :to "linus" :role "reviewer"))))
        (should (equal (plist-get reply :talk) "on"))
        ;; From an agent's shell: the same.
        (should (equal (agent-workspace-test-request--request "status" "{\"agent\":\"ada\"}") reply))))
    ;; Agents not allowed to talk: off, whatever the crew's switch says.
    (let ((agent-workspace-agents-talk nil))
      (should (equal (plist-get (agent-workspace-test-request--request "status" "{}") :talk) "off")))
    ;; Stuck: its error in its words, as on its bar.
    (let ((sam (agent-workspace-agent "sam" project)))
      (setf (agent-workspace-agent-state sam) 'stuck
            (agent-workspace-agent-error sam) "its session: No agent here\nmore"))
    (should (equal (plist-get (car (plist-get (agent-workspace-test-request--request "status" "{}") :agents)) :words)
                   "stuck: its session: No agent here"))
    ;; Working on no issue: no words, as its bar has its role's icon alone.
    (setf (agent-workspace-agent-issue ada) nil)
    (should (equal (plist-get (cadr (plist-get (agent-workspace-test-request--request "status" "{}") :agents)) :words)
                   ""))
    ;; Held behind main at rest: why, as the Activity panel said it; the
    ;; others null.  Free again, null.
    (let ((why "stays on agent/sam, behind main: it holds commits main hasn't"))
      (agent-workspace--held-set sam why)
      (should (equal (mapcar (lambda (agent) (plist-get agent :held))
                             (plist-get (agent-workspace-test-request--request "status" "{}") :agents))
                     (list why :null :null)))
      (agent-workspace--held-set sam nil)
      (should (equal (plist-get (car (plist-get (agent-workspace-test-request--request "status" "{}") :agents)) :held)
                     :null))))
  ;; No crew there.
  (let ((default-directory (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awq-nogit-") t))))
    (should (string-prefix-p "No crew here: not a git repository" (agent-workspace-test-request--error "status" "{}")))))

(ert-deftest agent-workspace-request/no-branch-is-null ()
  "An agent with no branch checked out (a rebase, a commit): its branch
null in an action's reply, not {} (doom-pbk.183)."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :state 'desk
                                            :worktree "/p/.agent-shell/worktrees/ada/" :branch nil)))
    (should (equal (json-serialize (agent-workspace--request-agent agent))
                   "{\"name\":\"ada\",\"role\":\"builder\",\"worktree\":\"/p/.agent-shell/worktrees/ada\",\"branch\":null,\"state\":\"desk\"}"))))

(defun agent-workspace-test-request--starts (reply)
  "Where a new issue may start, by REPLY, flows': (FLOW STEP LABELS STATUS)."
  (cl-loop for flow in (plist-get reply :flows)
           append (cl-loop for step in (plist-get flow :steps)
                           for start = (plist-get step :start)
                           unless (eq start :null)
                           collect (list (plist-get flow :name) (plist-get step :name)
                                         (plist-get start :labels) (plist-get start :status)))))

(ert-deftest agent-workspace-request/flows ()
  "flows: six flows from their files, their steps, the labels and the status
of a new issue where one may start; NAME, that one, an unknown one refused."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "flows"))
           (default-directory project)
           (agent-workspace--flows-cache (make-hash-table :test #'equal)))
      (pcase-dolist (`(,from ,to) '(("flows/" ".agent-workspace/flows/") ("workflows/" ".agent-workflow/workflows/")))
        (make-directory (expand-file-name to project) t)
        (dolist (file (directory-files (expand-file-name from (expand-file-name "fixtures/" agent-workspace-test-dir))
                                       t "\\.yml\\'"))
          (copy-file file (expand-file-name to project) t)))
      (cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-flows--roles)))
        (let ((reply (agent-workspace-test-request--request "flows" "{}")))
          (should (eq (plist-get reply :ok) t))
          (should (equal (plist-get reply :project) (directory-file-name project)))
          (should (eq (plist-get reply :why) :null))
          (should-not (plist-get reply :problems))
          (should (equal (agent-workspace-test-request--starts reply)
                         '(("alert" "investigate" ("investigation" "flow:alert") "open")
                           ("renovate" "renovate" ("flow:renovate" "step:renovate") "open")
                           ("review" "review" ("flow:review" "step:review") "open")
                           ("ticket" "open" ("flow:ticket" "step:open") "blocked")
                           ("ticket" "build" ("build" "flow:ticket") "open")
                           ("ticket" "check" ("flow:ticket" "step:check") "blocked")
                           ("ticket" "ready" ("review" "flow:ticket" "step:ready") "open")
                           ("verify" "reproduce" ("test" "flow:verify") "open")
                           ("workspace-change" "build" ("build" "flow:workspace-change") "open")))))
        (let* ((reply (agent-workspace-test-request--request "flows" "{\"name\":\"ticket\"}"))
               (flow (car (plist-get reply :flows))))
          (should (= (length (plist-get reply :flows)) 1))
          (should (equal (plist-get flow :description)
                         "A ticket's work in the code repositories, up to its merge request."))
          (should (equal (mapcar (lambda (step) (list (plist-get step :name) (plist-get step :role) (plist-get step :workflow)))
                                 (plist-get flow :steps))
                         '(("open" "user" :null) ("build" "builder" :null) ("review" "reviewer" :null)
                           ("approve" "user" :null) ("publish" "reviewer" :null) ("check" "user" :null)
                           ("ready" "reviewer" :null))))
          (should (equal (plist-get (nth 1 (plist-get flow :steps)) :start)
                         '(:labels ("build" "flow:ticket") :role_labels ("build") :status "open"))))
        (should (equal (agent-workspace-test-request--error "flows" "{\"name\":\"tikcet\"}")
                       "No flow tikcet here; flows: alert, renovate, review, ticket, verify, workspace-change"))))))

(ert-deftest agent-workspace-request/flows-steps-that-code-does ()
  "flows: each step's kind, a command's command, a merge's suite, the machine
they run on, null for the others; none starts at one that code does."
  (agent-workspace-test-with-reset
    (let ((default-directory (agent-workspace-test-request--project "flows-code")))
      (agent-workspace-test-flows (cons (agent-workspace-test-flows-on agent-workspace-test-flows--shipped "merge" "heavy")
                                        agent-workspace-test-flows--data)
        (cl-flet ((steps (name)
                    (mapcar (lambda (step)
                              (append (mapcar (lambda (key) (plist-get step key)) '(:name :kind :role :workflow :command :suite :runs_on))
                                      (list (eq (plist-get step :start) :null))))
                            (plist-get (car (plist-get (agent-workspace-test-request--request
                                                        "flows" (format "{\"name\":%S}" name))
                                                       :flows))
                                       :steps))))
          (should (equal (steps "shipped")
                         '(("build" "role" "builder" :null :null :null :null nil)
                           ("review" "role" "reviewer" :null :null :null :null t)
                           ("publish" "run" :null :null "scripts/publish.sh" :null :null t)
                           ("merge" "merge" :null :null :null "make test" "heavy" t))))
          (should (equal (steps "audit") '(("scan" "workflow" :null "scan" :null :null :null nil)))))))))

(ert-deftest agent-workspace-request/flows-none ()
  "flows in a project without them: done, an empty list, and why; NAME too."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "flows-none"))
           (default-directory project))
      (dolist (payload '("{}" "{\"name\":\"\"}" "{\"name\":\"ticket\"}"))
        (should (equal (agent-workspace-test-request--request "flows" payload)
                       (list :ok t :project (directory-file-name project) :flows nil
                             :why "no flow files in .agent-workspace/flows/" :problems nil)))))))

(ert-deftest agent-workspace-request/flows-draft ()
  "flows draft: the crew's flows drafted, their files' names and texts, the
roles read, what's unsettled; a starter flow's name in their place; refused
for a crew without a role that takes issues.  No file written."
  ;; An Agent workflow that doesn't know a merge step reads no build flow.
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml") (agent-workspace-test-flows-code-steps-p)))
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "flows-draft"))
           (default-directory project)
           (agent-workspace--crews (make-hash-table :test #'equal))
           (agent-workspace--roles-cache (make-hash-table :test #'equal))
           (role (expand-file-name ".agent-workspace/roles/smith.md" project))
           (crew (lambda (&rest roles)
                   (puthash project (mapcar (lambda (role)
                                              (agent-workspace--make-agent :name (concat role "-1") :role role
                                                                           :project project :state 'desk))
                                            roles)
                            agent-workspace--crews))))
      (make-directory (file-name-directory role) t)
      (write-region "---\ndescription: forges\nlabels: forge\n---\nForge.\n" nil role nil 'silent)
      (funcall crew "smith" "scribe")
      (let ((reply (agent-workspace-test-request--request "flows" "{\"name\":\"draft\"}")))
        (should (equal (seq-take reply 10)
                       (list :ok t :project (directory-file-name project) :starters nil
                             :drafts '((:name "forge" :file ".agent-workspace/flows/forge.yml"
                                        :text "name: forge\ndescription: The smith's work.\njobs:\n  forge:\n    role: smith\n"))
                             :roles (list (list :name "smith" :file role :origin "project")))))
        (should (string-search "Read the instructions of smith," (car (plist-get reply :unsettled)))))
      (funcall crew "builder" "reviewer")
      (let ((reply (agent-workspace-test-request--request "flows" "{\"name\":\"draft\"}")))
        (should (equal (plist-get reply :starters) '("build")))
        (should-not (plist-get reply :drafts)))
      (should-not (file-exists-p (expand-file-name ".agent-workspace/flows" project)))
      (funcall crew "scribe")
      (should (string-search "no agent whose role takes issues"
                             (agent-workspace-test-request--error "flows" "{\"name\":\"draft\"}"))))))

(ert-deftest agent-workspace-request/monitors ()
  "monitors: each of the project's monitors, its status and why, what it
does in words, its last firing (the crew's log's) and when it next fires;
none, an empty list.  Its crew not open: as their files are."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "monitors"))
           (default-directory project)
           (trust (agent-workspace-test-tmp-file "awq-trust/monitors.eld"))
           (agent-ui-trust-file (progn (when (file-exists-p trust) (delete-file trust)) trust))
           (agent-workspace--crews (make-hash-table :test #'equal))
           (agent-workspace--monitors (make-hash-table :test #'equal))
           (agent-workspace--monitors-paused (make-hash-table :test #'equal))
           (agent-workspace--logs (make-hash-table :test #'equal))
           (folder (expand-file-name ".agent-workspace/monitors/" project)))
      (should (equal (agent-workspace-test-request--request "monitors")
                     (list :ok t :project (directory-file-name project) :monitors nil)))
      (make-directory folder t)
      (with-temp-file (expand-file-name "stuck-on-issue.el" folder)
        (insert "(agent-workspace-monitor :when (:stalled 20) :do (:send \"Say why.\") :tries 3 :then (:tell-user))\n"))
      (with-temp-file (expand-file-name "wrong.el" folder)
        (insert "(agent-workspace-monitor :when (:soon) :do (:tell-user))\n"))
      (agent-ui-dashboard-trust (expand-file-name "stuck-on-issue.el" folder))
      (agent-workspace--log-write project '(:kind monitor :monitor "stuck-on-issue" :fired 1797600000 :agent "linus"
                                                  :issue "p-1" :event stalled :try 1 :did "sent linus: Say why."
                                                  :outcome still))
      (should (equal (plist-get (agent-workspace-test-request--request "monitors") :monitors)
                     (list (list :name "stuck-on-issue" :file (expand-file-name "stuck-on-issue.el" folder) :origin "project"
                                 :from "project"
                                 :layers (list (list :origin "project" :file (expand-file-name "stuck-on-issue.el" folder)
                                                     :how :null :keys nil))
                                 :off :null :status "on" :why :null
                                 :trusted t :paused :false :when "stalled 20m" :do "send: Say why." :then "tell you"
                                 :tries 3 :cooldown 15
                                 :last (list :time 1797600000 :agent "linus" :issue "p-1" :event "stalled" :try 1
                                             :did "sent linus: Say why." :outcome "still" :error :null)
                                 :next :null :warnings nil :temporary :false :ends :null :until :null :made_by :null)
                           (list :name "wrong" :file (expand-file-name "wrong.el" folder) :origin "project"
                                 :from "project"
                                 :layers (list (list :origin "project" :file (expand-file-name "wrong.el" folder)
                                                     :how :null :keys nil))
                                 :off :null :status "refused"
                                 :why "its :when is (:every MINUTES), (:daily \"HH:MM\"), (:stalled MINUTES), (:hand MINUTES), (:stuck), (:issue-closed ID), (:agent-rest NAME), (:idle MINUTES), (:leftover MINUTES) or (:check COMMAND :every MINUTES), not (:soon)"
                                 :trusted :false :paused :false :when "" :do "" :then :null :tries 1 :cooldown 15
                                 :last :null :next :null :warnings nil :temporary :false :ends :null :until :null
                                 :made_by :null)))))))

(ert-deftest agent-workspace-request/monitors-from-a-starter ()
  "monitors: where each comes from, in words too, and its files, what
each does to the one before it; one turned off, off, the file that did."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "monitors-from"))
           (default-directory project)
           (trust (agent-workspace-test-tmp-file "awq-trust/monitors-from.eld"))
           (agent-ui-trust-file (progn (when (file-exists-p trust) (delete-file trust)) trust))
           (agent-workspace--crews (make-hash-table :test #'equal))
           (agent-workspace--monitors (make-hash-table :test #'equal))
           (agent-workspace--monitors-paused (make-hash-table :test #'equal))
           (agent-workspace--logs (make-hash-table :test #'equal))
           (starters (file-name-as-directory (agent-workspace-test-tmp-file "awq-starters/")))
           (agent-workspace-starter-monitors-directory starters)
           (folder (expand-file-name ".agent-workspace/monitors/" project)))
      (make-directory starters t)
      (make-directory folder t)
      (dolist (name '("nudge" "quiet"))
        (with-temp-file (expand-file-name (concat name ".eld") starters)
          (insert "(agent-workspace-monitor :when (:stalled 20) :do (:send \"Say why.\"))\n")))
      (with-temp-file (expand-file-name "nudge.el" folder)
        (insert "(agent-workspace-monitor :version 1 :extends t :when (:stalled 30) :tries 2)\n"))
      (with-temp-file (expand-file-name "quiet.el" folder)
        (insert "(agent-workspace-monitor :version 1 :off t)\n"))
      (should (equal (mapcar (lambda (monitor)
                               (mapcar (lambda (key) (plist-get monitor key)) '(:name :origin :from :layers :off :status)))
                             (plist-get (agent-workspace-test-request--request "monitors") :monitors))
                     (list (list "nudge" "project" "starter, :when, :tries changed by project"
                                 (list (list :origin "starter" :file (expand-file-name "nudge.eld" starters)
                                             :how :null :keys nil)
                                       (list :origin "project" :file (expand-file-name "nudge.el" folder)
                                             :how "extends" :keys '("when" "tries")))
                                 :null "untrusted")
                           (list "quiet" "project" "starter, turned off by project"
                                 (list (list :origin "starter" :file (expand-file-name "quiet.eld" starters)
                                             :how :null :keys nil)
                                       (list :origin "project" :file (expand-file-name "quiet.el" folder)
                                             :how "off" :keys nil))
                                 (expand-file-name "quiet.el" folder) "off")))))))

(ert-deftest agent-workspace-request/status-of-an-empty-crew ()
  "status where a crew could be, but none's running: no agents, nothing
conflicting or offered."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-request--project "empty"))
           (default-directory project)
           (agent-workspace--crews (make-hash-table :test #'equal))
           (agent-workspace--talk (make-hash-table :test #'equal))
           (agent-workspace-agents-talk t)
           (agent-workspace-talk 'ask))
      (should (equal (agent-workspace-test-request--request "status")
                     (list :ok t :project (directory-file-name project) :agents nil :conflicts nil
                           :offers nil :talk "ask" :pause :null :scaling '(:on :false)))))))

(ert-deftest agent-workspace-request/status-s-scaling ()
  "status's scaling: off, that alone; on, the pool and each role as
`agent-workspace--scaling-status' says it, what isn't there null, a limit
as crew.json names it, an until nobody knows null."
  (agent-workspace-test-request "scaled" nil (("ada" "builder"))
    (let ((scaling (lambda () (plist-get (agent-workspace-test-request--request "status" "{}") :scaling))))
      (should (equal (funcall scaling) '(:on :false)))
      ;; Nothing said in crew.json: on.
      (let ((agent-workspace-test-scaling-default t))
        (should (eq (plist-get (funcall scaling) :on) t))
        (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
        (should (equal (funcall scaling) '(:on :false))))
      (cl-letf (((symbol-function 'agent-workspace--scaling-status)
                 (lambda (_project)
                   '(:stopped nil :agents 2 :max-agents 8
                     :pool (:workers 2 :places 7 :busy 1 :free 0 :min 0 :down-to-one-after-minutes 15
                            :down-to-zero-after-minutes 60 :action stay :why "idle" :may-leave ("ada") :until 1000.4
                            :kept ((:agent "ada" :why "its hand is raised")))
                     :roles ((:role "lead" :scales nil :action stay :why "it leads")
                             (:role "builder" :scales t :action stay :why "waits" :until 1000.4
                              :min 0 :max 3 :add-after-minutes 10)
                             (:role "reviewer" :scales t :action stay :why "held" :until t
                              :limit max-per-role :held "the crew has 1 reviewer" :min 0 :max 1
                              :add-after-minutes 2.5))))))
        (should (equal (funcall scaling)
                       '(:on t :stopped :null :agents 2 :max_agents 8
                         :pool (:workers 2 :places 7 :busy 1 :free 0 :min 0 :down_to_one_after_minutes 15
                                :down_to_zero_after_minutes 60 :action "stay" :why "idle" :agent :null
                                :may_leave ("ada") :until 1000 :limit :null :limit_why :null
                                :kept ((:agent "ada" :why "its hand is raised")))
                         :roles ((:role "lead" :scales :false :action "stay" :why "it leads" :agent :null
                                  :may_leave nil :until :null :limit :null :limit_why :null :min :null :max :null
                                  :add_after_minutes :null)
                                 (:role "builder" :scales t :action "stay" :why "waits" :agent :null
                                  :may_leave nil :until 1000 :limit :null :limit_why :null :min 0 :max 3
                                  :add_after_minutes 10)
                                 (:role "reviewer" :scales t :action "stay" :why "held" :agent :null
                                  :may_leave nil :until :null :limit "max_per_role"
                                  :limit_why "the crew has 1 reviewer" :min 0 :max 1
                                  :add_after_minutes 2.5)))))))))

;; ====== ANOTHER FOLDER'S PROJECT ======

(ert-deftest agent-workspace-request/another-folder-s-project ()
  "--project DIR (the payload's \"project\"), from a folder outside the
project: its crew's status, sleep, wake and send, each reply
saying the project used after ok (status's once).  DIR an agent's
worktree, or relative to the shell's folder: the same project.  A folder
whose project can have no crew, or no folder there: refused, naming it."
  (agent-workspace-test-request "named" nil (("ada" "builder"))
    (let ((default-directory (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awq-elsewhere-") t)))
          (root (directory-file-name project)))
      ;; Without it: this folder's, as before.
      (should (string-prefix-p "No crew here: not a git repository"
                               (agent-workspace-test-request--error "send" "{\"to\":\"ada\",\"from\":\"ci\",\"text\":\"hi\"}")))
      (let ((reply (agent-workspace-test-request--request "status" (json-serialize (list :project (agent-workspace-agent-worktree ada))))))
        (should (equal (seq-take reply 4) (list :ok t :project root)))
        (should (= (cl-count :project reply) 1))
        (should (equal (mapcar (lambda (agent) (plist-get agent :name)) (plist-get reply :agents)) '("ada"))))
      (let ((default-directory (file-name-directory (directory-file-name project))))
        (should (equal (plist-get (agent-workspace-test-request--request "status" "{\"project\":\"named\"}") :project)
                       root)))
      (let ((reply (agent-workspace-test-request--request "sleep" (json-serialize (list :project project :name "ada")))))
        (should (equal (seq-take reply 4) (list :ok t :project root)))
        (should (equal (plist-get reply :state) "asleep")))
      (should (equal (seq-take (agent-workspace-test-request--request "wake" (json-serialize (list :project project :name "ada"))) 4)
                     (list :ok t :project root)))
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
      (let ((reply (agent-workspace-test-request--request
                    "send" (json-serialize (list :project project :to "ada" :from "ci" :text "the build broke")))))
        (should (equal (seq-take reply 4) (list :ok t :project root)))
        (should (equal (plist-get (car (plist-get reply :events)) :to) "ada")))
      (should (agent-workspace-test-wait-for
               (lambda () (seq-find (lambda (prompt) (string-search "the build broke" prompt))
                                    (agent-workspace-test-request--prompts "ada")))
               20))
      ;; Refused, naming the folder.
      (should (equal (agent-workspace-test-request--error "status" (json-serialize (list :project default-directory)))
                     (format "No crew here (%s): not a git repository: every agent works in a git worktree of its own"
                             (directory-file-name default-directory))))
      (should (equal (agent-workspace-test-request--error "send" "{\"project\":\"no-such\",\"to\":\"ada\",\"text\":\"hi\"}")
                     (format "No crew here (%s): no such folder" (expand-file-name "no-such")))))))

(ert-deftest agent-workspace-request/whose-session-runs-a-process ()
  "The agent of the session a process descends from, whatever its
environment says; nil for a process of no session."
  (agent-workspace-test-request "caller" nil (("ada" "builder") ("ken" "builder"))
    (cl-letf (((symbol-function 'agent-workspace--agent-pid)
               (lambda (agent) (when (eq agent ada) (emacs-pid)))))
      (let ((process (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ken" process-environment)))
                       (start-process "caller" nil "sleep" "30"))))
        (unwind-protect
            (progn (should (eq (agent-workspace-caller (process-id process)) ada))
                   (should (eq (agent-workspace-caller (emacs-pid)) ada)))
          (delete-process process)))
      (should-not (agent-workspace-caller nil)))
    (should-not (agent-workspace-caller (emacs-pid)))))

(ert-deftest agent-workspace-request/an-agent-s-send-names-its-own-project ()
  "From ada's session, send --project names her own crew's project only:
her message, the reply saying its project; another project's refused,
saying so, nothing sent."
  (agent-workspace-test-request "own" nil (("max" "lead") ("ada" "builder"))
    (let ((other (agent-workspace-test-request--project "own-other")))
      (cl-letf (((symbol-function 'agent-workspace-caller) (lambda (_pid) ada)))
        (should (equal (agent-workspace-test-request--error "send" (json-serialize (list :project other :to "max" :text "hi")))
                       (format "send: from ada's session, a send is its message to its own crew; --project names another project, %s"
                               (directory-file-name other))))
        (should (equal (seq-take (agent-workspace-test-request--request
                                  "send" (json-serialize (list :project (agent-workspace-agent-worktree ada) :to "max"
                                                               :text "who are you?")))
                                 4)
                       (list :ok t :project (directory-file-name project))))))
    (should (agent-workspace-test-wait-for (lambda () (seq-find (lambda (prompt) (string-prefix-p "Message from ada (builder)" prompt))
                                                 (agent-workspace-test-request--prompts "max")))
                            20))
    (should (= (seq-count (lambda (prompt) (string-prefix-p "Message from ada" prompt))
                          (agent-workspace-test-request--prompts "max"))
               1))))

;; ====== A TEMPORARY MONITOR ======

(ert-deftest agent-workspace-request/monitor-add-and-remove ()
  "monitor add: a temporary monitor made as its maker's (the agent the
payload names, else the shell), the reply saying it as monitors does; a
check only from a lead or the shell, an agent's never to #all; wrong,
refused saying why.  monitor remove: by its maker, a lead or the shell."
  (agent-workspace-test-request "monitor" nil (("max" "lead") ("ada" "builder") ("ken" "builder"))
    (let ((folder (expand-file-name ".agent-shell/agent-workspace/monitors/" project)))
      (should (equal (agent-workspace-test-request--error
                      "monitor" (json-serialize '(:action "add" :name "ci" :when "check 5 gh run view 1 --exit-status"
                                                  :send "CI passed." :to "ada" :once t :agent "ada")))
                     "only a lead or your shell makes a monitor with a check: ada's role, builder, doesn't lead"))
      (should (equal (agent-workspace-test-request--error
                      "monitor" (json-serialize '(:action "add" :name "all" :when "agent-rest ken" :send "Hi."
                                                  :to "#all" :once t :agent "ada")))
                     "monitor add: an agent's monitor sends to an agent or a role, not #all"))
      (let* ((reply (agent-workspace-test-request--request
                     "monitor" (json-serialize '(:action "add" :name "wait-ken" :when "agent-rest ken"
                                                 :send "ken is at rest." :to "ada" :for 30 :agent "ada"))))
             (monitor (plist-get reply :monitor)))
        (should (eq (plist-get reply :ok) t))
        (should (equal (list (plist-get monitor :name) (plist-get monitor :status) (plist-get monitor :temporary)
                             (plist-get monitor :made_by) (plist-get monitor :when) (plist-get monitor :do))
                       '("wait-ken" "on" t "ada" "ken at rest" "send to ada: ken is at rest.")))
        (should (string-prefix-p "until " (plist-get monitor :ends)))
        (should (< (abs (- (plist-get monitor :until) (+ (float-time) 1800))) 10)))
      (should (file-exists-p (expand-file-name "wait-ken.el" folder)))
      ;; ken may not remove ada's; max, a lead, may.
      (should (equal (agent-workspace-test-request--error
                      "monitor" (json-serialize '(:action "remove" :name "wait-ken" :agent "ken")))
                     "only its maker (ada), a lead or your shell removes monitor wait-ken"))
      (should (equal (agent-workspace-test-request--request
                      "monitor" (json-serialize '(:action "remove" :name "wait-ken" :agent "max")))
                     '(:ok t :name "wait-ken" :removed t)))
      (should-not (file-exists-p (expand-file-name "wait-ken.el" folder)))
      ;; A lead's check, and the shell's monitor: made.
      (should (eq (plist-get (agent-workspace-test-request--request
                              "monitor" (json-serialize '(:action "add" :name "ci" :when "check 5 test -f done"
                                                          :send "Done." :to "max" :once t :agent "max")))
                             :ok)
                  t))
      (should (eq (plist-get (agent-workspace-test-request--request
                              "monitor" (json-serialize '(:action "add" :name "noon" :when "issue-closed demo-1"
                                                          :tell_user "demo-1 is closed." :until "2099-01-01")))
                             :ok)
                  t))
      (dolist (case '(((:action "add" :name "x" :when "soon" :tell_user "Hi." :once t)
                       "monitor add --when: every MINUTES, daily HH:MM, stalled MINUTES, hand MINUTES, stuck, issue-closed ID, agent-rest NAME or check MINUTES COMMAND, not \"soon\"")
                      ((:action "add" :name "x" :when "stuck" :tell_user "Hi.")
                       "monitor add: how does it end? --once, --for MINUTES or --until WHEN")
                      ((:action "add" :name "x" :when "stuck" :tell_user "Hi." :until "noon")
                       "monitor add --until: HH:MM, a date (2026-12-20) or both (2026-12-20 18:30), not \"noon\"")
                      ((:action "add" :name "x" :when "stuck" :tell_user "Hi." :until "2020-01-01 10:00")
                       "Its end, 2020-01-01 10:00, has passed")
                      ((:action "add" :name "ci" :when "stuck" :tell_user "Hi." :once t)
                       "There's a monitor ci already")
                      ((:action "add" :name "x" :when "stuck" :send "Hi." :tell_user "Hi." :once t)
                       "monitor add: --send or --tell-user, not both")
                      ((:action "add" :name "x" :when "stuck" :tell_user "Hi." :once t :agent "ghost")
                       "ghost isn't in this crew")
                      ((:action "remove" :name "ghost") "No temporary monitor ghost")
                      ((:action "fly" :name "x") "monitor: add or remove")))
        (should (equal (agent-workspace-test-request--error "monitor" (json-serialize (car case))) (cadr case))))
      (should (equal (mapcar (lambda (monitor) (list (plist-get monitor :name) (plist-get monitor :made_by)))
                             (plist-get (agent-workspace-test-request--request "monitors") :monitors))
                     '(("ci" "max") ("noon" :null)))))))

;; ====== GIVE ======

(ert-deftest agent-workspace-request/give ()
  "give ISSUE --to NAME, as t does: claimed in bd as the agent, its prompt
sent now (free) or after its turn (working); said in the room as the
shell's. Refused, nothing given nor said: an agent not in the crew, one
asleep, an issue bd doesn't know, closed, an epic, or another agent's."
  (agent-workspace-test-request "give" t (("ada" "builder") ("ken" "builder"))
    (let ((one (agent-workspace-test-request--issue project "the lexer"))
          (two (agent-workspace-test-request--issue project "the parser"))
          (epic (agent-workspace-test-request--issue project "the compiler" "--type" "epic"))
          (closed (agent-workspace-test-request--issue project "the docs")))
      (let ((default-directory project))
        (call-process "bd" nil nil nil "close" closed))
      ;; Free: sent now.
      (let ((reply (agent-workspace-test-request--request "give" (format "{\"issue\":%S,\"to\":\"ada\",\"agent\":\"\"}" one))))
        (should (equal (plist-get reply :ok) t))
        (should (equal (plist-get reply :name) "ada"))
        (should (equal (plist-get reply :issue) one))
        (should (equal (plist-get reply :prompt) "sent"))
        (should (string-prefix-p (format "task/%s-" one) (plist-get reply :branch))))
      (should (equal (agent-workspace-agent-issue ada) one))
      (should (agent-workspace-test-wait-for (lambda () (member (format "Work on %s: the lexer" one) (agent-workspace-test-request--prompts "ada"))) 20))
      (should (equal (alist-get 'assignee (agent-workspace-test-request--bd-issue project one)) "ada"))
      (should (equal (alist-get 'status (agent-workspace-test-request--bd-issue project one)) "in_progress"))
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'working)) 20))
      ;; Working: after its turn, in a fresh session (it had a turn, on one).
      (let ((buffer (agent-workspace-agent-buffer ada)))
        (should (equal (plist-get (agent-workspace-test-request--request "give" (format "{\"issue\":%S,\"to\":\"ada\"}" two)) :prompt)
                       "queued"))
        (should (eq (agent-workspace-agent-buffer ada) buffer))
        (agent-workspace-interrupt ada)
        (should (agent-workspace-test-wait-for (lambda () (member (format "Work on %s: the parser" two)
                                                                  (agent-workspace-test-request--prompts "ada")))
                                               20))
        (should-not (eq (agent-workspace-agent-buffer ada) buffer)))
      (should (equal (agent-workspace-test-request--said project)
                     `(("shell" "issue" "ada" ,(format "gave %s to ada" one))
                       ("shell" "issue" "ada" ,(format "gave %s to ada" two)))))
      ;; Refused, saying why.
      (agent-workspace-sleep ken)
      (dolist (case `(((:issue ,one :to "nobody") "No agent nobody in this crew; agents: ada, ken")
                      ((:issue ,one :to "ken") ,(format "%s not given to ken: ken is asleep" one))
                      ((:issue ,one) "give: to whom? give ISSUE --to NAME")
                      ((:to "ada") "give: Which issue? give ISSUE --to NAME")))
        (should (equal (agent-workspace-test-request--error "give" (json-serialize (car case))) (cadr case))))
      (agent-workspace-wake ken)
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ken) 'desk)) 20))
      (dolist (case `((,one ,(format "%s not given to ken: issue already claimed by ada" one))
                      ("demo-zzz" "No issue demo-zzz here")
                      (,epic ,(format "%s is an epic: give one of its issues" epic))
                      (,closed ,(format "%s is closed" closed))))
        (should (equal (agent-workspace-test-request--error "give" (json-serialize (list :issue (car case) :to "ken")))
                       (cadr case))))
      (should-not (agent-workspace-agent-issue ken))
      (should-not (agent-workspace-test-request--prompts "ken"))
      (should (= (length (agent-workspace-test-request--said project)) 2)))))

(ert-deftest agent-workspace-request/give-says-how-it-went-once-bd-answered ()
  "give answers once the issue is given, or not, never before: Emacs says
`later', no reply yet; refused by then (slept meanwhile), the reply says so."
  (agent-workspace-test-request "give-later" t (("ada" "builder"))
    (let ((one (agent-workspace-test-request--issue project "the lexer"))
          (dir (make-temp-file (agent-workspace-test-tmp-file "awq-later-") t)))
      (with-temp-file (expand-file-name "request" dir) (insert "give\n" project "\n"))
      (with-temp-file (expand-file-name "payload" dir) (insert (format "{\"issue\":%S,\"to\":\"ada\"}" one)))
      (should (eq (agent-workspace-request dir) 'later))
      (should-not (file-exists-p (expand-file-name "reply" dir)))
      (should (agent-workspace-test-wait-for (lambda () (agent-workspace--giving-id ada)) 20))
      (should-not (file-exists-p (expand-file-name "reply" dir)))
      (agent-workspace-sleep ada)
      (should (agent-workspace-test-wait-for (lambda () (file-exists-p (expand-file-name "reply" dir))) 20))
      (with-temp-buffer
        (insert-file-contents (expand-file-name "reply" dir))
        (should (equal (json-parse-buffer :object-type 'plist :false-object nil)
                       (list :ok nil :error (format-message "%s not given to ada: it's asleep now" one)))))
      (should-not (agent-workspace-test-request--said project)))))

(ert-deftest agent-workspace-request/the-script-waits-for-a-later-reply ()
  "Emacs answering `later', the script waits for the reply, prints it, and
exits as it says: 0 for a give, 1 for one refused."
  (let ((client (make-temp-file (agent-workspace-test-tmp-file "awq-later-client-") nil nil "\
#!/bin/sh
dir=$(printf '%s' \"$*\" | sed 's/.*(agent-workspace-request \"\\([^\"]*\\)\").*/\\1/')
(sleep 0.5; printf '%s\\n' \"$REPLY\" >\"$dir/part\"; mv \"$dir/part\" \"$dir/reply\") >/dev/null 2>&1 &
echo later
"))
        (default-directory (file-name-as-directory agent-workspace-test-tmp)))
    (set-file-modes client #o755)
    (pcase-dolist (`(,reply . ,status) '(("{\"ok\":true,\"prompt\":\"sent\"}" . 0)
                                         ("{\"ok\":false,\"error\":\"no\"}" . 1)))
      (let ((process-environment (append (list (concat "EMACSCLIENT=" client) (concat "REPLY=" reply))
                                         process-environment)))
        (should (equal (agent-workspace-test-request--run "give" "demo-1" "--to" "ada") (cons status reply)))))))

(ert-deftest agent-workspace-request/give-without-beads ()
  "give in a project whose issues bd doesn't track: refused, saying so."
  (agent-workspace-test-request "give-no-beads" nil (("ada" "builder"))
    (should (equal (agent-workspace-test-request--error "give" "{\"issue\":\"demo-1\",\"to\":\"ada\"}")
                   "give-no-beads doesn't track its issues with Beads: no issue to give"))
    (should-not (agent-workspace-agent-issue ada))))

;; ====== WAKE, SLEEP ======

(ert-deftest agent-workspace-request/wake-and-sleep ()
  "sleep NAME, wake NAME, as Z does: its session stopped, then a fresh one;
each said in the room as the shell's. Refused: one asleep put to sleep,
one awake woken, one not in the crew, none named."
  (agent-workspace-test-request "wake-sleep" nil (("ada" "builder"))
    (let ((reply (agent-workspace-test-request--request "sleep" "{\"name\":\"ada\",\"agent\":\"\"}")))
      (should (equal (plist-get reply :ok) t))
      (should (equal (plist-get reply :name) "ada"))
      (should (equal (plist-get reply :state) "asleep")))
    (should (eq (agent-workspace-agent-state ada) 'asleep))
    (should-not (agent-workspace-live-p ada))
    (should (equal (agent-workspace-test-request--error "sleep" "{\"name\":\"ada\"}") "ada is asleep"))
    (should (equal (plist-get (agent-workspace-test-request--request "wake" "{\"name\":\"ada\"}") :state) "waking"))
    (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
    (should (equal (agent-workspace-test-request--error "wake" "{\"name\":\"ada\"}") "ada is awake"))
    (should (equal (agent-workspace-test-request--said project)
                   '(("shell" "note" "ada" "put ada to sleep")
                     ("shell" "note" "ada" "woke ada"))))
    (dolist (case '(("wake" "{\"name\":\"bob\"}" "No agent bob in this crew; agents: ada")
                    ("sleep" "{}" "sleep: whom? sleep NAME")
                    ("wake" "{\"name\":\"\"}" "wake: whom? wake NAME")))
      (should (equal (agent-workspace-test-request--error (nth 0 case) (nth 1 case)) (nth 2 case))))
    ;; Gone home: woken, not put to sleep.
    (agent-workspace-kill ada)
    (should (equal (agent-workspace-test-request--error "sleep" "{\"name\":\"ada\"}") "ada is gone home"))
    (should (equal (plist-get (agent-workspace-test-request--request "wake" "{\"name\":\"ada\"}") :ok) t))
    (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))))

;; ====== LOOP ======

(ert-deftest agent-workspace-request/loop ()
  "loop NAME on|off, as L does: on, it naps with nothing ready; off, it's
at the desk. Said in the room only when it changed, as the lead's that asked
or the shell's. Refused: one with a role of its own, on or off not said."
  (agent-workspace-test-request "loop" t (("ada") ("max" "lead"))
    (let ((reply (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":true,\"agent\":\"max\"}")))
      (should (equal (plist-get reply :ok) t))
      (should (equal (plist-get reply :loop) t)))
    (should (agent-workspace-agent-loop ada))
    (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'nap)) 20))
    (should (equal (plist-get (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":true}") :loop) t))
    (should (equal (plist-get (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":false}") :loop) :false))
    (should-not (agent-workspace-agent-loop ada))
    (should (eq (agent-workspace-agent-state ada) 'desk))
    (should (equal (plist-get (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":false}") :loop) :false))
    (should (equal (agent-workspace-test-request--said project)
                   '(("max" "note" "ada" "turned ada's loop on")
                     ("shell" "note" "ada" "turned ada's loop off"))))
    (dolist (case `(("{\"name\":\"max\",\"on\":true}"
                     ,(concat "max has a role of its own, lead, so it gets only what you give it: for one that takes"
                              " the ready issues, make a worker (c, then worker; agent-workspace new --worker)"))
                    ("{\"name\":\"ada\"}" "loop: On or off? loop NAME on|off")
                    ("{\"on\":true}" "loop: whose? loop NAME on|off")))
      (should (equal (agent-workspace-test-request--error "loop" (car case)) (cadr case))))
    (should-not (agent-workspace-agent-loop max))))

;; ====== PINNED ======

(ert-deftest agent-workspace-request/pin ()
  "pin NAME on|off, as p does: status says it; said in the room, once."
  (agent-workspace-test-request "pin" nil (("ada" "builder"))
    (cl-flet ((pinned () (plist-get (car (plist-get (agent-workspace-test-request--request "status" "{}") :agents))
                                    :pinned)))
      (should (eq (pinned) :false))
      (dotimes (_ 2)
        (should (eq (plist-get (agent-workspace-test-request--request "pin" "{\"name\":\"ada\",\"on\":true}") :pinned) t)))
      (should (agent-workspace-pinned-p ada))
      (should (eq (pinned) t))
      (should (eq (plist-get (agent-workspace-test-request--request "pin" "{\"name\":\"ada\",\"on\":false}") :pinned)
                  :false))
      (should-not (agent-workspace-pinned-p ada)))
    (should (equal (agent-workspace-test-request--said project)
                   '(("shell" "note" "ada" "pinned ada") ("shell" "note" "ada" "unpinned ada"))))
    (should (equal (agent-workspace-test-request--error "pin" "{\"name\":\"ada\"}") "pin: On or off? pin NAME on|off"))
    (should (equal (agent-workspace-test-request--error "pin" "{\"on\":true}") "pin: whom? pin NAME on|off"))))

;; ====== HELD ======

(ert-deftest agent-workspace-request/hold ()
  "hold NAME on|off, as h does: status says it, its held as it was; said in the
room, once.  One with a role of its own: refused, as h does."
  (agent-workspace-test-request "hold" nil (("ada" "builder") ("max" "lead"))
    (should (equal (agent-workspace-test-request--error "hold" "{\"name\":\"ada\",\"on\":true}")
                   "ada has a role of its own, builder, so it gets only what you give it: only a worker is held"))
    (agent-workspace--worker-set ada t)
    (setf (agent-workspace-agent-role ada) nil
          (agent-workspace-agent-state ada) 'desk)
    (cl-flet ((says (key)
                (plist-get (seq-find (lambda (one) (equal (plist-get one :name) "ada"))
                                     (plist-get (agent-workspace-test-request--request "status" "{}") :agents))
                           key)))
      (should (eq (says :on_hold) :false))
      (dotimes (_ 2)
        (should (eq (plist-get (agent-workspace-test-request--request "hold" "{\"name\":\"ada\",\"on\":true}") :on_hold) t)))
      (should (agent-workspace-on-hold-p ada))
      (should (eq (says :on_hold) t))
      (should (equal (says :words) "held"))
      (should (eq (says :role) :null))
      (should (eq (says :held) :null))
      (should (eq (plist-get (agent-workspace-test-request--request "hold" "{\"name\":\"ada\",\"on\":false}") :on_hold)
                  :false))
      (should-not (agent-workspace-on-hold-p ada)))
    (should (equal (mapcar (lambda (said) (nth 3 said)) (agent-workspace-test-request--said project))
                   '("held ada" "released ada")))
    (should (equal (agent-workspace-test-request--error "hold" "{\"name\":\"ada\"}") "hold: On or off? hold NAME on|off"))
    (should (equal (agent-workspace-test-request--error "hold" "{\"on\":true}") "hold: whom? hold NAME on|off"))))

;; ====== PAUSE, RESUME ======

(ert-deftest agent-workspace-request/pause-and-resume ()
  "pause: the crew paused, its reply and status's \"pause\" saying so, those at
rest asleep.  pause with now: one at work interrupted.  resume: them
woken.  Each said in the room by who asked.  resume with nothing paused:
refused."
  (agent-workspace-test-request "pause" nil (("max" "lead") ("ada" "builder"))
    (let ((paused (lambda () (plist-get (agent-workspace-test-request--request "status" "{}") :pause))))
      (should (eq (funcall paused) :null))
      (should (equal (agent-workspace-test-request--error "resume" "{}") "The crew is not paused"))
      (let ((pause (plist-get (agent-workspace-test-request--request "pause" "{\"agent\":\"max\"}") :pause)))
        (should (equal (plist-get pause :state) "paused"))
        (should (< (abs (- (float-time) (plist-get pause :since))) 60))
        (should-not (plist-get pause :finishing))
        (should (equal (funcall paused) pause)))
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (should (agent-workspace-live-p max))
      (should (equal (plist-get (agent-workspace-test-request--request "resume" "{\"agent\":\"max\"}") :woken)
                     '("ada")))
      (should (eq (funcall paused) :null))
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
      ;; At work: named as finishing; with now, interrupted.
      (agent-workspace--set-state ada 'working)
      (let ((pause (plist-get (agent-workspace-test-request--request "pause" "{\"now\":false}") :pause)))
        (should (equal (plist-get pause :state) "pausing"))
        (should (equal (plist-get pause :finishing) '("ada"))))
      (should (equal (plist-get (plist-get (agent-workspace-test-request--request "pause" "{\"now\":true}") :pause)
                                :state)
                     "paused"))
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (should (equal (seq-keep (lambda (entry)
                                 (and (string-match-p "\\`[⏸▶] " (or (nth 3 entry) ""))
                                      (list (car entry) (car (split-string (nth 3 entry) ",")))))
                               (agent-workspace-test-request--room project))
                     '(("max" "⏸ Pause: nothing new starts")
                       ("max" "▶ Resume: the crew goes on")
                       ("shell" "⏸ Pause: nothing new starts; finishing: ada")
                       ("shell" "⏸ Pause now: interrupted ada")))))))

;; ====== A STUCK ONE ======

(ert-deftest agent-workspace-request/stuck-started-again ()
  "wake NAME, or loop NAME on with its loop on already, for a stuck agent:
started again, said in the room.  loop NAME on for one that isn't:
nothing said."
  (agent-workspace-test-request "stuck" t (("ada"))
    (let ((stuck (lambda ()
                   (setf (agent-workspace-agent-error ada) "bd is broken")
                   (agent-workspace--dispatch-put ada :stopped t)
                   (agent-workspace--set-state ada 'stuck)))
          (started (lambda (op payload)
                     (let ((reply (agent-workspace-test-request--request op payload)))
                       (should (equal (plist-get reply :ok) t))
                       (should (equal (plist-get reply :state) "waking")))
                     (should-not (agent-workspace-agent-error ada))
                     (should (agent-workspace-test-wait-for
                              (lambda () (eq (agent-workspace-agent-state ada) 'nap)) 20)))))
      (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":true}")
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'nap)) 20))
      (funcall stuck)
      (funcall started "loop" "{\"name\":\"ada\",\"on\":true}")
      (agent-workspace-test-request--request "loop" "{\"name\":\"ada\",\"on\":true}")
      (funcall stuck)
      (funcall started "wake" "{\"name\":\"ada\"}")
      (should (equal (agent-workspace-test-request--said project)
                     '(("shell" "note" "ada" "turned ada's loop on")
                       ("shell" "note" "ada" "started ada's loop again")
                       ("shell" "note" "ada" "woke ada")))))))

;; ====== ONLY A LEAD ======

(ert-deftest agent-workspace-request/only-a-lead-runs-the-crew ()
  "From an agent's shell, give, wake, pin, pause... only if its role leads
\(leads: true): another's refused, saying so, nothing done; its status
still answered. A lead's done, said in the room as its; not putting itself
to sleep."
  (agent-workspace-test-request "lead" nil (("max" "lead") ("ada" "builder"))
    (should (plist-get (agent-workspace-role max) :leads))
    (should-not (plist-get (agent-workspace-role ada) :leads))
    (dolist (case '(("give" "{\"issue\":\"demo-1\",\"to\":\"max\",\"agent\":\"ada\"}")
                    ("move" "{\"issue\":\"demo-1\",\"outcome\":\"done\",\"agent\":\"ada\"}")
                    ("wake" "{\"name\":\"max\",\"agent\":\"ada\"}")
                    ("sleep" "{\"name\":\"max\",\"agent\":\"ada\"}")
                    ("loop" "{\"name\":\"ada\",\"on\":true,\"agent\":\"ada\"}")
                    ("pin" "{\"name\":\"ada\",\"on\":true,\"agent\":\"ada\"}")
                    ("hold" "{\"name\":\"ada\",\"on\":true,\"agent\":\"ada\"}")
                    ("pause" "{\"now\":false,\"agent\":\"ada\"}")
                    ("pause" "{\"now\":true,\"agent\":\"ada\"}")
                    ("resume" "{\"agent\":\"ada\"}")))
      (should (equal (agent-workspace-test-request--error (car case) (cadr case))
                     "only a lead runs the crew: ada's role, builder, doesn't lead")))
    (should (equal (agent-workspace-test-request--error "sleep" "{\"name\":\"ada\",\"agent\":\"ghost\"}")
                   "only a lead runs the crew: ghost isn't in it"))
    ;; Another project's max (the same name) asking from this one's
    ;; folder: not its lead (doom-pbk.180).
    (let ((agent-workspace--request-from
           (agent-workspace--make-agent :name "max" :role "lead" :project "/another/project/")))
      (should (equal (cadr (should-error (agent-workspace--request-actor project nil) :type 'user-error))
                     "only a lead runs the crew: max isn't in it")))
    (let ((agent-workspace--request-from max))
      (should (equal (agent-workspace--request-actor project nil) "max")))
    (should (eq (plist-get (agent-workspace-test-request--request "status" "{\"agent\":\"ada\"}") :ok) t))
    (should (agent-workspace-live-p max))
    (should-not (agent-workspace-paused-p project))
    (should-not (agent-workspace-agent-loop ada))
    (should-not (agent-workspace-test-request--said project))
    ;; The lead's.
    (should (eq (plist-get (agent-workspace-test-request--request "sleep" "{\"name\":\"ada\",\"agent\":\"max\"}") :ok) t))
    (should (eq (agent-workspace-agent-state ada) 'asleep))
    (should (eq (plist-get (agent-workspace-test-request--request "wake" "{\"name\":\"ada\",\"agent\":\"max\"}") :ok) t))
    (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
    (should (equal (agent-workspace-test-request--error "sleep" "{\"name\":\"max\",\"agent\":\"max\"}")
                   "max can't put itself to sleep: its session would end with this command"))
    (should (agent-workspace-live-p max))
    (should (equal (agent-workspace-test-request--said project)
                   '(("max" "note" "ada" "put ada to sleep")
                     ("max" "note" "ada" "woke ada"))))))

;; ====== THE SCRIPT ======

(defmacro agent-workspace-test-request--with-server (&rest body)
  "BODY with this Emacs a server only the script talks to (EMACS_SOCKET_NAME)."
  (declare (indent 0))
  `(let* ((server-socket-dir (make-temp-file "/tmp/awq-" t))
          (server-name "test")
          (process-environment
           (cons (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                 process-environment)))
     (unwind-protect
         (progn (server-start nil t) ,@body)
       (server-force-delete)
       (delete-directory server-socket-dir t))))

(defun agent-workspace-test-request--run (&rest args)
  "Run bin/agent-workspace with ARGS: (STATUS . OUTPUT). Asynchronously:
this Emacs, its server, answers it meanwhile."
  (let* ((output (generate-new-buffer " *agent-workspace-run*"))
         (process (make-process :name "agent-workspace" :buffer output
                                :command (cons agent-workspace-test-awq-script args)
                                :connection-type 'pipe :noquery t :sentinel #'agent-workspace-test-process-sentinel
                                :stderr (get-buffer-create " *agent-workspace-stderr*"))))
    (with-timeout (30 (delete-process process) (ert-fail "bin/agent-workspace didn't end"))
      (while (not (agent-workspace-test-process-ended-p process))
        (accept-process-output nil 0.02)))
    (prog1 (cons (process-exit-status process)
                 (with-current-buffer output (string-trim (buffer-string))))
      (kill-buffer output))))

(ert-deftest agent-workspace-request/out-of-reach-of-the-user-s-server ()
  "Run by scripts/test.sh, the tests can't reach the user's Emacs server:
this Emacs's socket folder, where its servers go and the scripts'
emacsclient looks, is one of its own, not one of the user's
\(TEST_USER_SOCKET_DIRS), and no EMACS_SOCKET_NAME names theirs."
  (let ((runtime (getenv "XDG_RUNTIME_DIR"))
        (users (split-string (or (getenv "TEST_USER_SOCKET_DIRS") "") ":" t)))
    (should users)
    (should runtime)
    (should (equal server-socket-dir (expand-file-name "emacs" runtime)))
    (should-not (member server-socket-dir users))
    (should-not (member (expand-file-name (format "emacs%d" (user-uid)) (or (getenv "TMPDIR") "/tmp")) users))
    (should-not (getenv "EMACS_SOCKET_NAME"))))

(ert-deftest agent-workspace-request/a-test-s-server-leaves-nothing-for-exit ()
  "A test's server stopped, nothing is left to stop as this Emacs exits:
`server-force-stop' run then would stop the server the global
`server-name' names in the global `server-socket-dir', deleting its
socket when it doesn't answer at once."
  (agent-workspace-test-request--with-server
    (should server-process))
  (should-not server-process)
  (should-not (memq #'server-force-stop kill-emacs-hook)))

(ert-deftest agent-workspace-request/the-script ()
  "bin/agent-workspace status, sleep, wake and loop through Emacs's server,
the reply JSON, exit status 0; refused: 1. From an agent's shell
\(AGENT_WORKSPACE_AGENT) whose role doesn't lead: its status, not its
sleep."
  (agent-workspace-test-request "script" nil (("ada" "builder"))
    (agent-workspace-test-request--with-server
      (let ((run (agent-workspace-test-request--run "status")))
        (should (= (car run) 0))
        (let ((reply (json-parse-string (cdr run) :object-type 'plist :array-type 'list)))
          (should (equal (mapcar (lambda (agent) (plist-get agent :name)) (plist-get reply :agents)) '("ada")))
          (should (equal (plist-get (car (plist-get reply :agents)) :words) "at the desk"))))
      (should (= (car (agent-workspace-test-request--run "sleep" "ada")) 0))
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (let ((run (agent-workspace-test-request--run "sleep" "ada")))
        (should (= (car run) 1))
        (should (equal (cdr run) "{\"ok\":false,\"error\":\"ada is asleep\"}")))
      (should (= (car (agent-workspace-test-request--run "wake" "ada")) 0))
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
      (let ((run (agent-workspace-test-request--run "loop" "ada" "off")))
        (should (= (car run) 0))
        (should (string-search "\"loop\":false" (cdr run))))
      (let ((run (agent-workspace-test-request--run "pin" "ada" "on")))
        (should (= (car run) 0))
        (should (string-search "\"pinned\":true" (cdr run)))
        (should (agent-workspace-pinned-p ada)))
      (let ((run (agent-workspace-test-request--run "hold" "ada" "on")))
        (should (= (car run) 1))
        (should (string-search "only a worker is held" (cdr run))))
      (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ada" process-environment)))
        (should (= (car (agent-workspace-test-request--run "status")) 0))
        (let ((run (agent-workspace-test-request--run "sleep" "ada")))
          (should (= (car run) 1))
          (should (equal (cdr run)
                         "{\"ok\":false,\"error\":\"only a lead runs the crew: ada's role, builder, doesn't lead\"}"))))
      (should (agent-workspace-live-p ada))
      (should (equal (agent-workspace-test-request--said project)
                     '(("shell" "note" "ada" "put ada to sleep")
                       ("shell" "note" "ada" "woke ada")
                       ("shell" "note" "ada" "pinned ada")))))))

(ert-deftest agent-workspace-request/the-script-makes-a-monitor ()
  "bin/agent-workspace monitor add through Emacs's server: a temporary
monitor made; it fires on its event (ken at rest), its text sent to ada,
and ends, its file deleted.  monitor remove: one removed before its end."
  (agent-workspace-test-request "script-monitor" nil (("ada" "builder") ("ken" "builder"))
    (agent-workspace-test-request--with-server
      (let ((run (agent-workspace-test-request--run "monitor" "add" "--name" "wait-ken" "--when" "agent-rest ken"
                                                    "--send" "ken is at rest: review his branch." "--to" "ada"
                                                    "--once")))
        (should (= (car run) 0))
        (should (string-search "\"made_by\":null" (cdr run))))
      (agent-workspace--monitors-run project)
      (should (agent-workspace-test-wait-for
               (lambda () (seq-find (lambda (prompt) (string-prefix-p "ken is at rest: review his branch." prompt))
                                    (agent-workspace-test-request--prompts "ada")))
               20))
      (should-not (file-exists-p (expand-file-name ".agent-shell/agent-workspace/monitors/wait-ken.el" project)))
      (should (= (car (agent-workspace-test-request--run "monitor" "add" "--name" "later" "--when" "stuck"
                                                         "--tell-user" "Stuck." "--for" "60"))
                 0))
      (let ((run (agent-workspace-test-request--run "monitor" "remove" "later")))
        (should (= (car run) 0))
        (should (equal (cdr run) "{\"ok\":true,\"name\":\"later\",\"removed\":true}"))))))

(ert-deftest agent-workspace-request/the-script-steers ()
  "bin/agent-workspace send --steer to ada while she works: her event
steered into her turn, the reply and the room saying so; without --steer,
queued as before."
  (unless (fboundp 'agent-shell-prompt-steer)
    (ert-skip "agent-shell has no steering (agent-shell-prompt-steer): not the pinned one"))
  (agent-workspace-test-request "script-steer" nil (("ada" "builder"))
    (with-current-buffer (agent-workspace-agent-buffer ada)
      (map-put! agent-shell--state :supports-steering t))
    (agent-workspace-test-request--with-server
      (agent-workspace-send ada "hold on" :submit t)
      (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'working)) 20))
      (let ((run (agent-workspace-test-request--run "send" "--to" "ada" "--from" "ci" "--steer" "look at the log")))
        (should (= (car run) 0))
        (should (equal (cdr run) "{\"ok\":true,\"events\":[{\"id\":1,\"to\":\"ada\",\"state\":\"steered\"}]}")))
      (should (member '("ci" "event-done" "ada" "steered into ada's turn") (agent-workspace-test-request--room project)))
      (let ((run (agent-workspace-test-request--run "send" "--to" "ada" "--from" "ci" "after it")))
        (should (= (car run) 0))
        (should (string-search "\"state\":\"queued\"" (cdr run)))))))

(ert-deftest agent-workspace-request/the-script-from-another-folder ()
  "bin/agent-workspace send --project DIR --to ada --from ci TEXT, run from
a folder outside the project: the event queued in DIR's crew, the reply
saying its project; status --project=DIR, DIR her worktree, too.  A
folder with no crew: refused (1), naming it with --project, as before
without."
  (agent-workspace-test-request "script-named" nil (("ada" "builder"))
    (agent-workspace-test-request--with-server
      (let ((default-directory (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awq-elsewhere-") t)))
            (root (directory-file-name project)))
        (let ((run (agent-workspace-test-request--run "send" "--project" project "--to" "ada" "--from" "ci" "the build broke")))
          (should (= (car run) 0))
          (should (string-prefix-p (format "{\"ok\":true,\"project\":%s,\"events\":[{\"id\":1,\"to\":\"ada\","
                                           (json-serialize root))
                                   (cdr run))))
        (should (agent-workspace-test-wait-for
                 (lambda () (seq-find (lambda (prompt) (string-search "the build broke" prompt))
                                      (agent-workspace-test-request--prompts "ada")))
                 20))
        (let ((run (agent-workspace-test-request--run "status" (concat "--project=" (agent-workspace-agent-worktree ada)))))
          (should (= (car run) 0))
          (should (equal (plist-get (json-parse-string (cdr run) :object-type 'plist) :project) root)))
        (let ((run (agent-workspace-test-request--run "status")))
          (should (= (car run) 1))
          (should (string-search "\"No crew here: not a git repository" (cdr run))))
        (let ((run (agent-workspace-test-request--run "wake" "--project" default-directory "ada")))
          (should (= (car run) 1))
          (should (string-search (format "\"No crew here (%s): not a git repository" (directory-file-name default-directory))
                                 (cdr run))))))))

(defun agent-workspace-test-request--run-from (pid-var &rest args)
  "Run bin/agent-workspace with ARGS as a command an agent's session runs:
its child, the session's process a sh whose id PID-VAR (a symbol) is set
to as it starts. (STATUS . OUTPUT)."
  (let* ((output (generate-new-buffer " *agent-workspace-run*"))
         (process (make-process :name "agent-session" :buffer output
                                ;; The script its child (not exec'd: a command after it).
                                :command (append (list "sh" "-c" "\"$0\" \"$@\"; exit $?" agent-workspace-test-awq-script) args)
                                :connection-type 'pipe :noquery t :sentinel #'agent-workspace-test-process-sentinel
                                :stderr (get-buffer-create " *agent-workspace-stderr*"))))
    (set pid-var (process-id process))
    (with-timeout (30 (delete-process process) (ert-fail "bin/agent-workspace didn't end"))
      (while (not (agent-workspace-test-process-ended-p process))
        (accept-process-output nil 0.02)))
    (prog1 (cons (process-exit-status process)
                 (with-current-buffer output (string-trim (buffer-string))))
      (kill-buffer output))))

(defvar agent-workspace-test-request--session-pid nil "The id of the process standing for ada's session.")

(ert-deftest agent-workspace-request/finish-from-its-session ()
  "An outcome from ada's session, by the script: her issue moved, its notes
as typed, from a file or stdin; the user's shell and another's issue refused,
nothing changed; a wrong use, exit 2."
  (agent-workspace-test-request "finish" t (("ada" "builder") ("rex" "reviewer"))
    (let ((id (agent-workspace-test-request--issue project "Lexer"))
          (agent-workspace-test-request--session-pid nil)
          (notes "It's \"built\": $HOME `id`\n\nSee it; and 'that'.")
          (file (make-temp-file (agent-workspace-test-tmp-file "awq-notes-"))))
      (cl-flet ((bd (actor &rest args)
                  (let ((process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
                    (apply #'agent-workspace-test--call "bd" args)))
                (now () (let ((issue (agent-workspace-test-request--bd-issue project id)))
                          (list (alist-get 'status issue) (alist-get 'assignee issue) (alist-get 'labels issue)
                                (alist-get 'notes issue)))))
        (write-region notes nil file)
        (bd "ada" "update" id "--claim")
        (cl-letf* ((pid (symbol-function 'agent-workspace--agent-pid))
                   ((symbol-function 'agent-workspace--agent-pid)
                    (lambda (agent) (if (eq agent ada) agent-workspace-test-request--session-pid (funcall pid agent)))))
          (agent-workspace-test-request--with-server
            ;; Not an agent's.
            (let ((run (agent-workspace-test-request--run "finish" id "--outcome" "done")))
              (should (= (car run) 1))
              (should (string-search "only an agent of the crew reports an outcome" (cdr run))))
            (dolist (wrong '(("finish") ("finish" "--outcome") ("finish" "a" "b" "--outcome" "done")
                             ("finish" "--outcome" "done" "--nope")
                             ("finish" "--outcome" "done" "--notes" "a" "--notes-file" "b")
                             ("finish" "--outcome" "done" "--notes-file" "/nowhere/at-all")))
              (should (= 2 (car (apply #'agent-workspace-test-request--run wrong)))))
            (should (equal (seq-take (now) 2) '("in_progress" "ada")))
            (cl-flet ((finish (&rest args)
                        (let ((run (apply #'agent-workspace-test-request--run-from 'agent-workspace-test-request--session-pid
                                          "finish" args)))
                          (cons (car run) (json-parse-string (cdr run) :object-type 'plist)))))
              (let ((run (finish "--outcome=done" "--notes-file" file)))
                (should (= (car run) 0))
                (should (equal (list (plist-get (cdr run) :issue) (plist-get (cdr run) :role)) (list id "reviewer"))))
              (should (equal (now) (list "open" nil '("review") notes)))
              ;; Gone: the same again changes nothing.
              (let ((run (finish id "--outcome" "done" "--notes" "Again")))
                (should (= (car run) 1))
                (should (string-search "it has moved" (plist-get (cdr run) :error))))
              (should (equal (now) (list "open" nil '("review") notes))))))))))

(ert-deftest agent-workspace-request/move-from-a-lead-or-your-shell ()
  "An issue nobody works on, moved by the script: from the lead's session as
the lead, back from the reviewers to the builders, nobody's; from your shell
as you."
  (agent-workspace-test-request "move" t (("max" "lead") ("ada" "builder") ("rex" "reviewer"))
    (let ((id (agent-workspace-test-request--issue project "Lexer"))
          (agent-workspace-test-request--session-pid nil))
      (cl-flet ((now () (let ((issue (agent-workspace-test-request--bd-issue project id)))
                          (list (alist-get 'status issue) (alist-get 'assignee issue) (alist-get 'labels issue)
                                (alist-get 'notes issue)))))
        (agent-workspace-test--call "bd" "update" id "--remove-label" "build" "--add-label" "review")
        (cl-letf* ((pid (symbol-function 'agent-workspace--agent-pid))
                   ((symbol-function 'agent-workspace--agent-pid)
                    (lambda (agent) (if (eq agent max) agent-workspace-test-request--session-pid (funcall pid agent)))))
          (agent-workspace-test-request--with-server
            (let ((run (agent-workspace-test-request--run-from 'agent-workspace-test-request--session-pid
                                                               "move" id "--outcome" "changes" "--notes" "It's \"slow\"")))
              (should (= (car run) 0))
              (should (equal (plist-get (json-parse-string (cdr run) :object-type 'plist) :role) "builder")))
            (should (equal (now) (list "open" nil '("build") "It's \"slow\"")))
            (setq agent-workspace-test-request--session-pid nil)
            (should (= (car (agent-workspace-test-request--run "move" id "--outcome=done")) 0))
            (should (equal (seq-take (now) 3) (list "open" nil '("review")))))))
      (should (equal (mapcar #'car (seq-filter (lambda (entry) (string-match-p (format "\\`\\(?:sent\\|handed\\) %s " id)
                                                                                 (or (nth 3 entry) "")))
                                               (agent-workspace-test-request--room project)))
                     '("max" "you"))))))

(ert-deftest agent-workspace-request/take-and-repository-from-its-session ()
  "From ada's session, by the script: an issue taken, hers in bd and sent her;
then another refused, and a repository no role lists.  From the user's shell:
refused, nothing changed."
  (agent-workspace-test-request "take" t (("ada" "builder"))
    (let ((id (agent-workspace-test-request--issue project "Lexer"))
          (other (agent-workspace-test-request--issue project "Parser"))
          (agent-workspace-test-request--session-pid nil))
      (cl-letf* ((pid (symbol-function 'agent-workspace--agent-pid))
                 ((symbol-function 'agent-workspace--agent-pid)
                  (lambda (agent) (if (eq agent ada) agent-workspace-test-request--session-pid (funcall pid agent)))))
        (agent-workspace-test-request--with-server
          (pcase-dolist (`(,args ,said) `((("take" ,id) "only an agent of the crew takes an issue")
                                          (("repository" "ui") "only an agent of the crew adds one")))
            (let ((run (apply #'agent-workspace-test-request--run args)))
              (should (= (car run) 1))
              (should (string-search said (cdr run)))))
          (should (equal (alist-get 'status (agent-workspace-test-request--bd-issue project id)) "open"))
          (cl-flet ((run (&rest args)
                      (let ((run (apply #'agent-workspace-test-request--run-from
                                        'agent-workspace-test-request--session-pid args)))
                        (cons (car run) (json-parse-string (cdr run) :object-type 'plist)))))
            (let ((run (run "take" id)))
              (should (= (car run) 0))
              (should (equal (list (plist-get (cdr run) :issue) (plist-get (cdr run) :title)) (list id "Lexer"))))
            (let ((issue (agent-workspace-test-request--bd-issue project id)))
              (should (equal (list (alist-get 'status issue) (alist-get 'assignee issue)) '("in_progress" "ada"))))
            (should (equal (agent-workspace-agent-issue ada) id))
            (should (agent-workspace-test-wait-for
                     (lambda () (seq-find (lambda (prompt) (string-prefix-p (format "Work on %s: Lexer" id) prompt))
                                          (agent-workspace-test-request--prompts "ada")))
                     20))
            (let ((run (run "take" other)))
              (should (= (car run) 1))
              (should (string-search (format "you hold %s" id) (plist-get (cdr run) :error))))
            (let ((run (run "repository" "nope")))
              (should (= (car run) 1))
              (should (string-search "No role of this project lists a repository nope" (plist-get (cdr run) :error))))))))))

(ert-deftest agent-workspace-request/who-asks-is-where-it-comes-from ()
  "A command ada's session runs is hers, whatever its shell says: its
AGENT_WORKSPACE_AGENT unset, or the lead's name, give, wake, sleep, loop,
new and crew refused (she doesn't lead), nothing done; send --from
refused, a send her message, not ken's. Yours: done, from her worktree
too (your terminal there isn't her session) (doom-pbk.148)."
  (agent-workspace-test-request "who" nil (("max" "lead") ("ada" "builder") ("ken" "builder"))
    (cl-letf* ((pid (symbol-function 'agent-workspace--agent-pid))
               ((symbol-function 'agent-workspace--agent-pid)
                (lambda (agent) (if (eq agent ada) agent-workspace-test-request--session-pid (funcall pid agent)))))
      (agent-workspace-test-request--with-server
        (let ((refused "{\"ok\":false,\"error\":\"only a lead runs the crew: ada's role, builder, doesn't lead\"}"))
          (dolist (env '(nil "AGENT_WORKSPACE_AGENT=max" "AGENT_WORKSPACE_AGENT="))
            (let ((process-environment (cons (or env "AGENT_WORKSPACE_AGENT") process-environment)))
              (dolist (args '(("sleep" "ken") ("wake" "ken") ("loop" "ken" "on") ("give" "demo-1" "--to" "ken")
                              ("move" "demo-1" "--outcome" "done")
                              ("new" "--role" "builder") ("crew" "pair")))
                (let ((run (apply #'agent-workspace-test-request--run-from 'agent-workspace-test-request--session-pid args)))
                  (should (= (car run) 1))
                  (should (equal (cdr run) refused))))
              ;; Not an event from a source.
              (let ((run (agent-workspace-test-request--run-from 'agent-workspace-test-request--session-pid "send" "--to" "ken" "--from" "ci" "hi")))
                (should (= (car run) 1))
                (should (string-search "--from is for scripts outside the agents' sessions; from ada's" (cdr run))))))
          (should (agent-workspace-live-p ken))
          (should-not (agent-workspace-agent-loop ken))
          (should (= (length (agent-workspace-agents project)) 3))
          (should-not (agent-workspace-test-request--said project))
          ;; Her message, though her shell says ken.
          (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ken" process-environment)))
            (should (= (car (agent-workspace-test-request--run-from 'agent-workspace-test-request--session-pid "send" "--to" "max" "who are you?")) 0)))
          (should (agent-workspace-test-wait-for (lambda () (seq-find (lambda (prompt) (string-prefix-p "Message from ada (builder)" prompt))
                                                       (agent-workspace-test-request--prompts "max")))
                                  20))
          ;; Yours: done, from her worktree too.
          (setq agent-workspace-test-request--session-pid nil)
          (let ((default-directory (agent-workspace-agent-worktree ada)))
            (should (= (car (agent-workspace-test-request--run "sleep" "ken")) 0)))
          (should (eq (agent-workspace-agent-state ken) 'asleep))
          ;; The whole crew, by the script too.
          (let ((run (agent-workspace-test-request--run "pause" "--now")))
            (should (= (car run) 0))
            (should (string-search "\"state\":\"paused\"" (cdr run))))
          (should (agent-workspace-paused-p project))
          (should (= (car (agent-workspace-test-request--run "resume")) 0))
          (should-not (agent-workspace-paused-p project)))))))

(ert-deftest agent-workspace-request/the-script-s-wrong-uses ()
  "status, flows, monitors, crew-save, give, wake, sleep and loop used wrong,
--project without its folder too: 2, saying what's wrong, no Emacs asked."
  (let ((process-environment (cons "EMACS_SOCKET_NAME=/tmp/no-such-agent-workspace-server"
                                   process-environment)))
    (dolist (case '((("status" "x") "status: unknown argument \\\"x\\\"; agent-workspace status")
                    (("monitors" "x") "monitors: unknown argument \\\"x\\\"; agent-workspace monitors")
                    (("flows" "--all") "flows: unknown argument \\\"--all\\\"; agent-workspace flows [NAME]")
                    (("flows" "ticket" "alert") "flows: unknown argument \\\"alert\\\"")
                    (("crew-save" "full") "crew-save: unknown argument \\\"full\\\"; agent-workspace crew-save")
                    (("crew-save" "--project") "--project: give it a value")
                    (("give") "give: which issue? agent-workspace give ISSUE --to NAME")
                    (("give" "demo-1") "give: to whom? agent-workspace give demo-1 --to NAME")
                    (("give" "demo-1" "--to") "--to: give it a value")
                    (("give" "demo-1" "demo-2" "--to" "ada") "give: unknown argument \\\"demo-2\\\"")
                    (("give" "demo-1" "--for" "ada") "give: unknown argument \\\"--for\\\"")
                    (("move") "move: which issue? agent-workspace move ISSUE --outcome NAME")
                    (("move" "demo-1") "move: which outcome? agent-workspace move ISSUE --outcome NAME")
                    (("move" "demo-1" "demo-2" "--outcome" "done") "move: unknown argument \\\"demo-2\\\"")
                    (("take") "take: which issue? agent-workspace take ISSUE")
                    (("take" "--now") "take: unknown argument \\\"--now\\\"")
                    (("take" "demo-1" "demo-2") "take: unknown argument \\\"demo-2\\\"")
                    (("repository") "repository: which one? agent-workspace repository NAME")
                    (("repository" "ui" "flow") "repository: unknown argument \\\"flow\\\"")
                    (("wake") "wake: whom? agent-workspace wake NAME")
                    (("sleep" "ada" "ken") "sleep: unknown argument \\\"ken\\\"; agent-workspace sleep NAME")
                    (("sleep" "--all") "sleep: unknown argument \\\"--all\\\"")
                    (("loop") "loop: whose? agent-workspace loop NAME on|off")
                    (("loop" "ada") "loop: on or off? agent-workspace loop ada on|off")
                    (("loop" "ada" "yes") "loop: \\\"yes\\\" isn't on or off; agent-workspace loop ada on|off")
                    (("loop" "ada" "on" "now") "loop: unknown argument \\\"now\\\"")
                    (("pin") "pin: whose? agent-workspace pin NAME on|off")
                    (("pin" "ada") "pin: on or off? agent-workspace pin ada on|off")
                    (("hold") "hold: whose? agent-workspace hold NAME on|off")
                    (("hold" "ada" "yes") "hold: \\\"yes\\\" isn't on or off; agent-workspace hold ada on|off")
                    (("pause" "now") "pause: unknown argument \\\"now\\\"; agent-workspace pause [--now]")
                    (("pause" "--now" "ada") "pause: unknown argument \\\"ada\\\"")
                    (("resume" "ada") "resume: unknown argument \\\"ada\\\"; agent-workspace resume")
                    (("status" "--project") "--project: give it a value")
                    (("send" "--project=" "--to" "ada" "hi") "--project: give it a value")
                    (("new" "--role" "builder" "--project") "--project: give it a value")
                    (("wake" "--project" "/x" "ada" "ken") "wake: unknown argument \\\"ken\\\"")
                    (("monitor") "monitor: add or remove")
                    (("monitor" "add" "--name" "x") "monitor add: when does it fire? --when EVENT")
                    (("monitor" "add" "--name" "x" "--when" "stuck") "monitor add: what does it do?")
                    (("monitor" "add" "--name" "x" "--when" "stuck" "--tell-user" "Hi.")
                     "monitor add: how does it end? --once, --for MINUTES or --until WHEN")
                    (("monitor" "add" "--name" "x" "--when" "stuck" "--tell-user" "Hi." "--for" "soon")
                     "--for: whole minutes, not \\\"soon\\\"")
                    (("monitor" "add" "--when" "stuck" "--soon") "monitor add: unknown argument \\\"--soon\\\"")
                    (("monitor" "remove") "monitor remove: which one? agent-workspace monitor remove NAME")
                    (("monitor" "remove" "a" "b") "monitor remove: unknown argument \\\"b\\\"")
                    (("fly") "operations: new, done, crew, crew-save, send, status, flows, monitors, monitor, give, finish, move, take, repository, wake, sleep, loop, pin, hold, pause, resume, suite")
                    (("suite" "make") "suite: unknown argument \\\"make\\\"; agent-workspace suite [--name NAME] [--no-wait]")
                    (("suite" "--name") "--name: give it a value")))
      (let ((run (apply #'agent-workspace-test-request--run (car case))))
        (should (= (car run) 2))
        (should (string-search (cadr case) (cdr run)))))
    ;; Well used, with no Emacs to ask: 3.
    (should (= (car (agent-workspace-test-request--run "status")) 3))))

;; ====== A PLACE FOR A TEST SUITE ======

(defvar agent-workspace-test-request--suites nil "The stand-in suites' processes, this test's.")

(defun agent-workspace-test-request--client (project max)
  "A stand-in emacsclient beside PROJECT answering that MAX suites may run."
  (let ((file (concat (directory-file-name project) "-client")))
    (with-temp-file file
      (insert "#!/bin/sh\n"
              "dir=$(printf '%s' \"$*\" | sed 's/.*(agent-workspace-request \"\\([^\"]*\\)\").*/\\1/')\n"
              (format "echo '{\"ok\":true,\"max\":%d}' >\"$dir/reply\"\n" max)))
    (set-file-modes file #o755)
    file))

(defun agent-workspace-test-request--suite (agent name &optional then)
  "A stand-in suite of AGENT's, NAME: a shell that asks for a place, says
\"started\", then does THEN (a minute's sleep).  Its process, all it and
the script say in its buffer."
  (let* ((process-environment (cons (concat "AGENT_WORKSPACE_AGENT=" agent) process-environment))
         (process (make-process :name name :buffer (generate-new-buffer " *suite*") :noquery t
                                :connection-type 'pipe :sentinel #'ignore
                                :command (list "bash" "-c"
                                               (concat "\"$1\" suite --name \"$2\" 2>&1 && echo started; "
                                                       (or then "exec sleep 60"))
                                               "suite" agent-workspace-test-awq-script name))))
    (push process agent-workspace-test-request--suites)
    process))

(defun agent-workspace-test-request--suite-says (process text)
  "Wait for the stand-in suite PROCESS to say TEXT: non-nil if it does."
  (agent-workspace-test-wait-for
   (lambda ()
     (accept-process-output nil 0.02)
     (with-current-buffer (process-buffer process) (string-search text (buffer-string))))
   20))

(defmacro agent-workspace-test-request--with-suites (name max &rest body)
  "BODY in a git project NAME (`project') whose Emacs, a stand-in, says that
MAX suites run at once; its suites killed after."
  (declare (indent 2))
  `(let* ((project (agent-workspace-test-request--project ,name))
          (default-directory project)
          (agent-workspace-test-request--suites nil)
          (process-environment (append (list (concat "EMACSCLIENT=" (agent-workspace-test-request--client project ,max))
                                             "AGENT_WORKSPACE_SUITE_POLL=0.1")
                                       process-environment)))
     (unwind-protect
         (progn ,@body)
       (dolist (process agent-workspace-test-request--suites)
         (when (process-live-p process) (signal-process process 'KILL))
         (kill-buffer (process-buffer process))))))

(ert-deftest agent-workspace-request/a-third-suite-waits ()
  "Two places taken, a third suite waits, saying who holds them, and starts
once one is killed (SIGKILL: nothing of it gives the place back); a
fourth, asking not to wait, is refused."
  (agent-workspace-test-request--with-suites "suites" 2
    (let ((ken (agent-workspace-test-request--suite "ken" "make test"))
          linus ada)
      (should (agent-workspace-test-request--suite-says ken "started"))
      (setq linus (agent-workspace-test-request--suite "linus" "make e2e"))
      (should (agent-workspace-test-request--suite-says linus "started"))
      (setq ada (agent-workspace-test-request--suite "ada" "make all"))
      (should (agent-workspace-test-request--suite-says ada "Waiting for a place for a test suite (2 at once): "))
      (should (agent-workspace-test-request--suite-says ada "ken runs make test (since "))
      (should (agent-workspace-test-request--suite-says ada "linus runs make e2e (since "))
      (let* ((process-environment (cons "AGENT_WORKSPACE_AGENT=max" process-environment))
             (run (agent-workspace-test-request--run "suite" "--no-wait")))
        (should (= (car run) 1))
        (should (string-search "no place for a test suite (2 at once): ken runs make test" (cdr run)))
        (should (string-search "ada waits with make all" (cdr run))))
      (sleep-for 0.5)
      (should-not (with-current-buffer (process-buffer ada) (string-search "started" (buffer-string))))
      (signal-process ken 'KILL)
      (should (agent-workspace-test-request--suite-says ada "started"))
      (should (process-live-p linus)))))

(ert-deftest agent-workspace-request/suites-asking-at-once ()
  "Eight suites asking at the same time, two places: each runs, never more
than two at once."
  (agent-workspace-test-request--with-suites "suites-many" 2
    (let* ((log (concat (directory-file-name project) "-runs"))
           (then (format "echo + >>%s; sleep 0.3; echo - >>%s" log log))
           (running 0) (most 0) (ran 0))
      (ignore-errors (delete-file log))
      (dotimes (n 8) (agent-workspace-test-request--suite (format "a%d" n) "suite" then))
      (should (agent-workspace-test-wait-for
               (lambda ()
                 (accept-process-output nil 0.02)
                 (not (seq-some #'process-live-p agent-workspace-test-request--suites)))
               60))
      (dolist (line (split-string (with-temp-buffer (insert-file-contents log) (buffer-string)) "\n" t))
        (if (equal line "+")
            (setq ran (1+ ran) running (1+ running) most (max most running))
          (setq running (1- running))))
      (should (= ran 8))
      (should (= most 2)))))

(ert-deftest agent-workspace-request/a-suite-s-own-place ()
  "What a suite runs asks for no second place, one place in all; a worktree
of the project has its places, and so has a folder elsewhere, by
AGENT_WORKSPACE_PROJECT or --project; a waiting suite stopped waits no
more."
  (agent-workspace-test-request--with-suites "suites-own" 1
    (let* ((worktree (concat (directory-file-name project) "-tree"))
           (elsewhere (agent-workspace-test-request--project "suites-elsewhere"))
           (ken (agent-workspace-test-request--suite
                 "ken" "outer" (format "bash -c '%s suite --no-wait && echo inner'; exec sleep 60"
                                       agent-workspace-test-awq-script))))
      (should (agent-workspace-test-request--suite-says ken "inner"))
      (when (file-exists-p worktree) (delete-directory worktree t))
      (call-process "git" nil nil nil "worktree" "add" "-q" "--detach" worktree)
      (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ada" process-environment)))
        (let ((default-directory (file-name-as-directory worktree)))
          (should (= (car (agent-workspace-test-request--run "suite" "--no-wait")) 1)))
        (let ((default-directory elsewhere))
          (should (= (car (agent-workspace-test-request--run "suite" "--no-wait" "--project" project)) 1))
          (let ((process-environment (cons (concat "AGENT_WORKSPACE_PROJECT=" (directory-file-name project))
                                           process-environment)))
            (should (= (car (agent-workspace-test-request--run "suite" "--no-wait")) 1)))
          (should-not (file-exists-p (expand-file-name ".agent-shell" elsewhere)))))
      (let ((linus (agent-workspace-test-request--suite "linus" "next")))
        (should (agent-workspace-test-request--suite-says linus "ken runs outer"))
        (signal-process linus 'KILL)
        (should (agent-workspace-test-wait-for (lambda () (not (process-live-p linus))) 10)))
      (let ((ada (agent-workspace-test-request--suite "ada" "last")))
        (should (agent-workspace-test-request--suite-says ada "ken runs outer"))
        (should-not (with-current-buffer (process-buffer ada) (string-search "linus" (buffer-string))))
        (signal-process ken 'TERM)
        (should (agent-workspace-test-request--suite-says ada "started"))))))

(ert-deftest agent-workspace-request/a-suite-s-wait-killed ()
  "A script whose command waiting for a place was killed (SIGKILL) has none:
asking again, it waits, for the suite that runs alone, then starts."
  (agent-workspace-test-request--with-suites "suites-killed" 1
    (let ((ken (agent-workspace-test-request--suite "ken" "first")) ada)
      (should (agent-workspace-test-request--suite-says ken "started"))
      (setq ada (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ada" process-environment)))
                  (make-process :name "ada" :buffer (generate-new-buffer " *suite*") :noquery t
                                :connection-type 'pipe :sentinel #'ignore
                                :command (list "bash" "-c"
                                               "\"$1\" suite >/dev/null 2>&1 & sleep 1.5; kill -9 $!; wait
echo again; \"$1\" suite --name second 2>&1 && echo started; exec sleep 60"
                                               "suite" agent-workspace-test-awq-script))))
      (push ada agent-workspace-test-request--suites)
      (should (agent-workspace-test-request--suite-says ada "(1 at once): ken runs first (since "))
      (should-not (with-current-buffer (process-buffer ada) (string-match-p "ada waits\\|started" (buffer-string))))
      (signal-process ken 'KILL)
      (should (agent-workspace-test-request--suite-says ada "started")))))

(ert-deftest agent-workspace-request/a-suite-without-emacs-or-a-crew ()
  "With no Emacs to ask, the last limit it said holds, 2 before any.
Outside an agent's shell, a suite takes no place and never waits."
  (agent-workspace-test-request--with-suites "suites-alone" 1
    (let ((process-environment (append '("EMACSCLIENT=/no/such/emacsclient") process-environment)))
      (should (equal (agent-workspace-test-request--run "suite") '(0 . "{\"ok\":true,\"held\":false,\"waited\":0}")))
      (should-not (file-exists-p (expand-file-name ".agent-shell" project)))
      (dolist (agent '("ken" "linus"))
        (should (agent-workspace-test-request--suite-says (agent-workspace-test-request--suite agent "it") "started")))
      (should (agent-workspace-test-request--suite-says
               (agent-workspace-test-request--suite "ada" "it") "(2 at once): ")))
    ;; Emacs back: 1; gone again: still 1.
    (should (agent-workspace-test-request--suite-says (agent-workspace-test-request--suite "ada" "it") "(1 at once): "))
    (let ((process-environment (append '("EMACSCLIENT=/no/such/emacsclient") process-environment)))
      (should (agent-workspace-test-request--suite-says
               (agent-workspace-test-request--suite "ada" "it") "(1 at once): ")))))

(ert-deftest agent-workspace-request/the-suites-limit ()
  "The limit is the project's crew.json's, else the user's setting, with
scaling off, asked as each suite starts, through Emacs's server."
  (agent-workspace-test-request "suites-limit" nil ()
    (let ((agent-workspace-scaling-max-test-suites 3)
          (process-environment (cons "AGENT_WORKSPACE_SUITE_POLL=0.1" process-environment))
          (agent-workspace-test-request--suites nil))
      (should-not (plist-get (agent-workspace-scaling-options project) :enabled))
      (should (equal (agent-workspace-test-request--request "suite") '(:ok t :max 3)))
      (agent-workspace-crew-setting-set project 'scaling 'max_test_suites 1)
      (should (equal (agent-workspace-test-request--request "suite") '(:ok t :max 1)))
      (unwind-protect
          (agent-workspace-test-request--with-server
            (should (agent-workspace-test-request--suite-says (agent-workspace-test-request--suite "ken" "it") "started"))
            (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ada" process-environment)))
              (should (= (car (agent-workspace-test-request--run "suite" "--no-wait")) 1))
              (agent-workspace-crew-setting-set project 'scaling 'max_test_suites 2)
              (should (= (car (agent-workspace-test-request--run "suite" "--no-wait")) 0))))
        (dolist (process agent-workspace-test-request--suites)
          (when (process-live-p process) (signal-process process 'KILL))
          (kill-buffer (process-buffer process)))))))

(provide 'agent-workspace-request-tests)

;;; agent-workspace-request-tests.el ends here
