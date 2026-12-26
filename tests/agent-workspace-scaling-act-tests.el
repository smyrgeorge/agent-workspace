;;; agent-workspace-scaling-act-tests.el --- Tests for Agent workspace: a crew scaled up  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-scaling-act.el: with scaling on, the agents its decisions
;; ask for started, nobody asked.  With the lead alone, a ready issue brings
;; one agent, which takes it; one issue never brings two, its crew started
;; again too; one more after the wait; an asleep one woken first; what's
;; said, each once; a role brought up to its min and kept there; a start
;; that fails tried again later, the same agent; off, nothing; each thing it
;; does a line of the crew's log.  Real crews
;; of stand-in agents (tests/stand-in.el) on throwaway projects, their issues
;; the stand-in bd's; its looks called, not waited for.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-act--run (program &rest args)
  "PROGRAM run with ARGS in `default-directory': its output."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process program nil '(t nil) nil args))
      (error "%s %S failed: %s" program args (buffer-string)))
    (buffer-string)))

(defun agent-workspace-test-act--project (name)
  "A project NAME, a git repository with a commit, scaling on in its crew.json."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awsc/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (expand-file-name ".agent-shell/agent-workspace" dir) t)
    (let ((default-directory dir))
      (agent-workspace-test-act--run "git" "init" "-q" "-b" "main")
      (agent-workspace-test-git-user)
      (write-region "hello\n" nil "README")
      (agent-workspace-test-act--run "git" "add" "README")
      (agent-workspace-test-act--run "git" "commit" "-q" "-m" "first")
      (agent-workspace-test-stand-in-bd-init)
      (write-region "{\"version\": 2, \"agents\": [], \"settings\": {\"scaling\": {\"enabled\": true}}}\n"
                    nil ".agent-shell/agent-workspace/crew.json"))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-act--issue (project title label)
  "A ready issue of PROJECT: TITLE, LABEL.  Its id."
  (let ((default-directory project))
    (alist-get 'id (json-parse-string
                    (agent-workspace-test-act--run "bd" "create" "--title" title "--labels" label
                                                   "--priority" "2" "--type" "task" "--json")
                    :object-type 'alist))))

(defmacro agent-workspace-test-act (name &rest body)
  "BODY in a new project NAME (`project'), scaling on, its app open.
A lead, lea, alone in its crew.  Its looks and its loops' only when called
\(`agent-workspace-test-act--look'), or by a loop's own changes."
  (declare (indent 1))
  `(agent-workspace-test-with-stand-in-bd
     (agent-workspace-test-with-reset
       (agent-workspace-test-frame-size 220 40)
       (let* ((project (agent-workspace-test-act--project ,name))
              (default-directory project)
              (agent-workspace--apps (make-hash-table :test #'equal))
              (agent-workspace--crew-settings (make-hash-table :test #'equal))
              (agent-workspace--crew-project-settings (make-hash-table :test #'equal))
              (agent-workspace--crew-seen (make-hash-table :test #'equal))
              (agent-workspace--scaling-runs (make-hash-table :test #'equal))
              (agent-workspace-minimap nil)
              (agent-workspace-kind 'mock)
              (agent-workspace-loop t)
              (agent-workspace-loop-retry 0.2)
              (agent-workspace-loop-check nil)
              ;; No look by itself: each is the test's.
              (agent-workspace--scaling-moment 3600)
              (agent-workspace--scaling-every 3600))
         (unwind-protect
             (progn
               (agent-workspace-open t)
               (agent-workspace-test-act--settled (agent-workspace-create :role "lead" :name "lea"))
               ,@body)
           (agent-workspace-close-all)
           (agent-workspace--close-app project))))))

(defun agent-workspace-test-act--wait (predicate)
  "Wait until PREDICATE returns non-nil, 30 seconds at most; fail if it doesn't."
  (should (agent-workspace-test-wait-for predicate 30)))

(defun agent-workspace-test-act--settled (agent)
  "Wait for AGENT to be started, or not to have been.  AGENT."
  (agent-workspace-test-act--wait (lambda () (not (eq (agent-workspace-agent-state agent) 'waking))))
  agent)

(defun agent-workspace-test-act--fetch (project)
  "PROJECT's issues fetched again, waited for."
  (let ((buffer (agent-workspace--issues-buffer project))
        (asked (float-time)))
    (agent-workspace-test-act--wait
     (lambda () (not (buffer-local-value 'agent-workspace--issues-pending buffer))))
    (agent-workspace--issues-refresh project)
    (agent-workspace-test-act--wait
     (lambda ()
       (and (not (buffer-local-value 'agent-workspace--issues-pending buffer))
            (> (or (plist-get (buffer-local-value 'agent-workspace--issues-data buffer) :started) 0) asked))))))

(defun agent-workspace-test-act--look (project)
  "One look at PROJECT's queues, now."
  (agent-workspace--scaling-look (agent-workspace--root project)))

(defun agent-workspace-test-act--crew (project)
  "PROJECT's agents but its lead."
  (seq-remove (lambda (agent) (equal (agent-workspace-agent-role agent) "lead")) (agent-workspace-agents project)))

(defun agent-workspace-test-act--said (project word)
  "What PROJECT's room said with WORD in it, in order."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/room.jsonl" project)))
    (seq-filter (lambda (text) (string-search word text))
                (mapcar (lambda (entry) (or (plist-get entry :text) "")) (agent-workspace-test-json-lines file)))))

(defun agent-workspace-test-act--logged (project)
  "What PROJECT's crew's log's file says scaling did, in order.
Each (ACTION ROLE AGENT WHY), its time checked."
  (agent-workspace--log-flush project)
  (cl-loop for entry in (agent-workspace-test-json-lines (agent-workspace--log-file project))
           when (equal (plist-get entry :kind) "scaling")
           do (should (< (abs (- (float-time) (plist-get entry :time))) 300))
           and collect (mapcar (lambda (key) (plist-get entry key)) '(:action :role :agent :why))))

(defmacro agent-workspace-test-act--waited (&rest body)
  "BODY with every ready issue ready for 25 minutes."
  (declare (indent 0))
  `(let ((rows (symbol-function 'agent-workspace--scaling-rows)))
     (cl-letf (((symbol-function 'agent-workspace--scaling-rows)
                (lambda (&rest args)
                  (mapcar (lambda (row)
                            (if (> (plist-get row :ready) 0) (plist-put row :since (- (float-time) 1500)) row))
                          (apply rows args)))))
       ,@body)))

;; ====== WHAT YOU SEE ======

(defun agent-workspace-test-act--header (project &optional under)
  "PROJECT's minimap's header line; UNDER: the one under treemacs."
  (if under
      (let ((agent-workspace--sidebar-project project)) (agent-workspace--sidebar-header))
    (with-current-buffer (agent-workspace--minimap-buffer project)
      (agent-workspace--minimap-header))))

(ert-deftest agent-workspace-scaling-act/the-headers-say-it ()
  "Scaling on: ⇅ and the crew's agents of max_agents, in both headers, no
face of its own; yours over the project's over Emacs's, a wrong one passed
over; as agents come and go, one gone home not counted.  Off: the headers
as they were, the lanes the same on and off."
  (agent-workspace-test-act "headers"
    (let* ((agent-workspace-scaling-max-agents 9)
           (header (lambda (&optional under) (agent-workspace-test-act--header project under)))
           (count (lambda (&optional under)
                    (let ((text (funcall header under)))
                      (and (string-match "CREW ⇅ \\([0-9]+/[0-9]+\\) " text) (match-string 1 text)))))
           (lanes (lambda () (agent-workspace-minimap-text project 80))))
      (should (equal (funcall count) "1/9"))
      (should (equal (funcall count t) "1/9"))
      (should (string-match-p "\\` CREW ⇅ 1/9  15 minutes +where now \\'" (funcall header)))
      (should (string-match-p "\\` CREW ⇅ 1/9 · headers " (funcall header t)))
      (should-not (get-text-property (string-search "1/9" (funcall header)) 'face (funcall header)))
      ;; No role file read for it: it's drawn at each redisplay.
      (cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&rest _) (error "Read"))))
        (should (agent-workspace--scaling-text project)))
      (agent-workspace-crew-setting-set project 'scaling 'max_agents 6)
      (should (equal (funcall count) "1/6"))
      (agent-workspace-crew-setting-set project 'scaling 'max_agents "6")
      (should (equal (funcall count) "1/9"))
      (puthash project '(:scaling (:max_agents 7)) agent-workspace--crew-project-settings)
      (should (equal (funcall count) "1/7"))
      (let ((ken (agent-workspace-test-act--settled (agent-workspace-create :role "builder" :name "ken"))))
        (should (equal (funcall count) "2/7"))
        (setf (agent-workspace-agent-state ken) 'home)
        (should (equal (funcall count t) "1/7"))
        (setf (agent-workspace-agent-state ken) 'desk)
        (agent-workspace-forget ken 'tidy))
      (should (equal (funcall count) "1/7"))
      (agent-workspace-test-act--settled (agent-workspace-create :role "builder" :name "sam"))
      (let ((on (funcall lanes)) (updated nil))
        (should (string-search "↻" (string-join on)))
        (cl-letf (((symbol-function 'force-mode-line-update) (lambda (&rest _) (setq updated t))))
          (agent-workspace-crew-setting-set project 'scaling 'enabled nil))
        (should updated)
        (should (equal-including-properties (funcall lanes) on)))
      (should (string-match-p "\\` CREW  15 minutes +where now \\'" (funcall header)))
      (should (string-match-p "\\` CREW · headers " (funcall header t))))))

(ert-deftest agent-workspace-scaling-act/a-narrow-header ()
  "Too narrow for all of it: where now goes first, then the minutes; under
treemacs the project's name is cut, then goes, then the tally.  The count
stays, never past the window's edge."
  (agent-workspace-test-act "a-long-project-name"
    (cl-letf* ((columns 0)
               ((symbol-function 'window-total-width) (lambda (&rest _) columns))
               ;; Wide lanes in it: where now is there to go.
               ((symbol-function 'agent-workspace--lanes-width) (lambda (_window) 80))
               ((symbol-function 'agent-workspace-tally) (lambda (_agents) "!1")))
      (cl-flet ((at (width &optional under)
                  (setq columns width)
                  (let* ((text (substring-no-properties (agent-workspace-test-act--header project under))))
                    (should (< (string-width text) (+ width (if (string-suffix-p " " text) 1 0))))
                    (string-trim (replace-regexp-in-string "  +" "  " text)))))
        (should (equal (at 60) "CREW ⇅ 1/8  15 minutes where now"))
        (should (equal (at 30) "CREW ⇅ 1/8  15 minutes"))
        (should (equal (at 20) "CREW ⇅ 1/8"))
        (should (equal (at 14) "CREW ⇅ 1/8"))
        (should (string-match-p "\\`CREW ⇅ 1/8 · a-long-project-name +!1\\'" (at 60 t)))
        (should (string-match-p "\\`CREW ⇅ 1/8 · a-long[a-z-]*… +!1\\'" (at 30 t)))
        (should (string-match-p "\\`CREW ⇅ 1/8 +!1\\'" (at 20 t)))
        (should (equal (at 15 t) "CREW ⇅ 1/8"))
        ;; A graphical frame: its nerd icon, a column of the window more.
        (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always)
                  ((symbol-function 'agent-workspace--nerd)
                   (lambda (name) (and (equal name "nf-md-swap_vertical") "N"))))
          (should (equal (at 60) "CREW N 1/8  15 minutes where now"))
          (should (equal (at 13) "CREW N 1/8"))
          (should (string-match-p "\\`CREW N 1/8 · a-long-project-name +!1\\'" (at 60 t))))))))

(ert-deftest agent-workspace-scaling-act/its-count-while-a-limit-holds-issues ()
  "The count in the warning colour while a limit keeps issues waiting, not
before nor after; the headers drawn again as that changes.  Hovering it:
the limits, a role's own, what's held back, the last thing scaling did."
  (agent-workspace-test-act "held"
    (let* ((updates 0)
           (update (symbol-function 'force-mode-line-update))
           (face (lambda () (let ((text (agent-workspace-test-act--header project)))
                              (get-text-property (string-search "/8" text) 'face text))))
           (hover (lambda () (let ((text (agent-workspace-test-act--header project)))
                               (funcall (get-text-property (string-search "⇅" text) 'help-echo text) nil nil 0)))))
      (should (equal (funcall hover) "Scaling is on: at most 8 agents, 3 of a role
Nobody added or removed since it started"))
      (agent-workspace-crew-setting-set project 'scaling 'roles '(:builder (:max 1)))
      (dotimes (n 3) (agent-workspace-test-act--issue project (format "hold: %d" n) "build"))
      (agent-workspace-test-act--fetch project)
      (agent-workspace-test-act--look project)
      (should-not (funcall face))
      (agent-workspace-test-act--wait
       (lambda () (seq-every-p #'agent-workspace-agent-issue (agent-workspace-test-act--crew project))))
      (agent-workspace-test-act--fetch project)
      (cl-letf (((symbol-function 'force-mode-line-update)
                 (lambda (&rest args) (cl-incf updates) (apply update args))))
        (agent-workspace-test-act--waited
          (agent-workspace-test-act--look project)
          (should (eq (funcall face) 'warning))
          (should (> updates 0))
          (let ((name (agent-workspace-agent-name (car (agent-workspace-test-act--crew project)))))
            (should (string-match-p
                     (concat "\\`Scaling is on: at most 8 agents, 3 of a role (builder 1)\n"
                             "No builder added: 2 issues are ready, .*, and its max in roles is 1\n"
                             "Last, <1m ago: " name " added by scaling: 3 issues are ready for it, .*\\'")
                     (funcall hover))))
          ;; The issues not known for a while: they wait all the same.
          (cl-letf (((symbol-function 'agent-workspace--scaling-unknown) (lambda (_project) "bd failed")))
            (agent-workspace-test-act--look project))
          (should (eq (funcall face) 'warning))
          (setq updates 0)
          (let ((agent-workspace-scaling-add-after-minutes 60)) (agent-workspace-test-act--look project))
          (should-not (funcall face))
          (should (> updates 0)))))))

;; ====== ONE MORE ======

(ert-deftest agent-workspace-scaling-act/a-ready-issue-brings-its-agent ()
  "The lead alone, an issue ready: a builder, nobody asked, marked, its loop
on though a new agent's wouldn't be, the agent you look at still the one;
it takes the issue.  Never a second for it: as it starts, as it has it with
the issues fetched before, however long it waited, its crew started again
from crew.json."
  (agent-workspace-test-act "first"
    (let ((agent-workspace-loop nil)
          (id (agent-workspace-test-act--issue project "hold: one" "build"))
          (lea (agent-workspace-agent "lea" project)))
      (agent-workspace-test-act--fetch project)
      (cl-letf (((symbol-function 'read-from-minibuffer) (lambda (&rest _) (error "Asked")))
                ((symbol-function 'read-event) (lambda (&rest _) (error "Asked"))))
        (agent-workspace-test-act--waited
          (agent-workspace-test-act--look project)
          (let ((ada (car (agent-workspace-test-act--crew project))))
            (should ada)
            (should (equal (agent-workspace-agent-role ada) "builder"))
            (should (agent-workspace-scaled-p ada))
            (should-not (agent-workspace-scaled-p lea))
            (should (agent-workspace-agent-loop ada))
            (should (eq (agent-workspace--app-selected (agent-workspace--app project)) lea))
            ;; In crew.json at once.
            (should (seq-find (lambda (entry) (and (equal (plist-get entry :name) (agent-workspace-agent-name ada))
                                                   (plist-get entry :scaled)))
                              (plist-get (car (agent-workspace-crew-read project t)) :agents)))
            (dotimes (_ 3) (agent-workspace-test-act--look project))
            (should (= (length (agent-workspace-test-act--crew project)) 1))
            (agent-workspace-test-act--wait (lambda () (equal (agent-workspace-agent-issue ada) id)))
            (agent-workspace-test-act--look project)
            (agent-workspace-test-act--fetch project)
            (agent-workspace-test-act--look project)
            (should (= (length (agent-workspace-test-act--crew project)) 1))
            (should (equal (agent-workspace-test-act--said project "by scaling")
                           '("added by scaling: 1 issue is ready for it, and the crew has no builder")))
            ;; Its looks since changed nothing: no other line.
            (should (equal (agent-workspace-test-act--logged project)
                           `(("added" "builder" ,(agent-workspace-agent-name ada)
                              "1 issue is ready for it, and the crew has no builder"))))))))))

(ert-deftest agent-workspace-scaling-act/emacs-restarted ()
  "An agent added, Emacs stopped before it took its issue: its crew started
again has it, marked, and no other is added for the issue."
  (agent-workspace-test-act "restarted"
    (agent-workspace-test-act--issue project "hold: one" "build")
    (agent-workspace-test-act--fetch project)
    (agent-workspace-test-act--look project)
    (let ((name (agent-workspace-agent-name (car (agent-workspace-test-act--crew project)))))
      (agent-workspace-close project)
      (clrhash agent-workspace--scaling-runs)
      (clrhash agent-workspace--scaled)
      (should (agent-workspace--crew-start project))
      (agent-workspace-test-act--waited
        (dotimes (_ 2)
          (agent-workspace-test-act--look project)
          (should (equal (mapcar #'agent-workspace-agent-name (agent-workspace-test-act--crew project)) (list name)))
          (mapc #'agent-workspace-test-act--settled (agent-workspace-test-act--crew project)))
        (should (agent-workspace-scaled-p (car (agent-workspace-test-act--crew project))))
        (agent-workspace-test-act--wait
         (lambda () (agent-workspace-agent-issue (car (agent-workspace-test-act--crew project)))))
        (agent-workspace-test-act--look project)
        (should (= (length (agent-workspace-test-act--crew project)) 1))))))

(ert-deftest agent-workspace-scaling-act/one-more-after-a-wait-up-to-the-limit ()
  "Its builder busy and issues waiting: one more past add_after_minutes, not
before; one at a time; at the limit none, said once, however many looks,
and again only once nothing was ready."
  (agent-workspace-test-act "more"
    (let ((agent-workspace-scaling-max-per-role 2))
      (dotimes (n 9) (agent-workspace-test-act--issue project (format "hold: %d" n) "build"))
      (agent-workspace-test-act--fetch project)
      (agent-workspace-test-act--look project)
      (let ((busy (lambda ()
                    (agent-workspace-test-act--wait
                     (lambda () (seq-every-p #'agent-workspace-agent-issue (agent-workspace-test-act--crew project))))
                    (agent-workspace-test-act--fetch project)))
            (limits (lambda () (agent-workspace-test-act--said project "scaling adds no"))))
        (funcall busy)
        (agent-workspace-test-act--look project)
        (should (= (length (agent-workspace-test-act--crew project)) 1))
        (agent-workspace-test-act--waited
          (agent-workspace-test-act--look project)
          (agent-workspace-test-act--look project)
          (should (= (length (agent-workspace-test-act--crew project)) 2))
          (should-not (funcall limits))
          (funcall busy)
          (dotimes (_ 3) (agent-workspace-test-act--look project))
          (should (= (length (agent-workspace-test-act--crew project)) 2))
          (should (= (length (funcall limits)) 1))
          (should (string-match-p "\\`scaling adds no builder: 7 issues are ready, .* max_per_role is 2\\'"
                                  (car (funcall limits))))
          ;; Below it for a moment, issues still there: not said again.
          (let ((agent-workspace-scaling-add-after-minutes 60)) (agent-workspace-test-act--look project))
          (agent-workspace-test-act--look project)
          (should (= (length (funcall limits)) 1)))
        (should (= (length (agent-workspace-test-act--said project "added by scaling")) 2))
        (let ((logged (agent-workspace-test-act--logged project)))
          (should (equal (mapcar #'car logged) '("added" "added" "held")))
          (should (equal (butlast (nth 2 logged)) '("held" "builder" nil)))
          (should (equal (concat "scaling adds no builder: " (nth 3 (nth 2 logged))) (car (funcall limits)))))))))

(ert-deftest agent-workspace-scaling-act/one-asleep-woken-first ()
  "An agent of the role asleep, yours: woken, none added, not marked; one
whose loop is off left asleep, a new one added."
  (agent-workspace-test-act "asleep"
    (let ((ken (agent-workspace-test-act--settled (agent-workspace-create :role "builder" :name "ken"))))
      (agent-workspace-test-act--wait (lambda () (eq (agent-workspace-agent-state ken) 'nap)))
      (agent-workspace-loop-set ken nil)
      (agent-workspace-sleep ken)
      (agent-workspace-test-act--issue project "hold: one" "build")
      (agent-workspace-test-act--fetch project)
      (let ((facts (agent-workspace-scaling-decisions project)))
        (should (eq (plist-get (seq-find (lambda (one) (equal (plist-get one :role) "builder")) facts) :action) 'add)))
      (setf (agent-workspace-agent-loop ken) t)
      (agent-workspace-test-act--look project)
      (should (equal (agent-workspace-test-act--crew project) (list ken)))
      (should-not (eq (agent-workspace-agent-state ken) 'asleep))
      (should-not (agent-workspace-scaled-p ken))
      (should (equal (agent-workspace-test-act--said project "by scaling")
                     '("woken by scaling: 1 issue is ready for it, and none of its agents runs")))
      (should (equal (agent-workspace-test-act--logged project)
                     '(("woken" "builder" "ken" "1 issue is ready for it, and none of its agents runs"))))
      (agent-workspace-test-act--wait (lambda () (agent-workspace-agent-issue ken))))))

;; ====== AS THE SHELL ASKS ======

(defun agent-workspace-test-act--status (project &optional role)
  "PROJECT's scaling as status says it, or its ROLE's part."
  (let ((status (agent-workspace--scaling-status project)))
    (if role
        (seq-find (lambda (one) (equal (plist-get one :role) role)) (plist-get status :roles))
      status)))

(ert-deftest agent-workspace-scaling-act/its-status ()
  "The lead alone: every role said, though none has an agent, its min, max
and times its own.  An issue ready: its first agent is to be added; asking
adds nobody.  Off: nil."
  (agent-workspace-test-act "status"
    (agent-workspace-crew-setting-set project 'scaling 'roles
                                      '(:builder (:max 2 :min 0 :add_after_minutes 3)))
    (agent-workspace-test-act--fetch project)
    (let ((status (agent-workspace-test-act--status project)))
      (should-not (plist-get status :stopped))
      (should (= (plist-get status :agents) 1))
      (should (= (plist-get status :max-agents) 8))
      (should (equal (mapcar (lambda (role) (plist-get role :role)) (plist-get status :roles))
                     (mapcar #'car (agent-workspace-roles project)))))
    (should (equal (agent-workspace-test-act--status project "builder")
                   '(:role "builder" :scales t :action stay :why "no issue is ready for it, and it has no agent"
                     :agent nil :may-leave nil :until nil :limit nil :held nil :min 0 :max 2
                     :add-after-minutes 3 :down-to-one-after-minutes 15 :down-to-zero-after-minutes 60)))
    (should (equal (agent-workspace-test-act--status project "lead")
                   '(:role "lead" :scales nil :action stay :why "it leads the crew, and a lead never scales"
                     :agent nil :may-leave nil :until nil :limit nil :held nil)))
    (agent-workspace-test-act--issue project "hold: one" "build")
    (agent-workspace-test-act--fetch project)
    (let ((builder (agent-workspace-test-act--status project "builder")))
      (should (eq (plist-get builder :action) 'add))
      (should (equal (plist-get builder :why) "1 issue is ready for it, and the crew has no builder")))
    (should-not (agent-workspace-test-act--crew project))
    (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
    (should-not (agent-workspace-test-act--status project))))

(ert-deftest agent-workspace-scaling-act/its-status-s-limit ()
  "A limit that would stop one more is said before an issue needs it, and as
one does; not for a role with an agent asleep to wake."
  (agent-workspace-test-act "status-limit"
    (agent-workspace-test-act--fetch project)
    (let ((agent-workspace-scaling-max-agents 1)
          (limit (lambda ()
                   (let ((builder (agent-workspace-test-act--status project "builder")))
                     (list (plist-get builder :action) (plist-get builder :limit) (plist-get builder :held))))))
      (should (equal (funcall limit) '(stay max-agents "the crew has 1 agent, and max_agents is 1")))
      (agent-workspace-test-act--issue project "hold: one" "build")
      (agent-workspace-test-act--fetch project)
      (should (equal (funcall limit) '(stay max-agents "the crew has 1 agent, and max_agents is 1"))))
    (let ((ken (agent-workspace-test-act--settled (agent-workspace-create :role "tester" :name "ken")))
          (agent-workspace-scaling-max-per-role 1))
      (agent-workspace-test-act--wait (lambda () (eq (agent-workspace-agent-state ken) 'nap)))
      (should (eq (plist-get (agent-workspace-test-act--status project "tester") :limit) 'max-per-role))
      (agent-workspace-sleep ken)
      (should-not (plist-get (agent-workspace-test-act--status project "tester") :limit)))))

(ert-deftest agent-workspace-scaling-act/its-status-stopped ()
  "On, but nobody is added or removed: the crew paused, its app not open, or
its crew without an agent: why, each role still said, its min and max too."
  (agent-workspace-test-act "status-stopped"
    (agent-workspace-test-act--fetch project)
    (cl-letf (((symbol-function 'agent-workspace-paused-p) #'always))
      (should (string-search "the crew is paused" (plist-get (agent-workspace-test-act--status project) :stopped))))
    (cl-letf (((symbol-function 'agent-workspace-agents) #'ignore))
      (should (string-search "the crew has no agent" (plist-get (agent-workspace-test-act--status project) :stopped))))
    (cl-letf (((symbol-function 'agent-workspace--app) #'ignore))
      (should (equal (plist-get (agent-workspace-test-act--status project) :stopped) "its app isn't open in Emacs"))
      (let ((builder (agent-workspace-test-act--status project "builder")))
        (should (plist-get builder :scales))
        (should (eq (plist-get builder :action) 'stay))
        (should (equal (plist-get builder :why) "its app isn't open in Emacs"))
        (should-not (plist-get builder :limit))
        (should (= (plist-get builder :max) 3)))
      (should-not (plist-get (agent-workspace-test-act--status project "lead") :scales)))))

;; ====== FAILURES ======

(ert-deftest agent-workspace-scaling-act/one-that-doesn-t-start ()
  "Its session failing: said once its loop's tries are over, no other added,
the next try later, of the same agent; that failing too, twice as late.  It
starts: its failures forgotten."
  (agent-workspace-test-act "failing"
    (let ((fails t)
          (config (symbol-function 'agent-workspace--config))
          (failures (lambda () (agent-workspace-test-act--said project "tries again in ")))
          (later (lambda ()
                   (agent-workspace--scaling-role-put
                    project :tries "builder"
                    (plist-put (agent-workspace--scaling-try project "builder") :until 0)))))
      (agent-workspace-test-act--issue project "hold: one" "build")
      (agent-workspace-test-act--fetch project)
      (cl-letf (((symbol-function 'agent-workspace--config)
                 (lambda (agent) (if fails (error "No such program") (funcall config agent)))))
        (agent-workspace-test-act--waited
          (agent-workspace-test-act--look project)
          (let ((ada (car (agent-workspace-test-act--crew project)))
                (scaling (lambda () (seq-filter (lambda (text) (string-search "scaling tries" text)) (funcall failures)))))
            (agent-workspace-test-act--wait (lambda () (agent-workspace--loop-get ada :stopped)))
            (dotimes (_ 3) (agent-workspace-test-act--look project))
            (should (equal (agent-workspace-test-act--crew project) (list ada)))
            (should (= (length (funcall scaling)) 1))
            (should (string-match-p "\\`didn't start: .*No such program; scaling tries again in 10m\\'"
                                    (car (funcall scaling))))
            (funcall later)
            (agent-workspace-test-act--look project)
            (agent-workspace-test-sleep 0.1)
            (agent-workspace-test-act--look project)
            (should (equal (agent-workspace-test-act--crew project) (list ada)))
            (should (= (length (funcall scaling)) 2))
            (should (string-suffix-p "in 20m" (cadr (funcall scaling))))
            (setq fails nil)
            (funcall later)
            (agent-workspace-test-act--look project)
            (agent-workspace-test-act--wait (lambda () (agent-workspace-agent-issue ada)))
            (agent-workspace-test-act--look project)
            (should-not (agent-workspace--scaling-try project "builder"))
            (should (equal (agent-workspace-test-act--crew project) (list ada)))))))))

(ert-deftest agent-workspace-scaling-act/one-that-can-t-be-made ()
  "Its worktree not made: nobody in the crew, said once, not tried again at
the next look.  One whose session ended before it took an issue: a failure
too, and the same one started again."
  (agent-workspace-test-act "not-made"
    (agent-workspace-test-act--issue project "hold: one" "build")
    (agent-workspace-test-act--fetch project)
    (cl-letf (((symbol-function 'agent-workspace-worktree-ensure) (lambda (&rest _) (error "Disk full"))))
      (dotimes (_ 3) (agent-workspace-test-act--look project)))
    (should-not (agent-workspace-test-act--crew project))
    (should (= (length (agent-workspace-test-act--said project "Disk full; scaling tries again in 10m")) 1))
    (should (equal (agent-workspace-test-act--logged project)
                   `(("failed" "builder" nil ,(car (agent-workspace-test-act--said project "no builder added: "))))))
    (agent-workspace--scaling-role-put project :tries "builder" nil)
    (agent-workspace-test-act--look project)
    (let ((ada (car (agent-workspace-test-act--crew project))))
      (agent-workspace--stop ada 'home)
      (dotimes (_ 2) (agent-workspace-test-act--look project))
      (should (equal (agent-workspace-test-act--said project "its session ended")
                     '("didn't start: its session ended; scaling tries again in 10m")))
      (should (eq (agent-workspace-agent-state ada) 'home))
      (agent-workspace--scaling-role-put project :tries "builder" nil)
      (agent-workspace-test-act--look project)
      (should (equal (agent-workspace-test-act--crew project) (list ada)))
      (should-not (eq (agent-workspace-agent-state ada) 'home))
      (let ((name (agent-workspace-agent-name ada))
            (why "1 issue is ready for it, and the crew has no builder"))
        (should (equal (cdr (agent-workspace-test-act--logged project))
                       `(("added" "builder" ,name ,why)
                         ("failed" "builder" ,name "didn't start: its session ended; scaling tries again in 10m")
                         ("started" "builder" ,name ,why))))))))

;; ====== ITS SWITCH, ITS LOOKS ======

(ert-deftest agent-workspace-scaling-act/off-nothing ()
  "Turned off: no look to come, and one called adds nobody; the agents there
stay.  On again: a look to come.  Its crew closing: none."
  (agent-workspace-test-act "off"
    (let ((timer (lambda () (memq (agent-workspace--scaling-get project :timer) timer-list))))
      (agent-workspace-test-act--issue project "hold: one" "build")
      (agent-workspace-test-act--fetch project)
      (should (funcall timer))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should-not (funcall timer))
      (agent-workspace-test-act--fetch project)
      (agent-workspace-test-act--look project)
      (should-not (funcall timer))
      (should-not (agent-workspace-test-act--crew project))
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (should (funcall timer))
      (agent-workspace-test-act--look project)
      (should (agent-workspace-test-act--crew project))
      (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
      (should (= (length (agent-workspace-test-act--crew project)) 1))
      (agent-workspace-crew-setting-set project 'scaling 'enabled t)
      (agent-workspace-close project)
      (should-not (funcall timer)))))

(ert-deftest agent-workspace-scaling-act/looks-by-itself ()
  "A change brings a look in a moment, a burst of them one; the look over,
the next by the clock.  An issue filed: its agent comes and takes it, with
no look called."
  (agent-workspace-test-act "by-itself"
    (let ((agent-workspace--scaling-moment 0.2)
          (agent-workspace--scaling-every 0.5)
          (agent-workspace--loop-debounce 0.2))
      (agent-workspace--scaling-stop project)
      (agent-workspace--scaling-soon project)
      (let ((timer (agent-workspace--scaling-get project :timer)))
        (agent-workspace--scaling-soon project)
        (should (eq (agent-workspace--scaling-get project :timer) timer)))
      (agent-workspace-test-act--issue project "hold: one" "build")
      (agent-workspace--loop-changed project)
      (agent-workspace-test-act--wait
       (lambda () (seq-some #'agent-workspace-agent-issue (agent-workspace-test-act--crew project))))
      (agent-workspace-test-sleep 1.5)
      (should (= (length (agent-workspace-test-act--crew project)) 1)))))

(ert-deftest agent-workspace-scaling-act/a-wait-read-with-its-app-hidden ()
  "Its app not shown: the ready issues' histories read all the same, those
alone, so that their waits are known."
  (agent-workspace-test-act "hidden"
    (let ((agent-workspace-pulse t)
          (asked nil)
          (bd (symbol-function 'agent-workspace--bd)))
      (agent-workspace-create :role "builder" :name "ken" :issue (agent-workspace-test-act--issue project "hold: one" "build"))
      (let ((id (agent-workspace-test-act--issue project "hold: two" "build"))
            (pane (agent-workspace--pulse-buffer project)))
        (agent-workspace-test-act--fetch project)
        ;; What it read while its app was shown, over: one being read isn't
        ;; asked for again.
        (agent-workspace-test-act--wait (lambda () (not (agent-workspace--pulse-reading-p pane))))
        (with-current-buffer pane
          (clrhash agent-workspace--pulse-history))
        (cl-letf (((symbol-function 'agent-workspace--shown-p) #'ignore)
                  ((symbol-function 'agent-workspace--bd)
                   (lambda (dir args callback)
                     (when (equal (car args) "history") (push (cadr args) asked))
                     (funcall bd dir args callback))))
          (agent-workspace-test-act--look project)
          (should (equal asked (list id)))
          (agent-workspace-test-act--wait
           (lambda () (not (buffer-local-value 'agent-workspace--pulse-all pane)))))))))

;; ====== ONE FEWER ======

(defun agent-workspace-test-act--idle (project name &optional minutes role)
  "An agent NAME of PROJECT, yours, a builder (or ROLE), idle for MINUTES (120)."
  (let ((agent (agent-workspace-test-act--settled (agent-workspace-create :role (or role "builder") :name name))))
    (agent-workspace-test-act--wait (lambda () (eq (agent-workspace-agent-state agent) 'nap)))
    (agent-workspace-test-act--wait (lambda () (not (agent-workspace--loop-get agent :busy))))
    (ignore project)
    (puthash agent (- (float-time) (* 60 (or minutes 120))) agent-workspace--scaling-rested)
    agent))

(defun agent-workspace-test-act--fetched (project)
  "Wait for PROJECT's issues, asked for before one goes, if they were."
  (when-let* ((asked (agent-workspace--scaling-get project :leaving)))
    (agent-workspace-test-act--wait
     (lambda () (>= (or (plist-get (agent-workspace-issues-data project) :started) 0) asked)))))

(defun agent-workspace-test-act--fewer (project)
  "Looks at PROJECT's queues till one agent went, or none does: those left.
Their names, the lead's too."
  (dotimes (_ 2)
    (agent-workspace-test-act--look project)
    (agent-workspace-test-act--fetched project))
  (agent-workspace-test-act--names project))

(defun agent-workspace-test-act--names (project)
  "PROJECT's agents' names."
  (mapcar #'agent-workspace-agent-name (agent-workspace-agents project)))

(defun agent-workspace-test-act--why (project agent)
  "Why AGENT, of PROJECT, stays, or nil."
  (or (agent-workspace--scaling-stays agent (agent-workspace-issues-data project) (float-time))
      (agent-workspace--scaling-work agent)))

(defun agent-workspace-test-act--kept (project agent)
  "Looks at PROJECT's queues till AGENT went: nil, or why it's still there.
What its worktrees said at the look, first: asked again, they may not."
  (let ((work (symbol-function 'agent-workspace--scaling-work))
        (why nil))
    (cl-letf (((symbol-function 'agent-workspace--scaling-work)
               (lambda (one)
                 (let ((said (funcall work one)))
                   (when (and said (eq one agent)) (setq why said))
                   said))))
      (agent-workspace-test-act--fewer project))
    (and (memq agent (agent-workspace-agents project))
         (or why (agent-workspace-test-act--why project agent) "nothing holds it, but no look removed it"))))

(defmacro agent-workspace-test-act--stays (name why &rest body)
  "BODY in a new project NAME whose builder ken has been idle for 2 hours.
Without it ken may go; with it, not, WHY in words."
  (declare (indent 2))
  `(agent-workspace-test-act ,name
     (let ((ken (agent-workspace-test-act--idle project "ken")))
       (agent-workspace-test-act--fetch project)
       (should-not (agent-workspace-test-act--why project ken))
       ,@body
       (should (string-search ,why (or (agent-workspace-test-act--why project ken) "")))
       (should (member "ken" (agent-workspace-test-act--fewer project)))
       (should (file-directory-p (agent-workspace-agent-worktree ken)))
       (should-not (agent-workspace-test-act--said project "removed by scaling")))))

(defun agent-workspace-test-act--commit (dir file)
  "FILE made in the worktree DIR and committed, on what's checked out."
  (let ((default-directory dir))
    (write-region "new\n" nil file)
    (agent-workspace-test-act--run "git" "add" file)
    (agent-workspace-test-act--run "git" "commit" "-q" "-m" file)))

(defun agent-workspace-test-act--library (agent branch)
  "A repository ui, and AGENT's worktree of it on BRANCH: (UI . WORKTREE)."
  (let ((ui (file-name-as-directory (concat (directory-file-name (agent-workspace-agent-project agent)) "-ui")))
        (dir (file-name-as-directory (expand-file-name "ui" (agent-workspace--repositories-dir agent)))))
    (when (file-exists-p ui) (delete-directory ui t))
    (make-directory ui t)
    (let ((default-directory ui))
      (agent-workspace-test-act--run "git" "init" "-q" "-b" "main")
      (agent-workspace-test-git-user)
      (agent-workspace-test-act--run "git" "commit" "-q" "--allow-empty" "-m" "first")
      (agent-workspace-test-act--run "git" "worktree" "add" "-q" "-b" branch dir))
    (cons ui dir)))

(defun agent-workspace-test-act--branches (repository)
  "REPOSITORY's branches."
  (let ((default-directory repository))
    (split-string (agent-workspace-test-act--run "git" "for-each-ref" "--format=%(refname:short)" "refs/heads/")
                  "\n" t)))

(ert-deftest agent-workspace-scaling-act/an-idle-one-goes ()
  "Yours, idle for the longer time: out of the crew, its worktree and its
resting branch gone, crew.json without it at once, said why.  The issues
fetched again first: not at the first look.  The lead, idle as long, never."
  (agent-workspace-test-act "goes"
    (let* ((ken (agent-workspace-test-act--idle project "ken"))
           (dir (agent-workspace-agent-worktree ken)))
      (puthash (agent-workspace-agent "lea" project) (- (float-time) 90000) agent-workspace--scaling-rested)
      (should-not (agent-workspace-scaled-p ken))
      (agent-workspace-test-act--fetch project)
      (agent-workspace-test-act--look project)
      (should (agent-workspace-agent "ken" project))
      (agent-workspace-test-act--fetched project)
      (agent-workspace-test-act--look project)
      (should (equal (agent-workspace-test-act--names project) '("lea")))
      (should-not (file-exists-p dir))
      (should (equal (agent-workspace-test-act--branches project) '("agent/lea" "main")))
      (should-not (seq-find (lambda (entry) (equal (plist-get entry :name) "ken"))
                            (plist-get (car (agent-workspace-crew-read project t)) :agents)))
      (should (equal (agent-workspace-test-act--said project "by scaling")
                     '("removed by scaling: ken has been idle for 2h, and it goes after down_to_zero_after_minutes (60)")))
      (should (equal (agent-workspace-test-act--logged project)
                     '(("removed" "builder" "ken"
                        "ken has been idle for 2h, and it goes after down_to_zero_after_minutes (60)"))))
      (should (equal (agent-workspace-test-act--fewer project) '("lea")))
      (should (string-search "leads" (agent-workspace-test-act--why project (agent-workspace-agent "lea" project)))))))

(ert-deftest agent-workspace-scaling-act/down-to-one-then-to-none ()
  "Three idle for more than the shorter time: down to one, the one idle the
longest first, one at a time; the last one only after the longer time."
  (agent-workspace-test-act "down"
    (let ((ken (agent-workspace-test-act--idle project "ken" 20)))
      (agent-workspace-test-act--idle project "bob" 50)
      (agent-workspace-test-act--idle project "ivy" 30)
      (agent-workspace-test-act--fetch project)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken" "ivy")))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (puthash ken (- (float-time) 3660) agent-workspace--scaling-rested)
      (should (equal (agent-workspace-test-act--fewer project) '("lea"))))))

(ert-deftest agent-workspace-scaling-act/one-at-work-keeps-no-other ()
  "ken holds an issue: bob, idle for the shorter time, goes, said by his own
time; ivy, idle since later, waits for hers, and status says when."
  (agent-workspace-test-act "at-work"
    (agent-workspace-test-act--idle project "ken" 300)
    (agent-workspace-test-act--idle project "bob" 50)
    (agent-workspace-test-act--idle project "ivy" 4)
    (let ((id (agent-workspace-test-act--issue project "hold: one" "build"))
          (status (lambda (key) (plist-get (agent-workspace-test-act--status project "builder") key))))
      (agent-workspace-test-act--run "bd" "update" id "--assignee" "ken" "--status" "in_progress")
      (agent-workspace-test-act--fetch project)
      (should (equal (funcall status :may-leave) '("bob")))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken" "ivy")))
      (should (equal (agent-workspace-test-act--logged project)
                     '(("removed" "builder" "bob"
                        "bob has been idle for 50m, and it goes after down_to_one_after_minutes (15)"))))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken" "ivy")))
      (should (eq (funcall status :action) 'stay))
      (should (equal (funcall status :may-leave) '("ivy")))
      (should (equal (funcall status :why) "ivy has been idle for 4m: it goes after down_to_one_after_minutes (15)"))
      (should (< (abs (- (funcall status :until) (float-time) (* 11 60))) 60)))))

(ert-deftest agent-workspace-scaling-act/the-next-one-by-its-own-time ()
  "The one idle the longest kept: the next goes in its place, but only once
its own time is over, and its own why is said."
  (agent-workspace-test-act "next"
    (let ((ken (agent-workspace-test-act--idle project "ken" 90))
          (ivy (agent-workspace-test-act--idle project "ivy" 4)))
      (agent-workspace-test-act--fetch project)
      (puthash ken (cons (+ (float-time) 3600) "kept") agent-workspace--scaling-kept)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken" "ivy")))
      (puthash ivy (- (float-time) 1200) agent-workspace--scaling-rested)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (should (equal (agent-workspace-test-act--logged project)
                     '(("removed" "builder" "ivy"
                        "ivy has been idle for 20m, and it goes after down_to_one_after_minutes (15)")))))))

(ert-deftest agent-workspace-scaling-act/one-whose-issue-is-in-review-goes ()
  "Its issue handed on, to nobody yet: it goes as any other.  Sent back to
it, the issue is unassigned, for any of its role."
  (agent-workspace-test-act "in-review"
    (agent-workspace-crew-setting-set project 'scaling 'exclude_roles ["reviewer"])
    (let* ((ken (agent-workspace-test-act--idle project "ken"))
           ;; Both at rest before it's filed: a loop would take it.
           (_ (agent-workspace-test-act--idle project "bob" 1))
           (id (agent-workspace-test-act--issue project "hold: one" "build")))
      (agent-workspace-test-act--run "bd" "update" id "--assignee" "ken" "--status" "in_progress")
      (agent-workspace-test-act--fetch project)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken" "bob")))
      (agent-workspace-test-act--run "bd" "update" id "--assignee" "" "--status" "open"
                                     "--remove-label" "build" "--add-label" "review")
      (agent-workspace-test-act--fetch project)
      (puthash ken (- (float-time) 1200) agent-workspace--scaling-rested)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "bob")))
      (agent-workspace-test-act--run "bd" "update" id "--assignee" "ken"
                                     "--remove-label" "review" "--add-label" "build")
      (agent-workspace-test-act--fetch project)
      (agent-workspace-test-act--look project)
      (agent-workspace-test-act--wait
       (lambda ()
         (equal (agent-workspace-test-act--said project "sent back to")
                (list (format "%s was sent back to ken, who left the crew: any builder takes it" id))))))))

(ert-deftest agent-workspace-scaling-act/a-pinned-one-stays ()
  "Pinned: it stays however long it's idle, another of its role goes;
unpinned, it goes.  The crew's last agent stays, pinned or not."
  (agent-workspace-test-act "pinned"
    (let ((ken (agent-workspace-test-act--idle project "ken" 300)))
      (agent-workspace-test-act--idle project "bob" 90)
      (agent-workspace-pin ken t)
      (agent-workspace-test-act--fetch project)
      (should (string-search "pinned" (agent-workspace-test-act--why project ken)))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (agent-workspace-pin ken nil)
      (agent-workspace-forget (agent-workspace-agent "lea" project) 'remove)
      (should (string-search "last agent" (agent-workspace-test-act--why project ken)))
      (should (equal (agent-workspace-test-act--fewer project) '("ken")))
      (agent-workspace-test-act--settled (agent-workspace-create :role "lead" :name "max"))
      (should (equal (agent-workspace-test-act--fewer project) '("max"))))))

(ert-deftest agent-workspace-scaling-act/a-min-reached-and-kept ()
  "A builder's min of 2, no issue: two added, one a look, no third; idle for
long, they stay, the one above it goes.  A limit that stops it: said once."
  (agent-workspace-test-act "min"
    (agent-workspace-crew-setting-set project 'scaling 'roles '(:builder (:min 2)))
    (agent-workspace-test-act--fetch project)
    (let ((agent-workspace-scaling-max-agents 2))
      (dotimes (_ 3) (agent-workspace-test-act--look project))
      (should (= (length (agent-workspace-test-act--crew project)) 1))
      (should (equal (agent-workspace-test-act--said project "scaling adds no")
                     '("scaling adds no builder: the crew has 1 builder, and its min in roles is 2, but the crew has 2 agents, and max_agents is 2"))))
    (dotimes (_ 3) (agent-workspace-test-act--look project))
    (should (equal (agent-workspace-test-act--said project "by scaling")
                   '("added by scaling: the crew has no builder, and its min in roles is 2"
                     "added by scaling: the crew has 1 builder, and its min in roles is 2")))
    (let ((names (agent-workspace-test-act--names project)))
      (should (= (length names) 3))
      (dolist (agent (agent-workspace-test-act--crew project))
        (agent-workspace-test-act--settled agent)
        (agent-workspace-test-act--wait (lambda () (eq (agent-workspace-agent-state agent) 'nap)))
        (agent-workspace-test-act--wait (lambda () (not (agent-workspace--loop-get agent :busy))))
        (puthash agent (- (float-time) 7200) agent-workspace--scaling-rested))
      (agent-workspace-test-act--idle project "zed" 300)
      (agent-workspace-test-act--fetch project)
      (should (equal (agent-workspace-test-act--fewer project) names))
      (should (equal (agent-workspace-test-act--fewer project) names)))))

(ert-deftest agent-workspace-scaling-act/off-nobody-goes ()
  "Scaling off: nobody is removed, however long they're idle."
  (agent-workspace-test-act "off-stays"
    (agent-workspace-test-act--idle project "ken")
    (agent-workspace-test-act--fetch project)
    (agent-workspace-crew-setting-set project 'scaling 'enabled nil)
    (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))))

;; ====== WHO STAYS ======

(ert-deftest agent-workspace-scaling-act/stays-with-an-issue ()
  "It holds an issue, by bd."
  (agent-workspace-test-act--stays "stays-issue" "holds an issue"
    (let ((id (agent-workspace-test-act--issue project "one" "build")))
      (agent-workspace-test-act--run "bd" "update" id "--assignee" "ken" "--status" "in_progress")
      (agent-workspace-test-act--fetch project))))

(ert-deftest agent-workspace-scaling-act/stays-given-an-issue-meanwhile ()
  "Free as it's looked at, given an issue outside Emacs before it goes: the
issues fetched again say so, and it stays."
  (agent-workspace-test-act "stays-meanwhile"
    (agent-workspace-test-act--idle project "ken")
    (agent-workspace-test-act--fetch project)
    (let ((refresh (symbol-function 'agent-workspace--issues-refresh))
          (given nil))
      (cl-letf (((symbol-function 'agent-workspace--issues-refresh)
                 (lambda (&rest args)
                   (unless given
                     (setq given (agent-workspace-test-act--issue project "one" "build"))
                     (agent-workspace-test-act--run "bd" "update" given "--assignee" "ken" "--status" "in_progress"))
                   (apply refresh args))))
        (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken"))))
      (should given)
      (should-not (agent-workspace-test-act--said project "removed by scaling")))))

(ert-deftest agent-workspace-scaling-act/stays-with-changes-not-committed ()
  "A file not committed in its worktree; looked at again only later."
  (agent-workspace-test-act--stays "stays-changes" "changes not committed"
    (write-region "new\n" nil (expand-file-name "new.txt" (agent-workspace-agent-worktree ken))))
  (agent-workspace-test-act "stays-recheck"
    (let* ((ken (agent-workspace-test-act--idle project "ken"))
           (file (expand-file-name "new.txt" (agent-workspace-agent-worktree ken))))
      (write-region "new\n" nil file)
      (agent-workspace-test-act--fetch project)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (delete-file file)
      (should (equal (agent-workspace-test-act--fewer project) '("lea" "ken")))
      (should-not (agent-workspace--scaling-get project :leaving))
      (puthash ken (list 0) agent-workspace--scaling-kept)
      (should (equal (agent-workspace-test-act--fewer project) '("lea"))))))

(ert-deftest agent-workspace-scaling-act/stays-with-changes-in-a-library ()
  "A file not committed in its worktree of another repository."
  (agent-workspace-test-act--stays "stays-library" "worktree of ui has changes not committed"
    (let ((library (agent-workspace-test-act--library ken "feat/ui")))
      (write-region "new\n" nil (expand-file-name "new.txt" (cdr library))))))

(ert-deftest agent-workspace-scaling-act/stays-with-a-commit-of-its-own ()
  "A commit on no other branch: on its resting branch, which goes with it;
on none, checked out alone; the same in a library."
  (agent-workspace-test-act--stays "stays-commit" "commit no other branch holds"
    (agent-workspace-test-act--commit (agent-workspace-agent-worktree ken) "new.txt"))
  (agent-workspace-test-act--stays "stays-detached" "commit no other branch holds"
    (let ((default-directory (agent-workspace-agent-worktree ken)))
      (agent-workspace-test-act--run "git" "checkout" "-q" "--detach"))
    (agent-workspace-test-act--commit (agent-workspace-agent-worktree ken) "new.txt"))
  (agent-workspace-test-act--stays "stays-library-commit" "worktree of ui has a commit no other branch holds"
    (let ((library (agent-workspace-test-act--library ken "feat/ui")))
      (let ((default-directory (cdr library)))
        (agent-workspace-test-act--run "git" "checkout" "-q" "--detach"))
      (agent-workspace-test-act--commit (cdr library) "new.txt"))))

(ert-deftest agent-workspace-scaling-act/stays-with-a-command-running ()
  "A command at work in its worktree, or in a library's; its background work."
  (dolist (where '(worktree library))
    (let ((process nil))
      (unwind-protect
          (agent-workspace-test-act--stays (format "stays-command-%s" where) "a command runs in its worktree"
            (let ((default-directory (if (eq where 'worktree)
                                         (agent-workspace-agent-worktree ken)
                                       (cdr (agent-workspace-test-act--library ken "feat/ui")))))
              (setq process (start-process "awsc-sleep" nil "sleep" "60"))
              (agent-workspace-test-act--wait (lambda () (agent-workspace--scaling-command ken)))))
        (when process (delete-process process)))))
  (agent-workspace-test-act--stays "stays-background" "background work"
    (puthash ken (list :commands 1) agent-workspace--background)))

(ert-deftest agent-workspace-scaling-act/goes-though-no-process-is-listed-once ()
  "The system listing no process once, as its own session's are looked for:
none of them is taken for a command running in its worktree, and it goes."
  (agent-workspace-test-act "unlisted-once"
    (let ((ken (agent-workspace-test-act--idle project "ken"))
          (table (symbol-function 'agent-workspace--process-table))
          (list-processes (symbol-function 'list-system-processes))
          (empty nil)
          (emptied 0))
      (agent-workspace-test-act--fetch project)
      (cl-letf (((symbol-function 'agent-workspace--process-table)
                 (lambda () (setq empty t) (funcall table)))
                ((symbol-function 'list-system-processes)
                 (lambda ()
                   (if (not empty) (funcall list-processes)
                     (cl-incf emptied)
                     (setq empty nil)))))
        (should-not (agent-workspace-test-act--kept project ken)))
      (should (> emptied 0)))))

(ert-deftest agent-workspace-scaling-act/stays-with-no-process-listed ()
  "The system never listing a process: what runs in its worktree isn't known,
and it stays."
  (let ((list-processes (symbol-function 'list-system-processes)))
    (unwind-protect
        (agent-workspace-test-act--stays "unlisted" "is unknown: the system lists no process"
          (fset 'list-system-processes #'ignore))
      (fset 'list-system-processes list-processes))))

(ert-deftest agent-workspace-scaling-act/stays-with-its-hand-raised ()
  "It asks you something."
  (agent-workspace-test-act--stays "stays-hand" "hand is raised"
    (setf (agent-workspace-agent-state ken) 'hand)))

(ert-deftest agent-workspace-scaling-act/stays-with-a-message-waiting ()
  "A message to it or of its waiting for your OK, one it's to answer, its
question to another not answered, an event queued for it, a prompt queued
in its session."
  (agent-workspace-test-act--stays "stays-message" "message of its waits"
    (let ((root (agent-workspace--root project)))
      (puthash root '((:id 1 :from "lea" :to "ken" :text "Hi")) agent-workspace--messages-waiting)
      (should (agent-workspace-test-act--why project ken))
      (puthash root '((:id 1 :from "ken" :to "lea" :text "Hi")) agent-workspace--messages-waiting)
      (should (agent-workspace-test-act--why project ken))
      (remhash root agent-workspace--messages-waiting)
      (should-not (agent-workspace-test-act--why project ken))
      (let ((lea (agent-workspace-agent "lea" project)))
        (puthash lea '((:message (:from "ken" :to "lea") :step asked)) agent-workspace--awaiting-answer)
        (should (string-search "another agent's answer" (agent-workspace-test-act--why project ken)))
        (remhash lea agent-workspace--awaiting-answer))
      (cl-letf (((symbol-function 'agent-workspace--loop-queued-p) (lambda (agent) (eq agent ken))))
        (should (string-search "prompt waits" (agent-workspace-test-act--why project ken))))
      (cl-letf (((symbol-function 'agent-workspace-inbox) (lambda (_) '((:id 1 :to "ken" :text "CI failed")))))
        (should (string-search "event is queued" (agent-workspace-test-act--why project ken))))
      (puthash ken '((:message (:from "lea" :to "ken") :step pending)) agent-workspace--awaiting-answer))))

(ert-deftest agent-workspace-scaling-act/stays-in-a-conversation ()
  "You wrote to it: it stays till you've seen its answer, and for an hour
after its turn; its next issue ends that.  Text typed at its prompt, or the
cursor in its session: it stays."
  (agent-workspace-test-act--stays "stays-talk" "wrote to it"
    (agent-workspace-room-post project :kind 'you :to "lea" :text "Hi")
    (should-not (agent-workspace-test-act--why project ken))
    (agent-workspace-room-post project :kind 'you :to "ken" :text "Hi")
    ;; Its turn ended 2 hours ago: over, once its answer is seen.
    (should-not (agent-workspace-test-act--why project ken))
    (setf (agent-workspace-agent-state ken) 'done)
    (should (string-search "answer" (agent-workspace-test-act--why project ken)))
    (setf (agent-workspace-agent-state ken) 'nap)
    (cl-letf (((symbol-function 'agent-workspace--loop-typed-p) (lambda (agent) (eq agent ken))))
      (should (string-search "text typed" (agent-workspace-test-act--why project ken))))
    (save-window-excursion
      (set-window-dedicated-p (selected-window) nil)
      (set-window-buffer (selected-window) (agent-workspace-agent-buffer ken))
      (should (string-search "cursor" (agent-workspace-test-act--why project ken))))
    (puthash ken (- (float-time) 1800) agent-workspace--scaling-rested)
    (should (agent-workspace-test-act--why project ken))
    (setf (agent-workspace-agent-issue ken) "demo-1")
    (agent-workspace--scaling-remove-changed-h ken 'issue)
    (setf (agent-workspace-agent-issue ken) nil)
    (should-not (agent-workspace-test-act--why project ken))
    (agent-workspace-room-post project :kind 'you :to "all" :text "Hi")))

(ert-deftest agent-workspace-scaling-act/stays-for-what-it-made ()
  "An agent it made for one job, or a temporary monitor of its."
  (agent-workspace-test-act--stays "stays-made" "for one job"
    (cl-letf (((symbol-function 'agent-workspace--monitors-state)
               (lambda (_) '(:monitors ((:name "ci" :temporary t :made-by "ken"))))))
      (should (string-search "monitor" (agent-workspace-test-act--why project ken))))
    (cl-letf (((symbol-function 'agent-workspace--once-get)
               (lambda (agent key) (and (eq key :maker) (equal (agent-workspace-agent-name agent) "lea") ken))))
      (should (string-search "for one job" (agent-workspace-test-act--why project ken))))
    (puthash (agent-workspace-test-act--settled (agent-workspace-create :role "tester" :name "ivy"))
             (list :maker ken) agent-workspace--once)))

;; ====== ITS WORK ======

(ert-deftest agent-workspace-scaling-act/its-branches-with-work-stay ()
  "Its branch with commits not merged stays, in its project and in a library,
said, no worktree holding it; one merged goes."
  (agent-workspace-test-act "branches"
    (let* ((ken (agent-workspace-test-act--idle project "ken"))
           (dir (agent-workspace-agent-worktree ken))
           (library (agent-workspace-test-act--library ken "feat/ui")))
      (let ((default-directory dir)) (agent-workspace-test-act--run "git" "checkout" "-q" "-b" "feat/x"))
      (agent-workspace-test-act--commit dir "new.txt")
      (agent-workspace-test-act--commit (cdr library) "new.txt")
      (agent-workspace-test-act--fetch project)
      (should-not (agent-workspace-test-act--kept project ken))
      (should (equal (agent-workspace-test-act--names project) '("lea")))
      (should-not (file-exists-p dir))
      (should-not (file-exists-p (cdr library)))
      (should (equal (agent-workspace-test-act--branches project) '("agent/lea" "feat/x" "main")))
      (should (equal (agent-workspace-test-act--branches (car library)) '("feat/ui" "main")))
      (should-not (agent-workspace--branch-holder project "feat/x"))
      (should-not (agent-workspace--branch-holder (car library) "feat/ui"))
      (should (string-suffix-p "; not merged yet, kept: feat/x, feat/ui (ui)"
                               (car (agent-workspace-test-act--said project "removed by scaling"))))
      (should (string-suffix-p "; not merged yet, kept: feat/x, feat/ui (ui)"
                               (nth 3 (car (agent-workspace-test-act--logged project)))))
      (agent-workspace-test-act--library (setq ken (agent-workspace-test-act--idle project "ken")) "feat/ui")
      (should-not (agent-workspace-test-act--kept project ken))
      (should (equal (agent-workspace-test-act--names project) '("lea")))
      (should (equal (agent-workspace-test-act--branches (car library)) '("main"))))))

(ert-deftest agent-workspace-scaling-act/work-sent-back-to-one-that-left ()
  "An issue returned to an agent that left: unassigned, said once, and
another of its role takes it, Emacs restarted since or not.  One of somebody
who never was in the crew, or of an agent in it, stays theirs."
  (agent-workspace-test-act "returned"
    (agent-workspace-test-act--idle project "ken")
    (agent-workspace-test-act--fetch project)
    (should (equal (agent-workspace-test-act--fewer project) '("lea")))
    (let* ((give (lambda (title who)
                   (let ((id (agent-workspace-test-act--issue project title "build")))
                     (agent-workspace-test-act--run "bd" "update" id "--assignee" who)
                     id)))
           (whose (lambda (id)
                    (agent-workspace-test-act--fetch project)
                    (plist-get (seq-find (lambda (issue) (equal (plist-get issue :id) id))
                                         (plist-get (agent-workspace-issues-data project) :issues))
                               :assignee)))
           (returned (funcall give "hold: back" "ken"))
           (theirs (funcall give "hold: theirs" "somebody"))
           (hers (funcall give "hold: hers" "lea")))
      ;; By the crew's log alone, as after a restart.
      (clrhash agent-workspace--scaling-left)
      (agent-workspace-test-act--fetch project)
      (dotimes (_ 3) (agent-workspace-test-act--look project))
      (agent-workspace-test-act--wait (lambda () (agent-workspace-test-act--said project "sent back to ken")))
      (should (equal (agent-workspace-test-act--said project "sent back to")
                     (list (format "%s was sent back to ken, who left the crew: any builder takes it" returned))))
      (should (member (funcall whose returned) '(nil "")))
      (agent-workspace-test-act--look project)
      (let ((new (car (agent-workspace-test-act--crew project))))
        (should (equal (agent-workspace-agent-role new) "builder"))
        (agent-workspace-test-act--wait (lambda () (equal (agent-workspace-agent-issue new) returned))))
      (should (equal (funcall whose theirs) "somebody"))
      (should (equal (funcall whose hers) "lea")))))

;; ====== THE PROJECT'S CREW ======

(ert-deftest agent-workspace-scaling-act/not-in-the-project-s-crew ()
  "Saved as the project's crew: without the agent scaling added, said so;
crew.json keeps it, marked.  Pinned, it's in it.  Its mark taken out by hand (gR): yours."
  (agent-workspace-test-act "project-crew"
    (agent-workspace-test-act--issue project "hold: one" "build")
    (agent-workspace-test-act--fetch project)
    (agent-workspace-test-act--look project)
    (let* ((ada (agent-workspace-test-act--settled (car (agent-workspace-test-act--crew project))))
           (name (agent-workspace-agent-name ada))
           (file (expand-file-name ".agent-shell/agent-workspace/crew.json" project))
           (said nil))
      (cl-letf (((symbol-function 'message)
                 (lambda (format &rest args) (when format (push (apply #'format format args) said)))))
        (should (equal (plist-get (agent-workspace-crew-save-project project) :agents) '("lea"))))
      (should (seq-some (lambda (text) (string-search (format "(without %s, added by scaling)" name) text)) said))
      (should-not (string-search name (with-temp-buffer
                                        (insert-file-contents (expand-file-name ".agent-workspace/crew.json" project))
                                        (buffer-string))))
      (agent-workspace-pin ada t)
      (should (member name (plist-get (agent-workspace-crew-save-project project) :agents)))
      (let ((text (with-temp-buffer
                    (insert-file-contents (expand-file-name ".agent-workspace/crew.json" project))
                    (buffer-string))))
        (should (string-search "\"pinned\": true" text))
        (should-not (string-search "scaled" text)))
      (agent-workspace-pin ada nil)
      (agent-workspace-crew-save-project project)
      (agent-workspace-crew-save project)
      (let ((text (with-temp-buffer (insert-file-contents file) (buffer-string))))
        (should (string-search "\"scaled\": true" text))
        (write-region (string-replace "\"scaled\": true" "\"scaled\": false" text) nil file nil 'silent))
      (with-current-buffer (agent-workspace--issues-buffer project)
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
          (agent-workspace-crew-reload)))
      (should-not (agent-workspace-scaled-p ada))
      (should (member name (plist-get (agent-workspace-crew-save-project project) :agents))))))

(provide 'agent-workspace-scaling-act-tests)

;;; agent-workspace-scaling-act-tests.el ends here
