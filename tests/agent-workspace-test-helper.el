;;; agent-workspace-test-helper.el --- What Agent workspace's tests share  -*- lexical-binding: t; -*-

;;; Commentary:

;; Loaded first by `make test', in `emacs -Q --batch': the agent workspace
;; loaded with its parts, Agent UI's and agent-shell, every folder they
;; write to in a temp folder of the run's own (nothing written to the
;; user's Emacs directory, nor to their git config), and the tools the
;; tests share: one window on *scratch* before and after a test, waits
;; with timers and processes running, throwaway git and Beads projects (bd
;; init, copied from a template made once a run), a stand-in bd answering at
;; once (tests/stand-in-bd.pl), the four first starter
;; roles and two crews of them (fixtures/: so a starter added doesn't
;; change what the tests of how roles are listed expect), no starter
;; monitor in a crew unless a test asks, no scaling unless its crew.json
;; turns it on, and a stand-in agent
;; (tests/stand-in.el, agent-shell's mock agent kind running it). What a
;; test leaves running is ended as this Emacs exits.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'json)

;; ====== FOLDERS ======

(defconst agent-workspace-test-dir
  (file-name-directory (or load-file-name buffer-file-name))
  "The tests' folder.")

(defconst agent-workspace-test-root (expand-file-name "../" agent-workspace-test-dir)
  "The package's folder.")

(defconst agent-workspace-test-tmp
  (file-name-as-directory
   (file-truename (or (getenv "TEST_TMP") (make-temp-file "agent-workspace-tests-" t))))
  "This run's temp folder (its true name: buffers visit files by theirs).")

(defun agent-workspace-test-tmp-file (name)
  "NAME in the run's temp folder, its folders made."
  (let ((file (expand-file-name name agent-workspace-test-tmp)))
    (make-directory (file-name-directory file) t)
    file))

;; Their folders (`locate-user-emacs-file') in the temp folder. Agent UI's
;; trust file set before it loads (its defcustom keeps it): declared.
(defvar agent-ui-trust-file)
(setq user-emacs-directory (agent-workspace-test-tmp-file "emacs.d/")
      agent-ui-trust-file (agent-workspace-test-tmp-file "emacs.d/agent-ui/trusted.eld")
      temporary-file-directory (agent-workspace-test-tmp-file "tmp/")
      find-file-visit-truename t
      vc-follow-symlinks t)

;; Nothing compiled to native code as it loads (processes of their own).
;; Declared: an Emacs built without native compilation hasn't them.
(defvar native-comp-jit-compilation)
(defvar native-comp-enable-subr-trampolines)
(setq native-comp-jit-compilation nil
      native-comp-enable-subr-trampolines nil)

;; git: none of the user's settings (their hooks, signing), nor the
;; system's; a test's repository says who commits.
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; Run from a crew's agent, none of its environment: a test's bd on its
;; own project's issues, not the agent's (BEADS_DIR: bd init refused
;; there), and bin/agent-workspace asking as no agent unless a test says
;; (AGENT_WORKSPACE_AGENT: an agent no test's crew has).
(setenv "BEADS_DIR")
(setenv "BEADS_DB")
(setenv "AGENT_WORKSPACE_AGENT")
(setenv "AGENT_WORKSPACE_PROJECT")

;; ====== NO FILE WATCHES ======

;; Batch Emacs never delivers file-notify's events: they wait in its input
;; queue, read only by a later `read-event' (a question there, asking
;; forever). On Emacs 29 and 30 one waiting also stops every process's
;; sentinel while Emacs waits (`accept-process-output'): its descriptor is
;; the keyboard's, never read then, and Emacs runs sentinels only once no
;; input waits (fixed in Emacs 31). No watch made: a test that changes what
;; one watches calls its callback itself.
(advice-add 'file-notify-add-watch :override #'ignore)

;; ====== LOADED ======

(add-to-list 'load-path agent-workspace-test-root)
(add-to-list 'load-path agent-workspace-test-dir)
(require 'server)
(require 'agent-shell)
(require 'agent-shell-mock-agent)
(require 'agent-ui)
(require 'agent-ui-parts)
(agent-ui-mode 1)
(require 'agent-workspace)
;; Its parts, loaded when first used otherwise: not while a test fakes
;; one of their functions (loaded then, it would replace it).
(require 'agent-workspace-parts)
(agent-workspace-mode 1)

;; A test's server leaves nothing to stop as this Emacs exits.
;; `server-start' puts `server-force-stop' on `kill-emacs-hook', and
;; nothing takes it off: run once the test's `let' of `server-name' and
;; `server-socket-dir' is over, it stops the server their global values
;; name, and deletes its socket when it doesn't answer at once (an Emacs
;; busy): the user's, were this Emacs's socket folder theirs.  A test
;; stops its server itself.
(advice-add 'server-start :after
            (lambda (&rest _) (remove-hook 'kill-emacs-hook #'server-force-stop))
            '((name . agent-workspace-test-server-start)))

;; The issue list as wide as `agent-workspace-issues-width' in a test's
;; frame (most are 220 columns): the layouts' tests expect it so. The
;; share's own tests set it.
(setq agent-workspace-issues-share nil)

;; No pulse on the stage: the layouts' tests expect the agents' bars alone.
;; The pulse's own tests set it.
(setq agent-workspace-pulse nil)

;; No Activity panel on the stage either, for the same reason: the room's
;; tests and the panel's set it.
(defvar agent-workspace--activity-pane-shown)
(setq agent-workspace--activity-pane-shown nil)

;; A test's crew isn't scaled unless its crew.json says so: no worker added
;; that the test doesn't expect, no flow's bar on the stage for scaling
;; alone.  Its default, on, has its own tests.
(defvar agent-workspace-test-scaling-default nil
  "Non-nil: a crew whose crew.json doesn't say is scaled, as outside the tests.")

(declare-function agent-workspace--scaling-switch "agent-workspace-scaling")
(declare-function agent-workspace--crew-settings "agent-workspace-saved")
(declare-function agent-workspace--crew-project-settings "agent-workspace-saved")

(advice-add 'agent-workspace--scaling-on-p :before-while
            (lambda (project)
              (or agent-workspace-test-scaling-default
                  (agent-workspace--scaling-switch (agent-workspace--crew-settings project))
                  (agent-workspace--scaling-switch (agent-workspace--crew-project-settings project))))
            '((name . agent-workspace-test-scaling-default)))

;; The stand-in agent, as agent-shell's mock agent kind runs it.
(defconst agent-workspace-test-stand-in (expand-file-name "stand-in.el" agent-workspace-test-dir)
  "The stand-in agent.")

(setq agent-shell-mock-agent-acp-command
      (list (expand-file-name invocation-name invocation-directory)
            "--batch" "-Q" (concat "--init-directory=" (agent-workspace-test-tmp-file "mock-acp-home/"))
            "-l" agent-workspace-test-stand-in "-f" "mock-acp-main"))

;; The stand-in, two kinds of agent of the crew's (after the others: the
;; tests of a role's kind: list them first): mock, its modes Claude Code's
;; as it lists them, starting in auto; mock-claude, given Claude Code's
;; options as Claude Code is.
(dolist (kind `((mock :config agent-shell-mock-agent-make-agent-config :modes ,agent-workspace-modes :mode "auto")
                (mock-claude :config agent-shell-mock-agent-make-agent-config :claude-code t)))
  (add-to-list 'agent-workspace-kinds kind t))

;; ====== ONE WINDOW ======

(defun agent-workspace-test-reset ()
  "One plain window, on *scratch*; the buffers tests made killed.
A worktree a test left being removed is waited for: not in the next test."
  (when (fboundp 'agent-workspace--removing-wait)
    (agent-workspace--removing-wait 10))
  ;; Side panels first: `delete-other-windows' can't make one the only window.
  (dolist (window (window-list nil 'nomini))
    (when (window-parameter window 'window-side)
      (let ((ignore-window-parameters t))
        (ignore-errors (delete-window window)))))
  (select-window (frame-first-window))
  (let ((ignore-window-parameters t))
    (delete-other-windows))
  ;; A side window left alone can't be deleted: a window configuration puts
  ;; a window back with the parameters it had when deleted (a workspace's
  ;; side window then), and no test after could split it.
  (dolist (parameter (window-parameters))
    (set-window-parameter nil (car parameter) nil))
  (set-window-dedicated-p nil nil)
  (switch-to-buffer (get-buffer-create "*scratch*"))
  (dolist (buffer (buffer-list))
    ;; Killing one can kill others (a session's canvases...).
    (unless (or (not (buffer-live-p buffer))
                (eq buffer (current-buffer))
                (string-prefix-p " " (buffer-name buffer))
                (member (buffer-name buffer) '("*Messages*" "*scratch*")))
      (let ((kill-buffer-query-functions nil))
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

;; ====== THE FRAME'S SIZE ======

(defconst agent-workspace-test-frame-fixed
  (condition-case err
      (progn (set-frame-size (selected-frame) 80 25)
             ;; Pending as Emacs starts: put into effect by the first wait,
             ;; it would undo the size the first test asks for.
             (accept-process-output nil 0.01)
             nil)
    (error (error-message-string err)))
  "Why this Emacs can't size its frame in batch mode, or nil.
Emacs 32's batch frame is a tty's root frame, sized as its terminal:
`set-frame-size' refuses (Bug#82248).")

(defun agent-workspace-test-frame-size (width height)
  "The frame WIDTH columns by HEIGHT lines, as a test lays its windows out;
the test skipped where Emacs can't size it (`agent-workspace-test-frame-fixed')."
  (when agent-workspace-test-frame-fixed
    (ert-skip (format "A layout of %sx%s: %s" width height agent-workspace-test-frame-fixed)))
  (set-frame-size (selected-frame) width height))

(defmacro agent-workspace-test-with-reset (&rest body)
  "BODY from one window on *scratch*, and again after."
  (declare (indent 0))
  `(progn (agent-workspace-test-reset)
          (unwind-protect (progn ,@body)
            (agent-workspace-test-reset))))

;; ====== WAITING ======

(defun agent-workspace-test--pump (seconds)
  "Up to SECONDS of Emacs at work: a redisplay, timers, processes' output."
  (redisplay t)
  (accept-process-output nil seconds))

(defun agent-workspace-test-wait-for (predicate &optional timeout)
  "Wait until PREDICATE returns non-nil, TIMEOUT seconds at most (10).
Timers, redisplay and processes run meanwhile.  Its value, or nil."
  (let ((end (+ (float-time) (or timeout 10)))
        value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (agent-workspace-test--pump 0.01))
    value))

(defun agent-workspace-test-settled ()
  "Wait until nothing is made, opened or removed in the background."
  (should (agent-workspace-test-wait-for
           (lambda () (and (hash-table-empty-p agent-workspace--making)
                           (hash-table-empty-p agent-workspace--opening)
                           (hash-table-empty-p agent-workspace--removing)
                           (hash-table-empty-p agent-workspace--giving)))
           20)))

(defun agent-workspace-test-answer (dir)
  "The request in DIR answered: its reply's text, waited for if it's later."
  (let ((reply (expand-file-name "reply" dir)))
    (pcase (agent-workspace-request dir)
      ('later (should (agent-workspace-test-wait-for (lambda () (file-exists-p reply)) 20)))
      (answer (should (eq answer t))))
    (with-temp-buffer
      (insert-file-contents reply)
      (buffer-string))))

(defvar agent-workspace--making)
(defvar agent-workspace--opening)
(defvar agent-workspace--giving)

(defun agent-workspace-test-due-timers ()
  "The timers due now run (and those they start for now), as Emacs runs
them, without waiting: a wait gives the batch frame its own size back."
  (dotimes (_ 5)
    (dolist (timer (copy-sequence timer-list))
      (when (and (memq timer timer-list) (time-less-p (timer--time timer) nil))
        (timer-event-handler timer)))))

(defun agent-workspace-test-sleep (seconds)
  "Let SECONDS pass, timers and processes running."
  (let ((end (+ (float-time) seconds)))
    (while (< (float-time) end)
      (agent-workspace-test--pump (min 0.05 (max 0.001 (- end (float-time))))))))

;; ====== STAND-IN FILE WATCHES ======

(defmacro agent-workspace-test-with-watches (&rest body)
  "BODY with stand-in file watches, `live' those there.
\(DESCRIPTOR FILE CALLBACK) each, a descriptor the lowest number free, as
kqueue's."
  (declare (indent 0))
  `(let ((live nil))
     (cl-letf (((symbol-function 'file-notify-add-watch)
                (lambda (file _flags callback)
                  (let ((descriptor (seq-find (lambda (n) (not (assq n live))) (number-sequence 1 100))))
                    (push (list descriptor file callback) live)
                    descriptor)))
               ((symbol-function 'file-notify-valid-p) (lambda (descriptor) (and (assq descriptor live) t)))
               ((symbol-function 'file-notify-rm-watch)
                (lambda (descriptor) (setq live (assq-delete-all descriptor live)))))
       ,@body)))

(defun agent-workspace-test-watches (live file)
  "LIVE's watches on FILE."
  (seq-filter (lambda (watch) (equal (nth 1 watch) file)) live))

(defun agent-workspace-test-watches-tell (watches &rest actions)
  "The callbacks of WATCHES called with each of ACTIONS: how many watches."
  (dolist (watch watches)
    (dolist (action actions)
      (funcall (nth 2 watch) (list (car watch) action (nth 1 watch)))))
  (length watches))

;; ====== PROCESSES ======

(defun agent-workspace-test-process-sentinel (process _event)
  "A test's PROCESS's sentinel: it ended, all its output read.
A process is no longer live as soon as it exits, its last output maybe
still unread; Emacs reads what's left before it runs the sentinel."
  (unless (process-live-p process)
    (process-put process 'agent-workspace-test-ended t)))

(defun agent-workspace-test-process-ended-p (process)
  "Whether PROCESS, made with `agent-workspace-test-process-sentinel', ended."
  (process-get process 'agent-workspace-test-ended))

(defun agent-workspace-test--no-process-left-h ()
  "What a test left running under this Emacs ended, as it exits.
Told to (TERM), then killed if it's still there a second later.  Last in
`kill-emacs-hook': the crews' sessions end first."
  (let ((left (seq-remove (lambda (process) (eql (car process) (emacs-pid)))
                          (agent-workspace--process-tree (emacs-pid) (agent-workspace--process-table))))
        (deadline (+ (float-time) 1.0)))
    (dolist (process left)
      (when (agent-workspace--alive-p process)
        (signal-process (car process) 'SIGTERM)))
    (while (and (seq-some #'agent-workspace--alive-p left) (< (float-time) deadline))
      (sleep-for 0.02))
    (agent-workspace--reap left)))

(add-hook 'kill-emacs-hook #'agent-workspace-test--no-process-left-h 95)

;; ====== FILES ======

(defun agent-workspace-test-json-lines (file)
  "FILE's lines, a JSON object each (JSON Lines), as plists.
Null and false nil, arrays lists; nil if there's no FILE.  Only the
lines ended: another process appending to FILE (a stand-in agent's log)
may be writing its last one as it's read."
  (when (file-exists-p file)
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-max))
      (skip-chars-backward "^\n")
      (mapcar (lambda (line) (json-parse-string line :object-type 'plist :null-object nil :false-object nil
                                                :array-type 'list))
              (split-string (buffer-substring (point-min) (point)) "\n" t)))))

;; ====== GIT AND BEADS ======

(defvar agent-workspace-test--bd-templates nil
  "Projects `bd init' made, to copy: (ARGS . FOLDER) each.")

(defun agent-workspace-test--call (program &rest args)
  "Run PROGRAM with ARGS in `default-directory'.
An error with its output if it fails."
  (with-temp-buffer
    (let ((status (apply #'call-process program nil t nil args)))
      (unless (eql status 0)
        (error "%s %s: %s" program (string-join args " ") (string-trim (buffer-string)))))))

;; ====== A SLOW GIT ======

(defmacro agent-workspace-test-with-slow-git (seconds &rest body)
  "BODY with a git whose `worktree add' waits SECONDS first.
SECONDS: a number, or (NUMBER COMMAND), COMMAND waiting in its place
\(\"worktree remove\").  (waited REGEXP), (asked REGEXP): how many of the git
commands Emacs waited for, and of all it ran, start with REGEXP (\"worktree
add\").  (failing ON): COMMAND fails from now on, or no longer."
  (declare (indent 1) (debug t))
  `(let* ((git (executable-find "git"))
          (slow ',(if (consp seconds) seconds (list seconds "worktree add")))
          (bin (make-temp-file (agent-workspace-test-tmp-file "slow-git-") t))
          (log (expand-file-name "log" bin))
          (waiting nil)
          (run (symbol-function 'process-file)))
     (write-region (format "#!/bin/sh\necho \"$*\" >>'%s'\ncase \"$1 $2\" in '%s') sleep %s
[ -e '%s/fails' ] && { echo 'fatal: disk on fire' >&2; exit 1; };; esac\nexec '%s' \"$@\"\n"
                           log (cadr slow) (car slow) bin git)
                   nil (expand-file-name "git" bin) nil 'silent)
     (write-region "" nil log nil 'silent)
     (set-file-modes (expand-file-name "git" bin) #o755)
     (let ((exec-path (cons bin exec-path)))
       (cl-letf (((symbol-function 'process-file)
                  (lambda (program &optional infile buffer display &rest args)
                    (when (equal program "git") (push (string-join args " ") waiting))
                    (apply run program infile buffer display args))))
         (cl-flet ((waited (regexp) (seq-count (lambda (line) (string-match-p (concat "\\`" regexp) line)) waiting))
                   (asked (regexp)
                     (with-temp-buffer
                       (insert-file-contents log)
                       (how-many (concat "^" regexp) (point-min))))
                   (failing (on)
                     (let ((file (expand-file-name "fails" bin)))
                       (if on (write-region "" nil file nil 'silent) (delete-file file)))))
           (ignore #'waited #'asked #'failing)
           ,@body)))))

(defun agent-workspace-test-git-user ()
  "`default-directory', a git repository, commits as a test user.
In its own config: its copies too, and git run by the code under test."
  (agent-workspace-test--call "git" "config" "user.name" "T")
  (agent-workspace-test--call "git" "config" "user.email" "t@t"))

(defun agent-workspace-test-worktree-entry (project dir)
  "PROJECT's worktree DIR as git lists it, or nil."
  (agent-workspace--git-run (agent-workspace--worktree-entry-steps project dir) project))

(defun agent-workspace-test-bd-init-check ()
  "An error if bd init, just run in `default-directory', left anything
uncommitted."
  (when-let* ((left (process-lines "git" "status" "--porcelain")))
    (error "Bd init left these uncommitted in %s: %s" default-directory (string-join left ", "))))

(defun agent-workspace-test-bd-init (&rest args)
  "Make `default-directory' a bd project, as `bd init ARGS' there would.
A folder, empty or a new git repository: copied from the one bd init
made in a template folder, the first time this process asked for ARGS."
  (let* ((dir (file-name-as-directory (expand-file-name default-directory)))
         (template (or (cdr (assoc args agent-workspace-test--bd-templates))
                       (let ((folder (file-name-as-directory
                                      (make-temp-file (agent-workspace-test-tmp-file "bd-template-") t))))
                         (let ((default-directory folder))
                           (agent-workspace-test--call "git" "init" "-q")
                           (agent-workspace-test-git-user)
                           (apply #'agent-workspace-test--call "bd" "init" args)
                           (agent-workspace-test-bd-init-check))
                         (push (cons args folder) agent-workspace-test--bd-templates)
                         folder))))
    ;; Its own repository (a git init there) replaced by the template's.
    (when (file-exists-p (expand-file-name ".git" dir))
      (delete-directory (expand-file-name ".git" dir) t))
    (agent-workspace-test--call "cp" "-R" (concat template ".") dir)
    (let ((default-directory dir))
      (agent-workspace-test--call "git" "config" "core.hooksPath"
                                  (expand-file-name ".beads/hooks" (file-truename dir))))))

;; ====== A STAND-IN BD ======
;; tests/stand-in-bd.pl: bd's commands the agent workspace runs, answered at
;; once (Perl: started in a few milliseconds, where bd takes most of a
;; second), from a JSON file in the project's .beads.  For the tests of what
;; the agent workspace does with bd's answers; a few stay on the real bd,
;; end to end.

(defconst agent-workspace-test-stand-in-bd (expand-file-name "stand-in-bd.pl" agent-workspace-test-dir)
  "The stand-in bd.")

(defvar agent-workspace-test--stand-in-bd-bin nil
  "A folder with the stand-in bd as bd, made once a run.")

(defun agent-workspace-test-stand-in-bd-bin ()
  "A folder whose bd is the stand-in bd: its folder's name."
  (or agent-workspace-test--stand-in-bd-bin
      (let* ((bin (file-name-as-directory (agent-workspace-test-tmp-file "stand-in-bd/")))
             (bd (expand-file-name "bd" bin)))
        (make-directory bin t)
        (with-temp-file bd
          (insert "#!/bin/sh\nexec perl " (shell-quote-argument agent-workspace-test-stand-in-bd) " \"$@\"\n"))
        (set-file-modes bd #o755)
        (setq agent-workspace-test--stand-in-bd-bin bin))))

(defmacro agent-workspace-test-with-stand-in-bd (&rest body)
  "BODY with the stand-in bd as bd, Emacs's and its processes'
\(`exec-path' and PATH: a stand-in agent's bd too); skipped without perl."
  (declare (indent 0))
  `(progn
     (skip-unless (executable-find "perl"))
     (let ((exec-path (cons (agent-workspace-test-stand-in-bd-bin) exec-path))
           (process-environment (cons (concat "PATH=" (agent-workspace-test-stand-in-bd-bin)
                                              path-separator (getenv "PATH"))
                                      process-environment)))
       ,@body)))

(defun agent-workspace-test-stand-in-bd-init ()
  "`default-directory', a git repository, its issues the stand-in bd's:
a .beads folder, out of git (so not in its worktrees: bd there finds
this one, as the real bd does)."
  (make-directory ".beads" t)
  (let ((exclude (expand-file-name ".git/info/exclude")))
    (make-directory (file-name-directory exclude) t)
    (write-region ".beads/\n" nil exclude t 'silent)))

;; ====== FLOWS ======
;; A project's flows, for the tests of what's made of them (flows.el,
;; flow-prompt.el): Agent workflow, which reads them, stood in for.

(defconst agent-workspace-test-flows--data
  '(("alert" :name "alert"
     :jobs (("investigate" :name "investigate" :role "investigator"
             :outcomes (("fix" flow ("ticket" "open")) ("verify" flow ("verify" "reproduce"))
                        ("both" flow ("ticket" "open") ("verify" "reproduce")) ("nothing" . end)))))
    ("ticket" :name "ticket"
     :jobs (("open" :name "open" :role "user" :outcomes (("done" . continue)))
            ("build" :name "build" :needs ("open") :role "builder" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer" :outcomes (("done" . continue)))
            ("approve" :name "approve" :needs ("review") :role "user"
             :outcomes (("approved" . continue) ("changes" rerun "build")))
            ("publish" :name "publish" :needs ("approve") :role "reviewer"
             :outcomes (("published" flow ("ticket" "check")) ("conflict" rerun "build") ("red" rerun "build")))
            ("check" :name "check" :role "user" :outcomes (("checked" flow ("ticket" "ready"))))
            ("ready" :name "ready" :role "reviewer" :outcomes (("done" . continue)))))
    ("verify" :name "verify"
     :jobs (("reproduce" :name "reproduce" :role "tester" :outcomes (("done" . continue)))))
    ("workspace-change" :name "workspace-change"
     :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
            ("review" :name "review" :needs ("build") :role "reviewer"
             :outcomes (("ok" goto "merge") ("ask" . continue)))
            ("decide" :name "decide" :needs ("review") :role "user"
             :outcomes (("approved" . continue) ("changes" rerun "build")))
            ("merge" :name "merge" :needs ("decide") :role "reviewer" :outcomes (("done" . continue)))))
    ("audit" :name "audit" :jobs (("scan" :name "scan" :workflow "scan" :outcomes (("done" . continue))))))
  "The flows as `agent-workflow-flows' gives them, and one of a workflow.")

(defconst agent-workspace-test-flows--shipped
  '("shipped" :name "shipped"
    :jobs (("build" :name "build" :role "builder" :outcomes (("done" . continue)))
           ("review" :name "review" :needs ("build") :role "reviewer"
            :outcomes (("approved" . continue) ("changes" rerun "build")))
           ("publish" :name "publish" :needs ("review") :kind run :command "scripts/publish.sh"
            :outcomes (("done" . continue) ("failed" rerun "build")))
           ("merge" :name "merge" :needs ("publish") :kind merge :suite "make test"
            :outcomes (("done" . end) ("failed" rerun "build")))))
  "A flow whose last two steps code does, as `agent-workflow-flows' gives it.")

(defconst agent-workspace-test-flows--shipped-file
  "description: Shipped.
jobs:
  build:
    role: builder
  review:
    needs: build
    role: reviewer
    outcomes:
      approved: continue
      changes: rerun build
  publish:
    needs: review
    run: scripts/publish.sh
    outcomes:
      done: continue
      failed: rerun build
  merge:
    needs: publish
    uses: merge
    with:
      suite: make test
    outcomes:
      done: end
      failed: rerun build
"
  "Its file.")

(defun agent-workspace-test-flows-code-steps-p ()
  "Non-nil if the Agent workflow there reads the steps that code does.
One from before them has errors for a file with some."
  (let ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "code-steps-") t))))
    (require 'agent-workflow)
    (write-region agent-workspace-test-flows--shipped-file nil (expand-file-name "shipped.yml" dir) nil 'silent)
    (and (car (agent-workspace--flows-parsed dir :project nil)) t)))

(defun agent-workspace-test-flows-on (flow job label)
  "FLOW, (NAME . PLIST), with its JOB's commands run on a machine with LABEL."
  (cons (car flow)
        (plist-put (copy-sequence (cdr flow)) :jobs
                   (mapcar (lambda (its) (if (equal (car its) job) (append its (list :runs-on label)) its))
                           (plist-get (cdr flow) :jobs)))))

(defun agent-workspace-test-flows-runs-on-p ()
  "Non-nil if the Agent workflow there reads a step's runs-on:.
One from before it ignores it, with a warning."
  (let ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "runs-on-") t))))
    (require 'agent-workflow)
    (write-region (string-replace "    uses: merge\n" "    uses: merge\n    runs-on: heavy\n" agent-workspace-test-flows--shipped-file)
                  nil (expand-file-name "shipped.yml" dir) nil 'silent)
    (when-let* ((flow (cdar (car (agent-workspace--flows-parsed dir :project nil)))))
      (equal (plist-get (agent-workspace--flow-job flow "merge") :runs-on) "heavy"))))

(defun agent-workspace-test-flows-batch-p ()
  "Non-nil if the Agent workflow there reads a command's batch:.
One from before it ignores it, with a warning."
  (let ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "batch-") t)))
        (run "    run: scripts/publish.sh\n"))
    (require 'agent-workflow)
    (write-region (string-replace run (concat run "    batch: 4\n") agent-workspace-test-flows--shipped-file)
                  nil (expand-file-name "shipped.yml" dir) nil 'silent)
    (when-let* ((flow (cdar (car (agent-workspace--flows-parsed dir :project nil)))))
      (eql (plist-get (agent-workspace--flow-job flow "publish") :batch) 4))))

(defconst agent-workspace-test-flows--roles
  '(("builder" :labels ("build") :hands-to ("reviewer")) ("reviewer" :labels ("review"))
    ("tester" :labels ("test")) ("investigator" :labels ("investigation")))
  "The project's roles.")

(defmacro agent-workspace-test-flows (flows &rest body)
  "BODY in a project \"/p/\" with FLOWS, and no crew but a reviewer."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _project) ,flows))
             ((symbol-function 'agent-workspace-roles) (lambda (&optional _project) agent-workspace-test-flows--roles))
             ((symbol-function 'agent-workspace--crew-has-p) (lambda (_project role) (equal role "reviewer"))))
     ,@body))

(defmacro agent-workspace-test-flows-broken (name &rest body)
  "BODY with the file of the project's flow NAME having two errors.
A warning before them, as `agent-workflow-flows' gives them all."
  (declare (indent 1))
  `(let ((file (format "/p/.agent-workspace/flows/%s.yml" ,name)))
     (cl-letf (((symbol-function 'agent-workspace-flow-problems)
                (lambda (&optional _project)
                  (mapcar (pcase-lambda (`(,level ,line ,what))
                            (list level (format "%s:%d: %s" file line what) file line what))
                          '((warning 1 "no description") (error 7 "role bulder: no such role (builder, user)")
                            (error 9 "role revewer: no such role (builder, user)"))))))
       ,@body)))

;; ====== THE FOUR FIRST STARTERS ======
;; The four first starters alone (builder, investigator, reviewer, scribe, as
;; they were: copies in fixtures/starters/), for the tests of how roles are
;; listed, picked and checked, so a starter added doesn't change what they
;; expect; and two starter crews of them (pair: scribe, builder; review:
;; scribe, builder 2, reviewer; in fixtures/crews/), the shipped ones naming
;; roles they don't have.  The starters themselves are tested as they ship.

(defconst agent-workspace-test-four-starters (expand-file-name "fixtures/starters/" agent-workspace-test-dir)
  "The four first starters, as they were.")

(defconst agent-workspace-test-two-crews (expand-file-name "fixtures/crews/" agent-workspace-test-dir)
  "Two starter crews of the four first starters: pair, review.")

;; The starter monitors (starters/monitors/) not in the tests' crews, which
;; expect none they didn't make: their own tests bind it to them, as they
;; ship.
(defvar agent-workspace-starter-monitors-directory)
(setq agent-workspace-starter-monitors-directory nil)

(defconst agent-workspace-test-starter-monitors (expand-file-name "starters/monitors/" agent-workspace-test-root)
  "The starter monitors, as they ship.")

(defmacro agent-workspace-test-with-four-starters (&rest body)
  "BODY with only the four first starters and two crews of them.
The roles and crews read anew."
  (declare (indent 0))
  `(let ((agent-workspace-starter-roles-directory agent-workspace-test-four-starters)
         (agent-workspace-starter-crews-directory agent-workspace-test-two-crews)
         (agent-workspace--roles-cache (make-hash-table :test #'equal))
         (agent-workspace--crew-specs-cache (make-hash-table :test #'equal)))
     ,@body))

(defun agent-workspace-test-warned (function)
  "What `*Warnings*' shows of calling FUNCTION, its lines.
Emacs's own warnings with them, one about a warning's level say."
  (when (get-buffer "*Warnings*") (kill-buffer "*Warnings*"))
  (let ((inhibit-message t))
    (funcall function))
  (when (get-buffer "*Warnings*")
    (with-current-buffer "*Warnings*"
      (prog1 (split-string (buffer-string) "\n" t)
        (kill-buffer)))))

;; ====== A THEME'S COLOURS ======

;; The faces' colours for real, not `agent-ui-color' replaced: which are lost
;; in the background is the theme's to say.
(defmacro agent-workspace-test-with-theme (background text faces &rest body)
  "BODY with the default face BACKGROUND and TEXT, FACES' foregrounds set.
FACES: (FACE . COLOUR)...; the other ANSI ones doom-one's, those of our
own their colour for a dark background.  Put back after.  Colours as they
are: batch Emacs takes the nearest of 8."
  (declare (indent 3))
  `(let* ((faces (append ,faces
                         '((ansi-color-blue . "#51afef") (ansi-color-magenta . "#c678dd")
                           (ansi-color-green . "#98be65") (ansi-color-yellow . "#ecbe7b")
                           (ansi-color-cyan . "#46d9ff") (ansi-color-red . "#ff6c6b")
                           (ansi-color-white . "#bbc2cf") (ansi-color-black . "#1b2229"))
                         (mapcar (lambda (colour)
                                   (let ((face (agent-workspace-colour-face colour)))
                                     (cons face (plist-get (cdr (assq t (face-default-spec face))) :foreground))))
                                 (nthcdr 8 agent-workspace-colours))))
          (faces (seq-uniq faces (lambda (a b) (eq (car a) (car b)))))
          (before (mapcar (lambda (face) (cons (car face) (face-attribute (car face) :foreground))) faces))
          (default (list (face-attribute 'default :background) (face-attribute 'default :foreground))))
     (cl-letf (((symbol-function 'color-name-to-rgb)
                (lambda (colour &rest _)
                  (mapcar (lambda (part) (/ part 65535.0)) (color-values-from-color-spec colour))))
               ((symbol-function 'color-defined-p) (lambda (colour &rest _) (color-values-from-color-spec colour))))
       (unwind-protect
           (progn
             (set-face-attribute 'default nil :background ,background :foreground ,text)
             (pcase-dolist (`(,face . ,colour) faces) (set-face-attribute face nil :foreground colour))
             ,@body)
         (set-face-attribute 'default nil :background (car default) :foreground (cadr default))
         (pcase-dolist (`(,face . ,colour) before) (set-face-attribute face nil :foreground colour))))))

(defun agent-workspace-test-role-colours-seen (drawn)
  "Check that a role's colour can be read, by DRAWN, in a dark theme and a light.
DRAWN: a function of the role's colour (\"black\"), the foreground it's drawn in.
One lost in the background is drawn in another, readable there; one that
stands out, in its own."
  (pcase-dolist (`(,background ,text ,faces ,lost ,least)
                 '(("#282c34" "#bbc2cf" ((ansi-color-black . "#282c34")) "black" 3)
                   ;; modus-operandi's white: pale, 2.4 on its background.
                   ("#ffffff" "#000000" ((ansi-color-white . "#a6a6a6") (ansi-color-black . "#000000")
                                         (ansi-color-blue . "#0031a9")
                                         (agent-workspace-colour-orange . "#c25602"))
                    "white" 4.5)))
    (agent-workspace-test-with-theme background text faces
      (should (>= (agent-workspace--contrast (funcall drawn lost) background) least))
      (dolist (colour (list "blue" "orange" (if (equal lost "black") "white" "black")))
        (should (equal (funcall drawn colour)
                       (face-foreground (agent-workspace-colour-face colour) nil t)))))))

(provide 'agent-workspace-test-helper)

;;; agent-workspace-test-helper.el ends here
