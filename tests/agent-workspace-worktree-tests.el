;;; agent-workspace-worktree-tests.el --- Tests for Agent workspace: worktree  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-worktree.el and names.el: every agent's own git
;; worktree, named after it (.agent-shell/worktrees/ROLE-NAME, agent/NAME, its lock's
;; reason), in throwaway git repositories; a branch there for each piece of
;; its work (an issue's, TYPE/ID from the main branch, renamed by its agent
;; once; a prompt's at rest;
;; taken from another agent; at rest, kept at the main branch's tip as each
;; turn starts; refused over changes not committed); forgetting
;; it without losing work, on any of its branches; reviewing and merging a
;; branch (deleted after, the agent at rest); a crew's project found from
;; them; its name on it in Emacs (the project's name, the mode line, its
;; tabs).
;; run.sh: slow (~50 s: git worktrees).

;;; Code:

(require 'agent-workspace-test-helper)

;; Required by the test that needs it, when it's there: not to compile.
(declare-function projectile-default-project-name "projectile")

;; Git as git is, not as your ~/.gitconfig has it (hooks, signing...); its
;; commits and merges made as a test user (no identity guessed: on Linux,
;; root@host fails).
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")
(dolist (var '("GIT_AUTHOR_NAME" "GIT_COMMITTER_NAME")) (setenv var "Test"))
(dolist (var '("GIT_AUTHOR_EMAIL" "GIT_COMMITTER_EMAIL")) (setenv var "test@example.com"))

;; ====== HELPERS ======

(defun agent-workspace-test-worktree--git (&rest args)
  "Run git with ARGS in `default-directory'; its output."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process "git" nil t nil args))
      (error "git %S: %s" args (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-test-worktree--commit (message)
  "Commit what's staged, MESSAGE."
  (agent-workspace-test-worktree--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" message))

(defun agent-workspace-test-worktree--project (name &optional gitignore)
  "A git repository NAME in the temp folder, with a commit (GITIGNORE: a
.gitignore with it): its folder (its true name)."
  (let ((dir (file-name-as-directory (expand-file-name (concat "aww/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "init" "-q" "-b" "main")
      (write-region "hello\n" nil (expand-file-name "README" dir))
      (when gitignore (write-region gitignore nil (expand-file-name ".gitignore" dir)))
      (agent-workspace-test-worktree--git "add" ".")
      (agent-workspace-test-worktree--commit "first"))
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-worktree--agent (project name)
  "An agent NAME of PROJECT's crew (a record: no session)."
  (agent-workspace--make-agent :name name :role "builder" :colour "blue" :project project))

(defun agent-workspace-test-worktree--exclude (project)
  "PROJECT's info/exclude."
  (let ((file (expand-file-name ".git/info/exclude" project)))
    (if (file-exists-p file)
        (with-temp-buffer (insert-file-contents file) (buffer-string))
      "")))

;; ====== MAKING ONE ======

(defun agent-workspace-test-worktree--dir (name)
  "A new, empty folder NAME in the temp folder (its true name)."
  (let ((dir (file-name-as-directory (expand-file-name (concat "aww/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-worktree--porcelain (project)
  "git worktree list --porcelain in PROJECT."
  (let ((default-directory project)) (agent-workspace-test-worktree--git "worktree" "list" "--porcelain")))

(defun agent-workspace-test-worktree--change (dir file text &optional message)
  "FILE in DIR now holds TEXT; MESSAGE: committed with it."
  (let ((default-directory dir))
    (write-region text nil file)
    (when message
      (agent-workspace-test-worktree--git "add" file)
      (agent-workspace-test-worktree--commit message))))

(defun agent-workspace-test-worktree--read (file)
  "FILE's text."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(defun agent-workspace-test-worktree--head (dir)
  "The branch the worktree DIR is on."
  (let ((default-directory dir)) (agent-workspace-test-worktree--git "branch" "--show-current")))

(defun agent-workspace-test-worktree--rev (project ref)
  "REF's commit in PROJECT."
  (let ((default-directory project)) (agent-workspace-test-worktree--git "rev-parse" ref)))

(defun agent-workspace-test-worktree--branches (project)
  "PROJECT's branches, sorted."
  (let ((default-directory project))
    (sort (split-string (agent-workspace-test-worktree--git "for-each-ref" "--format=%(refname:short)" "refs/heads/") "\n" t)
          #'string<)))

(defun agent-workspace-test-worktree--turn (agent prompt)
  "AGENT's turn starts with PROMPT, as agent-shell says it (input-submitted),
the turn before it over (working still, it would be a steer into it)."
  (when (memq (agent-workspace-agent-state agent) '(working hand))
    (setf (agent-workspace-agent-state agent) 'desk))
  (agent-workspace--event agent `((:event . input-submitted) (:data (:prompt . ,prompt)))))

(defmacro agent-workspace-test-worktree--merging (&rest body)
  "BODY, git's merges made as a test user (no ~/.gitconfig here)."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'process-file)
              (let ((process-file (symbol-function 'process-file)))
                (lambda (program &optional infile buffer display &rest args)
                  (apply process-file program infile buffer display
                         (if (equal (car args) "merge")
                             (append '("-c" "user.name=Test" "-c" "user.email=test@example.com") args)
                           args))))))
     ,@body))

(defmacro agent-workspace-test-worktree--saying (said &rest body)
  "BODY, its messages pushed onto SAID, a variable."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'message)
              (lambda (format &rest args) (push (apply #'format format args) ,said))))
     ,@body))

(defmacro agent-workspace-test-worktree--with-crew (project agents &rest body)
  "BODY with AGENTS (records) PROJECT's crew."
  (declare (indent 2))
  `(let ((agent-workspace--crews (make-hash-table :test #'equal)))
     (puthash ,project ,agents agent-workspace--crews)
     ,@body))

(ert-deftest agent-workspace-worktree/made-named-after-it ()
  "Its worktree: .agent-shell/worktrees/ROLE-NAME, on a new branch agent/NAME
from the project's HEAD; the project's checkout untouched."
  (let* ((project (agent-workspace-test-worktree--project "made"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (should (equal dir (expand-file-name ".agent-shell/worktrees/builder-ada/" project)))
    (should (equal (agent-workspace-agent-worktree agent) dir))
    (should (equal (agent-workspace-agent-branch agent) "agent/ada"))
    (should (file-exists-p (expand-file-name "README" dir)))
    (let ((default-directory dir))
      (should (equal (agent-workspace-test-worktree--git "branch" "--show-current") "agent/ada")))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "branch" "--show-current") "main"))
      ;; Nothing new in the project: .agent-shell/ kept out of git.
      (should (equal (agent-workspace-test-worktree--git "status" "--porcelain") ""))
      (should (equal (agent-workspace-test-worktree--git "rev-parse" "agent/ada") (agent-workspace-test-worktree--git "rev-parse" "main"))))))

(ert-deftest agent-workspace-worktree/kept-out-of-git ()
  ".agent-shell/ goes in the repository's info/exclude once, when no
.gitignore keeps it out; with one that does, nothing is added."
  (let ((project (agent-workspace-test-worktree--project "exclude")))
    (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))
    (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "grace"))
    (should (= (cl-count "/.agent-shell/" (split-string (agent-workspace-test-worktree--exclude project) "\n") :test #'equal) 1))
    ;; In the agent's worktree too (it shares info/exclude).
    (let ((default-directory (expand-file-name ".agent-shell/worktrees/builder-ada/" project)))
      (make-directory ".agent-shell/transcripts" t)
      (write-region "x" nil ".agent-shell/transcripts/a.md")
      (should (equal (agent-workspace-test-worktree--git "status" "--porcelain") ""))))
  (let ((project (agent-workspace-test-worktree--project "ignored" "/.agent-shell/\n")))
    (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))
    (should-not (string-search ".agent-shell" (agent-workspace-test-worktree--exclude project)))))

(ert-deftest agent-workspace-worktree/reused ()
  "There already: reused as it is, its work kept."
  (let* ((project (agent-workspace-test-worktree--project "reused"))
         (dir (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))))
    (write-region "work in progress\n" nil (expand-file-name "wip" dir))
    (should (equal (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada")) dir))
    (should (file-exists-p (expand-file-name "wip" dir)))))

(ert-deftest agent-workspace-worktree/its-branch-reused ()
  "Its folder gone (removed, or deleted by hand), its branch is checked out
again, with its commits."
  (let* ((project (agent-workspace-test-worktree--project "branch"))
         (dir (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))))
    (let ((default-directory dir))
      (write-region "done\n" nil "work")
      (agent-workspace-test-worktree--git "add" "work")
      (agent-workspace-test-worktree--commit "ada's work"))
    ;; Deleted by hand: still registered with git.
    (delete-directory dir t)
    (should (equal (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada")) dir))
    (should (file-exists-p (expand-file-name "work" dir)))
    ;; Removed with git (locked: forced twice).
    (let ((default-directory project))
      (agent-workspace-test-worktree--git "worktree" "remove" "-f" "-f" (directory-file-name dir)))
    (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))
    (should (file-exists-p (expand-file-name "work" dir)))))

(ert-deftest agent-workspace-worktree/git-s-refusal-said ()
  "git refusing: a user error with what it said."
  (let* ((project (agent-workspace-test-worktree--project "refused"))
         (agent (agent-workspace-test-worktree--agent project "ada")))
    ;; A file where its folder goes.
    (make-directory (expand-file-name ".agent-shell/worktrees/" project) t)
    (write-region "" nil (expand-file-name ".agent-shell/worktrees/builder-ada" project))
    (should-error (agent-workspace-worktree-ensure agent) :type 'user-error)))

(ert-deftest agent-workspace-worktree/renamed ()
  "Renamed: its worktree moved and its branch renamed, its work kept; its
role changed: moved, its branch as it was."
  (let* ((project (agent-workspace-test-worktree--project "renamed"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (write-region "wip\n" nil (expand-file-name "wip" dir))
    (agent-workspace-worktree-move agent "grace" "builder")
    (let ((new (expand-file-name ".agent-shell/worktrees/builder-grace/" project)))
      (should (equal (agent-workspace-agent-worktree agent) new))
      (should (equal (agent-workspace-agent-branch agent) "agent/grace"))
      (should-not (file-exists-p dir))
      (should (file-exists-p (expand-file-name "wip" new)))
      (let ((default-directory new))
        (should (equal (agent-workspace-test-worktree--git "branch" "--show-current") "agent/grace")))
      (let ((default-directory project))
        (should-not (string-search "agent/ada" (agent-workspace-test-worktree--git "branch" "--list"))))
      ;; A reviewer now.
      (agent-workspace-worktree-move agent "grace" "reviewer")
      (let ((moved (expand-file-name ".agent-shell/worktrees/reviewer-grace/" project)))
        (should (equal (agent-workspace-agent-worktree agent) moved))
        (should (equal (agent-workspace-agent-role agent) "reviewer"))
        (should (equal (agent-workspace-agent-branch agent) "agent/grace"))
        (should-not (file-exists-p new))
        (should (file-exists-p (expand-file-name "wip" moved)))
        (should (string-search "locked agent grace (reviewer)" (agent-workspace-test-worktree--porcelain project)))))))

(ert-deftest agent-workspace-worktree/named-otherwise-moved ()
  "A worktree on its branch named as before (worktrees/NAME), or for its
role before (crew.json edited): moved to ROLE-NAME as its agent starts, its
work kept, locked as it. Its branch checked out outside the agents' folder
\(yours): never moved, git's refusal said."
  (let* ((project (agent-workspace-test-worktree--project "before"))
         (old (expand-file-name ".agent-shell/worktrees/ada/" project)))
    (let ((default-directory project))
      (make-directory (expand-file-name ".agent-shell/worktrees/" project) t)
      (agent-workspace-test-worktree--git "worktree" "add" "-q" "-b" "agent/ada" (directory-file-name old) "HEAD")
      (agent-workspace-test-worktree--git "worktree" "lock" "--reason" "agent ada (builder), crew of before" (directory-file-name old)))
    (write-region "wip\n" nil (expand-file-name "wip" old))
    (let* ((agent (agent-workspace-test-worktree--agent project "ada"))
           (dir (agent-workspace-worktree-ensure agent)))
      (should (equal dir (expand-file-name ".agent-shell/worktrees/builder-ada/" project)))
      (should-not (file-exists-p old))
      (should (file-exists-p (expand-file-name "wip" dir)))
      (should (string-search "locked agent ada (builder)" (agent-workspace-test-worktree--porcelain project)))
      ;; Its role changed in crew.json meanwhile.
      (setf (agent-workspace-agent-role agent) "reviewer")
      (let ((moved (agent-workspace-worktree-ensure agent)))
        (should (equal moved (expand-file-name ".agent-shell/worktrees/reviewer-ada/" project)))
        (should (file-exists-p (expand-file-name "wip" moved)))
        (should-not (file-exists-p dir))))
    ;; Its branch checked out outside the agents' folder.
    (let ((yours (expand-file-name "aww/yours/" agent-workspace-test-tmp)))
      (when (file-exists-p yours) (delete-directory yours t))
      (let ((default-directory project))
        (agent-workspace-test-worktree--git "worktree" "add" "-q" "-b" "agent/ken" (directory-file-name yours) "HEAD"))
      (should-error (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ken")) :type 'user-error)
      (should (file-exists-p (expand-file-name "README" yours))))))

;; ====== A BRANCH FOR EACH PIECE OF WORK ======

(ert-deftest agent-workspace-worktree/a-slug ()
  "A branch's words from a title or a prompt: lowercased, its area dropped,
apostrophes and accents too, the rest one - a run, at most 48 characters,
cut at a -."
  (dolist (case '(("Agent workspace: an agent's other canvases on the stage" . "an-agents-other-canvases-on-the-stage")
                  ("Fix the parser" . "fix-the-parser")
                  ("  Lexer: strings with \"escapes\"!  " . "strings-with-escapes")
                  ("Café, naïve résumé" . "cafe-naive-resume")
                  ("What’s left on the lexer?" . "whats-left-on-the-lexer")
                  ("Docs:" . "docs")
                  ("Look at this: http://x.org/a_b" . "http-x-org-a-b")
                  ("An agent works on a properly named branch per issue, not one for life"
                   . "an-agent-works-on-a-properly-named-branch-per")
                  ("Supercalifragilisticexpialidocious-and-then-some-more-words-to-cut"
                   . "supercalifragilisticexpialidocious-and-then-some")
                  ("Pneumonoultramicroscopicsilicovolcanoconiosisxxxxxxxxxx"
                   . "pneumonoultramicroscopicsilicovolcanoconiosisxxx")
                  ("???" . "")))
    (should (equal (agent-workspace-slug (car case)) (cdr case))))
  (should (<= (length (agent-workspace-slug (make-string 80 ?a))) 48)))

(ert-deftest agent-workspace-worktree/an-issue-s-branch-name ()
  "An issue's branch, as it's made: its type, then its id: fix/ for a bug,
feat/ for a feature, its own type else, task/ when it isn't known."
  (should (equal (agent-workspace-issue-branch "doom-pbk.18" "bug") "fix/doom-pbk.18"))
  (should (equal (agent-workspace-issue-branch "doom-pbk.21" "feature") "feat/doom-pbk.21"))
  (should (equal (agent-workspace-issue-branch "demo-1" "chore") "chore/demo-1"))
  (should (equal (agent-workspace-issue-branch "demo-1" "task") "task/demo-1"))
  (should (equal (agent-workspace-issue-branch "demo-1") "task/demo-1"))
  ;; Its title's first 4 words, small ones and an "Area: " prefix dropped.
  (should (equal (agent-workspace-issue-branch
                  "doom-pbk.18" "bug"
                  "Agent workspace: the minimap's dividers don't line up, and a long lane ends in $")
                 "fix/doom-pbk.18-minimaps-dividers-dont-line"))
  (should (equal (agent-workspace-issue-branch "demo-1" "feature" "Lexer: strings with escapes")
                 "feat/demo-1-strings-escapes"))
  (should (equal (agent-workspace-issue-branch "demo-1" "task" "The one") "task/demo-1"))
  (should (equal (agent-workspace-branch-words "a an the") "")))

(ert-deftest agent-workspace-worktree/a-branch-per-issue ()
  "Given an issue, its worktree goes on a branch of its own, TYPE/ID, from
the main checkout's branch as it is then (not where its worktree was),
noted as its; its slot follows, said. Renamed by its agent (TYPE/ID-WORDS),
the note goes with it. Another issue: the next one, the first kept with its
work. Given back (its type changed since too): its branch as its agent
renamed it, checked out again, its work there; a branch left holding
nothing, deleted."
  (let* ((project (agent-workspace-test-worktree--project "per-issue"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (changes nil)
         (agent-workspace-change-functions (list (lambda (_agent what) (push what changes)))))
    ;; Your branch moved on since its worktree was made.
    (agent-workspace-test-worktree--change project "yours" "mine\n" "my work")
    (agent-workspace-give agent "demo-1" "Lexer: strings with escapes" "bug")
    (should (equal (agent-workspace-test-worktree--head dir) "fix/demo-1-strings-escapes"))
    (should (equal (agent-workspace-agent-branch agent) "fix/demo-1-strings-escapes"))
    (should (equal (agent-workspace-agent-issue agent) "demo-1"))
    (should (equal (reverse changes) '(branch issue)))
    (should (equal (agent-workspace-test-worktree--rev project "fix/demo-1-strings-escapes") (agent-workspace-test-worktree--rev project "main")))
    (should (file-exists-p (expand-file-name "yours" dir)))
    ;; Its agent names it, once, then commits.
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "branch" "-m" "fix/demo-1-lexer-escapes"))
    (agent-workspace-test-worktree--change dir "lexer" "strings\n" "ada's lexer")
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "config" "branch.fix/demo-1-lexer-escapes.agent-workspace-agent") "ada")))
    ;; Another: from the main branch; the first kept, its work on it.
    (agent-workspace-give agent "demo-2" "Parser" "feature")
    (should (equal (agent-workspace-test-worktree--head dir) "feat/demo-2-parser"))
    (should-not (file-exists-p (expand-file-name "lexer" dir)))
    ;; Given back, a task now: its branch as ada named it, its work there;
    ;; the one it left held nothing: gone.
    (agent-workspace-give agent "demo-1" "Lexer: strings with escapes" "task")
    (should (equal (agent-workspace-test-worktree--head dir) "fix/demo-1-lexer-escapes"))
    (should (equal (agent-workspace-agent-branch agent) "fix/demo-1-lexer-escapes"))
    (should (file-exists-p (expand-file-name "lexer" dir)))
    (should (equal (agent-workspace-test-worktree--branches project) '("agent/ada" "fix/demo-1-lexer-escapes" "main")))
    (should (equal (agent-workspace-agent-branches agent) '("fix/demo-1-lexer-escapes" "agent/ada")))
    ;; No issue: its branch as it is.
    (agent-workspace-give agent nil)
    (should (equal (agent-workspace-test-worktree--head dir) "fix/demo-1-lexer-escapes"))))

(ert-deftest agent-workspace-worktree/an-issue-refused-over-changes ()
  "Its worktree with changes not committed: an issue refused, saying which
branch has them; nothing given, its branch and changes as they were. The
one it's on given again: fine. Committed, the next is given."
  (let* ((project (agent-workspace-test-worktree--project "changes"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (agent-workspace-give agent "demo-1" "One")
    (agent-workspace-test-worktree--change dir "wip" "half\n")
    (should (equal (cadr (should-error (agent-workspace-give agent "demo-2" "Two") :type 'user-error))
                   "ada has changes not committed, on task/demo-1"))
    (should (equal (agent-workspace-agent-issue agent) "demo-1"))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-1"))
    (should (file-exists-p (expand-file-name "wip" dir)))
    (agent-workspace-give agent "demo-1" "One")
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "add" "wip")
      (agent-workspace-test-worktree--commit "wip"))
    (agent-workspace-give agent "demo-2" "Two")
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-2-two"))))

(ert-deftest agent-workspace-worktree/an-issue-given-while-it-works ()
  "Given an issue while it works, its worktree stays as it is until its next
turn starts (the issue's prompt, queued): then it's on the issue's branch.
Changes not committed by then: it stays, said."
  (let* ((project (agent-workspace-test-worktree--project "while-working"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (said nil))
    (agent-workspace-give agent "demo-1" "One")
    (setf (agent-workspace-agent-state agent) 'working)
    (agent-workspace-test-worktree--change dir "wip" "half\n")
    (agent-workspace-give agent "demo-2" "Two")
    (should (equal (agent-workspace-agent-issue agent) "demo-2"))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-1"))
    ;; It commits; its turn ends; the issue's prompt starts the next.
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "add" "wip")
      (agent-workspace-test-worktree--commit "wip"))
    (setf (agent-workspace-agent-state agent) 'done)
    (agent-workspace-test-worktree--turn agent "Work on demo-2: Two")
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-2-two"))
    (should (equal (agent-workspace-agent-branch agent) "task/demo-2-two"))
    (should (eq (agent-workspace-agent-state agent) 'working))
    ;; Again, its changes not committed this time: it stays, said.
    (agent-workspace-give agent "demo-3" "Three")
    (agent-workspace-test-worktree--change dir "more" "half\n")
    (agent-workspace-test-worktree--saying said
      (agent-workspace-test-worktree--turn agent "Work on demo-3: Three"))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-2-two"))
    (should (member "ada stays on task/demo-2-two for demo-3: ada has changes not committed, on task/demo-2-two" said))
    ;; Its next turn: nothing more.
    (agent-workspace-test-worktree--turn agent "go on")
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-2-two"))
    ;; Given one while it works, then given back (killed) before its next
    ;; turn: no longer its, no branch for it.
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "add" "more")
      (agent-workspace-test-worktree--commit "more"))
    (agent-workspace-give agent "demo-4" "Four")
    (agent-workspace--note-issue agent nil)
    (agent-workspace-test-worktree--turn agent "something else")
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-2-two"))))

(ert-deftest agent-workspace-worktree/a-prompt-at-rest ()
  "A turn starting at rest (on agent/NAME, holding nothing the main branch
hasn't): a branch named from its prompt's first words, where it is (the
same commit, its changes kept), noted as its; its next turn stays there. A /
command, or a text it's only told, makes none; a name taken, -2. Work from
before on agent/NAME (a crew of before): it goes on there."
  (let* ((project (agent-workspace-test-worktree--project "prompt"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (base (agent-workspace-test-worktree--rev project "agent/ada")))
    (agent-workspace-test-worktree--change project "yours" "mine\n" "my work")
    (agent-workspace-test-worktree--change dir "wip" "half\n")
    (agent-workspace-test-worktree--turn agent "/compact")
    (agent-workspace-branch-quiet agent "The user merged your branch x")
    (agent-workspace-test-worktree--turn agent "The user merged your branch x into main.")
    (should (equal (agent-workspace-test-worktree--head dir) "agent/ada"))
    (agent-workspace-test-worktree--turn agent "Why does the REPL hang on paste? It's slow too.")
    (should (equal (agent-workspace-test-worktree--head dir) "why-does-the-repl-hang-on-paste-its-slow-too"))
    (should (equal (agent-workspace-agent-branch agent) "why-does-the-repl-hang-on-paste-its-slow-too"))
    (should (equal (agent-workspace-test-worktree--rev project "why-does-the-repl-hang-on-paste-its-slow-too") base))
    (should (file-exists-p (expand-file-name "wip" dir)))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "config" "branch.why-does-the-repl-hang-on-paste-its-slow-too.agent-workspace-agent")
                     "ada")))
    (agent-workspace-test-worktree--turn agent "And the tests?")
    (should (equal (agent-workspace-test-worktree--head dir) "why-does-the-repl-hang-on-paste-its-slow-too"))
    ;; The same words to another: -2.
    (let* ((ken (agent-workspace-test-worktree--agent project "ken"))
           (his (agent-workspace-worktree-ensure ken)))
      (agent-workspace-test-worktree--turn ken "Why does the REPL hang on paste? It's slow too.")
      (should (equal (agent-workspace-test-worktree--head his) "why-does-the-repl-hang-on-paste-its-slow-too-2")))
    (let* ((linus (agent-workspace-test-worktree--agent project "linus"))
           (his (agent-workspace-worktree-ensure linus)))
      (agent-workspace-test-worktree--change his "old" "work\n" "linus's work from before")
      (agent-workspace-test-worktree--turn linus "Finish it")
      (should (equal (agent-workspace-test-worktree--head his) "agent/linus")))))

(ert-deftest agent-workspace-worktree/one-that-can-t-edit-gets-no-branch ()
  "An agent that can't edit (its role denying Edit and Write: a scribe; or
in plan mode): no branch for a prompt, none made for an issue: it stays on
agent/NAME. An issue's branch a builder made: checked out for it; then an
issue with none: back on agent/NAME. A builder's as before (doom-pbk.112)."
  (let* ((project (agent-workspace-test-worktree--project "no-edit"))
         (ada (agent-workspace-test-worktree--agent project "ada"))
         (meg (agent-workspace--make-agent :name "meg" :role "scribe" :colour "blue" :project project))
         (ken (agent-workspace--make-agent :name "ken" :role "builder" :mode "plan" :colour "blue"
                                           :project project))
         (hers (agent-workspace-worktree-ensure meg))
         (his (agent-workspace-worktree-ensure ken))
         (dir (agent-workspace-worktree-ensure ada)))
    (agent-workspace-test-worktree--with-crew project (list ada meg ken)
      (should (member "Edit" (plist-get (agent-workspace-role meg) :deny)))
      (should-not (agent-workspace-edits-p meg))
      (should-not (agent-workspace-edits-p ken))
      (should (agent-workspace-edits-p ada))
      ;; A prompt: no branch.
      (agent-workspace-test-worktree--turn meg "I want some more agent workspace enhancements so")
      (should (equal (agent-workspace-test-worktree--head hers) "agent/meg"))
      (agent-workspace-test-worktree--turn ken "Plan the parser")
      (should (equal (agent-workspace-test-worktree--head his) "agent/ken"))
      ;; An issue with no branch, at the desk: none made.
      (setf (agent-workspace-agent-state meg) 'desk)
      (agent-workspace-give meg "demo-1" "Lexer" "bug")
      (should (equal (agent-workspace-test-worktree--head hers) "agent/meg"))
      (should (equal (agent-workspace-agent-issue meg) "demo-1"))
      (should (equal (agent-workspace-test-worktree--branches project) '("agent/ada" "agent/ken" "agent/meg" "main")))
      ;; A builder's branch: taken from the builder at rest, for it.
      (agent-workspace-give ada "demo-2" "Parser" "bug")
      (should (equal (agent-workspace-test-worktree--head dir) "fix/demo-2-parser"))
      (agent-workspace-test-worktree--change dir "parser" "done
" "ada's parser")
      (agent-workspace-give meg "demo-2" "Parser" "bug")
      (should (equal (agent-workspace-test-worktree--head hers) "fix/demo-2-parser"))
      (should (equal (agent-workspace-test-worktree--head dir) "agent/ada"))
      ;; Then an issue with none: back at rest.
      (agent-workspace-give meg "demo-3" "Docs" "task")
      (should (equal (agent-workspace-test-worktree--head hers) "agent/meg"))
      (should-not (member "task/demo-3-docs" (agent-workspace-test-worktree--branches project)))
      ;; Its mode no longer plan: a builder again, from its next turn.
      (setf (agent-workspace-agent-mode ken) nil)
      (agent-workspace-test-worktree--turn ken "Build the parser")
      (should (equal (agent-workspace-test-worktree--head his) "build-the-parser")))))

(ert-deftest agent-workspace-worktree/the-lead-gets-no-branch ()
  "The starter lead can't edit (a change you give it goes to an agent of the
crew): a prompt to it at rest makes no branch, it stays on agent/NAME."
  (let* ((project (agent-workspace-test-worktree--project "lead"))
         (lead (agent-workspace--make-agent :name "max" :role "lead" :colour "white" :project project))
         (his (agent-workspace-worktree-ensure lead)))
    (agent-workspace-test-worktree--with-crew project (list lead)
      (should-not (agent-workspace-edits-p lead))
      (agent-workspace-test-worktree--turn lead "Hola, como estas?")
      (should (equal (agent-workspace-test-worktree--head his) "agent/max"))
      (agent-workspace-test-worktree--turn lead "Fix the lexer's escapes")
      (should (equal (agent-workspace-test-worktree--head his) "agent/max"))
      (should (equal (agent-workspace-test-worktree--branches project) '("agent/max" "main"))))))

(ert-deftest agent-workspace-worktree/at-rest-it-follows-main ()
  "At rest (on agent/NAME, nothing of its own there, no changes), its
worktree is fast-forwarded to the main branch's tip as each turn starts,
nothing said: a lead's (it never gets a branch of its own), and a
builder's, its prompt's branch made there. Nothing moved on another
branch, for a prompt steered into a turn running, or with
`agent-workspace-rest-follows-main' nil."
  (let* ((project (agent-workspace-test-worktree--project "follows"))
         (lead (agent-workspace--make-agent :name "max" :role "lead" :colour "white" :project project))
         (ada (agent-workspace-test-worktree--agent project "ada"))
         (his (agent-workspace-worktree-ensure lead))
         (hers (agent-workspace-worktree-ensure ada))
         (rev (lambda (ref) (agent-workspace-test-worktree--rev project ref)))
         (said nil))
    (agent-workspace-test-worktree--with-crew project (list lead ada)
      (agent-workspace-test-worktree--change project "CLAUDE.md" "new rules\n" "new rules")
      (agent-workspace-test-worktree--saying said
        (agent-workspace-test-worktree--turn lead "What's ready?"))
      (should (equal (agent-workspace-test-worktree--head his) "agent/max"))
      (should (equal (funcall rev "agent/max") (funcall rev "main")))
      (should (equal (agent-workspace-test-worktree--read (expand-file-name "CLAUDE.md" his)) "new rules\n"))
      (should-not said)
      ;; A builder's prompt at rest: its branch starts at main's tip.
      (agent-workspace-test-worktree--turn ada "Fix the lexer")
      (should (equal (agent-workspace-test-worktree--head hers) "fix-the-lexer"))
      (should (equal (funcall rev "fix-the-lexer") (funcall rev "main")))
      ;; On another branch: never moved.
      (let ((before (funcall rev "fix-the-lexer")))
        (agent-workspace-test-worktree--change project "more" "more\n" "more")
        (agent-workspace-test-worktree--turn ada "And the tests?")
        (should (equal (agent-workspace-test-worktree--head hers) "fix-the-lexer"))
        (should (equal (funcall rev "fix-the-lexer") before)))
      ;; A prompt steered into the lead's turn running: not moved; its next
      ;; turn: moved.
      (let ((before (funcall rev "agent/max")))
        (setf (agent-workspace-agent-state lead) 'working)
        (agent-workspace--event lead '((:event . input-submitted) (:data (:prompt . "and the docs"))))
        (should (equal (funcall rev "agent/max") before))
        (agent-workspace-test-worktree--turn lead "Who's free?")
        (should (equal (funcall rev "agent/max") (funcall rev "main"))))
      ;; Turned off: not moved.
      (agent-workspace-test-worktree--change project "last" "last\n" "last")
      (let ((before (funcall rev "agent/max"))
            (agent-workspace-rest-follows-main nil))
        (agent-workspace-test-worktree--turn lead "Anything else?")
        (should (equal (funcall rev "agent/max") before))
        (should-not (file-exists-p (expand-file-name "last" his)))))))

(ert-deftest agent-workspace-worktree/at-rest-held-back-said-once ()
  "At rest behind the main branch, holding commits of its own on
agent/NAME (work from before) or changes not committed: not moved, said
once in the room, not again at its next turns; said again once what holds
it changes. Free again, it follows."
  (let* ((project (agent-workspace-test-worktree--project "held"))
         (meg (agent-workspace--make-agent :name "meg" :role "scribe" :colour "blue" :project project))
         (lead (agent-workspace--make-agent :name "max" :role "lead" :colour "white" :project project))
         (hers (agent-workspace-worktree-ensure meg))
         (his (agent-workspace-worktree-ensure lead))
         (rev (lambda (ref) (agent-workspace-test-worktree--rev project ref)))
         (posted nil)
         (said nil))
    (agent-workspace-test-worktree--with-crew project (list meg lead)
      (cl-letf (((symbol-function 'agent-workspace-room-post)
                 (lambda (_project &rest entry) (push (plist-get entry :text) posted))))
        ;; Its own commit there, main moved since: it stays, said once.
        (agent-workspace-test-worktree--change hers "notes" "old\n" "meg's notes from before")
        (agent-workspace-test-worktree--change project "CLAUDE.md" "new rules\n" "new rules")
        (let ((before (funcall rev "agent/meg")))
          (agent-workspace-test-worktree--saying said
            (agent-workspace-test-worktree--turn meg "What's left?")
            (agent-workspace-test-worktree--turn meg "And now?"))
          (should (equal (funcall rev "agent/meg") before)))
        (should (equal posted '("stays on agent/meg, behind main: it holds commits main hasn't")))
        (should (equal said '("meg stays on agent/meg, behind main: it holds commits main hasn't")))
        ;; Changes not committed: it stays, said once.
        (setq posted nil)
        (agent-workspace-test-worktree--change his "scratch" "draft\n")
        (agent-workspace-test-worktree--turn lead "What's ready?")
        (agent-workspace-test-worktree--turn lead "Who's free?")
        (should-not (equal (funcall rev "agent/max") (funcall rev "main")))
        (should (equal posted '("stays on agent/max, behind main: it has changes not committed")))
        ;; Its changes gone: it follows, nothing said.
        (delete-file (expand-file-name "scratch" his))
        (agent-workspace-test-worktree--turn lead "Go on")
        (should (equal (funcall rev "agent/max") (funcall rev "main")))
        (should (equal (length posted) 1))
        ;; Held back again later: said again.
        (agent-workspace-test-worktree--change his "scratch" "draft\n")
        (agent-workspace-test-worktree--change project "more" "more\n" "more")
        (agent-workspace-test-worktree--turn lead "And now?")
        (should (equal (length posted) 2))))))

(ert-deftest agent-workspace-worktree/at-rest-held-back-marked-until-free ()
  "Held back at rest (its own commits on agent/NAME, main moved since):
marked held from the turn that finds it, why (`agent-workspace--held'), a
`held' change said once, kept at its next turns; reset by hand to main,
unmarked as its next turn starts; held again, then put on an issue's
branch, unmarked at once (back at rest, its next turn says)."
  (let* ((project (agent-workspace-test-worktree--project "marked"))
         (meg (agent-workspace--make-agent :name "meg" :role "scribe" :colour "blue" :project project))
         (hers (agent-workspace-worktree-ensure meg))
         (why "stays on agent/meg, behind main: it holds commits main hasn't")
         (said nil)
         (changes 0))
    (agent-workspace-test-worktree--with-crew project (list meg)
      (cl-letf (((symbol-function 'agent-workspace-room-post) #'ignore))
        (let ((agent-workspace-change-functions
               (list (lambda (agent what) (when (and (eq agent meg) (eq what 'held)) (cl-incf changes))))))
          (agent-workspace-test-worktree--saying said
            (should-not (agent-workspace--held meg))
            ;; Its own commit there, main moved since: held, said once.
            (agent-workspace-test-worktree--change hers "notes" "old\n" "meg's notes from before")
            (agent-workspace-test-worktree--change project "CLAUDE.md" "new rules\n" "new rules")
            (agent-workspace-test-worktree--turn meg "What's left?")
            (should (equal (agent-workspace--held meg) why))
            (should (= changes 1))
            (agent-workspace-test-worktree--turn meg "And now?")
            (should (equal (agent-workspace--held meg) why))
            (should (= changes 1))
            ;; Reset by hand to main: free as its next turn starts, at main's tip.
            (let ((default-directory hers))
              (agent-workspace-test-worktree--git "reset" "--hard" "--quiet" "main"))
            (should (equal (agent-workspace--held meg) why))
            (agent-workspace-test-worktree--turn meg "Go on")
            (should-not (agent-workspace--held meg))
            (should (= changes 2))
            ;; Held again, then on an issue's branch: no longer at rest.
            (agent-workspace-test-worktree--change hers "notes" "newer\n" "meg's newer notes")
            (agent-workspace-test-worktree--change project "more" "more\n" "more")
            (agent-workspace-test-worktree--turn meg "And now?")
            (should (equal (agent-workspace--held meg) why))
            (should (= changes 3))
            (agent-workspace-branch-open meg "fix/meg-x" "main")
            (should (equal (agent-workspace-agent-branch meg) "fix/meg-x"))
            (should-not (agent-workspace--held meg))
            (should (= changes 4))))
        ;; Said as it was held, each time, not at the turns between.
        (should (= (cl-count (concat "meg " why) said :test #'equal) 2))))))

(ert-deftest agent-workspace-worktree/a-prompt-named-as-a-folder ()
  "A prompt's branch never a folder of branches, nor one the app makes:
\"Fix\" gets fix-2 (a bug still gets its fix/ID-... after), \"agent\"
agent-2, \"Docs\" with docs/x there docs-2 (doom-pbk.40)."
  (let* ((project (agent-workspace-test-worktree--project "folders"))
         (ada (agent-workspace-test-worktree--agent project "ada"))
         (ken (agent-workspace-test-worktree--agent project "ken"))
         (liz (agent-workspace-test-worktree--agent project "liz"))
         (dir (agent-workspace-worktree-ensure ada))
         (his (agent-workspace-worktree-ensure ken))
         (hers (agent-workspace-worktree-ensure liz)))
    (let ((default-directory project))
      (agent-workspace-test-worktree--git "branch" "docs/x"))
    (agent-workspace-test-worktree--turn ada "Fix")
    (should (equal (agent-workspace-test-worktree--head dir) "fix-2"))
    (agent-workspace-test-worktree--turn ken "agent")
    (should (equal (agent-workspace-test-worktree--head his) "agent-2"))
    (agent-workspace-test-worktree--turn liz "Docs")
    (should (equal (agent-workspace-test-worktree--head hers) "docs-2"))
    ;; A bug for ada, at rest: its fix/ branch.
    (setf (agent-workspace-agent-state ada) 'desk)
    (agent-workspace--branch-switch ada (agent-workspace-branch "ada"))
    (agent-workspace-give ada "demo-1" "Crash at start" "bug")
    (should (equal (agent-workspace-test-worktree--head dir) "fix/demo-1-crash-start"))))

(ert-deftest agent-workspace-worktree/an-issue-s-branch-taken-from-another ()
  "An issue's branch checked out in another agent's worktree (handed on):
taken from it while that agent rests (it goes back on agent/NAME), the work
on it there for the next; refused while it works, or has changes there;
checked out somewhere else, refused saying where."
  (let* ((project (agent-workspace-test-worktree--project "taken"))
         (ken (agent-workspace-test-worktree--agent project "ken"))
         (sam (agent-workspace-test-worktree--agent project "sam"))
         (his (agent-workspace-worktree-ensure ken))
         (hers (agent-workspace-worktree-ensure sam)))
    (agent-workspace-test-worktree--with-crew project (list ken sam)
      (agent-workspace-give ken "demo-1" "One")
      (agent-workspace-test-worktree--change his "lexer" "done\n" "ken's lexer")
      (setf (agent-workspace-agent-state ken) 'working)
      ;; (A user error's quotes as Emacs shows them: format-message's.)
      (should (equal (cadr (should-error (agent-workspace-give sam "demo-1" "One") :type 'user-error))
                     (format-message "task/demo-1 is ken's: it's working on it")))
      (setf (agent-workspace-agent-state ken) 'done)
      (agent-workspace-test-worktree--change his "wip" "half\n")
      (should (equal (cadr (should-error (agent-workspace-give sam "demo-1" "One") :type 'user-error))
                     (format-message "task/demo-1 is ken's: ken has changes not committed, on task/demo-1")))
      (delete-file (expand-file-name "wip" his))
      (agent-workspace-give sam "demo-1" "One")
      (should (equal (agent-workspace-test-worktree--head hers) "task/demo-1"))
      (should (file-exists-p (expand-file-name "lexer" hers)))
      (should (equal (agent-workspace-test-worktree--head his) "agent/ken"))
      (should (equal (agent-workspace-agent-branch ken) "agent/ken"))
      (should (equal (agent-workspace-test-worktree--rev project "agent/ken") (agent-workspace-test-worktree--rev project "main")))
      ;; Yours, elsewhere: refused.
      (let ((yours (expand-file-name "aww/taken-yours/" agent-workspace-test-tmp)))
        (when (file-exists-p yours) (delete-directory yours t))
        (let ((default-directory project))
          (agent-workspace-test-worktree--git "worktree" "add" "-q" "-b" "task/demo-2" (directory-file-name yours) "HEAD"))
        (should (string-prefix-p "task/demo-2 is checked out in "
                                 (cadr (should-error (agent-workspace-give ken "demo-2" "Two")
                                                     :type 'user-error))))
        (should (equal (agent-workspace-test-worktree--head his) "agent/ken"))))))

(ert-deftest agent-workspace-worktree/started-again-on-its-branch ()
  "Started again (restarted, its crew opened again), its worktree stays on
the branch it was on, its slot says it; moved from elsewhere (its role
changed in crew.json), found by its lock's reason, on its branch still."
  (let* ((project (agent-workspace-test-worktree--project "again"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (agent-workspace-give agent "demo-1" "One")
    (let ((again (agent-workspace-test-worktree--agent project "ada")))
      (should (equal (agent-workspace-worktree-ensure again) dir))
      (should (equal (agent-workspace-agent-branch again) "task/demo-1"))
      (setf (agent-workspace-agent-role again) "reviewer")
      (let ((moved (agent-workspace-worktree-ensure again)))
        (should (equal moved (expand-file-name ".agent-shell/worktrees/reviewer-ada/" project)))
        (should (equal (agent-workspace-test-worktree--head moved) "task/demo-1"))
        (should (equal (agent-workspace-agent-branch again) "task/demo-1"))
        (should-not (file-exists-p dir))))))

(ert-deftest agent-workspace-worktree/renamed-on-an-issue-s-branch ()
  "Renamed while on an issue's branch: that branch kept, its name too, now
the new name's; agent/NAME, where it rests, renamed."
  (let* ((project (agent-workspace-test-worktree--project "renamed-issue"))
         (agent (agent-workspace-test-worktree--agent project "ada")))
    (agent-workspace-worktree-ensure agent)
    (agent-workspace-give agent "demo-1" "One")
    (agent-workspace-worktree-move agent "grace" "builder")
    (should (equal (agent-workspace-test-worktree--head (expand-file-name ".agent-shell/worktrees/builder-grace/" project))
                   "task/demo-1"))
    (should (equal (agent-workspace-agent-branch agent) "task/demo-1"))
    (should (equal (agent-workspace-test-worktree--branches project) '("agent/grace" "main" "task/demo-1")))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "config" "branch.task/demo-1.agent-workspace-agent") "grace")))
    (should (equal (agent-workspace-agent-branches agent) '("task/demo-1" "agent/grace")))))

;; ====== A CREW'S PROJECT ======

(ert-deftest agent-workspace-worktree/the-project ()
  "A crew's project: the repository's main checkout, from inside it, a
folder of it, or an agent's worktree; none outside git."
  (let* ((project (agent-workspace-test-worktree--project "project"))
         (dir (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))))
    (make-directory (expand-file-name "src" project) t)
    (should (equal (agent-workspace-project project) project))
    (should (equal (agent-workspace-project (expand-file-name "src" project)) project))
    (should (equal (agent-workspace-project dir) project))
    (let ((default-directory dir))
      (should (equal (agent-workspace-project) project)))
    (let ((outside (expand-file-name "aww/outside/" agent-workspace-test-tmp)))
      (make-directory outside t)
      (should-not (agent-workspace-project outside)))
    (should-not (agent-workspace-project (expand-file-name "aww/nowhere/" agent-workspace-test-tmp)))))

;; ====== LOCKED, ITS NAME ON IT ======

(ert-deftest agent-workspace-worktree/locked-with-its-name ()
  "Its worktree is locked as it's made, its reason naming it; git's own name
for it is its folder's; prune leaves it; one found unlocked is locked;
renamed, its reason too."
  (let* ((project (agent-workspace-test-worktree--project "locked"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (should (string-search (concat "worktree " (directory-file-name dir)) (agent-workspace-test-worktree--porcelain project)))
    (should (string-search "locked agent ada (builder), crew of locked" (agent-workspace-test-worktree--porcelain project)))
    (should (file-directory-p (expand-file-name ".git/worktrees/builder-ada" project)))
    (let ((default-directory project))
      (agent-workspace-test-worktree--git "worktree" "prune")
      (should (file-directory-p dir))
      (agent-workspace-test-worktree--git "worktree" "unlock" (directory-file-name dir)))
    (should-not (string-search "\nlocked" (agent-workspace-test-worktree--porcelain project)))
    (agent-workspace-worktree-ensure agent)
    (should (string-search "locked agent ada (builder)" (agent-workspace-test-worktree--porcelain project)))
    (agent-workspace-worktree-move agent "grace" "builder")
    (should (string-search "locked agent grace (builder), crew of locked" (agent-workspace-test-worktree--porcelain project)))
    (should-not (string-search "agent ada" (agent-workspace-test-worktree--porcelain project)))))

(ert-deftest agent-workspace-worktree/no-crew-without-a-commit ()
  "A folder outside git, or a repository with no commit: no crew, saying
why; nothing made.  A folder that isn't there: no such folder, not one
outside git."
  (should (string-prefix-p "not a git repository"
                           (agent-workspace-no-crew-reason (agent-workspace-test-worktree--dir "outside-git"))))
  (should (equal (agent-workspace-no-crew-reason (expand-file-name "not-there/" (agent-workspace-test-worktree--dir "gone")))
                 "no such folder"))
  (let ((empty (agent-workspace-test-worktree--dir "no-commit")))
    (let ((default-directory empty)) (agent-workspace-test-worktree--git "init" "-q" "-b" "main"))
    (should (string-prefix-p "no commit yet" (agent-workspace-no-crew-reason empty)))
    (should-error (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent empty "ada")) :type 'user-error)
    (should-not (file-exists-p (expand-file-name ".agent-shell/worktrees/builder-ada" empty))))
  (should-not (agent-workspace-no-crew-reason (agent-workspace-test-worktree--project "fine"))))

(ert-deftest agent-workspace-worktree/two-agents-at-once ()
  "Two agents change the same file at once, each in its worktree, and
commit: neither sees the other's change, and your checkout is untouched."
  (let* ((project (agent-workspace-test-worktree--project "together"))
         (head (let ((default-directory project)) (agent-workspace-test-worktree--git "rev-parse" "HEAD")))
         (ada (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada")))
         (grace (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "grace"))))
    (agent-workspace-test-worktree--change ada "README" "ada's\n" "ada's change")
    (agent-workspace-test-worktree--change grace "README" "grace's\n" "grace's change")
    (should (equal (agent-workspace-test-worktree--read (expand-file-name "README" ada)) "ada's\n"))
    (should (equal (agent-workspace-test-worktree--read (expand-file-name "README" grace)) "grace's\n"))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "rev-parse" "HEAD") head))
      (should (equal (agent-workspace-test-worktree--git "status" "--porcelain") ""))
      (should (equal (agent-workspace-test-worktree--read "README") "hello\n")))))

;; ====== FORGETTING IT ======

(ert-deftest agent-workspace-worktree/forgotten-with-nothing-left ()
  "Holding nothing the main checkout hasn't: removed, its branch deleted,
without asking."
  (let* ((project (agent-workspace-test-worktree--project "forget-clean"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent)))
    (agent-workspace-test-worktree--with-crew project (list agent)
      (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) (error "Asked"))))
        (agent-workspace-forget agent))
      (should-not (agent-workspace-agents project))
      (should-not (file-exists-p dir))
      ;; Its worktree and branch gone from git's list (not the word "ada": the
      ;; main worktree's HEAD, in hex, has it one commit in a hundred).
      (let ((porcelain (agent-workspace-test-worktree--porcelain project)))
        (should-not (string-search (directory-file-name (file-truename dir)) porcelain))
        (should-not (string-search "refs/heads/agent/ada" porcelain)))
      (let ((default-directory project))
        (should (equal (agent-workspace-test-worktree--git "branch" "--list" "agent/ada") ""))))))

(ert-deftest agent-workspace-worktree/forgotten-with-work-asks ()
  "Holding work (not committed, or commits not on the main branch): you're
shown it and asked; kept, it's all there; removed, it's gone."
  (let* ((project (agent-workspace-test-worktree--project "forget-work"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (shown nil))
    (agent-workspace-test-worktree--change dir "new" "work\n")
    (agent-workspace-test-worktree--change dir "done" "work\n" "ada's work")
    (should (equal (agent-workspace-worktree-work agent)
                   (list :changes '("?? new")
                         :commits (list (list "agent/ada"
                                              (let ((default-directory project))
                                                (agent-workspace-test-worktree--git "log" "--oneline" "-1" "agent/ada")))))))
    (should (= (agent-workspace-branch-ahead agent) 1))
    (cl-letf (((symbol-function 'read-multiple-choice)
               (lambda (&rest _)
                 (setq shown (with-current-buffer "*ada's work*" (buffer-string)))
                 '(?k "keep it"))))
      (agent-workspace-test-worktree--with-crew project (list agent)
        (agent-workspace-forget agent)
        (should-not (agent-workspace-agents project))))
    (should (string-search "Not committed:\n  ?? new" shown))
    (should (string-search "Not on main:\n  agent/ada\n    " shown))
    (should (string-search "ada's work" shown))
    (should-not (get-buffer "*ada's work*"))
    (should (file-exists-p (expand-file-name "new" dir)))
    ;; Forgotten again (another agent named so), removed this time.
    (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?r "remove it anyway"))))
      (agent-workspace-test-worktree--with-crew project (list agent)
        (agent-workspace-forget agent)))
    (should-not (file-exists-p dir))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "branch" "--list" "agent/ada") "")))))

;; ====== FORGETTING IT, ITS BRANCHES ======

(ert-deftest agent-workspace-worktree/forgotten-with-work-on-its-branches ()
  "Its work on the branch of an issue before (not the one it's on): shown,
its branch with its commits; removed, every branch of its deleted, others
left."
  (let* ((project (agent-workspace-test-worktree--project "forget-branches"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (shown nil))
    (agent-workspace-give agent "demo-1" "One")
    (agent-workspace-test-worktree--change dir "one" "done\n" "ada's one")
    (agent-workspace-give agent "demo-2" "Two")
    (let ((default-directory project)) (agent-workspace-test-worktree--git "branch" "yours"))
    (should (equal (mapcar #'car (plist-get (agent-workspace-worktree-work agent) :commits)) '("task/demo-1")))
    (should (= (agent-workspace-branch-ahead agent) 0))
    (cl-letf (((symbol-function 'read-multiple-choice)
               (lambda (&rest _)
                 (setq shown (with-current-buffer "*ada's work*" (buffer-string)))
                 '(?r "remove it anyway"))))
      (agent-workspace-test-worktree--with-crew project (list agent)
        (agent-workspace-forget agent)))
    (should (string-search ", on task/demo-2-two, holds work" shown))
    (should (string-search "Not on main:\n  task/demo-1\n    " shown))
    (should (string-search "ada's one" shown))
    (should-not (file-exists-p dir))
    (should (equal (agent-workspace-test-worktree--branches project) '("main" "yours")))))

;; ====== REVIEW AND MERGE ======

(ert-deftest agent-workspace-worktree/review ()
  "Its branch's changes since it left the main branch, in magit: the one
it's on, or another of its."
  (skip-unless (require 'magit nil t))
  (let* ((project (agent-workspace-test-worktree--project "review"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (called nil))
    (agent-workspace-worktree-ensure agent)
    (cl-letf (((symbol-function 'magit-diff-range)
               (lambda (range &rest _) (push (list range default-directory) called))))
      (agent-workspace-review agent)
      (agent-workspace-give agent "demo-1" "One")
      (agent-workspace-review agent)
      (agent-workspace-review agent "agent/ada"))
    (should (equal (reverse called) (list (list "main...agent/ada" project) (list "main...task/demo-1" project)
                                          (list "main...agent/ada" project))))))

(ert-deftest agent-workspace-worktree/which-branch ()
  "d and M: the branch it's on, asking nothing; others of its holding work:
you're asked, the one it's on first."
  (let* ((project (agent-workspace-test-worktree--project "which"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (asked nil))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (prompt choices &rest args) (setq asked (list prompt choices (nth 4 args))) (car choices))))
      (should (equal (agent-workspace-read-branch agent "Merge %s's branch: ") "agent/ada"))
      (should-not asked)
      (agent-workspace-give agent "demo-1" "One")
      (agent-workspace-test-worktree--change dir "one" "done\n" "one")
      (agent-workspace-give agent "demo-2" "Two")
      (should (equal (agent-workspace-read-branch agent "Merge %s's branch: ") "task/demo-2-two"))
      (should (equal asked '("Merge ada's branch: " ("task/demo-2-two" "task/demo-1") "task/demo-2-two"))))))

(ert-deftest agent-workspace-worktree/merge ()
  "Merged into the main checkout: a merge commit naming its branch, the
agent told; the branch deleted, the agent at rest, on agent/NAME at the
merged tip, ready for the next; nothing ahead after."
  (let* ((project (agent-workspace-test-worktree--project "merge"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (told nil))
    (agent-workspace-give agent "demo-1" "Lexer: strings with escapes" "bug")
    ;; Named by its agent (the bar follows as M merges it).
    (let ((default-directory dir))
      (agent-workspace-test-worktree--git "branch" "-m" "fix/demo-1-lexer-escapes"))
    (agent-workspace-test-worktree--change dir "feature" "done\n" "ada's feature")
    (agent-workspace-test-worktree--change project "other" "mine\n" "my own work")
    (cl-letf (((symbol-function 'agent-workspace-live-p) (lambda (_) t))
              ((symbol-function 'agent-workspace-send)
               (lambda (_agent text &rest args) (push (cons text args) told))))
      (agent-workspace-test-worktree--merging
        (should (agent-workspace-merge agent))))
    (should (equal (agent-workspace-test-worktree--read (expand-file-name "feature" project)) "done\n"))
    (let ((default-directory project))
      (should (equal (agent-workspace-test-worktree--git "log" "-1" "--format=%s" "main") "Merge branch 'fix/demo-1-lexer-escapes'")))
    (should (equal told '(("The user merged your branch fix/demo-1-lexer-escapes into main and deleted it: \
your worktree is back on agent/ada, at main's tip. Your next work gets a branch of its own."
                           :submit t :no-branch t))))
    (should (equal (agent-workspace-test-worktree--branches project) '("agent/ada" "main")))
    (should (equal (agent-workspace-test-worktree--head dir) "agent/ada"))
    (should (equal (agent-workspace-agent-branch agent) "agent/ada"))
    (should (equal (agent-workspace-test-worktree--rev project "agent/ada") (agent-workspace-test-worktree--rev project "main")))
    (should (file-exists-p (expand-file-name "other" dir)))
    (should (= (agent-workspace-branch-ahead agent) 0))))

(ert-deftest agent-workspace-worktree/merge-left-for-later ()
  "Merged while it works, or with changes not committed: its branch kept,
said, the agent where it is; M again once it's done: deleted, at rest. A
branch of its it isn't on (an issue before this one): deleted at once, its
worktree as it is."
  (let* ((project (agent-workspace-test-worktree--project "merge-later"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (said nil))
    (agent-workspace-give agent "demo-1" "One")
    (agent-workspace-test-worktree--change dir "one" "done\n" "one")
    (setf (agent-workspace-agent-state agent) 'working)
    (agent-workspace-test-worktree--saying said
      (agent-workspace-test-worktree--merging (should (agent-workspace-merge agent))))
    (should (equal (car said) "Merged task/demo-1 into main; task/demo-1 kept for now (M again later): ada is working"))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-1"))
    (setf (agent-workspace-agent-state agent) 'done)
    (agent-workspace-test-worktree--change dir "wip" "half\n")
    (agent-workspace-test-worktree--merging (should (agent-workspace-merge agent)))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-1"))
    (delete-file (expand-file-name "wip" dir))
    (agent-workspace-test-worktree--merging (should (agent-workspace-merge agent)))
    (should (equal (agent-workspace-test-worktree--head dir) "agent/ada"))
    (should (equal (agent-workspace-test-worktree--branches project) '("agent/ada" "main")))
    ;; A branch of its it isn't on.
    (agent-workspace-give agent "demo-2" "Two")
    (agent-workspace-test-worktree--change dir "two" "done\n" "two")
    (agent-workspace-give agent "demo-3" "Three")
    (agent-workspace-test-worktree--saying said
      (agent-workspace-test-worktree--merging (should (agent-workspace-merge agent "task/demo-2-two"))))
    (should (equal (car said) "Merged task/demo-2-two into main: task/demo-2-two deleted"))
    (should (equal (agent-workspace-test-worktree--head dir) "task/demo-3-three"))
    (should (equal (agent-workspace-test-worktree--branches project) '("agent/ada" "main" "task/demo-3-three")))
    (should (file-exists-p (expand-file-name "two" project)))))

(ert-deftest agent-workspace-worktree/merge-never-fast-forwards ()
  "Merged when a fast-forward could do (the main branch hasn't moved since
it left): a merge commit all the same, two parents, naming its branch; its
branch reset to it, nothing ahead after."
  (let* ((project (agent-workspace-test-worktree--project "merge-no-ff"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (before nil)
         (ada nil))
    (agent-workspace-test-worktree--change dir "feature" "done\n" "ada's feature")
    (let ((default-directory project))
      (setq before (agent-workspace-test-worktree--git "rev-parse" "main")
            ada (agent-workspace-test-worktree--git "rev-parse" "agent/ada")))
    (cl-letf (((symbol-function 'agent-workspace-live-p) (lambda (_) nil)))
      (let ((default-directory project))
        (cl-letf (((symbol-function 'process-file)
                   (let ((process-file (symbol-function 'process-file)))
                     (lambda (program &optional infile buffer display &rest args)
                       (apply process-file program infile buffer display
                              (if (equal (car args) "merge")
                                  (append '("-c" "user.name=Test" "-c" "user.email=test@example.com")
                                          args)
                                args))))))
          (should (agent-workspace-merge agent)))))
    (should (equal (agent-workspace-test-worktree--read (expand-file-name "feature" project)) "done\n"))
    (let ((default-directory project))
      (should (equal (split-string (agent-workspace-test-worktree--git "rev-list" "--parents" "-n" "1" "main"))
                     (list (agent-workspace-test-worktree--git "rev-parse" "main") before ada)))
      (should (equal (agent-workspace-test-worktree--git "log" "-1" "--format=%s" "main") "Merge branch 'agent/ada'"))
      (should (equal (agent-workspace-test-worktree--git "rev-parse" "agent/ada") (agent-workspace-test-worktree--git "rev-parse" "main"))))
    (should (= (agent-workspace-branch-ahead agent) 0))))

(ert-deftest agent-workspace-worktree/merge-stopped-on-conflicts ()
  "A merge that conflicts is left to you, said; nothing reset or told."
  (let* ((project (agent-workspace-test-worktree--project "conflict"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (told nil))
    (agent-workspace-test-worktree--change dir "README" "ada's\n" "ada's change")
    (agent-workspace-test-worktree--change project "README" "mine\n" "my change")
    (cl-letf (((symbol-function 'agent-workspace-send) (lambda (&rest args) (push args told))))
      (should-not (agent-workspace-merge agent)))
    (should-not told)
    (let ((default-directory project))
      (should (string-search "UU README" (agent-workspace-test-worktree--git "status" "--porcelain")))
      (agent-workspace-test-worktree--git "merge" "--abort"))
    (should (= (agent-workspace-branch-ahead agent) 1))))

;; ====== IN EMACS ======

(ert-deftest agent-workspace-worktree/a-file-s-agent ()
  "A file of an agent's worktree (ROLE-NAME): its project and agent, found
through the crew (the outermost worktree); a folder nobody's and unreadable,
its own name; none for the main checkout's files."
  (agent-workspace-test-worktree--with-crew "/p/doom/" (list (agent-workspace--make-agent :name "ada" :role "builder"
                                                                      :project "/p/doom/"))
    (should (equal (agent-workspace-worktree-of "/p/doom/.agent-shell/worktrees/builder-ada/src/a.el")
                   '("/p/doom/" "ada")))
    (should (equal (agent-workspace-worktree-of "/p/doom/.agent-shell/worktrees/builder-ada")
                   '("/p/doom/" "ada")))
    (should (equal (agent-workspace-worktree-of
                    "/p/doom/.agent-shell/worktrees/builder-ada/.agent-shell/worktrees/x/a.el")
                   '("/p/doom/" "ada")))
    (should (equal (agent-workspace-worktree-of "/p/doom/.agent-shell/worktrees/scribe-bob/a.el")
                   '("/p/doom/" "scribe-bob")))
    (should-not (agent-workspace-worktree-of "/p/doom/src/a.el"))
    (should (equal (agent-workspace-project-name "/p/doom/.agent-shell/worktrees/builder-ada/") "doom · ada"))
    (should-not (agent-workspace-project-name "/p/doom/"))))

(ert-deftest agent-workspace-worktree/its-project-s-name ()
  "projectile's and project.el's name for its worktree: \"PROJECT · NAME\"."
  (skip-unless (require 'projectile nil t))
  (require 'project)
  (let* ((project (agent-workspace-test-worktree--project "named"))
         (dir (agent-workspace-worktree-ensure (agent-workspace-test-worktree--agent project "ada"))))
    (should (equal (projectile-default-project-name dir) "named · ada"))
    (should (equal (projectile-default-project-name project) "named"))
    (should (equal (project-name (project-current nil dir)) "named · ada"))
    (should (equal (project-name (project-current nil project)) "named"))))

(ert-deftest agent-workspace-worktree/its-mode-line-and-tabs ()
  "Its files' mode line shows the agent (avatar, name, role), a click
selecting it; their tab starts with its avatar. A forgotten agent's
worktree: its name dimmed."
  (let* ((project (agent-workspace-test-worktree--project "mode-line"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (selected nil)
         (agent-workspace-select-function (lambda (a) (setq selected a))))
    (agent-workspace-test-with-reset
      (find-file (expand-file-name "README" dir))
      (agent-workspace-test-worktree--with-crew project (list agent)
        (let ((text (agent-workspace-mode-line)))
          (should (equal (substring-no-properties text) " ▌A ada · builder "))
          (should (member '(:eval (agent-workspace-mode-line)) mode-line-misc-info))
          (should (eq (lookup-key (get-text-property 1 'local-map text) [mode-line mouse-1])
                      #'agent-workspace-mode-line-select))
          (should (equal (plist-get (get-text-property 1 'face text) :foreground)
                         (face-foreground 'ansi-color-blue nil t)))
          ;; Its role readable, the same for every agent.
          (should (eq (get-text-property (string-search "builder" text) 'face text) 'agent-workspace-label)))
        (agent-workspace-mode-line-select (list 'mouse-1 (list (selected-window) 1 '(0 . 0) 0)))
        (should (eq selected agent))
        (should (equal (substring-no-properties (agent-workspace-tab-prefix (current-buffer))) "▌A ")))
      ;; No longer in the crew.
      (let ((agent-workspace--crews (make-hash-table :test #'equal)))
        (let ((text (agent-workspace-mode-line)))
          (should (equal (substring-no-properties text) " ▌A ada "))
          (should (eq (get-text-property 1 'face text) 'shadow)))
        (should (eq (get-text-property 0 'face (agent-workspace-tab-prefix (current-buffer))) 'shadow)))
      (find-file (expand-file-name "README" project))
      (should-not (agent-workspace-mode-line))
      (should-not (agent-workspace-tab-prefix (current-buffer))))))

(ert-deftest agent-workspace-worktree/its-mode-line-worked-out-once ()
  "Its files' mode line and tab, asked at each redisplay: a forgotten agent's
name (its git files) and its project's true name (its crew not open) read
once, then kept until the crew changes (opened, closed, an agent made or
forgotten), an agent is renamed or given a role, or the buffer's file
changes."
  (let* ((project (agent-workspace-test-worktree--project "worked-out-once"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (reads 0))
    (agent-workspace-test-with-reset
      (find-file (expand-file-name "README" dir))
      (let ((agent-workspace--crews (make-hash-table :test #'equal)))
        (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌A ada "))
        (cl-letf* ((insert-file-contents (symbol-function 'insert-file-contents))
                   (file-truename (symbol-function 'file-truename))
                   ((symbol-function 'insert-file-contents)
                    (lambda (&rest args) (cl-incf reads) (apply insert-file-contents args)))
                   ((symbol-function 'file-truename)
                    (lambda (&rest args) (cl-incf reads) (apply file-truename args))))
          (dotimes (_ 3)
            (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌A ada "))
            (should (equal (substring-no-properties (agent-workspace-tab-prefix (current-buffer))) "▌A ")))
          (should (= reads 0))
          ;; Its crew opened: the agent, in its colour.
          (puthash project (list agent) agent-workspace--crews)
          (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌A ada · builder "))
          (should-not (eq (get-text-property 0 'face (agent-workspace-tab-prefix (current-buffer))) 'shadow))
          (setq reads 0)
          (dotimes (_ 3) (agent-workspace-mode-line) (agent-workspace-tab-prefix (current-buffer)))
          (should (= reads 0))
          ;; Given a role: its worktree moved, this file's no longer its.
          (agent-workspace-worktree-move agent "ada" "reviewer")
          (let ((agent-workspace--crew-loading t)) ; crew.json not written
            (agent-workspace--changed agent 'role))
          (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌B builder-ada "))
          ;; Its crew closed: its file there now, a forgotten agent's name.
          (find-file (expand-file-name "README" (agent-workspace-agent-worktree agent)))
          (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌A ada · reviewer "))
          (remhash project agent-workspace--crews)
          (should (equal (substring-no-properties (agent-workspace-mode-line)) " ▌A ada "))
          (should (eq (get-text-property 0 'face (agent-workspace-tab-prefix (current-buffer))) 'shadow)))))))

(ert-deftest agent-workspace-worktree/a-forgotten-agent-s-name-on-an-issue-s-branch ()
  "A worktree a forgotten agent left on an issue's branch: its name from its
lock's reason; unlocked, from agent/NAME if it rests there, else its
folder's."
  (let* ((project (agent-workspace-test-worktree--project "forgotten-name"))
         (agent (agent-workspace-test-worktree--agent project "ada"))
         (dir (agent-workspace-worktree-ensure agent))
         (file (expand-file-name "README" dir)))
    (agent-workspace-give agent "demo-1" "One")
    (let ((agent-workspace--crews (make-hash-table :test #'equal)))
      (should (equal (agent-workspace-worktree-of file) (list project "ada")))
      (let ((default-directory project))
        (agent-workspace-test-worktree--git "worktree" "unlock" (directory-file-name dir)))
      (should (equal (agent-workspace-worktree-of file) (list project "builder-ada")))
      (let ((default-directory dir))
        (agent-workspace-test-worktree--git "switch" "-q" "agent/ada"))
      (should (equal (agent-workspace-worktree-of file) (list project "ada"))))))

(provide 'agent-workspace-worktree-tests)

;;; agent-workspace-worktree-tests.el ends here
