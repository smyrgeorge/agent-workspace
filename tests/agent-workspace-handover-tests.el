;;; agent-workspace-handover-tests.el --- Tests for Agent workspace: handover  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-handover.el: issues as the crew's channel. What
;; each agent is told (the project's roles; its role's hands-to: in order, or
;; any, and returns-to:, the roles the crew has), the room's words for a hand-over
;; (as the issue changed: its label moved, open again), and two agents
;; claiming one issue at once (bd's claim, atomic: one gets it).

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-handover--dir (name)
  "A new, empty folder NAME in the temp folder (its true name)."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awo/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-handover--agent (project name role &optional state)
  (agent-workspace--make-agent :name name :role role :project project :state (or state 'desk)
                               :worktree (expand-file-name (concat ".agent-shell/worktrees/" name "/") project)
                               :branch (concat "agent/" name)))

(defmacro agent-workspace-test-handover--crew (project agents &rest body)
  "BODY with PROJECT's crew AGENTS (and no other crew)."
  (declare (indent 2))
  `(let ((agent-workspace--crews (make-hash-table :test #'equal)))
     (puthash ,project ,agents agent-workspace--crews)
     ,@body))

;; ====== TESTS ======

(ert-deftest agent-workspace-handover/what-each-is-told ()
  "A role handing on is told how (the command that reports it, no label
named); one handing to nobody, nothing; its starter's own words agree."
  (let* ((project (agent-workspace-test-handover--dir "told"))
         (investigator (agent-workspace-test-handover--agent project "sam" "investigator"))
         (reviewer (agent-workspace-test-handover--agent project "rex" "reviewer"))
         (scribe (agent-workspace-test-handover--agent project "liz" "scribe"))
         (agent-workspace--crews (make-hash-table :test #'equal)))
    (puthash project (list investigator reviewer scribe (agent-workspace-test-handover--agent project "ken" "builder"))
             agent-workspace--crews)
    (let ((told (agent-workspace--handover-context investigator)))
      (should (string-search "hand it to the builders" told))
      (should (string-search (concat (agent-workspace--shell-quote agent-workspace-command)
                                     " finish --outcome done --notes \"...\"")
                             told))
      (should (string-search " finish --outcome hand-back --notes" told))
      (should-not (string-match-p "-label\\|bd update" told))
      (should (string-search "the first free builder takes it" told)))
    (let ((told (agent-workspace--handover-context reviewer)))
      (should (string-search "nothing is left to do, it closes" told))
      (should (string-search " finish --outcome changes --notes" told)))
    (should-not (agent-workspace--handover-context scribe))
    ;; The reviewer's instructions name {main-branch}: a folder, not a
    ;; repository, has none.
    (let ((text (cl-letf (((symbol-function 'agent-workspace-main-branch) (lambda (_) "main")))
                  (let ((agent-workspace--starting reviewer)) (agent-workspace-agent-context)))))
      (should (string-search "give it back to the builders: the outcome changes" text))
      (should (string-search "Work moves between roles" text)))
    (should (equal (agent-workspace-label-role project "build") "builder"))
    (should (equal (agent-workspace-label-role project "incident") "investigator"))
    (should-not (agent-workspace-label-role project "nobody's"))))

(defun agent-workspace-test-handover--roles (project)
  "PROJECT's own roles: a tester, a router handing to any, a chain handing
to the testers else the reviewers, returning to the builders."
  (let ((dir (expand-file-name ".agent-workspace/roles/" project)))
    (make-directory dir t)
    (write-region "---\ndescription: tests it\nlabels: test\n---\nTest.\n" nil (expand-file-name "tester.md" dir))
    (write-region "---\ndescription: routes issues\nlabels: triage\nhands-to: any\n---\nRoute.\n" nil
                  (expand-file-name "router.md" dir))
    (write-region "---\ndescription: makes it\nlabels: chain\nhands-to: tester, reviewer\nreturns-to: builder\n---\nMake.\n"
                  nil (expand-file-name "chain.md" dir))))

(ert-deftest agent-workspace-handover/hands-on-in-order ()
  "hands-to in order: the first role the crew has an agent of (asleep too,
not gone home) is the one it hands to; none: it tells the user; returns-to:
the work going back, to the one who made it. What it's told doesn't hang
on the crew as its session starts (it changes while it runs): its roles in
order, the first the crew has then, else the user
(doom-pbk.147)."
  (let* ((project (agent-workspace-test-handover--dir "order"))
         (ann (agent-workspace-test-handover--agent project "ann" "chain"))
         (tim (agent-workspace-test-handover--agent project "tim" "tester" 'asleep))
         (rex (agent-workspace-test-handover--agent project "rex" "reviewer"))
         (bob (agent-workspace-test-handover--agent project "bob" "builder"))
         (agent-workspace-agents-talk t))
    (agent-workspace-test-handover--roles project)
    (agent-workspace-test-handover--crew project (list ann rex bob)
      (should (equal (agent-workspace-hands-to project "chain") '("reviewer")))
      (should (equal (agent-workspace-hands-to project "chain" :returns-to) '("builder")))
      (let ((told (agent-workspace--handover-context ann)))
        (should (string-search (concat "hand it to the first of these roles the crew has an agent of (" agent-workspace-command " status") told))
        (should (string-search "the testers (tests it), the reviewers (reviews a branch, and merges it where no flow does): " told))
        (should (string-search " finish --outcome done --notes" told))
        (should (string-search "If the crew has none of them, it's refused" told))
        (should (string-search "give it back to the builders, if the crew has one" told))
        (should (string-search " finish --outcome changes --notes" told))
        (should (string-search "The first of them free takes it, on its branch." told))
        (should-not (string-search "-label" told))
        ;; Whatever the crew.
        (agent-workspace-test-handover--crew project (list ann)
          (should (equal (agent-workspace--handover-context ann) told)))))
    ;; A tester in the crew, asleep: it comes first.
    (agent-workspace-test-handover--crew project (list ann tim rex bob)
      (should (equal (agent-workspace-hands-to project "chain") '("tester"))))
    ;; Gone home: not.
    (setf (agent-workspace-agent-state tim) 'home)
    (agent-workspace-test-handover--crew project (list ann tim rex bob)
      (should (equal (agent-workspace-hands-to project "chain") '("reviewer"))))
    ;; None of them in the crew: nobody.
    (agent-workspace-test-handover--crew project (list ann)
      (should-not (agent-workspace-hands-to project "chain")))))

(ert-deftest agent-workspace-handover/the-starters-chain ()
  "The starters hand work along one chain: builder, tester, documenter,
reviewer, a role the crew has none of skipped (gone home too); none left,
nobody (the user is told). The reviewer hands nothing on: it merges what
it approves (doom-pbk.163). Back: to the builders (doom-pbk.115)."
  (let ((project (agent-workspace-test-handover--dir "chain")))
    (cl-flet ((next (role &rest crew)
                (agent-workspace-test-handover--crew project (seq-map-indexed (lambda (r i) (agent-workspace-test-handover--agent project (format "a%d" i) r))
                                                          crew)
                  (agent-workspace-hands-to project role))))
      ;; The builder's: the tester, else the documenter, else the reviewer.
      (should (equal (next "builder" "builder" "tester" "documenter" "reviewer") '("tester")))
      (should (equal (next "builder" "builder" "documenter" "reviewer") '("documenter")))
      (should (equal (next "builder" "builder" "reviewer") '("reviewer")))
      (should-not (next "builder" "builder"))
      ;; The tester's, the documenter's.
      (should (equal (next "tester" "tester" "documenter" "reviewer") '("documenter")))
      (should (equal (next "tester" "tester" "reviewer") '("reviewer")))
      (should (equal (next "documenter" "documenter" "reviewer") '("reviewer")))
      ;; The reviewer's: nobody, whatever the crew has (it merges).
      (should-not (next "reviewer" "reviewer" "builder" "tester" "documenter"))
      ;; A tester gone home: skipped.
      (agent-workspace-test-handover--crew project (list (agent-workspace-test-handover--agent project "ada" "builder")
                                     (agent-workspace-test-handover--agent project "tom" "tester" 'home)
                                     (agent-workspace-test-handover--agent project "rex" "reviewer"))
        (should (equal (agent-workspace-hands-to project "builder") '("reviewer"))))
      ;; Back, to the builders: from the tester, the reviewer.
      (agent-workspace-test-handover--crew project (list (agent-workspace-test-handover--agent project "ada" "builder"))
        (dolist (role '("tester" "reviewer"))
          (should (equal (agent-workspace-hands-to project role :returns-to) '("builder"))))))))

(ert-deftest agent-workspace-handover/not-talking-says-who-is-next ()
  "Agents not talking: one hands nothing on, telling the user which role is
next for them to give it on: its role's next, or the first of them the
crew has then; none next: only what it did (doom-pbk.115, doom-pbk.147)."
  (let* ((project (agent-workspace-test-handover--dir "next"))
         (ada (agent-workspace-test-handover--agent project "ada" "builder"))
         (tom (agent-workspace-test-handover--agent project "tom" "tester"))
         (rex (agent-workspace-test-handover--agent project "rex" "reviewer"))
         (agent-workspace-agents-talk nil))
    (agent-workspace-test-handover--crew project (list ada tom rex)
      (let ((told (agent-workspace--handover-context ada)))
        (should (string-search "hand nothing on" told))
        (should (string-search (concat "which role is next: the first of the testers, the documenters, the reviewers the crew has an agent of (" agent-workspace-command " status") told))
        (should (string-search "as \"next: the testers\"" told))
        (should (string-search " finish --outcome done --notes" told)))
      (should (string-search "the first of the documenters, the reviewers the crew" (agent-workspace--handover-context tom))))
    ;; The reviewer: none next (it merges).
    (agent-workspace-test-handover--crew project (list ada rex)
      (should-not (string-search "which role" (agent-workspace--handover-context rex))))))

(ert-deftest agent-workspace-handover/hands-to-any ()
  "hands-to any: every role with labels the crew has an agent of, but its
own; told to hand it to the role it's for, of those the crew has then
\(whatever it has as its session starts), its name the outcome."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-handover--dir "any"))
           (rio (agent-workspace-test-handover--agent project "rio" "router"))
           (agent-workspace-agents-talk t))
      (agent-workspace-test-handover--roles project)
      (agent-workspace-test-handover--crew project (list rio (agent-workspace-test-handover--agent project "ann" "chain") (agent-workspace-test-handover--agent project "tim" "tester")
                                     (agent-workspace-test-handover--agent project "bob" "builder") (agent-workspace-test-handover--agent project "liz" "scribe"))
        (should (equal (agent-workspace-hands-to project "router") '("builder" "chain" "tester")))
        (let ((told (agent-workspace--handover-context rio)))
          (should (string-search (concat "hand it to the role it's for, of those the crew has an agent of (" agent-workspace-command " status") told))
          (should (string-search "its name the outcome (builder, " told))
          (should (string-search " finish --outcome ROLE --notes" told))
          (should (string-search "If the crew has none of them" told))
          (should-not (string-search "add-label" told))
          (should (string-search " finish --outcome duplicate --filed OTHER-ID" told))
          ;; Into a flow, where there are some.
          (should-not (string-search "FLOW/STEP" told))
          (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) agent-workspace-test-flows--data)))
            (should (string-search " finish --outcome FLOW/STEP --notes" (agent-workspace--handover-context rio))))
          (agent-workspace-test-handover--crew project (list rio)
            (should (equal (agent-workspace--handover-context rio) told))))))))

(ert-deftest agent-workspace-handover/every-agent-told-the-roles ()
  "Every agent is told the project's roles, a line each (name, what it
does, its labels): the starters, the project's own and your local ones;
before how it hands on, and the scribe's own words name no labels."
  (let* ((project (agent-workspace-test-handover--dir "roles"))
         (liz (agent-workspace-test-handover--agent project "liz" "scribe"))
         (local (expand-file-name ".agent-shell/agent-workspace/roles/" project)))
    (agent-workspace-test-handover--roles project)
    (make-directory local t)
    (write-region "---\ndescription: my own\nlabels: mine, also\n---\nMine.\n" nil (expand-file-name "mine.md" local))
    (let ((told (agent-workspace--roles-context liz)))
      (should (string-prefix-p "The project's roles, and the labels of the issues each is for" told))
      (dolist (line '("\n- builder, builds what you give it: build"
                      "\n- investigator, investigates what you give it: investigation, incident"
                      "\n- scribe, writes issues with you: no labels"
                      "\n- tester, tests it: test"
                      "\n- chain, makes it: chain"
                      "\n- mine, my own: mine, also"))
        (should (string-search line told))))
    (agent-workspace-test-handover--crew project (list liz (agent-workspace-test-handover--agent project "rex" "reviewer") (agent-workspace-test-handover--agent project "bob" "builder"))
      ;; The reviewer's instructions name {main-branch}: a folder, not a
      ;; repository, has none.
      (let ((text (cl-letf (((symbol-function 'agent-workspace-main-branch) (lambda (_) "main")))
                    (let ((agent-workspace--starting (agent-workspace-test-handover--agent project "rex" "reviewer")))
                      (agent-workspace-agent-context)))))
        (should (< (string-search "The project's roles" text) (string-search "Work moves between roles" text))))
      (let ((text (let ((agent-workspace--starting liz)) (agent-workspace-agent-context))))
        (should (string-search "\n- mine, my own: mine, also" text))
        (should (string-search "Its flow, labels, status and links: as the agent-workspace skill's writing-issues.md says" text))
        (should-not (string-search "investigation, incident, build or review" text))))))

(ert-deftest agent-workspace-handover/said-in-the-room ()
  "A hand-over as the issue says it (two fetches compared): its label moved
from its agent's role's to another role's, open again: to that role,
unassigned; back to an agent, assigned; while agents may not talk, only
labelled. A label just added (the builders' too): labelled, never handed
on. A claim: claimed."
  (let* ((project (agent-workspace-test-handover--dir "said"))
         (agent-workspace--crews (make-hash-table :test #'equal))
         (issue (lambda (id status assignee labels)
                  (list :id id :title id :status status :assignee assignee :labels labels)))
         (sam-had (funcall issue "p-1" 'in_progress "sam" '("investigation")))
         (sam-handed (funcall issue "p-1" 'open nil '("build")))
         (rex-had (funcall issue "p-2" 'in_progress "rex" '("review")))
         (rex-handed (funcall issue "p-2" 'open "ken" '("build")))
         (filed (funcall issue "p-3" 'open nil nil))
         (labelled (funcall issue "p-3" 'open nil '("build"))))
    (puthash project (list (agent-workspace-test-handover--agent project "sam" "investigator") (agent-workspace-test-handover--agent project "rex" "reviewer")
                           (agent-workspace-test-handover--agent project "ken" "builder") (agent-workspace-test-handover--agent project "ada" "scribe"))
             agent-workspace--crews)
    (let ((agent-workspace-agents-talk t))
      (should (equal (agent-workspace--issues-said project (list sam-had) (list sam-handed) "sam")
                     '(("sam" . "handed p-1 to the builders"))))
      (should (equal (agent-workspace--issues-said project (list rex-had) (list rex-handed) "rex")
                     '(("rex" . "handed p-2 back to ken"))))
      (should (equal (agent-workspace--issues-said project (list filed) (list labelled) "ada")
                     '(("ada" . "labelled p-3 build"))))
      (should (equal (agent-workspace--issues-said project (list labelled)
                                                   (list (funcall issue "p-3" 'in_progress "ken" '("build")))
                                                   "ken")
                     '(("ken" . "claimed p-3")))))
    (let ((agent-workspace-agents-talk nil))
      (should (equal (agent-workspace--issues-said project (list sam-had) (list sam-handed) "sam")
                     '(("sam" . "labelled p-1 build")))))))

(ert-deftest agent-workspace-handover/two-claims-at-once ()
  "Two agents claiming the same ready issue at once (each as itself, bd's
claim): one gets it, the other is refused; the issue is the one's."
  (skip-unless (executable-find "bd"))
  (let* ((project (agent-workspace-test-handover--dir "claims"))
         (default-directory project)
         (process-environment (append '("BEADS_NO_DAEMON=1") process-environment)))
    (agent-workspace-test-bd-init "--quiet" "--skip-agents" "--prefix" "clm")
    (let* ((id (with-temp-buffer
                 (should (eql 0 (call-process "bd" nil t nil "create" "--title" "Build it" "--type" "task"
                                              "--labels" "build" "--json")))
                 (goto-char (point-min))
                 (search-forward "{")
                 (backward-char)
                 (plist-get (json-parse-buffer :object-type 'plist) :id)))
           (claim (lambda (name)
                    (let ((process-environment (cons (concat "BEADS_ACTOR=" name) process-environment)))
                      (make-process :name (concat "claim-" name) :buffer (generate-new-buffer (concat " claim-" name))
                                    :command (list "bd" "update" id "--claim" "--json")
                                    :connection-type 'pipe :noquery t))))
           (processes (list (funcall claim "ada") (funcall claim "ken"))))
      (should (agent-workspace-test-wait-for (lambda () (seq-every-p (lambda (p) (not (process-live-p p))) processes)) 30))
      (let ((statuses (mapcar #'process-exit-status processes))
            (assignee (with-temp-buffer
                        (call-process "bd" nil t nil "show" id "--json")
                        (goto-char (point-min))
                        (let ((issue (json-parse-buffer :object-type 'plist :array-type 'list)))
                          (plist-get (if (listp issue) (car issue) issue) :assignee)))))
        (should (= (seq-count #'zerop statuses) 1))
        (should (member assignee '("ada" "ken")))
        (should (equal assignee (if (zerop (car statuses)) "ada" "ken"))))
      (dolist (p processes) (kill-buffer (process-buffer p))))))

(ert-deftest agent-workspace-handover/every-label-of-its-role-goes ()
  "An investigator (labels investigation, incident) handing an incident on,
as it's told: none of its role's labels left on it, so its loop's claim
\(bd ready --claim --label-any investigation,incident) doesn't take it
back; a builder's does (doom-pbk.57)."
  (skip-unless (executable-find "bd"))
  (let* ((project (agent-workspace-test-handover--dir "labels"))
         (default-directory project)
         (investigator (agent-workspace-test-handover--agent project "ivy" "investigator")))
    (agent-workspace-test-bd-init "--quiet" "--skip-agents" "--prefix" "lbl")
    (agent-workspace-test-handover--crew project
        (list investigator (agent-workspace-test-handover--agent project "ken" "builder"))
      (let* ((id (with-temp-buffer
                   (should (eql 0 (call-process "bd" nil t nil "create" "--title" "Prod is down" "--type" "bug"
                                                "--labels" "investigation,incident" "--json")))
                   (goto-char (point-min))
                   (search-forward "{")
                   (backward-char)
                   (plist-get (json-parse-buffer :object-type 'plist) :id)))
             (claim (lambda (actor labels)
                      (with-temp-buffer
                        (let ((process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
                          (should (eql 0 (call-process "bd" nil t nil "ready" "--claim" "--label-any" labels "--json"))))
                        (goto-char (point-min))
                        (let ((answer (and (search-forward "[" nil t)
                                           (progn (backward-char)
                                                  (json-parse-buffer :object-type 'plist :array-type 'list)))))
                          (plist-get (car answer) :id)))))
             (reply nil))
        (should (string-search " finish --outcome done " (agent-workspace--handover-context investigator)))
        (should (equal (funcall claim "ivy" "investigation,incident") id))
        ;; Without its id: the one it holds.
        (agent-workspace-finish investigator "done" (lambda (got) (setq reply got)) :notes "Found it: it's the disk.")
        (should (agent-workspace-test-wait-for (lambda () reply) 30))
        (should (eq (plist-get reply :ok) t))
        (should (equal (list (plist-get reply :issue) (plist-get reply :to) (plist-get reply :in_crew)) (list id "builder" t)))
        (should-not (funcall claim "ivy" "investigation,incident"))
        (should (equal (funcall claim "bob" "build") id))))))

(defun agent-workspace-test-handover--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (agent-workspace-test-handover--dir name)))
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (call-process "git" nil nil nil "add" "README")
      (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first"))
    dir))

(ert-deftest agent-workspace-handover/offers-check-role-files-once ()
  "Ready issues offered: the role files checked once for them all (the
crew's order, to find each one's first free agent), however many
\(doom-ijuj.6: each listed the role folders and read every file's time)."
  (let* ((project (agent-workspace-test-handover--dir "offers-roles-once"))
         (agent-workspace--offered (make-hash-table :test #'equal))
         (checked 0))
    (agent-workspace-test-handover--crew project
        (list (agent-workspace-test-handover--agent project "ken" "builder" 'working)
              (agent-workspace-test-handover--agent project "rex" "reviewer" 'working))
      (agent-workspace-roles project)
      (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 5))
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf checked) (apply role-files args))))
        (agent-workspace--offer-ready
         project (list :ready (list (list :id "t-1" :role "builder" :status 'ready)
                                    (list :id "t-2" :role "reviewer" :status 'ready)
                                    (list :id "t-3" :role "builder" :status 'ready))))
        ;; Nobody free: none offered, each looked for.
        (should-not (gethash (agent-workspace--root project) agent-workspace--offered))
        (should (= checked 1))))))

(ert-deftest agent-workspace-handover/a-ready-issue-offered ()
  "An issue ready for the builders, ken free: offered in the room once,
[Give it to ken] giving it him (his worktree on its branch); no builder
free, offered once one is: his issue closed, he's on none, his loop off
\(doom-pbk.152: nothing cleared it, he was never offered one again); ready
again once it wasn't, offered again (doom-pbk.170)."
  (agent-workspace-test-with-reset
    (let* ((project (agent-workspace-test-handover--project "offer"))
           (default-directory project)
           (agent-workspace--crews (make-hash-table :test #'equal))
           (agent-workspace--apps (make-hash-table :test #'equal))
           (agent-workspace--offered (make-hash-table :test #'equal))
           (sent nil))
      (agent-workspace-test-frame-size 220 40)
      (cl-letf (((symbol-function 'agent-workspace--start)
                 (lambda (agent)
                   (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                     (with-current-buffer buffer (setq agent-workspace--agent agent))
                     (setf (agent-workspace-agent-buffer agent) buffer)
                     (agent-workspace--set-state agent 'desk)
                     buffer)))
                ((symbol-function 'agent-workspace--stop)
                 (lambda (agent state &rest _)
                   (when (buffer-live-p (agent-workspace-agent-buffer agent))
                     (kill-buffer (agent-workspace-agent-buffer agent)))
                   (setf (agent-workspace-agent-buffer agent) nil)
                   (agent-workspace--set-state agent state)
                   nil))
                ((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                ((symbol-function 'agent-workspace-send)
                 (lambda (agent text &rest _) (push (list (agent-workspace-agent-name agent) text) sent) 'sent)))
        (unwind-protect
            (let ((ken (agent-workspace-create :role "builder" :name "ken"))
                  (fetched (lambda (ready &optional issues)
                             (let ((data (list :ready ready :issues (append ready issues) :started (float-time))))
                               (with-current-buffer (agent-workspace--issues-buffer project)
                                 (setq agent-workspace--issues-data data))
                               (agent-workspace--run-hook agent-workspace--issues-fetched-handlers 'agent-workspace-issues-fetched-functions project data))))
                  (feed (lambda () (with-current-buffer (agent-workspace--room-buffer project) (buffer-string)))))
              (agent-workspace-create :role "investigator" :name "sam")
              (agent-workspace-open t)
              (funcall fetched (list (list :id "demo-3" :title "Fix it" :role "builder" :status 'ready :type "bug")))
              (should (string-search "demo-3 is ready for the builders: ken is free" (funcall feed)))
              (should (string-search "[Give it to ken]" (funcall feed)))
              (funcall fetched (list (list :id "demo-3" :title "Fix it" :role "builder" :status 'ready :type "bug")))
              (should (= 1 (with-temp-buffer (insert (funcall feed)) (count-matches "demo-3 is ready" (point-min) (point-max)))))
              (agent-workspace-offer-take project "demo-3" "ken")
              (agent-workspace-test-settled)
              (should (equal (car sent) (list "ken" (agent-workspace-issue-prompt "demo-3" "Fix it"))))
              (should (equal (agent-workspace-agent-issue ken) "demo-3"))
              (should (equal (agent-workspace-agent-branch ken) "fix/demo-3-fix"))
              (should-not (string-search "[Give it to ken]" (funcall feed)))
              (funcall fetched nil (list (list :id "demo-3" :status 'in_progress :assignee "ken")))
              (should-not (string-search "[Give it to ken]" (funcall feed)))
              (should (equal (agent-workspace-agent-issue ken) "demo-3"))
              ;; No builder free: offered once he is. He closed demo-3: on none.
              (agent-workspace--set-state ken 'working)
              (funcall fetched (list (list :id "demo-4" :title "More" :role "builder" :status 'ready))
                       (list (list :id "demo-3" :status 'closed :assignee "ken")))
              (should-not (agent-workspace-agent-issue ken))
              (should-not (string-search "demo-4 is ready" (funcall feed)))
              (agent-workspace--set-state ken 'done)
              (should (string-search "demo-4 is ready for the builders: ken is free" (funcall feed)))
              ;; Looping, he takes them himself: none offered.
              (setf (agent-workspace-agent-loop ken) t)
              (funcall fetched (list (list :id "demo-5" :title "Loop it" :role "builder" :status 'ready)))
              (should-not (string-search "demo-5 is ready" (funcall feed)))
              (setf (agent-workspace-agent-loop ken) nil)
              ;; Ready for the builders again (back after a review's
              ;; changes): offered again (doom-pbk.170).
              (funcall fetched (list (list :id "demo-3" :title "Fix it" :role "builder" :status 'ready :type "bug")))
              (should (= 2 (with-temp-buffer (insert (funcall feed))
                                             (count-matches "demo-3 is ready for the builders: ken is free"
                                                            (point-min) (point-max))))))
          (when (agent-workspace--app project) (agent-workspace--close-app project))
          (agent-workspace-close-all))))))

(ert-deftest agent-workspace-handover/an-agent-s-issue-once-it-isn-t-its ()
  "An agent's issue as bd has it, its loop on or off: handed on and claimed
by another, the issue's row that agent's at once, and once fetched it's
forgotten; closed, unassigned (handed on, given back), gone from bd: the
same; still its (in progress, or handed back to it): kept. A fetch started
before it got the issue: nothing forgotten (doom-pbk.152)."
  (let* ((project (agent-workspace-test-handover--dir "mine"))
         (ada (agent-workspace-test-handover--agent project "ada" "builder"))
         (kim (agent-workspace-test-handover--agent project "kim" "reviewer"))
         (ken (agent-workspace-test-handover--agent project "ken" "builder")))
    (agent-workspace-test-handover--crew project (list ada kim ken)
      (cl-flet ((fetched (&rest issues)
                  (agent-workspace--issues-mine-h project (list :started (+ (float-time) 1) :issues issues))))
        (dolist (agent (list ada ken)) (agent-workspace--note-issue agent "t-1"))
        ;; kim claimed it: its row hers, before any fetch.
        (should (eq (agent-workspace--issue-agent project '(:id "t-1" :assignee "kim")) kim))
        (should (eq (agent-workspace--issue-agent project '(:id "t-1" :assignee "you")) ada))
        ;; A fetch from before they got it: kept.
        (agent-workspace--issues-mine-h project (list :started (- (float-time) 60) :issues nil))
        (should (equal (agent-workspace-agent-issue ada) "t-1"))
        ;; Another's: forgotten; its own (handed back, open): kept.
        (agent-workspace--note-issue ken "t-2")
        (fetched '(:id "t-1" :status in_progress :assignee "kim") '(:id "t-2" :status open :assignee "ken"))
        (should-not (agent-workspace-agent-issue ada))
        (should (equal (agent-workspace-agent-issue ken) "t-2"))
        (dolist (issue '((:id "t-2" :status closed :assignee "ken")
                         (:id "t-2" :status open :assignee nil)
                         nil))
          (agent-workspace--note-issue ken "t-2")
          (apply #'fetched (and issue (list issue)))
          (should-not (agent-workspace-agent-issue ken)))))))

(ert-deftest agent-workspace-handover/one-assigned-offered-to-its-agent ()
  "A ready issue you assigned to ken (open) is offered to
him once he's free, not to another builder; taken, its button goes
\(doom-pbk.58)."
  (let* ((project (agent-workspace-test-handover--project "back"))
         (default-directory project)
         (sent nil))
    (agent-workspace-test-frame-size 220 40)
    (cl-letf (((symbol-function 'agent-workspace--start)
               (lambda (agent)
                 (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                   (with-current-buffer buffer (setq agent-workspace--agent agent))
                   (setf (agent-workspace-agent-buffer agent) buffer)
                   (agent-workspace--set-state agent 'desk)
                   buffer)))
              ((symbol-function 'agent-workspace--stop)
               (lambda (agent state &rest _)
                 (when (buffer-live-p (agent-workspace-agent-buffer agent))
                   (kill-buffer (agent-workspace-agent-buffer agent)))
                 (setf (agent-workspace-agent-buffer agent) nil)
                 (agent-workspace--set-state agent state)
                 nil))
              ((symbol-function 'agent-workspace--issues-refresh) #'ignore)
              ((symbol-function 'agent-workspace-send)
               (lambda (agent text &rest _) (push (list (agent-workspace-agent-name agent) text) sent) 'sent)))
      (unwind-protect
          (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
                 (ken (agent-workspace-create :role "builder" :name "ken"))
                 (feed (lambda () (with-current-buffer (agent-workspace--room-buffer project) (buffer-string))))
                 (fetched (lambda ()
                            (let ((data (list :ready (list (list :id "demo-7" :title "Changes asked" :role "builder"
                                                                 :status 'ready :type "task" :assignee "ken")))))
                              (with-current-buffer (agent-workspace--issues-buffer project)
                                (setq agent-workspace--issues-data data))
                              (agent-workspace--run-hook agent-workspace--issues-fetched-handlers 'agent-workspace-issues-fetched-functions project data)))))
            (ignore ada)
            (agent-workspace-open t)
            ;; ken working: not offered, not to ada either.
            (agent-workspace--set-state ken 'working)
            (funcall fetched)
            (should-not (string-search "demo-7" (funcall feed)))
            ;; Free: offered to him.
            (agent-workspace--set-state ken 'done)
            (should (string-search "demo-7 is assigned to ken, free now" (funcall feed)))
            (should (string-search "[Give it to ken]" (funcall feed)))
            (agent-workspace-offer-take project "demo-7" "ken")
            (agent-workspace-test-settled)
            (should (equal (car sent) (list "ken" (agent-workspace-issue-prompt "demo-7" "Changes asked"))))
            (should-not (string-search "[Give it to ken]" (funcall feed))))
        (when (agent-workspace--app project) (agent-workspace--close-app project))
        (agent-workspace-close-all)))))

(ert-deftest agent-workspace-handover/offered-again-to-the-next-role ()
  "demo-1 offered to ken, a builder; handed to the reviewers: offered to
rita, free; ken's old button gone, not coming back (doom-pbk.62)."
  (let* ((project (agent-workspace-test-handover--project "next-role"))
         (default-directory project))
    (agent-workspace-test-frame-size 220 40)
    (cl-letf (((symbol-function 'agent-workspace--start)
               (lambda (agent)
                 (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                   (with-current-buffer buffer (setq agent-workspace--agent agent))
                   (setf (agent-workspace-agent-buffer agent) buffer)
                   (agent-workspace--set-state agent 'desk)
                   buffer)))
              ((symbol-function 'agent-workspace--stop)
               (lambda (agent state &rest _)
                 (when (buffer-live-p (agent-workspace-agent-buffer agent))
                   (kill-buffer (agent-workspace-agent-buffer agent)))
                 (setf (agent-workspace-agent-buffer agent) nil)
                 (agent-workspace--set-state agent state)
                 nil))
              ((symbol-function 'agent-workspace--issues-refresh) #'ignore))
      (unwind-protect
          (let* ((ken (agent-workspace-create :role "builder" :name "ken"))
                 (rita (agent-workspace-create :role "reviewer" :name "rita"))
                 (feed (lambda () (with-current-buffer (agent-workspace--room-buffer project) (buffer-string))))
                 (fetched (lambda (role)
                            (let ((data (list :ready (list (list :id "demo-1" :title "Lexer" :role role
                                                                 :status 'ready :type "task")))))
                              (with-current-buffer (agent-workspace--issues-buffer project)
                                (setq agent-workspace--issues-data data))
                              (agent-workspace--run-hook agent-workspace--issues-fetched-handlers 'agent-workspace-issues-fetched-functions project data)))))
            (ignore ken rita)
            (agent-workspace-open t)
            (funcall fetched "builder")
            (should (string-search "demo-1 is ready for the builders: ken is free" (funcall feed)))
            (should (string-search "[Give it to ken]" (funcall feed)))
            ;; Handed to the reviewers.
            (funcall fetched "reviewer")
            (should (string-search "demo-1 is ready for the reviewers: rita is free" (funcall feed)))
            (should (string-search "[Give it to rita]" (funcall feed)))
            (should-not (string-search "[Give it to ken]" (funcall feed))))
        (when (agent-workspace--app project) (agent-workspace--close-app project))
        (agent-workspace-close-all)))))

(ert-deftest agent-workspace-handover/nothing-handed-on-while-agents-may-not-talk ()
  "Agents may not talk (`agent-workspace-agents-talk' nil): a role handing
on is told to hand nothing on, only to tell the user, not how to hand on;
one handing to nobody, nothing."
  (let* ((project (agent-workspace-test-handover--dir "never"))
         (investigator (agent-workspace-test-handover--agent project "sam" "investigator"))
         (scribe (agent-workspace-test-handover--agent project "liz" "scribe"))
         (agent-workspace-agents-talk nil))
    (let ((told (agent-workspace--handover-context investigator)))
      (should (string-search "hand nothing on" told))
      (should (string-search "tell the user what you did" told))
      (should-not (string-search "--add-label" told)))
    (should-not (agent-workspace--handover-context scribe))
    (let ((text (let ((agent-workspace--starting investigator)) (agent-workspace-agent-context))))
      (should (string-search "hand nothing on" text))
      (should-not (string-search "Work moves between roles" text)))))

(provide 'agent-workspace-handover-tests)

;;; agent-workspace-handover-tests.el ends here
