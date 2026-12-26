;;; agent-workspace-activity-pane-tests.el --- Tests for Agent workspace: the Activity panel  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-activity-pane.el: the crew's chat and what it does, in
;; a panel on its stage.  Its line (its icon and name, the hands raised,
;; the latest line on its right), its bar last on the stage while the crew
;; has agents, opened in place (RET, TAB, a click), the room's feed and
;; compose line its pane, folded as an agent is selected, its feed killed;
;; full size (V) and back; # writing there, the agent selected without the
;; panel folding, full size in a frame too low for it; E's events in its
;; feed's place; the keys acting on an agent saying it isn't one, j/k
;; reaching it, M-] and M-[ skipping it; R and 2 gone.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-activity-pane--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awap/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-activity-pane (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, the Activity
panel on, no pulse, no app or crew before or after.  Agents' sessions
plain buffers (no agent runs), at the desk; what's sent to them recorded
\(`sent', (NAME . TEXT) each, the latest first); the minimap off; bd not
run."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-activity-pane--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--monitors-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--activity-pane-shown t)
            (agent-workspace-pulse nil)
            (agent-workspace-minimap nil)
            (sent nil))
       (ignore sent)
       (agent-workspace-test-frame-size 160 40)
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
                 ((symbol-function 'agent-workspace-send)
                  (lambda (agent text &rest _)
                    (push (cons (agent-workspace-agent-name agent) text) sent)
                    'sent)))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-activity-pane--crew (&rest specs)
  "Agents made from SPECS ((NAME ROLE)...): the agents."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          specs))

(defun agent-workspace-test-activity-pane--stage ()
  "The stage's windows, top down: their buffers' names (the issue list's
left out)."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-activity-pane--on (buffer key)
  "KEY typed in BUFFER, its window selected: its command run."
  (select-window (get-buffer-window buffer))
  (with-current-buffer buffer
    (call-interactively (key-binding (kbd key)))))

(defun agent-workspace-test-activity-pane--header (feed)
  "The header line of FEED, the panel's feed, in its window: no properties."
  (with-current-buffer feed
    (with-selected-window (get-buffer-window feed)
      (substring-no-properties (agent-workspace--room-header)))))

(defun agent-workspace-test-activity-pane--text (buffer)
  "BUFFER's text, no properties."
  (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-activity-pane/its-line ()
  "Folded, ▸, its icon (≡ in a terminal) and name; the hands raised, if
any; on its right the room's latest line: its time, its agent and role, an answer's
↳, its text.  Open, ▾, the feed's filter after its name and its keys on
its right."
  (agent-workspace-test-activity-pane "line"
    (pcase-let ((`(,ada ,_ken) (agent-workspace-test-activity-pane--crew '("ada" "builder") '("ken" "builder"))))
      (agent-workspace-open t)
      (cl-flet ((line (&optional open)
                  (substring-no-properties (agent-workspace--activity-pane-line project 120 open (not open)))))
        (should (string-match-p "\\`▸ ≡  activity +[0-9:]+ ken (builder) joined" (line)))
        (agent-workspace-room-post project :kind 'reply :agent "ada" :text "Fixed the lexer\nand its tests")
        (should (string-match-p "\\`▸ ≡  activity +[0-9:]+ ada (builder) ↳ Fixed the lexer" (line)))
        (agent-workspace--raise-hand ada '(:kind question :title "restore or rebuild?"))
        (should (string-match-p "\\`▸ ≡  activity · 1 hand raised +[0-9:]+ ada (builder) asks: restore or rebuild\\?"
                                (line)))
        ;; Open: its filter and its keys.
        (should (string-match-p "\\`▾ ≡  activity · all · 1 hand raised +F filter · V full size · # write +\\'"
                                (line t)))))))

