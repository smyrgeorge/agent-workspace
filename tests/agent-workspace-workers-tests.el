;;; agent-workspace-workers-tests.el --- Tests for Agent workspace: workers  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-workers.el, and what each other part does with a worker:
;; an agent with no role of its own.  Given an issue (by the coordinator, by
;; you, taken by it), it takes the role of the issue's step, in a fresh
;; session with that role's prompt, tools, model and kind; its issue gone, it
;; has none.  What's refused it, and why; its role while its crew is started
;; again; a role's max; what each part of the app calls it; who a message or
;; a monitor for a role reaches.  Issues on the stand-in bd, agents the
;; stand-in, or records where no session is needed.

;;; Code:

(require 'agent-workspace-test-helper)
(require 'agent-workspace-coordinator-dispatch-helper)


;; ====== HELPERS ======

(defun agent-workspace-test-workers--roles (project &optional max)
  "PROJECT's own roles: a builder and a reviewer, each unlike the other.
Their kinds, models, tools and prompts; MAX: the builder's max."
  (let ((dir (expand-file-name ".agent-workspace/roles/" project)))
    (make-directory dir t)
    (write-region (concat "---\ndescription: builds\nlabels: build\nhands-to: reviewer\nkind: mock-claude\nmodel: haiku\n"
                          "tools: Read, Edit\ndeny: Bash(git push:*)\n"
                          (if max (format "max: %d\n" max) "")
                          "---\nYou build things.\n")
                  nil (expand-file-name "builder.md" dir))
    (write-region (concat "---\ndescription: reviews\nlabels: review\nreturns-to: builder\nkind: mock-other\nmodel: opus\n"
                          "tools: Read\ndeny: Edit\n---\nYou review things.\n")
                  nil (expand-file-name "reviewer.md" dir))))

(defmacro agent-workspace-test-workers (name &rest body)
  "BODY in a new project NAME (`project'), its roles the tests' own.
Its issues the stand-in bd's.  A worker with no issue is of the kind mock, a
builder mock-claude, a reviewer mock-other: both given Claude Code's options."
  (declare (indent 1))
  `(agent-workspace-test-with-four-starters
     (agent-workspace-test-dispatch--with-crew ,name
       (agent-workspace-test-workers--roles project)
       (let* ((agent-workspace-kind 'mock)
              (agent-workspace-kinds
               (append agent-workspace-kinds
                       '((mock-other :config agent-shell-mock-agent-make-agent-config :claude-code t)))))
         ,@body))))

(defun agent-workspace-test-workers--create (name)
  "A worker NAME, at the desk."
  (let ((agent (agent-workspace-create :worker t :name name)))
    (agent-workspace-test-dispatch--all-in (list agent) 'desk 20)
    agent))

(defun agent-workspace-test-workers--told (name method)
  "The params of each METHOD the agent NAME's stand-in got, in order."
  (cl-loop for entry in (agent-workspace-test-dispatch--log-entries)
           when (and (equal (plist-get entry :agent) name) (equal (plist-get entry :method) method))
           collect (plist-get entry :params)))

(defun agent-workspace-test-workers--prompt (params)
  "The system prompt of a session/new's PARAMS."
  (mapconcat (lambda (block) (plist-get block :text)) (plist-get (plist-get params :systemPrompt) :content) ""))

(defun agent-workspace-test-workers--holding (agent id role)
  "Wait for AGENT to work on issue ID, in ROLE."
  (should (agent-workspace-test-dispatch--wait
           (lambda () (and (equal (agent-workspace-agent-issue agent) id)
                           (eq (agent-workspace-agent-state agent) 'working)
                           (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent))))))
  (should (equal (agent-workspace-agent-role agent) role)))

(defun agent-workspace-test-workers--finish (agent outcome)
  "The reply to AGENT's OUTCOME."
  (let ((reply nil))
    (agent-workspace-finish agent outcome (lambda (got) (setq reply got)) :notes "Its notes")
    (should (agent-workspace-test-dispatch--wait (lambda () reply) 20))
    (should (eq (plist-get reply :ok) t))
    reply))

(defun agent-workspace-test-workers--record (project name role &rest slots)
  "A worker NAME of PROJECT, a record in no crew, in ROLE or none.
SLOTS: `agent-workspace--make-agent's."
  (let ((agent (apply #'agent-workspace--make-agent :name name :role role :project project
                      (append slots '(:state desk :colour "blue")))))
    (agent-workspace--worker-set agent t)
    agent))

(defmacro agent-workspace-test-workers--crew (crew &rest body)
  "BODY in the project \"/p/\", its crew CREW, records; no bd, no session.
CREW: (NAME ROLE . SLOTS) each, a worker with :worker t in SLOTS."
  (declare (indent 1))
  `(let ((project "/p/")
         (agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--apps (make-hash-table :test #'equal)))
     (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore)
               ((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-flows--roles))
               ((symbol-function 'agent-workspace--root) #'identity))
       (puthash project
                (mapcar (pcase-lambda (`(,name ,role . ,slots))
                          (let ((worker (plist-get slots :worker)))
                            (cl-remf slots :worker)
                            (if worker
                                (apply #'agent-workspace-test-workers--record project name role slots)
                              (apply #'agent-workspace--make-agent :name name :role role :project project
                                     (append slots '(:state desk :colour "green"))))))
                        ,crew)
                agent-workspace--crews)
       (cl-flet ((agent (name) (agent-workspace-agent name project)))
         (ignore #'agent)
         ,@body))))

;; ====== ISSUE AFTER ISSUE ======

(ert-deftest agent-workspace-workers/a-build-then-a-review ()
  "One worker, looping, builds an issue, then reviews another: each in a fresh
session, with that role's prompt, tools, model and kind.  With no issue it
has no role and a plain session, which stays once its issue left it."
  (agent-workspace-test-workers "workers-two"
    (let ((bob (agent-workspace-test-workers--create "bob")))
      (should (agent-workspace-worker-p bob))
      (should-not (agent-workspace-agent-role bob))
      (should (eq (agent-workspace-agent-kind bob) 'mock))
      ;; Nothing of a role's in its first session.
      (let ((told (agent-workspace-test-workers--prompt
                   (car (agent-workspace-test-workers--told "bob" "session/new")))))
        (should (string-search "You are bob, a worker" told))
        (should-not (string-match-p "nil\\|You build\\|You review" told)))
      (let ((build (agent-workspace-test-dispatch--issue project "close: the lexer" "build" 1))
            (review (agent-workspace-test-dispatch--issue project "close: the parser" "review" 2)))
        (agent-workspace-loop-set bob t)
        (should (equal (agent-workspace-test-dispatch--closed project build) "closed"))
        (should (equal (agent-workspace-test-dispatch--closed project review) "closed"))
        (agent-workspace-test-dispatch--all-in (list bob) 'nap)
        ;; Each in a session of its own, after its plain one.
        (should (equal (mapcar (lambda (prompts) (mapcar (lambda (prompt) (substring prompt 0 (length "Work on demo-1"))) prompts))
                               (agent-workspace-test-dispatch--sessions "bob"))
                       (list nil (list (concat "Work on " build)) (list (concat "Work on " review)))))
        (pcase-let ((`(,_ ,first ,second) (agent-workspace-test-workers--told "bob" "session/new")))
          (let ((prompt (agent-workspace-test-workers--prompt first))
                (options (plist-get (plist-get (plist-get first :_meta) :claudeCode) :options)))
            (should (string-search "You are bob, a worker, the builder for the issue you hold" prompt))
            (should (string-search "You build things." prompt))
            (should (member "Edit" (plist-get options :allowedTools)))
            (should (member "Bash(git push:*)" (plist-get options :disallowedTools))))
          (let ((prompt (agent-workspace-test-workers--prompt second))
                (options (plist-get (plist-get (plist-get second :_meta) :claudeCode) :options)))
            (should (string-search "You are bob, a worker, the reviewer for the issue you hold" prompt))
            (should (string-search "You review things." prompt))
            (should-not (string-search "You build things." prompt))
            (should (member "Read" (plist-get options :allowedTools)))
            (should-not (member "Edit" (plist-get options :allowedTools)))
            (should (member "Edit" (plist-get options :disallowedTools)))
            (should-not (member "Bash(git push:*)" (plist-get options :disallowedTools)))))
        (should (eq (agent-workspace-agent-kind bob) 'mock-other))
        (should (equal (seq-uniq (mapcar (lambda (params) (plist-get params :modelId))
                                         (agent-workspace-test-workers--told "bob" "session/set_model")))
                       '("haiku" "opus"))))
      ;; Its issue closed: no role, its session there still.
      (should-not (agent-workspace-agent-role bob))
      (should-not (agent-workspace-agent-issue bob))
      (should (agent-workspace-live-p bob))
      (should (equal (agent-workspace-session-role bob) "reviewer")))))

(ert-deftest agent-workspace-workers/its-own-change-reviewed-afresh ()
  "A worker hands on what it built, in the middle of its turn: it has no role
from then on, but the rest of the turn keeps the session's rules, its log's
lines the builder's.  Then it's given the review: a fresh session, though it
worked on that issue; given back to it as it is, the same role: the same one."
  (agent-workspace-test-workers "workers-own"
    (let* ((bob (agent-workspace-test-workers--create "bob"))
           (id (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 1)))
      (agent-workspace-give-issue bob id "hold: the lexer" "task")
      (agent-workspace-test-workers--holding bob id "builder")
      (let ((buffer (agent-workspace-agent-buffer bob)))
        (should (equal (plist-get (agent-workspace-test-workers--finish bob "done") :role) "reviewer"))
        ;; Handed on, its turn not over.
        (should (eq (agent-workspace-agent-state bob) 'working))
        (should-not (agent-workspace-agent-role bob))
        (should (equal (agent-workspace-session-role bob) "builder"))
        (should (eq (agent-workspace-agent-buffer bob) buffer))
        (should (equal (plist-get (agent-workspace--role-on bob) :tools) '("Read" "Edit")))
        (agent-workspace-test-dispatch--stop-turn bob)
        (should (eq (agent-workspace-agent-buffer bob) buffer)))
      ;; The end of that turn, and the move: the role the work was done in.
      (let ((entries (seq-filter (lambda (entry) (equal (plist-get entry :agent) "bob"))
                                 (reverse (agent-workspace-log-entries project)))))
        (should (equal (plist-get (seq-find (lambda (entry) (eq (plist-get entry :kind) 'move)) entries) :role) "builder"))
        (let ((after (cdr (seq-drop-while (lambda (entry) (not (eq (plist-get entry :kind) 'move))) entries))))
          (should (seq-some (lambda (entry) (plist-get entry :state)) after))
          (dolist (entry after)
            (should (equal (plist-get entry :role) "builder")))))
      ;; Its own change's review.
      (agent-workspace-give-issue bob id "hold: the lexer" "task")
      (should (agent-workspace-test-dispatch--wait
               (lambda () (= (length (agent-workspace-test-dispatch--prompts "bob")) 2))))
      (agent-workspace-test-workers--holding bob id "reviewer")
      (should (equal (mapcar #'length (agent-workspace-test-dispatch--sessions "bob")) '(0 1 1)))
      (should (string-search "You review things."
                             (agent-workspace-test-workers--prompt
                              (car (last (agent-workspace-test-workers--told "bob" "session/new"))))))
      ;; Given back, then to it again: the same role, its work there.
      (agent-workspace-test-workers--finish bob "hand-back")
      (should-not (agent-workspace-agent-role bob))
      (agent-workspace-test-dispatch--stop-turn bob)
      (agent-workspace-give-issue bob id "hold: the lexer" "task")
      (should (agent-workspace-test-dispatch--wait
               (lambda () (= (length (agent-workspace-test-dispatch--prompts "bob")) 3))))
      (agent-workspace-test-workers--holding bob id "reviewer")
      (should (equal (mapcar #'length (agent-workspace-test-dispatch--sessions "bob")) '(0 1 2))))))

(ert-deftest agent-workspace-workers/started-again-with-its-crew ()
  "A worker holding an issue as Emacs stops: crew.json has it a worker, with
its role; started again, it's in that role with that issue, its session too.
One whose issue left it meanwhile has none; one with no issue, none."
  (agent-workspace-test-workers "workers-restart"
                                (let ((one (agent-workspace-test-dispatch--issue project "hold: the lexer" "review" 1))
                                      (two (agent-workspace-test-dispatch--issue project "hold: the parser" "build" 1)))
                                  (let ((bob (agent-workspace-test-workers--create "bob"))
                                        (cid (agent-workspace-test-workers--create "cid")))
                                    (agent-workspace-test-workers--create "dan")
                                    (agent-workspace-give-issue bob one "hold: the lexer" "task")
                                    (agent-workspace-give-issue cid two "hold: the parser" "task")
                                    (agent-workspace-test-workers--holding bob one "reviewer")
                                    (agent-workspace-test-workers--holding cid two "builder")
                                    (dolist (agent (list bob cid)) (agent-workspace-loop-set agent t))
                                    (agent-workspace-crew-save project)
                                    (should (equal (sort (mapcar (lambda (entry) (list (plist-get entry :name) (plist-get entry :worker) (plist-get entry :role)))
                                                                 (plist-get (car (agent-workspace-crew-read project)) :agents))
                                                         (lambda (one other) (string< (car one) (car other))))
                                                   '(("bob" t "reviewer") ("cid" t "builder") ("dan" t nil))))
                                    (agent-workspace-close project)
                                    ;; cid's: someone else's meanwhile.
                                    (let ((process-environment (cons "BEADS_ACTOR=sam" process-environment)))
                                      (agent-workspace-test-dispatch--run "bd" "update" two "--assignee" "sam")))
                                  (let ((agent-workspace-loop t))
                                    (should (agent-workspace--crew-start project)))
                                  (let ((bob (agent-workspace-agent "bob" project))
                                        (cid (agent-workspace-agent "cid" project))
                                        (dan (agent-workspace-agent "dan" project)))
                                    (should (seq-every-p #'agent-workspace-worker-p (list bob cid dan)))
                                    (should (equal (agent-workspace-agent-role bob) "reviewer"))
                                    (should-not (agent-workspace-agent-role dan))
                                    (should (agent-workspace-test-dispatch--wait
                                             (lambda () (and (agent-workspace-live-p bob) (agent-workspace-session-role bob)))))
                                    (should (equal (agent-workspace-session-role bob) "reviewer"))
                                    ;; The coordinator's look says which issue is whose.
                                    (should (agent-workspace-test-dispatch--wait
                                             (lambda () (and (agent-workspace-agent-issue bob) (not (agent-workspace-agent-role cid))))))
                                    (should (equal (agent-workspace-agent-issue bob) one))
                                    (should (equal (agent-workspace-agent-role bob) "reviewer"))
                                    (should-not (agent-workspace-agent-issue cid))
                                    (should-not (agent-workspace-agent-role dan))))))

;; ====== A CREW FROM BEFORE WORKERS ======

(defun agent-workspace-test-workers--older (project)
  "PROJECT's crew as one was before workers, its agents each in a role.
ada, a builder at work on an issue, a file of hers not committed; bea, a
builder, a commit on her branch, a model given by hand; cid, a reviewer,
asleep; dan, a builder, pinned; all looping; eve, a builder, her loop off;
sue, a scribe, and max, a lead.  ada's issue."
  (write-region "---\ndescription: leads\nlabels: crew\nleads: true\n---\nLead.\n" nil
                (expand-file-name ".agent-workspace/roles/chief.md" project))
  (let ((id (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 1))
        (agents (cl-loop for (name role . keys) in '(("ada" "builder") ("bea" "builder" :model "opus" :effort "high") ("cid" "reviewer")
                                                     ("dan" "builder") ("eve" "builder") ("sue" "scribe") ("max" "chief"))
                         collect (apply #'agent-workspace-create :role role :name name keys))))
    (agent-workspace-test-dispatch--all-in agents 'desk 30)
    (pcase-let ((`(,ada ,bea ,cid ,dan . ,_) agents))
      (agent-workspace-give-issue ada id "hold: the lexer" "task")
      (agent-workspace-test-workers--holding ada id "builder")
      (write-region "half done\n" nil (expand-file-name "draft" (agent-workspace-agent-worktree ada)))
      (let ((default-directory (agent-workspace-agent-worktree bea)))
        (write-region "done\n" nil "work")
        (agent-workspace-test-dispatch--run "git" "add" "work")
        (agent-workspace-test-dispatch--run "git" "commit" "-q" "-m" "her work"))
      (agent-workspace-sleep cid)
      (agent-workspace-pin dan t)
      ;; As L did then.
      (dolist (agent (list ada bea cid dan))
        (setf (agent-workspace-agent-loop agent) t)))
    id))

(defun agent-workspace-test-workers--crew-now (project)
  "PROJECT's crew: (NAME WORKER ROLE ISSUE LOOP PINNED MODEL) each, by name."
  (sort (mapcar (lambda (agent)
                  (list (agent-workspace-agent-name agent) (and (agent-workspace-worker-p agent) t)
                        (agent-workspace-agent-role agent) (agent-workspace-agent-issue agent)
                        (agent-workspace-agent-loop agent) (and (agent-workspace-pinned-p agent) t)
                        (agent-workspace-agent-model agent)))
                (agent-workspace-agents project))
        (lambda (one other) (string< (car one) (car other)))))

(defun agent-workspace-test-workers--kept (project)
  "What each agent of PROJECT keeps: (NAME COLOUR WORKTREE BRANCH) each, by name."
  (sort (mapcar (lambda (agent)
                  (list (agent-workspace-agent-name agent) (agent-workspace-agent-colour agent)
                        (agent-workspace-agent-worktree agent) (agent-workspace-agent-branch agent)))
                (agent-workspace-agents project))
        (lambda (one other) (string< (car one) (car other)))))

(defun agent-workspace-test-workers--nothing-lost (project id)
  "Fail unless ada holds ID in bd still, and what she and bea did is there."
  (should (equal (agent-workspace-test-dispatch--holder project id) '("in_progress" . "ada")))
  (should (file-exists-p (expand-file-name "draft" (agent-workspace-agent-worktree (agent-workspace-agent "ada" project)))))
  (let ((default-directory project))
    (should (equal (string-trim (agent-workspace-test-dispatch--run "git" "log" "-1" "--format=%s" "agent/bea")) "her work"))))

(defun agent-workspace-test-workers--said-moved (project)
  "What PROJECT's room said of who is a worker from now on."
  (seq-filter (lambda (text) (string-search " now workers" text))
              (mapcar (lambda (entry) (or (plist-get entry :text) ""))
                      (agent-workspace-test-json-lines
                       (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))))

(ert-deftest agent-workspace-workers/an-older-crew-started-again ()
  "A crew.json from before workers: started, those that looped with a role a
worker can take are workers, each with what it had, said once; crew.json has
it so, and started again nothing more is said."
  (agent-workspace-test-workers "workers-older-file"
    (let* ((id (agent-workspace-test-workers--older project))
           (kept (agent-workspace-test-workers--kept project))
           (file (expand-file-name agent-workspace-crew-file project))
           (agent-workspace-loop t)
           (now (lambda (role issue)
                  `(("ada" t ,role ,issue t nil nil) ("bea" t nil nil t nil nil) ("cid" t nil nil t nil nil)
                    ("dan" t nil nil t t nil) ("eve" nil "builder" nil nil nil nil) ("max" nil "chief" nil nil nil nil)
                    ("sue" nil "scribe" nil nil nil nil)))))
      (agent-workspace-crew-save project)
      (should-not (string-search "worker" (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (dotimes (_ 2)
        (agent-workspace-close project)
        (should-not (agent-workspace-agents project))
        (should (agent-workspace--crew-start project))
        ;; bd says whose each issue is: those with none have no role, the one
        ;; asleep too once the app fetched them.
        (agent-workspace--issues-mine-h
         project (list :started (1+ (float-time))
                       :issues (list (agent-workspace--issue `((id . ,id) (status . "in_progress") (assignee . "ada")
                                                               (labels . ("build")))))))
        (should (agent-workspace-test-dispatch--wait
                 (lambda () (equal (agent-workspace-test-workers--crew-now project) (funcall now "builder" id)))))
        (should (equal (agent-workspace-test-workers--kept project) kept))
        (should (eq (agent-workspace-agent-state (agent-workspace-agent "cid" project)) 'asleep))
        (agent-workspace-test-workers--nothing-lost project id)
        (should-not (agent-workspace-agent-effort (agent-workspace-agent "bea" project)))
        (let ((said (agent-workspace-test-workers--said-moved project)))
          (should (= (length said) 1))
          (should (string-search "bea's model opus and effort high went" (car said))))
        (agent-workspace-crew-save project)
        (should (equal (sort (cl-loop for entry in (plist-get (car (agent-workspace-crew-read project)) :agents)
                                      when (plist-get entry :worker) collect (plist-get entry :name))
                             #'string<)
                       '("ada" "bea" "cid" "dan")))))))

;; ====== GIVEN ONE, OR NOT ======

(ert-deftest agent-workspace-workers/given-one-of-any-role ()
  "By you (t, give) or taken by it: an issue of any role with labels that
doesn't lead, its role then; any other refused, nothing changed, saying why."
  (agent-workspace-test-workers "workers-given"
    (let ((dir (expand-file-name ".agent-workspace/roles/" project)))
      (write-region "---\ndescription: leads\nlabels: crew\nleads: true\n---\nLead.\n" nil (expand-file-name "chief.md" dir)))
    (let ((bob (agent-workspace-test-workers--create "bob"))
          (none (agent-workspace-test-dispatch--issue project "for nobody" "later" 1))
          (leads (agent-workspace-test-dispatch--issue project "for the chief" "crew" 1))
          (epic (agent-workspace-test-dispatch--issue project "an epic" "build" 1 "epic"))
          (text-quoting-style 'grave))
      (pcase-dolist (`(,id ,title ,why)
                     `((,none "for nobody" "it has no role's label: a worker takes its role from its issue")
                       (,leads "for the chief" "it's for the role chief, which leads the crew: no worker takes it")
                       (,epic "an epic" "it's an epic: give one of its issues")))
        (pcase-let ((`(,how ,said) (funcall (agent-workspace-test-dispatch--ask bob id title))))
          (should-not how)
          (should (equal said (format "%s not given to bob, a worker: %s" id why))))
        ;; Taken: the same.
        (let ((reply nil))
          (agent-workspace-take bob id (lambda (got) (setq reply got)))
          (should (agent-workspace-test-dispatch--wait (lambda () reply) 20))
          (should (eq (plist-get reply :ok) :false))
          (should (string-search (string-remove-prefix "it's " why) (plist-get reply :error))))
        (should (equal (agent-workspace-test-dispatch--holder project id) '("open" . nil))))
      (should-not (agent-workspace-agent-role bob))
      (should (equal (mapcar #'length (agent-workspace-test-dispatch--sessions "bob")) '(0)))
      ;; Taken by it.
      (let ((id (agent-workspace-test-dispatch--issue project "hold: the lexer" "review" 1))
            (reply nil))
        (agent-workspace-take bob id (lambda (got) (setq reply got)))
        (should (agent-workspace-test-dispatch--wait (lambda () reply) 20))
        (should (eq (plist-get reply :ok) t))
        (agent-workspace-test-workers--holding bob id "reviewer")
        (should (equal (agent-workspace-test-dispatch--holder project id) '("in_progress" . "bob")))))))

(ert-deftest agent-workspace-workers/a-role-at-its-max ()
  "As many builders as the role allows, a worker building counted: another
worker isn't given a build, by you or by the coordinator, which says why."
  (agent-workspace-test-workers "workers-max"
    (agent-workspace-test-workers--roles project 1)
    (let* ((bob (agent-workspace-test-workers--create "bob"))
           (cid (agent-workspace-test-workers--create "cid"))
           (one (agent-workspace-test-dispatch--issue project "hold: the lexer" "build" 1))
           (two (agent-workspace-test-dispatch--issue project "hold: the parser" "build" 1)))
      (agent-workspace-give-issue bob one "hold: the lexer" "task")
      (agent-workspace-test-workers--holding bob one "builder")
      (pcase-let ((`(,how ,why) (funcall (agent-workspace-test-dispatch--ask cid two "hold: the parser"))))
        (should-not how)
        (should (string-search "1 builder runs already, as many as the role allows" why)))
      (agent-workspace-loop-set cid t)
      (agent-workspace-test-dispatch--all-in (list cid) 'nap)
      (should (equal (agent-workspace-test-dispatch--holder project two) '("open" . nil))))))

(ert-deftest agent-workspace-workers/matched ()
  "Each ready issue to the worker free the longest, never to an agent with a
role of its own; one assigned to a worker to it, whatever its role; at its
role's max, that agent counted, or with the last place left, none, and why."
  (agent-workspace-test-workers--crew '(("ken" "builder") ("bob" nil :worker t :loop t) ("cid" nil :worker t :loop t))
    (let ((agent-workspace--queue-rested (make-hash-table :test #'eq))
          (agent-workspace--issues-left (make-hash-table :test #'eq))
          (buffer (generate-new-buffer " *a session*"))
          (issue (lambda (id label &optional assignee)
                   (agent-workspace--issue `((id . ,id) (title . "Lexer") (status . "open") (labels ,label)
                                             (assignee . ,assignee) (priority . 2) (issue_type . "task")))))
          (match (lambda (&rest issues)
                   (let ((match (agent-workspace-coordinator-match "/p/" issues nil)))
                     (cons (mapcar (pcase-lambda (`(,issue . ,agent)) (cons (plist-get issue :id) (agent-workspace-agent-name agent)))
                                   (plist-get match :pairs))
                           (mapcar (lambda (waiting) (plist-get waiting :why)) (plist-get match :waiting)))))))
      (unwind-protect
          (cl-letf (((symbol-function 'agent-workspace-paused-p) #'ignore))
            (cl-loop for name in '("ken" "bob" "cid") for minutes in '(5 40 1)
                     do (setf (agent-workspace-agent-buffer (agent name)) buffer)
                     (puthash (agent name) (- 1766512800.0 (* 60 minutes)) agent-workspace--queue-rested))
            (should (equal (funcall match (funcall issue "p-1" "build") (funcall issue "p-2" "build") (funcall issue "p-3" "test"))
                           '((("p-1" . "bob") ("p-3" . "cid")) "all 2 of the pool's places are taken")))
            (should (equal (funcall match (funcall issue "p-1" "review" "cid")) '((("p-1" . "cid")))))
            (should (equal (funcall match (funcall issue "p-1" "test") (funcall issue "p-2" "test") (funcall issue "p-3" "test"))
                           (let ((why "1 of the pool's 2 places is taken, and the last is kept for a role with no worker busy"))
                             (list '(("p-1" . "bob")) why why))))
            ;; At its max: ken's one of them.
            (let ((agent-workspace-test-flows--roles '(("builder" :labels ("build") :max 1) ("tester" :labels ("test")))))
              (should (equal (funcall match (funcall issue "p-1" "build") (funcall issue "p-2" "build"))
                             (let ((why "1 builder runs already, as many as the role allows"))
                               (list nil why why))))))
        (kill-buffer buffer)))))

(ert-deftest agent-workspace-workers/an-agent-for-every-role ()
  "A crew with a worker, not gone home, has an agent for each role one can
take: a hand-over's, a flow's; none for a role that leads or has no labels."
  (let ((agent-workspace-test-flows--roles
         '(("builder" :labels ("build")) ("reviewer" :labels ("review")) ("scribe") ("lead" :labels ("crew") :leads t))))
    (agent-workspace-test-workers--crew '(("bob" nil :worker t))
      (should (equal (seq-filter (lambda (role) (agent-workspace--crew-has-p project role))
                                 '("builder" "reviewer" "scribe" "lead"))
                     '("builder" "reviewer")))
      (setf (agent-workspace-agent-state (agent "bob")) 'home)
      (should-not (agent-workspace--crew-has-p project "builder")))))

;; ====== WHAT IT'S CALLED ======

(ert-deftest agent-workspace-workers/its-role-in-words ()
  "Where the role goes: worker with no issue, its role with one, never nil:
on the stage's line and the mode line, in the minimap, the room, the issue
reader, a message's sender, the pulse's agents, its buffer's name.  With no
role, last in the crew's order."
  (agent-workspace-test-workers--crew '(("bob" nil :worker t) ("cid" "reviewer" :worker t) ("ken" "builder"))
    (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace--ordered project)) '("ken" "cid" "bob")))
    (pcase-dolist (`(,name ,role) '(("bob" "worker") ("cid" "reviewer") ("ken" "builder")))
      (let ((agent (agent name)))
        (should (equal (agent-workspace-role-text agent) role))
        (should (equal (agent-workspace-buffer-name agent) (format "%s · %s" name role)))
        (dolist (text (list (agent-workspace-line agent 120)
                            (get-text-property 0 'help-echo (agent-workspace--minimap-who agent))
                            (agent-workspace--room-role project (list :agent name))
                            (agent-workspace--message-text (list :kind "message" :from name :text "hello"))
                            (agent-workspace--reader-holder
                             project `((id . "p-1") (title . "Lexer") (status . "in_progress") (assignee . ,name)))
                            (let* ((box (agent-workspace--pulse-crew-box
                                         (list :crew (list (list :agent agent))) "p-"))
                                   (table (seq-find (lambda (part) (equal (plist-get part :type) "table"))
                                                    (append (or (plist-get box :children) (plist-get box :items)) nil))))
                              (nth 1 (car (plist-get table :rows))))
                            (cl-letf (((symbol-function 'agent-workspace--buffer-where) (lambda (_) (list project name agent))))
                              (agent-workspace-mode-line))))
          (should (stringp text))
          (should (string-search role text))
          (should-not (string-match-p "\\_<nil\\_>" text)))))))

(ert-deftest agent-workspace-workers/its-role-is-its-issue-s ()
  "A role isn't set on a worker, nor its mode, model or effort: refused, why said."
  (agent-workspace-test-workers--crew '(("bob" nil :worker t))
    (should (equal (cadr (should-error (agent-workspace-set-role (agent "bob") "builder") :type 'user-error))
                   "bob is a worker: its role comes with its issue"))
    (cl-letf (((symbol-function 'agent-workspace--current) (lambda (&rest _) (agent "bob"))))
      (dolist (what '("role" "mode" "model" "effort"))
        (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) what)))
          (should (equal (cadr (should-error (agent-workspace-edit) :type 'user-error))
                         (format "bob is a worker: its %s comes with its issue" what))))))
    ;; Made with none of its own either.
    (dolist (own '((:role "builder") (:model "haiku") (:mode "plan") (:effort "low") (:kind mock)))
      (should-error (apply #'agent-workspace-create :worker t :name "dan" own) :type 'user-error))
    (should-not (agent "dan"))))

(ert-deftest agent-workspace-workers/what-s-for-a-role ()
  "What's sent to #ROLE, by send or a monitor, and a monitor's :agents, reach
a worker while it has that role; with none in it, the role is nobody's."
  (agent-workspace-test-workers--crew '(("bob" nil :worker t) ("cid" "reviewer" :worker t))
    (should (agent-workspace--monitor-agent-p (agent "cid") '("#reviewer")))
    (should-not (agent-workspace--monitor-agent-p (agent "bob") '("#reviewer")))
    (should (agent-workspace--monitor-agent-p (agent "bob") '("bob")))
    (let ((event '(:to "#reviewer" :text "look")))
      (should (equal (agent-workspace--inbox-for (agent "cid") (list event)) event))
      (should-not (agent-workspace--inbox-for (agent "bob") (list event))))
    (cl-letf (((symbol-function 'agent-workspace-crew-saved) #'ignore))
      (should (equal (agent-workspace--inbox-targets project "#reviewer") '("#reviewer")))
      (setf (agent-workspace-agent-role (agent "cid")) nil)
      (should (equal (cadr (should-error (agent-workspace--inbox-targets project "#reviewer") :type 'user-error))
                     "Nobody in this crew is a reviewer; its agents are workers, with no role now")))))

;; ====== MADE ======

(defun agent-workspace-test-workers--request (op payload)
  "The reply to OP with PAYLOAD, JSON, as bin/agent-workspace gets it."
  (let ((dir (make-temp-file (agent-workspace-test-tmp-file "workers-request-") t)))
    (with-temp-file (expand-file-name "request" dir) (insert op "\n" default-directory "\n"))
    (with-temp-file (expand-file-name "payload" dir) (insert payload))
    (json-parse-string (agent-workspace-test-answer dir) :object-type 'plist :array-type 'list)))

(ert-deftest agent-workspace-workers/made-from-the-shell ()
  "new --worker: a worker, looping as any new agent, the reply and status
saying so, its role null; an agent with a role: no word of it."
  (agent-workspace-test-workers "workers-shell"
    (let ((agent-workspace-loop t))
      (let ((reply (agent-workspace-test-workers--request "new" "{\"worker\":true,\"role\":\"\",\"name\":\"bob\"}")))
        (should (eq (plist-get reply :ok) t))
        (should (equal (plist-get reply :name) "bob"))
        (should (eq (plist-get reply :role) :null))
        (should (eq (plist-get reply :worker) t)))
      (should (agent-workspace-agent-loop (agent-workspace-agent "bob" project))))
    (agent-workspace-create :role "reviewer" :name "ada")
    (let ((reply (agent-workspace-test-workers--request "new" "{\"worker\":true,\"role\":\"builder\"}")))
      (should (eq (plist-get reply :ok) :false))
      (should (string-search "not both" (plist-get reply :error))))
    (should (equal (mapcar (lambda (agent) (list (plist-get agent :name) (plist-get agent :role) (plist-get agent :worker)))
                           (plist-get (agent-workspace-test-workers--request "status" "{}") :agents))
                   '(("ada" "reviewer" nil) ("bob" :null t))))))

(ert-deftest agent-workspace-workers/the-script ()
  "bin/agent-workspace new: --worker with --role or --once, or neither it nor
--role, a wrong use (2), said; else in its payload, only then."
  (let* ((dir (make-temp-file (agent-workspace-test-tmp-file "workers-script-") t))
         (client (expand-file-name "emacsclient" dir))
         (seen (expand-file-name "seen" dir))
         (process-environment (cons (concat "EMACSCLIENT=" client) process-environment))
         (run (lambda (&rest args)
                (with-temp-buffer
                  (let ((status (apply #'call-process agent-workspace-command nil '(t nil) nil args)))
                    (cons status (json-parse-string (buffer-string) :object-type 'plist))))))
         (sent (lambda ()
                 (with-temp-buffer
                   (insert-file-contents seen)
                   (json-parse-buffer :object-type 'plist)))))
    (write-region (format "#!/bin/sh\nd=$(printf '%%s' \"$*\" | sed 's/.*agent-workspace-request \"\\([^\"]*\\)\".*/\\1/')\ncp \"$d/payload\" %s\necho '{\"ok\":true}' >\"$d/reply\"\n"
                          (shell-quote-argument seen))
                  nil client)
    (set-file-modes client #o755)
    (pcase-dolist (`(,args ,why) '((("new" "--worker" "--role" "builder") "not both")
                                   (("new" "--worker" "--once" "--prompt" "find it") "--once needs --role")
                                   (("new") "or --worker")))
      (let ((reply (apply run args)))
        (should (= (car reply) 2))
        (should (string-search why (plist-get (cdr reply) :error)))))
    (should (= (car (funcall run "new" "--worker" "--name" "bob")) 0))
    (should (eq (plist-get (funcall sent) :worker) t))
    (should (equal (plist-get (funcall sent) :name) "bob"))
    (should (= (car (funcall run "new" "--role" "builder")) 0))
    (should-not (plist-member (funcall sent) :worker))))

(ert-deftest agent-workspace-workers/made-in-the-app ()
  "c, Worker: its name asked, nothing of a role's; a worker of the crew."
  (agent-workspace-test-workers "workers-picked"
    (let ((asked nil) (made nil))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (prompt &rest _) (push prompt asked) "Worker"))
                ((symbol-function 'read-string) (lambda (prompt &rest _) (push prompt asked) "bob")))
        (setq made (agent-workspace-new)))
      (should (= (length asked) 2))
      (should (equal (agent-workspace-agent-name made) "bob"))
      (should (agent-workspace-worker-p made))
      (should-not (agent-workspace-agent-role made)))))

(provide 'agent-workspace-workers-tests)

;;; agent-workspace-workers-tests.el ends here
