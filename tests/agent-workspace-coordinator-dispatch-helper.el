;;; agent-workspace-coordinator-dispatch-helper.el --- Crews on stand-ins, for the tests of their work  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of loops, of issues given and started, and of the watch on
;; .beads share: throwaway projects, their issues kept by the stand-in bd or
;; the real one, crews of stand-in agents, what they were told and said.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

(defvar agent-workspace--background-ps)

(defvar agent-workspace-test-dispatch--log nil "The stand-in's log file, this test's.")

(defvar agent-workspace-test-dispatch--template nil
  "A git repository with a commit whose issues the real bd tracks (none
yet), made once: each project on the real bd is a copy (bd init takes
seconds).")

(defun agent-workspace-test-dispatch--run (program &rest args)
  "PROGRAM run with ARGS in `default-directory': its output, an error if it
failed."
  (let ((errors (make-temp-file "awl-errors-")))
    (unwind-protect
        (with-temp-buffer
          (unless (eql 0 (apply #'call-process program nil (list t errors) nil args))
            (error "%s %S failed: %s %s" program args (buffer-string)
                   (with-temp-buffer (insert-file-contents errors) (buffer-string))))
          (buffer-string))
      (delete-file errors))))

(defun agent-workspace-test-dispatch--repository ()
  "`default-directory', an empty folder, a git repository with a commit, made
as a test user (`agent-workspace-test-git-user': bd init's own commit too)."
  (agent-workspace-test-dispatch--run "git" "init" "-q" "-b" "main")
  (agent-workspace-test-git-user)
  (write-region "hello\n" nil "README")
  (agent-workspace-test-dispatch--run "git" "add" "README")
  (agent-workspace-test-dispatch--run "git" "commit" "-q" "-m" "first"))

(defun agent-workspace-test-dispatch--project (name &optional bd)
  "A project NAME in the temp folder, a git repository with a commit, its
issues the stand-in bd's (`agent-workspace-test-with-stand-in-bd'); BD
`real': the real bd's (a copy of the template); `none': not Beads'. Its
folder."
  (when (and (eq bd 'real) (not agent-workspace-test-dispatch--template))
    (let ((dir (file-name-as-directory (expand-file-name "awl/template" agent-workspace-test-tmp))))
      (when (file-exists-p dir) (delete-directory dir t))
      (make-directory dir t)
      (let ((default-directory dir))
        (agent-workspace-test-dispatch--repository)
        (agent-workspace-test-dispatch--run "bd" "init" "--quiet" "--skip-agents" "--prefix" "demo")
        (agent-workspace-test-bd-init-check))
      (setq agent-workspace-test-dispatch--template dir)))
  (let ((dir (file-name-as-directory (expand-file-name (concat "awl/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (file-name-directory (directory-file-name dir)) t)
    (if (eq bd 'real)
        (copy-directory agent-workspace-test-dispatch--template dir nil t t)
      (let ((default-directory (progn (make-directory dir t) dir)))
        (agent-workspace-test-dispatch--repository)
        (unless (eq bd 'none)
          (agent-workspace-test-stand-in-bd-init))))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-dispatch--issue (project title label priority &optional type)
  "A ready issue of PROJECT: TITLE, LABEL, PRIORITY (TYPE: task). Its id."
  (let ((default-directory project))
    (alist-get 'id (json-parse-string
                    (agent-workspace-test-dispatch--run "bd" "create" "--title" title "--labels" label
                                    "--priority" (number-to-string priority) "--type" (or type "task")
                                    "--json")
                    :object-type 'alist))))

(defun agent-workspace-test-dispatch--status (project id)
  "Issue ID of PROJECT: its status (\"open\", \"closed\"...)."
  (let ((default-directory project))
    (alist-get 'status (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                               :object-type 'alist :array-type 'list)))))

(defmacro agent-workspace-test-dispatch--with-crew (name &rest body)
  "BODY in a new project NAME (`project') whose issues the stand-in bd keeps
\(BODY starting with :real-bd: the real bd's, end to end; skipped without
it), its crew closed after, the stand-in's log fresh; a failure tried again
at once; no look every few minutes; a look 0.2 s after .beads changed. A
new worker, of the kind mock, doesn't loop: L (its
`agent-workspace-loop-set') turns it on, as each test says; the default,
looping from the start, has its own tests (`agent-workspace-loop' t)."
  (declare (indent 1))
  (let ((real (eq (car body) :real-bd)))
    `(,@(if real '(progn (skip-unless (executable-find "bd"))) '(agent-workspace-test-with-stand-in-bd))
      (agent-workspace-test-with-reset
        (let* ((project (agent-workspace-test-dispatch--project ,name ',(and real 'real)))
               (default-directory project)
               (agent-workspace-test-dispatch--log (expand-file-name (concat "awl/" ,name ".log") agent-workspace-test-tmp))
               (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-dispatch--log) process-environment))
               (agent-workspace-kind 'mock)
               (agent-workspace-loop nil)
               (agent-workspace-loop-retry 0.2)
               (agent-workspace-loop-check nil)
               (agent-workspace--beads-debounce 0.2))
          (ignore-errors (delete-file agent-workspace-test-dispatch--log))
          (unwind-protect (progn ,@(if real (cdr body) body))
            (agent-workspace-close-all)))))))

(defun agent-workspace-test-dispatch--wait (predicate &optional timeout)
  "Wait until PREDICATE returns non-nil, TIMEOUT seconds at most (default
60): its value, or nil."
  (let ((end (+ (float-time) (or timeout 60)))
        value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (accept-process-output nil 0.01))
    value))

(defun agent-workspace-test-dispatch--sleep (seconds)
  "SECONDS of processes and timers running."
  (agent-workspace-test-dispatch--wait #'ignore seconds))

(defun agent-workspace-test-dispatch--changed (project &rest agents)
  "PROJECT's .beads changed (the watch's callback, called), and the look it
brings over: its timer run, AGENTS' bd commands answered."
  (agent-workspace--beads-changed project)
  (let ((timer (plist-get (gethash project agent-workspace--beads-watches) :soon)))
    (should (agent-workspace-test-dispatch--wait (lambda () (not (memq timer timer-list))) 20)))
  (mapc #'agent-workspace-test-dispatch--quiet agents))

(defun agent-workspace-test-dispatch--create (name)
  "A worker NAME (the stand-in), at the desk."
  (let ((agent (agent-workspace-create :worker t :name name)))
    (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state agent) 'desk)) 20))
    agent))

(defun agent-workspace-test-dispatch--log-entries ()
  "What the stand-in logged: a plist each."
  (agent-workspace-test-json-lines agent-workspace-test-dispatch--log))

(defun agent-workspace-test-dispatch--closed (project id)
  "Wait for the stand-in agent given issue ID to say it closed it (its log,
not bd asked again and again: the real bd, slow, would keep Emacs from
the coordinator's work meanwhile), 60 seconds at most: ID's status in PROJECT."
  (agent-workspace-test-dispatch--wait
   (lambda () (seq-find (lambda (entry) (equal (plist-get entry :closed) id))
                        (agent-workspace-test-dispatch--log-entries))))
  (agent-workspace-test-dispatch--status project id))

(defun agent-workspace-test-dispatch--prompts (name)
  "The prompts the agent NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-dispatch--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (plist-get block :text))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-dispatch--sessions (name)
  "The agent NAME's sessions, in order: the prompts each got."
  (let (sessions)
    (dolist (entry (agent-workspace-test-dispatch--log-entries))
      (when (equal (plist-get entry :agent) name)
        (cond ((plist-get entry :start) (push nil sessions))
              ((equal (plist-get entry :method) "session/prompt")
               (push (mapconcat (lambda (block) (plist-get block :text))
                                (plist-get (plist-get entry :params) :prompt) "")
                     (car sessions))))))
    (nreverse (mapcar #'reverse sessions))))

(defun agent-workspace-test-dispatch--room (project name)
  "What PROJECT's room said of the agent NAME: (KIND . TEXT) each, in order."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (cl-loop for line in (split-string (buffer-string) "\n" t)
                 for entry = (json-parse-string line :object-type 'plist)
                 when (equal (plist-get entry :agent) name)
                 collect (cons (plist-get entry :kind) (plist-get entry :text)))))))

(defun agent-workspace-test-dispatch--naps (project name)
  "How many times PROJECT's room said the agent NAME naps."
  (seq-count (lambda (entry) (string-prefix-p "☾ napping" (cdr entry))) (agent-workspace-test-dispatch--room project name)))

(defun agent-workspace-test-dispatch--all-in (agents state &optional timeout)
  "Wait for AGENTS to be in STATE (TIMEOUT seconds at most, default 60);
else fail, saying where each is."
  (unless (agent-workspace-test-dispatch--wait (lambda () (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) state))
                                                   agents))
                           timeout)
    (ert-fail (cons (format "not all %s" state)
                    (mapcar (lambda (agent)
                              (list (agent-workspace-agent-name agent) (agent-workspace-agent-state agent)
                                    :run (gethash agent agent-workspace--dispatch-runs)
                                    :look (gethash (agent-workspace-agent-project agent)
                                                   agent-workspace--dispatch-looks)
                                    :issue (agent-workspace-agent-issue agent)
                                    :error (agent-workspace-agent-error agent)
                                    :prompts (agent-workspace-test-dispatch--prompts (agent-workspace-agent-name agent))
                                    :room (agent-workspace-test-dispatch--room (agent-workspace-agent-project agent)
                                                           (agent-workspace-agent-name agent))))
                            agents)))))

(defun agent-workspace-test-dispatch--quiet (agent)
  "Wait for no look at its project's issues, nor an issue on its way to AGENT.
The coordinator's bd commands answered, no look to come of what changed."
  (agent-workspace-test-dispatch--sleep 0.1)
  (let ((project (agent-workspace-agent-project agent)))
    (should (agent-workspace-test-dispatch--wait
             (lambda ()
               (not (or (agent-workspace--dispatch-get agent :busy)
                        (seq-some (lambda (key) (agent-workspace--dispatch-look-get project key)) '(:timer :work :again)))))
             20))))

(defmacro agent-workspace-test-dispatch--checks (&rest body)
  "How many times BODY checks the role files, however slow the machine:
those checked in it aren't again in a pass, as within a second; those
checked before it are."
  (declare (indent 0))
  `(let ((check (symbol-function 'agent-workspace--roles-check))
         (agent-workspace--roles-fresh 600)
         (checks 0))
     (maphash (lambda (_project cached) (setf (nth 3 cached) 0)) agent-workspace--roles-cache)
     (cl-letf (((symbol-function 'agent-workspace--roles-check)
                (lambda (&rest args) (cl-incf checks) (apply check args))))
       ,@body)
     checks))

;; The stand-in bd, slow as $SLOW says: `backup', a claim written, then bd
;; backing its database up before it exits, unless BD_BACKUP_ENABLED is
;; false; `after', a claim written, then bd not exiting; `before', bd not
;; exiting before its claim's write; `unknown', a claim written, then neither
;; it nor a show exiting; `second', each answer a second late, its commands
;; logged in $BD_LOG. Each other `sleep' exec'd: stopped with its bd.
(defconst agent-workspace-test-dispatch--slow-bd
  "#!/bin/sh
case \"$SLOW:$*\" in
  before:*--claim*) exec sleep 5;;
  second:*) echo \"$*\" >> \"$BD_LOG\"; sleep 1;;
  backup:*--claim*|backup:close*) perl %s \"$@\"; status=$?; [ \"$BD_BACKUP_ENABLED\" = false ] && exit $status; exec sleep 5;;
  after:*--claim*|unknown:*--claim*) perl %s \"$@\"; exec sleep 5;;
  unknown:show*) exec sleep 5;;
esac
exec perl %s \"$@\"
"
  "A stand-in bd slow as $SLOW says, the stand-in's path `format'ted in thrice.")

(defvar agent-workspace-test-dispatch--slow-bd-bin nil
  "A folder with the slow stand-in bd as bd, made once a run.")

(defun agent-workspace-test-dispatch--slow-bd-bin ()
  "A folder whose bd is the slow stand-in bd: its folder's name."
  (or agent-workspace-test-dispatch--slow-bd-bin
      (let ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
            (stand-in (shell-quote-argument agent-workspace-test-stand-in-bd)))
        (with-temp-file (expand-file-name "bd" bin)
          (insert (format agent-workspace-test-dispatch--slow-bd stand-in stand-in stand-in)))
        (set-file-modes (expand-file-name "bd" bin) #o755)
        (setq agent-workspace-test-dispatch--slow-bd-bin bin))))

(defmacro agent-workspace-test-dispatch--slow (slow &rest body)
  "BODY with bd the stand-in slow as SLOW says (a string, see
`agent-workspace-test-dispatch--slow-bd'), a claim's time 1 s."
  (declare (indent 1))
  `(let ((exec-path (cons (agent-workspace-test-dispatch--slow-bd-bin) exec-path))
         (process-environment (append (list (concat "PATH=" (agent-workspace-test-dispatch--slow-bd-bin)
                                                    path-separator (getenv "PATH"))
                                            (concat "SLOW=" ,slow))
                                      process-environment))
         (agent-workspace-claim-timeout 1))
     ,@body))

(defun agent-workspace-test-dispatch--holder (project id)
  "Issue ID of PROJECT: its status and assignee, (STATUS . ASSIGNEE)."
  (let* ((default-directory project)
         (issue (car (json-parse-string (agent-workspace-test-dispatch--run "bd" "show" id "--json")
                                        :object-type 'alist :array-type 'list :null-object nil))))
    (cons (alist-get 'status issue) (alist-get 'assignee issue))))

(defun agent-workspace-test-dispatch--stop-turn (agent)
  "AGENT's turn on the issue it holds (the stand-in's) interrupted:
wait for it at rest, nothing on its way to it, nor its look at its
background work: its session ready for another issue."
  (should (agent-workspace-test-dispatch--wait (lambda () (eq (agent-workspace-agent-state agent) 'working))))
  (agent-workspace-interrupt agent)
  (should (agent-workspace-test-dispatch--wait (lambda () (memq (agent-workspace-agent-state agent) '(desk done)))))
  (agent-workspace-test-dispatch--quiet agent)
  (should (agent-workspace-test-dispatch--wait (lambda () (agent-workspace--give-ready-p agent)))))

(defmacro agent-workspace-test-dispatch--second (&rest body)
  "BODY with a bd that takes a second to answer.
`waited': the bd commands Emacs waited for; (asked COMMAND ID): how many
times bd ran COMMAND on ID."
  (declare (indent 0))
  `(agent-workspace-test-dispatch--slow "second"
     (let* ((bd-log (make-temp-file (agent-workspace-test-tmp-file "bd-log-")))
            (process-environment (cons (concat "BD_LOG=" bd-log) process-environment))
            (agent-workspace-claim-timeout 20)
            (waited nil)
            (now (symbol-function 'agent-workspace--bd-now))
            (run (symbol-function 'process-file)))
       (cl-letf (((symbol-function 'agent-workspace--bd-now)
                  (lambda (project actor args) (push args waited) (funcall now project actor args)))
                 ((symbol-function 'process-file)
                  (lambda (program &rest args)
                    (when (equal program "bd") (push args waited))
                    (apply run program args))))
         (cl-flet ((asked (command id)
                     (with-temp-buffer
                       (insert-file-contents bd-log)
                       (how-many (format "^%s %s\\b" command (regexp-quote id)) (point-min)))))
           (ignore waited #'asked)
           ,@body)))))

(defun agent-workspace-test-dispatch--ask (agent id title)
  "Issue ID (its TITLE) given to AGENT in the background.
A function: its outcome, (HOW WHY), waited for.  It's no longer being given
as that's said: looked at then, as one queued is given again once AGENT's
turn ends, maybe before the wait is over."
  (let ((outcome nil)
        (giving nil))
    (agent-workspace-give-issue agent id title "task"
                                (lambda (how why)
                                  (setq giving (agent-workspace--giving-id agent))
                                  (push (list how why) outcome)))
    ;; Asked, not waited for.
    (should-not outcome)
    (should (equal (agent-workspace--giving-id agent) id))
    (lambda ()
      (should (agent-workspace-test-dispatch--wait (lambda () outcome) 30))
      (should (= (length outcome) 1))
      (should-not giving)
      (car outcome))))

(provide 'agent-workspace-coordinator-dispatch-helper)

;;; agent-workspace-coordinator-dispatch-helper.el ends here
