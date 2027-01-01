;;; agent-workspace-monitors-tests.el --- Tests for Agent workspace: monitors  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-monitors.el: monitors, files that act on the crew on a
;; schedule or an event.  Their files read and checked (one that's wrong,
;; or calls what waits, refused), trusted as Agent UI's dashboards are,
;; each trigger and each action, their tries, cooldown and you told, each
;; firing in the room and in the crew's log with its outcome, pausing, the
;; hook and the statuses, a command run without waiting.  Their times
;; given (`now'), no timer of theirs waited for; what's sent to agents
;; recorded, no agent running.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-monitors--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awm/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-monitors--write (project name text)
  "PROJECT's monitor NAME's file, TEXT its content: its path."
  (let ((file (expand-file-name (concat ".agent-workspace/monitors/" name ".el") project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    file))

(defconst agent-workspace-test-monitors--stuck-on-issue
  ";;; stuck-on-issue.el --- Monitor: nudge a stalled agent -*- lexical-binding: t; -*-
(agent-workspace-monitor
 :version 1
 :when (:stalled 20)          ; or (:every 60) (:daily \"09:00\") (:hand 30)
 :do (:send \"You've shown no progress for 20 minutes.\")
 :tries 3 :cooldown 15
 :then (:tell-user))
"
  "The epic's example: a stalled agent nudged.")

(defun agent-workspace-test-monitors--agent (project name state &optional issue role)
  "An agent NAME of PROJECT's crew in STATE, holding ISSUE, a ROLE (builder).
No session."
  (let ((agent (agent-workspace--make-agent :name name :role (or role "builder") :colour "blue" :state state
                                            :issue issue :issue-title (and issue (concat "Issue " issue))
                                            :project project)))
    (puthash project (append (gethash project agent-workspace--crews) (list agent)) agent-workspace--crews)
    agent))

(defun agent-workspace-test-monitors--heard (agent time)
  "AGENT last made progress at TIME (stalls.el's)."
  (puthash agent (list :heard time) agent-workspace--stalls-progress))

(defun agent-workspace-test-monitors--quiet (project)
  "PROJECT's monitors' timers cancelled: the test says when they look."
  (when-let* ((state (agent-workspace--monitors-state project)))
    (dolist (key '(:timer :soon :reread))
      (when (timerp (plist-get state key))
        (cancel-timer (plist-get state key))
        (plist-put state key nil)))))

(defun agent-workspace-test-monitors--start (project)
  "PROJECT's crew's monitors started, as its crew opens; no timer left."
  (agent-workspace--monitors-start project)
  (agent-workspace-test-monitors--quiet project))

(defun agent-workspace-test-monitors--run (project now)
  "PROJECT's monitors looked at NOW; no timer left."
  (agent-workspace--monitors-run project now)
  (agent-workspace-test-monitors--quiet project))

(defun agent-workspace-test-monitors--logged (project)
  "PROJECT's log's monitors' entries, oldest first: (MONITOR AGENT TRY OUTCOME)."
  (mapcar (lambda (entry) (list (plist-get entry :monitor) (plist-get entry :agent) (plist-get entry :try)
                                (plist-get entry :outcome)))
          (reverse (seq-filter (lambda (entry) (eq (plist-get entry :kind) 'monitor))
                               (agent-workspace-log-entries project)))))

(defun agent-workspace-test-monitors--status (project name)
  "PROJECT's monitor NAME's status, as `agent-workspace-monitors' gives it."
  (seq-find (lambda (monitor) (equal (plist-get monitor :name) name)) (agent-workspace-monitors project)))

