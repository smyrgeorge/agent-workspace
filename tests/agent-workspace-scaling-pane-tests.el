;;; agent-workspace-scaling-pane-tests.el --- Tests for Agent workspace: scaling's bar and pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-scaling-pane.el: what scaling waits for and did, on the
;; crew's stage.  Its bar between the flow's and the monitors', only with
;; scaling on, coming and going as its setting changes; its line (the count,
;; the last action, a limit that holds, the crew paused); its pane opened as
;; the monitors' (RET, TAB, a click, j/k), what it waits for as its last look
;; decided, the last 20 things it did from the log's file, a new one shown
;; by itself; RET and a click opening a line's agent; nothing worked out for
;; a pane nobody sees.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-scaling-pane--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awsp/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-scaling-pane (name &rest body)
  "BODY in a new project NAME (`project'), its app open (`app'), scaling on.
Its crew lea, a lead (a favourite: a blank before every name on the bars)
and ken, a builder, their sessions plain buffers (no
agent runs), at the desk.  Its looks only when called, their figures
`rows' (nil: none); bd not run, the minimap and the monitors' bar off."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-scaling-pane--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pauses (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace--crew-settings (make-hash-table :test #'equal))
            (agent-workspace--crew-project-settings (make-hash-table :test #'equal))
            (agent-workspace--scaling-runs (make-hash-table :test #'equal))
            (agent-workspace--scaling-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--scaling-moment 3600)
            (agent-workspace--scaling-every 3600)
            (agent-workspace-pulse t)
            (agent-workspace-monitors-bar nil)
            (agent-workspace-minimap nil)
            (agent-workspace-loop nil)
            (rows nil)
            (app nil))
       (ignore rows app)
       (agent-workspace-test-frame-size 180 45)
       (cl-letf (((symbol-function 'agent-workspace--start)
                  (lambda (agent)
                    (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                      (with-current-buffer buffer (setq agent-workspace--agent agent))
                      (setf (agent-workspace-agent-buffer agent) buffer
                            (agent-workspace-agent-state agent) 'desk)
                      (agent-workspace--changed agent 'session)
                      buffer)))
                 ((symbol-function 'agent-workspace--stop)
                  (lambda (agent state &rest _)
                    (when (buffer-live-p (agent-workspace-agent-buffer agent))
                      (kill-buffer (agent-workspace-agent-buffer agent)))
                    (setf (agent-workspace-agent-buffer agent) nil
                          (agent-workspace-agent-state agent) state)
                    nil))
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                 ((symbol-function 'agent-workspace--scaling-rows) (lambda (&rest _) rows))
                 ((symbol-function 'agent-workspace--scaling-unknown) #'ignore))
         (unwind-protect
             (progn
               (agent-workspace-create :role "lead" :name "lea")
               (agent-workspace-create :role "builder" :name "ken")
               (setq app (agent-workspace-open t))
               (agent-workspace-crew-setting-set project 'scaling 'enabled t)
               ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-scaling-pane--row (role &rest keys)
  "ROLE's figures: one agent of it busy, nothing ready, with KEYS instead."
  (append keys (list :role role :labels (list role) :agents 1 :count 1 :up 1 :running 1 :starting 0 :free 0
                     :ready 0 :left 1 :pace 1800)))

(defun agent-workspace-test-scaling-pane--stage ()
  "The stage's windows, top down: their buffers' names."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-scaling-pane--on (buffer key)
  "KEY typed in BUFFER, its window selected: its command run."
  (select-window (get-buffer-window buffer))
  (with-current-buffer buffer
    (call-interactively (key-binding (kbd key)))))

(defun agent-workspace-test-scaling-pane--text (buffer)
  "BUFFER's text, its blanks and a table's borders each as one space.
A cell wrapped onto several lines isn't joined."
  (with-current-buffer buffer
    (replace-regexp-in-string "[ │]+" " " (buffer-substring-no-properties (point-min) (point-max)))))

(defun agent-workspace-test-scaling-pane--now (project)
  "What PROJECT's scaling waits for, by its pane: (ROLE AGENT WHY UNTIL) each."
  (mapcar (lambda (wait) (mapcar (lambda (key) (plist-get wait key)) '(:role :agent :why :until)))
          (agent-workspace--scaling-pane-waits project (float-time))))

(defun agent-workspace-test-scaling-pane--log (project entries)
  "ENTRIES, plists, the oldest first, as PROJECT's log's file, not read yet."
  (let ((file (agent-workspace--log-file project)))
    (make-directory (file-name-directory file) t)
    (write-region (mapconcat (lambda (entry) (concat (agent-workspace--log-line entry) "\n")) entries "")
                  nil file nil 'silent)
    (remhash (agent-workspace--root project) agent-workspace--logs)))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-scaling-pane/after-the-flow-before-the-monitors ()
  "Its place among the bars, with flows and without; in view when the agents
are more than fit."
  (let ((agents (mapcar (lambda (name) (agent-workspace--make-agent :name name :role "builder" :state 'desk
                                                                    :project "/nowhere/"))
                        '("a" "b" "c" "d" "e" "f"))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'always)
              ((symbol-function 'agent-workspace--flow-pane-on-p) #'always)
              ((symbol-function 'agent-workspace--scaling-pane-on-p) #'always)
              ((symbol-function 'agent-workspace--monitors-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 20)
                     (append agents '(:pulse :flow :scaling :monitors))))
      (should (equal (agent-workspace--stack-entries agents 5)
                     (list (car agents) :pulse :flow :scaling :monitors)))
      (cl-letf (((symbol-function 'agent-workspace--flow-pane-on-p) #'ignore))
        (should (equal (agent-workspace--stack-entries agents 20) (append agents '(:pulse :scaling :monitors))))))))

(ert-deftest agent-workspace-scaling-pane/comes-and-goes-with-its-setting ()
  "Scaling on, its bar, in a project without flows; off, none, its pane open
too; on again, back, folded or not.  Another of its options: its count."
  (agent-workspace-test-scaling-pane "setting"
    (let ((bar " *bar · scaling · setting*")
          (stage #'agent-workspace-test-scaling-pane--stage))
      (should-not (agent-workspace--flow-pane-on-p project))
      (should (equal (last (funcall stage) 2) (list " *bar · pulse · setting*" bar)))
      (should (= (window-total-height (get-buffer-window bar)) 1))
      (should (string-prefix-p "▸ ⇅    scaling · 2/8" (with-current-buffer bar (buffer-string))))
      (agent-workspace-crew-setting-set project 'scaling 'max_agents 4)
      (should (string-prefix-p "▸ ⇅    scaling · 2/4" (with-current-buffer bar (buffer-string))))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should-not (member bar (funcall stage)))
      (should-error (agent-workspace--scaling-pane-open app) :type 'user-error)
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (should (member bar (funcall stage)))
      (agent-workspace-test-scaling-pane--on bar "RET")
      (should (member "*scaling · setting*" (funcall stage)))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should-not (seq-some (lambda (name) (string-search "scaling" name)) (funcall stage))))))

(ert-deftest agent-workspace-scaling-pane/opened-as-the-monitors ()
  "RET, TAB or a click opens it in place, every other pane folded, the cursor
in it; TAB there folds it, the cursor on its bar; killed, folded too.  j on
the pulse's bar reaches it, j on it the first agent, k back.  A key that
acts on an agent says it isn't one."
  (agent-workspace-test-scaling-pane "open"
    (let* ((bar " *bar · scaling · open*")
           (pane "*scaling · open*")
           (pulse " *bar · pulse · open*")
           (first (agent-workspace-agent-buffer (car (agent-workspace--stage-ordered project))))
           (here (lambda () (buffer-name (window-buffer)))))
      (agent-workspace-test-scaling-pane--on bar "RET")
      (should (equal (funcall here) pane))
      (should (eq (agent-workspace--stage-open app) :scaling))
      (should-not (agent-workspace--app-open app))
      (should (string-prefix-p "▾ ⇅    scaling · 2/8"
                               (substring-no-properties (agent-workspace--scaling-pane-header-line))))
      (agent-workspace-test-scaling-pane--on pane "TAB")
      (should (equal (funcall here) bar))
      (should-not (agent-workspace--stage-open app))
      (agent-workspace-test-scaling-pane--on bar "TAB")
      (should (equal (funcall here) pane))
      (kill-buffer pane)
      (agent-workspace-test-due-timers)
      (should-not (agent-workspace--scaling-pane-open-p app))
      (should (equal (funcall here) bar))
      (agent-workspace-line-click (list 'mouse-1 (list (get-buffer-window bar) 3 '(0 . 0) 0)))
      (should (equal (funcall here) pane))
      (agent-workspace-test-scaling-pane--on pulse "RET")
      (should-not (agent-workspace--scaling-pane-open-p app))
      (agent-workspace-test-scaling-pane--on "*pulse · open*" "TAB")
      (agent-workspace-test-scaling-pane--on pulse "j")
      (should (equal (funcall here) pane))
      (agent-workspace-test-scaling-pane--on pane "TAB")
      (agent-workspace-test-scaling-pane--on bar "j")
      (should (eq (window-buffer) first))
      (agent-workspace-test-scaling-pane--on pulse "TAB")
      (agent-workspace-test-scaling-pane--on "*pulse · open*" "TAB")
      (agent-workspace-test-scaling-pane--on bar "k")
      (should (equal (funcall here) "*pulse · open*"))
      (with-current-buffer bar
        (should (string-search "bar isn" (cadr (should-error (agent-workspace--current) :type 'user-error))))))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-scaling-pane/its-line ()
  "Folded: the count, the last action with its time (its date, another day),
not a limit said since; a limit that holds, in the warning colour, gone as
it does; the crew paused."
  (agent-workspace-test-scaling-pane "line"
    (let* ((bar " *bar · scaling · line*")
           (line (lambda () (with-current-buffer bar (buffer-string))))
           (clock (format-time-string "%H:%M")))
      (should-not (string-match-p "[0-9]:[0-9]" (funcall line)))
      (agent-workspace--log-write project (list :kind 'scaling :action 'removed :agent "linus" :role "reviewer"
                                                :why "idle" :time (- (float-time) (* 3 86400))))
      (agent-workspace--scaling-pane-update project)
      (should (string-match-p "2/8 · [0-9]+-[0-9]+-[0-9]+ [0-9:]+ removed linus" (funcall line)))
      ;; A limit holds: said at the look, logged too, no action.
      (setq rows (list (agent-workspace-test-scaling-pane--row
                        "builder" :agents 3 :count 3 :up 3 :running 3 :ready 4 :left 7 :since (- (float-time) 1500))))
      (agent-workspace--scaling-look project)
      (should (string-search "removed linus" (funcall line)))
      (should (string-search "no builder added: the crew has 3 builders, and max_per_role is 3" (funcall line)))
      (let ((at (string-search "2/8" (funcall line))))
        (should (memq 'warning (flatten-tree (get-text-property at 'face (funcall line))))))
      ;; Paused: that, not the limit.
      (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
        (agent-workspace--redraw app)
        (should (string-search "paused: nobody added or removed until Resume" (funcall line)))
        (should-not (string-search "no builder added" (funcall line))))
      ;; It holds no more; an action now.
      (setq rows (list (agent-workspace-test-scaling-pane--row "builder")))
      (agent-workspace--scaling-did project 'added "builder" "sam" "1 issue is ready for it")
      (agent-workspace--scaling-look project)
      (should-not (string-search "no builder added" (funcall line)))
      (should (string-match-p (format "2/8 · \\(%s\\|%s\\) added sam" clock (format-time-string "%H:%M"))
                              (funcall line))))))

(ert-deftest agent-workspace-scaling-pane/its-line-with-no-log ()
  "The log off: the last action this Emacs saw, its pane saying it isn't kept."
  (let ((agent-workspace-log-days 0))
    (agent-workspace-test-scaling-pane "no-log"
      (agent-workspace--scaling-did project 'removed "reviewer" "linus" "idle")
      (agent-workspace-test-scaling-pane--on " *bar · scaling · no-log*" "RET")
      (should (string-match-p "2/8 · [0-9:]+ linus removed " (agent-workspace--scaling-pane-header-line)))
      (should (string-search "the crew's log is off" (agent-workspace-test-scaling-pane--text "*scaling · no-log*"))))))

;; ====== NOW ======

(ert-deftest agent-workspace-scaling-pane/now-each-wait-with-its-end ()
  "What its last look decided: an idle role's agent and when it goes, issues
waiting and when one more comes, a try after a failure, a limit.  A role
with nothing to say isn't there; none, it says so."
  (agent-workspace-test-scaling-pane "now"
    (let* ((now (float-time))
           (pane "*scaling · now*")
           (row #'agent-workspace-test-scaling-pane--row)
           (clock (lambda (time) (agent-workspace--scaling-pane-time time (float-time)))))
      (agent-workspace-test-scaling-pane--on " *bar · scaling · now*" "RET")
      (should (string-search "looks at the queues in a moment" (agent-workspace-test-scaling-pane--text pane)))
      (agent-workspace--scaling-look project)
      (setq rows (list (funcall row "builder" :agents 1 :idle-since (- now 360) :going '("ken"))
                       (funcall row "reviewer" :ready 1 :since (- now 240))
                       (funcall row "tester" :agents 0 :count 0 :up 0 :running 0 :ready 1 :tried-until (+ now 900))
                       (funcall row "planner" :agents 3 :count 3 :up 3 :running 0 :ready 2 :since (- now 1500))
                       (funcall row "documenter")))
      (agent-workspace--scaling-look project)
      (pcase-let ((`(,idle ,issues ,try ,limit . ,more) (agent-workspace-test-scaling-pane--now project)))
        (should-not more)
        (should (equal idle (list "builder" "ken" "it has been idle for 6m: one goes after down_to_zero_after_minutes (60)"
                                  (+ now -360 3600))))
        (should (equal issues (list "reviewer" nil
                                    "1 issue is ready, the oldest for 4m: one more comes after add_after_minutes (10)"
                                    (+ now -240 600))))
        (should (equal (list (nth 0 try) (nth 3 try)) (list "tester" (+ now 900))))
        (should (string-search "the last one didn't start: the next try in 15m" (nth 2 try)))
        (should (string-match-p "\\`no planner added: .*, but the crew has 3 planners, and max_per_role is 3\\'"
                                (nth 2 limit))))
      ;; In its pane, drawn by the look.
      (let ((text (agent-workspace-test-scaling-pane--text pane)))
        (dolist (part (list "idle for 6m" (funcall clock (+ now -360 3600)) (funcall clock (+ now -240 600))
                            (funcall clock (+ now 900)) "no planner added"))
          (should (string-search part text)))
        (should-not (string-search "documenter" text)))
      (setq rows (list (funcall row "builder")))
      (agent-workspace--scaling-look project)
      (should (string-search "waits for nothing" (agent-workspace-test-scaling-pane--text pane))))))

