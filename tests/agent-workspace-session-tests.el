;;; agent-workspace-session-tests.el --- Tests for Agent workspace: session  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-session.el, with core.el: agents' real agent-shell
;; sessions, each in its own worktree of a throwaway git repository, run by a
;; stand-in agent (tests/stand-in.el, agent-shell's mock agent kind):
;; their states following the events, what you do to one, closing a crew
;; leaving no process.
;; run.sh: split 2 (~90 s whole in a full run: stand-in sessions).

;;; Code:

(require 'agent-workspace-test-helper)

;; Git as git is, not as your ~/.gitconfig has it (hooks, signing...).
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defvar agent-workspace-test-session--log nil "The stand-in's log file, this test's.")

;; agent-workflow's, not loaded in these tests: bound here for one.
(defvar agent-workflow-command)

(defun agent-workspace-test-session--git (&rest args)
  "Run git with ARGS in `default-directory'; its output."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process "git" nil t nil args))
      (error "git %S: %s" args (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-test-session--project (name &optional beads)
  "A git repository NAME in the temp folder, with a commit (BEADS: and a
.beads/ folder): its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "aws/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (agent-workspace-test-session--git "init" "-q" "-b" "main")
      (write-region "hello\n" nil (expand-file-name "README" dir))
      (agent-workspace-test-session--git "add" "README")
      (agent-workspace-test-session--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "first")
      (when beads (make-directory (expand-file-name ".beads" dir))))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-session--with-crew (name &rest body)
  "BODY in a new project NAME (`default-directory'), its crew closed after,
the stand-in's log fresh."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-session--project ,name))
            (default-directory project)
            (agent-workspace-test-session--log (expand-file-name (concat "aws/" ,name ".log") agent-workspace-test-tmp))
            (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-session--log) process-environment)))
       (ignore-errors (delete-file agent-workspace-test-session--log))
       (unwind-protect (progn ,@body)
         (agent-workspace-close-all)))))

(defun agent-workspace-test-session--wait (predicate &optional timeout)
  "Wait until PREDICATE returns non-nil, TIMEOUT seconds at most (default 20):
its value, or nil."
  (let ((end (+ (float-time) (or timeout 20)))
        value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (accept-process-output nil 0.01))
    value))

(defun agent-workspace-test-session--state (agent state &optional timeout)
  "Wait for AGENT to be in STATE; non-nil if it got there."
  (agent-workspace-test-session--wait (lambda () (eq (agent-workspace-agent-state agent) state)) timeout))

(defun agent-workspace-test-session--create (name &rest args)
  "An agent NAME at the desk: ARGS `agent-workspace-create''s (default: a
builder, the stand-in)."
  (let ((agent (apply #'agent-workspace-create (append args (list :role "builder" :name name :kind 'mock)))))
    (should (agent-workspace-test-session--state agent 'desk))
    agent))

(defun agent-workspace-test-session--log-entries ()
  "What the stand-in logged: a plist each."
  (agent-workspace-test-json-lines agent-workspace-test-session--log))

(defun agent-workspace-test-session--prompts (name)
  "The prompts the agent NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (plist-get block :text))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-session--logged (key name)
  "The values of KEY (:start, :child) the agent NAME logged."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name) (plist-get entry key))
           collect (plist-get entry key)))

(defun agent-workspace-test-session--pid-alive-p (pid)
  "Non-nil if PID runs (not a zombie)."
  (when-let* ((attributes (process-attributes pid)))
    (not (member (alist-get 'state attributes) '("Z" "X")))))

(defun agent-workspace-test-session--answer (agent option)
  "Answer AGENT's raised hand (a permission) with OPTION, as its buttons do."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (agent-shell--send-permission-response
     :client (map-elt agent-shell--state :client)
     :request-id (plist-get (agent-workspace-agent-ask agent) :request-id)
     :option-id option
     :state agent-shell--state
     :tool-call-id "t1")))

(defmacro agent-workspace-test-session--no-questions (&rest body)
  "BODY, failing the test if anything is asked."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest args) (error "Asked: %S" args)))
             ((symbol-function 'yes-or-no-p) (lambda (&rest args) (error "Asked: %S" args))))
     ,@body))

;; ====== MADE IN THE BACKGROUND ======

