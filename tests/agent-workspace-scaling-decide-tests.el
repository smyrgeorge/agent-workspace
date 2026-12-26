;;; agent-workspace-scaling-decide-tests.el --- Tests for Agent workspace: which role needs an agent  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-scaling-decide.el: whether each role gets an agent, loses
;; one or stays, and why.  The rules, from figures and a time: the first
;; agent, one more after a wait, not for a short burst, not for a role that
;; isn't the bottleneck, whose work is held up after it, or that one more
;; doesn't help; one fewer once idle; a role's own times and its min; each limit reached and not, named; the
;; roles left out.  Then what it knows: the queue a new agent would take
;; from, a wait only once its history is read, idle since when, where a
;; role's work goes on to; nothing run and nobody started or removed.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defconst agent-workspace-test-decide--now 1000000.0
  "The time the tests decide at.")

(defun agent-workspace-test-decide--ago (minutes)
  "MINUTES before the tests' time."
  (- agent-workspace-test-decide--now (* 60 minutes)))

(defun agent-workspace-test-decide--row (role &rest keys)
  "ROLE's figures: one agent of it busy, nothing ready, with KEYS instead.
:waited MINUTES for :since; :rests for :idle and :going, the agents that
aren't pinned, idle for as many minutes each, the longest first:
\((\"ken\" . 20) (\"ada\" . 4)), or MINUTES, all of them, ken, ada and eve.
:count, :up, :running and :left as :agents and :ready make them, unless
said."
  (let* ((agents (if (plist-member keys :agents) (plist-get keys :agents) 1))
         (ready (or (plist-get keys :ready) 0))
         (pinned (or (plist-get keys :pinned) 0))
         (waited (plist-get keys :waited))
         (rests (plist-get keys :rests))
         (going (if (numberp rests)
                    (mapcar (lambda (name) (cons name rests)) (take (- agents pinned) '("ken" "ada" "eve")))
                  rests)))
    (append keys
            (list :role role :labels (list role) :agents agents :count agents :up agents :running agents
                  :starting 0 :free 0 :ready ready :left (+ ready agents) :pace 1800
                  :since (and waited (agent-workspace-test-decide--ago waited))
                  :pinned pinned :idle (if (numberp rests) agents (length rests))
                  :going (mapcar (pcase-lambda (`(,name . ,minutes))
                                   (cons name (agent-workspace-test-decide--ago minutes)))
                                 going)))))

(defun agent-workspace-test-decide--all (rows &rest options)
  "What's decided of ROWS with OPTIONS over the defaults, a decision each.
:crew in OPTIONS: how many agents the crew has (default: the rows')."
  (agent-workspace--scaling-decide
   (list :roles rows
         :agents (or (plist-get options :crew) (apply #'+ (mapcar (lambda (row) (plist-get row :count)) rows)))
         :up (or (plist-get options :crew-up) (apply #'+ (mapcar (lambda (row) (plist-get row :up)) rows))))
   (append options '(:add-after-minutes 10 :down-to-one-after-minutes 15 :down-to-zero-after-minutes 60
                     :max-per-role 3 :max-agents 8))
   agent-workspace-test-decide--now))

(defun agent-workspace-test-decide--actions (rows &rest options)
  "The actions `agent-workspace-test-decide--all' gives ROWS with OPTIONS.
Each decision has its reason, on the way."
  (mapcar (lambda (decision)
            (should (stringp (plist-get decision :why)))
            (should-not (string-empty-p (plist-get decision :why)))
            (plist-get decision :action))
          (apply #'agent-workspace-test-decide--all rows options)))

(defun agent-workspace-test-decide--one (row &rest options)
  "What's decided of ROW alone with OPTIONS: (ACTION LIMIT WHY)."
  (let ((decision (car (apply #'agent-workspace-test-decide--all (list row) options))))
    (list (plist-get decision :action) (plist-get decision :limit) (plist-get decision :why))))

;; ====== THE RULES ======

(ert-deftest agent-workspace-scaling-decide/its-first-agent ()
  "An issue ready for a role with no agent: one, however short its wait, its
history read or not; nothing ready, none."
  (dolist (waited '(nil 0 90))
    (should (equal (agent-workspace-test-decide--one
                    (agent-workspace-test-decide--row "builder" :agents 0 :ready 1 :waited waited))
                   '(add nil "1 issue is ready for it, and the crew has no builder"))))
  (should (equal (agent-workspace-test-decide--one (agent-workspace-test-decide--row "builder" :agents 0))
                 '(stay nil "no issue is ready for it, and it has no agent"))))

(ert-deftest agent-workspace-scaling-decide/one-more-after-a-wait ()
  "Its oldest issue waiting longer than add_after_minutes: one more.  Up to
it, a short burst however many issues, none; nor with the wait not known,
an agent free to take it, or one starting."
  (cl-flet ((one (&rest keys)
              (agent-workspace-test-decide--one (apply #'agent-workspace-test-decide--row "builder" :ready 3 keys))))
    (should (equal (one :waited 25)
                   '(add nil "3 issues are ready, the oldest for 25m, and they clear in ~1h with 2, not ~2h")))
    (should (equal (one :waited 25 :pace nil)
                   '(add nil "3 issues are ready, the oldest for 25m, and none of its agents is free")))
    (should (eq (car (one :waited 10.1)) 'add))
    (should (equal (one :waited 10)
                   '(stay nil "3 issues are ready, the oldest for 10m: one more comes after add_after_minutes (10)")))
    (should (eq (car (one :waited 1 :ready 30)) 'stay))
    (should (string-search "since when isn't known yet" (nth 2 (one))))
    (should (equal (one :waited 25 :free 1)
                   '(stay nil "3 issues are ready, and 1 builder is free to take the next")))
    (should (equal (one :waited 25 :starting 1)
                   '(stay nil "3 issues are ready, and a builder is starting already")))
    (should (eq (car (agent-workspace-test-decide--one
                      (agent-workspace-test-decide--row "builder" :ready 3 :waited 25) :add-after-minutes 30))
                'stay))))

(ert-deftest agent-workspace-scaling-decide/clearly-sooner ()
  "One more only if its issues clear a quarter sooner, or an hour, and 5
minutes at least."
  (pcase-dolist (`(,left ,running ,pace ,sooner)
                 '((4 1 1080 t)
                   ;; 3 rounds, 3 with one more.
                   (9 3 1080 nil)
                   ;; 4 rounds, 3: a quarter. 5, 4: less.
                   (12 3 600 t) (12 3 nil t)
                   (20 4 600 nil) (20 4 nil nil)
                   ;; 10 rounds, 8, of 30m: an hour.
                   (40 4 1800 t) (40 4 1700 nil)
                   ;; A half, but of 4 minutes; of 5.
                   (2 1 240 nil) (2 1 300 t)
                   (2 0 240 t)))
    (should (eq (and (agent-workspace--scaling-sooner-p (list :left left :running running :pace pace)) t) sooner)))
  (should (equal (agent-workspace-test-decide--one
                  (agent-workspace-test-decide--row "builder" :agents 3 :ready 6 :waited 25) :max-per-role 9)
                 '(stay nil "6 issues are ready, the oldest for 25m, but one more wouldn't clear them clearly sooner (~1h 30m with 4, ~1h 30m now)"))))

(ert-deftest agent-workspace-scaling-decide/the-bottleneck-first ()
  "One more goes to the role whose issues wait longest alone; to none before
a role its work goes on to that holds the work up, at its limit or left out
of scaling too; a role at its limit leaves the place to the next."
  (let ((builder (agent-workspace-test-decide--row "builder" :ready 3 :waited 300 :onward '("reviewer")))
        (tester (agent-workspace-test-decide--row "tester" :ready 2 :waited 30))
        (reviewer (lambda (&rest keys) (apply #'agent-workspace-test-decide--row "reviewer" :ready 2 keys))))
    (should (equal (agent-workspace-test-decide--actions (list tester builder)) '(stay add)))
    (should (equal (plist-get (car (agent-workspace-test-decide--all (list tester builder))) :why)
                   "2 issues are ready, but the builders come first: their issues have waited longer"))
    ;; The review holds the builders up, though their issues wait longer.
    (should (equal (agent-workspace-test-decide--actions (list builder (funcall reviewer :waited 25))) '(stay add)))
    (should (equal (plist-get (car (agent-workspace-test-decide--all (list builder (funcall reviewer :waited 25)))) :why)
                   "the work is held up after it: 2 issues are ready for the reviewers, the oldest for 25m"))
    (dolist (options '((:roles (("reviewer" :max 1))) (:exclude-roles ("reviewer"))))
      (should (equal (apply #'agent-workspace-test-decide--actions (list builder (funcall reviewer :waited 25)) options)
                     '(stay stay))))
    ;; A short burst there, or a reviewer free: nothing held up.
    (should (equal (agent-workspace-test-decide--actions (list builder (funcall reviewer :waited 5))) '(add stay)))
    (should (equal (agent-workspace-test-decide--actions (list builder (funcall reviewer :waited 25 :free 1))) '(add stay)))
    ;; Not where the builders' work goes: at its limit, the next's turn.
    (should (equal (agent-workspace-test-decide--actions (list builder tester) :roles '(("builder" :max 1))) '(stay add)))
    ;; A first agent isn't held up.
    (should (equal (agent-workspace-test-decide--actions
                    (list (agent-workspace-test-decide--row "builder" :agents 0 :ready 1 :waited 5 :onward '("reviewer"))
                          (funcall reviewer :waited 25)))
                   '(add add)))))

(ert-deftest agent-workspace-scaling-decide/down-once-idle ()
  "Idle for down_to_one_after_minutes, one of several goes, never the last;
for down_to_zero_after_minutes, the last too.  None idle, or an issue
ready: nobody."
  (cl-flet ((one (agents rests &rest keys)
              (agent-workspace-test-decide--one
               (apply #'agent-workspace-test-decide--row "builder" :agents agents :rests rests keys))))
    (should (equal (one 3 15)
                   '(remove nil "ken has been idle for 15m, and it goes after down_to_one_after_minutes (15)")))
    (should (equal (one 3 14)
                   '(stay nil "ken has been idle for 14m: it goes after down_to_one_after_minutes (15)")))
    (should (equal (one 1 59)
                   '(stay nil "ken has been idle for 59m: it goes after down_to_zero_after_minutes (60)")))
    (should (equal (one 1 60)
                   '(remove nil "ken has been idle for 1h, and it goes after down_to_zero_after_minutes (60)")))
    (should (equal (one 2 nil) '(stay nil "no issue is ready for it, but none of its agents is idle")))
    (should (equal (one 1 nil) '(stay nil "no issue is ready for it, but its agent isn't idle")))
    (should (eq (car (one 3 90 :ready 1 :free 3)) 'stay))
    ;; All pinned: nobody; one that isn't among them, that one.
    (should (equal (one 1 90 :pinned 1) '(stay nil "no issue is ready for it, but its agent is pinned")))
    (should (equal (one 2 90 :pinned 2) '(stay nil "no issue is ready for it, but its agents are all pinned")))
    (should (equal (plist-get (car (agent-workspace-test-decide--all
                                    (list (agent-workspace-test-decide--row "builder" :agents 3 :rests 90 :pinned 1))))
                              :agents)
                   '("ken" "ada")))
    ;; The idle ones pinned, another at work.
    (should (equal (one 2 nil :pinned 1 :idle 1) '(stay nil "no issue is ready for it, but its idle one is pinned")))
    (should (equal (one 3 nil :pinned 2 :idle 2) '(stay nil "no issue is ready for it, but its idle ones are pinned")))
    ;; To 0 set before to 1: it holds for several too.
    (should (eq (car (agent-workspace-test-decide--one
                      (agent-workspace-test-decide--row "builder" :agents 2 :rests 6) :down-to-zero-after-minutes 5))
                'remove))))

(ert-deftest agent-workspace-scaling-decide/each-by-its-own-time ()
  "One at work, or idle since later, keeps no other: grace works, linus has
been idle for 10 minutes and ivan for 4, so linus goes now, ivan in 6
minutes, and grace stays.  Then the last one, by the longer time.  Those
that may go say why each; one whose time isn't over isn't among them."
  (cl-flet ((one (agents rests &rest keys)
              (let ((decision (car (agent-workspace-test-decide--all
                                    (list (apply #'agent-workspace-test-decide--row "builder" :agents agents :rests rests keys))
                                    :down-to-one-after-minutes 10 :down-to-zero-after-minutes 30))))
                (mapcar (lambda (key) (plist-get decision key)) '(:action :agents :until :why))))
            (in (minutes) (+ agent-workspace-test-decide--now (* 60 minutes))))
    (should (equal (one 3 '(("linus" . 10) ("ivan" . 4)))
                   '(remove ("linus") nil
                            "linus has been idle for 10m, and it goes after down_to_one_after_minutes (10)")))
    (should (equal (one 2 '(("ivan" . 4)))
                   (list 'stay '("ivan") (in 6)
                         "ivan has been idle for 4m: it goes after down_to_one_after_minutes (10)")))
    ;; Alone, it's the last: the longer time, its own too.
    (should (equal (one 1 '(("ivan" . 10)))
                   (list 'stay '("ivan") (in 20)
                         "ivan has been idle for 10m: it goes after down_to_zero_after_minutes (30)")))
    (should (eq (car (one 1 '(("ivan" . 30)))) 'remove))
    ;; At its min, or an issue ready: nobody, whoever's time is over.
    (let ((min (car (agent-workspace-test-decide--all
                     (list (agent-workspace-test-decide--row "builder" :agents 2 :rests '(("linus" . 90))))
                     :roles '(("builder" :min 2))))))
      (should (equal (plist-get min :why) "no issue is ready for it, but its min in roles is 2"))
      (should-not (plist-get min :agents)))
    (let ((ready (one 2 '(("linus" . 90)) :ready 1 :waited 1)))
      (should (eq (car ready) 'stay))
      (should-not (nth 1 ready))))
  (let ((both (car (agent-workspace-test-decide--all
                    (list (agent-workspace-test-decide--row
                           "builder" :agents 4 :rests '(("linus" . 40) ("ivan" . 20) ("joan" . 4))))))))
    (should (equal (plist-get both :agents) '("linus" "ivan")))
    (should (equal (agent-workspace--scaling-why both "ivan")
                   "ivan has been idle for 20m, and it goes after down_to_one_after_minutes (15)"))
    (should (equal (agent-workspace--scaling-why both "linus") (plist-get both :why)))))

(ert-deftest agent-workspace-scaling-decide/woken-before-one-is-added ()
  "One of its agents that doesn't run is woken instead of a new one: with
none running at once, however short the wait, else once they wait; a limit
counts those that run then, as it adds nobody.  None to wake (its loop
off): a new one, at once too, within the limits."
  (cl-flet ((one (options &rest keys)
              (car (apply #'agent-workspace-test-decide--all
                          (list (apply #'agent-workspace-test-decide--row "builder" :ready 3 keys)) options))))
    (let ((woken (one nil :agents 2 :up 0 :running 0 :startable '("ken" "ada"))))
      (should (equal woken '(:role "builder" :action wake
                             :why "3 issues are ready for it, and none of its agents runs" :limit nil :agent "ken"))))
    (should (eq (plist-get (one nil :agents 2 :up 1 :running 1 :startable '("ken") :waited 5) :action) 'stay))
    (should (equal (plist-get (one nil :agents 2 :up 1 :running 1 :startable '("ken") :waited 25) :agent) "ken"))
    (should (eq (plist-get (one nil :agents 1 :up 0 :running 0) :action) 'add))
    ;; As many as the limits allow, asleep ones too: woken all the same.
    (should (eq (plist-get (one '(:crew 8 :crew-up 5) :agents 3 :up 0 :running 0 :startable '("ken")) :action) 'wake))
    (should (eq (plist-get (one '(:crew 8 :crew-up 5) :agents 3 :up 0 :running 0) :limit) 'max-per-role))
    (let ((full (one nil :agents 4 :up 3 :running 3 :waited 25 :ready 40 :pace 36000 :startable '("ken"))))
      (should (eq (plist-get full :limit) 'max-per-role))
      (should (string-suffix-p ", but the crew has 3 builders running, and max_per_role is 3" (plist-get full :why))))
    (should (eq (plist-get (one '(:crew 9 :crew-up 8) :agents 1 :up 0 :running 0 :startable '("ken")) :limit)
                'max-agents))))

(ert-deftest agent-workspace-scaling-decide/a-try-that-failed ()
  "Its last one didn't start: none till its next try, saying when; the
bottleneck's place goes to the next role."
  (let* ((later (+ agent-workspace-test-decide--now 480))
         (builder (agent-workspace-test-decide--row "builder" :ready 3 :waited 300 :tried-until later))
         (tester (agent-workspace-test-decide--row "tester" :ready 3 :waited 30)))
    (should (equal (agent-workspace-test-decide--one
                    (agent-workspace-test-decide--row "builder" :agents 0 :ready 1 :tried-until later))
                   '(stay nil "1 issue is ready for it, and the crew has no builder, but the last one didn't start: the next try in 8m")))
    (should (equal (agent-workspace-test-decide--actions (list builder tester)) '(stay add)))))

;; ====== A ROLE'S OWN ======

(ert-deftest agent-workspace-scaling-decide/its-own-times ()
  "A role's own waiting times, each for it alone, named in the reason; the
crew's for a key it leaves out, and for the other roles."
  (let ((options '(:roles (("builder" :add-after-minutes 2 :down-to-one-after-minutes 20)
                           ("tester" :down-to-zero-after-minutes 0)))))
    (cl-flet ((one (role &rest keys)
                (apply #'agent-workspace-test-decide--one (apply #'agent-workspace-test-decide--row role keys) options)))
      (should (equal (one "builder" :ready 3 :waited 3)
                     '(add nil "3 issues are ready, the oldest for 3m, past its add_after_minutes in roles (2), and they clear in ~1h with 2, not ~2h")))
      (should (equal (one "builder" :ready 3 :waited 2)
                     '(stay nil "3 issues are ready, the oldest for 2m: one more comes after its add_after_minutes in roles (2)")))
      (should (equal (one "tester" :ready 3 :waited 3)
                     '(stay nil "3 issues are ready, the oldest for 3m: one more comes after add_after_minutes (10)")))
      (should (equal (one "builder" :agents 3 :rests 19)
                     '(stay nil "ken has been idle for 19m: it goes after its down_to_one_after_minutes in roles (20)")))
      (should (equal (one "builder" :agents 3 :rests 20)
                     '(remove nil "ken has been idle for 20m, and it goes after its down_to_one_after_minutes in roles (20)")))
      (should (equal (one "builder" :rests 59)
                     '(stay nil "ken has been idle for 59m: it goes after down_to_zero_after_minutes (60)")))
      (should (equal (one "tester" :rests 1)
                     '(remove nil "ken has been idle for 1m, and it goes after its down_to_zero_after_minutes in roles (0)")))
      (should (equal (one "reviewer" :agents 2 :rests 15)
                     '(remove nil "ken has been idle for 15m, and it goes after down_to_one_after_minutes (15)"))))))

(ert-deftest agent-workspace-scaling-decide/held-up-by-its-own-time ()
  "Work held up further on: by that role's own add_after_minutes, not by the
one waiting's."
  (let ((rows (list (agent-workspace-test-decide--row "builder" :ready 3 :waited 300 :onward '("reviewer"))
                    (agent-workspace-test-decide--row "reviewer" :ready 2 :waited 5))))
    (should (equal (agent-workspace-test-decide--actions rows :roles '(("builder" :add-after-minutes 1))) '(add stay)))
    (should (equal (agent-workspace-test-decide--actions rows :roles '(("reviewer" :add-after-minutes 3))) '(stay add)))
    (should (equal (plist-get (car (agent-workspace-test-decide--all rows :roles '(("reviewer" :add-after-minutes 3)))) :why)
                   "the work is held up after it: 2 issues are ready for the reviewers, the oldest for 5m, past its add_after_minutes in roles (3)"))))

(ert-deftest agent-workspace-scaling-decide/never-below-its-min ()
  "Idle however long, a role keeps its min, those asleep, pinned or made for
one job counted; one above it goes as any."
  (cl-flet ((one (min &rest keys)
              (agent-workspace-test-decide--one
               (apply #'agent-workspace-test-decide--row "builder" :rests 900 keys) :roles `(("builder" :min ,min)))))
    (should (equal (one 1) '(stay nil "no issue is ready for it, but its min in roles is 1")))
    (should (equal (one 2 :agents 2 :up 0 :running 0 :pinned 1)
                   '(stay nil "no issue is ready for it, but its min in roles is 2")))
    (should (eq (car (one 2 :agents 3)) 'remove))
    (should (eq (car (one 1 :agents 1 :count 2)) 'remove))
    (should (eq (car (one 0)) 'remove))))

(ert-deftest agent-workspace-scaling-decide/up-to-its-min ()
  "Fewer agents than its min: one more, with no issue ready and no wait, one
of its asleep left so; within every limit, named; not while its last try
failed, nor for a role that never scales."
  (cl-flet ((one (min options &rest keys)
              (apply #'agent-workspace-test-decide--one (apply #'agent-workspace-test-decide--row "builder" keys)
                     :roles `(("builder" :min ,min)) options)))
    (should (equal (one 1 nil :agents 0) '(add nil "the crew has no builder, and its min in roles is 1")))
    (should (equal (one 2 nil) '(add nil "the crew has 1 builder, and its min in roles is 2")))
    ;; Asleep: it counts, and isn't woken.
    (should (eq (car (one 1 nil :up 0 :running 0 :startable '("ken"))) 'stay))
    (should (eq (car (one 2 nil :up 0 :running 0 :startable '("ken"))) 'add))
    ;; Issues waiting: its first agent, woken; else no wait.
    (should (equal (one 2 nil :up 0 :running 0 :startable '("ken") :ready 1)
                   '(wake nil "1 issue is ready for it, and none of its agents runs")))
    (should (eq (car (one 2 nil :ready 1 :waited 1)) 'add))
    (should (equal (one 1 '(:crew 8) :agents 0)
                   '(stay max-agents "the crew has no builder, and its min in roles is 1, but the crew has 8 agents, and max_agents is 8")))
    (should (eq (cadr (one 5 nil :agents 3)) 'max-per-role))
    (should (eq (cadr (one 2 nil :max 1)) 'max))
    (should (string-search "the last one didn't start"
                           (nth 2 (one 1 nil :agents 0 :tried-until (+ agent-workspace-test-decide--now 480)))))
    (dolist (out '((:leads t) (:labels nil)))
      (should (eq (car (apply #'one 1 nil :agents 0 out)) 'stay)))
    (should (eq (car (one 1 '(:exclude-roles ("builder")) :agents 0)) 'stay))))

(ert-deftest agent-workspace-scaling-decide/a-min-after-first-agents ()
  "Few places left in max_agents: the first agents for waiting issues, then
those up to a min, then one more.  A min isn't held by the bottleneck."
  (let ((rows (list (agent-workspace-test-decide--row "builder" :ready 3 :waited 300)
                    (agent-workspace-test-decide--row "reviewer" :agents 0)
                    (agent-workspace-test-decide--row "tester" :agents 0 :ready 1 :waited 5)))
        (roles '(("reviewer" :min 1))))
    (should (equal (agent-workspace-test-decide--actions rows :roles roles :crew 5) '(add add add)))
    (should (equal (agent-workspace-test-decide--actions rows :roles roles :crew 6) '(stay add add)))
    (should (equal (agent-workspace-test-decide--actions rows :roles roles :crew 7) '(stay stay add)))))

(ert-deftest agent-workspace-scaling-decide/a-min-out-of-reach ()
  "A min a limit stops changes nothing else: the role's asleep agent is woken
for its waiting issues, as with no min.  Nobody started: the limit is why."
  (cl-flet ((one (min options &rest keys)
              (apply #'agent-workspace-test-decide--one
                     (apply #'agent-workspace-test-decide--row "builder" :agents 2 :up 1 :running 1 :startable '("ken") keys)
                     :roles `(("builder" :min ,min)) options)))
    (pcase-dolist (`(,min ,options ,keys ,limit)
                   '((3 (:crew 8 :crew-up 5) nil max-agents)
                     (3 (:max-per-role 2) nil max-per-role)
                     (3 nil (:max 2) max)))
      (let ((waiting (append '(:ready 6 :waited 90) keys)))
        (should (equal (apply #'one min options waiting) (apply #'one 0 options waiting)))
        (should (eq (car (apply #'one min options waiting)) 'wake)))
      ;; Nothing ready, too short a wait, one free, its last try failed.
      (dolist (more `(nil (:ready 6 :waited 5) (:ready 1 :waited 90 :free 1)
                          (:ready 6 :waited 90 :tried-until ,(+ agent-workspace-test-decide--now 480))))
        (let ((decided (apply #'one min options (append more keys))))
          (should (equal (list (car decided) (cadr decided)) (list 'stay limit)))
          (should (string-prefix-p "the crew has 2 builders, and its min in roles is 3, but " (nth 2 decided)))))))
  ;; One more then, in its turn: after those up to a min, one role at a time.
  (let ((rows (list (agent-workspace-test-decide--row "builder" :agents 2 :up 1 :running 1 :startable '("ken")
                                                      :max 2 :ready 6 :waited 90)
                    (agent-workspace-test-decide--row "tester" :ready 6 :waited 300)
                    (agent-workspace-test-decide--row "reviewer" :agents 0)))
        (roles '(("builder" :min 3) ("reviewer" :min 1))))
    (should (equal (agent-workspace-test-decide--actions rows :roles roles) '(stay add add)))
    (should (equal (agent-workspace-test-decide--actions rows :roles roles :crew 7 :crew-up 5) '(wake stay add)))))

;; ====== THE LIMITS ======

(ert-deftest agent-workspace-scaling-decide/each-limit ()
  "Each limit stops one more, named, when reached or passed, and not one
short of it; a role's own goes over max_per_role, its file's over none;
a first agent has max_agents to fit in too."
  (cl-flet ((one (agents options &rest keys)
              (apply #'agent-workspace-test-decide--one
                     (apply #'agent-workspace-test-decide--row "builder" :agents agents :ready 40 :waited 25 :pace 36000 keys)
                     options)))
    (pcase-dolist (`(,agents ,options ,keys ,limit ,why)
                   '((2 nil nil nil nil)
                     (3 nil nil max-per-role "the crew has 3 builders, and max_per_role is 3")
                     ;; Yours, above it: no more, and none goes.
                     (5 nil nil max-per-role "the crew has 5 builders, and max_per_role is 3")
                     (1 (:roles (("builder" :max 2))) nil nil nil)
                     (2 (:roles (("builder" :max 2))) nil roles "the crew has 2 builders, and its max in roles is 2")
                     (3 (:roles (("builder" :max 4))) nil nil nil)
                     (1 (:roles (("builder" :max 4))) (:max 2) nil nil)
                     (2 (:roles (("builder" :max 4))) (:max 2) max "the crew has 2 builders, and its role file's max is 2")
                     (1 (:crew 7) nil nil nil)
                     (1 (:crew 8) nil max-agents "the crew has 8 agents, and max_agents is 8")
                     (1 (:crew 11) nil max-agents "the crew has 11 agents, and max_agents is 8")
                     (0 (:crew 7) nil nil nil)
                     (0 (:crew 8) nil max-agents "the crew has 8 agents, and max_agents is 8")
                     ;; One made for one job counts for a limit.
                     (1 (:max-per-role 2) (:count 2) max-per-role "the crew has 2 builders, and max_per_role is 2")))
      (let ((decided (apply #'one agents options keys)))
        (should (equal (list agents options (car decided) (cadr decided))
                       (list agents options (if limit 'stay 'add) limit)))
        (when why (should (string-suffix-p (concat ", but " why) (nth 2 decided))))))))

(ert-deftest agent-workspace-scaling-decide/one-place-left ()
  "Several roles wanting one, a place left in max_agents: the first agents
before one more, the longest wait first."
  (let ((rows (list (agent-workspace-test-decide--row "builder" :ready 3 :waited 300)
                    (agent-workspace-test-decide--row "tester" :agents 0 :ready 1 :waited 5)
                    (agent-workspace-test-decide--row "designer" :agents 0 :ready 1 :waited 20))))
    (should (equal (agent-workspace-test-decide--actions rows :crew 5) '(add add add)))
    (should (equal (agent-workspace-test-decide--actions rows :crew 6) '(stay add add)))
    (should (equal (agent-workspace-test-decide--actions rows :crew 7) '(stay stay add)))
    (should (equal (mapcar (lambda (decision) (plist-get decision :limit))
                           (agent-workspace-test-decide--all rows :crew 7))
                   '(max-agents max-agents nil)))))

(ert-deftest agent-workspace-scaling-decide/the-roles-left-out ()
  "The lead, a role without labels and those of exclude_roles: never one
more, never one fewer, each saying why; the same not left out does."
  (pcase-dolist (`(,keys ,options ,why)
                 '((nil nil nil)
                   ((:leads t) nil "it leads the crew, and a lead never scales")
                   ((:labels nil) nil "it has no labels, so no issue is ever ready for it")
                   (nil (:exclude-roles ("builder")) "exclude_roles leaves it out")))
    (dolist (figures '((:agents 0 :ready 1) (:agents 1 :ready 3 :waited 90) (:agents 2 :rests 500) (:agents 1 :rests 500)))
      (let ((decided (apply #'agent-workspace-test-decide--one
                            (apply #'agent-workspace-test-decide--row "builder" (append keys figures)) options)))
        (if why
            (should (equal decided (list 'stay nil why)))
          (should (memq (car decided) '(add remove))))))))

(ert-deftest agent-workspace-scaling-decide/until-when-it-waits ()
  "What stays only for now says when that's over: a wait's end, by the role's
own times too, a failure's next try; t where nobody knows; nil where it
waits for nothing.  It names the agent that goes then; a limit says itself."
  (cl-flet ((one (row &rest options) (car (apply #'agent-workspace-test-decide--all (list row) options)))
            (row (&rest keys) (apply #'agent-workspace-test-decide--row "builder" keys))
            (in (minutes) (+ agent-workspace-test-decide--now (* 60 minutes))))
    (let ((idle (one (row :agents 2 :rests '(("grace" . 6) ("ken" . 2))))))
      (should (equal (plist-get idle :until) (in 9)))
      (should (equal (plist-get idle :agents) '("grace"))))
    (should (equal (plist-get (one (row :agents 2 :rests 6) :roles '(("builder" :down-to-one-after-minutes 20))) :until)
                   (in 14)))
    (let ((issues (one (row :ready 2 :waited 4 :rests 90))))
      (should (equal (plist-get issues :until) (in 6)))
      (should-not (plist-get issues :agents)))
    (should (equal (plist-get (one (row :agents 0 :ready 1 :tried-until (in 3))) :until) (in 3)))
    (should (eq (plist-get (one (row :ready 2)) :until) t))
    (should (eq (plist-get (one (row :ready 2 :waited 25 :starting 1)) :until) t))
    (dolist (none (list (row) (row :ready 1 :free 1) (row :agents 1 :rests 6 :pinned 1) (row :agents 0)
                        (row :rests 90) (row :leads t)))
      (should-not (plist-get (one none) :until)))
    (let ((held (one (row :agents 3 :ready 4 :waited 25))))
      (should (equal (plist-get held :held) "the crew has 3 builders, and max_per_role is 3"))
      (should-not (plist-get held :until)))))

;; ====== WHAT IT KNOWS ======

(defconst agent-workspace-test-decide--roles
  '(("lead" :leads t) ("builder" :labels ("build") :max 5 :hands-to ("reviewer")) ("reviewer" :labels ("review")))
  "The project's roles.")

(defun agent-workspace-test-decide--agent (name role state &optional issue)
  "An agent NAME of ROLE in STATE, of no crew, holding ISSUE."
  (agent-workspace--make-agent :name name :role role :state state :issue issue :project "/p/"))

(defun agent-workspace-test-decide--iso (minutes)
  "MINUTES before the tests' time, as bd writes it."
  (format-time-string "%Y-%m-%dT%H:%M:%SZ" (agent-workspace-test-decide--ago minutes) t))

(defun agent-workspace-test-decide--issue (id role label minutes &optional assignee)
  "Issue ID of ROLE, LABEL its label, filed MINUTES ago, ASSIGNEE's."
  (list :id id :role role :labels (list label) :assignee assignee :created (agent-workspace-test-decide--iso minutes)))

(defmacro agent-workspace-test-decide (flows &rest body)
  "BODY with the tests' roles and FLOWS, every loop on, none idle yet."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&optional _) agent-workspace-test-decide--roles))
             ((symbol-function 'agent-workspace-flows) (lambda (&optional _) ,flows))
             ((symbol-function 'agent-workspace--loop-active-p) #'agent-workspace-agent-loop)
             (agent-workspace--scaling-rested (make-hash-table :test #'eq)))
     ,@body))

(ert-deftest agent-workspace-scaling-decide/its-figures ()
  "The queue is what a new agent would take: not an issue handed back to an
agent, nor one you hold.  A wait counts once its history is read since it
last changed.  An agent that isn't free is on something, an issue or not
\(eve, linus: 2 beside the 3 ready).  One made for one job counts for the limits alone; one asleep
is there, not running."
  (agent-workspace-test-decide nil
    (let* ((once (agent-workspace-test-decide--agent "job" "builder" 'working))
           (ken (agent-workspace-test-decide--agent "ken" "builder" 'nap))
           (agents (list (agent-workspace-test-decide--agent "ada" "lead" 'desk)
                         (agent-workspace-test-decide--agent "linus" "builder" 'working "b-1")
                         ken once
                         (agent-workspace-test-decide--agent "sam" "builder" 'asleep)
                         (agent-workspace-test-decide--agent "eve" "builder" 'waking)))
           (data (list :ready (list (agent-workspace-test-decide--issue "b-2" "builder" "build" 500)
                                    (agent-workspace-test-decide--issue "b-3" "builder" "build" 400 "")
                                    (agent-workspace-test-decide--issue "b-4" "builder" "build" 600)
                                    (agent-workspace-test-decide--issue "b-5" "builder" "build" 900 "linus")
                                    (agent-workspace-test-decide--issue "r-1" "reviewer" "review" 900 "you"))
                       :doing (list (agent-workspace-test-decide--issue "b-1" nil "build" 900 "linus")
                                    (agent-workspace-test-decide--issue "b-6" nil "build" 900 "you"))
                       :updated '(("b-2" . "new") ("b-3" . "new") ("b-4" . "new"))))
           (history (make-hash-table :test #'equal))
           (row (lambda (role history)
                  (seq-find (lambda (row) (equal (plist-get row :role) role))
                            (agent-workspace--scaling-rows "/p/" data agents nil history
                                                           agent-workspace-test-decide--now)))))
      (cl-letf (((symbol-function 'agent-workspace-once-p) (lambda (agent) (eq agent once))))
        (setf (agent-workspace-agent-loop ken) t)
        ;; b-2 handed on 20 minutes ago; b-3 never; b-4 changed since read.
        (puthash "b-2" (list :updated "new" :ready (list :labelled (list (cons "build" (agent-workspace-test-decide--ago 20)))))
                 history)
        (puthash "b-4" (list :updated "old") history)
        (let ((builder (funcall row "builder" history)))
          (should (equal (mapcar (lambda (key) (plist-get builder key))
                                 '(:agents :count :running :starting :free :ready :left :max :onward :pace :idle))
                         '(4 5 3 1 1 3 5 5 ("reviewer") nil 2)))
          (should (= (plist-get builder :since) (agent-workspace-test-decide--ago 20))))
        (puthash "b-3" (list :updated "new") history)
        (should (= (plist-get (funcall row "builder" history) :since) (agent-workspace-test-decide--ago 400)))
        (should-not (plist-get (funcall row "builder" nil) :since))
        (should (equal (mapcar (lambda (key) (plist-get (funcall row "reviewer" history) key)) '(:agents :ready :left :free))
                       '(0 0 0 0)))
        (should (plist-get (funcall row "lead" history) :leads))))))

(ert-deftest agent-workspace-scaling-decide/free-to-take-one ()
  "Free is an agent whose loop would take an issue now.  Not one whose turn
ended with its issue still in progress, by its own or by bd's, nor one with
something typed, queued, in the background or given: its role gets one
more, and as a later role it holds the work up."
  (agent-workspace-test-decide nil
    (let* ((agent-workspace--loop-given (make-hash-table :test #'eq))
           (held nil)
           (ken (agent-workspace-test-decide--agent "ken" "builder" 'desk))
           (data (list :ready (list (agent-workspace-test-decide--issue "b-2" "builder" "build" 90))))
           (history (make-hash-table :test #'equal))
           (row (lambda (&rest more)
                  (seq-find (lambda (row) (equal (plist-get row :role) "builder"))
                            (agent-workspace--scaling-rows "/p/" (append more data) (list ken) nil history
                                                           agent-workspace-test-decide--now))))
           (free (lambda (&rest more) (plist-get (apply row more) :free)))
           (doing (list (agent-workspace-test-decide--issue "b-1" nil "build" 900 "ken"))))
      (puthash "b-2" (list :updated "") history)
      (cl-letf (((symbol-function 'agent-workspace-once-p) #'ignore)
                ((symbol-function 'agent-workspace--loop-idle-p) (lambda (_) (not held))))
        (should (= (funcall free) 0))
        (setf (agent-workspace-agent-loop ken) t)
        (dolist (state '(desk done nap))
          (setf (agent-workspace-agent-state ken) state)
          (should (= (funcall free) 1))
          ;; By bd's, then by its own.
          (should (= (funcall free :doing doing) 0))
          (setf (agent-workspace-agent-issue ken) "b-1")
          (should (= (funcall free) 0))
          ;; It counts as on it; so one more comes, and no more of a role
          ;; before it.
          (let ((figures (funcall row :doing doing)))
            (should (= (plist-get figures :left) 2))
            (should (equal (agent-workspace-test-decide--actions (list figures)) '(add)))
            (should (equal (agent-workspace-test-decide--actions
                            (list (agent-workspace-test-decide--row "planner" :ready 4 :waited 200
                                                                    :onward '("builder"))
                                  figures))
                           '(stay add))))
          (setf (agent-workspace-agent-issue ken) nil)
          (setq held t)
          (should (= (funcall free) 0))
          (setq held nil)
          (puthash ken '("b-9" "Given" nil) agent-workspace--loop-given)
          (should (= (funcall free) 0))
          (clrhash agent-workspace--loop-given))
        ;; Handed back to it: it takes that one, not the queue's next.
        (push (agent-workspace-test-decide--issue "b-7" "builder" "build" 900 "ken") (plist-get data :ready))
        (should (= (funcall free) 0))))))

(ert-deftest agent-workspace-scaling-decide/one-that-doesn-t-run ()
  "Asleep, or stuck without an issue, its loop on: one to start again, not
running.  Its loop off, holding an issue: not to start.  Its loop about to
try it again: starting.  An issue an agent just took isn't ready any more,
though the issues were fetched before."
  (agent-workspace-test-decide nil
    (let* ((agent-workspace--loop-runs (make-hash-table :test #'eq))
           (ada (agent-workspace-test-decide--agent "ada" "builder" 'stuck))
           (ken (agent-workspace-test-decide--agent "ken" "builder" 'asleep))
           (data (list :ready (list (agent-workspace-test-decide--issue "b-1" "builder" "build" 90)
                                    (agent-workspace-test-decide--issue "b-2" "builder" "build" 90))))
           (figures (lambda (&rest keys)
                      (let ((row (seq-find (lambda (row) (equal (plist-get row :role) "builder"))
                                           (agent-workspace--scaling-rows "/p/" data (list ada ken) nil nil
                                                                          agent-workspace-test-decide--now))))
                        (mapcar (lambda (key) (plist-get row key)) keys)))))
      (cl-letf (((symbol-function 'agent-workspace-once-p) #'ignore))
        (should (equal (funcall figures :startable :running :up :count :ready) '(nil 1 1 2 2)))
        (setf (agent-workspace-agent-loop ada) t
              (agent-workspace-agent-loop ken) t)
        (should (equal (funcall figures :startable :running :up :starting) '(("ken" "ada") 0 0 0)))
        (agent-workspace--loop-put ada :timer 'soon)
        (should (equal (funcall figures :startable :running :up :starting) '(("ken") 1 1 1)))
        (agent-workspace--loop-put ada :timer nil)
        (setf (agent-workspace-agent-issue ada) "b-1")
        (should (equal (funcall figures :startable :running :starting :ready) '(("ken") 1 0 1)))))))

(ert-deftest agent-workspace-scaling-decide/idle-since ()
  "An agent is idle since it came to rest itself, whatever another does: a
session started again doesn't begin it anew, a turn or an issue taken from
it does.  Not at work, or holding an issue."
  (agent-workspace-test-decide nil
    (let* ((ada (agent-workspace-test-decide--agent "ada" "builder" 'working))
           (ken (agent-workspace-test-decide--agent "ken" "builder" 'working))
           (time 0)
           (data nil)
           (idle (lambda ()
                   (mapcar (lambda (agent) (agent-workspace--scaling-idle-since agent data 1000)) (list ada ken))))
           (goes (lambda (agent at state)
                   (setq time at)
                   (agent-workspace--set-state agent state))))
      (cl-letf (((symbol-function 'float-time) (lambda (&optional _) time))
                ;; Its own handler alone, where the parts' are called.
                (agent-workspace--state-change-handlers nil)
                (agent-workspace--change-handlers
                 (seq-filter (lambda (handler) (eq handler 'agent-workspace--scaling-changed-h))
                             agent-workspace--change-handlers)))
        (should agent-workspace--change-handlers)
        (funcall goes ada 100 'done)
        (should (equal (funcall idle) '(100 nil)))
        (funcall goes ken 200 'desk)
        (should (equal (funcall idle) '(100 200)))
        (dolist (state '(nap waking desk asleep waking desk))
          (funcall goes ada 300 state))
        (should (equal (funcall idle) '(100 200)))
        (dolist (busy '(working hand waiting stuck))
          (funcall goes ken 400 busy)
          (should (equal (funcall idle) '(100 nil))))
        (funcall goes ken 500 'nap)
        (should (equal (funcall idle) '(100 500)))
        (setq time 600)
        (agent-workspace--note-issue ada "b-1")
        (should (equal (funcall idle) '(nil 500)))
        (setq time 700)
        (agent-workspace--note-issue ada nil)
        (should (equal (funcall idle) '(700 500)))
        ;; In progress its own, or handed back to it, by bd.
        (dolist (key '(:doing :ready))
          (setq data (list key (list (list :id "b-2" :assignee "ken"))))
          (should (equal (funcall idle) '(700 nil))))
        (setq data (list :ready (list (list :id "b-2" :assignee "you"))))
        (should (equal (funcall idle) '(700 500)))
        ;; Never seen coming to rest: from now on.
        (clrhash agent-workspace--scaling-rested)
        (should (equal (funcall idle) '(1000 1000)))))))

(ert-deftest agent-workspace-scaling-decide/who-goes-of-its-role ()
  "The idle ones of a role, each with since when, the longest first; not one
at work, holding an issue, or pinned.  One whose issue is in review, nobody's
or a reviewer's, is idle."
  (agent-workspace-test-decide nil
    (let* ((agents (mapcar (pcase-lambda (`(,name ,state ,since))
                             (let ((agent (agent-workspace-test-decide--agent name "builder" state)))
                               (puthash agent since agent-workspace--scaling-rested)
                               agent))
                           '(("grace" working 1) ("ivan" nap 400) ("linus" asleep 100) ("joan" desk 200) ("ken" nap 50))))
           (row (lambda (&rest data)
                  (seq-find (lambda (row) (equal (plist-get row :role) "builder"))
                            (agent-workspace--scaling-rows "/p/" data agents nil nil 1000)))))
      (cl-letf (((symbol-function 'agent-workspace-once-p) #'ignore)
                ((symbol-function 'agent-workspace-pinned-p)
                 (lambda (agent) (equal (agent-workspace-agent-name agent) "ken"))))
        (let ((builder (funcall row :doing (list (agent-workspace-test-decide--issue "b-1" nil "build" 900 "joan")))))
          (should (equal (plist-get builder :going) '(("linus" . 100) ("ivan" . 400))))
          (should (equal (mapcar (lambda (key) (plist-get builder key)) '(:agents :idle :pinned)) '(5 3 1))))
        (dolist (reviewer '(nil "eve"))
          (should (equal (plist-get (funcall row :ready (list (agent-workspace-test-decide--issue
                                                               "b-1" "reviewer" "review" 900 reviewer)))
                                    :going)
                         '(("linus" . 100) ("joan" . 200) ("ivan" . 400)))))))))

(ert-deftest agent-workspace-scaling-decide/where-its-work-goes-on ()
  "By the flows' steps after a role's, not back; without flows, by
hands-to, and theirs, \"any\" aside; not two that go on to each other."
  (let ((flows '(("build" :name "build"
                  :jobs (("open" :name "open" :role "user" :outcomes (("done" . continue)))
                         ("build" :name "build" :needs ("open") :role "builder" :outcomes (("done" . continue)))
                         ("test" :name "test" :needs ("build") :role "tester" :outcomes (("done" . continue)))
                         ("review" :name "review" :needs ("test") :role "reviewer"
                          :outcomes (("merged" . end) ("changes" rerun "build"))))))))
    (cl-letf (((symbol-function 'agent-workspace-roles)
               (lambda (&optional _) '(("builder" :hands-to ("tester")) ("tester" :hands-to ("reviewer"))
                                       ("reviewer") ("planner" :hands-to ("any"))
                                       ("writer" :hands-to ("editor")) ("editor" :hands-to ("writer" "reviewer"))))))
      (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) flows)))
        (should (equal (agent-workspace--scaling-onward "/p/")
                       '(("builder" "tester" "reviewer") ("tester" "reviewer") ("reviewer") ("planner")
                         ("writer") ("editor")))))
      (cl-letf (((symbol-function 'agent-workspace-flows) #'ignore))
        (should (equal (agent-workspace--scaling-onward "/p/")
                       '(("builder" "tester" "reviewer") ("tester" "reviewer") ("reviewer") ("planner")
                         ("writer" "reviewer") ("editor" "reviewer"))))))))

(ert-deftest agent-workspace-scaling-decide/a-project-s-decisions ()
  "A project's, from its issue list, its pulse and its crew: a decision a
role, no process run, the crew as it was.  Its app not open, its issues not
fetched or bd failing: every role stays, saying so."
  (agent-workspace-test-decide nil
    (let* ((app nil)
           (issues (generate-new-buffer " issues"))
           (pulse (generate-new-buffer " pulse"))
           (project (file-name-as-directory (file-truename agent-workspace-test-tmp)))
           (agent-workspace--crews (make-hash-table :test #'equal))
           (crew (list (agent-workspace-test-decide--agent "ada" "lead" 'desk)
                       (agent-workspace-test-decide--agent "linus" "builder" 'working "b-1")
                       ;; Its process ended: not there.
                       (agent-workspace-test-decide--agent "rex" "reviewer" 'home)))
           (history (make-hash-table :test #'equal))
           (ready (lambda (id role label)
                    (list :id id :role role :labels (list label)
                          :created (format-time-string "%Y-%m-%dT%H:%M:%SZ" (- (float-time) 1500) t))))
           (whys (lambda () (seq-uniq (mapcar (lambda (decision)
                                                (should (eq (plist-get decision :action) 'stay))
                                                (plist-get decision :why))
                                              (agent-workspace-scaling-decisions project))))))
      (puthash (agent-workspace--root project) crew agent-workspace--crews)
      (unwind-protect
          (cl-letf (((symbol-function 'agent-workspace--app) (lambda (&rest _) app))
                    ((symbol-function 'agent-workspace--issues-buffer) (lambda (&rest _) issues))
                    ((symbol-function 'agent-workspace--pulse-buffer) (lambda (&rest _) pulse))
                    ((symbol-function 'make-process) (lambda (&rest _) (error "A process run")))
                    ((symbol-function 'call-process) (lambda (&rest _) (error "A process run")))
                    ((symbol-function 'agent-workspace--start) (lambda (&rest _) (error "An agent started")))
                    ((symbol-function 'agent-workspace--stop) (lambda (&rest _) (error "An agent stopped"))))
            (should (equal (funcall whys) '("its app isn't open in Emacs")))
            (setq app t)
            (should (equal (funcall whys) '("its issues aren't fetched yet")))
            (with-current-buffer issues (setq agent-workspace--issues-data '(:error "bd")))
            (should (equal (funcall whys) '("bd didn't give its issues")))
            (with-current-buffer issues
              (setq agent-workspace--issues-data
                    (list :ready (list (funcall ready "b-2" "builder" "build") (funcall ready "r-1" "reviewer" "review")))))
            (puthash "b-2" (list :updated "") history)
            (with-current-buffer pulse (setq agent-workspace--pulse-history history))
            (cl-flet ((decided () (mapcar (lambda (decision) (list (plist-get decision :role) (plist-get decision :action)))
                                          (agent-workspace-scaling-decisions project))))
              ;; The closed issues not fetched yet: no wait is known.
              (should (equal (decided) '(("lead" stay) ("builder" stay) ("reviewer" add))))
              (with-current-buffer pulse (setq agent-workspace--pulse-closed-day "2026-12-25"))
              (should (equal (decided) '(("lead" stay) ("builder" add) ("reviewer" add)))))
            (should (equal (agent-workspace-agents project) crew))
            (should (equal (mapcar #'agent-workspace-agent-state crew) '(desk working home))))
        (kill-buffer issues)
        (kill-buffer pulse)))))

(provide 'agent-workspace-scaling-decide-tests)

;;; agent-workspace-scaling-decide-tests.el ends here
