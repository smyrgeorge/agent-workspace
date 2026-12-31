;;; agent-workspace-room-tests.el --- Tests for Agent workspace: room  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-room.el: the room. Its place in the app (a column on
;; the right, at the bottom, the room alone), its feed (the crew's changes,
;; raised hands, what agents did to issues (fetches compared, from the first
;; after the app opens), turns' answers, your messages; filtered), its
;; compose line (#name, #roles, #all, the selected agent; queued when busy;
;; completion, history), what's kept. A real turn of a stand-in agent
;; (tests/stand-in.el) in the feed.
;; run.sh: slow (~55 s in a full run: a stand-in turn, bd).

;;; Code:

(require 'agent-workspace-test-helper)
(require 'dom)

;; Corfu and Flycheck: required by the tests that need them, when they're
;; there, not to compile them. Corfu's options special: a test's let
;; binds them dynamically (compiled, it bound a lexical corfu-auto).
(defvar corfu-auto)
(defvar corfu-auto-trigger)
(defvar corfu-auto-delay)
(declare-function corfu-mode "corfu")
(declare-function corfu-auto--post-command "corfu-auto")
(declare-function corfu-auto--complete-deferred "corfu-auto" (&optional tick))
(declare-function flycheck-may-enable-mode "flycheck")

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-room--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awr2/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-room (name &rest body)
  "BODY in a new project NAME (`project'), its app open (a frame 220x40),
agents' sessions plain buffers; `sent' what they were sent.  The
Activity panel on the stage, folded (`agent-workspace-test-room--open'
opens it)."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-room--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--activity-pane-shown t)
            (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (sent nil))
       (ignore sent)
       (agent-workspace-test-frame-size 220 40)
       (cl-letf (((symbol-function 'agent-workspace--start)
                  (lambda (agent)
                    (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                      (with-current-buffer buffer (setq agent-workspace--agent agent))
                      (setf (agent-workspace-agent-buffer agent) buffer)
                      (agent-workspace--set-state agent 'desk)
                      (agent-workspace--changed agent 'session)
                      buffer)))
                 ((symbol-function 'agent-workspace--stop)
                  (lambda (agent state &rest _)
                    (when (buffer-live-p (agent-workspace-agent-buffer agent))
                      (kill-buffer (agent-workspace-agent-buffer agent)))
                    (setf (agent-workspace-agent-buffer agent) nil)
                    (agent-workspace--set-state agent state)
                    nil))
                 ((symbol-function 'agent-workspace-send)
                  (lambda (agent text &rest _)
                    (push (list (agent-workspace-agent-name agent) text) sent)
                    (if (eq (agent-workspace-agent-state agent) 'working) 'queued 'sent)))
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect (progn (agent-workspace-open t) ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all))))))

(defun agent-workspace-test-room--feed (project)
  "PROJECT's feed's text."
  (with-current-buffer (agent-workspace--room-buffer project)
    (buffer-substring-no-properties (point-min) (point-max))))

(defconst agent-workspace-test-room--refresh (symbol-function 'agent-workspace--issues-refresh)
  "issues.el's fetch, as it is (the tests' crews stub it).")

(defun agent-workspace-test-room--issue (id &rest props)
  "An issue as fetched (issues.el's :issues): ID, open, no labels; PROPS
over that."
  (append props (list :id id :title (concat "Title of " id) :status 'open :labels nil)))

(defun agent-workspace-test-room--room-windows ()
  "The room's windows: (BUFFER-NAME WIDTH HEIGHT)."
  (mapcar (lambda (w) (list (buffer-name (window-buffer w)) (window-total-width w) (window-total-height w)))
          (seq-filter (lambda (w) (window-parameter w 'agent-workspace-room))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-room--open (project)
  "PROJECT's Activity panel opened on its stage: its feed and compose line."
  (agent-workspace--activity-pane-open (agent-workspace--app project)))

(defun agent-workspace-test-room--compose-window (project)
  "PROJECT's compose line's window."
  (get-buffer-window (agent-workspace--compose-buffer project)))

;; ====== THE FEED ======

(ert-deftest agent-workspace-room/the-crew-s-changes ()
  "An agent joining (its worktree, its branch), its hand raised, stuck, gone
home, started again, leaving: each a line, its time and name."
  (agent-workspace-test-room "changes"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace--raise-hand ada '(:kind permission :title "npm install" :tool-kind "execute"))
      (agent-workspace--set-state ada 'stuck)
      (agent-workspace-restart ada)
      (agent-workspace-kill ada)
      (agent-workspace-forget ada 'keep))
    (let ((feed (agent-workspace-test-room--feed project)))
      (dolist (part '("▌A ada (builder)        joined · .agent-shell/worktrees/ada ⑂ agent/ada"
                      "wants to run npm install" "stuck" "started again, fresh" "went home" "left the crew"))
        (should (string-search part feed)))
      (should (string-match-p "\\` [0-9][0-9]:[0-9][0-9] ▌A ada" feed)))))

(ert-deftest agent-workspace-room/started-again-says-why ()
  "An agent started again with why (a monitor's, idle): its line says it,
\"started again, fresh: 10m idle\"; without, as r says it."
  (agent-workspace-test-room "restart-why"
    (let* ((said nil)
           (agent-workspace-room-post-functions
            (list (lambda (_project entry)
                    (when (eq (plist-get entry :kind) 'restarted)
                      (push (list (plist-get entry :agent) (plist-get entry :text)) said)))))
           (ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-restart ada "10m idle")
      (agent-workspace-restart ada)
      (should (equal (reverse said) '(("ada" "started again, fresh: 10m idle") ("ada" "started again, fresh"))))
      (should (string-search "started again, fresh: 10m idle" (agent-workspace-test-room--feed project))))))

(ert-deftest agent-workspace-room/its-posts-told ()
  "Each entry posted: `agent-workspace-room-post-functions' told, with its
project and the entry, its time too."
  (agent-workspace-test-room "posts"
    (let (told)
      (let ((agent-workspace-room-post-functions
             (list (lambda (project entry) (push (list project entry) told)))))
        (agent-workspace-room-post project :kind 'note :agent "ada" :text "hello")
        (agent-workspace-create :role "builder" :name "ken"))
      (should (equal (car (car (last told))) project))
      (should (eq (plist-get (cadr (car (last told))) :kind) 'note))
      (should (equal (plist-get (cadr (car (last told))) :text) "hello"))
      (should (string-match-p "\\`[0-9][0-9]:[0-9][0-9]\\'" (plist-get (cadr (car (last told))) :time)))
      (should (seq-some (lambda (call) (eq (plist-get (cadr call) :kind) 'joined)) told)))))

(ert-deftest agent-workspace-room/what-it-says-of-a-turn ()
  "A turn's answer: its first lines, on one."
  (should (equal (agent-workspace--first-lines "First.\n\nSecond line.\nThird.\nFourth.") "First. Second line. Third."))
  (should (= (length (agent-workspace--first-lines (make-string 400 ?x))) 160)))

;; ====== WHAT AGENTS DID TO ISSUES ======

(ert-deftest agent-workspace-room/what-agents-did-to-issues ()
  "Two fetches compared, as the issues say it: filed (by its creator, an
agent), claimed (by its assignee), closed (by its assignee; no one's, the
agent whose bd command it was), a label added (that agent's: labelled);
what's no agent's (you, another program; assigned to you), nothing; an
issue reopened, not filed."
  (let* ((project (agent-workspace--root (agent-workspace-test-room--project "said")))
         (agent-workspace--crews (make-hash-table :test #'equal))
         (since (float-time))
         (now (format-time-string "%FT%TZ" nil t))
         (before (list (agent-workspace-test-room--issue "p-1")
                       (agent-workspace-test-room--issue "p-2")
                       (agent-workspace-test-room--issue "p-3" :status 'in_progress :assignee "ken")
                       (agent-workspace-test-room--issue "p-4")
                       (agent-workspace-test-room--issue "p-5" :labels '("docs"))
                       (agent-workspace-test-room--issue "p-6" :status 'in_progress :assignee "Yorgos")))
         (after (list (agent-workspace-test-room--issue "p-1" :status 'in_progress :assignee "ken")
                      (agent-workspace-test-room--issue "p-2" :status 'in_progress :assignee "Yorgos")
                      (agent-workspace-test-room--issue "p-3" :status 'closed :assignee "ken")
                      (agent-workspace-test-room--issue "p-4" :status 'closed)
                      (agent-workspace-test-room--issue "p-5" :labels '("docs" "build"))
                      (agent-workspace-test-room--issue "p-6" :status 'closed :assignee "Yorgos")
                      (agent-workspace-test-room--issue "p-7" :title "Fix the lexer" :created-by "ada" :created now)
                      (agent-workspace-test-room--issue "p-8" :created-by "Yorgos" :created now)
                      (agent-workspace-test-room--issue "p-9" :created-by "ada" :created "2020-01-01T00:00:00Z"))))
    (puthash project (list (agent-workspace--make-agent :name "ada" :role "scribe" :project project)
                           (agent-workspace--make-agent :name "ken" :role "builder" :project project))
             agent-workspace--crews)
    ;; After ada's bd command.
    (should (equal (agent-workspace--issues-said project before after "ada" since)
                   '(("ken" . "claimed p-1") ("ken" . "closed p-3") ("ada" . "closed p-4")
                     ("ada" . "labelled p-5 build") ("ada" . "filed: Fix the lexer"))))
    ;; No agent's bd command led to it (gr): only what the issues say.
    (should (equal (agent-workspace--issues-said project before after nil since)
                   '(("ken" . "claimed p-1") ("ken" . "closed p-3") ("ada" . "filed: Fix the lexer"))))
    ;; Nothing changed: nothing said.
    (should-not (agent-workspace--issues-said project after after "ada" since))))

(ert-deftest agent-workspace-room/an-agent-holding-two-issues ()
  "An agent of the crew that takes an issue while it holds one (in progress,
assigned to it): said once, under its name, those it held first, in the
warning colour, its line reading the new one; not again while it holds
the same; again as it takes a third, or another once one is closed.  One
outside the crew's, and an issue open or closed, not held."
  (let* ((project (agent-workspace--root (agent-workspace-test-room--project "holds")))
         (agent-workspace--crews (make-hash-table :test #'equal))
         (since (float-time))
         ;; p-1 to p-4 linus's, in STATUSES; p-5 and p-6 Yorgos's, p-6 in
         ;; OTHER.
         (issues (lambda (statuses other)
                   (append (cl-loop for status in statuses for n from 1
                                    collect (agent-workspace-test-room--issue
                                             (format "p-%d" n) :status status :assignee "linus"))
                           (list (agent-workspace-test-room--issue "p-5" :status 'in_progress :assignee "Yorgos")
                                 (agent-workspace-test-room--issue "p-6" :status other :assignee "Yorgos")))))
         (one (funcall issues '(in_progress open closed open) 'open))
         (two (funcall issues '(in_progress in_progress closed open) 'in_progress)))
    (puthash project (list (agent-workspace--make-agent :name "ada" :role "scribe" :project project)
                           (agent-workspace--make-agent :name "linus" :role "builder" :project project))
             agent-workspace--crews)
    ;; linus claims p-2 while holding p-1 (Yorgos p-6 while holding p-5:
    ;; not the crew's).
    (let* ((said (agent-workspace--issues-said project one two "linus" since))
           (holds (cdr (cadr said))))
      (should (equal said '(("linus" . "claimed p-2") ("linus" . "holds 2 issues: p-1, p-2"))))
      (should (equal (get-text-property 0 'agent-workspace-issue-id holds) "p-2"))
      (should (eq (get-text-property 0 'agent-workspace-level holds) 'warning))
      ;; The claim's line, as ever.
      (should-not (get-text-property 0 'agent-workspace-level (cdar said))))
    ;; Still the same two: not said again.
    (should-not (agent-workspace--issues-said project two two nil since))
    ;; A third: said again, the two first.
    (should (equal (agent-workspace--issues-said
                    project two (funcall issues '(in_progress in_progress closed in_progress) 'in_progress) nil since)
                   '(("linus" . "claimed p-4") ("linus" . "holds 3 issues: p-1, p-2, p-4"))))
    ;; p-1 closed, p-4 claimed: two again, one of them new.
    (should (equal (agent-workspace--issues-said
                    project two (funcall issues '(closed in_progress closed in_progress) 'in_progress) nil since)
                   '(("linus" . "closed p-1") ("linus" . "claimed p-4") ("linus" . "holds 2 issues: p-2, p-4"))))
    ;; One closed, one left: nothing of holding.
    (should (equal (agent-workspace--issues-said
                    project two (funcall issues '(closed in_progress closed open) 'in_progress) nil since)
                   '(("linus" . "closed p-1"))))
    ;; Posted as an issue's line, its level with it.
    (with-temp-buffer
      (let ((room (current-buffer))
            (posted nil))
        (cl-letf (((symbol-function 'agent-workspace--room-feed) (lambda (_project) room))
                  ((symbol-function 'agent-workspace-room-post)
                   (lambda (_project &rest entry) (push entry posted))))
          (agent-workspace--room-issues-h project (list :issues one))
          (agent-workspace--room-issues-h project (list :issues two :actor "linus")))
        (should (equal (mapcar (lambda (entry) (list (plist-get entry :text) (plist-get entry :issue-id)
                                                     (plist-get entry :level)))
                               (reverse posted))
                       '(("claimed p-2" "p-2" nil) ("holds 2 issues: p-1, p-2" "p-2" warning))))))
    ;; Drawn in the warning colour, as an issue's line.
    (let ((line (car (agent-workspace--room-entry-lines
                      "/nowhere/" (list :kind 'issue :agent "linus" :text "holds 2 issues: p-1, p-2"
                                        :issue-id "p-2" :level "warning")
                      80))))
      (should (string-search "◆ holds 2 issues: p-1, p-2" line))
      (should (memq 'warning (ensure-list (get-text-property (string-search "holds" line) 'face line)))))
    (let ((line (car (agent-workspace--room-entry-lines
                      "/nowhere/" (list :kind 'issue :agent "linus" :text "claimed p-2" :issue-id "p-2") 80))))
      (should-not (memq 'warning (ensure-list (get-text-property (string-search "claimed" line) 'face line)))))))

(ert-deftest agent-workspace-room/what-agents-did-to-issues-in-the-feed ()
  "An agent's command with bd in it (on several lines, through a variable)
asks for a fetch, noted as its: the first after the app opens is the
baseline (nothing said for what was there); then what changed, under the
agent's name, in the feed. One asked while a fetch runs is done after it. A
change of yours (gr: no agent's), nothing. The app opened again: a baseline
again."
  (should (agent-workspace--bd-command-p "bd create \\\n  --title 'Fix it' \\\n  --description \"$(cat <<'EOF'\nx\nEOF\n)\""))
  (should (agent-workspace--bd-command-p "cd x && bd update proj-a1b --claim"))
  (should (agent-workspace--bd-command-p "B=bd; $B close proj-a1b"))
  (should-not (agent-workspace--bd-command-p "abd --x; bd-tool run; git status"))
  (agent-workspace-test-room "fetched"
    (make-directory (expand-file-name ".beads" project))
    (agent-workspace-create :role "scribe" :name "ada")
    (let* ((calls nil)
           (now (format-time-string "%FT%TZ" nil t))
           ;; bd answering the fetch running: ALL open, DONE closed today.
           (answer (lambda (all &optional done)
                     (dolist (call (prog1 (nreverse calls) (setq calls nil)))
                       (funcall (cdr call) (cond ((member "ready" (car call)) nil)
                                                 ((member "closed" (car call)) done)
                                                 ((member "config" (car call)) '((value . "p")))
                                                 (t all))))))
           (issue (lambda (id &rest more)
                    (append more `((id . ,id) (title . ,(concat "Title of " id)) (status . "open")
                                   (created_by . "ada") (created_at . "2020-01-01T00:00:00Z"))))))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-room--refresh)
                ((symbol-function 'executable-find) (lambda (name &rest _) (and (equal name "bd") "/usr/bin/bd")))
                ((symbol-function 'agent-workspace--bd)
                 (lambda (_dir args callback) (push (cons args callback) calls) nil)))
        ;; The baseline: what's there, nothing said. Its prefix asked too,
        ;; the first time only.
        (agent-workspace--issues-refresh project)
        (should (= (length calls) 4))
        (funcall answer (list (funcall issue "p-1")))
        (should-not (string-search "p-1" (agent-workspace-test-room--feed project)))
        ;; Ada's bd command; another while its fetch runs.
        (agent-workspace--issues-refresh-soon project "ada")
        (should (agent-workspace-test-wait-for (lambda () calls) 5))
        (agent-workspace--issues-refresh-soon project "ada")
        (agent-workspace-test-sleep 0.7)
        (should (= (length calls) 3))
        (funcall answer (list (funcall issue "p-1" '(status . "in_progress") '(assignee . "ada"))
                              (funcall issue "p-2" '(title . "Fix the lexer") `(created_at . ,now))))
        (let ((feed (agent-workspace-test-room--feed project)))
          (should (string-search "◆ claimed p-1" feed))
          (should (string-search "◆ filed: Fix the lexer" feed))
          (should-not (string-search "Title of p-1" feed)))
        ;; Fetched again, after it.
        (should (= (length calls) 3))
        (funcall answer (list (funcall issue "p-1" '(status . "in_progress") '(assignee . "ada"))
                              (funcall issue "p-2" '(title . "Fix the lexer") '(labels "build"))))
        (should (string-search "◆ labelled p-2 build" (agent-workspace-test-room--feed project)))
        ;; Yours (gr): closed, nobody's: nothing.
        (agent-workspace--issues-refresh project)
        (funcall answer (list (funcall issue "p-1" '(status . "in_progress") '(assignee . "ada")))
                 (list (funcall issue "p-2" '(status . "closed") '(title . "Fix the lexer"))))
        (should-not (string-search "closed p-2" (agent-workspace-test-room--feed project)))
        ;; The app opened again (its crew with it, from crew.json): its first
        ;; fetch a baseline again.
        (agent-workspace--close-app project)
        (setq calls nil)
        (agent-workspace-open t)
        (unless (agent-workspace-agent "ada" project)
          (agent-workspace-create :role "scribe" :name "ada"))
        (unless calls (agent-workspace--issues-refresh project))
        (funcall answer (list (funcall issue "p-3" `(created_at . ,now))))
        (should-not (string-search "p-3" (agent-workspace-test-room--feed project)))
        (agent-workspace--issues-refresh-soon project "ada")
        (should (agent-workspace-test-wait-for (lambda () calls) 5))
        (funcall answer (list (funcall issue "p-3" `(created_at . ,now))
                              (funcall issue "p-4" '(title . "Again") `(created_at . ,now))))
        (should (string-search "◆ filed: Again" (agent-workspace-test-room--feed project)))))))

(ert-deftest agent-workspace-room/a-fetch-that-hangs ()
  "bd hanging on a fetch: stopped after `agent-workspace-issues-timeout', its
bd commands killed, the list saying so; a fetch asked for meanwhile done
after it. gr while one hangs: it's stopped and a new one started; bd
answering again, the list as fetched, however slowly bd answers within
the fetch's usual time (doom-pbk.43; doom-pbk.144: the full suite's load
took its three bd commands past the 1 s the hanging part has)."
  (agent-workspace-test-room "hangs"
    (make-directory (expand-file-name ".beads" project))
    (let* ((bin (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "hanging-bd-") t)))
           (hang (expand-file-name "hang" bin))
           (slow (expand-file-name "slow" bin))
           (exec-path (cons bin exec-path))
           (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
           (agent-workspace-issues-timeout 1)
           (buffer (agent-workspace--issues-buffer project))
           (bds (lambda () (seq-filter (lambda (process) (and (equal (process-get process 'agent-workspace-project)
                                                                     (agent-workspace--root project))
                                                              (process-live-p process)))
                                       (process-list)))))
      (with-temp-file (expand-file-name "bd" bin)
        (insert "#!/bin/sh\n[ \"$1\" = ready ] && [ -f " (shell-quote-argument hang) " ] && exec sleep 300\n"
                "[ -f " (shell-quote-argument slow) " ] && sleep 1.5\n"
                "echo '[{\"id\":\"p-1\",\"title\":\"Fix it\",\"status\":\"open\"}]'\n"))
      (set-file-modes (expand-file-name "bd" bin) #o755)
      (write-region "" nil hang)
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-room--refresh))
        (agent-workspace--issues-refresh project)
        (should (buffer-local-value 'agent-workspace--issues-pending buffer))
        ;; Another asked for meanwhile: waits for it.
        (agent-workspace--issues-refresh project)
        (should (buffer-local-value 'agent-workspace--issues-again buffer))
        (should (agent-workspace-test-wait-for (lambda () (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :error))
                                5))
        (should (equal (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :error)
                       "bd didn't answer in 1s: gr fetches again."))
        (should (string-search "bd didn't answer in 1s" (with-current-buffer buffer (buffer-string))))
        ;; The one asked for meanwhile, started (hanging too).
        (should (buffer-local-value 'agent-workspace--issues-pending buffer))
        (should-not (buffer-local-value 'agent-workspace--issues-again buffer))
        ;; gr: stopped, a new one started.
        (let ((before (buffer-local-value 'agent-workspace--issues-pending buffer))
              (killed (funcall bds)))
          (should killed)
          (with-current-buffer buffer (agent-workspace-issues-refresh))
          (should-not (seq-some #'process-live-p killed))
          (should (buffer-local-value 'agent-workspace--issues-pending buffer))
          (should-not (eq (buffer-local-value 'agent-workspace--issues-pending buffer) before)))
        ;; bd answering again, slower than the 1 s above (as a busy machine
        ;; makes it): gr fetches, in the fetch's usual time.
        (delete-file hang)
        (write-region "" nil slow)
        (let ((agent-workspace-issues-timeout 30))
          (with-current-buffer buffer (agent-workspace-issues-refresh)))
        (should (agent-workspace-test-wait-for (lambda () (not (buffer-local-value 'agent-workspace--issues-pending buffer))) 30))
        (should-not (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :error))
        (should (string-search "p-1" (with-current-buffer buffer (buffer-string))))
        (should-not (funcall bds))))))

(ert-deftest agent-workspace-room/a-post-appends-its-lines ()
  "A post with nothing above it changed appends its lines, the feed not
drawn again; at its kept limit the oldest line goes from the top. Several
changes in a command (an #all event to 4 agents, 500 entries kept): drawn
again once, after it, the command well under 100 ms. Neither the room nor
the issue list keeps undo (doom-pbk.48)."
  (agent-workspace-test-room "appends"
    (dolist (spec '(("ada" "builder") ("ken" "builder") ("sam" "investigator") ("liz" "builder")))
      (agent-workspace-create :role (cadr spec) :name (car spec)))
    (agent-workspace-test-room--open project)
    (let* ((agent-workspace-room-kept 500)
          (redraws 0)
          (count (lambda (&rest _) (setq redraws (1+ redraws))))
          (buffer (agent-workspace--room-buffer project)))
      (dotimes (i 500)
        (agent-workspace-room-post project :kind 'note :agent "ada" :text (format "note %d, some words" i)))
      (agent-workspace--room-buffer project)
      (advice-add 'agent-workspace--room-redraw :before count)
      (unwind-protect
          (progn
            ;; A post: appended, the first line gone, nothing drawn again.
            (let ((lines (with-current-buffer buffer (count-lines (point-min) (point-max)))))
              (agent-workspace-room-post project :kind 'note :agent "ada" :text "the last one")
              (should (= redraws 0))
              (with-current-buffer buffer
                (should (= (count-lines (point-min) (point-max)) lines))
                (should (string-suffix-p "the last one\n" (buffer-substring-no-properties (point-min) (point-max))))
                (should-not (string-search "note 0," (buffer-string)))
                (should (string-search "note 1," (buffer-string)))))
            ;; An #all event to the 4 of them: drawn again once, after it.
            (cl-letf (((symbol-function 'agent-workspace--set-session-mode) #'ignore))
              (let ((times nil))
                (dotimes (_ 3)
                  (setq redraws 0)
                  (let ((start (float-time)))
                    (agent-workspace-inbox-add project "#all" "build 42 broke" :from "ci" :limits nil)
                    (push (- (float-time) start) times))
                  (should (= redraws 0))
                  (agent-workspace--room-buffer project)
                  (should (= redraws 1)))
                (should (< (apply #'min times) 0.1))))
            (with-current-buffer buffer
              (should (string-search "✉ → liz build 42 broke" (buffer-string)))))
        (advice-remove 'agent-workspace--room-redraw count))
      (should (eq (buffer-local-value 'buffer-undo-list buffer) t))
      (should (eq (buffer-local-value 'buffer-undo-list (agent-workspace--issues-buffer project)) t)))))

;; Redisplay, which runs
;; `window-buffer-change-functions', doesn't in batch: run by hand.
(ert-deftest agent-workspace-room/hidden-not-drawn ()
  "No window showing the feed: posts, issue fetches and an agent's changes
don't draw it, only its bar.  Shown, it's drawn once, every entry there,
its filter and its folded threads as they were, following the end."
  (agent-workspace-test-room "hidden"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (dolist (text '("first of it" "second of it"))
      (agent-workspace-room-post project :kind 'event :agent "ci" :to "ada" :text text :thread "t1"))
    (agent-workspace-room-post project :kind 'reply :agent "ada" :text "an answer")
    (let* ((buffer (agent-workspace--room-buffer project))
           (redraws 0)
           (count (lambda (&rest _) (setq redraws (1+ redraws)))))
      (with-current-buffer buffer
        (setq agent-workspace--room-filter 'activity
              agent-workspace--room-folded '("t1")))
      (agent-workspace--room-redraw project)
      (agent-workspace--activity-pane-toggle (agent-workspace--app project))
      (should-not (get-buffer-window buffer t))
      (advice-add 'agent-workspace--room-redraw :before count)
      (unwind-protect
          (progn
            (dotimes (i 3)
              (agent-workspace-room-post project :kind 'note :agent "ada" :text (format "note %d" i)))
            (dolist (status '(open closed))
              (agent-workspace--room-issues-h
               project (list :issues (list (agent-workspace-test-room--issue "p-1" :status status)))))
            ;; An agent's name or a hand's buttons changed: in its timer.
            (agent-workspace--room-redraw-soon project)
            (let ((bars 0))
              (cl-letf (((symbol-function 'agent-workspace--activity-pane-redraw)
                         (lambda (_app) (setq bars (1+ bars)))))
                (should (agent-workspace-test-wait-for
                         (lambda () (not (buffer-local-value 'agent-workspace--room-soon buffer))))))
              (should (= bars 1)))
            (should (= redraws 0))
            (with-current-buffer buffer
              (should-not (string-search "note 0" (buffer-string))))
            ;; Shown again by its panel.
            (agent-workspace-test-room--open project)
            (should (= redraws 1))
            (with-current-buffer buffer
              (let ((text (buffer-string)))
                (dolist (part '("first of it" "1 more (TAB)" "note 0" "note 1" "note 2"))
                  (should (string-search part text)))
                (should-not (string-search "second of it" text))
                (should-not (string-search "an answer" text)))
              (should (= (window-point (get-buffer-window buffer)) (point-max))))
            ;; It follows new posts again, appended.
            (agent-workspace-room-post project :kind 'note :agent "ada" :text "seen at once")
            (should (= redraws 1))
            (with-current-buffer buffer
              (should (string-suffix-p "seen at once\n" (buffer-string)))
              (should (= (window-point (get-buffer-window buffer)) (point-max))))
            ;; Shown otherwise (a window configuration put back).
            (agent-workspace--activity-pane-toggle (agent-workspace--app project))
            (agent-workspace-room-post project :kind 'note :agent "ada" :text "while away")
            (let ((window (selected-window)))
              (set-window-dedicated-p window nil)
              (set-window-buffer window buffer)
              (with-current-buffer buffer
                (should (memq #'agent-workspace--room-shown-h window-buffer-change-functions))
                (agent-workspace--room-shown-h window)
                (agent-workspace--room-shown-h window)
                (should (string-suffix-p "while away\n" (buffer-string)))))
            (should (= redraws 2)))
        (advice-remove 'agent-workspace--room-redraw count)))))

(ert-deftest agent-workspace-room/several-lines-on-one ()
  "An event or a message of several lines shows its first lines on one,
cut as a reply's, never a line at column 0; kept whole (doom-pbk.52)."
  (agent-workspace-test-room "lines"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-room-post project :kind 'event :agent "ci" :to "ada"
                               :text "Build 42 failed:\nerror: test_lexer failed\nerror: test_parser failed\n  at line 12")
    (agent-workspace-room-post project :kind 'you :to "ada" :text "First line\nsecond\nthird")
    (let ((lines (split-string (agent-workspace-test-room--feed project) "\n" t)))
      (should (seq-find (lambda (line) (string-search "✉ → ada Build 42 failed: error: test_lexer failed error: test_parser failed" line))
                        lines))
      (should (seq-find (lambda (line) (string-search "→ ada First line second third" line)) lines))
      (should-not (seq-find (lambda (line) (string-prefix-p "error:" line)) lines))
      (should-not (seq-find (lambda (line) (string-prefix-p "  at line 12" line)) lines)))
    ;; Kept whole.
    (should (string-search "\\n  at line 12" (with-temp-buffer
                                                (insert-file-contents (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project))
                                                (buffer-string))))))

(ert-deftest agent-workspace-room/a-monitor-s-line ()
  "A monitor's line: its glyph and name where an agent's avatar and name go,
its text under the room's text column, in the face its level says (as
the room's file keeps it too): error, warning, else the text's own."
  (dolist (case '((error . error) ("warning" . warning) (nil . nil)))
    (let* ((entry (list :time "10:00" :kind 'monitor :monitor "stuck-on-issue" :to "linus"
                        :text "linus stalled 25m: sent linus" :level (car case)))
           (line (car (agent-workspace--room-entry-lines "/nowhere/" entry 80)))
           (at (string-search "linus stalled" line)))
      (should (string-match-p "\\` 10:00 .  stuck-on-issue       linus stalled 25m: sent linus\\'" line))
      (should (= (string-width (substring line 0 at)) agent-workspace--room-indent))
      (should (eq (get-text-property at 'face line) (cdr case))))))

(defun agent-workspace-test-room--entry-line (project entry)
  "PROJECT's room's line of ENTRY, no properties."
  (substring-no-properties (car (agent-workspace--room-entry-lines project entry 120))))

(ert-deftest agent-workspace-room/an-agent-s-role ()
  "An entry about an agent has its role, in room.jsonl too: beside its name,
dimmed, the texts in one column, each wrapped under it.  It stays once the
agent left, what's posted of it then too, and once the app opens again."
  (agent-workspace-test-room "role"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (should (equal (plist-get (agent-workspace-room-post project :kind 'issue :agent "ada" :text "claimed p-1") :role)
                     "builder"))
      ;; Not an agent's: none.
      (should-not (plist-member (agent-workspace-room-post project :kind 'event :agent "ci" :to "ada" :text "broke")
                                :role))
      (should-not (plist-member (agent-workspace-room-post project :kind 'you :to "ada" :text "fix it") :role))
      (should-not (plist-member (agent-workspace-room-post project :kind 'monitor :monitor "stuck-on-issue" :text "fired")
                                :role))
      (agent-workspace-forget ada 'keep)
      (should (equal (plist-get (agent-workspace-room-post project :kind 'note :agent "ada" :text "removed") :role)
                     "builder")))
    (dotimes (_ 2)
      (let ((feed (agent-workspace-test-room--feed project)))
        (dolist (line '("▌A ada (builder)        joined · " "▌A ada (builder)        ◆ claimed p-1\n"
                        "▌A ada (builder)        left the crew\n" "▌A ada (builder)        removed\n"
                        "▌C ci                   ✉ → ada broke\n" "   you                  → ada fix it\n"
                        "   stuck-on-issue       fired\n"))
          (should (string-search (string-trim-left line) feed))))
      ;; Read back from its file.
      (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-quit))
      (clrhash agent-workspace--room-roles)
      (agent-workspace-open t))
    (let* ((entry (seq-find (lambda (entry) (equal (plist-get entry :text) "claimed p-1"))
                            (agent-workspace--room-load project)))
           (line (car (agent-workspace--room-entry-lines project entry 120))))
      (should (equal (plist-get entry :role) "builder"))
      (should (eq (get-text-property (string-search "(builder)" line) 'face line) 'shadow))
      (should (= (string-width (substring line 0 (string-search "◆" line))) agent-workspace--room-indent))
      (should (equal (get-text-property 0 'wrap-prefix line) (make-string agent-workspace--room-indent ?\s))))))

(defun agent-workspace-test-room--avatars (project)
  "PROJECT's feed's avatars, a line each: (TEXT FACE DISPLAY COLUMN).
COLUMN: where the line's name starts."
  (with-current-buffer (agent-workspace--room-buffer project)
    (save-excursion
      (goto-char (point-min))
      (let ((avatars nil))
        (while (re-search-forward "^ [0-9:]+ \\(▌.\\) \\(\\w\\)" nil t)
          (let ((at (match-beginning 1)))
            (push (list (match-string-no-properties 1) (get-text-property at 'face)
                        (get-text-property at 'display)
                        (- (match-beginning 2) (line-beginning-position)))
                  avatars)))
        (nreverse avatars)))))

(ert-deftest agent-workspace-room/the-avatar-of-one-that-left ()
  "An agent that left the crew: its lines, those already shown too, have
its initial in a box as the others', on the shadow face's colour, no dot;
in a terminal, or without SVG, ▌A in that face."
  (dolist (drawn '(box terminal no-svg))
    (agent-workspace-test-room (format "left-avatar-%s" drawn)
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) (lambda () (not (eq drawn 'terminal))))
                ((symbol-function 'image-type-available-p) (lambda (&rest _) (not (eq drawn 'no-svg))))
                ;; The SVG itself, to look into.
                ((symbol-function 'agent-ui-svg-image) #'identity)
                ((symbol-function 'agent-ui-color) (lambda (face) (format "%s" face))))
        (let ((ada (agent-workspace-create :role "builder" :name "ada")))
          (agent-workspace-create :role "builder" :name "ken")
          (agent-workspace--set-state ada 'stuck)
          (agent-workspace-test-room--open project)
          (let* ((before (agent-workspace-test-room--avatars project))
                 (box (nth 2 (assoc "▌A" before))))
            (if (not (eq drawn 'box))
                (should-not (seq-some #'caddr before))
              (should (equal (dom-attr (dom-by-tag box 'rect) 'fill)
                             (format "%s" (agent-workspace-agent-face ada))))
              (should (dom-by-tag box 'circle)))
            (agent-workspace-forget ada 'keep)
            (let* ((after (agent-workspace-test-room--avatars project))
                   (left (seq-filter (lambda (avatar) (equal (car avatar) "▌A")) after)))
              ;; Those shown before it left, and its last.
              (should (> (length left) (seq-count (lambda (avatar) (equal (car avatar) "▌A")) before)))
              (should (= (length (seq-uniq (mapcar #'cadddr after))) 1))
              ;; Ken's as they were.
              (should (equal (assoc "▌K" after) (assoc "▌K" before)))
              (pcase-dolist (`(,_ ,face ,display ,_) left)
                (should (eq face 'shadow))
                (if (not (eq drawn 'box))
                    (should-not display)
                  (should-not (dom-by-tag display 'circle))
                  (should (equal (dom-children (car (dom-by-tag display 'text))) '("A")))
                  (let ((rect (dom-by-tag display 'rect)))
                    (should (equal (dom-attr rect 'fill) "shadow"))
                    (dolist (size '(x y width height rx))
                      (should (equal (dom-attr rect size) (dom-attr (dom-by-tag box 'rect) size))))))))))))))

(ert-deftest agent-workspace-room/the-coordinator-s-lines ()
  "The coordinator's lines: its robot and its name in its own colour, not in
grey as those of an agent that left, their texts in one column; with the
nerd icons on a box or without SVG, and in a terminal."
  (dolist (drawn '(box terminal no-svg))
    (agent-workspace-test-room (format "coordinator-%s" drawn)
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) (lambda () (not (eq drawn 'terminal))))
                ((symbol-function 'agent-workspace--nerd) (lambda (_) "R"))
                ((symbol-function 'image-type-available-p) (lambda (&rest _) (not (eq drawn 'no-svg))))
                ;; The SVG itself, to look into.
                ((symbol-function 'agent-ui-svg-image) #'identity)
                ((symbol-function 'agent-ui-color) (lambda (face) (format "%s" face))))
        (agent-workspace-create :role "builder" :name "ken")
        (cl-flet ((line (kind name)
                    (car (agent-workspace--room-entry-lines
                          project (list :time "12:04" :kind kind :agent name :text "Said") 120))))
          (let* ((colour (list :foreground (face-foreground 'agent-workspace-coordinator nil t)))
                 (robot (if (eq drawn 'terminal) "☻" "R")))
            (dolist (kind '(issue question))
              (let* ((line (line kind "coordinator"))
                     (bar (string-search "▌" line))
                     (box (get-text-property bar 'display line)))
                (should (string-search (concat "▌" robot " coordinator ") line))
                (should (equal (get-text-property bar 'face line) colour))
                (should (equal (get-text-property (1+ bar) 'face line)
                               (if (eq drawn 'terminal) colour
                                 (list (list :family (agent-workspace--nerd-family)) colour))))
                (should (equal (get-text-property (string-search "coordinator" line) 'face line) (list colour 'bold)))
                (if (not (eq drawn 'box))
                    (should-not box)
                  (should (equal (dom-attr (dom-by-tag box 'rect) 'fill) "agent-workspace-coordinator"))
                  (should (equal (dom-children (car (dom-by-tag box 'text))) (list robot)))
                  (should-not (dom-by-tag box 'circle)))
                ;; In the agents' columns.
                (dolist (word '("▌" "Said"))
                  (should (= (string-width (substring line 0 (string-search word line)))
                             (let ((ken (line kind "ken")))
                               (string-width (substring ken 0 (string-search word ken)))))))))
            ;; One that left: its letter and name in grey.
            (let ((left (line 'issue "ada")))
              (should (string-search "▌A ada " left))
              (dolist (word '("▌A" "ada"))
                (should (eq (get-text-property (string-search word left) 'face left) 'shadow))))))))))

(ert-deftest agent-workspace-room/a-role-of-one-that-left-from-home ()
  "An agent already home that leaves the crew: its last line has its role as
it left, changed at home or never posted before, what's posted after too."
  (dolist (role '("tester" nil))
    (agent-workspace-test-room "left-from-home"
      (let ((ada (agent-workspace-create :role "builder" :name "ada")))
        (agent-workspace-kill ada)
        (if role
            (agent-workspace-set-role ada role)
          ;; Home since before its room noted roles.
          (clrhash agent-workspace--room-roles))
        (agent-workspace-forget ada 'keep)
        (let ((left (seq-find (lambda (entry) (equal (plist-get entry :kind) 'left))
                              (agent-workspace--room-load project)))
              (after (agent-workspace-room-post project :kind 'note :agent "ada" :text "removed")))
          (should left)
          (should (equal (plist-get left :role) (or role "builder")))
          (should (equal (plist-get after :role) (or role "builder"))))))))

(ert-deftest agent-workspace-room/kept-without-a-role ()
  "An entry kept without a role: the role of the crew's agent of that name,
else its name alone."
  (agent-workspace-test-room "no-role"
    (agent-workspace-create :role "builder" :name "ada")
    (should (string-search "▌A ada (builder)        went home"
                           (agent-workspace-test-room--entry-line
                            project '(:time "10:00" :kind home :agent "ada" :text "went home"))))
    (should (string-search "▌E eve                  went home"
                           (agent-workspace-test-room--entry-line
                            project '(:time "10:00" :kind home :agent "eve" :text "went home"))))
    ;; Its own, not that of an agent named as it was since.
    (should (string-search "▌A ada (tester)         went home"
                           (agent-workspace-test-room--entry-line
                            project '(:time "10:00" :kind home :agent "ada" :role "tester" :text "went home"))))))

(ert-deftest agent-workspace-room/a-role-said-once ()
  "A text starting with the agent's name and role says them once; a name and
role too long for their column are cut, the text in its column."
  (dolist (case '(("eve" "tester" "eve (tester) joined · x" "▌E eve (tester)         joined · x")
                  ("eve" nil "eve (tester) joined" "▌E eve                  eve (tester) joined")
                  ("eve" "tester" "evening (tester) runs" "▌E eve (tester)         evening (tester) runs")
                  ("alexandria" "investigator" "went home" "▌A alexandria (investi… went home")))
    (pcase-let ((`(,name ,role ,text ,line) case))
      (should (equal (agent-workspace-test-room--entry-line
                      "/nowhere/" (list :time "10:00" :kind 'joined :agent name :role role :text text))
                     (concat " 10:00 " line))))))

(ert-deftest agent-workspace-room/kept-without-nil ()
  "A line's nil values aren't kept as \"nil\": read back, none; t read back
true (doom-pbk.172)."
  (agent-workspace-test-room "nil-kept"
    (agent-workspace-room-post project :kind 'note :agent nil :text "merged" :again nil :seen t)
    (let ((text (with-temp-buffer
                  (insert-file-contents (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project))
                  (buffer-string))))
      (should-not (string-search "\"nil\"" text)))
    (let ((entry (car (last (agent-workspace--room-load project)))))
      (should (equal (plist-get entry :text) "merged"))
      (should-not (plist-get entry :agent))
      (should-not (plist-get entry :again))
      (should (eq (plist-get entry :seen) t)))))

(defun agent-workspace-test-room--crew-said (project)
  "PROJECT's room with a line of each group (ada and ken in its crew):
ken joining (crew), ada's hand (hand), yours to ken and his answer
(talk), ada claiming p-1 (issue), stuck-on-issue sending ada a nudge
\(monitor), ci's event to ken (message)."
  (let ((ada (agent-workspace-create :role "builder" :name "ada")))
    (agent-workspace-create :role "builder" :name "ken")
    (agent-workspace--raise-hand ada '(:kind question :title "restore or rebuild?"))
    (agent-workspace-room-post project :kind 'you :to "ken" :text "look at the lexer")
    (agent-workspace-room-post project :kind 'reply :agent "ken" :text "Fixed the lexer")
    (agent-workspace-room-post project :kind 'issue :agent "ada" :text "claimed p-1" :issue-id "p-1")
    (agent-workspace-room-post project :kind 'monitor :monitor "stuck-on-issue" :to "ada" :text "sent ada: Say why.")
    (agent-workspace-room-post project :kind 'event :agent "ci" :to "ken" :text "build 42 broke")))

(ert-deftest agent-workspace-room/its-groups ()
  "Each kind of line talk (yours, the answers) or the crew's activity, in
its group, defined once (`agent-workspace-room-kinds'); an entry read
back from room.jsonl (its kind a string) the same; a kind not listed a
note."
  (should (eq (agent-workspace-room-group '(:kind you)) 'talk))
  (should (eq (agent-workspace-room-group '(:kind reply)) 'talk))
  (should (eq (agent-workspace-room-group '(:kind "reply")) 'talk))
  (should (eq (agent-workspace-room-group '(:kind hand)) 'hand))
  (should (eq (agent-workspace-room-group '(:kind offer)) 'issue))
  (should (eq (agent-workspace-room-group '(:kind event-done)) 'message))
  (should (eq (agent-workspace-room-group '(:kind monitor)) 'monitor))
  (should (eq (agent-workspace-room-group '(:kind "stuck")) 'crew))
  (should (eq (agent-workspace-room-group '(:kind something-new)) 'note))
  (should-not (agent-workspace-room-activity-p '(:kind you)))
  (should (agent-workspace-room-activity-p '(:kind issue)))
  (should (agent-workspace-room-activity-p '(:kind note))))

(ert-deftest agent-workspace-room/filtered ()
  "F: all; talk only, yours and the answers; activity only, the rest; the
hands, issues, messages or monitors only; an agent's, its lines and
those to it.  Picked from a list (now ...), its words on the panel's
header line."
  (agent-workspace-test-room "filter"
    (agent-workspace-test-room--crew-said project)
    (agent-workspace-test-room--open project)
    (let ((all '("joined" "restore or rebuild?" "look at the lexer" "Fixed the lexer" "claimed p-1" "Say why."
                 "build 42 broke")))
      (with-current-buffer (agent-workspace--room-buffer project)
        (pcase-dolist (`(,filter . ,shown)
                       '((talk "look at the lexer" "Fixed the lexer")
                         (activity "joined" "restore or rebuild?" "claimed p-1" "Say why." "build 42 broke")
                         (hand "restore or rebuild?")
                         (issue "claimed p-1")
                         (message "build 42 broke")
                         (monitor "Say why.")
                         ("ken" "ken joined" "look at the lexer" "Fixed the lexer" "build 42 broke")
                         (nil "joined" "restore or rebuild?" "look at the lexer" "Fixed the lexer" "claimed p-1"
                              "Say why." "build 42 broke")))
          (agent-workspace-room-filter filter)
          (let ((feed (agent-workspace-test-room--feed project)))
            (dolist (text all)
              (if (seq-some (lambda (one) (string-search text one)) shown)
                  (should (string-search text feed))
                (should-not (string-search text feed))))))
        ;; Picked from its list, its words in the header line.
        (let ((offered nil))
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (prompt collection &rest _)
                       (setq offered (list prompt collection))
                       "talk: yours and the agents' answers")))
            (call-interactively #'agent-workspace-room-filter))
          (should (equal (car offered) "Show (now all): "))
          (should (equal (cadr offered)
                         '("all" "talk: yours and the agents' answers" "activity: what the crew does" "hands"
                           "issues" "messages" "monitors" "ada's" "ken's")))
          (should (eq agent-workspace--room-filter 'talk)))
        (with-selected-window (get-buffer-window (current-buffer))
          (should (equal header-line-format '(:eval (agent-workspace--room-header))))
          (should (string-search "activity · talk" (substring-no-properties (agent-workspace--room-header)))))
        (agent-workspace-room-filter "ken")
        (with-selected-window (get-buffer-window (current-buffer))
          (should (string-search "activity · ken's" (substring-no-properties (agent-workspace--room-header)))))))))

(ert-deftest agent-workspace-room/ret-on-a-line ()
  "RET on an issue's line reads the issue (its id kept with it, or one of
the crew's issues its text names); on an answer, its agent's pane opens,
the stage again if the panel was full size."
  (agent-workspace-test-room "ret"
    (agent-workspace-test-room--crew-said project)
    (agent-workspace-room-post project :kind 'issue :agent "ken" :text "took p-7.2: Fix it")
    (agent-workspace-test-room--open project)
    (let ((read nil)
          (app (agent-workspace--app project)))
      (cl-letf (((symbol-function 'agent-workspace--reader-show)
                 (lambda (_project id &rest _) (setq read id)))
                ((symbol-function 'agent-workspace-issues-data)
                 (lambda (_project) (list :issues (list (list :id "p-7") (list :id "p-7.2"))))))
        (with-current-buffer (agent-workspace--room-buffer project)
          (cl-flet ((ret (text)
                      (goto-char (point-min))
                      (search-forward text)
                      (agent-workspace-room-open)))
            (ret "claimed p-1")
            (should (equal read "p-1"))
            (ret "took p-7.2")
            (should (equal read "p-7.2"))
            ;; An answer: its agent's pane, the panel folded.
            (setf (agent-workspace--app-view app) 'activity)
            (ret "Fixed the lexer")
            (should (eq (agent-workspace--app-view app) 'stage))
            (should (eq (agent-workspace--app-open app) (agent-workspace-agent "ken" project)))
            (should-not (agent-workspace--activity-pane-open-p app))))))))

;; ====== WHERE IT STAYS ======

(defun agent-workspace-test-room--notes (project from to)
  "Notes FROM to TO posted in PROJECT's room: \"note 01\"..."
  (cl-loop for i from from to to
           do (agent-workspace-room-post project :kind 'note :text (format "note %02d" i))))

(defun agent-workspace-test-room--window (project)
  "PROJECT's feed's window."
  (get-buffer-window (agent-workspace--room-buffer project)))

(defun agent-workspace-test-room--put (window what text &optional offset)
  "WINDOW's WHAT (`start' or `point') at TEXT's line in it (OFFSET in it),
or at TEXT itself (OFFSET `at')."
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char (point-min))
      (should (search-forward text nil t))
      (let ((at (if (eq offset 'at) (match-beginning 0) (+ (line-beginning-position) (or offset 0)))))
        (if (eq what 'start) (set-window-start window at) (set-window-point window at))))))

(defun agent-workspace-test-room--line (window what)
  "The line at WINDOW's WHAT (`start' or `point'), and how far in it is:
\(TEXT . COLUMN)."
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char (if (eq what 'start) (window-start window) (window-point window)))
      (cons (buffer-substring-no-properties (line-beginning-position) (line-end-position))
            (- (point) (line-beginning-position))))))

(defun agent-workspace-test-room--at-end-p (window)
  "Non-nil if WINDOW's point is at its buffer's end."
  (= (window-point window) (with-current-buffer (window-buffer window) (point-max))))

(ert-deftest agent-workspace-room/follows-from-its-last-line ()
  "Its cursor on the last line (at its end or not): a new line keeps it at
the end; moved off it, it stays; back on the last line, it follows again."
  (agent-workspace-test-room "follow"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 60)
    (let ((window (agent-workspace-test-room--window project)))
      (should (agent-workspace-test-room--at-end-p window))
      (should (> (window-start window) 1))
      ;; On the last line, at its start: it follows.
      (agent-workspace-test-room--put window 'point "note 60")
      (agent-workspace-test-room--notes project 61 61)
      (should (agent-workspace-test-room--at-end-p window))
      ;; Off it: it stays.
      (agent-workspace-test-room--put window 'point "note 30" 4)
      (agent-workspace-test-room--notes project 62 62)
      (should (= (cdr (agent-workspace-test-room--line window 'point)) 4))
      (should (string-search "note 30" (car (agent-workspace-test-room--line window 'point))))
      ;; Back on the last line: it follows again.
      (agent-workspace-test-room--put window 'point "note 62" 3)
      (agent-workspace-test-room--notes project 63 63)
      (should (agent-workspace-test-room--at-end-p window))
      (should (string-suffix-p "note 63\n" (agent-workspace-test-room--feed project))))))

(ert-deftest agent-workspace-room/stays-where-it-is ()
  "Its cursor on an earlier line (a line clicked, scrolled up): a new line
leaves its window where it was, its start and its cursor on the same lines,
never at the top; the same with the oldest entries dropped (their positions
shifted), its window selected or not; its start's entry dropped, the
nearest one after it."
  (agent-workspace-test-room "stay"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 60)
    (let* ((window (agent-workspace-test-room--window project))
           (buffer (window-buffer window))
           (kept (lambda () (length (buffer-local-value 'agent-workspace--room-entries buffer)))))
      (agent-workspace-test-room--put window 'start "note 20")
      (agent-workspace-test-room--put window 'point "note 25" 15)
      (agent-workspace-test-room--notes project 61 61)
      (should (string-search "note 20" (car (agent-workspace-test-room--line window 'start))))
      (should (= (cdr (agent-workspace-test-room--line window 'start)) 0))
      (should (string-search "note 25" (car (agent-workspace-test-room--line window 'point))))
      (should (= (cdr (agent-workspace-test-room--line window 'point)) 15))
      ;; The oldest dropped: positions shift, it stays on its lines.
      (let ((agent-workspace-room-kept (funcall kept))
            (start (window-start window)))
        (agent-workspace-test-room--notes project 62 63)
        (should (< (window-start window) start))
        (should (string-search "note 20" (car (agent-workspace-test-room--line window 'start))))
        (should (string-search "note 25" (car (agent-workspace-test-room--line window 'point))))
        (should (= (cdr (agent-workspace-test-room--line window 'point)) 15)))
      ;; Its window selected (the cursor in the feed): the same.
      (with-selected-window window
        (agent-workspace-test-room--notes project 64 64)
        (should (string-search "note 25" (car (agent-workspace-test-room--line window 'point))))
        (should (string-search "note 25" (buffer-substring (line-beginning-position) (line-end-position)))))
      (should (string-search "note 20" (car (agent-workspace-test-room--line window 'start))))
      (should (string-search "note 25" (car (agent-workspace-test-room--line window 'point))))
      ;; Its start's entry dropped (the oldest): the nearest one after it.
      (set-window-start window 1)
      (let ((first (car (agent-workspace-test-room--line window 'start)))
            (agent-workspace-room-kept (funcall kept)))
        (agent-workspace-test-room--notes project 65 65)
        (should (= (window-start window) 1))
        (should-not (equal (car (agent-workspace-test-room--line window 'start)) first))
        (should (string-search "note 25" (car (agent-workspace-test-room--line window 'point))))))))

(ert-deftest agent-workspace-room/each-window-on-its-own ()
  "Two windows on the feed: the one at the end follows, the other stays."
  (agent-workspace-test-room "windows"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 60)
    (let* ((window (agent-workspace-test-room--window project))
           (other (split-window window nil 'below)))
      (unwind-protect
          (progn
            (set-window-point window (with-current-buffer (window-buffer window) (point-max)))
            (agent-workspace-test-room--put other 'start "note 10")
            (agent-workspace-test-room--put other 'point "note 12")
            (agent-workspace-test-room--notes project 61 61)
            (should (agent-workspace-test-room--at-end-p window))
            (should (string-search "note 10" (car (agent-workspace-test-room--line other 'start))))
            (should (string-search "note 12" (car (agent-workspace-test-room--line other 'point)))))
        (delete-window other)))))

(ert-deftest agent-workspace-room/stays-on-a-hand-s-buttons ()
  "Its cursor on a hand's button: a new line leaves it there; the hand
answered, its buttons gone, the cursor on the hand's line, not at the top."
  (agent-workspace-test-room "buttons"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (cl-letf (((symbol-function 'agent-workspace-hand-options)
                 (lambda (agent &optional _key) (and (eq (agent-workspace-agent-state agent) 'hand)
                                      '(("Yes" . ignore) ("No" . ignore))))))
        (agent-workspace-test-room--notes project 1 20)
        (agent-workspace--raise-hand ada '(:kind question :title "restore or rebuild?"))
        (agent-workspace-test-room--notes project 21 60)
        (agent-workspace-test-room--open project)
        (let ((window (agent-workspace-test-room--window project)))
          (agent-workspace-test-room--put window 'start "note 10")
          (agent-workspace-test-room--put window 'point "[No]" 'at)
          (agent-workspace-test-room--notes project 61 61)
          (should (string-search "note 10" (car (agent-workspace-test-room--line window 'start))))
          (with-current-buffer (window-buffer window)
            (should (equal (buffer-substring-no-properties (window-point window) (+ (window-point window) 4))
                           "[No]")))
          ;; Answered elsewhere: its buttons go.
          (agent-workspace--set-state ada 'desk)
          (should-not (string-search "[No]" (agent-workspace-test-room--feed project)))
          (should (string-search "note 10" (car (agent-workspace-test-room--line window 'start))))
          (should (string-search "restore or rebuild?" (car (agent-workspace-test-room--line window 'point)))))))))

(ert-deftest agent-workspace-room/stays-when-a-thread-folds ()
  "A thread folded, then unfolded: the window stays on its lines; its
start on a line folded away, on the nearest one after it."
  (agent-workspace-test-room "fold"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 10)
    (dotimes (i 10)
      (agent-workspace-room-post project :kind 'note :thread "t1" :text (format "thread %02d" i)))
    (agent-workspace-test-room--notes project 11 60)
    (let* ((window (agent-workspace-test-room--window project))
           (buffer (window-buffer window)))
      (agent-workspace-test-room--put window 'start "thread 05")
      (agent-workspace-test-room--put window 'point "note 30" 12)
      (with-current-buffer buffer
        (setq agent-workspace--room-folded '("t1"))
        (agent-workspace--room-redraw project))
      (should (string-search "9 more" (agent-workspace-test-room--feed project)))
      (should (string-search "note 11" (car (agent-workspace-test-room--line window 'start))))
      (should (= (cdr (agent-workspace-test-room--line window 'point)) 12))
      (should (string-search "note 30" (car (agent-workspace-test-room--line window 'point))))
      (agent-workspace-test-room--put window 'start "note 05")
      (with-current-buffer buffer
        (setq agent-workspace--room-folded nil)
        (agent-workspace--room-redraw project))
      (should (string-search "note 05" (car (agent-workspace-test-room--line window 'start))))
      (should (string-search "note 30" (car (agent-workspace-test-room--line window 'point)))))))

(ert-deftest agent-workspace-room/a-region-through-a-redraw ()
  "The feed drawn again with an active region: kept, its mark on the same
text in its entry, or at the feed's end; the mark's entry gone (filtered
out), dropped, not left from the top of the feed, as a command would, for
Evil to leave its visual state."
  (agent-workspace-test-room "region"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 30)
    (let ((window (agent-workspace-test-room--window project))
          (transient-mark-mode t)
          (commands nil))
      (with-selected-window window
        (add-hook 'deactivate-mark-hook (lambda () (push this-command commands)) nil t)
        (cl-flet ((region (mark)
                    (goto-char (point-min))
                    (search-forward "note 20")
                    (push-mark mark t t)
                    ;; The notes posted asked for it.
                    (setq deactivate-mark nil)
                    (should (region-active-p)))
                  (at (text)
                    (save-excursion (goto-char (point-min)) (search-forward text) (match-beginning 0))))
          (region (at "note 10"))
          ;; The oldest gone: positions shift.
          (setq agent-workspace--room-entries (nthcdr 5 agent-workspace--room-entries))
          (agent-workspace--room-redraw project)
          (should mark-active)
          (should-not deactivate-mark)
          (should (= (mark) (at "note 10")))
          (should (= (point) (+ (at "note 20") (length "note 20"))))
          (region (point-max))
          (agent-workspace--room-redraw project)
          (should mark-active)
          (should (= (mark) (point-max)))
          (should-not commands)
          (region (at "note 10"))
          (setq agent-workspace--room-entries
                (seq-remove (lambda (entry) (string-search "note 10" (plist-get entry :text)))
                            agent-workspace--room-entries))
          (let ((this-command nil))
            (agent-workspace--room-redraw project))
          (should-not mark-active)
          (should (= (length commands) 1))
          (should (car commands)))))))

;; ====== THE COMPOSE LINE ======

(ert-deftest agent-workspace-room/who-a-message-goes-to ()
  "#name to it, #roles to the first free one (else the first live one), #all
to every live agent, no # to the selected one; an unknown name said
\(`agent-workspace-recipients', a package's way to send as the room does)."
  (agent-workspace-test-room "recipients"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken"))
          (sam (agent-workspace-create :role "investigator" :name "sam")))
      (should (equal (agent-workspace-recipients project "#ken fix it") (cons (list ken) "fix it")))
      (setf (agent-workspace-agent-state ada) 'working)
      (should (equal (agent-workspace-recipients project "#builders go") (cons (list ken) "go")))
      (setf (agent-workspace-agent-state ken) 'working)
      (should (equal (agent-workspace-recipients project "#builders go") (cons (list ada) "go")))
      (should (equal (car (agent-workspace-recipients project "#all hi")) (list ada ken sam)))
      (agent-workspace-select sam)
      (should (equal (agent-workspace-recipients project "look at it") (cons (list sam) "look at it")))
      (should (equal (agent-workspace-recipients project "#nobody hi") (cons nil "No agent or role named nobody"))))))

(ert-deftest agent-workspace-room/sending ()
  "RET sends: to the agent named, said in the feed (queued when it's busy),
the agent selected; the line emptied, the message in its history."
  (agent-workspace-test-room "send"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken")))
      (setf (agent-workspace-agent-state ken) 'working)
      (with-current-buffer (agent-workspace--compose-buffer project)
        (insert "#ken run the tests")
        (agent-workspace-compose-send)
        (should (equal (buffer-string) ""))
        (should (equal sent '(("ken" "run the tests"))))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ken))
        (should (string-search "→ ken run the tests  (queued for ken: busy)" (agent-workspace-test-room--feed project)))
        (should (string-search "→ ken" (overlay-get agent-workspace--compose-prompt 'before-string)))
        ;; No #: the selected agent.
        (insert "and the lint")
        (agent-workspace-compose-send)
        (should (equal (car sent) '("ken" "and the lint")))
        ;; #all.
        (insert "#all stop")
        (agent-workspace-compose-send)
        (should (equal (seq-take sent 2) '(("ken" "stop") ("ada" "stop"))))
        (should (string-search "→ all stop" (agent-workspace-test-room--feed project)))
        ;; M-p, M-n: what you sent.
        (agent-workspace-compose-previous)
        (should (equal (buffer-string) "#all stop"))
        (agent-workspace-compose-previous)
        (should (equal (buffer-string) "and the lint"))
        (agent-workspace-compose-next)
        (should (equal (buffer-string) "#all stop"))
        (erase-buffer)
        ;; Nothing, or nobody: said.
        (insert "#nobody hi")
        (should-error (agent-workspace-compose-send) :type 'user-error)
        (ignore ada)))))

(ert-deftest agent-workspace-room/all-with-nobody-awake ()
  "#all with no agent awake: refused, saying nobody is awake, not your
message as the error (doom-pbk.53)."
  (agent-workspace-test-room "all-asleep"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-sleep ada)
      (should (equal (agent-workspace--recipients project "#all please rebase on main")
                     '(nil . "Nobody awake to send it to")))
      (with-current-buffer (agent-workspace--compose-buffer project)
        (insert "#all please rebase on main")
        (should (equal (cadr (should-error (agent-workspace-compose-send) :type 'user-error))
                       "Nobody awake to send it to")))
      (should-not sent))))

(ert-deftest agent-workspace-room/typing-a-name-selects-it ()
  "\"#ada \" typed in the compose line selects ada (its pane opens)."
  (agent-workspace-test-room "typing"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "builder" :name "ken")
    (with-current-buffer (agent-workspace--compose-buffer project)
      (insert "#ada ")
      (agent-workspace--compose-typed)
      (should (equal (agent-workspace-agent-name (agent-workspace--app-selected (agent-workspace--app project))) "ada")))))

(ert-deftest agent-workspace-room/completion ()
  "# at the start of a message: the agents (their role and state), their
roles, all, whatever follows it (none or more); a # further on is text."
  (agent-workspace-test-room "completion"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "investigator" :name "sam")
    (with-current-buffer (agent-workspace--compose-buffer project)
      (insert "#")
      (pcase-let ((`(,start ,end ,candidates . ,props) (agent-workspace--compose-capf)))
        (should (= start end (point-max)))
        (should (equal candidates '("ada" "sam" "builders" "investigators" "all")))
        (should (equal (funcall (plist-get props :annotation-function) "ada") "  builder · at the desk"))
        ;; Corfu shows it whatever's typed after the #.
        (should (eq (plist-get props :company-prefix-length) t)))
      (insert "ad")
      (should (equal (seq-take (agent-workspace--compose-capf) 2) (list 2 4)))
      ;; Its start as `agent-workspace--recipients' reads it: blanks before it.
      (erase-buffer)
      (insert " \n#")
      (should (agent-workspace--compose-capf))
      ;; Further on, a # is text.
      (dolist (text '("fix the #" "fix the #ad" "#ada look at #" "#ada look at #sa" "no hash"))
        (erase-buffer)
        (insert text)
        (should-not (agent-workspace--compose-capf))))))

(ert-deftest agent-workspace-room/completion-takes-one ()
  "Without Corfu, TAB completes the # (as now): taking a name or a role adds
its space (or goes past the one there), \"#ada \" selecting ada."
  (agent-workspace-test-room "completion-takes"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "investigator" :name "sam")
    (with-current-buffer (agent-workspace--compose-buffer project)
      (should-not (bound-and-true-p corfu-mode))
      (insert "#ad")
      (completion-at-point)
      (agent-workspace--compose-typed)
      (should (equal (buffer-string) "#ada "))
      (should (= (point) (point-max)))
      (should (equal (agent-workspace-agent-name (agent-workspace--app-selected (agent-workspace--app project))) "ada"))
      ;; Its space there already: the cursor after it.
      (erase-buffer)
      (insert "#sa fix it")
      (goto-char 4)
      (completion-at-point)
      (should (equal (buffer-string) "#sam fix it"))
      (should (= (point) 6))
      (erase-buffer)
      (insert "#bu")
      (completion-at-point)
      (should (equal (buffer-string) "#builders ")))))

(ert-deftest agent-workspace-room/completion-at-once-with-corfu ()
  "With Corfu, # typed at the start of the compose line opens its list at
once (its trigger, a short delay: there only; Corfu's settings elsewhere
stay); what follows narrows it; a # further on opens nothing."
  (skip-unless (require 'corfu nil t))
  (agent-workspace-test-room "completion-corfu"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-create :role "investigator" :name "sam")
    (let ((shown 'none))
      (cl-letf (((symbol-function 'corfu--popup-support-p) #'always)
                ((symbol-function 'corfu--setup)
                 (lambda (beg end table pred)
                   (setq shown (all-completions (buffer-substring beg end) table pred))))
                ((symbol-function 'corfu--exhibit) #'ignore))
        (with-current-buffer (agent-workspace--compose-buffer project)
          ;; Corfu turned on there (its auto completion loaded as it does).
          (let ((corfu-auto t)) (corfu-mode 1))
          (should (local-variable-p 'corfu-auto-trigger))
          (should (equal corfu-auto-trigger "#"))
          (should (equal corfu-auto-delay 0.05))
          ;; # typed: the list straight away, no prefix, no timer.
          (insert "#")
          (let ((this-command 'self-insert-command) (last-command-event ?#))
            (corfu-auto--post-command))
          (should (equal shown '("ada" "sam" "builders" "investigators" "all")))
          ;; A letter after it (the list closed): narrowed, a single letter.
          (setq shown 'none)
          (insert "a")
          (let ((last-command-event ?a)) (corfu-auto--complete-deferred))
          (should (equal shown '("ada" "all")))
          ;; A # further on: nothing.
          (erase-buffer)
          (insert "fix the #")
          (setq shown 'none)
          (let ((this-command 'self-insert-command) (last-command-event ?#))
            (corfu-auto--post-command))
          (should (eq shown 'none)))
        ;; Elsewhere, Corfu's own settings.
        (should (equal (default-value 'corfu-auto-trigger) ""))
        (should (equal (default-value 'corfu-auto-delay) (eval (car (get 'corfu-auto-delay 'standard-value)))))
        (with-temp-buffer
          (text-mode)
          (let ((corfu-auto t)) (corfu-mode 1))
          (should-not (local-variable-p 'corfu-auto-trigger))
          (should-not (local-variable-p 'corfu-auto-delay)))))))

;; ====== THE COMPOSE LINE'S HEIGHT ======

(defun agent-workspace-test-room--typed (project text)
  "TEXT typed at the end of PROJECT's compose line, its post-command-hook
after it: its window's body height then."
  (let ((window (agent-workspace-test-room--compose-window project)))
    (with-selected-window window
      (goto-char (point-max))
      (insert text)
      (agent-workspace--compose-typed))
    (window-body-height window)))

(ert-deftest agent-workspace-room/compose-grows ()
  "The compose line grows as its text needs, as shown (a long line wrapped,
newlines), its rows the feed's; up to 5 lines; shrinking back as text goes,
never under 1 (doom-pbk.114)."
  (agent-workspace-test-room "grows"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (let* ((window (agent-workspace-test-room--compose-window project))
           (feed (agent-workspace-test-room--window project))
           (room (+ (window-total-height feed) (window-total-height window)))
           (shown (lambda () (with-selected-window window
                               (count-screen-lines (point-min) (point-max) t window)))))
      (should (= (agent-workspace-test-room--typed project "fix the test") 1))
      ;; A line wrapping past 1 line: all of it shown.
      (let ((height (agent-workspace-test-room--typed project (concat " " (string-join (make-list 40 "word") " ")))))
        (should (> height 1))
        (should (<= height 3))
        (should (= height (funcall shown)))
        ;; Newlines.
        (should (= (agent-workspace-test-room--typed project "\n\nmore") (+ height 2))))
      (should (= (+ (window-total-height feed) (window-total-height window)) room))
      ;; At most 5.
      (should (= (agent-workspace-test-room--typed project (apply #'concat (make-list 12 "\nline"))) 5))
      (should (> (funcall shown) 5))
      (should (= (+ (window-total-height feed) (window-total-height window)) room))
      ;; Text deleted: shrinking back, never under 1.
      (with-selected-window window
        (erase-buffer)
        (insert "one\ntwo\nthree\nfour\nfive")
        (agent-workspace--compose-typed)
        (should (= (window-body-height window) 5))
        (should (= (window-start window) (point-min)))
        (delete-region (save-excursion (goto-char (point-min)) (line-end-position 2)) (point-max))
        (should (equal (buffer-string) "one\ntwo"))
        (agent-workspace--compose-typed)
        (should (= (window-body-height window) 2))
        (erase-buffer)
        (agent-workspace--compose-typed)
        (should (= (window-body-height window) 1)))
      (should (= (+ (window-total-height feed) (window-total-height window)) room)))))

(ert-deftest agent-workspace-room/compose-lines-1-to-5 ()
  "The compose line's lines: 1 for an empty text, as many as its text's up
to 5 (doom-pbk.114)."
  (should (= agent-workspace-compose-lines 1))
  (should (= agent-workspace-compose-max-lines 5))
  (agent-workspace-test-room "one-to-five"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (let ((window (agent-workspace-test-room--compose-window project)))
      (pcase-dolist (`(,text . ,lines) '((0 . 1) (1 . 1) (3 . 3) (5 . 5) (8 . 5)))
        (cl-letf (((symbol-function 'agent-workspace--compose-text-lines) (lambda (_) text)))
          (should (= (agent-workspace--compose-lines window) lines)))))))

(ert-deftest agent-workspace-room/compose-back-to-1 ()
  "A message sent, the compose line is a line again; M-p / M-n bring one
back, the line sized to it."
  (agent-workspace-test-room "back-to-1"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (should (= (agent-workspace-test-room--typed project "#ada one\ntwo\nthree\nfour\nfive") 5))
    (with-selected-window (agent-workspace-test-room--compose-window project)
      (agent-workspace-compose-send)
      (agent-workspace--compose-typed)
      (should (equal (buffer-string) ""))
      (should (= (window-body-height) 1))
      (agent-workspace-compose-previous)
      (agent-workspace--compose-typed)
      (should (= (window-body-height) 5))
      (agent-workspace-compose-next)
      (agent-workspace--compose-typed)
      (should (= (window-body-height) 1)))))

(ert-deftest agent-workspace-room/compose-line-without-flycheck ()
  "Flycheck's global mode leaves the compose line alone: nothing to check
there (it said so: no syntax checker supports agent-workspace-compose-mode)."
  (skip-unless (require 'flycheck nil t))
  (let ((buffer (get-buffer-create "*compose · flycheck*")))
    (unwind-protect
        (with-current-buffer buffer
          (agent-workspace-compose-mode)
          (should-not (flycheck-may-enable-mode))
          ;; Everywhere else as it was.
          (should (eq (default-value 'flycheck-global-modes) t)))
      (kill-buffer buffer))))

(ert-deftest agent-workspace-room/compose-grows-as-the-app-s-own ()
  "The compose line growing is the app's own change, not a border dragged:
not laid out again nor counted; a layout keeps its height; a feed following
its end still shows its last line. Its width changed, fitted again (not
while the app's to be laid out again). In a low panel, half of it at
most."
  (agent-workspace-test-room "own"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-test-room--open project)
    (agent-workspace-test-room--notes project 1 60)
    (let ((app (agent-workspace--app project))
          (feed (agent-workspace-test-room--window project)))
      (should (agent-workspace-test-room--at-end-p feed))
      (should (= (agent-workspace-test-room--typed project "1\n2\n3\n4") 4))
      ;; The feed's last line still in view.
      (with-current-buffer (window-buffer feed)
        (should (<= (count-screen-lines (window-start feed) (point-max) nil feed)
                    (window-body-height feed))))
      ;; Not a border dragged.
      (should (equal (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame))))
      (agent-workspace--resized-h (selected-frame))
      (should-not (agent-workspace--app-resizes app))
      ;; Laid out again: its height kept.
      (agent-workspace-layout app)
      (should (= (window-body-height (agent-workspace-test-room--compose-window project)) 4))
      ;; Narrower (the issue list wider), a long line wraps on more lines:
      ;; fitted, once the app has its sizes (3 layouts in 3 seconds); before,
      ;; it's the layout's.
      (with-selected-window (agent-workspace-test-room--compose-window project)
        (erase-buffer)
        (insert (string-join (make-list 60 "word") " "))
        (agent-workspace--compose-typed)
        (should (= (window-body-height) 2)))
      (window-resize (get-buffer-window (agent-workspace--issues-buffer project)) 50 t)
      (agent-workspace--compose-resized-h (selected-frame))
      (should (= (window-body-height (agent-workspace-test-room--compose-window project)) 2))
      (setf (agent-workspace--app-sizes app) (agent-workspace--sizes-now (selected-frame)))
      (agent-workspace--compose-resized-h (selected-frame))
      (should (> (window-body-height (agent-workspace-test-room--compose-window project)) 2))
      ;; A low panel (10 rows, under ada's bar): half of it at most.
      (agent-workspace-test-frame-size 160 12)
      (agent-workspace-layout app)
      (should (= (agent-workspace-test-room--typed project (apply #'concat (make-list 12 "\nline"))) 4))
      (should (equal (mapcar #'cdr (agent-workspace-test-room--room-windows)) '((110 5) (110 5)))))))

;; ====== KEPT ======

(ert-deftest agent-workspace-room/kept ()
  "Each entry kept in .agent-shell/agent-workspace/room.jsonl; read back when
the app opens again, the file trimmed to the last ones kept."
  (agent-workspace-test-room "kept"
    (agent-workspace-create :role "builder" :name "ada")
    (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
      (should (file-exists-p file))
      (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-quit))
      (should (string-search "\"kind\":\"joined\"" (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (let ((agent-workspace-room-kept 3))
        (dotimes (i 5)
          (agent-workspace-room-post project :kind 'note :text (format "note %d" i)))
        (agent-workspace-open t)
        (should (string-search "note 4" (agent-workspace-test-room--feed project)))
        (should-not (string-search "note 1" (agent-workspace-test-room--feed project)))
        (should (= (length (split-string (with-temp-buffer (insert-file-contents file) (buffer-string)) "\n" t)) 3))))))

;; ====== A REAL TURN ======

(ert-deftest agent-workspace-room/a-turn-in-the-feed ()
  "A stand-in agent's turn: its answer's first lines in the feed."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-room--project "turn"))
           (default-directory project))
      (agent-workspace-test-frame-size 220 40)
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
        (unwind-protect
            (let ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
              (agent-workspace-open t)
              (let ((end (+ (float-time) 20)))
                (while (and (not (eq (agent-workspace-agent-state ada) 'desk)) (< (float-time) end))
                  (accept-process-output nil 0.05)))
              (with-current-buffer (agent-workspace--compose-buffer project)
                (insert "#ada hello there")
                (agent-workspace-compose-send))
              (let ((end (+ (float-time) 20)))
                (while (and (not (string-search "↳ ok: hello there" (agent-workspace-test-room--feed project)))
                            (< (float-time) end))
                  (accept-process-output nil 0.05)))
              (should (string-search "→ ada hello there" (agent-workspace-test-room--feed project)))
              (should (string-search "↳ ok: hello there" (agent-workspace-test-room--feed project))))
          (when (agent-workspace--app project) (agent-workspace--close-app project))
          (agent-workspace-close-all))))))

;; ====== WHAT YOU SEND IN A SESSION ======

(defmacro agent-workspace-test-room--real (name &rest body)
  "BODY with `ada', a stand-in agent of a new project NAME (`project'), at
the desk, its crew's app open (`app'), its Activity panel open on the
stage; closed after."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-room--project ,name))
            (default-directory project)
            (agent-workspace--activity-pane-shown t)
            (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key)))
       (agent-workspace-test-frame-size 220 40)
       (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect
             (let ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock)))
               (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
               (let ((app (agent-workspace-open t)))
                 (ignore app)
                 (agent-workspace-test-room--open project)
                 ,@body))
           (when (agent-workspace--app project) (agent-workspace--close-app project))
           (agent-workspace-close-all))))))

(defun agent-workspace-test-room--until (predicate &optional seconds)
  "Wait until PREDICATE is non-nil, SECONDS at most (20): its value."
  (let ((end (+ (float-time) (or seconds 20)))
        value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (accept-process-output nil 0.01))
    value))

(defun agent-workspace-test-room--yours (project)
  "PROJECT's room's entries of yours: (TO TEXT) each, in order."
  (with-current-buffer (agent-workspace--room-buffer project)
    (mapcar (lambda (entry) (list (plist-get entry :to) (plist-get entry :text)))
            (seq-filter (lambda (entry) (eq (plist-get entry :kind) 'you)) agent-workspace--room-entries))))

(defun agent-workspace-test-room--type (agent text)
  "TEXT typed in AGENT's session, and RET."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (goto-char (point-max))
    (insert text)
    (call-interactively #'agent-shell-submit)))

(defun agent-workspace-test-room--answered (project text)
  "Non-nil once PROJECT's feed has the stand-in's answer TEXT (\"↳ TEXT\")."
  (agent-workspace-test-room--until (lambda () (string-search (concat "↳ " text) (agent-workspace-test-room--feed project)))))

(ert-deftest agent-workspace-room/what-you-type-in-a-session ()
  "A message typed in an agent's session: in the feed as yours (you → ada,
its first lines), before its answer; RET on it opens its pane; shown with
its agent's filter, not another's; kept, read back once the app opens
again."
  (agent-workspace-test-room--real "typed"
    (agent-workspace-test-room--type ada "typed here\n\nand a second line")
    (should (agent-workspace-test-room--answered project "ok: typed here"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "typed here and a second line"))))
    (let ((feed (agent-workspace-test-room--feed project)))
      (should (string-match-p " you +→ ada typed here and a second line\n" feed))
      (should (< (string-search "→ ada typed here" feed) (string-search "↳ ok: typed here" feed))))
    ;; RET on it: its pane open, the panel folded.
    (should-not (agent-workspace--app-open app))
    (select-window (get-buffer-window (agent-workspace--room-buffer project)))
    (goto-char (point-min))
    (search-forward "→ ada typed here")
    (agent-workspace-room-open)
    (should (eq (agent-workspace--app-open app) ada))
    (should-not (agent-workspace--activity-pane-open-p app))
    (should (eq (window-buffer (selected-window)) (agent-workspace-agent-buffer ada)))
    ;; Its agent's filter shows it, another's doesn't.
    (with-current-buffer (agent-workspace--room-buffer project)
      (setq agent-workspace--room-filter "ada")
      (agent-workspace--room-redraw project)
      (should (string-search "→ ada typed here" (agent-workspace-test-room--feed project)))
      (setq agent-workspace--room-filter "ken")
      (agent-workspace--room-redraw project)
      (should-not (string-search "typed here" (agent-workspace-test-room--feed project)))
      (setq agent-workspace--room-filter nil))
    ;; Kept: there again once the app opens again.
    (with-current-buffer (agent-workspace--issues-buffer project) (agent-workspace-quit))
    (agent-workspace-open t)
    (should (string-search "→ ada typed here and a second line" (agent-workspace-test-room--feed project)))))

(require 'agent-shell-prompt-queue)

(ert-deftest agent-workspace-room/what-the-app-sends-isn-t-yours ()
  "A message sent from the compose line: in the feed once, not again as
it's submitted, nor when it was queued (said so) and sent after the turn.
A prompt the app sends (an issue given, a loop's next one, an event, a hand
answered from the room: `agent-workspace-send'): not said as yours. One you
type while the agent works: said as it's sent, after its turn."
  (agent-workspace-test-room--real "app"
    (with-current-buffer (agent-workspace--compose-buffer project)
      (insert "#ada hello there")
      (agent-workspace-compose-send))
    (should (agent-workspace-test-room--answered project "ok: hello there"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "hello there"))))
    ;; The app's: not yours.
    (agent-workspace-send ada "the app's own" :submit t)
    (should (agent-workspace-test-room--answered project "ok: the app's own"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "hello there"))))
    ;; Queued: from the compose line, said once; typed, said once sent.
    ;; As agent-shell has it: what's queued during a turn sent as one.
    (should agent-shell-prompt-queue-merge)
    (agent-workspace-send ada "slow" :submit t)
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'working))))
    (with-current-buffer (agent-workspace--compose-buffer project)
      (insert "#ada after that")
      (agent-workspace-compose-send))
    (should (string-search "→ ada after that  (queued for ada: busy)" (agent-workspace-test-room--feed project)))
    (agent-workspace-test-room--type ada "typed meanwhile")
    (should (equal (mapcar #'cadr (agent-workspace-test-room--yours project)) '("hello there" "after that  (queued for ada: busy)")))
    ;; Both sent as one after its turn: what you typed said, not the
    ;; compose line's again.
    (should (agent-workspace-test-room--answered project "ok: after that typed meanwhile"))
    (should (equal (mapcar #'cadr (agent-workspace-test-room--yours project))
                   '("hello there" "after that  (queued for ada: busy)" "typed meanwhile")))
    (let ((feed (agent-workspace-test-room--feed project)))
      (should (< (string-search "↳ slowly" feed) (string-search "→ ada typed meanwhile" feed)
                 (string-search "↳ ok: after that typed meanwhile" feed))))
    (with-current-buffer (agent-workspace-agent-buffer ada)
      (should-not agent-workspace--sent))))

(defun agent-workspace-test-room--held (agent &rest queued)
  "AGENT working on a prompt it holds, the app's QUEUED prompts waiting for
its turn's end; then interrupted, agent-shell's question whether to go on
with them answered no: AGENT at the desk."
  (agent-workspace-send agent "hold" :submit t)
  (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state agent) 'working))))
  (dolist (text queued)
    (should (eq (agent-workspace-send agent text :submit t) 'queued)))
  (cl-letf (((symbol-function 'y-or-n-p) #'ignore))
    (agent-workspace-interrupt agent)
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state agent) 'desk))))))

(defun agent-workspace-test-room--queue (agent)
  "AGENT's queue (agent-shell's): the prompts waiting for its turn's end."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (map-elt agent-shell--state :pending-prompts)))

(defun agent-workspace-test-room--marks (agent)
  "The marks of the prompts the app sent AGENT, not submitted yet."
  (buffer-local-value 'agent-workspace--sent (agent-workspace-agent-buffer agent)))

(defun agent-workspace-test-room--times (text part)
  "How many times PART is in TEXT."
  (let ((count 0) (start 0))
    (while (setq start (string-search part text start))
      (setq count (1+ count) start (1+ start)))
    count))

(ert-deftest agent-workspace-room/a-queue-removed ()
  "The app's prompts queued, the turn interrupted (go on? no: they stay
queued), then removed (agent-shell's M-x agent-shell-prompt-queue-remove:
one, then all): never sent, their marks go with them; a message you type
after with the same text shows in the room."
  (agent-workspace-test-room--real "removed"
    (agent-workspace-test-room--held ada "the app's next" "and another")
    (should (equal (agent-workspace-test-room--queue ada) '("the app's next" "and another")))
    (should (equal (agent-workspace-test-room--marks ada) '("and another" "the app's next")))
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
      (with-current-buffer (agent-workspace-agent-buffer ada)
        (agent-shell-prompt-queue-remove 0))
      (should (equal (agent-workspace-test-room--queue ada) '("and another")))
      (should (equal (agent-workspace-test-room--marks ada) '("and another")))
      (with-current-buffer (agent-workspace-agent-buffer ada)
        (agent-shell-prompt-queue-remove)))
    (should-not (agent-workspace-test-room--queue ada))
    (should-not (agent-workspace-test-room--marks ada))
    (agent-workspace-test-room--type ada "the app's next")
    (should (agent-workspace-test-room--answered project "ok: the app's next"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "the app's next"))))))

(ert-deftest agent-workspace-room/a-queue-kept-after-an-interrupt ()
  "The app's prompt queued, the turn interrupted (go on? no): it stays
queued for a turn after, its mark with it. A message you type meanwhile
with the same text shows in the room, before its answer; the app's, sent
after that turn, doesn't."
  (agent-workspace-test-room--real "kept"
    (agent-workspace-test-room--held ada "again please")
    (should (equal (agent-workspace-test-room--queue ada) '("again please")))
    (should (equal (agent-workspace-test-room--marks ada) '("again please")))
    (agent-workspace-test-room--type ada "again please")
    (should (agent-workspace-test-room--answered project "ok: again please"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "again please"))))
    (let ((feed (agent-workspace-test-room--feed project)))
      (should (< (string-search "→ ada again please" feed) (string-search "↳ ok: again please" feed))))
    ;; The app's, sent after that turn: answered too, not said as yours.
    (should (agent-workspace-test-room--until (lambda () (= (agent-workspace-test-room--times (agent-workspace-test-room--feed project) "↳ ok: again please") 2))))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "again please"))))
    (should-not (agent-workspace-test-room--queue ada))
    (should-not (agent-workspace-test-room--marks ada))))

;; Steered instead (agent-shell's reroute): the stand-in steers, as agents
;; saying they can do (its answer: tests/stand-in.el).
;; agent-shell pinned to a commit that has it (packages.el); one without it
;; (another build): skipped, said.
(defun agent-workspace-test-room--steering ()
  "Skip the test, saying why, unless agent-shell steers a queued prompt."
  (unless (fboundp 'agent-shell-busy-submit-reroute-queue-to-steer)
    (ert-skip "agent-shell has no steering (agent-shell-busy-submit-reroute-queue-to-steer): not the pinned one")))

(defun agent-workspace-test-room--steer (agent answer)
  "agent-shell's override at an empty prompt in AGENT's session, while it
works: its last queued prompt offered as a steer instead, ANSWER (non-nil:
yes) given; AGENT saying it can steer."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (map-put! agent-shell--state :supports-steering t)
    (goto-char (point-max))
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) answer)))
      (call-interactively #'agent-shell-submit-override))))

(ert-deftest agent-workspace-room/a-steer-declined ()
  "The app's prompt queued, then steered into the turn instead (agent-shell's
reroute) and declined: dropped, the turn interrupted; its mark goes with it,
and the same text typed after shows in the room."
  (agent-workspace-test-room--steering)
  (agent-workspace-test-room--real "declined"
    (agent-workspace-send ada "hold" :submit t)
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'working))))
    (should (eq (agent-workspace-send ada "the app's next, decline it" :submit t) 'queued))
    (agent-workspace-test-room--steer ada t)
    (should-not (agent-workspace-test-room--queue ada))
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
    (should (string-search "Steered prompt declined"
                           (with-current-buffer (agent-workspace-agent-buffer ada) (buffer-string))))
    (should-not (agent-workspace-test-room--marks ada))
    (agent-workspace-test-room--type ada "the app's next, decline it")
    (should (agent-workspace-test-room--answered project "ok: the app's next, decline it"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "the app's next, decline it"))))))

(ert-deftest agent-workspace-room/a-steer-injected ()
  "The app's prompt queued, offered as a steer instead: no, it stays queued,
its mark with it; yes, injected into the turn: said submitted, not yours
(not in the room), its mark taken. The same text typed after shows."
  (agent-workspace-test-room--steering)
  (agent-workspace-test-room--real "injected"
    (agent-workspace-send ada "hold" :submit t)
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'working))))
    (should (eq (agent-workspace-send ada "the app's next, steered" :submit t) 'queued))
    (should-error (agent-workspace-test-room--steer ada nil) :type 'user-error)
    (should (equal (agent-workspace-test-room--queue ada) '("the app's next, steered")))
    (should (equal (agent-workspace-test-room--marks ada) '("the app's next, steered")))
    (agent-workspace-test-room--steer ada t)
    (should (agent-workspace-test-room--until (lambda () (string-search "[steer] the app's next, steered"
                                                         (with-current-buffer (agent-workspace-agent-buffer ada)
                                                           (buffer-string))))))
    (should-not (agent-workspace-test-room--marks ada))
    (should-not (agent-workspace-test-room--yours project))
    (agent-workspace-interrupt ada)
    (should (agent-workspace-test-room--until (lambda () (eq (agent-workspace-agent-state ada) 'desk))))
    (agent-workspace-test-room--type ada "the app's next, steered")
    (should (agent-workspace-test-room--answered project "ok: the app's next, steered"))
    (should (equal (agent-workspace-test-room--yours project) '(("ada" "the app's next, steered"))))))

(ert-deftest agent-workspace-room/an-answer-on-a-canvas ()
  "An answer you give on an agent's canvas (Agent UI's Answer): yours, its
first line."
  (agent-workspace-test-room--real "answer"
    (let* ((session (agent-workspace-agent-buffer ada))
           (canvas (agent-ui-canvas (agent-ui-session-name session))))
      (with-current-buffer canvas
        (setq agent-ui--session-buffer session)
        (funcall agent-ui-action-function "Answer to choice c1 (Which one?): A. Note: first\nsecond" t))
      (should (agent-workspace-test-room--answered project "ok: Answer to choice c1"))
      (should (equal (agent-workspace-test-room--yours project) '(("ada" "Answer to choice c1 (Which one?): A. Note: first")))))))

(ert-deftest agent-workspace-room/a-move-said-once ()
  "A move said as it's made isn't said again once it's fetched, whether the
fetch began after it or has it already; what's done after it is, and one of
an issue moved by bd alone."
  (agent-workspace-test-with-reset
    (let* ((project (file-name-as-directory (file-truename (make-temp-file (agent-workspace-test-tmp-file "room-moved-") t))))
           (agent-workspace--room-moves (make-hash-table :test #'equal))
           (agent-workspace--crews (make-hash-table :test #'equal))
           (feed (generate-new-buffer " *room-moved*"))
           (said nil)
           (issue (lambda (status assignee labels &optional id)
                    (list :id (or id "p-1") :title "Lexer" :status status :assignee assignee :labels labels)))
           (fetched (lambda (started &rest issues)
                      (setq said nil)
                      (agent-workspace--room-issues-h project (list :issues issues :started started :actor "sam"))
                      (length said))))
      (puthash project (list (agent-workspace--make-agent :name "sam" :role "builder" :project project :state 'desk))
               agent-workspace--crews)
      (cl-letf (((symbol-function 'agent-workspace--room-feed) (lambda (_project) feed))
                ((symbol-function 'agent-workspace-room-post) (lambda (_project &rest entry) (push (plist-get entry :text) said))))
        (funcall fetched nil (funcall issue 'open nil '("build")))
        (agent-workspace-room-moved project "p-1" :status 'open :assignee "" :add '("review") :remove '("build"))
        ;; One that began before it, and hasn't it: still to come.
        (should (= 0 (funcall fetched 1.0 (funcall issue 'open nil '("build")))))
        (should (= 0 (funcall fetched (+ 5 (float-time)) (funcall issue 'open nil '("review")))))
        (should-not (gethash (agent-workspace--root project) agent-workspace--room-moves))
        ;; Moved the same way by bd: said.
        (should (= 1 (funcall fetched (+ 5 (float-time)) (funcall issue 'open nil '("build")))))
        ;; Closed after its move, both in one fetch: the close is said.
        (agent-workspace-room-moved project "p-1" :status 'open :assignee "" :add '("review") :remove '("build"))
        (should (= 1 (funcall fetched (+ 5 (float-time)) (funcall issue 'closed nil '("review")))))))))

(provide 'agent-workspace-room-tests)

;;; agent-workspace-room-tests.el ends here
