;;; agent-workspace-request-take-tests.el --- Tests for Agent workspace: an issue taken, a repository added  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-request-take.el: an issue the user asked an agent to work
;; on, given to it as they would; refused, nothing changed, while it holds
;; another, or another agent has that one.  A repository's label added to the
;; issue it holds, and its worktree of it made, if its role has it.  Issues on
;; the stand-in bd; agents as records, what they're given stood in for.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-take--bd (actor &rest args)
  "Bd run with ARGS as ACTOR."
  (let ((process-environment (cons (concat "BEADS_ACTOR=" actor) process-environment)))
    (apply #'agent-workspace-test--call "bd" args)))

(defun agent-workspace-test-take--now (id)
  "Issue ID now: its status, its assignee, its labels sorted."
  (let ((issue (agent-workspace--bd-issue
                (cons 0 (with-output-to-string
                          (with-current-buffer standard-output
                            (call-process "bd" nil t nil "show" id "--json")))))))
    (list (alist-get 'status issue) (alist-get 'assignee issue)
          (sort (copy-sequence (alist-get 'labels issue)) #'string<))))

(defun agent-workspace-test-take--reply (function agent what)
  "The reply to AGENT's FUNCTION, called for WHAT, as the script prints it."
  (let ((reply nil) (text-quoting-style 'grave))
    (funcall function agent what (lambda (got) (setq reply got)))
    (should (agent-workspace-test-wait-for (lambda () reply)))
    (should (json-serialize reply))
    reply))

(defun agent-workspace-test-take--refused (function agent what)
  "Why AGENT's FUNCTION for WHAT is refused."
  (let ((reply (agent-workspace-test-take--reply function agent what)))
    (should (eq (plist-get reply :ok) :false))
    (plist-get reply :error)))

(defun agent-workspace-test-take--git (dir &rest args)
  "Run git with ARGS in DIR; its output."
  (let ((default-directory dir))
    (with-temp-buffer
      (unless (eql 0 (apply #'call-process "git" nil t nil args))
        (error "git %S: %s" args (buffer-string)))
      (string-trim (buffer-string)))))

(defun agent-workspace-test-take--repository (name)
  "A git repository in a temp folder named NAME, with a commit on main."
  (let ((dir (file-name-as-directory
              (expand-file-name name (file-truename (make-temp-file (agent-workspace-test-tmp-file "take-") t))))))
    (make-directory dir)
    (agent-workspace-test-take--git dir "init" "-q" "-b" "main")
    (let ((default-directory dir)) (agent-workspace-test-git-user))
    (agent-workspace-test-take--git dir "commit" "-q" "--allow-empty" "-m" "first")
    dir))

(defmacro agent-workspace-test-take (&rest body)
  "BODY in a project, `project', beside the repositories `ui' and `flow'.
Its crew: ken, a builder, whose role lists ui; pat, a planner, whose role
lists none; liz, a keeper, whose role lists flow.  What's posted in the room
is in `posts', the latest first."
  (declare (indent 0))
  `(agent-workspace-test-with-stand-in-bd
     (let* ((project (agent-workspace-test-take--repository "project"))
            (ui (agent-workspace-test-take--repository "ui"))
            (flow (agent-workspace-test-take--repository "flow"))
            (default-directory project)
            (roles `(("builder" :name "builder" :labels ("build")
                      :repositories ((:label "lib-ui" :name "ui" :path ,ui)))
                     ("planner" :name "planner" :labels ("plan") :deny ("Edit" "Write"))
                     ("keeper" :name "keeper" :labels ("keep")
                      :repositories ((:label "lib-flow" :name "flow" :path ,flow)))))
            (agent-workspace-role-function (lambda (_project name) (cdr (assoc name roles))))
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--room-moves (make-hash-table :test #'equal))
            (posts nil)
            (ken (agent-workspace--make-agent :name "ken" :role "builder" :project project :state 'working))
            (pat (agent-workspace--make-agent :name "pat" :role "planner" :project project :state 'working))
            (liz (agent-workspace--make-agent :name "liz" :role "keeper" :project project :state 'working)))
       (ignore pat liz)
       (puthash project (list ken pat liz) agent-workspace--crews)
       (agent-workspace-test-stand-in-bd-init)
       (cl-letf (((symbol-function 'agent-workspace-roles) (lambda (&optional _) roles))
                 ((symbol-function 'agent-workspace-flows) #'ignore)
                 ((symbol-function 'agent-workspace-room-post) (lambda (_project &rest entry) (push entry posts)))
                 ((symbol-function 'agent-workspace--issues-refresh-soon) #'ignore)
                 ((symbol-function 'message) #'ignore))
         ,@body))))

;; ====== AN ISSUE TAKEN ======

(ert-deftest agent-workspace-request-take/given-as-you-give-it ()
  "Given to the agent that asks, as t does; said in the room; told to end its
turn.  bd or git refusing it: why, as it's said."
  (agent-workspace-test-take
    (agent-workspace-test-take--bd "sam" "create" "--title" "Lexer" "--labels" "build" "--type" "bug")
    (let ((given nil) (answer '(queued nil)))
      (cl-letf (((symbol-function 'agent-workspace-give-issue)
                 (lambda (agent id title type then)
                   (setq given (list (agent-workspace-agent-name agent) id title type))
                   (apply then answer))))
        (let ((reply (agent-workspace-test-take--reply #'agent-workspace-take ken "demo-1")))
          (should (equal given '("ken" "demo-1" "Lexer" "bug")))
          (should (equal (list (plist-get reply :ok) (plist-get reply :issue) (plist-get reply :title) (plist-get reply :prompt))
                         '(t "demo-1" "Lexer" "queued")))
          (should (string-search "End your turn now" (plist-get reply :next)))
          (should (equal (plist-get (car posts) :text) "took demo-1, as you asked it to")))
        (setq answer '(nil "demo-1 not given to ken: its worktree has changes not committed"))
        (should (equal (agent-workspace-test-take--refused #'agent-workspace-take ken "demo-1") (cadr answer)))
        (should (= (length posts) 1))))))

(ert-deftest agent-workspace-request-take/refused ()
  "Holding another, whatever the crew thinks it holds; its own already;
another agent's, in progress or handed back to it; closed, an epic, none such:
refused, nothing given or changed.  One it finished meanwhile doesn't count."
  (agent-workspace-test-take
    (agent-workspace-test-take--bd "sam" "create" "--title" "Lexer" "--labels" "build")
    (agent-workspace-test-take--bd "sam" "create" "--title" "Parser" "--labels" "build")
    (agent-workspace-test-take--bd "sam" "create" "--title" "All" "--type" "epic")
    (agent-workspace-test-take--bd "ken" "update" "demo-1" "--claim")
    (let ((given nil))
      (cl-letf (((symbol-function 'agent-workspace-give-issue)
                 (lambda (_agent id _title _type then) (push id given) (funcall then 'queued nil))))
        (cl-flet ((refused (agent id) (agent-workspace-test-take--refused #'agent-workspace-take agent id)))
          (let ((why (refused ken "demo-2")))
            (should (string-prefix-p "demo-2 not taken: you hold demo-1, and an agent holds one issue at a time." why))
            (should (string-search "finish --outcome hand-back" why)))
          (should (equal (refused liz "demo-1") "demo-1 not taken: it's ken's. Nothing changed: tell the user"))
          (agent-workspace-test-take--bd "sam" "update" "demo-2" "--assignee" "ken")
          (should (string-prefix-p "demo-2 not taken: it's ken's." (refused liz "demo-2")))
          (should (equal (refused liz "demo-3") "demo-3 is an epic: give one of its issues"))
          (should (equal (refused liz "demo-9") "No issue demo-9 here"))
          (setf (agent-workspace-agent-issue ken) "demo-1")
          (should (string-prefix-p "You hold demo-1 already" (refused ken "demo-1")))
          (should-not given)
          (should (equal (agent-workspace-test-take--now "demo-1") '("in_progress" "ken" ("build"))))
          (should (equal (agent-workspace-test-take--now "demo-2") '("open" "ken" ("build"))))
          ;; Finished, the crew's issues not fetched since.
          (agent-workspace-test-take--bd "ken" "close" "demo-1")
          (should (equal (refused liz "demo-1") "demo-1 is closed"))
          (should (eq (plist-get (agent-workspace-test-take--reply #'agent-workspace-take ken "demo-2") :ok) t))
          (should (equal given '("demo-2"))))))))

;; ====== A REPOSITORY ADDED ======

(ert-deftest agent-workspace-request-take/a-repository-and-its-worktree ()
  "The label on the issue it holds, still its own, said once; its worktree
made on the issue's branch, the reply saying where; asked again, the same.
A fetch after makes and says nothing more."
  (agent-workspace-test-take
    (agent-workspace-test-take--bd "sam" "create" "--title" "Lexer" "--labels" "build")
    (agent-workspace-test-take--bd "ken" "update" "demo-1" "--claim")
    (setf (agent-workspace-agent-issue ken) "demo-1")
    (puthash ken '("demo-1" "build") agent-workspace--repositories-labels)
    (let* ((reply (agent-workspace-test-take--reply #'agent-workspace-add-repository ken "ui"))
           (dir (plist-get reply :worktree)))
      (should (equal (list (plist-get reply :ok) (plist-get reply :issue) (plist-get reply :label) (plist-get reply :why))
                     '(t "demo-1" "lib-ui" :null)))
      (should (equal (agent-workspace-test-take--now "demo-1") '("in_progress" "ken" ("build" "lib-ui"))))
      (should (equal dir (directory-file-name (agent-workspace-repository-worktree ken "ui"))))
      (should (equal (agent-workspace-test-take--git dir "branch" "--show-current") "task/demo-1-lexer"))
      (should (equal (plist-get reply :branch) "task/demo-1-lexer"))
      (should (string-search (abbreviate-file-name dir) (plist-get reply :next)))
      (should (equal (mapcar (lambda (post) (plist-get post :text)) posts)
                     '("has its worktree of ui now: demo-1 got the label lib-ui" "added the label lib-ui to demo-1")))
      (should (equal (plist-get (agent-workspace-test-take--reply #'agent-workspace-add-repository ken "ui") :worktree) dir))
      (should-not (seq-difference '("build" "lib-ui") (cdr (gethash ken agent-workspace--repositories-labels))))
      (cl-letf (((symbol-function 'agent-workspace--repositories-added) (lambda (&rest _) (ert-fail "Added again"))))
        (agent-workspace--repositories-fetched-h
         project (list :started (1+ (float-time))
                       :issues '((:id "demo-1" :status in_progress :labels ("build" "lib-ui")))))))))

(ert-deftest agent-workspace-request-take/a-repository-without-a-worktree ()
  "Its role has none, another's lists it: the label alone.  Its worktree can't
be had: the label, and why; the next fetch tries again, not telling it twice."
  (agent-workspace-test-take
    (agent-workspace-test-take--bd "sam" "create" "--title" "Lexer" "--labels" "plan")
    (agent-workspace-test-take--bd "pat" "update" "demo-1" "--claim")
    (let ((reply (agent-workspace-test-take--reply #'agent-workspace-add-repository pat "ui")))
      (should (equal (list (plist-get reply :ok) (plist-get reply :worktree) (plist-get reply :why)) '(t :null :null)))
      (should (string-search "you get no worktree" (plist-get reply :next)))
      (should (equal (agent-workspace-test-take--now "demo-1") '("in_progress" "pat" ("lib-ui" "plan")))))
    (agent-workspace-test-take--bd "sam" "create" "--title" "Parser" "--labels" "build")
    (agent-workspace-test-take--bd "ken" "update" "demo-2" "--claim")
    (setf (agent-workspace-agent-issue ken) "demo-2")
    (puthash ken '("demo-2" "build") agent-workspace--repositories-labels)
    ;; The issue's branch is checked out in the repository itself.
    (agent-workspace-test-take--git ui "switch" "-q" "-c" "task/demo-2-parser")
    (let ((reply (agent-workspace-test-take--reply #'agent-workspace-add-repository ken "ui"))
          (fetched (lambda ()
                     (agent-workspace--repositories-fetched-h
                      project (list :started (1+ (float-time))
                                    :issues '((:id "demo-2" :title "Parser" :type "task" :status in_progress
                                                   :labels ("build" "lib-ui")))))))
          (told nil))
      (should (equal (list (plist-get reply :ok) (plist-get reply :worktree)) '(t :null)))
      (should (string-search "is checked out in" (plist-get reply :why)))
      (should (equal (agent-workspace-test-take--now "demo-2") '("in_progress" "ken" ("build" "lib-ui"))))
      (cl-letf (((symbol-function 'agent-workspace--repositories-tell) (lambda (_agent text) (push text told))))
        (funcall fetched)
        (should-not told)
        (agent-workspace-test-take--git ui "switch" "-q" "main")
        (funcall fetched)
        (should (= (length told) 1))
        (should (file-directory-p (agent-workspace-repository-worktree ken "ui")))))))

(ert-deftest agent-workspace-request-take/a-repository-refused ()
  "One no role lists, naming those there are; holding no issue, or several;
taken from it meanwhile: nothing changed."
  (agent-workspace-test-take
    (let ((text-quoting-style 'grave))
      (should (equal (cadr (should-error (agent-workspace-add-repository ken "nope" #'ignore) :type 'user-error))
                     "No role of this project lists a repository nope: ui, flow")))
    (cl-flet ((refused () (agent-workspace-test-take--refused #'agent-workspace-add-repository ken "ui")))
      (should (string-prefix-p "You hold no issue" (refused)))
      (dolist (title '("Lexer" "Parser"))
        (agent-workspace-test-take--bd "sam" "create" "--title" title "--labels" "build"))
      (agent-workspace-test-take--bd "ken" "update" "demo-1" "--claim")
      (let ((ask (symbol-function 'agent-workspace--bd-ask)))
        (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                   (lambda (project actor args callback)
                     (when (equal (car args) "update")
                       (agent-workspace-test-take--bd "sam" "update" "demo-1" "--assignee" "bob"))
                     (funcall ask project actor args callback))))
          (should (string-search "demo-1 is no longer yours" (refused)))))
      (should (equal (agent-workspace-test-take--now "demo-1") '("in_progress" "bob" ("build"))))
      (agent-workspace-test-take--bd "sam" "update" "demo-1" "--assignee" "ken")
      (agent-workspace-test-take--bd "ken" "update" "demo-2" "--claim")
      (should (string-prefix-p "You hold 2 issues (" (refused)))
      (should-not posts))))

(ert-deftest agent-workspace-request-take/a-label-on-an-issue-changed-meanwhile ()
  "A note added as it's labelled: read again, and labelled, still its own."
  (agent-workspace-test-take
    (agent-workspace-test-take--bd "sam" "create" "--title" "Lexer" "--labels" "plan")
    (agent-workspace-test-take--bd "pat" "update" "demo-1" "--claim")
    (let ((ask (symbol-function 'agent-workspace--bd-ask)) (noted nil))
      (cl-letf (((symbol-function 'agent-workspace--bd-ask)
                 (lambda (project actor args callback)
                   (when (and (equal (car args) "update") (not noted))
                     (setq noted t)
                     (agent-workspace-test-take--bd "sam" "update" "demo-1" "--append-notes" "Look"))
                   (funcall ask project actor args callback))))
        (should (eq (plist-get (agent-workspace-test-take--reply #'agent-workspace-add-repository pat "flow") :ok) t))))
    (should (equal (agent-workspace-test-take--now "demo-1") '("in_progress" "pat" ("lib-flow" "plan"))))))

(provide 'agent-workspace-request-take-tests)

;;; agent-workspace-request-take-tests.el ends here
