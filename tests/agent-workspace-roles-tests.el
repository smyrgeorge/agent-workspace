;;; agent-workspace-roles-tests.el --- Tests for Agent workspace: roles  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-roles.el: role files read and checked (their
;; problems naming the file and line), the starters, a project's own roles,
;; your local ones (found from an agent's worktree too), how many of a role
;; may run, a role copied into a project or your local ones. That a role's
;; tools and mode reach its agent: test-agent-workspace-session.el.

;;; Code:

(require 'agent-workspace-test-helper)

;; ====== HELPERS ======

(defun agent-workspace-test-roles--dir (name)
  "A new, empty folder NAME in the temp folder (its true name)."
  (let ((dir (file-name-as-directory (expand-file-name (concat "awr/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (file-name-as-directory (file-truename dir))))

(defun agent-workspace-test-roles--file (dir name text)
  "A file NAME in DIR holding TEXT: its name."
  (let ((file (expand-file-name name dir)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    file))

(defun agent-workspace-test-roles--read (text &optional name)
  "TEXT read as the role file NAME (default tester.md): (ROLE . PROBLEMS)."
  (agent-workspace-role-read (agent-workspace-test-roles--file (agent-workspace-test-roles--dir "read") (or name "tester.md") text)))

(defun agent-workspace-test-roles--messages (problems)
  "PROBLEMS' messages, without their file's folder: (LEVEL \"FILE:LINE: ...\")."
  (mapcar (lambda (problem)
            (list (car problem) (replace-regexp-in-string "\\`.*/" "" (cadr problem))))
          problems))

(defmacro agent-workspace-test-roles--quietly (&rest body)
  "BODY, its warnings recorded in `warnings' rather than shown."
  (declare (indent 0))
  `(let ((warnings nil))
     (cl-letf (((symbol-function 'display-warning)
                (lambda (_type message &optional level &rest _) (push (list level message) warnings))))
       ,@body)))

;; ====== A ROLE FILE ======

(ert-deftest agent-workspace-roles/a-role-file ()
  "Every key read: lists inline, in brackets or as YAML items; quotes taken
off; a kebab-case mode as Claude Code's id; the icon and its glyph; the
body its instructions."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---
name: tester
description: \"writes and runs tests\"
tools:
  - Read
  - 'Bash(npm test:*)'
deny: [Edit, Write]
model: haiku
mode: accept-edits
labels: test, qa
max: 3
leads: true
runs-on: heavy
icon: md-flask ⚗
# a comment
colour: yellow
---

Write the tests first.

Then run them.
")))
    (should-not problems)
    (should (equal (plist-get role :name) "tester"))
    (should (equal (plist-get role :description) "writes and runs tests"))
    (should (equal (plist-get role :tools) '("Read" "Bash(npm test:*)")))
    (should (equal (plist-get role :deny) '("Edit" "Write")))
    (should (equal (plist-get role :model) "haiku"))
    (should (equal (plist-get role :mode) "acceptEdits"))
    (should (equal (plist-get role :labels) '("test" "qa")))
    (should (equal (plist-get role :max) 3))
    (should (eq (plist-get role :leads) t))
    (should (equal (plist-get role :runs-on) "heavy"))
    (should (equal (plist-get role :icon) "md-flask"))
    (should (equal (plist-get role :glyph) "⚗"))
    (should (equal (plist-get role :colour) "yellow"))
    (should (equal (plist-get role :instructions) "Write the tests first.\n\nThen run them."))
    (should (string-suffix-p "tester.md" (plist-get role :file)))))

(ert-deftest agent-workspace-roles/a-small-role ()
  "Only its front matter's lines: its name from its file, no model with
inherit, Claude Code's color spelling; no instructions, warned about."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: triages\nmodel: inherit\ncolor: green\nmode: dontAsk\n---\n"
                                "triager.md")))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "triager.md:6: no instructions after its front matter"))))
    (should (equal (plist-get role :name) "triager"))
    (should-not (plist-get role :model))
    (should (equal (plist-get role :colour) "green"))
    (should (equal (plist-get role :mode) "dontAsk"))
    (should-not (plist-get role :leads))
    (should-not (plist-get role :instructions))))

(ert-deftest agent-workspace-roles/its-effort ()
  "A role's effort, for any kind: taken as it is, any level, never warned
about; inherit, empty or none: none of its own."
  (dolist (kind '("claude-code" "codex"))
    (pcase-dolist (`(,line . ,effort) '(("effort: low\n" . "low") ("effort: bogus\n" . "bogus")
                                        ("effort: inherit\n") ("effort:\n") ("")))
      (pcase-let ((`(,role . ,problems)
                   (agent-workspace-test-roles--read
                    (format "---\ndescription: builds\nkind: %s\n%s---\nBuild.\n" kind line))))
        (should role)
        (should-not problems)
        (should (equal (plist-get role :effort) effort))))))

(ert-deftest agent-workspace-roles/lists-as-yaml-writes-them ()
  "A list's items not indented under its key (YAML takes both); an inline
list split on its commas outside parentheses and quotes; an empty kind:
none, as an empty model (doom-pbk.169)."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\nkind:\ntools:\n- Read\n- Edit\ndeny: Bash(echo a,b), \"Bash(x, y)\", Write\n---\nBuild.\n")))
    (should-not problems)
    (should (equal (plist-get role :tools) '("Read" "Edit")))
    (should (equal (plist-get role :deny) '("Bash(echo a,b)" "Bash(x, y)" "Write")))
    (should-not (plist-get role :kind)))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\ntools: [\"Bash(echo a,b)\", Read]\n---\nBuild.\n")))
    (should-not problems)
    (should (equal (plist-get role :tools) '("Bash(echo a,b)" "Read")))))

(ert-deftest agent-workspace-roles/kind ()
  "kind: names its agent, one of `agent-workspace-kinds' (agent-shell's
identifier); none: none said (`agent-workspace-kind' then); another: an
error naming them."
  (pcase-let ((`(,role . ,problems) (agent-workspace-test-roles--read "---\ndescription: builds\nkind: codex\n---\nBuild.\n")))
    (should-not problems)
    (should (eq (plist-get role :kind) 'codex)))
  (pcase-let ((`(,role . ,_) (agent-workspace-test-roles--read "---\ndescription: builds\n---\nBuild.\n")))
    (should-not (plist-get role :kind)))
  (pcase-let ((`(,role . ,problems) (agent-workspace-test-roles--read "---\ndescription: builds\nkind: chatgpt\n---\nBuild.\n")))
    (should-not role)
    (should (equal (agent-workspace-test-roles--messages problems)
                   (list (list 'error (concat "tester.md:3: kind chatgpt: not one of "
                                              (mapconcat (lambda (kind) (symbol-name (car kind)))
                                                         agent-workspace-kinds ", ")))))))
  (should (equal (mapcar #'car (seq-take agent-workspace-kinds 3)) '(claude-code codex gemini-cli)))
  (pcase-let ((`(,_ . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\nkind: claude-code\ndeny: Bash(git push:*)\n---\nBuild.\n")))
    (should-not problems)))

(ert-deftest agent-workspace-roles/deny-by-kind ()
  "A role's deny on the kind it names, by how that kind holds it: itself
\(its :rules), fine; in a mode that asks (its :asking-mode), fine, but a
mode: of the role's other than that one warned; neither, warned, it's
weaker there."
  (let ((agent-workspace-kinds (append '((holds :config ignore :rules ignore)
                                         (asks :config ignore :asking-mode "ask" :modes ("ask" "auto"))
                                         (neither :config ignore))
                                       agent-workspace-kinds)))
    (should (eq (agent-workspace-kind-holds 'claude-code) 'own))
    (should (eq (agent-workspace-kind-holds 'holds) 'own))
    (should (eq (agent-workspace-kind-holds 'asks) 'asked))
    (should-not (agent-workspace-kind-holds 'neither))
    (pcase-let ((`(,role . ,problems)
                 (agent-workspace-test-roles--read "---\ndescription: builds\nkind: neither\ndeny: Bash(git push:*)\n---\nBuild.\n")))
      (should role)
      (should (equal (agent-workspace-test-roles--messages problems)
                     '((warning "tester.md:4: deny: neither doesn't hold it: what it asks is refused, but it isn't kept from it (one that asks nothing, refused nothing)")))))
    (dolist (kind '("holds" "asks"))
      (pcase-let ((`(,_ . ,problems)
                   (agent-workspace-test-roles--read
                    (format "---\ndescription: builds\nkind: %s\ndeny: Bash(git push:*)\n---\nBuild.\n" kind))))
        (should-not problems)))
    (pcase-let ((`(,_ . ,problems)
                 (agent-workspace-test-roles--read "---\ndescription: builds\nkind: asks\nmode: auto\ndeny: Bash(git push:*)\n---\nBuild.\n")))
      (should (equal (agent-workspace-test-roles--messages problems)
                     '((warning "tester.md:4: mode auto: asks holds deny only in ask, where it asks before each tool")))))
    ;; The mode its agents start in: the asking one for a role with deny,
    ;; and for any but a lead's, denied bd's changes of an issue.
    (should (equal (agent-workspace-role-mode '(:deny ("Edit")) 'asks) "ask"))
    (should (equal (agent-workspace-role-mode '(:tools ("Edit")) 'asks) "ask"))
    (should-not (agent-workspace-role-mode '(:tools ("Edit") :leads t) 'asks))
    (should (equal (agent-workspace-role-mode '(:deny ("Edit") :leads t) 'asks) "ask"))
    (should (equal (agent-workspace-role-mode '(:kind asks :deny ("Edit") :mode "auto") 'asks) "auto"))
    ;; Its mode only for its own kind: another's starts in that one's.
    (should (equal (agent-workspace-role-mode '(:kind claude-code :deny ("Edit") :mode "plan") 'asks) "ask"))
    (should (equal (agent-workspace-role-mode '(:deny ("Edit") :mode "auto") 'asks) "ask"))
    (should (equal (agent-workspace-role-mode '(:deny ("Edit") :mode "plan") 'asks) "ask"))
    (should-not (agent-workspace-role-mode '(:mode "plan" :leads t) 'asks))
    (should (equal (agent-workspace-role-mode '(:mode "plan") 'claude-code) "plan"))
    (should-not (agent-workspace-role-mode '(:deny ("Edit")) 'holds))
    (should (equal (agent-workspace-role-mode '(:deny ("Edit")) 'claude-code) "auto"))))

(ert-deftest agent-workspace-roles/deny-a-kind-holds-in-part ()
  "A kind holding some of a role's deny itself (its :rules and :holds:
Gemini CLI's policy, not an edit's path): itself for a deny it holds all
of, else asked (its :asking-mode), and the check names what it holds
only there; without an asking mode, itself."
  (should (eq (agent-workspace-kind-holds 'gemini-cli '("Bash(git push:*)" "Bash(git -C * push)" "Edit")) 'own))
  (should (eq (agent-workspace-kind-holds 'gemini-cli '("Bash(git push:*)" "Edit(docs/**)")) 'asked))
  (should (equal (agent-workspace--kind-unheld 'gemini-cli '("Bash(git push:*)" "Edit(docs/**)" "Task"))
                 '("Edit(docs/**)" "Task")))
  (should-not (agent-workspace--kind-unheld 'qwen-code '("Edit(docs/**)")))
  (should-not (agent-workspace-role-mode '(:deny ("Bash(git push:*)")) 'gemini-cli))
  (should (equal (agent-workspace-role-mode '(:deny ("Bash(git push:*)" "Edit(docs/**)")) 'gemini-cli) "default"))
  (pcase-let ((`(,_ . ,problems)
               (agent-workspace-test-roles--read
                "---\ndescription: builds\nkind: gemini-cli\nmode: yolo\ndeny: Bash(git push:*)\n---\nBuild.\n")))
    (should-not problems))
  (pcase-let ((`(,_ . ,problems)
               (agent-workspace-test-roles--read
                "---\ndescription: builds\nkind: gemini-cli\nmode: yolo\ndeny: Bash(git push:*), Edit(README.md)\n---\nBuild.\n")))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:4: mode yolo: gemini-cli holds Edit(README.md) only in default, where it asks before each tool")))))
  (let ((agent-workspace-kinds (cons '(no-asking :config ignore :rules ignore :holds ignore) agent-workspace-kinds)))
    (should (eq (agent-workspace-kind-holds 'no-asking '("Edit(docs/**)")) 'own))))

(ert-deftest agent-workspace-roles/model-and-mode-by-kind ()
  "A role's model and mode checked by its kind: Claude Code's against its
names and modes (accept-edits as acceptEdits); another agent's against
its own when known (warned: they change with its adapter), else taken as
they are."
  (let ((agent-workspace-kinds (append '((known :config ignore :models ("m1" "m2") :modes ("ask" "auto"))
                                         (unknown :config ignore))
                                       agent-workspace-kinds)))
    (pcase-let ((`(,role . ,problems)
                 (agent-workspace-test-roles--read "---\ndescription: builds\nkind: known\nmodel: m3\nmode: yolo\n---\nBuild.\n")))
      (should role)
      (should (equal (agent-workspace-test-roles--messages problems)
                     '((warning "tester.md:4: model m3: not one of known's: m1, m2")
                       (warning "tester.md:5: mode yolo: not one of known's: ask, auto")))))
    (pcase-let ((`(,_ . ,problems)
                 (agent-workspace-test-roles--read "---\ndescription: builds\nkind: known\nmodel: m2\nmode: ask\n---\nBuild.\n")))
      (should-not problems))
    (pcase-let ((`(,_ . ,problems)
                 (agent-workspace-test-roles--read "---\ndescription: builds\nkind: unknown\nmodel: m3\nmode: yolo\n---\nBuild.\n")))
      (should-not problems)))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\nkind: codex\nmodel: gpt-5\nmode: read-only\n---\nBuild.\n")))
    (should-not problems)
    (should (equal (list (plist-get role :model) (plist-get role :mode)) '("gpt-5" "read-only"))))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\nkind: codex\nmode: full-auto\n---\nBuild.\n")))
    (should (equal (plist-get role :mode) "full-auto"))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:4: mode full-auto: not one of codex's: read-only, workspace-write, agent, agent-full-access")))))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: builds\nmode: accept-edits\nmodel: gpt-5\n---\nBuild.\n")))
    (should (equal (plist-get role :mode) "acceptEdits"))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:4: model gpt-5: not inherit, one of fable, opus, sonnet, haiku, nor a model's id (claude-...)")))))
  ;; The kind's modes, models and starting mode.
  (should (equal (agent-workspace-kind-modes 'claude-code) agent-workspace-modes))
  (should (equal (agent-workspace-kind-mode 'claude-code) "auto"))
  (should (equal (agent-workspace-kind-modes 'codex) '("read-only" "workspace-write" "agent" "agent-full-access")))
  (should-not (agent-workspace-kind-mode 'codex))
  (should (member "fable" (agent-workspace-kind-models 'claude-code)))
  (should-not (agent-workspace-kind-models 'codex))
  ;; Each kind as its adapter is: how it holds a role's deny.
  (should (equal (mapcar (lambda (kind) (cons (car kind) (agent-workspace-kind-holds (car kind))))
                         (seq-take agent-workspace-kinds 8))
                 '((claude-code . own) (codex . asked) (gemini-cli . own) (opencode . own) (qwen-code . own)
                   (copilot . own) (goose . asked) (cursor . asked))))
  (should (equal (agent-workspace-role-mode '(:deny ("Edit")) 'codex) "read-only"))
  (should (equal (agent-workspace-mode-label "https://agentclientprotocol.com/protocol/session-modes#plan") "plan"))
  (should (equal (agent-workspace-mode-label "acceptEdits") "accept-edits"))
  (should (equal (agent-workspace-mode-label "read-only") "read-only")))

(ert-deftest agent-workspace-roles/leads ()
  "leads: true (or yes, any case), it runs the crew from its shell; false
or no, it doesn't, as without it (doom-pbk.134)."
  (dolist (case '(("true" . t) ("True" . t) ("yes" . t) ("false" . nil) ("no" . nil)))
    (pcase-let ((`(,role . ,problems)
                 (agent-workspace-test-roles--read (format "---\ndescription: runs it\nleads: %s\n---\nRun it.\n" (car case)))))
      (should-not problems)
      (should (eq (plist-get role :leads) (cdr case))))))

(ert-deftest agent-workspace-roles/errors-name-the-file-and-line ()
  "An error leaves the role out; each says its file and line."
  (dolist (case '(("No front matter.\n" (error "tester.md:1: no front matter: it starts with a line ---, its keys, then a line ---"))
                  ("---\nmax: 3\n" (error "tester.md:3: its front matter isn't closed: a line --- after its keys"))
                  ("---\ndescription: x\nmode: yolo\n---\nDo.\n"
                   (error "tester.md:3: mode yolo: not one of default, acceptEdits, plan, auto, dontAsk, bypassPermissions"))
                  ("---\nmax: many\ndescription: x\n---\nDo.\n" (error "tester.md:2: max many: not a number above 0"))
                  ("---\nmax: 0\ndescription: x\n---\nDo.\n" (error "tester.md:2: max 0: not a number above 0"))
                  ("---\ndescription: x\nleads: always\n---\nDo.\n" (error "tester.md:3: leads always: true or false"))
                  ("---\ndescription: x\nruns-on: heavy, big\n---\nDo.\n"
                   (error "tester.md:3: runs-on heavy, big: one machine's label (heavy): letters, digits, ., _ and -"))
                  ("---\ndescription: x\nruns-on:\n---\nDo.\n"
                   (error "tester.md:3: runs-on : one machine's label (heavy): letters, digits, ., _ and -"))
                  ("---\ncolour: #ff0000\ndescription: x\n---\nDo.\n"
                   (error "tester.md:2: colour #ff0000: not one of blue, magenta, green, yellow, cyan, red, white, black, orange, violet, teal, pink, emerald, lime, rose, sky, lavender, mint, peach, olive, brown"))
                  ("---\nname: builder\ndescription: x\n---\nDo.\n"
                   (error "tester.md:2: its name is builder, its file's tester: they must agree"))
                  ("---\nthis line\ndescription: x\n---\nDo.\n" (error "tester.md:2: not a key: this line"))
                  ("---\n  - Read\ndescription: x\n---\nDo.\n" (error "tester.md:2: a list item with no key before it"))
                  ;; No description, or an empty one.
                  ("---\nmax: 2\n---\nDo.\n" (error "tester.md:1: no description: say what it does (description: ...)"))
                  ("---\ndescription:\n---\nDo.\n" (error "tester.md:2: description: empty: say what it does"))
                  ;; A tool not Tool or Tool(pattern), each on its line.
                  ("---\ndescription: x\ntools: Read, Bash(git:*\n---\nDo.\n"
                   (error "tester.md:3: tools Bash(git:*: not a tool, Tool or Tool(pattern)"))
                  ("---\ndescription: x\ndeny:\n  - Edit\n  - Web Fetch\n---\nDo.\n"
                   (error "tester.md:5: deny Web Fetch: not a tool, Tool or Tool(pattern)"))
                  ("---\ndescription: x\ntools: Bash(a)(b)\n---\nDo.\n"
                   (error "tester.md:3: tools Bash(a)(b): not a tool, Tool or Tool(pattern)"))))
    (pcase-let ((`(,role . ,problems) (agent-workspace-test-roles--read (car case))))
      (should-not role)
      (should (equal (agent-workspace-test-roles--messages problems) (cdr case)))))
  ;; Its name (its file's) a lowercase letter, then lowercase letters,
  ;; digits or -.
  (dolist (name '("Tester.md" "qa%.md" "1st.md" "my_role.md"))
    (pcase-let ((`(,role . ,problems) (agent-workspace-test-roles--read "---\ndescription: x\n---\nDo.\n" name)))
      (should-not role)
      (should (equal (agent-workspace-test-roles--messages problems)
                     (list (list 'error (format "%s:1: its name %s (its file's): a lowercase letter, then lowercase letters, digits or -"
                                                name (file-name-base name)))))))))

(ert-deftest agent-workspace-roles/tools-claude-code-takes ()
  "Tool, Tool(pattern) (parentheses inside closed), an MCP server's tool:
no problem."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: x\ntools: Read, Bash(npm test:*), mcp__agent-ui__show, Bash(echo (a)), WebFetch(domain:example.com)\n---\nDo.\n")))
    (should-not problems)
    (should (equal (plist-get role :tools)
                   '("Read" "Bash(npm test:*)" "mcp__agent-ui__show" "Bash(echo (a))" "WebFetch(domain:example.com)")))))

(ert-deftest agent-workspace-roles/warnings-of-the-rest ()
  "Warned about, the role kept: a model not one there is, an icon no nerd
icon, a key given twice (the last used), a tool both allowed and denied
\(denied), no instructions."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: x\nmodel: gpt-4\nicon: md-no_such_icon_here ⚗\nmax: 1\nmax: 2\ntools: Read, Edit\ndeny: Edit\n---\n")))
    (should role)
    (should (equal (plist-get role :max) 2))
    (should (equal (plist-get role :glyph) "⚗"))
    (should (equal (agent-workspace-test-roles--messages problems)
                   (append
                    '((warning "tester.md:3: model gpt-4: not inherit, one of fable, opus, sonnet, haiku, nor a model's id (claude-...)"))
                    (and (require 'nerd-icons nil t)
                         '((warning "tester.md:4: icon md-no_such_icon_here: not a nerd icon (md-NAME or cod-NAME): ⚗ is shown")))
                    '((warning "tester.md:6: max given twice (line 5 too): the last is used")
                      (warning "tester.md:8: Edit both allowed (tools) and denied (deny): denied")
                      (warning "tester.md:9: no instructions after its front matter"))))))
  ;; A model's id, inherit, one of the models; color for colour, twice.
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\ndescription: x\nmodel: claude-opus-4-1\ncolour: blue\ncolor: red\n---\nDo.\n")))
    (should (equal (plist-get role :model) "claude-opus-4-1"))
    (should (equal (plist-get role :colour) "red"))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:5: color given twice (line 4 too): the last is used")))))
  ;; One of the agent workspace's own colours, past the theme's 8.
  (pcase-let ((`(,role . ,problems) (agent-workspace-test-roles--read "---\ndescription: x\ncolour: orange\n---\nDo.\n")))
    (should (equal (plist-get role :colour) "orange"))
    (should-not problems)))

(ert-deftest agent-workspace-roles/talks-to-and-hands-to-name-roles ()
  "A talks-to, spawns, hands-to or returns-to naming no role of the project's, or
its own: warned about on its item's line, once all are read; the role
kept. hands-to any: every role, no warning."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "names"))
           (dir (expand-file-name ".agent-workspace/roles/" project)))
      (agent-workspace-test-roles--file dir "tester.md"
                       "---\ndescription: tests\nhands-to: tester\ntalks-to:\n  - builder\n  - nobody\n---\nTest.\n")
      (agent-workspace-test-roles--file dir "helper.md" "---\ndescription: helps\nhands-to: tester, reviewer\nreturns-to: builder\nspawns: tester, helper, ghost\n---\nHelp.\n")
      (agent-workspace-test-roles--file dir "router.md" "---\ndescription: routes\nhands-to: any\nreturns-to: nobody\n---\nRoute.\n")
      (agent-workspace-test-roles--quietly
        (should (member "tester" (mapcar #'car (agent-workspace-roles project))))
        (should (equal (plist-get (alist-get "helper" (agent-workspace-roles project) nil nil #'equal) :returns-to)
                       '("builder")))
        (should (equal (plist-get (alist-get "helper" (agent-workspace-roles project) nil nil #'equal) :spawns)
                       '("tester" "helper" "ghost")))
        (should (equal (agent-workspace-test-roles--messages (agent-workspace-role-problems project))
                       '((warning "helper.md:5: spawns helper: its own role")
                         (warning "helper.md:5: spawns ghost: no such role (builder, investigator, reviewer, scribe, helper, router, tester)")
                         (warning "router.md:4: returns-to nobody: no such role (builder, investigator, reviewer, scribe, helper, router, tester)")
                         (warning "tester.md:3: hands-to tester: its own role")
                         (warning "tester.md:6: talks-to nobody: no such role (builder, investigator, reviewer, scribe, helper, router, tester)"))))
        (should (= (length warnings) 5))))))

(ert-deftest agent-workspace-roles/warnings-keep-the-role ()
  "An unknown key, or a worktree key (every agent has its own): warned
about, ignored; the role kept.  verb, a key no more, is one like any."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read "---\nloop: true\nworktree: false\nverb: testing\ndescription: x\n---\nDo.\n")))
    (should (equal (plist-get role :description) "x"))
    (should-not (plist-member role :verb))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:2: unknown key loop: ignored")
                     (warning "tester.md:3: worktree: ignored (every agent has its own worktree)")
                     (warning "tester.md:4: unknown key verb: ignored"))))))

(ert-deftest agent-workspace-roles/a-placeholder-that-isn-t-one ()
  "A tools or deny {word} that isn't a placeholder is warned about, the
role kept with it as it is; a placeholder ({agent-workflow} too, without
agent-workflow loaded), or a {word} in its instructions, isn't."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read (concat "---\ndescription: d\n"
                                        "tools: Bash(git -C {main} merge *), Bash(ls {mian}:*), Bash({agent-workflow}:*)\n"
                                        "deny: Bash(git -C {name}-{where} push)\n"
                                        "---\nDo {it}.\n"))))
    (should role)
    (should (member "Bash(ls {mian}:*)" (plist-get role :tools)))
    (should (equal (agent-workspace-test-roles--messages problems)
                   '((warning "tester.md:3: tools Bash(ls {mian}:*): {mian} isn't one of {main}, {main-branch}, {name}, {project}, {command}, {agent-workflow}, {worktree:NAME}: left as it is")
                     (warning "tester.md:4: deny Bash(git -C {name}-{where} push): {where} isn't one of {main}, {main-branch}, {name}, {project}, {command}, {agent-workflow}, {worktree:NAME}: left as it is"))))))

(ert-deftest agent-workspace-roles/its-other-repositories ()
  "repositories: its other repositories, each LABEL: PATH, a YAML list or
inline: a plist each, :name its folder's.  {worktree:NAME} in tools or
deny names one of them, else it's warned about.  An item not LABEL: PATH,
or two folders of the same name: errors, the role left out."
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read
                (concat "---\ndescription: d\n"
                        "tools: Edit({worktree:agent-ui}/**), Bash(git -C {worktree:agent-flow} add:*)\n"
                        "deny: Bash(git -C {worktree:agent-ui} push)\n"
                        "repositories:\n  - agent-ui: ~/dev/agent-ui\n  - ui-docs: \"~/dev/agent-ui/\"\n"
                        "  - flow: ../agent-workflow\n"
                        "---\nDo.\n"))))
    (should (equal (plist-get role :repositories)
                   '((:label "agent-ui" :name "agent-ui" :path "~/dev/agent-ui")
                     (:label "ui-docs" :name "agent-ui" :path "~/dev/agent-ui/")
                     (:label "flow" :name "agent-workflow" :path "../agent-workflow"))))
    (should (equal (mapcar (lambda (problem) (list (car problem) (nth 3 problem) (nth 4 problem))) problems)
                   '((warning 3 "tools Bash(git -C {worktree:agent-flow} add:*): {worktree:agent-flow} names none of its repositories: left out")))))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read
                "---\ndescription: d\nrepositories: agent-ui: ~/dev/agent-ui, flow: ~/dev/agent-workflow\n---\nDo.\n")))
    (should (equal (mapcar (lambda (one) (plist-get one :label)) (plist-get role :repositories))
                   '("agent-ui" "flow")))
    (should-not problems))
  (pcase-let ((`(,role . ,problems)
               (agent-workspace-test-roles--read
                (concat "---\ndescription: d\nrepositories:\n  - ~/dev/agent-ui\n"
                        "  - ui: ~/dev/agent-ui\n  - other: ~/src/agent-ui\n---\nDo.\n"))))
    (should-not role)
    ;; Their words, with paths: not cut at their last / as the others are.
    (should (equal (mapcar (lambda (problem) (list (car problem) (nth 3 problem) (nth 4 problem))) problems)
                   '((error 4 "repositories ~/dev/agent-ui: not LABEL: PATH, a label then its repository's folder (agent-ui: ~/dev/agent-ui)")
                     (error 6 "repositories other: ~/src/agent-ui: agent-ui is the name of ~/dev/agent-ui's folder too: their worktrees would share a folder"))))))

;; ====== THE STARTERS ======

(defconst agent-workspace-test-roles--starters
  ;; Each starter: (NAME DENIED MUST-ALLOW MUST-NOT-ALLOW).
  '(("builder" ("Bash(git push:*)") ("Edit" "Write" "Bash(git commit:*)") ())
    ("investigator" ("Edit" "Write" "NotebookEdit") ("WebSearch") ("Edit" "Write"))
    ;; Reviews (no edits), then merges what it approves: in a worktree of
    ;; its own, then into the main branch without asking (git -C MAIN merge
    ;; --no-ff BRANCH: Claude Code's rules are a command's prefix), both
    ;; paths exact: a * before merge would take git's own options too (-c
    ;; runs anything); a merge stopped in the main checkout undone (merge
    ;; --abort, exact); never pushes (a bare push too), no other git -C
    ;; allowed, no merge in its own folder.
    ("reviewer" ("Edit" "Write" "NotebookEdit" "Bash(git push:*)" "Bash(git -C * push)" "Bash(git -C * push *)"
                 "Bash(git reset --hard:*)" "Bash(git branch -D:*)")
     ("Bash(git diff:*)" "Bash(git -C {main} merge --no-ff *)" "Bash(git -C {main} merge --abort)"
      "Bash(git -C /tmp/merge-{project}-{name} merge --no-ff *)" "Bash(git worktree:*)")
     ("Edit" "Write" "Bash(git merge:*)" "Bash(git -C:*)" "Bash(git -C * merge --no-ff *)"))
    ("scribe" ("Edit" "Write" "NotebookEdit") () ("Edit" "Write"))
    ("tester" ("Bash(git push:*)") ("Edit(tests/**)" "Write(tests/**)" "Bash(git commit:*)") ("Edit" "Write"))
    ("documenter" ("Bash(git push:*)") ("Edit(docs/**)" "Edit(**/*.md)" "Write(**/*.md)" "Bash(git commit:*)")
     ("Edit" "Write"))
    ("triager" ("Edit" "Write" "NotebookEdit") ("Bash(git log:*)") ("Edit" "Write"))
    ("planner" ("Edit" "Write" "NotebookEdit") ("Bash(git show:*)") ("Edit" "Write"))
    ("designer" ("Edit" "Write" "NotebookEdit") ("mcp__agent-ui") ("Edit" "Write"))
    ("security" ("Edit" "Write" "NotebookEdit") ("WebSearch" "WebFetch" "Bash(git blame:*)") ("Edit" "Write"))
    ("profiler" ("Edit" "Write" "NotebookEdit") ("Bash(git diff:*)") ("Edit" "Write"))
    ;; Runs the crew from its shell, on your word, and agent-workflow's
    ;; runs (its command's path filled in); a change you give it goes to an
    ;; agent of the crew.
    ;; It checks a stalled agent the stuck-on-issue monitor reports, and
    ;; stops its hung command (ps, pgrep, lsof, kill).
    ("lead" ("Edit" "Write" "NotebookEdit") ("Bash({command}:*)" "Bash({agent-workflow}:*)" "Bash(git log:*)"
                                             "Bash(ps:*)" "Bash(pgrep:*)" "Bash(lsof:*)" "Bash(kill:*)")
     ("Edit" "Write" "NotebookEdit" "Bash(git push:*)" "Bash(git commit:*)")))
  "The starters and what each may do: denied, allowed, not allowed.")

(ert-deftest agent-workspace-roles/the-starters ()
  "The starters read without a problem, each with all it needs; what each
may do as it should: the ones that mustn't edit can't (Edit, Write
denied), the tester only its tests, the documenter only the docs, the
builder anything but push, the reviewer merging what it approves (git -C
... merge --no-ff, its worktree's and the main checkout's, each path exact)
but never pushing; no merger (doom-pbk.163); no git rule with a * before
its subcommand; what each does alone is allowed (bd). The triager on
haiku, the others on your default; the reviewer handing nothing on (it
merges, but where its flow has a merge step), its changes back to the builders. None limits how many of it a
crew has. Only the lead leads: no labels (no issue its, no loop), handing
nothing on, adding no agent by itself: none of a role free for a change you gave it, it asks.
On the stuck-on-issue monitor's reports alone, it acts by itself: checks the
agent, nudges it, stops its hung command, tells you."
  (let ((dir agent-workspace-starter-roles-directory))
    (should (equal (mapcar #'file-name-base (directory-files dir nil "\\.md\\'"))
                   (sort (mapcar #'car agent-workspace-test-roles--starters) #'string<)))
    (should-not (agent-workspace-role-problems (agent-workspace-test-roles--dir "starters")))
    (dolist (file (directory-files dir t "\\.md\\'"))
      (pcase-let ((`(,role . ,problems) (agent-workspace-role-read file))
                  (`(,_ ,denied ,allowed ,not-allowed) (assoc (file-name-base file) agent-workspace-test-roles--starters)))
        (should-not problems)
        (dolist (key '(:description :icon :glyph :colour :instructions :tools))
          (should (plist-get role key)))
        ;; How many of a role a crew has is yours to choose.
        (should-not (plist-get role :max))
        ;; None has a mode: each agent starts in agent-workspace-permission-mode's (auto).
        (should-not (plist-get role :mode))
        (should (member "Bash(bd:*)" (plist-get role :tools)))
        (should (string-width (plist-get role :glyph)))
        (should (equal (plist-get role :deny) denied))
        ;; Its issue is claimed for it, and moved by finish: none but the
        ;; lead is told to change it with bd.
        (unless (plist-get role :leads)
          (should-not (string-match-p
                       "claim it\\|bd \\(?:close\\|reopen\\|assign\\|label\\)\\|--\\(?:claim\\|add-label\\|remove-label\\|set-labels\\|assignee\\)"
                       (plist-get role :instructions))))
        ;; Which agents a role may make is the project's to say.
        (should-not (plist-get role :spawns))
        (dolist (tool allowed) (should (member tool (plist-get role :tools))))
        (dolist (tool not-allowed) (should-not (member tool (plist-get role :tools))))
        ;; No * before a git command's subcommand: git's own options (-c,
        ;; --exec-path) run anything, and an allowed rule skips the check.
        (dolist (tool (plist-get role :tools))
          (when (string-prefix-p "Bash(git " tool)
            (should (string-match-p "\\`Bash(git \\(?:-C [^ *]+ \\)?[a-z]" tool))))
        (should (equal (plist-get role :model) (and (equal (plist-get role :name) "triager") "haiku")))
        (should (eq (plist-get role :leads) (equal (plist-get role :name) "lead")))))
    (let ((reviewer (car (agent-workspace-role-read (expand-file-name "reviewer.md" dir)))))
      (should-not (plist-get reviewer :hands-to))
      (should (equal (plist-get reviewer :returns-to) '("builder")))
      (should (equal (plist-get reviewer :labels) '("review")))
      ;; A merge step after its review, or your approval: it only reviews.
      (should (string-match-p "^- Approved, in a flow where approving leads to a merge step [^\n]*: don't merge"
                              (plist-get reviewer :instructions)))
      ;; None, or no flow: it merges, the whole suite run first.
      (should (string-match-p "^- Approved, in no flow, or in one that has no merge step [^\n]*: merge it\\. [^\n]*whole test suite"
                              (plist-get reviewer :instructions))))
    (let ((lead (car (agent-workspace-role-read (expand-file-name "lead.md" dir)))))
      (dolist (key '(:labels :hands-to :returns-to :talks-to))
        (should-not (plist-get lead key)))
      ;; It added one by itself when none was free, the user's change its
      ;; only word: an agent costs a session, the crew's size is theirs.
      (should (string-match-p "None free: [^.]*ask whether to add one" (plist-get lead :instructions)))
      (should (string-match-p "Never add an agent without their OK" (plist-get lead :instructions)))
      ;; Its crew scales by itself: it offered to add what scaling adds.
      (should (string-match-p "read scaling in {command} status" (plist-get lead :instructions)))
      (should (string-match-p "Don't offer to add one, and don't add one" (plist-get lead :instructions)))
      ;; The stuck-on-issue monitor's reports: the one thing it acts on by
      ;; itself, that monitor's alone, and never more than checking, nudging,
      ;; stopping a hung command and telling you.
      (should (string-match-p "The stuck-on-issue monitor's reports: the one thing you act on without the user's word"
                              (plist-get lead :instructions)))
      (should (string-match-p "a message from the monitor stuck-on-issue (it names itself)" (plist-get lead :instructions)))
      (should (string-match-p "Never by yourself, even then" (plist-get lead :instructions))))))

(ert-deftest agent-workspace-roles/a-project-with-none-of-its-own ()
  "A project with no roles of its own has the starters."
  (let ((project (agent-workspace-test-roles--dir "none")))
    (should (equal (mapcar #'car (agent-workspace-roles project))
                   (mapcar #'file-name-base (directory-files agent-workspace-starter-roles-directory nil "\\.md\\'"))))
    (should (equal (plist-get (agent-workspace--project-role project "builder") :labels) '("build")))
    ;; A role gone (its file deleted): its agents have one with nothing of its own.
    (should (equal (agent-workspace--project-role project "gone") '(:name "gone")))))

(ert-deftest agent-workspace-roles/a-project-s-own ()
  "A project's own roles add to the starters, or replace one of the same
name; one with errors is left out, warned about once."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "own"))
           (dir (expand-file-name ".agent-workspace/roles/" project)))
      (agent-workspace-test-roles--file dir "tester.md" "---\ndescription: testing\n---\nTest it.\n")
      (agent-workspace-test-roles--file dir "builder.md" "---\ndescription: making\nmodel: haiku\n---\nMake.\n")
      (agent-workspace-test-roles--file dir "broken.md" "---\nmax: lots\ndescription: broken\n---\nBreak.\n")
      ;; A dangling link, a folder named *.md: no role, none broken
      ;; (doom-pbk.176).
      (make-symbolic-link (expand-file-name "gone.md" dir) (expand-file-name "dangling.md" dir))
      (make-directory (expand-file-name "folder.md" dir))
      (agent-workspace-test-roles--quietly
        (let ((roles (agent-workspace-roles project)))
          (should (equal (mapcar #'car roles) '("builder" "investigator" "reviewer" "scribe" "tester")))
          (should (equal (plist-get (alist-get "builder" roles nil nil #'equal) :description) "making"))
          (should (equal (plist-get (alist-get "builder" roles nil nil #'equal) :model) "haiku")))
        (should (equal (agent-workspace-test-roles--messages (agent-workspace-role-problems project))
                       '((error "broken.md:2: max lots: not a number above 0"))))
        (should (= (length warnings) 1))
        (should (string-match-p "broken\\.md:2: max lots" (cadr (car warnings))))
        ;; Read again: the same, not warned again.
        (agent-workspace-roles project)
        (should (= (length warnings) 1))
        ;; A file changed: read again.
        (agent-workspace-test-roles--file dir "broken.md" "---\nmax: 2\ndescription: broken\n---\nBreak.\n")
        (set-file-times (expand-file-name "broken.md" dir) (time-add nil 5))
        (should (member "broken" (mapcar #'car (agent-workspace-roles project))))
        (should-not (agent-workspace-role-problems project))))))

(ert-deftest agent-workspace-roles/a-problem-is-one-warning ()
  "A role file's warning and its error: a line each in *Warnings*, none of
Emacs's about their levels, which stay as they are in the problems."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "one-warning"))
           (dir (expand-file-name ".agent-workspace/roles/" project)))
      (agent-workspace-test-roles--file dir "broken.md" "---\nmax: lots\ndescription: broken\n---\nBreak.\n")
      (agent-workspace-test-roles--file
       dir "lister.md" "---\ndescription: lists\ntools: Bash(ls {nothing:here})\n---\nList.\n")
      (pcase (agent-workspace-test-warned (lambda () (agent-workspace-roles project)))
        (`(,broken ,lister)
         (should (string-match-p "\\`Error (agent-workspace): .*broken\\.md:2: max lots" broken))
         (should (string-match-p "\\`Warning (agent-workspace): .*lister\\.md:3: tools " lister)))
        (lines (ert-fail lines)))
      (should (equal (mapcar #'car (agent-workspace-role-problems project)) '(error warning))))))

(ert-deftest agent-workspace-roles/checked-once-a-second-while-drawn ()
  "Each role asked lists the role folders and reads every file's time: while
lines are drawn, once a second at most; while redisplay makes one, never,
a timer checking them after, the header lines made again if they changed
\(doom-t52e: every glyph of the minimap and the pane headers read them, 2%
of Emacs)."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "checked"))
           (file (agent-workspace-test-roles--file (expand-file-name ".agent-workspace/roles/" project)
                                                   "tester.md" "---\ndescription: testing\n---\nTest it.\n"))
           (agent-workspace--roles-timers (make-hash-table :test #'equal))
           (listed 0) (stale 0)
           (description (lambda () (plist-get (alist-get "tester" (agent-workspace-roles project) nil nil #'equal) :description)))
           (edit (lambda (description seconds)
                   (with-temp-file file (insert (format "---\ndescription: %s\n---\nTest it.\n" description)))
                   (set-file-times file (time-add nil seconds))))
           (aged (lambda () (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 2)))))
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf listed) (apply role-files args)))
                 ((symbol-function 'agent-workspace--headers-stale) (lambda (&rest _) (cl-incf stale))))
        (should (equal (funcall description) "testing"))
        ;; Not drawing: checked each time.
        (setq listed 0)
        (funcall description)
        (should (> listed 0))
        ;; Drawing, checked just now: not checked, a change not seen yet.
        (funcall edit "probing" 5)
        (let ((agent-workspace--roles-checked t))
          (setq listed 0)
          (dotimes (_ 10) (should (equal (funcall description) "testing")))
          (should (= listed 0))
          ;; A second on: checked, once.
          (funcall aged)
          (dotimes (_ 10) (should (equal (funcall description) "probing")))
          (should (= listed 1)))
        ;; In redisplay: never checked there; a timer checks them, the header
        ;; lines made again.
        (funcall edit "poking" 10)
        (funcall aged)
        (let ((agent-workspace--roles-checked 'later))
          (setq listed 0)
          (dotimes (_ 10) (should (equal (funcall description) "probing")))
          (should (= listed 0)))
        (should (timerp (gethash project agent-workspace--roles-timers)))
        (should (agent-workspace-test-wait-for (lambda () (not (gethash project agent-workspace--roles-timers))) 2))
        (should (= stale 1))
        (let ((agent-workspace--roles-checked 'later))
          (should (equal (funcall description) "poking")))
        ;; Nothing changed: checked, the header lines kept.
        (funcall aged)
        (let ((agent-workspace--roles-checked 'later))
          (funcall description))
        (should (agent-workspace-test-wait-for (lambda () (not (gethash project agent-workspace--roles-timers))) 2))
        (should (= stale 1))
        ;; Its roles forgotten before the timer (a test's cache gone): not
        ;; read again.
        (funcall aged)
        (let ((agent-workspace--roles-checked 'later))
          (funcall description))
        (remhash project agent-workspace--roles-cache)
        (setq listed 0)
        (should (agent-workspace-test-wait-for (lambda () (not (gethash project agent-workspace--roles-timers))) 2))
        (should (= listed 0))))))

(ert-deftest agent-workspace-roles/local-ones ()
  "Your local roles (.agent-shell/agent-workspace/roles/) add to the
starters and the project's: same name, local replaces project replaces
starter, each role saying where it comes from and what it replaced; a
local file's problems name it; one added, changed or removed is read
again."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "local"))
           (own (expand-file-name ".agent-workspace/roles/" project))
           (local (expand-file-name ".agent-shell/agent-workspace/roles/" project)))
      (agent-workspace-test-roles--file own "builder.md" "---\ndescription: making\n---\nDo.\n")
      (agent-workspace-test-roles--file own "tester.md" "---\ndescription: testing\n---\nDo.\n")
      (agent-workspace-test-roles--file local "builder.md" "---\ndescription: crafting\nmode: plan\ntools: Read\n---\nMine.\n")
      (agent-workspace-test-roles--file local "tester.md" "---\ndescription: checking\n---\nDo.\n")
      (agent-workspace-test-roles--file local "reviewer.md" "---\ndescription: reading\n---\nDo.\n")
      (agent-workspace-test-roles--file local "mine.md" "---\ndescription: helping\n---\nDo.\n")
      (agent-workspace-test-roles--quietly
        (let ((roles (agent-workspace-roles project)))
          (cl-flet ((role (name) (alist-get name roles nil nil #'equal)))
            (should (equal (mapcar #'car roles)
                           '("builder" "investigator" "reviewer" "scribe" "tester" "mine")))
            ;; Local replaces project replaces starter.
            (should (equal (plist-get (role "builder") :description) "crafting"))
            (should (equal (plist-get (role "builder") :mode) "plan"))
            (should (equal (plist-get (role "builder") :tools) '("Read")))
            (should (equal (plist-get (role "builder") :instructions) "Mine."))
            (should (equal (plist-get (role "builder") :origin) 'local))
            (should (equal (plist-get (role "builder") :replaces) 'project))
            ;; Local replaces project.
            (should (equal (plist-get (role "tester") :description) "checking"))
            (should (equal (plist-get (role "tester") :replaces) 'project))
            ;; Local replaces starter.
            (should (equal (plist-get (role "reviewer") :description) "reading"))
            (should (equal (plist-get (role "reviewer") :origin) 'local))
            (should (equal (plist-get (role "reviewer") :replaces) 'starter))
            ;; Its own, and a starter untouched.
            (should (equal (plist-get (role "mine") :origin) 'local))
            (should-not (plist-get (role "mine") :replaces))
            (should (equal (plist-get (role "scribe") :origin) 'starter))
            (should-not (plist-get (role "scribe") :replaces))))
        ;; Its agents get it.
        (should (equal (plist-get (agent-workspace--project-role project "builder") :description) "crafting"))
        ;; Project replaces starter, without a local one.
        (delete-file (expand-file-name "builder.md" local))
        (let ((builder (alist-get "builder" (agent-workspace-roles project) nil nil #'equal)))
          (should (equal (plist-get builder :description) "making"))
          (should (equal (plist-get builder :origin) 'project))
          (should (equal (plist-get builder :replaces) 'starter)))
        ;; Added: read again.
        (agent-workspace-test-roles--file local "extra.md" "---\ndescription: extra\n---\nDo.\n")
        (should (member "extra" (mapcar #'car (agent-workspace-roles project))))
        ;; Changed: read again, its problem naming its file and line.
        (agent-workspace-test-roles--file local "extra.md" "---\ndescription: d\nmax: none\n---\nDo.\n")
        (set-file-times (expand-file-name "extra.md" local) (time-add nil 5))
        (should-not (member "extra" (mapcar #'car (agent-workspace-roles project))))
        (should (equal (mapcar #'cadr (agent-workspace-role-problems project))
                       (list (concat (abbreviate-file-name (expand-file-name "extra.md" local))
                                     ":3: max none: not a number above 0"))))
        (should (string-match-p "extra\\.md:3: max none" (cadr (car warnings))))
        ;; Removed: gone.
        (delete-file (expand-file-name "extra.md" local))
        (should-not (agent-workspace-role-problems project))))))

(ert-deftest agent-workspace-roles/local-ones-from-a-worktree ()
  "From one of a project's worktrees (an agent's), its main checkout's local
roles: they're not in the worktree's checkout."
  (let* ((project (agent-workspace-test-roles--dir "worktree"))
         (worktree (expand-file-name ".agent-shell/worktrees/ada/" project)))
    (let ((default-directory project))
      (dolist (args '(("init" "-q" "-b" "main") ("-c" "user.name=t" "-c" "user.email=t@t"
                                                 "commit" "-q" "--allow-empty" "-m" "one")
                      ("worktree" "add" "-q" "-b" "agent/ada" ".agent-shell/worktrees/ada")))
        (should (eql 0 (apply #'call-process "git" nil nil nil args)))))
    (agent-workspace-test-roles--file (expand-file-name ".agent-shell/agent-workspace/roles/" project)
                     "mine.md" "---\ndescription: helping\n---\nDo.\n")
    (let ((default-directory worktree))
      (should (equal (agent-workspace-project) project))
      (should (equal (plist-get (alist-get "mine" (agent-workspace-roles) nil nil #'equal) :description)
                     "helping")))))

;; ====== MAKING AN AGENT OF IT ======

(defun agent-workspace-test-roles--agent (project name role state)
  "An agent NAME of ROLE in STATE, a record of PROJECT's crew."
  (agent-workspace--make-agent :name name :role role :state state :colour "blue" :project project))

(ert-deftest agent-workspace-roles/how-many-may-run ()
  "A role's max: as many running (not asleep, not gone home), the next is
refused; an unknown role is refused, naming the roles."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "max"))
           (agent-workspace--crews (make-hash-table :test #'equal)))
      (puthash project (list (agent-workspace-test-roles--agent project "sam" "scribe" 'desk)
                             (agent-workspace-test-roles--agent project "ada" "investigator" 'working)
                             (agent-workspace-test-roles--agent project "ken" "investigator" 'asleep))
               agent-workspace--crews)
      (should (= (agent-workspace-role-count project "investigator") 1))
      (should-error (agent-workspace--check-role project "scribe") :type 'user-error)
      (should (string-match-p "1 scribe run already"
                              (cadr (should-error (agent-workspace--check-role project "scribe")))))
      (should-not (agent-workspace--check-role project "investigator"))
      (should (string-match-p "No role tester: builder, investigator, reviewer, scribe"
                              (cadr (should-error (agent-workspace--check-role project "tester")))))
      ;; Waking one counts it too.
      (setf (agent-workspace-agent-state (car (agent-workspace-agents project))) 'asleep)
      (should-not (agent-workspace--check-room project "scribe"))
      ;; create refuses before making anything.
      (setf (agent-workspace-agent-state (car (agent-workspace-agents project))) 'desk)
      (cl-letf (((symbol-function 'agent-workspace-worktree-ensure) (lambda (&rest _) (error "Made one"))))
        (should-error (agent-workspace-create :project project :role "scribe" :name "grace") :type 'user-error)
        (should-error (agent-workspace-create :project project :role "nope" :name "grace") :type 'user-error)))))

(ert-deftest agent-workspace-roles/its-colour-while-free ()
  "An agent gets its role's colour while no agent has it."
  (let* ((project (agent-workspace-test-roles--dir "colour"))
         (agent-workspace--crews (make-hash-table :test #'equal))
         (made nil))
    (cl-letf (((symbol-function 'agent-workspace-worktree-ensure) #'ignore)
              ((symbol-function 'agent-workspace--start) #'ignore))
      (push (agent-workspace-create :project project :role "investigator" :name "ada") made)
      (push (agent-workspace-create :project project :role "investigator" :name "ken") made)
      (push (agent-workspace-create :project project :role "reviewer" :name "linus") made))
    (should (equal (mapcar #'agent-workspace-agent-colour (reverse made)) '("magenta" "blue" "green")))))

(ert-deftest agent-workspace-roles/its-instructions-told ()
  "A starter's instructions follow who the agent is, in what it's told."
  (let* ((project (agent-workspace-test-roles--dir "told"))
         (agent (agent-workspace--make-agent :name "sam" :role "investigator" :project project
                                             :worktree (expand-file-name ".agent-shell/worktrees/sam/" project)
                                             :branch "agent/sam"))
         (text (let ((agent-workspace--starting agent)) (agent-workspace-agent-context))))
    (should (string-match-p "\\`You are sam, the investigator" text))
    (should (string-search "\n\nYou're an investigator" text))
    (should (string-search "hand it to the builders, as you're told" text))))

(ert-deftest agent-workspace-roles/copied-into-a-project ()
  "A starter copied into the project's roles, to change there; not over one
it has."
  (agent-workspace-test-with-four-starters
    (let ((project (agent-workspace-test-roles--dir "copy")))
      (let ((file (agent-workspace-copy-role "builder" project)))
        (should (equal file (expand-file-name ".agent-workspace/roles/builder.md" project)))
        (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string))
                       (with-temp-buffer
                         (insert-file-contents (expand-file-name "builder.md" agent-workspace-starter-roles-directory))
                         (buffer-string)))))
      (should-error (agent-workspace-copy-role "builder" project) :type 'user-error)
      (should-error (agent-workspace-copy-role "nope" project) :type 'user-error)
      ;; Into the project's: only a starter.
      (agent-workspace-test-roles--file (expand-file-name ".agent-workspace/roles/" project) "tester.md" "---\ndescription: testing\n---\nDo.\n")
      (should-error (agent-workspace-copy-role "tester" project 'project) :type 'user-error))))

(ert-deftest agent-workspace-roles/copied-into-your-local-ones ()
  "A starter, or the project's own (its own replacing a starter), copied
into your local roles; not over one there already."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "copy-local"))
           (own (expand-file-name ".agent-workspace/roles/" project))
           (local (expand-file-name ".agent-shell/agent-workspace/roles/" project)))
      (agent-workspace-test-roles--file own "tester.md" "---\nmax: 3\n---\nTest.\n")
      (agent-workspace-test-roles--file own "builder.md" "---\ndescription: making\n---\nDo.\n")
      (should (equal (mapcar #'car (agent-workspace--copy-role-sources project 'local))
                     '("builder" "investigator" "reviewer" "scribe" "tester")))
      (should (equal (mapcar #'car (agent-workspace--copy-role-sources project 'project))
                     '("builder" "investigator" "reviewer" "scribe")))
      (let ((file (agent-workspace-copy-role "tester" project 'local)))
        (should (equal file (expand-file-name "tester.md" local)))
        (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string))
                       "---\nmax: 3\n---\nTest.\n")))
      ;; The project's own builder, not the starter.
      (should (equal (with-temp-buffer (insert-file-contents (agent-workspace-copy-role "builder" project 'local))
                                       (buffer-string))
                     "---\ndescription: making\n---\nDo.\n"))
      (should (file-exists-p (agent-workspace-copy-role "scribe" project 'local)))
      (should (string-match-p "a local tester already"
                              (cadr (should-error (agent-workspace-copy-role "tester" project 'local)))))
      (should-error (agent-workspace-copy-role "nope" project 'local) :type 'user-error))))

;; ====== CHECKED ======

(ert-deftest agent-workspace-roles/check-roles ()
  "M-x agent-workspace-check-roles: every problem of the three places read
anew, a line FILE:LINE: error|warning: what, each visiting its file and
line; none: said."
  (agent-workspace-test-with-four-starters
    (let* ((project (agent-workspace-test-roles--dir "check"))
           (own (expand-file-name ".agent-workspace/roles/" project))
           (local (expand-file-name ".agent-shell/agent-workspace/roles/" project))
           (said nil))
      (cl-letf (((symbol-function 'message) (lambda (format &rest args) (push (apply #'format format args) said))))
        (should-not (agent-workspace-check-roles project))
        (should (equal (car said) "4 roles, 2 crews, no problems")))
      (agent-workspace-test-roles--file own "tester.md" "---\ndescription: tests\nmode: autoo\n---\nTest.\n")
      (agent-workspace-test-roles--file local "mine.md" "---\ndescription: mine\nhands-to: nobody\n---\n")
      (agent-workspace-test-roles--quietly
        ;; Read once: the warnings shown then.
        (agent-workspace-roles project)
        (setq warnings nil)
        (let ((problems (agent-workspace-check-roles project)))
          (should (= (length problems) 3))
          ;; Read anew, nothing popped up.
          (should-not warnings))
        (with-current-buffer "*agent-workspace roles*"
          (should (derived-mode-p 'compilation-mode))
          (should (equal (buffer-substring-no-properties (point-min) (point-max))
                         (concat "The roles and crews of " (abbreviate-file-name (directory-file-name project))
                                 ": 1 error, 2 warnings\n\n"
                                 ".agent-workspace/roles/tester.md:3: error: mode autoo: not one of default, acceptEdits, plan, auto, dontAsk, bypassPermissions\n"
                                 ".agent-shell/agent-workspace/roles/mine.md:4: warning: no instructions after its front matter\n"
                                 ".agent-shell/agent-workspace/roles/mine.md:3: warning: hands-to nobody: no such role (builder, investigator, reviewer, scribe, mine)\n")))
          ;; Each line visits its file at its line.
          (goto-char (point-min))
          (let ((visited nil))
            (dotimes (_ 3)
              (compilation-next-error 1)
              (save-window-excursion
                (compile-goto-error)
                (push (cons (file-name-nondirectory (buffer-file-name)) (line-number-at-pos)) visited)
                (kill-buffer)))
            (should (equal (nreverse visited) '(("tester.md" . 3) ("mine.md" . 4) ("mine.md" . 3))))))))))

(provide 'agent-workspace-roles-tests)

;;; agent-workspace-roles-tests.el ends here
