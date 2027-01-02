;;; agent-workspace-flow-pane-tests.el --- Tests for Agent workspace: the flow's bar and pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-pane.el: the project's flows on its stage.  Its line
;; (moving, waiting for you, sent back, queued, blocked), its figures the
;; pane's rows, each issue counted once; its graph, six flows from files
;; (fixtures/flows/) with their arrows, a workflow's jobs from its own
;; file; what waits for you first, the flow folded or not; the issues in no
;; flow; the histories read in the background, a few at once, again only
;; once changed; only the changed parts drawn, the cursor kept; its bar
;; after the pulse's, only with flows; the graph's chart in a graphical
;; frame, 48% as high as the pane, zoomed; its keys (RET, a click,
;; TAB, j/k, gr); the reader opened at its Flow section.

;;; Code:

(require 'agent-workspace-test-helper)
(require 'agent-ui-viewport)

;; ====== HELPERS ======

(defconst agent-workspace-test-flow-pane--fixtures (expand-file-name "fixtures/" agent-workspace-test-dir)
  "The tests' files.")

(defun agent-workspace-test-flow-pane--ago (minutes)
  "MINUTES ago, as bd writes a time."
  (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- (float-time) (* 60 minutes)) t))

(defun agent-workspace-test-flow-pane--issue (id status labels &rest fields)
  "ID as bd lists it: STATUS and LABELS (words in a string), FIELDS more.
Created 3 hours ago."
  (append (cl-loop for (key value) on fields by #'cddr collect (cons key value))
          `((id . ,id) (title . ,(concat "Title of " id)) (status . ,status) (labels . ,(split-string labels))
            (issue_type . "task") (priority . 2) (created_at . ,(agent-workspace-test-flow-pane--ago 180))
            (updated_at . ,(agent-workspace-test-flow-pane--ago 1)))))

(defun agent-workspace-test-flow-pane--history (&rest changes)
  "CHANGES as bd's history, the newest first: (MINUTES-AGO ACTOR WHAT...) each.
WHAT: created, claimed, given (open, nobody's), \"+LABEL\" or \"-LABEL\"."
  (let (events)
    (pcase-dolist (`(,minutes ,actor . ,whats) changes)
      (dolist (what whats)
        (push `((actor . ,actor) (created_at . ,(agent-workspace-test-flow-pane--ago minutes))
                ,@(pcase what
                    ('created '((event_type . "created") (new_value . "")))
                    ('claimed `((event_type . "claimed")
                                (new_value . ,(format "{\"assignee\":%S,\"status\":\"in_progress\"}" actor))))
                    ('given '((event_type . "status_changed") (new_value . "{\"assignee\":\"\",\"status\":\"open\"}")))
                    ((pred (string-prefix-p "+"))
                     `((event_type . "label_added") (comment . ,(concat "Added label: " (substring what 1)))))
                    (_ `((event_type . "label_removed") (comment . ,(concat "Removed label: " (substring what 1)))))))
              events)))
    events))

