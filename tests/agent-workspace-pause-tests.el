;;; agent-workspace-pause-tests.el --- Tests for Agent workspace: Pause and Resume  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-pause.el: a crew paused, paused now and resumed.  Who
;; finishes and who sleeps, a lead left alone; nothing taken, added, fired
;; or delivered meanwhile; what's kept of a turn interrupted, and gone on
;; with at Resume; what you do meanwhile; the pause kept over a crew closed
;; and opened, crew.json as committed untouched; what shows it.  Real crews
;; of stand-in agents (tests/stand-in.el) on throwaway projects, their
;; issues the stand-in bd's.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defvar agent-workspace-test-pause--log nil "The stand-ins' log file, this test's.")

(defun agent-workspace-test-pause--run (program &rest args)
  "PROGRAM run with ARGS in `default-directory': its output."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process program nil '(t nil) nil args))
      (error "%s %S failed: %s" program args (buffer-string)))
    (buffer-string)))

(defconst agent-workspace-test-pause--committed
  "{\"version\": 2, \"agents\": [{\"name\": \"lea\", \"role\": \"lead\"}]}\n"
  "The crew each test's project commits.")

(defun agent-workspace-test-pause--project (name)
  "A project NAME, a git repository with a commit, its issues the stand-in bd's."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awps/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (expand-file-name ".agent-workspace" dir) t)
    (let ((default-directory dir))
      (agent-workspace-test-pause--run "git" "init" "-q" "-b" "main")
      (agent-workspace-test-git-user)
      (write-region "hello\n" nil "README")
      (write-region agent-workspace-test-pause--committed nil ".agent-workspace/crew.json")
      (agent-workspace-test-pause--run "git" "add" "README" ".agent-workspace")
      (agent-workspace-test-pause--run "git" "commit" "-q" "-m" "first")
      (agent-workspace-test-stand-in-bd-init))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-pause--issue (project title)
  "A ready issue of PROJECT for a builder: TITLE.  Its id."
  (let ((default-directory project))
    (alist-get 'id (json-parse-string
                    (agent-workspace-test-pause--run "bd" "create" "--title" title "--labels" "build"
                                                     "--priority" "2" "--type" "task" "--json")
                    :object-type 'alist))))

(defun agent-workspace-test-pause--bd (project id)
  "Issue ID of PROJECT: (STATUS . ASSIGNEE)."
  (let* ((default-directory project)
         (issue (car (json-parse-string (agent-workspace-test-pause--run "bd" "show" id "--json")
                                        :object-type 'alist :array-type 'list :null-object nil))))
    (cons (alist-get 'status issue) (alist-get 'assignee issue))))

(defmacro agent-workspace-test-pause (name &rest body)
  "BODY in a new project NAME (`project'), its app open.
Its crew the one it commits: a lead, lea.  A new agent doesn't loop."
  (declare (indent 1))
  `(agent-workspace-test-with-stand-in-bd
     (agent-workspace-test-with-reset
       (agent-workspace-test-frame-size 220 40)
       (let* ((project (agent-workspace-test-pause--project ,name))
              (default-directory project)
              (agent-workspace-test-pause--log (expand-file-name (concat "awps/" ,name ".log") agent-workspace-test-tmp))
              (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-pause--log) process-environment))
              (agent-ui-trust-file (agent-workspace-test-tmp-file (format "awps-trust/%s.eld" ,name)))
              (agent-workspace--apps (make-hash-table :test #'equal))
              (agent-workspace--pauses (make-hash-table :test #'equal))
              (agent-workspace--pause-linger 0)
              (agent-workspace-kind 'mock)
              (agent-workspace-loop nil)
              (agent-workspace-loop-retry 0.2)
              (agent-workspace-loop-check nil)
              (agent-workspace-agents-talk t))
         (when (file-exists-p agent-workspace-test-pause--log) (delete-file agent-workspace-test-pause--log))
         (unwind-protect
             (progn
               (agent-workspace-open t)
               (agent-workspace-test-pause--state '(desk) (agent-workspace-agent "lea" project))
               ,@body)
           (agent-workspace--pause-timers-stop project)
           (agent-workspace-close-all)
           (agent-workspace--close-app project))))))

(defun agent-workspace-test-pause--wait (predicate)
  "Wait until PREDICATE returns non-nil, 30 seconds at most; fail if it doesn't."
  (should (agent-workspace-test-wait-for predicate 30)))

(defun agent-workspace-test-pause--state (states &rest agents)
  "Wait until each of AGENTS is in one of STATES."
  (agent-workspace-test-pause--wait
   (lambda () (seq-every-p (lambda (agent) (memq (agent-workspace-agent-state agent) states)) agents))))

(defun agent-workspace-test-pause--make (name &rest keys)
  "A builder NAME made with KEYS, started: at the desk, or at work."
  (let ((agent (apply #'agent-workspace-create :role "builder" :name name keys)))
    (agent-workspace-test-pause--state (if (or (plist-get keys :prompt) (plist-get keys :issue)) '(working) '(desk))
                                       agent)
    agent))

(defun agent-workspace-test-pause--prompts (name)
  "The prompts the stand-in NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-pause--log)
           when (and (equal (plist-get entry :agent) name) (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (or (plist-get block :text) ""))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-pause--prompted (name text)
  "Wait until the stand-in NAME got a prompt with TEXT in it."
  (agent-workspace-test-pause--wait
   (lambda () (seq-some (lambda (prompt) (string-search text prompt)) (agent-workspace-test-pause--prompts name)))))

(defun agent-workspace-test-pause--said (project)
  "What PROJECT's room said of its pause, in order: (AGENT . TEXT) each."
  (cl-loop for entry in (agent-workspace-test-json-lines
                         (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project))
           when (string-match-p "\\`\\(?:⏸\\|▶\\)" (or (plist-get entry :text) ""))
           collect (cons (plist-get entry :agent) (plist-get entry :text))))

(defun agent-workspace-test-pause--how (agent)
  "What Resume does with AGENT, by its crew's pause: its entry's :how."
  (plist-get (agent-workspace--pause-entry agent) :how))

(defun agent-workspace-test-pause--state-of (project)
  "PROJECT's crew's pause: (STATE FINISHING...), or nil."
  (when-let* ((state (agent-workspace-crew-pause-state project)))
    (cons (plist-get state :state) (plist-get state :finishing))))

;; ====== PAUSE ======

(ert-deftest agent-workspace-pause/those-at-work-finish-then-sleep ()
  "Pause: one at rest sleeps at once, one at work once its turn is over.
Its issue closed as it would have been; the ready one taken by neither,
though both loop; the lead left alone.  Then Resume: both awake, their
loops as they were, the ready issue taken."
  (agent-workspace-test-pause "finish"
    (let* ((lea (agent-workspace-agent "lea" project))
           ;; Its turn ended below, not by time: a loaded machine takes long
           ;; to start ada.
           (over (expand-file-name "awps/finish-over" agent-workspace-test-tmp))
           (prompt (progn (when (file-exists-p over) (delete-file over))
                          (concat "until " over)))
           (ken (agent-workspace-test-pause--make "ken" :prompt prompt))
           (ada (agent-workspace-test-pause--make "ada"))
           (agent-workspace-loop t)
           id)
      (agent-workspace-crew-pause project)
      (should (equal (agent-workspace-test-pause--state-of project) '(pausing "ken")))
      (should (eq (agent-workspace-agent-state ada) 'asleep))
      (should (eq (agent-workspace-agent-state ken) 'working))
      (dolist (agent (list ken ada))
        (agent-workspace-loop-set agent t))
      (setq id (agent-workspace-test-pause--issue project "close: next"))
      (agent-workspace--loop-look-all project)
      (should (eq (agent-workspace-agent-state ken) 'working))
      (write-region "" nil over nil 'silent)
      (agent-workspace-test-pause--state '(asleep) ken)
      (should (equal (agent-workspace-test-pause--state-of project) '(paused)))
      (should (equal (agent-workspace-test-pause--prompts "ken") (list prompt)))
      (agent-workspace-test-sleep 0.5)
      (should (equal (agent-workspace-test-pause--bd project id) '("open")))
      (should (eq (agent-workspace-agent-state lea) 'desk))
      (should (seq-every-p #'agent-workspace-agent-loop (list ken ada)))
      (agent-workspace-crew-resume project)
      (should-not (agent-workspace-crew-pause-state project))
      (agent-workspace-test-pause--wait
       (lambda () (equal (car (agent-workspace-test-pause--bd project id)) "closed")))
      (should (seq-every-p #'agent-workspace-live-p (list ken ada)))
      (should (equal (mapcar #'cdr (agent-workspace-test-pause--said project))
                     '("⏸ Pause: nothing new starts; finishing: ken"
                       "⏸ paused: those finishing are done, and sleep now"
                       "▶ Resume: the crew goes on, paused <1m"))))))

(ert-deftest agent-workspace-pause/a-claim-on-its-way-is-given-back ()
  "An issue a loop was claiming as its crew is paused is open again."
  (agent-workspace-test-pause "claim"
    (let ((ken (agent-workspace-test-pause--make "ken"))
          (id (agent-workspace-test-pause--issue project "hold: it")))
      (agent-workspace-loop-set ken t)
      (agent-workspace--loop-look ken)
      (should (agent-workspace--loop-get ken :busy))
      (agent-workspace-crew-pause project)
      (agent-workspace-test-pause--wait (lambda () (not (agent-workspace--loop-get ken :busy))))
      (agent-workspace-test-pause--wait
       (lambda () (member (agent-workspace-test-pause--bd project id) '(("open") ("open" . "")))))
      (should (eq (agent-workspace-agent-state ken) 'asleep))
      (should-not (agent-workspace-test-pause--prompts "ken")))))

(ert-deftest agent-workspace-pause/text-typed-is-not-lost ()
  "One at rest, text typed at its prompt, sleeps only once that's gone."
  (agent-workspace-test-pause "typed"
    (let ((ken (agent-workspace-test-pause--make "ken"))
          (agent-workspace--pause-again 0.2)
          (typed t))
      (cl-letf (((symbol-function 'agent-workspace--loop-typed-p) (lambda (_agent) typed)))
        (agent-workspace-crew-pause project)
        (agent-workspace-test-sleep 0.6)
        (should (eq (agent-workspace-agent-state ken) 'desk))
        (setq typed nil)
        (agent-workspace-test-pause--state '(asleep) ken)))))

;; ====== PAUSE NOW ======

(ert-deftest agent-workspace-pause/now-interrupts-and-resume-goes-on ()
  "Pause now during a Pause: the turn still running stopped, its process too.
Its issue, branch and uncommitted file kept, and the prompt queued.  At
Resume it's told to go on with its issue, in a fresh session; one asleep
before the pause stays asleep; one whose issue was closed meanwhile is
only woken."
  (agent-workspace-test-pause "now"
    (let* ((lea (agent-workspace-agent "lea" project))
           (id (agent-workspace-test-pause--issue project "hold: the lexer"))
           (gone (agent-workspace-test-pause--issue project "hold: closed since"))
           (ken (agent-workspace-test-pause--make "ken" :issue id :issue-title "hold: the lexer"))
           (bob (agent-workspace-test-pause--make "bob" :issue gone :issue-title "hold: closed since"))
           (ada (agent-workspace-test-pause--make "ada"))
           (branch (agent-workspace-agent-branch ken))
           (file (expand-file-name "draft" (agent-workspace-agent-worktree ken)))
           (process (agent-workspace--session-process (agent-workspace-agent-buffer ken))))
      (write-region "half\n" nil file)
      (agent-workspace-send ken "and the docs" :submit t)
      (agent-workspace-sleep ada)
      (agent-workspace-crew-pause project)
      (should (equal (agent-workspace-test-pause--state-of project) '(pausing "ken" "bob")))
      (agent-workspace-crew-pause project :now t)
      (should (equal (agent-workspace-test-pause--state-of project) '(paused)))
      (should (eq (agent-workspace-agent-state ken) 'asleep))
      (should (eq (agent-workspace-agent-state lea) 'desk))
      (agent-workspace-test-pause--wait (lambda () (not (process-live-p process))))
      (should (equal (agent-workspace-test-pause--bd project id) '("in_progress" . "ken")))
      (should (equal (agent-workspace-agent-issue ken) id))
      (should (equal (agent-workspace-agent-branch ken) branch))
      (let ((default-directory project)) (agent-workspace-test-pause--run "bd" "close" "--force" gone))
      (should (equal (agent-workspace-crew-resume project) '("ken" "bob")))
      (agent-workspace-test-pause--prompted "ken" "your turn was interrupted")
      (let ((prompt (car (last (agent-workspace-test-pause--prompts "ken")))))
        (should (string-prefix-p (format "Work on %s: hold: the lexer" id) prompt))
        (should (string-search "and the docs" prompt)))
      (should (file-exists-p file))
      (should (equal (agent-workspace-agent-branch ken) branch))
      (should (= (length (agent-workspace-test-pause--prompts "bob")) 1))
      (should-not (agent-workspace-agent-issue bob))
      (should (eq (agent-workspace-agent-state ada) 'asleep)))))

(ert-deftest agent-workspace-pause/now-asks-naming-who-it-interrupts ()
  "Pause now in the app: asked, naming those at work; no, nothing paused.
Nobody at work: not asked."
  (agent-workspace-test-pause "ask"
    (let ((ken (agent-workspace-test-pause--make "ken" :prompt "hold"))
          asked)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) nil)))
        (agent-workspace-pause-now)
        (should (equal asked '("Pause now: interrupt ken, with the commands they run? ")))
        (should-not (agent-workspace-crew-pause-state project))
        (should (eq (agent-workspace-agent-state ken) 'working))
        (agent-workspace-sleep ken)
        (agent-workspace-pause-now)
        (should (= (length asked) 1))
        (should (agent-workspace-paused-p project))))))

(ert-deftest agent-workspace-pause/now-queues-again-the-message-it-was-at ()
  "A message whose turn Pause now interrupts waits again, given at Resume."
  (agent-workspace-test-pause "message"
    (let ((ken (agent-workspace-test-pause--make "ken")))
      (agent-workspace-inbox-add project "ken" "hold this" :kind "message" :from "lea")
      (agent-workspace-test-pause--state '(working) ken)
      (should-not (agent-workspace-inbox project))
      (agent-workspace-crew-pause project :now t)
      (should (equal (mapcar (lambda (event) (plist-get event :text)) (agent-workspace-inbox project)) '("hold this")))
      (agent-workspace-crew-resume project)
      (agent-workspace-test-pause--wait
       (lambda () (= (seq-count (lambda (prompt) (string-search "hold this" prompt))
                                (agent-workspace-test-pause--prompts "ken"))
                     2)))
      (should-not (agent-workspace-inbox project)))))

(ert-deftest agent-workspace-pause/a-one-job-agent-gets-its-job-again ()
  "One made for one job, interrupted, gets its job again at Resume."
  (agent-workspace-test-pause "once"
    (let ((ken (agent-workspace-test-pause--make "ken" :once t :prompt "hold: why is it slow?")))
      (agent-workspace-crew-pause project :now t)
      (should (eq (agent-workspace-agent-state ken) 'asleep))
      (agent-workspace-crew-resume project)
      (agent-workspace-test-pause--wait (lambda () (= (length (agent-workspace-test-pause--prompts "ken")) 2)))
      (should (string-prefix-p "hold: why is it slow?\n\nThe user paused"
                               (cadr (agent-workspace-test-pause--prompts "ken")))))))

;; ====== WHOM PAUSE NOW INTERRUPTS ======

(ert-deftest agent-workspace-pause/whom-pause-now-interrupts ()
  "Those at work, the lead and those at rest left out; whose typed text is lost.
While pausing too, one you gave work since included, though not finishing;
nobody at work, nil."
  (agent-workspace-test-pause "whom"
    (let ((ken (agent-workspace-test-pause--make "ken" :prompt "hold"))
          (ada (agent-workspace-test-pause--make "ada")))
      (agent-workspace-send (agent-workspace-agent "lea" project) "hold" :submit t)
      (agent-workspace-test-pause--state '(working) (agent-workspace-agent "lea" project))
      (should (equal (agent-workspace-crew-pause-interrupts project) '(:names ("ken") :typed nil)))
      (cl-letf (((symbol-function 'agent-workspace--loop-typed-p) (lambda (_agent) t)))
        (should (equal (agent-workspace-crew-pause-interrupts project) '(:names ("ken") :typed ("ken")))))
      (agent-workspace-crew-pause project)
      (agent-workspace-test-pause--state '(asleep) ada)
      (agent-workspace-wake ada)
      (agent-workspace-test-pause--state '(desk) ada)
      (agent-workspace-send ada "hold" :submit t)
      (agent-workspace-test-pause--state '(working) ada)
      (should (equal (agent-workspace-test-pause--state-of project) '(pausing "ken")))
      (should (equal (agent-workspace-crew-pause-interrupts project) '(:names ("ken" "ada") :typed nil)))
      (agent-workspace-crew-pause project :now t)
      (should (eq (agent-workspace-agent-state ken) 'asleep))
      (should-not (agent-workspace-crew-pause-interrupts project)))))

;; ====== NOTHING BY ITSELF ======

(ert-deftest agent-workspace-pause/scaling-does-nothing ()
  "Scaling on, an issue ready: nobody added, woken or removed while paused.
Its setting as it was; at Resume it looks again."
  (agent-workspace-test-pause "scaling"
    (let ((looks 0)
          (agent-workspace--scaling-every 3600)
          (agent-workspace--scaling-moment 0.1))
      (agent-workspace-crew-setting-set project 'scaling :enabled t)
      (agent-workspace-test-pause--issue project "hold: it")
      (cl-letf (((symbol-function 'agent-workspace--scaling-look-1) (lambda (_project) (cl-incf looks))))
        (agent-workspace-crew-pause project)
        (setq looks 0)
        (agent-workspace--scaling-look (agent-workspace--root project))
        (agent-workspace--scaling-soon project)
        (agent-workspace-test-sleep 0.4)
        (should (= looks 0))
        (should (= (length (agent-workspace-agents project)) 1))
        (should (agent-workspace--scaling-on-p project))
        (agent-workspace-crew-resume project)
        (agent-workspace-test-pause--wait (lambda () (> looks 0)))))))

(ert-deftest agent-workspace-pause/no-monitor-fires-nor-catches-up ()
  "A schedule due while paused isn't fired, then or at Resume: its next is.
An event isn't tried; you can't fire one."
  (agent-workspace-test-pause "monitors"
    (let ((ken (agent-workspace-test-pause--make "ken"))
          (now (float-time))
          fired)
      (dolist (monitor '(("tick" . "(:every 60)") ("stuck" . "(:stuck)")))
        (let ((file (expand-file-name (format ".agent-workspace/monitors/%s.el" (car monitor)) project)))
          (make-directory (file-name-directory file) t)
          (write-region (format ";;; %s.el --- Monitor: one -*- lexical-binding: t; -*-
\(agent-workspace-monitor :version 1 :when %s :do (:tell-user \"x\"))\n" (car monitor) (cdr monitor))
                        nil file nil 'silent)
          (agent-ui-dashboard-trust file)))
      (agent-workspace--monitors-read project)
      (cl-letf (((symbol-function 'agent-workspace--monitor-fire)
                 (lambda (_project monitor &rest _) (push (plist-get monitor :name) fired) nil)))
        (let* ((tick (agent-workspace--monitor-get project "tick"))
               (due (plist-get tick :due)))
          (should (eq (plist-get tick :status) 'on))
          (agent-workspace-crew-pause project)
          (setf (agent-workspace-agent-state ken) 'stuck)
          (agent-workspace--monitors-run project (+ due 5))
          (should-not fired)
          (should (> (plist-get tick :due) (+ due 5)))
          (should (string-match-p "The crew is paused"
                                  (cadr (should-error (agent-workspace--monitor-fire-now project tick now)
                                                      :type 'user-error))))
          (setf (agent-workspace-agent-state ken) 'asleep)
          (agent-workspace-crew-resume project)
          (agent-workspace--monitors-run project (+ due 10))
          (should-not fired)
          (agent-workspace--monitors-run project (plist-get tick :due))
          (should (equal fired '("tick"))))))))

(ert-deftest agent-workspace-pause/messages-wait-for-resume ()
  "A message between agents, and an event from outside, wait for Resume.
The lead's too, though it's awake."
  (agent-workspace-test-pause "inbox"
    (agent-workspace-crew-pause project)
    (agent-workspace-inbox-add project "lea" "a question" :kind "message" :from "ken")
    (agent-workspace-test-sleep 0.3)
    (should (= (length (agent-workspace-inbox project)) 1))
    (should-not (agent-workspace-test-pause--prompts "lea"))
    (agent-workspace-crew-resume project)
    (agent-workspace-test-pause--prompted "lea" "a question")
    (should-not (agent-workspace-inbox project))))

;; ====== WHAT YOU DO MEANWHILE ======

(ert-deftest agent-workspace-pause/your-message-and-issue-reach-it ()
  "Your message wakes the agent, which does it, takes nothing else, and sleeps.
An issue you give it too; one you wake or make waits awake for your word.
One that slept before is asleep still after Resume."
  (agent-workspace-test-pause "yours"
    (let* ((ken (agent-workspace-test-pause--make "ken"))
           (ada (agent-workspace-test-pause--make "ada"))
           (ready (agent-workspace-test-pause--issue project "hold: not taken"))
           (yours (agent-workspace-test-pause--issue project "close: yours")))
      (agent-workspace-loop-set ken t)
      (agent-workspace-sleep ada)
      (agent-workspace-test-pause--wait (lambda () (agent-workspace-agent-issue ken)))
      (agent-workspace-test-pause--state '(working) ken)
      (agent-workspace-crew-pause project :now t)
      (let ((default-directory project)) (agent-workspace-test-pause--run "bd" "close" "--force" ready))
      ;; A message: woken, answered, asleep again, what it was at kept.
      (should (eq (agent-workspace-send ken "hello" :submit t) 'sent))
      (agent-workspace-test-pause--prompted "ken" "hello")
      (agent-workspace-test-pause--state '(asleep) ken)
      (should (eq (agent-workspace-test-pause--how ken) 'interrupted))
      ;; An issue: woken for it, closed, nothing after.
      (setq ready (agent-workspace-test-pause--issue project "hold: not taken either"))
      (agent-workspace-give-issue ken yours "close: yours" "task")
      (agent-workspace-test-pause--wait
       (lambda () (equal (car (agent-workspace-test-pause--bd project yours)) "closed")))
      (agent-workspace-test-pause--state '(asleep) ken)
      (should (equal (car (agent-workspace-test-pause--bd project ready)) "open"))
      ;; Woken: awake until it did something for you.
      (agent-workspace-wake ada)
      (agent-workspace-test-pause--state '(desk) ada)
      (agent-workspace-test-sleep 0.3)
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (agent-workspace-send ada "hello" :submit t)
      (agent-workspace-test-pause--state '(asleep) ada)
      ;; Made: the same, awake again at Resume.
      (let ((bob (agent-workspace-test-pause--make "bob" :prompt "slow")))
        (should (equal (agent-workspace-test-pause--state-of project) '(paused)))
        (agent-workspace-test-pause--state '(asleep) bob)
        (should (equal (agent-workspace-crew-resume project) '("ken" "bob"))))
      (should (eq (agent-workspace-agent-state ada) 'asleep)))))

(ert-deftest agent-workspace-pause/one-you-talk-to-stays-awake-a-while ()
  "One you wrote to stays awake a while after its turn, the cursor there longer.
Put to sleep by you meanwhile, it's asleep after Resume too."
  (agent-workspace-test-pause "linger"
    (let ((ken (agent-workspace-test-pause--make "ken"))
          (agent-workspace--pause-linger 60)
          (agent-workspace--pause-again 0.1)
          (there t))
      (agent-workspace-crew-pause project)
      (cl-letf (((symbol-function 'agent-workspace--scaling-cursor-p) (lambda (_agent) there)))
        (agent-workspace-send ken "hello" :submit t)
        (agent-workspace-test-pause--prompted "ken" "hello")
        (agent-workspace-test-pause--wait (lambda () (gethash ken agent-workspace--turn-ends)))
        (agent-workspace-test-sleep 0.5)
        (should (agent-workspace-live-p ken))
        (should (numberp (agent-workspace--pause-kept ken)))
        (setq there nil)
        (should (> (agent-workspace--pause-kept ken) 50))
        (agent-workspace-sleep ken)
        (should-not (agent-workspace-crew-resume project))
        (should (eq (agent-workspace-agent-state ken) 'asleep))))))

;; ====== KEPT ======

(ert-deftest agent-workspace-pause/lasts-over-an-emacs-restarted ()
  "The crew closed while pausing, then opened: paused still, all asleep but lea.
One at work then was interrupted: it goes on at Resume.  The crew.json the
project commits untouched."
  (agent-workspace-test-pause "restart"
    (let* ((id (agent-workspace-test-pause--issue project "hold: the lexer"))
           (committed (expand-file-name ".agent-workspace/crew.json" project)))
      (agent-workspace-test-pause--make "ken" :issue id :issue-title "hold: the lexer")
      (agent-workspace-test-pause--make "ada")
      (agent-workspace-crew-pause project)
      (agent-workspace-crew-save project)
      (agent-workspace-close-all)
      (agent-workspace--close-app project)
      ;; As a new Emacs: nothing known but the files.
      (clrhash agent-workspace--pauses)
      (agent-workspace-open t)
      (let ((ken (agent-workspace-agent "ken" project))
            (ada (agent-workspace-agent "ada" project)))
        (agent-workspace-test-pause--state '(desk) (agent-workspace-agent "lea" project))
        (should (equal (agent-workspace-test-pause--state-of project) '(paused)))
        (should (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'asleep)) (list ken ada)))
        (should (equal (with-temp-buffer (insert-file-contents committed) (buffer-string))
                       agent-workspace-test-pause--committed))
        (agent-workspace-crew-resume project)
        (agent-workspace-test-pause--prompted "ken" "your turn was interrupted")
        (should (equal (agent-workspace-agent-issue ken) id))
        (agent-workspace-test-pause--state '(desk) ada)
        (should-not (file-exists-p (expand-file-name ".agent-shell/agent-workspace/pause.json" project)))))))

(ert-deftest agent-workspace-pause/a-file-not-read-is-a-pause ()
  "A pause.json that can't be read: paused, and Resume clears it."
  (agent-workspace-test-pause "broken"
    (let ((file (expand-file-name ".agent-shell/agent-workspace/pause.json" project)))
      (write-region "{" nil file nil 'silent)
      (clrhash agent-workspace--pauses)
      (cl-letf (((symbol-function 'display-warning) #'ignore))
        (should (agent-workspace-paused-p project)))
      (agent-workspace-crew-resume project)
      (should-not (file-exists-p file))
      (should (equal (cadr (should-error (agent-workspace-crew-resume project) :type 'user-error))
                     "The crew is not paused")))))

;; ====== SHOWN ======

(ert-deftest agent-workspace-pause/the-headers-and-mode-line-say-it ()
  "The minimap's header, the one under treemacs and the mode line say it.
Pausing with how many finish, then paused and how long; since when and who
on hover; a click asks, then resumes; nothing of it left after.  The mode
line in the app's own frame, the minimap hidden too."
  (agent-workspace-test-pause "shown"
    (let ((ken (agent-workspace-test-pause--make "ken" :prompt "hold")))
      (cl-flet ((header () (with-selected-window (agent-workspace--minimap-window project)
                             (agent-workspace--minimap-header)))
                (under () (let ((agent-workspace--sidebar-project project)) (agent-workspace--sidebar-header)))
                (mode-line () (substring-no-properties (agent-workspace--tally-mode-line))))
        (should (string-match-p "\\` CREW  [0-9]+ minutes" (header)))
        (should (equal (mode-line) ""))
        (agent-workspace-crew-pause project)
        (should (string-match-p "\\` CREW ⏸ pausing: 1 finishing *\\'" (header)))
        (should (string-match-p "\\` CREW ⏸ pausing: 1 finishing" (under)))
        (should (equal (mode-line) " ⏸ "))
        (let* ((header (header)) (at (string-search "pausing" header)))
          (should (string-match-p "\\`Paused since [0-9:]+\\.  Still finishing: ken\\.  Click: Resume\\'"
                                  (get-text-property at 'help-echo header)))
          (should (eq (lookup-key (get-text-property at 'local-map header) [header-line mouse-1])
                      'agent-workspace-pause-click))
          (should (eq (get-text-property at 'face header) 'warning)))
        (should-not (get-text-property 9 'local-map (under)))
        (agent-workspace-crew-pause project :now t)
        (plist-put (agent-workspace--pause project) :since (- (float-time) 725))
        (should (string-match-p "\\` CREW ⏸ paused 12m *\\'" (header)))
        (should (string-match-p "\\` CREW ⏸ paused 12m" (under)))
        ;; The minimap hidden.
        (agent-workspace-minimap-toggle)
        (should-not (agent-workspace--minimap-window project))
        (should (equal (mode-line) " ⏸ "))
        (agent-workspace-minimap-toggle)
        (let ((event (list 'mouse-1 (list (agent-workspace--minimap-window project) 'header-line '(8 . 0) 0))))
          (cl-letf (((symbol-function 'y-or-n-p) #'ignore))
            (agent-workspace-pause-click event))
          (should (agent-workspace-paused-p project))
          (cl-letf (((symbol-function 'y-or-n-p) (lambda (_prompt) (not use-dialog-box))))
            (agent-workspace-pause-click event)))
        (should-not (agent-workspace-paused-p project))
        (should (agent-workspace-live-p ken))
        (should-not (string-search "⏸" (header)))
        (should-not (string-search "⏸" (under)))
        (should (equal (mode-line) ""))))))

(ert-deftest agent-workspace-pause/scaling-s-count-dimmed ()
  "Scaling on, its count after the pause in both headers, dimmed, a limit
holding issues back or not; its hover says it's held; resumed, as it was.
Too narrow: the pause's own words go, the count stays."
  (agent-workspace-test-pause "scaling-count"
    (agent-workspace-test-pause--make "ken" :prompt "hold")
    (let ((agent-workspace--scaling-every 3600)
          (agent-workspace--scaling-moment 3600))
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (agent-workspace--scaling-put project :held '((:role "builder" :action stay :why "why" :limit max-agents)))
      (cl-flet* ((header () (with-selected-window (agent-workspace--minimap-window project)
                              (agent-workspace--minimap-header)))
                 (under () (let ((agent-workspace--sidebar-project project)) (agent-workspace--sidebar-header)))
                 (face (text part) (get-text-property (string-search part text) 'face text)))
        (should (eq (face (header) "2/8") 'warning))
        (agent-workspace-crew-pause project)
        (should (string-match-p "\\` CREW ⏸ pausing: 1 finishing  ⇅ 2/8 *\\'" (header)))
        (should (string-match-p "\\` CREW ⏸ pausing: 1 finishing  ⇅ 2/8 " (under)))
        (dolist (text (list (header) (under)))
          (should (eq (face text "2/8") 'shadow))
          (should (eq (face text "⇅") 'shadow))
          (should (eq (face text "pausing") 'warning)))
        ;; The pause's click isn't the count's.
        (should-not (get-text-property (string-search "2/8" (header)) 'local-map (header)))
        (should (string-search "paused: it adds and removes nobody" (agent-workspace--scaling-hover project)))
        (cl-letf (((symbol-function 'window-total-width) (lambda (&rest _) 30)))
          (should (string-match-p "\\` CREW ⏸ pausing  ⇅ 2/8 *\\'" (header)))
          (should (string-match-p "\\` CREW ⏸ pausing  ⇅ 2/8 " (under))))
        (agent-workspace-crew-resume project)
        (should (eq (face (header) "2/8") 'warning))))))

(provide 'agent-workspace-pause-tests)

;;; agent-workspace-pause-tests.el ends here
