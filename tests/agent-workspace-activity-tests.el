;;; agent-workspace-activity-tests.el --- Tests for Agent workspace: activity  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-activity.el: what each agent did, minute by minute,
;; where it is, the files it changed and those two agents change. agent-shell's
;; events stood in for, then a stand-in agent's real ones
;; (tests/stand-in.el) in a throwaway git repository.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-activity--project ()
  "A git repository with a commit (README, src/a.el): its folder."
  (let ((dir (file-name-as-directory (file-truename (make-temp-file (agent-workspace-test-tmp-file "awa2-") t)))))
    (let ((default-directory dir))
      (make-directory "src" t)
      (write-region "hello\n" nil "README")
      (write-region "(a)\n" nil "src/a.el")
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (call-process "git" nil nil nil "add" ".")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    dir))

(defun agent-workspace-test-activity--agent (project name)
  "An agent NAME of PROJECT's crew, its worktree made (no session)."
  (let ((agent (agent-workspace--make-agent :name name :role "builder" :colour "blue" :state 'desk
                                            :project project)))
    (agent-workspace-worktree-ensure agent)
    (puthash project (append (gethash project agent-workspace--crews) (list agent)) agent-workspace--crews)
    agent))

(defun agent-workspace-test-activity--tool (agent kind &optional path line)
  "AGENT's tool call of KIND (ACP's), at PATH and LINE."
  (agent-workspace--activity-event
   agent `((:event . tool-call-update)
           (:data . ((:tool-call . ((:kind . ,kind)
                                    (:locations . ,(and path (vector `((path . ,path) (line . ,line))))))))))))

;; ====== TESTS ======