(defun agent-workspace-test-flow-pane--issues ()
  "Seven issues, as bd lists them: five in a flow, two in none.
p-1 moving at ticket's build, p-2 sent back there, p-3 and p-4 waiting for
you (ticket's approve, workspace-change's decide), p-5 queued at verify."
  (list (agent-workspace-test-flow-pane--issue "p-1" "in_progress" "flow:ticket build" 'assignee "ken")
        (agent-workspace-test-flow-pane--issue "p-2" "open" "flow:ticket build")
        (agent-workspace-test-flow-pane--issue "p-3" "in_progress" "flow:ticket review step:approve" 'assignee "rex")
        (agent-workspace-test-flow-pane--issue "p-4" "open" "flow:workspace-change step:decide")
        (agent-workspace-test-flow-pane--issue "p-5" "open" "flow:verify test")
        (agent-workspace-test-flow-pane--issue "p-6" "open" "build")
        (agent-workspace-test-flow-pane--issue "p-7" "open" "flow:nope")))

(defun agent-workspace-test-flow-pane--histories ()
  "Their histories: an issue's id to bd's events."
  (list (cons "p-1" (agent-workspace-test-flow-pane--history
                     '(180 "sam" created "+flow:ticket" "+build") '(40 "ken" claimed)))
        (cons "p-2" (agent-workspace-test-flow-pane--history
                     '(180 "sam" created "+flow:ticket" "+build") '(170 "ken" claimed)
                     '(120 "ken" given "+review" "-build") '(110 "rex" claimed)
                     '(100 "rex" "+step:approve") '(30 "sam" given "+build" "-review" "-step:approve")))
        (cons "p-3" (agent-workspace-test-flow-pane--history
                     '(180 "sam" created "+flow:ticket" "+build") '(170 "ken" claimed)
                     '(130 "ken" given "+review" "-build") '(120 "rex" claimed) '(60 "rex" "+step:approve")))
        (cons "p-4" (agent-workspace-test-flow-pane--history
                     '(180 "sam" created "+flow:workspace-change" "+build") '(170 "ken" claimed)
                     '(150 "ken" given "+review" "-build") '(120 "rex" given "-review" "+step:decide")))
        (cons "p-5" (agent-workspace-test-flow-pane--history '(20 "sam" created "+flow:verify" "+test")))))

(defmacro agent-workspace-test-flow-pane (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, the pulse on.
Its flows `flows', set to other ones by a test; no app or crew before or
after; agents' sessions plain buffers (no agent runs), none looping: a
test alone claims its issues, with bd too.  bd not run: its
issues given by `agent-workspace-test-flow-pane--fetched', a history's
command recorded in `asked' ((ID . CALLBACK) each, the latest first), and
answered from `histories' at once, unless `held'."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (file-name-as-directory
                      (file-truename (agent-workspace-test-tmp-file ,(concat "awfp/" name "/")))))
            (default-directory project)
            (flows agent-workspace-test-flows--data)
            (histories (agent-workspace-test-flow-pane--histories))
            (asked nil) (held nil)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--flow-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--flow-pane-folded (make-hash-table :test #'equal))
            (agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace-loop nil)
            (agent-workspace-pulse t)
            (agent-workspace-minimap nil))
       (ignore held)
       (agent-workspace-test--call "git" "init" "-q" "-b" "main")
       (agent-workspace-test-git-user)
       (agent-workspace-test--call "git" "commit" "-q" "--allow-empty" "-m" "first")
       (agent-workspace-test-frame-size 160 40)
       (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) flows))
                 ((symbol-function 'agent-workspace--bd)
                  (lambda (_project args callback &rest _)
                    (when (equal (car args) "history")
                      (push (cons (cadr args) callback) asked)
                      (unless held
                        (funcall callback (alist-get (cadr args) histories nil nil #'equal))))
                    nil))
                 ((symbol-function 'agent-workspace--start)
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
                 ;; The pulse reads histories too: not in `asked'.
                 ((symbol-function 'agent-workspace--pulse-read) #'ignore)
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-flow-pane--crew ()
  "The crew: ken, a builder, and rex, a reviewer."
  (list (agent-workspace-create :role "builder" :name "ken")
        (agent-workspace-create :role "reviewer" :name "rex")))

(defun agent-workspace-test-flow-pane--fetched (project issues)
  "PROJECT's ISSUES (as bd lists them) fetched, the app told.
Ready, as bd has it: the open ones that wait for none of the others."
  (let* ((ids (mapcar (lambda (issue) (alist-get 'id issue)) issues))
         (ready (seq-filter (lambda (issue)
                              (and (equal (alist-get 'status issue) "open")
                                   (not (seq-some (lambda (dep) (and (equal (alist-get 'type dep) "blocks")
                                                                     (member (alist-get 'depends_on_id dep) ids)))
                                                  (alist-get 'dependencies issue)))))
                            issues)))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (setq agent-workspace--issues-prefix "p-"
            agent-workspace--issues-data (agent-workspace--issues-parse
                                          project (list :all issues :ready ready :done nil)))
      (agent-workspace--flow-pane-fetched-h project agent-workspace--issues-data))))

(defun agent-workspace-test-flow-pane--open (project &rest folded)
  "PROJECT's app shown, its issues fetched, its flow's pane open: its buffer.
FOLDED, what's folded in it."
  (let ((app (agent-workspace-open t)))
    (puthash project folded agent-workspace--flow-pane-folded)
    (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
    (agent-workspace--flow-pane-open app t)
    (agent-workspace--flow-pane-buffer project)))

(defun agent-workspace-test-flow-pane--stage ()
  "The stage's windows, top down: their buffers' names."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-flow-pane--part (pane key)
  "PANE's part KEY's text, or nil if it shows none."
  (with-current-buffer pane
    (when-let* ((start (text-property-any (point-min) (point-max) 'agent-workspace-flow-part key)))
      (buffer-substring-no-properties
       start (next-single-property-change start 'agent-workspace-flow-part nil (point-max))))))

(defun agent-workspace-test-flow-pane--first (pane)
  "PANE's first part's key, one blank line above it, or nil if there isn't."
  (with-current-buffer pane
    (save-excursion
      (goto-char (point-min))
      (when (and (looking-at-p "\n[^\n]") (not (get-text-property (point) 'agent-workspace-flow-part)))
        (get-text-property (1+ (point)) 'agent-workspace-flow-part)))))

(defun agent-workspace-test-flow-pane--rows (pane key)
  "The issues in PANE's part KEY's table, their short ids, in order."
  (let ((ids nil))
    (dolist (line (split-string (or (agent-workspace-test-flow-pane--part pane key) "") "\n"))
      (when (string-match "│ *\\([0-9]+\\) " line)
        (push (match-string 1 line) ids)))
    (nreverse ids)))

(defun agent-workspace-test-flow-pane--make-test (agent id status at)
  "AGENT's tool call ID, `make test', updated with STATUS, AT a time."
  (agent-workspace--stalls-tool-call
   agent `((:tool-call-id . ,id)
           (:tool-call . ((:kind . "execute") (:status . ,status) (:title . "make test")
                          (:raw-input . ((command . "make test"))))))
   at))

(defun agent-workspace-test-flow-pane--goto (pane key spot)
  "The cursor on SPOT in PANE's part KEY, its window selected."
  (select-window (get-buffer-window pane))
  (goto-char (text-property-any (point-min) (point-max) 'agent-workspace-flow-part key))
  (while (not (equal (get-text-property (point) 'agent-workspace-flow-spot) spot))
    (goto-char (next-single-property-change (point) 'agent-workspace-flow-spot))))

(defun agent-workspace-test-flow-pane--on (buffer key)
  "KEY typed in BUFFER, its window selected: its command run."
  (select-window (get-buffer-window buffer))
  (with-current-buffer buffer
    (call-interactively (key-binding (kbd key)))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-flow-pane/its-line ()
  "Folded, ▸, its icon and name, how many issues move, wait for you, are
sent back, are queued, are blocked, none of them left out; on its right the longest
wait for you, if it fits."
  (let* ((row (list :id "p-3" :title "Lexer" :job "approve" :since 0.0))
         (line (lambda (width &rest figures)
                 (string-trim-right
                  (substring-no-properties
                   (agent-workspace--flow-pane-line
                    (append figures '(:moving 0 :yours 0 :back 0 :queued 0 :blocked 0 :known t :now 7200.0))
                    width "p-" nil t))))))
    (should (string-match-p
             "\\`▸ ⇶  flow · 4 moving · 2 waiting · 1 sent back +◆ 3 waits for you at approve, 2h\\'"
             (funcall line 120 :moving 4 :yours 2 :back 1 :waiting (list row))))
    (should (string-suffix-p "flow · 4 moving · 2 waiting · 1 sent back"
                             (funcall line 60 :moving 4 :yours 2 :back 1 :waiting (list row))))
    (should (string-suffix-p "flow · 3 queued" (funcall line 120 :queued 3)))
    (should (string-suffix-p "flow · 3 queued · 2 blocked" (funcall line 120 :queued 3 :blocked 2)))
    (should (string-suffix-p "flow · 2 blocked" (funcall line 120 :blocked 2)))
    (should (string-suffix-p "flow · nothing moving" (funcall line 120)))
    ;; Not fetched yet.
    (should (string-suffix-p "flow · …" (funcall line 120 :known nil)))))

(ert-deftest agent-workspace-flow-pane/its-lines-errors-and-warnings ()
  "After the issues, how many errors and warnings the flows have, each in its
colour; information isn't counted."
  (let ((line (lambda (&rest levels)
                (string-trim-right
                 (agent-workspace--flow-pane-line
                  (list :moving 0 :yours 0 :back 0 :queued 3 :known t :now 0.0
                        :findings (mapcar (lambda (level) (list :level level)) levels))
                  120 "p-" nil t)))))
    (should (string-suffix-p "flow · 3 queued" (funcall line)))
    (should (string-suffix-p "flow · 3 queued" (funcall line 'info 'info)))
    (should (string-suffix-p "flow · 3 queued · 1 warning" (funcall line 'warning 'info)))
    (let ((both (funcall line 'error 'warning 'warning)))
      (should (string-suffix-p "flow · 3 queued · 1 error · 2 warnings" both))
      (should (memq 'error (ensure-list (get-text-property (string-search "1 error" both) 'face both)))))))

;; ====== ITS FIGURES ======

(ert-deftest agent-workspace-flow-pane/its-figures-are-its-rows ()
  "Each open issue counted once: in its flow's box, or in no flow.
The bar's figures those of the pane's rows; a closed issue in neither."
  (agent-workspace-test-flow-pane "figures"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project "ticket" "verify" "workspace-change"))
           (figures (agent-workspace--flow-pane-figures-of project))
           (rows (plist-get figures :rows)))
      (should (equal (mapcar (lambda (row) (list (plist-get row :id) (plist-get row :flow) (plist-get row :job)
                                                 (plist-get row :kind) (plist-get row :agent)))
                             rows)
                     '(("p-1" "ticket" "build" moving "ken") ("p-2" "ticket" "build" back nil)
                       ("p-3" "ticket" "approve" yours "rex") ("p-5" "verify" "reproduce" queued nil)
                       ("p-4" "workspace-change" "decide" yours nil))))
      (should (equal (mapcar (lambda (key) (plist-get figures key)) '(:moving :yours :back :queued)) '(1 2 1 1)))
      (should (= (length rows) (+ 1 2 1 1)))
      (should (equal (mapcar (lambda (outside) (plist-get (car outside) :id)) (plist-get figures :outside))
                     '("p-6" "p-7")))
      ;; The line, and the pane.
      (should (string-search "flow · 1 moving · 2 waiting · 1 sent back · 1 queued"
                             (with-current-buffer pane (agent-workspace--flow-pane-header-line))))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'issues) '("1" "2" "3" "5" "4")))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'outside-list) '("6" "7")))
      ;; Its label names a flow there isn't: said.
      (should (string-match-p "7 .*nope" (agent-workspace-test-flow-pane--part pane 'outside-list)))
      (let ((graph (agent-workspace-test-flow-pane--part pane 'graph)))
        (dolist (box '("▸ ticket  3" "▸ verify  1" "▸ workspace-change  1"))
          (should (string-search box graph))))
      ;; Closed: in none.
      (agent-workspace-test-flow-pane--fetched
       project (seq-remove (lambda (issue) (member (alist-get 'id issue) '("p-1" "p-6")))
                           (agent-workspace-test-flow-pane--issues)))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'issues) '("2" "3" "5" "4")))
      (should (string-search "1 open issue in no flow" (agent-workspace-test-flow-pane--part pane 'outside))))))

(ert-deftest agent-workspace-flow-pane/blocked-counted-apart ()
  "Blocked at an agent's step, by bd's status or by another open issue: not
queued, nor sent back; the table names what blocks it, the graph has its
mark.  So is one labelled human, by bd's status, though the issue list has it
waiting for you.  One of yours by its status alone waits for you, by another
open issue it's blocked, an agent on it or not; one with an agent at its own
step still moves.  Unblocked, it's queued, or sent back, with the next fetch."
  (agent-workspace-test-flow-pane "blocked"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project))
           (needs (lambda (id) `(((type . "blocks") (depends_on_id . ,id)))))
           (issue #'agent-workspace-test-flow-pane--issue)
           (moving (funcall issue "p-1" "in_progress" "flow:ticket build"
                            'assignee "ken" 'dependencies (funcall needs "p-6")))
           (kinds (lambda ()
                    (mapcar (lambda (row) (list (plist-get row :id) (plist-get row :kind)))
                            (plist-get (agent-workspace--flow-pane-figures-of project) :rows))))
           (line (lambda () (with-current-buffer pane (agent-workspace--flow-pane-header-line))))
           (part (lambda (key) (agent-workspace-test-flow-pane--part pane key))))
      (agent-workspace-test-flow-pane--fetched
       project (list moving
                     (funcall issue "p-2" "blocked" "flow:ticket build")
                     (funcall issue "p-3" "blocked" "flow:ticket review step:approve" 'assignee "rex")
                     (funcall issue "p-4" "open" "flow:workspace-change step:decide"
                              'dependencies (funcall needs "p-6"))
                     (funcall issue "p-5" "open" "flow:verify test" 'dependencies (funcall needs "p-6"))
                     (funcall issue "p-6" "open" "build")
                     (funcall issue "p-7" "in_progress" "flow:workspace-change step:decide"
                              'assignee "rex" 'dependencies (funcall needs "p-6"))
                     (funcall issue "p-8" "blocked" "flow:ticket build human")))
      (should (equal (sort (funcall kinds) (lambda (a b) (string< (car a) (car b))))
                     '(("p-1" moving) ("p-2" blocked) ("p-3" yours) ("p-4" blocked) ("p-5" blocked) ("p-7" blocked)
                       ("p-8" blocked))))
      (should (string-search "flow · 1 moving · 1 waiting · 5 blocked" (funcall line)))
      (should-not (string-search "queued" (funcall line)))
      (should (memq 'shadow (ensure-list (get-text-property (string-search "5 blocked" (funcall line))
                                                            'face (funcall line)))))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'waiting) '("3")))
      (should (string-match-p "│ *4 .* blocked by 6 .*Title of p-4" (funcall part 'issues)))
      (should (string-match-p "│ *2 .* blocked  .*Title of p-2" (funcall part 'issues)))
      (should (string-match-p "│ *8 .* blocked  .*Title of p-8" (funcall part 'issues)))
      (should (string-match-p "│ *5 .* blocked by 6 .*Title of p-5" (funcall part 'issues)))
      (should (string-match-p "│ *3 .* waits for you .*Title of p-3" (funcall part 'issues)))
      (should (string-search "⊘ 2 · " (funcall part 'graph)))
      (should (string-search "⊘ 5 · " (funcall part 'graph)))
      (should (string-search "● 1 · ken" (funcall part 'graph)))
      ;; p-2 opened again; p-6, which p-4 and p-5 waited for, closed.
      (agent-workspace-test-flow-pane--fetched
       project (list moving
                     (funcall issue "p-2" "open" "flow:ticket build")
                     (funcall issue "p-4" "open" "flow:workspace-change step:decide"
                              'dependencies (funcall needs "p-6"))
                     (funcall issue "p-5" "open" "flow:verify test" 'dependencies (funcall needs "p-6"))))
      (should (equal (funcall kinds) '(("p-1" moving) ("p-2" back) ("p-5" queued) ("p-4" yours))))
      (should (string-search "flow · 1 moving · 1 waiting · 1 sent back · 1 queued" (funcall line)))
      (should-not (string-search "blocked" (funcall line)))
      (should (string-search "○ 5 · " (funcall part 'graph))))))

;; ====== THE ISSUE LIST'S THAT WAIT FOR YOU ======

(defun agent-workspace-test-flow-pane--yours (project)
  "PROJECT's issue list's lines under WAITING FOR YOU, spaces squeezed.
Its groups' headings and its issues' rows."
  (with-current-buffer (agent-workspace--issues-buffer project)
    (save-excursion
      (when (agent-workspace--issues-goto-section 'yours)
        (cl-loop while (and (= (forward-line 1) 0) (not (eolp)))
                 collect (string-join (split-string (buffer-substring-no-properties (point) (line-end-position)))
                                      " "))))))

(defun agent-workspace-test-flow-pane--listed (project issues)
  "PROJECT's ISSUES fetched, its list drawn once their histories are in."
  (agent-workspace-test-flow-pane--fetched project issues)
  (agent-workspace--issues-redraw project)
  (agent-workspace--issues-yours-look (agent-workspace--issues-buffer project))
  (agent-workspace-test-flow-pane--yours project))

(ert-deftest agent-workspace-flow-pane/the-list-s-that-wait-for-you ()
  "By the step they're at, to do last; in each the most recent first, each its
time there, the time the pane has; one labelled human, since it got the label
the last time, else since it was created; at a step of yours too, the step's."
  (agent-workspace-test-flow-pane "list-yours"
    (agent-workspace-test-flow-pane--crew)
    (let ((issue #'agent-workspace-test-flow-pane--issue)
          (history #'agent-workspace-test-flow-pane--history))
      (agent-workspace-open t)
      (setq histories
            (append (list (cons "h-1" (funcall history '(180 "sam" created) '(170 "sam" "+human")
                                               '(160 "sam" "-human") '(20 "sam" "+human")))
                          (cons "h-2" nil)
                          (cons "h-3" (funcall history '(180 "sam" created "+flow:ticket" "+step:approve")
                                               '(5 "sam" "+human"))))
                    histories))
      (should (equal (agent-workspace-test-flow-pane--listed
                      project (list (funcall issue "p-3" "blocked" "flow:ticket review step:approve")
                                    (funcall issue "h-1" "open" "human")
                                    (funcall issue "p-4" "blocked" "flow:workspace-change step:decide")
                                    (funcall issue "h-2" "open" "human" 'created_at
                                             (agent-workspace-test-flow-pane--ago (* 50 60)))
                                    (funcall issue "h-3" "blocked" "flow:ticket step:approve human")))
                     '("approve 2" "t p-3 Title of p-3 1h" "t h-3 Title of h-3 3h"
                       "decide 1" "t p-4 Title of p-4 2h"
                       "to do 2" "t h-1 Title of h-1 20m" "t h-2 Title of h-2 2d")))
      ;; The pane's own, at a step: as long, the longest first.
      (should (equal (mapcar (lambda (row) (plist-get row :id))
                             (plist-get (agent-workspace--flow-pane-figures-of project) :waiting))
                     '("h-3" "p-4" "p-3"))))))

(defun agent-workspace-test-flow-pane--urgent ()
  "Issues that wait for you at open and to do, of two epics and of none."
  (let ((issue #'agent-workspace-test-flow-pane--issue)
        (open "flow:ticket step:open"))
    (list (funcall issue "e-1" "open" "" 'issue_type "epic" 'title "Lexer: its faults")
          (funcall issue "e-2" "open" "" 'issue_type "epic" 'title "The parser")
          (funcall issue "a-1" "blocked" open 'parent "e-1" 'priority 3)
          (funcall issue "a-2" "blocked" open 'parent "e-1")
          (funcall issue "a-3" "blocked" open 'parent "e-1" 'priority 1)
          (funcall issue "a-4" "blocked" open 'parent "e-1")
          (funcall issue "b-1" "blocked" open 'parent "e-2")
          (funcall issue "n-1" "blocked" open 'priority 0)
          (funcall issue "n-2" "blocked" open)
          (funcall issue "h-1" "open" "human" 'parent "e-1")
          (funcall issue "h-2" "open" "human"))))

(defun agent-workspace-test-flow-pane--urgent-histories ()
  "When each of `agent-workspace-test-flow-pane--urgent' came to wait."
  (append
   (cl-loop for (id . minutes) in '(("a-1" . 1) ("a-2" . 50) ("a-3" . 120) ("a-4" . 20) ("b-1" . 5)
                                    ("n-1" . 60) ("n-2" . 2))
            collect (cons id (agent-workspace-test-flow-pane--history
                              `(,minutes "sam" created "+flow:ticket" "+step:open"))))
   (cl-loop for (id . minutes) in '(("h-1" . 9) ("h-2" . 3))
            collect (cons id (agent-workspace-test-flow-pane--history `(,minutes "sam" created "+human"))))))

(ert-deftest agent-workspace-flow-pane/the-list-s-by-epic-the-most-urgent-first ()
  "Each group by epic, under their headings with their counts; in an epic by
priority, then the most recent first; the epics by their first issue, no epic
too, first or last.  P0 and P1 before the time, no other priority.  A group
with no epic: no such headings."
  (agent-workspace-test-flow-pane "list-urgent"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-open t)
    (setq histories (agent-workspace-test-flow-pane--urgent-histories))
    (let ((issues (agent-workspace-test-flow-pane--urgent)))
      (should (equal (agent-workspace-test-flow-pane--listed project issues)
                     '("open 7"
                       "no epic 2" "t n-1 Title of n-1 P0 1h" "t n-2 Title of n-2 2m"
                       "e e-1 Lexer: its faults 4" "t a-3 Title of a-3 P1 2h" "t a-4 Title of a-4 20m"
                       "t a-2 Title of a-2 50m" "t a-1 Title of a-1 1m"
                       "e e-2 The parser 1" "t b-1 Title of b-1 5m"
                       "to do 2"
                       "no epic 1" "t h-2 Title of h-2 3m"
                       "e e-1 Lexer: its faults 1" "t h-1 Title of h-1 9m")))
      ;; As urgent: the epic of the newest first, no epic last if it's the oldest.
      (should (equal (agent-workspace-test-flow-pane--listed
                      project (cons (agent-workspace-test-flow-pane--issue "n-1" "blocked" "flow:ticket step:open")
                                    (seq-filter (lambda (issue) (member (alist-get 'id issue) '("e-1" "e-2" "a-4" "b-1")))
                                                issues)))
                     '("open 3" "e e-2 The parser 1" "t b-1 Title of b-1 5m"
                       "e e-1 Lexer: its faults 1" "t a-4 Title of a-4 20m"
                       "no epic 1" "t n-1 Title of n-1 1h")))
      (should (equal (agent-workspace-test-flow-pane--listed
                      project (seq-filter (lambda (issue) (member (alist-get 'id issue) '("n-1" "n-2" "h-2"))) issues))
                     '("open 2" "t n-1 Title of n-1 P0 1h" "t n-2 Title of n-2 2m"
                       "to do 1" "t h-2 Title of h-2 3m"))))))

(ert-deftest agent-workspace-flow-pane/the-list-s-urgent-ones-not-known-since-when ()
  "Their histories not read yet: by priority all the same, … after P0 or P1."
  (agent-workspace-test-flow-pane "list-urgent-held"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-open t)
    (setq held t)
    (should (equal (agent-workspace-test-flow-pane--listed project (agent-workspace-test-flow-pane--urgent))
                   '("open 7"
                     "no epic 2" "t n-1 Title of n-1 P0 …" "t n-2 Title of n-2 …"
                     "e e-1 Lexer: its faults 4" "t a-3 Title of a-3 P1 …" "t a-2 Title of a-2 …"
                     "t a-4 Title of a-4 …" "t a-1 Title of a-1 …"
                     "e e-2 The parser 1" "t b-1 Title of b-1 …"
                     "to do 2"
                     "e e-1 Lexer: its faults 1" "t h-1 Title of h-1 …"
                     "no epic 1" "t h-2 Title of h-2 …")))))

(ert-deftest agent-workspace-flow-pane/the-list-s-urgent-one-as-drawn ()
  "P0 and P1 in the other lists' colours, the time in its own; 2 columns
further in under an epic's heading; a long title wrapped clear of both."
  (agent-workspace-test-flow-pane "list-urgent-drawn"
    (cl-flet ((rows (priority)
                (agent-workspace--issue-lines
                 project (list :id "p-1" :title "A title long enough to need two rows" :type "task" :status 'yours
                               :priority priority :waited "12m")
                 40 2)))
      (pcase-dolist (`(,priority ,label ,face) '((0 "P0" error) (1 "P1" warning)))
        (let ((row (car (rows priority))))
          (should (string-prefix-p "    t p-1 A title long enough " row))
          (should (string-match (concat "[^ ] +" label " 12m *\\'") row))
          (should (eq (get-text-property (string-search label row) 'face row) face))
          (should (eq (get-text-property (string-search "12m" row) 'face row) 'shadow))))
      (should (equal (mapcar (lambda (line) (string-trim (substring-no-properties line))) (cdr (rows 0)))
                     '("to need two rows")))
      (should-not (string-search "P2" (car (rows 2)))))))

(ert-deftest agent-workspace-flow-pane/the-list-s-epics-headings ()
  "An epic's heading under two states: drawn again, the cursor stays on the
one it was on; j and k go over them; RET, and a click on its id, read the
epic."
  (agent-workspace-test-flow-pane "list-headings"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-open t)
    (setq histories (agent-workspace-test-flow-pane--urgent-histories))
    (agent-workspace-test-flow-pane--listed project (agent-workspace-test-flow-pane--urgent))
    (with-current-buffer (agent-workspace--issues-buffer project)
      (let ((window (get-buffer-window (current-buffer) t))
            (lines nil) (read nil))
        (goto-char (point-min))
        (while (not (eobp))
          (when (equal (plist-get (get-text-property (point) 'agent-workspace-epic) :id) "e-1")
            (push (line-number-at-pos) lines))
          (forward-line 1))
        (should (= (length lines) 2))
        (cl-letf (((symbol-function 'agent-workspace--reader-show) (lambda (_ id &rest _) (push id read))))
          (dolist (line lines)
            (goto-char (point-min))
            (forward-line (1- line))
            (set-window-point window (point))
            (agent-workspace--issues-redraw project)
            (should (= (line-number-at-pos) line))
            (agent-workspace-issue-open)
            (search-forward "e-1")
            (agent-workspace--issues-follow (get-text-property (1- (point)) 'agent-workspace-issues-link))))
        (should (equal read '("e-1" "e-1" "e-1" "e-1")))
        (agent-workspace--issues-goto-id "n-2")
        (pcase-dolist (`(,step . ,id) '((1 . "a-3") (-1 . "n-2") (5 . "b-1") (1 . "h-2") (1 . "h-1")))
          (agent-workspace-issue-next step)
          (should (equal (plist-get (get-text-property (point) 'agent-workspace-issue) :id) id)))))))

(ert-deftest agent-workspace-flow-pane/the-list-s-groups-keep-their-places ()
  "Steps of the same name in two flows, one group; one whose time isn't known
yet last in its group, in its place once its history is read, the cursor kept
on its issue; the groups in the same order whatever waits, and for how long."
  (agent-workspace-test-flow-pane "list-groups"
    (setq flows (cons '("hotfix" :name "hotfix"
                        :jobs (("approve" :name "approve" :role "user" :outcomes (("approved" . end)))))
                      flows))
    (agent-workspace-test-flow-pane--crew)
    (let* ((issue #'agent-workspace-test-flow-pane--issue)
           (history #'agent-workspace-test-flow-pane--history)
           (a-1 (funcall issue "a-1" "blocked" "flow:ticket step:approve"))
           (a-2 (funcall issue "a-2" "blocked" "flow:hotfix step:approve"))
           (o-1 (funcall issue "o-1" "blocked" "flow:ticket step:open"))
           (h-1 (funcall issue "h-1" "open" "human"))
           (at (lambda () (with-current-buffer (agent-workspace--issues-buffer project)
                            (plist-get (get-text-property (point) 'agent-workspace-issue) :id)))))
      (agent-workspace-open t)
      (setq held t)
      (should (equal (agent-workspace-test-flow-pane--listed project (list h-1 o-1 a-1 a-2))
                     '("approve 2" "t a-1 Title of a-1 …" "t a-2 Title of a-2 …"
                       "open 1" "t o-1 Title of o-1 …" "to do 1" "t h-1 Title of h-1 …")))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (agent-workspace--issues-goto-id "a-1")
        (when-let* ((window (get-buffer-window nil t))) (set-window-point window (point))))
      ;; A few are read at once: each answered once it's asked for.
      (cl-flet ((read (id events)
                  (should (agent-workspace-test-wait-for (lambda () (assoc id asked))))
                  (funcall (cdr (assoc id asked)) events)))
        (read "h-1" (funcall history '(1 "sam" created "+human")))
        (read "o-1" (funcall history '(5 "sam" created "+flow:ticket" "+step:open")))
        (read "a-2" (funcall history '(120 "sam" created "+flow:hotfix" "+step:approve")))
        (should (agent-workspace-test-wait-for
                 (lambda () (equal (seq-take (agent-workspace-test-flow-pane--yours project) 3)
                                   '("approve 2" "t a-2 Title of a-2 2h" "t a-1 Title of a-1 …")))))
        (should (equal (funcall at) "a-1"))
        (read "a-1" (funcall history '(30 "sam" created "+flow:ticket" "+step:approve")))
        (should (agent-workspace-test-wait-for
                 (lambda () (equal (agent-workspace-test-flow-pane--yours project)
                                   '("approve 2" "t a-1 Title of a-1 30m" "t a-2 Title of a-2 2h"
                                     "open 1" "t o-1 Title of o-1 5m" "to do 1" "t h-1 Title of h-1 1m")))))
        (should (equal (funcall at) "a-1")))
      ;; One gone: its group's heading too, the others where they were.
      (should (equal (agent-workspace-test-flow-pane--listed project (list h-1 o-1))
                     '("open 1" "t o-1 Title of o-1 5m" "to do 1" "t h-1 Title of h-1 1m")))
      ;; Its step gone from the flows since they were fetched: listed still.
      (setq flows nil)
      (should (equal (mapcar #'car (agent-workspace--issues-yours project (agent-workspace-issues-data project)))
                     '("open" "to do"))))))

(ert-deftest agent-workspace-flow-pane/the-list-s-times-without-flows ()
  "In a project without flows, no bar of its flow's, the group to do alone: a
human issue's history read all the same, … till then, and the list drawn once
it's in, by itself;
drawn again as its time changes, not before.  No other issue's read."
  (agent-workspace-test-flow-pane "list-no-flows"
    (setq flows nil held t)
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-open t)
    (let ((issues (list (agent-workspace-test-flow-pane--issue "h-1" "open" "human")
                        (agent-workspace-test-flow-pane--issue "p-3" "blocked" "flow:ticket step:approve"))))
      (should (equal (agent-workspace-test-flow-pane--listed project issues) '("to do 1" "t h-1 Title of h-1 …")))
      (should (equal (mapcar #'car asked) '("h-1")))
      (funcall (cdar asked) (agent-workspace-test-flow-pane--history '(180 "sam" created) '(62 "sam" "+human")))
      (should (agent-workspace-test-wait-for
               (lambda () (equal (agent-workspace-test-flow-pane--yours project) '("to do 1" "t h-1 Title of h-1 1h")))))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (should (timerp agent-workspace--issues-yours-timer))
        (let ((draws 0) (redraw (symbol-function 'agent-workspace--issues-redraw)) (now (float-time)))
          (cl-letf (((symbol-function 'agent-workspace--issues-redraw)
                     (lambda (&rest args) (cl-incf draws) (apply redraw args))))
            (agent-workspace--issues-yours-look (current-buffer))
            (should (= draws 0))
            (should (timerp agent-workspace--issues-yours-timer))
            (cl-letf (((symbol-function 'float-time)
                       (let ((real (symbol-function 'float-time)))
                         (lambda (&optional time) (if time (funcall real time) (+ now 3600))))))
              (agent-workspace--issues-yours-look (current-buffer)))
            (should (= draws 1)))))
      (should (equal (agent-workspace-test-flow-pane--yours project) '("to do 1" "t h-1 Title of h-1 2h")))
      ;; None: no look to come.
      (should-not (agent-workspace-test-flow-pane--listed project (cdr issues)))
      (should-not (buffer-local-value 'agent-workspace--issues-yours-timer (agent-workspace--issues-buffer project))))))

;; ====== WAITING FOR YOU ======

(ert-deftest agent-workspace-flow-pane/what-waits-for-you-first ()
  "At the top, the longest first, with its flow, step and time, its flow's
box folded; gone from it once you act; nothing waiting, no list."
  (agent-workspace-test-flow-pane "waiting"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project "ticket"))
           (issues (agent-workspace-test-flow-pane--issues))
           (waiting (agent-workspace-test-flow-pane--part pane 'waiting)))
      (should (eq (agent-workspace-test-flow-pane--first pane) 'waiting))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'waiting) '("4" "3")))
      (should (string-match-p "4 .*workspace-change .*◆ decide .*2h .*Title of p-4" waiting))
      (should (string-match-p "3 .*ticket .*◆ approve .*1h .*Title of p-3" waiting))
      (should (string-search "▸ ticket  3" (agent-workspace-test-flow-pane--part pane 'graph)))
      ;; p-4 approved: the reviewer's now.
      (setf (alist-get "p-4" histories nil nil #'equal)
            (append (agent-workspace-test-flow-pane--history '(1 "sam" given "-step:decide" "+review" "+step:merge"))
                    (alist-get "p-4" histories nil nil #'equal)))
      (setf (nth 3 issues) (agent-workspace-test-flow-pane--issue
                            "p-4" "open" "flow:workspace-change review step:merge"
                            'updated_at (agent-workspace-test-flow-pane--ago 0)))
      (agent-workspace-test-flow-pane--fetched project issues)
      (should (equal (agent-workspace-test-flow-pane--rows pane 'waiting) '("3")))
      (should (equal (plist-get (car (last (plist-get (agent-workspace--flow-pane-figures-of project) :rows))) :job)
                     "merge"))
      ;; None: no list.
      (agent-workspace-test-flow-pane--fetched project (list (car issues)))
      (should-not (agent-workspace-test-flow-pane--part pane 'waiting)))))

(ert-deftest agent-workspace-flow-pane/a-blank-line-at-its-top ()
  "One above its first part, the graph or what waits for you: still one as
the list comes and goes, a box is folded and unfolded.  At its top, it
stays there; the cursor stays on its box; scrolled down, the cursor's row
stays where it was."
  (agent-workspace-test-flow-pane "blank"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace--flow-pane-open (agent-workspace-open t) t)
    (let* ((pane (agent-workspace--flow-pane-buffer project))
           (window (get-buffer-window pane))
           (issues (agent-workspace-test-flow-pane--issues)))
      (should (eq (agent-workspace-test-flow-pane--first pane) 'graph))
      (agent-workspace-test-flow-pane--fetched project issues)
      (should (eq (agent-workspace-test-flow-pane--first pane) 'waiting))
      (should (equal (list (window-start window) (window-point window)) '(1 1)))
      (agent-workspace-test-flow-pane--fetched project (list (car issues)))
      (should (eq (agent-workspace-test-flow-pane--first pane) 'graph))
      (should (equal (list (window-start window) (window-point window)) '(1 1)))
      (dotimes (_ 2)
        (agent-workspace-test-flow-pane--goto pane 'graph '(fold "ticket"))
        (set-window-start window 1 t)
        (agent-workspace-test-flow-pane--on pane "RET")
        (should (eq (agent-workspace-test-flow-pane--first pane) 'graph))
        (should (= (window-start window) 1))
        (should (equal (get-text-property (window-point window) 'agent-workspace-flow-spot) '(fold "ticket"))))
      (agent-workspace-test-flow-pane--fetched project issues)
      (agent-workspace-test-flow-pane--goto pane 'issues '(issue "p-5"))
      (set-window-start window (save-excursion (forward-line -3) (point)) t)
      (agent-workspace-test-flow-pane--fetched project (seq-remove (lambda (issue) (equal (alist-get 'id issue) "p-4")) issues))
      (should (equal (get-text-property (window-point window) 'agent-workspace-flow-spot) '(issue "p-5")))
      (should (= (count-lines (window-start window) (pos-bol)) 3)))))

;; ====== ITS GRAPH ======

(ert-deftest agent-workspace-flow-pane/six-flows-from-their-files ()
  "Six flows read from files: a box each, their steps with who does them,
yours marked, their arrows with their outcomes, those to another flow's
step; a workflow's jobs and arrows from its own file."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (agent-workspace-test-with-reset
    (let* ((project (file-name-as-directory (file-truename (agent-workspace-test-tmp-file "awfp/six/"))))
           (agent-workspace--flows-cache (make-hash-table :test #'equal)))
      (pcase-dolist (`(,from ,to) '(("flows/" ".agent-workspace/flows/") ("workflows/" ".agent-workflow/workflows/")))
        (make-directory (expand-file-name to project) t)
        (dolist (file (directory-files (expand-file-name from agent-workspace-test-flow-pane--fixtures) t "\\.yml\\'"))
          (copy-file file (expand-file-name to project) t)))
      (cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-flows--roles)))
        (let* ((flows (agent-workspace-flows project))
               (names (mapcar #'car flows))
               (graph (agent-workspace--flow-pane-graph (list :flows flows :now 0.0) nil "p-"))
               (groups (plist-get graph :groups))
               (labels (lambda (group)
                         (mapcar (lambda (node) (substring-no-properties (plist-get node :label)))
                                 (append (plist-get group :nodes) (plist-get group :groups)))))
               (steps (lambda (name)
                        (funcall labels (nth (seq-position names name) groups))))
               (arrows (mapcar (lambda (edge) (list (plist-get edge :from) (plist-get edge :to) (plist-get edge :label)))
                               (plist-get graph :edges))))
          (should (equal names '("alert" "renovate" "review" "ticket" "verify" "workspace-change")))
          (should (equal (funcall steps "alert") '("investigate · investigator" "✓ end")))
          (should (equal (funcall steps "verify") '("reproduce · tester" "✓ end")))
          (should (equal (funcall steps "ticket")
                         '("◆ open · you" "build · builder" "review · reviewer" "◆ approve · you"
                           "publish · reviewer" "◆ check · you" "ready · reviewer" "✓ end")))
          (should (equal (funcall steps "workspace-change")
                         '("build · builder" "review · reviewer" "◆ decide · you" "merge · reviewer" "✓ end")))
          (should (equal (funcall steps "renovate") '("✓ end" "renovate · workflow renovate")))
          (dolist (arrow '(("alert/investigate" "ticket/open" "fix") ("alert/investigate" "verify/reproduce" "verify")
                           ("ticket/open" "ticket/build" nil) ("ticket/build" "ticket/review" nil)
                           ("ticket/review" "ticket/approve" nil) ("ticket/approve" "ticket/publish" "approved")
                           ("ticket/approve" "ticket/build" "changes") ("ticket/publish" "ticket/check" "published")
                           ("ticket/publish" "ticket/build" "conflict, red") ("ticket/check" "ticket/ready" "checked")
                           ("workspace-change/review" "workspace-change/merge" "ok")
                           ("workspace-change/review" "workspace-change/decide" "ask")
                           ("workspace-change/decide" "workspace-change/build" "changes")
                           ("workspace-change/decide" "workspace-change/merge" "approved")))
            (should (member arrow arrows)))
          ;; Those that return work say so, a workflow's too.
          (should (equal (cl-loop for edge in (plist-get graph :edges)
                                  when (plist-get edge :back) collect (list (plist-get edge :from) (plist-get edge :to)))
                         '(("ticket/approve" "ticket/build") ("ticket/publish" "ticket/build")
                           ("workspace-change/decide" "workspace-change/build")
                           ("review/review/discuss" "review/review/gather"))))
          ;; The workflows' own jobs, the ones that wait for you marked.
          (let ((jobs (lambda (name) (funcall labels (car (plist-get (nth (seq-position names name) groups) :groups))))))
            (should (equal (funcall jobs "renovate") '("combine" "check" "◆ approve" "publish")))
            (should (equal (funcall jobs "review") '("gather" "lenses" "report" "◆ discuss" "publish"))))
          (should (seq-find (lambda (arrow) (equal (take 2 arrow) '("renovate/renovate/combine" "renovate/renovate/check")))
                            arrows))
          (should (seq-find (lambda (arrow) (equal (take 2 arrow) '("review/review/discuss" "review/review/gather")))
                            arrows))
          ;; Agent UI draws it, folded and unfolded.
          (dolist (folded (list nil names))
            (let ((text (agent-workspace--flow-pane-text
                         'graph (agent-workspace--flow-pane-graph (list :flows flows :now 0.0) folded "p-")
                         (agent-ui-context :width 120))))
              (dolist (name names)
                (should (string-search (concat (if folded "▸ " "▾ ") name) text))))))))))

(ert-deftest agent-workspace-flow-pane/steps-that-code-does ()
  "A command's step and a merge's, with an issue at each, one an agent holds:
drawn with what does them, in the pane, with the app's minimap there."
  (agent-workspace-test-flow-pane "code"
    (setq flows (list agent-workspace-test-flows--shipped))
    (let ((rex (cadr (agent-workspace-test-flow-pane--crew))))
      (setf (agent-workspace-agent-issue rex) "p-2")
      (let* ((agent-workspace-minimap t)
             (pane (agent-workspace-test-flow-pane--open project)))
        (agent-workspace-test-flow-pane--fetched
         project (list (agent-workspace-test-flow-pane--issue "p-1" "open" "flow:shipped step:publish")
                       (agent-workspace-test-flow-pane--issue "p-2" "in_progress" "flow:shipped step:merge"
                                                              'assignee "rex")))
        (should (equal (mapcar (lambda (row) (list (plist-get row :id) (plist-get row :job)))
                               (plist-get (agent-workspace--flow-pane-figures-of project) :rows))
                       '(("p-1" "publish") ("p-2" "merge"))))
        (should (equal (sort (agent-workspace-test-flow-pane--rows pane 'issues) #'string<) '("1" "2")))
        (let ((graph (agent-workspace-test-flow-pane--part pane 'graph)))
          (dolist (step '("review · reviewer" "publish · run scripts/publish.sh" "merge · uses merge"))
            (should (string-search step graph))))
        (should (agent-workspace--minimap-window project))
        (with-current-buffer (agent-workspace--minimap-buffer project)
          (should (string-search "▌R" (buffer-string))))))))

(defun agent-workspace-test-flow-pane--picture (graph)
  "GRAPH's picture's texts, from left to right.
Trimmed: Emacs 29's `svg-print' writes a space before each."
  (cl-letf (((symbol-function 'create-image) (lambda (data &rest _) (list 'image :type 'svg :data data))))
    (let ((text (agent-ui-render graph (agent-ui-context :width 400 :graphic t :char-width 8 :line-height 16 :still t))))
      (with-temp-buffer
        (insert (plist-get (cdr (get-text-property (text-property-not-all 0 (length text) 'display nil text)
                                                   'display text))
                           :data))
        (mapcar #'cdr
                (sort (mapcar (lambda (text) (cons (string-to-number (dom-attr text 'x))
                                                   (string-trim (car (dom-children text)))))
                              (dom-by-tag (libxml-parse-xml-region (point-min) (point-max)) 'text))
                      (lambda (a b) (< (car a) (car b)))))))))

(ert-deftest agent-workspace-flow-pane/steps-in-the-flows-order ()
  "A flow whose later steps send work back: its steps in its order,
whichever have issues, in the picture and as text."
  (skip-unless (libxml-available-p))
  (dolist (flow '((:name "change"
                   :jobs (("build" :role "builder" :outcomes (("done" . continue)))
                          ("review" :needs ("build") :role "reviewer"
                           :outcomes (("ok" . end) ("changes" rerun "build")))))
                  ;; Its last step sends work back to one that its second skips.
                  (:name "change"
                   :jobs (("build" :role "builder" :outcomes (("done" . continue)))
                          ("review" :needs ("build") :role "reviewer"
                           :outcomes (("ok" goto "merge") ("ask" . continue)))
                          ("decide" :needs ("review") :role "user"
                           :outcomes (("approved" . continue) ("changes" rerun "build")))
                          ("merge" :needs ("decide") :role "reviewer"
                           :outcomes (("done" . end) ("conflict" rerun "decide")))))))
    (let ((jobs (mapcar #'car (plist-get flow :jobs))))
      ;; Issues at none, at each alone, at all.
      (dolist (busy `(nil ,@(mapcar #'list jobs) ,jobs))
        (let* ((rows (mapcar (lambda (job) (list :id (concat "p-" job) :title "" :flow "change" :job job :kind 'queued))
                             busy))
               (graph (agent-workspace--flow-pane-graph (list :flows (list (cons "change" flow)) :rows rows :now 0.0)
                                                        nil "p-"))
               (steps (lambda (texts)
                        (seq-keep (lambda (text)
                                    (and (string-match "\\`[ ▾◆]*\\([a-z]+\\) · \\(?:builder\\|reviewer\\|you\\)" text)
                                         (match-string 1 text)))
                                  texts))))
          (ert-info ((format "Issues at %S" busy))
            (should (equal (funcall steps (agent-workspace-test-flow-pane--picture graph)) jobs))
            (should (equal (funcall steps (split-string (agent-workspace--flow-pane-text
                                                         'graph graph (agent-ui-context :width 120))
                                                        "\n"))
                           jobs))))))))

(ert-deftest agent-workspace-flow-pane/arrows-to-another-flow ()
  "An arrow to another flow is dashed, folded or not, a legend saying what
it means; one between steps, or to a step of its own flow, isn't.  One flow
alone, or none that leads to another: the legend says nothing of it."
  (agent-workspace-test-flow-pane "between"
    (agent-workspace-test-flow-pane--crew)
    (let* ((dashed (lambda (folded)
                     (cl-loop for edge in (plist-get (agent-workspace--flow-pane-graph (list :flows flows :now 0.0) folded "p-")
                                                     :edges)
                              when (equal (plist-get edge :line) "dashed")
                              collect (list (plist-get edge :from) (plist-get edge :to)))))
           (between '(("alert/investigate" "ticket/open") ("alert/investigate" "verify/reproduce")))
           (names (mapcar #'car flows))
           (pane (apply #'agent-workspace-test-flow-pane--open project names))
           (part (lambda (key) (agent-workspace-test-flow-pane--part pane key))))
      ;; Ticket's publish leads to its own check: not dashed.
      (should (equal (funcall dashed nil) between))
      (should (equal (funcall dashed names) between))
      (should (string-match-p "▸ alert +╌▷ ticket" (funcall part 'graph)))
      (should-not (string-search "─▶" (funcall part 'graph)))
      (should-not (string-search "✓ end" (funcall part 'legend)))
      (should (string-search "╌▷ to another flow: the issue closes" (funcall part 'legend)))
      (remhash project agent-workspace--flow-pane-folded)
      (agent-workspace--flow-pane-redraw (agent-workspace--app project))
      (should (string-match-p "investigate · investigator +─▶ ✓ end (nothing)\n +╌▷ ticket › ◆ open · you"
                              (funcall part 'graph)))
      (should (string-match-p "build · builder +─▶ review" (funcall part 'graph)))
      (should (string-match-p "publish · reviewer +─▶ .*check" (funcall part 'graph)))
      (should (string-search "✓ end: the issue closes\n╌▷ to another flow: the issue closes" (funcall part 'legend)))
      ;; Without the flow that leads to others; one flow alone.
      (dolist (names '(("ticket" "verify") ("ticket") ("alert")))
        (setq flows (seq-filter (lambda (flow) (member (car flow) names)) agent-workspace-test-flows--data))
        (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
        (should (string-search (car names) (funcall part 'graph)))
        (should (equal (string-trim (funcall part 'legend)) "✓ end: the issue closes"))
        (should-not (string-search "╌▷" (funcall part 'graph)))))))

(ert-deftest agent-workspace-flow-pane/where-a-flow-ends ()
  "One end box in each flow that can end, an arrow to it from each step with
an outcome that ends it, named as the others; none in a flow that can't,
and none for an outcome to another flow.  Folded, one box with its count."
  (let* ((flows '(("investigate" :name "investigate"
                   :jobs (("investigate" :role "investigator"
                           :outcomes (("fix" flow ("build" "open")) ("nothing" . end)))))
                  ("build" :name "build"
                   :jobs (("open" :role "user" :outcomes (("go" . continue) ("drop" . end) ("old" . end)))
                          ("build" :needs ("open") :role "builder" :outcomes (("done" . continue)))
                          ("load" :needs ("build") :kind run :command "load.sh"
                           :outcomes (("done" . continue) ("failed" rerun "build")))))
                  ("last" :name "last" :jobs (("only" :role "builder" :outcomes (("done" . continue)))))
                  ("round" :name "round"
                   :jobs (("watch" :role "builder" :outcomes (("found" flow ("build" "open"))))))))
         (rows '((:id "p-1" :title "One" :flow "build" :job "load" :kind queued)
                 (:id "p-2" :title "Two" :flow "build" :job nil :kind queued)))
         (graph (lambda (&rest folded)
                  (agent-workspace--flow-pane-graph (list :flows flows :rows rows :now 0.0) folded "p-")))
         (text (lambda (graph) (substring-no-properties
                                (agent-workspace--flow-pane-text 'graph graph (agent-ui-context :width 120)))))
         (all (funcall graph)))
    (should (equal (mapcar (lambda (group)
                             (cl-loop for node in (plist-get group :nodes)
                                      when (equal (plist-get node :label) "✓ end")
                                      collect (list (plist-get node :id) (plist-get node :status))))
                           (plist-get all :groups))
                   '((("investigate//end" "ok")) (("build//end" "ok")) (("last//end" "ok")) nil)))
    (should (equal (cl-loop for edge in (plist-get all :edges)
                            when (string-suffix-p "//end" (plist-get edge :to))
                            collect (list (plist-get edge :from) (plist-get edge :to)
                                          (plist-get edge :label) (plist-get edge :line)))
                   '(("investigate/investigate" "investigate//end" "nothing" nil)
                     ("build/open" "build//end" "drop, old" nil)
                     ("build/load" "build//end" "done" nil)
                     ("last/only" "last//end" nil nil))))
    (should (equal (cl-loop for edge in (plist-get all :edges)
                            when (plist-get edge :line) collect (list (plist-get edge :from) (plist-get edge :to)))
                   '(("investigate/investigate" "build/open") ("round/watch" "build/open"))))
    ;; As text: the box after the steps, and the arrows to it.
    (let ((drawn (funcall text all)))
      (should (string-match-p "investigate · investigator +─▶ ✓ end (nothing)\n +╌▷ build › ◆ open · you (fix)\n +✓ end\n" drawn))
      (should (string-match-p "load · run load\\.sh +─▶ ✓ end (done), build · builder (failed)" drawn))
      (should (string-match-p "only · builder +─▶ ✓ end\n +✓ end\n" drawn)))
    ;; In the picture: a box each.
    (when (libxml-available-p)
      (should (= 3 (seq-count (lambda (text) (equal text "✓ end")) (agent-workspace-test-flow-pane--picture all)))))
    ;; Folded, one box; the legend speaks of an end only where one shows.
    (let ((folded (funcall graph "investigate" "build" "last")))
      (should (string-match-p "^▸ build  2$" (funcall text folded)))
      (should-not (string-search "✓ end" (funcall text folded)))
      (should-not (string-search "✓ end" (plist-get (agent-workspace--flow-pane-legend folded) :text))))
    (should (string-prefix-p "✓ end: the issue closes\n╌▷ "
                             (plist-get (agent-workspace--flow-pane-legend (funcall graph "build" "last")) :text)))
    (let ((flows (list (assoc "last" flows))))
      (should (equal (plist-get (agent-workspace--flow-pane-legend
                                 (agent-workspace--flow-pane-graph (list :flows flows :now 0.0) nil "p-"))
                                :text)
                     "✓ end: the issue closes"))
      (should-not (agent-workspace--flow-pane-legend
                   (agent-workspace--flow-pane-graph (list :flows flows :now 0.0) '("last") "p-"))))
    ;; Nothing to click, nor for RET to act on.
    (let ((context (agent-workspace--flow-pane-chart-context "/p/" nil)))
      (should-not (funcall (plist-get context :click) "build//end"))
      (should-not (funcall (plist-get context :fold) "build//end")))
    (with-temp-buffer
      (insert (agent-workspace--flow-pane-text 'graph all (agent-ui-context :width 120)))
      (goto-char (point-min))
      (re-search-forward "^ +✓ end$")
      (should-not (get-text-property (1- (point)) 'agent-workspace-flow-spot)))))

(ert-deftest agent-workspace-flow-pane/issues-on-their-steps ()
  "Unfolded, each issue under its step, with its agent and how long it's
been there; its agent's work stalled, for how long."
  (agent-workspace-test-flow-pane "steps"
    (let* ((ken (car (agent-workspace-test-flow-pane--crew)))
           (pane (agent-workspace-test-flow-pane--open project "workspace-change"))
           (graph (lambda () (agent-workspace-test-flow-pane--part pane 'graph))))
      (should (string-search "▾ ticket" (funcall graph)))
      (should (string-match-p "● 1 · ken · [0-9]+h" (funcall graph)))
      (should (string-match-p "↩ 2 · 30m" (funcall graph)))
      (should (string-match-p "◆ 3 · rex · 1h" (funcall graph)))
      ;; Folded: its issues aren't on the graph.
      (should-not (string-search "◆ 4" (funcall graph)))
      (should-not (string-search "stalled" (funcall graph)))
      ;; Stalled, as on the pulse.
      (setf (agent-workspace-agent-issue ken) "p-1"
            (agent-workspace-agent-state ken) 'working)
      (puthash ken (list :heard (- (float-time) (* 60 25))) agent-workspace--stalls-progress)
      (cl-letf ((agent-workspace-stall-minutes 20)
                ;; Its worktree's just made.
                ((symbol-function 'agent-workspace--stalls-committed) #'ignore))
        (agent-workspace--flow-pane-redraw (agent-workspace--app project))
        (should (string-match-p "● 1 · ken · [0-9]+h · ⧗ stalled 25m" (funcall graph)))
        (should (string-match-p "1 .*moving · .*stalled 25m" (agent-workspace-test-flow-pane--part pane 'issues)))))))

;; ====== THE CHECKS' FINDINGS ======

(ert-deftest agent-workspace-flow-pane/what-the-checks-find ()
  "Under the graph, each error, warning and information, with its flow, step,
what it is and where; RET on one opens its file at its line; nothing found,
no list, the pane as it was."
  (agent-workspace-test-flow-pane "checks"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project))
           (issues (agent-workspace-test-flow-pane--issues))
           (parts (lambda () (mapcar #'car (buffer-local-value 'agent-workspace--flow-pane-drawn pane))))
           (file (expand-file-name "change.yml" project))
           (findings nil))
      (write-region "one\ntwo\nthree\nfour\n" nil file nil 'silent)
      (cl-letf (((symbol-function 'agent-workspace-flow-findings) (lambda (&optional _) findings)))
        (should (equal (funcall parts) '(waiting graph legend coordinator-now issues outside outside-list
                                                coordinator-did coordinator-did-list)))
        (setq findings (list (list :level 'error :flow "broken" :step nil :what "no jobs" :file file :line 1)
                             (list :level 'warning :flow "change" :step "audit" :what "no outcome leads to it" :file file :line 3)
                             (list :level 'info :flow "alone" :step nil :what "not connected" :file file :line 1)))
        (agent-workspace-test-flow-pane--fetched project issues)
        (should (equal (funcall parts) '(waiting graph legend coordinator-now findings issues outside outside-list
                                                coordinator-did coordinator-did-list)))
        (let ((text (agent-workspace-test-flow-pane--part pane 'findings)))
          (should (string-search "Checks · 3" text))
          (should (string-match-p "error .*broken .*–.*no jobs .*change\\.yml:1" text))
          (should (string-match-p "warning .*change .*audit .*no outcome leads to it .*change\\.yml:3" text))
          (should (string-match-p "information .*alone .*–.*not connected .*change\\.yml:1" text)))
        (should (string-search "· 1 error · 1 warning"
                               (with-current-buffer pane (agent-workspace--flow-pane-header-line))))
        ;; Information, quieter.
        (with-current-buffer pane
          (dolist (word '("information" "not connected"))
            (goto-char (point-min))
            (search-forward word)
            (should (memq 'shadow (ensure-list (get-text-property (1- (point)) 'face))))))
        (agent-workspace-test-flow-pane--goto pane 'findings (list 'file file 3))
        (save-window-excursion
          (agent-workspace-test-flow-pane--on pane "RET")
          (should (equal (buffer-file-name (window-buffer)) file))
          (should (equal (with-current-buffer (window-buffer) (line-number-at-pos (window-point))) 3))
          (kill-buffer (get-file-buffer file)))
        ;; Its file gone meanwhile.
        (delete-file file)
        (with-current-buffer pane
          (should-error (agent-workspace-flow-visit) :type 'user-error))
        (setq findings nil)
        (agent-workspace-test-flow-pane--fetched project issues)
        (should (equal (funcall parts) '(waiting graph legend coordinator-now issues outside outside-list
                                                coordinator-did coordinator-did-list)))))))

(ert-deftest agent-workspace-flow-pane/every-flow-left-out ()
  "With Agent workflow itself: the only flow's file with an error: its bar
is there, its pane lists the error, with no graph; put right, the graph."
  (skip-unless (and (locate-library "agent-workflow") (locate-library "yaml")))
  (let ((read (symbol-function 'agent-workspace-flows)))
    (agent-workspace-test-flow-pane "left-out"
      (cl-letf (((symbol-function 'agent-workspace-flows) read)
                ((symbol-function 'display-warning) #'ignore))
        (let* ((agent-workspace--flows-cache (make-hash-table :test #'equal))
               (file (expand-file-name ".agent-workspace/flows/ticket.yml" project))
               (write (lambda (role)
                        (write-region (format "description: One.\njobs:\n  build:\n    role: %s\n" role) nil file nil 'silent)
                        (clrhash agent-workspace--flows-cache))))
          (make-directory (file-name-directory file) t)
          (funcall write "painter")
          (agent-workspace-test-flow-pane--crew)
          (let ((pane (agent-workspace-test-flow-pane--open project)))
            (should (string-search "· 1 error" (with-current-buffer pane (agent-workspace--flow-pane-header-line))))
            (should (string-match-p "error .*ticket .*build .*role painter: no such role"
                                    (agent-workspace-test-flow-pane--part pane 'findings)))
            (should-not (agent-workspace-test-flow-pane--part pane 'graph))
            (should-not (agent-workspace-test-flow-pane--part pane 'issues))
            (funcall write "builder")
            (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
            (should-not (agent-workspace-test-flow-pane--part pane 'findings))
            (should (agent-workspace-test-flow-pane--part pane 'graph))))))))

;; ====== THE HISTORIES ======

(ert-deftest agent-workspace-flow-pane/histories-read-in-the-background ()
  "Those of the issues in a flow, three at once; read again only once the
issue changed, where it was meanwhile; bd failing, where its labels say,
read again with the next fetch."
  (agent-workspace-test-flow-pane "histories"
    (agent-workspace-test-flow-pane--crew)
    (setq held t)
    (let* ((issues (agent-workspace-test-flow-pane--issues))
           ;; The same ones: made again a second later, they'd have changed.
           (pane (cl-letf (((symbol-function 'agent-workspace-test-flow-pane--issues) (lambda () issues)))
                   (agent-workspace-test-flow-pane--open project)))
           (answer (lambda (id &optional json)
                     (let ((ask (assoc id asked)))
                       (setq asked (delq ask asked))
                       (funcall (cdr ask) (or json (alist-get id histories nil nil #'equal))))))
           (row (lambda (id)
                  (agent-workspace--flow-pane-figures-of project t)
                  (seq-find (lambda (row) (equal (plist-get row :id) id))
                            (plist-get (agent-workspace--flow-pane-figures-of project) :rows)))))
      (should (equal (sort (mapcar #'car asked) #'string<) '("p-1" "p-2" "p-3")))
      ;; Not read yet: on its step by its labels, since when not known.
      (should (equal (plist-get (funcall row "p-2") :job) "build"))
      (should (eq (plist-get (funcall row "p-2") :kind) 'queued))
      ;; Nor how it came there: at approve with nothing before it, not said
      ;; to be off its flow's path.
      (should-not (plist-get (funcall row "p-3") :off))
      (funcall answer "p-2")
      (should (eq (plist-get (funcall row "p-2") :kind) 'back))
      (should (assoc "p-4" asked))
      ;; bd failing.
      (funcall answer "p-1" 'error)
      (should (equal (plist-get (funcall row "p-1") :job) "build"))
      (dolist (id '("p-3" "p-4" "p-5"))
        (funcall answer id))
      (should-not asked)
      (agent-workspace-test-flow-pane--fetched project issues)
      (should (equal (mapcar #'car asked) '("p-1")))
      (funcall answer "p-1")
      ;; Nothing changed: nothing read.
      (agent-workspace-test-flow-pane--fetched project issues)
      (should-not asked)
      ;; p-1 handed on: at build till its history's in, then at review.
      (setf (car issues) (agent-workspace-test-flow-pane--issue "p-1" "open" "flow:ticket review"
                                                                'updated_at (agent-workspace-test-flow-pane--ago 0)))
      (agent-workspace-test-flow-pane--fetched project issues)
      (should (equal (mapcar #'car asked) '("p-1")))
      (should (equal (plist-get (funcall row "p-1") :job) "build"))
      (funcall answer "p-1" (append (agent-workspace-test-flow-pane--history '(0 "ken" given "+review" "-build"))
                                    (alist-get "p-1" histories nil nil #'equal)))
      (should (equal (plist-get (funcall row "p-1") :job) "review"))
      ;; Handed back in that same second (bd's times have no less): read again.
      (setf (car issues) (agent-workspace-test-flow-pane--issue
                          "p-1" "open" "flow:ticket build" 'updated_at (alist-get 'updated_at (car issues))))
      (agent-workspace-test-flow-pane--fetched project issues)
      (should (equal (mapcar #'car asked) '("p-1")))
      ;; Closed: its history forgotten.
      (agent-workspace-test-flow-pane--fetched project (cdr issues))
      (should-not (gethash "p-1" (buffer-local-value 'agent-workspace--flow-pane-history pane))))))

(ert-deftest agent-workspace-flow-pane/an-issue-moves-as-it-is-handed-on ()
  "With bd (the stand-in): claimed, then handed on with its labels, it's at
the next step, in the pane and the bar."
  (agent-workspace-test-with-stand-in-bd
    (let ((bd (symbol-function 'agent-workspace--bd)) (refresh (symbol-function 'agent-workspace--issues-refresh)))
      (agent-workspace-test-flow-pane "moves"
        (cl-letf (((symbol-function 'agent-workspace--bd) bd)
                  ((symbol-function 'agent-workspace--issues-refresh) refresh))
          (agent-workspace-test-stand-in-bd-init)
          (agent-workspace-test-flow-pane--crew)
          (agent-workspace-test--call "bd" "create" "--title" "Lexer" "--labels" "flow:ticket,build")
          (let* ((app (agent-workspace-open t))
                 (at (lambda (job kind)
                       (agent-workspace--issues-refresh project)
                       (agent-workspace-test-wait-for
                        (lambda ()
                          (when-let* ((row (car (plist-get (agent-workspace--flow-pane-figures-of project) :rows))))
                            (and (equal (plist-get row :job) job) (eq (plist-get row :kind) kind)
                                 (numberp (plist-get row :since)))))))))
            (agent-workspace--flow-pane-open app t)
            (should (funcall at "build" 'queued))
            (let ((process-environment (cons "BEADS_ACTOR=ken" process-environment)))
              (agent-workspace-test--call "bd" "update" "demo-1" "--claim"))
            (should (funcall at "build" 'moving))
            (let ((process-environment (cons "BEADS_ACTOR=ken" process-environment)))
              (agent-workspace-test--call "bd" "update" "demo-1" "--status" "open" "--assignee" ""
                                          "--add-label" "review" "--remove-label" "build"))
            (should (funcall at "review" 'queued))))))))

;; ====== DRAWN ======

(ert-deftest agent-workspace-flow-pane/only-what-changed-drawn ()
  "Fetched again, nothing changed: nothing drawn.  An issue added to no
flow: only its line and their list.  The cursor stays on its issue as rows come above."
  (agent-workspace-test-flow-pane "drawn"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project))
           (issues (agent-workspace-test-flow-pane--issues))
           (drawn nil)
           (text (symbol-function 'agent-workspace--flow-pane-text)))
      (cl-letf (((symbol-function 'agent-workspace--flow-pane-text)
                 (lambda (key &rest args) (push key drawn) (apply text key args))))
        (agent-workspace-test-flow-pane--fetched project issues)
        (should-not drawn)
        (agent-workspace-test-flow-pane--fetched
         project (append issues (list (agent-workspace-test-flow-pane--issue "p-8" "open" "docs"))))
        ;; Ready, for a documenter: the coordinator has none to give it to.
        (should (equal drawn '(outside-list outside coordinator-now)))
        (should (string-search "3 open issues in no flow" (agent-workspace-test-flow-pane--part pane 'outside)))
        ;; On p-5's row; p-3 and p-4 gone from above it.
        (agent-workspace-test-flow-pane--goto pane 'issues '(issue "p-5"))
        (setq drawn nil)
        (agent-workspace-test-flow-pane--fetched
         project (seq-remove (lambda (issue) (member (alist-get 'id issue) '("p-3" "p-4"))) issues))
        (should (equal (sort drawn #'string<) '(coordinator-now graph issues outside outside-list)))
        (should-not (agent-workspace-test-flow-pane--part pane 'waiting))
        (with-current-buffer pane
          (should (equal (get-text-property (window-point (get-buffer-window pane)) 'agent-workspace-flow-spot)
                         '(issue "p-5")))
          ;; What it shows is what it would draw anew.
          (let ((shown (buffer-string)))
            (setq agent-workspace--flow-pane-drawn nil)
            (let ((inhibit-read-only t)) (erase-buffer))
            (agent-workspace--flow-pane-draw pane)
            (should (equal shown (buffer-string)))))))))

(ert-deftest agent-workspace-flow-pane/drawn-again-as-its-times-change ()
  "As the next minute of an issue's time shows; no issue, no timer."
  (should (= (agent-workspace--flow-pane-next (list :now 1000.0 :rows '((:since 980.0) (:since 900.0) (:since nil))) nil)
             10))
  (should-not (agent-workspace--flow-pane-next (list :now 1000.0 :rows nil) nil))
  (agent-workspace-test-flow-pane "times"
    (agent-workspace-test-flow-pane--crew)
    (let ((pane (agent-workspace-test-flow-pane--open project)))
      (should (timerp (buffer-local-value 'agent-workspace--flow-pane-timer pane)))
      ;; Folded: none.
      (agent-workspace--flow-pane-toggle (agent-workspace--app project))
      (agent-workspace--flow-pane-redraw (agent-workspace--app project))
      (should-not (buffer-local-value 'agent-workspace--flow-pane-timer pane)))))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-flow-pane/its-bar-on-the-stage ()
  "After the pulse's, before the monitors'; TAB opens its pane, the others
folded, and folds it; killed, folded, its bar selected; no flows, no bar,
put up as the first flow's file comes."
  (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'always)
            ((symbol-function 'agent-workspace--flow-pane-on-p) #'always)
            ((symbol-function 'agent-workspace--monitors-on-p) #'always))
    (let ((agents (list (agent-workspace--make-agent :name "a" :role "builder" :state 'desk :project "/nowhere/"))))
      (should (equal (cdr (agent-workspace--stack-entries agents 9)) '(:pulse :flow :monitors)))))
  (agent-workspace-test-flow-pane "stage"
    (agent-workspace-test-flow-pane--crew)
    (setq flows nil)
    (let ((app (agent-workspace-open t))
          (bar " *bar · flow · stage*")
          (folded '(" *bar · ken · stage*" " *bar · rex · stage*" " *bar · pulse · stage*")))
      (should-not (member bar (agent-workspace-test-flow-pane--stage)))
      (should-error (agent-workspace--flow-pane-open app) :type 'user-error)
      (setq flows agent-workspace-test-flows--data)
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (should (equal (last (agent-workspace-test-flow-pane--stage) 2) (list " *bar · pulse · stage*" bar)))
      (should (string-prefix-p "▸ ⇶  flow · 1 moving · 2 waiting · 1 sent back"
                               (with-current-buffer bar (buffer-string))))
      (agent-workspace-test-flow-pane--on bar "TAB")
      (should (equal (agent-workspace-test-flow-pane--stage) (append folded '("*flow · stage*"))))
      (should (equal (buffer-name (window-buffer)) "*flow · stage*"))
      (agent-workspace-test-flow-pane--on "*flow · stage*" "TAB")
      (should (equal (agent-workspace-test-flow-pane--stage) (append folded (list bar "*stage · stage*"))))
      (should (equal (buffer-name (window-buffer)) bar))
      ;; The pulse opened folds it.
      (agent-workspace--flow-pane-open app t)
      (agent-workspace--pulse-open app t)
      (should-not (agent-workspace--flow-pane-open-p app))
      (should (member bar (agent-workspace-test-flow-pane--stage)))
      ;; Killed: folded.
      (agent-workspace--flow-pane-open app t)
      (kill-buffer "*flow · stage*")
      (agent-workspace-test-due-timers)
      (should-not (agent-workspace--flow-pane-open-p app))
      (should (member bar (agent-workspace-test-flow-pane--stage)))
      (should (equal (buffer-name (window-buffer)) bar))
      ;; The last flow gone.
      (setq flows nil)
      (agent-workspace-test-flow-pane--fetched project nil)
      (should-not (member bar (agent-workspace-test-flow-pane--stage))))))

(ert-deftest agent-workspace-flow-pane/among-the-bars ()
  "j and k reach it between the pulse and the agents, j on it the first
agent; the keys acting on an agent say it isn't one."
  (agent-workspace-test-flow-pane "bars"
    (agent-workspace-test-flow-pane--crew)
    (let ((app (agent-workspace-open t)))
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (agent-workspace--pulse-open app t)
      (agent-workspace-test-flow-pane--on " *bar · flow · bars*" "RET")
      (should (agent-workspace--flow-pane-open-p app))
      (agent-workspace--flow-pane-toggle app)
      (agent-workspace-test-flow-pane--on " *bar · flow · bars*" "k")
      (should (agent-workspace--pulse-open-p app))
      (agent-workspace--pulse-toggle app)
      (agent-workspace-test-flow-pane--on " *bar · pulse · bars*" "j")
      (should (agent-workspace--flow-pane-open-p app))
      (with-current-buffer "*flow · bars*"
        (should (string-search "The flow isn"
                               (cadr (should-error (agent-workspace--current) :type 'user-error)))))
      ;; j on it: the first agent.
      (agent-workspace--flow-pane-toggle app)
      (agent-workspace-test-flow-pane--on " *bar · flow · bars*" "j")
      (should (eq (window-buffer) (agent-workspace-agent-buffer (car (agent-workspace--stage-ordered project))))))))

;; ====== ITS KEYS ======

(ert-deftest agent-workspace-flow-pane/opens-unfolded ()
  "Opened for the first time: every flow with its steps and their issues, and
the issues in no flow listed.  A flow added since, unfolded too."
  (agent-workspace-test-flow-pane "unfolded"
    (agent-workspace-test-flow-pane--crew)
    (setq flows (seq-remove (lambda (flow) (equal (car flow) "verify")) agent-workspace-test-flows--data))
    (let* ((pane (agent-workspace-test-flow-pane--open project))
           (graph (lambda () (agent-workspace-test-flow-pane--part pane 'graph))))
      (dolist (flow flows)
        (should (string-search (concat "▾ " (car flow)) (funcall graph))))
      (should-not (string-search "▸" (funcall graph)))
      (dolist (issue '("● 1 · ken" "↩ 2 · " "◆ 3 · rex" "◆ 4 · "))
        (should (string-search issue (funcall graph))))
      (should (string-search "▾ 3 open issues in no flow" (agent-workspace-test-flow-pane--part pane 'outside)))
      (should (equal (agent-workspace-test-flow-pane--rows pane 'outside-list) '("5" "6" "7")))
      (setq flows agent-workspace-test-flows--data)
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (should (string-search "▾ verify" (funcall graph)))
      (should (string-search "○ 5 · " (funcall graph))))))

(ert-deftest agent-workspace-flow-pane/ret-folds-a-box-kept-so ()
  "RET on a flow's box folds it, the cursor kept on it; again, unfolds it.
On the line of the issues in no flow, their list.  Kept so as it's drawn
again, and once the app is closed and opened again.  A click does the same."
  (agent-workspace-test-flow-pane "folds"
    (agent-workspace-test-flow-pane--crew)
    (let* ((pane (agent-workspace-test-flow-pane--open project))
           (part (lambda (key) (agent-workspace-test-flow-pane--part pane key)))
           (folded (lambda ()
                     (should (string-search "▸ ticket  3" (funcall part 'graph)))
                     (should (string-search "▾ verify" (funcall part 'graph)))
                     (should (string-search "▸ 2 open issues in no flow" (funcall part 'outside)))
                     (should-not (funcall part 'outside-list)))))
      (agent-workspace-test-flow-pane--goto pane 'graph '(fold "ticket"))
      (agent-workspace-test-flow-pane--on pane "RET")
      (should (equal (get-text-property (point) 'agent-workspace-flow-spot) '(fold "ticket")))
      (agent-workspace-test-flow-pane--goto pane 'outside '(fold outside))
      (agent-workspace-test-flow-pane--on pane "RET")
      (funcall folded)
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (funcall folded)
      (agent-workspace--close-app project)
      (should-not (buffer-live-p pane))
      (agent-workspace--flow-pane-open (agent-workspace-open t) t)
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (setq pane (agent-workspace--flow-pane-buffer project))
      (funcall folded)
      (agent-workspace-test-flow-pane--goto pane 'graph '(fold "ticket"))
      (agent-workspace-flow-click (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0)))
      (should (string-search "▾ ticket" (funcall part 'graph)))
      (agent-workspace-test-flow-pane--goto pane 'outside '(fold outside))
      (agent-workspace-test-flow-pane--on pane "RET")
      (should (equal (agent-workspace-test-flow-pane--rows pane 'outside-list) '("6" "7")))
      ;; Nothing there.
      (goto-char (point-max))
      (should-error (agent-workspace-flow-visit) :type 'user-error))))

(ert-deftest agent-workspace-flow-pane/buttons-under-the-picture ()
  "In a graphical frame the graph is a picture, one character: a row of
buttons under it folds and unfolds its boxes; as text, none."
  (let* ((figures (list :flows agent-workspace-test-flows--data :known t :now 0.0
                        :moving 1 :yours 0 :back 0 :queued 0
                        :rows '((:id "p-1" :title "Lexer" :flow "ticket" :job "build" :kind moving))))
         (keys (lambda (chart) (mapcar #'car (agent-workspace--flow-pane-parts figures '("ticket") nil "p-" chart))))
         (buttons (agent-workspace--flow-pane-buttons figures '("ticket"))))
    (should (equal (funcall keys nil) '(graph legend issues)))
    (should (equal (funcall keys 30) '(graph legend buttons issues)))
    (should (equal (mapcar #'substring-no-properties buttons)
                   '("▾ alert" "▸ ticket  1" "▾ verify" "▾ workspace-change" "▾ audit")))
    (should (equal (get-text-property 0 'agent-workspace-flow-spot (nth 1 buttons)) '(fold "ticket")))))

(defmacro agent-workspace-test-flow-pane--graphic (&rest body)
  "BODY, the panes drawn as in a graphical frame of 8 by 16 pixel cells.
Their images too in an Emacs built without any, as CI's."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'agent-workspace--pulse-context)
              (lambda (window)
                (agent-ui-context :width (agent-ui-window-columns window) :graphic t :char-width 8 :line-height 16)))
             ((symbol-function 'create-image)
              (lambda (data &optional type _data-p &rest props) (append (list 'image :type type :data data) props)))
             ((symbol-function 'window-font-height) (lambda (&rest _) 1))
             ((symbol-function 'window-font-width) (lambda (&rest _) 1)))
     ,@body))

(defun agent-workspace-test-flow-pane--chart (pane)
  "PANE's chart as Agent UI has it, or nil."
  (with-current-buffer pane
    (when-let* ((at (text-property-not-all (point-min) (point-max) 'agent-ui-viewport nil)))
      (get-text-property at 'agent-ui-viewport))))

(ert-deftest agent-workspace-flow-pane/a-chart-about-half-its-pane ()
  "In a graphical frame, the graph is a picture however large, first in the
pane, as wide and 48% as high, so too once the window's height changed, the
cursor on it; what waits for you under it.  The zoom and the place stay as
the issues change."
  (agent-workspace-test-flow-pane "chart"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-test-flow-pane--graphic
      (let* ((pane (agent-workspace-test-flow-pane--open project))
             (window (get-buffer-window pane))
             (lines (lambda () (/ (agent-ui-viewport-height (agent-workspace-test-flow-pane--chart pane)) 16)))
             (part (lambda () (max 5 (floor (* 0.48 (window-body-height window)))))))
        (should (eq (agent-workspace-test-flow-pane--first pane) 'graph))
        (should (= (window-start window) 1))
        (should (= (funcall lines) (funcall part)))
        (should (> (funcall part) 5))
        (should (= (agent-ui-viewport-width (agent-workspace-test-flow-pane--chart pane)) (* 8 (agent-ui-window-columns window))))
        (should-not (agent-ui-viewport-view (agent-workspace-test-flow-pane--chart pane)))
        (should (< (with-current-buffer pane (text-property-any 1 (point-max) 'agent-workspace-flow-part 'buttons))
                   (with-current-buffer pane (text-property-any 1 (point-max) 'agent-workspace-flow-part 'waiting))))
        (select-window window)
        (should (get-text-property (point) 'agent-ui-viewport))
        ;; Zoomed, an issue gone: the same zoom, the same place.
        (dotimes (_ 6)
          (agent-workspace-test-flow-pane--on pane "+"))
        (agent-workspace-test-flow-pane--on pane "l")
        (let ((before (agent-workspace-test-flow-pane--chart pane)))
          (agent-workspace-test-flow-pane--fetched project (cdr (agent-workspace-test-flow-pane--issues)))
          (should-not (eq (agent-workspace-test-flow-pane--chart pane) before))
          (should (agent-ui-viewport-view before))
          (should (equal (agent-ui-viewport-view (agent-workspace-test-flow-pane--chart pane)) (agent-ui-viewport-view before))))
        ;; V is the app's own there.
        (should (eq (with-current-buffer pane (key-binding "V")) #'agent-workspace-full-here))
        ;; The window's height changed: the chart's with it.
        (let ((before (funcall lines)))
          (set-frame-height (window-frame window) 60)
          (agent-workspace--resized-h (window-frame window))
          (should (agent-workspace-test-wait-for (lambda () (> (funcall lines) before))))
          (setq window (get-buffer-window pane))
          (should (= (funcall lines) (funcall part)))))))
  ;; A terminal's is text, whole.
  (agent-workspace-test-flow-pane "chart-text"
    (agent-workspace-test-flow-pane--crew)
    (let ((pane (agent-workspace-test-flow-pane--open project)))
      (should-not (agent-workspace-test-flow-pane--chart pane))
      (should (eq (agent-workspace-test-flow-pane--first pane) 'waiting)))))

(ert-deftest agent-workspace-flow-pane/text-without-svg ()
  "In a graphical frame of an Emacs built without SVG, the graph is text, as
in a terminal, not Agent UI's error; with it, a picture."
  (cl-letf (((symbol-function 'display-graphic-p) #'always)
            ((symbol-function 'agent-ui-window-columns) (lambda (&rest _) 80))
            ((symbol-function 'window-font-height) (lambda (&rest _) 16))
            ((symbol-function 'window-font-width) (lambda (&rest _) 8))
            ((symbol-function 'image-type-available-p) (lambda (type) (not (eq type 'svg)))))
    (should-not (plist-get (agent-workspace--pulse-context (selected-window)) :graphic))
    (cl-letf (((symbol-function 'image-type-available-p) #'always))
      (should (plist-get (agent-workspace--pulse-context (selected-window)) :graphic)))))

(ert-deftest agent-workspace-flow-pane/a-click-on-the-chart ()
  "On a flow's title, a click folds or unfolds it; a step's box is no button.
Its corner has the zoom's buttons alone."
  (agent-workspace-test-flow-pane "chart-click"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-test-flow-pane--graphic
      (let* ((pane (agent-workspace-test-flow-pane--open project))
             (chart (lambda () (agent-workspace-test-flow-pane--chart pane)))
             (folded (lambda () (gethash project agent-workspace--flow-pane-folded))))
        (with-current-buffer pane
          ;; A spot with no help of its own: a flow's.
          (cl-flet ((titles () (seq-remove (lambda (spot) (nth 5 spot)) (agent-ui-viewport-spots (funcall chart)))))
            (should (= (length (titles)) (length flows)))
            (funcall (nth 4 (car (titles))))
            (should (assoc (car (funcall folded)) flows))
            (should (= (length (titles)) (length flows))))
          (should-not (agent-ui-viewport-buttons (funcall chart))))))))

;; An issue on the chart, clicked: the mouse's events, at where it's drawn.

(defun agent-workspace-test-flow-pane--chart-at (pane text)
  "Where TEXT, a box's label or its start, is on PANE's chart: (X . Y).
In the chart's pixels, as it's zoomed and moved now."
  (let* ((chart (agent-workspace-test-flow-pane--chart pane))
         (drawing (agent-ui-viewport-drawing chart)))
    (should (string-match (format "<text\\([^>]*\\)>[ \n]*%s"
                                  ;; As svg.el writes them: "●" is &#9679;.
                                  (mapconcat (lambda (char) (if (< char 128) (regexp-quote (string char)) (format "&#%d;" char)))
                                             text ""))
                          drawing))
    (let ((attributes (match-string 1 drawing))
          (data (plist-get (cdr (with-current-buffer pane
                                  (get-text-property (text-property-not-all (point-min) (point-max) 'agent-ui-viewport nil)
                                                     'display)))
                           :data)))
      (cl-flet ((attribute (name)
                  (should (string-match (format "\\_<%s=\"\\([0-9.]+\\)\"" name) attributes))
                  (string-to-number (match-string 1 attributes))))
        (should (string-match "viewBox=\"\\([^\"]+\\)\"" data))
        (pcase-let* ((`(,left ,top ,width ,_) (mapcar #'string-to-number (split-string (match-string 1 data))))
                     (scale (/ (agent-ui-viewport-width chart) width)))
          (cons (round (* scale (- (attribute "x") left)))
                (round (* scale (- (attribute "y") 3 top)))))))))

(defun agent-workspace-test-flow-pane--press (pane from &optional to)
  "The mouse pressed at FROM on PANE's chart, moved to TO, let go.
Each (X . Y), in the chart's pixels; TO nil: a click."
  (let* ((window (get-buffer-window pane))
         (pos (with-current-buffer pane
                (text-property-not-all (point-min) (point-max) 'agent-ui-viewport nil)))
         (posn (lambda (at) (list window pos at 0 nil pos '(0 . 0) nil at '(800 . 480))))
         (at from) (moves (and to (list to))))
    (cl-letf (((symbol-function 'mouse-absolute-pixel-position) (lambda () at))
              ((symbol-function 'window-absolute-body-pixel-edges) (lambda (&rest _) '(0 0 800 480)))
              ((symbol-function 'read-event)
               (lambda (&rest _)
                 (if-let* ((next (pop moves)))
                     (list 'mouse-movement (funcall posn (setq at next)))
                   (list 'mouse-1 (funcall posn at))))))
      (with-current-buffer pane
        (funcall (lookup-key (get-text-property pos 'keymap) [down-mouse-1])
                 (list 'down-mouse-1 (funcall posn from)))))))

(ert-deftest agent-workspace-flow-pane/a-click-on-the-chart-reads-an-issue ()
  "A click on an issue in the chart: the reader below the list, that issue
sought at its Flow section, the flow's pane still there; so too zoomed in,
moved, and once its agent, its state and its time changed.  Over it, its
title.  A drag from it, a click on a step, or on an empty place, opens
nothing.  The reader moved to the stage's place, it's read there, and q
gives the flow's pane back."
  (agent-workspace-test-flow-pane "chart-reads"
    (agent-workspace-test-flow-pane--crew)
    (agent-workspace-test-flow-pane--graphic
      (let* ((pane (agent-workspace-test-flow-pane--open project))
             (app (agent-workspace--app project))
             (reader (agent-workspace--reader-buffer project))
             (at (lambda (text) (agent-workspace-test-flow-pane--chart-at pane text)))
             (press (lambda (from &optional to) (agent-workspace-test-flow-pane--press pane from to)))
             (side (lambda () (window-parameter (get-buffer-window reader) 'window-side)))
             (reads (lambda (text id)
                      (funcall press (funcall at text))
                      (should (get-buffer-window reader))
                      (should (equal (buffer-local-value 'agent-workspace--reader-id reader) id))
                      (should (equal (buffer-local-value 'agent-workspace--reader-seek reader) (cons id 'flow)))
                      (should (eq (window-buffer (selected-window)) reader))))
             (quit (lambda () (with-current-buffer reader (agent-workspace-reader-quit)))))
        (should-not (get-buffer-window reader))
        ;; Nothing there, and a drag.
        (funcall press (funcall at "▾ build"))
        (funcall press '(3 . 3))
        (pcase-let ((`(,x . ,y) (funcall at "● 1")))
          (funcall press (cons x y) (cons (+ x 40) (+ y 10))))
        (should-not (get-buffer-window reader))
        ;; Its title, over it.
        (should (member "Title of p-1: a click reads it"
                        (mapcar (lambda (spot) (nth 5 spot))
                                (agent-ui-viewport-spots (agent-workspace-test-flow-pane--chart pane)))))
        (funcall reads "● 1" "p-1")
        (should (eq (funcall side) 'left))
        (should (get-buffer-window pane))
        (funcall quit)
        ;; Zoomed in, and moved.
        (dotimes (_ 3) (agent-workspace-test-flow-pane--on pane "+"))
        (agent-workspace-test-flow-pane--on pane "l")
        (funcall reads "◆ 3" "p-3")
        (should (get-buffer-window pane))
        (funcall quit)
        ;; Given back, its agent on the next one: other labels, other places.
        (setf (alist-get "p-1" histories nil nil #'equal)
              (agent-workspace-test-flow-pane--history
               '(180 "sam" created "+flow:ticket" "+build") '(40 "ken" claimed) '(5 "ken" given)))
        (agent-workspace-test-flow-pane--fetched
         project (append (list (agent-workspace-test-flow-pane--issue "p-1" "open" "flow:ticket build")
                               (agent-workspace-test-flow-pane--issue "p-2" "in_progress" "flow:ticket build"
                                                                      'assignee "ken"))
                         (cddr (agent-workspace-test-flow-pane--issues))))
        (funcall reads "↩ 2 · ken" "p-2")
        (funcall quit)
        (funcall reads "○ 1 · " "p-1")
        (funcall quit)
        ;; In the stage's place.
        (funcall reads "◆ 3" "p-3")
        (with-current-buffer reader (agent-workspace-reader-move))
        (should (eq (agent-workspace--app-view app) 'reader))
        (funcall quit)
        (should (get-buffer-window pane))
        (funcall reads "↩ 2" "p-2")
        (should (eq (agent-workspace--app-view app) 'reader))
        (should-not (funcall side))
        (funcall quit)
        (should-not (get-buffer-window reader))
        (should (get-buffer-window pane))))))

(ert-deftest agent-workspace-flow-pane/how-many-more-is-no-button ()
  "On the chart, a step's `2 more' is nothing to click; its issues are."
  (let* ((click (plist-get (agent-workspace--flow-pane-chart-context "/p/" nil) :click))
         (rows (cl-loop for i below (+ 2 agent-workspace--flow-pane-step-issues)
                        collect (list :id (format "p-%d" i) :title "T" :kind 'queued)))
         (nodes (agent-workspace--flow-pane-nodes rows "ticket/build" 0 "p-")))
    (should (equal (plist-get (car (last nodes)) :label) "2 more"))
    (should-not (funcall click (plist-get (car (last nodes)) :id)))
    (should (functionp (funcall click (plist-get (car nodes) :id))))))

(ert-deftest agent-workspace-flow-pane/an-issue-in-the-graph-s-text ()
  "In a terminal, RET and a click on an issue in the graph read it."
  (agent-workspace-test-flow-pane "text-reads"
    (agent-workspace-test-flow-pane--crew)
    (let ((pane (agent-workspace-test-flow-pane--open project)) (shown nil))
      (cl-letf (((symbol-function 'agent-workspace--reader-show-section)
                 (lambda (_project id section) (push (list id section) shown))))
        (agent-workspace-test-flow-pane--goto pane 'graph '(issue "p-1"))
        (agent-workspace-test-flow-pane--on pane "RET")
        (search-forward "● 1")
        (backward-char)
        (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
        (agent-workspace-flow-click (list 'mouse-1 (list (selected-window) (point) '(0 . 0) 0))))
      (should (equal shown '(("p-1" flow) ("p-1" flow)))))))

(ert-deftest agent-workspace-flow-pane/ret-reads-an-issue-at-its-flow ()
  "RET on an issue: the reader, its cursor on the Flow section, unfolded,
once its fetch is in."
  (agent-workspace-test-flow-pane "reads"
    (agent-workspace-test-flow-pane--crew)
    (let ((pane (agent-workspace-test-flow-pane--open project)) (shown nil))
      (cl-letf (((symbol-function 'agent-workspace--reader-show) (lambda (_project id &optional go) (setq shown (list id go)))))
        (agent-workspace-test-flow-pane--goto pane 'waiting '(issue "p-3"))
        (agent-workspace-test-flow-pane--on pane "RET"))
      (should (equal shown '("p-3" t)))
      (with-current-buffer (agent-workspace--reader-buffer project)
        (should (equal agent-workspace--reader-seek '("p-3" . flow)))
        ;; Drawn before its Flow section is there: still sought.
        (let ((inhibit-read-only t)) (insert "Title\n"))
        (setq agent-workspace--reader-id "p-3")
        (agent-workspace--reader-sought nil)
        (should agent-workspace--reader-seek)
        (let ((inhibit-read-only t))
          (goto-char (point-max))
          (insert (propertize "Flow · ticket\n" 'agent-workspace-reader-section 'flow) "More\n")
          (goto-char (point-min)))
        (agent-workspace--reader-sought nil)
        (should (looking-at-p "Flow · ticket"))
        (should-not agent-workspace--reader-seek)
        ;; Another issue read meanwhile: given up.
        (goto-char (point-min))
        (setq agent-workspace--reader-seek '("p-9" . flow))
        (agent-workspace--reader-sought nil)
        (should-not agent-workspace--reader-seek)
        (should (bobp))))))

(ert-deftest agent-workspace-flow-pane/the-part-its-agent-is-in ()
  "A step's part beside its agent, in the graph and the table: as its command
runs, once it failed; none for an issue nobody's on, or with no such command."
  (agent-workspace-test-flow-pane "parts"
    (let* ((ken (car (agent-workspace-test-flow-pane--crew)))
           (agent-workspace--flow-parts (make-hash-table :test #'eq :weakness 'key))
           (agent-workspace--flow-parts-over (make-hash-table :test #'eq :weakness 'key))
           (now (float-time))
           (pane nil))
      (setq flows (copy-tree flows))
      (let ((build (assoc "build" (plist-get (cdr (assoc "ticket" flows)) :jobs))))
        (setcdr build (append (cdr build) '(:parts (("suite" . "^make test"))))))
      (setf (agent-workspace-agent-issue ken) "p-1")
      (setq pane (agent-workspace-test-flow-pane--open project))
      (cl-flet ((row (id) (seq-find (lambda (row) (equal (plist-get row :id) id))
                                    (plist-get (agent-workspace--flow-pane-figures-of project) :rows))))
        (should-not (plist-get (row "p-1") :part))
        (should (string-search "· moving" (concat "· " (agent-workspace--flow-pane-state (row "p-1")))))
        (agent-workspace-test-flow-pane--make-test ken "t1" "pending" (- now 60))
        (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
        (should (equal (plist-get (row "p-1") :part) "suite"))
        (should-not (plist-get (row "p-2") :part))
        (should (string-search "moving · suite" (agent-workspace-test-flow-pane--part pane 'issues)))
        (should (string-match-p "● 1 · ken · suite · "
                                (plist-get (agent-workspace--flow-pane-node (row "p-1") now "p-") :label)))
        (agent-workspace-test-flow-pane--make-test ken "t1" "failed" now)
        (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
        (should (equal (plist-get (row "p-1") :part) "suite failed"))))))

(ert-deftest agent-workspace-flow-pane/which-issue-one-came-from ()
  "An issue an outcome led to says from which, closed long ago: asked of bd
once, only with the pane open; o, or RET on it, reads the whole chain."
  (agent-workspace-test-flow-pane "from"
    (agent-workspace-test-flow-pane--crew)
    (let* ((bd (symbol-function 'agent-workspace--bd)) (shows nil) (shown nil)
           (link (lambda (id type) `((depends_on_id . ,id) (type . ,type))))
           (issues (list (agent-workspace-test-flow-pane--issue
                          "p-1" "in_progress" "flow:ticket build" 'assignee "ken"
                          'dependencies (list (funcall link "p-20" "related") (funcall link "p-21" "blocks")))
                         (agent-workspace-test-flow-pane--issue
                          "p-3" "in_progress" "flow:ticket review step:approve"
                          'dependencies (list (funcall link "p-20" "parent-child")))
                         ;; No outcome leads to its flow.
                         (agent-workspace-test-flow-pane--issue
                          "p-4" "open" "flow:workspace-change step:decide"
                          'dependencies (list (funcall link "p-22" "related")))
                         ;; Linked to investigations, but as no outcome links them.
                         (agent-workspace-test-flow-pane--issue
                          "p-5" "open" "flow:ticket build"
                          'dependencies (list (funcall link "p-6" "blocks") (funcall link "p-21" "relates-to")))
                         ;; About a ticket: that one isn't from it.
                         (agent-workspace-test-flow-pane--issue
                          "p-6" "open" "flow:alert investigation"
                          'dependencies (list (funcall link "p-5" "related"))))))
      (cl-letf (((symbol-function 'agent-workspace--bd)
                 (lambda (project args callback &rest more)
                   (if (not (equal (car args) "show"))
                       (apply bd project args callback more)
                     (push args shows)
                     (funcall callback (list (agent-workspace-test-flow-pane--issue "p-20" "closed" "flow:alert investigation")
                                             (agent-workspace-test-flow-pane--issue "p-21" "closed" "flow:alert investigation")))
                     nil)))
                ((symbol-function 'agent-workspace--reader-show-section)
                 (lambda (_project id section) (setq shown (list id section)))))
        (let ((app (agent-workspace-open t)) (pane nil))
          (agent-workspace-test-flow-pane--fetched project issues)
          (should-not shows)
          (agent-workspace--flow-pane-open app t)
          (setq pane (agent-workspace--flow-pane-buffer project))
          (agent-workspace-test-flow-pane--fetched project issues)
          (should (equal shows '(("show" "p-20" "--json"))))
          (should (equal (sort (mapcar (lambda (row) (list (plist-get row :id) (plist-get row :from)))
                                       (plist-get (agent-workspace--flow-pane-figures-of project) :rows))
                               (lambda (a b) (string< (car a) (car b))))
                         '(("p-1" ("p-20")) ("p-3" nil) ("p-4" nil) ("p-5" nil) ("p-6" nil))))
          (should (string-match-p "│ *1 .*build .*20 .*ken" (agent-workspace-test-flow-pane--part pane 'issues)))
          (should-not (string-search "From" (agent-workspace-test-flow-pane--part pane 'waiting)))
          (agent-workspace-test-flow-pane--goto pane 'issues '(chain "p-1"))
          (should (looking-at-p "20"))
          (agent-workspace-test-flow-pane--on pane "RET")
          (should (equal shown '("p-1" chain)))
          (agent-workspace-test-flow-pane--goto pane 'issues '(issue "p-1"))
          (agent-workspace-test-flow-pane--on pane "RET")
          (should (equal shown '("p-1" flow)))
          (agent-workspace-test-flow-pane--on pane "o")
          (should (equal shown '("p-1" chain))))))))

(ert-deftest agent-workspace-flow-pane/gr-reads-it-again ()
  "gr: the issues fetched, and every history read again."
  (agent-workspace-test-flow-pane "again"
    (agent-workspace-test-flow-pane--crew)
    (let ((pane (agent-workspace-test-flow-pane--open project)) (fetched nil))
      (setq asked nil)
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh) (lambda (project) (setq fetched project))))
        (agent-workspace-test-flow-pane--on pane "g r"))
      (should (equal fetched project))
      (agent-workspace-test-flow-pane--fetched project (agent-workspace-test-flow-pane--issues))
      (should (= (length asked) 5)))))

(provide 'agent-workspace-flow-pane-tests)

;;; agent-workspace-flow-pane-tests.el ends here
