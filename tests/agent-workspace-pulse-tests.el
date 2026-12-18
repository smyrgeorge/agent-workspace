;;; agent-workspace-pulse-tests.el --- Tests for Agent workspace: the crew's pulse  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-pulse.el: the crew's pulse.  Its figures from bd's
;; answers and the crew (the issues closed, claimed → closed and filed →
;; closed, the flow by role, the worst bottleneck, your hands, the work sent
;; back from bd's history), its line, its bar last on the stage and in view
;; when the bars are more than fit, its pane opened as an agent's (RET,
;; TAB, a click, s), the keys acting on an agent saying it isn't one, j/k
;; reaching it, M-] and M-[ skipping it, its pane drawn from the stand-in
;; bd's answers, the option hiding it.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defconst agent-workspace-test-pulse--refresh (symbol-function 'agent-workspace--issues-refresh)
  "The issue list's fetch, as it is: the tests' app runs none, but one.")

(defun agent-workspace-test-pulse--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awp/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (dolist (args '(("init" "-q" "-b" "main")
                      ("add" "README")
                      ("-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "first")))
        (when (equal (car args) "add") (write-region "hello\n" nil "README"))
        (with-temp-buffer
          (unless (eql 0 (apply #'call-process "git" nil t nil args))
            (error "git %S: %s" args (buffer-string))))))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-pulse (name &rest body)
  "BODY in a new project NAME (`project'), a frame 160x40, the pulse on, no
app or crew before or after; agents' sessions plain buffers (no agent
runs), at the desk; the minimap off, the room closed; bd not run unless
BODY binds `agent-workspace--issues-refresh' back."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-pulse--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace-pulse t)
            (agent-workspace-minimap nil)
            (agent-workspace-room-shown nil))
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
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore))
         (unwind-protect (progn ,@body)
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-pulse--crew (&rest specs)
  "Agents made from SPECS ((NAME ROLE)...): the agents."
  (mapcar (lambda (spec) (agent-workspace-create :role (cadr spec) :name (car spec)))
          specs))

(defun agent-workspace-test-pulse--stage ()
  "The stage's windows, top down: their buffers' names (the issue list's
left out)."
  (mapcar (lambda (window) (buffer-name (window-buffer window)))
          (seq-remove (lambda (window) (window-parameter window 'window-side))
                      (window-list nil 'nomini (frame-first-window)))))

(defun agent-workspace-test-pulse--time (string)
  "STRING, \"2026-12-18 10:00\" (here), as a `float-time'."
  (float-time (date-to-time (concat string ":00"))))

(defun agent-workspace-test-pulse--iso (string)
  "STRING, \"2026-12-18 10:00\" (here), as bd writes a time (UTC)."
  (format-time-string "%Y-%m-%dT%H:%M:%SZ" (agent-workspace-test-pulse--time string) t))

(defun agent-workspace-test-pulse--agent (name role state)
  "An agent NAME of ROLE in STATE, of no crew."
  (agent-workspace--make-agent :name name :role role :state state :project "/nowhere/"))

(defun agent-workspace-test-pulse--closed (id labels created started closed)
  "A closed issue ID with LABELS, as the pulse keeps it: its times CREATED,
STARTED, CLOSED (\"2026-12-18 10:00\", STARTED nil: never claimed)."
  (list :id id :title (concat "Issue " id) :labels labels
        :created (agent-workspace-test-pulse--time created)
        :started (and started (agent-workspace-test-pulse--time started))
        :closed (agent-workspace-test-pulse--time closed)
        :updated (agent-workspace-test-pulse--iso closed)))

(defun agent-workspace-test-pulse--event (time comment)
  "A bd history event at TIME (\"2026-12-18 10:00\") saying COMMENT."
  (list (cons 'event_type "label_added") (cons 'comment comment)
        (cons 'created_at (agent-workspace-test-pulse--iso time))))

;; ====== ITS FIGURES ======

(ert-deftest agent-workspace-pulse/quantiles-and-times ()
  "A quantile between the two nearest values (numpy's); a time as the
pulse says it, coarse its first unit alone."
  (should (= (agent-workspace--pulse-percentile '(4 1 3 2) 0.5) 2.5))
  (should (< (abs (- (agent-workspace--pulse-percentile '(1 2 3 4) 0.9) 3.7)) 1e-9))
  (should (= (agent-workspace--pulse-percentile '(7) 0.9) 7))
  (should-not (agent-workspace--pulse-percentile nil 0.5))
  (should (equal (mapcar #'agent-workspace--pulse-duration '(20 900 3600 3840 34560 93600 172800))
                 '("<1m" "15m" "1h" "1h 4m" "9h 36m" "1d 2h" "2d")))
  (should (equal (agent-workspace--pulse-duration 8000 t) "2h"))
  (should (equal (agent-workspace--pulse-duration 200000 t) "2d")))

(ert-deftest agent-workspace-pulse/sent-back-from-the-labels ()
  "Work sent back: a role's label added again after another's (build,
review, build: from the reviewer to the builder), at its time; a handover
on, or a label of no role, none."
  (with-temp-buffer
    (let* ((default-directory (agent-workspace-test-pulse--project "returns"))
           (events (list (agent-workspace-test-pulse--event "2026-12-18 09:00" "Added label: build")
                         (agent-workspace-test-pulse--event "2026-12-18 09:00" "Added label: lexer")
                         (agent-workspace-test-pulse--event "2026-12-18 10:00" "Removed label: build")
                         (agent-workspace-test-pulse--event "2026-12-18 10:00" "Added label: review")
                         (agent-workspace-test-pulse--event "2026-12-18 11:00" "Added label: build")
                         (agent-workspace-test-pulse--event "2026-12-18 12:00" "Added label: review"))))
      ;; bd lists the newest first.
      (should (equal (agent-workspace--pulse-returns default-directory (reverse events))
                     (list (list (agent-workspace-test-pulse--time "2026-12-18 11:00") "reviewer" "builder")
                           (list (agent-workspace-test-pulse--time "2026-12-18 12:00") "builder" "reviewer"))))
      (should-not (agent-workspace--pulse-returns default-directory (seq-take events 4))))))

(ert-deftest agent-workspace-pulse/its-figures ()
  "From the issues closed (its own over 14 days, the list's today), the
issues as the list fetched them and the crew: closed today and over the
week, the busiest day, claimed → closed and filed → closed (median, p90:
those never claimed out of the first), closed a day over 14 days; the
agents working, napping, with a hand; the flow by role, the bottleneck the
role whose ready issues wait longest with none of its agents free (not one
whose agent is free, nor one with no agent); your hands and the longest
waiting; the work sent back over the week, newest first."
  (with-temp-buffer
    (let* ((project (agent-workspace-test-pulse--project "figures"))
           (now (agent-workspace-test-pulse--time "2026-12-18 18:00"))
           (closed (list (agent-workspace-test-pulse--closed "c-1" '("build") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:10")
                         (agent-workspace-test-pulse--closed "c-2" '("build") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:30")
                         (agent-workspace-test-pulse--closed "c-3" '("review") "2026-12-17 08:00" "2026-12-17 10:00" "2026-12-17 11:00")
                         (agent-workspace-test-pulse--closed "c-4" '("review") "2026-12-16 08:00" "2026-12-16 10:00" "2026-12-16 10:20")
                         (agent-workspace-test-pulse--closed "c-5" '("review") "2026-12-16 08:00" nil "2026-12-16 12:00")
                         (agent-workspace-test-pulse--closed "c-6" '("build") "2026-12-16 07:00" "2026-12-16 07:00" "2026-12-16 07:40")
                         ;; Before the week: in the chart alone.
                         (agent-workspace-test-pulse--closed "c-7" '("build") "2026-12-08 08:00" "2026-12-08 09:00" "2026-12-08 12:00")))
           (data (list :ready (list (list :id "r-1" :role "reviewer" :labels '("review")
                                          :created (agent-workspace-test-pulse--iso "2026-12-18 10:00"))
                                    (list :id "r-2" :role "reviewer" :labels '("review")
                                          :created (agent-workspace-test-pulse--iso "2026-12-18 12:00"))
                                    (list :id "b-9" :role "builder" :labels '("build")
                                          :created (agent-workspace-test-pulse--iso "2026-12-18 07:00"))
                                    (list :id "d-1" :role "documenter" :labels '("docs")
                                          :created (agent-workspace-test-pulse--iso "2026-12-10 07:00")))
                       :doing (list (list :id "w-1" :labels '("build")))
                       ;; Closed today since the pulse's own fetch: counted once.
                       :done (list (list :id "c-1" :labels '("build") :closed (agent-workspace-test-pulse--iso "2026-12-18 09:10"))
                                   (list :id "c-8" :title "Issue c-8" :labels '("build")
                                         :created (agent-workspace-test-pulse--iso "2026-12-18 16:00")
                                         :closed (agent-workspace-test-pulse--iso "2026-12-18 17:00")))
                       ;; r-1 handed on to the reviewers at 16:00: it waits from then.
                       :updated (list (cons "r-1" (agent-workspace-test-pulse--iso "2026-12-18 16:00")))
                       :issues (list (list :id "w-1" :title "On it"))))
           (ada (agent-workspace-test-pulse--agent "ada" "builder" 'working))
           (ken (agent-workspace-test-pulse--agent "ken" "builder" 'desk))
           (rex (agent-workspace-test-pulse--agent "rex" "reviewer" 'working))
           (rob (agent-workspace-test-pulse--agent "rob" "reviewer" 'hand))
           (tim (agent-workspace-test-pulse--agent "tim" "tester" 'nap))
           (hands (make-hash-table :test #'eq :weakness 'key))
           (history (make-hash-table :test #'equal)))
      (puthash rob (- now 600) hands)
      (puthash "c-3" (list "x" (list (- now 3600) "reviewer" "builder")
                           ;; Before the week: left out.
                           (list (agent-workspace-test-pulse--time "2026-12-01 10:00") "tester" "builder"))
               history)
      (puthash "w-1" (list "y" (list (- now 60) "tester" "builder")) history)
      (let* ((figures (agent-workspace--pulse-figures
                       project (list :closed closed :known t :data data :agents (list ada ken rex rob tim)
                                     :hands hands :history history :now now)))
             (row (lambda (role) (seq-find (lambda (row) (equal (plist-get row :role) role))
                                           (plist-get figures :roles)))))
        (should (plist-get figures :known))
        (should (= (plist-get figures :today) 3))
        (should (= (plist-get figures :week) 7))
        (should (equal (cdr (plist-get figures :busiest)) 3))
        ;; Claimed → closed: 10m 30m 60m 20m 40m (c-5 and c-8 never claimed):
        ;; median 30m, p90 52m.
        (should (= (car (plist-get figures :claimed)) (* 30 60.0)))
        (should (< (abs (- (cdr (plist-get figures :claimed)) (* 52 60.0))) 1e-6))
        ;; Filed → closed: c-1 70m, c-2 90m, c-3 180m, c-4 140m, c-5 240m, c-6 40m, c-8 60m.
        (should (= (car (plist-get figures :filed)) (* 90 60.0)))
        (should (= (length (plist-get figures :days)) 14))
        ;; The 5th to the 18th.
        (should (equal (mapcar #'cdr (plist-get figures :days)) '(0 0 0 1 0 0 0 0 0 0 0 3 1 3)))
        (should (equal (list (plist-get figures :working) (plist-get figures :nap) (plist-get figures :hand))
                       '(2 1 1)))
        ;; The builders: ken at the desk, free; the reviewers both busy.
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "builder") key))
                               '(:agents :busy :ready :working :done :waiting))
                       '(2 1 1 1 3 nil)))
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "reviewer") key))
                               '(:agents :busy :ready :working :done :waiting))
                       '(2 2 2 0 0 t)))
        ;; r-2 filed at 12:00 waits longest: 6h; r-1 since its handover.
        (should (= (plist-get (funcall row "reviewer") :oldest) (* 6 3600.0)))
        (should (= (plist-get (funcall row "builder") :median) (* 30 60.0)))
        ;; The documenters have no agent: not the bottleneck, though older.
        (should (equal (plist-get (funcall row "documenter") :agents) 0))
        (should-not (plist-get (funcall row "documenter") :waiting))
        (should (eq (plist-get figures :bottleneck) (funcall row "reviewer")))
        ;; The tester naps: a row, nothing waiting.
        (should (funcall row "tester"))
        (should-not (funcall row "designer"))
        (should (equal (plist-get figures :you) (list :hands 1 :longest 600.0)))
        (should (equal (mapcar #'cdr (plist-get figures :returns))
                       '(("w-1" "On it" "tester" "builder") ("c-3" "Issue c-3" "reviewer" "builder"))))
        ;; A free reviewer: no bottleneck.
        (setf (agent-workspace-agent-state rob) 'done)
        (should-not (plist-get (agent-workspace--pulse-figures
                                project (list :closed closed :data data :agents (list ada ken rex rob tim)
                                              :hands hands :history history :now now))
                               :bottleneck))))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-pulse/its-line ()
  "Its bar: ▸ ∑ pulse, closed today, the median claimed → closed, the
agents working, napping and with a hand (none left out), no avatar; on
its right the worst bottleneck in the warning colour, nothing when none.
Open: ▾."
  (let* ((figures (list :today 32 :claimed (cons 900 2160) :working 14 :nap 6 :hand 3
                        :bottleneck (list :role "reviewer" :ready 5 :oldest 7300)))
         (line (agent-workspace--pulse-line figures 120 nil t))
         (text (substring-no-properties line)))
    (should (string-prefix-p "▸ ∑ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3" text))
    (should (string-match-p "▲ reviewers: 5 waiting, oldest 2h *\\'" text))
    (should (memq 'warning (ensure-list (get-text-property (string-search "▲" line) 'face line))))
    (should-not (string-search "▌" text))
    (let ((quiet (substring-no-properties
                  (agent-workspace--pulse-line (list :today 0 :working 1 :nap 0 :hand 0) 120 t))))
      (should (string-prefix-p "▾ ∑ pulse · ✓0 today · ▶1" quiet))
      (should-not (string-search "▲" quiet))
      (should-not (string-search "☾" quiet))))
  (should (equal (agent-workspace--pulse-plural "builder") "builders"))
  (should (equal (agent-workspace--pulse-plural "security") "security")))

(ert-deftest agent-workspace-pulse/its-log-on-its-bar-and-pane ()
  "From the crew's log: on its bar what the agents cost today, if it fits
whole (none in a narrow one); in its pane, waiting on you (the hands
today and over 7 days, answered in, the longest waiting now), who did
what hour by hour (a heatmap, a colour each, closed faint), the tokens and
cost by role (all of them last), per issue (its title; on none), a day;
each a component Agent UI draws."
  (let* ((log (list :hours (list :columns '("17" "18") :rows '("ada") :values '(("working" "closed")))
                    :hands (list :today 2 :week 5 :answered (cons 600 1800))
                    :usage (list :today '(3000 . 1.75)
                                 :roles '(("builder" 1000 0.5 6000 2.5) ("reviewer" 2000 1.25 2000 1.25))
                                 :issues '(("p-1" 6000 2.5) (nil 0 0.25)) :days '(("2026-12-18" . 1.75))
                                 :currency "USD")))
         (figures (list :today 3 :working 1 :nap 0 :hand 1 :known t :log log :spent '(3000 1.75 "USD")
                        :you (list :hands 1 :longest 300)
                        :costs '(("p-1" "Lex it" 6000 2.5) (nil nil 0 0.25))
                        :cost-days '(("Thu 17" . 0) ("Fri 18" . 1.754))
                        :days '(("Thu 17" . 0) ("Fri 18" . 3))))
         (components (agent-workspace--pulse-components figures "p-"))
         (component (lambda (id) (seq-find (lambda (c) (equal (plist-get c :id) id)) components))))
    (should (string-search "!1 · $1.75" (substring-no-properties (agent-workspace--pulse-line figures 120 nil t))))
    (should (equal (get-text-property (string-search "$1.75" (agent-workspace--pulse-line figures 120 nil t)) 'help-echo
                                      (agent-workspace--pulse-line figures 120 nil t))
                   "Spent today: $1.75, 3k tokens"))
    (should-not (string-search "$" (substring-no-properties (agent-workspace--pulse-line figures 34 nil t))))
    (should-not (string-search "$" (substring-no-properties
                                    (agent-workspace--pulse-line (plist-put (copy-sequence figures) :spent '(0 0 "USD"))
                                                                 120 nil t))))
    (should (equal (mapcar (lambda (c) (plist-get c :id)) components)
                   '("figures" "flow" "you" "hours" "days" "cost-roles" "cost-issues" "cost-days" "returns")))
    (should (equal (mapcar (lambda (figure) (list (plist-get figure :value) (plist-get figure :change)))
                           (plist-get (funcall component "you") :figures))
                   '((2 nil) (5 nil) ("10m" "p90 30m") ("5m" "1 hand"))))
    (let ((hours (funcall component "hours")))
      (should (equal (plist-get hours :type) "heatmap"))
      (should (equal (plist-get hours :values) '(("working" "closed"))))
      (should (equal (plist-get (plist-get hours :states) :closed) "faint")))
    (should (equal (plist-get (funcall component "cost-roles") :rows)
                   '(("builder" "1k" "$0.50" "6k" "$2.50") ("reviewer" "2k" "$1.25" "2k" "$1.25")
                     ("all" "3k" "$1.75" "8k" "$3.75"))))
    (should (equal (plist-get (funcall component "cost-issues") :rows)
                   '(("1" "6k" "$2.50" "Lex it") ("–" "0" "$0.25" "on no issue"))))
    (should (equal (plist-get (funcall component "cost-days") :values) '(0.0 1.75)))
    (dolist (c components)
      (should (stringp (agent-ui-render c (agent-ui-context :width 100)))))
    ;; Its log not read yet (its pane not shown when last worked out): "…".
    (let ((components (agent-workspace--pulse-components (plist-put (copy-sequence figures) :log nil) "p-")))
      (should (equal (plist-get (seq-find (lambda (c) (equal (plist-get c :id) "hours")) components) :text) "…"))))
  (should (equal (mapcar #'agent-workspace--pulse-tokens '(950 12345 999499 1234567 3400000000))
                 '("950" "12k" "999k" "1.2M" "3.4B")))
  (should (equal (agent-workspace--pulse-money 3.1 "EUR") "3.10 EUR")))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-pulse/last-on-the-stage ()
  "Its bar after every agent's, the hint below it when every pane is
folded; more agents than fit, those past the rows left out, the pulse
last, in view.  agent-workspace-pulse nil: no pulse."
  (let ((agents (mapcar (lambda (name) (agent-workspace-test-pulse--agent name "builder" 'desk))
                        '("a" "b" "c" "d"))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'always))
      (should (equal (agent-workspace--stack-entries agents 3) (list (nth 0 agents) (nth 1 agents) :pulse)))
      (should (equal (agent-workspace--stack-entries agents 9) (append agents '(:pulse)))))
    (cl-letf (((symbol-function 'agent-workspace--pulse-on-p) #'ignore))
      (should (equal (agent-workspace--stack-entries agents 3) agents))))
  (agent-workspace-test-pulse "stage"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-pulse--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t)))
        (should (equal (agent-workspace-test-pulse--stage)
                       '("ada · builder" " *bar · ken · stage*" " *bar · pulse · stage*")))
        (should (equal (window-total-height (get-buffer-window " *bar · pulse · stage*")) 1))
        (should (string-prefix-p "▸ ∑ pulse · ✓0 today"
                                 (with-current-buffer " *bar · pulse · stage*" (buffer-string))))
        (should (equal (get-text-property 6 'help-echo (with-current-buffer " *bar · pulse · stage*" (buffer-string)))
                       agent-workspace--pulse-help))
        ;; Every pane folded: the hint below the pulse.
        (with-current-buffer (agent-workspace-agent-buffer ada) (agent-workspace-toggle))
        (should (equal (agent-workspace-test-pulse--stage)
                       '(" *bar · ada · stage*" " *bar · ken · stage*" " *bar · pulse · stage*" "*stage · stage*")))
        ;; Off: none.
        (setopt agent-workspace-pulse nil)
        (should (equal (agent-workspace-test-pulse--stage)
                       '(" *bar · ada · stage*" " *bar · ken · stage*" "*stage · stage*")))
        (setopt agent-workspace-pulse t)
        ;; 12 agents in a frame 10 rows high (made so before they come: a
        ;; frame is never made smaller than its windows): the pulse in its
        ;; last row.
        (agent-workspace-test-frame-size 160 11)
        (agent-workspace-layout app)
        (agent-workspace-test-pulse--crew '("b1" "builder") '("b2" "builder") '("r1" "reviewer") '("r2" "reviewer")
                                          '("t1" "tester") '("t2" "tester") '("i1" "investigator")
                                          '("i2" "investigator") '("d1" "documenter") '("p1" "planner"))
        (agent-workspace-layout app)
        (let ((stage (agent-workspace-test-pulse--stage)))
          (should (equal (car (last stage)) " *bar · pulse · stage*"))
          (should (= (length stage) (window-total-height (frame-root-window))))
          (should (< (1- (length stage)) 12)))
        (ignore ken)))))

(ert-deftest agent-workspace-pulse/opened-as-an-agent-s-pane ()
  "RET, TAB or a click on its bar: its pane opens in place, the bars above
it, its line its header line, the cursor in it; TAB there folds it.  s
from the issue list opens it; an agent selected, it folds.  j on the
last agent's bar reaches it, j on it the first agent, k on it the last;
M-] and M-[ skip it."
  (agent-workspace-test-pulse "open"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-pulse--crew '("ada" "builder") '("ken" "builder"))))
      (let* ((app (agent-workspace-open t))
             (bar " *bar · pulse · open*")
             (pane "*pulse · open*")
             (on (lambda (buffer key)
                   (select-window (get-buffer-window buffer))
                   (with-current-buffer buffer
                     (call-interactively (key-binding (kbd key)))))))
        (funcall on bar "RET")
        (should (equal (agent-workspace-test-pulse--stage) (list " *bar · ada · open*" " *bar · ken · open*" pane)))
        (should (eq (window-buffer) (get-buffer pane)))
        (should (equal (window-parameter (selected-window) 'header-line-format)
                       '(:eval (agent-workspace--pulse-header-line))))
        (should (string-prefix-p "▾ ∑ pulse" (substring-no-properties (agent-workspace--pulse-header-line))))
        (should-not (agent-workspace--app-open app))
        (should (eq (agent-workspace--stage-open app) :pulse))
        ;; Its pane: Agent UI's components.
        (with-current-buffer pane
          (dolist (part '("Closed today" "Flow by role" "Oldest waiting" "Closed a day, the last 14 days"
                          "Sent back, the last 7 days"))
            (should (string-search part (buffer-string)))))
        ;; TAB there: folded, the cursor on its bar.
        (funcall on pane "TAB")
        (should (equal (agent-workspace-test-pulse--stage)
                       (list " *bar · ada · open*" " *bar · ken · open*" bar "*stage · open*")))
        (should (eq (window-buffer) (get-buffer bar)))
        ;; TAB on its bar, then a click: open.
        (funcall on bar "TAB")
        (should (eq (window-buffer) (get-buffer pane)))
        (agent-workspace-select ada t)
        (should (equal (agent-workspace-test-pulse--stage) (list "ada · builder" " *bar · ken · open*" bar)))
        (agent-workspace-line-click (list 'mouse-1 (list (get-buffer-window bar) 3 '(0 . 0) 0)))
        (should (eq (window-buffer) (get-buffer pane)))
        ;; s from the issue list.
        (agent-workspace-select ken)
        (funcall on (agent-workspace--issues-buffer project) "s")
        (should (eq (window-buffer) (get-buffer pane)))
        ;; j/k on the bars reach it; from it, the first and the last agent.
        (agent-workspace-select ken)
        (funcall on " *bar · ada · open*" "j")
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
        (agent-workspace-select ada)
        (funcall on " *bar · ken · open*" "j")
        (should (eq (window-buffer) (get-buffer pane)))
        (funcall on pane "TAB")
        (funcall on bar "j")
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (funcall on bar "k")
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))
        ;; M-]: from ken, the last, ada; never the pulse.
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-]"))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ada)))
        (call-interactively (cl-letf (((symbol-function 'display-graphic-p) #'always))
                              (key-binding (kbd "M-["))))
        (should (eq (window-buffer) (agent-workspace-agent-buffer ken)))))))

(ert-deftest agent-workspace-pulse/the-agent-keys-say-it-isn-t-one ()
  "On its bar or in its pane, the keys that act on an agent say it isn't
one, and do nothing; ?'s menu has s, the crew's pulse."
  (agent-workspace-test-pulse "keys"
    (pcase-let ((`(,ada) (agent-workspace-test-pulse--crew '("ada" "builder"))))
      (agent-workspace-open t)
      (dolist (buffer '(" *bar · pulse · keys*" "*pulse · keys*"))
        (when (equal buffer "*pulse · keys*")
          (agent-workspace--pulse-open (agent-workspace--app project)))
        (with-current-buffer buffer
          (dolist (key '("i" "K" "r" "Z" "X" "e" "d" "M" "I" "L" "#" "v" "V"))
            (let ((command (key-binding (kbd key))))
              (should command)
              (should (string-match-p "isn.t an agent"
                                      (cadr (should-error (call-interactively command) :type 'user-error))))))))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (seq-some (lambda (row) (and (equal (caar (car row)) "s") (equal (cadr row) "the crew's pulse")))
                        (cdr (assoc "The app" (agent-workspace--help-groups agent-workspace-bar-mode-map))))))))

(ert-deftest agent-workspace-pulse/its-pane-from-bd ()
  "Its pane from bd's answers (the stand-in's), read in the background:
the issues closed over its days (bd list --brief), the issue list's,
and, its pane shown, the histories of those changed over the week, the
work sent back among them; its line with them."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-pulse "from-bd"
      (agent-workspace-test-pulse--crew '("ada" "builder") '("rex" "reviewer"))
      (let* ((now (float-time))
             (at (lambda (hours) (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- now (* hours 3600)) t)))
             (event (lambda (hours label) (list :event_type "label_added" :comment (concat "Added label: " label)
                                                :created_at (funcall at hours)))))
        (agent-workspace-test-stand-in-bd-init)
        (write-region
         (json-serialize
          (list :next 100
                :issues (vector (list :id "demo-1" :title "Lex it" :status "closed" :issue_type "task" :labels ["build"]
                                      :created_at (funcall at 3) :started_at (funcall at 2) :closed_at (funcall at 1.5)
                                      :updated_at (funcall at 1.5)
                                      :events (vector (funcall event 3 "build") (funcall event 2.5 "review")
                                                      (funcall event 2 "build")))
                                (list :id "demo-2" :title "Parse it" :status "open" :issue_type "task" :labels ["review"]
                                      :created_at (funcall at 1) :updated_at (funcall at 1)))))
         nil ".beads/stand-in.json" nil 'silent)
        (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-pulse--refresh))
          (let ((app (agent-workspace-open t)))
            (agent-workspace--issues-refresh project)
            (agent-workspace--pulse-open app t)
            (let ((pane (agent-workspace--pulse-buffer project)))
              (should (agent-workspace-test-wait-for
                       (lambda ()
                         (and (buffer-local-value 'agent-workspace--pulse-closed-day pane)
                              (not (agent-workspace--pulse-reading-p pane))
                              (plist-get (agent-workspace--pulse-figures-of project) :returns)))))
              (should (equal (mapcar #'cdr (plist-get (agent-workspace--pulse-figures-of project) :returns))
                             '(("demo-1" "Lex it" "reviewer" "builder"))))
              (with-current-buffer pane
                (dolist (part '("Closed today" "Flow by role" "Sent back, the last 7 days"))
                  (should (string-search part (buffer-string))))
                (should-not (string-search "reading bd's history" (buffer-string)))
                (should (string-search (format "%s · ⏱30m"
                                               (if (equal (agent-workspace--pulse-day (- now 5400))
                                                          (agent-workspace--pulse-day nil))
                                                   "✓1 today"
                                                 "✓0 today"))
                                       (substring-no-properties (agent-workspace--pulse-line-of project 120)))))
              ;; Its history kept with when it last changed: read again once
              ;; that's another.
              (should (equal (car (gethash "demo-1" (buffer-local-value 'agent-workspace--pulse-history pane)))
                             (funcall at 1.5))))))))))

(provide 'agent-workspace-pulse-tests)

;;; agent-workspace-pulse-tests.el ends here