(ert-deftest agent-workspace-scaling-pane/now-why-one-that-may-go-stays ()
  "An agent idle for long enough: it goes at the next look, or why it stays,
by what holds it, or its worktree till it's looked at again."
  (agent-workspace-test-scaling-pane "stays"
    (let* ((now (float-time))
           (ken (agent-workspace-agent "ken" project))
           (stays nil))
      (setq rows (list (agent-workspace-test-scaling-pane--row "builder" :idle-since (- now 7200) :going '("ken"))))
      (cl-letf (((symbol-function 'agent-workspace--scaling-stays) (lambda (&rest _) stays)))
        (agent-workspace--scaling-look project)
        (should (equal (cdddr (car (agent-workspace-test-scaling-pane--now project))) '(next)))
        (setq stays "its hand is raised")
        (pcase-let ((`((,_ ,name ,why ,until)) (agent-workspace-test-scaling-pane--now project)))
          (should (equal name "ken"))
          (should (string-suffix-p ", but it stays: its hand is raised" why))
          (should (eq until t)))
        (setq stays nil)
        (puthash ken (cons (+ now 300) "its worktree has changes not committed") agent-workspace--scaling-kept)
        (pcase-let ((`((,_ ,_ ,why ,until)) (agent-workspace-test-scaling-pane--now project)))
          (should (string-suffix-p "it stays: its worktree has changes not committed" why))
          (should (equal until (+ now 300))))
        ;; It left since the look.
        (agent-workspace-forget ken 'tidy)
        (should-not (agent-workspace-test-scaling-pane--now project))))))

(ert-deftest agent-workspace-scaling-pane/now-paused-or-not-known ()
  "The crew paused: that alone.  Its issues not known: why, once."
  (agent-workspace-test-scaling-pane "paused"
    (let ((pane "*scaling · paused*"))
      (setq rows (list (agent-workspace-test-scaling-pane--row "builder" :idle-since (float-time) :going '("ken"))))
      (agent-workspace--scaling-look project)
      (agent-workspace-test-scaling-pane--on " *bar · scaling · paused*" "RET")
      (should (string-search "idle for" (agent-workspace-test-scaling-pane--text pane)))
      (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
        (agent-workspace--redraw app)
        (let ((text (agent-workspace-test-scaling-pane--text pane)))
          (should (string-search "adds and removes nobody until Resume" text))
          (should-not (string-search "idle for" text))))
      (cl-letf (((symbol-function 'agent-workspace--scaling-unknown) (lambda (_) "bd didn't give its issues")))
        (agent-workspace--scaling-look project))
      (should (string-search "It waits for the issues: bd didn't give its issues."
                             (agent-workspace-test-scaling-pane--text pane))))))

;; ====== WHAT IT DID ======

(ert-deftest agent-workspace-scaling-pane/the-last-20-from-the-log ()
  "25 lines in the log's file, others between them, read as Emacs starts: the
last 20, the newest first, one of another day with its date; a new action
shown by itself, first.  An agent renamed since by its new name."
  (agent-workspace-test-scaling-pane "log"
    (let ((pane "*scaling · log*")
          (now (round (float-time)))
          (agents (lambda () (mapcar (lambda (entry) (plist-get entry :agent))
                                     (agent-workspace--scaling-pane-entries project)))))
      (agent-workspace-test-scaling-pane--log
       project
       (append (cl-loop for n from 1 to 25
                        collect (list :time (- now (* (- 26 n) 7200)) :kind 'scaling :action 'removed
                                      :agent (format "a%d" n) :role "builder" :why (format "why %d" n))
                        collect (list :time (- now (* (- 26 n) 7200)) :kind 'state :agent "lea" :state 'desk))
               (list (list :time (- now 60) :kind 'renamed :agent "bea" :from "a25"))))
      (agent-workspace-log-entries project)
      (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project))))
      (agent-workspace-test-scaling-pane--on " *bar · scaling · log*" "RET")
      (should (equal (funcall agents) (cons "bea" (cl-loop for n from 24 downto 6 collect (format "a%d" n)))))
      (let ((text (agent-workspace-test-scaling-pane--text pane)))
        (should (string-search "the last 20" text))
        (should (< (string-search "why 25" text) (string-search "why 24" text) (string-search "why 6 " text)))
        (should-not (string-search "why 5 " text))
        (should (string-search (concat (format-time-string "%Y-%m-%d %H:%M" (- now (* 20 7200))) " removed") text)))
      ;; A look that starts an agent: there, nothing pressed.
      (setq rows (list (agent-workspace-test-scaling-pane--row "reviewer" :agents 0 :count 0 :up 0 :running 0 :ready 1)))
      (agent-workspace--scaling-look project)
      (should (= (length (funcall agents)) 20))
      (let ((name (car (funcall agents))))
        (should (equal (agent-workspace-agent-role (agent-workspace-agent name project)) "reviewer"))
        (should (string-match-p (format "[0-9:]+ added [^\n]*%s reviewer" name)
                                (agent-workspace-test-scaling-pane--text pane)))))))

(ert-deftest agent-workspace-scaling-pane/ret-and-a-click-open-the-agent ()
  "On a line: its agent's pane, the cursor in it; one that left the crew, or
a line about none, said, nothing opened.  On every line of a wrapped row."
  (agent-workspace-test-scaling-pane "visit"
    (let* ((pane "*scaling · visit*")
           (ken (agent-workspace-agent "ken" project))
           (long (string-join (make-list 60 "because") " "))
           (said nil)
           (at (lambda (text)
                 (select-window (get-buffer-window pane))
                 (goto-char (point-min))
                 (search-forward text))))
      (dolist (entry (list (list :action 'held :role "planner" :why "a limit")
                           (list :action 'removed :agent "linus" :role "reviewer" :why "gone")
                           (list :action 'added :agent "ken" :role "builder" :why (concat long " end"))))
        (agent-workspace--log-write project (append '(:kind scaling) entry)))
      (agent-workspace-test-scaling-pane--on " *bar · scaling · visit*" "RET")
      (cl-letf (((symbol-function 'message) (lambda (format &rest args) (setq said (and format (apply #'format format args))))))
        (funcall at "gone")
        (call-interactively (key-binding (kbd "RET")))
        (should (equal said "linus left the crew"))
        (funcall at "a limit")
        (call-interactively (key-binding (kbd "RET")))
        (should (equal said "This line is about no agent"))
        (should (agent-workspace--scaling-pane-open-p app)))
      (goto-char (point-min))
      (should-error (call-interactively (key-binding (kbd "RET"))) :type 'user-error)
      ;; Its row's last line.
      (funcall at " end")
      (call-interactively (key-binding (kbd "RET")))
      (should (eq (agent-workspace--app-open app) ken))
      (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
      ;; A click.
      (agent-workspace-test-scaling-pane--on " *bar · scaling · visit*" "RET")
      (funcall at "ken")
      (let ((pos (point)) (window (selected-window)))
        (should (eq (key-binding [mouse-1]) #'agent-workspace-scaling-click))
        (goto-char (point-min))
        (agent-workspace-scaling-click (list 'mouse-1 (list window pos '(0 . 0) 0))))
      (should (eq (agent-workspace--app-open app) ken)))))

(ert-deftest agent-workspace-scaling-pane/no-work-for-what-isn-t-seen ()
  "Folded, a look or a redraw makes its line alone; its app not shown,
nothing.  It starts no timer."
  (agent-workspace-test-scaling-pane "quiet"
    (setq rows (list (agent-workspace-test-scaling-pane--row "builder" :idle-since (float-time) :going '("ken"))))
    (let ((panes 0) (lines 0) (reads 0) (timers (length timer-list))
          (line (symbol-function 'agent-workspace--scaling-pane-line-of))
          (read (symbol-function 'agent-workspace--scaling-pane-read)))
      (cl-letf (((symbol-function 'agent-workspace--scaling-pane-components) (lambda (&rest _) (cl-incf panes) nil))
                ((symbol-function 'agent-workspace--scaling-pane-line-of)
                 (lambda (&rest args) (cl-incf lines) (apply line args)))
                ((symbol-function 'agent-workspace--scaling-pane-read)
                 (lambda (&rest args) (cl-incf reads) (apply read args))))
        (agent-workspace--scaling-pane-update project)
        (agent-workspace--scaling-pane-redraw app)
        (should (equal (list panes lines reads) '(0 2 1)))
        (should (= (length timer-list) timers))
        (cl-letf (((symbol-function 'agent-workspace--shown-p) #'ignore))
          (agent-workspace--scaling-look project)
          (agent-workspace--redraw app))
        (should (equal (list panes lines reads) '(0 2 1)))))))

(provide 'agent-workspace-scaling-pane-tests)

;;; agent-workspace-scaling-pane-tests.el ends here
