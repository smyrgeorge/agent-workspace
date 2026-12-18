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
minute of one run in its lane (a minute it read in too, both), up to now
while it waits; ended, kept until its minutes pass, then forgotten."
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
      (should (equal (funcall tail 2) '(nil (read run))))
      (setq now (funcall minute 2))
      (should (equal (funcall tail 4) '(nil (read run) (run) (run))))
      ;; No longer waiting: its minutes kept, the next none.
      (agent-workspace--set-state ada 'desk)
      (setq now (funcall minute 1))
      (should (equal (funcall tail 5) '(nil (read run) (run) (run) nil)))
      ;; Its minutes passed: forgotten as it waits again.
      (setq now (funcall minute 30))
      (agent-workspace--set-state ada 'waiting)
      (should (= (length (plist-get (agent-workspace-activity ada) :waits)) 1))
      (should (equal (funcall tail 2) '(nil (run)))))))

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
