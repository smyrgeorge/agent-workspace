;;; agent-workspace-scaling-act-tests.el --- Tests for Agent workspace: a crew scaled up  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-scaling-act.el: with scaling on, the agents its decisions
;; ask for started, nobody asked.  With the lead alone, a ready issue brings
;; one agent, which takes it; one issue never brings two, its crew started
;; again too; one more after the wait; an asleep one woken first; what's
;; said, each once; a start that fails tried again later, the same agent; off,
;; nothing.  Real crews of stand-in agents (tests/stand-in.el) on throwaway
;; projects, their issues the stand-in bd's; its looks called, not waited for.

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
                           '("added by scaling: 1 issue is ready for it, and the crew has no builder")))))))))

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
        (should (= (length (agent-workspace-test-act--said project "added by scaling")) 2))))))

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
      (agent-workspace-test-act--wait (lambda () (agent-workspace-agent-issue ken))))))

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
      (should-not (eq (agent-workspace-agent-state ada) 'home)))))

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

;; ====== THE PROJECT'S CREW ======

(ert-deftest agent-workspace-scaling-act/not-in-the-project-s-crew ()
  "Saved as the project's crew: without the agent scaling added, said so;
crew.json keeps it, marked.  Its mark taken out by hand (gR): yours."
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