(defun agent-workspace-test-session--making (name &rest args)
  "An agent NAME whose worktree is being made in the background.
ARGS: `agent-workspace-create''s.  (AGENT . SAID), SAID a function: what
its THEN was called with, once it's no longer being made, nor removed."
  (let* ((said nil)
         (agent (apply #'agent-workspace-create
                       (append args (list :role "builder" :name name :kind 'mock
                                          :then (lambda (_agent why) (push why said)))))))
    (should (agent-workspace--making-p agent))
    (should (eq (agent-workspace-agent-state agent) 'waking))
    (should-not (agent-workspace-agent-worktree agent))
    (should-not said)
    (cons agent (lambda ()
                  (should (agent-workspace-test-session--wait
                           (lambda () (and said (not (agent-workspace--making-p agent))))))
                  ;; Not needed after all: gone too.
                  (agent-workspace-test-settled)
                  said))))

(defun agent-workspace-test-session--worktrees (project)
  "The names of the folders of PROJECT's worktrees, its own checkout's not."
  (mapcar (lambda (worktree) (file-name-nondirectory (directory-file-name (plist-get worktree :dir))))
          (cdr (agent-workspace--worktrees project))))

(ert-deftest agent-workspace-session/made-in-the-background ()
  "Its worktree a second to make: Emacs waits for none of it, the agent in
the crew, waking, its line saying what it waits for once it's long; then
its session starts and it gets its first message.  Another of its name is
refused meanwhile; so are an issue, a new name and a new role.  A message is
kept, and sent after its first one."
  (agent-workspace-test-session--with-crew "background"
    (agent-workspace-test-with-slow-git 1
      (pcase-let* ((agent-workspace--giving-slow 0.2)
                   (`(,ada . ,said) (agent-workspace-test-session--making "ada" :prompt "hi")))
        (should (equal (agent-workspace-agents project) (list ada)))
        (should (equal (agent-workspace-state-text ada) "waking up"))
        (cl-flet ((refused (function &rest args) (cadr (should-error (apply function args) :type 'user-error))))
          (should (equal (refused #'agent-workspace-create :role "builder" :name "ada" :then #'ignore)
                         (format-message "There's an agent named ada already")))
          (should (equal (refused #'agent-workspace-give-issue ada "demo-1" "it") "ada is waking up"))
          (should (eq (agent-workspace-send ada "you" :submit t) 'sent))
          (dolist (change (list (list #'agent-workspace-rename ada "zoe") (list #'agent-workspace-set-role ada "tester")))
            (should (equal (apply #'refused change) (format-message "ada's worktree is being made: try again in a moment")))))
        (should (agent-workspace-test-session--wait
                 (lambda () (equal (agent-workspace-state-text ada) "waking up: making its worktree"))))
        (should (equal (funcall said) '(nil)))
        (should (= (waited "worktree add") 0))
        (should (= (asked "worktree add") 1))
        (should (agent-workspace-test-session--wait
                 (lambda () (equal (agent-workspace-test-session--prompts "ada") '("hi" "you")))))
        (should (equal (agent-workspace-agent-worktree ada)
                       (expand-file-name ".agent-shell/worktrees/ada/" project)))
        (should (equal (agent-workspace-test-session--worktrees project) '("ada")))
        (should (stringp (plist-get (cadr (agent-workspace--worktrees project)) :locked)))))))

(ert-deftest agent-workspace-session/git-asked-once-as-it-s-made ()
  "Git lists the worktrees once, and is never asked the main branch (its
.git/HEAD says it), before its session starts: waited for, in the background, its role
naming the main branch, and for an issue."
  (agent-workspace-test-session--with-crew "asked-once"
    (let ((roles agent-workspace-role-function))
      (cl-letf (((symbol-function 'agent-workspace--bd-claim) #'ignore)
                ((symbol-function 'agent-workspace-coordinator-claim-for) (lambda (_agent _id then &optional _) (funcall then nil nil)))
                (agent-workspace-role-function
                 (lambda (&rest args)
                   (append '(:instructions "Merge into {main-branch}.") (apply roles args)))))
        (pcase-dolist (`(,name . ,args) '(("ada") ("ken" :then ignore)
                                          ("liz" :issue "demo-1" :issue-title "Lexer" :issue-type "bug")
                                          ("sam" :issue "demo-2" :issue-title "Parser" :issue-type "bug" :then ignore)))
          (agent-workspace-test-with-slow-git 0
            (let ((agent (apply #'agent-workspace-create :role "builder" :name name :kind 'mock args)))
              (should (agent-workspace-test-session--wait (lambda () (agent-workspace-agent-buffer agent))))
              (should (= (asked "worktree add") 1))
              (should (= (asked "worktree list") 1))
              (should (= (asked "branch --show-current") 0))
              (when (plist-get args :issue)
                (should (string-match-p "\\`fix/demo-[12]-" (agent-workspace-agent-branch agent)))))))))))

(ert-deftest agent-workspace-session/left-while-its-worktree-is-made ()
  "Put to sleep or killed while its worktree is made: so at once, the
worktree whole after, no session.  Woken again meanwhile: its session
starts once it's there.  Forgotten: out of the crew at once, nothing of
it left after, THEN called with `left'; its name refused until then."
  (agent-workspace-test-session--with-crew "left"
    (agent-workspace-test-with-slow-git 0.5
      (pcase-dolist (`(,name ,leave ,state) `(("ada" agent-workspace-sleep asleep) ("ken" agent-workspace-kill home)))
        (pcase-let ((`(,agent . ,said) (agent-workspace-test-session--making name)))
          (funcall leave agent)
          (should (eq (agent-workspace-agent-state agent) state))
          (should (equal (funcall said) '(nil)))
          (should (eq (agent-workspace-agent-state agent) state))
          (should-not (agent-workspace-agent-buffer agent))
          (should (file-exists-p (expand-file-name "README" (agent-workspace-agent-worktree agent))))))
      (pcase-let ((`(,liz . ,said) (agent-workspace-test-session--making "liz" :prompt "hi")))
        (agent-workspace-sleep liz)
        (should-not (agent-workspace-wake liz))
        (should (equal (funcall said) '(nil)))
        (should (agent-workspace-test-session--wait
                 (lambda () (equal (agent-workspace-test-session--prompts "liz") '("hi"))))))
      (pcase-dolist (`(,name . ,how) '(("bob" . tidy) ("eve" . keep)))
        (pcase-let ((`(,agent . ,said) (agent-workspace-test-session--making name)))
          (agent-workspace-forget agent how)
          (should (equal (funcall said) '(left)))
          (should (eq (agent-workspace--name-left-p project name) (and (eq how 'keep) t)))))
      (pcase-let ((`(,sam . ,said) (agent-workspace-test-session--making "sam")))
        (agent-workspace-forget sam)
        (should-not (agent-workspace-agent "sam" project))
        (should (agent-workspace--name-left-p project "sam"))
        (should (string-match-p "\\`sam.s worktree is being made for one that left"
                                (cadr (should-error (agent-workspace-create :role "builder" :name "sam" :then #'ignore)
                                                    :type 'user-error))))
        (should (equal (funcall said) '(left)))
        (should-not (agent-workspace--name-left-p project "sam"))
        (should (equal (sort (agent-workspace-test-session--worktrees project) #'string<)
                       '("ada" "eve" "ken" "liz")))))))

(ert-deftest agent-workspace-session/its-issue-given-back-while-its-worktree-is-made ()
  "Made for an issue, killed, then woken before its worktree is there: the
issue given back once, its session started without it, on its own branch,
nothing sent: neither the issue's prompt nor one given in its place."
  (agent-workspace-test-session--with-crew "issue-given-back"
    (let ((back nil))
      (cl-letf (((symbol-function 'agent-workspace--bd-claim) #'ignore)
                ((symbol-function 'agent-workspace-coordinator-claim-for) (lambda (_agent _id then &optional _) (funcall then nil nil)))
                ((symbol-function 'agent-workspace--bd-give-back) (lambda (_agent id &rest _) (push id back))))
        (pcase-dolist (`(,name . ,args) '(("ada") ("ken" :prompt "Look at demo-1")))
          (setq back nil)
          (agent-workspace-test-with-slow-git 0.5
            (pcase-let ((`(,agent . ,said) (apply #'agent-workspace-test-session--making name :issue "demo-1"
                                                  :issue-title "Lexer" :issue-type "bug" args)))
              (agent-workspace-kill agent)
              (agent-workspace-wake agent)
              (should (equal (funcall said) '(nil)))
              (should (agent-workspace-test-session--state agent 'desk))
              (should (equal back '("demo-1")))
              (should-not (agent-workspace-agent-issue agent))
              (should (equal (agent-workspace-agent-branch agent) (concat "agent/" name)))
              ;; What it's sent next is all it got.
              (agent-workspace-send agent "hi" :submit t)
              (should (agent-workspace-test-session--wait (lambda () (agent-workspace-test-session--prompts name))))
              (should (equal (agent-workspace-test-session--prompts name) '("hi"))))))))))

(ert-deftest agent-workspace-session/forgotten-while-its-old-worktree-is-moved ()
  "An agent's worktree, kept as it was forgotten, taken by one of its name
\(moved: in ROLE-NAME, as before; or where it is), forgotten before that's done: what
the worktree holds and nobody was shown is still there after, and said.
Work shown, its removal chosen: gone."
  (agent-workspace-test-session--with-crew "forgotten-moving"
    ;; One that stays: a crew's last agent forgotten, crew.json keeps it.
    (agent-workspace-test-session--create "lea")
    (let ((kept nil)
          (asked nil))
      (cl-letf (((symbol-function 'agent-workspace-room-post)
                 (lambda (_project &rest entry)
                   (when (string-prefix-p "its worktree is kept" (plist-get entry :text))
                     (push (plist-get entry :text) kept))))
                ((symbol-function 'agent-workspace--ask-about-work) (lambda (&rest _) (setq asked t) 'remove)))
        (cl-flet* ((commit (dir)
                     (let ((default-directory dir))
                       (agent-workspace-test-session--git "add" ".")
                       (agent-workspace-test-session--git "-c" "user.name=Test" "-c" "user.email=test@example.com"
                                                          "commit" "-q" "-m" "work")))
                   (taken (name before work)
                     ;; Its worktree with WORK in it (BEFORE: named as
                     ;; before), kept, taken, forgotten.
                     (let* ((old (agent-workspace-test-session--create name))
                            (dir (agent-workspace-agent-worktree old)))
                       (write-region "mine\n" nil (expand-file-name "work" dir) nil 'silent)
                       (when (eq work 'committed) (commit dir))
                       (agent-workspace-forget old 'keep)
                       (when before
                         (let ((default-directory project))
                           (agent-workspace-test-session--git "worktree" "unlock" (directory-file-name dir))
                           (agent-workspace-test-session--git "worktree" "move" (directory-file-name dir)
                                                              (concat ".agent-shell/worktrees/builder-" name))))
                       (setq kept nil asked nil)
                       (pcase-let ((`(,new . ,said) (agent-workspace-test-session--making name)))
                         (agent-workspace-forget new)
                         (should (equal (funcall said) '(left)))
                         (expand-file-name "work" (agent-workspace-worktree-directory project name))))))
          (pcase-dolist (`(,name ,before ,work) '(("ada" t changed) ("ken" t committed) ("sam" nil changed)))
            (let ((file (taken name before work)))
              (should-not asked)
              (should (file-exists-p file))
              (should (agent-workspace--name-left-p project name))
              (should (= (length kept) 1))
              (should (string-match-p (format "\\`its worktree is kept, \\.agent-shell/worktrees/%s: " name)
                                      (car kept)))))
          ;; Its branch there, its worktree not: shown.
          (let ((default-directory project))
            (agent-workspace-test-session--git "branch" "agent/liz" "agent/ken"))
          (setq kept nil)
          (pcase-let ((`(,liz . ,said) (agent-workspace-test-session--making "liz")))
            (agent-workspace-forget liz)
            (should asked)
            (should (equal (funcall said) '(left)))
            (should-not kept)
            (should-not (agent-workspace--name-left-p project "liz"))))))))

(ert-deftest agent-workspace-session/closed-while-its-worktree-is-made ()
  "Its crew closed while its worktree is made: no session starts.  Its crew
started again at once: that worktree waited for, whole."
  (agent-workspace-test-session--with-crew "closed-making"
    (agent-workspace-test-with-slow-git 0.5
      (pcase-let ((`(,ada . ,said) (agent-workspace-test-session--making "ada")))
        (agent-workspace-close project)
        (should (agent-workspace--crew-start project))
        (let ((again (agent-workspace-agent "ada" project)))
          (should-not (eq again ada))
          (should (agent-workspace-test-session--state again 'desk))
          (should (equal (funcall said) '(left)))
          (should-not (agent-workspace-agent-buffer ada))
          (should (file-exists-p (expand-file-name "README" (agent-workspace-agent-worktree again))))
          (should (= (asked "worktree add") 1)))))))

(ert-deftest agent-workspace-session/its-issue-s-branch-in-use ()
  "Made for an issue whose branch you have checked out: its worktree made in
the background, then the branch refused: no agent, no worktree, no branch
of its own, the issue given back, and why."
  (agent-workspace-test-session--with-crew "branch-in-use"
    (agent-workspace-test-session--git "switch" "-q" "-c" "fix/demo-1-lexer")
    (let ((back nil))
      (cl-letf (((symbol-function 'agent-workspace--bd-claim) #'ignore)
                ((symbol-function 'agent-workspace-coordinator-claim-for) (lambda (_agent _id then &optional _) (funcall then nil nil)))
                ((symbol-function 'agent-workspace--bd-give-back) (lambda (_agent id &rest _) (push id back))))
        (let ((said (funcall (cdr (agent-workspace-test-session--making
                                   "ada" :issue "demo-1" :issue-title "Lexer" :issue-type "bug")))))
          (should (= (length said) 1))
          (should (string-match-p "\\`ada.s worktree: fix/demo-1-lexer is checked out in " (car said)))))
      (should (equal back '("demo-1")))
      (should-not (agent-workspace-agents project))
      (should-not (agent-workspace-test-session--worktrees project))
      (should-not (agent-workspace--name-left-p project "ada")))))

(ert-deftest agent-workspace-session/its-worktree-failing-leaves-nothing ()
  "A checkout failing at its end (a hook), waited for or not: no agent, no
worktree, no branch, and it says why.  Its issue is given back."
  (agent-workspace-test-session--with-crew "failing-worktree"
    (let ((hook (expand-file-name ".git/hooks/post-checkout" project))
          (back nil))
      (make-directory (file-name-directory hook) t)
      (write-region "#!/bin/sh\necho 'no room' >&2\nexit 1\n" nil hook nil 'silent)
      (set-file-modes hook #o755)
      (cl-flet ((nothing-left ()
                  (should-not (agent-workspace-agents project))
                  (should-not (agent-workspace-test-session--worktrees project))
                  (should-not (agent-workspace--name-left-p project "ada"))))
        (should (string-match-p "\\`ada.s worktree: Git worktree: \\(?:.\\|\n\\)*no room"
                                (cadr (should-error (agent-workspace-create :role "builder" :name "ada" :kind 'mock)
                                                    :type 'user-error))))
        (nothing-left)
        (cl-letf (((symbol-function 'agent-workspace--bd-claim) #'ignore)
                ((symbol-function 'agent-workspace-coordinator-claim-for) (lambda (_agent _id then &optional _) (funcall then nil nil)))
                  ((symbol-function 'agent-workspace--bd-give-back) (lambda (_agent id &rest _) (push id back))))
          (let ((said (funcall (cdr (agent-workspace-test-session--making "ada" :issue "demo-1" :issue-title "it")))))
            (should (= (length said) 1))
            (should (string-match-p "\\`ada.s worktree: Git worktree: \\(?:.\\|\n\\)*no room" (car said)))))
        (should (equal back '("demo-1")))
        (nothing-left)))))

;; ====== STARTING ======

(ert-deftest agent-workspace-session/starts-in-its-worktree ()
  "An agent's session starts in its own worktree, named after it, its buffer
\"ada · builder\", not shown; it wakes up, then waits at the desk."
  (agent-workspace-test-session--with-crew "start"
    (let ((states nil))
      (let ((agent-workspace-state-change-functions
             (list (lambda (_agent old new) (push (cons old new) states)))))
        (let ((agent (agent-workspace-test-session--create "ada")))
          (should (equal (reverse states) '((waking . desk))))
          (let ((buffer (agent-workspace-agent-buffer agent))
                (worktree (expand-file-name ".agent-shell/worktrees/ada/" project)))
            (should (equal (buffer-name buffer) "ada · builder"))
            (should-not (get-buffer-window buffer t))
            (should (eq (agent-workspace-buffer-agent buffer) agent))
            (should (equal (agent-workspace-agent-worktree agent) worktree))
            (should (equal (buffer-local-value 'default-directory buffer) worktree))
            (should (equal (agent-workspace-agent-branch agent) "agent/ada"))
            (let ((default-directory worktree))
              (should (equal (agent-workspace-test-session--git "branch" "--show-current") "agent/ada")))
            ;; The agent runs there.
            (should (equal (plist-get (car (agent-workspace-test-session--log-entries)) :cwd) worktree))
            (should (equal (agent-workspace-agents) (list agent)))
            (should (eq (agent-workspace-agent "ada") agent))))))))

(ert-deftest agent-workspace-session/its-welcome ()
  "Its session starts with its kind's welcome (the stand-in's banner), as
any agent-shell buffer, started again too; with
`agent-shell-show-welcome-message' nil, none; a first message after it."
  (agent-workspace-test-session--with-crew "welcome"
    (cl-flet ((banner-p (agent)
                (with-current-buffer (agent-workspace-agent-buffer agent)
                  (save-excursion
                    (goto-char (point-min))
                    (search-forward "███╗   ███╗" nil t)))))
      (let ((ada (agent-workspace-test-session--create "ada")))
        (should (banner-p ada))
        (agent-workspace-test-session--no-questions
          (agent-workspace-restart ada))
        (should (agent-workspace-test-session--state ada 'desk))
        (should (banner-p ada)))
      (let ((ken (let ((agent-shell-show-welcome-message nil))
                   (agent-workspace-test-session--create "ken"))))
        (should-not (banner-p ken)))
      (let ((sam (agent-workspace-create :role "builder" :name "sam" :kind 'mock :prompt "hello there")))
        (should (agent-workspace-test-session--state sam 'done))
        (should (banner-p sam))
        (should (equal (agent-workspace-test-session--prompts "sam") '("hello there")))))))

(ert-deftest agent-workspace-session/its-environment ()
  "Its name for Beads and for us; the project's issues where it has some."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-session--project "environment" t))
           (default-directory project)
           (agent-workspace-test-session--log (expand-file-name "aws/environment.log" agent-workspace-test-tmp))
           (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-session--log) process-environment)))
      (ignore-errors (delete-file agent-workspace-test-session--log))
      (unwind-protect
          (progn
            (agent-workspace-test-session--create "ada")
            (let ((start (car (agent-workspace-test-session--logged :start "ada"))))
              (should (equal (plist-get start :BEADS_ACTOR) "ada"))
              (should (equal (plist-get start :BEADS_DIR) (expand-file-name ".beads" project)))))
        (agent-workspace-close-all)))))

(ert-deftest agent-workspace-session/a-first-message ()
  ":prompt is its first message, sent once it's ready."
  (agent-workspace-test-session--with-crew "first-message"
    (let ((agent (agent-workspace-create :role "builder" :name "ada" :kind 'mock :prompt "hello there")))
      (should (agent-workspace-test-session--state agent 'done))
      (should (equal (agent-workspace-test-session--prompts "ada") '("hello there"))))))

(ert-deftest agent-workspace-session/an-agent-that-cant-start ()
  "An agent whose agent can't run is stuck, saying why; nothing is left of
its session."
  (agent-workspace-test-session--with-crew "cant-start"
    (let* ((agent-shell-mock-agent-acp-command '("/nonexistent/agent"))
           (agent (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
      (should (eq (agent-workspace-agent-state agent) 'stuck))
      (should (agent-workspace-agent-error agent))
      (should-not (agent-workspace-agent-buffer agent))
      (should-not (get-buffer "ada · builder")))))

;; ====== ITS ROLE ======

(defun agent-workspace-test-session--new-session (name)
  "The session/new the agent NAME's agent got: its params."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/new"))
           return (plist-get entry :params)))

(defun agent-workspace-test-session--system-prompt (name)
  "The system prompt the agent NAME's agent got in its session/new, or nil."
  (when-let* ((param (plist-get (agent-workspace-test-session--new-session name) :systemPrompt)))
    (mapconcat (lambda (block) (plist-get block :text)) (plist-get param :content) "")))

(defun agent-workspace-test-session--shell-prompt (own)
  "agent-shell's system prompt, OWN its `agent-shell-system-prompt':
after its built-in one, in an agent-shell that has one."
  (string-join (delq nil (list (bound-and-true-p agent-shell-builtin-system-prompt) own))
               "\n\n"))

(ert-deftest agent-workspace-session/told-what-it-is-as-it-starts ()
  "What a crew's agent is told (`agent-workspace-agent-context'), worked out
as its session starts: in its system prompt, after agent-shell's, for an
agent that takes one; else first in its first message, once; the option
nil: neither."
  (agent-workspace-test-session--with-crew "told"
    (let ((agent-shell-system-prompt "Emacs's own."))
      (agent-workspace-test-session--create "ada")
      (let ((told (agent-workspace-test-session--system-prompt "ada")))
        (should (string-prefix-p (concat (agent-workspace-test-session--shell-prompt "Emacs's own.")
                                         "\n\nYou are ada, the builder")
                                 told)))
      ;; An agent that takes none: first in its first message (once:
      ;; agent-workspace-core-tests.el's told-first-in-its-first-message).
      (let* ((process-environment (cons "MOCK_ACP_NO_SYSTEM_PROMPT=1" process-environment))
             (ken (agent-workspace-test-session--create "ken")))
        (should-not (agent-workspace-test-session--system-prompt "ken"))
        (agent-workspace-send ken "First" :submit t)
        (should (agent-workspace-test-session--wait (lambda () (agent-workspace-test-session--prompts "ken"))))
        (let ((first (car (agent-workspace-test-session--prompts "ken"))))
          (should (string-match-p "<system-prompt>\nYou are ken, the builder" first))
          (should (string-suffix-p "First" first))))
      ;; The option nil: neither (told some other way).
      (let ((agent-workspace-system-prompt nil))
        (agent-workspace-test-session--create "sue")
        (let ((told (agent-workspace-test-session--system-prompt "sue")))
          (should (string-prefix-p (agent-workspace-test-session--shell-prompt "Emacs's own.") told))
          (should-not (string-match-p "You are sue" told)))))))

(defun agent-workspace-test-session--mode-set (name)
  "The permission modes the agent NAME's agent was set to."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/set_mode"))
           collect (plist-get (plist-get entry :params) :modeId)))

(ert-deftest agent-workspace-session/another-agent-s-rules-handed-on ()
  "An agent other than Claude Code: its role's tools and deny handed to
`agent-workspace-session-rules-function' in its session's buffer as it
starts, with what every role may run (yours answers its permission requests by them); none set: its
requests asked of you, nothing called."
  (agent-workspace-test-session--with-crew "rules"
    (let* ((roles agent-workspace-role-function)
           (given nil)
           (agent-workspace-session-rules-function
            (lambda (rules) (push (cons (current-buffer) rules) given)))
           (agent-workspace-role-function
            (lambda (project name)
              (append (list :tools '("Read") :deny '("Bash(npm install:*)")) (funcall roles project name)))))
      (let ((ada (agent-workspace-test-session--create "ada")))
        (should (equal given (list (cons (agent-workspace-agent-buffer ada)
                                         (list :tools (cons "Read" (agent-workspace--every-role-tools))
                                               :deny (cons "Bash(npm install:*)" agent-workspace--bd-denied)))))))
      (setq given nil)
      (let ((agent-workspace-session-rules-function nil))
        (agent-workspace-test-session--create "ken")
        (should-not given)))))

(ert-deftest agent-workspace-session/its-role-s-tools-and-mode-reach-its-agent ()
  "A role's tools and permission mode go to the agent, enforced there: its
denied tools in Claude Code's disallowedTools (claude-agent-acp merges them
into Claude Code's own: they're never offered), its allowed ones in
allowedTools, its mode set before its first prompt; its model too."
  (agent-workspace-test-session--with-crew "role"
    (let ((sam (agent-workspace-test-session--create "sam" :role "investigator" :kind 'mock-claude))
          (ada (agent-workspace-test-session--create "ada" :kind 'mock-claude))
          (linus (agent-workspace-test-session--create "linus" :model "haiku" :kind 'mock-claude)))
      (let ((options (plist-get (plist-get (plist-get (agent-workspace-test-session--new-session "sam") :_meta) :claudeCode)
                                :options)))
        (should (equal (plist-get options :disallowedTools)
                       (append '("Edit" "Write" "NotebookEdit") agent-workspace--bd-denied)))
        (should (member "Bash(bd:*)" (plist-get options :allowedTools)))
        (should-not (member "Edit" (plist-get options :allowedTools))))
      (should (equal (agent-workspace-test-session--mode-set "sam") '("auto")))
      (let ((options (plist-get (plist-get (plist-get (agent-workspace-test-session--new-session "ada") :_meta) :claudeCode)
                                :options)))
        (should (equal (plist-get options :disallowedTools) (cons "Bash(git push:*)" agent-workspace--bd-denied)))
        (should (member "Edit" (plist-get options :allowedTools))))
      (should (equal (agent-workspace-test-session--mode-set "ada") '("auto")))
      (should (cl-loop for entry in (agent-workspace-test-session--log-entries)
                       thereis (and (equal (plist-get entry :agent) "linus")
                                    (equal (plist-get entry :method) "session/set_model")
                                    (equal (plist-get (plist-get entry :params) :modelId) "haiku"))))
      (dolist (agent (list sam ada linus))
        (should (eq (agent-workspace-agent-state agent) 'desk))))))

(defun agent-workspace-test-session--efforts (name)
  "The efforts the agent NAME's sessions were set to, in order."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/set_config_option"))
           collect (plist-get (plist-get entry :params) :value)))

(ert-deftest agent-workspace-session/its-effort-chosen-with-e ()
  "A role's effort set as its session starts; e offers the levels of that
session, and the one picked is set as it starts again, over its role's:
nothing else is asked but the restart. A level it doesn't offer isn't set,
and it starts all the same."
  (agent-workspace-test-session--with-crew "effort"
    (let* ((agent-workspace-role-function (lambda (_project name) (list :name name :effort "low")))
           (ada (agent-workspace-test-session--create "ada"))
           (asked nil)
           (edit (lambda (agent level)
                   (setq asked nil)
                   (cl-letf (((symbol-function 'agent-workspace--current) (lambda (&rest _) agent))
                             ((symbol-function 'completing-read)
                              (lambda (prompt choices _predicate require-match &rest _)
                                (push (list prompt choices require-match) asked)
                                (if (string-prefix-p "Change" prompt) "effort" level)))
                             ((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) t)))
                     (agent-workspace-edit)))))
      (should (equal (agent-workspace-test-session--efforts "ada") '("low")))
      (agent-workspace-test-session--create "bob" :effort "bogus")
      (should-not (agent-workspace-test-session--efforts "bob"))
      (funcall edit ada "high")
      (should (equal (butlast asked)
                     '("Restart ada for it to take effect? "
                       ("Effort (builder's: low): " ("inherit" "default" "low" "medium" "high" "xhigh" "max") t))))
      (should (agent-workspace-test-session--state ada 'desk))
      (should (equal (agent-workspace-test-session--efforts "ada") '("low" "high")))
      ;; Its agent's default over its role's: none set.
      (funcall edit ada "inherit")
      (should (agent-workspace-test-session--state ada 'desk))
      (should (equal (agent-workspace-agent-effort ada) "inherit"))
      (should (equal (agent-workspace-test-session--efforts "ada") '("low" "high")))
      ;; No session: its level typed, any, nothing to restart.
      (agent-workspace-sleep ada)
      (funcall edit ada "max")
      (should (equal (butlast asked) '(("Effort (builder's: low): " ("inherit") nil))))
      (should (equal (agent-workspace-agent-effort ada) "max")))))

(ert-deftest agent-workspace-session/the-efforts-it-offers ()
  "The levels a running session offers: none while it starts, without such an
option, or with several; no error then."
  (agent-workspace-test-session--with-crew "efforts-offered"
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (offered (lambda (finished &rest ids)
                      (with-current-buffer (agent-workspace-agent-buffer ada)
                        (let ((agent-shell--state
                               `((:init-finished . ,finished)
                                 (:config-options . ,(mapcar (lambda (id)
                                                               `((:id . ,id) (:category . "thought_level")
                                                                 (:options . (((:value . "low")) ((:value . "high"))))))
                                                             ids)))))
                          (agent-workspace--session-efforts ada))))))
      (should (equal (funcall offered t "effort") '("low" "high")))
      (should-not (funcall offered nil "effort"))
      (should-not (funcall offered t))
      (should-not (funcall offered t "effort" "reasoning")))))

(ert-deftest agent-workspace-session/every-role-may-list-the-flows ()
  "Every role's session may run the command's flows, finish, take and
repository without asking, whoever its agent program (Claude Code, Qwen Code, Copilot), and no
other of its operations: a role with no tools too, the user's own allowed
tools kept then."
  (let* ((command (agent-workspace--shell-quote agent-workspace-command))
         (flows (format "Bash(%s flows:*)" command))
         (allowed (lambda (tools)
                    (let ((config (agent-workspace--claude-code-rules
                                   (list (cons :session-meta '((claudeCode (options (allowedTools . ["WebSearch"]))))))
                                   (agent-workspace--session-rules (list :tools tools)))))
                      (append (map-nested-elt config '(:session-meta claudeCode options allowedTools)) nil)))))
    (should (member flows (agent-workspace--every-role-tools)))
    (dolist (operation '("finish" "take" "repository"))
      (should (member (format "Bash(%s %s:*)" command operation) (agent-workspace--every-role-tools))))
    (should (agent-workspace-test-session--allowed-p
             (concat command " finish --outcome done --notes \"...\"") (agent-workspace--every-role-tools)))
    (should (equal (funcall allowed nil) (cons "WebSearch" (agent-workspace--every-role-tools))))
    (should (equal (funcall allowed '("Read")) (cons "Read" (agent-workspace--every-role-tools))))
    (should (agent-workspace-test-session--allowed-p (concat command " flows ticket") (list flows)))
    (should-not (agent-workspace-test-session--allowed-p (concat command " give p-1 --to ada")
                                                         (list flows)))))

(ert-deftest agent-workspace-session/the-starters-tools-reach-their-agents ()
  "Each starter beyond the first four: its denied tools in Claude Code's
disallowedTools, its allowed ones in allowedTools (the tester's edits only
under tests/, the documenter's in docs/ and Markdown; the reviewer's merges
with this project's paths, the ones its instructions say, its merge undone
in the main checkout too; the lead's agent-workflow command, its path
filled in)."
  (agent-workspace-test-session--with-crew "starters"
    (pcase-dolist (`(,role ,name ,denied ,allowed ,not-allowed)
                   `(("tester" "tia" ("Bash(git push:*)") ("Edit(tests/**)" "Write(tests/**)" "Bash(bd:*)")
                      ("Edit" "Write"))
                     ("documenter" "dot" ("Bash(git push:*)") ("Edit(docs/**)" "Edit(**/*.md)" "Write(docs/**)")
                      ("Edit" "Write"))
                     ("triager" "tess" ("Edit" "Write" "NotebookEdit") ("Bash(bd:*)") ("Edit"))
                     ("planner" "pat" ("Edit" "Write" "NotebookEdit") ("Bash(bd:*)") ("Edit"))
                     ("reviewer" "rex" ("Edit" "Write" "NotebookEdit" "Bash(git push:*)" "Bash(git -C * push)"
                                        "Bash(git -C * push *)" "Bash(git reset --hard:*)" "Bash(git branch -D:*)")
                      (,(format "Bash(git -C %s merge --no-ff *)" (directory-file-name project))
                       ,(format "Bash(git -C %s merge --abort)" (directory-file-name project))
                       "Bash(git -C /tmp/merge-starters-rex merge --no-ff *)" "Bash(git worktree:*)")
                      ("Edit" "Bash(git merge:*)" "Bash(git -C * merge --no-ff *)" "Bash(git -C {main} merge --no-ff *)"))
                     ("designer" "dee" ("Edit" "Write" "NotebookEdit") ("mcp__agent-ui") ("Edit"))
                     ("security" "sec" ("Edit" "Write" "NotebookEdit") ("WebFetch") ("Edit"))
                     ("profiler" "pip" ("Edit" "Write" "NotebookEdit") ("Bash(git diff:*)") ("Edit"))
                     ("lead" "lee" ("Edit" "Write" "NotebookEdit")
                      (,(format "Bash(%s:*)" (agent-workspace--shell-quote agent-workspace-command)) "Bash(bd:*)"
                       "Bash(/opt/agent\\ workflow/bin/agent-workflow:*)")
                      ("Edit" "Write" "NotebookEdit" "Bash({agent-workflow}:*)"))))
      (let ((agent-workflow-command "/opt/agent workflow/bin/agent-workflow"))
        (agent-workspace-test-session--create name :role role :kind 'mock-claude))
      (let ((options (plist-get (plist-get (plist-get (agent-workspace-test-session--new-session name) :_meta) :claudeCode)
                                :options)))
        (should (equal (plist-get options :disallowedTools)
                       (append denied (unless (equal role "lead") agent-workspace--bd-denied))))
        (dolist (tool allowed) (should (member tool (plist-get options :allowedTools))))
        (dolist (tool not-allowed) (should-not (member tool (plist-get options :allowedTools))))))
    ;; The merges its instructions say are the ones its rules allow.
    (let* ((reviewer (seq-find (lambda (agent) (equal (agent-workspace-agent-role agent) "reviewer"))
                               (agent-workspace-agents project)))
           (role (agent-workspace-role-filled reviewer))
           (merges (seq-filter (lambda (tool) (string-search " merge --no-ff *)" tool)) (plist-get role :tools))))
      (should (= (length merges) 2))
      (dolist (rule merges)
        (let ((command (concat (substring rule (length "Bash(") (- (length "*)"))) "--no-edit BRANCH")))
          (should (string-search command (plist-get role :instructions)))))
      (should (string-search (format "git -C %s merge --abort" (directory-file-name project))
                             (plist-get role :instructions)))
      (should-not (string-match-p "{[a-z-]+}" (plist-get role :instructions)))
      (should (string-search "worktree add --detach /tmp/merge-starters-rex main" (plist-get role :instructions))))))

;; Two reviewers merging into one main checkout (doom-pbk.163).

(defun agent-workspace-test-session--allowed-p (command tools)
  "Non-nil if COMMAND is allowed by one of TOOLS' Bash rules, as Claude Code
matches them: Bash(PREFIX:*) a command that's PREFIX or starts with it and
a space, Bash(PREFIX *) one starting with PREFIX and a space, else the
command itself."
  (seq-some (lambda (tool)
              (when (string-match "\\`Bash(\\(.*\\))\\'" tool)
                (let ((rule (match-string 1 tool)))
                  (cond ((string-suffix-p ":*" rule)
                         (let ((prefix (substring rule 0 -2)))
                           (or (equal command prefix) (string-prefix-p (concat prefix " ") command))))
                        ((string-suffix-p " *" rule)
                         (string-prefix-p (substring rule 0 -1) command))
                        (t (equal rule command))))))
            tools))

(defun agent-workspace-test-session--told (role regexp)
  "Each command ROLE's instructions say matching REGEXP, in order."
  (let ((text (plist-get role :instructions)) (start 0) found)
    (while (string-match regexp text start)
      (push (match-string 0 text) found)
      (setq start (match-end 0)))
    (nreverse found)))

(ert-deftest agent-workspace-session/two-reviewers-merging-at-once ()
  "Two reviewers, each its own trial worktree, merging into one main
checkout, by the commands their instructions say (each allowed by their
rules, no prompt): the second's branch conflicting with the first's
merge stops, and its merge --abort leaves the checkout as the first left
it, nothing of the second merged; one not conflicting merges after."
  (let* ((project (agent-workspace-test-session--project "two-reviewers"))
         (default-directory project)
         (process-environment (append '("GIT_AUTHOR_NAME=T" "GIT_AUTHOR_EMAIL=t@t"
                                        "GIT_COMMITTER_NAME=T" "GIT_COMMITTER_EMAIL=t@t")
                                      process-environment))
         (roles (mapcar (lambda (name)
                          (agent-workspace-role-filled
                           (agent-workspace--make-agent :name name :role "reviewer" :project project)))
                        '("rex" "ria")))
         (trials nil))
    (cl-flet* ((run (role command &optional branch)
                 (let ((command (if branch (string-replace "BRANCH" branch command) command)))
                   (should (agent-workspace-test-session--allowed-p command (plist-get role :tools)))
                   (with-temp-buffer
                     (call-process shell-file-name nil t nil shell-command-switch command))))
               (branch (name file text)
                 (agent-workspace-test-session--git "checkout" "-q" "-b" name "main")
                 (write-region text nil file)
                 (agent-workspace-test-session--git "add" file)
                 (agent-workspace-test-session--git "commit" "-q" "-m" name)
                 (agent-workspace-test-session--git "checkout" "-q" "main")))
      (branch "fix/a" "README" "a\n")
      (branch "fix/b" "README" "b\n")
      (branch "feat/c" "c" "c\n")
      (unwind-protect
          (pcase-let ((`(,rex ,ria) roles))
            ;; Each one's trial, at main as it is: both pass.
            (pcase-dolist (`(,role . ,branch) (list (cons rex "fix/a") (cons ria "fix/b")))
              (let* ((add (car (agent-workspace-test-session--told role "git worktree add --detach [^ ]+ main")))
                     (trial (car (agent-workspace-test-session--told role "git -C /tmp/merge-[^ ]+ merge --no-ff --no-edit BRANCH")))
                     (path (nth 4 (split-string add " "))))
                (push path trials)
                (when (file-exists-p path) (agent-workspace-test-session--git "worktree" "remove" "--force" path))
                (should (eql (run role add) 0))
                (should (eql (run role trial branch) 0))))
            (let ((into-main (lambda (role)
                               (car (agent-workspace-test-session--told role (concat "git -C " (regexp-quote (shell-quote-argument
                                                                                           (directory-file-name project)))
                                                                  " merge --no-ff --no-edit BRANCH"))))))
              ;; The first into main.
              (should (eql (run rex (funcall into-main rex) "fix/a") 0))
              (let ((head (agent-workspace-test-session--git "rev-parse" "HEAD")))
                ;; The second's conflicts: stopped, undone.
                (should-not (eql (run ria (funcall into-main ria) "fix/b") 0))
                (should (eql (run ria (car (agent-workspace-test-session--told ria "git -C [^ ]+ merge --abort"))) 0))
                (should (equal (agent-workspace-test-session--git "status" "--porcelain") ""))
                (should (equal (agent-workspace-test-session--git "rev-parse" "HEAD") head))
                (should (equal (agent-workspace-test-session--git "show" "HEAD:README") "a")))
              ;; Not conflicting: merged after the first's.
              (should (eql (run ria (funcall into-main ria) "feat/c") 0))
              (should (equal (agent-workspace-test-session--git "log" "-1" "--format=%s") "Merge branch 'feat/c'"))))
        (dolist (path trials)
          (ignore-errors (agent-workspace-test-session--git "worktree" "remove" "--force" path)))))))

;; ====== ITS STATES ======

(ert-deftest agent-workspace-session/a-turn-done-until-you-look ()
  "A message makes it work, its time counted from then; its turn over, it's
done until its session is shown; shown when its turn ends, at the desk."
  (agent-workspace-test-session--with-crew "turn"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (should (eq (agent-workspace-send agent "hello" :submit t) 'sent))
      (should (agent-workspace-test-session--wait (lambda () (agent-workspace-agent-since agent))))
      (should (agent-workspace-test-session--state agent 'done))
      (should-not (agent-workspace-agent-since agent))
      (should (equal (agent-workspace-state-text agent) "done, have a look"))
      (agent-workspace-seen agent)
      (should (eq (agent-workspace-agent-state agent) 'desk))
      ;; Shown as its turn ends: at the desk.
      (switch-to-buffer (agent-workspace-agent-buffer agent))
      (agent-workspace-send agent "again" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should (agent-workspace-test-session--wait (lambda () (eq (agent-workspace-agent-state agent) 'desk))))
      (should (equal (agent-workspace-test-session--prompts "ada") '("hello" "again"))))))

(ert-deftest agent-workspace-session/a-hand-raised ()
  "A permission asked: its hand raised, saying what it wants; answered, back
to work, its time not reset; its turn then over."
  (agent-workspace-test-session--with-crew "hand"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "permission please" :submit t)
      (should (agent-workspace-test-session--state agent 'hand))
      (should (equal (agent-workspace-state-text agent) "wants to run npm install"))
      (should (eq (plist-get (agent-workspace-agent-ask agent) :kind) 'permission))
      (let ((since (agent-workspace-agent-since agent)))
        (should since)
        (agent-workspace-test-session--answer agent "allow")
        (should (agent-workspace-test-session--state agent 'working))
        (should (equal (agent-workspace-agent-since agent) since))
        (should-not (agent-workspace-agent-ask agent)))
      (should (agent-workspace-test-session--state agent 'done)))))

(ert-deftest agent-workspace-session/a-turn-it-starts-by-itself ()
  "Woken by a background task after its turn, with no prompt and no
turn-complete (the stand-in's \"background\"): working while it works, timed
from then; done at its model's result (a Claude Code agent's: its adapter
names it)."
  (agent-workspace-test-session--with-crew "woken"
    (let* ((agent (agent-workspace-test-session--create "ada" :kind 'mock-claude))
           (states nil)
           (agent-workspace-state-change-functions
            (cons (lambda (a _old new) (when (eq a agent) (push new states)))
                  agent-workspace-state-change-functions)))
      (agent-workspace-send agent "background" :submit t)
      (should (agent-workspace-test-session--wait (lambda () (equal states '(done working)))))
      (should (agent-workspace-test-session--wait (lambda () (equal states '(working done working))) 10))
      (should (agent-workspace-agent-since agent))
      (should (agent-workspace-test-session--state agent 'done 10))
      (should (equal states '(done working done working)))
      (should-not (agent-workspace-agent-since agent)))))

(ert-deftest agent-workspace-session/a-question-on-its-canvas ()
  "Its turn ended with a question waiting on its Agent UI canvas: its hand
raised."
  (agent-workspace-test-session--with-crew "question"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (run-hook-with-args 'agent-ui-question-waiting-functions
                          (agent-workspace-agent-buffer agent) nil "q1")
      (should (eq (agent-workspace-agent-state agent) 'hand))
      (should (equal (agent-workspace-state-text agent) "asks: a question on its canvas"))
      ;; Another session's question isn't its.
      (agent-workspace-seen agent)
      (with-temp-buffer
        (run-hook-with-args 'agent-ui-question-waiting-functions (current-buffer) nil "q2")))))

(ert-deftest agent-workspace-session/stuck-on-an-error ()
  (agent-workspace-test-session--with-crew "stuck"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "fail" :submit t)
      (should (agent-workspace-test-session--state agent 'stuck))
      (should (string-match-p "mock failure" (agent-workspace-agent-error agent)))
      ;; A new message: working again.
      (agent-workspace-send agent "hello" :submit t)
      (should (agent-workspace-test-session--state agent 'done))
      (should-not (agent-workspace-agent-error agent)))))

(ert-deftest agent-workspace-session/failing-after-it-started ()
  "A failure after agent-shell started its session (a hook of the app's):
the agent stuck, saying why; its session's buffer and process stopped, none
left out of reach (doom-pbk.39)."
  (agent-workspace-test-session--with-crew "failing-after"
    (let* ((agent-workspace-exit-timeout 1)
           (agent-workspace-session-functions
            (append agent-workspace-session-functions (list (lambda (&rest _) (error "a hook failed")))))
           (agent (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
      (should (eq (agent-workspace-agent-state agent) 'stuck))
      (should (equal (agent-workspace-agent-error agent) "its session: a hook failed"))
      (should-not (agent-workspace-agent-buffer agent))
      (should-not (get-buffer "ada · builder"))
      (when-let* ((pid (agent-workspace-test-session--wait (lambda () (plist-get (car (agent-workspace-test-session--logged :start "ada")) :pid)) 5)))
        (should (agent-workspace-test-session--wait (lambda () (not (agent-workspace-test-session--pid-alive-p pid))) 10))))))

(defun agent-workspace-test-session--room-texts (project)
  "What PROJECT's room kept: its entries' texts, in order."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (mapcar (lambda (line) (plist-get (json-parse-string line :object-type 'plist) :text))
                (split-string (buffer-string) "\n" t))))))

(ert-deftest agent-workspace-session/stuck-says-why-in-the-room ()
  "An agent stuck says why in the room: an agent-shell error, its session
failing to start (doom-pbk.50)."
  (agent-workspace-test-session--with-crew "stuck-why"
    (let ((ada (agent-workspace-test-session--create "ada")))
      (agent-workspace--event ada '((:event . error) (:data . ((:message . "API Error: 529 overloaded")))))
      (should (member "stuck: API Error: 529 overloaded" (agent-workspace-test-session--room-texts project))))
    (let* ((agent-workspace-session-functions
            (append agent-workspace-session-functions (list (lambda (&rest _) (error "a hook failed")))))
           (ken (agent-workspace-create :role "builder" :name "ken" :kind 'mock)))
      (should (eq (agent-workspace-agent-state ken) 'stuck))
      (should (member "stuck: its session: a hook failed" (agent-workspace-test-session--room-texts project))))))

(ert-deftest agent-workspace-session/its-process-ending-sends-it-home ()
  "Its agent exiting (a crash): gone home, its session's buffer kept (what
it said); woken, a fresh session."
  (agent-workspace-test-session--with-crew "exit"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "exit" :submit t)
      (should (agent-workspace-test-session--state agent 'home))
      (should-not (agent-workspace-live-p agent))
      (should-error (agent-workspace-send agent "hello" :submit t) :type 'user-error)
      (let ((old (agent-workspace-agent-buffer agent)))
        (agent-workspace-wake agent)
        (should (agent-workspace-test-session--state agent 'desk))
        (should-not (buffer-live-p old))))))

(ert-deftest agent-workspace-session/what-the-app-sent ()
  "A prompt submitted: what the app sent of it (marked as it sent it,
`agent-workspace-send') taken out, each mark once, the rest yours (room.el
says it); a part of it only between blank lines (agent-shell sends what was
queued as one, joined so)."
  (with-temp-buffer
    (setq agent-workspace--sent (list "fix it" "Work on p-1: X"))
    (should-not (agent-workspace--not-sent-by-app (current-buffer) "Work on p-1: X\n"))
    (should (equal agent-workspace--sent '("fix it")))
    ;; Its mark taken: the same again is yours.
    (should (equal (agent-workspace--not-sent-by-app (current-buffer) "Work on p-1: X") "Work on p-1: X"))
    ;; Sent as one with yours.
    (should (equal (agent-workspace--not-sent-by-app (current-buffer) "fix it\n\nand the docs") "and the docs"))
    (should-not agent-workspace--sent)
    ;; Not a part: in a line of yours.
    (setq agent-workspace--sent (list "fix"))
    (should (equal (agent-workspace--not-sent-by-app (current-buffer) "fix the tests") "fix the tests"))
    (should (equal agent-workspace--sent '("fix")))
    (should (equal (agent-workspace--not-sent-by-app (current-buffer) "mine\n\nfix\n\nmore") "mine\n\nmore"))
    (should-not agent-workspace--sent)))

(ert-deftest agent-workspace-session/what-still-waits-isn-t-sent ()
  "A mark whose prompt still waits in agent-shell's queue (the turn it waited
for interrupted, the queue kept) isn't taken by a prompt with its text: that
one is yours. Out of the queue (sent), it's taken."
  (with-temp-buffer
    (let ((queued (copy-sequence "again please")))
      (setq-local agent-shell--state (list (cons :pending-prompts (list queued))))
      (setq agent-workspace--sent (list queued))
      (should (equal (agent-workspace--not-sent-by-app (current-buffer) "again please") "again please"))
      (should (eq (car agent-workspace--sent) queued))
      (setf (alist-get :pending-prompts agent-shell--state) nil)
      (should-not (agent-workspace--not-sent-by-app (current-buffer) "again please"))
      (should-not agent-workspace--sent))))

(ert-deftest agent-workspace-session/a-message-while-it-works-waits ()
  "Sent while it works, a message waits for its turn's end (agent-shell's
queue), then goes."
  (agent-workspace-test-session--with-crew "queue"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "hold" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should (agent-workspace-test-session--wait (lambda () (member "hold" (agent-workspace-test-session--prompts "ada")))))
      (should (eq (agent-workspace-send agent "next one" :submit t) 'queued))
      ;; Interrupted, agent-shell asks whether to go on with what's queued.
      (cl-letf (((symbol-function 'y-or-n-p) #'ignore))
        (agent-workspace-interrupt agent)
        (should (agent-workspace-test-session--state agent 'desk)))
      (should (equal (agent-workspace-test-session--prompts "ada") '("hold")))
      ;; Not interrupted, it goes after the turn.
      (agent-workspace-send agent "slow" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should (eq (agent-workspace-send agent "after it" :submit t) 'queued))
      (should (agent-workspace-test-session--state agent 'done))
      ;; Sent after it, with what was still queued (agent-shell merges them).
      (should (agent-workspace-test-session--wait (lambda () (seq-find (lambda (prompt) (string-match-p "after it" prompt))
                                                    (agent-workspace-test-session--prompts "ada")))))
      ;; Each one the app's, none left waiting.
      (should (agent-workspace-test-session--wait (lambda () (null (buffer-local-value 'agent-workspace--sent
                                                                     (agent-workspace-agent-buffer agent)))))))))

;; Steered into its turn (send's :steer): the stand-in steers, as agents
;; saying they can do (its answer: tests/stand-in.el), once a test says so
;; for it. agent-shell without steering (another build): skipped, said.
(defun agent-workspace-test-session--steering ()
  "Skip the test, saying why, unless agent-shell steers."
  (unless (fboundp 'agent-shell-prompt-steer)
    (ert-skip "agent-shell has no steering (agent-shell-prompt-steer): not the pinned one")))

(defun agent-workspace-test-session--can-steer (agent &optional no)
  "AGENT's agent saying it can steer (NO: it can't), as an agent says it
as its session starts."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (map-put! agent-shell--state :supports-steering (not no))))

(defun agent-workspace-test-session--steered (name)
  "The prompts steered into the agent NAME's turns, in order."
  (cl-loop for entry in (agent-workspace-test-session--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "_session/steering"))
           collect (mapconcat (lambda (block) (plist-get block :text))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-session--marks (agent)
  "The marks of what the app sent AGENT, not submitted yet."
  (buffer-local-value 'agent-workspace--sent (agent-workspace-agent-buffer agent)))

(ert-deftest agent-workspace-session/steered-into-its-turn ()
  "Sent with :steer: at rest, sent as without it; while it works, into its
turn now (`steered'), its agent getting it there, said submitted (its mark
taken), the turn going on. Nothing asked."
  (agent-workspace-test-session--steering)
  (agent-workspace-test-session--with-crew "steer"
    (agent-workspace-test-session--no-questions
      (let ((agent (agent-workspace-test-session--create "ada")))
        (agent-workspace-test-session--can-steer agent)
        (should-not (agent-workspace-steerable-p agent))
        (should (eq (agent-workspace-send agent "hold" :submit t :steer t) 'sent))
        (should (agent-workspace-test-session--state agent 'working))
        (should (agent-workspace-test-session--wait (lambda () (member "hold" (agent-workspace-test-session--prompts "ada")))))
        (should (agent-workspace-steerable-p agent))
        (should (eq (agent-workspace-send agent "look at the log" :submit t :steer t) 'steered))
        (should (agent-workspace-test-session--wait (lambda () (equal (agent-workspace-test-session--steered "ada")
                                                                     '("look at the log")))))
        (should (agent-workspace-test-session--wait (lambda () (null (agent-workspace-test-session--marks agent)))))
        (should (string-search "[steer] look at the log"
                               (with-current-buffer (agent-workspace-agent-buffer agent) (buffer-string))))
        (should (eq (agent-workspace-agent-state agent) 'working))
        (should (equal (agent-workspace-test-session--prompts "ada") '("hold")))
        (agent-workspace-interrupt agent)
        (should (agent-workspace-test-session--state agent 'desk))))))

(ert-deftest agent-workspace-session/steered-only-when-it-s-safe ()
  "Sent with :steer while a permission's question waits in its turn: queued,
as without it, never steered (the question not answered by it), even its
state said working; sent after the turn. Its agent unable to steer: queued.
Nothing asked."
  (agent-workspace-test-session--steering)
  (agent-workspace-test-session--with-crew "steer-safe"
    (agent-workspace-test-session--no-questions
      (let ((agent (agent-workspace-test-session--create "ada")))
        (agent-workspace-test-session--can-steer agent)
        (agent-workspace-send agent "permission please" :submit t)
        (should (agent-workspace-test-session--state agent 'hand))
        (should-not (agent-workspace-steerable-p agent))
        ;; Its state working, the question still waiting in its session.
        (setf (agent-workspace-agent-state agent) 'working)
        (should-not (agent-workspace-steerable-p agent))
        (should (eq (agent-workspace-send agent "after the question" :submit t :steer t) 'queued))
        (setf (agent-workspace-agent-state agent) 'hand)
        (agent-workspace-test-session--answer agent "allow")
        (should (agent-workspace-test-session--wait (lambda () (member "after the question"
                                                                      (agent-workspace-test-session--prompts "ada")))))
        (should-not (agent-workspace-test-session--steered "ada"))
        (should (agent-workspace-test-session--state agent 'done))
        ;; Unable to steer: queued.
        (agent-workspace-send agent "hold" :submit t)
        (should (agent-workspace-test-session--state agent 'working))
        (agent-workspace-test-session--can-steer agent t)
        (should-not (agent-workspace-steerable-p agent))
        (should (eq (agent-workspace-send agent "after the hold" :submit t :steer t) 'queued))
        (should-not (agent-workspace-test-session--steered "ada"))))))

(ert-deftest agent-workspace-session/a-steer-declined ()
  "Steered with :steer a function, declined by its agent: agent-shell
interrupts the turn, the function is called once, the prompt's marks gone
(the app's, and its quiet one: NO-BRANCH)."
  (agent-workspace-test-session--steering)
  (agent-workspace-test-session--with-crew "steer-declined"
    (agent-workspace-test-session--no-questions
      (let ((agent (agent-workspace-test-session--create "ada"))
            (declined 0))
        (agent-workspace-test-session--can-steer agent)
        (agent-workspace-send agent "hold" :submit t)
        (should (agent-workspace-test-session--state agent 'working))
        (should (eq (agent-workspace-send agent "decline this" :submit t :no-branch t
                                          :steer (lambda () (cl-incf declined)))
                    'steered))
        (should (agent-workspace-test-session--wait (lambda () (= declined 1))))
        (should (agent-workspace-test-session--state agent 'desk))
        (should (string-search "Steered prompt declined"
                               (with-current-buffer (agent-workspace-agent-buffer agent) (buffer-string))))
        (should-not (agent-workspace-test-session--marks agent))
        (should-not (gethash agent agent-workspace--branch-quiet))
        (agent-workspace-test-sleep 0.3)
        (should (= declined 1))))))

;; ====== ITS BRANCHES ======

(ert-deftest agent-workspace-session/a-branch-for-each-piece-of-work ()
  "Its work on branches of its own, made as its turn starts, before its
agent gets the prompt: a prompt at rest, one named from its words; an issue
given while it works, the issue's (TYPE/ID, from the main branch) as its
prompt, queued, starts its turn, the prompt's branch left holding nothing
deleted; given one at the desk, at once. Its bar's branch follows, renamed
by the agent too (at its turn's end)."
  (agent-workspace-test-session--with-crew "branches"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree agent))
           (head (lambda () (let ((default-directory dir)) (agent-workspace-test-session--git "branch" "--show-current")))))
      (should (equal (funcall head) "agent/ada"))
      (agent-workspace-send agent "slow, please" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should (equal (funcall head) "slow-please"))
      (should (equal (agent-workspace-agent-branch agent) "slow-please"))
      ;; An issue while it works: its prompt queued, its branch with it.
      (agent-workspace-give agent "demo-1" "Lexer: strings")
      (should (eq (agent-workspace-send agent (agent-workspace-issue-prompt "demo-1" "Lexer: strings") :submit t)
                  'queued))
      (should (equal (funcall head) "slow-please"))
      (should (agent-workspace-test-session--wait (lambda () (member "Work on demo-1: Lexer: strings" (agent-workspace-test-session--prompts "ada")))))
      (should (equal (funcall head) "task/demo-1-strings"))
      (should (equal (agent-workspace-agent-branch agent) "task/demo-1-strings"))
      ;; The stand-in logs a prompt, then runs git to log its branch.
      (should (agent-workspace-test-session--wait (lambda () (= (length (agent-workspace-test-session--logged :branch "ada")) 2))))
      (should (equal (agent-workspace-test-session--logged :branch "ada") '("slow-please" "task/demo-1-strings")))
      (let ((default-directory project))
        (should (equal (agent-workspace-test-session--git "branch" "--list" "slow-please") "")))
      ;; It names its branch, as it's told; its turn ends: its bar says it.
      (let ((default-directory dir))
        (agent-workspace-test-session--git "branch" "-m" "task/demo-1-lexer-strings"))
      (agent-workspace-interrupt agent)
      (should (agent-workspace-test-session--state agent 'desk))
      (should (equal (agent-workspace-agent-branch agent) "task/demo-1-lexer-strings"))
      ;; At the desk: at once.
      (agent-workspace-give agent "demo-2" "Parser" "feature")
      (should (equal (funcall head) "feat/demo-2-parser"))
      (agent-workspace-send agent (agent-workspace-issue-prompt "demo-2" "Parser") :submit t)
      (should (agent-workspace-test-session--wait (lambda () (= (length (agent-workspace-test-session--logged :branch "ada")) 3))))
      (should (equal (car (last (agent-workspace-test-session--logged :branch "ada"))) "feat/demo-2-parser")))))

(ert-deftest agent-workspace-session/a-steer-keeps-its-branch ()
  "An issue given while it works, its prompt steered into the turn instead
(agent-shell's reroute, injected): its worktree stays on the branch of the
turn running, its files there; the issue's branch comes with its next turn
(doom-pbk.34)."
  (agent-workspace-test-session--with-crew "steer"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree agent))
           (head (lambda () (let ((default-directory dir)) (agent-workspace-test-session--git "branch" "--show-current")))))
      (agent-workspace-give agent "demo-1" "One")
      (should (equal (funcall head) "task/demo-1"))
      (let ((default-directory dir))
        (write-region "one\n" nil "one.txt")
        (agent-workspace-test-session--git "add" "one.txt")
        (agent-workspace-test-session--git "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "one"))
      (agent-workspace-send agent "Work on demo-1: One, hold" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      ;; demo-2 given meanwhile, its prompt queued, then steered in.
      (agent-workspace-give agent "demo-2" "Two")
      (should (eq (agent-workspace-send agent (agent-workspace-issue-prompt "demo-2" "Two") :submit t) 'queued))
      (with-current-buffer (agent-workspace-agent-buffer agent)
        (map-put! agent-shell--state :supports-steering t)
        (goto-char (point-max))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
          (call-interactively #'agent-shell-submit-override)))
      (should (agent-workspace-test-session--wait (lambda () (string-search "[steer] Work on demo-2"
                                                         (with-current-buffer (agent-workspace-agent-buffer agent)
                                                           (buffer-string))))))
      (should (eq (agent-workspace-agent-state agent) 'working))
      (should (equal (funcall head) "task/demo-1"))
      (should (file-exists-p (expand-file-name "one.txt" dir)))
      ;; Its next turn: the issue's branch.
      (agent-workspace-interrupt agent)
      (should (agent-workspace-test-session--state agent 'desk))
      (agent-workspace-send agent "go on" :submit t)
      (should (agent-workspace-test-session--wait (lambda () (equal (funcall head) "task/demo-2-two"))))
      (should-not (file-exists-p (expand-file-name "one.txt" dir))))))

(ert-deftest agent-workspace-session/an-issue-given-at-rest-hand-up ()
  "An issue given to an agent at rest, its hand up for a question on its
canvas (or in a turn of its own): its branch at once, not left for a turn
that's no turn of yours (doom-pbk.168)."
  (agent-workspace-test-session--with-crew "hand-up"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree agent))
           (head (lambda () (let ((default-directory dir)) (agent-workspace-test-session--git "branch" "--show-current")))))
      (agent-workspace--set-state agent 'hand)
      (cl-letf (((symbol-function 'agent-workspace--canvas-hand-p) (lambda (_agent) t)))
        (should-not (agent-workspace--in-turn-p agent))
        (agent-workspace-give agent "demo-1" "One")
        (should (equal (funcall head) "task/demo-1")))
      ;; In a turn of yours, its hand raised in it: in a turn.
      (cl-letf (((symbol-function 'agent-workspace--canvas-hand-p) #'ignore))
        (should (agent-workspace--in-turn-p agent))
        ;; In one it started by itself: not.
        (puthash agent (list :timer nil) agent-workspace--self-turns)
        (unwind-protect (should-not (agent-workspace--in-turn-p agent))
          (remhash agent agent-workspace--self-turns))))))

;; ====== WHAT YOU DO TO ONE ======

(ert-deftest agent-workspace-session/interrupt ()
  "Interrupted, its turn ends: at the desk (not done)."
  (agent-workspace-test-session--with-crew "interrupt"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "hold" :submit t)
      (should (agent-workspace-test-session--wait (lambda () (member "hold" (agent-workspace-test-session--prompts "ada")))))
      (agent-workspace-interrupt agent)
      (should (agent-workspace-test-session--state agent 'desk)))))

(ert-deftest agent-workspace-session/kill ()
  "Killed: gone home, its session and process gone, its worktree kept, the
issue you gave it no longer its (given back in bd:
agent-workspace-coordinator-dispatch-tests.el)."
  (agent-workspace-test-session--with-crew "kill"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (buffer (agent-workspace-agent-buffer agent))
           (pid (plist-get (car (agent-workspace-test-session--logged :start "ada")) :pid)))
      (should (agent-workspace-test-session--pid-alive-p pid))
      (agent-workspace-give agent "proj-a1b" "A title")
      (agent-workspace-test-session--no-questions
        (agent-workspace-kill agent))
      (should (eq (agent-workspace-agent-state agent) 'home))
      (should (equal (agent-workspace-state-text agent) "gone home"))
      (should-not (buffer-live-p buffer))
      (should (agent-workspace-test-session--wait (lambda () (not (agent-workspace-test-session--pid-alive-p pid))) 10))
      (should (file-directory-p (expand-file-name ".agent-shell/worktrees/ada/" project)))
      (should-not (agent-workspace-agent-issue agent))
      ;; Still in the crew; woken, fresh.
      (should (eq (agent-workspace-agent "ada") agent))
      (agent-workspace-wake agent)
      (should (agent-workspace-test-session--state agent 'desk)))))

(ert-deftest agent-workspace-session/restart ()
  "Restarted: a fresh session, the old one gone, its buffer returned.  Its
last turn was the old session's: the new one has had none."
  (agent-workspace-test-session--with-crew "restart"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (old (agent-workspace-agent-buffer agent)))
      (agent-workspace-send agent "hello" :submit t)
      (should (agent-workspace-test-session--state agent 'done))
      (should (gethash agent agent-workspace--turn-ends))
      (should (buffer-live-p (agent-workspace-test-session--no-questions
                               (agent-workspace-restart agent))))
      (should-not (gethash agent agent-workspace--turn-ends))
      (should-not (buffer-live-p old))
      (should (agent-workspace-test-session--state agent 'desk))
      (should (buffer-live-p (agent-workspace-agent-buffer agent)))
      (should (equal (buffer-name (agent-workspace-agent-buffer agent)) "ada · builder"))
      ;; Two sessions started.
      (should (= (length (agent-workspace-test-session--logged :start "ada")) 2)))))

(ert-deftest agent-workspace-session/its-worktrees-folder-deleted ()
  "The whole .agent-shell/ deleted by hand while the crew runs (git still
listing its worktrees, locked): restarted, woken, each agent's worktree is
made anew, on its branch, and its session starts (doom-pbk.33)."
  (agent-workspace-test-session--with-crew "folder-gone"
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (ken (agent-workspace-test-session--create "ken"))
           (dir (agent-workspace-agent-worktree ada)))
      (agent-workspace-sleep ken)
      (delete-directory (expand-file-name ".agent-shell" project) t)
      (agent-workspace-test-session--no-questions
        (agent-workspace-restart ada))
      (should (agent-workspace-test-session--state ada 'desk))
      (should (file-directory-p dir))
      (should (equal (agent-workspace-agent-worktree ada) dir))
      (should (equal (let ((default-directory dir)) (agent-workspace-test-session--git "branch" "--show-current")) "agent/ada"))
      (agent-workspace-wake ken)
      (should (agent-workspace-test-session--state ken 'desk))
      (should (file-directory-p (agent-workspace-agent-worktree ken)))
      (should (= (length (agent-workspace-test-session--logged :start "ada")) 2))
      (should (= (length (agent-workspace-test-session--logged :start "ken")) 2)))))

(ert-deftest agent-workspace-session/sleep-and-wake ()
  "Asleep: its session stopped, in the crew still; nothing sent to it;
woken: a fresh session."
  (agent-workspace-test-session--with-crew "sleep"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (buffer (agent-workspace-agent-buffer agent)))
      (agent-workspace-sleep agent)
      (should (eq (agent-workspace-agent-state agent) 'asleep))
      (should-not (buffer-live-p buffer))
      (should (eq (agent-workspace-agent "ada") agent))
      (should-error (agent-workspace-send agent "hello" :submit t) :type 'user-error)
      (should-error (agent-workspace-interrupt agent) :type 'user-error)
      (agent-workspace-wake agent)
      (should (agent-workspace-test-session--state agent 'desk))
      (should-error (agent-workspace-wake agent) :type 'user-error))))

(defun agent-workspace-test-session--commit (dir file)
  "FILE written in the worktree DIR and committed there: the commit."
  (let ((default-directory dir))
    (write-region (concat file "\n") nil (expand-file-name file dir))
    (agent-workspace-test-session--git "add" file)
    (agent-workspace-test-session--git "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" file)
    (agent-workspace-test-session--git "rev-parse" "HEAD")))

(defun agent-workspace-test-session--started-at (name)
  "The commit the agent NAME's last session started at (its folder's)."
  (plist-get (car (last (agent-workspace-test-session--logged :start name))) :commit))

(ert-deftest agent-workspace-session/a-session-starts-at-main-s-tip ()
  "At rest behind the main branch as its session starts (woken,
restarted, made again on the agent/NAME a forgotten agent of its name
left): agent/NAME is fast-forwarded to the main branch's tip first, so its
agent starts there and reads the main branch's CLAUDE.md, skills and
settings, for the whole session. Nothing said."
  (agent-workspace-test-session--with-crew "starts-at-tip"
    (let ((ada (agent-workspace-test-session--create "ada"))
          (ken (agent-workspace-test-session--create "ken")))
      ;; Woken.
      (agent-workspace-sleep ada)
      (let ((main (agent-workspace-test-session--commit project "CLAUDE.md")))
        (agent-workspace-wake ada)
        (should (agent-workspace-test-session--state ada 'desk))
        (should (equal (agent-workspace-test-session--started-at "ada") main))
        (should (equal (agent-workspace-agent-branch ada) "agent/ada")))
      ;; Restarted.
      (let ((main (agent-workspace-test-session--commit project "skills")))
        (agent-workspace-test-session--no-questions
          (agent-workspace-restart ada))
        (should (agent-workspace-test-session--state ada 'desk))
        (should (equal (agent-workspace-test-session--started-at "ada") main)))
      ;; A new ken, on the agent/ken (and worktree) the one forgotten left.
      (agent-workspace-forget ken 'keep)
      (let ((main (agent-workspace-test-session--commit project "settings")))
        (setq ken (agent-workspace-test-session--create "ken"))
        (should (equal (agent-workspace-test-session--started-at "ken") main))
        (should (equal (agent-workspace-test-session--git "rev-parse" "agent/ken") main)))
      (should-not (seq-filter (lambda (text) (string-prefix-p "stays on" text))
                              (agent-workspace-test-session--room-texts project))))))

(ert-deftest agent-workspace-session/a-session-starts-where-it-is-held ()
  "As its session starts, nothing moved for one held back on agent/NAME
(changes not committed, commits of its own there: said once in the room,
not again at its first turn), on another branch (a prompt's), or with
`agent-workspace-rest-follows-main' nil: it starts where it is."
  (agent-workspace-test-session--with-crew "starts-held"
    (let* ((sam (agent-workspace-test-session--create "sam" :role "investigator"))
           (ada (agent-workspace-test-session--create "ada"))
           (ken (agent-workspace-test-session--create "ken"))
           (start (agent-workspace-test-session--git "rev-parse" "main"))
           (said (lambda () (seq-filter (lambda (text) (string-prefix-p "stays on" text))
                                        (agent-workspace-test-session--room-texts project)))))
      ;; Changes not committed: woken where it was, said once; its first turn
      ;; says nothing more.
      (write-region "draft\n" nil (expand-file-name "scratch" (agent-workspace-agent-worktree sam)))
      (agent-workspace-sleep sam)
      (agent-workspace-test-session--commit project "CLAUDE.md")
      (agent-workspace-wake sam)
      (should (agent-workspace-test-session--state sam 'desk))
      (should (equal (agent-workspace-test-session--started-at "sam") start))
      (should (equal (funcall said) '("stays on agent/sam, behind main: it has changes not committed")))
      (agent-workspace-send sam "hello" :submit t)
      (should (agent-workspace-test-session--state sam 'done))
      (should (equal (agent-workspace-test-session--git "rev-parse" "agent/sam") start))
      (should (= (length (funcall said)) 1))
      ;; Commits of its own: restarted where it was, said.
      (let ((own (agent-workspace-test-session--commit (agent-workspace-agent-worktree ada) "notes")))
        (agent-workspace-test-session--no-questions
          (agent-workspace-restart ada))
        (should (agent-workspace-test-session--state ada 'desk))
        (should (equal (agent-workspace-test-session--started-at "ada") own))
        (should (equal (car (last (funcall said))) "stays on agent/ada, behind main: it holds commits main hasn't")))
      ;; On a prompt's branch: restarted there, not moved, nothing said.
      (agent-workspace-send ken "Fix the lexer" :submit t)
      (should (agent-workspace-test-session--state ken 'done))
      (let ((branch (agent-workspace-test-session--git "rev-parse" "fix-the-lexer")))
        (agent-workspace-test-session--commit project "more")
        (agent-workspace-test-session--no-questions
          (agent-workspace-restart ken))
        (should (agent-workspace-test-session--state ken 'desk))
        (should (equal (agent-workspace-agent-branch ken) "fix-the-lexer"))
        (should (equal (agent-workspace-test-session--started-at "ken") branch))
        (should (equal (agent-workspace-test-session--git "rev-parse" "fix-the-lexer") branch)))
      ;; Turned off: free again, woken where it was, nothing said.
      (delete-file (expand-file-name "scratch" (agent-workspace-agent-worktree sam)))
      (agent-workspace-sleep sam)
      (let ((agent-workspace-rest-follows-main nil))
        (agent-workspace-wake sam)
        (should (agent-workspace-test-session--state sam 'desk)))
      (should (equal (agent-workspace-test-session--started-at "sam") start))
      (should (= (length (funcall said)) 2)))))

(ert-deftest agent-workspace-session/rename ()
  "Renamed: its session, worktree and branch take its new name (its session
started again); not while it works. On the branch of its work (a prompt's),
it stays there; agent/NAME, where it rests, renamed."
  (agent-workspace-test-session--with-crew "rename"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-rename agent "grace")
      (should (equal (agent-workspace-agent-name agent) "grace"))
      (should (agent-workspace-test-session--state agent 'desk))
      (should (equal (buffer-name (agent-workspace-agent-buffer agent)) "grace · builder"))
      (let ((worktree (expand-file-name ".agent-shell/worktrees/grace/" project)))
        (should (equal (agent-workspace-agent-worktree agent) worktree))
        (should (file-directory-p worktree))
        (should-not (file-exists-p (expand-file-name ".agent-shell/worktrees/ada/" project)))
        (let ((default-directory worktree))
          (should (equal (agent-workspace-test-session--git "branch" "--show-current") "agent/grace"))))
      (should (agent-workspace-test-session--logged :start "grace"))
      (agent-workspace-send agent "hold" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should-error (agent-workspace-rename agent "linus") :type 'user-error)
      ;; Asleep, it stays asleep.
      (agent-workspace-sleep agent)
      (agent-workspace-rename agent "linus")
      (should (eq (agent-workspace-agent-state agent) 'asleep))
      (should (equal (agent-workspace-agent-branch agent) "hold"))
      (let ((default-directory project))
        (should (equal (agent-workspace-test-session--git "branch" "--list" "agent/linus" "agent/grace") "agent/linus"))))))

(defun agent-workspace-test-session--worktree-facts (project dir)
  "What a role change leaves as it was of PROJECT's worktree DIR."
  (list (agent-workspace--worktrees project)
        (file-attribute-inode-number (file-attributes dir))
        (let ((default-directory dir)) (agent-workspace-test-session--git "status" "--porcelain" "--branch"))))

(ert-deftest agent-workspace-session/role-changed ()
  "Its role changed: its worktree, its branch and its lock as they were, its
session started again as its role says; not while it works; asleep, it
stays asleep."
  (agent-workspace-test-session--with-crew "role"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree agent))
           (facts (progn (write-region "wip\n" nil (expand-file-name "wip" dir) nil 'silent)
                         (agent-workspace-test-session--worktree-facts project dir)))
           (moving nil)
           (agent-workspace-moving-functions (list (lambda (agent) (push agent moving)))))
      (agent-workspace-set-role agent "reviewer")
      (should (equal (agent-workspace-agent-role agent) "reviewer"))
      (should (agent-workspace-test-session--state agent 'desk))
      (should (equal (buffer-name (agent-workspace-agent-buffer agent)) "ada · reviewer"))
      (should (= (length (agent-workspace-test-session--logged :start "ada")) 2))
      (should (equal (agent-workspace-agent-worktree agent) dir))
      (should (equal (agent-workspace-test-session--worktree-facts project dir) facts))
      (should-not moving)
      (agent-workspace-send agent "hold" :submit t)
      (should (agent-workspace-test-session--state agent 'working))
      (should-error (agent-workspace-set-role agent "builder") :type 'user-error)
      ;; Asleep, it stays asleep.
      (agent-workspace-sleep agent)
      (agent-workspace-set-role agent "builder")
      (should (eq (agent-workspace-agent-state agent) 'asleep))
      (should (equal (agent-workspace-agent-worktree agent) dir)))))

(ert-deftest agent-workspace-session/a-mode-or-a-model-chosen-with-e ()
  "With e, its mode or its model alone is asked, then its restart. A model of
another kind makes it one of that kind, its own mode and effort dropped:
with a session, once you say yes, in the same worktree on the same branch;
no, nothing changes; asleep, at once; refused while it works, unasked."
  (agent-workspace-test-session--with-crew "edit-kind"
    (let* ((agent-workspace-kinds (append '((mock-two :config agent-shell-mock-agent-make-agent-config
                                                      :models ("opus") :modes ("plan")))
                                          agent-workspace-kinds))
           (ada (agent-workspace-test-session--create "ada" :effort "high"))
           (dir (agent-workspace-agent-worktree ada))
           (facts (agent-workspace-test-session--worktree-facts project dir))
           (asked nil)
           (edit (lambda (what answer yes)
                   (setq asked nil)
                   (cl-letf (((symbol-function 'agent-workspace--current) (lambda (&rest _) ada))
                             ((symbol-function 'completing-read)
                              (lambda (prompt &rest _)
                                (push prompt asked)
                                (if (string-prefix-p "Change" prompt) what answer)))
                             ((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) yes)))
                     (agent-workspace-edit))))
           (has (lambda () (list (agent-workspace-agent-kind ada) (agent-workspace-agent-model ada)
                                 (agent-workspace-agent-mode ada) (agent-workspace-agent-effort ada)))))
      (funcall edit "mode" "plan" nil)
      (should (equal (butlast asked) '("Restart ada for it to take effect? " "Permission mode: ")))
      (should (equal (funcall has) '(mock nil "plan" "high")))
      (let ((buffer (agent-workspace-agent-buffer ada)))
        (funcall edit "model" "mock-two · opus" nil)
        (should (equal (butlast asked) '("Restart ada as a mock-two agent on opus, in a fresh session? "
                                         "Model (builder's: inherit): ")))
        (should (equal (funcall has) '(mock nil "plan" "high")))
        (should (eq (agent-workspace-agent-buffer ada) buffer))
        (should (agent-workspace-live-p ada))
        (agent-workspace-send ada "hold" :submit t)
        (should (agent-workspace-test-session--state ada 'working))
        (should (equal (cadr (should-error (funcall edit "model" "mock-two · opus" t) :type 'user-error))
                       (substitute-command-keys "ada is working: change its kind once it's done")))
        (should-not (seq-find (lambda (prompt) (string-prefix-p "Restart" prompt)) asked))
        (should (equal (funcall has) '(mock nil "plan" "high")))
        (should (eq (agent-workspace-agent-state ada) 'working))
        (should (eq (agent-workspace-agent-buffer ada) buffer)))
      (agent-workspace-restart ada)
      (should (agent-workspace-test-session--state ada 'desk))
      (let ((starts (length (agent-workspace-test-session--logged :start "ada"))))
        (funcall edit "model" "mock-two · opus" t)
        (should (equal (funcall has) '(mock-two "opus" nil nil)))
        (should (agent-workspace-agent-kind-given ada))
        (should (agent-workspace-test-session--state ada 'desk))
        (should (= (length (agent-workspace-test-session--logged :start "ada")) (1+ starts))))
      (should (equal (agent-workspace-agent-worktree ada) dir))
      (should (equal (agent-workspace-test-session--worktree-facts project dir) facts))
      ;; A Claude Code name, picked for a kind that isn't: it runs on it.
      (should (cl-loop for entry in (agent-workspace-test-session--log-entries)
                       thereis (and (equal (plist-get entry :method) "session/set_model")
                                    (equal (plist-get (plist-get entry :params) :modelId) "opus"))))
      ;; Asleep: at once, and it stays asleep.
      (agent-workspace-sleep ada)
      (funcall edit "model" "claude-code · haiku" nil)
      (should (equal (butlast asked) '("Model (builder's: inherit): ")))
      (should (equal (funcall has) '(claude-code "haiku" nil nil)))
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (should-error (agent-workspace-set-kind ada 'no-such "x") :type 'user-error))))

(ert-deftest agent-workspace-session/at-work-in-a-folder-named-as-before ()
  "At work in ROLE-NAME as the new code is loaded: its folder is its there,
its files its; moved as its session next starts, what's open there told
before and after."
  (agent-workspace-test-session--with-crew "at-work"
    (let* ((agent (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree agent))
           (old (expand-file-name ".agent-shell/worktrees/builder-ada/" project))
           (events nil)
           (agent-workspace-moving-functions
            (list (lambda (agent) (push (list 'moving (agent-workspace-agent-worktree agent)) events))))
           (agent-workspace-change-functions
            (list (lambda (agent what)
                    (when (memq what '(moved unmoved))
                      (push (list what (agent-workspace-agent-worktree agent)) events))))))
      (let ((default-directory project))
        (agent-workspace-test-session--git "worktree" "unlock" (directory-file-name dir))
        (agent-workspace-test-session--git "worktree" "move" (directory-file-name dir) (directory-file-name old))
        (agent-workspace-test-session--git "worktree" "lock" "--reason" "agent ada (builder), crew of at-work"
                                           (directory-file-name old)))
      (setf (agent-workspace-agent-worktree agent) old)
      (write-region "wip\n" nil (expand-file-name "wip" old) nil 'silent)
      (should (eq (agent-workspace-file-agent (expand-file-name "wip" old)) agent))
      (should (equal (agent-workspace--worktree-live agent) old))
      (should (file-exists-p old))
      (agent-workspace-restart agent)
      (should (agent-workspace-test-session--state agent 'desk))
      (should (equal (reverse events) (list (list 'moving old) (list 'moved dir))))
      (should (equal (agent-workspace-agent-worktree agent) dir))
      (should (equal (buffer-local-value 'default-directory (agent-workspace-agent-buffer agent)) dir))
      (should (file-exists-p (expand-file-name "wip" dir)))
      (should-not (file-exists-p old))
      (should (eq (agent-workspace-file-agent (expand-file-name "wip" dir)) agent))
      ;; There now: nothing moves again.
      (agent-workspace-restart agent)
      (should (agent-workspace-test-session--state agent 'desk))
      (should (= (length events) 2)))))

(ert-deftest agent-workspace-session/a-name-a-forgotten-agent-left ()
  "Renamed to a name a forgotten agent left (ken, forgotten, his worktree and
branch kept), or whose folder of other repositories is there: refused,
saying why, before anything changes: its name, worktree, branch, session
as they were (doom-pbk.35)."
  (agent-workspace-test-session--with-crew "left"
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (ken (agent-workspace-test-session--create "ken"))
           (session (agent-workspace-agent-buffer ada))
           (dir (agent-workspace-agent-worktree ada)))
      (agent-workspace-forget ken 'keep)
      (should (equal (cadr (should-error (agent-workspace-rename ada "ken") :type 'user-error))
                     "ken is the name of a forgotten agent: its worktree or branch is still there"))
      ;; A folder of the name, nobody's name in it.
      (make-directory (expand-file-name ".agent-shell/repositories/grace/" project) t)
      (should (equal (cadr (should-error (agent-workspace-rename ada "grace") :type 'user-error))
                     ".agent-shell/repositories/grace is there already"))
      (should (equal (agent-workspace-agent-name ada) "ada"))
      (should (equal (agent-workspace-agent-role ada) "builder"))
      (should (eq (agent-workspace-agent-buffer ada) session))
      (should (buffer-live-p session))
      (should (equal (agent-workspace-agent-worktree ada) dir))
      (should (= (length (agent-workspace-test-session--logged :start "ada")) 1)))))

(ert-deftest agent-workspace-session/a-rename-failing-midway ()
  "git failing midway through a rename (its branch not renamed): the agent as
it was: its name, its worktree where it was, locked with its name, its
branch, a session started again; said (doom-pbk.35)."
  (agent-workspace-test-session--with-crew "midway"
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree ada))
           (git (symbol-function 'agent-workspace--git)))
      (cl-letf (((symbol-function 'agent-workspace--git)
                 (lambda (&rest args)
                   (if (equal (seq-take args 2) '("branch" "-m"))
                       (error "git branch: fatal: refused")
                     (apply git args)))))
        (should (equal (cadr (should-error (agent-workspace-rename ada "grace") :type 'user-error))
                       "ada isn't renamed: git branch: fatal: refused")))
      (should (equal (agent-workspace-agent-name ada) "ada"))
      (should (equal (agent-workspace-agent-worktree ada) dir))
      (should (file-directory-p dir))
      (should-not (file-exists-p (expand-file-name ".agent-shell/worktrees/grace/" project)))
      (let ((default-directory dir))
        (should (equal (agent-workspace-test-session--git "branch" "--show-current") "agent/ada")))
      (should (string-prefix-p "agent ada, " (plist-get (agent-workspace-test-worktree-entry project dir) :locked)))
      (should (agent-workspace-test-session--state ada 'desk))
      (should (equal (buffer-name (agent-workspace-agent-buffer ada)) "ada · builder"))
      (should (= (length (agent-workspace-test-session--logged :start "ada")) 2))
      (should-not (agent-workspace-test-session--logged :start "grace")))))

(ert-deftest agent-workspace-session/forget ()
  "Forgotten: out of the crew, its session stopped; its worktree kept if
you say so, else removed when it holds nothing of its own."
  (agent-workspace-test-session--with-crew "forget"
    (let ((ada (agent-workspace-test-session--create "ada"))
          (grace (agent-workspace-test-session--create "grace"))
          (whats nil))
      (let ((agent-workspace-change-functions (list (lambda (_agent what) (push what whats)))))
        (agent-workspace-forget ada 'keep))
      (should (eq (car whats) 'forgotten))
      (should (equal (agent-workspace-agents) (list grace)))
      (should-not (buffer-live-p (agent-workspace-agent-buffer ada)))
      (should (file-directory-p (expand-file-name ".agent-shell/worktrees/ada/" project)))
      ;; Its worktree's removal failing: forgotten all the same, said, the
      ;; failure after (doom-pbk.174).
      (let ((linus (agent-workspace-test-session--create "linus"))
            (whats nil))
        (cl-letf (((symbol-function 'agent-workspace-worktree-remove) (lambda (_) (error "git refused")))
                  (agent-workspace-change-functions (list (lambda (_agent what) (push what whats)))))
          (should-error (agent-workspace-forget linus 'remove))
          (should (eq (car whats) 'forgotten))
          (should (equal (agent-workspace-agents) (list grace)))))
      (agent-workspace-forget grace)
      (should-not (agent-workspace-crews))
      (should-not (file-exists-p (expand-file-name ".agent-shell/worktrees/grace/" project))))))

(ert-deftest agent-workspace-session/forgotten-in-the-background ()
  "Forgotten with THEN: out of the crew at once, Emacs waiting for no removal.
Its name is refused until its worktree is gone, or waited for by what needs
its folder at once."
  (agent-workspace-test-session--with-crew "forget-background"
    (agent-workspace-test-session--create "lea")
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree ada))
           (said nil))
      (agent-workspace-test-with-slow-git (0.5 "worktree remove")
        (agent-workspace-forget ada nil (lambda (&rest args) (push args said)))
        (should-not (agent-workspace-agent "ada" project))
        (should (file-exists-p dir))
        (should-not said)
        (should (agent-workspace--name-left-p project "ada"))
        (should (string-match-p "still being removed"
                                (cadr (should-error (agent-workspace-create :role "tester" :name "ada" :then #'ignore)
                                                    :type 'user-error))))
        (let ((again (agent-workspace-test-session--create "ada")))
          (should (equal said (list (list ada nil nil))))
          (should (= (waited "worktree remove") 0))
          (should (= (waited "worktree add") 1))
          (should (file-exists-p (expand-file-name "README" (agent-workspace-agent-worktree again))))
          ;; Emacs quitting: waited for, half of none left.
          (agent-workspace-forget again 'tidy #'ignore)
          (agent-workspace--removing-wait 20)
          (should-not (file-exists-p dir))
          (should-not (agent-workspace--name-left-p project "ada")))))))

(ert-deftest agent-workspace-session/forgotten-in-the-background-its-work-kept ()
  "Forgotten with THEN, its worktree holding what you weren't shown: kept
with its branches, said once, whatever it was to become.  What you were shown
and chose to remove: gone."
  (agent-workspace-test-session--with-crew "forget-background-work"
    (agent-workspace-test-session--create "lea")
    (let ((notes nil)
          (choice 'remove)
          (asked 0))
      (cl-letf (((symbol-function 'agent-workspace-room-post)
                 (lambda (_project &rest entry)
                   (when (string-match-p "worktree is \\(kept\\|still\\)" (or (plist-get entry :text) ""))
                     (push (plist-get entry :text) notes))))
                ((symbol-function 'agent-workspace--ask-about-work)
                 (lambda (&rest _) (setq asked (1+ asked)) choice)))
        (cl-flet ((forgotten (name work how)
                    ;; Its worktree with WORK, forgotten as HOW says: its folder.
                    (let* ((agent (agent-workspace-test-session--create name))
                           (dir (agent-workspace-agent-worktree agent))
                           (default-directory dir))
                      (write-region "mine\n" nil (expand-file-name "work" dir) nil 'silent)
                      (unless (eq work 'changed)
                        (when (eq work 'lone)
                          (agent-workspace-test-session--git "checkout" "-q" "--detach"))
                        (agent-workspace-test-session--git "add" ".")
                        (agent-workspace-test-session--git "-c" "user.name=T" "-c" "user.email=t@t"
                                                           ;; Its own: two alike, made in the same second,
                                                           ;; are one commit, which another's branch holds.
                                                           "commit" "-q" "-m" (concat "work of " name)))
                      (setq notes nil)
                      (agent-workspace-forget agent how #'ignore)
                      (should-not (agent-workspace-agent name project))
                      (agent-workspace-test-settled)
                      dir)))
          (pcase-dolist (`(,name ,work ,how ,note)
                         '(("ada" changed remove "kept, .*: 1 file not committed")
                           ("ken" committed remove "kept, .*: agent/ken holds 1 commit")
                           ("bob" changed tidy "still there: .*untracked")
                           ("eve" lone tidy "still there: .*commit no branch holds")))
            (let ((dir (forgotten name work how)))
              (should (file-exists-p (expand-file-name "work" dir)))
              (should (= (length notes) 1))
              (should (string-match-p note (car notes)))))
          (should (= asked 0))
          ;; You're asked: removed, or kept.
          (should-not (file-exists-p (forgotten "sam" 'changed nil)))
          (should-not (file-exists-p (forgotten "tim" 'committed nil)))
          (should-not (agent-workspace--name-left-p project "tim"))
          (setq choice 'keep)
          (should (file-exists-p (expand-file-name "work" (forgotten "joe" 'changed nil))))
          (should (= asked 3))
          (should-not notes))))))

(ert-deftest agent-workspace-session/forgotten-in-the-background-a-branch-left ()
  "Its worktree gone, a branch git doesn't delete: that's what is said."
  (agent-workspace-test-session--with-crew "forget-background-branch"
    (agent-workspace-test-session--create "lea")
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (dir (agent-workspace-agent-worktree ada))
           (notes nil)
           (failed nil))
      (cl-letf (((symbol-function 'agent-workspace-room-post)
                 (lambda (_project &rest entry) (push (or (plist-get entry :text) "") notes))))
        (agent-workspace-test-with-slow-git (0 "branch -D")
          (failing t)
          (agent-workspace-forget ada nil (lambda (_agent why _stay) (setq failed why)))
          (agent-workspace-test-settled)))
      (should-not (file-exists-p dir))
      (should (equal failed "Git branch: fatal: disk on fire"))
      (should (member "left, but its branches are still there: Git branch: fatal: disk on fire" notes)))))

;; ====== CLOSING THE CREW ======

(ert-deftest agent-workspace-session/a-process-s-start-read-twice ()
  "A process is the same while its start, read again, is under a second
from the one noted (Linux: each read works it out anew, 10 ms off now and
then); not later (a pid used again), nor a zombie (doom-pbk.73)."
  (let* ((start (current-time))
         (now start)
         (state "S"))
    (cl-letf (((symbol-function 'process-attributes)
               (lambda (_pid) `((start . ,now) (state . ,state)))))
      (should (agent-workspace--alive-p (cons 42 start)))
      (setq now (time-add start 0.01))
      (should (agent-workspace--alive-p (cons 42 start)))
      (setq now (time-subtract start 0.01))
      (should (agent-workspace--alive-p (cons 42 start)))
      (setq now (time-add start 5))
      (should-not (agent-workspace--alive-p (cons 42 start)))
      (setq now start state "Z")
      (should-not (agent-workspace--alive-p (cons 42 start))))
    (cl-letf (((symbol-function 'process-attributes) #'ignore))
      (should-not (agent-workspace--alive-p (cons 42 start))))))

(ert-deftest agent-workspace-session/an-empty-process-list-is-asked-for-again ()
  "The system listing no process: asked again at once, a few times; still
none, nil."
  (let ((asked 0)
        (empty 1))
    (cl-letf (((symbol-function 'list-system-processes)
               (lambda () (and (> (cl-incf asked) empty) (list (emacs-pid))))))
      (should (equal (agent-workspace--system-processes) (list (emacs-pid))))
      (should (= asked 2))
      (setq asked 0)
      (should (equal (mapcar #'car (agent-workspace--process-table)) (list (emacs-pid))))
      (setq asked 0 empty 5)
      (should (agent-workspace--system-processes))
      (setq asked 0 empty 1000)
      (should-not (agent-workspace--system-processes))
      (should (= asked 6)))))

(ert-deftest agent-workspace-session/its-processes-from-a-listing-just-made ()
  "A session's processes found in a listing made in the background, at any
depth, those gone since left out, the system's not asked one by one; with
no listing (no ps, or it printed nothing), from the system's."
  (let ((start (current-time))
        (asked 0)
        (given 'none))
    (cl-letf (((symbol-function 'process-attributes)
               (lambda (pid) (unless (= pid 13) `((ppid . ,(pcase pid (1 0) (10 1) (_ 10))) (start . ,start) (state . "S")))))
              ((symbol-function 'list-system-processes) (lambda () (cl-incf asked) (list 1 10 11))))
      (let ((agent-workspace--processes-listed
             (agent-workspace--background-children "   10     1\n   11    10\n   12    11\n   13    10\n   20     1\n")))
        (should (equal (sort (mapcar #'car (agent-workspace--session-processes 10)) #'<) '(10 11 12)))
        (should (= asked 0)))
      (should (equal (sort (mapcar #'car (agent-workspace--session-processes 10)) #'<) '(10 11)))
      (should (= asked 1)))
    ;; Given after, never as ps ends; no ps, or not started: all the same.
    (pcase-dolist (`(,list ,expected . ,no-ps)
                   `((,(lambda (callback)
                         (funcall callback nil (agent-workspace--background-children "   11    10\n"))
                         'process)
                      t)
                     (,(lambda (callback) (funcall callback nil nil) 'process) nil)
                     (,(lambda (_) (error "Not started")) nil)
                     (,(lambda (_) (setq asked 'listed)) nil no-ps)))
      (setq given 'none)
      (cl-letf (((symbol-function 'agent-workspace--background-list) list)
                ((symbol-function 'executable-find) (if no-ps #'ignore #'identity)))
        (agent-workspace--processes-then (lambda (children) (setq given children)))
        (should (eq given 'none))
        (with-timeout (5) (while (eq given 'none) (accept-process-output nil 0.01)))
        (should (eq (hash-table-p given) expected))
        (should-not (eq given 'none))))
    (should-not (eq asked 'listed))))

(ert-deftest agent-workspace-session/stops-with-no-process-listed ()
  "The system listing no process: an agent put to sleep, and the crew closed,
end their sessions all the same."
  (agent-workspace-test-session--with-crew "unlisted"
    (let* ((ada (agent-workspace-test-session--create "ada"))
           (grace (agent-workspace-test-session--create "grace"))
           (buffers (mapcar #'agent-workspace-agent-buffer (list ada grace)))
           (pids (mapcar (lambda (start) (plist-get start :pid))
                         (append (agent-workspace-test-session--logged :start "ada")
                                 (agent-workspace-test-session--logged :start "grace")))))
      (should (= (length pids) 2))
      (cl-letf (((symbol-function 'list-system-processes) #'ignore))
        (agent-workspace-sleep ada)
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (agent-workspace-close)
        (should (eq (agent-workspace-agent-state grace) 'home)))
      (should-not (seq-some #'buffer-live-p buffers))
      (should (agent-workspace-test-session--wait
               (lambda () (not (seq-some #'agent-workspace-test-session--pid-alive-p pids))))))))

(ert-deftest agent-workspace-session/close-leaves-no-process ()
  "Closing the crew stops every agent at once, asking nothing, one working,
one with its hand raised, a command started outside the agent's process
group, one that outlives its agent (killed only by the reap after it:
doom-pbk.73); afterwards none of their processes is left. Their worktrees
stay."
  (agent-workspace-test-session--with-crew "close"
    (let* ((agent-workspace-exit-timeout 1)
           (ada (agent-workspace-test-session--create "ada"))
           (grace (agent-workspace-test-session--create "grace"))
           (linus (agent-workspace-test-session--create "linus")))
      (agent-workspace-send ada "child" :submit t)
      (agent-workspace-send grace "permission" :submit t)
      (agent-workspace-send linus "orphan" :submit t)
      (should (agent-workspace-test-session--state grace 'hand))
      (should (agent-workspace-test-session--wait (lambda () (agent-workspace-test-session--logged :child "ada"))))
      (should (agent-workspace-test-session--wait (lambda () (agent-workspace-test-session--logged :orphan "linus"))))
      ;; A message waiting for ada's turn's end: agent-shell would ask.
      (should (eq (agent-workspace-send ada "later" :submit t) 'queued))
      (let ((pids (append (mapcar (lambda (start) (plist-get start :pid))
                                  (append (agent-workspace-test-session--logged :start "ada")
                                          (agent-workspace-test-session--logged :start "grace")
                                          (agent-workspace-test-session--logged :start "linus")))
                          (agent-workspace-test-session--logged :child "ada")
                          (agent-workspace-test-session--logged :orphan "linus")))
            (buffers (mapcar #'agent-workspace-agent-buffer (list ada grace linus))))
        (should (= (length pids) 5))
        (should (integerp (car (agent-workspace-test-session--logged :orphan "linus"))))
        (should (seq-every-p #'agent-workspace-test-session--pid-alive-p pids))
        (agent-workspace-test-session--no-questions
          (agent-workspace-close))
        (should-not (agent-workspace-crews))
        (should-not (seq-some #'buffer-live-p buffers))
        (dolist (agent (list ada grace linus))
          (should (eq (agent-workspace-agent-state agent) 'home)))
        (should (agent-workspace-test-session--wait (lambda () (not (seq-some #'agent-workspace-test-session--pid-alive-p pids))) 10))
        (dolist (name '("ada" "grace" "linus"))
          (should (file-directory-p (expand-file-name (concat ".agent-shell/worktrees/" name "/")
                                                      project))))))))

(ert-deftest agent-workspace-session/quitting-emacs-asks-nothing-of-the-crew ()
  "Emacs quitting: agent-shell's question about queued prompts leaves the
crew's sessions out (they end with Emacs); kill-emacs-hook closes the crews."
  (agent-workspace-test-session--with-crew "quit"
    (let ((agent (agent-workspace-test-session--create "ada")))
      (agent-workspace-send agent "hold" :submit t)
      (should (agent-workspace-test-session--wait (lambda () (member "hold" (agent-workspace-test-session--prompts "ada")))))
      (should (eq (agent-workspace-send agent "later" :submit t) 'queued))
      (agent-workspace-test-session--no-questions
        (should (agent-shell--prompt-queue-confirm-kill-emacs)))
      ;; Its queue is as it was.
      (should (map-elt (buffer-local-value 'agent-shell--state (agent-workspace-agent-buffer agent))
                       :pending-prompts))
      (should (memq #'agent-workspace--kill-emacs-h kill-emacs-hook))
      (let ((pid (plist-get (car (agent-workspace-test-session--logged :start "ada")) :pid)))
        (agent-workspace--quit-h)
        (should-not (agent-workspace-crews))
        (should (agent-workspace-test-session--wait (lambda () (not (agent-workspace-test-session--pid-alive-p pid))) 5))))))

;; An agent stopped is killed by a timer if it doesn't exit; a timer ends with
;; Emacs. An Emacs told to end as it starts can hang on macOS, deaf to TERM.
(ert-deftest agent-workspace-session/quitting-emacs-kills-what-was-just-stopped ()
  "Emacs quitting just after a crew was closed: its agent, deaf to TERM and
HUP, is killed as Emacs quits, not left to a timer that never runs."
  (agent-workspace-test-session--with-crew "quit-after"
    (let* ((agent-shell-mock-agent-acp-command
            (append '("sh" "-c" "trap '' TERM HUP; \"$@\"; while :; do sleep 1; done" "sh")
                    agent-shell-mock-agent-acp-command))
           (pid (agent-workspace--agent-pid (agent-workspace-test-session--create "ada"))))
      (unwind-protect
          (progn
            (agent-workspace-close)
            (should-not (agent-workspace-crews))
            (should (agent-workspace-test-session--pid-alive-p pid))
            (agent-workspace--quit-h)
            ;; Killed: a moment for the system to end it.
            (should (agent-workspace-test-session--wait (lambda () (not (agent-workspace-test-session--pid-alive-p pid))) 1)))
        (ignore-errors (signal-process pid 'KILL))))))

(ert-deftest agent-workspace-session/no-timer-while-agents-run ()
  "Agents running, nothing ticks: no timer of the crew's (the app's comes
with it). A stopped session's processes are looked at once, later."
  (agent-workspace-test-session--with-crew "timers"
    (let ((before (append timer-list timer-idle-list)))
      (agent-workspace-test-session--create "ada")
      (agent-workspace-test-session--create "grace")
      ;; Nothing that ticks (a write of crew.json to come is once).
      (should-not (seq-filter (lambda (timer)
                                (and (not (memq timer before))
                                     (timer--repeat-delay timer)
                                     (symbolp (timer--function timer))
                                     (string-prefix-p "agent-workspace" (symbol-name (timer--function timer)))))
                              (append timer-list timer-idle-list)))
      (agent-workspace-close)
      (dolist (timer (append timer-list timer-idle-list))
        (when (and (symbolp (timer--function timer))
                   (string-prefix-p "agent-workspace" (symbol-name (timer--function timer))))
          (should (memq (timer--function timer) '(agent-workspace--reap agent-workspace-crew-save)))
          (should-not (timer--repeat-delay timer)))))))

;; ====== ANOTHER KIND ======
;; The stand-in as another kind than Claude Code: mock (no :claude-code,
;; nothing of its adapter's said), or a kind saying what its adapter does.

(ert-deftest agent-workspace-session/another-kind-waits-on-its-command ()
  "Another kind's agent leaving a command running as its turn ends (a
shell running one, its agent's child): waiting on it, said; done once it
ends.  (Its first prompt before: what runs under it then is its own.)"
  (agent-workspace-test-session--with-crew "command"
    (let ((agent-workspace--background-every '(0.2))
          (file (expand-file-name "aws/command-run" agent-workspace-test-tmp))
          (ada (agent-workspace-test-session--create "ada")))
      (write-region "" nil file)
      (unwind-protect
          (progn
            (agent-workspace-send ada "hello" :submit t)
            (should (agent-workspace-test-session--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
            (should (agent-workspace-test-session--wait
                     (lambda () (plist-member (buffer-local-value 'agent-workspace--background-own
                                                                  (agent-workspace-agent-buffer ada))
                                              :pids))))
            (agent-workspace-send ada (concat "command " file) :submit t)
            (should (agent-workspace-test-session--state ada 'waiting))
            (should (equal (agent-workspace-state-text ada) "waiting on 1 command"))
            (delete-file file)
            (should (agent-workspace-test-session--wait
                     (lambda () (memq (agent-workspace-agent-state ada) '(done desk))))))
        (when (file-exists-p file)
          (delete-file file))))))

(ert-deftest agent-workspace-session/another-kind-s-turn-of-its-own-ends-once-quiet ()
  "Another kind's agent woken by its background task (the stand-in's
\"background\"): a turn of its own, its usage update naming
claude-agent-acp's origin not its end (its kind has no :turn-end-meta),
over once its session is quiet."
  (agent-workspace-test-session--with-crew "quiet"
    (let ((agent-workspace-quiet-turn 2)
          (ada (agent-workspace-test-session--create "ada")))
      (agent-workspace-send ada "background" :submit t)
      (should (agent-workspace-test-session--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      (should (agent-workspace-test-session--state ada 'working 10))
      (should (agent-workspace-test-session--wait
               (lambda () (with-current-buffer (agent-workspace-agent-buffer ada)
                            (save-excursion
                              (goto-char (point-min))
                              (search-forward "the suite passed" nil t))))))
      (agent-workspace-test-sleep 1)
      (should (eq (agent-workspace-agent-state ada) 'working))
      (should (agent-workspace-test-session--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk))) 10)))))

(ert-deftest agent-workspace-session/sub-agents-by-their-kind ()
  "The stand-in's sub-agent working after its turn (its updates naming it as
claude-agent-acp does): an agent whose kind says so (its :subagent-meta)
waits on it, then rests once its Task is over; another kind's (none)
takes its updates for a turn of its own."
  (let ((agent-workspace-kinds (cons '(mock-sub :config agent-shell-mock-agent-make-agent-config
                                                :subagent-meta (claudeCode parentToolUseId))
                                     agent-workspace-kinds))
        (agent-workspace-quiet-turn 60))
    (agent-workspace-test-session--with-crew "sub-agents"
      (let ((ada (agent-workspace-test-session--create "ada" :kind 'mock-sub))
            (ken (agent-workspace-test-session--create "ken"))
            (over (make-temp-name (agent-workspace-test-tmp-file "sub-agent-over-"))))
        ;; Its sub-agent works until told: this Emacs, kept from running a
        ;; few seconds (a busy machine), would miss it waiting.
        (agent-workspace-send ada (concat "sub-agent " over) :submit t)
        (agent-workspace-send ken "sub-agent" :submit t)
        (should (agent-workspace-test-session--state ada 'waiting))
        (should (equal (agent-workspace-state-text ada) "waiting on 1 sub-agent"))
        (should (agent-workspace-test-session--state ken 'working))
        (write-region "" nil over nil 'quiet)
        (should (agent-workspace-test-session--wait
                 (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
        (should (eq (agent-workspace-agent-state ken) 'working))))))

(ert-deftest agent-workspace-session/a-kind-s-asking-mode-for-a-role-s-deny ()
  "A role with deny on a kind that doesn't hold it itself, but has a mode
that asks (its :asking-mode): its agent starts in that mode, so each tool
asks and its rules answer; a role without deny too, denied bd's moves; a
lead's without deny, in its kind's own."
  (let ((agent-workspace-kinds (cons '(mock-asks :config agent-shell-mock-agent-make-agent-config
                                                 :modes ("default" "auto") :mode "auto" :asking-mode "default")
                                     agent-workspace-kinds)))
    (agent-workspace-test-session--with-crew "asking"
      (let* ((roles agent-workspace-role-function)
             (agent-workspace-role-function
              (lambda (project name)
                (let ((role (funcall roles project name)))
                  (pcase name
                    ("investigator" (plist-put (plist-put (copy-sequence role) :deny nil) :leads t))
                    ("scribe" (plist-put (copy-sequence role) :deny nil))
                    (_ role))))))
        (agent-workspace-test-session--create "ada" :kind 'mock-asks)
        (agent-workspace-test-session--create "sam" :role "investigator" :kind 'mock-asks)
        (agent-workspace-test-session--create "kim" :role "scribe" :kind 'mock-asks)
        (should (equal (agent-workspace-test-session--mode-set "ada") '("default")))
        (should (equal (agent-workspace-test-session--mode-set "kim") '("default")))
        (should (equal (agent-workspace-test-session--mode-set "sam") '("auto")))))))

(ert-deftest agent-workspace-session/a-role-s-rules-in-a-kind-s-own-syntax ()
  "A role's tools and deny, Claude Code's syntax, in another kind's own:
Qwen Code's flags as they are; Copilot's patterns, what they can't say
left out; OpenCode's permission config, its deny alone."
  (should (equal (agent-workspace--command-prefix "git push:*") "git push"))
  (should (equal (agent-workspace--command-prefix "git push *") "git push"))
  (should (equal (agent-workspace--command-prefix "make") "make"))
  (should-not (agent-workspace--command-prefix "git -C * push"))
  (should (equal (mapcar #'agent-workspace--copilot-rule
                         '("Bash(git push:*)" "Bash(make test)" "Bash" "Bash(git -C * push)" "Edit" "Write(src/a.el)"
                           "Edit(docs/**)" "Read" "Grep" "mcp__agent-ui__show" "mcp__github" "WebSearch"))
                 '("shell(git push:*)" "shell(make test)" "shell" nil "write" "write(src/a.el)"
                   nil "read" nil "agent-ui(show)" "github" nil)))
  (should (equal (json-serialize
                  (list (cons 'permission
                              (agent-workspace--opencode-permission
                               '("Bash(git push:*)" "Bash(git -C * push)" "Edit" "Write" "Edit(docs/**)" "WebFetch" "Read")))))
                 "{\"permission\":{\"bash\":{\"git push *\":\"deny\",\"git -C * push\":\"deny\"},\"edit\":\"deny\",\"webfetch\":\"deny\"}}"))
  (should-not (agent-workspace--opencode-permission '("Read" "Edit(docs/**)")))
  ;; Each into its client: Qwen Code's and Copilot's flags after its own,
  ;; OpenCode's config in its environment.
  (let* ((rules '(:tools ("Read" "Bash(bd:*)") :deny ("Bash(git push:*)" "Edit")))
         (client (lambda (config)
                   (funcall (alist-get :client-maker config) nil)))
         (config (lambda () (list (cons :client-maker
                                        (lambda (_buffer)
                                          (list (cons :command "agent") (cons :command-params '("acp"))
                                                (cons :environment-variables '("A=1")))))))))
    (should (equal (alist-get :command-params (funcall client (agent-workspace--qwen-code-rules (funcall config) rules)))
                   '("acp" "--allowed-tools" "Read" "--allowed-tools" "Bash(bd:*)"
                     "--exclude-tools" "Bash(git push:*)" "--exclude-tools" "Edit")))
    (should (equal (alist-get :command-params (funcall client (agent-workspace--copilot-rules (funcall config) rules)))
                   '("acp" "--allow-tool" "read" "--allow-tool" "shell(bd:*)"
                     "--deny-tool" "shell(git push:*)" "--deny-tool" "write")))
    (should (equal (alist-get :environment-variables (funcall client (agent-workspace--opencode-rules (funcall config) rules)))
                   '("OPENCODE_CONFIG_CONTENT={\"permission\":{\"bash\":{\"git push *\":\"deny\"},\"edit\":\"deny\"}}" "A=1")))
    (should (equal (agent-workspace--opencode-rules (funcall config) '(:tools ("Read"))) (funcall config)))))

(defun agent-workspace-test-session--denied-p (command deny)
  "Non-nil if one of DENY's Bash rules matches COMMAND, as Claude Code does:
Bash(PREFIX:*) as `agent-workspace-test-session--allowed-p', else each *
any text."
  (seq-some (lambda (rule)
              (when (string-match "\\`Bash(\\(.*\\))\\'" rule)
                (let ((pattern (match-string 1 rule)))
                  (if (string-suffix-p ":*" pattern)
                      (agent-workspace-test-session--allowed-p command (list rule))
                    (string-match-p (concat "\\`" (mapconcat #'regexp-quote (split-string pattern "\\*") "[^z-a]*") "\\'")
                                    command)))))
            deny))

(defconst agent-workspace-test-session--bd-moving
  '("bd update p-1 --status open" "bd update p-1 --status=closed" "bd update --status open p-1" "bd update p-1 -s open"
    "bd update -s open p-1" "bd update p-1 --notes \"a\nb\" --status open" "bd update p-1 --assignee ada"
    "bd update p-1 --assignee \"\"" "bd update p-1 -a ada" "bd update p-1 --add-label build" "bd update p-1 -l build"
    "bd update p-1 --remove-label build" "bd update p-1 --set-labels a,b" "bd update p-1 --claim"
    "bd update p-1 --claim --json" "bd update --claim p-1" "bd update p-1 --defer tomorrow"
    "bd close p-1" "bd close p-1 --reason \"done\"" "bd done p-1" "bd todo done p-1" "bd reopen p-1" "bd assign p-1 ada"
    "bd unclaim p-1" "bd label add p-1 build" "bd label remove p-1 build" "bd tag p-1 build" "bd set-state p-1 a=b"
    "bd defer p-1" "bd undefer p-1" "bd reclaim" "bd delete p-1 --force" "bd duplicate p-1 --of p-2"
    "bd supersede p-1 --with p-2" "bd ready --claim" "bd ready --label build --claim --json"
    "bd batch" "bd batch -f ops.txt" "bd sql \"UPDATE issues SET status = 'open'\"" "bd duplicates --auto-merge")
  "Commands of bd that change an issue's labels, status or assignee.")

(defconst agent-workspace-test-session--bd-free
  '("bd show p-1 --json" "bd list --status open --json" "bd list --label triage --assignee ada" "bd ready"
    "bd ready --json" "bd search \"escapes\"" "bd create --title \"Close it\" --labels build,flow:ticket --status blocked"
    "bd create --title x --assignee ada -l build" "bd update p-1 --title \"New\"" "bd update p-1 --body-file -"
    "bd update p-1 --description \"d\"" "bd update p-1 --design \"d\"" "bd update p-1 --design-file d.md"
    "bd update p-1 --acceptance \"a\"" "bd update p-1 --notes \"its status is open\""
    "bd update p-1 --append-notes \"n\"" "bd update p-1 --type bug --priority 1"
    "bd update p-1 --title x --if-status open --if-assignee ada" "bd dep add p-1 p-2" "bd comment p-1 \"closed?\""
    "bd duplicates" "bd todo add \"x\"")
  "Commands of bd that every role may run as before.")

(ert-deftest agent-workspace-session/only-a-lead-moves-issues-with-bd ()
  "Every role but a lead's is denied the bd commands that change an issue's
labels, status or assignee, whatever its own tools and deny, each starter
and a role with neither; nothing else of bd; a lead none of them."
  (let ((roles (append (list '(:name "bare"))
                       (mapcar (lambda (file) (car (agent-workspace-role-read file)))
                               (directory-files agent-workspace-starter-roles-directory t "\\.md\\'")))))
    (should (seq-find (lambda (role) (plist-get role :leads)) roles))
    (dolist (role roles)
      (let ((rules (agent-workspace--session-rules role)))
        (dolist (command agent-workspace-test-session--bd-moving)
          (should (eq (and (agent-workspace-test-session--denied-p command (plist-get rules :deny)) t)
                      (not (plist-get role :leads)))))
        (dolist (command agent-workspace-test-session--bd-free)
          (should-not (agent-workspace-test-session--denied-p command (plist-get rules :deny))))
        ;; Its own deny first, kept.
        (should (equal (seq-take (plist-get rules :deny) (length (plist-get role :deny))) (plist-get role :deny))))))
  ;; A role denied these alone: the user's own denied tools stay.
  (let ((denied (lambda (role)
                  (append (map-nested-elt
                           (agent-workspace--claude-code-rules
                            (list (cons :session-meta (copy-tree '((claudeCode (options (disallowedTools . ["WebSearch"])))))))
                            (agent-workspace--session-rules role))
                           '(:session-meta claudeCode options disallowedTools))
                          nil))))
    (should (equal (funcall denied '(:name "bare")) (cons "WebSearch" agent-workspace--bd-denied)))
    (should (equal (funcall denied '(:name "bare" :deny ("Edit"))) (cons "Edit" agent-workspace--bd-denied)))
    (should (equal (funcall denied '(:name "lead" :leads t)) '("WebSearch")))))

(ert-deftest agent-workspace-session/what-a-session-is-denied ()
  "The deny of the role a session started with, filled in, then bd's moves
of an issue but for a lead; a worker's while its session lasts, whatever
role it has by then; no agent: what every role but a lead's is denied."
  (let* ((roles '(("builder" :name "builder" :deny ("Bash(git -C {main} reset:*)"))
                  ("reviewer" :name "reviewer" :deny ("Edit"))
                  ("lead" :name "lead" :leads t :deny ("Write"))))
         (agent-workspace-role-function (lambda (_project name) (cdr (assoc name roles)))))
    (cl-flet ((agent (role)
                (agent-workspace--make-agent :name "ada" :role role :project "/tmp/project/")))
      (should (equal (agent-workspace-session-deny (agent "builder"))
                     (cons "Bash(git -C /tmp/project reset:*)" agent-workspace--bd-denied)))
      (should (equal (agent-workspace-session-deny (agent "lead")) '("Write")))
      (should (equal (agent-workspace-session-deny nil) agent-workspace--bd-denied))
      (with-temp-buffer
        (let ((worker (agent "reviewer")))
          (agent-workspace--worker-set worker t)
          (setf (agent-workspace-agent-buffer worker) (current-buffer))
          (puthash worker '("builder" . "demo-1") agent-workspace--session-roles)
          (should (equal (car (agent-workspace-session-deny worker)) "Bash(git -C /tmp/project reset:*)")))))))

(ert-deftest agent-workspace-session/bd-s-moves-by-kind ()
  "Those denials as each kind's own rules: Gemini CLI and OpenCode hold each
of them.  Copilot denies whole commands, and can't deny a flag: bd update
and bd ready aren't allowed there, so asked, bd's other commands allowed
one by one; with a lead's rules, all of bd."
  (should-not (agent-workspace--kind-unheld 'gemini-cli agent-workspace--bd-denied))
  (should-not (agent-workspace-role-mode '(:tools ("Bash(bd:*)")) 'gemini-cli))
  (should (equal (agent-workspace-role-mode '(:tools ("Bash(bd:*)")) 'codex) "read-only"))
  (should-not (agent-workspace-role-mode '(:tools ("Bash(bd:*)") :leads t) 'codex))
  (let ((commands (alist-get 'bash (agent-workspace--opencode-permission agent-workspace--bd-denied))))
    (should (= (length commands) (length agent-workspace--bd-denied)))
    (dolist (command '("bd close *" "bd update --status*" "bd update * --status*" "bd update * -s *"))
      (should (equal (alist-get (intern command) commands) "deny"))))
  (let* ((flags (lambda (role)
                  (alist-get :command-params
                             (funcall (alist-get :client-maker
                                                 (agent-workspace--copilot-rules
                                                  (list (cons :client-maker (lambda (_buffer) (list (cons :command "copilot")))))
                                                  (agent-workspace--session-rules role)))
                                      nil))))
         (given (lambda (flag params) (cl-loop for (name value) on params by #'cddr when (equal name flag) collect value)))
         (params (funcall flags '(:tools ("Read" "Bash(bd:*)" "Bash(bd update:*)" "Bash(git log:*)"))))
         (allowed (funcall given "--allow-tool" params))
         (denied (funcall given "--deny-tool" params)))
    (dolist (rule '("read" "shell(git log:*)" "shell(bd show:*)" "shell(bd list:*)" "shell(bd create:*)"))
      (should (member rule allowed)))
    (dolist (rule '("shell(bd:*)" "shell(bd update:*)" "shell(bd ready:*)"))
      (should-not (member rule allowed))
      (should-not (member rule denied)))
    (dolist (rule '("shell(bd close:*)" "shell(bd label:*)" "shell(bd sql:*)"))
      (should (member rule denied)))
    ;; None allowed that's denied, whole or by a flag.
    (dolist (command agent-workspace--copilot-bd-commands)
      (should-not (seq-some (lambda (rule) (string-match-p (format "\\`Bash(bd %s[: ]" (regexp-quote command)) rule))
                            agent-workspace--bd-denied)))
    (let ((lead (funcall flags '(:tools ("Bash(bd:*)") :leads t))))
      (should (member "shell(bd:*)" (funcall given "--allow-tool" lead)))
      (should-not (funcall given "--deny-tool" lead)))))

(ert-deftest agent-workspace-session/a-kind-holds-its-role-s-rules-itself ()
  "A kind holding a role's rules itself (its :rules: Qwen Code's flags, the
stand-in as it): its agent's command line has them, after agent-shell's
own; it starts in its kind's own mode, not one that asks; a role with
neither tools nor deny, what every role may run and is denied alone.  Claude Code's still in its options."
  (let ((agent-workspace-kinds (cons '(mock-qwen :config agent-shell-mock-agent-make-agent-config
                                                 :modes ("default" "auto") :mode "auto"
                                                 :asking-mode "default"
                                                 :rules agent-workspace--qwen-code-rules)
                                     agent-workspace-kinds)))
    (agent-workspace-test-session--with-crew "own-rules"
      (let* ((roles agent-workspace-role-function)
             (agent-workspace-role-function
              (lambda (project name)
                (let ((role (funcall roles project name)))
                  (if (equal name "investigator") (plist-put (plist-put (copy-sequence role) :deny nil) :tools nil) role)))))
        (agent-workspace-test-session--create "ada" :kind 'mock-qwen)
        (agent-workspace-test-session--create "sam" :role "investigator" :kind 'mock-qwen)
        (let ((args (append (plist-get (car (agent-workspace-test-session--logged :start "ada")) :args) nil)))
          (should (equal (seq-take (member "--exclude-tools" args) 2) '("--exclude-tools" "Bash(git push:*)")))
          (should (member "--allowed-tools" args))
          (should (member "Bash(bd:*)" args)))
        (should (equal (append (plist-get (car (agent-workspace-test-session--logged :start "sam")) :args) nil)
                       (append (mapcan (lambda (rule) (list "--allowed-tools" rule)) (agent-workspace--every-role-tools))
                               (mapcan (lambda (rule) (list "--exclude-tools" rule))
                                       (copy-sequence agent-workspace--bd-denied)))))
        (should (equal (agent-workspace-test-session--mode-set "ada") '("auto")))
        (should (equal (agent-workspace-test-session--mode-set "sam") '("auto")))))))

(ert-deftest agent-workspace-session/a-role-s-deny-as-gemini-cli-s-policy ()
  "A role's deny, Claude Code's syntax, as Gemini CLI's policy rules: a
command as its prefix, one with a * inside as a regular expression on
its JSON text, the edits, reads and MCP tools by their names; what it
can't hold in every mode (an edit's path) or say (Task) left out, each
rule once."
  (should (equal (agent-workspace--gemini-cli-rule "Bash(git push:*)")
                 "[[rule]]\ntoolName = \"run_shell_command\"\ncommandPrefix = \"git push\"\ndecision = \"deny\"\npriority = 999\n"))
  (should (equal (agent-workspace--gemini-cli-rule "Bash")
                 "[[rule]]\ntoolName = \"run_shell_command\"\ndecision = \"deny\"\npriority = 999\n"))
  (should (string-search "commandPrefix = \"git branch -D\"\n" (agent-workspace--gemini-cli-rule "Bash(git branch -D:*)")))
  (should (string-search "commandPrefix = \"git push\"\n" (agent-workspace--gemini-cli-rule "Bash(git push)")))
  ;; A * inside: RE2, each * a JSON string's text, then a word's end, in
  ;; TOML's quotes.
  (should (equal (agent-workspace--gemini-cli-regexp "git -C * push")
                 "git -C (?:[^\"\\\\]|\\\\.)* push(?:[\\s\"]|\\\\\")"))
  (should (equal (agent-workspace--gemini-cli-regexp "echo \"a.b\" * (x)")
                 "echo \\\\\"a\\.b\\\\\" (?:[^\"\\\\]|\\\\.)* \\(x\\)(?:[\\s\"]|\\\\\")"))
  (should (string-search
           "commandRegex = \"git -C (?:[^\\\"\\\\\\\\]|\\\\\\\\.)* push(?:[\\\\s\\\"]|\\\\\\\\\\\")\"\n"
           (agent-workspace--gemini-cli-rule "Bash(git -C * push *)")))
  (should (equal (agent-workspace--gemini-cli-rule "Edit")
                 "[[rule]]\ntoolName = [\"replace\", \"write_file\"]\ndecision = \"deny\"\npriority = 999\n"))
  (should (string-search "toolName = [\"read_file\", \"read_many_files\"]\n" (agent-workspace--gemini-cli-rule "Read")))
  (should (string-search "toolName = [\"web_fetch\"]\n" (agent-workspace--gemini-cli-rule "WebFetch")))
  (should (string-search "mcpName = \"agent-ui\"\ntoolName = \"show\"\n"
                         (agent-workspace--gemini-cli-rule "mcp__agent-ui__show")))
  (should (string-search "mcpName = \"github\"\ntoolName = \"*\"\n" (agent-workspace--gemini-cli-rule "mcp__github")))
  (dolist (rule '("Edit(docs/**)" "Write(src/a.el)" "Read(~/.ssh/**)" "WebFetch(domain:example.com)" "Task"))
    (should-not (agent-workspace--gemini-cli-rule rule)))
  ;; The file: each rule once (Edit and Write the same tools, git -C *
  ;; push with and without its arguments the same expression).
  (let ((policy (agent-workspace--gemini-cli-policy
                 '("Edit" "Write" "Edit(docs/**)" "Bash(git push:*)" "Bash(git -C * push)" "Bash(git -C * push *)"))))
    (should (string-prefix-p "# " policy))
    (should (= (length (split-string policy "\\[\\[rule\\]\\]")) 4)))
  (should-not (agent-workspace--gemini-cli-policy '("Edit(docs/**)" "Task")))
  ;; Into its client: --admin-policy FILE after its own, the file the
  ;; policy; none to say, the config as it was.
  (let* ((config (lambda () (list (cons :client-maker
                                        (lambda (_buffer)
                                          (list (cons :command "gemini") (cons :command-params '("--acp"))))))))
         (params (alist-get :command-params
                            (funcall (alist-get :client-maker
                                                (agent-workspace--gemini-cli-rules
                                                 (funcall config) '(:tools ("Read") :deny ("Bash(git push:*)" "Bash(echo é * x)"))))
                                     nil))))
    (should (equal (seq-take params 2) '("--acp" "--admin-policy")))
    (unwind-protect
        (should (equal (with-temp-buffer (insert-file-contents (nth 2 params)) (buffer-string))
                       (agent-workspace--gemini-cli-policy '("Bash(git push:*)" "Bash(echo é * x)"))))
      (delete-file (nth 2 params)))
    (should (equal (agent-workspace--gemini-cli-rules (funcall config) '(:tools ("Read") :deny ("Edit(docs/**)")))
                   (funcall config)))))

(ert-deftest agent-workspace-session/gemini-cli-holds-its-role-s-deny ()
  "A Gemini CLI agent (the stand-in as it) whose role has deny: its policy
in its project's .agent-shell/agent-workspace/gemini-cli/NAME.toml, given
by --admin-policy, and it starts in its own mode, not the one that asks;
a role with a deny it can't hold in every mode (an edit's path) in the
one that asks; a role denied nothing (a lead's, without deny), no policy."
  (let ((agent-workspace-kinds (cons '(mock-gemini :config agent-shell-mock-agent-make-agent-config
                                                   :modes ("default" "yolo") :mode "yolo"
                                                   :rules agent-workspace--gemini-cli-rules
                                                   :holds agent-workspace--gemini-cli-rule
                                                   :asking-mode "default")
                                     agent-workspace-kinds)))
    (agent-workspace-test-session--with-crew "gemini-policy"
      (let* ((roles agent-workspace-role-function)
             (agent-workspace-role-function
              (lambda (project name)
                (let ((role (funcall roles project name)))
                  (pcase name
                    ("investigator" (plist-put (plist-put (copy-sequence role) :deny nil) :leads t))
                    ("scribe" (plist-put (copy-sequence role) :deny '("Bash(git push:*)" "Edit(docs/**)")))
                    (_ role))))))
        (agent-workspace-test-session--create "ada" :kind 'mock-gemini)
        (agent-workspace-test-session--create "sam" :role "investigator" :kind 'mock-gemini)
        (agent-workspace-test-session--create "kim" :role "scribe" :kind 'mock-gemini)
        (let ((file (expand-file-name ".agent-shell/agent-workspace/gemini-cli/ada.toml" default-directory))
              (args (append (plist-get (car (agent-workspace-test-session--logged :start "ada")) :args) nil)))
          (should (equal (seq-take (member "--admin-policy" args) 2) (list "--admin-policy" file)))
          (let ((policy (with-temp-buffer (insert-file-contents file) (buffer-string))))
            (should (string-search "commandPrefix = \"git push\"\n" policy))
            (should (string-search "commandPrefix = \"bd close\"\n" policy))
            (should (string-search "commandRegex = \"bd update (" policy))))
        (should-not (member "--admin-policy" (append (plist-get (car (agent-workspace-test-session--logged :start "sam")) :args) nil)))
        (should (member "--admin-policy" (append (plist-get (car (agent-workspace-test-session--logged :start "kim")) :args) nil)))
        (should (equal (agent-workspace-test-session--mode-set "ada") '("yolo")))
        (should (equal (agent-workspace-test-session--mode-set "sam") '("yolo")))
        (should (equal (agent-workspace-test-session--mode-set "kim") '("default")))))))

(provide 'agent-workspace-session-tests)

;;; agent-workspace-session-tests.el ends here
