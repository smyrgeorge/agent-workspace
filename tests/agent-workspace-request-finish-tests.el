;;; agent-workspace-request-finish-tests.el --- Tests for Agent workspace: an outcome reported  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-request-finish.el: an agent's part of its issue over, with an
;; outcome: each one moves the issue, in a flow and in none; said in the room
;; and in the log, with why; refused, nothing changed, for an issue that isn't
;; its own, an outcome its step hasn't, a caller that's no agent; twice, the
;; second changes nothing; its notes alone while agents may not talk.  Issues
;; on the stand-in bd.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defvar agent-workspace-test-finish--moves nil "The log's entries of moves written, the latest first.")
(defvar agent-workspace-test-finish--posts nil "The room's entries posted, the latest first.")

(defvar agent-workspace-test-finish--minute 0 "The minutes past 9:00 of the last step made.")

(defun agent-workspace-test-finish--clock ()
  "The stand-in bd's time, for its environment: a minute after the last.
Its history says the second: in one, what came first isn't told."
  (format-time-string "STAND_IN_BD_NOW=%FT%TZ"
                      (+ (float-time (date-to-time "2026-12-24T09:00:00Z"))
                         (* 60 (cl-incf agent-workspace-test-finish--minute)))
                      t))

(defun agent-workspace-test-finish--bd (actor &rest args)
  "Bd run with ARGS as ACTOR, a minute after the step before."
  (let ((process-environment (append (list (concat "BEADS_ACTOR=" actor) (agent-workspace-test-finish--clock))
                                     process-environment)))
    (apply #'agent-workspace-test--call "bd" args)))

(defun agent-workspace-test-finish--file (labels &optional holder)
  "An issue filed with LABELS, in progress, HOLDER's if given."
  (agent-workspace-test-finish--bd "sam" "create" "--title" "Lexer" "--labels" labels)
  (when holder (agent-workspace-test-finish--bd holder "update" "demo-1" "--claim")))

(defun agent-workspace-test-finish--now (&optional id)
  "Issue ID (demo-1) now: its status, assignee, labels sorted, notes."
  (let ((issue (car (json-parse-string (with-output-to-string
                                         (with-current-buffer standard-output
                                           (call-process "bd" nil t nil "show" (or id "demo-1") "--json")))
                                       :object-type 'alist :array-type 'list))))
    (list (alist-get 'status issue) (alist-get 'assignee issue)
          (sort (copy-sequence (alist-get 'labels issue)) #'string<) (alist-get 'notes issue))))

(defun agent-workspace-test-finish--run (agent outcome &rest keys)
  "The reply to AGENT's OUTCOME, KEYS as `agent-workspace-finish' takes them."
  (let ((reply nil) (text-quoting-style 'grave)
        (process-environment (cons (agent-workspace-test-finish--clock) process-environment)))
    (apply #'agent-workspace-finish agent outcome (lambda (got) (setq reply got)) keys)
    (should (agent-workspace-test-wait-for (lambda () reply)))
    ;; What the script prints.
    (should (json-serialize reply))
    reply))

(defun agent-workspace-test-finish--of (reply &rest keys)
  "What REPLY has at KEYS."
  (mapcar (lambda (key) (plist-get reply key)) keys))

(defmacro agent-workspace-test-finish (flows roles &rest body)
  "BODY in a project, `project', with FLOWS and ROLES (nil: the tests' own).
Its crew: ken, a builder, ada, a reviewer, ivy, an investigator."
  (declare (indent 2))
  `(agent-workspace-test-with-stand-in-bd
     (let* ((project (file-name-as-directory
                      (file-truename (make-temp-file (agent-workspace-test-tmp-file "finish-") t))))
            (default-directory project)
            (agent-workspace-agents-talk t)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--room-moves (make-hash-table :test #'equal))
            (agent-workspace-test-finish--moves nil)
            (agent-workspace-test-finish--posts nil)
            (roles (or ,roles agent-workspace-test-flows--roles)))
       (cl-flet ((agent (name role) (agent-workspace--make-agent :name name :role role :project project :state 'desk)))
         (let ((ken (agent "ken" "builder")) (ada (agent "ada" "reviewer")) (ivy (agent "ivy" "investigator")))
           (ignore ken ada ivy)
           (puthash project (list ken ada ivy) agent-workspace--crews)
           (agent-workspace-test--call "git" "init" "-q")
           (agent-workspace-test-git-user)
           (agent-workspace-test-stand-in-bd-init)
           (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) ,flows))
                     ((symbol-function 'agent-workspace-roles) (lambda (&optional _) roles))
                     ((symbol-function 'agent-workspace--log-open) #'ignore)
                     ((symbol-function 'agent-workspace--log-write)
                      (lambda (_project entry) (push entry agent-workspace-test-finish--moves)))
                     ((symbol-function 'agent-workspace-room-post)
                      (lambda (_project &rest entry) (push entry agent-workspace-test-finish--posts)))
                     ((symbol-function 'agent-workspace--issues-refresh-soon) #'ignore))
             ,@body))))))

;; ====== MOVED ======

(ert-deftest agent-workspace-request-finish/moves-its-issue ()
  "Its step's outcome: the issue on, its notes with it; the reply says
where, that the crew has one, and why; the room and the log too."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (let ((reply (agent-workspace-test-finish--run ken "done" :id "demo-1" :notes "It's $HOME `here`")))
      (should (equal (agent-workspace-test-finish--of reply :ok :issue :state :flow :from :to :role :assignee :in_crew)
                     '(t "demo-1" "moved" "ticket" "build" "review" "reviewer" :null t)))
      (should (equal (agent-workspace-test-finish--now) '("open" nil ("flow:ticket" "review" "step:review") "It's $HOME `here`")))
      (let ((why (plist-get reply :why)) (post (car agent-workspace-test-finish--posts)))
        (should (equal (agent-workspace-test-finish--of post :kind :agent :issue-id :text)
                       (list 'issue "ken" "demo-1" (concat "handed demo-1 to the reviewers: " why))))
        (should (equal (mapcar (lambda (move)
                                 (agent-workspace-test-finish--of move :kind :agent :role :issue :outcome :flow :from :to :why))
                               agent-workspace-test-finish--moves)
                       (list (list 'move "ken" "builder" "demo-1" "done" "ticket" "build" "review" why))))))))

(ert-deftest agent-workspace-request-finish/on-to-a-step-that-code-does ()
  "On to a command, or to a merge: no agent is to take it, and what it waits
for is named."
  (pcase-dolist (`(,labels ,outcome ,to ,waits)
                 '(("flow:shipped,review" "approved" "publish" "it waits at publish for the command scripts/publish.sh, which the coordinator runs, and")
                   ("flow:shipped,step:publish" "done" "merge" "it waits at merge for the merge, which the coordinator does, and")))
    (agent-workspace-test-finish (list agent-workspace-test-flows--shipped) nil
      (agent-workspace-test-finish--file labels "ada")
      (let ((reply (agent-workspace-test-finish--run ada outcome :notes "Fine.")))
        (should (equal (agent-workspace-test-finish--of reply :ok :state :to :role :assignee :in_crew)
                       (list t "moved" to :null :null :null)))
        (should (string-search waits (plist-get reply :next)))
        (should (equal (agent-workspace-test-finish--now)
                       (list "open" nil (list "flow:shipped" (concat "step:" to)) "Fine.")))))))

(ert-deftest agent-workspace-request-finish/the-one-it-holds ()
  "Its id left out: the one it holds, as the crew has it, else as bd says;
none, or several: said."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (should (string-prefix-p "You hold no issue" (plist-get (agent-workspace-test-finish--run ken "done") :error)))
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (should (equal (plist-get (agent-workspace-test-finish--run ken "hand-back") :issue) "demo-1"))
    (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--claim")
    (agent-workspace-test-finish--file "build")
    (agent-workspace-test-finish--bd "ken" "update" "demo-2" "--claim")
    (let ((why (plist-get (agent-workspace-test-finish--run ken "done") :error)))
      (should (string-prefix-p "You hold 2 issues: say which" why)))
    (setf (agent-workspace-agent-issue ken) "demo-1")
    (should (equal (plist-get (agent-workspace-test-finish--run ken "done") :issue) "demo-1"))))

(ert-deftest agent-workspace-request-finish/each-outcome-in-a-flow ()
  "To a step of the user's: blocked, nobody's, and to tell them; sent back:
nobody's; a role the crew lacks: said; an end: closed, the notes why; its
own role's next step: still its own."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (agent-workspace-test-finish--run ken "done")
    (agent-workspace-test-finish--bd "ada" "update" "demo-1" "--claim")
    (let ((reply (agent-workspace-test-finish--run ada "done")))
      (should (equal (agent-workspace-test-finish--of reply :to :role :in_crew) '("approve" "user" :null)))
      (should (string-prefix-p "It waits for the user at approve" (plist-get reply :next))))
    (should (equal (seq-take (agent-workspace-test-finish--now) 2) '("blocked" nil)))
    (agent-workspace-test-finish--bd "sam" "update" "demo-1" "--remove-label" "step:approve" "--add-label" "step:publish"
                                     "--status" "in_progress" "--assignee" "ada")
    (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--run ada "red") :to :assignee :in_crew)
                   '("build" :null t)))
    (should (equal (seq-take (agent-workspace-test-finish--now) 3) '("open" nil ("build" "flow:ticket"))))
    (should (string-prefix-p "sent demo-1 back to the builders: " (plist-get (car agent-workspace-test-finish--posts) :text))))
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:workspace-change,review,step:review" "ada")
    (let ((reply (agent-workspace-test-finish--run ada "ok")))
      (should (equal (agent-workspace-test-finish--of reply :to :assignee) '("merge" "ada")))
      (should (string-prefix-p "The issue is still yours, at merge" (plist-get reply :next))))
    (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--run ada "done" :notes "Merged") :to :in_crew)
                   '(:null :null)))
    (should (equal (car (agent-workspace-test-finish--now)) "closed"))
    (should (string-prefix-p "closed demo-1: " (plist-get (car agent-workspace-test-finish--posts) :text)))))

(ert-deftest agent-workspace-request-finish/in-no-flow ()
  "No flow files: done to the role's hands-to, changes to its returns-to,
nobody's, done closing where there's none; a role's name, handing
to any; none of them in the crew: refused, nothing changed."
  (let ((roles '(("builder" :labels ("build") :hands-to ("reviewer")) ("reviewer" :labels ("review") :returns-to ("builder"))
                 ("investigator" :labels ("investigation") :hands-to ("any")) ("tester" :labels ("test")))))
    (agent-workspace-test-finish nil roles
      (agent-workspace-test-finish--file "investigation" "ivy")
      (should (string-search "leads to a role the crew has no agent of"
                             (plist-get (agent-workspace-test-finish--run ivy "tester") :error)))
      (should (equal (agent-workspace-test-finish--now) '("in_progress" "ivy" ("investigation") nil)))
      (should (equal (plist-get (agent-workspace-test-finish--run ivy "builder") :role) "builder"))
      (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--claim")
      (should (equal (plist-get (agent-workspace-test-finish--run ken "done") :role) "reviewer"))
      (agent-workspace-test-finish--bd "ada" "update" "demo-1" "--claim")
      (should (equal (plist-get (agent-workspace-test-finish--run ada "changes") :assignee) :null))
      (should (equal (seq-take (agent-workspace-test-finish--now) 3) '("open" nil ("build"))))
      (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--claim")
      (agent-workspace-test-finish--run ken "done")
      (agent-workspace-test-finish--bd "ada" "update" "demo-1" "--claim")
      (should (equal (plist-get (agent-workspace-test-finish--run ada "done") :to) :null))
      (should (equal (car (agent-workspace-test-finish--now)) "closed")))))

(ert-deftest agent-workspace-request-finish/another-flow ()
  "The issue filed named: in its flow, this one closed; not named: refused,
saying to file it, nothing changed."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:alert,investigation" "ivy")
    (agent-workspace-test-finish--file "")
    (should (string-search "File it first" (plist-get (agent-workspace-test-finish--run ivy "fix") :error)))
    (should (equal (car (agent-workspace-test-finish--now)) "in_progress"))
    (let ((reply (agent-workspace-test-finish--run ivy "fix" :filed '("demo-2"))))
      (should (equal (plist-get reply :filed)
                     [(:issue "demo-2" :flow "ticket" :step "open" :role "user" :in_crew :null)])))
    (should (equal (agent-workspace-test-finish--now "demo-2") '("blocked" nil ("flow:ticket" "step:open") nil)))
    (should (equal (car (agent-workspace-test-finish--now)) "closed"))))

(ert-deftest agent-workspace-request-finish/routed ()
  "A role that hands to any, in no flow: into a flow's step; closed as a
duplicate of the one that stays open; each said as its reply has it.  Agents
not to talk: into another's step, the notes and the command; a duplicate, done."
  (let ((roles '(("builder" :labels ("build")) ("investigator" :labels ("investigation") :hands-to ("any")))))
    (agent-workspace-test-finish agent-workspace-test-flows--data roles
      (agent-workspace-test-finish--file "investigation" "ivy")
      (let ((agent-workspace-agents-talk nil))
        (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--run ivy "ticket/build") :state :command)
                       '("recorded" "bd update demo-1 --remove-label investigation --add-label flow\\:ticket --add-label build --status open --assignee ''"))))
      (let ((reply (agent-workspace-test-finish--run ivy "ticket/build" :notes "Clear")))
        (should (equal (agent-workspace-test-finish--of reply :state :flow :from :to :role :assignee :in_crew)
                       '("moved" "ticket" "investigator" "build" "builder" :null t)))
        (should (equal (agent-workspace-test-finish--now) '("open" nil ("build" "flow:ticket") "Clear"))))
      (agent-workspace-test-finish--file "investigation")
      (agent-workspace-test-finish--bd "ivy" "update" "demo-2" "--claim")
      (should (string-search "--filed ID" (plist-get (agent-workspace-test-finish--run ivy "duplicate") :error)))
      (let ((agent-workspace-agents-talk nil))
        (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--run ivy "duplicate" :filed '("demo-1"))
                                                        :state :to :in_crew :filed)
                       '("moved" :null :null []))))
      (should (equal (car (agent-workspace-test-finish--now "demo-2")) "closed"))
      (should (equal (plist-get (car agent-workspace-test-finish--posts) :text)
                     "closed demo-2: duplicate at investigator closes it: demo-1, the same, stays open")))))

;; ====== REFUSED ======

(ert-deftest agent-workspace-request-finish/refused ()
  "Another's issue, one it only is assigned, an outcome its step hasn't:
each with what to do, nothing changed. Twice: the second changes nothing."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (cl-flet ((refused (agent outcome &rest keys)
                (let ((before (agent-workspace-test-finish--now)))
                  (prog1 (let ((reply (apply #'agent-workspace-test-finish--run agent outcome keys)))
                           (should (eq (plist-get reply :ok) :false))
                           (plist-get reply :error))
                    (should (equal (agent-workspace-test-finish--now) before))))))
      (let ((why (refused ada "done" :id "demo-1")))
        (should (string-prefix-p "demo-1 isn't yours to finish: it's ken's, in progress, at build. Nothing changed." why)))
      (let ((why (refused ken "merged")))
        (should (string-prefix-p "demo-1 has no outcome merged at build: it has done. Nothing changed" why))
        (should (string-search "ask them where the issue goes next" why)))
      (should (string-search "can't be read" (refused ken "done" :id "demo-9")))
      (agent-workspace-test-finish--bd "sam" "update" "demo-1" "--status" "open")
      (should (string-search " take demo-1) and end your turn" (refused ken "done" :id "demo-1")))
      (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--claim")
      (agent-workspace-test-finish--run ken "done" :id "demo-1" :notes "Built")
      (let ((why (refused ken "done" :id "demo-1" :notes "Built")))
        (should (string-search "it's nobody's, open, at review" why))
        (should (string-search "it has moved" why)))
      (should (= (length agent-workspace-test-finish--moves) 1)))))

(ert-deftest agent-workspace-request-finish/changed-meanwhile ()
  "Taken from it as it's moved: that counts, and it's told."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (let ((ask (symbol-function 'agent-workspace--bd-ask)))
      (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                 (lambda (project actor args callback)
                   (when (equal (car args) "update")
                     (agent-workspace-test-finish--bd "sam" "update" "demo-1" "--assignee" "bob"))
                   (funcall ask project actor args callback))))
        (let ((reply (agent-workspace-test-finish--run ken "done")))
          (should (eq (plist-get reply :ok) :false))
          (should (string-prefix-p "demo-1 is bob's now. Someone else changed it meanwhile" (plist-get reply :error))))))
    (should-not agent-workspace-test-finish--moves)))

(ert-deftest agent-workspace-request-finish/changes-not-committed ()
  "Changes not committed in its worktree for the issue, or in that of another
repository: refused whatever the outcome, each file named with its folder,
nothing changed; committed, it moves.  Those of another issue's branch
don't count."
  (let* ((lib (file-name-as-directory (file-truename (make-temp-file (agent-workspace-test-tmp-file "finish-lib-") t))))
         (roles `(("builder" :labels ("build") :repositories ((:label "lib" :name ,(file-name-nondirectory (directory-file-name lib))
                                                                      :path ,lib)))
                  ("reviewer" :labels ("review")))))
    (agent-workspace-test-finish agent-workspace-test-flows--data roles
      (dolist (default-directory (list lib project))
        (agent-workspace-test--call "git" "init" "-q" "-b" "main")
        (agent-workspace-test-git-user)
        (write-region "one\n" nil "lexer.el")
        (agent-workspace-test--call "git" "add" "lexer.el")
        (agent-workspace-test--call "git" "commit" "-q" "-m" "first"))
      (agent-workspace-test-finish--file "flow:ticket,build,lib" "ken")
      (let ((own (agent-workspace-worktree-ensure ken)))
        (agent-workspace-give ken "demo-1" "Lexer" "feature")
        (let ((other (agent-workspace-repository-worktree ken (file-name-nondirectory (directory-file-name lib)))))
          (cl-flet ((refused (outcome)
                      (let ((before (agent-workspace-test-finish--now))
                            (reply (agent-workspace-test-finish--run ken outcome :notes "Built")))
                        (should (eq (plist-get reply :ok) :false))
                        (should (equal (agent-workspace-test-finish--now) before))
                        (plist-get reply :error)))
                    (in (dir) (abbreviate-file-name (directory-file-name dir))))
            (write-region "two\n" nil (expand-file-name "lexer.el" own))
            (write-region "new\n" nil (expand-file-name "a new one" own))
            (write-region "two\n" nil (expand-file-name "lexer.el" other))
            (dolist (outcome '("done" "hand-back"))
              (let ((why (refused outcome)))
                (should (string-prefix-p "demo-1 has changes not committed: lexer.el, " why))
                (should (string-search (format "a new one\" in %s; lexer.el in %s. " (in own) (in other)) why))
                (should (string-search "Nothing changed: commit" why))))
            (let ((default-directory own))
              (agent-workspace-test--call "git" "add" ".")
              (agent-workspace-test--call "git" "commit" "-q" "-m" "own"))
            ;; The other repository's alone.
            (should (string-prefix-p (format "demo-1 has changes not committed: lexer.el in %s. " (in other)) (refused "done")))
            (let ((default-directory other))
              (agent-workspace-test--call "git" "switch" "-q" "-c" "feat/demo-2-parser")
              (should (eq (plist-get (agent-workspace-test-finish--run ken "done" :notes "Built") :ok) t))))))
      (should (equal (agent-workspace-test-finish--now) '("open" nil ("flow:ticket" "lib" "review" "step:review") "Built"))))))

;; ====== MOVED FOR YOU ======

(defun agent-workspace-test-finish--move (id outcome &rest keys)
  "The reply to ID moved by OUTCOME, KEYS as `agent-workspace-move' takes them."
  (let ((reply nil) (text-quoting-style 'grave)
        (process-environment (cons (agent-workspace-test-finish--clock) process-environment)))
    (apply #'agent-workspace-move default-directory id outcome (lambda (got) (setq reply got)) keys)
    (should (agent-workspace-test-wait-for (lambda () reply)))
    (should (json-serialize reply))
    reply))

(ert-deftest agent-workspace-request-finish/moved-for-you ()
  "An issue nobody works on, moved by an outcome: from an agent's step, from
one of yours, and back, nobody's; by you or by the lead, said as theirs.
While agents may not talk too: it's your word."
  (dolist (by '(nil "max"))
    (agent-workspace-test-finish agent-workspace-test-flows--data nil
      (let ((agent-workspace-agents-talk nil)
            (who (or by "you")))
        (agent-workspace-test-finish--file "flow:ticket,build" "ken")
        (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--status" "open")
        ;; Assigned to ken, open: he isn't on it.
        (let ((reply (agent-workspace-test-finish--move "demo-1" "done" :by by :notes "Skip it")))
          (should (equal (agent-workspace-test-finish--of reply :ok :state :from :to :assignee)
                         '(t "moved" "build" "review" :null)))
          (should (equal (agent-workspace-test-finish--now) '("open" nil ("flow:ticket" "review" "step:review") "Skip it"))))
        (should (equal (plist-get (agent-workspace-test-finish--move "demo-1" "done" :by by) :to) "approve"))
        (should (equal (seq-take (agent-workspace-test-finish--now) 2) '("blocked" nil)))
        (should (equal (plist-get (agent-workspace-test-finish--move "demo-1" "approved" :by by) :to) "publish"))
        (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--move "demo-1" "red" :by by) :to :assignee)
                       '("build" :null)))
        (should (equal (seq-take (agent-workspace-test-finish--now) 3) '("open" nil ("build" "flow:ticket"))))
        (should (equal (mapcar (lambda (post) (plist-get post :agent)) agent-workspace-test-finish--posts)
                       (make-list 4 who)))
        (should (string-prefix-p "sent demo-1 back to the builders: " (plist-get (car agent-workspace-test-finish--posts) :text)))))))

(ert-deftest agent-workspace-request-finish/moved-for-you-in-no-flow ()
  "In no flow, by its role's keys: back to its returns-to, nobody's."
  (agent-workspace-test-finish nil '(("builder" :labels ("build") :hands-to ("reviewer"))
                                     ("reviewer" :labels ("review") :returns-to ("builder")))
    (agent-workspace-test-finish--file "review")
    (should (equal (plist-get (agent-workspace-test-finish--move "demo-1" "changes" :notes "Slow.") :role) "builder"))
    (should (equal (agent-workspace-test-finish--now) '("open" nil ("build") "Slow.")))))

(ert-deftest agent-workspace-request-finish/moved-for-you-from-a-router-s-queue ()
  "Waiting for a role that hands to any: into a flow's step; closed, a
duplicate."
  (agent-workspace-test-finish agent-workspace-test-flows--data
      '(("builder" :labels ("build")) ("investigator" :labels ("investigation") :hands-to ("any")))
    (dolist (_ '(1 2))
      (agent-workspace-test-finish--bd "sam" "create" "--title" "Lexer" "--labels" "investigation"))
    (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--move "demo-1" "ticket/build") :state :flow :to)
                   '("moved" "ticket" "build")))
    (should (equal (seq-take (agent-workspace-test-finish--now) 3) '("open" nil ("build" "flow:ticket"))))
    (should (equal (plist-get (agent-workspace-test-finish--move "demo-2" "duplicate" :filed '("demo-1")) :state) "moved"))
    (should (equal (car (agent-workspace-test-finish--now "demo-2")) "closed"))))

(ert-deftest agent-workspace-request-finish/not-moved-for-you ()
  "One an agent works on, one closed, an outcome its step hasn't (they're
listed), none of that id: refused, nothing changed."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (let ((before (agent-workspace-test-finish--now)))
      (should (equal (plist-get (agent-workspace-test-finish--move "demo-1" "done") :error)
                     "demo-1 is in progress, ken's: who has it moves it, as its step ends. Nothing changed"))
      (should (equal (agent-workspace-test-finish--now) before)))
    (agent-workspace-test-finish--bd "ken" "update" "demo-1" "--status" "open" "--assignee" "")
    (should (string-search "demo-1 has no outcome nope at build: it has done"
                           (plist-get (agent-workspace-test-finish--move "demo-1" "nope") :error)))
    (should (equal (seq-take (agent-workspace-test-finish--now) 2) '("open" nil)))
    (agent-workspace-test-finish--bd "ken" "close" "demo-1" "--reason" "x")
    (should (string-search "closed already" (plist-get (agent-workspace-test-finish--move "demo-1" "done") :error)))
    (should (string-search "demo-9 can't be read" (plist-get (agent-workspace-test-finish--move "demo-9" "done") :error)))
    (should-not agent-workspace-test-finish--posts)))

;; ====== WHILE AGENTS MAY NOT TALK ======

(ert-deftest agent-workspace-request-finish/agents-may-not-talk ()
  "Handed on, sent back: the notes alone, once, and the command that moves
it, for the user; handed back, to the user's step: done."
  (agent-workspace-test-finish agent-workspace-test-flows--data nil
    (agent-workspace-test-finish--file "flow:ticket,build" "ken")
    (let ((agent-workspace-agents-talk nil))
      (dotimes (_ 2)
        (let ((reply (agent-workspace-test-finish--run ken "done" :notes "Built")))
          (should (equal (agent-workspace-test-finish--of reply :state :to :command)
                         '("recorded" "review" "bd update demo-1 --remove-label build --add-label review --add-label step\\:review --status open --assignee ''")))
          (should (string-search "Tell the user" (plist-get reply :next)))
          (should (equal (agent-workspace-test-finish--now) '("in_progress" "ken" ("build" "flow:ticket") "Built")))))
      (should (string-prefix-p "finished its part of demo-1, done, yours to move: "
                               (plist-get (car agent-workspace-test-finish--posts) :text)))
      (should-not agent-workspace-test-finish--moves)
      ;; The user runs it.
      (agent-workspace-test--call "sh" "-c" (plist-get (agent-workspace-test-finish--run ken "done" :notes "Built") :command))
      (should (equal (seq-take (agent-workspace-test-finish--now) 3) '("open" nil ("flow:ticket" "review" "step:review"))))
      (agent-workspace-test-finish--bd "ada" "update" "demo-1" "--claim")
      (should (equal (plist-get (agent-workspace-test-finish--run ada "hand-back") :state) "moved"))
      (agent-workspace-test-finish--bd "ada" "update" "demo-1" "--claim")
      (should (equal (agent-workspace-test-finish--of (agent-workspace-test-finish--run ada "done") :state :to)
                     '("moved" "approve"))))))

(provide 'agent-workspace-request-finish-tests)

;;; agent-workspace-request-finish-tests.el ends here
