;;; agent-workspace-compile-tests.el --- Tests for Agent workspace: make compile  -*- lexical-binding: t; -*-

;;; Commentary:

;; scripts/compile.sh, on a few files of the test's in a temp folder, each
;; compiled in an Emacs of its own: several at once (files that wait for each
;; other), JOBS=1 one after the other; one with a warning failing it, named, its
;; output whole, the others compiled; what a file loads from the others the
;; same whatever was compiled before it; stopped, its Emacs too.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defconst agent-workspace-test-compile--script (expand-file-name "scripts/compile.sh" agent-workspace-test-root))

(defun agent-workspace-test-compile--folder (&rest files)
  "A temp folder with FILES, (NAME . FORMS) each, forms as text."
  (let ((dir (file-name-as-directory (make-temp-file (expand-file-name "compile-" agent-workspace-test-tmp) t))))
    (pcase-dolist (`(,name . ,forms) files)
      (with-temp-file (expand-file-name name dir)
        (insert ";;; " name " --- x  -*- lexical-binding: t; -*-\n" forms "\n")))
    dir))

(defun agent-workspace-test-compile--command (&rest files)
  "The command compiling FILES of the current folder."
  (append (list "bash" agent-workspace-test-compile--script
                (expand-file-name invocation-name invocation-directory)
                "-Q" "--batch" "--eval" "(setq load-prefer-newer t)" "-L" "." "--")
          files))

(defun agent-workspace-test-compile--run (dir jobs &rest files)
  "FILES of DIR compiled, JOBS at a time: (STATUS . OUTPUT)."
  (with-temp-buffer
    (let* ((default-directory dir)
           (process-environment (cons (format "JOBS=%d" jobs) process-environment))
           (command (apply #'agent-workspace-test-compile--command files))
           (status (apply #'call-process (car command) nil t nil (cdr command))))
      (cons status (buffer-string)))))

(defun agent-workspace-test-compile--waiting (name other seconds)
  "Forms noting NAME.started as they're compiled, then waiting for OTHER.started.
They fail after SECONDS."
  (format "(eval-when-compile
  (write-region \"\" nil \"%s.started\")
  (let ((n 0))
    (while (not (file-exists-p \"%s.started\"))
      (when (> (setq n (1+ n)) %d) (error \"%s compiled by itself\"))
      (sleep-for 0.05))))" name other (* 20 seconds) name))

;; ====== TESTS ======

(ert-deftest agent-workspace-compile/several-at-once ()
  "JOBS files are compiled at once: two that wait for each other pass.
With JOBS=1 the first is compiled by itself."
  (cl-flet ((files (seconds)
              (list (cons "a.el" (agent-workspace-test-compile--waiting "a" "b" seconds))
                    (cons "b.el" (agent-workspace-test-compile--waiting "b" "a" seconds)))))
    (let* ((dir (apply #'agent-workspace-test-compile--folder (files 10)))
           (run (agent-workspace-test-compile--run dir 2 "a.el" "b.el")))
      (should (equal (car run) 0))
      (should (string-match-p "^Compiled 2 files (.*, 2 at a time)$" (cdr run)))
      (should (file-exists-p (expand-file-name "a.elc" dir)))
      (should (file-exists-p (expand-file-name "b.elc" dir))))
    (let ((run (agent-workspace-test-compile--run
                (apply #'agent-workspace-test-compile--folder (files 1)) 1 "a.el" "b.el")))
      (should (equal (car run) 1))
      (should (string-match-p "a compiled by itself" (cdr run)))
      (should-not (string-match-p "b compiled by itself" (cdr run))))))

(ert-deftest agent-workspace-compile/a-warning-fails-it ()
  "A file with a warning fails the run: named, its output whole, said last.
The others are compiled, and it keeps no old .elc."
  (let* ((dir (agent-workspace-test-compile--folder
               '("a.el" . "(defun a-one () (a-undefined))")
               '("a.elc" . "")
               '("b.el" . "(eval-when-compile (message \"b says one\") (message \"b says two\"))")
               '("c.el" . "(defun c-one () 1)")))
         (run (agent-workspace-test-compile--run dir 3 "a.el" "b.el" "c.el")))
    (should (equal (car run) 1))
    (should (string-match-p (concat "\\`====== b\\.el ======\nb says one\nb says two\n"
                                    "====== a\\.el ======\n\\(?:.*\n\\)*.*a-undefined.*\n"
                                    "\\(?:.*\n\\)*Not compiled, 1 of 3 files:\n  a\\.el (exit status 1)\n\\'")
                            (cdr run)))
    (should-not (file-exists-p (expand-file-name "a.elc" dir)))
    (should (file-exists-p (expand-file-name "b.elc" dir)))
    (should (file-exists-p (expand-file-name "c.elc" dir)))))

(ert-deftest agent-workspace-compile/whatever-the-order ()
  "A file loads the others from their source, not their .elc.
Not an old one, nor one just made: b.el passes thanks to what a.el loads
only to compile, before a.el, after it, and with the .elc of a run before."
  (let ((dir (agent-workspace-test-compile--folder
              '("a.el" . "(eval-when-compile (require 'm))\n(provide 'a)")
              '("b.el" . "(require 'a)\n(defun b-one () (m-twice 2))")
              '("m.el" . "(defmacro m-twice (n) `(* 2 ,n))\n(provide 'm)"))))
    (dolist (files '(("a.el" "b.el" "m.el") ("b.el" "a.el" "m.el") ("m.el" "a.el" "b.el")))
      (should (equal (car (apply #'agent-workspace-test-compile--run dir 1 files)) 0))
      (should (file-exists-p (expand-file-name "a.elc" dir))))
    ;; What it would be with a.elc there: the test's files do tell.
    (let ((default-directory dir))
      (should-not (equal 0 (call-process (expand-file-name invocation-name invocation-directory) nil nil nil
                                         "-Q" "--batch" "-L" "." "--eval" "(setq byte-compile-error-on-warn t)"
                                         "-f" "batch-byte-compile" "b.el"))))))

(ert-deftest agent-workspace-compile/stopped ()
  "Stopped (TERM), its Emacs is stopped too, and nothing is written."
  (let* ((dir (agent-workspace-test-compile--folder
               '("a.el" . "(eval-when-compile
  (write-region (number-to-string (emacs-pid)) nil \"pid.new\")
  (rename-file \"pid.new\" \"pid\")
  (sleep-for 60))")))
         (pid-file (expand-file-name "pid" dir))
         (process (let ((default-directory dir))
                    (make-process :name "compile" :connection-type 'pipe
                                  :command (agent-workspace-test-compile--command "a.el"))))
         (wait (lambda (done)
                 (let ((n 0))
                   (while (and (not (funcall done)) (< (setq n (1+ n)) 400))
                     (accept-process-output nil 0.05))
                   (funcall done))))
         pid)
    (unwind-protect
        (progn
          (should (funcall wait (lambda () (file-exists-p pid-file))))
          (setq pid (string-to-number (with-temp-buffer (insert-file-contents pid-file) (buffer-string))))
          (signal-process process 'TERM)
          (should (funcall wait (lambda () (not (process-live-p process)))))
          (should (equal (process-exit-status process) 130))
          (should (funcall wait (lambda () (not (process-attributes pid)))))
          (should-not (file-exists-p (expand-file-name "a.elc" dir))))
      (when (process-live-p process) (delete-process process))
      (when (and pid (process-attributes pid)) (signal-process pid 'KILL)))))

(provide 'agent-workspace-compile-tests)
;;; agent-workspace-compile-tests.el ends here
