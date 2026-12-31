;;; agent-workspace-test-script-tests.el --- Tests for Agent workspace: its tests' script  -*- lexical-binding: t; -*-

;;; Commentary:

;; scripts/test.sh, which `make test' runs, on a throwaway checkout's test
;; files, a stand-in for Emacs running them (it says ERT's lines, at once):
;; which files it starts first and which it splits, by the times kept from
;; the runs before, in the checkout's .test-times or in the file TEST_TIMES
;; names, shared by several checkouts; what it keeps there after a run of
;; every file, of a few, of one that ended without results, of two at once.
;; yaml.el compiled for the run, by a real Emacs, and its folder left as it was.
;; And no process of a run left, deaf to TERM or not: one a test started, as
;; its Emacs (a real one) exits; all of them, the run stopped.

;;; Code:

(require 'agent-workspace-test-helper)

(defconst agent-workspace-test-script--emacs "#!/bin/sh
# Emacs, stood in for: the last file loaded noted in $STARTED, as it starts;
# its tests, a and b, 2 s each it says, one in each part of a file split in
# two; no results for the second part of the file $ENDS names.  It ends once
# $STAY files are noted, the second part once $STAY_B are (20 s at most).
case \"$*\" in
  *'(not (memq'*) tests=a ;;
  *'(memq'*) tests=b ;;
  *) tests='a b' ;;
esac
while [ $# -gt 0 ]; do
  [ \"$1\" != --load ] || file=$2
  shift
done
echo \"$file\" >>\"$STARTED\"
stay=$STAY; [ \"$tests\" != b ] || stay=$STAY_B
n=0
while [ \"$(wc -l <\"$STARTED\")\" -lt \"$stay\" ] && [ $n -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
[ \"$tests $file\" != \"b $ENDS\" ] || exit 3
n=0
for test in $tests; do
  n=$((n + 1))
  echo \"   passed  $n/2  $(basename \"$file\" -tests.el)/$test (2.0 sec)\"
done
echo
echo \"Ran $n tests, $n results as expected, 0 unexpected (2026-01-01 00:00:00+0000, 4.0 sec)\"
"
  "The stand-in for Emacs.")

(defun agent-workspace-test-script--checkout ()
  "A new checkout: three test files, the first the biggest.  Its folder."
  (let ((dir (file-name-as-directory (make-temp-file "checkout-" t))))
    (make-directory (expand-file-name "tests" dir))
    (dolist (file '(("big" . 3000) ("middle" . 2000) ("small" . 1000)))
      (with-temp-file (expand-file-name (format "tests/%s-tests.el" (car file)) dir)
        (insert (make-string (cdr file) ?\;))))
    (with-temp-file (expand-file-name "emacs" dir) (insert agent-workspace-test-script--emacs))
    (set-file-modes (expand-file-name "emacs" dir) #o755)
    dir))

(defun agent-workspace-test-script--command (names &optional args)
  "The command running the test files NAMES (default: all three).
ARGS: Emacs's own, before them."
  (append (list (expand-file-name "scripts/test.sh" agent-workspace-test-root) "./emacs") args '("--")
          (mapcar (lambda (name) (format "tests/%s-tests.el" name))
                  (or names '("big" "middle" "small")))))

(defun agent-workspace-test-script--environment (dir times ends &optional stay jobs)
  "The environment of a run in DIR: TIMES its TEST_TIMES (nil: none), ENDS
the file whose second part ends without results (nil: none).
STAY: (FILES . FILES-B), how many files are started before one ends, and
before a file's second part does (nil: it ends at once).
JOBS: how many at a time (default: 2)."
  (append (list (format "JOBS=%d" (or jobs 2)) (concat "STARTED=" dir "started") (concat "ENDS=" ends)
                (format "STAY=%d" (or (car stay) 0)) (format "STAY_B=%d" (or (cdr stay) 0))
                (if times (concat "TEST_TIMES=" times) "TEST_TIMES"))
          process-environment))

(cl-defun agent-workspace-test-script--run (dir &key times ends names stay args jobs)
  "Run the test files NAMES (default: all) in the checkout DIR.
Two started together are noted in either order: STAY keeps one going until
the other is.  TIMES, ENDS, STAY and JOBS: see
`agent-workspace-test-script--environment'.  ARGS: Emacs's own.
A plist: `:status', `:output', `:started' (the files, in order)."
  (let ((default-directory dir)
        (started (expand-file-name "started" dir))
        (process-environment (agent-workspace-test-script--environment dir times ends stay jobs))
        (command (agent-workspace-test-script--command names args)))
    (when (file-exists-p started) (delete-file started))
    (with-temp-buffer
      (let ((status (apply #'call-process (car command) nil t nil (cdr command))))
        (list :status status :output (buffer-string)
              :started (agent-workspace-test-script--lines started))))))

(defun agent-workspace-test-script--lines (file)
  "FILE's lines."
  (with-temp-buffer
    (insert-file-contents file)
    (split-string (buffer-string) "\n" t)))

(defun agent-workspace-test-script--times (file)
  "The files' times kept in FILE: (NAME . SECONDS) each, by name.
Every line of it reads as a file's or a test's."
  (let (times)
    (dolist (line (agent-workspace-test-script--lines file))
      (should (string-match
               "\\`\\([0-9.]+\\) tests/\\([a-z]+\\)-tests\\.el\\( [a-z]+/[ab]\\)?\\'" line))
      (unless (match-string 3 line)
        (push (cons (match-string 2 line) (string-to-number (match-string 1 line))) times)))
    (sort times (lambda (a b) (string< (car a) (car b))))))

(defun agent-workspace-test-script--slow-small (file)
  "Keep in FILE the times of a run before: the smallest file the slowest."
  (make-directory (file-name-directory file) t)
  (with-temp-file file
    (insert "1 tests/big-tests.el\n0.5 tests/big-tests.el big/a\n0.5 tests/big-tests.el big/b\n"
            "2 tests/middle-tests.el\n1 tests/middle-tests.el middle/a\n1 tests/middle-tests.el middle/b\n"
            "90 tests/small-tests.el\n50 tests/small-tests.el small/a\n40 tests/small-tests.el small/b\n")))

(ert-deftest agent-workspace-test-script/times-of-its-own ()
  "Without TEST_TIMES: no times yet, the biggest files first, none split;
then this run's, kept in the checkout's .test-times."
  (let* ((dir (agent-workspace-test-script--checkout))
         ;; The first two both noted before one ends, and the last starts.
         (run (agent-workspace-test-script--run dir :stay '(2 . 2))))
    (should (eql (plist-get run :status) 0))
    (should (string-search "Running 3 test files, 2 at a time" (plist-get run :output)))
    (should (equal (car (last (plist-get run :started))) "tests/small-tests.el"))
    (should (equal (agent-workspace-test-script--times (expand-file-name ".test-times" dir))
                   '(("big" . 4) ("middle" . 4) ("small" . 4))))))

(ert-deftest agent-workspace-test-script/times-of-another-checkout ()
  "With TEST_TIMES, a new checkout's first run by the times of the runs
elsewhere: the slowest file split and first, the biggest last.  Its own
kept there, its folder made, none in the checkout."
  (let* ((dir (agent-workspace-test-script--checkout))
         (times (expand-file-name "shared/times" (make-temp-file "times-" t))))
    (agent-workspace-test-script--slow-small times)
    ;; The small one's second part goes on until the middle one is noted, in
    ;; its first's place: the big one then starts after it, not beside it.
    (let ((run (agent-workspace-test-script--run dir :times times :stay '(2 . 3))))
      (should (eql (plist-get run :status) 0))
      (should (string-search "Running 3 test files (tests/small-tests.el in 2 parts), 2 at a time"
                             (plist-get run :output)))
      (should (equal (sort (seq-take (plist-get run :started) 2) #'string<)
                     '("tests/small-tests.el" "tests/small-tests.el")))
      (should (equal (car (last (plist-get run :started))) "tests/big-tests.el")))
    (should (equal (mapcar #'car (agent-workspace-test-script--times times)) '("big" "middle" "small")))
    (should-not (file-exists-p (expand-file-name ".test-times" dir)))
    (let ((new (expand-file-name "not/there/times" (make-temp-file "times-" t))))
      (should (eql (plist-get (agent-workspace-test-script--run dir :times new) :status) 0))
      (should (equal (mapcar #'car (agent-workspace-test-script--times new)) '("big" "middle" "small"))))))

(ert-deftest agent-workspace-test-script/times-of-the-files-run ()
  "A run of a few files changes their times alone; a file a part of
which ended without results keeps those it had."
  (let ((dir (agent-workspace-test-script--checkout))
        (times (expand-file-name "times" (make-temp-file "times-" t))))
    (agent-workspace-test-script--slow-small times)
    (should (eql (plist-get (agent-workspace-test-script--run dir :times times :names '("middle")) :status) 0))
    (should (equal (agent-workspace-test-script--times times) '(("big" . 1) ("middle" . 4) ("small" . 90))))
    (should (eql (plist-get (agent-workspace-test-script--run dir :times times :names '("big" "small")
                                                  :ends "tests/small-tests.el")
                            :status)
                 1))
    (should (equal (agent-workspace-test-script--times times) '(("big" . 4) ("middle" . 4) ("small" . 90))))))

(ert-deftest agent-workspace-test-script/two-runs-at-once ()
  "A run ending while another writes the times they share, held there: the
file reads back after each, whole, nothing else left beside it."
  (let* ((folder (make-temp-file "times-" t))
         (times (expand-file-name "times" folder))
         (slow (agent-workspace-test-script--checkout))
         (held (expand-file-name "held" slow))
         (go (expand-file-name "go" slow))
         (sort (expand-file-name "bin/sort" slow)))
    ;; Longer than what the slow run writes: over it, its end would be left.
    (with-temp-file times (insert "90.123456789 tests/small-tests.el\n"))
    ;; The slow run's sort, writing the times: once told to, 20 s at most.
    (make-directory (file-name-directory sort))
    (with-temp-file sort
      (insert (format "#!/bin/sh
if [ \"$1\" = -k2,2 ]; then
  : >'%s'; n=0
  until [ -e '%s' ] || [ $n -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
fi
exec '%s' \"$@\"
" held go (executable-find "sort"))))
    (set-file-modes sort #o755)
    (let ((run (let ((default-directory slow)
                     (process-environment
                      (cons (concat "PATH=" (file-name-directory sort) ":" (getenv "PATH"))
                            (agent-workspace-test-script--environment slow times nil))))
                 (make-process :name "test-script" :noquery t
                               :command (agent-workspace-test-script--command '("small"))))))
      (should (agent-workspace-test-wait-for (lambda () (file-exists-p held)) 20))
      (should (eql (plist-get (agent-workspace-test-script--run (agent-workspace-test-script--checkout)
                                                                :times times :names '("big" "middle"))
                              :status)
                   0))
      (should (equal (mapcar #'car (agent-workspace-test-script--times times)) '("big" "middle" "small")))
      (with-temp-file go)
      (while (process-live-p run) (accept-process-output run 0.05))
      (should (eql (process-exit-status run) 0)))
    (should (equal (assoc "small" (agent-workspace-test-script--times times)) '("small" . 4)))
    (should (equal (directory-files folder nil directory-files-no-dot-files-regexp) '("times")))))

;; ====== YAML.EL, COMPILED ======

(defun agent-workspace-test-script--yaml (jobs yaml)
  "Run a test file that loads yaml.el, JOBS at a time, by a real Emacs.
YAML: yaml.el's text, in a dependency's folder on the load-path.
The file it was loaded from.  The folder is as it was."
  (let* ((dir (agent-workspace-test-script--checkout))
         (file (expand-file-name "yaml/yaml.el" dir)))
    (make-directory (file-name-directory file))
    (with-temp-file file (insert yaml))
    (with-temp-file (expand-file-name "emacs" dir)
      (insert (format "#!/bin/sh\nexec '%s' \"$@\"\n" (expand-file-name invocation-name invocation-directory))))
    (with-temp-file (expand-file-name "tests/small-tests.el" dir)
      (insert "(require 'yaml)
(ert-deftest small/a ()
  (write-region (concat (symbol-file 'yaml-stand-in 'defun) \"\\n\") nil (getenv \"STARTED\") t 'quiet))\n"))
    (let ((run (agent-workspace-test-script--run
                dir :jobs jobs :names '("small")
                :args '("-Q" "--batch" "--eval" "(setq load-prefer-newer t)" "-L" "yaml"))))
      (ert-info ((plist-get run :output))
        (should (eql (plist-get run :status) 0))
        (should (equal (directory-files (file-name-directory file) nil directory-files-no-dot-files-regexp)
                       '("yaml.el")))
        (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string)) yaml))
        (should (= (length (plist-get run :started)) 1))
        (car (plist-get run :started))))))

(ert-deftest agent-workspace-test-script/yaml-compiled-for-the-run ()
  "The tests load yaml.el compiled, in Emacs of their own and in one
\(JOBS=1): from the run's folder, gone after it."
  (dolist (jobs '(2 1))
    (ert-info ((format "JOBS=%d" jobs))
      (let ((loaded (agent-workspace-test-script--yaml jobs "(defun yaml-stand-in ())\n(provide 'yaml)\n")))
        (should (string-suffix-p "/compiled/yaml.elc" loaded))
        (should-not (file-exists-p (file-name-directory loaded)))))))

(ert-deftest agent-workspace-test-script/yaml-not-compiled ()
  "A yaml.el that this Emacs doesn't compile: the tests load its source."
  (should (string-suffix-p "/yaml/yaml.el"
                           (agent-workspace-test-script--yaml
                            2 "(eval-when-compile
  (when (bound-and-true-p byte-compile-current-file) (error \"Not by this Emacs\")))
(defun yaml-stand-in ())\n(provide 'yaml)\n"))))

;; ====== NO PROCESS LEFT ======

(defconst agent-workspace-test-script--deaf "trap '' TERM HUP INT; echo $$ >\"$PIDS/$NAME.new\"
mv \"$PIDS/$NAME.new\" \"$PIDS/$NAME\"; while :; do sleep 1; done"
  "A shell command deaf to what ends one, its pid in the file $PIDS/$NAME.")

(defun agent-workspace-test-script--pid (dir name)
  "The pid the deaf process NAME wrote in DIR, waited for."
  (let ((file (expand-file-name name dir)))
    (should (agent-workspace-test-wait-for (lambda () (file-exists-p file)) 30))
    (string-to-number (car (agent-workspace-test-script--lines file)))))

(defun agent-workspace-test-script--alive-p (pid)
  "Non-nil if PID runs (not a zombie)."
  (when-let* ((attributes (process-attributes pid)))
    (not (member (alist-get 'state attributes) '("Z" "X")))))

(defun agent-workspace-test-script--gone-p (pids)
  "Wait until none of PIDS runs, 3 seconds at most: whether none does."
  (agent-workspace-test-wait-for (lambda () (not (seq-some #'agent-workspace-test-script--alive-p pids))) 3))

(defmacro agent-workspace-test-script--with-pids (dir &rest body)
  "BODY with DIR, a folder where deaf processes write their pids.
Those still there after it are killed."
  (declare (indent 1))
  `(let ((,dir (file-name-as-directory (make-temp-file "pids-" t))))
     (unwind-protect (progn ,@body)
       (dolist (file (directory-files ,dir t directory-files-no-dot-files-regexp))
         (ignore-errors
           (signal-process (string-to-number (car (agent-workspace-test-script--lines file))) 'KILL))))))

(ert-deftest agent-workspace-test-script/no-process-of-a-test-left ()
  "A process deaf to TERM that a test started and left is gone once its
Emacs has exited; one another run started at the same time is not."
  (agent-workspace-test-script--with-pids dir
    (let* ((file (expand-file-name "leaves-tests.el" (make-temp-file "leaves-" t)))
           (process-environment (append (list (concat "PIDS=" dir) "NAME=other" "TEST_TMP") process-environment))
           (other (make-process :name "another-run" :noquery t
                                :command (list "sh" "-c" agent-workspace-test-script--deaf))))
      (with-temp-file file
        (insert (format "(ert-deftest leaves ()
  (let ((process-environment (cons \"NAME=left\" process-environment)))
    (make-process :name \"left\" :noquery t :command (list \"sh\" \"-c\" %S)))
  (should (agent-workspace-test-wait-for (lambda () (file-exists-p %S)) 20)))\n"
                        agent-workspace-test-script--deaf (expand-file-name "left" dir))))
      (with-temp-buffer
        (let ((status (apply #'call-process (expand-file-name invocation-name invocation-directory) nil t nil
                             (append '("-Q" "--batch" "--eval" "(setq load-prefer-newer t)")
                                     (mapcan (lambda (folder) (list "-L" folder)) (copy-sequence load-path))
                                     (list "-l" (expand-file-name "agent-workspace-test-helper.el" agent-workspace-test-dir)
                                           "-l" file "-f" "ert-run-tests-batch-and-exit")))))
          (ert-info ((buffer-string)) (should (eql status 0)))))
      (should (agent-workspace-test-script--gone-p (list (agent-workspace-test-script--pid dir "left"))))
      (should (process-live-p other)))))

(defun agent-workspace-test-script--stopped (jobs stop &optional args)
  "A run, JOBS at a time, of a test Emacs deaf to TERM with a child as
deaf, stopped by STOP, called with its process; another run beside it.
ARGS: Emacs's own, a yaml/yaml.el there for them.
Both of its processes are then gone, the other's are not."
  (agent-workspace-test-script--with-pids dir
    (let* ((emacs (concat "#!/bin/sh\nNAME=$RUN-child sh -c '"
                          (string-replace "'" "'\\''" agent-workspace-test-script--deaf)
                          "' &\nNAME=$RUN-emacs\n" agent-workspace-test-script--deaf "\n"))
           (start (lambda (run seconds)
                    (let* ((default-directory (agent-workspace-test-script--checkout))
                           (process-environment
                            (append (list (format "TEST_STOP_SECONDS=%d" seconds) (concat "PIDS=" dir) (concat "RUN=" run))
                                    (agent-workspace-test-script--environment default-directory nil nil nil jobs))))
                      (with-temp-file "emacs" (insert emacs))
                      (make-directory "yaml")
                      (with-temp-file "yaml/yaml.el")
                      (make-process :name "test-script" :noquery t
                                    :command (agent-workspace-test-script--command '("small") args)))))
           (run (funcall start "mine" 2))
           (other (funcall start "other" 0))
           (pids (lambda (run) (mapcar (lambda (name) (agent-workspace-test-script--pid dir (concat run name)))
                                       '("-emacs" "-child"))))
           (mine (funcall pids "mine"))
           (others (funcall pids "other")))
      (unwind-protect
          (progn
            (funcall stop run)
            (should (agent-workspace-test-wait-for (lambda () (not (process-live-p run))) 20))
            (should (eql (process-exit-status run) 130))
            (should (agent-workspace-test-script--gone-p mine))
            (should (process-live-p other))
            (should (seq-every-p #'agent-workspace-test-script--alive-p others)))
        ;; With TERM: killed, it would leave its folder in /tmp.
        (when (process-live-p other)
          (signal-process other 'TERM)
          (agent-workspace-test-wait-for (lambda () (not (process-live-p other))) 20)
          (delete-process other))))))

(ert-deftest agent-workspace-test-script/stopped ()
  "Stopped with TERM, a run leaves none of its processes, deaf to it or not:
in Emacs of their own, and in one (JOBS=1)."
  (dolist (jobs '(2 1))
    (ert-info ((format "JOBS=%d" jobs))
      (agent-workspace-test-script--stopped jobs (lambda (run) (signal-process run 'TERM))))))

(ert-deftest agent-workspace-test-script/stopped-as-it-compiles-yaml ()
  "Stopped with TERM while its Emacs, deaf to it, compiles yaml.el."
  (agent-workspace-test-script--stopped 2 (lambda (run) (signal-process run 'TERM)) '("-L" "yaml")))

(ert-deftest agent-workspace-test-script/stopped-with-all-it-runs ()
  "Stopped by a script that sends TERM to every process of it, the deepest
first: an Emacs whose job ended before it is still found."
  (agent-workspace-test-script--stopped
   2 (lambda (run)
       (dolist (process (agent-workspace--process-tree (process-id run) (agent-workspace--process-table)))
         (ignore-errors (signal-process (car process) 'TERM))))))

(provide 'agent-workspace-test-script-tests)
;;; agent-workspace-test-script-tests.el ends here
