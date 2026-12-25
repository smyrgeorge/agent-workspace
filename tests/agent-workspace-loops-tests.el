;;; agent-workspace-loops-tests.el --- Tests for Agent workspace: loops  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-loops.el: an agent that, once free, takes the next
;; ready issue of its role by itself (claimed as itself, a fresh session for
;; each), or naps and says so once, waking when one comes; two looping agents
;; never take the same issue; one stops after failures in a row; a new agent
;; of a role with labels loops from the start, and a crew started again brings
;; a looping agent back awake (with `agent-workspace-loop' nil: neither, a
;; looping one back asleep); the app's issue list fetched again as .beads
;; changes, by the same watch. Stand-in agents
;; (tests/stand-in.el: "Work on ID: close..." closes it with
;; bd, "Work on ID: fail..." fails, else holds) on throwaway git repositories
;; whose issues the stand-in bd keeps (tests/stand-in-bd.pl: answered at
;; once); a few on the real bd, end to end (taking issues, two never taking
;; the same one, a slow bd; skipped without bd). Batch Emacs gets no
;; file-notify events: a change to .beads is the watch's callback, called.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defvar agent-workspace-test-loops--log nil "The stand-in's log file, this test's.")

(defvar agent-workspace-test-loops--template nil
  "A git repository with a commit whose issues the real bd tracks (none
yet), made once: each project on the real bd is a copy (bd init takes
seconds).")

(defun agent-workspace-test-loops--run (program &rest args)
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

(defun agent-workspace-test-loops--repository ()
  "`default-directory', an empty folder, a git repository with a commit, made
as a test user (`agent-workspace-test-git-user': bd init's own commit too)."
  (agent-workspace-test-loops--run "git" "init" "-q" "-b" "main")
  (agent-workspace-test-git-user)
  (write-region "hello\n" nil "README")
  (agent-workspace-test-loops--run "git" "add" "README")
  (agent-workspace-test-loops--run "git" "commit" "-q" "-m" "first"))

(defun agent-workspace-test-loops--project (name &optional bd)
  "A project NAME in the temp folder, a git repository with a commit, its
issues the stand-in bd's (`agent-workspace-test-with-stand-in-bd'); BD
`real': the real bd's (a copy of the template); `none': not Beads'. Its
folder."
  (when (and (eq bd 'real) (not agent-workspace-test-loops--template))
    (let ((dir (file-name-as-directory (expand-file-name "awl/template" agent-workspace-test-tmp))))
      (when (file-exists-p dir) (delete-directory dir t))
      (make-directory dir t)
      (let ((default-directory dir))
        (agent-workspace-test-loops--repository)
        (agent-workspace-test-loops--run "bd" "init" "--quiet" "--skip-agents" "--prefix" "demo")
        (agent-workspace-test-bd-init-check))
      (setq agent-workspace-test-loops--template dir)))
  (let ((dir (file-name-as-directory (expand-file-name (concat "awl/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (file-name-directory (directory-file-name dir)) t)
    (if (eq bd 'real)
        (copy-directory agent-workspace-test-loops--template dir nil t t)
      (let ((default-directory (progn (make-directory dir t) dir)))
        (agent-workspace-test-loops--repository)
        (unless (eq bd 'none)
          (agent-workspace-test-stand-in-bd-init))))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-loops--issue (project title label priority &optional type)
  "A ready issue of PROJECT: TITLE, LABEL, PRIORITY (TYPE: task). Its id."
  (let ((default-directory project))
    (alist-get 'id (json-parse-string
                    (agent-workspace-test-loops--run "bd" "create" "--title" title "--labels" label
                                    "--priority" (number-to-string priority) "--type" (or type "task")
                                    "--json")
                    :object-type 'alist))))

(defun agent-workspace-test-loops--status (project id)
  "Issue ID of PROJECT: its status (\"open\", \"closed\"...)."
  (let ((default-directory project))
    (alist-get 'status (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                               :object-type 'alist :array-type 'list)))))

(defmacro agent-workspace-test-loops--with-crew (name &rest body)
  "BODY in a new project NAME (`project') whose issues the stand-in bd keeps
\(BODY starting with :real-bd: the real bd's, end to end; skipped without
it), its crew closed after, the stand-in's log fresh; a failure tried again
at once; no look every few minutes; a look 0.2 s after .beads changed. A
new agent doesn't loop: L (its `agent-workspace-loop-set') turns it on, as
each test says; the default, looping from the start, has its own tests
\(`agent-workspace-loop' t)."
  (declare (indent 1))
  (let ((real (eq (car body) :real-bd)))
    `(,@(if real '(progn (skip-unless (executable-find "bd"))) '(agent-workspace-test-with-stand-in-bd))
      (agent-workspace-test-with-reset
        (let* ((project (agent-workspace-test-loops--project ,name ',(and real 'real)))
               (default-directory project)
               (agent-workspace-test-loops--log (expand-file-name (concat "awl/" ,name ".log") agent-workspace-test-tmp))
               (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-loops--log) process-environment))
               (agent-workspace-loop nil)
               (agent-workspace-loop-retry 0.2)
               (agent-workspace-loop-check nil)
               (agent-workspace--loop-debounce 0.2))
          (ignore-errors (delete-file agent-workspace-test-loops--log))
          (unwind-protect (progn ,@(if real (cdr body) body))
            (agent-workspace-close-all)))))))

(defun agent-workspace-test-loops--wait (predicate &optional timeout)
  "Wait until PREDICATE returns non-nil, TIMEOUT seconds at most (default
60): its value, or nil."
  (let ((end (+ (float-time) (or timeout 60)))
        value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (accept-process-output nil 0.05))
    value))

(defun agent-workspace-test-loops--sleep (seconds)
  "SECONDS of processes and timers running."
  (agent-workspace-test-loops--wait #'ignore seconds))

(defun agent-workspace-test-loops--changed (project &rest agents)
  "PROJECT's .beads changed (the watch's callback, called), and the look it
brings over: its timer run, AGENTS' bd commands answered."
  (agent-workspace--loop-changed project)
  (let ((timer (plist-get (gethash project agent-workspace--loop-watches) :soon)))
    (should (agent-workspace-test-loops--wait (lambda () (not (memq timer timer-list))) 20)))
  (mapc #'agent-workspace-test-loops--quiet agents))

(defun agent-workspace-test-loops--create (name)
  "A builder NAME (the stand-in), at the desk."
  (let ((agent (agent-workspace-create :role "builder" :name name :kind 'mock)))
    (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state agent) 'desk)) 20))
    agent))

(defun agent-workspace-test-loops--log-entries ()
  "What the stand-in logged: a plist each."
  (agent-workspace-test-json-lines agent-workspace-test-loops--log))

(defun agent-workspace-test-loops--closed (project id)
  "Wait for the stand-in agent given issue ID to say it closed it (its log,
not bd asked again and again: the real bd, slow, would keep Emacs from
the loop's work meanwhile), 60 seconds at most: ID's status in PROJECT."
  (agent-workspace-test-loops--wait
   (lambda () (seq-find (lambda (entry) (equal (plist-get entry :closed) id))
                        (agent-workspace-test-loops--log-entries))))
  (agent-workspace-test-loops--status project id))

(defun agent-workspace-test-loops--prompts (name)
  "The prompts the agent NAME got, in order."
  (cl-loop for entry in (agent-workspace-test-loops--log-entries)
           when (and (equal (plist-get entry :agent) name)
                     (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (block) (plist-get block :text))
                              (plist-get (plist-get entry :params) :prompt) "")))

(defun agent-workspace-test-loops--sessions (name)
  "The agent NAME's sessions, in order: the prompts each got."
  (let (sessions)
    (dolist (entry (agent-workspace-test-loops--log-entries))
      (when (equal (plist-get entry :agent) name)
        (cond ((plist-get entry :start) (push nil sessions))
              ((equal (plist-get entry :method) "session/prompt")
               (push (mapconcat (lambda (block) (plist-get block :text))
                                (plist-get (plist-get entry :params) :prompt) "")
                     (car sessions))))))
    (nreverse (mapcar #'reverse sessions))))

(defun agent-workspace-test-loops--room (project name)
  "What PROJECT's room said of the agent NAME: (KIND . TEXT) each, in order."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (cl-loop for line in (split-string (buffer-string) "\n" t)
                 for entry = (json-parse-string line :object-type 'plist)
                 when (equal (plist-get entry :agent) name)
                 collect (cons (plist-get entry :kind) (plist-get entry :text)))))))

(defun agent-workspace-test-loops--naps (project name)
  "How many times PROJECT's room said the agent NAME naps."
  (seq-count (lambda (entry) (string-prefix-p "☾ napping" (cdr entry))) (agent-workspace-test-loops--room project name)))

(defun agent-workspace-test-loops--all-in (agents state &optional timeout)
  "Wait for AGENTS to be in STATE (TIMEOUT seconds at most, default 60);
else fail, saying where each is."
  (unless (agent-workspace-test-loops--wait (lambda () (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) state))
                                                   agents))
                           timeout)
    (ert-fail (cons (format "not all %s" state)
                    (mapcar (lambda (agent)
                              (list (agent-workspace-agent-name agent) (agent-workspace-agent-state agent)
                                    :run (gethash agent agent-workspace--loop-runs)
                                    :issue (agent-workspace-agent-issue agent)
                                    :error (agent-workspace-agent-error agent)
                                    :prompts (agent-workspace-test-loops--prompts (agent-workspace-agent-name agent))
                                    :room (agent-workspace-test-loops--room (agent-workspace-agent-project agent)
                                                           (agent-workspace-agent-name agent))))
                            agents)))))

(defun agent-workspace-test-loops--quiet (agent)
  "Wait for AGENT's loop to have nothing running (its bd commands answered)."
  (agent-workspace-test-loops--sleep 0.1)
  (should (agent-workspace-test-loops--wait (lambda () (not (agent-workspace--loop-get agent :busy))) 20)))

;; ====== ITS WORDS, ITS LOOK ======

(ert-deftest agent-workspace-loops/its-bar-and-its-key ()
  "↻ on its line while it loops, ☾ napping; L in the app's keys, in its
session's after SPC m w too."
  (let ((agent (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'desk
                                            :project "/tmp/awl-project/")))
    (should-not (string-search "↻" (agent-workspace-line agent 120)))
    (setf (agent-workspace-agent-loop agent) t)
    (should (string-search "ada ↻" (agent-workspace-line agent 120)))
    (should (string-search "ada ↻" (agent-workspace-line agent 80 nil t)))
    (setf (agent-workspace-agent-state agent) 'nap)
    (should (string-search "☾ napping: nothing to do" (agent-workspace-line agent 120))))
  (should (equal (assoc "L" agent-workspace-app-keys) '("L" . agent-workspace-loop-here)))
  (dolist (map (list agent-workspace-bar-mode-map agent-workspace-issues-mode-map agent-workspace-session-map))
    (should (eq (lookup-key map "L") #'agent-workspace-loop-here)))
  (should (commandp #'agent-workspace-loop-here)))

(ert-deftest agent-workspace-loops/only-with-labels-and-beads ()
  "A role without labels has no issue to take, a project without Beads
none either: its loop refused, saying why. Turned on and off, said in the
room; off, a napping agent is at the desk."
  (agent-workspace-test-with-reset
    (let* ((agent-workspace--crews (make-hash-table :test #'equal))
           (project (agent-workspace-test-loops--project "refused" 'none))
           (scribe (agent-workspace--make-agent :name "sam" :role "scribe" :state 'desk :project project))
           (builder (agent-workspace--make-agent :name "ada" :role "builder" :state 'nap :project project)))
      (puthash project (list scribe builder) agent-workspace--crews)
      (should (string-match-p "sam.s role, scribe, has no labels"
                              (cadr (should-error (agent-workspace-loop-set scribe t) :type 'user-error))))
      (should (string-match-p "refused doesn.t track its issues with Beads"
                              (cadr (should-error (agent-workspace-loop-set builder t) :type 'user-error))))
      (should-not (agent-workspace-agent-loop builder))
      ;; Off, it's said; napping, it's at the desk.
      (setf (agent-workspace-agent-loop builder) t)
      (let ((changes nil))
        (let ((agent-workspace-change-functions (list (lambda (agent what) (push (cons agent what) changes)))))
          (should-not (agent-workspace-loop-set builder nil)))
        (should (member (cons builder 'loop) changes)))
      (should (eq (agent-workspace-agent-state builder) 'desk))
      (should (equal (agent-workspace-test-loops--room project "ada") '(("note" . "stopped looping")))))))

;; ====== TAKING THE NEXT ======

(ert-deftest agent-workspace-loops/works-through-the-ready-issues-then-naps ()
  "A builder looping takes the ready build issues one after the other, P1
first, each claimed as itself and given in a fresh session (the first in the
one it had, no turn yet), closes them; none left, it naps, said once, and
notified once. A look that finds nothing says nothing. A new issue: it
wakes, takes it, and naps again."
  (agent-workspace-test-loops--with-crew "three" :real-bd
    (let* ((one (agent-workspace-test-loops--issue project "close: one" "build" 2))
           (two (agent-workspace-test-loops--issue project "close: two" "build" 1))
           (three (agent-workspace-test-loops--issue project "close: three" "build" 2))
           (review (agent-workspace-test-loops--issue project "close: a review" "review" 0))
           (epic (agent-workspace-test-loops--issue project "close: an epic" "build" 0 "epic"))
           (naps nil)
           (agent-workspace-nap-functions (list (lambda (agent) (push agent naps))))
           (ada (agent-workspace-test-loops--create "ada"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap 90)
      (dolist (id (list one two three))
        (should (equal (agent-workspace-test-loops--status project id) "closed")))
      ;; Not another role's, not an epic.
      (should (equal (agent-workspace-test-loops--status project review) "open"))
      (should (equal (agent-workspace-test-loops--status project epic) "open"))
      ;; P1 first; a session each.
      (let ((sessions (agent-workspace-test-loops--sessions "ada")))
        (should (= (length sessions) 3))
        (should (equal (car sessions) (list (format "Work on %s: close: two" two))))
        (should (equal (sort (mapcar #'car (cdr sessions)) #'string<)
                       (sort (list (format "Work on %s: close: one" one) (format "Work on %s: close: three" three))
                             #'string<))))
      ;; Said in the room, the nap once; notified once.
      (let ((room (agent-workspace-test-loops--room project "ada")))
        (should (member '("note" . "↻ loops: once free, takes the next ready build issue") room))
        (should (member (cons "issue" (format "took %s: close: two" two)) room))
        (should (= (seq-count (lambda (entry) (string-prefix-p "took " (cdr entry))) room) 3)))
      (should (= (agent-workspace-test-loops--naps project "ada") 1))
      (should (equal naps (list ada)))
      (should-not (agent-workspace-agent-issue ada))
      (should (equal (agent-workspace-state-text ada) "napping: nothing to do"))
      ;; A look finding nothing: nothing said.
      (agent-workspace--loop-look-all root)
      (agent-workspace-test-loops--quiet ada)
      (should (eq (agent-workspace-agent-state ada) 'nap))
      (should (= (agent-workspace-test-loops--naps project "ada") 1))
      (should (= (length naps) 1))
      ;; A new one: its .beads changed, it wakes and takes it.
      (let ((four (agent-workspace-test-loops--issue project "close: four" "build" 2)))
        (agent-workspace--loop-changed root)
        (should (equal (agent-workspace-test-loops--closed project four) "closed"))
        (should (member (cons "issue" (format "woke up, took %s: close: four" four))
                        (agent-workspace-test-loops--room project "ada")))
        (agent-workspace-test-loops--all-in (list ada) 'nap)
        (should (= (length (agent-workspace-test-loops--sessions "ada")) 4))
        (should (= (agent-workspace-test-loops--naps project "ada") 2))
        (should (= (length naps) 2))))))

(ert-deftest agent-workspace-loops/two-never-take-the-same-issue ()
  "Two looping builders on five ready issues: each issue claimed by one of
them only, all closed; then one issue for both, napping: one takes it, the
other naps on, saying nothing."
  (agent-workspace-test-loops--with-crew "two" :real-bd
    (let* ((ids (mapcar (lambda (n) (agent-workspace-test-loops--issue project (format "close: %d" n) "build" 2)) '(1 2 3 4 5)))
           (ada (agent-workspace-test-loops--create "ada"))
           (ken (agent-workspace-test-loops--create "ken"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-loop-set ken t)
      (agent-workspace-test-loops--all-in (list ada ken) 'nap 120)
      (let ((ada-took (agent-workspace-test-loops--prompts "ada"))
            (ken-took (agent-workspace-test-loops--prompts "ken")))
        (should (= (+ (length ada-took) (length ken-took)) 5))
        (should-not (seq-intersection ada-took ken-took))
        (should (equal (sort (append ada-took ken-took) #'string<)
                       (sort (mapcar (lambda (id) (format "Work on %s: close: %s" id (1+ (cl-position id ids)))) ids)
                             #'string<))))
      (dolist (id ids)
        (should (equal (agent-workspace-test-loops--status project id) "closed")))
      ;; One for both at once.
      (let ((six (agent-workspace-test-loops--issue project "close: 6" "build" 2))
            (before (+ (length (agent-workspace-test-loops--prompts "ada")) (length (agent-workspace-test-loops--prompts "ken")))))
        (agent-workspace--loop-changed root)
        (should (equal (agent-workspace-test-loops--closed project six) "closed"))
        (agent-workspace-test-loops--all-in (list ada ken) 'nap)
        (agent-workspace-test-loops--quiet ada)
        (agent-workspace-test-loops--quiet ken)
        (should (= (+ (length (agent-workspace-test-loops--prompts "ada")) (length (agent-workspace-test-loops--prompts "ken"))) (1+ before)))
        ;; The one that took it napped again, said; the other said nothing.
        (should (= (+ (agent-workspace-test-loops--naps project "ada") (agent-workspace-test-loops--naps project "ken")) 3))))))

(ert-deftest agent-workspace-loops/a-turn-with-its-issue-in-progress-waits ()
  "A turn that ended with its issue still in progress: done, for you to
look, no next issue. Its issue closed (by it, or you): it's free, and takes
the next."
  (agent-workspace-test-loops--with-crew "waits"
    (let* ((held (agent-workspace-test-loops--issue project "hold: the lexer" "build" 1))
           (next (agent-workspace-test-loops--issue project "close: the parser" "build" 2))
           (ada (agent-workspace-test-loops--create "ada"))
           (root (agent-workspace-agent-project ada)))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
      (should (equal (agent-workspace-agent-issue ada) held))
      (agent-workspace-interrupt ada)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-loops--quiet ada)
      (agent-workspace--loop-look-all root)
      (agent-workspace-test-loops--quiet ada)
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (equal (agent-workspace-test-loops--prompts "ada") (list (format "Work on %s: hold: the lexer" held))))
      (should (equal (agent-workspace-test-loops--status project next) "open"))
      ;; Closed (as it would, as itself): it takes the next.
      (let ((default-directory project)
            (process-environment (cons "BEADS_ACTOR=ada" process-environment)))
        (agent-workspace-test-loops--run "bd" "close" held))
      (agent-workspace--loop-changed root)
      (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project next) "closed"))))
      (should (equal (cadr (agent-workspace-test-loops--sessions "ada")) (list (format "Work on %s: close: the parser" next)))))))

(ert-deftest agent-workspace-loops/wakes-on-its-look-or-when-woken ()
  "A napping builder wakes on its look every few minutes, or when another
part wakes it (`agent-workspace-loop-wake'), for an issue that came."
  (agent-workspace-test-loops--with-crew "wakes"
    (let* ((agent-workspace-loop-check 0.005)
           (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap)
      ;; Its look, every 0.3 s here.
      (let ((one (agent-workspace-test-loops--issue project "close: one" "build" 2)))
        (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))
        (agent-workspace-test-loops--all-in (list ada) 'nap))
      ;; Woken by another part.
      (agent-workspace-loop-set ada nil)
      (should-not (agent-workspace-loop-wake ada))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap)
      (agent-workspace-test-loops--quiet ada)
      (let* ((agent-workspace-loop-check nil)
             (two (agent-workspace-test-loops--issue project "close: two" "build" 2)))
        (should (agent-workspace-loop-wake ada))
        (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project two) "closed"))))))))

(ert-deftest agent-workspace-loops/its-looks-not-back-to-back ()
  "bd slower than its looks come (one every 0.3 s here, bd's ready taking
0.6 s more, as a busy machine makes it): a look come while one runs isn't
queued behind it (that one's answer is as new), so the loop is idle
between them; a look asked for meanwhile by something else (.beads
changed) still is (doom-pbk.142: each began as the last answered, never
idle)."
  (agent-workspace-test-loops--with-crew "idle"
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
           (bd (executable-find "bd"))
           (exec-path (cons bin exec-path))
           (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
           (agent-workspace-loop-check 0.005))
      (with-temp-file (expand-file-name "bd" bin)
        (insert "#!/bin/sh\n[ \"$1\" = ready ] && sleep 0.6\nexec " (shell-quote-argument bd) " \"$@\"\n"))
      (set-file-modes (expand-file-name "bd" bin) #o755)
      (let ((ada (agent-workspace-test-loops--create "ada")))
        (agent-workspace-loop-set ada t)
        (agent-workspace-test-loops--all-in (list ada) 'nap 60)
        ;; Idle between its looks.
        (agent-workspace-test-loops--quiet ada)
        ;; Its look every few minutes while one runs: nothing more.
        (agent-workspace--loop-look ada)
        (should (agent-workspace--loop-get ada :busy))
        (agent-workspace--loop-look-all (agent-workspace-agent-project ada) 'poll)
        (should-not (agent-workspace--loop-get ada :again))
        ;; .beads changed meanwhile: it looks again.
        (agent-workspace--loop-look-all (agent-workspace-agent-project ada))
        (should (agent-workspace--loop-get ada :again))
        (agent-workspace-test-loops--quiet ada)))))

(ert-deftest agent-workspace-loops/a-slow-bd-still-gets-somewhere ()
  "bd slower than its looks come (one every 0.3 s here, bd's list taking
0.6 s more): each look's answer is used, then the next look, not thrown
away for it: it naps, then takes an issue that came (doom-pbk.23)."
  (agent-workspace-test-loops--with-crew "slow" :real-bd
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
           (real (executable-find "bd"))
           (exec-path (cons bin exec-path))
           (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
           (agent-workspace-loop-check 0.005))
      (with-temp-file (expand-file-name "bd" bin)
        (insert "#!/bin/sh\n[ \"$1\" = list ] && sleep 0.6\nexec " (shell-quote-argument real) " \"$@\"\n"))
      (set-file-modes (expand-file-name "bd" bin) #o755)
      (let ((ada (agent-workspace-test-loops--create "ada")))
        (agent-workspace-loop-set ada t)
        (agent-workspace-test-loops--all-in (list ada) 'nap 60)
        (let ((one (agent-workspace-test-loops--issue project "close: one" "build" 2)))
          (should (equal (agent-workspace-test-loops--closed project one) "closed")))))))

(ert-deftest agent-workspace-loops/a-branch-for-each-issue ()
  "Each issue it takes gets its branch in its worktree (TYPE/ID, from the
main branch) before its prompt comes; one left holding nothing, deleted.
Its worktree with changes not committed: a failure, nothing claimed; three
in a row, stuck, saying why."
  (agent-workspace-test-loops--with-crew "branches"
    (let* ((one (agent-workspace-test-loops--issue project "close: one" "build" 1))
           (two (agent-workspace-test-loops--issue project "close: two" "build" 2))
           (ada (agent-workspace-test-loops--create "ada"))
           (dir (agent-workspace-agent-worktree ada))
           (branches (lambda () (let ((default-directory project))
                                  (agent-workspace-test-loops--run "git" "branch" "--format=%(refname:short)")))))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap 90)
      (should (equal (cl-loop for entry in (agent-workspace-test-loops--log-entries)
                              when (and (equal (plist-get entry :agent) "ada") (plist-get entry :branch))
                              collect (plist-get entry :branch))
                     (list (concat "task/" one) (concat "task/" two "-two"))))
      (should (equal (agent-workspace-agent-branch ada) (concat "task/" two "-two")))
      (should (equal (string-trim (let ((default-directory dir)) (agent-workspace-test-loops--run "git" "branch" "--show-current")))
                     (concat "task/" two "-two")))
      (should-not (string-search (concat "task/" one) (funcall branches)))
      ;; Changes left in its worktree: no issue claimed.
      (write-region "half\n" nil (expand-file-name "wip" dir))
      (let ((three (agent-workspace-test-loops--issue project "close: three" "build" 2)))
        (agent-workspace--loop-changed (agent-workspace-agent-project ada))
        (should (agent-workspace-test-loops--wait (lambda () (agent-workspace--loop-get ada :stopped))))
        (should (eq (agent-workspace-agent-state ada) 'stuck))
        (should (string-match-p (concat "\\`stopped looping, 3 failures in a row: ada has changes not committed, on task/"
                                        (regexp-quote two))
                                (agent-workspace-agent-error ada)))
        (should (equal (agent-workspace-test-loops--status project three) "open"))
        (should (= (length (agent-workspace-test-loops--prompts "ada")) 2))))))

;; ====== FAILURES ======

(ert-deftest agent-workspace-loops/stops-after-three-failures-in-a-row ()
  "Its turn failing on its issue: tried again, the same issue in its
session; the third failure in a row stops it, stuck, saying why, its issue
still its. Restarted by you: its loop goes on, its issue in progress, so it
waits."
  (agent-workspace-test-loops--with-crew "fails"
    (let* ((bad (agent-workspace-test-loops--issue project "fail: always" "build" 1))
           (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-loops--wait (lambda () (agent-workspace--loop-get ada :stopped))))
      (should (eq (agent-workspace-agent-state ada) 'stuck))
      (should (string-match-p "\\`stopped looping, 3 failures in a row: .*mock failure"
                              (agent-workspace-agent-error ada)))
      (should (string-match-p "stuck on .*: stopped looping, 3 failures in a row"
                              (substring-no-properties (agent-workspace-state-words ada))))
      (should (equal (agent-workspace-test-loops--sessions "ada") (list (make-list 3 (format "Work on %s: fail: always" bad)))))
      (let ((room (agent-workspace-test-loops--room project "ada")))
        (should (member '("note" . "↻ tries again in 0.2s: 1 of 3 failures in a row") room))
        (should (member '("note" . "↻ tries again in 0.2s: 2 of 3 failures in a row") room))
        (should (seq-find (lambda (entry) (and (equal (car entry) "stuck")
                                               (string-match-p "stopped looping, 3 failures in a row" (cdr entry))))
                          room)))
      ;; Not tried again.
      (agent-workspace-test-loops--sleep 1)
      (should (= (length (agent-workspace-test-loops--prompts "ada")) 3))
      (should (equal (agent-workspace-test-loops--status project bad) "in_progress"))
      ;; Restarted: its run begins again; its issue still in progress, it waits.
      (agent-workspace-restart ada)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-loops--quiet ada)
      (should-not (agent-workspace--loop-get ada :stopped))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (= (length (agent-workspace-test-loops--prompts "ada")) 3)))))

(defun agent-workspace-test-loops--stuck (project)
  "Ada, looping, stopped by failures in a row, holding no issue; one of
PROJECT's ready: (ADA . ID).  bd failed, and answers again."
  (let* ((ada (agent-workspace-test-loops--create "ada"))
         (id (agent-workspace-test-loops--issue project "close: one" "build" 1)))
    (cl-letf (((symbol-function 'agent-workspace--loop-bd)
               (lambda (_agent _args callback) (funcall callback '(error . "bd is broken")))))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-loops--wait (lambda () (agent-workspace--loop-get ada :stopped)) 20)))
    (should (eq (agent-workspace-agent-state ada) 'stuck))
    (should-not (agent-workspace-agent-issue ada))
    (cons ada id)))

(ert-deftest agent-workspace-loops/stuck-its-loop-turned-on-takes-the-next ()
  "Stopped by failures, holding no issue: its loop turned off and on, or on
while it's on, and it's no longer stuck, its error gone, and takes the
next ready issue.  Off alone: still stuck."
  (dolist (off '(t nil))
    (agent-workspace-test-loops--with-crew (if off "stuck-off-on" "stuck-on")
      (pcase-let ((`(,ada . ,id) (agent-workspace-test-loops--stuck project)))
        (when off
          (agent-workspace-loop-set ada nil)
          (agent-workspace-test-loops--sleep 0.3)
          (should (eq (agent-workspace-agent-state ada) 'stuck)))
        (should (agent-workspace-loop-set ada t))
        (should-not (eq (agent-workspace-agent-state ada) 'stuck))
        (should-not (agent-workspace-agent-error ada))
        (should (equal (agent-workspace-test-loops--closed project id) "closed"))
        (agent-workspace-test-loops--all-in (list ada) 'nap 20)
        (should-not (agent-workspace--loop-get ada :failures))
        (should (eq (and (member '("note" . "↻ loops again") (agent-workspace-test-loops--room project "ada")) t)
                    (not off)))))))

(ert-deftest agent-workspace-loops/stuck-woken-takes-the-next ()
  "Stopped by failures, holding no issue: woken as it is, or restarted
\(r), or put to sleep and woken (Z twice), it takes the next ready issue."
  (dolist (how '(wake restart sleep))
    (agent-workspace-test-loops--with-crew (format "stuck-%s" how)
      (pcase-let ((`(,ada . ,id) (agent-workspace-test-loops--stuck project)))
        (pcase how
          ('wake (agent-workspace-wake ada))
          ('restart (agent-workspace-restart ada))
          ('sleep (agent-workspace-sleep ada)
                  (agent-workspace-wake ada)))
        (should-not (agent-workspace-agent-error ada))
        (should (equal (agent-workspace-test-loops--closed project id) "closed"))
        (agent-workspace-test-loops--all-in (list ada) 'nap 20)
        (should-error (agent-workspace-wake ada) :type 'user-error)))))

(ert-deftest agent-workspace-loops/stuck-its-loop-turned-on-goes-on-with-its-issue ()
  "Stopped by its issue's failures: its loop turned off and on, or on while
it's on, and it goes on with that issue, in its session; its failures
counted anew.  The issue no longer its meanwhile: the next one."
  (agent-workspace-test-loops--with-crew "stuck-holding"
    (let* ((bad (agent-workspace-test-loops--issue project "fail: always" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (stopped (lambda (prompts)
                      (should (agent-workspace-test-loops--wait (lambda () (agent-workspace--loop-get ada :stopped)) 20))
                      (should (equal (agent-workspace-test-loops--sessions "ada")
                                     (list (make-list prompts (format "Work on %s: fail: always" bad))))))))
      (agent-workspace-loop-set ada t)
      (funcall stopped 3)
      (agent-workspace-loop-set ada nil)
      (agent-workspace-loop-set ada t)
      (should (equal (agent-workspace-agent-issue ada) bad))
      (funcall stopped 6)
      (agent-workspace-loop-set ada t)
      (funcall stopped 9)
      ;; Closed by you while it's stuck.
      (let ((next (agent-workspace-test-loops--issue project "close: next" "build" 1)))
        (agent-workspace-test-loops--bd "ada" "close" bad)
        (agent-workspace-loop-set ada t)
        (should (equal (agent-workspace-test-loops--closed project next) "closed"))
        (should (= (length (agent-workspace-test-loops--prompts "ada")) 10))))))

(ert-deftest agent-workspace-loops/a-turn-that-ends-breaks-the-row ()
  "A failure, then a turn of yours that ends: its failures forgotten, its
try again cancelled."
  (agent-workspace-test-loops--with-crew "row"
    (let* ((agent-workspace-loop-retry 30)
           (bad (agent-workspace-test-loops--issue project "fail: once" "build" 1))
           (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-loops--wait (lambda () (eql (agent-workspace--loop-get ada :failures) 1))))
      (should (agent-workspace--loop-get ada :timer))
      (agent-workspace-send ada "hello" :submit t)
      (should (agent-workspace-test-loops--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      (should-not (agent-workspace--loop-get ada :failures))
      (should-not (agent-workspace--loop-get ada :timer))
      (agent-workspace-test-loops--quiet ada)
      (should (equal (agent-workspace-test-loops--prompts "ada") (list (format "Work on %s: fail: once" bad) "hello"))))))

;; ====== WHAT YOU TYPE ======

(ert-deftest agent-workspace-loops/text-typed-at-its-prompt-waits ()
  "Text typed at a napping agent's prompt, not sent: an issue coming isn't
taken (a fresh session would lose the text), the text still there; the
text gone, it takes it (doom-pbk.63)."
  (agent-workspace-test-loops--with-crew "typed"
    (let* ((ada (agent-workspace-test-loops--create "ada"))
           (root (agent-workspace-agent-project ada))
           (buffer (agent-workspace-agent-buffer ada)))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap)
      (agent-workspace-test-loops--quiet ada)
      (with-current-buffer buffer
        (goto-char (point-max))
        (insert "half a thought"))
      (let ((one (agent-workspace-test-loops--issue project "close: one" "build" 2)))
        (agent-workspace-test-loops--changed root ada)
        (should (equal (agent-workspace-test-loops--status project one) "open"))
        (should (eq (agent-workspace-agent-buffer ada) buffer))
        (should (string-suffix-p "half a thought" (with-current-buffer buffer (buffer-string))))
        ;; Sent, or deleted: it goes on.
        (with-current-buffer buffer
          (delete-region (- (point-max) (length "half a thought")) (point-max)))
        (agent-workspace--loop-look-all root)
        (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))))))

(ert-deftest agent-workspace-loops/what-s-typed-asked-of-a-shell-only ()
  "An agent whose session buffer isn't agent-shell's (the tests' stand-in
buffers): nothing asked of agent-shell for its prompt's text, which would
offer to make a shell, and wait for the answer (the GUI's end-to-end tests
hung on it)."
  (let* ((buffer (generate-new-buffer "ada · builder"))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :state 'nap :buffer buffer))
         (asked nil))
    (unwind-protect
        (cl-letf (((symbol-function 'agent-shell--input) (lambda () (setq asked t) "typed")))
          (should-not (agent-workspace--loop-typed-p ada))
          (should-not asked))
      (kill-buffer buffer))))

;; ====== RENAMED ======

(ert-deftest agent-workspace-loops/renamed-its-issue-follows ()
  "ada, looping, at rest with her issue in progress, renamed ann: the issue
is ann's in bd, and her loop waits on it, taking no other (doom-pbk.64)."
  (agent-workspace-test-loops--with-crew "renamed"
    (let* ((held (agent-workspace-test-loops--issue project "hold: the lexer" "build" 1))
           (next (agent-workspace-test-loops--issue project "close: the parser" "build" 2))
           (ada (agent-workspace-test-loops--create "ada"))
           (root (agent-workspace-agent-project ada))
           (assignee (lambda (id)
                       (let ((default-directory project))
                         (alist-get 'assignee (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                                                      :object-type 'alist :array-type 'list)))))))
      (agent-workspace-loop-set ada t)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
      (should (equal (funcall assignee held) "ada"))
      (agent-workspace-interrupt ada)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
      (agent-workspace-test-loops--quiet ada)
      (let ((before (float-time)))
        (agent-workspace-rename ada "ann")
        (should (equal (funcall assignee held) "ann"))
        ;; A fetch started before the rename, saying ada's: she keeps it
        ;; (doom-pbk.179).
        (agent-workspace--issues-mine-h root (list :started before
                                                   :issues (list (list :id held :status 'in_progress :assignee "ada")))))
      (should (equal (agent-workspace-agent-issue ada) held))
      (should (agent-workspace-test-loops--wait (lambda () (memq (agent-workspace-agent-state ada) '(desk done))) 20))
      (agent-workspace--loop-look-all root)
      (agent-workspace-test-loops--quiet ada)
      (should (equal (agent-workspace-test-loops--status project next) "open"))
      (should (equal (agent-workspace-agent-issue ada) held)))))

;; ====== HANDED BACK ======

(ert-deftest agent-workspace-loops/one-handed-back-first ()
  "An issue handed back to a looping builder (open, assigned to him: a
reviewer asking for changes) is the one he takes, before a higher priority
one nobody has; then that one (doom-pbk.58)."
  (agent-workspace-test-loops--with-crew "back"
    (let* ((urgent (agent-workspace-test-loops--issue project "close: urgent" "build" 0))
           (back (agent-workspace-test-loops--issue project "close: the changes asked" "build" 2))
           (ken (agent-workspace-test-loops--create "ken")))
      (let ((default-directory project))
        (agent-workspace-test-loops--run "bd" "update" back "--assignee" "ken"))
      (agent-workspace-loop-set ken t)
      (agent-workspace-test-loops--all-in (list ken) 'nap 90)
      (should (equal (agent-workspace-test-loops--prompts "ken")
                     (list (format "Work on %s: close: the changes asked" back)
                           (format "Work on %s: close: urgent" urgent))))
      (should (equal (agent-workspace-test-loops--status project back) "closed"))
      (should (equal (agent-workspace-test-loops--status project urgent) "closed")))))

(ert-deftest agent-workspace-loops/the-branch-held-by-one-at-work ()
  "ada hands her issue on to the reviewers while her turn still runs (on its
branch): looping rex claims it, finds its branch hers at work, gives it
back and leaves it for later, said once, no failure counted, not napping;
her turn over, he takes it, on its branch (doom-pbk.59)."
  (agent-workspace-test-loops--with-crew "held"
    (let* ((issue (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (rex (agent-workspace-create :role "reviewer" :name "rex" :kind 'mock)))
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state rex) 'desk)) 20))
      (agent-workspace-give ada issue "the lexer" "task")
      (let ((branch (agent-workspace-agent-branch ada)))
        (agent-workspace-send ada "hold, please" :submit t)
        (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
        ;; Handed on, as she's told, her turn still running.
        (let ((default-directory project)
              (process-environment (cons "BEADS_ACTOR=ada" process-environment)))
          (agent-workspace-test-loops--run "bd" "update" issue "--remove-label" "build" "--add-label" "review"
                          "--status" "open" "--assignee" ""))
        (agent-workspace-loop-set rex t)
        (should (agent-workspace-test-loops--wait (lambda () (member (cons "note" (format-message "leaves %s for later: %s is ada's: it's working on it"
                                                                              issue branch))
                                                    (agent-workspace-test-loops--room project "rex")))))
        (agent-workspace-test-loops--quiet rex)
        (agent-workspace-test-loops--changed (agent-workspace-agent-project rex) rex)
        (should-not (agent-workspace--loop-get rex :failures))
        (should-not (agent-workspace--loop-get rex :stopped))
        (should-not (agent-workspace-test-loops--prompts "rex"))
        (should (equal (agent-workspace-test-loops--status project issue) "open"))
        (should (eq (agent-workspace-agent-state rex) 'desk))
        (should (= (seq-count (lambda (entry) (string-prefix-p "leaves " (cdr entry)))
                              (agent-workspace-test-loops--room project "rex"))
                   1))
        ;; Her turn over: he takes it, on its branch.
        (agent-workspace-interrupt ada)
        (should (agent-workspace-test-loops--wait (lambda () (member (format "Work on %s: the lexer" issue) (agent-workspace-test-loops--prompts "rex")))))
        (should (equal (agent-workspace-agent-branch rex) branch))
        (should-not (agent-workspace--loop-get rex :failures))))))

(ert-deftest agent-workspace-loops/its-role-broken-for-a-while ()
  "Its role's file saved mid-edit (its front matter not closed: no labels):
the loop pauses, said once, still on, crew.json keeping it; the file
mended, it goes on and takes the next issue (doom-pbk.60)."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-loops--with-crew "role-broken"
      (let* ((file (expand-file-name ".agent-workspace/roles/tester.md" project))
             (good "---\nname: tester\ndescription: tests\nlabels: test\n---\nTest what you're given.\n"))
        (make-directory (file-name-directory file) t)
        (write-region good nil file)
        (let ((tia (agent-workspace-create :role "tester" :name "tia" :kind 'mock))
              (root nil))
          (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state tia) 'desk)) 20))
          (setq root (agent-workspace-agent-project tia))
          (agent-workspace-loop-set tia t)
          (agent-workspace-test-loops--all-in (list tia) 'nap)
          ;; Saved mid-edit.
          (write-region "---\nname: tester\nlabels: te" nil file)
          (set-file-times file (time-add nil 2))
          (agent-workspace--loop-look-all root)
          (agent-workspace-test-loops--quiet tia)
          (agent-workspace--loop-look-all root)
          (agent-workspace-test-loops--quiet tia)
          (should (agent-workspace-agent-loop tia))
          (should (eq (agent-workspace-agent-state tia) 'nap))
          (should (= (seq-count (lambda (entry) (string-prefix-p "⏸ paused: its role, tester" (cdr entry)))
                                (agent-workspace-test-loops--room project "tia"))
                     1))
          (should-not (seq-some (lambda (entry) (string-prefix-p "stopped looping" (cdr entry)))
                                (agent-workspace-test-loops--room project "tia")))
          (agent-workspace-crew-save project)
          (let ((tia (seq-find (lambda (entry) (equal (plist-get entry :name) "tia"))
                               (plist-get (json-parse-string (agent-workspace-crew-text project) :object-type 'plist
                                                             :array-type 'list)
                                          :agents))))
            (should (equal (plist-get tia :role) "tester"))
            (should (eq (plist-get tia :loop) t)))
          ;; Mended: it goes on.
          (write-region good nil file)
          (set-file-times file (time-add nil 4))
          (let ((one (agent-workspace-test-loops--issue project "close: one" "test" 2)))
            (agent-workspace--loop-look-all root)
            (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))
            (should (member '("note" . "▶ goes on: its role, tester, has labels again") (agent-workspace-test-loops--room project "tia")))))))))

(ert-deftest agent-workspace-loops/a-worktree-of-another-repository ()
  "A looping agent whose role lists another repository takes an issue
labelled for it: a worktree of it on the issue's branch, its prompt saying
where; the issue closed with nothing committed there, it's removed, said."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-loops--with-crew "other-repository"
      (let ((lib (file-name-as-directory (expand-file-name "awl/other-repository-lib" agent-workspace-test-tmp)))
            (file (expand-file-name ".agent-workspace/roles/tester.md" project)))
        (when (file-exists-p lib) (delete-directory lib t))
        (make-directory lib t)
        (let ((default-directory lib)) (agent-workspace-test-loops--repository))
        (setq lib (file-name-as-directory (file-truename lib)))
        (make-directory (file-name-directory file) t)
        (write-region (format "---\nname: tester\ndescription: tests\nlabels: test\nrepositories: lib: %s\n---\nTest.\n" lib)
                      nil file)
        (let* ((one (agent-workspace-test-loops--issue project "close: the lexer" "test,lib" 2))
               (dir (expand-file-name ".agent-shell/repositories/tester-tia/other-repository-lib" project))
               (tia (agent-workspace-create :role "tester" :name "tia" :kind 'mock)))
          (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state tia) 'desk)) 20))
          (agent-workspace-loop-set tia t)
          (agent-workspace-test-loops--all-in (list tia) 'nap)
          (should (equal (agent-workspace-test-loops--status project one) "closed"))
          (should (equal (agent-workspace-test-loops--prompts "tia")
                         (list (format "Work on %s: close: the lexer\n\nIts changes to other repositories go in your worktrees of them, each on its branch: %s's at %s."
                                       one (abbreviate-file-name (directory-file-name lib)) (abbreviate-file-name dir)))))
          (should-not (file-exists-p dir))
          (should (member (cons "note" (format "removed its worktree of other-repository-lib: %s holds nothing main hasn't"
                                               (agent-workspace-issue-branch one "task" "close: the lexer")))
                          (agent-workspace-test-loops--room project "tia"))))))))

(defmacro agent-workspace-test-loops--with-library (name &rest body)
  "BODY in a crew's project NAME whose testers have another repository, lib.
Its folder is `lib'.  ken, a tester at work on an issue of his own (`his'),
still has the worktree of lib (`dir') on the branch (`branch') of the
issue he finished (`done'), ready for a tester; tia, a tester, at rest,
not looping yet."
  (declare (indent 1))
  `(agent-workspace-test-with-four-starters
     (agent-workspace-test-loops--with-crew ,name
       (let ((lib (file-name-as-directory (expand-file-name (concat "awl/" ,name "-lib") agent-workspace-test-tmp)))
             (file (expand-file-name ".agent-workspace/roles/tester.md" project)))
         (when (file-exists-p lib) (delete-directory lib t))
         (make-directory lib t)
         (let ((default-directory lib)) (agent-workspace-test-loops--repository))
         (setq lib (file-name-as-directory (file-truename lib)))
         (make-directory (file-name-directory file) t)
         (write-region (format "---\nname: tester\ndescription: tests\nlabels: test\nrepositories: lib: %s\n---\nTest.\n" lib)
                       nil file)
         (let* ((done (agent-workspace-test-loops--issue project "close: the lexer" "test,lib" 1))
                (his (agent-workspace-test-loops--issue project "the printer" "build" 1))
                (branch (agent-workspace-issue-branch done "task" "close: the lexer"))
                (ken (agent-workspace-create :role "tester" :name "ken" :kind 'mock))
                (tia (agent-workspace-create :role "tester" :name "tia" :kind 'mock))
                (dir (agent-workspace-repository-worktree ken (file-name-nondirectory (directory-file-name lib)))))
           (agent-workspace-test-loops--all-in (list ken tia) 'desk)
           (agent-workspace-give ken done "close: the lexer" "task")
           (let ((default-directory dir))
             (write-region "strings\n" nil "lexer")
             (agent-workspace-test-loops--run "git" "add" "lexer")
             (agent-workspace-test-loops--run "git" "commit" "-q" "-m" "lexer"))
           (agent-workspace-give ken his "the printer" "task")
           (agent-workspace-send ken "hold, please" :submit t)
           (agent-workspace-test-loops--all-in (list ken) 'working)
           (should (equal (agent-workspace--worktree-head dir) branch))
           ,@body)))))

(defun agent-workspace-test-loops--left (project name id)
  "What PROJECT's room said as the agent NAME left issue ID for later, each."
  (cl-loop for (_ . text) in (agent-workspace-test-loops--room project name)
           when (string-prefix-p (format "leaves %s for later: " id) text) collect text))

(ert-deftest agent-workspace-loops/a-library-s-branch-its-builder-is-done-with ()
  "The issue's branch in another repository still in the worktree of ken, at
work on another issue, nothing uncommitted there: looping tia takes it,
his worktree of it gone."
  (agent-workspace-test-loops--with-library "done-with"
    (agent-workspace-loop-set tia t)
    (should (equal (agent-workspace-test-loops--closed project done) "closed"))
    (should (eq (agent-workspace-agent-state ken) 'working))
    (should-not (file-exists-p dir))
    (should-not (agent-workspace-test-loops--left project "tia" done))
    (should-not (agent-workspace--loop-get tia :failures))))

(ert-deftest agent-workspace-loops/a-library-s-branch-in-use-left-for-later ()
  "Changes not committed in ken's worktree of the library: tia leaves that
issue for later, said once however often she looks, no failure, and takes
the next ready one; then waits, not napping.  Committed, ken's turn over:
she takes it."
  (agent-workspace-test-loops--with-library "in-use"
    (let ((next (agent-workspace-test-loops--issue project "close: the parser" "test" 2)))
      (write-region "half\n" nil (expand-file-name "wip" dir))
      (agent-workspace-loop-set tia t)
      (should (equal (agent-workspace-test-loops--closed project next) "closed"))
      (agent-workspace-test-loops--all-in (list tia) 'done)
      (dotimes (_ (1+ agent-workspace-loop-failures))
        (agent-workspace-test-loops--changed (agent-workspace-agent-project tia) tia))
      (should (equal (agent-workspace-test-loops--left project "tia" done)
                     (list (format "leaves %s for later: %s of in-use-lib is ken's: its worktree has changes not committed"
                                   done branch))))
      (should (equal (agent-workspace-test-loops--status project done) "open"))
      (should-not (agent-workspace--loop-get tia :failures))
      (should-not (agent-workspace--loop-get tia :stopped))
      (should (zerop (agent-workspace-test-loops--naps project "tia")))
      (should (file-exists-p (expand-file-name "wip" dir)))
      (delete-file (expand-file-name "wip" dir))
      (agent-workspace-interrupt ken)
      (should (equal (agent-workspace-test-loops--closed project done) "closed"))
      (agent-workspace-test-loops--all-in (list tia) 'nap))))

(ert-deftest agent-workspace-loops/one-left-for-later-claimed-by-another ()
  "With an issue left for later, the next one ready is claimed by its id;
another agent claiming it first is no failure: she looks again."
  (agent-workspace-test-loops--with-library "raced"
    (let ((next (agent-workspace-test-loops--issue project "close: the parser" "test" 2))
          (bd (symbol-function 'agent-workspace--loop-bd))
          (raced nil))
      (write-region "half\n" nil (expand-file-name "wip" dir))
      (cl-letf (((symbol-function 'agent-workspace--loop-bd)
                 (lambda (agent args callback)
                   (when (and (not raced) (equal (seq-take args 3) (list "update" next "--claim")))
                     (setq raced t)
                     (let ((default-directory project)
                           (process-environment (cons "BEADS_ACTOR=zoe" process-environment)))
                       (agent-workspace-test-loops--run "bd" "update" next "--claim")))
                   (funcall bd agent args callback))))
        (agent-workspace-loop-set tia t)
        (should (agent-workspace-test-loops--wait (lambda () raced)))
        (agent-workspace-test-loops--quiet tia)
        (agent-workspace-test-loops--changed (agent-workspace-agent-project tia) tia))
      (should-not (agent-workspace--loop-get tia :failures))
      (should-not (agent-workspace-test-loops--prompts "tia"))
      (should (equal (agent-workspace-test-loops--status project next) "in_progress")))))

;; ====== A GIVE-BACK BD FAILS ======

(defmacro agent-workspace-test-loops--with-give-backs (&rest body)
  "BODY with a stand-in bd whose give-backs do as (gives-back HOW) says.
`fails', with an error; `hangs', not answering in a claim's time, 1 s;
nil, made, as at first."
  (declare (indent 0))
  `(let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "failing-bd-") t)))
          (doing (expand-file-name "doing" bin))
          (bd (executable-find "bd"))
          (exec-path (cons bin exec-path))
          (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
          (agent-workspace-claim-timeout 1))
     (cl-flet ((gives-back (now) (write-region (format "%s" (or now "")) nil doing nil 'silent)))
       (gives-back nil)
       (with-temp-file (expand-file-name "bd" bin)
         (insert "#!/bin/sh\ncase \"$(cat " (shell-quote-argument doing) "):$*\" in\n"
                 "  fails:*--if-assignee*) echo \"Error updating $2: disk I/O error\" >&2; exit 1;;\n"
                 "  hangs:*--if-assignee*) exec sleep 5;;\n"
                 "esac\nexec " (shell-quote-argument bd) " \"$@\"\n"))
       (set-file-modes (expand-file-name "bd" bin) #o755)
       ,@body)))

(defun agent-workspace-test-loops--said (project name text)
  "How many times PROJECT's room said TEXT of the agent NAME."
  (seq-count (lambda (entry) (equal (cdr entry) text)) (agent-workspace-test-loops--room project name)))

(defmacro agent-workspace-test-loops--left-give-back (how why)
  "tia leaves an issue for later, its give-back HOW, said as WHY.
Said once, no failure of hers; she doesn't take it for the one she works
on, and takes the next.  bd well again: it's open and nobody's, and she
takes it once its branch is free."
  `(agent-workspace-test-loops--with-library ,(format "give-back-%s" how)
     (agent-workspace-test-loops--with-give-backs
       (let ((next (agent-workspace-test-loops--issue project "close: the parser" "test" 2))
             (failed (format "couldn't give %s back, tries again every 0.2s: %s" done ,why)))
         (write-region "half\n" nil (expand-file-name "wip" dir))
         (gives-back ',how)
         (agent-workspace-loop-set tia t)
         (should (equal (agent-workspace-test-loops--closed project next) "closed"))
         (agent-workspace-test-loops--all-in (list tia) 'done)
         (agent-workspace-test-loops--changed (agent-workspace-agent-project tia) tia)
         (should (equal (agent-workspace-test-loops--holder project done) '("in_progress" . "tia")))
         (should-not (agent-workspace-agent-issue tia))
         (should (= (agent-workspace-test-loops--said project "tia" failed) 1))
         (should-not (agent-workspace--loop-get tia :failures))
         (gives-back nil)
         (should (agent-workspace-test-loops--wait
                  (lambda () (equal (agent-workspace-test-loops--holder project done) '("open"))) 20))
         (should (agent-workspace-test-loops--wait
                  (lambda () (= (agent-workspace-test-loops--said project "tia" (format "gave %s back" done)) 1)) 20))
         (should-not agent-workspace--give-backs)
         (agent-workspace-test-loops--changed (agent-workspace-agent-project tia) tia)
         (should (= (length (agent-workspace-test-loops--left project "tia" done)) 1))
         (delete-file (expand-file-name "wip" dir))
         (agent-workspace-interrupt ken)
         (should (equal (agent-workspace-test-loops--closed project done) "closed"))))))

(ert-deftest agent-workspace-loops/left-for-later-its-give-back-failing ()
  "An issue left for later whose give-back bd fails: said, tried again."
  (agent-workspace-test-loops--left-give-back fails "disk I/O error"))

(ert-deftest agent-workspace-loops/left-for-later-its-give-back-not-answered ()
  "An issue left for later whose give-back bd doesn't answer: the same."
  (agent-workspace-test-loops--left-give-back hangs "bd didn't answer in 1s"))

(ert-deftest agent-workspace-loops/a-give-back-tried-again-takes-it-from-nobody ()
  "An issue whose give-back bd failed, tried again: another agent's since,
it stays that one's; given to the same agent again, it stays its."
  (agent-workspace-test-loops--with-crew "give-back-later"
    (agent-workspace-test-loops--with-give-backs
      (let ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
            (two (agent-workspace-test-loops--issue project "the parser" "build" 1))
            (ada (agent-workspace-test-loops--create "ada")))
        (dolist (id (list one two))
          (should-not (agent-workspace--bd-claim ada id)))
        (gives-back 'fails)
        ;; Its branch not opened, say: the error still its caller's.
        (dolist (id (list one two))
          (should (equal (cadr (should-error (agent-workspace--loop-or-back ada id (lambda () (error "No branch")))))
                         "No branch"))
          (should (agent-workspace--give-back-of ada id)))
        (agent-workspace-test-loops--run "bd" "update" one "--assignee" "zoe")
        (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
        (should-not (agent-workspace--give-back-of ada two))
        (gives-back nil)
        (should (agent-workspace-test-loops--wait (lambda () (not agent-workspace--give-backs)) 20))
        (agent-workspace-test-loops--sleep 0.5)
        (should (equal (agent-workspace-test-loops--holder project one) '("in_progress" . "zoe")))
        (should (equal (agent-workspace-test-loops--holder project two) '("in_progress" . "ada")))
        (should (zerop (agent-workspace-test-loops--said project "ada" (format "gave %s back" one))))))))

;; ====== AN ISSUE YOU GIVE ======

(ert-deftest agent-workspace-loops/an-issue-you-give-is-never-taken ()
  "An issue you give a busy agent (t, an offer) is claimed for it in bd at
once, its prompt queued: a looping agent waking doesn't take it, it naps.
Given to another agent then: refused, saying who has it, nothing sent, no
issue noted (doom-pbk.55)."
  (agent-workspace-test-loops--with-crew "given"
    (let* ((given (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (ken (agent-workspace-test-loops--create "ken"))
           (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-send ken "hold" :submit t)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ken) 'working))))
      (should (eq (agent-workspace-give-issue ken given "the lexer" "task") 'queued))
      (should (equal (agent-workspace-agent-issue ken) given))
      (let ((issue (let ((default-directory project))
                     (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" given "--json")
                                             :object-type 'alist :array-type 'list)))))
        (should (equal (alist-get 'status issue) "in_progress"))
        (should (equal (alist-get 'assignee issue) "ken")))
      ;; A looping builder wakes: nothing for it.
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap)
      (agent-workspace-test-loops--changed (agent-workspace-agent-project ada) ada)
      (should (eq (agent-workspace-agent-state ada) 'nap))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-loops--prompts "ada"))
      ;; Given to her too: refused, saying who has it.
      (agent-workspace-loop-set ada nil)
      (should (agent-workspace-test-loops--wait (lambda () (memq (agent-workspace-agent-state ada) '(desk done)))))
      (should (equal (cadr (should-error (agent-workspace-give-issue ada given "the lexer" "task") :type 'user-error))
                     (format "%s not given to ada: issue already claimed by ken" given)))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-loops--prompts "ada"))
      (should (equal (agent-workspace-agent-issue ken) given)))))

(defun agent-workspace-test-loops--stop-turn (agent)
  "AGENT's turn on the issue it holds (the stand-in's) interrupted:
wait for it at rest, its loop with nothing running, nor its look at its
background work: its session ready for another issue."
  (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state agent) 'working))))
  (agent-workspace-interrupt agent)
  (should (agent-workspace-test-loops--wait (lambda () (memq (agent-workspace-agent-state agent) '(desk done)))))
  (agent-workspace-test-loops--quiet agent)
  (should (agent-workspace-test-loops--wait (lambda () (agent-workspace--loop-give-ready-p agent)))))

(ert-deftest agent-workspace-loops/an-issue-you-give-gets-a-fresh-session ()
  "An issue you give an agent whose session had a turn: its session starts
again first, fresh, as its loop's does, the room saying so; a session that
had none is kept. The same issue given back to the session that worked on
it keeps that session, its work there; another issue then, fresh again."
  (agent-workspace-test-loops--with-crew "give-fresh"
    (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (two (agent-workspace-test-loops--issue project "the parser" "build" 1))
           (three (agent-workspace-test-loops--issue project "the docs" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (lexer (format "Work on %s: the lexer" one))
           (parser (format "Work on %s: the parser" two)))
      ;; No turn yet: its session kept.
      (should (eq (agent-workspace-give-issue ada one "the lexer" "task") 'sent))
      (agent-workspace-test-loops--stop-turn ada)
      (should (equal (agent-workspace-test-loops--sessions "ada") (list (list lexer))))
      ;; Its session had a turn: a fresh one.
      (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
      (agent-workspace-test-loops--stop-turn ada)
      (should (equal (agent-workspace-test-loops--sessions "ada") (list (list lexer) (list parser))))
      (should (member (cons "restarted" (concat "started again, fresh: given " two))
                      (agent-workspace-test-loops--room project "ada")))
      ;; Handed back, then given back to her: the session that worked on it.
      (let ((default-directory project))
        (agent-workspace-test-loops--run "bd" "update" two "--status=open" "--assignee="))
      (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
      (agent-workspace-test-loops--stop-turn ada)
      (should (equal (agent-workspace-test-loops--sessions "ada") (list (list lexer) (list parser parser))))
      ;; Another issue: fresh again.
      (should (eq (agent-workspace-give-issue ada three "the docs" "task") 'sent))
      (should (agent-workspace-test-loops--wait
               (lambda () (equal (agent-workspace-test-loops--sessions "ada")
                                 (list (list lexer) (list parser parser)
                                       (list (format "Work on %s: the docs" three))))))))))

(ert-deftest agent-workspace-loops/an-issue-given-while-it-works-waits-for-its-turn ()
  "An issue you give an agent at work, its session to start again: `queued',
its turn not cut; once that turn ends, its session starts again and gets
the issue. Another issue given meanwhile: refused, saying which waits. Its
loop takes no issue meanwhile."
  (agent-workspace-test-loops--with-crew "give-working"
    (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (two (agent-workspace-test-loops--issue project "close: the parser" "build" 2))
           (ada (agent-workspace-test-loops--create "ada"))
           (moves nil)
           (agent-workspace-state-change-functions
            (cons (lambda (agent old new) (when (eq agent ada) (push (cons old new) moves)))
                  agent-workspace-state-change-functions)))
      (agent-workspace-send ada "slow" :submit t)
      (should (agent-workspace-test-loops--wait (lambda () (eq (agent-workspace-agent-state ada) 'working))))
      (agent-workspace-loop-set ada t)
      (should (eq (agent-workspace-give-issue ada one "the lexer" "task") 'queued))
      (should (eq (agent-workspace-agent-state ada) 'working))
      (should (= (length (agent-workspace-test-loops--sessions "ada")) 1))
      (should (equal (cadr (should-error (agent-workspace-give-issue ada two "close: the parser" "task") :type 'user-error))
                     (format "%s not given to ada: it gets %s once its turn ends, given it already" two one)))
      (should (agent-workspace-test-loops--wait
               (lambda () (equal (agent-workspace-test-loops--sessions "ada")
                                 (list (list "slow") (list (format "Work on %s: the lexer" one)))))))
      ;; Its turn ended by itself before its session started again.
      (let ((moves (reverse moves)))
        (should-not (member '(working . waking) moves))
        (should (< (cl-position-if (lambda (move) (eq (car move) 'working)) moves)
                   (cl-position-if (lambda (move) (eq (cdr move) 'waking)) moves))))
      (should-not (agent-workspace--loop-given-id ada))
      (agent-workspace-test-loops--quiet ada)
      (should (equal (agent-workspace-test-loops--status project two) "open")))))

(ert-deftest agent-workspace-loops/an-issue-given-keeps-what-s-typed ()
  "An issue you give an agent whose session would start again, with text
typed at its prompt, not sent: refused, saying why, nothing claimed, its
session and the text kept."
  (agent-workspace-test-loops--with-crew "give-typed"
    (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (buffer (agent-workspace-agent-buffer ada)))
      (agent-workspace-send ada "hello" :submit t)
      (should (agent-workspace-test-loops--wait (lambda () (member "hello" (agent-workspace-test-loops--prompts "ada")))))
      (should (agent-workspace-test-loops--wait (lambda () (memq (agent-workspace-agent-state ada) '(desk done)))))
      (with-current-buffer buffer
        (goto-char (point-max))
        (insert "half a thought"))
      (should (equal (cadr (should-error (agent-workspace-give-issue ada one "the lexer" "task") :type 'user-error))
                     (format "%s not given to ada: its prompt has text typed, not sent, that its fresh session \
would lose: send it or clear it first" one)))
      (should (equal (agent-workspace-test-loops--status project one) "open"))
      (should-not (agent-workspace-agent-issue ada))
      (should (eq (agent-workspace-agent-buffer ada) buffer))
      (should (string-suffix-p "half a thought" (with-current-buffer buffer (buffer-string))))
      (should (equal (agent-workspace-test-loops--sessions "ada") (list (list "hello")))))))

;; Its runs counted; how it fails by $MODE.
(defconst agent-workspace-test-loops--moody-bd
  "#!/bin/sh
n=$(cat \"$0.count\" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > \"$0.count\"
case \"$MODE:$n\" in
  silent-then-claimed:1) exit 1;;
  silent-then-claimed:*) echo \"Error updating $2: issue already claimed by ken\" >&2; exit 1;;
  locked-twice:1|locked-twice:2) echo \"Error: database is locked\" >&2; exit 1;;
  locked-twice:*) exit 0;;
  silent:*) exit 1;;
  claimed:*) echo \"Error updating $2: issue already claimed by ken\" >&2; exit 1;;
  condition:*) exit 13;;
  warned:*) echo \"warning: before\" >&2; echo '[{\"id\":\"demo-1\"}]'; echo \"warning: after\" >&2; exit 0;;
esac
"
  "A stand-in bd failing as $MODE says, its runs counted in bd.count.")

(ert-deftest agent-workspace-loops/bd-run-again-when-it-fails-for-a-moment ()
  "A claim bd fails for a moment (its database locked by another bd, or
nothing said, as once on a busy machine: \"bd failed\"): run again, three
times at most; its answer then is the claim's. Exit status 13 (an --if-
condition not met) is an answer: not run again."
  (let* ((project (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "bd-again-") t)))
         (bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "moody-bd-") t)))
         (bd (expand-file-name "bd" bin))
         (exec-path (cons bin exec-path))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :project project)))
    (make-directory (expand-file-name ".beads" project))
    (with-temp-file bd (insert agent-workspace-test-loops--moody-bd))
    (set-file-modes bd #o755)
    (cl-flet ((run (mode thunk)
                (delete-file (concat bd ".count"))
                (let ((process-environment (append (list (concat "MODE=" mode)
                                                         (concat "PATH=" bin path-separator (getenv "PATH")))
                                                   process-environment)))
                  (list (funcall thunk)
                        (string-to-number (with-temp-buffer (insert-file-contents (concat bd ".count"))
                                                            (buffer-string)))))))
      (should (equal (run "silent-then-claimed" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '("issue already claimed by ken" 2)))
      (should (equal (run "locked-twice" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '(nil 3)))
      (should (equal (run "silent" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                     '("bd failed" 3)))
      (should (equal (run "condition" (lambda () (agent-workspace--bd-now project "ada" '("update" "demo-1" "--if-assignee=ada"))))
                     '((13 . "") 1)))
      ;; Its warnings not in its JSON (doom-pbk.171).
      (should (equal (run "warned" (lambda () (agent-workspace--bd-now project "ada" '("list" "--json"))))
                     '((0 . "[{\"id\":\"demo-1\"}]\n") 1)))
      ;; Emacs busy (reading nothing) as bd answers and exits: its answer
      ;; still read, not taken for nothing said and run again.
      (let ((busy (lambda (make &rest args)
                    (prog1 (apply make args)
                      (let ((end (+ (float-time) 0.5)))
                        (while (< (float-time) end)))))))
        (advice-add 'make-process :around busy)
        (unwind-protect
            ;; Its exit seen at once, not at the deadline: its errors' pipe
            ;; read as it's waited for (doom-pbk.184: 10 s, each claim).
            (let ((start (float-time)))
              (should (equal (run "claimed" (lambda () (agent-workspace--bd-claim ada "demo-1")))
                             '("issue already claimed by ken" 1)))
              (should (< (- (float-time) start) (/ agent-workspace-claim-timeout 2.0))))
          (advice-remove 'make-process busy))))))

;; The stand-in bd, slow as $SLOW says: `backup', a claim written, then bd
;; backing its database up before it exits, unless BD_BACKUP_ENABLED is
;; false; `after', a claim written, then bd not exiting; `before', bd not
;; exiting before its claim's write; `unknown', a claim written, then neither
;; it nor a show exiting. Each `sleep' exec'd: stopped with its bd.
(defconst agent-workspace-test-loops--slow-bd
  "#!/bin/sh
case \"$SLOW:$*\" in
  before:*--claim*) exec sleep 5;;
  backup:*--claim*) perl %s \"$@\"; status=$?; [ \"$BD_BACKUP_ENABLED\" = false ] && exit $status; exec sleep 5;;
  after:*--claim*|unknown:*--claim*) perl %s \"$@\"; exec sleep 5;;
  unknown:show*) exec sleep 5;;
esac
exec perl %s \"$@\"
"
  "A stand-in bd slow as $SLOW says, the stand-in's path `format'ted in thrice.")

(defvar agent-workspace-test-loops--slow-bd-bin nil
  "A folder with the slow stand-in bd as bd, made once a run.")

(defun agent-workspace-test-loops--slow-bd-bin ()
  "A folder whose bd is the slow stand-in bd: its folder's name."
  (or agent-workspace-test-loops--slow-bd-bin
      (let ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "slow-bd-") t)))
            (stand-in (shell-quote-argument agent-workspace-test-stand-in-bd)))
        (with-temp-file (expand-file-name "bd" bin)
          (insert (format agent-workspace-test-loops--slow-bd stand-in stand-in stand-in)))
        (set-file-modes (expand-file-name "bd" bin) #o755)
        (setq agent-workspace-test-loops--slow-bd-bin bin))))

(defmacro agent-workspace-test-loops--slow (slow &rest body)
  "BODY with bd the stand-in slow as SLOW says (a string, see
`agent-workspace-test-loops--slow-bd'), a claim's time 1 s."
  (declare (indent 1))
  `(let ((exec-path (cons (agent-workspace-test-loops--slow-bd-bin) exec-path))
         (process-environment (append (list (concat "PATH=" (agent-workspace-test-loops--slow-bd-bin)
                                                    path-separator (getenv "PATH"))
                                            (concat "SLOW=" ,slow))
                                      process-environment))
         (agent-workspace-claim-timeout 1))
     ,@body))

(defun agent-workspace-test-loops--holder (project id)
  "Issue ID of PROJECT: its status and assignee, (STATUS . ASSIGNEE)."
  (let* ((default-directory project)
         (issue (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                        :object-type 'alist :array-type 'list :null-object nil))))
    (cons (alist-get 'status issue) (alist-get 'assignee issue))))

(ert-deftest agent-workspace-loops/a-claim-is-made-without-bd-s-backup ()
  "A claim bd writes, then backs its database up before it exits (bd's
backup after a write, every 15 minutes: 10 s and more for a crew's): made
without it (BD_BACKUP_ENABLED false), claimed at once, not waited for past
its write."
  (agent-workspace-test-loops--with-crew "claim-no-backup"
    (let ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
          (ada (agent-workspace--make-agent :name "ada" :role "builder" :project project)))
      (agent-workspace-test-loops--slow "backup"
        (let ((start (float-time)))
          (should-not (agent-workspace--bd-claim ada one))
          (should (< (- (float-time) start) (/ agent-workspace-claim-timeout 2.0)))))
      (should (equal (agent-workspace-test-loops--holder project one) '("in_progress" . "ada"))))))

(ert-deftest agent-workspace-loops/a-claim-bd-is-slow-to-end-gives-on ()
  "An issue you give whose claim bd writes, then doesn't end in
`agent-workspace-claim-timeout' (stopped): bd asked, it's claimed for the
agent: given in full, its branch opened, its prompt sent."
  (agent-workspace-test-loops--with-crew "claim-slow-to-end"
    (let ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
          (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-test-loops--slow "after"
        (should (eq (agent-workspace-give-issue ada one "the lexer" "task") 'sent)))
      (should (equal (agent-workspace-test-loops--holder project one) '("in_progress" . "ada")))
      (should (equal (agent-workspace-agent-issue ada) one))
      (should (equal (let ((default-directory (agent-workspace-agent-worktree ada)))
                       (string-trim (agent-workspace-test-loops--run "git" "branch" "--show-current")))
                     (agent-workspace-issue-branch one "task" "the lexer")))
      (should (agent-workspace-test-loops--wait
               (lambda () (member (format "Work on %s: the lexer" one) (agent-workspace-test-loops--prompts "ada"))))))))

(ert-deftest agent-workspace-loops/a-claim-bd-never-made-gives-nothing ()
  "An issue you give whose claim bd doesn't make in time (stopped before
its write): bd asked, it's not the agent's: refused, saying so, the issue
as it was, open and nobody's; nothing noted, nothing sent."
  (agent-workspace-test-loops--with-crew "claim-never-made"
    (let ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
          (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-test-loops--slow "before"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada one "the lexer" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, and hadn't claimed it" one))))
      (should (equal (agent-workspace-test-loops--holder project one) '("open")))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-loops--prompts "ada")))))

(ert-deftest agent-workspace-loops/a-claim-bd-never-answers-is-given-back ()
  "An issue you give whose claim bd writes, then answers neither it nor
the look after (both stopped): refused, saying so, its claim given back
as bd answers again, open and nobody's. An issue the agent held already
\(given it before): refused the same, still the agent's."
  (agent-workspace-test-loops--with-crew "claim-never-answers"
    (let ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
          (two (agent-workspace-test-loops--issue project "the parser" "build" 1))
          (ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-test-loops--slow "unknown"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada one "the lexer" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, nor to a look after: \
its claim given back, if it made one" one))))
      (should (agent-workspace-test-loops--wait
               (lambda () (equal (agent-workspace-test-loops--holder project one) '("open"))) 20))
      (should-not (agent-workspace-agent-issue ada))
      (should-not (agent-workspace-test-loops--prompts "ada"))
      ;; Held already: still hers.
      (should (eq (agent-workspace-give-issue ada two "the parser" "task") 'sent))
      (agent-workspace-test-loops--stop-turn ada)
      (agent-workspace-test-loops--slow "unknown"
        (should (equal (cadr (should-error (agent-workspace-give-issue ada two "the parser" "task") :type 'user-error))
                       (format "%s not given to ada: bd didn't answer in 1s, nor to a look after: still ada's" two))))
      (agent-workspace-test-loops--sleep 1)
      (should (equal (agent-workspace-test-loops--holder project two) '("in_progress" . "ada")))
      (should (equal (agent-workspace-agent-issue ada) two)))))

(ert-deftest agent-workspace-loops/killed-it-gives-its-issue-back ()
  "K on an agent with the issue you gave it in progress, its: open again,
unassigned, in bd, given back as the agent; bd failing: said in the room,
in bd's words (doom-pbk.36), and given back once it no longer does."
  (agent-workspace-test-loops--with-crew "give-back"
    (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (two (agent-workspace-test-loops--issue project "the parser" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (ken (agent-workspace-test-loops--create "ken"))
           (show (lambda (id)
                   (let ((default-directory project))
                     (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                             :object-type 'alist :array-type 'list))))))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (should (equal (alist-get 'assignee (funcall show one)) "ada"))
      (agent-workspace-kill ada)
      (should (agent-workspace-test-loops--wait (lambda () (equal (alist-get 'status (funcall show one)) "open"))))
      (should-not (alist-get 'assignee (funcall show one)))
      ;; bd refusing: said.
      (agent-workspace-give-issue ken two "the parser" "task")
      (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "refusing-bd-") t)))
             (real (executable-find "bd"))
             (exec-path (cons bin exec-path))
             (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment)))
        (with-temp-file (expand-file-name "bd" bin)
          (insert "#!/bin/sh\ncase \"$*\" in *--if-assignee*) echo \"Error updating $2: the database is locked\" >&2; exit 1;; esac\nexec "
                  (shell-quote-argument real) " \"$@\"\n"))
        (set-file-modes (expand-file-name "bd" bin) #o755)
        (agent-workspace-kill ken)
        (should (agent-workspace-test-loops--wait
                 (lambda () (member (cons "note" (format "couldn't give %s back, tries again every 0.2s: the database is locked"
                                                         two))
                                    (agent-workspace-test-loops--room project "ken")))
                 20)))
      (should (agent-workspace-test-loops--wait (lambda () (equal (alist-get 'status (funcall show two)) "open")) 20))
      (should-not (alist-get 'assignee (funcall show two))))))

(ert-deftest agent-workspace-loops/forgotten-it-gives-its-issue-back ()
  "X (forgotten) on an agent with the issue you gave it in progress, its:
open again, unassigned, as K does (doom-pbk.111)."
  (agent-workspace-test-loops--with-crew "forget-give-back"
    (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1))
           (ada (agent-workspace-test-loops--create "ada"))
           (show (lambda (id)
                   (let ((default-directory project))
                     (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                             :object-type 'alist :array-type 'list))))))
      (agent-workspace-give-issue ada one "the lexer" "task")
      (should (equal (alist-get 'assignee (funcall show one)) "ada"))
      (agent-workspace-forget ada 'keep)
      (should-not (agent-workspace-agents project))
      (should (agent-workspace-test-loops--wait (lambda () (equal (alist-get 'status (funcall show one)) "open"))))
      (should-not (alist-get 'assignee (funcall show one))))))

;; ====== MERGED, ITS ISSUE CLOSED ======

(defmacro agent-workspace-test-loops--git-user (&rest body)
  "BODY, git's commits and merges made as a test user (no ~/.gitconfig)."
  (declare (indent 0))
  `(let ((process-environment (append '("GIT_AUTHOR_NAME=T" "GIT_AUTHOR_EMAIL=t@t"
                                        "GIT_COMMITTER_NAME=T" "GIT_COMMITTER_EMAIL=t@t")
                                      process-environment)))
     ,@body))

(defun agent-workspace-test-loops--worked (agent file)
  "AGENT's worktree with FILE committed on its branch: its branch."
  (let ((default-directory (agent-workspace-agent-worktree agent)))
    (write-region "done\n" nil file)
    (agent-workspace-test-loops--run "git" "add" file)
    (agent-workspace-test-loops--run "git" "commit" "-q" "-m" (concat "ada's " file))
    (string-trim (agent-workspace-test-loops--run "git" "branch" "--show-current"))))

(ert-deftest agent-workspace-loops/merging-closes-the-issue ()
  "M on an issue's branch merges it and closes the issue, its reason naming
the branch, the room saying so; a forgotten agent's kept branch too. Not:
a branch of no issue, an issue closed already, with
`agent-workspace-close-on-merge' nil, a merge stopped on conflicts
\(doom-pbk.116)."
  (agent-workspace-test-loops--with-crew "merge-closes"
    (agent-workspace-test-loops--git-user
      (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1 "bug"))
             (two (agent-workspace-test-loops--issue project "the parser" "build" 1))
             (three (agent-workspace-test-loops--issue project "the docs" "build" 1))
             (ada (agent-workspace-test-loops--create "ada"))
             (reason (lambda (id)
                       (let ((default-directory project))
                         (alist-get 'close_reason (car (json-parse-string (agent-workspace-test-loops--run "bd" "show" id "--json")
                                                                          :object-type 'alist :array-type 'list)))))))
        ;; An issue's branch: merged, closed.
        (agent-workspace-give-issue ada one "the lexer" "bug")
        (let ((branch (agent-workspace-test-loops--worked ada "lexer")))
          (should (string-prefix-p (concat "fix/" one) branch))
          (should (agent-workspace-merge ada))
          (should (equal (agent-workspace-test-loops--status project one) "closed"))
          (should (equal (funcall reason one) (format "Merged %s into main" branch)))
          (should (member (cons "note" (format "merged %s into main: %s closed" branch one))
                          (agent-workspace-test-loops--room project "ada"))))
        ;; Off: merged, not closed.
        (let ((ken (agent-workspace-test-loops--create "ken")))
          (agent-workspace-give-issue ken two "the parser" "task")
          (agent-workspace-test-loops--worked ken "parser")
          (let ((agent-workspace-close-on-merge nil))
            (should (agent-workspace-merge ken))))
        (should (equal (agent-workspace-test-loops--status project two) "in_progress"))
        ;; Closed already: nothing more.
        (let* ((liz (agent-workspace-test-loops--create "liz"))
               (branch (progn (agent-workspace-give-issue liz three "the docs" "task")
                              (agent-workspace-test-loops--worked liz "docs"))))
          (let ((default-directory project))
            (agent-workspace-test-loops--run "bd" "close" three "--force" "--reason" "by hand"))
          (should (agent-workspace-merge liz))
          (should (equal (funcall reason three) "by hand"))
          (should-not (agent-workspace--branch-issue project "fix-the-parser"))
          (should-not (agent-workspace--branch-issue project "agent/ada"))
          (should (equal (car (agent-workspace--branch-issue project branch)) three)))))))

(ert-deftest agent-workspace-loops/a-kept-branch-merged-closes-its-issue ()
  "A forgotten agent's branch merged (the branches view's M) closes its issue;
a merge stopped on conflicts closes nothing."
  (agent-workspace-test-loops--with-crew "merge-kept"
    (agent-workspace-test-loops--git-user
      (let* ((one (agent-workspace-test-loops--issue project "the lexer" "build" 1 "bug"))
             (two (agent-workspace-test-loops--issue project "the parser" "build" 1 "bug"))
             (ada (agent-workspace-test-loops--create "ada"))
             (ken (agent-workspace-test-loops--create "ken")))
        (agent-workspace-give-issue ada one "the lexer" "bug")
        (let ((branch (agent-workspace-test-loops--worked ada "lexer")))
          (agent-workspace-forget ada 'keep)
          (should (agent-workspace-merge-kept project branch))
          (should (equal (agent-workspace-test-loops--status project one) "closed")))
        ;; Conflicts: README changed on both sides.
        (agent-workspace-give-issue ken two "the parser" "bug")
        (let ((default-directory (agent-workspace-agent-worktree ken)))
          (write-region "ken's\n" nil "README")
          (agent-workspace-test-loops--run "git" "commit" "-q" "-am" "ken's README"))
        (let ((default-directory project))
          (write-region "yours\n" nil "README")
          (agent-workspace-test-loops--run "git" "commit" "-q" "-am" "your README"))
        (should-not (agent-workspace-merge ken))
        (let ((default-directory project))
          (agent-workspace-test-loops--run "git" "merge" "--abort"))
        (should (equal (agent-workspace-test-loops--status project two) "in_progress"))))))

;; ====== THE SAVED CREW ======

(ert-deftest agent-workspace-loops/reopening-never-starts-one ()
  "With `agent-workspace-loop' nil (as before doom-pbk.137): its loop in
crew.json; the crew started again from it brings it back asleep, still
looping, its session not started, no issue taken; woken, it takes one."
  (agent-workspace-test-loops--with-crew "reopen"
    (let ((ada (agent-workspace-test-loops--create "ada")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-test-loops--all-in (list ada) 'nap)
      (agent-workspace-crew-save project)
      (should (equal (car (plist-get (car (agent-workspace-crew-read project)) :agents))
                     '(:name "ada" :role "builder" :colour "blue" :loop t :kind mock)))
      (agent-workspace-close project))
    (let ((one (agent-workspace-test-loops--issue project "close: one" "build" 2)))
      (should (agent-workspace--crew-start project))
      (let ((ada (agent-workspace-agent "ada" project)))
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (should (agent-workspace-agent-loop ada))
        (agent-workspace-test-loops--changed (agent-workspace-agent-project ada) ada)
        (should-not (agent-workspace-agent-buffer ada))
        (should (eq (agent-workspace-agent-state ada) 'asleep))
        (should (equal (agent-workspace-test-loops--status project one) "open"))
        ;; Asleep, looping: both in crew.json.
        (let ((entry (car (plist-get (json-parse-string (agent-workspace-crew-text project) :object-type 'plist
                                                        :array-type 'list)
                                     :agents))))
          (should (eq (plist-get entry :asleep) t))
          (should (eq (plist-get entry :loop) t)))
        ;; Woken: it loops.
        (agent-workspace-wake ada)
        (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))))))

(ert-deftest agent-workspace-loops/reopening-brings-them-back-awake ()
  "By default (`agent-workspace-loop' t): the crew started again from
crew.json brings a looping agent back awake, and it takes the next ready
issue; one you put to sleep stays asleep, still looping (doom-pbk.137)."
  (agent-workspace-test-loops--with-crew "reopen-awake"
    (let ((ada (agent-workspace-test-loops--create "ada"))
          (ken (agent-workspace-test-loops--create "ken")))
      (agent-workspace-loop-set ada t)
      (agent-workspace-loop-set ken t)
      (agent-workspace-test-loops--all-in (list ada ken) 'nap)
      (agent-workspace-sleep ken)
      (agent-workspace-crew-save project)
      (should (equal (mapcar (lambda (entry) (list (plist-get entry :name) (plist-get entry :loop)
                                                   (plist-get entry :asleep)))
                             (plist-get (car (agent-workspace-crew-read project)) :agents))
                     '(("ada" t nil) ("ken" t t))))
      (agent-workspace-close project))
    (let ((agent-workspace-loop t)
          (one (agent-workspace-test-loops--issue project "close: one" "build" 2)))
      (should (agent-workspace--crew-start project))
      (let ((ada (agent-workspace-agent "ada" project))
            (ken (agent-workspace-agent "ken" project)))
        (should (agent-workspace-agent-loop ada))
        (should-not (eq (agent-workspace-agent-state ada) 'asleep))
        ;; Awake, it takes the ready issue by itself.
        (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))
        (should (member (cons "issue" (format "took %s: close: one" one)) (agent-workspace-test-loops--room project "ada")))
        (agent-workspace-test-loops--all-in (list ada) 'nap)
        ;; Put to sleep by you: asleep, still looping, nothing taken.
        (should (eq (agent-workspace-agent-state ken) 'asleep))
        (should (agent-workspace-agent-loop ken))
        (should-not (agent-workspace-agent-buffer ken))
        (should-not (member (format "Work on %s: close: one" one) (agent-workspace-test-loops--prompts "ken")))))))

(ert-deftest agent-workspace-loops/a-new-agent-loops-from-the-start ()
  "By default (`agent-workspace-loop' t): a new builder or reviewer
loops from the start (said in the room after it joined; crew.json keeps it)
and takes its ready issue by itself; a scribe doesn't (its role has no
labels), nor an agent of a project without Beads; nil, none does
\(doom-pbk.137)."
  (agent-workspace-test-loops--with-crew "from-the-start"
    (let* ((agent-workspace-loop t)
           (one (agent-workspace-test-loops--issue project "close: one" "build" 2))
           (ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock))
           (rex (agent-workspace-create :role "reviewer" :name "rex" :kind 'mock))
           (sam (agent-workspace-create :role "scribe" :name "sam" :kind 'mock)))
      (should (equal (mapcar #'agent-workspace-agent-loop (list ada rex sam)) '(t t nil)))
      (should (agent-workspace-test-loops--wait (lambda () (equal (agent-workspace-test-loops--status project one) "closed"))))
      (agent-workspace-test-loops--all-in (list ada rex) 'nap)
      (should (eq (agent-workspace-agent-state sam) 'desk))
      (should-not (agent-workspace-test-loops--prompts "sam"))
      ;; Said after it joined.
      (let ((room (agent-workspace-test-loops--room project "ada")))
        (should (equal (car (car room)) "joined"))
        (should (equal (cadr room) '("note" . "↻ loops: once free, takes the next ready build issue"))))
      (should-not (seq-find (lambda (entry) (string-search "loops" (cdr entry))) (agent-workspace-test-loops--room project "sam")))
      (agent-workspace-crew-save project)
      (should (equal (sort (mapcar (lambda (entry) (list (plist-get entry :name) (plist-get entry :loop)))
                                   (plist-get (car (agent-workspace-crew-read project)) :agents))
                           (lambda (a b) (string< (car a) (car b))))
                     '(("ada" t) ("rex" t) ("sam" nil)))))
    ;; With it nil: a new builder doesn't loop.
    (let* ((agent-workspace-loop nil)
           (ken (agent-workspace-create :role "builder" :name "ken" :kind 'mock)))
      (should-not (agent-workspace-agent-loop ken))))
  ;; A project without Beads: none loops, nothing said.
  (agent-workspace-test-with-reset
    (let* ((agent-workspace-loop t)
           (agent-workspace--crews (make-hash-table :test #'equal))
           (project (agent-workspace-test-loops--project "from-the-start-no-beads" 'none))
           (ada (agent-workspace--make-agent :name "ada" :role "builder" :state 'waking :project project)))
      (puthash project (list ada) agent-workspace--crews)
      (agent-workspace--loop-created-h ada 'created)
      (should-not (agent-workspace-agent-loop ada)))))

;; ====== THE APP'S ISSUE LIST ======

(ert-deftest agent-workspace-loops/one-watch-for-the-app-and-the-loops ()
  "A project's .beads watched while its app is open or an agent of it loops,
one watch for both; its look every few minutes only while one loops; not
watched once neither, its look cancelled."
  (let* ((agent-workspace--loop-watches (make-hash-table :test #'equal))
         (agent-workspace-loop-check 5)
         (root (agent-workspace--root agent-workspace-test-tmp))
         (looping nil)
         (open nil)
         (notified 0)
         (watch (lambda () (gethash root agent-workspace--loop-watches))))
    (cl-letf (((symbol-function 'agent-workspace-agents) (lambda (_project) (list 'ada)))
              ((symbol-function 'agent-workspace--loop-active-p) (lambda (_agent) looping))
              ((symbol-function 'agent-workspace--app) (lambda (_project) open))
              ((symbol-function 'agent-workspace--loop-notify) (lambda (&rest _) (cl-incf notified))))
      (agent-workspace--loop-watch-update root)
      (should-not (funcall watch))
      ;; The app open: watched, no look.
      (setq open t)
      (agent-workspace--loop-watch-update root)
      (should (funcall watch))
      (should-not (plist-get (funcall watch) :timer))
      (should (= notified 1))
      ;; An agent looping too: the same watch, its look every few minutes.
      (setq looping t)
      (agent-workspace--loop-watch-update root)
      (let ((timer (plist-get (funcall watch) :timer)))
        (should (timerp timer))
        (should (= notified 1))
        ;; The app closed: still watched, for the loop.
        (setq open nil)
        (agent-workspace--loop-watch-update root)
        (should (eq (plist-get (funcall watch) :timer) timer))
        ;; Its loop off, the app open again: watched, no look.
        (setq open t looping nil)
        (agent-workspace--loop-watch-update root)
        (should (funcall watch))
        (should-not (plist-get (funcall watch) :timer))
        (should-not (memq timer timer-list))
        ;; Neither: not watched.
        (setq open nil)
        (agent-workspace--loop-watch-update root)
        (should-not (funcall watch))
        (should (= notified 1))))))

(ert-deftest agent-workspace-loops/a-watch-s-descriptor-reused ()
  "Two projects' last-touched replaced, their watches ended: one's new watch
given the other's old descriptor, each still watches its own file."
  (agent-workspace-test-with-watches
    (let* ((agent-workspace--loop-watches (make-hash-table :test #'equal))
           (open t)
           (roots (mapcar (lambda (name)
                            (agent-workspace--root
                             (file-name-directory (agent-workspace-test-tmp-file (concat name "/project")))))
                          '("beads-reused" "beads-reused-2")))
           (files (mapcar (lambda (root) (expand-file-name ".beads/last-touched" root)) roots))
           (watches (lambda (file) (agent-workspace-test-watches live file))))
      (dolist (file files)
        (make-directory (file-name-directory file) t)
        (write-region "" nil file nil 'silent))
      (cl-letf (((symbol-function 'agent-workspace--app) (lambda (_project) open))
                ((symbol-function 'agent-workspace--issues-refresh-soon) #'ignore))
        (unwind-protect
            (progn
              (mapc #'agent-workspace--loop-watch-update roots)
              ;; The second's first: its new watch is given the first one's
              ;; descriptor, the lowest.
              (let ((ended (seq-mapcat watches (reverse files))))
                (should (= (length ended) 2))
                (should (> (car (nth 0 ended)) (car (nth 1 ended))))
                (agent-workspace-test-watches-tell ended 'deleted)
                (setq live (seq-difference live ended))
                (agent-workspace-test-watches-tell ended 'stopped))
              (agent-workspace-test-due-timers)
              (dolist (file files)
                (should (= (length (funcall watches file)) 1))))
          (setq open nil)
          (mapc #'agent-workspace--loop-watch-update roots))
        (should-not live)))))

(ert-deftest agent-workspace-loops/the-app-s-list-follows-beads ()
  "The app open, no agent looping: its .beads watched; an issue filed from a
shell (the watch's callback, called) in its issue list a moment later, no
gr, no agent's turn; a burst of changes, one fetch; an agent's bd command
in the burst, one fetch, noted as that agent's.  The app closed (its crew
empty): not watched, its file watches removed."
  (agent-workspace-test-loops--with-crew "app-list"
    (agent-workspace-test-frame-size 220 40)
    (let* ((agent-workspace--apps (make-hash-table :test #'equal))
           ;; Its debounce, as it is: what's tested.
           (agent-workspace--loop-debounce 1.0)
           (agent-workspace-minimap nil)
           (root (agent-workspace--root project))
           (made nil)
           (removed nil)
           (fetches nil)
           (refresh (symbol-function 'agent-workspace--issues-refresh))
           (data (lambda (key) (plist-get (buffer-local-value 'agent-workspace--issues-data
                                                              (agent-workspace--issues-buffer project))
                                          key)))
           (ids (lambda () (mapcar (lambda (issue) (plist-get issue :id)) (funcall data :issues)))))
      (cl-letf (((symbol-function 'file-notify-add-watch)
                 (lambda (file &rest _) (push file made) (length made)))
                ((symbol-function 'file-notify-valid-p) (lambda (descriptor) (not (memql descriptor removed))))
                ((symbol-function 'file-notify-rm-watch) (lambda (descriptor) (push descriptor removed)))
                ((symbol-function 'agent-workspace--issues-refresh)
                 (lambda (project)
                   (push (buffer-local-value 'agent-workspace--issues-actor (agent-workspace--issues-buffer project))
                         fetches)
                   (funcall refresh project))))
        (unwind-protect
            (progn
              (agent-workspace-open t)
              (should (gethash root agent-workspace--loop-watches))
              (should (member ".beads" (mapcar #'file-name-nondirectory made)))
              ;; Its first fetch, as it opened: no issue yet.
              (should (agent-workspace-test-loops--wait
                       (lambda () (let ((buffer (agent-workspace--issues-buffer project)))
                                    (and (buffer-local-value 'agent-workspace--issues-data buffer)
                                         (not (buffer-local-value 'agent-workspace--issues-pending buffer)))))
                       20))
              (should-not (funcall data :error))
              (should-not (funcall ids))
              ;; Filed from a shell, a burst of changes: fetched once, after
              ;; the watch's debounce.
              (setq fetches nil)
              (let ((id (agent-workspace-test-loops--issue project "filed from a shell" "build" 2)))
                (dotimes (_ 3) (agent-workspace--loop-changed root))
                (agent-workspace-test-loops--sleep 0.5)
                (should-not fetches)
                (should (agent-workspace-test-loops--wait (lambda () (member id (funcall ids))) 20))
                (agent-workspace-test-loops--sleep 1.5)
                (should (equal fetches '(nil))))
              ;; An agent's bd command in the burst: one fetch, its.
              (setq fetches nil)
              (agent-workspace--loop-changed root)
              (agent-workspace--issues-refresh-soon project "ada")
              (agent-workspace--loop-changed root)
              (should (agent-workspace-test-loops--wait (lambda () fetches) 5))
              (agent-workspace-test-loops--sleep 1.5)
              (should (equal fetches '("ada"))))
          (agent-workspace--close-app project))
        (should-not (gethash root agent-workspace--loop-watches))
        (should made)
        (should (seq-set-equal-p removed (number-sequence 1 (length made))))))))

;; ====== ITS ISSUE'S FLOW, AS ITS SESSION STARTS ======

(defun agent-workspace-test-loops--told (agent)
  "What AGENT's session was told as it started."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (map-nested-elt agent-shell--state '(:agent-config :agent-workspace-context))))

(defun agent-workspace-test-loops--bd (actor &rest args)
  "Bd run with ARGS as ACTOR, in `default-directory'."
  (let ((process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
    (apply #'agent-workspace-test-loops--run "bd" args)))

(defun agent-workspace-test-loops--reviewer ()
  "Ada, a reviewer (the stand-in), at the desk."
  (let ((ada (agent-workspace-create :role "reviewer" :name "ada" :kind 'mock)))
    (agent-workspace-test-loops--all-in (list ada) 'desk 20)
    ada))

(defun agent-workspace-test-loops--again (agent how)
  "AGENT's session started again, HOW: `restart', or `sleep' and woken.
What it's told; no turn started by it."
  (let ((prompts (length (agent-workspace-test-loops--prompts (agent-workspace-agent-name agent)))))
    (if (eq how 'restart)
        (agent-workspace-restart agent)
      (agent-workspace-sleep agent)
      (agent-workspace-wake agent))
    (agent-workspace-test-loops--all-in (list agent) 'desk 20)
    (agent-workspace-test-loops--sleep 0.3)
    (should (eq (agent-workspace-agent-state agent) 'desk))
    (should (= (length (agent-workspace-test-loops--prompts (agent-workspace-agent-name agent))) prompts))
    (agent-workspace-test-loops--told agent)))

(ert-deftest agent-workspace-loops/started-again-told-its-issue-s-step ()
  "Started again (r), or put to sleep and woken, holding an issue at the
user's approval: told that step and where each outcome leads, by its labels
now, no turn started. Its flow not to be followed: told to ask the user."
  (agent-workspace-test-loops--with-crew "flow-again"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let ((id (agent-workspace-test-loops--issue project "Lexer" "flow:ticket,review,step:review" 2))
            (ada (agent-workspace-test-loops--reviewer)))
        (should-not (string-search "You hold the issue" (agent-workspace-test-loops--told ada)))
        (agent-workspace-give-issue ada id "Lexer" "task")
        ;; The stand-in works on it until it's stopped.
        (should (agent-workspace-test-loops--wait (lambda () (agent-workspace-test-loops--prompts "ada")) 20))
        (agent-workspace-test-loops--bd "ada" "update" id "--remove-label" "step:review" "--add-label" "step:approve")
        (dolist (how '(restart sleep))
          (let ((told (agent-workspace-test-loops--again ada how)))
            (should (string-search (format "You hold the issue %s (Lexer) already" id) told))
            (should (string-search "It's in the flow ticket, at its step approve" told))
            (should (string-search "\n\napprove, the user's step: ask them which outcome it is" told))
            (should (string-search (format "- approved: on to publish, yours too, you keep the issue: bd update %s" id)
                                   told))
            (should (string-search "- changes: back to build, " told))))
        (agent-workspace-test-loops--bd "ada" "update" id "--remove-label" "step:approve" "--add-label" "step:aprove")
        (dolist (how '(restart sleep))
          (let ((told (agent-workspace-test-loops--again ada how)))
            (should (string-search "Its flow can't be followed: step:aprove: no such step in ticket" told))
            (should (string-search "Until they answer, merge nothing" told))))))))

(ert-deftest agent-workspace-loops/started-again-with-no-flow-s-issue ()
  "Started again with no issue, one in no flow, or one no longer its:
told what an agent with none is."
  (agent-workspace-test-loops--with-crew "flow-none"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let* ((plain (agent-workspace-test-loops--issue project "Plain" "review" 2))
             (flow (agent-workspace-test-loops--issue project "Lexer" "flow:ticket,review,step:review" 2))
             (ada (agent-workspace-test-loops--reviewer))
             (none (agent-workspace-test-loops--told ada)))
        (should (equal (agent-workspace-test-loops--again ada 'restart) none))
        (agent-workspace-test-loops--bd "ada" "update" plain "--claim")
        (agent-workspace--note-issue ada plain "Plain")
        (should (equal (agent-workspace-test-loops--again ada 'restart) none))
        ;; Handed on, the crew's list not fetched since.
        (agent-workspace-test-loops--bd "ken" "update" flow "--claim")
        (agent-workspace--note-issue ada flow "Lexer")
        (should (equal (agent-workspace-test-loops--again ada 'restart) none))))))

(ert-deftest agent-workspace-loops/its-step-told-once ()
  "An issue given to a session started fresh for it, taken by a loop, or the
one an agent's made for: its step in the message that gives it, not as the
session starts too. Made for one with a prompt of its own: as it starts."
  (agent-workspace-test-loops--with-crew "flow-once"
    (agent-workspace-test-flows agent-workspace-test-flows--data
      (let* ((ids (mapcar (lambda (title) (agent-workspace-test-loops--issue project title "flow:ticket,build" 2))
                          '("close: one" "close: two" "close: three" "close: four")))
             (once (lambda (agent id)
                     (should (equal (agent-workspace-test-loops--closed project id) "closed"))
                     (agent-workspace-test-loops--wait
                      (lambda () (memq (agent-workspace-agent-state agent) '(done desk nap))) 20)
                     (should-not (string-search "You hold the issue" (agent-workspace-test-loops--told agent)))
                     (should (seq-find (lambda (prompt) (and (string-prefix-p (format "Work on %s: " id) prompt)
                                                             (string-search "\n\nbuild, your step now:" prompt)))
                                       (agent-workspace-test-loops--prompts (agent-workspace-agent-name agent))))))
             (ken (agent-workspace-create :role "builder" :name "ken" :kind 'mock
                                          :issue (car ids) :issue-title "close: one")))
        (funcall once ken (car ids))
        ;; Its session had a turn: fresh for the next.
        (agent-workspace-give-issue ken (cadr ids) "close: two" "task")
        (funcall once ken (cadr ids))
        (should (= (length (agent-workspace-test-loops--sessions "ken")) 2))
        (let ((max (agent-workspace-create :role "builder" :name "max" :kind 'mock :prompt "Look at it"
                                           :issue (nth 3 ids) :issue-title "close: four")))
          (should (string-search (format "You hold the issue %s (close: four) already" (nth 3 ids))
                                 (agent-workspace-test-loops--told max))))
        (agent-workspace-loop-set ken t)
        (funcall once ken (nth 2 ids))
        (should (= (length (agent-workspace-test-loops--sessions "ken")) 3))))))

(provide 'agent-workspace-loops-tests)

;;; agent-workspace-loops-tests.el ends here