(ert-deftest agent-workspace-activity/minute-by-minute ()
  "Its tool calls and raised hands, by minute: what it did, where it is
now; the lane oldest first, 15 minutes, or as many as asked. Kept for the
longest lane, a narrow one's: 27 minutes, then forgotten (doom-pbk.232)."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (now 6000000.0)
         (minute (lambda (n) (+ now (* 60 n)))))
    (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now)))
      (agent-workspace-test-activity--tool ada "read" (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada)) 12)
      (agent-workspace-test-activity--tool ada "search")
      (agent-workspace-test-activity--tool ada "think")
      (setq now (funcall minute 2))
      (agent-workspace-test-activity--tool ada "execute")
      (agent-workspace--activity-event ada '((:event . permission-request)))
      (agent-workspace-test-activity--tool ada "unknown-kind")
      (should (equal (plist-get (agent-workspace-activity ada) :location) '("src/a.el" . 12)))
      (let ((lane (agent-workspace-activity-lane ada)))
        (should (= (length lane) agent-workspace-activity-minutes))
        (should (equal (car (last lane)) '(asked run)))
        (should (equal (nth (- agent-workspace-activity-minutes 3) lane) '(read)))
        (should-not (nth (- agent-workspace-activity-minutes 2) lane)))
      ;; 22 minutes on (minute 24): out of a lane of 15, kept for a narrow
      ;; lane's 27.
      (setq now (funcall minute 22))
      (agent-workspace-test-activity--tool ada "edit" "/elsewhere/b.el" 1)
      (should (= (agent-workspace--activity-kept) 27))
      (should (= (length (plist-get (agent-workspace-activity ada) :minutes)) 3))
      (should-not (seq-some #'identity (butlast (agent-workspace-activity-lane ada))))
      (let ((lane (agent-workspace-activity-lane ada nil 27)))
        (should (= (length lane) 27))
        (should (equal (nth 2 lane) '(read)))
        (should (equal (nth 4 lane) '(asked run)))
        (should (equal (car (last lane)) '(edit))))
      ;; 6 more (minute 30): minutes 0 and 2 past them, forgotten.
      (setq now (funcall minute 6))
      (agent-workspace-test-activity--tool ada "edit" "/elsewhere/b.el" 1)
      (should (= (length (plist-get (agent-workspace-activity ada) :minutes)) 2))
      (should (equal (plist-get (agent-workspace-activity ada) :location) '("/elsewhere/b.el" . 1))))))

(ert-deftest agent-workspace-activity/its-waits-on-its-background-work ()
  "Its waits on its background work after its turn, from its state: each
minute of one a command run in its lane (a minute it read once in too,
both, the command first: as many, run before read), up to now while it
waits; ended, kept until its minutes pass, then forgotten."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (now 6000000.0)
         (minute (lambda (n) (+ now (* 60 n))))
         (tail (lambda (n) (last (agent-workspace-activity-lane ada) n))))
    (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now)))
      (agent-workspace-test-activity--tool ada "read")
      (setq now (+ now 30))
      (agent-workspace--set-state ada 'done)
      (agent-workspace--set-state ada 'waiting)
      (should (equal (funcall tail 2) '(nil (run read))))
      (setq now (funcall minute 2))
      (should (equal (funcall tail 4) '(nil (run read) (run) (run))))
      ;; No longer waiting: its minutes kept, the next none.
      (agent-workspace--set-state ada 'desk)
      (setq now (funcall minute 1))
      (should (equal (funcall tail 5) '(nil (run read) (run) (run) nil)))
      ;; Its minutes passed: forgotten as it waits again.
      (setq now (funcall minute 30))
      (agent-workspace--set-state ada 'waiting)
      (should (= (length (plist-get (agent-workspace-activity ada) :waits)) 1))
      (should (equal (funcall tail 2) '(nil (run)))))))

(ert-deftest agent-workspace-activity/a-command-line-s-words ()
  "A shell command line as its commands' words, quotes and escapes taken
off, redirections from a file, to /dev/null or to a descriptor left out;
nil when it may do what its words don't say."
  (should (equal (agent-workspace--shell-commands "cd src && rg -n 'a | b' \"c\\\"d\" 2>/dev/null | head -5")
                 '(("cd" "src") ("rg" "-n" "a | b" "c\"d") ("head" "-5"))))
  (should (equal (agent-workspace--shell-commands "cat < a.el 2>&1; echo a\\;b # > c\nwc -l a.el")
                 '(("cat") ("echo" "a;b") ("wc" "-l" "a.el"))))
  (should (equal (agent-workspace--shell-commands "grep -c x <<< \"$text\" >&2") '(("grep" "-c" "x"))))
  (dolist (line '("echo x > a.el" "cat a.el >> b.el" "cat a.el &> b.el" "cat a.el >| b.el" "ls >& b.el" "ls 2> e.log"
                  "rg x &" "cat $(ls)" "cat \"$(ls)\"" "cat `ls`" "cat <<EOF\nx\nEOF" "diff <(ls a) <(ls b)"
                  "echo 'unterminated" "echo \"unterminated" "cat >"))
    (should-not (agent-workspace--shell-commands line))))

(ert-deftest agent-workspace-activity/commands-that-only-read ()
  "A command line that only reads, every command in it one of
`agent-workspace-reading-commands' (a pipeline, a list; a cd and variables
set before it aside): cat, sed -n, grep, git show, rg after a cd. One
that may write runs: sed -i, a redirection into a file, a command not
among them, one left in the background, a substitution; a cd alone too."
  (dolist (line '("cat FILE" "sed -n '1,20p' FILE" "grep -n X FILE" "git show HEAD" "cd DIR && rg X"
                  "/bin/cat a.el | head -5" "git -C ~/src --no-pager log -5" "LC_ALL=C rg 'a|b' src 2>/dev/null"
                  "rg x 2>&1 | head" "find . -name '*.el'" "cat a.el; echo ---; cat b.el"
                  "sed -n 1p a.el # > b.el" "grep \"a > b\" a.el" "cat < a.el" "bd show doom-zibo --json"))
    (should (agent-workspace--command-reads-p line)))
  (dolist (line '("sed -i s/a/b/ FILE" "sed -ni 1p a.el" "sed -i.bak s/a/b/ a.el" "sed --in-place=.bak s/a/b/ a.el"
                  "make" "tests/run.sh" "echo x > FILE" "rg x &" "cat $(ls)" "find . -delete"
                  "find . -name '*.o' -exec rm {} \\;" "cd DIR" "cd DIR && make" "cat a.el | tee b.el"
                  "git commit -m x" "git -c core.pager=less commit" "bd update doom-zibo --claim" "LC_ALL=C" ""))
    (should-not (agent-workspace--command-reads-p line)))
  ;; The option: a command of your own; one whose option writes.
  (let ((agent-workspace-reading-commands '("mytool show" ("mycat" "-w"))))
    (should (agent-workspace--command-reads-p "mytool --verbose show x | mycat -n"))
    (should-not (agent-workspace--command-reads-p "mycat -nw x"))
    (should-not (agent-workspace--command-reads-p "cat x"))))

(defun agent-workspace-test-activity--call (agent id kind &optional command title background)
  "AGENT's tool call ID's update: of KIND (ACP's), running COMMAND (its raw
input's), titled TITLE; left in the background if BACKGROUND."
  (agent-workspace--activity-event
   agent `((:event . tool-call-update)
           (:data . ((:tool-call-id . ,id)
                     (:tool-call . ((:kind . ,kind) (:title . ,title)
                                    (:raw-input . ,(and command
                                                        `((command . ,command)
                                                          ,@(and background '((run_in_background . t)))))))))))))

(ert-deftest agent-workspace-activity/what-it-did-most ()
  "A command that only reads is a read, by its raw input (else its title);
left in the background, a command run. A tool call counted once a minute
however many updates it sends, as its latest kind (its first may say
Terminal alone); the files written in a minute one edit. A minute's kinds
the most done first: three reads and a command (read run); as many, in
the order asked, edit, run, read."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (now 6000000.0)
         (last-minute (lambda () (car (last (agent-workspace-activity-lane ada))))))
    (cl-letf (((symbol-function 'float-time) (lambda (&rest _) now)))
      ;; Its first update says Terminal alone, then its command, then it's
      ;; over: one read.
      (agent-workspace-test-activity--call ada "c1" "execute" nil "Terminal")
      (should (equal (funcall last-minute) '(run)))
      (agent-workspace-test-activity--call ada "c1" "execute" "cat a.el" "cat a.el")
      (agent-workspace-test-activity--call ada "c1" "execute" "cat a.el" "cat a.el")
      (should (equal (funcall last-minute) '(read)))
      (should (= (length (cdar (plist-get (agent-workspace-activity ada) :minutes))) 1))
      ;; Its title when its raw input has no command; ACP's read; make.
      (agent-workspace-test-activity--call ada "c2" "execute" nil "grep -n x a.el")
      (agent-workspace-test-activity--call ada "c3" "read")
      (agent-workspace-test-activity--call ada "c4" "execute" "make")
      (should (equal (funcall last-minute) '(read run)))
      ;; A minute on: a read left in the background runs; as many, run first.
      (setq now (+ now 60))
      (agent-workspace-test-activity--call ada "c5" "execute" "cat a.el" nil t)
      (agent-workspace-test-activity--call ada "c6" "execute" "cat b.el")
      (should (equal (funcall last-minute) '(run read)))
      ;; A hand raised, and two reads: read most, asked there too.
      (setq now (+ now 60))
      (agent-workspace--activity-event ada '((:event . permission-request)))
      (agent-workspace-test-activity--call ada "c7" "read")
      (agent-workspace-test-activity--call ada "c8" "search")
      (should (equal (funcall last-minute) '(read asked)))
      ;; One of each: asked, edit, run, read.
      (setq now (+ now 60))
      (agent-workspace-test-activity--call ada "c9" "read")
      (agent-workspace-test-activity--call ada "c10" "execute" "make")
      (agent-workspace-test-activity--call ada "c11" "edit")
      (agent-workspace--activity-event ada '((:event . elicitation-request)))
      (should (equal (funcall last-minute) '(asked edit run read)))
      ;; Two commands, three files written: an edit, not three.
      (setq now (+ now 60))
      (agent-workspace-test-activity--call ada "c12" "execute" "make")
      (agent-workspace-test-activity--call ada "c13" "execute" "make test")
      (dolist (file '("a.el" "b.el" "c.el"))
        (agent-workspace--activity-event
         ada `((:event . file-write) (:data . ((:path . ,(expand-file-name file (agent-workspace-agent-worktree ada))))))))
      (should (equal (funcall last-minute) '(run edit))))))

(ert-deftest agent-workspace-activity/no-git-on-emacs-s-thread ()
  "A turn's end, and a napping loop's look with nothing ready, run no git
Emacs waits for: what the turn changed is worked out in the background
\(doom-pbk.65)."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (waited 0))
    (write-region "(a ada)\n" nil (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada)))
    (cl-letf* ((process-file-real (symbol-function 'process-file))
               (call-process-real (symbol-function 'call-process))
               ((symbol-function 'process-file)
                (lambda (program &rest args) (when (equal program "git") (cl-incf waited)) (apply process-file-real program args)))
               ((symbol-function 'call-process)
                (lambda (program &rest args) (when (equal program "git") (cl-incf waited)) (apply call-process-real program args))))
      (agent-workspace--activity-event ada '((:event . turn-complete)))
      (should (= waited 0))
      (should (agent-workspace-test-wait-for (lambda () (plist-get (agent-workspace-activity ada) :changed)) 10))
      (should (equal (plist-get (agent-workspace-activity ada) :changed) '("src/a.el")))
      ;; A loop's claim asks bd only (git when it takes an issue).
      (setq waited 0)
      (cl-letf (((symbol-function 'agent-workspace--loop-labels) (lambda (_) '("build")))
                ((symbol-function 'agent-workspace--loop-bd) #'ignore))
        (agent-workspace--loop-claim ada))
      (should (= waited 0)))))

(ert-deftest agent-workspace-activity/names-as-they-are ()
  "Its changed files' names read whole from git: a rename's both, not
\"a -> b\"; a name with a space unquoted, as git diff gives it, once
\(doom-pbk.182)."
  (should (equal (agent-workspace--status-files '("R  new.txt" "old.txt" " M with space.txt" "C  copy.txt" "src.txt"))
                 '("new.txt" "old.txt" "with space.txt" "copy.txt")))
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (default-directory (agent-workspace-agent-worktree ada)))
    (write-region "x\n" nil "old.txt")
    (call-process "git" nil nil nil "add" "old.txt")
    (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "old")
    (call-process "git" nil nil nil "mv" "old.txt" "new.txt")
    (write-region "y\n" nil "with space.txt")
    (agent-workspace--branch-changes-later ada)
    (should (agent-workspace-test-wait-for (lambda () (member "new.txt" (plist-get (agent-workspace-activity ada) :changed))) 10))
    (let ((changed (plist-get (agent-workspace-activity ada) :changed)))
      (should (member "old.txt" changed))
      (should (member "with space.txt" changed))
      (should-not (seq-find (lambda (file) (string-search "->" file)) changed))
      (should-not (seq-find (lambda (file) (string-search "\"" file)) changed)))))

(ert-deftest agent-workspace-activity/a-path-in-its-worktree-by-its-name ()
  "A path in an agent's worktree is relative to it by its name, the file
system not asked: once, on a busy machine, `file-in-directory-p' said no
and the path stayed whole among its changed files. Elsewhere: as it is."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ken (agent-workspace-test-activity--agent project "ken"))
         (worktree (agent-workspace-agent-worktree ken)))
    (cl-letf (((symbol-function 'file-in-directory-p) #'ignore))
      (should (equal (agent-workspace--relative ken (expand-file-name "README" worktree)) "README"))
      (should (equal (agent-workspace--relative ken (expand-file-name "src/a.el" (directory-file-name worktree)))
                     "src/a.el"))
      (should (equal (agent-workspace--relative ken "src/b.el") "src/b.el"))
      (should (equal (agent-workspace--relative ken "/elsewhere/b.el") "/elsewhere/b.el"))
      (agent-workspace--activity-event
       ken `((:event . file-write) (:data . ((:path . ,(expand-file-name "README" worktree))))))
      (should (equal (plist-get (agent-workspace-activity ken) :changed) '("README"))))))

(ert-deftest agent-workspace-activity/two-agents-in-one-file ()
  "The files each agent changed (written, its branch, uncommitted); one two
of them changed, a conflict."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (ken (agent-workspace-test-activity--agent project "ken")))
    ;; ada commits a change to src/a.el; ken leaves one to it uncommitted.
    (let ((default-directory (agent-workspace-agent-worktree ada)))
      (write-region "(a ada)\n" nil "src/a.el")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-am" "ada's"))
    (write-region "(a ken)\n" nil (expand-file-name "src/a.el" (agent-workspace-agent-worktree ken)))
    (agent-workspace--activity-event ada '((:event . turn-complete)))
    (agent-workspace--activity-event ken '((:event . turn-complete)))
    ;; Written while git works out what its turn changed: kept (doom-pbk.65).
    (agent-workspace--activity-event
     ken `((:event . file-write) (:data . ((:path . ,(expand-file-name "README" (agent-workspace-agent-worktree ken)))))))
    ;; Worked out in the background.
    (should (agent-workspace-test-wait-for (lambda () (and (plist-get (agent-workspace-activity ada) :changed)
                                            (member "src/a.el" (plist-get (agent-workspace-activity ken) :changed))))
                            10))
    (should (equal (plist-get (agent-workspace-activity ada) :changed) '("src/a.el")))
    (should (equal (sort (copy-sequence (plist-get (agent-workspace-activity ken) :changed)) #'string<)
                   '("README" "src/a.el")))
    (should (equal (agent-workspace-conflicts project) (list (list "src/a.el" ada ken))))))

(defun agent-workspace-test-activity--commit (agent &rest files)
  "FILES changed in AGENT's worktree, committed on the branch it's on."
  (let ((default-directory (agent-workspace-agent-worktree agent)))
    (dolist (file files)
      (write-region (format "(%s)\n" (agent-workspace-agent-name agent)) nil file))
    (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-am"
                  (agent-workspace-agent-name agent))))

(defun agent-workspace-test-activity--changed (agent)
  "AGENT's changed files, sorted."
  (sort (copy-sequence (plist-get (agent-workspace-activity agent) :changed)) #'string<))

(defun agent-workspace-test-activity--settled (&rest agents)
  "Non-nil once git works out none of AGENTS' changed files, nor any
agent's (an earlier run, its answer to come)."
  (and (seq-every-p (lambda (agent) (not (gethash agent agent-workspace--changes-since))) agents)
       (not (seq-some (lambda (process) (string-prefix-p "agent-workspace-changes" (process-name process)))
                      (process-list)))))

(ert-deftest agent-workspace-activity/a-reviewer-on-its-builder-s-branch ()
  "A reviewer on its builder's branch: no ⚠ with that builder, one branch
can't conflict with itself; nor once it's taken back, the reviewer's turn
having ended on it: its files dropped at once, and that turn's answer
from git, come later, dropped too (doom-pbk.133)."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (agent-workspace--changes-since (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (grace (agent-workspace-test-activity--agent project "grace"))
         (linus (agent-workspace-test-activity--agent project "linus"))
         (files '("README" "src/a.el")))
    (agent-workspace--branch-switch grace "feat/x" "main")
    (agent-workspace-test-activity--commit grace "README" "src/a.el")
    (agent-workspace--activity-event grace '((:event . turn-complete)))
    (should (agent-workspace-test-wait-for (lambda () (equal (agent-workspace-test-activity--changed grace) files)) 10))
    ;; linus takes it for its review: grace rests, her files dropped at once.
    (agent-workspace-branch-open linus "feat/x")
    (should (equal (agent-workspace-agent-branch grace) "agent/grace"))
    (should-not (plist-get (agent-workspace-activity grace) :changed))
    (should (agent-workspace-test-wait-for (lambda () (and (equal (agent-workspace-test-activity--changed linus) files)
                                            (agent-workspace-test-activity--settled grace linus)))
                            10))
    (should-not (plist-get (agent-workspace-activity grace) :changed))
    (should-not (agent-workspace-conflicts project))
    ;; Its review over, its turn ends on her branch; she takes it back.
    (agent-workspace--activity-event linus '((:event . turn-complete)))
    (agent-workspace-branch-open grace "feat/x")
    (should (equal (agent-workspace-agent-branch linus) "agent/linus"))
    (should-not (plist-get (agent-workspace-activity linus) :changed))
    (should-not (agent-workspace-conflicts project))
    (should (agent-workspace-test-wait-for (lambda () (and (equal (agent-workspace-test-activity--changed grace) files)
                                            (agent-workspace-test-activity--settled grace linus)))
                            10))
    ;; The turn's git, answered meanwhile (before or after), dropped.
    (should-not (plist-get (agent-workspace-activity linus) :changed))
    (should-not (agent-workspace-conflicts project))
    ;; linus checks her branch out itself (beside hers): both on it, no ⚠.
    (let ((default-directory (agent-workspace-agent-worktree linus)))
      (call-process "git" nil nil nil "switch" "--quiet" "--ignore-other-worktrees" "feat/x"))
    (agent-workspace--branch-sync linus)
    (should (agent-workspace-test-wait-for (lambda () (and (equal (agent-workspace-test-activity--changed linus) files)
                                            (agent-workspace-test-activity--settled linus)))
                            10))
    (should (equal (agent-workspace-test-activity--changed grace) files))
    (should-not (agent-workspace-conflicts project))))

(ert-deftest agent-workspace-activity/two-branches-in-one-file ()
  "A file changed on two different branches, or uncommitted in two
worktrees on no branch: ⚠, every agent that changed it; agents on one
branch among them (doom-pbk.133)."
  (let* ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
         (agent-workspace--changes-since (make-hash-table :test #'eq :weakness 'key))
         (project (agent-workspace-test-activity--project))
         (ada (agent-workspace-test-activity--agent project "ada"))
         (ken (agent-workspace-test-activity--agent project "ken"))
         (liz (agent-workspace-test-activity--agent project "liz"))
         (sam (agent-workspace-test-activity--agent project "sam"))
         (zoe (agent-workspace-test-activity--agent project "zoe")))
    (agent-workspace--branch-switch ada "feat/one" "main")
    (agent-workspace--branch-switch ken "fix/two" "main")
    (agent-workspace-test-activity--commit ada "src/a.el")
    (agent-workspace-test-activity--commit ken "src/a.el")
    ;; liz on ken's branch: one with him.
    (let ((default-directory (agent-workspace-agent-worktree liz)))
      (call-process "git" nil nil nil "switch" "--quiet" "--ignore-other-worktrees" "fix/two"))
    ;; sam and zoe on no branch, README not committed in either.
    (dolist (agent (list sam zoe))
      (let ((default-directory (agent-workspace-agent-worktree agent)))
        (call-process "git" nil nil nil "switch" "--quiet" "--detach")
        (write-region "hi\n" nil "README")))
    (dolist (agent (list ada ken liz sam zoe))
      (agent-workspace--branch-sync agent)
      (agent-workspace--activity-event agent '((:event . turn-complete))))
    (should (agent-workspace-test-wait-for (lambda () (apply #'agent-workspace-test-activity--settled (list ada ken liz sam zoe))) 10))
    (should-not (agent-workspace-agent-branch sam))
    (should (equal (agent-workspace-conflicts project)
                   (list (list "README" sam zoe) (list "src/a.el" ada ken liz))))
    ;; ada and ken only: ken and liz on one branch, no ⚠ between them.
    (puthash project (list ken liz) agent-workspace--crews)
    (should-not (agent-workspace-conflicts project))))

;; ====== A BRANCH THAT CONTAINS ANOTHER'S COMMITS ======

(defun agent-workspace-test-activity--git (agent &rest args)
  "Git run with ARGS in AGENT's worktree: it has to succeed."
  (let ((default-directory (agent-workspace-agent-worktree agent)))
    (should (eql 0 (apply #'call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" args)))))

(defun agent-workspace-test-activity--turns-over (&rest agents)
  "AGENTS' turns over: what each changed worked out, and noted."
  (dolist (agent agents)
    (agent-workspace--activity-event agent '((:event . turn-complete))))
  (should (agent-workspace-test-wait-for
           (lambda () (apply #'agent-workspace-test-activity--settled agents)) 10)))

(defun agent-workspace-test-activity--write (agent file text)
  "TEXT written into FILE of AGENT's worktree by its tool."
  (let ((path (expand-file-name file (agent-workspace-agent-worktree agent))))
    (write-region text nil path)
    (agent-workspace--activity-event agent `((:event . file-write) (:data . ((:path . ,path)))))))

(defmacro agent-workspace-test-activity--with-merged (&rest body)
  "Run BODY, linus's branch having merged grace's, their turns over.
Grace's branch feat/x changed README and src/a.el in its one commit.
PROJECT, GRACE and LINUS are bound."
  (declare (indent 0) (debug t))
  `(let* ((agent-workspace--crews (make-hash-table :test #'equal))
          (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
          (agent-workspace--changes-since (make-hash-table :test #'eq :weakness 'key))
          (project (agent-workspace-test-activity--project))
          (grace (agent-workspace-test-activity--agent project "grace"))
          (linus (agent-workspace-test-activity--agent project "linus")))
     (agent-workspace--branch-switch grace "feat/x" "main")
     (agent-workspace--branch-switch linus "chore/merge-x" "main")
     (agent-workspace-test-activity--commit grace "README" "src/a.el")
     (agent-workspace-test-activity--git linus "merge" "-q" "--no-ff" "-m" "merged" "feat/x")
     (agent-workspace-test-activity--turns-over grace linus)
     ,@body))

(ert-deftest agent-workspace-activity/a-branch-that-contains-the-other-s ()
  "linus merged grace's branch: no ⚠ between them, nor once linus changes
one of its files further, uncommitted or committed; nor once her branch
is in main, his next one made from it."
  (agent-workspace-test-activity--with-merged
    (should (equal (agent-workspace-test-activity--changed grace) '("README" "src/a.el")))
    (should (equal (agent-workspace-test-activity--changed linus) '("README" "src/a.el")))
    (should-not (agent-workspace-conflicts project))
    (agent-workspace-test-activity--write linus "src/a.el" "(more)\n")
    (should-not (agent-workspace-conflicts project))
    (agent-workspace-test-activity--commit linus "src/a.el")
    (agent-workspace-test-activity--turns-over linus)
    (should-not (agent-workspace-conflicts project))
    ;; main has her commit; what grace changed isn't worked out again.
    (let ((default-directory project))
      (should (eql 0 (call-process "git" nil nil nil "merge" "-q" "--ff-only" "feat/x"))))
    (agent-workspace--branch-switch linus "fix/next" "main")
    (agent-workspace-test-activity--write linus "src/a.el" "(next)\n")
    (agent-workspace-test-activity--turns-over linus)
    (should (equal (agent-workspace-test-activity--changed linus) '("src/a.el")))
    (should (equal (agent-workspace-test-activity--changed grace) '("README" "src/a.el")))
    (should-not (agent-workspace-conflicts project))))

(ert-deftest agent-workspace-activity/the-contained-one-s-uncommitted-change ()
  "linus merged grace's branch, then she changes one of its files again: ⚠
on that file alone, as she writes it and once git says it's uncommitted."
  (agent-workspace-test-activity--with-merged
    (agent-workspace-test-activity--write grace "src/a.el" "(again)\n")
    (should (equal (agent-workspace-conflicts project) (list (list "src/a.el" grace linus))))
    (agent-workspace-test-activity--turns-over grace)
    (should (equal (agent-workspace-conflicts project) (list (list "src/a.el" grace linus))))
    ;; Undone: none again.
    (agent-workspace-test-activity--git grace "checkout" "-q" "--" "src/a.el")
    (agent-workspace-test-activity--turns-over grace)
    (should-not (agent-workspace-conflicts project))))

(ert-deftest agent-workspace-activity/the-contained-one-s-next-commit ()
  "linus merged grace's branch, then she commits again: ⚠, his turn over or
not; none once he merges that commit too."
  (agent-workspace-test-activity--with-merged
    (write-region "(again)\n" nil (expand-file-name "src/a.el" (agent-workspace-agent-worktree grace)))
    (agent-workspace-test-activity--git grace "commit" "-q" "-am" "again")
    (agent-workspace-test-activity--turns-over grace)
    (should (member (list "src/a.el" grace linus) (agent-workspace-conflicts project)))
    (agent-workspace-test-activity--turns-over linus)
    (should (member (list "src/a.el" grace linus) (agent-workspace-conflicts project)))
    (agent-workspace-test-activity--git linus "merge" "-q" "-m" "again" "feat/x")
    (agent-workspace-test-activity--turns-over linus)
    (should-not (agent-workspace-conflicts project))))

(ert-deftest agent-workspace-activity/three-agents-in-one-file ()
  "Three agents on a file: only those that conflict with another are named.
grace's commits are in both ken's branch and linus's, theirs apart: linus
and ken.  None once linus merges ken's."
  (agent-workspace-test-activity--with-merged
    (let ((ken (agent-workspace-test-activity--agent project "ken")))
      ;; ken's branch from grace's, a commit of its own on it.
      (agent-workspace--branch-switch ken "fix/y" "feat/x")
      (agent-workspace-test-activity--commit ken "src/a.el")
      (agent-workspace-test-activity--turns-over ken)
      ;; ken contains grace's, linus too; ken and linus are apart, on both
      ;; files her commit changed.
      (should (equal (agent-workspace-conflicts project)
                     (list (list "README" linus ken) (list "src/a.el" linus ken))))
      (agent-workspace-test-activity--git linus "merge" "-q" "-m" "ken's" "fix/y")
      (agent-workspace-test-activity--turns-over linus)
      (should-not (agent-workspace-conflicts project)))))

(ert-deftest agent-workspace-activity/conflicts-run-no-git ()
  "The conflicts, worked out as the minimap draws, start no process."
  (agent-workspace-test-activity--with-merged
    (agent-workspace-test-activity--write grace "src/a.el" "(again)\n")
    (cl-letf* ((fail (lambda (&rest args) (error "Ran %S" args)))
               ((symbol-function 'process-file) fail)
               ((symbol-function 'call-process) fail)
               ((symbol-function 'make-process) fail))
      (should (equal (agent-workspace-conflicts project) (list (list "src/a.el" grace linus)))))))

(ert-deftest agent-workspace-activity/a-stand-in-agent-s-own ()
  "A stand-in agent reads a file, then edits one (agent-shell writing it):
its minutes, its location, its changed file, from agent-shell's events."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-activity--project))
           (default-directory project)
           (agent-workspace--crews (make-hash-table :test #'equal)))
      (unwind-protect
          (let ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
            (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state ada) 'desk)) 20))
            (agent-workspace-send ada (concat "read " (expand-file-name "README" (agent-workspace-agent-worktree ada)))
                                  :submit t)
            (should (agent-workspace-test-wait-for (lambda () (plist-get (agent-workspace-activity ada) :location)) 20))
            (should (equal (plist-get (agent-workspace-activity ada) :location) '("README" . 3)))
            (should (agent-workspace-test-wait-for (lambda () (memq (agent-workspace-agent-state ada) '(done desk))) 20))
            (agent-workspace-send ada (concat "edit " (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada)))
                                  :submit t)
            (should (agent-workspace-test-wait-for (lambda () (member "src/a.el" (plist-get (agent-workspace-activity ada) :changed))) 20))
            ;; Its read, then its edit, in the same minute or the next: the
            ;; clock's minute may turn between them (or before this looks).
            (let* ((lane (agent-workspace-activity-lane ada))
                   (read (cl-position-if (lambda (kinds) (memq 'read kinds)) lane))
                   (edit (cl-position-if (lambda (kinds) (memq 'edit kinds)) lane)))
              (should (equal (sort (delete-dups (apply #'append lane)) #'string<) '(edit read)))
              (should (and read edit (<= 0 (- edit read) 1))))
            (should (equal (with-temp-buffer
                             (insert-file-contents (expand-file-name "src/a.el" (agent-workspace-agent-worktree ada)))
                             (buffer-string))
                           "edited by the stand-in\n")))
        (agent-workspace-close-all)))))

(provide 'agent-workspace-activity-tests)

;;; agent-workspace-activity-tests.el ends here
