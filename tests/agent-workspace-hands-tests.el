;;; agent-workspace-hands-tests.el --- Tests for Agent workspace: hands  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-hands.el: raised hands answered from one place. Two
;; stand-in agents (tests/stand-in.el) in a crew's app: one asks for
;; a permission, the other a question on its Agent UI canvas; both answered
;; from the room's buttons (agent-shell's own pressed, the canvas's answer
;; given), and with A; their buttons on their bars; a hand answered elsewhere
;; leaving the room. A question in a stand-in's session (agent-shell's form,
;; as Claude Code's AskUserQuestion asks): its options the room's buttons,
;; answered with your own words, its hand raised through a prompt steered in.
;; A hand's several questions (in its session, or asked as a permission)
;; read, each with its options, and answered at once.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defvar agent-workspace-test-hands--log nil "The stand-in's log, this test's.")

;; agent-shell's forms on, before its forms were always on (an agent-shell
;; of before then has it, the latest none): bound as it, not as a variable
;; of this file's own (an unused lexical one, with the latest).
(defvar agent-shell-elicitation--experimental-feature-enabled)

(defun agent-workspace-test-hands--project (name)
  (let ((dir (file-name-as-directory (expand-file-name (concat "awh/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-hands--wait (predicate &optional timeout)
  (let ((end (+ (float-time) (or timeout 20))) value)
    (while (and (not (setq value (funcall predicate))) (< (float-time) end))
      (accept-process-output nil 0.01))
    value))

(defun agent-workspace-test-hands--prompts (name)
  "The prompts the agent NAME's agent got."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-hands--log)
           when (and (equal (plist-get entry :agent) name) (equal (plist-get entry :method) "session/prompt"))
           collect (mapconcat (lambda (b) (plist-get b :text)) (plist-get (plist-get entry :params) :prompt) "")))

(defmacro agent-workspace-test-hands (name &rest body)
  "BODY with two stand-in agents, ada and sam, at the desk in project NAME
\(`project'), its app open (220x40)."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-hands--project ,name))
            (default-directory project)
            (agent-workspace-test-hands--log (expand-file-name (concat "awh/" ,name ".log") agent-workspace-test-tmp))
            (process-environment (cons (concat "MOCK_ACP_LOG=" agent-workspace-test-hands--log) process-environment)))
       (ignore-errors (delete-file agent-workspace-test-hands--log))
       (agent-workspace-test-frame-size 220 40)
       (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect
             (let ((ada (agent-workspace-create :role "builder" :name "ada" :kind 'mock))
                   (sam (agent-workspace-create :role "investigator" :name "sam" :kind 'mock)))
               (should (agent-workspace-test-hands--wait (lambda () (and (eq (agent-workspace-agent-state ada) 'desk)
                                                        (eq (agent-workspace-agent-state sam) 'desk)))))
               (agent-workspace-open t)
               ,@body)
           (when (agent-workspace--app project) (agent-workspace--close-app project))
           (agent-workspace-close-all))))))

(defun agent-workspace-test-hands--feed (project)
  (with-current-buffer (agent-workspace--room-buffer project)
    (buffer-substring-no-properties (point-min) (point-max))))

(defun agent-workspace-test-hands--press (project label)
  "Press the button LABEL in PROJECT's room, as RET on it does."
  (with-current-buffer (agent-workspace--room-buffer project)
    (goto-char (point-min))
    (should (search-forward (concat "[" label "]") nil t))
    (let ((map (get-text-property (1- (point)) 'keymap)))
      (call-interactively (lookup-key map (kbd "RET"))))))

(defun agent-workspace-test-hands--canvas-question (agent)
  "A choice waiting on AGENT's canvas, its turn ended: its hand raised."
  (let* ((session (agent-workspace-agent-buffer agent))
         (name (agent-ui-session-name session))
         (agent-ui-display-function #'ignore))
    (agent-ui-show '(:id "q1" :type "choice" :question "Restore or rebuild?" :options ("Restore" "Rebuild"))
                   :canvas name)
    (run-hook-with-args 'agent-ui-question-waiting-functions session
                        (get-buffer (agent-ui-canvas-buffer-name name)) "q1")))

;; ====== TESTS ======

(ert-deftest agent-workspace-hands/a-permission-and-a-question-from-the-room ()
  "ada asks for a permission, sam a question on its canvas: both answered
from the room's buttons; each goes on (its turn over: done, or at the desk
if its pane is open); the room says what you answered."
  (agent-workspace-test-hands "room"
    (agent-workspace-send ada "permission please" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
    (agent-workspace-test-hands--canvas-question sam)
    (should (eq (agent-workspace-agent-state sam) 'hand))
    (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Restore" "Rebuild")))
    (should (string-prefix-p "Allow" (car (car (agent-workspace-hand-options ada)))))
    (let ((feed (agent-workspace-test-hands--feed project)))
      (should (string-search "wants to run npm install" feed))
      (should (string-search "asks: Restore or rebuild?" feed))
      (should (string-search "[Restore] [Rebuild]" feed)))
    ;; ada: Allow, agent-shell's own button pressed.
    (agent-workspace-test-hands--press project (car (car (agent-workspace-hand-options ada))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
    ;; sam: Rebuild, the canvas's answer sent.
    (agent-workspace-test-hands--press project "Rebuild")
    (should (agent-workspace-test-hands--wait (lambda () (member "Answer to choice q1 (Restore or rebuild?): Rebuild"
                                                (agent-workspace-test-hands--prompts "sam")))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state sam) '(done desk)))))
    ;; Answered, the question leaves its canvas (as answered there).
    (should (agent-workspace-test-hands--wait (lambda () (not (ignore-errors
                                               (agent-ui-get "q1" :canvas (agent-ui-session-name
                                                                           (agent-workspace-agent-buffer sam))))))))
    (let ((feed (agent-workspace-test-hands--feed project)))
      (should (string-search "→ Rebuild (you)" feed))
      (should (string-match-p "→ Allow[^\n]* (you)" feed))
      (should-not (string-search "[Restore]" feed)))))

(ert-deftest agent-workspace-hands/answered-with-A-and-from-a-bar ()
  "a: the next raised hand, its agent selected; A: its options picked
from; a hand's buttons on its agent's bar."
  (agent-workspace-test-hands "keys"
    (agent-workspace-send ada "permission please" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
    (agent-workspace-select sam)
    ;; Its bar (folded) shows its buttons.
    (should (string-search "[Allow" (with-current-buffer (agent-workspace--bar-buffer ada) (buffer-string))))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (agent-workspace-next-hand))
    (should (eq (agent-workspace--app-selected (agent-workspace--app project)) ada))
    (cl-letf (((symbol-function 'completing-read) (lambda (_prompt options &rest _) (car options))))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace-answer)))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))))

(defun agent-workspace-test-hands--answer-in-session (agent tool-call option)
  "AGENT's permission for TOOL-CALL answered OPTION in its own session."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (agent-shell--send-permission-response
     :client (map-elt agent-shell--state :client)
     :request-id (map-nested-elt agent-shell--state (list :tool-calls tool-call :permission-request-id))
     :option-id option :state agent-shell--state :tool-call-id tool-call)))

(ert-deftest agent-workspace-hands/A-answers-only-what-it-showed ()
  "A's prompt open on ada's request, that one answered in its session and
another asked meanwhile (output read as it waits): what you picked answers
nothing, said; the new one still waits."
  (agent-workspace-test-hands "A-changed"
    (agent-workspace-send ada "permission please" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
    (agent-workspace-select ada)
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt options &rest _)
                 (agent-workspace-test-hands--answer-in-session ada "t1" "allow")
                 (agent-workspace--raise-hand ada (list :kind 'permission :title "rm -rf build"
                                                        :tool-kind "execute" :request-id 99))
                 (car options))))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (should (string-search "ada no longer asks that: nothing answered"
                               (cadr (should-error (agent-workspace-answer) :type 'user-error))))))
    (should (eq (agent-workspace-agent-state ada) 'hand))
    (should (eql (plist-get (agent-workspace-agent-ask ada) :request-id) 99))))

(ert-deftest agent-workspace-hands/answered-elsewhere-leaves-the-room ()
  "A hand answered in its own session: its buttons leave the room (nothing
said answered from here)."
  (agent-workspace-test-hands "elsewhere"
    (agent-workspace-send ada "permission please" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
    (should (string-search "[Allow" (agent-workspace-test-hands--feed project)))
    (agent-workspace-test-hands--answer-in-session ada "t1" "allow")
    (should (agent-workspace-test-hands--wait (lambda () (not (eq (agent-workspace-agent-state ada) 'hand)))))
    (should-not (string-search "[Allow" (agent-workspace-test-hands--feed project)))
    (should-not (string-search "(you)" (agent-workspace-test-hands--feed project)))))

(defun agent-workspace-test-hands--two-permissions (agent)
  "AGENT asks for two permissions, another tool call of it run between
them: its hand raised for the second."
  (agent-workspace-send agent "permission two" :submit t)
  (should (agent-workspace-test-hands--wait
           (lambda () (equal (plist-get (agent-workspace-agent-ask agent) :title) "npm test"))))
  (should (eq (agent-workspace-agent-state agent) 'hand)))

(ert-deftest agent-workspace-hands/two-permissions-each-its-own-answer ()
  "ada asks for a permission, goes on with another tool call, then asks for
a second: its hand stays raised; the second allowed, it's raised for the
first again, its buttons back in the room; that one allowed, it works.
Each request got its own answer."
  (agent-workspace-test-hands "two-permissions"
    (agent-workspace-test-hands--two-permissions ada)
    (agent-workspace-hand-answer ada (caar (agent-workspace-hand-options ada)) (agent-workspace-hand-key ada))
    (should (eq (agent-workspace-agent-state ada) 'hand))
    (should (equal (plist-get (agent-workspace-agent-ask ada) :title) "npm install"))
    ;; Its agent goes on with the one answered: the other still waits.
    (should (agent-workspace-test-hands--wait
             (lambda () (with-current-buffer (agent-workspace-agent-buffer ada)
                          (string-search "t2: allow-t2" (buffer-string))))))
    (should (eq (agent-workspace-agent-state ada) 'hand))
    (should (agent-workspace-test-hands--wait
             (lambda () (string-search "[Allow" (agent-workspace-test-hands--feed project)))))
    (agent-workspace-test-hands--press project (caar (agent-workspace-hand-options ada)))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
    (with-current-buffer (agent-workspace-agent-buffer ada)
      (should (string-search "t1: allow-t1" (buffer-string))))))

(defun agent-workspace-test-hands--said-p (agent text)
  "Non-nil if AGENT's session shows TEXT."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (string-search text (buffer-string))))

(defun agent-workspace-test-hands--rows-swapped (agent)
  "AGENT's two rows of buttons in its session in the other order:
its first permission's (t1) now the last."
  (with-current-buffer (agent-workspace-agent-buffer agent)
    (let ((inhibit-read-only t)
          (row (lambda (id)
                 (goto-char (point-min))
                 (text-property-search-forward
                  'agent-shell-ui-state id
                  (lambda (id state)
                    (string-suffix-p (concat "-permission-" id) (or (map-elt state :qualified-id) "")))))))
      (save-excursion
        (let* ((first (funcall row "t1"))
               (from (prop-match-beginning first))
               (text (buffer-substring from (prop-match-end first))))
          (delete-region from (prop-match-end first))
          (goto-char (prop-match-end (funcall row "t2")))
          (insert "\n" text))))
    (should (equal (cadar (agent-ui-permission-buttons (current-buffer)))
                   (cadar (agent-ui-permission-buttons (current-buffer) "t1"))))))

(ert-deftest agent-workspace-hands/two-permissions-answered-in-either-order ()
  "ada asks for two permissions: the room has both's buttons, each key its
own request.  The first answered while the second waits, then the second,
the rows of buttons in the order drawn or in the other: each its own
answer; its hand stays raised, its latest request kept, until both are
answered; one answered isn't answered again."
  (dolist (swapped '(nil t))
    (agent-workspace-test-hands (if swapped "either-order-swapped" "either-order")
      (agent-workspace-test-hands--two-permissions ada)
      (when swapped
        (agent-workspace-test-hands--rows-swapped ada))
      (pcase-let ((`(,first ,second) (agent-workspace-hand-keys ada))
                  (feed (agent-workspace-test-hands--feed project)))
        (should (equal second (agent-workspace-hand-key ada)))
        (should (equal (agent-workspace-hand-text ada first) "wants to run npm install"))
        (should (equal (agent-workspace-hand-text ada second) "wants to run npm test"))
        (should (= (length (split-string feed "\\[Allow")) 3))
        (let ((allow (caar (agent-workspace-hand-options ada first)))
              ;; Drawn before the other is answered, pressed after.
              (press (cdar (agent-workspace-hand-options ada second)))
              (changes nil))
          (let ((agent-workspace-change-functions
                 (list (lambda (_agent what) (push what changes)))))
            (agent-workspace-hand-answer ada allow first)
            (should (memq 'state changes)))
          (should (eq (agent-workspace-agent-state ada) 'hand))
          (should (equal (agent-workspace-hand-keys ada) (list second)))
          (should (agent-workspace-test-hands--wait
                   (lambda () (agent-workspace-test-hands--said-p ada "t1: allow-t1"))))
          (should-not (agent-workspace-test-hands--said-p ada "t2: "))
          (should (agent-workspace-test-hands--wait
                   (lambda () (= (length (split-string (agent-workspace-test-hands--feed project) "\\[Allow")) 2))))
          (should (string-match-p "→ Allow[^\n]* (you)" (agent-workspace-test-hands--feed project)))
          (should-error (agent-workspace-hand-answer ada allow first) :type 'user-error)
          (should (eq (agent-workspace-agent-state ada) 'hand))
          (funcall press)
          (should (agent-workspace-test-hands--wait
                   (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
          (should (agent-workspace-test-hands--said-p ada "t2: allow-t2"))
          (should-error (funcall press) :type 'user-error))))))

(ert-deftest agent-workspace-hands/two-permissions-one-answered-in-its-session ()
  "ada's first of two permissions answered in its session: its buttons
leave the room, the second's stay, its hand raised."
  (agent-workspace-test-hands "two-permissions-in-session"
    (agent-workspace-test-hands--two-permissions ada)
    (let ((second (agent-workspace-hand-key ada)))
      (agent-workspace-test-hands--answer-in-session ada "t1" "allow-t1")
      (should (eq (agent-workspace-agent-state ada) 'hand))
      (should (equal (agent-workspace-hand-keys ada) (list second)))
      (should (agent-workspace-test-hands--wait
               (lambda () (= (length (split-string (agent-workspace-test-hands--feed project) "\\[Allow")) 2))))
      (should-not (string-search "(you)" (agent-workspace-test-hands--feed project))))))

(ert-deftest agent-workspace-hands/two-permissions-one-rejected ()
  "ada's second permission rejected: agent-shell interrupts its turn, the
first cancelled too, and its hand is down."
  (agent-workspace-test-hands "two-permissions-rejected"
    (agent-workspace-test-hands--two-permissions ada)
    (agent-workspace-hand-answer ada (car (seq-find (lambda (option) (string-prefix-p "Reject" (car option)))
                                                    (agent-workspace-hand-options ada))))
    (should-not (eq (agent-workspace-agent-state ada) 'hand))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
    (should (equal (mapcar (lambda (result) (plist-get (plist-get result :outcome) :outcome))
                           (agent-workspace-test-hands--permission-results "ada"))
                   '("selected" "cancelled")))))

(ert-deftest agent-workspace-hands/a-question-on-its-ask-canvas ()
  "sam asks on a canvas of its own (--canvas ask), as agents are told to:
a view of its Agent UI, \"ask\", the cursor left where it was; its raised
hand's Go to it, and a, show it, the cursor on the question; answered there,
sam gets the answer, the ask view goes, its Agent UI closes."
  (agent-workspace-test-hands "ask"
    (agent-workspace-select ada)
    (let* ((session (agent-workspace-agent-buffer sam))
           (name (agent-ui-sub-canvas (agent-ui-session-name session) "ask"))
           (was (selected-window)))
      (agent-ui-show '(:id "push" :type "confirm" :question "Push?") :canvas name)
      (let ((ask (get-buffer (agent-ui-canvas-buffer-name name))))
        ;; Agent UI tied it to sam's session: the stage's, a tab of its pane.
        (should (eq (agent-workspace--canvas-agent ask) sam))
        (should (equal (agent-workspace-agent-tabs sam) (list ask)))
        (should (equal (agent-workspace--tab-name ask) "ask"))
        (should-not (buffer-local-value 'agent-ui-focus-questions ask))
        (should (eq (selected-window) was))
        ;; Its turn ended with it waiting: its hand raised, Go to it.
        (run-hook-with-args 'agent-ui-question-waiting-functions session ask "push")
        (should (eq (agent-workspace-agent-state sam) 'hand))
        (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Go to it")))
        ;; Go to it: sam's pane open, its ask tab shown, the cursor on it.
        (agent-workspace-hand-answer sam "Go to it")
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) sam))
        (should (eq (window-buffer) ask))
        (should (equal (get-text-property (window-point) 'agent-ui-id ask) "push"))
        ;; a, from elsewhere: the same.
        (agent-workspace-select ada t)
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-next-hand))
        (should (eq (agent-workspace--app-selected (agent-workspace--app project)) sam))
        (should (eq (window-buffer) ask))
        (should (equal (get-text-property (window-point) 'agent-ui-id ask) "push"))
        ;; Proceed: sam gets it; the ask canvas emptied, killed, its tab gone,
        ;; sam's session alone in its pane.
        (with-current-buffer ask
          (agent-ui--flush)
          (goto-char (point-min))
          (search-forward "⏵ Proceed")
          (goto-char (match-beginning 0))
          (agent-ui-button-press))
        (should (agent-workspace-test-hands--wait (lambda () (member "Answer to confirm push (Push?): proceed"
                                                    (agent-workspace-test-hands--prompts "sam")))))
        (should (agent-workspace-test-hands--wait (lambda () (not (buffer-live-p ask)))))
        (should (agent-workspace-test-hands--wait (lambda () (not (agent-workspace--views-window sam)))))
        (should (get-buffer-window session))
        (should (eq (window-buffer (get-buffer-window session)) session))))))

(ert-deftest agent-workspace-hands/a-button-answers-only-its-own-request ()
  "A room line's buttons answer only the request it names: a line from an
earlier session with the same request id gets none; a second request
while the first waits posts its own line with the buttons, the first's
gone, and a button of the first pressed still says so and answers nothing
\(doom-pbk.44)."
  (agent-workspace-test-hands "own"
    (let ((pressed nil))
      (cl-letf (((symbol-function 'agent-workspace--go-to-hand)
                 (lambda (agent &optional _key) (push (plist-get (agent-workspace-agent-ask agent) :title) pressed))))
        (cl-flet ((count (text) (with-temp-buffer
                                  (insert (agent-workspace-test-hands--feed project))
                                  (count-matches (regexp-quote text) (point-min) (point-max)))))
          ;; (a) An earlier session's line, its request's id 7, as this one's.
          (agent-workspace-room-post project :kind 'hand :agent "ada" :text "wants to run rm -rf build" :ask 7)
          (agent-workspace--raise-hand ada '(:kind question :title "git status" :request-id 7))
          (let ((feed (agent-workspace-test-hands--feed project)))
            (should (= (count "[Go to it]") 1))
            (should (< (string-search "asks: git status" feed) (string-search "[Go to it]" feed))))
          ;; (b) A second request while it waits: a line of its own, the buttons there.
          (let ((first (with-current-buffer (agent-workspace--room-buffer project)
                         (goto-char (point-min))
                         (search-forward "[Go to it]")
                         (lookup-key (get-text-property (1- (point)) 'keymap) (kbd "RET")))))
            (agent-workspace--raise-hand ada '(:kind question :title "git push --force" :request-id 8))
            (let ((feed (agent-workspace-test-hands--feed project)))
              (should (= (count "asks: git status") 1))
              (should (= (count "asks: git push --force") 1))
              (should (= (count "[Go to it]") 1))
              (should (< (string-search "asks: git push --force" feed) (string-search "[Go to it]" feed))))
            ;; The first's button, pressed: said, nothing answered.
            (should (equal (cadr (should-error (funcall first) :type 'user-error))
                           "ada no longer asks that: nothing answered"))
            (should-not pressed)
            (agent-workspace-test-hands--press project "Go to it")
            (should (equal pressed '("git push --force")))))))))

(ert-deftest agent-workspace-hands/a-hand-wraps-under-the-text ()
  "A raised hand's lines in a narrow room (60, 78 columns), its buttons'
too: each wraps under the room's text column, never at column 0
\(doom-pbk.89)."
  (agent-workspace-test-hands "wraps"
    (agent-workspace--raise-hand ada '(:kind question :title "Which of the three parsers should the lexer feed, the old one or the new one?"))
    (dolist (width '(60 78))
      (let ((lines (agent-workspace--room-entry-lines
                    project (car (last (with-current-buffer (agent-workspace--room-buffer project)
                                         agent-workspace--room-entries)))
                    width)))
        (should (= (length lines) 2))
        (dolist (line lines)
          (should (equal (get-text-property 0 'wrap-prefix line)
                         (make-string agent-workspace--room-indent ?\s))))))))

(ert-deftest agent-workspace-hands/no-hand-no-options ()
  (agent-workspace-test-hands "none"
    (should-not (agent-workspace-hand-options ada))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (should-error (agent-workspace-answer) :type 'user-error))))

;; ====== A QUESTION IN ITS SESSION ======
;; agent-shell's form (an elicitation), as Claude Code's AskUserQuestion asks
;; through claude-agent-acp: the stand-in's "ask" (one select and its free
;; answer), "ask two" (two). agent-shell's forms are experimental: on here.

(defun agent-workspace-test-hands--answers (name)
  "What the agent NAME's agent got for its forms: each one's result,
\(:action ACTION :content CONTENT), in order."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-hands--log)
           when (and (equal (plist-get entry :agent) name) (null (plist-get entry :method))
                     (plist-get (plist-get entry :result) :action))
           collect (plist-get entry :result)))

(defun agent-workspace-test-hands--permission-results (name)
  "What the agent NAME's agent got for its permission requests: each
one's result, (:outcome OUTCOME ...), in order."
  (cl-loop for entry in (agent-workspace-test-json-lines agent-workspace-test-hands--log)
           when (and (equal (plist-get entry :agent) name) (null (plist-get entry :method))
                     (plist-get (plist-get entry :result) :outcome))
           collect (plist-get entry :result)))

(defmacro agent-workspace-test-hands--asking (name &rest body)
  "BODY as `agent-workspace-test-hands' NAME's, agent-shell's forms on."
  (declare (indent 1))
  `(let ((agent-shell-elicitation--experimental-feature-enabled t))
     (agent-workspace-test-hands ,name ,@body)))

(ert-deftest agent-workspace-hands/a-question-in-its-session-from-the-room ()
  "sam asks in its session (one select and its free answer): its options
are its hand's, buttons in the room; Rebuild pressed, the form is
answered with it alone, sam works at once, then goes on; the room says
what you picked (doom-pbk.199: Go to it only)."
  (agent-workspace-test-hands--asking "session-question"
    (agent-workspace-send sam "ask" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state sam) 'hand))))
    (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Restore" "Rebuild")))
    (let ((feed (agent-workspace-test-hands--feed project)))
      (should (string-search "asks: Restore or rebuild?" feed))
      (should (string-search "[Restore] [Rebuild]" feed)))
    (agent-workspace-test-hands--press project "Rebuild")
    (should (eq (agent-workspace-agent-state sam) 'working))
    (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
    (should (equal (agent-workspace-test-hands--answers "sam")
                   '((:action "accept" :content (:question_0 "Rebuild")))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state sam) '(done desk)))))
    (let ((feed (agent-workspace-test-hands--feed project)))
      (should (string-search "→ Rebuild (you)" feed))
      (should-not (string-search "[Restore]" feed)))))

(ert-deftest agent-workspace-hands/a-question-in-its-session-answered-with-text ()
  "sam's question in its session answered with your words: its free answer
alone (the select's pick, Restore at first, cleared), sam goes on, the
room says it.  What can't be answered so is a user error, nothing
answered: no hand, a permission, blank text, a hand no longer the one
named, two questions (Go to it)."
  (agent-workspace-test-hands--asking "session-text"
    (should-error (agent-workspace-hand-answer-text sam "Rebase first") :type 'user-error)
    (agent-workspace-send ada "permission please" :submit t)
    (agent-workspace-send sam "ask" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (and (eq (agent-workspace-agent-state ada) 'hand)
                                                             (eq (agent-workspace-agent-state sam) 'hand)))))
    (should (string-search "ada asks nothing a text answers"
                           (cadr (should-error (agent-workspace-hand-answer-text ada "yes") :type 'user-error))))
    (should (eq (agent-workspace-agent-state ada) 'hand))
    (should-error (agent-workspace-hand-answer-text sam " \n ") :type 'user-error)
    (should-error (agent-workspace-hand-answer-text sam "Rebase first" "another hand's") :type 'user-error)
    (should (eq (agent-workspace-agent-state sam) 'hand))
    (should-not (agent-workspace-test-hands--answers "sam"))
    (agent-workspace-hand-answer-text sam "Neither: rebase it first"
                                      (agent-workspace--ask-key (agent-workspace-agent-ask sam)))
    (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
    (should (equal (agent-workspace-test-hands--answers "sam")
                   '((:action "accept" :content (:question_0_custom "Neither: rebase it first")))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state sam) '(done desk)))))
    (should (string-search "→ Neither: rebase it first (you)" (agent-workspace-test-hands--feed project)))
    ;; Two questions: Go to it, and no text.
    (agent-workspace-send sam "ask two" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state sam) 'hand))))
    (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Go to it")))
    (should-error (agent-workspace-hand-answer-text sam "main") :type 'user-error)
    (should (eq (agent-workspace-agent-state sam) 'hand))
    (should (= (length (agent-workspace-test-hands--answers "sam")) 1))))

(ert-deftest agent-workspace-hands/A-takes-your-own-answer ()
  "A on a question in its session with a free answer: its options offered,
your own taken too, as its free answer."
  (agent-workspace-test-hands--asking "session-A"
    (agent-workspace-send sam "ask" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state sam) 'hand))))
    (agent-workspace-select sam)
    (let (offered)
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (prompt options _predicate require &rest _)
                   (setq offered (list prompt options require))
                   "Restore, then rebuild")))
        (with-current-buffer (agent-workspace--issues-buffer project)
          (agent-workspace-answer)))
      (should (string-search "(or your own answer)" (nth 0 offered)))
      (should (equal (nth 1 offered) '("Restore" "Rebuild")))
      (should-not (nth 2 offered)))
    (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
    (should (equal (agent-workspace-test-hands--answers "sam")
                   '((:action "accept" :content (:question_0_custom "Restore, then rebuild")))))))

(ert-deftest agent-workspace-hands/a-prompt-while-it-asks-in-its-session ()
  "sam asks in its session; a prompt sent meanwhile is queued, then steered
into the turn asking it (agent-shell says it submitted): its hand stays
raised, its options there; answered from the room, it works, then goes on
\(doom-pbk.199: shown working for hours, its question open)."
  (unless (fboundp 'agent-shell-busy-submit-reroute-queue-to-steer)
    (ert-skip "agent-shell has no steering (agent-shell-busy-submit-reroute-queue-to-steer): not the pinned one"))
  (agent-workspace-test-hands--asking "session-steer"
    (agent-workspace-send sam "ask" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state sam) 'hand))))
    (should (eq (agent-workspace-send sam "Try again" :submit t) 'queued))
    (with-current-buffer (agent-workspace-agent-buffer sam)
      (map-put! agent-shell--state :supports-steering t)
      (goto-char (point-max))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
        (call-interactively #'agent-shell-submit-override)))
    (should (agent-workspace-test-hands--wait
             (lambda () (string-search "[steer] Try again" (with-current-buffer (agent-workspace-agent-buffer sam)
                                                             (buffer-string))))))
    (should (eq (agent-workspace-agent-state sam) 'hand))
    (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Restore" "Rebuild")))
    (agent-workspace-test-hands--press project "Restore")
    (should (eq (agent-workspace-agent-state sam) 'working))
    (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
    (should (equal (agent-workspace-test-hands--answers "sam")
                   '((:action "accept" :content (:question_0 "Restore")))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state sam) '(done desk)))))))

;; ====== QUESTIONS ASKED AS A PERMISSION ======

(ert-deftest agent-workspace-hands/a-question-asked-as-a-permission ()
  "A kind asking its questions as a permission request (its
:question-permission: Qwen Code's, the stand-in as it): its hand raised
for a question, its options the question's; one picked, Submit pressed
with it in the response's answers, said in the room.  Your own words too.
Another kind's tool call with questions isn't one."
  (let ((agent-workspace-kinds (cons (append (assq 'mock agent-workspace-kinds) '(:question-permission answers))
                                     (cons '(mock-plain :config agent-shell-mock-agent-make-agent-config)
                                           agent-workspace-kinds))))
    (agent-workspace-test-hands "permission-question"
      (agent-workspace-send ada "question permission" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
      (should (eq (plist-get (agent-workspace-agent-ask ada) :kind) 'question))
      (should (equal (agent-workspace-state-text ada) "asks: Restore or rebuild?"))
      (should (equal (mapcar #'car (agent-workspace-hand-options ada)) '("Restore" "Rebuild")))
      (should (agent-workspace-hand-takes-text-p ada))
      (agent-workspace-hand-answer ada "Rebuild")
      (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--permission-results "ada"))))
      (let ((result (car (agent-workspace-test-hands--permission-results "ada"))))
        (should (equal (plist-get result :outcome) '(:outcome "selected" :optionId "proceed_once")))
        (should (equal (plist-get result :answers) '(:0 "Rebuild"))))
      (should (agent-workspace-test-hands--wait (lambda () (string-search "→ Rebuild (you)" (agent-workspace-test-hands--feed project)))))
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      ;; Your own words.
      (agent-workspace-send ada "question permission" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
      (agent-workspace-hand-answer-text ada "Neither: rebase it first")
      (should (agent-workspace-test-hands--wait
               (lambda () (= (length (agent-workspace-test-hands--permission-results "ada")) 2))))
      (should (equal (plist-get (cadr (agent-workspace-test-hands--permission-results "ada")) :answers)
                     '(:0 "Neither: rebase it first")))
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      ;; A kind that doesn't ask so: its tool call's questions aren't a question.
      (should-not (agent-workspace--permission-questions
                   (agent-workspace--make-agent :name "x" :kind 'mock-plain)
                   '((:raw-input . ((questions . [((question . "Restore?"))])))))))))

;; ====== A HAND'S QUESTIONS ======
;; Read, each with its options, and answered all at once, from Lisp: the
;; stand-in's "ask two" (a select, then a multi-select, each with its free
;; answer) and "question permission two" (the same, asked as Qwen Code
;; does).

(ert-deftest agent-workspace-hands/an-answer-read ()
  "An answer to one question read: an option by its label or value, your
own words where it takes them, a multi-select's several, a number, a
boolean's Yes and No.  What it doesn't take is a user error."
  (let ((select '(:key "q" :title "Next" :type single-select :free t
                  :options ((:label "Restore (Recommended)" :value "restore") (:label "Rebuild" :value "rebuild"))))
        (multi '(:key "m" :title "Branches" :type multi-select :multiple t :free t
                 :options ((:label "main" :value "main") (:label "next" :value "next"))))
        (strict '(:key "s" :title "Mode" :type single-select :options ((:label "fast" :value "fast"))))
        (number '(:key "n" :title "Retries" :type integer :free t))
        (boolean '(:key "b" :title "Push it" :type boolean
                   :options ((:label "Yes" :value t) (:label "No" :value :false)))))
    (should (equal (agent-workspace--question-answer select "Restore (Recommended)")
                   '(:pick "restore" :labels ("Restore (Recommended)") :text nil)))
    (should (equal (agent-workspace--question-answer select " rebuild ")
                   '(:pick "rebuild" :labels ("Rebuild") :text nil)))
    (should (equal (agent-workspace--question-answer select "Neither")
                   '(:pick nil :labels nil :text "Neither")))
    (should (equal (agent-workspace--question-answer multi '("next" "main" "a branch of mine" "another"))
                   '(:pick ("next" "main") :labels ("next" "main") :text "a branch of mine, another")))
    (should (equal (agent-workspace--question-answer multi "next")
                   '(:pick ("next") :labels ("next") :text nil)))
    (should (equal (plist-get (agent-workspace--question-answer number "3") :pick) 3))
    (should (equal (plist-get (agent-workspace--question-answer number 4) :pick) 4))
    (should (equal (plist-get (agent-workspace--question-answer boolean "No") :pick) :false))
    (should (equal (plist-get (agent-workspace--question-answer boolean t) :pick) t))
    (should (string-search "No answer to \"Next\""
                           (cadr (should-error (agent-workspace--question-answer select " ") :type 'user-error))))
    (should-error (agent-workspace--question-answer select nil) :type 'user-error)
    (should-error (agent-workspace--question-answer multi '("" " ")) :type 'user-error)
    (should (string-search "takes one answer, not 2"
                           (cadr (should-error (agent-workspace--question-answer select '("Rebuild" "Neither"))
                                               :type 'user-error))))
    (should (string-search "has no option slow (fast)"
                           (cadr (should-error (agent-workspace--question-answer strict "slow") :type 'user-error))))
    (should (string-search "takes a number, not three"
                           (cadr (should-error (agent-workspace--question-answer number "three") :type 'user-error))))
    (should-error (agent-workspace--question-answer boolean "Maybe") :type 'user-error)))

(ert-deftest agent-workspace-hands/several-questions-in-its-session-answered-at-once ()
  "sam asks two questions in its session (Claude Code's AskUserQuestion of
two): read, each with its options (the one recommended marked, the
multi-select said) and its free answer; answered at once, your own words
for the first (its pick, Restore at first, cleared), two options and
your words for the second, submitted, said in the room (doom-pbk.235:
\"Go to it\" only).  A question left unanswered, a blank answer, two to
a question of one, an answer to no question, a hand no longer the one
named, no hand: a user error, nothing sent."
  (agent-workspace-test-hands--asking "session-questions"
    (should-not (agent-workspace-hand-questions sam))
    (should-not (agent-workspace-hand-key sam))
    (should (string-search "sam asks no questions (no hand raised)"
                           (cadr (should-error (agent-workspace-hand-answer-questions sam '(("question_0" . "Rebuild")))
                                               :type 'user-error))))
    (agent-workspace-send sam "ask two" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state sam) 'hand))))
    (should (equal (mapcar #'car (agent-workspace-hand-options sam)) '("Go to it")))
    (let ((questions (agent-workspace-hand-questions sam))
          (key (agent-workspace-hand-key sam)))
      (should (equal key (agent-workspace--ask-key (agent-workspace-agent-ask sam))))
      (should (equal (mapcar (lambda (question)
                               (mapcar (lambda (property) (plist-get question property))
                                       '(:key :title :question :type :multiple :free)))
                             questions)
                     '(("question_0" "Next" "Restore or rebuild?" single-select nil t)
                       ("question_1" "Branches" "Which branches?" multi-select t t))))
      (should (equal (mapcar (lambda (option)
                               (list (plist-get option :label) (plist-get option :value) (plist-get option :recommended)))
                             (plist-get (cadr questions) :options))
                     '(("main (Recommended)" "main (Recommended)" t) ("next" "next" nil))))
      (dolist (answers '((("question_0" . "Rebuild"))
                         (("question_0" . "Rebuild") ("question_1" . " "))
                         (("question_0" "Restore" "Rebuild") ("question_1" . "next"))
                         (("question_0" . "Rebuild") ("question_1" . "next") ("question_9" . "x"))))
        (should-error (agent-workspace-hand-answer-questions sam answers key) :type 'user-error))
      (should (string-search "sam no longer asks that"
                             (cadr (should-error (agent-workspace-hand-answer-questions
                                                  sam '(("question_0" . "Rebuild") ("question_1" . "next"))
                                                  "another hand's")
                                                 :type 'user-error))))
      (should (eq (agent-workspace-agent-state sam) 'hand))
      (should-not (agent-workspace-test-hands--answers "sam"))
      (agent-workspace-hand-answer-questions
       sam '(("question_0" . "Neither: rebase it first") ("question_1" "next" "main (Recommended)" "mine"))
       key))
    (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
    (should (equal (agent-workspace-test-hands--answers "sam")
                   '((:action "accept" :content (:question_0_custom "Neither: rebase it first"
                                                 :question_1 ("next" "main (Recommended)")
                                                 :question_1_custom "mine")))))
    (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state sam) '(done desk)))))
    (should (string-search "→ Next: Neither: rebase it first; Branches: next, main (Recommended), mine (you)"
                           (agent-workspace-test-hands--feed project)))))

(ert-deftest agent-workspace-hands/several-questions-asked-as-a-permission ()
  "ada asks two questions as a permission (Qwen Code's): read, keyed by
their index, as their answers are; answered at once, its Submit pressed
with both in the response's answers (a multi-select's picks joined),
said in the room.  One left unanswered: a user error, nothing sent."
  (let ((agent-workspace-kinds (cons (append (assq 'mock agent-workspace-kinds) '(:question-permission answers))
                                     agent-workspace-kinds)))
    (agent-workspace-test-hands "permission-questions"
      (agent-workspace-send ada "question permission two" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
      (should (equal (agent-workspace-state-text ada) "asks: 2 questions"))
      (should (equal (mapcar #'car (agent-workspace-hand-options ada)) '("Go to it")))
      (should-not (agent-workspace-hand-takes-text-p ada))
      (let ((questions (agent-workspace-hand-questions ada)))
        (should (equal (mapcar (lambda (question)
                                 (mapcar (lambda (property) (plist-get question property))
                                         '(:key :title :question :type :multiple :free)))
                               questions)
                       '(("0" "Next" "Restore or rebuild?" single-select nil t)
                         ("1" "Branches" "Which branches?" multi-select t t))))
        (should (equal (mapcar (lambda (option) (list (plist-get option :label) (plist-get option :description)))
                               (plist-get (car questions) :options))
                       '(("Restore" "From the backup") ("Rebuild" "From scratch"))))
        (should (equal (mapcar (lambda (option) (plist-get option :recommended)) (plist-get (cadr questions) :options))
                       '(t nil))))
      (should-error (agent-workspace-hand-answer-questions ada '(("0" . "Rebuild"))) :type 'user-error)
      (should (eq (agent-workspace-agent-state ada) 'hand))
      (agent-workspace-hand-answer-questions ada '(("0" . "Rebuild") ("1" "main (Recommended)" "next"))
                                             (agent-workspace-hand-key ada))
      (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--permission-results "ada"))))
      (let ((results (agent-workspace-test-hands--permission-results "ada")))
        (should (= (length results) 1))
        (should (equal (plist-get (car results) :outcome) '(:outcome "selected" :optionId "proceed_once")))
        (should (equal (plist-get (car results) :answers) '(:0 "Rebuild" :1 "main (Recommended), next"))))
      (should (agent-workspace-test-hands--wait
               (lambda () (string-search "→ Next: Rebuild; Branches: main (Recommended), next (you)"
                                         (agent-workspace-test-hands--feed project)))))
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk))))))))

(ert-deftest agent-workspace-hands/a-hand-s-questions-declined ()
  "sam's two questions in its session declined: its form's Decline, no
answer sent; ada's two asked as a permission (Qwen Code's): its Cancel
pressed; each said in the room.  No questions asked, or a hand no
longer the one named: a user error, nothing sent."
  (let ((agent-workspace-kinds (cons (append (assq 'mock agent-workspace-kinds) '(:question-permission answers))
                                     agent-workspace-kinds)))
    (agent-workspace-test-hands--asking "declined"
      (should (string-search "sam asks no questions (no hand raised)"
                             (cadr (should-error (agent-workspace-hand-decline-questions sam) :type 'user-error))))
      (agent-workspace-send sam "ask two" :submit t)
      (agent-workspace-send ada "question permission two" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (and (eq (agent-workspace-agent-state sam) 'hand)
                                                               (eq (agent-workspace-agent-state ada) 'hand)))))
      (should-error (agent-workspace-hand-decline-questions sam "another hand's") :type 'user-error)
      (should (eq (agent-workspace-agent-state sam) 'hand))
      (should-not (agent-workspace-test-hands--answers "sam"))
      (agent-workspace-hand-decline-questions sam (agent-workspace-hand-key sam))
      (agent-workspace-hand-decline-questions ada (agent-workspace-hand-key ada))
      (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--answers "sam"))))
      (should (equal (agent-workspace-test-hands--answers "sam") '((:action "decline"))))
      (should (agent-workspace-test-hands--wait (lambda () (agent-workspace-test-hands--permission-results "ada"))))
      (should (equal (plist-get (car (agent-workspace-test-hands--permission-results "ada")) :outcome)
                     '(:outcome "selected" :optionId "cancel")))
      (should (agent-workspace-test-hands--wait (lambda () (and (memq (agent-workspace-agent-state sam) '(done desk))
                                                               (memq (agent-workspace-agent-state ada) '(done desk))))))
      (should (= (with-temp-buffer
                   (insert (agent-workspace-test-hands--feed project))
                   (how-many "→ declined (you)" (point-min)))
                 2)))))

;; ====== IN A TURN IT STARTS BY ITSELF ======

(defmacro agent-workspace-test-hands--model-results (&rest body)
  "BODY with the stand-in's kind (mock) knowing its model's result.
As claude-agent-acp names it (its :turn-end-meta): a turn it starts by
itself over at it, not once quiet."
  (declare (indent 0))
  `(let ((agent-workspace-kinds (cons (append (assq 'mock agent-workspace-kinds) '(:turn-end-meta _claude/origin))
                                      agent-workspace-kinds)))
     ,@body))

(ert-deftest agent-workspace-hands/a-question-asked-in-a-turn-it-started ()
  "Woken by a background task (the stand-in's \"background\"), it asks a
question on its canvas in that turn: at the turn's end (its model's
result) its hand is raised for it, as at a prompt's answer; its reply in
the room (doom-pbk.143: done, nothing said)."
  (agent-workspace-test-hands--model-results
    (agent-workspace-test-hands "self-asked"
      (agent-workspace-send ada "background" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'working)) 10))
      (let ((agent-ui-display-function #'ignore))
        (agent-ui-show '(:id "q1" :type "choice" :question "Merge it?" :options ("Merge" "Wait"))
                       :canvas (agent-ui-session-name (agent-workspace-agent-buffer ada))))
      (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand)) 10))
      (should (equal (plist-get (agent-workspace-agent-ask ada) :id) "q1"))
      (should (equal (mapcar #'car (agent-workspace-hand-options ada)) '("Merge" "Wait")))
      (should-not (gethash ada agent-workspace--self-turns))
      (should (agent-workspace-test-hands--wait (lambda () (string-search "the suite passed" (agent-workspace-test-hands--feed project))) 5)))))

(ert-deftest agent-workspace-hands/its-canvas-question-through-a-turn-it-started ()
  "Its hand raised for a question on its canvas, then woken by a background
task: the hand stays raised through that turn and after it (its answer is
a prompt), its options still there; answered, it works."
  (agent-workspace-test-hands--model-results
    (agent-workspace-test-hands "self-hand"
      (agent-workspace-send ada "background" :submit t)
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk)))))
      (agent-workspace-test-hands--canvas-question ada)
      (should (eq (agent-workspace-agent-state ada) 'hand))
      (should (agent-workspace-test-hands--wait (lambda () (gethash ada agent-workspace--self-turns)) 10))
      (should (eq (agent-workspace-agent-state ada) 'hand))
      (should (agent-workspace-test-hands--wait (lambda () (not (gethash ada agent-workspace--self-turns))) 10))
      (should (eq (agent-workspace-agent-state ada) 'hand))
      (should (equal (plist-get (agent-workspace-agent-ask ada) :id) "q1"))
      (should (equal (mapcar #'car (agent-workspace-hand-options ada)) '("Restore" "Rebuild")))
      (agent-workspace-test-hands--press project "Rebuild")
      (should (agent-workspace-test-hands--wait (lambda () (member "Answer to choice q1 (Restore or rebuild?): Rebuild"
                                                                   (agent-workspace-test-hands--prompts "ada")))))
      (should (agent-workspace-test-hands--wait (lambda () (memq (agent-workspace-agent-state ada) '(done desk))))))))

(ert-deftest agent-workspace-hands/a-click-leaves-no-region ()
  "A click on a hand's button in the feed, the mark left active there by its
press (as Emacs's `mouse-drag-region' and Evil's leave it): the region
dropped, then its answer given.  RET leaves a region alone; so does a
click on the button in a header line, whose press leaves no mark."
  (agent-workspace-test-hands "click"
    (agent-workspace-send ada "permission please" :submit t)
    (should (agent-workspace-test-hands--wait (lambda () (eq (agent-workspace-agent-state ada) 'hand))))
    (let ((label (car (car (agent-workspace-hand-options ada))))
          (answer (symbol-function 'agent-workspace-hand-answer))
          (transient-mark-mode t)
          (agent-workspace--activity-pane-shown t)
          (active nil))
      ;; A wait gives the batch frame its own size back.
      (agent-workspace-test-frame-size 220 40)
      (agent-workspace-layout (agent-workspace--app project))
      (agent-workspace--activity-pane-open (agent-workspace--app project))
      (with-selected-window (get-buffer-window (agent-workspace--room-buffer project))
        (cl-letf (((symbol-function 'agent-workspace-hand-answer)
                   (lambda (&rest _) (push mark-active active))))
          (goto-char (point-min))
          (search-forward (concat "[" label "]"))
          (goto-char (1+ (match-beginning 0)))
          (let ((map (get-text-property (point) 'keymap))
                (click (vector (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0)))))
            (push-mark (point) t t)
            (call-interactively (lookup-key map (kbd "RET")))
            (call-interactively (lookup-key map [header-line mouse-1]))
            (should (equal active '(t t)))
            (should (region-active-p))
            (call-interactively (lookup-key map [mouse-1]) nil click)
            (should (equal active '(nil t t)))
            (should-not mark-active)
            ;; For real: the feed drawn again, the button gone.
            (push-mark (point) t t)
            (fset 'agent-workspace-hand-answer answer)
            (call-interactively (lookup-key map [mouse-1]) nil click)
            (should-not mark-active))))
      (should (agent-workspace-test-hands--wait
               (lambda () (string-search (format "→ %s (you)" label) (agent-workspace-test-hands--feed project)))))
      (with-current-buffer (agent-workspace--room-buffer project)
        (should-not mark-active)))))

(provide 'agent-workspace-hands-tests)

;;; agent-workspace-hands-tests.el ends here
