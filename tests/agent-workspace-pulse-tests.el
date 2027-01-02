;;; agent-workspace-pulse-tests.el --- Tests for Agent workspace: the crew's pulse  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-pulse.el: the crew's pulse.  Its figures from bd's
;; answers and the crew (the issues closed, claimed → closed and filed →
;; closed, the flow by role, the worst bottleneck and stall, your hands, the work sent
;; back from bd's history, a ready issue's wait from when it became ready,
;; its history read for its bar), its line, its bar last on the stage and in view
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
runs), at the desk, none looping (a loop would claim the test's issues);
the minimap off, the room closed; bd not run unless BODY binds
`agent-workspace--issues-refresh' back."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-pulse--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace-loop nil)
            (agent-workspace-pulse t)
            (agent-workspace-minimap nil))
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

(defun agent-workspace-test-pulse--happened (time type &optional value)
  "A bd history event of TYPE at TIME (\"2026-12-18 10:00\"), VALUE its new
value as bd writes it (\"{\\\"status\\\":\\\"open\\\"}\")."
  (list (cons 'event_type type) (cons 'new_value (or value ""))
        (cons 'created_at (agent-workspace-test-pulse--iso time))))

;; ====== ITS FIGURES ======

(ert-deftest agent-workspace-pulse/a-role-in-its-colour ()
  "A role as the pulse names it, its icon and name in its colour: one of the
theme's or one of the agent workspace's own."
  (dolist (colour '("yellow" "orange"))
    (let ((label (agent-workspace--pulse-role-label "builder" (list (list "builder" :glyph "▶" :colour colour))))
          (fg (face-foreground (agent-workspace-colour-face colour) nil t)))
      (should (stringp fg))
      (should (equal (get-text-property (string-search "builder" label) 'face label)
                     (list (list :foreground fg) 'bold))))))

(ert-deftest agent-workspace-pulse/a-role-s-colour-lost-in-the-background ()
  "A role whose colour is lost in the theme's background: its icon and its
name in one that can be read."
  (dolist (part '("▶" "builder"))
    (agent-workspace-test-role-colours-seen
     (lambda (colour)
       (let* ((label (agent-workspace--pulse-role-label
                      "builder" (list (list "builder" :glyph "▶" :colour colour))))
              (face (get-text-property (string-search part label) 'face label)))
         (plist-get (if (keywordp (car face)) face (car face)) :foreground))))))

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
agents working (one waiting on its background work too: its bar's ▶),
napping, with a hand; the flow by role (its busy agents, the one waiting
too), the bottleneck the role whose ready issues wait longest with none
of its agents free (not one whose agent is free, nor one with no agent);
your hands and the longest waiting; the work sent back over the week,
newest first."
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
                       ;; A note on r-2 at 17:00: its wait goes on.
                       :updated (list (cons "r-2" (agent-workspace-test-pulse--iso "2026-12-18 17:00")))
                       :issues (list (list :id "w-1" :title "On it"))))
           (ada (agent-workspace-test-pulse--agent "ada" "builder" 'working))
           (ken (agent-workspace-test-pulse--agent "ken" "builder" 'desk))
           ;; Waiting on a command it left running: working, busy.
           (rex (agent-workspace-test-pulse--agent "rex" "reviewer" 'waiting))
           (rob (agent-workspace-test-pulse--agent "rob" "reviewer" 'hand))
           (tim (agent-workspace-test-pulse--agent "tim" "tester" 'nap))
           (hands (make-hash-table :test #'eq :weakness 'key))
           (history (make-hash-table :test #'equal)))
      (puthash rob (- now 600) hands)
      (puthash "c-3" (list :updated "x"
                           :returns (list (list (- now 3600) "reviewer" "builder")
                                          ;; Before the week: left out.
                                          (list (agent-workspace-test-pulse--time "2026-12-01 10:00") "tester" "builder")))
               history)
      (puthash "w-1" (list :updated "y" :returns (list (list (- now 60) "tester" "builder"))) history)
      ;; r-1 handed on to the reviewers at 16:00 (its history says): it
      ;; waits from then.
      (puthash "r-1" (list :updated "z"
                           :ready (list :opened (agent-workspace-test-pulse--time "2026-12-18 10:00")
                                        :labelled (list (cons "build" (agent-workspace-test-pulse--time "2026-12-18 10:00"))
                                                        (cons "review" (agent-workspace-test-pulse--time "2026-12-18 16:00")))))
               history)
      (let* ((figures (agent-workspace--pulse-figures
                       project (list :closed closed :known t :data data :agents (list ada ken rex rob tim)
                                     :hands hands :history history :now now
                                     :stalls (list (list :agent rex :issue "r-0" :on "make test" :seconds 1300)))))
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
        (should (equal (substring-no-properties (agent-workspace--pulse-states figures)) "▶2 ☾1 !1"))
        ;; The builders: ken at the desk, free; the reviewers both busy.
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "builder") key))
                               '(:agents :busy :ready :working :done :waiting))
                       '(2 1 1 1 3 nil)))
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "reviewer") key))
                               '(:agents :busy :ready :working :done :waiting))
                       '(2 2 2 0 0 t)))
        ;; Each since when; no pace, two claimed and closed.
        (should (equal (plist-get (funcall row "reviewer") :since)
                       (list (cons "r-1" (agent-workspace-test-pulse--time "2026-12-18 16:00"))
                             (cons "r-2" (agent-workspace-test-pulse--time "2026-12-18 12:00")))))
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "reviewer") key)) '(:running :pace)) '(2 nil)))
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
        ;; The stalls as worked out (stalls.el).
        (should (eq (plist-get (car (plist-get figures :stalls)) :agent) rex))
        (should (equal (mapcar #'cdr (plist-get figures :returns))
                       '(("w-1" "On it" "tester" "builder") ("c-3" "Issue c-3" "reviewer" "builder"))))
        ;; A free reviewer: no bottleneck.
        (setf (agent-workspace-agent-state rob) 'done)
        (should-not (plist-get (agent-workspace--pulse-figures
                                project (list :closed closed :data data :agents (list ada ken rex rob tim)
                                              :hands hands :history history :now now))
                               :bottleneck))))))

(ert-deftest agent-workspace-pulse/when-a-ready-issue-became-ready ()
  "A ready issue waits from when it became ready for its role, the latest
of: filed, its last blocker closed, a blocks dependency dropped while its
blocker was open, reopened, set back to open (released by its agent),
its role's label added (handed on to it).  A note, a claim, another
role's label, a related dependency dropped: none of them.  Its history
unread: filed, or its last blocker closed."
  (let* ((time #'agent-workspace-test-pulse--time)
         (event #'agent-workspace-test-pulse--happened)
         (label #'agent-workspace-test-pulse--event)
         (closes (make-hash-table :test #'equal))
         (issue (list :id "b-1" :created (agent-workspace-test-pulse--iso "2026-12-18 09:00")))
         ;; EVENTS oldest first; bd lists the newest first.
         (since (lambda (issue events)
                  (agent-workspace--pulse-ready-since
                   issue '("build") closes (and events (agent-workspace--pulse-readiness (reverse events)))))))
    (puthash "x-1" (funcall time "2026-12-18 11:00") closes)
    (puthash "x-2" (funcall time "2026-12-18 10:00") closes)
    (should (= (funcall since issue nil) (funcall time "2026-12-18 09:00")))
    ;; Blocked by x-2 till 10:00, by x-1 till 11:00; x-9 closed before the
    ;; pulse's days.
    (should (= (funcall since (append issue '(:blocks ("x-2" "x-1" "x-9"))) nil)
               (funcall time "2026-12-18 11:00")))
    (let ((events (list (funcall event "2026-12-18 09:00" "created")
                        (funcall label "2026-12-18 09:00" "Added label: build")
                        (funcall event "2026-12-18 12:00" "updated" "{\"notes\":\"a note\"}"))))
      ;; A note: not ready again.
      (should (= (funcall since issue events) (funcall time "2026-12-18 09:00")))
      ;; Claimed at 13:00, released at 14:00.
      (setq events (append events (list (funcall event "2026-12-18 13:00" "claimed"
                                                 "{\"assignee\":\"ada\",\"status\":\"in_progress\"}")
                                        (funcall event "2026-12-18 14:00" "status_changed"
                                                 "{\"assignee\":\"\",\"status\":\"open\"}"))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 14:00")))
      ;; Closed, reopened at 15:00.
      (setq events (append events (list (funcall event "2026-12-18 14:30" "closed" "Done")
                                        (funcall event "2026-12-18 15:00" "reopened"))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 15:00")))
      ;; Another role's label: not handed on to the builders.
      (setq events (append events (list (funcall label "2026-12-18 16:00" "Added label: review"))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 15:00")))
      ;; Their label again, at 17:00: handed back to them.
      (setq events (append events (list (funcall label "2026-12-18 17:00" "Added label: build"))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 17:00")))
      ;; Its status set to blocked, then open again at 18:00.
      (setq events (append events (list (funcall event "2026-12-18 17:30" "status_changed" "{\"status\":\"blocked\"}")
                                        (funcall event "2026-12-18 18:00" "status_changed" "{\"status\":\"open\"}"))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 18:00"))))
    ;; Dependencies dropped: on x-3 (open) at 12:00, ready then; on x-2,
    ;; closed at 10:00, at 12:30, and a related one at 13:00: nothing.
    (let ((events (list (funcall event "2026-12-18 09:00" "created")
                        (funcall event "2026-12-18 09:00" "dependency_added" "Added dependency: b-1 blocks x-3")
                        (funcall event "2026-12-18 09:00" "dependency_added" "Added dependency: b-1 blocks x-2")
                        (funcall event "2026-12-18 09:00" "dependency_added" "Added dependency: b-1 related x-4")
                        (funcall event "2026-12-18 12:00" "dependency_removed" "Removed dependency on x-3")
                        (funcall event "2026-12-18 12:30" "dependency_removed" "Removed dependency on x-2")
                        (funcall event "2026-12-18 13:00" "dependency_removed" "Removed dependency on x-4"))))
      (should (equal (plist-get (agent-workspace--pulse-readiness (reverse events)) :unblocked)
                     (list (cons "x-3" (funcall time "2026-12-18 12:00"))
                           (cons "x-2" (funcall time "2026-12-18 12:30")))))
      (should (= (funcall since issue events) (funcall time "2026-12-18 12:00"))))))

(ert-deftest agent-workspace-pulse/its-oldest-wait-since-ready ()
  "A role's oldest wait, on its bar and in the flow by role, from when its
ready issues became ready: one filed at 19:49 but blocked by one closed at
22:16 has waited 2m by 22:18, not 2h 29m; one filed at 20:48, a note on it
at 22:00, 1h 30m: the oldest."
  (with-temp-buffer
    (let* ((project (agent-workspace-test-pulse--project "since-ready"))
           (now (agent-workspace-test-pulse--time "2026-12-18 22:18"))
           (closed (list (agent-workspace-test-pulse--closed "g-4" '("build") "2026-12-18 19:49"
                                                             "2026-12-18 21:30" "2026-12-18 22:16")))
           (data (list :ready (list (list :id "g-5" :role "builder" :labels '("build") :blocks '("g-4")
                                          :created (agent-workspace-test-pulse--iso "2026-12-18 19:49"))
                                    (list :id "m-8" :role "builder" :labels '("build")
                                          :created (agent-workspace-test-pulse--iso "2026-12-18 20:48")))
                       :updated (list (cons "g-5" (agent-workspace-test-pulse--iso "2026-12-18 19:51"))
                                      (cons "m-8" (agent-workspace-test-pulse--iso "2026-12-18 22:00")))))
           (figures (agent-workspace--pulse-figures
                     project (list :closed closed :known t :data data
                                   :agents (list (agent-workspace-test-pulse--agent "linus" "builder" 'working))
                                   :hands (make-hash-table :test #'eq :weakness 'key)
                                   :history (make-hash-table :test #'equal) :now now)))
           (row (plist-get figures :bottleneck)))
      (should (equal (plist-get row :role) "builder"))
      (should (= (plist-get row :oldest) (* 90 60.0)))
      (should (string-search "builders: 2 waiting, oldest 1h"
                             (substring-no-properties (agent-workspace--pulse-line figures 160))))
      (should (equal (substring-no-properties
                      (nth 6 (car (plist-get (agent-workspace-test-pulse--child
                                              (agent-workspace--pulse-flow-box figures) "flow")
                                             :rows))))
                     "1h 30m")))))

(ert-deftest agent-workspace-pulse/when-a-role-s-issues-clear ()
  "When a role's ready and in-progress issues clear at its pace (its median
claimed → closed over the week), its agents running each on one at a
time: 4 issues, 1 builder, 18m each, ~1h 10m, ~35m with 2 (no max, its
issues waiting).  At its max, no more; none running, with one
alone; fewer than 3 claimed and closed over the week, \"–\".  The
bottleneck's text on the bar says it."
  (should (= (agent-workspace--pulse-clears 4 1 1080) 4320))
  (should (= (agent-workspace--pulse-clears 3 2 1080) 2160))
  (should (equal (mapcar #'agent-workspace--pulse-estimate '(4320 2160 60 5400 90000))
                 '("~1h 10m" "~35m" "~5m" "~1h 30m" "~1d 1h")))
  (with-temp-buffer
    (let* ((project (let ((dir (agent-workspace-test-pulse--project "clears")))
                      (make-directory (expand-file-name ".agent-workspace/roles/" dir) t)
                      (write-region "---\ndescription: tests\nlabels: test\nmax: 2\n---\nTest.\n" nil
                                    (expand-file-name ".agent-workspace/roles/tester.md" dir))
                      dir))
           (now (agent-workspace-test-pulse--time "2026-12-18 18:00"))
           (closed (list
                    ;; The builders: 18m, 18m, 30m, 10m: 18m; one never claimed.
                    (agent-workspace-test-pulse--closed "b-1" '("build") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:18")
                    (agent-workspace-test-pulse--closed "b-2" '("build") "2026-12-17 08:00" "2026-12-17 10:00" "2026-12-17 10:18")
                    (agent-workspace-test-pulse--closed "b-3" '("build") "2026-12-16 08:00" "2026-12-16 11:00" "2026-12-16 11:30")
                    (agent-workspace-test-pulse--closed "b-4" '("build") "2026-12-15 08:00" "2026-12-15 12:00" "2026-12-15 12:10")
                    (agent-workspace-test-pulse--closed "b-5" '("build") "2026-12-15 08:00" nil "2026-12-15 13:00")
                    ;; Before the week: not its pace.
                    (agent-workspace-test-pulse--closed "b-6" '("build") "2026-12-08 08:00" "2026-12-08 09:00" "2026-12-08 19:00")
                    ;; The testers: 20m each.
                    (agent-workspace-test-pulse--closed "t-1" '("test") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:20")
                    (agent-workspace-test-pulse--closed "t-2" '("test") "2026-12-17 08:00" "2026-12-17 09:00" "2026-12-17 09:20")
                    (agent-workspace-test-pulse--closed "t-3" '("test") "2026-12-16 08:00" "2026-12-16 09:00" "2026-12-16 09:20")
                    ;; The investigators: 45m each.
                    (agent-workspace-test-pulse--closed "i-1" '("investigation") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:45")
                    (agent-workspace-test-pulse--closed "i-2" '("investigation") "2026-12-17 08:00" "2026-12-17 09:00" "2026-12-17 09:45")
                    (agent-workspace-test-pulse--closed "i-3" '("investigation") "2026-12-16 08:00" "2026-12-16 09:00" "2026-12-16 09:45")
                    ;; The reviewers: two alone, too few.
                    (agent-workspace-test-pulse--closed "r-1" '("review") "2026-12-18 08:00" "2026-12-18 09:00" "2026-12-18 09:20")
                    (agent-workspace-test-pulse--closed "r-2" '("review") "2026-12-17 08:00" "2026-12-17 09:00" "2026-12-17 09:20")))
           (ready (lambda (id role label)
                    (list :id id :role role :labels (list label)
                          :created (agent-workspace-test-pulse--iso "2026-12-18 17:00"))))
           (data (list :ready (list (plist-put (funcall ready "b-7" "builder" "build") :created
                                               (agent-workspace-test-pulse--iso "2026-12-18 16:00"))
                                    (funcall ready "b-8" "builder" "build") (funcall ready "b-9" "builder" "build")
                                    (funcall ready "t-4" "tester" "test")
                                    (funcall ready "i-4" "investigator" "investigation")
                                    (funcall ready "i-5" "investigator" "investigation")
                                    (funcall ready "r-3" "reviewer" "review"))
                       :doing (list (list :id "b-10" :labels '("build"))
                                    (list :id "t-5" :labels '("test")) (list :id "t-6" :labels '("test")))))
           ;; One builder running, one asleep; two testers, their max here.
           (agents (list (agent-workspace-test-pulse--agent "linus" "builder" 'working)
                         (agent-workspace-test-pulse--agent "sam" "builder" 'asleep)
                         (agent-workspace-test-pulse--agent "tess" "tester" 'working)
                         (agent-workspace-test-pulse--agent "tom" "tester" 'working)
                         (agent-workspace-test-pulse--agent "rex" "reviewer" 'working)))
           (figures (agent-workspace--pulse-figures
                     project (list :closed closed :known t :data data :agents agents
                                   :hands (make-hash-table :test #'eq :weakness 'key)
                                   :history (make-hash-table :test #'equal) :now now)))
           (row (lambda (role) (seq-find (lambda (row) (equal (plist-get row :role) role))
                                         (plist-get figures :roles))))
           (flow (plist-get (agent-workspace-test-pulse--child (agent-workspace--pulse-flow-box figures) "flow") :rows))
           (clears-in (lambda (role)
                        (substring-no-properties
                         (nth 7 (seq-find (lambda (cells) (string-search role (substring-no-properties (car cells))))
                                          flow))))))
      ;; The builders: 3 ready and 1 in progress, linus alone running.
      (should (= (plist-get (funcall row "builder") :clears) (* 72 60.0)))
      (should (equal (plist-get (funcall row "builder") :clears-with) (cons 2 (* 36 60.0))))
      (should (equal (funcall clears-in "builder") "~1h 10m, ~35m with 2"))
      ;; The testers at their max (2): 3 issues, 2 rounds of 20m.
      (should (equal (funcall clears-in "tester") "~40m"))
      ;; The investigators: none running, with one.
      (should-not (plist-get (funcall row "investigator") :clears))
      (should (equal (funcall clears-in "investigator") "~1h 30m with 1"))
      ;; The reviewers: too few closed to know their pace.
      (should (= (plist-get (funcall row "reviewer") :median) (* 20 60.0)))
      (should (equal (funcall clears-in "reviewer") "–"))
      ;; The bottleneck: the builders, none of them free, b-7 waiting longest.
      (should (eq (plist-get figures :bottleneck) (funcall row "builder")))
      (let ((line (agent-workspace--pulse-line figures 200)))
        (should (string-search "builders: 3 waiting, oldest 2h, clears in ~1h 10m"
                               (substring-no-properties line)))
        (should (string-search "with 2 builders, they'd clear in ~35m"
                               (get-text-property (string-search "builders" line) 'help-echo line))))
      ;; A role a row, none of yours.
      (should (= (length flow) (length (plist-get figures :roles)))))))

;; ====== ITS LINE ======

(ert-deftest agent-workspace-pulse/its-line ()
  "Its bar: ▸, its avatar (a heartbeat, ▌∿ in a terminal), pulse, closed
today, the median claimed → closed, the agents working, napping and with
a hand (none left out); on its right the worst bottleneck in the warning colour, nothing when none.
Open: ▾."
  (let* ((figures (list :today 32 :claimed (cons 900 2160) :working 14 :nap 6 :hand 3
                        :bottleneck (list :role "reviewer" :ready 5 :oldest 7300)))
         (line (agent-workspace--pulse-line figures 120 nil t))
         (text (substring-no-properties line)))
    (should (string-prefix-p "▸ ▌∿ pulse · ✓32 today · ⏱15m · ▶14 ☾6 !3" text))
    (should (string-match-p "⚠ reviewers: 5 waiting, oldest 2h *\\'" text))
    (should (memq 'warning (ensure-list (get-text-property (string-search "⚠" line) 'face line))))
    ;; Its avatar its own (a heartbeat), no agent's initial.
    (should (string-prefix-p "▸ ▌∿ " text))
    (let ((quiet (substring-no-properties
                  (agent-workspace--pulse-line (list :today 0 :working 1 :nap 0 :hand 0) 120 t))))
      (should (string-prefix-p "▾ ▌∿ pulse · ✓0 today · ▶1" quiet))
      (should-not (string-search "⚠" quiet))
      (should-not (string-search "☾" quiet)))
    ;; In the GUI each icon's blank kept: a gap between it and its figure
    ;; (it touched it, doom-pbk.225).
    (let ((agent-workspace--nerd-font nil))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always))
        (should (string-search "pulse · ✓ 32 today · ⏱ 15m · ▶ 14 ☾ 6 ! 3"
                               (substring-no-properties (agent-workspace--pulse-line figures 120 nil t)))))))
  (should (equal (agent-workspace--pulse-plural "builder") "builders"))
  (should (equal (agent-workspace--pulse-plural "security") "security")))

(ert-deftest agent-workspace-pulse/its-line-says-the-worst-stall-first ()
  "The worst stall on its bar's right, in the warning colour, before the
bottleneck (it needs you sooner): \"⧗ linus: stalled 22m, tests/run.sh
all\", what it's on cut short; both when they fit beside the rest, else
the stall alone; hovered, why."
  (let* ((linus (agent-workspace--make-agent :name "linus" :role "builder" :state 'waiting :project "/x/"))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :state 'working :project "/x/"))
         (stalls (list (list :agent linus :issue "p-1" :on "tests/run.sh all" :seconds 1320)
                       (list :agent ada :issue "p-2" :on "make lint" :seconds 1260 :command t)))
         (figures (list :today 32 :claimed (cons 900 2160) :working 14 :nap 6 :hand 3 :stalls stalls
                        :bottleneck (list :role "reviewer" :ready 5 :oldest 7300)))
         (line (agent-workspace--pulse-line figures 160 nil t))
         (text (substring-no-properties line)))
    (should (string-match-p "⧗ linus: stalled 22m, tests/run.sh all  ⚠ reviewers: 5 waiting, oldest 2h *\\'" text))
    (should (memq 'warning (ensure-list (get-text-property (string-search "⧗" line) 'face line))))
    (should (string-match-p "no progress on p-1 for 22m"
                            (get-text-property (string-search "linus" line) 'help-echo line)))
    ;; Too narrow for both: the stall alone.
    (let ((narrow (substring-no-properties (agent-workspace--pulse-line figures 100 nil t))))
      (should (string-match-p "⧗ linus: stalled 22m, tests/run.sh all *\\'" narrow))
      (should-not (string-search "reviewers" narrow)))
    ;; No bottleneck: the stall alone; no stall: the bottleneck alone.
    (should (string-match-p "tests/run.sh all *\\'"
                            (substring-no-properties
                             (agent-workspace--pulse-line (plist-put (copy-sequence figures) :bottleneck nil) 160 nil t))))
    (should-not (string-search "⧗" (substring-no-properties
                                    (agent-workspace--pulse-line (plist-put (copy-sequence figures) :stalls nil) 160 nil t))))
    ;; A long command cut short; a command run long said so on hover.
    (let ((long (agent-workspace--pulse-stall (list :agent ada :issue "p-2" :seconds 1260 :command t
                                                    :on (make-string 80 ?x)))))
      (should (string-match-p "\\`⧗ ada: stalled 21m, x+…\\'" (substring-no-properties long)))
      (should (string-match-p "much longer than it usually takes" (get-text-property 0 'help-echo long))))))

(defun agent-workspace-test-pulse--figures ()
  "A pulse's figures: a crew of ada and ken (builders), rex (a reviewer,
its hand raised), the reviewers the bottleneck, a log's hours, hands and
usage, the issues closed, sent back; the agents' rows, rex first."
  (let* ((ada (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'working :project "/x/"
                                           :issue "p-1" :issue-title "Lex it"))
         (ken (agent-workspace--make-agent :name "ken" :role "builder" :colour "green" :state 'nap :project "/x/"
                                           :loop t))
         (rex (agent-workspace--make-agent :name "rex" :role "reviewer" :colour "magenta" :state 'hand :project "/x/"))
         (specs '(("builder" :icon "md-hammer" :glyph "▶" :colour "yellow") ("reviewer" :icon "md-eye" :glyph "◉")))
         (rows (list (list :role "builder" :spec (cdar specs) :members (list ada ken) :agents 2 :busy 1 :ready 2
                           :working 1 :done 3 :median 900 :oldest 600)
                     (list :role "reviewer" :spec (cdadr specs) :members (list rex) :agents 1 :busy 1 :ready 5
                           :working 0 :done 1 :median 1200 :oldest 7300 :waiting t))))
    (list :today 3 :week 21 :known t :claimed (cons 900 2400) :filed (cons 3600 30000) :working 1 :nap 1 :hand 1
          :agents (list ada ken rex) :specs specs :roles rows :bottleneck (cadr rows)
          :crew (list (list :agent rex :closed nil :seconds 300 :tokens 2000 :cost 1.25)
                      (list :agent ada :issues '(("p-1" . "Lex it")) :closed '("p-1" "p-4") :seconds 900
                            :tokens 1000 :cost 0.5)
                      (list :agent ken :closed nil :seconds nil :tokens nil :cost nil))
          :you (list :hands 1 :longest 300) :raised (list (cons rex 300)) :busiest (cons "Tue 15" 9)
          :days '(("Thu 17" . 0) ("Fri 18" . 3)) :cost-days '(("Thu 17" . 0) ("Fri 18" . 1.754))
          :log (list :hours (list :columns '("17" "18" "19") :closed '(nil nil t)
                                  :rows '(("reviewer" (0.5 "rex") nil nil) ("builder" (2.0 "ada" "ken") (0.01 "ada") nil))
                                  :coordinator '((0.25 "merge") nil nil) :you '(nil (1.0 "rex") nil))
                     :issue-times (list :issues 2 :seconds 3600.0 :steps '("publish" "merge" "load")
                                        :parts '(((wait . "builder") . 1800.0) ((work . "builder") . 900.0)
                                                 (coordinator . 600.0) ((work . "reviewer") . 290.0) (nobody . 10.0)))
                     :hands (list :today 2 :week 5 :answered (cons 600 1800))
                     :usage (list :today '(3000 . 1.75)
                                  :roles '(("builder" 1000 0.5 6000 2.5 ("ada" "ken")) ("reviewer" 2000 1.25 2000 1.25 ("rex")))
                                  :issues '(("p-1" 6000 2.5 ("ada")) (nil 0 0.25 ("rex")))
                                  ;; ken, a reviewer on p-1 too; one gone since.
                                  :issue-roles '(("p-1" "builder" "reviewer") (nil "reviewer"))
                                  :days '(("2026-12-18" . 1.75)) :currency "USD"))
          :spent '(3000 1.75 "USD")
          :costs '(("p-1" "Lex it" 6000 2.5 ("ada")) (nil nil 0 0.25 ("rex")))
          :returns (list (list (float-time) "p-3" "Parse it" "reviewer" "builder")))))

(defun agent-workspace-test-pulse--child (component id)
  "COMPONENT's child (a panel's, at any depth) whose id is ID, or COMPONENT."
  (if (equal (plist-get component :id) id)
      component
    (seq-some (lambda (child) (agent-workspace-test-pulse--child child id)) (plist-get component :children))))

(ert-deftest agent-workspace-pulse/its-pane-tiles-boxes-and-avatars ()
  "Its pane as agent-workflow's run pane: tiles on top (closed today,
claimed → closed, filed → closed, waiting on you, spent today), then a box
for each part titled with what it is and how many: waiting on you first
\(the hands, answered in, the hands raised now with their agents'
avatars), the flow by role (a role its icon and name, ⚠ the bottleneck's,
its agents' avatars and how many are busy), at work by role hour by hour, where an
issue's time goes, closed and cost a day side by side, the tokens and cost by role and per issue (the
roles whose turns they were, no agent), sent back.  Each drawn by Agent
UI; its log not read yet, \"…\"."
  (let* ((figures (agent-workspace-test-pulse--figures))
         (components (agent-workspace--pulse-components figures "p-" 100))
         (find (lambda (id) (seq-some (lambda (c) (agent-workspace-test-pulse--child c id)) components)))
         (cell (lambda (id row column) (substring-no-properties (nth column (nth row (plist-get (funcall find id) :rows)))))))
    (should (equal (mapcar (lambda (c) (plist-get c :id)) components)
                   '("figures" "you-box" "stalls-box" "flow-box" "crew-box" "hours-box" "time-box" "charts" "cost-roles-box"
                     "cost-issues-box" "returns-box")))
    (should (equal (mapcar (lambda (figure) (list (plist-get figure :label) (plist-get figure :value) (plist-get figure :change)))
                           (plist-get (funcall find "figures") :figures))
                   '(("Closed today" 3 "21 in 7 days") ("Claimed → closed" "15m" "p90 40m") ("Filed → closed" "1h" "p90 8h 20m")
                     ("Waiting on you" 1 "longest 5m") ("Spent today" "$1.75" "3k tokens"))))
    (should (equal (mapcar (lambda (id) (plist-get (funcall find id) :title))
                           '("flow-box" "you-box" "hours-box" "days-box" "cost-days-box" "cost-roles-box"))
                   '("Flow by role · 2 roles" "Waiting on you · 1 hand now" "At work by role · the last 24 hours"
                     "Closed a day · 14 days · busiest Tue 15: 9" "Cost a day · $1.75 in 14 days"
                     "Tokens and cost by role · $1.75 today")))
    ;; The flow: icons, names, the bottleneck's ⚠; avatars (▌A in a
    ;; terminal), how many busy; a role a row, no row of yours (its "no
    ;; hands" in Ready, meant for issues): the hands are Waiting on you's.
    (should (equal (funcall cell "flow" 0 0) "▶ builder"))
    (should (equal (funcall cell "flow" 1 0) "◉ reviewer ⚠"))
    (should (equal (funcall cell "flow" 0 1) "▌A ▌K 1/2"))
    (should (= (length (plist-get (funcall find "flow") :rows)) 2))
    (should (equal (funcall cell "hands" 0 0) "▌R rex"))
    ;; Roles, no agents: the "all" row as long as the others.
    (should (equal (plist-get (funcall find "cost-roles") :columns)
                   '("Role" "Tokens today" "Cost today" "Tokens, 7 days" "Cost, 7 days")))
    (should (equal (mapcar (lambda (row) (mapcar #'substring-no-properties row)) (plist-get (funcall find "cost-roles") :rows))
                   '(("▶ builder" "1k" "$0.50" "6k" "$2.50") ("◉ reviewer" "2k" "$1.25" "2k" "$1.25")
                     ("all" "3k" "$1.75" "8k" "$3.75"))))
    (should (equal (plist-get (funcall find "cost-issues") :columns) '("Issue" "Roles" "Tokens" "Cost" "Title")))
    (should (equal (funcall cell "cost-issues" 0 1) "▶ builder ◉ reviewer"))
    (should (equal (funcall cell "cost-issues" 1 1) "◉ reviewer"))
    (should (equal (funcall cell "cost-issues" 1 4) "on no issue"))
    (should (equal (funcall cell "returns" 0 2) "◉ reviewer → ▶ builder"))
    (should (equal (plist-get (funcall find "cost-days") :values) '(0.0 1.75)))
    ;; Lines from 0, whatever their lowest value.
    (dolist (id '("days" "cost-days"))
      (should (equal (plist-get (funcall find id) :kind) "line"))
      (should (equal (plist-get (funcall find id) :min) 0))
      (should (equal (plist-get (funcall find id) :labels) '("Thu 17" "Fri 18"))))
    (dolist (c components)
      (should (stringp (agent-ui-render c (agent-ui-context :width 100)))))
    ;; Waiting on you first under the tiles with no hand raised too, and
    ;; with agents stalled.
    (dolist (figures (list (plist-put (copy-sequence figures) :raised nil)
                           (plist-put (copy-sequence figures) :stalls
                                      (list (list :agent (car (plist-get figures :agents)) :issue "p-1" :on "Read lexer.el"
                                                  :seconds 1320)))))
      (should (equal (mapcar (lambda (c) (plist-get c :id))
                             (seq-take (agent-workspace--pulse-components figures "p-" 100) 3))
                     '("figures" "you-box" "stalls-box"))))
    ;; Its log not read yet (its pane not shown when last worked out): "…".
    (let ((components (agent-workspace--pulse-components (plist-put (copy-sequence figures) :log nil) "p-" 100)))
      (should (equal (plist-get (seq-some (lambda (c) (agent-workspace-test-pulse--child c "hours")) components) :text)
                     "…")))))

(ert-deftest agent-workspace-pulse/its-stalls-box ()
  "The agents stalled in a box of their own, after your hands': an agent a
row, the longest first, its avatar and name, its issue (its prefix left
out), for how long in the warning colour, what it's on (a command run
long: how long it usually takes); none, a line saying so (the set time
0: none told)."
  (let* ((figures (agent-workspace-test-pulse--figures))
         (agents (plist-get figures :agents))
         (stalled (plist-put (copy-sequence figures) :stalls
                             (list (list :agent (car agents) :issue "p-1" :on "tests/run.sh all" :seconds 1320
                                         :usual 300 :command t)
                                   (list :agent (nth 1 agents) :issue "p-2" :on "Read lexer.el" :seconds 1200))))
         (box (lambda (figures) (seq-find (lambda (c) (equal (plist-get c :id) "stalls-box"))
                                          (agent-workspace--pulse-components figures "p-" 100))))
         (table (agent-workspace-test-pulse--child (funcall box stalled) "stalls")))
    (should (equal (plist-get (funcall box stalled) :title) "Stalled · 2 agents"))
    (should (equal (plist-get table :columns) '("Agent" "Issue" "For" "On")))
    (should (equal (mapcar (lambda (row) (mapcar #'substring-no-properties row)) (plist-get table :rows))
                   '(("▌A ada" "1" "22m" "tests/run.sh all · usually 5m") ("▌K ken" "2" "20m" "Read lexer.el"))))
    (should (eq (get-text-property 0 'face (nth 2 (car (plist-get table :rows)))) 'warning))
    (should (stringp (agent-ui-render (funcall box stalled) (agent-ui-context :width 100))))
    (let ((none (funcall box figures)))
      (should (equal (plist-get none :title) "Stalled · none"))
      (should (equal (plist-get (agent-workspace-test-pulse--child none "stalls") :text)
                     "None: no agent's work has stalled (20 minutes without progress)."))
      (let ((agent-workspace-stall-minutes 0))
        (should (string-search "is 0" (plist-get (agent-workspace-test-pulse--child (funcall box figures) "stalls")
                                                 :text)))))))

(ert-deftest agent-workspace-pulse/its-agents-those-that-need-you-first ()
  "The agents' rows: those that need you first (a hand raised, stuck), then
those working or waiting on their background work, then the rest, each in
the stage's order; the issues each closed today (its name their
assignee); its time in its state from the crew's log (none if the log's
last state is another, or while it's read); its usage today."
  (let* ((now (agent-workspace-test-pulse--time "2026-12-18 18:00"))
         (agent (lambda (name state) (agent-workspace-test-pulse--agent name "builder" state)))
         (stage (list (funcall agent "ada" 'working) (funcall agent "ken" 'desk) (funcall agent "rex" 'hand)
                      (funcall agent "tim" 'nap) (funcall agent "sam" 'stuck) (funcall agent "wes" 'waiting)))
         (closed (list (list :id "c-1" :assignee "ada" :closed (agent-workspace-test-pulse--time "2026-12-18 09:00"))
                       (list :id "c-2" :assignee "ada" :closed (agent-workspace-test-pulse--time "2026-12-17 09:00"))
                       (list :id "c-3" :assignee "ken" :closed (agent-workspace-test-pulse--time "2026-12-18 11:00"))
                       (list :id "c-4" :assignee "ada" :closed (agent-workspace-test-pulse--time "2026-12-18 12:00"))))
         (log (list :agents (list (list "ada" :state 'working :since (- now 600) :tokens 1000 :cost 0.5)
                                  ;; Its last state in the log another: not said.
                                  (list "ken" :state 'nap :since (- now 7200))
                                  (list "rex" :state 'hand :since (- now 60) :tokens 300 :cost nil))))
         (rows (agent-workspace--pulse-crew stage closed "2026-12-18" log now))
         (row (lambda (name) (seq-find (lambda (row) (equal (agent-workspace-agent-name (plist-get row :agent)) name))
                                       rows))))
    (should (equal (mapcar (lambda (row) (agent-workspace-agent-name (plist-get row :agent))) rows)
                   '("rex" "sam" "ada" "wes" "ken" "tim")))
    (should (equal (plist-get (funcall row "ada") :closed) '("c-1" "c-4")))
    (should (equal (plist-get (funcall row "ken") :closed) '("c-3")))
    (should (= (plist-get (funcall row "ada") :seconds) 600))
    (should (equal (list (plist-get (funcall row "ada") :tokens) (plist-get (funcall row "ada") :cost)) '(1000 0.5)))
    (should-not (plist-get (funcall row "ken") :seconds))
    (should (= (plist-get (funcall row "rex") :seconds) 60))
    (should-not (plist-get (funcall row "tim") :seconds))
    ;; The log not there (while it's read): nothing of it.
    (should-not (seq-some (lambda (row) (plist-get row :seconds))
                          (agent-workspace--pulse-crew stage closed "2026-12-18" nil now)))
    ;; Its figures: their rows in the stage's order, the log's while it's
    ;; read left out.
    (with-temp-buffer
      (let* ((project (agent-workspace-test-pulse--project "crew"))
             (inputs (list :closed closed :known t :data nil :agents (reverse stage) :stage stage
                           :hands (make-hash-table :test #'eq :weakness 'key)
                           :history (make-hash-table :test #'equal) :log log :now now))
             (names (lambda (figures) (mapcar (lambda (row) (agent-workspace-agent-name (plist-get row :agent)))
                                              (plist-get figures :crew)))))
        (should (equal (funcall names (agent-workspace--pulse-figures project inputs))
                       '("rex" "sam" "ada" "wes" "ken" "tim")))
        (should (plist-get (car (plist-get (agent-workspace--pulse-figures project inputs) :crew)) :seconds))
        (should-not (plist-get (car (plist-get (agent-workspace--pulse-figures
                                                project (append (list :log-reading t) inputs))
                                               :crew))
                               :seconds))))
    ;; Drawn again as a time in its state changes, as it says it: at 10s,
    ;; in 20s; at 1m 35s, in 55s.
    (should (= (agent-workspace--pulse-crew-next (list (list :seconds 95) (list :seconds 10) (list))) 20))
    (should (= (agent-workspace--pulse-crew-next (list (list :seconds 95))) 55))
    (should-not (agent-workspace--pulse-crew-next (list (list :seconds nil))))))

(ert-deftest agent-workspace-pulse/its-agents-issues-all-they-hold ()
  "An agent's row: the issues it holds, the one given it, then those in
progress assigned to it (one it claimed itself), each once; drawn on its
row, their prefix left out, their titles on hover, more than one in the
warning colour."
  (let* ((now (agent-workspace-test-pulse--time "2026-12-18 18:00"))
         (linus (agent-workspace--make-agent :name "linus" :role "builder" :state 'working :project "/nowhere/"
                                             :issue "p-1" :issue-title "Lex it"))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :state 'working :project "/nowhere/"))
         (ken (agent-workspace--make-agent :name "ken" :role "builder" :state 'nap :project "/nowhere/"))
         (doing (list (list :id "p-1" :title "Lex it" :assignee "linus")
                      (list :id "p-2" :title "Parse it" :assignee "linus")
                      (list :id "p-3" :title "Check it" :assignee "ada")
                      (list :id "p-4" :title "Yours" :assignee "Yorgos")))
         (rows (agent-workspace--pulse-crew (list linus ada ken) nil "2026-12-18" nil now doing))
         (issues (lambda (rows name)
                   (plist-get (seq-find (lambda (row) (equal (agent-workspace-agent-name (plist-get row :agent)) name))
                                        rows)
                              :issues))))
    (should (equal (funcall issues rows "linus") '(("p-1" . "Lex it") ("p-2" . "Parse it"))))
    (should (equal (funcall issues rows "ada") '(("p-3" . "Check it"))))
    (should-not (funcall issues rows "ken"))
    ;; Without the issues in progress: the one given it.
    (should (equal (funcall issues (agent-workspace--pulse-crew (list linus) nil "2026-12-18" nil now) "linus")
                   '(("p-1" . "Lex it"))))
    ;; Its figures: the issue list's in progress.
    (with-temp-buffer
      (let* ((project (agent-workspace-test-pulse--project "holds"))
             (figures (agent-workspace--pulse-figures
                       project (list :closed nil :known t :data (list :doing doing) :agents (list linus ada ken)
                                     :hands (make-hash-table :test #'eq :weakness 'key)
                                     :history (make-hash-table :test #'equal) :now now))))
        (should (equal (funcall issues (plist-get figures :crew) "linus") '(("p-1" . "Lex it") ("p-2" . "Parse it"))))
        ;; Drawn on its row.
        (let* ((table (agent-workspace-test-pulse--child
                       (seq-find (lambda (c) (equal (plist-get c :id) "crew-box"))
                                 (agent-workspace--pulse-components figures "p-" 100))
                       "crew"))
               (cell (lambda (name) (nth 3 (seq-find (lambda (row) (string-search name (car row)))
                                                     (plist-get table :rows))))))
          (should (equal (substring-no-properties (funcall cell "linus")) "1, 2"))
          (should (equal (get-text-property 0 'help-echo (funcall cell "linus")) "p-1: Lex it\np-2: Parse it"))
          (should (eq (get-text-property 0 'face (funcall cell "linus")) 'warning))
          (should (equal (substring-no-properties (funcall cell "ada")) "3"))
          (should (equal (get-text-property 0 'help-echo (funcall cell "ada")) "p-3: Check it"))
          (should-not (get-text-property 0 'face (funcall cell "ada")))
          (should (equal (substring-no-properties (funcall cell "ken")) "–")))))))

(ert-deftest agent-workspace-pulse/its-agents-table ()
  "The agents in a box after the flow by role: an agent a row, those that
need you first, its avatar and name, its role's icon and name, its state
in words (its glyph, a raised hand's in the warning colour), its issue
\(its prefix left out, its title on hover), its time in its state, its
loop: what it does now, nothing of its day's totals (its role's).  Its log not read yet, \"…\"."
  (let* ((figures (agent-workspace-test-pulse--figures))
         (box (lambda (figures) (seq-find (lambda (c) (equal (plist-get c :id) "crew-box"))
                                          (agent-workspace--pulse-components figures "p-" 100))))
         (table (agent-workspace-test-pulse--child (funcall box figures) "crew"))
         (rows (plist-get table :rows)))
    (should (equal (plist-get (funcall box figures) :title) "Agents · 3 · 1 needs you"))
    (should (equal (plist-get table :columns)
                   '("Agent" "Role" "State" "Issue" "In state" "Loop")))
    (should (equal (mapcar (lambda (row) (mapcar #'substring-no-properties row)) rows)
                   '(("▌R rex" "◉ reviewer" "! asks you something" "–" "5m" "off")
                     ("▌A ada" "▶ builder" "▶ working on 1" "1" "15m" "off")
                     ("▌K ken" "▶ builder" "☾ napping: nothing to do" "–" "–" "↻ on"))))
    (should (memq 'warning (ensure-list (get-text-property 0 'face (nth 2 (car rows))))))
    (should (equal (get-text-property 0 'help-echo (nth 3 (nth 1 rows))) "p-1: Lex it"))
    (should (stringp (agent-ui-render (funcall box figures) (agent-ui-context :width 100))))
    ;; Its log not read yet, or being read: "…" for what it says.
    (let ((unread (mapcar (lambda (row) (mapcar #'substring-no-properties row))
                          (plist-get (agent-workspace-test-pulse--child
                                      (funcall box (plist-put (copy-sequence figures) :log nil)) "crew")
                                     :rows))))
      (should (equal (mapcar (lambda (row) (nth 4 row)) unread) '("…" "…" "…"))))
    (should (string-suffix-p " · reading the log…"
                             (plist-get (funcall box (plist-put (copy-sequence figures) :log-reading t)) :title)))
    (should (equal (plist-get (agent-workspace-test-pulse--child
                               (funcall box (plist-put (copy-sequence figures) :crew nil)) "crew")
                              :text)
                   "No agents in the crew."))))

(ert-deftest agent-workspace-pulse/its-tables-lined-up ()
  "Each table of its pane drawn with its columns lined up, a row's │ where
the others' are, the bottleneck's row (its ⚠) and the avatars' too.
Its pane's text evened as Agent UI's canvas does (a nerd icon drawn
wider than its column in the GUI pushed its row right)."
  (let* ((figures (agent-workspace-test-pulse--figures))
         (text (substring-no-properties
                (mapconcat (lambda (c) (agent-ui-render c (agent-ui-context :width 110)))
                           (agent-workspace--pulse-components figures "p-" 110) "\n"))))
    (dolist (box '("Flow by role" "Agents" "Waiting on you" "Tokens and cost by role" "Cost per issue" "Sent back"))
      (let* ((from (string-search (concat "╭─ " box) text))
             (lines (seq-take-while (lambda (line) (not (string-prefix-p "╰" line)))
                                    (cdr (split-string (substring text from) "\n"))))
             (table (seq-filter (lambda (line) (string-match-p "┼\\|│.*│.*│" line)) lines))
             (columns (lambda (line)
                        (let ((at nil) (i 0))
                          (dolist (char (string-to-list line))
                            (when (memq char '(?│ ?┼)) (push (string-width (substring line 0 i)) at))
                            (cl-incf i))
                          (nreverse at)))))
        (should (> (length table) 2))
        (dolist (line table)
          (should (equal (funcall columns line) (funcall columns (car table))))))))
  ;; Drawn evened.
  (let (evened)
    (cl-letf (((symbol-function 'agent-ui-even-glyphs) (lambda (text &rest _) (push text evened) text)))
      (agent-workspace-test-pulse "evened"
        (agent-workspace-test-pulse--crew '("ada" "builder"))
        (let ((app (agent-workspace-open t)))
          (agent-workspace--pulse-open app t)
          (should (seq-some (lambda (text) (string-search "Flow by role" text)) evened)))))))

(ert-deftest agent-workspace-pulse/its-tables-fill-their-boxes ()
  "Each boxed table of its pane as wide as its box, its line under the
header reaching the border (they stopped two thirds across, the rest of
each row blank): a table of figures its room spread, one with a column
of text that one widened."
  (let* ((figures (agent-workspace-test-pulse--figures))
         (figures (plist-put (copy-sequence figures) :stalls
                             (list (list :agent (car (plist-get figures :agents)) :issue "p-1" :on "Read lexer.el"
                                         :seconds 1320))))
         (components (agent-workspace--pulse-components figures "p-" 140))
         (find (lambda (id) (seq-some (lambda (c) (agent-workspace-test-pulse--child c id)) components))))
    (pcase-dolist (`(,box ,table ,fill) '(("stalls-box" "stalls" "On") ("flow-box" "flow" t) ("crew-box" "crew" "State")
                                          ("you-box" "hands" "Asks") ("cost-roles-box" "cost-roles" t)
                                          ("cost-issues-box" "cost-issues" "Title") ("returns-box" "returns" "Title")))
      (should (equal (plist-get (funcall find table) :fill) fill))
      (let ((lines (split-string (substring-no-properties
                                  (agent-ui-render (funcall find box) (agent-ui-context :width 140)))
                                 "\n")))
        (dolist (line lines)
          (should (= (string-width line) 140)))
        (should (seq-some (lambda (line) (string-match-p "\\`│ ─[─┼]*─ │\\'" line)) lines))))))

(ert-deftest agent-workspace-pulse/its-cost-per-issue-titles-whole ()
  "Cost per issue: a title too long for its column whole, wrapped onto
the lines under it, its row as tall, the row's other cells on its first
line (it was cut with …); a short title a line.  In a narrow pane too.
The pane's other tables still cut a long cell, a row a line."
  (let* ((title (concat "Agent workspace: monitors, files that act on the crew on a schedule or on an event, "
                        "each a line of its pane, whole however long"))
         (figures (plist-put (agent-workspace-test-pulse--figures) :costs
                             (list (list "p-1" "Lex it" 6000 2.5 '("ada")) (list "p-2" title 3000 1.0 '("ken"))
                                   (list nil nil 0 0.25 '("rex"))))))
    (setf (plist-get (plist-get (plist-get figures :log) :usage) :issue-roles)
          '(("p-1" "reviewer") ("p-2" "builder") (nil "reviewer")))
    (dolist (width '(100 60))
      (let* ((components (agent-workspace--pulse-components figures "p-" width))
             (box (seq-some (lambda (c) (agent-workspace-test-pulse--child c "cost-issues-box")) components))
             (lines (split-string (substring-no-properties (agent-ui-render box (agent-ui-context :width width)))
                                  "\n"))
             ;; A line's cells: the box's border, Issue, Roles, Tokens, Cost, Title.
             (cells (lambda (line) (mapcar #'string-trim (split-string line "│"))))
             (at (cl-position-if (lambda (line) (string-search "Agent workspace:" line)) lines))
             ;; Its row's lines: its first, then those with no issue of their own.
             (row (cons (nth at lines)
                        (seq-take-while (lambda (line) (and (> (length (funcall cells line)) 5)
                                                            (string-empty-p (nth 1 (funcall cells line)))))
                                        (nthcdr (1+ at) lines)))))
        (should-not (seq-some (lambda (line) (string-search "…" line)) lines))
        (should (cdr row))
        (should (equal (mapconcat (lambda (line) (nth 5 (funcall cells line))) row " ") title))
        (should (equal (seq-subseq (funcall cells (car row)) 1 5) '("2" "▶ builder" "3k" "$1.00")))
        (dolist (line (cdr row))
          (should (equal (seq-subseq (funcall cells line) 1 5) '("" "" "" ""))))
        ;; The short title a line, the next row's right under it; the turns on
        ;; no issue right under the long one's.
        (should (string-search "Lex it" (nth (1- at) lines)))
        (should (equal (nth 1 (funcall cells (nth (+ at (length row)) lines))) "–"))))
    (let ((components (agent-workspace--pulse-components
                       (plist-put figures :stalls (list (list :agent (car (plist-get figures :agents)) :issue "p-1"
                                                              :on "Read lexer.el" :seconds 1320)))
                       "p-" 100)))
      (should-not (plist-get (seq-some (lambda (c) (agent-workspace-test-pulse--child c "cost-issues")) components)
                             :nowrap))
      (dolist (table '("stalls" "crew" "hands" "returns"))
        (should (eq (plist-get (seq-some (lambda (c) (agent-workspace-test-pulse--child c table)) components) :nowrap)
                    t))))))

(ert-deftest agent-workspace-pulse/its-bar-lined-up-with-the-agents ()
  "Its bar's name in the agents' names' column: its avatar as wide as
theirs, two columns (▌∿ in a terminal; in the GUI an image the size of
an agent's), a blank, then pulse."
  (let* ((ada (agent-workspace--make-agent :name "ada" :role "builder" :colour "blue" :state 'desk :project "/x/"))
         (figures (list :today 0 :working 0 :nap 0 :hand 0))
         (agent (substring-no-properties (agent-workspace-line ada 120 nil t)))
         (pulse (substring-no-properties (agent-workspace--pulse-line figures 120 nil t))))
    (should (= (string-width (substring pulse 0 (string-search "pulse" pulse)))
               (string-width (substring agent 0 (string-search "ada" agent)))))
    (should (= (string-width (agent-workspace--pulse-avatar)) (string-width (agent-workspace-agent-avatar ada)) 2))
    ;; In the GUI: the same size, an agent's avatar's.
    (when (image-type-available-p 'svg)
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always))
        (let ((size (lambda (avatar)
                      (let ((svg (plist-get (cdr (get-text-property 0 'display avatar)) :data)))
                        (and (string-match "<svg width=\"\\([0-9.]+\\)\" height=\"\\([0-9.]+\\)\"" svg)
                             (list (match-string 1 svg) (match-string 2 svg)))))))
          (should (funcall size (agent-workspace--pulse-avatar)))
          (should (equal (funcall size (agent-workspace--pulse-avatar))
                         (funcall size (agent-workspace-agent-avatar ada)))))))))

;; ====== ON THE STAGE ======

(ert-deftest agent-workspace-pulse/last-on-the-stage ()
  "Its bar after every agent's, the hint below it when every pane is
folded; more agents than fit, those past the rows left out, the pulse
last, in view.  agent-workspace-pulse nil: no pulse."
  (agent-workspace-test-pulse "stage"
    (pcase-let ((`(,ada ,ken) (agent-workspace-test-pulse--crew '("ada" "builder") '("ken" "builder"))))
      (let ((app (agent-workspace-open t)))
        (should (equal (agent-workspace-test-pulse--stage)
                       '("ada · builder" " *bar · ken · stage*" " *bar · pulse · stage*")))
        (should (equal (window-total-height (get-buffer-window " *bar · pulse · stage*")) 1))
        (should (string-prefix-p "▸ ▌∿ pulse · ✓0 today"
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
        (should (string-prefix-p "▾ ▌∿ pulse" (substring-no-properties (agent-workspace--pulse-header-line))))
        (should-not (agent-workspace--app-open app))
        (should (eq (agent-workspace--stage-open app) :pulse))
        ;; Its pane: Agent UI's components.
        (with-current-buffer pane
          (dolist (part '("Closed today" "Flow by role · 1 role" "Oldest waiting" "╭─ Agents · 2" "Closed a day · 14 days"
                          "Sent back · the last 7 days" "╭─ Waiting on you"))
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

(ert-deftest agent-workspace-pulse/its-pane-killed-folds-it ()
  "Its pane killed (C-x k, any `kill-buffer'): folded as TAB folds it,
the cursor on its bar; RET there opens it again, drawn anew."
  (agent-workspace-test-pulse "killed"
    (agent-workspace-test-pulse--crew '("ada" "builder") '("ken" "builder"))
    (let ((app (agent-workspace-open t))
          (bar " *bar · pulse · killed*")
          (pane "*pulse · killed*"))
      (select-window (get-buffer-window bar))
      (with-current-buffer bar (call-interactively (key-binding (kbd "RET"))))
      (let ((buffer (get-buffer pane)))
        (should (eq (window-buffer) buffer))
        (with-current-buffer buffer (kill-current-buffer))
        (agent-workspace-test-due-timers)
        (should-not (buffer-live-p buffer)))
      (should-not (agent-workspace--pulse-open-p app))
      (should (equal (agent-workspace-test-pulse--stage)
                     (list " *bar · ada · killed*" " *bar · ken · killed*" bar "*stage · killed*")))
      (should (eq (window-buffer) (get-buffer bar)))
      (with-current-buffer bar (call-interactively (key-binding (kbd "RET"))))
      (should (eq (window-buffer) (get-buffer pane)))
      (with-current-buffer pane
        (should (string-search "Closed today" (buffer-string)))))))

(ert-deftest agent-workspace-pulse/its-agents-time-in-state-survives-a-restart ()
  "An agent's time in its state from the crew's log, read from its file:
at the desk 3 hours ago, the crew closed, opened again, the agent woken
and at the desk again, it has been at the desk 3 hours.  Its pane shows
it, and draws it again as it changes (a timer)."
  (agent-workspace-test-pulse "restart"
    (let* ((agent-workspace--logs (make-hash-table :test #'equal))
           (agent-workspace-log-days 14)
           (now (float-time))
           (file (agent-workspace--log-file project)))
      (make-directory (file-name-directory file) t)
      (write-region (mapconcat #'agent-workspace--log-line
                               (list (list :time (round (- now 10800)) :kind 'open)
                                     (list :time (round (- now 10800)) :kind 'state :agent "ada" :role "builder"
                                           :state 'desk)
                                     (list :time (round (- now 7200)) :kind 'close))
                               "\n")
                    nil file nil 'silent)
      (pcase-let ((`(,ada) (agent-workspace-test-pulse--crew '("ada" "builder"))))
        ;; Woken as the crew opens (the stand-in session set it at the desk
        ;; unsaid): at the desk again.
        (setf (agent-workspace-agent-state ada) 'waking)
        (agent-workspace--set-state ada 'desk)
        (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project)))))
        (let ((app (agent-workspace-open t)))
          (agent-workspace--pulse-open app t)
          (let ((row (car (plist-get (agent-workspace--pulse-figures-of project t) :crew))))
            (should (eq (plist-get row :agent) ada))
            (should (< (abs (- (plist-get row :seconds) 10800)) 60)))
          (agent-workspace--pulse-redraw app)
          (with-current-buffer (agent-workspace--pulse-buffer project)
            (should (string-match-p "▌A ada .*│ ○ at the desk .*│ +3h │" (buffer-string)))
            (should (timerp agent-workspace--pulse-timer))))))))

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
                         ;; What it's drawn from, worked out in a moment after
                         ;; the last history is in: till then it says how many
                         ;; are read ("1 of 2"), though none is left to read.
                         (let ((figures (agent-workspace--pulse-figures-of project)))
                           (and (buffer-local-value 'agent-workspace--pulse-closed-day pane)
                                (not (agent-workspace--pulse-reading-p pane))
                                (not (plist-get figures :reading))
                                (plist-get figures :returns))))))
              (should (equal (mapcar #'cdr (plist-get (agent-workspace--pulse-figures-of project) :returns))
                             '(("demo-1" "Lex it" "reviewer" "builder"))))
              (with-current-buffer pane
                ;; Its boxes' titles cut in a narrow pane: their first words.
                (dolist (part '("Closed today" "─ Flow by role" "─ Sent back"))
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
              (should (equal (plist-get (gethash "demo-1" (buffer-local-value 'agent-workspace--pulse-history pane))
                                        :updated)
                             (funcall at 1.5))))))))))

(ert-deftest agent-workspace-pulse/its-bar-reads-the-ready-issues-histories ()
  "Its pane folded, its app shown: the histories of the ready issues of a
role read (bd history, the stand-in's), for when each became ready, and
not the others' (sent back: once its pane opens).  One released by its
agent an hour ago, a note on it since, has waited an hour."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-pulse "bar-reads"
      (agent-workspace-test-pulse--crew '("ada" "builder"))
      (let* ((now (float-time))
             (at (lambda (hours) (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- now (* hours 3600)) t)))
             (event (lambda (hours type value) (list :event_type type :new_value value :created_at (funcall at hours)))))
        (agent-workspace-test-stand-in-bd-init)
        (write-region
         (json-serialize
          (list :next 100
                :issues (vector (list :id "demo-1" :title "Lex it" :status "open" :issue_type "task" :labels ["build"]
                                      :created_at (funcall at 3) :updated_at (funcall at 0.2)
                                      :events (vector (funcall event 3 "created" "")
                                                      (list :event_type "label_added" :comment "Added label: build"
                                                            :created_at (funcall at 3))
                                                      (funcall event 2 "claimed"
                                                               "{\"assignee\":\"ada\",\"status\":\"in_progress\"}")
                                                      (funcall event 1 "status_changed"
                                                               "{\"assignee\":\"\",\"status\":\"open\"}")
                                                      (funcall event 0.2 "updated" "{\"notes\":\"a note\"}")))
                                (list :id "demo-2" :title "Parse it" :status "closed" :issue_type "task" :labels ["review"]
                                      :created_at (funcall at 2) :started_at (funcall at 1.5) :closed_at (funcall at 1)
                                      :updated_at (funcall at 1)))))
         nil ".beads/stand-in.json" nil 'silent)
        (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-pulse--refresh))
          (agent-workspace-open t)
          (agent-workspace--issues-refresh project)
          (let ((pane (agent-workspace--pulse-buffer project)))
            (should (agent-workspace-test-wait-for
                     (lambda ()
                       (and (buffer-local-value 'agent-workspace--pulse-closed-day pane)
                            (gethash "demo-1" (buffer-local-value 'agent-workspace--pulse-history pane))
                            (not (agent-workspace--pulse-reading-p pane))))))
            (should-not (agent-workspace--pulse-shown project))
            (should-not (gethash "demo-2" (buffer-local-value 'agent-workspace--pulse-history pane)))
            ;; An hour since it was released, not 12 minutes since its note.
            (let ((row (seq-find (lambda (row) (equal (plist-get row :role) "builder"))
                                 (plist-get (agent-workspace--pulse-figures-of project t) :roles))))
              (should (< (abs (- (plist-get row :oldest) 3600)) 60)))))))))

(ert-deftest agent-workspace-pulse/read-once-each-history-called-back ()
  "`agent-workspace-pulse-read''s callback called once each history it
reads is called back, not once their bd processes ended: two ended, the
first called back, it's still reading the second (it said all were in, 1
of 2, on a loaded machine); the second called back, its callback told 2."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-pulse "called-back"
      (agent-workspace-test-pulse--crew '("ada" "builder") '("rex" "reviewer"))
      (let* ((now (float-time))
             (at (lambda (hours) (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- now (* hours 3600)) t)))
             (bd (symbol-function 'agent-workspace--bd))
             (histories nil)
             (read nil))
        (agent-workspace-test-stand-in-bd-init)
        (write-region
         (json-serialize
          (list :next 100
                :issues (vector (list :id "demo-1" :title "Lex it" :status "closed" :issue_type "task" :labels ["build"]
                                      :created_at (funcall at 3) :started_at (funcall at 2) :closed_at (funcall at 1.5)
                                      :updated_at (funcall at 1.5))
                                (list :id "demo-2" :title "Parse it" :status "open" :issue_type "task" :labels ["review"]
                                      :created_at (funcall at 1) :updated_at (funcall at 1)))))
         nil ".beads/stand-in.json" nil 'silent)
        (cl-letf (((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-pulse--refresh))
          (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
            (agent-workspace-open t)
            (agent-workspace-leave t))
          (agent-workspace--issues-refresh project)
          (let ((pane (agent-workspace--pulse-buffer project)))
            (should (agent-workspace-test-wait-for
                     (lambda () (and (agent-workspace-issues-data project)
                                     (buffer-local-value 'agent-workspace--pulse-closed-day pane)))))
            ;; Each history's bd a process that ends at once, its callback
            ;; called by hand: (PROCESS . CALLBACK), the first last.
            (cl-letf (((symbol-function 'agent-workspace--bd)
                       (lambda (dir args callback)
                         (if (not (equal (car args) "history"))
                             (funcall bd dir args callback)
                           (let ((process (make-process :name "history" :command '("true") :noquery t
                                                        :connection-type 'pipe :sentinel #'ignore)))
                             (push (cons process callback) histories)
                             process)))))
              (should (agent-workspace-pulse-read project (lambda (n) (setq read n))))
              (should (= (length histories) 2))
              (should (agent-workspace-test-wait-for
                       (lambda () (not (seq-some (lambda (history) (process-live-p (car history))) histories)))))
              (funcall (cdr (cadr histories)) nil)
              (should-not read)
              (should (equal (agent-workspace--pulse-reading-p pane) '(1 . 2)))
              (funcall (cdr (car histories)) nil)
              (should (equal read 2))
              (should-not (agent-workspace--pulse-reading-p pane)))))))))

(ert-deftest agent-workspace-pulse/for-a-package-its-app-not-shown ()
  "For a package showing the pulse elsewhere, its app not shown: why
there's none (`agent-workspace-no-pulse-reason') until its app is open
and the pulse on; every history its pane reads read for it
\(`agent-workspace-pulse-read'), not the ready issues' alone, its
callback told how many came in; its figures
\(`agent-workspace-pulse-figures') with the work sent back and its log's,
its pane never shown.  Nothing left to read: nil, its callback not
called."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-pulse "for-a-package"
      (should (equal (agent-workspace-no-pulse-reason project) "its crew isn't open in Emacs"))
      (agent-workspace-test-pulse--crew '("ada" "builder") '("rex" "reviewer"))
      (should (equal (agent-workspace-no-pulse-reason project) "its app isn't open in Emacs"))
      (should-not (agent-workspace-pulse-figures project))
      (should-not (agent-workspace-pulse-read project #'ignore))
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
          ;; Opened and left without a fetch: one done while its app is
          ;; shown has the pulse read the ready issue's history itself.
          (cl-letf (((symbol-function 'agent-workspace--issues-refresh) #'ignore))
            (agent-workspace-open t)
            (agent-workspace-leave t))
          (should-not (agent-workspace--shown-p (agent-workspace--app project)))
          (let ((agent-workspace-pulse nil))
            (should (equal (agent-workspace-no-pulse-reason project)
                           "the pulse is off in Emacs (agent-workspace-pulse)"))
            (should-not (agent-workspace-pulse-figures project)))
          (should-not (agent-workspace-no-pulse-reason project))
          (agent-workspace--issues-refresh project)
          (let ((pane (agent-workspace--pulse-buffer project))
                (read nil)
                (called nil))
            (should (agent-workspace-test-wait-for
                     (lambda () (and (agent-workspace-issues-data project)
                                     (buffer-local-value 'agent-workspace--pulse-closed-day pane)))))
            ;; Its app not shown: the pulse reads none itself.
            (should-not (agent-workspace--pulse-reading-p pane))
            (should-not (gethash "demo-1" (buffer-local-value 'agent-workspace--pulse-history pane)))
            (should-not (gethash "demo-2" (buffer-local-value 'agent-workspace--pulse-history pane)))
            (should (agent-workspace-pulse-read project (lambda (n) (setq read n))))
            (should (plist-get (agent-workspace-pulse-figures project) :reading))
            (should (agent-workspace-test-wait-for (lambda () read)))
            ;; demo-1's (closed this week, sent back) and demo-2's (ready).
            (should (= read 2))
            (should-not (agent-workspace--pulse-reading-p pane))
            (should-not (buffer-local-value 'agent-workspace--pulse-all pane))
            (let ((figures (agent-workspace-pulse-figures project)))
              (should (equal (mapcar #'cdr (plist-get figures :returns))
                             '(("demo-1" "Lex it" "reviewer" "builder"))))
              (should (plist-get figures :log))
              (should-not (plist-get figures :reading)))
            (should-not (agent-workspace--pulse-shown project))
            (should-not (agent-workspace-pulse-read project (lambda (_n) (setq called t))))
            (should-not called)))))))

;; ====== ROLE FILES ======

(ert-deftest agent-workspace-pulse/role-files-checked-once-a-pass ()
  "350 closed issues in the pulse, 30 open: a fetch and all that follows it,
a look of scaling's, an agent selected, the pulse and the Activity panel
opened check the role files once each, not once an issue; a look that
starts nobody takes under 100 ms; a role file edited is read by the next
look, and by the next fetch."
  (agent-workspace-test-pulse "roles-once"
    (let* ((now (float-time))
           (iso (lambda (hours) (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- now (* hours 3600)) t)))
           (alist (lambda (id status labels hours)
                    `((id . ,id) (title . ,(concat "Issue " id)) (status . ,status) (issue_type . "task")
                      (priority . 2) (labels . ,labels) (created_at . ,(funcall iso (+ hours 2)))
                      (started_at . ,(funcall iso (+ hours 1))) (updated_at . ,(funcall iso hours))
                      ,@(and (equal status "closed") `((closed_at . ,(funcall iso hours)))))))
           (open (cl-loop for n below 30
                          collect (funcall alist (format "demo-o%d" n) "open" '("nobody" "build" "flow:change") 1)))
           (closed (cl-loop for n below 350
                            collect (funcall alist (format "demo-c%d" n) "closed" '("review") (1+ (mod n 100)))))
           (file (expand-file-name ".agent-workspace/roles/builder.md" project))
           (edits 0)
           (edit (lambda (description)
                   (make-directory (file-name-directory file) t)
                   (with-temp-file file
                     (insert (format "---\ndescription: %s\nlabels: build\n---\nBuild it.\n" description)))
                   (set-file-times file (time-add nil (cl-incf edits)))))
           ;; As the pass before it left them, not asked anew.
           (kept (lambda ()
                   (plist-get (alist-get "builder" (car (cadr (gethash project agent-workspace--roles-cache)))
                                         nil nil #'equal)
                              :description)))
           (agent-workspace--scaling-runs (make-hash-table :test #'equal))
           (agent-workspace--scaling-moment 3600)
           (agent-workspace--scaling-every 3600)
           (check (symbol-function 'agent-workspace--roles-check))
           (process (make-pipe-process :name "agent-workspace-test-bd" :noquery t))
           (asked nil)
           (checks 0)
           ;; The checks of a pass, the last one before it over a second ago.
           (pass (lambda (work)
                   (when-let* ((cached (gethash project agent-workspace--roles-cache)))
                     (setf (nth 3 cached) 0))
                   (setq checks 0)
                   (funcall work)
                   checks)))
      (unwind-protect
          (cl-letf (((symbol-function 'agent-workspace--roles-check)
                     (lambda (&rest args) (cl-incf checks) (apply check args)))
                    ((symbol-function 'agent-workspace--bd)
                     (lambda (_dir args callback) (push (cons args callback) asked) process))
                    ((symbol-function 'agent-workspace--issues-refresh) agent-workspace-test-pulse--refresh)
                    ((symbol-function 'agent-workspace--scaling-on-p) #'always)
                    ;; A project's flows are checked against its roles.
                    ((symbol-function 'agent-workspace--flows-read)
                     (lambda (project) (agent-workspace-roles project) (list nil)))
                    ;; It would start one for the ready issues.
                    ((symbol-function 'agent-workspace--scaling-start) (lambda (&rest _) (error "Started"))))
            (make-directory ".beads")
            (funcall edit "building")
            (pcase-let* ((`(,ada ,_) (agent-workspace-test-pulse--crew '("ada" "builder") '("rex" "reviewer")))
                         (app (agent-workspace-open t))
                         (pane (agent-workspace--pulse-buffer project))
                         (look (lambda () (agent-workspace--scaling-look (agent-workspace--root project))))
                         (fetch (lambda ()
                                  (setq asked nil)
                                  (agent-workspace--issues-refresh project)
                                  (pcase-dolist (`(,args . ,callback) (reverse asked))
                                    (funcall callback (pcase args
                                                        (`("list" . ,(pred (member "closed"))) nil)
                                                        (`("list" . ,_) open)
                                                        ;; One ready, a worker free: a look
                                                        ;; starts nobody, and reads its history.
                                                        (`("ready" . ,_) (list (car open)))
                                                        (`("config" . ,_) '((value . "demo")))))))))
              ;; Free to take the ready one.
              (agent-workspace--worker-set ada t)
              (setf (agent-workspace-agent-loop ada) t)
              (with-current-buffer (agent-workspace--issues-buffer project)
                (setq agent-workspace--issues-pending nil))
              (with-current-buffer pane
                (setq agent-workspace--pulse-closed (mapcar #'agent-workspace--pulse-closed-plist closed)
                      agent-workspace--pulse-closed-day (agent-workspace--pulse-day nil)))
              (should (= (funcall pass fetch) 1))
              (should (= (length (plist-get (agent-workspace-issues-data project) :issues)) 30))
              (should (= (funcall pass look) 1))
              (should (= (funcall pass (lambda () (agent-workspace-select ada))) 1))
              (should (= (funcall pass (lambda () (agent-workspace--pulse-open app))) 1))
              ;; Its pane open: every closed issue's history is one to read.
              (should (> (+ (length (buffer-local-value 'agent-workspace--pulse-queue pane))
                            (length (buffer-local-value 'agent-workspace--pulse-reading pane)))
                         300))
              (should (= (funcall pass fetch) 1))
              (should (= (funcall pass look) 1))
              (should (= (funcall pass (lambda () (agent-workspace--activity-pane-open app))) 1))
              ;; The fastest of five: a machine busy with other work slows one at times.
              (should (< (cl-loop repeat 5 minimize (car (benchmark-run 1 (funcall pass look)))) 0.1))
              (funcall edit "making")
              (funcall pass look)
              (should (equal (funcall kept) "making"))
              (funcall edit "crafting")
              (funcall pass fetch)
              (should (equal (funcall kept) "crafting"))))
        (delete-process process)))))

(provide 'agent-workspace-pulse-tests)

;;; agent-workspace-pulse-tests.el ends here
