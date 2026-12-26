;;; agent-workspace-background-tests.el --- Tests for Agent workspace: background  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-background.el: an agent waiting on its background work.
;; A stand-in agent's process (its ACP client's), a stand-in claude under
;; it running a shell as Claude Code's Bash tool starts one (its shell
;; snapshot sourced) and an MCP server; another kind's stand-in adapter,
;; its MCP server and a command under it; a sub-agent's updates after its
;; agent's turn's end.  No agent runs.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-background--agent (&rest args)
  "An agent record at work, in no crew: ARGS its slots."
  (apply #'agent-workspace--make-agent
         (append args (list :name "ada" :role "builder" :colour "blue" :state 'working
                            :project "/tmp/project/"
                            :worktree "/tmp/project/.agent-shell/worktrees/ada/"
                            :branch "agent/ada"))))

(defun agent-workspace-test-background--emit (agent event &optional data)
  "AGENT gets agent-shell's EVENT with DATA (an alist)."
  (agent-workspace--event agent (append (list (cons :event event))
                                        (when data (list (cons :data data))))))

(defun agent-workspace-test-background--tree (shell)
  "A stand-in agent's process (its ACP client's), started, and its folder.

A stand-in agent's process (its ACP client's), started: a stand-in
claude under it, running an MCP server and (SHELL non-nil) a shell as
Claude Code's Bash tool starts one, its shell snapshot sourced, while the
folder's file run is there.  Return (PROCESS . FOLDER)."
  (let* ((dir (make-temp-file "background-" t))
         (run (expand-file-name "run" dir))
         (claude (expand-file-name "claude.sh" dir))
         (wait (format "while [ -e %s ]; do sleep 0.1; done" run)))
    (write-region "" nil run)
    (write-region
     (concat (if shell
                 (format "sh -c 'true %s/.claude/shell-snapshots/snapshot-sh-1.sh; %s; true' &\n" dir wait)
               "")
             (format "sh -c '%s; true agent-ui-mcp.el' &\n" wait)
             "wait\n")
     nil claude)
    (cons (make-process :name "stand-in agent" :command (list "sh" "-c" (format "sh %s & wait" claude))
                        :connection-type 'pipe :noquery t)
          dir)))

(defun agent-workspace-test-background--shells (process)
  "The shells running a command under PROCESS, at any depth: their pids."
  (let ((children (agent-workspace--background-children
                   (with-temp-buffer
                     (apply #'call-process (car agent-workspace--background-ps) nil t nil
                            (cdr agent-workspace--background-ps))
                     (buffer-string))))
        (queue (list (process-id process)))
        (found nil))
    (while queue
      (dolist (child (gethash (pop queue) children))
        (push child queue)
        (when (agent-workspace--background-shell-command-p
               (agent-workspace--process-args (process-attributes child)))
          (push child found))))
    found))

