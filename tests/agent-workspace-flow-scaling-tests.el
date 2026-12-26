;;; agent-workspace-flow-scaling-tests.el --- Tests for Agent workspace: scaling in the flow's pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-flow-scaling.el, and what flow-pane.el does with it: with
;; scaling on, the crew's count on the flow's bar, a limit that holds on its
;; hover; what it waits for under the graph, as its last look decided; its
;; settings in force, listed until folded, right before what it did; the
;; last 20 things it did at the bottom, listed until folded, from the log's
;; file, a new one shown by itself.  A project without flows has the bar for
;; these alone, coming and going as the setting changes.  RET and a click open
;; a row's agent; nothing worked out for a pane nobody sees.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-flow-scaling--project (name)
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

(defmacro agent-workspace-test-flow-scaling (name &rest body)
  "BODY in a new project NAME (`project'), its app open (`app'), scaling on.
Its crew lea, a lead (a favourite: a blank before every name on the bars)
and ken, a builder, their sessions plain buffers (no
agent runs), at the desk.  Its looks only when called, their figures
`rows' (nil: none); its flows `flows' (nil: none); bd not run, the minimap
and the monitors' bar off."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-flow-scaling--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pauses (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace--crew-settings (make-hash-table :test #'equal))
            (agent-workspace--crew-project-settings (make-hash-table :test #'equal))
            (agent-workspace--scaling-runs (make-hash-table :test #'equal))
            (agent-workspace--flow-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--flow-pane-folded (make-hash-table :test #'equal))
            (agent-workspace--scaling-moment 3600)
            (agent-workspace--scaling-every 3600)
            (agent-workspace-pulse t)
            (agent-workspace-monitors-bar nil)
            (agent-workspace-minimap nil)
            (agent-workspace-loop nil)
            (rows nil)
            (flows nil)
            (app nil))
       (ignore rows flows app)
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
                 ((symbol-function 'agent-workspace-flows) (lambda (&optional _) flows))
                 ((symbol-function 'agent-workspace--pulse-read) #'ignore)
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

(defun agent-workspace-test-flow-scaling--row (role &rest keys)
  "ROLE's figures: one agent of it busy, nothing ready, with KEYS instead."
  (append keys (list :role role :labels (list role) :agents 1 :count 1 :up 1 :running 1 :starting 0 :free 0
                     :ready 0 :left 1 :pace 1800 :idle (length (plist-get keys :going)) :pinned 0)))

(defun agent-workspace-test-flow-scaling--stage ()
  "The stage's windows, top down: their buffers' names."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-flow-scaling--on (buffer key)
  "KEY typed in BUFFER, its window selected: its command run."
  (select-window (get-buffer-window buffer))
  (with-current-buffer buffer
    (call-interactively (key-binding (kbd key)))))

(defun agent-workspace-test-flow-scaling--text (buffer)
  "BUFFER's text, its blanks and a table's borders each as one space.
A cell wrapped onto several lines isn't joined."
  (with-current-buffer buffer
    (replace-regexp-in-string "[ │]+" " " (buffer-substring-no-properties (point-min) (point-max)))))

(defun agent-workspace-test-flow-scaling--now (project)
  "What PROJECT's scaling waits for, by its pane: (ROLE AGENT WHY UNTIL) each."
  (mapcar (lambda (wait) (mapcar (lambda (key) (plist-get wait key)) '(:role :agent :why :until)))
          (agent-workspace--flow-scaling-waits project (float-time))))

(defun agent-workspace-test-flow-scaling--log (project entries)
  "ENTRIES, plists, the oldest first, as PROJECT's log's file, not read yet."
  (let ((file (agent-workspace--log-file project)))
    (make-directory (file-name-directory file) t)
    (write-region (mapconcat (lambda (entry) (concat (agent-workspace--log-line entry) "\n")) entries "")
                  nil file nil 'silent)
    (remhash (agent-workspace--root project) agent-workspace--logs)))

(defun agent-workspace-test-flow-scaling--parts (buffer)
  "The keys of the parts BUFFER, a flow's pane, shows, top down."
  (with-current-buffer buffer
    (let ((keys nil) (pos (point-min)))
      (while (< pos (point-max))
        (when-let* ((key (get-text-property pos 'agent-workspace-flow-part)))
          (push key keys))
        (setq pos (next-single-property-change pos 'agent-workspace-flow-part nil (point-max))))
      (nreverse keys))))

(defun agent-workspace-test-flow-scaling--header (pane)
  "PANE's header line, a flow's."
  (with-selected-window (get-buffer-window pane)
    (agent-workspace--flow-pane-header-line)))

(defun agent-workspace-test-flow-scaling--fold (pane &optional part)
  "What scaling did folded in PANE, a flow's, or listed: RET on its line.
PART, another part's line."
  (select-window (get-buffer-window pane))
  (goto-char (text-property-any (point-min) (point-max) 'agent-workspace-flow-part (or part 'scaling-did)))
  (call-interactively (key-binding (kbd "RET"))))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-flow-scaling/without-flows-comes-and-goes-with-its-setting ()
  "No flows: scaling on, the flow's bar, the count alone on it; off, no bar,
its pane open too; on again, back.  Another of its options: its count."
  (agent-workspace-test-flow-scaling "setting"
    (let ((bar " *bar · flow · setting*")
          (pane "*flow · setting*")
          (stage #'agent-workspace-test-flow-scaling--stage))
      (should (equal (last (funcall stage) 2) (list " *bar · pulse · setting*" bar)))
      (should (= (window-total-height (get-buffer-window bar)) 1))
      (should (string-match-p "\\`▸ ⇶    flow · ⇅ +2/8 *\\'" (with-current-buffer bar (buffer-string))))
      (agent-workspace-crew-setting-set project 'scaling 'max_agents 4)
      (should (string-match-p "⇅ +2/4" (with-current-buffer bar (buffer-string))))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should-not (member bar (funcall stage)))
      (should-error (agent-workspace--flow-pane-open app) :type 'user-error)
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (should (member bar (funcall stage)))
      (agent-workspace-test-flow-scaling--on bar "RET")
      (should (member pane (funcall stage)))
      ;; Its open issues are in no flow, as every project's without flows.
      (with-current-buffer (agent-workspace--issues-buffer project)
        (setq agent-workspace--issues-data
              (agent-workspace--issues-parse
               project (list :all '(((id . "p-1") (title . "One") (status . "open") (labels . ["build"])))
                             :ready nil :done nil))))
      (agent-workspace--redraw app)
      (should (equal (agent-workspace-test-flow-scaling--parts pane) '(scaling-now scaling-settings scaling-settings-list scaling-did scaling-did-list)))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should-not (seq-some (lambda (name) (string-search "flow" name)) (funcall stage))))))

(ert-deftest agent-workspace-flow-scaling/one-bar-with-flows ()
  "With flows, one bar: the issues, then the count.  In the pane, what it
waits for under the graph and its legend, its settings, then what it did,
last.  Off, none is there, the rest as it was; on again, back: no restart, the pane open."
  (agent-workspace-test-flow-scaling "flows"
    (setq flows agent-workspace-test-flows--data)
    (with-current-buffer (agent-workspace--issues-buffer project)
      (setq agent-workspace--issues-data
            (agent-workspace--issues-parse
             project (list :all '(((id . "p-1") (title . "One") (status . "open") (labels . ["build"])))
                           :ready nil :done nil))))
    (agent-workspace--redraw app)
    (let ((bar " *bar · flow · flows*")
          (pane "*flow · flows*")
          (parts #'agent-workspace-test-flow-scaling--parts))
      (should (= (seq-count (lambda (name) (string-match-p "flow ·\\|scaling" name))
                            (agent-workspace-test-flow-scaling--stage))
                 1))
      (should (string-match-p "\\`▸ ⇶    flow · nothing moving · ⇅ +2/8" (with-current-buffer bar (buffer-string))))
      (agent-workspace-test-flow-scaling--on bar "RET")
      (should (equal (funcall parts pane) '(graph legend scaling-now issues outside outside-list
                                                  scaling-settings scaling-settings-list scaling-did scaling-did-list)))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should (equal (funcall parts pane) '(graph legend issues outside outside-list)))
      (should-not (string-search "⇅" (agent-workspace-test-flow-scaling--header pane)))
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (should (equal (funcall parts pane) '(graph legend scaling-now issues outside outside-list
                                                  scaling-settings scaling-settings-list scaling-did scaling-did-list)))
      (should (string-search "⇅" (agent-workspace-test-flow-scaling--header pane))))))

(ert-deftest agent-workspace-flow-scaling/its-bar-without-flows-is-a-bar ()
  "TAB opens and folds it, killed, it's folded; j on the pulse's bar reaches
it, j on it the first agent, k back."
  (agent-workspace-test-flow-scaling "open"
    (let ((bar " *bar · flow · open*")
          (pane "*flow · open*")
          (pulse " *bar · pulse · open*")
          (first (agent-workspace-agent-buffer (car (agent-workspace--stage-ordered project))))
          (here (lambda () (buffer-name (window-buffer)))))
      (agent-workspace-test-flow-scaling--on bar "TAB")
      (should (equal (funcall here) pane))
      (should (eq (agent-workspace--stage-open app) :flow))
      (agent-workspace-test-flow-scaling--on pane "TAB")
      (should (equal (funcall here) bar))
      (agent-workspace-test-flow-scaling--on bar "RET")
      (kill-buffer pane)
      (agent-workspace-test-due-timers)
      (should-not (agent-workspace--flow-pane-open-p app))
      (should (equal (funcall here) bar))
      (agent-workspace-test-flow-scaling--on pulse "j")
      (should (equal (funcall here) pane))
      (agent-workspace-test-flow-scaling--on pane "TAB")
      (agent-workspace-test-flow-scaling--on bar "j")
      (should (eq (window-buffer) first))
      (agent-workspace--fold-panels app)
      (setf (agent-workspace--app-open app) nil)
      (agent-workspace--retile app)
      (agent-workspace-test-flow-scaling--on bar "k")
      (should (equal (funcall here) "*pulse · open*")))))

;; ====== ITS COUNT ON THE LINE ======

(ert-deftest agent-workspace-flow-scaling/its-count-while-a-limit-holds ()
  "In the warning colour, the limit on its hover, gone as it does; dimmed
while the crew is paused.  The last thing it did isn't on the line."
  (agent-workspace-test-flow-scaling "line"
    (let* ((line (lambda () (with-current-buffer " *bar · flow · line*" (buffer-string))))
           (faces (lambda ()
                    (let ((line (funcall line)))
                      (flatten-tree (get-text-property (string-search "2/8" line) 'face line)))))
           (hover (lambda ()
                    (let* ((line (funcall line))
                           (help (get-text-property (string-search "2/8" line) 'help-echo line)))
                      (if (functionp help) (funcall help nil nil nil) help)))))
      (agent-workspace--scaling-did project 'removed "reviewer" "linus" "idle")
      (setq rows (list (agent-workspace-test-flow-scaling--row
                        "builder" :agents 3 :count 3 :up 3 :running 3 :ready 4 :left 7 :since (- (float-time) 1500))))
      (agent-workspace--scaling-look project)
      (should (memq 'warning (funcall faces)))
      (should (string-search "No builder added: " (funcall hover)))
      (should (string-search "max_per_role is 3" (funcall hover)))
      (should-not (string-search "linus" (funcall line)))
      (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
        (agent-workspace--redraw app)
        (should-not (memq 'warning (funcall faces)))
        (should (memq 'shadow (funcall faces))))
      (setq rows (list (agent-workspace-test-flow-scaling--row "builder")))
      (agent-workspace--scaling-look project)
      (should-not (memq 'warning (funcall faces)))
      (should-not (string-search "No builder added" (funcall hover))))))

;; ====== NOW ======

(ert-deftest agent-workspace-flow-scaling/now-each-wait-with-its-end ()
  "What its last look decided: an idle role's agent and when it goes, issues
waiting and when one more comes, a try after a failure, a limit.  A role
with nothing to say isn't there; none, it says so."
  (agent-workspace-test-flow-scaling "now"
    (let* ((now (float-time))
           (pane "*flow · now*")
           (row #'agent-workspace-test-flow-scaling--row)
           (clock (lambda (time) (agent-workspace--flow-scaling-time time (float-time)))))
      (agent-workspace-test-flow-scaling--on " *bar · flow · now*" "RET")
      (should (string-search "looks at the queues in a moment" (agent-workspace-test-flow-scaling--text pane)))
      (agent-workspace--scaling-look project)
      (setq rows (list (funcall row "builder" :agents 1 :going (list (cons "ken" (- now 360))))
                       (funcall row "reviewer" :ready 1 :since (- now 240))
                       (funcall row "tester" :agents 0 :count 0 :up 0 :running 0 :ready 1 :tried-until (+ now 900))
                       (funcall row "planner" :agents 3 :count 3 :up 3 :running 0 :ready 2 :since (- now 1500))
                       (funcall row "documenter")))
      (agent-workspace--scaling-look project)
      (pcase-let ((`(,idle ,issues ,try ,limit . ,more) (agent-workspace-test-flow-scaling--now project)))
        (should-not more)
        (should (equal idle (list "builder" "ken" "ken has been idle for 6m: it goes after down_to_zero_after_minutes (60)"
                                  (+ now -360 3600))))
        (should (equal issues (list "reviewer" nil
                                    "1 issue is ready, the oldest for 4m: one more comes after add_after_minutes (10)"
                                    (+ now -240 600))))
        (should (equal (list (nth 0 try) (nth 3 try)) (list "tester" (+ now 900))))
        (should (string-search "the last one didn't start: the next try in 15m" (nth 2 try)))
        (should (string-match-p "\\`no planner added: .*, but the crew has 3 planners, and max_per_role is 3\\'"
                                (nth 2 limit))))
      ;; In its pane, drawn by the look.
      (let ((text (agent-workspace-test-flow-scaling--text pane)))
        (dolist (part (list "idle for 6m" (funcall clock (+ now -360 3600)) (funcall clock (+ now -240 600))
                            (funcall clock (+ now 900)) "no planner added"))
          (should (string-search part text)))
        (should-not (string-search "documenter" text)))
      (setq rows (list (funcall row "builder")))
      (agent-workspace--scaling-look project)
      (should (string-search "waits for nothing" (agent-workspace-test-flow-scaling--text pane))))))

(ert-deftest agent-workspace-flow-scaling/now-why-one-that-may-go-stays ()
  "An agent idle for long enough: it goes at the next look, or why it stays,
by what holds it, or its worktree till it's looked at again."
  (agent-workspace-test-flow-scaling "stays"
    (let* ((now (float-time))
           (ken (agent-workspace-agent "ken" project))
           (stays nil))
      (setq rows (list (agent-workspace-test-flow-scaling--row "builder" :going (list (cons "ken" (- now 7200))))))
      (cl-letf (((symbol-function 'agent-workspace--scaling-stays) (lambda (&rest _) stays)))
        (agent-workspace--scaling-look project)
        (should (equal (cdddr (car (agent-workspace-test-flow-scaling--now project))) '(next)))
        (setq stays "its hand is raised")
        (pcase-let ((`((,_ ,name ,why ,until)) (agent-workspace-test-flow-scaling--now project)))
          (should (equal name "ken"))
          (should (string-suffix-p ", but it stays: its hand is raised" why))
          (should (eq until t)))
        (setq stays nil)
        (puthash ken (cons (+ now 300) "its worktree has changes not committed") agent-workspace--scaling-kept)
        (pcase-let ((`((,_ ,_ ,why ,until)) (agent-workspace-test-flow-scaling--now project)))
          (should (string-suffix-p "it stays: its worktree has changes not committed" why))
          (should (equal until (+ now 300))))
        ;; The first kept, the next goes: by its own time.
        (setq rows (list (agent-workspace-test-flow-scaling--row
                          "builder" :agents 3 :count 3 :going (list (cons "ken" (- now 7200)) (cons "lea" (- now 1200))))))
        (agent-workspace--scaling-look project)
        (should (equal (cdar (agent-workspace-test-flow-scaling--now project))
                       '("lea" "lea has been idle for 20m, and it goes after down_to_one_after_minutes (15)" next)))
        (setq rows (list (agent-workspace-test-flow-scaling--row "builder" :going (list (cons "ken" (- now 7200))))))
        (agent-workspace--scaling-look project)
        ;; It left since the look.
        (agent-workspace-forget ken 'tidy)
        (should-not (agent-workspace-test-flow-scaling--now project))))))

(ert-deftest agent-workspace-flow-scaling/now-paused-or-not-known ()
  "The crew paused: that alone.  Its issues not known: why, once."
  (agent-workspace-test-flow-scaling "paused"
    (let ((pane "*flow · paused*"))
      (setq rows (list (agent-workspace-test-flow-scaling--row "builder" :going (list (cons "ken" (float-time))))))
      (agent-workspace--scaling-look project)
      (agent-workspace-test-flow-scaling--on " *bar · flow · paused*" "RET")
      (should (string-search "idle for" (agent-workspace-test-flow-scaling--text pane)))
      (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
        (agent-workspace--redraw app)
        (let ((text (agent-workspace-test-flow-scaling--text pane)))
          (should (string-search "Scaling now: the crew is paused, nobody is added or removed until Resume" text))
          (should-not (string-search "idle for" text))))
      (cl-letf (((symbol-function 'agent-workspace--scaling-unknown) (lambda (_) "bd didn't give its issues")))
        (agent-workspace--scaling-look project))
      (should (string-search "it waits for the issues: bd didn't give its issues."
                             (agent-workspace-test-flow-scaling--text pane))))))

;; ====== ITS SETTINGS ======

(defun agent-workspace-test-flow-scaling--settings (pane id)
  "The rows of table ID of scaling's settings in PANE, a flow's, or nil: none.
ID: general, (SETTING VALUE) each, or roles, (ROLE MIN MAX ...) each."
  (with-current-buffer pane
    (let ((box (nth 2 (assq 'scaling-settings-list agent-workspace--flow-pane-drawn))))
      (mapcar (lambda (row) (mapcar #'substring-no-properties row))
              (plist-get (seq-find (lambda (child) (equal (plist-get child :id) (format "scaling-settings-%s" id)))
                                   (plist-get box :children))
                         :rows)))))

(ert-deftest agent-workspace-flow-scaling/its-general-settings ()
  "All seven, those left at their defaults too, with no role that differs: a
line says so, no table.  Another value set: there at once."
  (agent-workspace-test-flow-scaling "general"
    (let* ((pane "*flow · general*")
           (general (lambda () (agent-workspace-test-flow-scaling--settings pane 'general))))
      (agent-workspace-test-flow-scaling--on " *bar · flow · general*" "RET")
      (should (string-search "▾ Scaling's settings" (agent-workspace-test-flow-scaling--text pane)))
      (should (equal (funcall general)
                     '(("max_agents" "8") ("max_per_role" "3") ("add_after_minutes" "10m")
                       ("down_to_one_after_minutes" "15m") ("down_to_zero_after_minutes" "60m")
                       ("max_test_suites" "2") ("exclude_roles" "none"))))
      (should-not (agent-workspace-test-flow-scaling--settings pane 'roles))
      (should (string-search "Every role goes by the general settings." (agent-workspace-test-flow-scaling--text pane)))
      (pcase-dolist (`(,key ,value) '((max_test_suites 6) (down_to_zero_after_minutes 0.5)
                                      (exclude_roles ["tester" "designer"])))
        (agent-workspace-crew-setting-set project 'scaling key value))
      (should (equal (last (funcall general) 3)
                     '(("down_to_zero_after_minutes" "0.5m") ("max_test_suites" "6")
                       ("exclude_roles" "tester, designer"))))
      ;; None left to scale: said.
      (agent-workspace-crew-setting-set project 'scaling 'exclude_roles
                                        (vconcat (mapcar #'car (agent-workspace-roles project))))
      (should (string-search "No role of this project can scale." (agent-workspace-test-flow-scaling--text pane))))))

(ert-deftest agent-workspace-flow-scaling/its-roles-that-differ ()
  "A row for each role with a value in force that isn't the general one, that
value alone: from crew.json, the Emacs option, or its file's max if lower.
Its own the same as the general one: not shown.  An excluded role: no row."
  (agent-workspace-test-flow-scaling "roles"
    (let* ((pane "*flow · roles*")
           (real (symbol-function 'agent-workspace-roles))
           (agent-workspace-scaling-roles '(("documenter" :down-to-one-after-minutes 20)))
           (rows (lambda () (agent-workspace-test-flow-scaling--settings pane 'roles)))
           (row (lambda (role) (assoc role (funcall rows)))))
      (cl-letf (((symbol-function 'agent-workspace-roles)
                 (lambda (&optional project)
                   (mapcar (pcase-lambda (`(,role . ,spec))
                             (cons role (pcase role
                                          ("reviewer" (plist-put (copy-sequence spec) :max 1))
                                          ("tester" (plist-put (copy-sequence spec) :max 9))
                                          (_ spec))))
                           (funcall real project)))))
        (pcase-dolist (`(,key ,value) '((add_after_minutes 5) (down_to_one_after_minutes 10)
                                        (roles (:builder (:max 3 :add_after_minutes 2 :down_to_one_after_minutes 10.0)
                                                :designer (:max 3 :min 0 :add_after_minutes 5)))))
          (agent-workspace-crew-setting-set project 'scaling key value))
        (agent-workspace-test-flow-scaling--on " *bar · flow · roles*" "RET")
        (should (equal (funcall row "builder") '("builder" "–" "–" "2m" "–" "–")))
        (should (equal (funcall row "documenter") '("documenter" "–" "–" "–" "20m" "–")))
        ;; Its file's max, lower than the general one.
        (should (equal (funcall row "reviewer") '("reviewer" "–" "1" "–" "–" "–")))
        ;; Neither tester, its file's max higher, nor designer, its own the same.
        (should (= (length (funcall rows)) 3))
        (should (string-search " builder – – 2m – – " (agent-workspace-test-flow-scaling--text pane)))
        (should-not (string-search "Every role goes by the general settings." (agent-workspace-test-flow-scaling--text pane)))
        ;; Its file's max, lower than its own too; its min.
        (agent-workspace-crew-setting-set project 'scaling 'roles
                                          '(:reviewer (:max 2 :min 1) :tester (:max 5)))
        (should (equal (funcall row "reviewer") '("reviewer" "1" "1" "–" "–" "–")))
        (should (equal (funcall row "tester") '("tester" "–" "5" "–" "–" "–")))
        ;; What scaling's own hover says of them.
        (should (string-search "reviewer 1" (agent-workspace--scaling-hover-limits project)))
        (should (string-search "tester 5" (agent-workspace--scaling-hover-limits project)))
        (agent-workspace-crew-setting-set project 'scaling 'exclude_roles ["tester"])
        (should-not (funcall row "tester"))))))

(ert-deftest agent-workspace-flow-scaling/its-settings-fold ()
  "RET and a click on its line: folded, what scaling did still listed; kept
so with the pane closed and opened again; unfolded.  Folded, not read."
  (agent-workspace-test-flow-scaling "fold"
    (let ((pane "*flow · fold*")
          (bar " *bar · flow · fold*")
          (parts #'agent-workspace-test-flow-scaling--parts)
          (reads 0)
          (settings (symbol-function 'agent-workspace--flow-scaling-settings)))
      (agent-workspace-test-flow-scaling--on bar "RET")
      (agent-workspace-test-flow-scaling--fold pane 'scaling-settings)
      (should (equal (funcall parts pane) '(scaling-now scaling-settings scaling-did scaling-did-list)))
      (should (string-search "▸ Scaling's settings" (agent-workspace-test-flow-scaling--text pane)))
      (should-not (string-search "max_agents" (agent-workspace-test-flow-scaling--text pane)))
      (cl-letf (((symbol-function 'agent-workspace--flow-scaling-settings)
                 (lambda (&rest args) (cl-incf reads) (apply settings args))))
        (agent-workspace-test-flow-scaling--on pane "TAB")
        (agent-workspace-test-flow-scaling--on bar "RET")
        (should (equal (funcall parts pane) '(scaling-now scaling-settings scaling-did scaling-did-list)))
        (should (= reads 0)))
      (select-window (get-buffer-window pane))
      (goto-char (point-min))
      (search-forward "Scaling's set")
      (let ((pos (point)) (window (selected-window)))
        (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
        (goto-char (point-min))
        (agent-workspace-flow-click (list 'mouse-1 (list window pos '(0 . 0) 0))))
      (should (equal (funcall parts pane)
                     '(scaling-now scaling-settings scaling-settings-list scaling-did scaling-did-list))))))

(ert-deftest agent-workspace-flow-scaling/its-settings-read-again ()
  "crew.json edited by hand: its new values after gR, the pane open."
  (agent-workspace-test-flow-scaling "again"
    (let ((pane "*flow · again*")
          (file (expand-file-name agent-workspace-crew-file project)))
      (agent-workspace-test-flow-scaling--on " *bar · flow · again*" "RET")
      (should (string-search "max_agents 8 " (agent-workspace-test-flow-scaling--text pane)))
      (make-directory (file-name-directory file) t)
      (write-region "{\"version\": 2,
 \"agents\": [{\"name\": \"lea\", \"role\": \"lead\"}, {\"name\": \"ken\", \"role\": \"builder\"}],
 \"settings\": {\"scaling\": {\"enabled\": true, \"max_agents\": 5, \"roles\": {\"builder\": {\"add_after_minutes\": 3}}}}}
" nil file nil 'silent)
      (should (string-search "max_agents 8 " (agent-workspace-test-flow-scaling--text pane)))
      (agent-workspace-test-flow-scaling--on pane "gR")
      (should (string-search "max_agents 5 " (agent-workspace-test-flow-scaling--text pane)))
      (should (equal (agent-workspace-test-flow-scaling--settings pane 'roles)
                     '(("builder" "–" "–" "3m" "–" "–")))))))

(ert-deftest agent-workspace-flow-scaling/its-settings-in-a-narrow-pane ()
  "At every width no line is wider, and no column left out: too narrow for
them all, a role's own values are in one, and the general ones a line each.
Every general one's value is there, a long list of roles excluded wrapped."
  (agent-workspace-test-flow-scaling "narrow"
    (agent-workspace-crew-setting-set project 'scaling 'exclude_roles ["documenter" "designer" "tester" "planner"])
    (agent-workspace-crew-setting-set project 'scaling 'down_to_zero_after_minutes 47)
    (agent-workspace-crew-setting-set project 'scaling 'roles '(:builder (:max 2 :add_after_minutes 4)))
    (cl-loop
     with tables = nil
     for width from 30 to 90
     for text = (agent-workspace--flow-pane-text
                 'scaling-settings-list (agent-workspace--flow-scaling-settings project width)
                 (agent-ui-context :width width :graphic nil :colors 256))
     do (dolist (line (split-string text "\n"))
          (should (<= (string-width line) width)))
     (should-not (string-search "more column" text))
     (dolist (value '("47m" "documenter," "planner" " 4m"))
       (should (string-search value text)))
     (cl-pushnew (and (string-match-p "│ +To 1 after │ +To 0 after" text) t) tables)
     finally (should (equal tables '(t nil))))
    (should (equal (plist-get (car (last (plist-get (agent-workspace--flow-scaling-settings project 40) :children)))
                              :rows)
                   '(("builder" "max 2, add after 4m"))))))

;; ====== WHAT IT DID ======

(ert-deftest agent-workspace-flow-scaling/the-last-20-from-the-log ()
  "25 lines in the log's file, others between them, read as Emacs starts: the
last 20, the newest first, one of another day with its date; a new action
shown by itself, first.  An agent renamed since by its new name."
  (agent-workspace-test-flow-scaling "log"
    (let* ((pane "*flow · log*")
           (now (round (float-time)))
           (agents (lambda () (mapcar (lambda (entry) (plist-get entry :agent))
                                      (with-current-buffer pane (agent-workspace--flow-pane-did project))))))
      (agent-workspace-test-flow-scaling--log
       project
       (append (cl-loop for n from 1 to 25
                        collect (list :time (- now (* (- 26 n) 7200)) :kind 'scaling :action 'removed
                                      :agent (format "a%d" n) :role "builder" :why (format "why %d" n))
                        collect (list :time (- now (* (- 26 n) 7200)) :kind 'state :agent "lea" :state 'desk))
               (list (list :time (- now 60) :kind 'renamed :agent "bea" :from "a25"))))
      (agent-workspace-log-entries project)
      (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project))))
      (agent-workspace-test-flow-scaling--on " *bar · flow · log*" "RET")
      ;; Listed at once; folded to a line, and listed again.
      (should (equal (agent-workspace-test-flow-scaling--parts pane) '(scaling-now scaling-settings scaling-settings-list scaling-did scaling-did-list)))
      (should (string-search "why 25" (agent-workspace-test-flow-scaling--text pane)))
      (agent-workspace-test-flow-scaling--fold pane)
      (should (equal (agent-workspace-test-flow-scaling--parts pane) '(scaling-now scaling-settings scaling-settings-list scaling-did)))
      (should (string-search "▸ What scaling did" (agent-workspace-test-flow-scaling--text pane)))
      (should-not (string-search "why 25" (agent-workspace-test-flow-scaling--text pane)))
      (agent-workspace-test-flow-scaling--fold pane)
      (should (string-search "▾ What scaling did" (agent-workspace-test-flow-scaling--text pane)))
      (should (equal (funcall agents) (cons "bea" (cl-loop for n from 24 downto 6 collect (format "a%d" n)))))
      (let ((text (agent-workspace-test-flow-scaling--text pane)))
        (should (string-search "The last 20" text))
        (should (< (string-search "why 25" text) (string-search "why 24" text) (string-search "why 6 " text)))
        (should-not (string-search "why 5 " text))
        (should (string-search (concat (format-time-string "%Y-%m-%d %H:%M" (- now (* 20 7200))) " removed") text)))
      ;; A look that starts an agent: there, nothing pressed.
      (setq rows (list (agent-workspace-test-flow-scaling--row "reviewer" :agents 0 :count 0 :up 0 :running 0 :ready 1)))
      (agent-workspace--scaling-look project)
      (should (= (length (funcall agents)) 20))
      (let ((name (car (funcall agents))))
        (should (equal (agent-workspace-agent-role (agent-workspace-agent name project)) "reviewer"))
        (should (string-match-p (format "[0-9:]+ added [^\n]*%s reviewer" name)
                                (agent-workspace-test-flow-scaling--text pane)))))))

(ert-deftest agent-workspace-flow-scaling/ret-and-a-click-open-the-agent ()
  "On a line: its agent's pane, the cursor in it; one that left the crew, or
a line about none, said, nothing opened.  On every line of a wrapped row."
  (agent-workspace-test-flow-scaling "visit"
    (let* ((pane "*flow · visit*")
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
      (agent-workspace-test-flow-scaling--on " *bar · flow · visit*" "RET")
      (cl-letf (((symbol-function 'message) (lambda (format &rest args) (setq said (and format (apply #'format format args))))))
        (funcall at "gone")
        (call-interactively (key-binding (kbd "RET")))
        (should (equal said "linus left the crew"))
        (funcall at "a limit")
        (call-interactively (key-binding (kbd "RET")))
        (should (equal said "This line is about no agent"))
        (should (agent-workspace--flow-pane-open-p app)))
      (goto-char (point-min))
      (should-error (call-interactively (key-binding (kbd "RET"))) :type 'user-error)
      ;; Its row's last line.
      (funcall at " end")
      (call-interactively (key-binding (kbd "RET")))
      (should (eq (agent-workspace--app-open app) ken))
      (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
      ;; A click.
      (agent-workspace-test-flow-scaling--on " *bar · flow · visit*" "RET")
      (funcall at "ken")
      (let ((pos (point)) (window (selected-window)))
        (should (eq (key-binding [mouse-1]) #'agent-workspace-flow-click))
        (goto-char (point-min))
        (agent-workspace-flow-click (list 'mouse-1 (list window pos '(0 . 0) 0))))
      (should (eq (agent-workspace--app-open app) ken)))))

(ert-deftest agent-workspace-flow-scaling/the-cursor-stays-on-its-row ()
  "On a row of an agent that has another above it, as a new one comes first."
  (agent-workspace-test-flow-scaling "cursor"
    (let ((pane "*flow · cursor*"))
      (dolist (entry '((:action added :why "first why") (:action woken :why "second why")))
        (agent-workspace--log-write project (append '(:kind scaling :agent "ken" :role "builder") entry)))
      (agent-workspace-test-flow-scaling--on " *bar · flow · cursor*" "RET")
      (select-window (get-buffer-window pane))
      (goto-char (point-min))
      (search-forward "first why")
      (agent-workspace--scaling-did project 'started "builder" "ken" "third why")
      (agent-workspace--scaling-look project)
      (should (string-search "third why" (agent-workspace-test-flow-scaling--text pane)))
      (goto-char (window-point (get-buffer-window pane)))
      (should (string-search "first why" (buffer-substring (pos-bol) (pos-eol)))))))

(ert-deftest agent-workspace-flow-scaling/with-no-log ()
  "The log off: said, in place of what it did."
  (let ((agent-workspace-log-days 0))
    (agent-workspace-test-flow-scaling "no-log"
      (agent-workspace-test-flow-scaling--on " *bar · flow · no-log*" "RET")
      (should (string-search "the crew's log is off" (agent-workspace-test-flow-scaling--text "*flow · no-log*"))))))

(ert-deftest agent-workspace-flow-scaling/no-work-for-what-isn-t-seen ()
  "Its pane folded, or its app not shown: no waits worked out, no log read.
What it did folded: the log not read.  It starts no timer."
  (agent-workspace-test-flow-scaling "quiet"
    (setq rows (list (agent-workspace-test-flow-scaling--row "builder" :going (list (cons "ken" (float-time))))))
    (let ((waits 0) (reads 0) (timers (length timer-list))
          (wait (symbol-function 'agent-workspace--flow-scaling-waits))
          (read (symbol-function 'agent-workspace--flow-scaling-read)))
      (cl-letf (((symbol-function 'agent-workspace--flow-scaling-waits)
                 (lambda (&rest args) (cl-incf waits) (apply wait args)))
                ((symbol-function 'agent-workspace--flow-scaling-read)
                 (lambda (&rest args) (cl-incf reads) (apply read args))))
        (agent-workspace--flow-pane-scaling-looked project)
        (should (equal (list waits reads) '(0 0)))
        (should (= (length timer-list) timers))
        (puthash project '(scaling) agent-workspace--flow-pane-folded)
        (agent-workspace-test-flow-scaling--on " *bar · flow · quiet*" "RET")
        (should (> waits 0))
        (should (= reads 0))
        (agent-workspace-test-flow-scaling--fold "*flow · quiet*")
        (should (= reads 1))
        ;; Drawn again, not read again.
        (agent-workspace--redraw app)
        (should (= reads 1))
        (setq waits 0)
        (cl-letf (((symbol-function 'agent-workspace--shown-p) #'ignore))
          (agent-workspace--scaling-look project)
          (agent-workspace--redraw app))
        (should (equal (list waits reads) '(0 1)))))))

(provide 'agent-workspace-flow-scaling-tests)

;;; agent-workspace-flow-scaling-tests.el ends here