(defmacro agent-workspace-test-monitors (name &rest body)
  "BODY in a new project NAME (`project'), its crew empty, no monitor of it
running before or after, nothing trusted (Agent UI's trust its own).
Recorded, the latest first: what's sent to agents (`sent', (NAME . TEXT)
each; one asleep refused), the room's lines (`said', their entries), what
you're told (`told') and the monitors' changes (`changes', their
statuses).  `t0': now, a `float-time'."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-monitors--project ,name))
            (default-directory project)
            (trust (agent-workspace-test-tmp-file (format "awm-trust/%s.eld" ,name)))
            (agent-ui-trust-file (progn (when (file-exists-p trust) (delete-file trust)) trust))
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--monitors (make-hash-table :test #'equal))
            (agent-workspace--monitors-paused (make-hash-table :test #'equal))
            (agent-workspace--monitors-said (make-hash-table :test #'equal))
            (agent-workspace--monitor-hands (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--stalls-progress (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--turn-ends (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (t0 (float-time))
            (sent nil) (said nil) (told nil) (changes nil)
            (agent-workspace-room-post-functions (list (lambda (_project entry) (push entry said))))
            (agent-workspace-monitor-tell-functions (list (lambda (_project text _monitor) (push text told) t)))
            (agent-workspace-monitor-functions (list (lambda (_project monitor) (push monitor changes)))))
       (ignore t0 sent said told changes)
       (cl-letf (((symbol-function 'agent-workspace-send)
                  (lambda (agent text &rest _)
                    (when (eq (agent-workspace-agent-state agent) 'asleep)
                      (user-error "%s is asleep" (agent-workspace-agent-name agent)))
                    (push (cons (agent-workspace-agent-name agent) text) sent)
                    'sent)))
         (unwind-protect (progn ,@body)
           (agent-workspace--monitors-stop project))))))

(defun agent-workspace-test-monitors--crew-json (project)
  "PROJECT's crew.json written as it is now (no wait)."
  (let ((file (expand-file-name ".agent-shell/agent-workspace/crew.json" project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert (agent-workspace-crew-text project)))))

(defvar agent-workspace-test-monitors--called nil
  "What a test's monitor's function was called with, the latest first.")

(defvar agent-workspace-test-monitors--returns nil
  "What a test's monitor's function returns.")

(defun agent-workspace-test-monitors--texts (said)
  "The texts of SAID, the room's monitors' lines, oldest first."
  (mapcar (lambda (entry) (plist-get entry :text))
          (reverse (seq-filter (lambda (entry) (eq (plist-get entry :kind) 'monitor)) said))))

;; ====== ITS FILE ======

(ert-deftest agent-workspace-monitors/read ()
  "A monitor's file read, never evaluated: its :when, :do, :tries, :cooldown
and :then as written, its tries 1 and cooldown 15 unless said; the form
evaluated gives the same, its :do a function evaluated."
  (agent-workspace-test-monitors "read"
    (let ((monitor (agent-workspace--monitor-read
                    (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))))
      (should (equal (plist-get monitor :name) "stuck-on-issue"))
      (should-not (plist-get monitor :problem))
      (should (equal (plist-get monitor :when) '(:stalled 20)))
      (should (equal (plist-get monitor :do) '(:send "You've shown no progress for 20 minutes.")))
      (should (equal (list (plist-get monitor :tries) (plist-get monitor :cooldown) (plist-get monitor :then))
                     '(3 15 (:tell-user))))
      (should (equal (plist-get monitor :hash)
                     (secure-hash 'sha256 (encode-coding-string agent-workspace-test-monitors--stuck-on-issue 'utf-8)))))
    (let ((monitor (agent-workspace--monitor-read
                    (agent-workspace-test-monitors--write
                     project "hello" "(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) (ignore)))"))))
      (should-not (plist-get monitor :problem))
      (should (equal (list (plist-get monitor :tries) (plist-get monitor :cooldown)) '(1 15)))
      (should (equal (plist-get monitor :do) '(lambda (_m _e) (ignore)))))
    (let ((value (eval (car (read-from-string agent-workspace-test-monitors--stuck-on-issue)) t)))
      (should (equal value '(:version 1 :when (:stalled 20) :do (:send "You've shown no progress for 20 minutes.")
                             :tries 3 :cooldown 15 :then (:tell-user)))))
    (should (functionp (plist-get (eval '(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) t)) t) :do)))))

(ert-deftest agent-workspace-monitors/refused ()
  "A file that's wrong is refused, saying what's wrong: not one form, an
unknown key, a :when, :do, :tries, :cooldown or :then not as it takes, a
schedule sending to no agent, another version.  So is one calling what
waits (Agent UI's list), its line said; not in a comment or a string, nor
`accept-process-output' with a timeout.  A string's text properties are
dropped."
  (agent-workspace-test-monitors "refused"
    (cl-flet ((problem (text)
                (plist-get (agent-workspace--monitor-read (agent-workspace-test-monitors--write project "m" text))
                           :problem)))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:tell-user)) (message \"hi\")")
                     "its file holds one form, (agent-workspace-monitor :when ... :do ...), not 2 forms"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:tell-user)")
                     "its file ends inside a form (a parenthesis or a quote missing?)"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :every 5)")
                     "agent-workspace-monitor has :every: it has :version, :when, :do, :tries, :cooldown, :then, :extends, :off"))
      (should (equal (problem "(agent-workspace-monitor :do (:tell-user))")
                     "it has no :when: (:when (:stalled 20)), say"))
      (should (equal (problem "(agent-workspace-monitor :when (:every 0) :do (:send \"hi\" :to \"ada\"))")
                     "(:every MINUTES) takes minutes above 0, not 0"))
      (should (equal (problem "(agent-workspace-monitor :when (:daily \"25:00\") :do (:send \"hi\" :to \"ada\"))")
                     "(:daily \"HH:MM\") takes a time of day, \"09:00\", not \"25:00\""))
      (should (string-prefix-p "its :when is (:every MINUTES)"
                               (problem "(agent-workspace-monitor :when (:sometimes) :do (:tell-user))")))
      (should (equal (problem "(agent-workspace-monitor :when (:every 60) :do (:send \"hi\"))")
                     "a schedule is no agent's event: (:send TEXT :to NAME), or :to \"#ROLE\""))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:send \"\"))")
                     "(:send TEXT) takes the text to send first"))
      (should (equal (problem "(agent-workspace-monitor :when (:every 5) :do (:workflow \"review\" :issue it))")
                     "a schedule is no agent's event: :issue it has no issue to name"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :tries 0)")
                     "its :tries is how many at most, 1 or more, not 0"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :then (:send \"x\"))")
                     "its :then is (:tell-user) or (:tell-user TEXT), not (:send \"x\")"))
      (should (equal (problem "(agent-workspace-monitor :version 2 :when (:stuck) :do (:tell-user))")
                     "it's version 2: this agent workspace reads version 1"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck)\n :do (lambda (_m _e)\n (call-process \"ls\")))")
                     "line 3: call-process waits, Emacs frozen meanwhile: run a command with agent-workspace-monitor-run"))
      (should (equal (problem "(agent-workspace-monitor :when (:stuck) :do #'shell-command-to-string)")
                     "line 1: shell-command-to-string waits, Emacs frozen meanwhile: run a command with agent-workspace-monitor-run"))
      (should-not (problem ";; (call-process \"ls\") in a comment
(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) (message \"(sleep-for 1)\") (accept-process-output nil 0.1)))"))
      (let ((monitor (agent-workspace--monitor-read
                      (agent-workspace-test-monitors--write
                       project "m" "(agent-workspace-monitor :when (:stuck) :do (:send #(\"hi\" 0 2 (display \"x\"))))"))))
        (should-not (plist-get monitor :problem))
        (should-not (text-properties-at 0 (cadr (plist-get monitor :do))))))))

;; ====== TRUSTED ======

(ert-deftest agent-workspace-monitors/untrusted ()
  "A monitor not trusted doesn't run, and says why: its status, and once in
the room.  Its file let run (as it is), it's on; changed, not trusted
again; its project trusted, on whatever it becomes."
  (agent-workspace-test-monitors "untrusted"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should-not sent)
      (should (equal (list (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status)
                           (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :why))
                     '(untrusted "not trusted yet: M-x agent-workspace-trust-monitor lets it run")))
      (agent-workspace--monitors-read project)
      (should (equal (agent-workspace-test-monitors--texts said)
                     '("not run: not trusted yet (M-x agent-workspace-trust-monitor)")))
      (agent-ui-dashboard-trust file)
      (agent-workspace--monitors-read project)
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'on))
      (agent-workspace-test-monitors--run project t0)
      (should (equal (mapcar #'car sent) '("linus")))
      (agent-workspace-test-monitors--write project "stuck-on-issue" (concat agent-workspace-test-monitors--stuck-on-issue ";; changed\n"))
      (agent-workspace--monitors-read project)
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'untrusted))
      (agent-ui-trust-project project)
      (agent-workspace--monitors-read project)
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'on)))))

(ert-deftest agent-workspace-monitors/trusted-meanwhile-or-changed ()
  "Its project trusted meanwhile (M-x agent-ui-trust-project): on at the next
look, without its file read again; forgotten, not trusted again.  Its
file changed while trusted: its schedule from then, as it now says."
  (agent-workspace-test-monitors "meanwhile"
    (agent-workspace-test-monitors--write
     project "queue" "(agent-workspace-monitor :when (:every 60) :do (:send \"Check.\" :to \"ada\"))")
    (agent-workspace-test-monitors--agent project "ada" 'desk)
    (agent-workspace-test-monitors--start project)
    (should (eq (plist-get (agent-workspace-test-monitors--status project "queue") :status) 'untrusted))
    (agent-ui-trust-project project)
    (agent-workspace-test-monitors--run project t0)
    (should (eq (plist-get (agent-workspace-test-monitors--status project "queue") :status) 'on))
    (agent-workspace-test-monitors--write
     project "queue" "(agent-workspace-monitor :when (:every 30) :do (:send \"Check.\" :to \"ada\"))")
    (agent-workspace--monitors-read project t0)
    (agent-workspace-test-monitors--quiet project)
    (should (= (plist-get (agent-workspace-test-monitors--status project "queue") :next) (+ t0 1800)))
    (agent-workspace-test-monitors--run project (+ t0 1800))
    (should (equal sent '(("ada" . "Check."))))
    (agent-ui-forget-project project)
    (agent-workspace-test-monitors--run project (+ t0 1801))
    (should (eq (plist-get (agent-workspace-test-monitors--status project "queue") :status) 'untrusted))))

(ert-deftest agent-workspace-monitors/trust-asked ()
  "M-x agent-workspace-trust-monitor: y lets the file run as it is; n
doesn't; the project trusted with p and a yes."
  (agent-workspace-test-monitors "trust-asked"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue)))
      (agent-workspace-test-monitors--agent project "linus" 'desk)
      (agent-workspace-test-monitors--start project)
      (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?n "not now"))))
        (agent-workspace-trust-monitor project "stuck-on-issue"))
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'untrusted))
      (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?y "run it"))))
        (agent-workspace-trust-monitor project "stuck-on-issue"))
      (should (agent-ui-dashboard-trusted-p file))
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'on))
      (agent-workspace-test-monitors--write project "other" "(agent-workspace-monitor :when (:stuck) :do (:tell-user))")
      (agent-workspace--monitors-read project)
      (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?p "trust the project")))
                ((symbol-function 'yes-or-no-p) #'always))
        (agent-workspace-trust-monitor project "other"))
      (should (agent-ui-project-trusted-p project))
      (should (eq (plist-get (agent-workspace-test-monitors--status project "other") :status) 'on))
      (should-error (agent-workspace-trust-monitor project "none") :type 'user-error))))

;; ====== CREW EVENTS ======

(ert-deftest agent-workspace-monitors/stalled ()
  "(:stalled 20) and (:send ...): the message sent to an agent that shows no
progress for 20 minutes, at most :tries times, :cooldown apart, each in the
room and in the log with its outcome (still: it didn't move), then you
told, once.  Not again while it stays stalled; moved, then stalled again,
tried anew.  Moved within the cooldown after a message: its outcome moved,
in the room, the log and its status, no second try.  An agent at work that
keeps moving: nothing."
  (agent-workspace-test-monitors "stalled"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1"))
          (ada (agent-workspace-test-monitors--agent project "ada" 'working "p-2")))
      (cl-flet ((at (minutes)
                  ;; Ada moved a minute before.
                  (agent-workspace-test-monitors--heard ada (+ t0 (* 60 (1- minutes))))
                  (agent-workspace-test-monitors--run project (+ t0 (* 60 minutes)))))
        (agent-ui-dashboard-trust file)
        (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
        (agent-workspace-test-monitors--start project)
        (at 0)
        (should (equal sent '(("linus" . "You've shown no progress for 20 minutes."))))
        (at 10)
        (should (= (length sent) 1))
        (at 15)
        (should (= (length sent) 2))
        (at 30)
        (should (= (length sent) 3))
        (should-not told)
        (at 45)
        (should (= (length sent) 3))
        (should (equal told '("Monitor stuck-on-issue: linus stalled 1h 10m, after 3 tries")))
        (at 60)
        (should (= (length sent) 3))
        (should (= (length told) 1))
        (should (equal (agent-workspace-test-monitors--logged project)
                       '(("stuck-on-issue" "linus" 1 still) ("stuck-on-issue" "linus" 2 still) ("stuck-on-issue" "linus" 3 still)
                         ("stuck-on-issue" "linus" nil told))))
        (should (equal (agent-workspace-test-monitors--texts said)
                       '("linus stalled 25m: sent linus: You've shown no progress for 20 minutes. (try 1 of 3)"
                         "linus didn't move in 15m"
                         "linus stalled 40m: sent linus: You've shown no progress for 20 minutes. (try 2 of 3)"
                         "linus didn't move in 15m"
                         "linus stalled 55m: sent linus: You've shown no progress for 20 minutes. (try 3 of 3)"
                         "linus didn't move in 15m"
                         "told you: linus stalled 1h 10m, after 3 tries")))
        (should (seq-every-p (lambda (entry) (equal (plist-get entry :to) "linus"))
                             (seq-filter (lambda (entry) (eq (plist-get entry :kind) 'monitor)) said)))
        ;; It moves: its event over; stalled again 20 minutes later, tried anew.
        (agent-workspace-test-monitors--heard linus (+ t0 (* 61 60)))
        (at 62)
        (should (= (length sent) 3))
        (at 82)
        (should (equal (mapcar #'car sent) '("linus" "linus" "linus" "linus")))
        (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                       "linus stalled 21m: sent linus: You've shown no progress for 20 minutes. (try 1 of 3)"))
        ;; It moves within the cooldown: no second try once that's over.
        (agent-workspace-test-monitors--heard linus (+ t0 (* 84 60)))
        (at 86)
        (at 98)
        (should (= (length sent) 4))
        (should (equal (car (last (agent-workspace-test-monitors--texts said))) "linus moved, 4m after"))
        (should (equal (car (last (agent-workspace-test-monitors--logged project))) '("stuck-on-issue" "linus" 1 moved)))
        (should (eq (plist-get (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :last) :outcome)
                    'moved))))))

(ert-deftest agent-workspace-monitors/hand ()
  "(:hand 30): an agent's hand raised 30 minutes, timed from when it was
raised; (:tell-user) tells you.  Lowered, forgotten."
  (agent-workspace-test-monitors "hand"
    (let ((file (agent-workspace-test-monitors--write
                 project "hands" "(agent-workspace-monitor :when (:hand 30) :do (:tell-user))"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (agent-workspace--monitors-state-h linus 'working 'hand)
      (setf (agent-workspace-agent-state linus) 'hand)
      (puthash linus t0 agent-workspace--monitor-hands)
      (agent-workspace-test-monitors--run project (+ t0 (* 29 60)))
      (should-not told)
      (should (= (agent-workspace--monitor-next project (agent-workspace--monitor-get project "hands") (+ t0 60))
                 (+ t0 (* 30 60))))
      (agent-workspace-test-monitors--run project (+ t0 (* 30 60)))
      (should (equal told '("Monitor hands: linus's hand raised 30m")))
      (agent-workspace--monitors-state-h linus 'hand 'working)
      (should-not (gethash linus agent-workspace--monitor-hands)))))

(ert-deftest agent-workspace-monitors/stuck ()
  "(:stuck) with a function: called with the monitor's status and the event
\(its agent, its error) as the agent is stuck; its outcome once it moves."
  (agent-workspace-test-monitors "stuck"
    (let ((file (agent-workspace-test-monitors--write
                 project "restart"
                 "(agent-workspace-monitor :when (:stuck)
 :do (lambda (monitor event)
       (push (list (plist-get monitor :name) (agent-workspace-agent-name (plist-get event :agent))
                   (plist-get event :error))
             agent-workspace-test-monitors--called)))"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (setq agent-workspace-test-monitors--called nil)
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should-not agent-workspace-test-monitors--called)
      (setf (agent-workspace-agent-state linus) 'stuck
            (agent-workspace-agent-error linus) "Connection lost")
      (agent-workspace-test-monitors--run project (+ t0 1))
      (should (equal agent-workspace-test-monitors--called '(("restart" "linus" "Connection lost"))))
      (should (equal (agent-workspace-test-monitors--texts said) '("linus stuck: ran its function")))
      (agent-workspace-test-monitors--heard linus (+ t0 120))
      (agent-workspace-test-monitors--run project (+ t0 180))
      (should (equal (agent-workspace-test-monitors--logged project) '(("restart" "linus" 1 moved)))))))

(ert-deftest agent-workspace-monitors/a-function-failing ()
  "A monitor's function signalling an error: said, its outcome failed."
  (agent-workspace-test-monitors "a-function-failing"
    (let ((file (agent-workspace-test-monitors--write
                 project "broken" "(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) (error \"Broken\")))")))
      (agent-workspace-test-monitors--agent project "linus" 'stuck "p-1")
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should (equal (agent-workspace-test-monitors--texts said) '("linus stuck: failed: Broken")))
      (should (eq (plist-get (car said) :level) 'error))
      (should (equal (agent-workspace-test-monitors--logged project) '(("broken" "linus" 1 failed)))))))

(ert-deftest agent-workspace-monitors/a-function-says-what-it-did ()
  "A function's plist says what it did: its :did, the firing's line in the
room and its :did in the log; :quiet, no line in the room, the firing in
the log and the monitor's status all the same.  Anything else returned, or
a :did that's no words: \"ran its function\", as before."
  (agent-workspace-test-monitors "a-function-says"
    (let ((file (agent-workspace-test-monitors--write
                 project "prune"
                 "(agent-workspace-monitor :when (:every 1) :do (lambda (_m _e) agent-workspace-test-monitors--returns))"))
          (returns '((:did "deleted 3 branches") (:quiet t) (:quiet t :did "deleted nothing") "deleted 2"
                     (1 :did "no") (:did 3) (:did " ") (:did "x" . y) nil)))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (let ((due (plist-get (agent-workspace-test-monitors--status project "prune") :next)))
        (dolist (value returns)
          (setq agent-workspace-test-monitors--returns value)
          (agent-workspace-test-monitors--run project due)
          (setq due (+ due 60))))
      (should (equal (agent-workspace-test-monitors--texts said)
                     (cons "every 1m: deleted 3 branches" (make-list 6 "every 1m: ran its function"))))
      (should (equal (mapcar (lambda (entry) (list (plist-get entry :did) (plist-get entry :outcome)))
                             (reverse (seq-filter (lambda (entry) (eq (plist-get entry :kind) 'monitor))
                                                  (agent-workspace-log-entries project))))
                     (cons '("deleted 3 branches" done)
                           (cons '("ran its function" done)
                                 (cons '("deleted nothing" done)
                                       (make-list 6 '("ran its function" done)))))))
      (setq agent-workspace-test-monitors--returns '(:quiet t :did "deleted nothing"))
      (agent-workspace-monitor-fire project "prune")
      (agent-workspace-test-monitors--quiet project)
      (should (= (length (agent-workspace-test-monitors--texts said)) 7))
      (let ((last (plist-get (agent-workspace-test-monitors--status project "prune") :last)))
        (should (equal (list (plist-get last :did) (plist-get last :outcome) (plist-get last :by-you))
                       '("deleted nothing" done t)))))))

(ert-deftest agent-workspace-monitors/a-quiet-function-on-an-agent ()
  "A function on an agent's event returning (:quiet t): neither its firing
nor its outcome said in the room, both in the log."
  (agent-workspace-test-monitors "a-quiet-function"
    (let ((file (agent-workspace-test-monitors--write
                 project "restart" "(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) (list :quiet t)))"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'stuck "p-1")))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should-not (agent-workspace-test-monitors--texts said))
      (agent-workspace-test-monitors--heard linus (+ t0 120))
      (agent-workspace-test-monitors--run project (+ t0 180))
      (should-not (agent-workspace-test-monitors--texts said))
      (should (equal (agent-workspace-test-monitors--logged project) '(("restart" "linus" 1 moved)))))))

;; ====== SENT TO ANOTHER AGENT ======

(ert-deftest agent-workspace-monitors/sent-to-another-agent ()
  "A stall's (:send TEXT :to NAME) to an agent other than the stalled one:
TEXT, then who it's about (its name and role), its issue (its id and
title), the stall (its time, what it's on) and the try, each try anew.
To the stalled agent itself, named: TEXT alone."
  (agent-workspace-test-monitors "to-another"
    (let ((report (agent-workspace-test-monitors--write
                   project "report"
                   "(agent-workspace-monitor :when (:stalled 20)
 :do (:send \"linus has stalled: decide what to do.\" :to \"ada\") :tries 3 :cooldown 15)"))
          (self (agent-workspace-test-monitors--write
                 project "self" "(agent-workspace-monitor :when (:stalled 20) :do (:send \"Say why.\" :to \"linus\"))"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead")
      (agent-ui-dashboard-trust report)
      (agent-ui-dashboard-trust self)
      (puthash linus (list :heard (- t0 (* 25 60)) :last "Read agent-workspace-monitors.el")
               agent-workspace--stalls-progress)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should (equal (cdr (assoc "ada" sent))
                     "linus has stalled: decide what to do.

Monitor report, about linus (builder):
- Its issue: p-1 (Issue p-1)
- Stalled 25m: no tool call, no change of state, no commit (on: Read agent-workspace-monitors.el)
- Try 1 of 3"))
      (should (equal (cdr (assoc "linus" sent)) "Say why."))
      (should (member "linus stalled 25m: sent ada: linus has stalled: decide what to do. (try 1 of 3)"
                      (agent-workspace-test-monitors--texts said)))
      (setq sent nil)
      (agent-workspace-test-monitors--run project (+ t0 (* 15 60)))
      (should (equal sent '(("ada" . "linus has stalled: decide what to do.

Monitor report, about linus (builder):
- Its issue: p-1 (Issue p-1)
- Stalled 40m: no tool call, no change of state, no commit (on: Read agent-workspace-monitors.el)
- Try 2 of 3")))))))

(ert-deftest agent-workspace-monitors/sent-to-another-a-command ()
  "A command run past its limit, sent to another agent: its command and how
long it has run, against how long it usually takes (the crew's log's), or
its usual time not known."
  (agent-workspace-test-monitors "to-another-command"
    (let ((file (agent-workspace-test-monitors--write
                 project "report" "(agent-workspace-monitor :when (:stalled 20) :do (:send \"A stall.\" :to \"ada\"))"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1"))
          (ken (agent-workspace-test-monitors--agent project "ken" 'working "p-2")))
      (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead")
      (agent-ui-dashboard-trust file)
      (dolist (seconds '(220 240 260))
        (agent-workspace--log-write project (list :time (round (- t0 3600)) :kind 'command :agent "linus"
                                                  :role "builder" :command "make test" :seconds seconds)))
      (puthash linus (list :heard t0 :commands (list (list "c1" "make test" (- t0 (* 22 60)))))
               agent-workspace--stalls-progress)
      (puthash ken (list :heard t0 :commands (list (list "c2" "make lint" (- t0 (* 25 60)))))
               agent-workspace--stalls-progress)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (should (equal (sort (mapcar #'cdr sent) #'string<)
                     '("A stall.

Monitor report, about ken (builder):
- Its issue: p-2 (Issue p-2)
- Stalled: its command `make lint` has run 25m; its usual time isn't known yet
- Try 1 of 1"
                       "A stall.

Monitor report, about linus (builder):
- Its issue: p-1 (Issue p-1)
- Stalled: its command `make test` has run 22m; it usually takes 4m
- Try 1 of 1"))))))

(ert-deftest agent-workspace-monitors/sent-to-another-hand-and-stuck ()
  "A hand raised and an agent stuck, sent to another agent: how long its
hand has been raised, or why it's stuck; an agent holding no issue said
so.  Fired by you: said so, instead of its try."
  (agent-workspace-test-monitors "to-another-hand"
    (let ((hands (agent-workspace-test-monitors--write
                  project "hands" "(agent-workspace-monitor :when (:hand 30) :do (:send \"A hand.\" :to \"ada\"))"))
          (stuck (agent-workspace-test-monitors--write
                  project "stuck" "(agent-workspace-monitor :when (:stuck) :do (:send \"Stuck.\" :to \"ada\") :tries 2)"))
          (linus (agent-workspace-test-monitors--agent project "linus" 'hand))
          (ken (agent-workspace-test-monitors--agent project "ken" 'working "p-2")))
      (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead")
      (agent-ui-dashboard-trust hands)
      (agent-ui-dashboard-trust stuck)
      (puthash linus t0 agent-workspace--monitor-hands)
      (setf (agent-workspace-agent-state ken) 'stuck
            (agent-workspace-agent-error ken) "Connection lost\nat line 3")
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project (+ t0 (* 30 60)))
      (should (equal (sort (mapcar #'cdr sent) #'string<)
                     '("A hand.

Monitor hands, about linus (builder):
- It holds no issue
- Its hand raised 30m
- Try 1 of 1"
                       "Stuck.

Monitor stuck, about ken (builder):
- Its issue: p-2 (Issue p-2)
- Stuck: Connection lost
- Try 1 of 2")))
      (setq sent nil)
      (agent-workspace--monitor-fire-now project (agent-workspace--monitor-get project "stuck") (+ t0 (* 31 60)))
      (agent-workspace-test-monitors--quiet project)
      (should (equal sent '(("ada" . "Stuck.

Monitor stuck, about ken (builder):
- Its issue: p-2 (Issue p-2)
- Stuck: Connection lost
- Fired by the user, by hand")))))))

;; ====== IDLE, STARTED AGAIN ======

(defun agent-workspace-test-monitors--with-session (agent)
  "AGENT given a session's buffer (live, no agent-shell in it): its buffer."
  (setf (agent-workspace-agent-buffer agent)
        (generate-new-buffer (format " *awm %s*" (agent-workspace-agent-name agent)))))

(defun agent-workspace-test-monitors--rest (agent state at)
  "AGENT's turn over AT (a `float-time'), it now in STATE (desk, done...)."
  (setf (agent-workspace-agent-state agent) state)
  (puthash agent at agent-workspace--turn-ends))

(defmacro agent-workspace-test-monitors--restarts (&rest body)
  "BODY with sessions started again recorded in `restarted', the latest
first: (NAME . WHY) each, WHY as the room says it.  Started, an agent is
at the desk, its session fresh (no turn yet), as `agent-workspace--start'
leaves it; one in `failing' doesn't start, stuck."
  (declare (indent 0))
  `(let ((restarted nil)
         (failing nil))
     (ignore failing)
     (cl-letf (((symbol-function 'agent-workspace--start)
                (lambda (agent)
                  (if (member (agent-workspace-agent-name agent) failing)
                      (progn (setf (agent-workspace-agent-state agent) 'stuck
                                   (agent-workspace-agent-error agent) "its session: no agent")
                             nil)
                    (push (cons (agent-workspace-agent-name agent) agent-workspace--restart-why) restarted)
                    (setf (agent-workspace-agent-state agent) 'desk)
                    (remhash agent agent-workspace--turn-ends)
                    (agent-workspace-agent-buffer agent)))))
       ,@body)))

(ert-deftest agent-workspace-monitors/idle-started-again ()
  "(:idle 10 :agents (\"#lead\" \"kim\")) and (:restart): an agent its
:agents name (a lead, kim), at the desk or done 10 minutes since its
session's last turn ended, started again, fresh, said as its restart is
\(\"10m idle\"), the firing itself not said in the room, its outcome done
at once.  Not ken (not named), not one napping, nor one whose session has
had no turn.  Started again, it isn't idle until its next turn ends; then
10 minutes after, started again."
  (agent-workspace-test-monitors "idle"
    (agent-workspace-test-monitors--restarts
      (let ((file (agent-workspace-test-monitors--write
                   project "refresh-idle"
                   "(agent-workspace-monitor :when (:idle 10 :agents (\"#lead\" \"kim\")) :do (:restart))"))
            (ada (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead"))
            (kim (agent-workspace-test-monitors--agent project "kim" 'done "p-1"))
            (ken (agent-workspace-test-monitors--agent project "ken" 'done "p-2"))
            (lee (agent-workspace-test-monitors--agent project "lee" 'nap nil "lead"))
            (sue (agent-workspace-test-monitors--agent project "sue" 'desk nil "lead")))
        (dolist (agent (list ada kim ken lee sue))
          (agent-workspace-test-monitors--with-session agent))
        (unwind-protect
            (progn
              (agent-ui-dashboard-trust file)
              (agent-workspace-test-monitors--rest ada 'desk t0)
              (agent-workspace-test-monitors--rest kim 'done (+ t0 60))
              (agent-workspace-test-monitors--rest ken 'done t0)
              (agent-workspace-test-monitors--rest lee 'nap t0)
              (agent-workspace-test-monitors--start project)
              (agent-workspace-test-monitors--run project (+ t0 (* 9 60)))
              (should-not restarted)
              (should (= (agent-workspace--monitor-next
                          project (agent-workspace--monitor-get project "refresh-idle") (+ t0 (* 9 60)))
                         (+ t0 600)))
              (agent-workspace-test-monitors--run project (+ t0 600))
              (should (equal restarted '(("ada" . "10m idle"))))
              (agent-workspace-test-monitors--run project (+ t0 660))
              (should (equal restarted '(("kim" . "10m idle") ("ada" . "10m idle"))))
              (should-not (agent-workspace-test-monitors--texts said))
              (should (equal (agent-workspace-test-monitors--logged project)
                             '(("refresh-idle" "ada" 1 done) ("refresh-idle" "kim" 1 done))))
              (should (equal (plist-get (plist-get (agent-workspace-test-monitors--status project "refresh-idle") :last)
                                        :did)
                             "started kim again, fresh"))
              ;; Started again, fresh: not idle, however long it rests.
              (agent-workspace-test-monitors--run project (+ t0 (* 60 60)))
              (should (= (length restarted) 2))
              ;; Its next turn over: idle 10 minutes later, started again.
              (setf (agent-workspace-agent-state ada) 'working)
              (agent-workspace-test-monitors--run project (+ t0 (* 61 60)))
              (agent-workspace-test-monitors--rest ada 'done (+ t0 (* 62 60)))
              (agent-workspace-test-monitors--run project (+ t0 (* 71 60)))
              (should (= (length restarted) 2))
              (agent-workspace-test-monitors--run project (+ t0 (* 73 60)))
              (should (equal (car restarted) '("ada" . "11m idle")))
              (should (= (length restarted) 3)))
          (dolist (agent (list ada kim ken lee sue))
            (kill-buffer (agent-workspace-agent-buffer agent))))))))

(ert-deftest agent-workspace-monitors/idle-held-back ()
  "An idle agent isn't started again while something would be lost: an
event queued for it (its own or its role's), a prompt in its session's
queue, its background work, text typed at its prompt.  Said, it waits for
its next rest: not again in this one, whatever changes.  Its hand raised:
not idle.  Its turn started since the event (or working): held back."
  (agent-workspace-test-monitors "idle-held"
    (agent-workspace-test-monitors--restarts
      (let* ((file (agent-workspace-test-monitors--write
                    project "refresh-idle" "(agent-workspace-monitor :when (:idle 10) :do (:restart))"))
             (ada (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead"))
             (buffer (agent-workspace-test-monitors--with-session ada))
             (agent-workspace--background (make-hash-table :test #'eq :weakness 'key))
             (waiting nil)
             (typed nil)
             (rest t0))
        (unwind-protect
            (cl-letf (((symbol-function 'agent-workspace--inbox-waiting) (lambda (_project) waiting))
                      ((symbol-function 'agent-workspace--typed-p) (lambda (_agent) typed)))
              (agent-ui-dashboard-trust file)
              (agent-workspace-test-monitors--start project)
              (pcase-dolist (`(,why ,on)
                             `(("an event is queued for it"
                                ,(lambda () (setq waiting (list (list :id 1 :to "ada" :text "CI failed")))))
                               ("an event is queued for it"
                                ,(lambda () (setq waiting (list (list :id 2 :to "#lead" :text "CI failed")))))
                               ("a prompt waits in its queue"
                                ,(lambda () (with-current-buffer buffer
                                              (setq-local agent-shell--state
                                                          (list (cons :pending-prompts (list "Later.")))))))
                               ("it waits on its background work"
                                ,(lambda () (puthash ada (list :commands 1) agent-workspace--background)))
                               ("its prompt has text typed, not sent" ,(lambda () (setq typed t)))))
                (setq said nil)
                (agent-workspace-test-monitors--rest ada 'desk rest)
                (funcall on)
                (agent-workspace-test-monitors--run project (+ rest 600))
                (should (equal (agent-workspace-test-monitors--texts said)
                               (list (concat "ada idle 10m: not started again: " why))))
                ;; Nothing holds it any more: it waits for its next rest all the same.
                (setq waiting nil typed nil)
                (remhash ada agent-workspace--background)
                (with-current-buffer buffer (kill-local-variable 'agent-shell--state))
                (agent-workspace-test-monitors--run project (+ rest 1200))
                (should (= (length said) 1))
                (should-not restarted)
                ;; A turn: its rest over.
                (setf (agent-workspace-agent-state ada) 'working)
                (agent-workspace-test-monitors--run project (+ rest 1260))
                (setq rest (+ rest 1320)))
              ;; Its hand raised a long while: not idle.
              (setq said nil)
              (agent-workspace-test-monitors--rest ada 'hand rest)
              (agent-workspace-test-monitors--run project (+ rest 3600))
              (should-not said)
              ;; Its turn started since the event, or at work.
              (agent-workspace-test-monitors--rest ada 'desk (+ rest 3600))
              (should (equal (agent-workspace--monitor-held ada (list :kind 'idle :since rest))
                             "its turn started since"))
              (should-not (agent-workspace--monitor-held ada (list :kind 'idle :since (+ rest 3600))))
              (setf (agent-workspace-agent-state ada) 'working)
              (should (equal (agent-workspace--monitor-held ada (list :kind 'idle :since (+ rest 3600)))
                             "its turn started since"))
              ;; Nothing held it: started again.
              (agent-workspace-test-monitors--rest ada 'done (+ rest 3600))
              (agent-workspace-test-monitors--run project (+ rest 4200))
              (should (equal restarted '(("ada" . "10m idle"))))
              (should (equal (mapcar #'cadddr (agent-workspace-test-monitors--logged project))
                             '(done done done done done done))))
          (kill-buffer buffer))))))

(ert-deftest agent-workspace-monitors/restart-on-another-event ()
  "(:restart) on another agent's event, (:stuck): started again as r does,
whatever it holds (its prompt's typed text), its restart saying why
\(\"stuck\").  Its session not starting: failed, said."
  (agent-workspace-test-monitors "restart-stuck"
    (agent-workspace-test-monitors--restarts
      (let* ((file (agent-workspace-test-monitors--write
                    project "restart" "(agent-workspace-monitor :when (:stuck) :do (:restart))"))
             (linus (agent-workspace-test-monitors--agent project "linus" 'stuck "p-1"))
             (ken (agent-workspace-test-monitors--agent project "ken" 'working "p-2")))
        (dolist (agent (list linus ken))
          (agent-workspace-test-monitors--with-session agent))
        (unwind-protect
            (cl-letf (((symbol-function 'agent-workspace--typed-p) #'always))
              (agent-ui-dashboard-trust file)
              (agent-workspace-test-monitors--start project)
              (agent-workspace-test-monitors--run project t0)
              (should (equal restarted '(("linus" . "stuck"))))
              (should-not (agent-workspace-test-monitors--texts said))
              (setq failing '("ken"))
              (setf (agent-workspace-agent-state ken) 'stuck)
              (agent-workspace-test-monitors--run project (+ t0 60))
              (should (= (length restarted) 1))
              (should (equal (agent-workspace-test-monitors--texts said)
                             '("ken stuck: failed: ken didn't start again: its session: no agent")))
              (should (equal (agent-workspace-test-monitors--logged project)
                             '(("restart" "linus" 1 done) ("restart" "ken" 1 failed)))))
          (dolist (agent (list linus ken))
            (kill-buffer (agent-workspace-agent-buffer agent))))))))

(ert-deftest agent-workspace-monitors/idle-and-restart-as-written ()
  "(:idle MINUTES :agents ...) and (:restart) read, in words; refused when
wrong: minutes not above 0, :agents not names and #ROLEs, another key,
\(:restart) given anything, or on a schedule.  A temporary monitor doesn't
restart: it only sends."
  (agent-workspace-test-monitors "idle-written"
    (cl-flet ((problem (text)
                (plist-get (agent-workspace--monitor-read (agent-workspace-test-monitors--write project "m" text))
                           :problem)))
      (should-not (problem "(agent-workspace-monitor :when (:idle 10) :do (:restart))"))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 0) :do (:restart))")
                     "(:idle MINUTES) takes minutes above 0, not 0"))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 10 :agents \"ada\") :do (:restart))")
                     "(:idle MINUTES :agents (\"ada\" \"#lead\")) takes agents' names and #ROLEs, not \"ada\""))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 10 :agents (\"Ada\")) :do (:restart))")
                     "(:idle MINUTES :agents (\"ada\" \"#lead\")) takes agents' names and #ROLEs, not (\"Ada\")"))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 10 :agents ()) :do (:restart))")
                     "(:idle MINUTES :agents (\"ada\" \"#lead\")) takes agents' names and #ROLEs, not nil"))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 10 :every 5) :do (:restart))")
                     "(:idle MINUTES ...) has :every: it has :agents"))
      (should (equal (problem "(agent-workspace-monitor :when (:idle 10) :do (:restart now))")
                     "(:restart) takes nothing, not (now)"))
      (should (equal (problem "(agent-workspace-monitor :when (:every 60) :do (:restart))")
                     "a schedule is no agent's event: (:restart) has no agent to start again"))
      (should (equal (problem "(agent-workspace-monitor :when (:check \"true\") :do (:restart))")
                     "a check is no agent's event: (:restart) has no agent to start again")))
    (agent-workspace-test-monitors--write
     project "m" "(agent-workspace-monitor :when (:idle 90 :agents (\"#lead\" \"kim\")) :do (:restart))")
    (let ((status (agent-workspace-test-monitors--status project "m")))
      (should (equal (plist-get status :when) '(:idle 90 :agents ("#lead" "kim"))))
      (should (equal (plist-get status :when-text) "idle 1h 30m (#lead, kim)"))
      (should (equal (plist-get status :do-text) "start it again, fresh")))
    (should (equal (agent-workspace--monitor-when-text '(:idle 10)) "idle 10m"))
    (should-error (agent-workspace-monitor-add project "fresh" :when '(:idle 10) :do '(:restart) :once t)
                  :type 'user-error)))

;; ====== LEFTOVER WORK ======

(defun agent-workspace-test-monitors--wait (agent since &optional commands)
  "AGENT's turn over, waiting since SINCE on its COMMANDS (1) left running."
  (setf (agent-workspace-agent-state agent) 'waiting)
  (puthash agent (list :commands (or commands 1) :subagents nil :since since) agent-workspace--background))

(defun agent-workspace-test-monitors--turn (agent at)
  "AGENT's turn started AT (a `float-time'): working, moved, nothing followed."
  (setf (agent-workspace-agent-state agent) 'working)
  (remhash agent agent-workspace--background)
  (agent-workspace-test-monitors--heard agent at))

(defconst agent-workspace-test-monitors--leftover
  "(agent-workspace-monitor :when (:leftover 5) :do (:send \"Stop it.\") :tries 3 :cooldown 10 :then (:tell-user))"
  "A monitor of leftover work, as the starter's, its text short.")

(ert-deftest agent-workspace-monitors/leftover-asked ()
  "(:leftover 5): a looping agent holding no issue, waiting on its
background work 5 minutes since that wait began, asked (its :send to
it); not one holding an issue, not looping, or at rest.  The turn the ask
starts doesn't end the event, nor its end's look at what's left: held,
not tried, no timer for its cooldown.  Waiting again, asked again once
that wait has lasted 5 minutes and the cooldown is over, its next try.
After 3, you're told once, at its next wait long enough, and it's asked
no more.  At rest, the event is over: waiting again, its first try anew.
Its loop off too."
  (agent-workspace-test-monitors "leftover"
    (let* ((file (agent-workspace-test-monitors--write project "leftover" agent-workspace-test-monitors--leftover))
           (agent-workspace--background (make-hash-table :test #'eq :weakness 'key))
           (grace (agent-workspace-test-monitors--agent project "grace" 'desk))
           (ken (agent-workspace-test-monitors--agent project "ken" 'desk "p-1"))
           (lee (agent-workspace-test-monitors--agent project "lee" 'desk))
           (sue (agent-workspace-test-monitors--agent project "sue" 'desk)))
      (dolist (agent (list grace ken sue))
        (setf (agent-workspace-agent-loop agent) t))
      (dolist (agent (list grace ken lee))
        (agent-workspace-test-monitors--wait agent t0))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (cl-flet ((next (now) (agent-workspace--monitor-next
                             project (agent-workspace--monitor-get project "leftover") now))
                (last-said () (car (last (agent-workspace-test-monitors--texts said)))))
        (agent-workspace-test-monitors--run project (+ t0 240))
        (should-not sent)
        (should (= (next (+ t0 240)) (+ t0 300)))
        ;; Waiting 5 minutes: asked.
        (agent-workspace-test-monitors--run project (+ t0 300))
        (should (equal sent '(("grace" . "Stop it."))))
        (should (equal (last-said) "grace waiting 5m on 1 command: sent grace: Stop it. (try 1 of 3)"))
        ;; The turn it starts, then its end's look: held, nothing tried,
        ;; no timer for its cooldown.
        (agent-workspace-test-monitors--turn grace (+ t0 310))
        (agent-workspace-test-monitors--run project (+ t0 320))
        (should (equal (last-said) "grace moved, <1m after"))
        (should-not (next (+ t0 320)))
        (setf (agent-workspace-agent-state grace) 'done)
        (puthash grace (list :commands 0 :subagents nil) agent-workspace--background)
        (agent-workspace-test-monitors--run project (+ t0 330))
        (should-not (next (+ t0 330)))
        ;; Waiting again: asked once that wait has lasted 5 minutes, and
        ;; its cooldown is over.
        (agent-workspace-test-monitors--wait grace (+ t0 400))
        (agent-workspace-test-monitors--run project (+ t0 420))
        (should (= (next (+ t0 420)) (+ t0 700)))
        (agent-workspace-test-monitors--run project (+ t0 700))
        (should (= (length sent) 1))
        (should (= (next (+ t0 700)) (+ t0 900)))
        (agent-workspace-test-monitors--run project (+ t0 900))
        (should (= (length sent) 2))
        (should (equal (last-said) "grace waiting 8m on 1 command: sent grace: Stop it. (try 2 of 3)"))
        (agent-workspace-test-monitors--turn grace (+ t0 910))
        (agent-workspace-test-monitors--run project (+ t0 920))
        (agent-workspace-test-monitors--wait grace (+ t0 1000))
        (agent-workspace-test-monitors--run project (+ t0 1500))
        (should (= (length sent) 3))
        (should (string-suffix-p "(try 3 of 3)" (last-said)))
        ;; Its 3 tries done: told at its next wait long enough, once.
        (agent-workspace-test-monitors--turn grace (+ t0 1510))
        (agent-workspace-test-monitors--run project (+ t0 1520))
        (agent-workspace-test-monitors--wait grace (+ t0 1600))
        (agent-workspace-test-monitors--run project (+ t0 1700))
        (should-not told)
        (agent-workspace-test-monitors--run project (+ t0 2100))
        (should (equal told '("Monitor leftover: grace waiting 8m on 1 command, after 3 tries")))
        ;; Asked no more while it waits, nor after its turns.
        (agent-workspace-test-monitors--turn grace (+ t0 2200))
        (agent-workspace-test-monitors--run project (+ t0 2210))
        (agent-workspace-test-monitors--wait grace (+ t0 2300))
        (agent-workspace-test-monitors--run project (+ t0 4000))
        (should-not (next (+ t0 4000)))
        (should (= (length sent) 3))
        (should (= (length told) 1))
        ;; At rest: over.  Waiting again: its first try anew.
        (setf (agent-workspace-agent-state grace) 'desk)
        (remhash grace agent-workspace--background)
        (agent-workspace-test-monitors--run project (+ t0 4100))
        (agent-workspace-test-monitors--wait grace (+ t0 4200))
        (agent-workspace-test-monitors--run project (+ t0 4500))
        (should (= (length sent) 4))
        (should (string-suffix-p "(try 1 of 3)" (last-said)))
        ;; Its loop off: over too, on again its first try anew.
        (agent-workspace-test-monitors--turn grace (+ t0 4510))
        (agent-workspace-test-monitors--run project (+ t0 4520))
        (setf (agent-workspace-agent-loop grace) nil)
        (agent-workspace-test-monitors--run project (+ t0 4530))
        (setf (agent-workspace-agent-loop grace) t)
        (agent-workspace-test-monitors--wait grace (+ t0 4600))
        (agent-workspace-test-monitors--run project (+ t0 5200))
        (should (= (length sent) 5))
        (should (string-suffix-p "(try 1 of 3)" (last-said)))
        (should (equal (delete-dups (mapcar #'car sent)) '("grace")))
        (should (equal (seq-take (agent-workspace-test-monitors--logged project) 5)
                       '(("leftover" "grace" 1 moved) ("leftover" "grace" 2 moved) ("leftover" "grace" 3 moved)
                         ("leftover" "grace" nil told) ("leftover" "grace" 1 moved))))))))

(ert-deftest agent-workspace-monitors/leftover-as-written ()
  "(:leftover MINUTES) read, in words; refused when its minutes aren't
above 0.  Its event says what the agent waits on, in the room and to
another agent.  Fired by you: on each looping agent waiting long enough,
not one at work on its last ask (held); none, it says so."
  (agent-workspace-test-monitors "leftover-written"
    (cl-flet ((problem (text)
                (plist-get (agent-workspace--monitor-read (agent-workspace-test-monitors--write project "m" text))
                           :problem)))
      (should-not (problem agent-workspace-test-monitors--leftover))
      (should (equal (problem "(agent-workspace-monitor :when (:leftover 0) :do (:send \"Stop it.\"))")
                     "(:leftover MINUTES) takes minutes above 0, not 0"))
      (should (string-match-p "\\`its :when is .*(:leftover MINUTES).*, not (:leftover)\\'"
                              (problem "(agent-workspace-monitor :when (:leftover) :do (:send \"Stop it.\"))"))))
    (should (equal (agent-workspace--monitor-when-text '(:leftover 5)) "waiting on leftover work 5m"))
    (let* ((agent-workspace--background (make-hash-table :test #'eq :weakness 'key))
           (grace (agent-workspace-test-monitors--agent project "grace" 'desk))
           (kim (agent-workspace-test-monitors--agent project "kim" 'desk)))
      (dolist (agent (list grace kim))
        (setf (agent-workspace-agent-loop agent) t))
      (agent-workspace-test-monitors--wait grace t0 2)
      (should-not (agent-workspace--monitor-leftover nil grace 5 (+ t0 200)))
      (let ((event (agent-workspace--monitor-leftover nil grace 5 (+ t0 360))))
        (should (equal (list (plist-get event :kind) (plist-get event :since) (plist-get event :on)
                             (plist-get event :held))
                       (list 'leftover t0 "2 commands" nil)))
        (should (equal (agent-workspace--monitor-event-text event) "grace waiting 6m on 2 commands"))
        (should (equal (agent-workspace--monitor-about (list :name "stuck-on-leftover" :tries 3)
                                                       (append event (list :try 1)))
                       (concat "Monitor stuck-on-leftover, about grace (builder):\n- It holds no issue\n"
                               "- Waiting 6m on what it left running: 2 commands\n- Try 1 of 3")))
        (should (equal (agent-workspace--monitor-why event) "waiting 6m on leftover work")))
      ;; At work on the ask: held once begun, else none.
      (agent-workspace-test-monitors--turn grace (+ t0 400))
      (should-not (agent-workspace--monitor-leftover nil grace 5 (+ t0 400)))
      (should (plist-get (agent-workspace--monitor-leftover (list :episodes (list (list grace :tries 1)))
                                                            grace 5 (+ t0 400))
                         :held))
      ;; Fired by you: grace waiting, not kim at work on its last ask.
      (agent-ui-dashboard-trust (agent-workspace-test-monitors--write
                                 project "leftover" agent-workspace-test-monitors--leftover))
      (agent-workspace-test-monitors--wait grace t0)
      (agent-workspace-test-monitors--wait kim t0)
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project (+ t0 300))
      (should (equal sent '(("kim" . "Stop it.") ("grace" . "Stop it."))))
      (agent-workspace-test-monitors--turn kim (+ t0 310))
      (agent-workspace-test-monitors--run project (+ t0 320))
      (let ((monitor (agent-workspace--monitor-get project "leftover")))
        (should (= (agent-workspace--monitor-fire-now project monitor (+ t0 330)) 1))
        (agent-workspace-test-monitors--quiet project)
        (should (equal (car sent) '("grace" . "Stop it.")))
        (agent-workspace-test-monitors--turn grace (+ t0 340))
        (should (equal (cadr (should-error (agent-workspace--monitor-fire-now project monitor (+ t0 350))
                                           :type 'user-error))
                       (concat "Monitor leftover: no looping agent has waited 5m on its leftover work, "
                               "nothing to run it on")))))))

;; ====== SCHEDULES ======

(ert-deftest agent-workspace-monitors/every ()
  "(:every 60) fires 60 minutes after its crew opened, then each hour, to
the agent :to names, by role too (its first free agent); one asleep: not
sent, said, its outcome failed."
  (agent-workspace-test-monitors "every"
    (let ((file (agent-workspace-test-monitors--write
                 project "queue" "(agent-workspace-monitor :when (:every 60) :do (:send \"Check the queue.\" :to \"#builder\"))"))
          (ada (agent-workspace-test-monitors--agent project "ada" 'desk)))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (let ((due (plist-get (agent-workspace-test-monitors--status project "queue") :next)))
        (should (< (abs (- due (+ t0 3600))) 5))
        (agent-workspace-test-monitors--run project (- due 1))
        (should-not sent)
        (agent-workspace-test-monitors--run project due)
        (should (equal sent '(("ada" . "Check the queue."))))
        (should (= (plist-get (agent-workspace-test-monitors--status project "queue") :next) (+ due 3600)))
        (setf (agent-workspace-agent-state ada) 'asleep)
        (agent-workspace-test-monitors--run project (+ due 3600))
        (should (= (length sent) 1))
        (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                       "every 1h: failed: not sent: ada: ada is asleep"))))))

(ert-deftest agent-workspace-monitors/daily ()
  "(:daily \"HH:MM\") fires at that time of day, the next after now: today's
if it's still to come, else tomorrow's."
  (let* ((day (decode-time))
         (at (lambda (hours minutes &optional days)
               (float-time (encode-time (list 0 minutes hours (+ (decoded-time-day day) (or days 0))
                                              (decoded-time-month day) (decoded-time-year day) nil -1 nil))))))
    (should (= (agent-workspace--monitor-next-time-of-day "09:00" (funcall at 8 0)) (funcall at 9 0)))
    (should (= (agent-workspace--monitor-next-time-of-day "09:00" (funcall at 9 0)) (funcall at 9 0 1)))
    (should (= (agent-workspace--monitor-next-time-of-day "9:30" (funcall at 23 0)) (funcall at 9 30 1))))
  (agent-workspace-test-monitors "daily"
    (let ((file (agent-workspace-test-monitors--write
                 project "standup" "(agent-workspace-monitor :when (:daily \"09:00\") :do (:send \"Standup.\" :to \"ada\"))")))
      (agent-workspace-test-monitors--agent project "ada" 'desk)
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--start project)
      (let ((due (plist-get (agent-workspace-test-monitors--status project "standup") :next)))
        (should (equal (format-time-string "%H:%M" due) "09:00"))
        (agent-workspace-test-monitors--run project due)
        (should (equal sent '(("ada" . "Standup."))))
        (should (< (abs (- (plist-get (agent-workspace-test-monitors--status project "standup") :next) (+ due 86400)))
                   3601))))))

;; ====== WORKFLOWS ======

(ert-deftest agent-workspace-monitors/workflow ()
  "(:workflow NAME :issue it): a run started on the event's agent's issue,
not waited for (agent-workflow's); :input, a workflow's own run given
them; refused, said, its outcome failed."
  (agent-workspace-test-monitors "workflow"
    (let ((file (agent-workspace-test-monitors--write
                 project "review" "(agent-workspace-monitor :when (:stuck) :do (:workflow \"review\" :issue it))"))
          (other (agent-workspace-test-monitors--write
                  project "nightly" "(agent-workspace-monitor :when (:every 1) :do (:workflow \"nightly\" :input (:kind \"quick\" :n 3)))"))
          (started nil)
          (refuse nil))
      (agent-workspace-test-monitors--agent project "linus" 'stuck "p-1")
      (agent-ui-dashboard-trust file)
      (agent-ui-dashboard-trust other)
      (cl-letf (((symbol-function 'agent-workflow-run-ticket)
                 (lambda (issues workflow _project)
                   (push (list workflow issues) started)
                   (if refuse (cons nil (list (cons (car issues) "p-1 has a run already"))) (cons (list 'run) nil))))
                ((symbol-function 'agent-workflow-run)
                 (lambda (workflow _project inputs)
                   (push (list workflow inputs) started)
                   (cons (list 'run) nil)))
                ((symbol-function 'agent-workflow-run-name) (lambda (_run) "p-1/1")))
        (agent-workspace-test-monitors--start project)
        (agent-workspace-test-monitors--run project t0)
        (should (equal started '(("review" ("p-1")))))
        (should (equal (agent-workspace-test-monitors--texts said) '("linus stuck: started p-1/1")))
        (agent-workspace-test-monitors--run project (+ t0 61))
        (should (equal (car started) '("nightly" (("kind" . "quick") ("n" . "3")))))
        (setq refuse t)
        (setf (agent-workspace-agent-state (agent-workspace-agent "linus" project)) 'desk)
        (agent-workspace-test-monitors--run project (+ t0 62))
        (setf (agent-workspace-agent-state (agent-workspace-agent "linus" project)) 'stuck)
        (agent-workspace-test-monitors--run project (+ t0 63))
        (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                       "linus stuck: failed: not started: p-1 has a run already"))))))

;; ====== PAUSED ======

(ert-deftest agent-workspace-monitors/paused ()
  "A monitor paused fires nothing, its status paused; resumed, it fires
again.  Kept in crew.json's place for it: read back as the crew opens
again (this Emacs's own forgotten)."
  (agent-workspace-test-monitors "paused"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (agent-workspace-test-monitors--start project)
      (agent-workspace-monitor-pause project "stuck-on-issue")
      (agent-workspace-test-monitors--quiet project)
      (agent-workspace-test-monitors--run project t0)
      (should-not sent)
      (should (equal (list (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status)
                           (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :paused))
                     '(paused t)))
      (should (equal (agent-workspace-test-monitors--texts said) '("paused")))
      (should-error (agent-workspace-monitor-pause project "none") :type 'user-error)
      ;; crew.json says so: read back with the crew.
      (should (string-search "\"paused\": [\n      \"stuck-on-issue\"\n    ]" (agent-workspace-crew-text project)))
      (agent-workspace-test-monitors--crew-json project)
      (agent-workspace--monitors-stop project)
      (clrhash agent-workspace--monitors-paused)
      (agent-workspace-test-monitors--start project)
      (should (eq (plist-get (agent-workspace-test-monitors--status project "stuck-on-issue") :status) 'paused))
      (agent-workspace-monitor-resume project "stuck-on-issue")
      (agent-workspace-test-monitors--quiet project)
      (should-not (string-search "monitors" (agent-workspace-crew-text project)))
      (agent-workspace-test-monitors--run project t0)
      (should (equal (mapcar #'car sent) '("linus"))))))

(ert-deftest agent-workspace-monitors/paused-all ()
  "Every monitor on paused at once: those not trusted, refused or already
paused left as they are; each paused said in the room and told once,
crew.json written once; read back as the crew opens again.  Every paused
one resumed at once, but one paused since refused.  Each gives the names
it changed; run with M-x, it says them."
  (agent-workspace-test-monitors "paused-all"
    (let ((saves 0)
          (messages nil))
      (dolist (name '("nudge" "standup" "stuck-on-issue"))
        (agent-ui-dashboard-trust (agent-workspace-test-monitors--write project name
                                                                        agent-workspace-test-monitors--stuck-on-issue)))
      (agent-workspace-test-monitors--write project "later" "(agent-workspace-monitor :when (:stalled 30) :do (:tell-user))")
      (agent-workspace-test-monitors--write project "wrong" "(agent-workspace-monitor :when (:soon))")
      (agent-workspace-test-monitors--start project)
      (agent-workspace-monitor-pause project "standup")
      (agent-workspace-test-monitors--quiet project)
      (setq said nil changes nil)
      (cl-flet ((statuses ()
                  (mapcar (lambda (name) (plist-get (agent-workspace-test-monitors--status project name) :status))
                          '("nudge" "standup" "stuck-on-issue" "later" "wrong")))
                (names (monitors) (sort (mapcar (lambda (m) (plist-get m :name)) monitors) #'string<)))
        (cl-letf* ((save (symbol-function 'agent-workspace--crew-save-soon))
                   ((symbol-function 'agent-workspace--crew-save-soon)
                    (lambda (root) (cl-incf saves) (funcall save root)))
                   ((symbol-function 'message)
                    (lambda (format &rest args) (push (apply #'format-message format args) messages))))
          (should (equal (agent-workspace-monitors-pause-all project) '("nudge" "stuck-on-issue")))
          (agent-workspace-test-monitors--quiet project)
          (should (= saves 1))
          (should (equal (statuses) '(paused paused paused untrusted refused)))
          (should (equal (agent-workspace-test-monitors--texts said) '("paused" "paused")))
          (should (equal (names changes) '("nudge" "stuck-on-issue")))
          ;; None on any more: nothing done, nothing written.
          (setq said nil)
          (should-not (agent-workspace-monitors-pause-all project))
          (should (= saves 1))
          (should-not said)
          (call-interactively #'agent-workspace-monitors-pause-all)
          (should (equal (car messages) "No monitor is on: none paused"))
          ;; crew.json says so: read back with the crew.
          (agent-workspace-test-monitors--crew-json project)
          (agent-workspace--monitors-stop project)
          (clrhash agent-workspace--monitors-paused)
          (agent-workspace-test-monitors--start project)
          (should (equal (statuses) '(paused paused paused untrusted refused)))
          ;; nudge refused meanwhile: it stays paused, the others resumed.
          (agent-workspace-test-monitors--write project "nudge" "(agent-workspace-monitor :when (:soon))")
          (agent-workspace--monitors-read project)
          (agent-workspace-test-monitors--quiet project)
          (setq said nil changes nil saves 0)
          (call-interactively #'agent-workspace-monitors-resume-all)
          (agent-workspace-test-monitors--quiet project)
          (should (equal (car messages) "Resumed 2 monitors: standup, stuck-on-issue"))
          (should (= saves 1))
          (should (equal (statuses) '(refused on on untrusted refused)))
          (should (equal (agent-workspace--monitors-paused project) '("nudge")))
          (should (equal (agent-workspace-test-monitors--texts said) '("resumed" "resumed")))
          (should (equal (names changes) '("standup" "stuck-on-issue")))
          (should-not (agent-workspace-monitors-resume-all project)))))))

(ert-deftest agent-workspace-monitors/fired-by-you ()
  "Fired by you (x in the monitors' pane): a schedule's once, its next
firing as it was; a crew event's for each agent it's on now, its tries as
they were, its own next try a cooldown later.  In the room as run by you,
in the log with :by-you.  Paused, not trusted, no agent in its event, its
crew not open: a user error saying so."
  (agent-workspace-test-monitors "by-you"
    (let ((queue (agent-workspace-test-monitors--write
                  project "queue" "(agent-workspace-monitor :when (:every 60) :do (:send \"Check the queue.\" :to \"ada\"))"))
          (stuck (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (ada (agent-workspace-test-monitors--agent project "ada" 'desk))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (should-error (agent-workspace-monitor-fire project "queue") :type 'user-error)
      (agent-workspace-test-monitors--start project)
      (should (string-match-p "doesn.t run: not trusted"
                              (cadr (should-error (agent-workspace-monitor-fire project "queue") :type 'user-error))))
      (agent-ui-dashboard-trust queue)
      (agent-ui-dashboard-trust stuck)
      (agent-workspace--monitors-read project t0)
      (agent-workspace-test-monitors--quiet project)
      ;; A schedule: once, its next firing kept.
      (let ((due (plist-get (agent-workspace-test-monitors--status project "queue") :next)))
        (should (= (agent-workspace--monitor-fire-now project (agent-workspace--monitor-get project "queue") (+ t0 60))
                   1))
        (agent-workspace-test-monitors--quiet project)
        (should (equal sent '(("ada" . "Check the queue."))))
        (should (= (plist-get (agent-workspace-test-monitors--status project "queue") :next) due)))
      (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                     "every 1h, run by you: sent ada: Check the queue."))
      ;; An event: none in it, said; linus stalled, fired on him, its own
      ;; first try a cooldown later, not at once.
      (agent-workspace-test-monitors--heard linus (- t0 (* 10 60)))
      (should (string-match-p "no agent has stalled for 20m"
                              (cadr (should-error (agent-workspace-monitor-fire project "stuck-on-issue") :type 'user-error))))
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (setq sent nil)
      (should (= (agent-workspace--monitor-fire-now project (agent-workspace--monitor-get project "stuck-on-issue") t0) 1))
      (agent-workspace-test-monitors--quiet project)
      (should (equal sent '(("linus" . "You've shown no progress for 20 minutes."))))
      (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                     "linus stalled 25m, run by you: sent linus: You've shown no progress for 20 minutes."))
      (agent-workspace-test-monitors--run project (+ t0 60))
      (should (= (length sent) 1))
      (agent-workspace-test-monitors--run project (+ t0 (* 15 60)))
      (should (= (length sent) 2))
      (should (equal (last (agent-workspace-test-monitors--texts said) 2)
                     '("linus didn't move in 15m"
                       "linus stalled 40m: sent linus: You've shown no progress for 20 minutes. (try 1 of 3)")))
      ;; In the log, each with its outcome once its cooldown is over: the
      ;; agent it was sent to didn't move.
      (agent-workspace-test-monitors--run project (+ t0 (* 16 60)))
      (should (= (length sent) 2))
      (should (equal (seq-keep (lambda (entry) (and (eq (plist-get entry :kind) 'monitor)
                                                    (list (plist-get entry :monitor) (plist-get entry :by-you)
                                                          (plist-get entry :outcome))))
                               (reverse (agent-workspace-log-entries project)))
                     '(("stuck-on-issue" t still) ("queue" t still))))
      (should (plist-get (plist-get (agent-workspace-test-monitors--status project "queue") :last) :by-you))
      ;; Paused: said.
      (agent-workspace-monitor-pause project "queue")
      (agent-workspace-test-monitors--quiet project)
      (should (string-match-p "is paused"
                              (cadr (should-error (agent-workspace-monitor-fire project "queue") :type 'user-error))))
      (ignore ada))))

;; ====== TEMPORARY ONES ======

(defun agent-workspace-test-monitors--local (project name text)
  "PROJECT's temporary monitor NAME's file, TEXT its content, written by
hand (not by `agent-workspace-monitor-add'): its path."
  (let ((file (expand-file-name (concat ".agent-shell/agent-workspace/monitors/" name ".el") project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    file))

(ert-deftest agent-workspace-monitors/temporary-made-fires-and-ends ()
  "A temporary monitor made (`agent-workspace-monitor-add'): its file in the
project's local folder, let run as it's made, said in the room.  It fires
on its event (an agent at rest), sends its text, its outcome logged at
once (no agent followed), and, made to fire once, ends: its file deleted,
said in the room and to the hook as removed.  It fires no more."
  (agent-workspace-test-monitors "temporary"
    (let ((ada (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead"))
          (barbara (agent-workspace-test-monitors--agent project "barbara" 'working "p-2"))
          (file (expand-file-name ".agent-shell/agent-workspace/monitors/wait-barbara.el" project)))
      (agent-workspace-test-monitors--start project)
      (let ((status (agent-workspace-monitor-add project "wait-barbara" :when '(:agent-rest "barbara")
                                                 :do '(:send "barbara is at rest: take her out." :to "ada")
                                                 :once t)))
        (agent-workspace-test-monitors--quiet project)
        (should (eq (plist-get status :status) 'on))
        (should (plist-get status :temporary))
        (should (equal (plist-get status :ends-text) "once"))
        (should (equal (plist-get status :when-text) "barbara at rest"))
        (should (file-exists-p file)))
      (should (equal (agent-workspace-test-monitors--texts said)
                     '("made by the shell: when barbara at rest, send to ada: barbara is at rest: take her out. (once)")))
      ;; At work: nothing.
      (agent-workspace-test-monitors--run project (+ t0 60))
      (should-not sent)
      ;; At rest: sent, what it's about under it; then it ends.
      (setf (agent-workspace-agent-state barbara) 'done)
      (agent-workspace-test-monitors--run project (+ t0 120))
      (should (equal sent (list (cons "ada" (concat "barbara is at rest: take her out.\n\n"
                                                    "Monitor wait-barbara, about barbara (builder):\n"
                                                    "- Its issue: p-2 (Issue p-2)\n- At rest: done\n- Try 1 of 1")))))
      (should (equal (cdr (agent-workspace-test-monitors--texts said))
                     '("barbara at rest (done): sent ada: barbara is at rest: take her out."
                       "ended: it fired once")))
      (should-not (file-exists-p file))
      (should-not (agent-workspace--monitor-get project "wait-barbara"))
      (should-not (agent-workspace-monitors project))
      (should (eq (plist-get (car changes) :status) 'removed))
      (should (equal (plist-get (car changes) :ended) "ended: it fired once"))
      (should (equal (agent-workspace-test-monitors--logged project) '(("wait-barbara" "barbara" 1 done))))
      ;; Ended: barbara at rest again, nothing.
      (setq sent nil)
      (setf (agent-workspace-agent-state barbara) 'working)
      (agent-workspace-test-monitors--run project (+ t0 180))
      (setf (agent-workspace-agent-state barbara) 'nap)
      (agent-workspace-test-monitors--run project (+ t0 240))
      (should-not sent)
      (ignore ada))))

(ert-deftest agent-workspace-monitors/temporary-until ()
  "A temporary monitor ending at a time fires each time its event comes
until then, then ends, said; one whose time passed while its crew wasn't
open ends as it's read, not fired."
  (agent-workspace-test-monitors "until"
    (let ((barbara (agent-workspace-test-monitors--agent project "barbara" 'desk))
          (late (agent-workspace-test-monitors--local
                 project "late" "(agent-workspace-monitor :when (:agent-rest \"barbara\") :do (:tell-user \"late\")
 :until \"2020-01-01T00:00:00+0000\")")))
      (agent-workspace-test-monitors--start project)
      (agent-workspace-monitor-add project "rest" :when '(:agent-rest "barbara") :do '(:tell-user "barbara rests")
                                   :until (+ t0 600))
      (agent-workspace-test-monitors--quiet project)
      (should (equal (plist-get (agent-workspace-test-monitors--status project "rest") :ends-text)
                     (concat "until " (agent-workspace--monitor-clock (+ t0 600)))))
      (agent-workspace-test-monitors--run project (+ t0 60))
      (should (equal told '("Monitor rest: barbara rests")))
      (should-not (file-exists-p late))
      (should (member "ended: its time is up (2020-01-01 02:00)"
                      (mapcar (lambda (text) (replace-regexp-in-string "([0-9-]+ [0-9:]+)" "(2020-01-01 02:00)" text))
                              (agent-workspace-test-monitors--texts said))))
      ;; Not once: at rest again later, told again.
      (setf (agent-workspace-agent-state barbara) 'working)
      (agent-workspace-test-monitors--run project (+ t0 120))
      (setf (agent-workspace-agent-state barbara) 'nap)
      (agent-workspace-test-monitors--run project (+ t0 180))
      (should (equal told '("Monitor rest: barbara rests" "Monitor rest: barbara rests")))
      ;; Its next look at its end; then it ends, firing nothing.
      ;; Its file says it to the second.
      (should (= (agent-workspace--monitor-next project (agent-workspace--monitor-get project "rest") (+ t0 180))
                 (float (floor (+ t0 600)))))
      (setf (agent-workspace-agent-state barbara) 'working)
      (agent-workspace-test-monitors--run project (+ t0 300))
      (setf (agent-workspace-agent-state barbara) 'desk)
      (agent-workspace-test-monitors--run project (+ t0 600))
      (should (= (length told) 2))
      (should (equal (car (last (agent-workspace-test-monitors--texts said)))
                     (format "ended: its time is up (%s)" (agent-workspace--monitor-clock (+ t0 600) (+ t0 600)))))
      (should-not (agent-workspace-monitors project)))))

(ert-deftest agent-workspace-monitors/temporary-refused ()
  "A temporary monitor only sends: else refused, saying why; its keys a
temporary one's only.  A local file without them is yours, not
temporary: anything a monitor does.  Made with a function, or a name
taken: nothing made."
  (agent-workspace-test-monitors "temporary-refused"
    (dolist (case '(("(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) t) :once t)"
                     "a temporary monitor only sends: its :do is (:send TEXT :to NAME) or (:tell-user TEXT), not a function")
                    ("(agent-workspace-monitor :when (:stuck) :do (:workflow \"review\" :issue it) :once t)"
                     "a temporary monitor only sends: its :do is (:send TEXT :to NAME) or (:tell-user TEXT), not (:workflow \"review\" :issue it)")
                    ("(agent-workspace-monitor :when (:stuck) :do (:tell-user) :until \"tomorrow\")"
                     "its :until is a time, \"2026-12-19T18:30:00+0200\", not \"tomorrow\"")
                    ("(agent-workspace-monitor :when (:stuck) :do (:tell-user) :once t :made-by \"Ada!\")"
                     "its :made-by is an agent's name, not \"Ada!\"")))
      (should (equal (plist-get (agent-workspace--monitor-read (agent-workspace-test-monitors--local project "t" (car case)))
                                :problem)
                     (cadr case))))
    (should (equal (plist-get (agent-workspace--monitor-read
                               (agent-workspace-test-monitors--write
                                project "own" "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :once t)"))
                              :problem)
                   ":once is a temporary monitor's, in .agent-shell/agent-workspace/monitors/"))
    (let ((yours (agent-workspace--monitor-read
                  (agent-workspace-test-monitors--local project "yours"
                                                        "(agent-workspace-monitor :when (:stuck) :do (lambda (_m _e) t))"))))
      (should-not (plist-get yours :problem))
      (should-not (plist-get yours :temporary))
      (should (eq (plist-get yours :origin) 'local)))
    (should (string-match-p "only sends"
                            (cadr (should-error (agent-workspace-monitor-add project "f" :when '(:stuck)
                                                                             :do '(lambda (_m _e) t) :once t)
                                                :type 'user-error))))
    (should-not (file-exists-p (expand-file-name ".agent-shell/agent-workspace/monitors/f.el" project)))
    (should (equal (cadr (should-error (agent-workspace-monitor-add project "own" :when '(:stuck) :do '(:tell-user)
                                                                    :once t)
                                       :type 'user-error))
                   "There's a monitor own already"))
    (should-error (agent-workspace-monitor-add project "Bad Name" :when '(:stuck) :do '(:tell-user) :once t)
                  :type 'user-error)))

(ert-deftest agent-workspace-monitors/temporary-by-hand-waits-for-trust ()
  "A temporary monitor's file written by hand, not by the command, isn't
trusted: it waits for yours, as the project's own do.  One named as one
of the project's own is left out."
  (agent-workspace-test-monitors "by-hand"
    (agent-workspace-test-monitors--local
     project "hand" "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :once t :made-by \"ada\")")
    (agent-workspace-test-monitors--write project "same" "(agent-workspace-monitor :when (:stuck) :do (:tell-user))")
    (agent-workspace-test-monitors--local project "same" "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :once t)")
    (agent-workspace-test-monitors--start project)
    (should (equal (mapcar (lambda (monitor) (list (plist-get monitor :name) (plist-get monitor :temporary)
                                                   (plist-get monitor :status)))
                           (agent-workspace-monitors project))
                   '(("same" nil untrusted) ("hand" t untrusted))))))

(ert-deftest agent-workspace-monitors/temporary-sends-as-its-maker ()
  "A temporary monitor an agent made sends to another agent as that agent's
message (the crew's talk switch applying: waiting for your OK, said so),
and to the agent itself as the room does."
  (agent-workspace-test-monitors "maker"
    (let ((ada (agent-workspace-test-monitors--agent project "ada" 'working))
          (ken (agent-workspace-test-monitors--agent project "ken" 'working))
          (messages nil))
      (agent-workspace-test-monitors--start project)
      (cl-letf (((symbol-function 'agent-workspace-message-send)
                 (lambda (sender to text &rest _)
                   (push (list (agent-workspace-agent-name sender) to text) messages)
                   (list :state "waiting"))))
        (agent-workspace-monitor-add project "to-ken" :when '(:agent-rest "ada") :do '(:send "Your turn." :to "ken")
                                     :once t :made-by "ada")
        (agent-workspace-monitor-add project "to-me" :when '(:agent-rest "ken") :do '(:send "ken rests." :to "ada")
                                     :once t :made-by "ada")
        (agent-workspace-test-monitors--quiet project)
        (setf (agent-workspace-agent-state ada) 'desk)
        (setf (agent-workspace-agent-state ken) 'desk)
        (agent-workspace-test-monitors--run project (+ t0 60))
        (should (equal messages
                       (list (list "ada" "ken" (concat "Your turn.\n\nMonitor to-ken, about ada (builder):\n"
                                                       "- It holds no issue\n- At rest: at the desk\n- Try 1 of 1")))))
        (should (equal sent (list (cons "ada" (concat "ken rests.\n\nMonitor to-me, about ken (builder):\n"
                                                      "- It holds no issue\n- At rest: at the desk\n- Try 1 of 1")))))
        (should (member "ada at rest (at the desk): ada's message to ken waits for your OK: Your turn."
                        (agent-workspace-test-monitors--texts said)))
        (should (member "ken at rest (at the desk): sent ada: ken rests."
                        (agent-workspace-test-monitors--texts said)))))))

(ert-deftest agent-workspace-monitors/a-message-whole-in-its-firing ()
  "A message a monitor sent, as the room sends it, as its maker's message
or to its maker itself: its firing in the crew's log with who it went to
and the message whole, every line (:did-whole), without what its event
is about; its :did, the room's line and the monitor's :do-text
(`agent-workspace-monitors') its first line cut to 50 characters.  A
short message's firing: its :did alone."
  (agent-workspace-test-monitors "whole"
    (let ((ada (agent-workspace-test-monitors--agent project "ada" 'working))
          (ken (agent-workspace-test-monitors--agent project "ken" 'working))
          (long (concat "Monitor nudge: an agent has stalled (below). Check it, then nudge it or stop its hung "
                        "command.\nTell the user what you found and what you did."))
          (short "Monitor nudge: an agent has stalled (below). Chec…"))
      (agent-workspace-test-monitors--start project)
      (cl-letf (((symbol-function 'agent-workspace-message-send)
                 (lambda (&rest _) (list :state "delivered"))))
        (agent-workspace-monitor-add project "room" :when '(:agent-rest "ada") :do `(:send ,long :to "ken") :once t)
        (agent-workspace-monitor-add project "as-ada" :when '(:agent-rest "ada") :do `(:send ,long :to "ken")
                                     :once t :made-by "ada")
        (agent-workspace-monitor-add project "to-ada" :when '(:agent-rest "ken") :do `(:send ,long :to "ada")
                                     :once t :made-by "ada")
        (agent-workspace-monitor-add project "brief" :when '(:agent-rest "ken") :do '(:send "Short." :to "ada")
                                     :once t)
        (agent-workspace-test-monitors--quiet project)
        (should (equal (plist-get (agent-workspace-test-monitors--status project "room") :do-text)
                       (concat "send to ken: " short)))
        (setf (agent-workspace-agent-state ada) 'desk)
        (setf (agent-workspace-agent-state ken) 'desk)
        (agent-workspace-test-monitors--run project (+ t0 60))
        (let ((logged (lambda (name)
                        (let ((entry (seq-find (lambda (entry) (equal (plist-get entry :monitor) name))
                                               (agent-workspace-log-entries project))))
                          (list (plist-get entry :did) (plist-get entry :did-whole))))))
          (should (equal (funcall logged "room") (list (concat "sent ken: " short) (concat "sent ken: " long))))
          (should (equal (funcall logged "as-ada")
                         (list (concat "ada's message to ken: " short) (concat "ada's message to ken: " long))))
          (should (equal (funcall logged "to-ada") (list (concat "sent ada: " short) (concat "sent ada: " long))))
          (should (equal (funcall logged "brief") '("sent ada: Short." nil))))
        (should (equal (sort (seq-filter (lambda (text) (string-match-p " at rest (at the desk): " text))
                                         (agent-workspace-test-monitors--texts said))
                             #'string<)
                       (list (concat "ada at rest (at the desk): ada's message to ken: " short)
                             (concat "ada at rest (at the desk): sent ken: " short)
                             (concat "ken at rest (at the desk): sent ada: " short)
                             "ken at rest (at the desk): sent ada: Short.")))))))

(ert-deftest agent-workspace-monitors/issue-closed-and-a-check ()
  "(:issue-closed ID): bd show ID --json run in the project's root, not
waited for, each minute; fired once it says the issue is closed.
\(:check COMMAND :every MINUTES): COMMAND run each MINUTES, fired once it
exits 0.  Neither is an agent's event: :send needs :to."
  (agent-workspace-test-monitors "checks"
    (let ((ada (agent-workspace-test-monitors--agent project "ada" 'working))
          (runs nil))
      (cl-letf (((symbol-function 'agent-workspace--monitor-process)
                 (lambda (root name command _timeout done)
                   (push (list root name command done) runs)
                   nil)))
        (agent-workspace-test-monitors--start project)
        (should (string-match-p "an issue closed is no agent's event"
                                (cadr (should-error (agent-workspace-monitor-add
                                                     project "x" :when '(:issue-closed "p-9")
                                                     :do '(:send "Closed.") :once t)
                                                    :type 'user-error))))
        (agent-workspace-monitor-add project "closed" :when '(:issue-closed "p-9")
                                     :do '(:send "p-9 is closed." :to "ada") :once t)
        (agent-workspace-monitor-add project "built" :when '(:check "test -f built" :every 2)
                                     :do '(:send "It's built." :to "ada") :once t)
        (agent-workspace-test-monitors--quiet project)
        (should (equal (plist-get (agent-workspace-test-monitors--status project "built") :when-text)
                       "check every 2m: test -f built"))
        (agent-workspace-test-monitors--run project (+ t0 1))
        (should (equal (mapcar (lambda (run) (list (nth 0 run) (nth 1 run) (nth 2 run))) (reverse runs))
                       (list (list project "built" "test -f built")
                             (list project "closed" '("bd" "show" "p-9" "--json" "--readonly")))))
        ;; Open, and failing: nothing fired, nothing run again before its time.
        (funcall (nth 3 (car runs)) 0 "[{\"id\": \"p-9\", \"status\": \"open\"}]" "")
        (funcall (nth 3 (cadr runs)) 1 "" "")
        (agent-workspace-test-monitors--quiet project)
        (agent-workspace-test-monitors--run project (+ t0 2))
        (should-not sent)
        (should (= (length runs) 2))
        ;; Closed, and passing, on their next runs: fired, each once.
        (setq runs nil)
        (agent-workspace-test-monitors--run project (+ t0 (* 3 60)))
        (should (= (length runs) 2))
        (dolist (run runs)
          (funcall (nth 3 run) 0 (if (equal (nth 1 run) "closed") "[{\"id\": \"p-9\", \"status\": \"closed\"}]" "") ""))
        (agent-workspace-test-monitors--quiet project)
        (agent-workspace-test-monitors--run project (+ t0 (* 3 60) 1))
        (should (equal (sort (mapcar #'cdr sent) #'string<) '("It's built." "p-9 is closed.")))
        (should (member "p-9 closed: sent ada: p-9 is closed." (agent-workspace-test-monitors--texts said)))
        (should (member "its check passed: test -f built: sent ada: It's built."
                        (agent-workspace-test-monitors--texts said)))
        (should-not (agent-workspace-monitors project))
        (ignore ada)))))

(ert-deftest agent-workspace-monitors/temporary-removed ()
  "A temporary monitor removed before it ends: its file deleted, said with
who removed it.  The project's own aren't removed so; none, said."
  (agent-workspace-test-monitors "removed"
    (agent-workspace-test-monitors--start project)
    (agent-workspace-monitor-add project "wait" :when '(:stuck) :do '(:tell-user) :once t :made-by "ada")
    (agent-workspace-test-monitors--quiet project)
    (agent-workspace-monitor-remove project "wait" "max")
    (should-not (file-exists-p (expand-file-name ".agent-shell/agent-workspace/monitors/wait.el" project)))
    (should-not (agent-workspace-monitors project))
    (should (equal (car (last (agent-workspace-test-monitors--texts said))) "removed by max"))
    (agent-workspace-test-monitors--write project "own" "(agent-workspace-monitor :when (:stuck) :do (:tell-user))")
    (should (string-match-p "is the project's"
                            (cadr (should-error (agent-workspace-monitor-remove project "own") :type 'user-error))))
    (should (file-exists-p (expand-file-name ".agent-workspace/monitors/own.el" project)))
    (should (equal (cadr (should-error (agent-workspace-monitor-remove project "none") :type 'user-error))
                   "No temporary monitor none"))))

;; ====== STARTERS AND THE FILES THAT CHANGE THEM ======

(defconst agent-workspace-test-monitors--nudge
  "(agent-workspace-monitor :version 1 :when (:stalled 20) :do (:send \"Say why.\") :tries 3 :cooldown 15
 :then (:tell-user))"
  "A starter of the tests' own: a stalled agent nudged.")

(defun agent-workspace-test-monitors--starters (name &rest files)
  "A folder of starter monitors, the test NAME's: FILES, (NAME . TEXT) each.
Its path, made anew."
  (let ((dir (file-name-as-directory (agent-workspace-test-tmp-file (format "awm-starters/%s/" name)))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (pcase-dolist (`(,file . ,text) files)
      (with-temp-file (expand-file-name (concat file ".eld") dir) (insert text)))
    dir))

(ert-deftest agent-workspace-monitors/the-starters ()
  "The starters as they ship, every crew's with no file of their names:
stuck-on-issue, reporting a stalled agent to the lead, 3 tries, then you
told; idle-too-long, the lead and the scribe started again, fresh, after
10 minutes at rest; stuck-on-leftover, a looping agent waiting 5
minutes on its leftover work asked to stop it unless it's still needed
(its whole message), 3 tries 10 minutes apart, then you told.  Data, no
function.  On without your trust (the package's own), from the starter;
its crew not open, the same.  Each file says why it's there, and how a
project turns it off."
  (agent-workspace-test-monitors "starters"
    (let ((agent-workspace-starter-monitors-directory agent-workspace-test-starter-monitors))
      (should (equal (mapcar #'file-name-base (directory-files agent-workspace-starter-monitors-directory nil "\\.eld\\'"))
                     '("idle-too-long" "stuck-on-issue" "stuck-on-leftover")))
      (should (equal (mapcar (lambda (monitor) (list (plist-get monitor :name) (plist-get monitor :status)))
                             (agent-workspace-monitors project))
                     '(("idle-too-long" on) ("stuck-on-issue" on) ("stuck-on-leftover" on))))
      (agent-workspace-test-monitors--start project)
      (let ((stuck (agent-workspace-test-monitors--status project "stuck-on-issue"))
            (restart (agent-workspace-test-monitors--status project "idle-too-long"))
            (leftover (agent-workspace-test-monitors--status project "stuck-on-leftover")))
        (dolist (status (list stuck restart leftover))
          (should (equal (list (plist-get status :status) (plist-get status :trusted) (plist-get status :origin)
                               (plist-get status :origin-text) (plist-get status :warnings))
                         '(on t starter "starter" nil)))
          (should (keywordp (car (plist-get status :do)))))
        (should (equal (list (plist-get stuck :when) (plist-get stuck :tries) (plist-get stuck :cooldown)
                             (plist-get stuck :then) (plist-get (cddr (plist-get stuck :do)) :to))
                       '((:stalled 20) 3 15 (:tell-user) "#lead")))
        (should (string-prefix-p "Monitor stuck-on-issue: an agent has stalled (below)." (cadr (plist-get stuck :do))))
        (should (equal (list (plist-get restart :when) (plist-get restart :do))
                       '((:idle 10 :agents ("#lead" "#scribe")) (:restart))))
        (should (equal (list (plist-get leftover :when) (car (plist-get leftover :do)) (cddr (plist-get leftover :do))
                             (plist-get leftover :tries) (plist-get leftover :cooldown) (plist-get leftover :then))
                       '((:leftover 5) :send nil 3 10 (:tell-user))))
        (should (equal (cadr (plist-get leftover :do))
                       "Monitor stuck-on-leftover: your turn is over, but you left something running in the background, and you're given no other issue until it ends. Stop it unless it's still needed, and say which.")))
      (should-not (agent-workspace-test-monitors--texts said))
      (dolist (file (directory-files agent-workspace-starter-monitors-directory t "\\.eld\\'"))
        (with-temp-buffer
          (insert-file-contents file)
          (should (> (how-many "^;; [A-Za-z(]" (point-min) (point-max)) 8))
          (should (search-forward "(agent-workspace-monitor :version 1 :off t)" nil t)))))))

(ert-deftest agent-workspace-monitors/a-starter-replaced ()
  "A project's file of a starter's name replaces it whole, and waits for
your trust; your local one replaces the project's.  Each says where it
comes from and what it replaced: one monitor of the name."
  (agent-workspace-test-monitors "replaced"
    (let ((agent-workspace-starter-monitors-directory
           (agent-workspace-test-monitors--starters "replaced" (cons "nudge" agent-workspace-test-monitors--nudge)))
          (own (agent-workspace-test-monitors--write
                project "nudge" "(agent-workspace-monitor :when (:stuck) :do (:tell-user))")))
      (agent-workspace-test-monitors--start project)
      (let ((status (agent-workspace-test-monitors--status project "nudge")))
        (should (equal (list (plist-get status :status) (plist-get status :origin) (plist-get status :origin-text)
                             (plist-get status :when) (plist-get status :tries) (plist-get status :then)
                             (plist-get status :file))
                       (list 'untrusted 'project "starter, replaced by project" '(:stuck) 1 nil own)))
        (should (equal (mapcar (lambda (layer) (plist-get layer :how)) (plist-get status :layers)) '(nil replaces))))
      (agent-ui-dashboard-trust own)
      (agent-workspace--monitors-read project)
      (should (eq (plist-get (agent-workspace-test-monitors--status project "nudge") :status) 'on))
      (let ((local (agent-workspace-test-monitors--local
                    project "nudge" "(agent-workspace-monitor :when (:hand 5) :do (:tell-user))")))
        (agent-workspace--monitors-read project)
        (let ((status (agent-workspace-test-monitors--status project "nudge")))
          (should (equal (list (plist-get status :status) (plist-get status :origin) (plist-get status :origin-text)
                               (plist-get status :when) (plist-get status :temporary))
                         (list 'untrusted 'local "starter, replaced by project, replaced by local" '(:hand 5) nil))))
        (agent-ui-dashboard-trust local)
        (agent-workspace--monitors-read project)
        (should (eq (plist-get (agent-workspace-test-monitors--status project "nudge") :status) 'on))
        (should (equal (mapcar (lambda (monitor) (plist-get monitor :name)) (agent-workspace-monitors project))
                       '("nudge")))))))

(ert-deftest agent-workspace-monitors/a-starter-extended ()
  "A file with :extends t changes only the keys it gives, the rest the
starter's, its later changes too.  It waits for your trust (asked, its
file let run, the starter's never asked).  With nothing before it,
refused."
  (agent-workspace-test-monitors "extended"
    (let* ((starters (agent-workspace-test-monitors--starters "extended" (cons "nudge" agent-workspace-test-monitors--nudge)))
           (agent-workspace-starter-monitors-directory starters)
           (own (agent-workspace-test-monitors--write
                 project "nudge" "(agent-workspace-monitor :version 1 :extends t :when (:stalled 30))")))
      (agent-workspace-test-monitors--start project)
      (let ((status (agent-workspace-test-monitors--status project "nudge")))
        (should (equal (list (plist-get status :status) (plist-get status :origin) (plist-get status :origin-text)
                             (plist-get status :when) (plist-get status :do) (plist-get status :tries)
                             (plist-get status :then))
                       '(untrusted project "starter, :when changed by project" (:stalled 30) (:send "Say why.") 3
                                   (:tell-user))))
        (should (equal (mapcar (lambda (layer) (list (plist-get layer :how) (plist-get layer :keys)))
                               (plist-get status :layers))
                       '((nil nil) (extends (:when))))))
      (let ((asked nil))
        (cl-letf (((symbol-function 'read-multiple-choice)
                   (lambda (prompt &rest _) (push prompt asked) '(?y "run it"))))
          (agent-workspace-trust-monitor project "nudge"))
        (should (string-match-p (concat "runs code from " (regexp-quote (abbreviate-file-name own)) ", as Emacs")
                                (car asked))))
      (should (agent-ui-dashboard-trusted-p own))
      (should (eq (plist-get (agent-workspace-test-monitors--status project "nudge") :status) 'on))
      ;; The starter changed (the package updated): what it didn't change follows.
      (with-temp-file (expand-file-name "nudge.eld" starters)
        (insert (string-replace "Say why." "Say why, now." agent-workspace-test-monitors--nudge)))
      (agent-workspace--monitors-read project)
      (let ((status (agent-workspace-test-monitors--status project "nudge")))
        (should (equal (list (plist-get status :status) (plist-get status :when) (plist-get status :do))
                       '(on (:stalled 30) (:send "Say why, now.")))))
      ;; A stalled agent: the starter's text, at 30 minutes, not 20.
      (let ((linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
        (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
        (agent-workspace-test-monitors--run project t0)
        (should-not sent)
        (agent-workspace-test-monitors--run project (+ t0 (* 6 60)))
        (should (equal sent '(("linus" . "Say why, now.")))))
      (agent-workspace-test-monitors--write project "alone" "(agent-workspace-monitor :version 1 :extends t :tries 2)")
      (agent-workspace--monitors-read project)
      (should (equal (plist-get (agent-workspace-test-monitors--status project "alone") :why)
                     "its :extends t changes nothing: there's no monitor alone before it"))
      ;; A file before the last that's wrong: said with where it is.
      (with-temp-file (expand-file-name "nudge.eld" starters)
        (insert "(agent-workspace-monitor :when (:stuck) :do (:tell-user) :every 5)"))
      (agent-workspace--monitors-read project)
      (should (string-prefix-p "the starter: agent-workspace-monitor has :every: it has"
                               (plist-get (agent-workspace-test-monitors--status project "nudge") :why))))))

(ert-deftest agent-workspace-monitors/a-starter-turned-off ()
  "A file with :off t turns the monitor off: the project's for everyone,
your local one for you alone.  Its status off, saying which file; it
fires nothing, not even by hand, asks no trust and says nothing in the
room.  A file after it replacing it: on again.  :off t with anything
else, or with nothing before it: refused."
  (agent-workspace-test-monitors "off"
    (let ((agent-workspace-starter-monitors-directory
           (agent-workspace-test-monitors--starters "off" (cons "nudge" agent-workspace-test-monitors--nudge)))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1"))
          (off "(agent-workspace-monitor :version 1 :off t)"))
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (let ((own (agent-workspace-test-monitors--write project "nudge" off)))
        (agent-workspace-test-monitors--start project)
        (agent-workspace-test-monitors--run project t0)
        (should-not sent)
        (let ((status (agent-workspace-test-monitors--status project "nudge")))
          (should (equal (list (plist-get status :status) (plist-get status :why) (plist-get status :off)
                               (plist-get status :origin-text) (plist-get status :trusted) (plist-get status :when))
                         (list 'off "turned off by .agent-workspace/monitors/nudge.el" own
                               "starter, turned off by project" t '(:stalled 20)))))
        (should (equal (cadr (should-error (agent-workspace-monitor-fire project "nudge") :type 'user-error))
                       "Monitor nudge is off: turned off by .agent-workspace/monitors/nudge.el"))
        (should-not (agent-workspace-test-monitors--texts said))
        (delete-file own))
      (agent-workspace-test-monitors--local project "nudge" off)
      (agent-workspace--monitors-read project)
      (should (equal (plist-get (agent-workspace-test-monitors--status project "nudge") :why)
                     "turned off by .agent-shell/agent-workspace/monitors/nudge.el"))
      ;; The project's off, your local one replacing it: on again, yours.
      (agent-workspace-test-monitors--write project "nudge" off)
      (agent-ui-dashboard-trust (agent-workspace-test-monitors--local
                                 project "nudge" "(agent-workspace-monitor :when (:stalled 20) :do (:send \"Mine.\"))"))
      (agent-workspace--monitors-read project)
      (should (equal (plist-get (agent-workspace-test-monitors--status project "nudge") :origin-text)
                     "starter, turned off by project, replaced by local"))
      (agent-workspace-test-monitors--run project (+ t0 60))
      (should (equal sent '(("linus" . "Mine."))))
      (cl-flet ((problem (text)
                  (plist-get (agent-workspace--monitor-read (agent-workspace-test-monitors--write project "m" text))
                             :problem)))
        (should (equal (problem "(agent-workspace-monitor :off t :when (:stuck))")
                       "an :off t file turns its monitor off and has nothing else, not :when"))
        (should (equal (problem "(agent-workspace-monitor :off yes)") "its :off is t or nil, not yes"))
        (should (equal (problem "(agent-workspace-monitor :version 1 :off t)")
                       "its :off t turns off nothing: there's no monitor m before it"))))))

(ert-deftest agent-workspace-monitors/to-a-role-the-crew-lacks ()
  "stuck-on-issue, as it ships, reports a stalled agent to the crew's lead;
with no lead in the crew, you're told instead, once while it lasts: no
more tries, nor its :then.  A lead in the crew, the report goes to it."
  (agent-workspace-test-monitors "no-lead"
    (let ((agent-workspace-starter-monitors-directory agent-workspace-test-starter-monitors)
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (agent-workspace-test-monitors--start project)
      (dolist (minutes '(0 15 30 45 60))
        (agent-workspace-test-monitors--run project (+ t0 (* 60 minutes))))
      (should-not sent)
      (should (equal told '("Monitor stuck-on-issue: linus stalled 25m (no lead in the crew to send it to)")))
      (should (equal (agent-workspace-test-monitors--logged project) '(("stuck-on-issue" "linus" 1 told))))
      (should (equal (agent-workspace-test-monitors--texts said)
                     '("linus stalled 25m: no lead in the crew: told you (try 1 of 3)")))
      (agent-workspace-test-monitors--agent project "ada" 'desk nil "lead")
      (agent-workspace-test-monitors--heard linus (+ t0 (* 61 60)))
      (agent-workspace-test-monitors--run project (+ t0 (* 62 60)))
      (agent-workspace-test-monitors--run project (+ t0 (* 82 60)))
      (should (equal (mapcar #'car sent) '("ada")))
      (should (string-prefix-p "Monitor stuck-on-issue: an agent has stalled (below)." (cdar sent)))
      (should (string-match-p "\n\nMonitor stuck-on-issue, about linus (builder):\n- Its issue: p-1" (cdar sent))))))

(ert-deftest agent-workspace-monitors/a-starter-s-name-taken ()
  "A temporary monitor can't take a starter's name.  A starter, or your
own local monitor, isn't removed as a temporary one is: each says how."
  (agent-workspace-test-monitors "names"
    (let ((agent-workspace-starter-monitors-directory
           (agent-workspace-test-monitors--starters "names" (cons "nudge" agent-workspace-test-monitors--nudge))))
      (should (equal (cadr (should-error (agent-workspace-monitor-add project "nudge" :when '(:stuck)
                                                                      :do '(:tell-user) :once t)
                                         :type 'user-error))
                     "There's a monitor nudge already"))
      (should (string-match-p "is a starter: a file of its name, (agent-workspace-monitor :version 1 :off t), turns it off"
                              (cadr (should-error (agent-workspace-monitor-remove project "nudge") :type 'user-error))))
      (agent-workspace-test-monitors--local project "mine" "(agent-workspace-monitor :when (:stuck) :do (:tell-user))")
      (should (string-match-p "is yours, in .agent-shell/agent-workspace/monitors/"
                              (cadr (should-error (agent-workspace-monitor-remove project "mine") :type 'user-error))))
      (should (file-exists-p (expand-file-name ".agent-shell/agent-workspace/monitors/mine.el" project))))))

;; ====== ITS STATUS ======

(ert-deftest agent-workspace-monitors/statuses-and-the-hook ()
  "`agent-workspace-monitors': each monitor's status, in words too; with no
crew open, as their files are now.  `agent-workspace-monitor-functions':
called as one is read, changes, fires, its outcome known, removed."
  (agent-workspace-test-monitors "statuses"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue)))
      (agent-workspace-test-monitors--write project "wrong" "(agent-workspace-monitor :when (:soon))")
      (agent-ui-dashboard-trust file)
      (let ((status (agent-workspace-test-monitors--status project "stuck-on-issue")))
        (should (equal (list (plist-get status :status) (plist-get status :when-text) (plist-get status :do-text)
                             (plist-get status :trusted) (plist-get status :paused) (plist-get status :last))
                       '(on "stalled 20m" "send: You've shown no progress for 20 minutes." t nil nil))))
      (should (eq (plist-get (agent-workspace-test-monitors--status project "wrong") :status) 'refused))
      (should-not changes)
      (let ((linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
        (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
        (agent-workspace-test-monitors--start project)
        (should (equal (sort (mapcar (lambda (m) (format "%s %s" (plist-get m :name) (plist-get m :status))) changes)
                             #'string<)
                       '("stuck-on-issue on" "wrong refused")))
        (setq changes nil)
        (agent-workspace-test-monitors--run project t0)
        (should (equal (mapcar (lambda (m) (plist-get m :name)) changes) '("stuck-on-issue")))
        (setq changes nil)
        (agent-workspace-test-monitors--run project (+ t0 (* 15 60)))
        (should (eq (plist-get (plist-get (car (last changes)) :last) :outcome) 'still))
        (setq changes nil)
        (delete-file file)
        (agent-workspace--monitors-changed project)
        (should (agent-workspace-test-wait-for (lambda () changes) 3))
        (should (equal (mapcar (lambda (m) (list (plist-get m :name) (plist-get m :status))) changes)
                       '(("stuck-on-issue" removed))))))))

(ert-deftest agent-workspace-monitors/last-firing-once-the-log-is-read ()
  "Its crew opening again, its log longer than a slice: its monitors read
while the log is read only in part, their last firings none or older.
Once it's read, each one's newest firing there, said to
`agent-workspace-monitor-functions'."
  (agent-workspace-test-monitors "log-read"
    (let ((agent-workspace--log-slice 2)
          (firing (lambda (name ago outcome)
                    (list :time (round (- t0 ago)) :kind 'monitor :monitor name :fired (round (- t0 ago 60))
                          :agent "linus" :event 'stalled :try 1 :did "sent linus: You've shown no progress."
                          :outcome outcome)))
          (last (lambda (name)
                  (let ((last (plist-get (agent-workspace-test-monitors--status project name) :last)))
                    (list (plist-get last :time) (plist-get last :outcome))))))
      (dolist (name '("stuck-on-issue" "nudge"))
        (agent-ui-dashboard-trust
         (agent-workspace-test-monitors--write project name agent-workspace-test-monitors--stuck-on-issue)))
      (let ((file (agent-workspace--log-file project)))
        (make-directory (file-name-directory file) t)
        (with-temp-file file
          (dolist (entry (list (list :time (round (- t0 7200)) :kind 'open)
                               (funcall firing "stuck-on-issue" 7000 'still)
                               (list :time (round (- t0 6000)) :kind 'close)
                               (list :time (round (- t0 3600)) :kind 'open)
                               (funcall firing "stuck-on-issue" 3000 'moved)
                               (funcall firing "nudge" 2000 'moved)))
            (insert (agent-workspace--log-line entry) "\n"))))
      (agent-workspace-test-monitors--start project)
      (should (agent-workspace--log-reading-p project))
      (should (equal (funcall last "stuck-on-issue") (list (round (- t0 7060)) 'still)))
      (should (equal (funcall last "nudge") '(nil nil)))
      (setq changes nil)
      (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--log-reading-p project)))))
      (should (equal (funcall last "stuck-on-issue") (list (round (- t0 3060)) 'moved)))
      (should (equal (funcall last "nudge") (list (round (- t0 2060)) 'moved)))
      (should (equal (sort (mapcar (lambda (monitor) (plist-get monitor :name)) changes) #'string<)
                     '("nudge" "stuck-on-issue"))))))

(ert-deftest agent-workspace-monitors/stopped-with-its-crew ()
  "The crew closing: its monitors stopped, an outcome not known yet written
as unknown."
  (agent-workspace-test-monitors "stopped"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (linus (agent-workspace-test-monitors--agent project "linus" 'working "p-1")))
      (agent-ui-dashboard-trust file)
      (agent-workspace-test-monitors--heard linus (- t0 (* 25 60)))
      (agent-workspace-test-monitors--start project)
      (agent-workspace-test-monitors--run project t0)
      (agent-workspace--monitors-closing-h project)
      (should-not (agent-workspace--monitors-state project))
      (should (equal (agent-workspace-test-monitors--logged project) '(("stuck-on-issue" "linus" 1 unknown)))))))

;; ====== ITS FILES WATCHED ======

(ert-deftest agent-workspace-monitors/a-watch-s-descriptor-reused ()
  "Two crews' files replaced, their watches ended: one's new watch given the
other's old descriptor, the other still watches its own file."
  (agent-workspace-test-monitors "reused"
    (agent-workspace-test-with-watches
      (let* ((other (agent-workspace-test-monitors--project "reused-2"))
             (files (mapcar (lambda (crew)
                              (agent-workspace-test-monitors--write crew "stuck-on-issue"
                                                                    agent-workspace-test-monitors--stuck-on-issue))
                            (list project other))))
        (unwind-protect
            (progn
              (mapc #'agent-workspace-test-monitors--start (list project other))
              (let ((ended (seq-mapcat (lambda (file) (agent-workspace-test-watches live file)) files)))
                (should (= (length ended) 2))
                (setq live (seq-difference live ended))
                (agent-workspace-test-watches-tell ended 'deleted 'stopped))
              ;; The other first: it's given the first one's descriptor.
              (dolist (crew (list other project))
                (agent-workspace-test-monitors--quiet crew)
                (agent-workspace--monitors-read crew))
              (dolist (file files)
                (should (= (length (agent-workspace-test-watches live file)) 1))))
          (agent-workspace--monitors-stop other))
        (agent-workspace--monitors-stop project)
        (should-not live)))))

(ert-deftest agent-workspace-monitors/starters-watched ()
  "Two crews open: a starter added, edited, removed is in both without a
reload, seen by their watches; one crew closed, its watches gone, the
other's kept."
  (agent-workspace-test-monitors "starters-watched"
    (agent-workspace-test-with-watches
      (let* ((starters (file-truename (agent-workspace-test-monitors--starters
                                       "watched" (cons "stuck-on-issue" agent-workspace-test-monitors--nudge))))
             (folder (directory-file-name starters))
             (agent-workspace-starter-monitors-directory starters)
             (added (expand-file-name "nudge.eld" starters))
             (other (agent-workspace-test-monitors--project "starters-watched-2"))
             (crews (list project other))
             (all (lambda (key value)
                    (seq-every-p (lambda (crew)
                                   (equal (plist-get (seq-find (lambda (m) (equal (plist-get m :name) "nudge"))
                                                               (plist-get (agent-workspace--monitors-state crew)
                                                                          :monitors))
                                                     key)
                                          value))
                                 crews)))
             (write (lambda (minutes)
                      (with-temp-file added
                        (insert (format "(agent-workspace-monitor :version 1 :when (:stalled %d) :do (:send \"Why?\"))"
                                        minutes))))))
        (unwind-protect
            (progn
              (mapc #'agent-workspace-test-monitors--start crews)
              (should (funcall all :name nil))
              (funcall write 30)
              (should (= (agent-workspace-test-watches-tell
                          (agent-workspace-test-watches live folder) 'changed)
                         2))
              (should (agent-workspace-test-wait-for (lambda () (funcall all :when '(:stalled 30))) 3))
              ;; Edited: seen by the watch on the file, made as it came in.
              (funcall write 40)
              (should (= (agent-workspace-test-watches-tell
                          (agent-workspace-test-watches live added) 'changed)
                         2))
              (should (agent-workspace-test-wait-for (lambda () (funcall all :when '(:stalled 40))) 3))
              (delete-file added)
              (should (= (agent-workspace-test-watches-tell
                          (agent-workspace-test-watches live folder) 'changed)
                         2))
              (should (agent-workspace-test-wait-for (lambda () (funcall all :name nil)) 3))
              (should-not (agent-workspace-test-watches live added))
              (agent-workspace--monitors-closing-h other)
              (should (= (length (agent-workspace-test-watches live folder)) 1))
              (agent-workspace--monitors-closing-h project)
              (should-not live))
          (agent-workspace--monitors-stop other))))))

(ert-deftest agent-workspace-monitors/starters-links-watched ()
  "Starters installed as links: each watched at its target, where an edit is
seen; its target gone, the starter gone, nothing failing."
  (agent-workspace-test-monitors "starters-links"
    (agent-workspace-test-with-watches
      (let* ((real (file-truename (agent-workspace-test-monitors--starters
                                   "links-real" (cons "stuck-on-issue" agent-workspace-test-monitors--nudge))))
             (target (expand-file-name "stuck-on-issue.eld" real))
             (agent-workspace-starter-monitors-directory (agent-workspace-test-monitors--starters "links")))
        (make-symbolic-link target (expand-file-name "stuck-on-issue.eld" agent-workspace-starter-monitors-directory))
        (agent-workspace-test-monitors--start project)
        (should (agent-workspace-test-monitors--status project "stuck-on-issue"))
        (delete-file target)
        (should (= (agent-workspace-test-watches-tell
                    (agent-workspace-test-watches live target) 'changed)
                   1))
        (should (agent-workspace-test-wait-for
                 (lambda () (not (agent-workspace-test-monitors--status project "stuck-on-issue"))) 3))
        (should-not (agent-workspace-test-watches live target))))))

(ert-deftest agent-workspace-monitors/starters-folder-made-again ()
  "The package's folder deleted, its starters' in it, and made again later, a
folder at a time, as a package manager rebuilds it: an open crew keeps its
starters meanwhile, none told as removed, then reads and watches the new
ones.  One paused stays paused.  A file then removed, its folder still
there, its monitor is gone."
  (agent-workspace-test-monitors "starters-rebuilt"
    (agent-workspace-test-with-watches
      (let* ((build (directory-file-name (file-truename (agent-workspace-test-monitors--starters "rebuilt"))))
             (package (expand-file-name "package" build))
             (folder (expand-file-name "starters/monitors" package))
             (agent-workspace-starter-monitors-directory (file-name-as-directory folder))
             (file (lambda (name) (expand-file-name (concat name ".eld") folder)))
             (fill (lambda (minutes)
                     (dolist (name '("nudge" "stuck-on-issue"))
                       (with-temp-file (funcall file name)
                         (insert (format "(agent-workspace-monitor :version 1 :when (:stalled %d) :do (:send \"Why?\"))"
                                         minutes))))))
             (shown (lambda ()
                      (mapcar (lambda (m) (list (plist-get m :name) (plist-get m :status) (plist-get m :when)))
                              (agent-workspace-monitors project))))
             ;; What a folder deleted or changed does: its watches end or are told.
             (end (lambda ()
                    (let ((ended (seq-remove (lambda (watch) (file-exists-p (nth 1 watch))) live)))
                      (setq live (seq-difference live ended))
                      (agent-workspace-test-watches-tell ended 'deleted 'stopped))))
             (read-p (lambda ()
                       (not (plist-get (agent-workspace--monitors-state project) :reread)))))
        (make-directory folder t)
        (funcall fill 20)
        (agent-workspace-test-monitors--start project)
        (agent-workspace-monitor-pause project "nudge")
        (should (equal (funcall shown) '(("nudge" paused (:stalled 20)) ("stuck-on-issue" on (:stalled 20)))))
        (setq changes nil)
        (delete-directory package t)
        (should (= (funcall end) 3))
        ;; Read again without it: kept, the folder above the package's watched.
        (should (agent-workspace-test-wait-for read-p 3))
        (should (equal (funcall shown) '(("nudge" paused (:stalled 20)) ("stuck-on-issue" on (:stalled 20)))))
        (should-not (seq-find (lambda (change) (eq (plist-get change :status) 'removed)) changes))
        (should (= (length (agent-workspace-test-watches live build)) 1))
        ;; The package's folder first, what's in it later still.
        (make-directory package)
        (should (= (agent-workspace-test-watches-tell (agent-workspace-test-watches live build) 'created) 1))
        (should (agent-workspace-test-wait-for read-p 3))
        (should-not (agent-workspace-test-watches live build))
        (should (= (length (agent-workspace-test-watches live package)) 1))
        (should (equal (length (funcall shown)) 2))
        (make-directory folder t)
        (funcall fill 30)
        (should (= (agent-workspace-test-watches-tell (agent-workspace-test-watches live package) 'created) 1))
        (should (agent-workspace-test-wait-for read-p 3))
        (should (equal (funcall shown) '(("nudge" paused (:stalled 30)) ("stuck-on-issue" on (:stalled 30)))))
        (should-not (agent-workspace-test-watches live package))
        (dolist (watched (list folder (funcall file "nudge") (funcall file "stuck-on-issue")))
          (should (= (length (agent-workspace-test-watches live watched)) 1)))
        (delete-file (funcall file "stuck-on-issue"))
        (should (= (funcall end) 1))
        (should (agent-workspace-test-wait-for read-p 3))
        (should (equal (funcall shown) '(("nudge" paused (:stalled 30)))))
        ;; None wanted: none, kept ones neither.
        (delete-directory package t)
        (let ((agent-workspace-starter-monitors-directory nil))
          (agent-workspace--monitors-read project)
          (should-not (funcall shown)))
        (agent-workspace--monitors-stop project)
        (should-not live)))))

(ert-deftest agent-workspace-monitors/a-starter-added-meanwhile ()
  "A starter added after the starters were read, before their folder was
watched, no watch telling: read again in a moment."
  (agent-workspace-test-monitors "starters-meanwhile"
    (let* ((agent-workspace-starter-monitors-directory (agent-workspace-test-monitors--starters "meanwhile"))
           (file (expand-file-name "nudge.eld" agent-workspace-starter-monitors-directory))
           (watch (symbol-function 'agent-workspace--monitors-watch)))
      (agent-workspace-test-monitors--start project)
      (cl-letf (((symbol-function 'agent-workspace--monitors-watch)
                 (lambda (root)
                   (unless (file-exists-p file)
                     (with-temp-file file (insert agent-workspace-test-monitors--nudge)))
                   (funcall watch root))))
        (agent-workspace--monitors-read project)
        (should-not (agent-workspace-monitors project))
        (should (agent-workspace-test-wait-for
                 (lambda () (agent-workspace-test-monitors--status project "nudge")) 3))))))

(ert-deftest agent-workspace-monitors/no-starters-watched ()
  "No starters' folder set, or not there: the project's still watched.
Not there, the nearest folder above it too, for it to be made."
  (agent-workspace-test-monitors "no-starters-watched"
    (let ((file (agent-workspace-test-monitors--write project "stuck-on-issue" agent-workspace-test-monitors--stuck-on-issue))
          (above (directory-file-name (agent-workspace-test-monitors--starters "not-there"))))
      (dolist (starters (list nil (expand-file-name "not/there" above)))
        (agent-workspace-test-with-watches
          (let ((agent-workspace-starter-monitors-directory starters))
            (agent-workspace-test-monitors--start project)
            (should (equal (sort (mapcar #'cadr live) #'string<)
                           (sort (append (list (directory-file-name (file-name-directory file)) file)
                                         (when starters (list (file-truename above))))
                                 #'string<)))
            (agent-workspace--monitors-stop project)
            (should-not live)))))))

;; ====== ITS COMMANDS ======

(ert-deftest agent-workspace-monitors/run-a-command ()
  "`agent-workspace-monitor-run': a command run in the project's root without
waiting, its output given parsed when it's JSON, as text otherwise; one
failing said, its callback not called."
  (agent-workspace-test-monitors "run"
    (let ((monitor (list :name "m" :project project))
          (got nil))
      (agent-workspace-monitor-run monitor '("printf" "{\"a\": [1, 2]}") (lambda (value) (push value got)))
      (agent-workspace-monitor-run monitor "pwd" (lambda (value) (push value got)))
      (agent-workspace-monitor-run monitor '("sh" "-c" "echo nope >&2; exit 3") (lambda (value) (push value got)))
      (should (agent-workspace-test-wait-for (lambda () (= (length got) 2)) 10))
      (agent-workspace-test-sleep 0.3)
      (should (= (length got) 2))
      (should (member '((a 1 2)) got))
      (should (member (concat (directory-file-name project) "\n") got)))))

(provide 'agent-workspace-monitors-tests)

;;; agent-workspace-monitors-tests.el ends here