(ert-deftest agent-workspace-activity-pane/last-on-the-stage ()
  "Its bar after the pulse's and the monitors', last, a row; more agents
than fit, it stays in view.  No agents, no bar; off, none."
  (let ((agents (mapcar (lambda (name) (agent-workspace--make-agent :name name :role "builder" :state 'desk
                                                                    :project "/nowhere/"))
                        '("a" "b" "c" "d"))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'always)
              ((symbol-function 'agent-workspace--monitors-on-p) #'always)
              ((symbol-function 'agent-workspace--activity-pane-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 4) (list (nth 0 agents) :pulse :monitors :activity)))
      (should (equal (agent-workspace--stack-entries agents 9) (append agents '(:pulse :monitors :activity)))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'ignore)
              ((symbol-function 'agent-workspace--monitors-on-p) #'ignore)
              ((symbol-function 'agent-workspace--activity-pane-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 3) (list (nth 0 agents) (nth 1 agents) :activity)))))
  (agent-workspace-test-activity-pane "stage"
    (let ((app (agent-workspace-open t))
          (bar " *bar · activity · stage*"))
      (should-not (member bar (agent-workspace-test-activity-pane--stage)))
      (agent-workspace-test-activity-pane--crew '("ada" "builder") '("ken" "builder"))
      (should (equal (agent-workspace-test-activity-pane--stage) (list " *bar · ada · stage*" "ken · builder" bar)))
      (should (= (window-total-height (get-buffer-window bar)) 1))
      (should (string-prefix-p "▸ ≡  activity" (agent-workspace-test-activity-pane--text bar)))
      (should (equal (get-text-property 6 'help-echo (with-current-buffer bar (buffer-string)))
                     agent-workspace--activity-pane-help))
      ;; Its latest line follows the room.
      (agent-workspace-room-post project :kind 'note :text "a merge")
      (should (string-match-p "activity +[0-9:]+ a merge" (agent-workspace-test-activity-pane--text bar)))
      ;; Off: none.
      (let ((agent-workspace--activity-pane-shown nil))
        (agent-workspace-layout app)
        (should-not (member bar (agent-workspace-test-activity-pane--stage))))
      (agent-workspace-layout app)
      (should (member bar (agent-workspace-test-activity-pane--stage))))))

;; ====== OPENED ======

(ert-deftest agent-workspace-activity-pane/opened-in-place ()
  "RET, TAB or a click on its bar: its pane opens in place, the room's
feed with its compose line under it, the bars above, its line the feed's
header line, the cursor in the feed; TAB there (not on a thread) folds
it.  An agent selected, it folds.  j on the last agent's bar reaches it,
j on it the first agent, k on the first agent it; M-] and M-[ skip it."
  (agent-workspace-test-activity-pane "open"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-activity-pane--crew '("ada" "builder") '("ken" "builder"))))
      (let* ((app (agent-workspace-open t))
             (bar " *bar · activity · open*")
             (feed "*activity · open*")
             (compose "*compose · open*"))
        (agent-workspace-test-activity-pane--on bar "RET")
        (should (equal (agent-workspace-test-activity-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" feed compose)))
        (should (eq (window-buffer) (get-buffer feed)))
        (should (eq (agent-workspace--stage-open app) :activity))
        (should-not (agent-workspace--app-open app))
        (should (string-prefix-p "▾ ≡  activity · all" (agent-workspace-test-activity-pane--header feed)))
        (should (= (window-body-height (get-buffer-window compose)) 1))
        ;; TAB there: folded, the cursor on its bar.
        (agent-workspace-test-activity-pane--on feed "TAB")
        (should (equal (agent-workspace-test-activity-pane--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" bar "*stage · open*")))
        (should (eq (window-buffer) (get-buffer bar)))
        ;; TAB on its bar: open; an agent selected, folded; a click: open.
        (agent-workspace-test-activity-pane--on bar "TAB")
        (should (eq (window-buffer) (get-buffer feed)))
        (agent-workspace-select ada t)
        (should (equal (agent-workspace-test-activity-pane--stage) (list "ada · builder" " *bar · ken · open*" bar)))
        (should-not (agent-workspace--activity-pane-open-p app))
        (agent-workspace-line-click (list 'mouse-1 (list (get-buffer-window bar) 3 '(0 . 0) 0)))
        (should (eq (window-buffer) (get-buffer feed)))
        ;; A click on the feed's header line: it stays open.
        (agent-workspace-line-click (list 'mouse-1 (list (get-buffer-window feed) 3 '(0 . 0) 0)))
        (should (agent-workspace--activity-pane-open-p app))
        ;; j/k on the bars: from the last agent to it, from it to the first.
        (agent-workspace-test-activity-pane--on feed "TAB")
        (agent-workspace-test-activity-pane--on " *bar · ken · open*" "j")
        (should (eq (window-buffer) (get-buffer feed)))
        (agent-workspace-test-activity-pane--on feed "TAB")
        (agent-workspace-test-activity-pane--on bar "j")
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (agent-workspace-select ken)
        (agent-workspace-test-activity-pane--on " *bar · ada · open*" "k")
        (should (eq (window-buffer) (get-buffer feed)))
        ;; M-] and M-[: agents only.
        (agent-workspace-select ken t)
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-]"))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-["))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))))))

(ert-deftest agent-workspace-activity-pane/its-feed-killed-folds-it ()
  "Its feed killed (C-x k, any `kill-buffer'): folded as TAB folds it,
the cursor on its bar; RET there opens it again, its entries read back."
  (agent-workspace-test-activity-pane "killed"
    (agent-workspace-test-activity-pane--crew '("ada" "builder"))
    (let ((app (agent-workspace-open t))
          (bar " *bar · activity · killed*"))
      (agent-workspace-room-post project :kind 'note :text "said before")
      (agent-workspace--activity-pane-open app t)
      (let ((buffer (agent-workspace--room-buffer project)))
        (should (eq (window-buffer) buffer))
        (with-current-buffer buffer (kill-current-buffer))
        (agent-workspace-test-due-timers)
        (should-not (buffer-live-p buffer)))
      (should-not (agent-workspace--activity-pane-open-p app))
      (should (eq (window-buffer) (get-buffer bar)))
      (agent-workspace-test-activity-pane--on bar "RET")
      (should (eq (window-buffer) (agent-workspace--room-buffer project)))
      (should (string-search "said before" (agent-workspace-test-activity-pane--text (window-buffer)))))))

(ert-deftest agent-workspace-activity-pane/full-size ()
  "V in its feed or on its bar: full size, the stage's whole place, the
agents' bars too, the cursor in its feed; V again, the stage, the panel
open there; 1, the stage too.  An agent's pane opened from its feed (RET
on an answer): the stage again."
  (agent-workspace-test-activity-pane "full"
    (pcase-let ((`(,_ada ,ken) (agent-workspace-test-activity-pane--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t))
            (bar " *bar · activity · full*")
            (feed "*activity · full*")
            (compose "*compose · full*"))
        (agent-workspace-test-activity-pane--on bar "V")
        (should (eq (agent-workspace--app-view app) 'activity))
        (should (equal (agent-workspace-test-activity-pane--stage) (list feed compose)))
        (should (eq (window-buffer) (get-buffer feed)))
        (should (string-search "V the stage" (agent-workspace-test-activity-pane--header feed)))
        (agent-workspace-test-activity-pane--on feed "V")
        (should (eq (agent-workspace--app-view app) 'stage))
        (should (equal (agent-workspace-test-activity-pane--stage)
                       (list " *bar · ada · full*" " *bar · ken · full*" feed compose)))
        (agent-workspace-test-activity-pane--on feed "V")
        (agent-workspace-test-activity-pane--on feed "1")
        (should (eq (agent-workspace--app-view app) 'stage))
        (should (member feed (agent-workspace-test-activity-pane--stage)))
        ;; RET on an answer, full size: its agent's pane on the stage.
        (agent-workspace-test-activity-pane--on feed "V")
        (agent-workspace-room-post project :kind 'reply :agent "ken" :text "Fixed the lexer")
        (with-current-buffer feed
          (goto-char (point-min))
          (search-forward "Fixed the lexer")
          (set-window-point (get-buffer-window feed) (point))
          (agent-workspace-room-open))
        (should (eq (agent-workspace--app-view app) 'stage))
        (should (eq (agent-workspace--app-open app) ken))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))))))

;; ====== WRITING ======

(ert-deftest agent-workspace-activity-pane/writing-there ()
  "# on an agent's bar: the panel opened, the cursor in its compose line,
#NAME in it, the agent selected without the panel folding; #ken typed
there selects ken, and a message sent to him, the panel stays open.  #
on the panel's bar: its compose line.  In a frame too low for it on the
stage: full size."
  (agent-workspace-test-activity-pane "write"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-activity-pane--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t))
            (compose "*compose · write*"))
        (agent-workspace-test-activity-pane--on (agent-workspace--bar-buffer ken) "#")
        (should (eq (window-buffer) (get-buffer compose)))
        (should (equal (agent-workspace-test-activity-pane--text compose) "#ken "))
        (should (eq (agent-workspace--app-selected app) ken))
        (should (agent-workspace--activity-pane-open-p app))
        ;; #ada typed: ada selected, the panel open.
        (with-current-buffer compose
          (erase-buffer)
          (insert "#ada fix the test")
          (agent-workspace--compose-typed))
        (should (eq (agent-workspace--app-selected app) ada))
        (should (agent-workspace--activity-pane-open-p app))
        (with-current-buffer compose
          (agent-workspace-compose-send))
        (should (equal sent '(("ada" . "fix the test"))))
        (should (agent-workspace--activity-pane-open-p app))
        (should (get-buffer-window compose))
        ;; # on its bar: its compose line.
        (agent-workspace--activity-pane-toggle app)
        (agent-workspace-test-activity-pane--on " *bar · activity · write*" "#")
        (should (eq (window-buffer) (get-buffer compose)))
        ;; A frame too low for it on the stage: full size.
        (agent-workspace--activity-pane-toggle app)
        (agent-workspace-test-frame-size 160 4)
        (agent-workspace-layout app)
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-room-compose))
        (should (eq (agent-workspace--app-view app) 'activity))
        (should (eq (window-buffer) (get-buffer compose)))))))

;; ====== ITS KEYS ======

(ert-deftest agent-workspace-activity-pane/the-agent-keys-say-it-isn-t-one ()
  "On its bar, the keys that act on an agent say it isn't one, and do
nothing."
  (agent-workspace-test-activity-pane "agent-keys"
    (pcase-let ((`(,ada) (agent-workspace-test-activity-pane--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (with-current-buffer " *bar · activity · agent-keys*"
        (dolist (key '("i" "K" "r" "Z" "X" "e" "d" "M" "I" "L" "v"))
          (let ((command (key-binding (kbd key))))
            (should command)
            (should (string-match-p "isn.t an agent"
                                    (cadr (should-error (call-interactively command) :type 'user-error)))))))
      (should (eq (agent-workspace-agent-state ada) 'desk)))))

(ert-deftest agent-workspace-activity-pane/r-and-2-gone ()
  "R (the room under the stage) and 2 (the room alone) are gone: unbound
in the app, in the panel's feed too; their commands and options with
them.  The panel's keys in its feed: V, F, #, E."
  (should-not (fboundp 'agent-workspace-room-toggle))
  (should-not (fboundp 'agent-workspace-view-room))
  (should-not (boundp 'agent-workspace-room-shown))
  (should-not (boundp 'agent-workspace-room-height))
  (agent-workspace-test-activity-pane "keys"
    (agent-workspace-test-activity-pane--crew '("ada" "builder"))
    (agent-workspace-open t)
    (dolist (buffer (list (agent-workspace--issues-buffer project) " *bar · activity · keys*"
                          (agent-workspace--room-buffer project)))
      ;; None of ours: undefined, or Emacs's own (a digit argument).
      (with-current-buffer buffer
        (dolist (key '("R" "2"))
          (should-not (string-prefix-p "agent-workspace"
                                       (symbol-name (or (key-binding (kbd key)) 'undefined)))))))
    (with-current-buffer (agent-workspace--room-buffer project)
      (should (eq (key-binding (kbd "V")) #'agent-workspace-activity-pane-full))
      (should (eq (key-binding (kbd "F")) #'agent-workspace-room-filter))
      (should (eq (key-binding (kbd "#")) #'agent-workspace-room-compose))
      (should (eq (key-binding (kbd "E")) #'agent-workspace-inbox-view)))))

(ert-deftest agent-workspace-activity-pane/the-events-in-its-feed-s-place ()
  "E: the events waiting in its feed's place, the panel opened; q gives
the feed back."
  (agent-workspace-test-activity-pane "events"
    (agent-workspace-test-activity-pane--crew '("ada" "builder"))
    (let ((app (agent-workspace-open t)))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-inbox-view))
      (should (agent-workspace--activity-pane-open-p app))
      (should (eq (window-buffer) (agent-workspace--inbox-view-buffer project)))
      (should-not (get-buffer-window (agent-workspace--room-buffer project)))
      (with-current-buffer (window-buffer)
        (agent-workspace-inbox-view-quit))
      (should (eq (window-buffer) (agent-workspace--room-buffer project))))))

(provide 'agent-workspace-activity-pane-tests)

;;; agent-workspace-activity-pane-tests.el ends here