(defmacro agent-workspace-test-background--with-tree (shell &rest body)
  "BODY with `process' and `dir', a stand-in agent's process tree (SHELL:
`agent-workspace-test-background--tree'), up, its agent's session's
process; ended after."
  (declare (indent 1))
  `(pcase-let ((`(,process . ,dir) (agent-workspace-test-background--tree ,shell)))
     (ignore dir)
     (unwind-protect
         (cl-letf (((symbol-function 'agent-workspace--session-process) (lambda (_buffer) process)))
           (should (agent-workspace-test-wait-for
                    (lambda () (= (length (agent-workspace-test-background--shells process))
                                  (if ,shell 2 1)))))
           ,@body)
       (delete-file (expand-file-name "run" dir))
       (delete-process process))))

(defmacro agent-workspace-test-background--looping (agent calls &rest body)
  "BODY with AGENT looping in its crew, its loop's bd commands not run:
pushed to CALLS (a variable) instead."
  (declare (indent 2))
  `(let ((agent-workspace--crews (make-hash-table :test #'equal))
         (agent-workspace--loop-watches (make-hash-table :test #'equal))
         (agent-workspace-loop-check nil))
     (setf (agent-workspace-agent-loop ,agent) t)
     (puthash (agent-workspace--root (agent-workspace-agent-project ,agent)) (list ,agent)
              agent-workspace--crews)
     (cl-letf (((symbol-function 'agent-workspace--loop-bd)
                (lambda (_agent args _callback) (push args ,calls))))
       ,@body)))

;; ====== ITS COMMANDS ======

(ert-deftest agent-workspace-background/waiting-on-its-commands ()
  "A Claude Code agent whose turn ends with a command running in the
background (a shell its Bash tool started, under its claude): waiting on
it, counted (its MCP server not), in its words and status; not free for
its loop meanwhile (no issue taken), for an event yes.  Once it ends, at
the desk (you looked meanwhile), its loop looking for its next issue."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-background--agent :buffer buffer))
           (agent-workspace--background-every '(0.2))
           (changes nil)
           (calls nil)
           (agent-workspace-state-change-functions
            (list (lambda (_agent old new) (push (cons old new) changes)))))
      (agent-workspace-test-background--looping agent calls
        (agent-workspace-test-background--with-tree t
          (unwind-protect
              (progn
                (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
                ;; Done as it's looked for: not free for its loop yet.
                (should (eq (agent-workspace-agent-state agent) 'done))
                (should (agent-workspace--background-p agent))
                (should-not (agent-workspace--loop-at-rest-p agent))
                (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'waiting))))
                (should (equal (agent-workspace-state-text agent) "waiting on 1 command"))
                (should (equal (substring-no-properties (agent-workspace-state-words agent)) "1 command"))
                (let ((status (agent-workspace--request-agent-status agent)))
                  (should (equal (plist-get status :state) "waiting"))
                  (should (equal (plist-get status :words) "1 command")))
                (should-not (agent-workspace--loop-at-rest-p agent))
                (should (agent-workspace--inbox-free-p agent))
                ;; Looked at again and again: still waiting, no issue taken.
                (agent-workspace-test-sleep 0.7)
                (should (eq (agent-workspace-agent-state agent) 'waiting))
                (should-not calls)
                ;; You looked: at the desk once it's over, not done.
                (agent-workspace-seen agent)
                (should (eq (agent-workspace-agent-state agent) 'waiting))
                (delete-file (expand-file-name "run" dir))
                (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'desk))))
                (should-not (agent-workspace--background-p agent))
                (should (equal (reverse changes) '((working . done) (done . waiting) (waiting . desk))))
                ;; Free: its loop looks for its next issue.
                (should (agent-workspace-test-wait-for (lambda () calls))))
            (agent-workspace--background-forget agent)))))))

(ert-deftest agent-workspace-background/its-next-turn ()
  "Waiting on a command, its next turn (its task notification's, a turn it
starts by itself; your prompt): working, its work no longer followed; its
turn over, looked for again: waiting again while it runs, done once it
ends (you didn't look).  When each wait began is known while it waits,
anew for each."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-background--agent :buffer buffer))
           (agent-workspace--background-every '(0.2))
           (start (float-time))
           (first nil))
      (agent-workspace-test-background--with-tree t
        (unwind-protect
            (progn
              ;; Its session's first prompt, before its command: your
              ;; prompt below doesn't make it its adapter's.
              (with-current-buffer buffer
                (setq agent-workspace--background-own (list :pids nil)))
              (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
              ;; Its turn's end's look running: no wait yet.
              (should-not (agent-workspace--background-since agent))
              (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'waiting))))
              (setq first (agent-workspace--background-since agent))
              (should (<= start first (float-time)))
              ;; Its task notification: a turn of its own.
              (puthash agent (- (float-time) 60) agent-workspace--turn-ends)
              (agent-workspace-test-background--emit agent 'agent-message-chunk '((:text-chunk . "Still running.")))
              (should (eq (agent-workspace-agent-state agent) 'working))
              (should-not (agent-workspace--background-p agent))
              (should-not (agent-workspace--background-since agent))
              (agent-workspace--self-turn-stop agent)
              (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
              (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'waiting))))
              (should (> (agent-workspace--background-since agent) first))
              ;; Your prompt.
              (agent-workspace-test-background--emit agent 'input-submitted '((:prompt . "How is it going?")))
              (should (eq (agent-workspace-agent-state agent) 'working))
              (should-not (agent-workspace--background-p agent))
              (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
              (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'waiting))))
              (delete-file (expand-file-name "run" dir))
              (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'done)))))
          (agent-workspace--self-turn-stop agent)
          (agent-workspace--background-forget agent))))))

(ert-deftest agent-workspace-background/its-mcp-servers-not-counted ()
  "Its turn over with only its MCP server under its claude: done, never
waiting; its loop looks for its next issue once that's known."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-background--agent :buffer buffer))
           (calls nil)
           (changes nil)
           (agent-workspace-state-change-functions
            (list (lambda (_agent old new) (push (cons old new) changes)))))
      (agent-workspace-test-background--looping agent calls
        (agent-workspace-test-background--with-tree nil
          (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
          (should-not (agent-workspace--loop-at-rest-p agent))
          (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--background-p agent)))))
          (should (agent-workspace-test-wait-for (lambda () calls)))
          (should (eq (agent-workspace-agent-state agent) 'done))
          (should (equal changes '((working . done)))))))))

(ert-deftest agent-workspace-background/one-look-for-all-less-often ()
  "Two agents waiting on their commands: one ps for both at a look, the
next look later than the last while nothing changes, the longest kept.
A third agent's turn ending with a command (a count changed): looked at
soon again, all three by one ps.  None left followed: no look to come."
  (agent-workspace-test-with-reset
    (let ((agents (mapcar (lambda (name)
                            (agent-workspace-test-background--agent
                             :name name :buffer (get-buffer-create (concat name " · builder"))))
                          '("ada" "ken" "linus")))
          (agent-workspace--background-every '(0.2 0.4 30))
          (list (symbol-function 'agent-workspace--background-list))
          ;; Each listing's time, and how many agents asked for it.
          (listings nil)
          (next (lambda ()
                  (- (float-time (timer--time agent-workspace--background-timer)) (float-time)))))
      (agent-workspace-test-background--with-tree t
        (cl-letf (((symbol-function 'agent-workspace--background-list)
                   (lambda (callback)
                     (push (cons (float-time)
                                 (seq-count (lambda (entry) (eq (plist-get entry :look) 'next))
                                            (hash-table-values agent-workspace--background)))
                           listings)
                     (funcall list callback)))
                  ;; The looks counted from both waiting: cleared as the
                  ;; second starts to, not once the test sees it, by when
                  ;; a loaded machine may have started the next look.
                  (agent-workspace-state-change-functions
                   (list (lambda (_agent _old new)
                           (when (and (eq new 'waiting)
                                      (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'waiting))
                                                   (butlast agents))
                                      (not (eq (agent-workspace-agent-state (car (last agents))) 'waiting)))
                             (setq listings nil))))))
          (unwind-protect
              (progn
                (dolist (agent (butlast agents))
                  (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn"))))
                (should (agent-workspace-test-wait-for
                         (lambda () (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'waiting))
                                                 (butlast agents)))))
                ;; Looked at twice, nothing changed: by one ps for both,
                ;; the next look in 30 s.
                (should (agent-workspace-test-wait-for (lambda () (= agent-workspace--background-step 2))))
                (should (= (length listings) 2))
                (should (= (cdar listings) 2))
                (should (> (funcall next) 20))
                (agent-workspace-test-sleep 0.6)
                (should (= (length listings) 2))
                ;; linus's turn ends with a command: soon again, all three.
                (agent-workspace-test-background--emit (car (last agents)) 'turn-complete
                                                       '((:stop-reason . "end_turn")))
                (should (agent-workspace-test-wait-for
                         (lambda () (eq (agent-workspace-agent-state (car (last agents))) 'waiting))))
                (setq listings nil)
                (should (agent-workspace-test-wait-for (lambda () listings) 5))
                (should (agent-workspace-test-wait-for (lambda () (not agent-workspace--background-listing))))
                (should (equal (mapcar #'cdr listings) '(3)))
                (should (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'waiting)) agents))
                ;; Their command over: done, none followed, no look to come.
                (delete-file (expand-file-name "run" dir))
                (should (agent-workspace-test-wait-for
                         (lambda () (seq-every-p (lambda (agent) (eq (agent-workspace-agent-state agent) 'done))
                                                 agents))))
                (should-not agent-workspace--background-timer)
                (should (= agent-workspace--background-step 0)))
            (mapc #'agent-workspace--background-forget agents)))))))

(defun agent-workspace-test-background--adapter ()
  "Another kind's stand-in adapter (its ACP client's process), started.

Another kind's stand-in adapter (its ACP client's process), started: an
MCP server under it at once (a shell running a command), and a script's
shell; once its folder's file go is there, a command (a shell running
one, with a shell of its own under it).  All stay while the folder's file
run is there.  Return (PROCESS . FOLDER)."
  (let* ((dir (make-temp-file "background-" t))
         (run (expand-file-name "run" dir))
         (adapter (expand-file-name "adapter.sh" dir))
         (helper (expand-file-name "helper.sh" dir))
         (wait (format "while [ -e %s ]; do sleep 0.1; done" run)))
    (write-region "" nil run)
    (write-region (concat wait "\n") nil helper)
    (write-region
     (concat (format "sh -c '%s; true mcp-server' &\n" wait)
             (format "sh %s &\n" helper)
             (format "while [ ! -e %s/go ]; do sleep 0.05; done\n" dir)
             (format "sh -c '(%s) & wait' &\n" wait)
             "wait\n")
     nil adapter)
    (cons (make-process :name "stand-in adapter" :command (list "sh" adapter)
                        :connection-type 'pipe :noquery t)
          dir)))

(ert-deftest agent-workspace-background/another-kind-s-commands ()
  "Another kind's agent (no :command-regexp) whose turn ends with a
command running under its process: waiting on it, a shell running a
command, its own shell under it not counted; its MCP server (a shell too,
but under it at its session's first prompt) and a script's shell not
counted.  Once it ends, done.  The system's start times a second early
\(Linux's, from its uptime) change nothing: its command started at once
after its first prompt is counted."
  (agent-workspace-test-with-reset
    (pcase-let* ((buffer (get-buffer-create "ada · builder"))
                 (agent (agent-workspace-test-background--agent :buffer buffer :kind 'mock))
                 (agent-workspace--background-every '(0.2))
                 (`(,process . ,dir) (agent-workspace-test-background--adapter))
                 (attributes (symbol-function 'process-attributes)))
      (unwind-protect
          (cl-letf (((symbol-function 'agent-workspace--session-process) (lambda (_buffer) process))
                    ((symbol-function 'process-attributes)
                     (lambda (pid)
                       (let ((found (funcall attributes pid)))
                         (when-let* ((start (alist-get 'start found)))
                           (setf (alist-get 'start found) (time-subtract start 1)))
                         found))))
            ;; Its MCP server up, then its first prompt: what's under it noted.
            (should (agent-workspace-test-wait-for
                     (lambda () (= (length (agent-workspace-test-background--shells process)) 1))))
            (agent-workspace-test-background--emit agent 'input-submitted '((:prompt . "Run the suite")))
            (should (agent-workspace-test-wait-for
                     (lambda () (plist-get (buffer-local-value 'agent-workspace--background-own buffer) :pids))))
            ;; A turn without a command: done, never waiting.
            (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
            (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--background-p agent)))))
            (should (eq (agent-workspace-agent-state agent) 'done))
            ;; Its command, left running.
            (agent-workspace-test-background--emit agent 'input-submitted '((:prompt . "In the background")))
            (write-region "" nil (expand-file-name "go" dir))
            (should (agent-workspace-test-wait-for
                     (lambda () (>= (length (agent-workspace-test-background--shells process)) 3))))
            (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
            (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'waiting))))
            (should (equal (agent-workspace-state-text agent) "waiting on 1 command"))
            (agent-workspace-test-sleep 0.5)
            (should (equal (agent-workspace-state-text agent) "waiting on 1 command"))
            (delete-file (expand-file-name "run" dir))
            (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'done))))
            (should-not (agent-workspace--background-p agent)))
        (agent-workspace--background-forget agent)
        (when (file-exists-p (expand-file-name "run" dir))
          (delete-file (expand-file-name "run" dir)))
        (delete-process process)
        (kill-buffer buffer)))))

(ert-deftest agent-workspace-background/what-ran-at-its-first-prompt ()
  "What ran under an agent at its first prompt: its pid, its start time
within a second or two of the one noted (Linux's drift); not that pid
given another process later.  Its turn ending while that's still looked
for: its look waits for it."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-background--agent :buffer buffer :kind 'mock))
           (start (current-time)))
      (unwind-protect
          (progn
            (with-current-buffer buffer
              (setq agent-workspace--background-own (list :pids (list (cons 4242 start) (cons 4243 nil)))))
            (should (agent-workspace--background-own-p agent 4242 `((start . ,start))))
            (should (agent-workspace--background-own-p agent 4242 `((start . ,(time-add start 1)))))
            (should-not (agent-workspace--background-own-p agent 4242 `((start . ,(time-add start 600)))))
            (should (agent-workspace--background-own-p agent 4243 `((start . ,start))))
            (should-not (agent-workspace--background-own-p agent 4244 `((start . ,start))))
            (should-not (agent-workspace--background-command-p agent 4242 `((start . ,start) (args . "zsh -lc make"))))
            (should (agent-workspace--background-command-p agent 4244 `((start . ,start) (args . "zsh -lc make"))))
            ;; Still looked for: its turn's look waits.
            (with-current-buffer buffer
              (setq agent-workspace--background-own (list :pending t)))
            (cl-letf (((symbol-function 'agent-workspace--background-pid) (lambda (_agent) (emacs-pid))))
              (agent-workspace-test-background--emit agent 'turn-complete '((:stop-reason . "end_turn")))
              (should (agent-workspace--background-p agent))
              (agent-workspace-test-sleep 0.3)
              (should (agent-workspace--background-p agent))
              (should (eq (plist-get (gethash agent agent-workspace--background) :look) 'next))
              (should-not agent-workspace--background-listing)
              (with-current-buffer buffer
                (setq agent-workspace--background-own (list :pids nil)))
              (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--background-p agent)))))))
        (agent-workspace--background-forget agent)
        (kill-buffer buffer)))))

(ert-deftest agent-workspace-background/a-shell-running-a-command ()
  "A shell running a command (a command of another kind's agent): one of
the shells with -c among its options, whatever its path, a login shell's
too; not a script's shell, nor another program's -c."
  (dolist (args '("zsh -lc make test" "/bin/bash -c sleep 300" "-zsh -c -l source x" "sh -ec true"
                  "/usr/local/bin/fish -c ls"))
    (should (agent-workspace--background-shell-command-p args)))
  (dolist (args '("sh run.sh" "bash" "zsh -l" "python3 -c print(1)" "node server.js -c" "sh -C x" ""))
    (should-not (agent-workspace--background-shell-command-p args))))

;; ====== ITS SUB-AGENTS ======

(defun agent-workspace-test-background--subagent (agent parent id status)
  "AGENT's sub-agent of tool call PARENT: its tool call ID's update, STATUS."
  (agent-workspace-test-background--emit
   agent 'tool-call-update
   `((:tool-call-id . ,id) (:tool-call . ((:status . ,status)))
     (:meta . ((claudeCode . ((parentToolUseId . ,parent))))))))

(ert-deftest agent-workspace-background/waiting-on-its-sub-agents ()
  "A sub-agent's updates after its agent's turn: waiting on it from the
first, counted, until its tool call's last update (completed: naming no
parent), or its agent's next turn; a late update (just after the turn's
end) not one."
  (agent-workspace-test-with-reset
    (let* ((agent (agent-workspace-test-background--agent :state 'desk))
           (agent-workspace--background-every '(0.2)))
      (unwind-protect
          (progn
            ;; Late: the turn's own.
            (puthash agent (float-time) agent-workspace--turn-ends)
            (agent-workspace-test-background--subagent agent "toolu_A" "toolu_A1" "in_progress")
            (should (eq (agent-workspace-agent-state agent) 'desk))
            (puthash agent (- (float-time) 60) agent-workspace--turn-ends)
            (agent-workspace-test-background--subagent agent "toolu_A" "toolu_A1" "in_progress")
            (should (eq (agent-workspace-agent-state agent) 'waiting))
            (should (equal (agent-workspace-state-text agent) "waiting on 1 sub-agent"))
            (agent-workspace-test-background--subagent agent "toolu_B" "toolu_B1" "pending")
            (should (equal (substring-no-properties (agent-workspace-state-words agent)) "2 sub-agents"))
            ;; A step of its own over: still at work.
            (agent-workspace-test-background--subagent agent "toolu_A" "toolu_A1" "completed")
            (should (equal (agent-workspace-state-text agent) "waiting on 2 sub-agents"))
            ;; Its tool call's last update, no parent named: over, not its agent at work.
            (agent-workspace-test-background--emit
             agent 'tool-call-update '((:tool-call-id . "toolu_A") (:tool-call . ((:status . "completed")))))
            (should (eq (agent-workspace-agent-state agent) 'waiting))
            (should (equal (agent-workspace-state-text agent) "waiting on 1 sub-agent"))
            ;; Its agent's next turn (its task notification's): working.
            (agent-workspace-test-background--emit agent 'agent-message-chunk '((:text-chunk . "B is done.")))
            (should (eq (agent-workspace-agent-state agent) 'working))
            (should-not (agent-workspace--background-p agent)))
        (agent-workspace--self-turn-stop agent)
        (agent-workspace--background-forget agent)))))

(ert-deftest agent-workspace-background/another-kind-s-sub-agents ()
  "Another kind's sub-agents: followed where its adapter says whose (its
:subagent-meta, its own key), not by Claude Code's; a kind with none
can't tell them from its agent at work (a turn it starts by itself)."
  (agent-workspace-test-with-reset
    (let* ((agent-workspace-kinds (append '((own :config ignore :subagent-meta (_x/sub parent)))
                                          agent-workspace-kinds))
           (own (agent-workspace-test-background--agent :state 'desk :kind 'own))
           (other (agent-workspace-test-background--agent :state 'desk :kind 'mock :name "ken")))
      (unwind-protect
          (progn
            (puthash own (- (float-time) 60) agent-workspace--turn-ends)
            (puthash other (- (float-time) 60) agent-workspace--turn-ends)
            (agent-workspace-test-background--emit
             own 'tool-call-update '((:tool-call-id . "s1") (:tool-call . ((:status . "in_progress")))
                                     (:meta . ((_x/sub . ((parent . "t1"))))))))
            (should (eq (agent-workspace-agent-state own) 'waiting))
            (should (equal (agent-workspace-state-text own) "waiting on 1 sub-agent"))
            (agent-workspace-test-background--emit
             own 'tool-call-update '((:tool-call-id . "t1") (:tool-call . ((:status . "completed")))))
            (should (eq (agent-workspace-agent-state own) 'desk))
            ;; Claude Code's key isn't its.
            (agent-workspace-test-background--subagent own "toolu_A" "toolu_A1" "in_progress")
            (should (eq (agent-workspace-agent-state own) 'working))
            (agent-workspace-test-background--subagent other "toolu_A" "toolu_A1" "in_progress")
            (should (eq (agent-workspace-agent-state other) 'working))
            (should-not (agent-workspace--background-p other)))
        (agent-workspace--self-turn-stop own)
        (agent-workspace--self-turn-stop other)
        (agent-workspace--background-forget own)
        (agent-workspace--background-forget other))))

(ert-deftest agent-workspace-background/a-quiet-sub-agent ()
  "A sub-agent quiet `agent-workspace-quiet-turn' seconds: no longer at
work, its agent back at the desk."
  (agent-workspace-test-with-reset
    (let* ((agent (agent-workspace-test-background--agent :state 'desk))
           (agent-workspace--background-every '(0.1))
           (agent-workspace-quiet-turn 0.3))
      (unwind-protect
          (progn
            (puthash agent (- (float-time) 60) agent-workspace--turn-ends)
            (agent-workspace-test-background--subagent agent "toolu_A" "toolu_A1" "in_progress")
            (should (eq (agent-workspace-agent-state agent) 'waiting))
            (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'desk)) 3))
            (should-not (agent-workspace--background-p agent)))
        (agent-workspace--background-forget agent)))))

;; ====== AT WORK IN A FOLDER ======

(defun agent-workspace-test-background--end (process)
  "End PROCESS, and wait until the system lists it no more.
Killed, it's still there a moment on Linux, its folder too: what's looked
for next would find it."
  (let ((pid (process-id process)))
    (delete-process process)
    (should (agent-workspace-test-wait-for (lambda () (not (process-attributes pid)))))))

(ert-deftest agent-workspace-background/a-command-at-work-in-a-folder ()
  "A process whose folder is in it, or a shell running a command that names
it; not one of a folder whose name only starts the same, nor one ended."
  (let* ((dir (file-name-as-directory (expand-file-name "awb-folder/ui" agent-workspace-test-tmp)))
         (beside (file-name-as-directory (expand-file-name "awb-folder/ui-2" agent-workspace-test-tmp)))
         (found (lambda (in &rest command)
                  (let ((process (let ((default-directory in)) (apply #'start-process "awb-there" nil command))))
                    (unwind-protect
                        ;; Its command line its own once it's started.
                        (when-let* ((said (agent-workspace-test-wait-for
                                           (lambda () (agent-workspace--folder-command dir)) 2)))
                          (should (string-prefix-p (format "process %d: " (process-id process)) said))
                          t)
                      (agent-workspace-test-background--end process))))))
    (make-directory (expand-file-name "sub" dir) t)
    (make-directory beside t)
    (should-not (agent-workspace--folder-command dir))
    (should (funcall found (expand-file-name "sub/" dir) "sleep" "60"))
    (should (funcall found temporary-file-directory "sh" "-c" (format "sleep 60; ls %s" (directory-file-name dir))))
    (should-not (funcall found beside "sleep" "60"))
    (should-not (funcall found temporary-file-directory "sh" "-c" (format "sleep 60; ls %s" beside)))
    (should-not (agent-workspace--folder-command dir))))

(ert-deftest agent-workspace-background/a-command-found-though-no-process-is-listed ()
  "The system listing no process once: asked again, the command at work is
found.  Never listing one: an error, not \"no command\"."
  (let* ((dir (file-name-as-directory (expand-file-name "awb-unlisted" agent-workspace-test-tmp)))
         (list-processes (symbol-function 'list-system-processes))
         (empty nil)
         (process (progn (make-directory dir t)
                         (let ((default-directory dir)) (start-process "awb-unlisted" nil "sleep" "60")))))
    (unwind-protect
        (progn
          (should (agent-workspace-test-wait-for (lambda () (agent-workspace--folder-command dir)) 5))
          (cl-letf (((symbol-function 'list-system-processes)
                     (lambda () (if empty (setq empty nil) (funcall list-processes)))))
            (setq empty t)
            (should (string-prefix-p (format "process %d: " (process-id process))
                                     (or (agent-workspace--folder-command dir) "")))
            (should-not empty))
          (cl-letf (((symbol-function 'list-system-processes) #'ignore))
            (should-error (agent-workspace--folder-command dir) :type 'user-error)))
      (delete-process process))))

(ert-deftest agent-workspace-background/a-shared-ssh-connection-is-no-command ()
  "The ssh that ControlPersist leaves in the folder of the git fetch that
opened it isn't a command at work there; an ssh at work there is."
  (skip-unless (executable-find "bash"))
  (let ((dir (file-name-as-directory (expand-file-name "awb-ssh" agent-workspace-test-tmp)))
        (called (lambda (name then)
                  ;; bash becomes cat, its command line NAME.
                  (let ((process (start-process "awb-ssh" nil "bash" "-c"
                                                (format "exec -a %s cat" (shell-quote-argument name)))))
                    (unwind-protect
                        (progn
                          (should (agent-workspace-test-wait-for
                                   (lambda () (equal (string-trim (agent-workspace--process-args
                                                                   (process-attributes (process-id process))))
                                                     name))
                                   5))
                          (funcall then))
                      (agent-workspace-test-background--end process))))))
    (make-directory dir t)
    (let ((default-directory dir))
      (funcall called "ssh: /home/ada/.ssh/sockets/git@github.com:22 [mux]"
               (lambda () (should-not (agent-workspace--folder-command dir))))
      (funcall called "ssh git@github.com git-upload-pack demo.git"
               (lambda () (should (string-match-p "\\`process [0-9]+: ssh git@github"
                                                  (agent-workspace--folder-command dir))))))))

(ert-deftest agent-workspace-background/a-command-line-as-the-process-has-it ()
  "Linux's, a backslash before each space and backslash of an argument:
taken out, a shared connection's ssh known by it.  macOS's is left as it is."
  (let ((mux '((args . "ssh:\\ /home/ada/.ssh/sockets/git@github.com:22\\ [mux]")))
        (shell '((args . "sh -c grep\\ 'a\\\\.b'\\\nls"))))
    (let ((system-type 'gnu/linux))
      (should (equal (agent-workspace--process-args mux) "ssh: /home/ada/.ssh/sockets/git@github.com:22 [mux]"))
      (should (agent-workspace--shared-ssh-p (agent-workspace--process-args mux)))
      (should (equal (agent-workspace--process-args shell) "sh -c grep 'a\\.b'\nls"))
      (should (equal (agent-workspace--process-args nil) "")))
    (let ((system-type 'darwin))
      (should (equal (agent-workspace--process-args '((args . "sh -c ls a\\ b"))) "sh -c ls a\\ b")))))

(ert-deftest agent-workspace-background/a-command-naming-a-folder-with-a-space ()
  "A shell's command, run elsewhere, that names a folder with a space in
its name is at work there, said as it was given to the shell."
  (let* ((dir (file-name-as-directory (expand-file-name "awb a space" agent-workspace-test-tmp)))
         (command (format "sleep 60; ls '%s'" (directory-file-name dir)))
         (process (progn (make-directory dir t)
                         (let ((default-directory temporary-file-directory))
                           (start-process "awb-space" nil "sh" "-c" command)))))
    (unwind-protect
        (should (string-match-p (format "\\`process %d: .*sh -c sleep 60; ls '/" (process-id process))
                                (or (agent-workspace-test-wait-for (lambda () (agent-workspace--folder-command dir)) 5)
                                    "")))
      (delete-process process))))

(ert-deftest agent-workspace-background/a-terminal-s-shell-idle ()
  "A shell given nothing to run is idle; one with a script or a command isn't."
  (dolist (args '("-zsh" "zsh" "/bin/bash -i" "bash --login"))
    (should (agent-workspace--idle-shell-p args)))
  (dolist (args '("sh run.sh" "zsh -lc make" "make test" ""))
    (should-not (agent-workspace--idle-shell-p args))))

(provide 'agent-workspace-background-tests)

;;; agent-workspace-background-tests.el ends here
