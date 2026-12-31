;;; agent-workspace-new-tests.el --- Tests for Agent workspace: new  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-new.el and request.el, with cmd/agent-workspace:
;; making an agent. Its name made from the pool, what you're asked, made from
;; an issue, a failing step said; from the shell. In throwaway git
;; repositories; no session starts (test-agent-workspace-session.el runs them).

;;; Code:

(require 'agent-workspace-test-helper)

;; Required by the test that needs it, when it's there: not to compile.
(declare-function nerd-icons-mdicon "nerd-icons")

;; Git as git is, not as your ~/.gitconfig has it (hooks, signing...).
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

(defconst agent-workspace-test-awn-script agent-workspace-command)

;; ====== HELPERS ======

(defun agent-workspace-test-new--git (&rest args)
  "Run git with ARGS in `default-directory'; its output."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process "git" nil t nil args))
      (error "git %S: %s" args (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-test-new--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awn/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory dir))
      (agent-workspace-test-new--git "init" "-q" "-b" "main")
      (write-region "hello\n" nil "README")
      (agent-workspace-test-new--git "add" "README")
      (agent-workspace-test-new--git "-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defmacro agent-workspace-test-new (name &rest body)
  "BODY in a new project NAME (`project', `default-directory'), with crews of
its own and no session started: an agent's start leaves it at the desk;
`started' lists the agents started, `sent' what they were sent."
  (declare (indent 1))
  `(let* ((project (agent-workspace-test-new--project ,name))
          (default-directory project)
          (agent-workspace--crews (make-hash-table :test #'equal))
          (started nil)
          (sent nil))
     (ignore started sent)
     (cl-letf (((symbol-function 'agent-workspace--start)
                (lambda (agent)
                  (push (agent-workspace-agent-name agent) started)
                  (setf (agent-workspace-agent-state agent) 'desk)
                  t))
               ((symbol-function 'agent-workspace-send)
                (lambda (agent text &rest args)
                  (push (list (agent-workspace-agent-name agent) text args) sent)
                  'sent)))
       ,@body)))

(defun agent-workspace-test-new--agent (project name &optional role state)
  "An agent record NAME (ROLE, STATE) put in PROJECT's crew."
  (let ((agent (agent-workspace--make-agent :name name :role (or role "builder") :colour "blue"
                                            :state (or state 'desk) :project project)))
    (puthash project (append (gethash project agent-workspace--crews) (list agent))
             agent-workspace--crews)
    agent))

(defmacro agent-workspace-test-new--answering (answers &rest body)
  "BODY with the minibuffer's questions answered with ANSWERS, in order
\(`completing-read' and `read-string' alike); `asked' lists their prompts."
  (declare (indent 1))
  `(let ((answers ,answers)
         (asked nil))
     (cl-letf* ((answer (lambda (prompt &rest _)
                          (push prompt asked)
                          (or (pop answers) (error "Asked more: %s" prompt))))
                ((symbol-function 'completing-read) answer)
                ((symbol-function 'read-string) answer)
                ((symbol-function 'sit-for) #'ignore))
       ,@body)))

;; ====== A NAME ======

(ert-deftest agent-workspace-new/names ()
  "A name is typed after # in the room: a lowercase letter, then lowercase
letters, digits or -."
  (dolist (name '("ada" "builder-3" "a" "x2" "abcdefghijabcdefghij"))
    (should (agent-workspace-name-valid-p name)))
  (dolist (name '("Ada" "x_y" "3ada" "-ada" "ada lovelace" "abcdefghijabcdefghijk" "ádá" ""))
    (should-not (agent-workspace-name-valid-p name))))

(ert-deftest agent-workspace-new/a-name-from-the-pool ()
  "The pool's first name not in use, whose initial no agent has, not left by
a forgotten agent; none left, its role and a number."
  (agent-workspace-test-new "pool"
    (should (equal (agent-workspace-pool-name project "builder") "ada"))
    (agent-workspace-test-new--agent project "ada")
    (should (equal (agent-workspace-pool-name project "builder") "grace"))
    ;; An initial taken: george has g, so grace is passed over.
    (agent-workspace-test-new--agent project "george")
    (should (equal (agent-workspace-pool-name project "builder") "linus"))
    ;; Left by a forgotten agent: its branch, or its worktree.
    (agent-workspace-test-new--git "branch" "agent/linus")
    (make-directory (expand-file-name ".agent-shell/worktrees/ken" project) t)
    (should (equal (agent-workspace-pool-name project "builder") "ivan"))
    ;; The pool run out.
    (let ((agent-workspace-names '("ada" "grace")))
      (should (equal (agent-workspace-pool-name project "builder") "builder-1"))
      (agent-workspace-test-new--agent project "builder-1")
      (agent-workspace-test-new--git "branch" "agent/builder-2")
      (should (equal (agent-workspace-pool-name project "builder") "builder-3")))))

;; ====== WHAT YOU'RE ASKED ======

(defun agent-workspace-test-new--rows (project width &optional names)
  "The role picker's rows for PROJECT's roles (or NAMES), WIDTH columns
wide, as shown: icon, name, the rest; each (NAME . TEXT)."
  (mapcar (lambda (row) (cons (car row) (substring-no-properties (concat (nth 2 row) (nth 1 row) (nth 3 row)))))
          (agent-workspace--role-rows
           (agent-workspace--role-facts project (or names (mapcar #'car (agent-workspace-roles project))))
           width)))

(defun agent-workspace-test-new--crew-of-three (project)
  "ada and sam (scribe: its max) at work in PROJECT's crew, ken asleep."
  (agent-workspace-test-new--agent project "ada" "builder")
  (agent-workspace-test-new--agent project "ken" "builder" 'asleep)
  (agent-workspace-test-new--agent project "sam" "scribe"))

(ert-deftest agent-workspace-new/the-role-picker-s-columns ()
  "Each role a row of columns lined up from row to row: its icon (its
glyph in a terminal), name, description, how many run of its max, its model
\(none: your default), its mode (none: auto), its labels, who it hands its
issues to; a role without labels or hands-to, nothing there; one at its max,
dimmed, \"at its max\" in place of its last columns."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "columns"
      (agent-workspace-test-new--crew-of-three project)
      (let ((default-directory project))
        (make-directory ".agent-workspace/roles" t)
        (write-region "---\ndescription: triages\nmodel: haiku\nmode: plan\n---\nTriage.\n" nil
                      ".agent-workspace/roles/triager.md")
        (write-region "---\ndescription: tidies\n---\nTidy.\n" nil ".agent-workspace/roles/tidier.md"))
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 200))
                     '("⚙ builder       builds what you give it           1 of 4  your default  auto  build                    → reviewer"
                       "⌕ investigator  investigates what you give it     0 of 2  your default  auto  investigation, incident  → builder"
                       "◎ reviewer      reviews a branch you point it to  0 of 2  your default  auto  review                   → builder"
                       "✎ scribe        writes issues with you            1 of 1  at its max"
                       "▶ tidier        tidies                                    your default  auto"
                       "▶ triager       triages                                   haiku         plan")))
      ;; Their faces: the icon its colour, the count the text's, the rest
      ;; dimmed; the role at its max, all of it.
      (pcase-let ((`(_ ,name ,icon ,rest ,_) (car (agent-workspace--role-rows
                                                   (agent-workspace--role-facts project '("builder" "scribe")) 200))))
        (should (equal (get-text-property 0 'face icon)
                       (list :foreground (face-foreground 'ansi-color-blue nil t))))
        (should-not (get-text-property 0 'face name))
        (should-not (get-text-property (string-search "1 of 4" rest) 'face rest))
        (should (eq (get-text-property (string-search "your default" rest) 'face rest) 'shadow)))
      (pcase-let ((`(_ ,name ,icon ,rest ,_) (cadr (agent-workspace--role-rows
                                                    (agent-workspace--role-facts project '("builder" "scribe")) 200))))
        (should (memq 'shadow (ensure-list (get-text-property 0 'face name))))
        (should (eq (get-text-property 0 'face icon) 'shadow))
        (should (memq 'shadow (ensure-list (get-text-property (string-search "at its max" rest) 'face rest))))))))

(ert-deftest agent-workspace-new/a-role-s-icon-in-its-colour ()
  "A role's icon in the role picker in its colour: one of the theme's or
one of the agent workspace's own."
  (dolist (colour '("blue" "orange"))
    (let ((icon (plist-get (agent-workspace--role-cells-1 (list "tidier" :spec (list :colour colour :glyph "▶") :count 0))
                           :icon))
          (fg (face-foreground (agent-workspace-colour-face colour) nil t)))
      (should (stringp fg))
      (should (equal (get-text-property 0 'face icon) (list :foreground fg))))))

(ert-deftest agent-workspace-new/the-role-picker-says-deny-not-held ()
  "A role whose deny its kind can't hold (neither its own rules nor a mode
that asks): \"deny not held\" after its mode, as the check warns; one
whose kind asks before each tool, that mode and nothing more; Claude
Code's, nothing more."
  (let ((agent-workspace-kinds (append '((neither :config ignore) (asks :config ignore :asking-mode "ask"))
                                       agent-workspace-kinds)))
    (agent-workspace-test-with-four-starters
      (agent-workspace-test-new "deny"
        (let ((default-directory project))
          (make-directory ".agent-workspace/roles" t)
          (write-region "---\ndescription: tidies\nkind: neither\ndeny: Edit\n---\nTidy.\n" nil
                        ".agent-workspace/roles/tidier.md")
          (write-region "---\ndescription: asks first\nkind: asks\ndeny: Edit\n---\nAsk.\n" nil
                        ".agent-workspace/roles/asker.md"))
        (let ((rows (agent-workspace-test-new--rows project 200 '("tidier" "asker" "builder"))))
          (should (string-suffix-p "default · deny not held" (string-trim-right (cdr (assoc "tidier" rows)))))
          (should (string-suffix-p "ask" (string-trim-right (cdr (assoc "asker" rows)))))
          (should-not (string-search "deny not held" (cdr (assoc "builder" rows)))))
        (pcase-let ((`(_ ,_ ,_ ,rest ,_) (assoc "tidier" (agent-workspace--role-rows
                                                           (agent-workspace--role-facts project '("tidier")) 200))))
          (should (eq (get-text-property (string-search "deny not held" rest) 'face rest) 'warning)))))))

(ert-deftest agent-workspace-new/the-role-picker-narrower ()
  "In a narrower minibuffer, columns go from the right: hands-to, then the
labels (at 80 columns), the mode, the model; the description cut with …
last; icon, name and count always there; no row wider than it."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "narrower"
      (agent-workspace-test-new--crew-of-three project)
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 80))
                     '("⚙ builder       builds what you give it           1 of 4  your default  auto"
                       "⌕ investigator  investigates what you give it     0 of 2  your default  auto"
                       "◎ reviewer      reviews a branch you point it to  0 of 2  your default  auto"
                       "✎ scribe        writes issues with you            1 of 1  at its max")))
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 74))
                     '("⚙ builder       builds what you give it           1 of 4  your default"
                       "⌕ investigator  investigates what you give it     0 of 2  your default"
                       "◎ reviewer      reviews a branch you point it to  0 of 2  your default"
                       "✎ scribe        writes issues with you            1 of 1  at its max")))
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 60))
                     '("⚙ builder       builds what you give it   1 of 4"
                       "⌕ investigator  investigates what you g…  0 of 2"
                       "◎ reviewer      reviews a branch you po…  0 of 2"
                       "✎ scribe        writes issues with you    1 of 1  at its max")))
      ;; Narrower still: down to its icon, name and count (at its max: the
      ;; row dimmed says it).
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 30))
                     '("⚙ builder       build…  1 of 4" "⌕ investigator  inves…  0 of 2"
                       "◎ reviewer      revie…  0 of 2" "✎ scribe        write…  1 of 1")))
      (should (equal (mapcar #'cdr (agent-workspace-test-new--rows project 24))
                     '("⚙ builder       1 of 4" "⌕ investigator  0 of 2" "◎ reviewer      0 of 2" "✎ scribe        1 of 1")))
      (dolist (width '(200 113 100 80 74 60 50 40 34 30 24 22))
        (dolist (row (agent-workspace-test-new--rows project width))
          (should (<= (string-width (cdr row)) width))
          (should (string-match-p (format "\\`. %s +.*[0-9] of [0-9]" (car row)) (cdr row))))))))

(ert-deftest agent-workspace-new/the-role-picker-s-ready-issues ()
  "After a role's labels, how many issues the app's issue list has ready
for it; none fetched (no app), nothing."
  (agent-workspace-test-new "ready"
    (should-not (string-search "ready" (cdr (assoc "builder" (agent-workspace-test-new--rows project 200)))))
    (cl-letf (((symbol-function 'agent-workspace-issues-ready)
               (lambda (_project) '((:id "p-1" :role "builder") (:id "p-2" :role "builder")
                                    (:id "p-3" :role "reviewer") (:id "p-4" :role nil)))))
      (let ((rows (agent-workspace-test-new--rows project 200)))
        (should (string-search "  build ·2 ready  " (cdr (assoc "builder" rows))))
        (should (string-search "  review ·1 ready" (cdr (assoc "reviewer" rows))))
        (should-not (string-search "ready" (cdr (assoc "investigator" rows))))))))

(ert-deftest agent-workspace-new/the-role-picker-s-icons ()
  "A role's icon: its nerd icon in the GUI, its glyph in a terminal, ▶
without one; a column, then a space, before its name."
  (agent-workspace-test-new "icons"
    (let ((facts (agent-workspace--role-facts project '("builder"))))
      (should (equal (substring-no-properties (nth 2 (car (agent-workspace--role-rows facts 200)))) "⚙ "))
      (skip-unless (require 'nerd-icons nil t))
      (cl-letf (((symbol-function 'agent-workspace--graphic-p) #'always)
                ;; Its font installed (batch Emacs has none).
                ((symbol-function 'agent-workspace--nerd-font-p) #'always))
        (let ((icon (nth 2 (car (agent-workspace--role-rows facts 200)))))
          (should (equal (substring-no-properties icon)
                         (concat (substring-no-properties (nerd-icons-mdicon "nf-md-hammer")) " "))))))))

(ert-deftest agent-workspace-new/the-role-picker-reads-nothing ()
  "The picker's rows, as the completion UI asks for them (moving through
the list, the minibuffer resized), with its crews too: nothing read from
disk, nothing run."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "nothing"
      (agent-workspace-test-new--crew-of-three project)
      (let ((touched nil))
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt roles &rest _)
                     (let ((affix (plist-get completion-extra-properties :affixation-function))
                           (spy (lambda (&rest args) (push args touched))))
                       (dolist (fn '(agent-workspace--roles-read agent-workspace--crew-specs-read
                                                                 file-attributes insert-file-contents
                                                                 directory-files call-process make-process))
                         (advice-add fn :before spy '((name . agent-workspace-test-awn-spy))))
                       (unwind-protect
                           (progn
                             (dotimes (_ 3)
                               (should (equal (mapcar #'car (funcall affix roles)) roles)))
                             ;; What the completion UI gives: (CANDIDATE PREFIX SUFFIX), the
                             ;; candidate as it gave it (its matches highlighted), dimmed
                             ;; at its max.
                             (let ((rows (funcall affix (list (propertize "builder" 'face 'completions-common-part)
                                                              "scribe"))))
                               (should (string-match-p "\\`builds what you give it +1 of 4"
                                                       (string-trim (substring-no-properties (nth 2 (car rows))))))
                               (should (eq (get-text-property 0 'face (car (car rows))) 'completions-common-part))
                               (should (memq 'shadow (ensure-list (get-text-property 0 'face (car (cadr rows))))))))
                         (dolist (fn '(agent-workspace--roles-read agent-workspace--crew-specs-read
                                                                   file-attributes insert-file-contents
                                                                   directory-files call-process make-process))
                           (advice-remove fn 'agent-workspace-test-awn-spy))))
                     "builder")))
          (should (equal (agent-workspace-read-role project) "builder"))
          (should (equal (agent-workspace-read-role-or-crew project) "builder"))
          (should-not touched))))))

(ert-deftest agent-workspace-new/a-full-role-refused ()
  "A role at its max is refused, and asked again; the role given is
offered first, where it is in its group; an empty answer is it."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "full"
      (agent-workspace-test-new--agent project "sam" "scribe")
      (agent-workspace-test-new--answering '("scribe" "investigator")
        (let ((collection nil))
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (prompt roles &rest args)
                       (push prompt asked)
                       (setq collection roles)
                       (should (equal (nth 4 args) "reviewer"))
                       (pop answers))))
            (should (equal (agent-workspace-read-role project "reviewer") "investigator"))
            (should (equal collection '("builder" "investigator" "reviewer" "scribe")))
            (should (= (length asked) 2)))))
      (agent-workspace-test-new--answering '("")
        (should (equal (agent-workspace-read-role project "reviewer") "reviewer"))))))

(ert-deftest agent-workspace-new/a-starter-as-many-as-you-add ()
  "No starter has a max: with five agents of each at the desk, c's menu dims
none of them, a sixth of any is taken as it's answered, the lead too."
  (let ((agent-workspace--roles-cache (make-hash-table :test #'equal)))
    (agent-workspace-test-new "lead"
      (let ((collection nil))
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt roles &rest _) (setq collection roles) "lead")))
          (should (equal (agent-workspace-read-role project) "lead")))
        (should (member "lead" collection)))
      (let ((roles (mapcar #'car (agent-workspace-roles project))))
        (dolist (role roles)
          (dotimes (n 5)
            (agent-workspace-test-new--agent project (format "%s-%d" role n) role)))
        (pcase-dolist (`(,name ,_ ,_ ,suffix ,dim)
                       (agent-workspace--role-rows (agent-workspace--role-facts project roles) 200))
          (ert-info (name)
            (should-not dim)
            (should-not (string-search "at its max" suffix))))
        (dolist (role roles)
          (ert-info (role)
            (agent-workspace-test-new--answering (list role)
              (should (equal (agent-workspace-read-role project) role))
              (should (= (length asked) 1)))))))))

(defun agent-workspace-test-new--four-kinds (project)
  "PROJECT's roles of all four kinds: a local one of its own (mine), a local
one replacing the project's (tester) and one replacing a starter
\(reviewer), a project's one replacing a starter (builder), the other
starters, and two files left out (broken; a local scribe, named as the
starter it fails to replace)."
  (let ((own (expand-file-name ".agent-workspace/roles/" project))
        (local (expand-file-name ".agent-shell/agent-workspace/roles/" project)))
    (make-directory own t)
    (make-directory local t)
    (write-region "---\ndescription: makes things\n---\n" nil (expand-file-name "builder.md" own))
    (write-region "---\ndescription: tests\nlabels: test\n---\n" nil (expand-file-name "tester.md" own))
    (write-region "---\ndescription: my tests\nlabels: test\n---\n" nil (expand-file-name "tester.md" local))
    (write-region "---\ndescription: my reviews\n---\n" nil (expand-file-name "reviewer.md" local))
    (write-region "---\ndescription: mine\n---\n" nil (expand-file-name "mine.md" local))
    (write-region "---\ndescription: broken\nmode: autoo\n---\n" nil (expand-file-name "broken.md" own))
    (write-region "---\nmax: lots\n---\n" nil (expand-file-name "scribe.md" local))))

(defmacro agent-workspace-test-new--no-warnings (&rest body)
  "BODY, its warnings not shown."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'display-warning) #'ignore)) ,@body))

(ert-deftest agent-workspace-new/the-role-picker-s-groups ()
  "The roles grouped by where they come from (local, project, starters),
then the role files left out; a replaced role says so at its row's end, the
one it replaced not listed; a left-out file: ✗, its first error in place of
what it does, dimmed, named ORIGIN/NAME when a role listed has its name;
the columns lined up across the groups."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "groups"
      (agent-workspace-test-new--four-kinds project)
      (agent-workspace-test-new--no-warnings
        (let ((facts (agent-workspace--role-picker project)))
          (should (equal (mapcar (lambda (fact) (cons (car fact) (agent-workspace--role-group fact))) facts)
                         '(("reviewer" . local) ("tester" . local) ("mine" . local)
                           ("builder" . project)
                           ("investigator" . starter) ("scribe" . starter)
                           ("broken" . out) ("local/scribe" . out))))
          (should (equal (mapcar #'agent-workspace--role-group-title
                                 '(local project starter worker once crew save out))
                         '("local · .agent-shell/agent-workspace/roles" "project · .agent-workspace/roles"
                           "starters" "any role" "one job" "crews" "the project's crew · .agent-workspace/crew.json" "left out")))
          (should (equal (mapcar (lambda (row) (substring-no-properties (concat (nth 2 row) (nth 1 row) (nth 3 row))))
                                 (agent-workspace--role-rows facts 200))
                         '("▶ reviewer      my reviews                             your default  auto                                      replaces the starter"
                           "▶ tester        my tests                               your default  auto  test                                replaces the project's"
                           "▶ mine          mine                                   your default  auto"
                           "▶ builder       makes things                           your default  auto                                      replaces the starter"
                           "⌕ investigator  investigates what you give it  0 of 2  your default  auto  investigation, incident  → builder"
                           "✎ scribe        writes issues with you         0 of 1  your default  auto"
                           "✗ broken        line 3: mode autoo: not one of default, acceptEdits, plan, auto, dontAsk, bypassPermissions"
                           "✗ local/scribe  line 1: no description: say what it does (description: ...)")))
          ;; Narrower: the role replaced goes first, then hands-to; a left-out
          ;; file's error cut to fit; no row wider than the minibuffer.
          (should (equal (mapcar (lambda (row) (substring-no-properties (concat (nth 2 row) (nth 1 row) (nth 3 row))))
                                 (agent-workspace--role-rows facts 100))
                         '("▶ reviewer      my reviews                             your default  auto"
                           "▶ tester        my tests                               your default  auto  test"
                           "▶ mine          mine                                   your default  auto"
                           "▶ builder       makes things                           your default  auto"
                           "⌕ investigator  investigates what you give it  0 of 2  your default  auto  investigation, incident"
                           "✎ scribe        writes issues with you         0 of 1  your default  auto"
                           "✗ broken        line 3: mode autoo: not one of default, acceptEdits, plan, auto, dontAsk, bypassPer…"
                           "✗ local/scribe  line 1: no description: say what it does (description: ...)")))
          (dolist (width '(200 140 100 80 60 40 30 24))
            (dolist (row (agent-workspace--role-rows facts width))
              (should (<= (string-width (substring-no-properties (concat (nth 2 row) (nth 1 row) (nth 3 row))))
                          width))))
          ;; A left-out row: its icon, name and the rest dimmed.
          (pcase-let ((`(_ ,name ,icon ,rest ,dim) (assoc "broken" (agent-workspace--role-rows facts 200))))
            (should dim)
            (should (memq 'shadow (ensure-list (get-text-property 0 'face name))))
            (should (eq (get-text-property 0 'face icon) 'shadow))
            (should (memq 'shadow (ensure-list (get-text-property (string-search "line 3" rest) 'face rest)))))
          ;; The role replaced, dimmed.
          (let ((rest (nth 3 (assoc "builder" (agent-workspace--role-rows facts 200)))))
            (should (eq (get-text-property (string-search "replaces" rest) 'face rest) 'shadow))))))))

(ert-deftest agent-workspace-new/the-role-picker-s-dividers ()
  "The completion is told its groups (each its divider's title) and to keep
their order; the default is selected where it is: under vertico, given as
none (vertico would move it to the top, out of its group)."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "dividers"
      (agent-workspace-test-new--four-kinds project)
      (agent-workspace-test-new--no-warnings
        (let (seen)
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (_prompt roles &rest args)
                       (let ((group (plist-get completion-extra-properties :group-function)))
                         (setq seen (list (mapcar (lambda (role) (funcall group role nil)) roles)
                                          (funcall group "builder" 'transform)
                                          (funcall (plist-get completion-extra-properties :display-sort-function)
                                                   (reverse roles))
                                          (nth 4 args))))
                       "mine")))
            (should (equal (agent-workspace-read-role project "builder") "mine"))
            (should (equal (car seen)
                           '("local · .agent-shell/agent-workspace/roles" "local · .agent-shell/agent-workspace/roles"
                             "local · .agent-shell/agent-workspace/roles" "project · .agent-workspace/roles"
                             "starters" "starters" "left out" "left out")))
            (should (equal (nth 1 seen) "builder"))
            (should (equal (nth 2 seen) (reverse '("reviewer" "tester" "mine" "builder" "investigator" "scribe"
                                                   "broken" "local/scribe"))))
            (should (equal (nth 3 seen) "builder"))
            (dlet ((vertico-mode t))
              (agent-workspace-read-role project "builder")
              (should-not (nth 3 seen)))))))))

(ert-deftest agent-workspace-new/a-left-out-role-refused ()
  "A role file left out is refused, naming its file and line, and asked
again; never offered first."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "left-out"
      (agent-workspace-test-new--four-kinds project)
      (agent-workspace-test-new--no-warnings
        (let ((messages nil))
          (cl-letf (((symbol-function 'message)
                     (lambda (format &rest args) (push (apply #'format format args) messages))))
            (agent-workspace-test-new--answering '("broken" "")
              (should (equal (agent-workspace-read-role project "broken") "reviewer"))
              (should (= (length asked) 2))))
          (should (string-match-p
                   "\\`Left out: .*/\\.agent-workspace/roles/broken\\.md:3: mode autoo: not one of"
                   (car (last messages)))))))))

;; ====== CREWS IN THE MENU ======

(defun agent-workspace-test-new--three-crews (project)
  "PROJECT's own crews: pair (in place of the starter), scribe (named as a
role) and broken (left out)."
  (let ((own (expand-file-name ".agent-workspace/crews/" project)))
    (make-directory own t)
    (write-region "---\ndescription: mine, with a long description for once\nagents: builder 3\n---\n" nil
                  (expand-file-name "pair.md" own))
    (write-region "---\ndescription: named as a role\nagents: scribe\n---\n" nil (expand-file-name "scribe.md" own))
    (write-region "---\ndescription: broken\nagents: wizard\n---\n" nil (expand-file-name "broken.md" own))))

(defun agent-workspace-test-new--crew-rows (facts width)
  "The picker's rows for FACTS, WIDTH columns wide, as shown."
  (mapcar (lambda (row) (substring-no-properties (concat (nth 2 row) (nth 1 row) (nth 3 row))))
          (agent-workspace--role-rows facts width)))

(ert-deftest agent-workspace-new/the-crews-in-the-menu ()
  "With crews: Worker, then For one job, after the roles' groups, what each
does in the rest of its row; then a section of the crews, before the files left out (a crew file's among them): the local ones, the project's, then
the starters. A row each: its icon, its name (crew/NAME when a role has
it), its description in the roles' column, then its agents, what it would
add and where it comes from, lined up; nothing to add: dimmed, saying so.
Narrower: where it comes from goes first, then its agents; what it would
add is cut last; no row wider than the minibuffer.  While agents run, Save
as the project's crew after them, under its file's divider, what it does
in the rest of its row, its long name widening no column."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "crews"
      (agent-workspace-test-new--agent project "ada" "scribe")
      (agent-workspace-test-new--three-crews project)
      (agent-workspace-test-new--no-warnings
        (let ((facts (agent-workspace--role-picker project t)))
          (should (equal (mapcar (lambda (fact) (cons (car fact) (agent-workspace--role-group fact))) facts)
                         '(("builder" . starter) ("investigator" . starter) ("reviewer" . starter)
                           ("scribe" . starter) ("Worker" . worker) ("For one job" . once) ("crew/scribe" . crew) ("pair" . crew) ("review" . crew)
                           ("Save as the project's crew" . save) ("broken" . out))))
          (should (equal (agent-workspace--role-group-title 'crew) "crews"))
          (should (equal (agent-workspace--role-group-title 'save) "the project's crew · .agent-workspace/crew.json"))
          (should (equal (agent-workspace-test-new--crew-rows facts 200)
                         '("⚙ builder       builds what you give it                 0 of 4  your default  auto  build                    → reviewer"
                           "⌕ investigator  investigates what you give it           0 of 2  your default  auto  investigation, incident  → builder"
                           "◎ reviewer      reviews a branch you point it to        0 of 2  your default  auto  review                   → builder"
                           "✎ scribe        writes issues with you                  1 of 1  at its max"
                           "▶ Worker        an agent with no role of its own: it takes the role of each issue it's given"
                           "➀ For one job   an agent that does one job, returns its result and leaves: its role, then its job"
                           "⁂ crew/scribe   named as a role                         scribe                       nothing to add  project"
                           "⁂ pair          mine, with a long description for once  builder 3                    + worker 3      project, replaces the starter"
                           "⁂ review        write, build, review                    scribe, builder 2, reviewer  + worker 3"
                           "⇩ Save as the project's crew  the crew as it is (1 agent) in .agent-workspace/crew.json, for you to commit"
                           "✗ broken        line 3: agents wizard: no such role (builder, investigator, reviewer, scribe)")))
          (should (equal (agent-workspace-test-new--crew-rows facts 100)
                         '("⚙ builder       builds what you give it                 0 of 4  your default  auto"
                           "⌕ investigator  investigates what you give it           0 of 2  your default  auto"
                           "◎ reviewer      reviews a branch you point it to        0 of 2  your default  auto"
                           "✎ scribe        writes issues with you                  1 of 1  at its max"
                           "▶ Worker        an agent with no role of its own: it takes the role of each issue it's given"
                           "➀ For one job   an agent that does one job, returns its result and leaves: its role, then its job"
                           "⁂ crew/scribe   named as a role                         scribe                       nothing to add"
                           "⁂ pair          mine, with a long description for once  builder 3                    + worker 3"
                           "⁂ review        write, build, review                    scribe, builder 2, reviewer  + worker 3"
                           "⇩ Save as the project's crew  the crew as it is (1 agent) in .agent-workspace/crew.json, for you to…"
                           "✗ broken        line 3: agents wizard: no such role (builder, investigator, reviewer, scribe)")))
          (should (equal (agent-workspace-test-new--crew-rows facts 60)
                         '("⚙ builder       builds what you give it   0 of 4"
                           "⌕ investigator  investigates what you g…  0 of 2"
                           "◎ reviewer      reviews a branch you po…  0 of 2"
                           "✎ scribe        writes issues with you    1 of 1  at its max"
                           "▶ Worker        an agent with no role of its own: it takes …"
                           "➀ For one job   an agent that does one job, returns its res…"
                           "⁂ crew/scribe   named as a role           nothing to add"
                           "⁂ pair          mine, with a long descr…  + worker 3"
                           "⁂ review        write, build, review      + worker 3"
                           "⇩ Save as the project's crew  the crew as it is (1 agent) i…"
                           "✗ broken        line 3: agents wizard: no such role (builde…")))
          ;; Its name alone wider than the narrowest: itself, nothing after.
          (dolist (width '(200 140 100 80 60 40 30 24))
            (dolist (row (agent-workspace-test-new--crew-rows facts width))
              (should (<= (string-width row) (max width (string-width "⇩ Save as the project's crew"))))))
          (should (equal (car (last (agent-workspace-test-new--crew-rows facts 30) 2)) "⇩ Save as the project's crew"))
          ;; Nothing to add: dimmed, the whole of it; what it would add, not.
          (pcase-let ((`(_ ,name ,icon ,rest ,dim) (assoc "crew/scribe" (agent-workspace--role-rows facts 200))))
            (should dim)
            (should (memq 'shadow (ensure-list (get-text-property 0 'face name))))
            (should (eq (get-text-property 0 'face icon) 'shadow))
            (should (memq 'shadow (ensure-list (get-text-property (string-search "nothing" rest) 'face rest)))))
          (pcase-let ((`(_ ,_ ,icon ,rest ,dim) (assoc "review" (agent-workspace--role-rows facts 200))))
            (should-not dim)
            (should-not (get-text-property 0 'face icon))
            (should (eq (get-text-property (string-search "scribe" rest) 'face rest) 'shadow))
            (should-not (get-text-property (string-search "+ worker" rest) 'face rest))))
        ;; Without crews (a role to change, e), as before.
        (should-not (seq-some (lambda (fact) (plist-get (cdr fact) :crew)) (agent-workspace--role-picker project)))))))

(ert-deftest agent-workspace-new/a-crew-picked ()
  "c, a crew picked: what the crew lacks made, no name asked, nor with C-u
its model, mode and colour; returned. Again: nothing to add, refused, asked
again. A crew file left out: refused, naming its file and line."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "crew-picked"
      (agent-workspace-test-new--three-crews project)
      (agent-workspace-test-new--no-warnings
        (agent-workspace-test-new--answering '("review")
          (let ((made (agent-workspace-new '(4))))
            (should (equal (car asked) "Role or crew: "))
            (should (= (length asked) 1))
            (should (equal (mapcar (lambda (agent) (list (agent-workspace-agent-name agent)
                                                         (agent-workspace-agent-role agent)))
                                   made)
                           '(("ada" "scribe") ("grace" nil) ("linus" nil) ("ken" nil))))
            (should (equal (mapcar #'agent-workspace-worker-p made) '(nil t t t)))
            (should (equal (agent-workspace-agents project) made))
            ;; Each as its worktree is there.
            (agent-workspace-test-settled)
            (should (equal (sort started #'string<) '("ada" "grace" "ken" "linus")))))
        (let ((messages nil))
          (cl-letf (((symbol-function 'message)
                     (lambda (format &rest args) (when format (push (apply #'format format args) messages)))))
            (agent-workspace-test-new--answering '("review" "broken" "investigator" "")
              (let ((agent (agent-workspace-new)))
                (should (equal (agent-workspace-agent-role agent) "investigator"))
                (should (= (length asked) 4))))
            (should (member "Nothing to add: the crew has every agent of review already (scribe, builder 2, reviewer)"
                            messages))
            (should (seq-some (lambda (message)
                                (string-match-p "\\`Left out: .*/\\.agent-workspace/crews/broken\\.md:3: agents wizard"
                                                message))
                              messages))))))))

(ert-deftest agent-workspace-new/a-crew-s-flows-offered ()
  "A crew picked: the flows it works by offered once its agents are made;
nothing for a crew's request from the shell."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "crew-flows"
      (let ((own (expand-file-name ".agent-workspace/crews/" project))
            (offered nil))
        (make-directory own t)
        (write-region "---\ndescription: d\nagents: builder\nflows: build\n---\n" nil (expand-file-name "solo.md" own) nil 'silent)
        (cl-letf (((symbol-function 'agent-workspace--crew-flows-offer)
                   (lambda (project crew)
                     (push (list (length (agent-workspace-agents project)) (plist-get crew :flows)) offered))))
          (agent-workspace-crew-make project "pair")
          (should-not offered)
          (agent-workspace-test-new--answering '("review")
            (agent-workspace-new))
          (should (equal offered '((4 nil))))
          (mapc #'agent-workspace-forget (seq-filter #'agent-workspace-worker-p
                                                     (agent-workspace-agents project)))
          (agent-workspace-test-new--answering '("solo")
            (should (= 1 (length (agent-workspace-new)))))
          (should (equal (car offered) '(2 ("build")))))))))

(ert-deftest agent-workspace-new/for-one-job ()
  "c, For one job picked: its role asked, its name, then its job (left empty,
asked again), its first message; it's made for that job, by you.  With
C-u, its model, mode and colour too."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "one-job"
      (dolist (more '(nil (4)))
        (let ((sent nil))
          (cl-letf (((symbol-function 'agent-workspace-send) (lambda (_ text &rest _) (push text sent))))
            (agent-workspace-test-new--answering
                (append '("For one job" "investigator" "") (and more '("opus" "plan" "blue"))
                        '(" " "Why is the lexer slow?"))
              (let ((agent (agent-workspace-test-new--made (agent-workspace-new more))))
                (should (equal (agent-workspace-agent-role agent) "investigator"))
                (should (agent-workspace-once-p agent))
                (should-not (agent-workspace-once-maker-name agent))
                (should (equal (agent-workspace-agent-model agent) (and more "opus")))
                (should (equal sent '("Why is the lexer slow?")))
                (should (equal (seq-take asked 2)
                               (make-list 2 (format "%s's one job: " (agent-workspace-agent-name agent)))))
                (should (equal (last asked) '("Role or crew: ")))
                (should-not answers)))))))))

(ert-deftest agent-workspace-new/no-crews-for-an-issue ()
  "c on a ready issue makes an agent for it: no crews offered, its prompt
Role:."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "crews-issue"
      (let ((collection nil))
        (agent-workspace-test-new--answering '("builder" "")
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (prompt names &rest _)
                       (push prompt asked)
                       (setq collection names)
                       (pop answers))))
            (agent-workspace-new nil "builder" "proj-a1b" "Fix it" "bug")
            (should (equal (car (last asked)) "Role: "))
            (should (equal collection '("builder" "investigator" "reviewer" "scribe")))))
        ;; Without one: Worker, For one job and the crews after the roles.
        (agent-workspace-test-new--answering '("pair")
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (prompt names &rest _)
                       (push prompt asked)
                       (setq collection names)
                       (pop answers))))
            (agent-workspace-new)
            (should (equal collection '("builder" "investigator" "reviewer" "scribe" "Worker" "For one job"
                                        "pair" "review" "Save as the project's crew")))))))))

(ert-deftest agent-workspace-new/saved-as-the-project-s-crew ()
  "c, Save as the project's crew picked: the crew saved
\(`agent-workspace-crew-save-project'), no name asked; returned what it
wrote.  Not offered while no agent runs, nor for an issue."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "save-picked"
      (agent-workspace-test-new--no-warnings
        (should-not (assoc "Save as the project's crew" (agent-workspace--role-picker project t)))
        (agent-workspace-test-new--agent project "ada" "builder")
        (should-not (assoc "Save as the project's crew" (agent-workspace--role-picker project)))
        (let ((saved nil))
          (cl-letf (((symbol-function 'agent-workspace-crew-save-project)
                     (lambda (root) (push root saved) '(:file "crew.json" :changed t))))
            (agent-workspace-test-new--answering '("Save as the project's crew")
              (should (equal (agent-workspace-new) '(:file "crew.json" :changed t)))
              (should (equal asked '("Role or crew: ")))))
          (should (equal saved (list project))))))))

(ert-deftest agent-workspace-new/its-name-asked ()
  "Left empty, the name made for it; one taken or not valid, asked again."
  (agent-workspace-test-new "name"
    (agent-workspace-test-new--agent project "ada")
    (agent-workspace-test-new--answering '("Ada" "no good" "" )
      (should (equal (agent-workspace-read-name project "builder") "grace"))
      (should (equal (car asked) "Name (empty: grace): "))
      (should (= (length asked) 3)))
    (agent-workspace-test-new--answering '(" linus ")
      (should (equal (agent-workspace-read-name project "builder") "linus")))))

(defun agent-workspace-test-new--made (agent)
  "Wait for AGENT's worktree, made in the background.  AGENT."
  (should (agent-workspace-test-wait-for (lambda () (not (agent-workspace--making-p agent))) 20))
  agent)

(ert-deftest agent-workspace-new/not-made-said ()
  "Its worktree not made: it's gone, why said in the echo area and its room."
  (agent-workspace-test-new "not-made"
    (let ((agent-workspace-worktrees-directory ".agent-shell/full")
          (said nil)
          (posted nil))
      (make-directory (expand-file-name ".agent-shell" project) t)
      (write-region "" nil (expand-file-name ".agent-shell/full" project) nil 'silent)
      (cl-letf (((symbol-function 'agent-workspace-room-post) (lambda (_project &rest entry) (push entry posted)))
                ((symbol-function 'message) (lambda (format &rest args) (push (apply #'format-message format args) said))))
        (agent-workspace-test-new--answering '("builder" "")
          (agent-workspace-test-new--made (agent-workspace-new)))
        (should-not (agent-workspace-agents project))
        (should-not started)
        (let ((why (seq-find (lambda (text) (string-prefix-p (format-message "ada's worktree: ") text)) said)))
          (should why)
          (should (member (list :kind 'note :agent "ada" :text why) posted)))))))

(ert-deftest agent-workspace-new/made-from-what-you-answer ()
  "Its role and name asked, then made: its worktree, in the crew, started;
with C-u its model, mode and colour asked too (its role's by default)."
  (agent-workspace-test-new "new"
    (agent-workspace-test-new--answering '("investigator" "")
      (let ((agent (agent-workspace-test-new--made (agent-workspace-new))))
        (should (equal (agent-workspace-agent-name agent) "ada"))
        (should (equal (agent-workspace-agent-role agent) "investigator"))
        (should (equal (agent-workspace-agent-colour agent) "magenta"))
        (should (equal started '("ada")))
        (should (file-directory-p (expand-file-name ".agent-shell/worktrees/ada" project)))
        (should (equal (agent-workspace-agents project) (list agent)))
        (should-not sent)))
    (agent-workspace-test-new--answering '("builder" "ken" "haiku" "plan" "yellow")
      (let ((agent (agent-workspace-new '(4))))
        (should (equal (list (agent-workspace-agent-model agent) (agent-workspace-agent-mode agent)
                             (agent-workspace-agent-colour agent))
                       '("haiku" "plan" "yellow")))
        (should (equal (nth 2 (reverse asked)) "Model (builder's: inherit): "))))
    (agent-workspace-test-new--answering '("reviewer" "linus" "inherit" "default" "green")
      (should-not (agent-workspace-agent-model (agent-workspace-new '(4)))))))

(defmacro agent-workspace-test-new--with-offers (&rest body)
  "BODY, three kinds' lists known: codex's and mine's share a model."
  (declare (indent 0))
  `(let ((agent-workspace-kinds '((claude-code :config ignore :claude-code t)
                                  (goose :config ignore)
                                  (codex :config ignore :models ("gpt-a" "gpt-b") :modes ("read-only" "agent"))
                                  (mine :config ignore :models ("gpt-a"))))
         (agent-workspace-models '("opus" "haiku")))
     ,@body))

(ert-deftest agent-workspace-new/a-model-of-any-kind ()
  "Every kind's models in one list, its own kind's first, each with its kind,
in that order; the same name under two kinds is two. One typed is its own
kind's, inherit keeps its kind."
  (agent-workspace-test-new "models"
    (agent-workspace-test-new--with-offers
      (let ((listed nil))
        (cl-flet ((pick (answer kind)
                    (cl-letf (((symbol-function 'completing-read)
                               (lambda (_ table &rest _)
                                 (should (eq (completion-metadata-get (completion-metadata "" table nil)
                                                                      'display-sort-function)
                                             'identity))
                                 (setq listed (all-completions "" table))
                                 answer)))
                      (agent-workspace--read-model project "builder" kind))))
          (should (equal (pick "mine · gpt-a" 'mine) '(mine . "gpt-a")))
          (should (equal listed '("inherit" "mine · gpt-a" "claude-code · opus" "claude-code · haiku"
                                  "codex · gpt-a" "codex · gpt-b")))
          (should (equal (pick "codex · gpt-a" 'mine) '(codex . "gpt-a")))
          (should (equal (pick "gpt-b" 'mine) '(mine . "gpt-b")))
          (should (equal (pick "inherit" 'codex) '(codex)))
          ;; Over its role's model.
          (let ((agent-workspace-role-function (lambda (_ name) (list :name name :model "haiku"))))
            (cl-letf (((symbol-function 'agent-workspace--project-role) agent-workspace-role-function))
              (should (equal (pick "inherit" 'claude-code) '(claude-code . "inherit"))))))))))

(ert-deftest agent-workspace-new/made-of-the-kind-of-its-model ()
  "C-u c, another kind's model picked: that kind's modes offered, and an agent
of that kind made; its role's own kind's: none given it."
  (agent-workspace-test-new "kind"
    (agent-workspace-test-new--with-offers
      (agent-workspace-test-new--answering '("builder" "ken" "codex · gpt-b" "agent" "yellow")
        (let ((agent (agent-workspace-new '(4))))
          (should (equal (list (agent-workspace-agent-kind agent) (agent-workspace-agent-kind-given agent)
                               (agent-workspace-agent-model agent) (agent-workspace-agent-mode agent))
                         '(codex t "gpt-b" "agent")))))
      (agent-workspace-test-new--answering '("builder" "linus" "claude-code · opus" "plan" "green")
        (let ((agent (agent-workspace-new '(4))))
          (should (equal (list (agent-workspace-agent-kind agent) (agent-workspace-agent-kind-given agent)
                               (agent-workspace-agent-model agent) (agent-workspace-agent-mode agent))
                         '(claude-code nil "opus" "plan"))))))))

(ert-deftest agent-workspace-new/made-from-an-issue ()
  "Made for an issue: its role offered first, its worktree on the issue's
branch (TYPE/ID-SLUG: task/ when its type isn't known, no words without a
title), the issue its first
message, noted as its."
  (agent-workspace-test-new "issue"
    (agent-workspace-test-new--answering '("builder" "")
      (let ((agent (agent-workspace-test-new--made
                    (agent-workspace-new nil "builder" "proj-a1b" "Fix the thing" "bug"))))
        (should (equal (agent-workspace-agent-issue agent) "proj-a1b"))
        (should (equal (agent-workspace-agent-issue-title agent) "Fix the thing"))
        (should (equal (agent-workspace-agent-branch agent) "fix/proj-a1b-fix-thing"))
        (should (equal sent '(("ada" "Work on proj-a1b: Fix the thing" (:submit t)))))))
    ;; A prompt of its own wins.
    (let ((ken (agent-workspace-create :role "builder" :name "ken" :issue "doom-b2c" :prompt "Look at it")))
      (should (equal (car sent) '("ken" "Look at it" (:submit t))))
      (should (equal (agent-workspace-agent-branch ken) "task/doom-b2c")))))

(ert-deftest agent-workspace-new/made-for-an-issue-claims-it ()
  "Made for an issue: claimed in bd as the new agent at once, as t does
\(no looping agent takes it meanwhile); claimed by another first: nothing
made, said (doom-pbk.153: never claimed)."
  (agent-workspace-test-with-stand-in-bd
    (agent-workspace-test-new "claimed"
      (agent-workspace-test-stand-in-bd-init)
      (cl-flet ((issue (title)
                  (with-temp-buffer
                    (should (eql 0 (call-process "bd" nil t nil "create" "--title" title "--type" "task" "--json")))
                    (goto-char (point-min))
                    (search-forward "{")
                    (backward-char)
                    (plist-get (json-parse-buffer :object-type 'plist) :id)))
                (shown (id)
                  (with-temp-buffer
                    (should (eql 0 (call-process "bd" nil t nil "show" id "--json")))
                    (goto-char (point-min))
                    (re-search-forward "[[{]")
                    (backward-char)
                    (let ((issue (json-parse-buffer :object-type 'plist :array-type 'list)))
                      (if (consp issue) (car issue) issue)))))
        (let ((one (issue "One")) (two (issue "Two")))
          (agent-workspace-test-new--answering '("builder" "")
            (let ((agent (agent-workspace-test-new--made (agent-workspace-new nil "builder" one "One" "task"))))
              (should (equal (agent-workspace-agent-issue agent) one))
              (let ((issue (shown one)))
                (should (equal (plist-get issue :status) "in_progress"))
                (should (equal (plist-get issue :assignee) (agent-workspace-agent-name agent))))))
          ;; Claimed by another first.
          (let ((process-environment (cons "BEADS_ACTOR=zed" process-environment)))
            (should (eql 0 (call-process "bd" nil nil nil "update" two "--claim"))))
          (agent-workspace-test-new--answering '("builder" "")
            (let ((said nil))
              (cl-letf (((symbol-function 'message)
                         (lambda (format &rest args) (when format (push (apply #'format format args) said)))))
                (agent-workspace-test-new--made (agent-workspace-new nil "builder" two "Two" "task")))
              (should (seq-some (lambda (line) (string-search (format "%s not given to" two) line)) said))))
          (should (= (length (agent-workspace-agents project)) 1))
          (should (equal (plist-get (shown two) :assignee) "zed")))))))

(ert-deftest agent-workspace-new/no-crew-here ()
  "Outside git, or with no commit: no crew, saying why; nothing asked."
  (let ((default-directory (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "awn-nogit-") t))))
    (agent-workspace-test-new--answering nil
      (should (string-match-p "No crew here: not a git repository"
                              (cadr (should-error (agent-workspace-new) :type 'user-error)))))))

(ert-deftest agent-workspace-new/a-failing-step-said ()
  "Its worktree not made: nothing is, saying so; its session not started:
it's in the crew, stuck, saying why."
  (agent-workspace-test-new "failing"
    ;; A file where its worktree goes.
    (make-directory (expand-file-name ".agent-shell/worktrees" project) t)
    (write-region "" nil (expand-file-name ".agent-shell/worktrees/ada" project))
    (should (string-match-p "\\`ada.s worktree: git worktree"
                             (cadr (should-error (agent-workspace-create :role "builder" :name "ada")
                                                 :type 'user-error))))
    (should-not (agent-workspace-agents project))
    (should-not started))
  (agent-workspace-test-new "failing-session"
    (cl-letf (((symbol-function 'agent-workspace--start)
                (symbol-function (if (fboundp 'agent-workspace-test-new--real-start) 'agent-workspace-test-new--real-start 'ignore))))
      (let* ((agent-workspace-kinds '((claude-code :config (lambda () (error "No agent here")))))
             (agent (agent-workspace-create :role "builder" :name "ada" :prompt "hi")))
        (should (eq (agent-workspace-agent-state agent) 'stuck))
        (should (equal (agent-workspace-agent-error agent) "its session: No agent here"))
        (should (equal (agent-workspace-agents project) (list agent)))
        ;; Its first message not sent to a session that isn't.
        (should-not sent)))))

;; The real session start (the tests above stand it in), for the failing one.
(defalias 'agent-workspace-test-new--real-start (symbol-function 'agent-workspace--start))

;; ====== FROM THE SHELL ======

(defun agent-workspace-test-new--request (op &optional payload cwd)
  "OP's reply (parsed) as bin/agent-workspace gets it: a request folder with
PAYLOAD (JSON text), from CWD."
  (let ((dir (make-temp-file (agent-workspace-test-tmp-file "awn-request-") t)))
    (with-temp-file (expand-file-name "request" dir)
      (insert op "\n" (or cwd default-directory) "\n"))
    (when payload
      (with-temp-file (expand-file-name "payload" dir) (insert payload)))
    (json-parse-string (agent-workspace-test-answer dir)
                       :object-type 'plist :false-object nil :null-object nil)))

(ert-deftest agent-workspace-new/a-request ()
  "new from the shell: made in the shell's folder's project, its name made
if not given, the reply saying where it works; a wrong request said."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "request"
      (let ((reply (agent-workspace-test-new--request "new" "{\"role\":\"builder\",\"name\":\"\",\"prompt\":\"\"}"
                                       (expand-file-name ".git/../" project))))
        (should (equal reply (list :ok t :name "ada" :role "builder"
                                   :worktree (expand-file-name ".agent-shell/worktrees/ada" project)
                                   :branch "agent/ada" :state "desk")))
        (should-not sent))
      (should (equal (plist-get (agent-workspace-test-new--request "new" "{\"role\":\"investigator\",\"name\":\"sam\",\"prompt\":\"Look\"}")
                                :name)
                     "sam"))
      (should (equal (car sent) '("sam" "Look" (:submit t))))
      (dolist (case '(("new" "{\"name\":\"x\"}" "new: Which role? --role ROLE")
                      ("new" "{\"role\":\"wizard\"}" "No role wizard: builder, investigator, reviewer, scribe")
                      ("new" "{\"role\":\"builder\",\"name\":\"Bad Name\"}" "Not a name for an agent")
                      ("new" "{nope" "not JSON")
                      ("old" "{}" "unknown operation \"old\"; operations: new")))
        (let ((reply (agent-workspace-test-new--request (nth 0 case) (nth 1 case))))
          (should-not (plist-get reply :ok))
          (should (string-search (nth 2 case) (plist-get reply :error))))))))

(ert-deftest agent-workspace-new/a-crew-request ()
  "crew from the shell: what the crew lacks made, the reply listing them;
again, none; an unknown crew refused, naming the crews there are."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "crew-request"
      (let ((reply (agent-workspace-test-new--request "crew" "{\"name\":\"pair\"}")))
        (should (equal reply
                       (list :ok t
                             :made (vector (list :name "ada" :role "scribe"
                                                 :worktree (expand-file-name ".agent-shell/worktrees/ada" project)
                                                 :branch "agent/ada" :state "desk")
                                           (list :name "grace" :role nil :worker t
                                                 :worktree (expand-file-name ".agent-shell/worktrees/grace" project)
                                                 :branch "agent/grace" :state "desk"))))))
      (should (equal (agent-workspace-test-new--request "crew" "{\"name\":\"pair\"}") (list :ok t :made [])))
      (dolist (case '(("{\"name\":\"nope\"}" "No crew nope: pair, review")
                      ("{}" "crew: Which one? crew NAME")))
        (let ((reply (agent-workspace-test-new--request "crew" (car case))))
          (should-not (plist-get reply :ok))
          (should (equal (plist-get reply :error) (cadr case))))))))

(defmacro agent-workspace-test-new--with-server (&rest body)
  "BODY with this Emacs a server only the script talks to (EMACS_SOCKET_NAME)."
  (declare (indent 0))
  `(let* ((server-socket-dir (make-temp-file "/tmp/aws-" t))
          (server-name "test")
          (process-environment
           (cons (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                 process-environment)))
     (unwind-protect
         (progn (server-start nil t) ,@body)
       (server-force-delete)
       (delete-directory server-socket-dir t))))

(defun agent-workspace-test-new--run (&rest args)
  "Run bin/agent-workspace with ARGS: (STATUS . OUTPUT). Asynchronously:
this Emacs, its server, answers it meanwhile."
  (let* ((output (generate-new-buffer " *agent-workspace-run*"))
         (process (make-process :name "agent-workspace" :buffer output
                                :command (cons agent-workspace-test-awn-script args)
                                :connection-type 'pipe :noquery t :sentinel #'agent-workspace-test-process-sentinel
                                :stderr (get-buffer-create " *agent-workspace-stderr*"))))
    (with-timeout (30 (delete-process process) (ert-fail "bin/agent-workspace didn't end"))
      (while (not (agent-workspace-test-process-ended-p process))
        (accept-process-output nil 0.02)))
    (prog1 (cons (process-exit-status process)
                 (with-current-buffer output (string-trim (buffer-string))))
      (kill-buffer output))))

(ert-deftest agent-workspace-new/the-script ()
  "bin/agent-workspace new: the agent made through Emacs's server, the
reply JSON; its exit status 0, 1 when not done."
  (agent-workspace-test-new "script"
    (agent-workspace-test-new--with-server
      (let ((run (agent-workspace-test-new--run "new" "--role" "reviewer" "--prompt" "Review \"main\"")))
        (should (= (car run) 0))
        (should (string-prefix-p "{\"ok\":true,\"name\":\"ada\",\"role\":\"reviewer\"" (cdr run))))
      (should (equal (car sent) '("ada" "Review \"main\"" (:submit t))))
      (let ((run (agent-workspace-test-new--run "new" "--role=builder" "--name=ada")))
        (should (= (car run) 1))
        (should (string-match-p "\\`{\"ok\":false,\"error\":\"There.s an agent named ada" (cdr run)))))))

(ert-deftest agent-workspace-new/the-script-makes-a-crew ()
  "bin/agent-workspace crew NAME: what the crew lacks made through Emacs's
server, the reply JSON; an unknown crew: 1, saying so; a wrong use: 2."
  (agent-workspace-test-with-four-starters
    (agent-workspace-test-new "script-crew"
      (agent-workspace-test-new--with-server
        (let ((run (agent-workspace-test-new--run "crew" "pair")))
          (should (= (car run) 0))
          (should (string-prefix-p "{\"ok\":true,\"made\":[{\"name\":\"ada\",\"role\":\"scribe\"" (cdr run))))
        (should (= (length (agent-workspace-agents project)) 2))
        (should (equal (agent-workspace-test-new--run "crew" "pair") '(0 . "{\"ok\":true,\"made\":[]}")))
        (let ((run (agent-workspace-test-new--run "crew" "nope")))
          (should (= (car run) 1))
          (should (equal (cdr run) "{\"ok\":false,\"error\":\"No crew nope: pair, review\"}"))))
      (dolist (case '((("crew") "crew: which one?")
                      (("crew" "pair" "extra") "crew: unknown argument \\\"extra\\\"")
                      (("crew" "--name" "pair") "crew: unknown argument \\\"--name\\\"")))
        (let ((run (apply #'agent-workspace-test-new--run (car case))))
          (should (= (car run) 2))
          (should (string-search (cadr case) (cdr run))))))))

(ert-deftest agent-workspace-new/the-script-sends ()
  "bin/agent-workspace send: an event queued for a role through Emacs's
server (its agent asleep: nobody of it free), its words joined; wrong uses:
2, saying why."
  (agent-workspace-test-new "script-send"
    (let ((agent-workspace--inboxes (make-hash-table :test #'equal))
          (agent-workspace--inbox-sent (make-hash-table :test #'equal)))
      (agent-workspace-test-new--agent project "ada" "builder" 'asleep)
      (agent-workspace-test-new--with-server
        (let ((run (agent-workspace-test-new--run "send" "--to" "#builder" "--from=ci" "the" "build broke")))
          (should (= (car run) 0))
          (should (equal (cdr run) "{\"ok\":true,\"events\":[{\"id\":1,\"to\":\"#builder\",\"state\":\"queued\"}]}")))
        (should (equal (plist-get (car (agent-workspace-inbox project)) :text) "the build broke"))
        (let ((run (agent-workspace-test-new--run "send" "--to" "nobody" "hi")))
          (should (= (car run) 1))
          (should (string-search "No agent nobody in this crew" (cdr run)))))
      (dolist (case '((("send" "hi") "send: to whom?")
                      (("send" "--to" "ada") "send: what?")
                      (("send" "--to" "ada" "--bcc" "x") "send: unknown argument \\\"--bcc\\\"")))
        (let ((run (apply #'agent-workspace-test-new--run (car case))))
          (should (= (car run) 2))
          (should (string-search (cadr case) (cdr run))))))))

(ert-deftest agent-workspace-new/the-script-sends-control-characters ()
  "bin/agent-workspace send: a text with a log's colours (ESC) and other
control characters arrives as it was (doom-pbk.37)."
  (agent-workspace-test-new "script-control"
    (let ((agent-workspace--inboxes (make-hash-table :test #'equal))
          (agent-workspace--inbox-sent (make-hash-table :test #'equal))
          (text "build failed:\n\e[31mFAIL\e[0m lexer\a\x01\x1f\tdone \"ok\" \\o/"))
      (agent-workspace-test-new--agent project "ada" "builder" 'asleep)
      (agent-workspace-test-new--with-server
        (let ((run (agent-workspace-test-new--run "send" "--to" "#builder" "--from=ci" text)))
          (should (= (car run) 0))
          (should (string-prefix-p "{\"ok\":true" (cdr run))))
        (should (equal (plist-get (car (agent-workspace-inbox project)) :text) text))))))

(ert-deftest agent-workspace-new/the-script-from-cron ()
  "Run without XDG_RUNTIME_DIR nor EMACS_SOCKET_NAME (cron): the script
reaches an Emacs whose server is RUNTIME/emacs/server, as a desktop
Emacs's is in /run/user/UID/emacs/ on Linux (doom-pbk.77)."
  (agent-workspace-test-new "script-cron"
    (let* ((agent-workspace--inboxes (make-hash-table :test #'equal))
           (agent-workspace--inbox-sent (make-hash-table :test #'equal))
           (runtime (make-temp-file "/tmp/awr-" t))
           (server-socket-dir (expand-file-name "emacs" runtime))
           (server-name "server")
           (process-environment
            ;; TMPDIR empty: emacsclient's own guess finds no server (never
            ;; the Emacs running these tests' user's).
            (append (list (concat "AGENT_WORKSPACE_RUNTIME_DIR=" runtime)
                          (concat "TMPDIR=" (make-temp-file "/tmp/awt-" t)))
                    (seq-remove (lambda (var) (string-match-p "\\`\\(XDG_RUNTIME_DIR\\|EMACS_SOCKET_NAME\\)=" var))
                                process-environment))))
      (agent-workspace-test-new--agent project "ada" "builder" 'asleep)
      (unwind-protect
          (progn
            (server-start nil t)
            (let ((run (agent-workspace-test-new--run "send" "--to" "#builder" "--from=cron" "nightly build broke")))
              (should (= (car run) 0))
              (should (string-prefix-p "{\"ok\":true" (cdr run))))
            (should (equal (plist-get (car (agent-workspace-inbox project)) :text) "nightly build broke")))
        (server-force-delete)
        (delete-directory runtime t)))))

(ert-deftest agent-workspace-new/the-script-s-wrong-uses ()
  "Wrong uses: 2, saying what's wrong; no Emacs: 3."
  (let ((process-environment (cons "EMACS_SOCKET_NAME=/tmp/no-such-agent-workspace-server"
                                   process-environment)))
    (dolist (case '((("new") "new: which role?")
                    (("new" "--role") "--role: give it a value")
                    (("new" "--role" "x" "extra") "new: unknown argument \\\"extra\\\"")
                    (("old") "unknown operation \\\"old\\\"; operations: new")))
      (let ((run (apply #'agent-workspace-test-new--run (car case))))
        (should (= (car run) 2))
        (should (string-search (cadr case) (cdr run)))))
    (should (= (car (agent-workspace-test-new--run)) 2))
    (should (string-search "agent-workspace new --role ROLE" (cdr (agent-workspace-test-new--run "--help"))))
    (let ((run (agent-workspace-test-new--run "new" "--role" "builder")))
      (should (= (car run) 3))
      (should (string-match-p "no Emacs server answered" (cdr run))))))

(provide 'agent-workspace-new-tests)

;;; agent-workspace-new-tests.el ends here
