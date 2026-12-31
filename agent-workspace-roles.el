;;; agent-workspace-roles.el --- Roles: what each kind of agent does and may do  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-5
;; URL: https://github.com/smyrgeorge/agent-workspace

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Roles: what each kind of agent does and may do.
;;
;; A role is a Markdown file, NAME.md, as Claude Code's own agents are
;; (.claude/agents/*.md): a front matter, then its instructions (added to its
;; agents' system prompt).  The starters ship here, in starters/roles/ (scribe,
;; investigator, builder, reviewer, tester, documenter, triager, planner,
;; designer, security, profiler, lead); a project's own, in its
;; .agent-workspace/roles/ (committed), and your own for it, in its
;; .agent-shell/agent-workspace/roles/ (local: .agent-shell/ is out of git),
;; add to them; a later place's role replaces one of the same name (starter
;; < project < local).  Each role knows where it comes from (:origin) and
;; what it replaced (:replaces).  A project turns the starters off, its crews'
;; too, in its crew.json's settings: "starters": {"enabled": false}.
;;
;;   ---
;;   name: builder                  its file's name, if given
;;   description: builds what you give it
;;   tools: Read, Edit, Bash(git:*)  allowed without asking (Claude Code's
;;                                   allowedTools); a YAML list too
;;   deny: WebFetch                  never available (disallowedTools)
;;   kind: codex                     its agent (agent-workspace-kinds: claude-code,
;;                                   codex, gemini-cli...); none: agent-workspace-kind
;;   model: opus                     inherit (or none): the user's default
;;   mode: acceptEdits               its permission mode: default,
;;                                   acceptEdits, plan, auto, dontAsk,
;;                                   bypassPermissions (or accept-edits...)
;;   effort: low                     its reasoning effort, a level its model
;;                                   offers; inherit (or none): the user's default
;;   labels: build                   the issues it's for
;;   talks-to: reviewer              the roles it may message without your OK
;;   spawns: investigator, tester    the roles it may make agents of, each
;;                                   for one job (bin/agent-workspace new
;;                                   --once, once.el); none: it makes none
;;   hands-to: tester, reviewer      where its finished issues go: the first
;;                                   role the crew has; any: every role
;;                                   with labels, the agent choosing
;;   returns-to: builder             where work goes back (changes asked)
;;   max: 4                          how many of it may run at once; none:
;;                                   as many as you add
;;   leads: true                     it runs the crew from its shell
;;                                   (bin/agent-workspace give, wake, sleep,
;;                                   loop): true or false (default)
;;   repositories: agent-ui: ~/dev/agent-ui
;;                                   other repositories its work changes,
;;                                   each LABEL: PATH: an issue labelled
;;                                   LABEL gets its agent a worktree of PATH
;;                                   (worktree-repositories.el); a YAML list too
;;   runs-on: heavy                  its agents run on another machine, one with
;;                                   this label, never here (place.el); none: here
;;   icon: md-hammer ⚙               a nerd icon (GUI), a glyph (terminal)
;;   colour: blue                    its agents' colour, while it's free
;;   ---
;;   Its instructions.
;;
;; Its tools, deny and instructions may name the agent's own paths: {main} (its
;; project's main checkout), {main-branch}, {name} (the agent's), {project}
;; (the main checkout's folder name), {command} (bin/agent-workspace's full
;; path: lead.md's Bash({command}:*)), {agent-workflow} (agent-workflow's
;; command, once it's loaded: lead.md's Bash({agent-workflow}:*)),
;; {worktree:NAME} (its worktree of its repository NAME, the folder's name of
;; one of its repositories:), and what other packages add
;; (`agent-workspace-role-placeholders'), filled in as its session starts
;; (session.el, ITS ROLE, FILLED IN): the reviewer's Bash(git -C {main}
;; merge --no-ff *).  A tools or deny entry naming one with no value is left
;; out.
;;
;; There's no worktree key: every agent has its own (worktree.el).  A
;; problem names the file and line: an error leaves the role out, a warning
;; doesn't. Errors: no front matter or not closed, a line not a key, no
;; description (or an empty one), a name (its file's) not a lowercase
;; letter then lowercase letters, digits or -, a name: not its file's, a
;; tools or deny entry not Tool or Tool(pattern), a mode, max or colour not
;; one there is, a leads neither true nor false, a repositories item not
;; LABEL: PATH, or two of them in folders of the same name, a runs-on not
;; one label.  Warnings: an unknown key, a key given twice, a model not one
;; there is, an icon no nerd icon, a tools or deny {word} not a placeholder,
;; or {worktree:NAME} naming none of its repositories, a tool both allowed
;; and denied, no instructions, a talks-to, spawns, hands-to or returns-to
;; naming no role of the project's (or its own).  M-x
;; agent-workspace-check-roles lists them all.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(defvar agent-workspace-role-placeholders)
(defvar agent-workspace--placeholder-regexp)
(declare-function agent-workspace--placeholder-function "agent-workspace-session")

;; ====== VARIABLES ======

(defcustom agent-workspace-roles-directory ".agent-workspace/roles"
  "Where a project keeps its own roles, committed:
shared with whoever works on it."
  :type 'string
  :group 'agent-workspace)

(defcustom agent-workspace-local-roles-directory ".agent-shell/agent-workspace/roles"
  "Where a project keeps your own roles, out of git (.agent-shell/ is ignored):
relative to its main checkout, so its agents' worktrees have them too.
They replace the project's and the starters of the same name."
  :type 'string
  :group 'agent-workspace)

(defvar agent-workspace-starter-roles-directory
  (expand-file-name "starters/roles/" agent-workspace--directory)
  "The starter roles, shipped with the package.")

(defconst agent-workspace--role-keys
  '("name" "description" "kind" "tools" "deny" "model" "mode" "effort" "labels" "talks-to" "spawns" "hands-to"
    "returns-to" "max" "leads" "repositories" "runs-on" "icon" "colour" "color")
  "A role file's keys (color as Claude Code's agents spell it).")

(defconst agent-workspace--runs-on-regexp "\\`[A-Za-z0-9][A-Za-z0-9._-]*\\'"
  "A machine's label, as a role's runs-on: names it, and a flow's.")

(defvar agent-workspace--roles-quiet nil
  "Non-nil:
role files' new problems aren't shown as warnings (they're listed
elsewhere).")

(defvar agent-workspace-models)
(defvar agent-workspace-kinds)

;; crews.el's, loaded after.
(defvar agent-workspace--crew-specs-cache)
(declare-function agent-workspace-crew-spec-problems "agent-workspace-crews")
(declare-function agent-workspace-crew-specs "agent-workspace-crews")
(defvar agent-workspace--flows-cache)
(declare-function agent-workspace-flow-problems "agent-workspace-flows")
(declare-function agent-workspace-flows "agent-workspace-flows")

;; app-stage.el's, loaded after.
(declare-function agent-workspace--headers-stale "agent-workspace-app-stage")

;; saved.el's, loaded after.
(defvar agent-workspace-project-crew-file)
(declare-function agent-workspace--crew-file-name "agent-workspace-saved")
(declare-function agent-workspace--crew-settings "agent-workspace-saved")
(declare-function agent-workspace-crew-setting "agent-workspace-saved")

(defvar agent-workspace--roles-cache (make-hash-table :test #'equal)
  "A project's roles, as last read.

A project's roles, as last read: project to (STAMP (ROLES . PROBLEMS)
LEFT-OUT CHECKED), STAMP the role files and their modification times,
CHECKED when they were last checked (`float-time').")

(defvar agent-workspace--roles-checked nil
  "Non-nil while lines are drawn: role files checked once a second at most.

Non-nil while lines are drawn (`agent-workspace--in-drawing-frame': the
bars, the lanes, the issue list...) and while the app is laid out or
asks whether it should be (at each change of an agent), and while many
are asked at once (bd's issues parsed and all that follows a fetch,
ready ones offered, a look of scaling's, the pulse's and the flow's
histories picked, an agent selected, a pane opened, a look of the
coordinator's, a loop turned on, crew.json written): a project's role
files checked less than `agent-workspace--roles-fresh' seconds ago
aren't checked again.  Each role asked lists their folders and reads
every file's time: a line asks several, its agent's glyph, its state's,
its words; the agents' order asks for them all.

`later' while redisplay makes a line (`agent-workspace--pane-header'):
no file read there, the roles last read used, and checked from a timer
if they're older (`agent-workspace--roles-check-later').")

(defconst agent-workspace--roles-fresh 1.0
  "Seconds a project's role files, once checked, aren't checked again.
While lines are drawn: `agent-workspace--roles-checked'.")

(defvar agent-workspace--roles-timers (make-hash-table :test #'equal)
  "Projects whose role files a timer checks: project to its timer.
\(`agent-workspace--roles-check-later').")

;; ====== A ROLE FILE ======

(defun agent-workspace--role-list (value)
  "VALUE, a role file's list: \"a, b\" or \"[a, b]\" as (\"a\" \"b\").
Split on its commas outside parentheses and quotes: Bash(echo a,b) one
item."
  (let ((value (string-trim value)))
    (when (string-match "\\`\\[\\(.*\\)\\]\\'" value)
      (setq value (match-string 1 value)))
    (seq-remove #'string-empty-p
                (mapcar (lambda (item) (agent-workspace--role-unquote (string-trim item)))
                        (agent-workspace--role-split value)))))

(defun agent-workspace--role-split (value)
  "VALUE's items: split on its commas outside parentheses and quotes."
  (let ((items nil) (start 0) (depth 0) (quote-char nil))
    (dotimes (i (length value))
      (let ((c (aref value i)))
        (cond
         (quote-char (when (eq c quote-char) (setq quote-char nil)))
         ((memq c '(?\" ?')) (setq quote-char c))
         ((eq c ?\() (cl-incf depth))
         ((eq c ?\)) (setq depth (max 0 (1- depth))))
         ((and (eq c ?,) (= depth 0))
          (push (substring value start i) items)
          (setq start (1+ i))))))
    (nreverse (cons (substring value start) items))))

(defun agent-workspace--role-unquote (value)
  "VALUE without the quotes around it, if any."
  (if (string-match "\\`\\([\"']\\)\\(.*\\)\\1\\'" value)
      (match-string 2 value)
    value))

(defun agent-workspace--mode-id (value)
  "VALUE, a permission mode as Claude Code names it or in kebab-case.

VALUE, a permission mode as Claude Code names it or in kebab-case
\(accept-edits), as Claude Code's id; nil if it isn't one."
  (let ((id (replace-regexp-in-string "-\\([a-z]\\)" (lambda (m) (upcase (substring m 1))) value)))
    (car (member id agent-workspace-modes))))

(defconst agent-workspace--role-list-keys
  '("tools" "deny" "labels" "talks-to" "spawns" "hands-to" "returns-to" "repositories")
  "A role file's keys holding a list.")

(defun agent-workspace--tool-p (entry)
  "Non-nil if ENTRY names a tool as Claude Code does:
Tool, or Tool(pattern), its parentheses closed (an MCP server's
mcp__server__tool too)."
  (and (string-match "\\`[A-Za-z0-9_-]+\\(?:(\\(.*\\))\\)?\\'" entry)
       (let ((depth 0))
         (catch 'open
           (dolist (char (string-to-list (or (match-string 1 entry) "")))
             (pcase char
               (?\( (cl-incf depth))
               (?\) (when (< (cl-decf depth) 0) (throw 'open nil)))))
           (= depth 0)))))

(defun agent-workspace--unknown-placeholders (entry)
  "The {words} in ENTRY (a tools or deny entry)
that aren't placeholders (`agent-workspace-role-placeholders'), without
their braces."
  (let ((start 0) words)
    (while (string-match agent-workspace--placeholder-regexp entry start)
      (let ((word (match-string 1 entry)))
        (setq start (match-end 0))
        (unless (save-match-data (agent-workspace--placeholder-function word))
          (push word words))))
    (nreverse words)))

(defun agent-workspace--placeholders-shown ()
  "The placeholders, as a problem lists them: \"{main}, ..., {worktree:NAME}\"."
  (mapconcat (lambda (one)
               (concat "{" (car one) (if (string-suffix-p ":" (car one)) "NAME" "") "}"))
             agent-workspace-role-placeholders ", "))

(defun agent-workspace--worktree-names (entry)
  "The repositories' names ENTRY (a tools or deny entry) names in {worktree:NAME}."
  (let ((start 0) names)
    (while (string-match "{worktree:\\([^{}\n]+\\)}" entry start)
      (push (match-string 1 entry) names)
      (setq start (match-end 0)))
    (nreverse names)))

(defun agent-workspace--role-repository (item)
  "ITEM, an entry of a role file's repositories:, as a plist, or nil.
\"agent-ui: ~/dev/agent-ui\" is (:label \"agent-ui\" :name \"agent-ui\"
:path \"~/dev/agent-ui\"); nil if it isn't LABEL: PATH, or its path
names no folder."
  (when (string-match "\\`\\([^:[:space:]]+\\):[ \t]+\\(.+\\)\\'" item)
    (let* ((label (match-string 1 item))
           (path (agent-workspace--role-unquote (string-trim (match-string 2 item))))
           (name (file-name-nondirectory (directory-file-name path))))
      (unless (member name '("" "." ".." "~"))
        (list :label label :name name :path path)))))

(defun agent-workspace--model-p (model)
  "Non-nil if MODEL is one Claude Code takes:
one of `agent-workspace-models', or a model's id (claude-...)."
  (or (member model (bound-and-true-p agent-workspace-models))
      (string-match-p "\\`claude-[a-z0-9.-]+\\'" model)))

(defun agent-workspace--nerd-name-p (icon)
  "Non-nil if ICON (md-hammer, nf-cod-bug)
is a nerd icon the roles draw, or there's no nerd-icons to tell."
  (let ((name (concat "nf-" (string-remove-prefix "nf-" icon))))
    (or (not (require 'nerd-icons nil t))
        (cond ((string-prefix-p "nf-md-" name)
               (and (boundp 'nerd-icons/mdicon-alist) (assoc name nerd-icons/mdicon-alist)))
              ((string-prefix-p "nf-cod-" name)
               (and (boundp 'nerd-icons/codicon-alist) (assoc name nerd-icons/codicon-alist)))))))

(cl-defun agent-workspace--front-matter-read (file &key keys list-keys aliases ignored problem store)
  "Read FILE's front matter, as role and crew files have it:
a first line ---, its keys, then a line --- (blank lines and # comments
between them skipped).  A key is KEY: VALUE, its quotes taken off; one
of LIST-KEYS holds a list, inline (a, b or [a, b]) or, nothing after its
colon, as YAML items on the lines below ( - a).  KEYS are the keys it
takes, ALIASES other spellings of them ((ALIAS . KEY)...), IGNORED keys
warned about as ignored ((KEY . WHY)...).  Each key's value is given to
STORE (KEY VALUE LINE), KEY as KEYS spell it: VALUE a string, or a list
key's items ((ITEM . ITS LINE)...); each problem to PROBLEM (LEVEL LINE
FORMAT ARGS...).  Return (CLOSED SEEN REST): the line closing it (nil:
not closed, or no front matter), the keys seen ((KEY . LINE)..., the
last first), what's after it, trimmed."
  (let ((line 0) (seen nil) (closed nil) (rest ""))
    (cl-flet ((store (key value n)
                (funcall store key
                         (if (and (member key list-keys) (stringp value))
                             (mapcar (lambda (item) (cons item n)) (agent-workspace--role-list value))
                           value)
                         n)))
      (with-temp-buffer
        (insert-file-contents file)
        (goto-char (point-min))
        (if (not (looking-at-p "---[ \t]*$"))
            (funcall problem 'error 1 "no front matter: it starts with a line ---, its keys, then a line ---")
          (forward-line 1)
          (setq line 2)
          (let ((key nil) (list nil))
            (while (and (not closed) (not (eobp)))
              (let ((text (buffer-substring-no-properties (point) (line-end-position))))
                (cond
                 ((string-match-p "\\`---[ \t]*\\'" text)
                  (when key (store key (nreverse list) (1- line)))
                  (setq closed line key nil))
                 ((string-match-p "\\`[ \t]*\\(#.*\\)?\\'" text))
                 ;; An item of a YAML list, under its key (indented, or
                 ;; not: YAML takes both).
                 ((string-match "\\`[ \t]*-[ \t]+\\(.*\\)\\'" text)
                  (if key
                      (push (cons (agent-workspace--role-unquote (string-trim (match-string 1 text))) line) list)
                    (funcall problem 'error line "a list item with no key before it")))
                 ((string-match "\\`\\([A-Za-z_-]+\\):[ \t]*\\(.*\\)\\'" text)
                  (let* ((k (downcase (match-string 1 text)))
                         (value (agent-workspace--role-unquote (string-trim (match-string 2 text))))
                         (same (or (cdr (assoc k aliases)) k)))
                    (when key (store key (nreverse list) (1- line)))
                    (setq key nil list nil)
                    (when-let* ((before (and (member same keys) (assoc same seen))))
                      (funcall problem 'warning line "%s given twice (line %d too): the last is used" k (cdr before)))
                    (push (cons same line) seen)
                    (cond
                     ((assoc k ignored)
                      (funcall problem 'warning line "%s" (cdr (assoc k ignored))))
                     ((not (member same keys))
                      (funcall problem 'warning line "unknown key %s: ignored" k))
                     ((and (string-empty-p value) (member same list-keys))
                      ;; Its items on the lines below.
                      (setq key same))
                     (t (store same value line)))))
                 (t (funcall problem 'error line "not a key: %s" (string-trim text))))
                (forward-line 1)
                (cl-incf line)))
            (if (not closed)
                (funcall problem 'error line "its front matter isn't closed: a line --- after its keys")
              (setq rest (string-trim (buffer-substring-no-properties (point) (point-max)))))))))
    (list closed seen rest)))

(defun agent-workspace-role-read (file)
  "Read the role FILE: (ROLE . PROBLEMS).
ROLE is a plist (see the top of this file), nil if FILE has errors;
PROBLEMS, each (error|warning \"FILE:LINE: what\" FILE LINE
\"what\"). ROLE's :lines has the line of each item of its talks-to,
spawns, hands-to and returns-to: ((KEY (ITEM . LINE)...)...)."
  (let* ((name (file-name-sans-extension (file-name-nondirectory file)))
         (shown (abbreviate-file-name file))
         (case-fold-search nil)
         (role (list :name name :file file))
         (problems nil)
         (lines nil)
         ;; Its tools and deny's {worktree:NAME}: ((KEY (NAME ENTRY . LINE)...)...),
         ;; checked once its repositories are known.
         (worktrees nil))
    (cl-flet ((problem (level n format &rest args)
                (let ((what (apply #'format format args)))
                  (push (list level (format "%s:%d: %s" shown n what) file n what) problems))))
      (unless (string-match-p "\\`[a-z][a-z0-9-]*\\'" name)
        (problem 'error 1 "its name %s (its file's): a lowercase letter, then lowercase letters, digits or -"
                 name))
      (pcase-let
          ((`(,closed ,seen ,instructions)
            (agent-workspace--front-matter-read
             file
             :keys (remove "color" agent-workspace--role-keys)
             :list-keys agent-workspace--role-list-keys
             :aliases '(("color" . "colour"))
             :ignored '(("worktree" . "worktree: ignored (every agent has its own worktree)"))
             :problem #'problem
             :store
             (lambda (key value n)
               ;; VALUE: a string, or a list's items, each (ITEM . ITS LINE).
               (pcase key
                 ((or "tools" "deny" "labels" "talks-to" "spawns" "hands-to" "returns-to")
                  (when (member key '("tools" "deny"))
                    (setf (alist-get key worktrees nil nil #'equal) nil)
                    (dolist (item value)
                      (if (not (agent-workspace--tool-p (car item)))
                          (problem 'error (cdr item) "%s %s: not a tool, Tool or Tool(pattern)"
                                   key (car item))
                        (dolist (word (agent-workspace--unknown-placeholders (car item)))
                          (problem 'warning (cdr item) "%s %s: {%s} isn't one of %s: left as it is"
                                   key (car item) word (agent-workspace--placeholders-shown)))
                        (dolist (repository (agent-workspace--worktree-names (car item)))
                          (push (cons repository item) (alist-get key worktrees nil nil #'equal))))))
                  (when (member key '("talks-to" "spawns" "hands-to" "returns-to"))
                    (push (cons key value) lines))
                  (setq role (plist-put role (intern (concat ":" key)) (mapcar #'car value))))
                 ("repositories"
                  (let (repositories)
                    (dolist (item value)
                      (let* ((repository (agent-workspace--role-repository (car item)))
                             (same (and repository
                                        (seq-find (lambda (other)
                                                    (equal (plist-get other :name) (plist-get repository :name)))
                                                  repositories))))
                        (cond
                         ((not repository)
                          (problem 'error (cdr item)
                                   "repositories %s: not LABEL: PATH, a label then its repository's folder (agent-ui: ~/dev/agent-ui)"
                                   (car item)))
                         ((and same (not (equal (directory-file-name (plist-get same :path))
                                                (directory-file-name (plist-get repository :path)))))
                          (problem 'error (cdr item)
                                   "repositories %s: %s is the name of %s's folder too: their worktrees would share a folder"
                                   (car item) (plist-get repository :name) (plist-get same :path)))
                         (t (push repository repositories)))))
                    (setq role (plist-put role :repositories (nreverse repositories)))))
                 ("name"
                  (unless (equal value name)
                    (problem 'error n "its name is %s, its file's %s: they must agree" value name)))
                 ("description"
                  (if (string-empty-p value)
                      (problem 'error n "description: empty: say what it does")
                    (setq role (plist-put role :description value))))
                 ("kind"
                  (cond
                   ;; Empty: none (the default kind), as an empty model.
                   ((string-empty-p value))
                   ((assq (intern value) (bound-and-true-p agent-workspace-kinds))
                    (setq role (plist-put role :kind (intern value))))
                   (t (problem 'error n "kind %s: not one of %s" value
                               (mapconcat (lambda (kind) (symbol-name (car kind)))
                                          (bound-and-true-p agent-workspace-kinds) ", ")))))
                 ;; Its model and mode checked once its kind is known
                 ;; (below): Claude Code's names, another agent's own.
                 ("model"
                  (unless (member value '("" "inherit"))
                    (setq role (plist-put role :model value))))
                 ("mode" (setq role (plist-put role :mode value)))
                 ;; Not checked: the levels are its model's, known once its
                 ;; session runs.
                 ("effort"
                  (unless (member value '("" "inherit"))
                    (setq role (plist-put role :effort value))))
                 ("max"
                  (if (string-match-p "\\`[1-9][0-9]*\\'" value)
                      (setq role (plist-put role :max (string-to-number value)))
                    (problem 'error n "max %s: not a number above 0" value)))
                 ("leads"
                  (pcase (downcase value)
                    ((or "true" "yes") (setq role (plist-put role :leads t)))
                    ((or "false" "no"))
                    (_ (problem 'error n "leads %s: true or false" value))))
                 ;; An error: ignored, its agents would run here.
                 ("runs-on"
                  (if (string-match-p agent-workspace--runs-on-regexp value)
                      (setq role (plist-put role :runs-on value))
                    (problem 'error n "runs-on %s: one machine's label (heavy): letters, digits, ., _ and -" value)))
                 ("colour"
                  (if (member value agent-workspace-colours)
                      (setq role (plist-put role :colour value))
                    (problem 'error n "colour %s: not one of %s" value
                             (string-join agent-workspace-colours ", "))))
                 ("icon"
                  (let ((parts (split-string value)))
                    (when (and (car parts) (not (agent-workspace--nerd-name-p (car parts))))
                      (problem 'warning n "icon %s: not a nerd icon (md-NAME or cod-NAME): %s is shown"
                               (car parts) (or (cadr parts) "its glyph")))
                    (setq role (plist-put role :icon (car parts)))
                    (when (cadr parts)
                      (setq role (plist-put role :glyph (cadr parts)))))))))))
        (when closed
          (unless (assoc "description" seen)
            (problem 'error 1 "no description: say what it does (description: ...)"))
          (dolist (tool (plist-get role :tools))
            (when (member tool (plist-get role :deny))
              (problem 'warning (or (cdr (assoc "deny" seen)) 1)
                       "%s both allowed (tools) and denied (deny): denied" tool)))
          (pcase-dolist (`(,key . ,named) worktrees)
            (pcase-dolist (`(,repository ,entry . ,n) (reverse named))
              (unless (seq-find (lambda (one) (equal (plist-get one :name) repository))
                                (plist-get role :repositories))
                (problem 'warning n "%s %s: {worktree:%s} names none of its repositories: left out"
                         key entry repository))))
          ;; Its model and mode, by its kind: Claude Code's checked, its
          ;; mode as Claude Code names it (accept-edits: acceptEdits);
          ;; another's against its own, when known (warned: they change
          ;; with its adapter).
          (let* ((kind (agent-workspace-role-kind role))
                 (claude (agent-workspace-kind-claude-code-p kind))
                 (models (and (not claude) (agent-workspace-kind-models kind)))
                 (modes (and (not claude) (agent-workspace-kind-modes kind)))
                 (model (plist-get role :model))
                 (mode (plist-get role :mode)))
            (when (and model claude (not (agent-workspace--model-p model)))
              (problem 'warning (cdr (assoc "model" seen)) "model %s: not inherit, one of %s, nor a model's id (claude-...)"
                       model (string-join (bound-and-true-p agent-workspace-models) ", ")))
            (when (and model models (not (member model models)))
              (problem 'warning (cdr (assoc "model" seen)) "model %s: not one of %s's: %s"
                       model kind (string-join models ", ")))
            (when (and mode claude)
              (if-let* ((id (agent-workspace--mode-id mode)))
                  (setq role (plist-put role :mode id))
                (problem 'error (cdr (assoc "mode" seen)) "mode %s: not one of %s" mode
                         (string-join agent-workspace-modes ", "))))
            (when (and mode modes (not (member mode modes)))
              (problem 'warning (cdr (assoc "mode" seen)) "mode %s: not one of %s's: %s"
                       mode kind (string-join modes ", ")))
            ;; Its deny on the kind it names, which doesn't hold it itself:
            ;; held only through what it asks
            ;; (`agent-workspace-session-rules-function').
            (when (and (plist-get role :deny) (plist-get role :kind))
              (pcase (agent-workspace-kind-holds kind (plist-get role :deny))
                ('nil
                 (problem 'warning (or (cdr (assoc "deny" seen)) 1)
                          "deny: %s doesn't hold it: what it asks is refused, but it isn't kept from it (one that asks nothing, refused nothing)"
                          kind))
                ('asked
                 (when-let* ((asking (agent-workspace--kind-get kind :asking-mode))
                             ((and mode (not (equal mode asking)))))
                   ;; A kind holding the rest itself: the rules it doesn't.
                   (problem 'warning (cdr (assoc "mode" seen))
                            "mode %s: %s holds %s only in %s, where it asks before each tool"
                            mode kind
                            (if (agent-workspace--kind-get kind :rules)
                                (string-join (agent-workspace--kind-unheld kind (plist-get role :deny)) ", ")
                              "deny")
                            asking))))))
          (if (string-empty-p instructions)
              (problem 'warning closed "no instructions after its front matter")
            (setq role (plist-put role :instructions instructions))))))
    (when lines
      (setq role (plist-put role :lines (nreverse lines))))
    ;; In the order of their lines (a model's checked once its kind is known).
    (setq problems (sort (nreverse problems) (lambda (a b) (< (nth 3 a) (nth 3 b)))))
    (cons (unless (assq 'error problems) role) problems)))

(defun agent-workspace--role-names-problems (roles)
  "What's wrong with the roles ROLES' keys name.

What's wrong with the talks-to, spawns, hands-to and returns-to of ROLES (an
alist of a name and its role, a project's all): each naming a role not
among them, or its own (hands-to's any is every role); warnings as
`agent-workspace-role-read' gives them."
  (let (problems)
    (pcase-dolist (`(,name . ,role) roles)
      (pcase-dolist (`(,key . ,items) (plist-get role :lines))
        (pcase-dolist (`(,item . ,n) items)
          (let ((what (cond ((and (equal item "any") (equal key "hands-to")) nil)
                            ((equal item name) (format "%s %s: its own role" key item))
                            ((not (assoc item roles))
                             (format "%s %s: no such role (%s)" key item (string-join (mapcar #'car roles) ", "))))))
            (when what
              (let ((file (plist-get role :file)))
                (push (list 'warning (format "%s:%d: %s" (abbreviate-file-name file) n what) file n what)
                      problems)))))))
    (nreverse problems)))

;; ====== A PROJECT'S ROLES ======

(defun agent-workspace--starters-p (project)
  "Non-nil if PROJECT has the starter roles and crews.
Unless its crew.json's settings turn them off: \"starters\": {\"enabled\":
false}."
  (or (not project) (agent-workspace-crew-setting project 'starters 'enabled t)))

(defun agent-workspace--no-roles-reason (project)
  "Why PROJECT has no role, and what to do, if its starters are off, or nil.
It names the crew file that turns them off."
  (unless (or (agent-workspace--starters-p project) (agent-workspace-roles project))
    (format (concat "%s: its settings turn the starters off, and the project has no role without them: "
                    "copy one with M-x agent-workspace-copy-role, "
                    "or set \"starters\": {\"enabled\": true} there and press gR")
            (if (plist-member (plist-get (agent-workspace--crew-settings project) :starters) :enabled)
                (agent-workspace--crew-file-name)
              agent-workspace-project-crew-file))))

(defun agent-workspace--starters-check (project)
  "Warn if PROJECT's starters are off and it has no role.
As its crew is opened, on gR, and as c offers its roles."
  (when-let* ((why (agent-workspace--no-roles-reason project)))
    (display-warning 'agent-workspace why)))

(defun agent-workspace--role-places (project)
  "Where PROJECT's roles come from, in order.

Where PROJECT's roles come from, in order (a later one's replace an
earlier one's of the same name): ((ORIGIN . FOLDER)...), ORIGIN starter
\(unless it turns them off), project or local."
  (append (when (agent-workspace--starters-p project)
            (list (cons 'starter agent-workspace-starter-roles-directory)))
          (when project
            (list (cons 'project (expand-file-name agent-workspace-roles-directory project))
                  (cons 'local (expand-file-name agent-workspace-local-roles-directory project))))))

(defun agent-workspace--role-files (project)
  "The role files for PROJECT, in order:
the starters, its own, then your local ones (each replacing those of the
same name before it): ((ORIGIN . FILE)...)."
  (seq-mapcat (lambda (place)
                (when (file-directory-p (cdr place))
                  (mapcar (lambda (file) (cons (car place) file))
                          ;; Files it can read: a dangling link, a folder or
                          ;; one it can't read named *.md isn't one.
                          (seq-filter (lambda (file) (and (file-regular-p file) (file-readable-p file)))
                                      (directory-files (cdr place) t "\\`[^.].*\\.md\\'")))))
              (agent-workspace--role-places project)))

(defun agent-workspace--problem-warn (problem)
  "Show PROBLEM, of a role, flow or crew file, as a warning.
PROBLEM is (LEVEL MESSAGE...), LEVEL `warning' or `error': shown as
`:warning' or `:error', as Emacs warns about a level that's no keyword."
  (display-warning 'agent-workspace (cadr problem) (if (eq (car problem) 'error) :error :warning)))

(defun agent-workspace--roles-read (project)
  "PROJECT's roles and their problems, read again if a file changed:
\(ROLES . PROBLEMS), ROLES an alist of a name and its role, in order (the
starters first), each role's :origin where its file is (starter, project,
local), its :replaces the origin of the one of its name it replaced.  New
problems are shown as warnings.  While lines are drawn, checked once a
second at most, and never in redisplay (`agent-workspace--roles-checked')."
  (let ((cached (and agent-workspace--roles-checked
                     (gethash (or project "") agent-workspace--roles-cache))))
    (cond ((not cached) (agent-workspace--roles-check project))
          ((< (- (float-time) (nth 3 cached)) agent-workspace--roles-fresh) (cadr cached))
          ((eq agent-workspace--roles-checked 'later)
           (agent-workspace--roles-check-later project)
           (cadr cached))
          (t (agent-workspace--roles-check project)))))

(defun agent-workspace--roles-checked-now (project)
  "PROJECT's role files checked now, unless they are already: non-nil.
What to bind `agent-workspace--roles-checked' to while a session starts, or
the coordinator looks for issues to give: each role as its file says it
now, checked once, not at each role asked."
  (or agent-workspace--roles-checked
      (progn (agent-workspace--roles-check project) t)))

(defun agent-workspace--roles-check-later (project)
  "PROJECT's role files checked by a timer, outside redisplay.
If its roles changed, the header lines are made again: they were made
from those read before."
  (let ((key (or project "")))
    (unless (gethash key agent-workspace--roles-timers)
      (puthash key (run-at-time 0 nil #'agent-workspace--roles-checked-later project)
               agent-workspace--roles-timers))))

(defun agent-workspace--roles-checked-later (project)
  "PROJECT's role files checked (`agent-workspace--roles-check-later').
Unless its roles were forgotten since: a test's cache gone."
  (let* ((key (or project ""))
         (cached (gethash key agent-workspace--roles-cache)))
    (remhash key agent-workspace--roles-timers)
    (when (and cached (not (eq (agent-workspace--roles-check project) (cadr cached))))
      (agent-workspace--headers-stale)
      (force-mode-line-update t))))

(defun agent-workspace--roles-check (project)
  "PROJECT's roles and their problems (`agent-workspace--roles-read').

PROJECT's roles and their problems (`agent-workspace--roles-read'), its
files checked: read again if one changed."
  (let* ((files (agent-workspace--role-files project))
         (stamp (mapcar (lambda (file)
                          (cons (cdr file) (file-attribute-modification-time (file-attributes (cdr file)))))
                        files))
         (key (or project ""))
         (cached (gethash key agent-workspace--roles-cache)))
    (if (and cached (equal (car cached) stamp))
        (progn (setf (nth 3 cached) (float-time))
               (cadr cached))
      (let (roles problems left-out)
        (dolist (file files)
          (pcase-let ((`(,role . ,found) (agent-workspace-role-read (cdr file))))
            (setq problems (append problems found))
            (if role
                (let* ((name (plist-get role :name))
                       (replaced (alist-get name roles nil nil #'equal)))
                  (setq role (plist-put role :origin (car file)))
                  (when replaced
                    (setq role (plist-put role :replaces (plist-get replaced :origin))))
                  (setf (alist-get name roles nil nil #'equal) role))
              (pcase-let ((`(,_ ,message ,_ ,n ,what) (assq 'error found)))
                (push (list (file-name-base (cdr file)) :file (cdr file) :origin (car file) :message message
                            :error (format "line %d: %s" n what))
                      left-out)))))
        (setq roles (nreverse roles)
              problems (append problems (agent-workspace--role-names-problems roles)))
        (unless agent-workspace--roles-quiet
          (dolist (problem problems)
            (unless (member problem (cdr (cadr cached)))
              (agent-workspace--problem-warn problem))))
        (let ((value (cons roles problems)))
          (puthash key (list stamp value (nreverse left-out) (float-time)) agent-workspace--roles-cache)
          value)))))

(defun agent-workspace-roles (&optional project)
  "PROJECT's roles (default: the current project's):
an alist of a name and its role, the starters, the project's own and
your local ones."
  (car (agent-workspace--roles-read (or project (agent-workspace-project)))))

(defun agent-workspace-roles-left-out (&optional project)
  "PROJECT's role files left out for their errors.

PROJECT's role files left out for their errors (default: the current
project's), in the order they're read: ((NAME :file FILE :origin ORIGIN
:message MESSAGE :error TEXT)...), NAME its file's, MESSAGE its first error
\(\"FILE:LINE: what\"), TEXT the same without its file (\"line 4: what\")."
  (let ((project (or project (agent-workspace-project))))
    (agent-workspace--roles-read project)
    (nth 2 (gethash (or project "") agent-workspace--roles-cache))))

(defun agent-workspace-role-problems (&optional project)
  "What's wrong with PROJECT's role files: (error|warning MESSAGE) each."
  (cdr (agent-workspace--roles-read (or project (agent-workspace-project)))))

(defun agent-workspace-check-roles (&optional project)
  "Check PROJECT's role, crew and flow files (default: the current one's).

Check PROJECT's role, crew and flow files (default: the current project's),
all of them read anew (the starters, the project's, your local ones):
every problem a line FILE:LINE: error|warning: what, in a buffer whose
lines visit their file and line (RET, a click); none, said.  Return the
problems."
  (interactive)
  (let* ((project (or project (agent-workspace-project)))
         (problems (progn (remhash (or project "") agent-workspace--roles-cache)
                          (remhash (or project "") agent-workspace--crew-specs-cache)
                          (remhash (or project "") agent-workspace--flows-cache)
                          (let ((agent-workspace--roles-quiet t))
                            (append (agent-workspace-role-problems project)
                                    (agent-workspace-crew-spec-problems project)
                                    (agent-workspace-flow-problems project)))))
         (flows (length (agent-workspace-flows project))))
    (if (not problems)
        (message "%d roles, %d crews, %sno problems" (length (agent-workspace-roles project))
                 (length (agent-workspace-crew-specs project))
                 (if (> flows 0) (format "%d flow%s, " flows (if (= flows 1) "" "s")) ""))
      (let ((buffer (get-buffer-create "*agent-workspace roles*")))
        (with-current-buffer buffer
          (let ((inhibit-read-only t))
            (erase-buffer)
            (setq default-directory (or project default-directory))
            (insert (format "The roles%s of %s: %d error%s, %d warning%s\n\n"
                            (if (or (> flows 0) (agent-workspace-flow-problems project))
                                ", crews and flows"
                              " and crews")
                            (if project (abbreviate-file-name (directory-file-name project)) "no project")
                            (seq-count (lambda (p) (eq (car p) 'error)) problems)
                            (if (= 1 (seq-count (lambda (p) (eq (car p) 'error)) problems)) "" "s")
                            (seq-count (lambda (p) (eq (car p) 'warning)) problems)
                            (if (= 1 (seq-count (lambda (p) (eq (car p) 'warning)) problems)) "" "s")))
            (pcase-dolist (`(,level ,_ ,file ,n ,what) problems)
              (insert (format "%s:%d: %s: %s\n"
                              (if (and project (file-in-directory-p file project))
                                  (file-relative-name file project)
                                (abbreviate-file-name file))
                              n level what))))
          (require 'compile)
          (compilation-mode)
          (goto-char (point-min)))
        (when (called-interactively-p 'any)
          (pop-to-buffer buffer))))
    problems))

(defun agent-workspace--project-role (project name)
  "PROJECT's role NAME;
one with nothing of its own if there's none (its file gone since)."
  (or (alist-get name (agent-workspace-roles project) nil nil #'equal)
      (agent-workspace--bare-role project name)))


;; ====== MAKING AN AGENT OF IT ======

(defun agent-workspace-role-count (project role &optional all)
  "How many agents of ROLE run in PROJECT's crew (not asleep, not gone home);
ALL: how many it has, asleep and gone home too."
  (seq-count (lambda (agent)
               (and (equal (agent-workspace-agent-role agent) role)
                    (or all (not (memq (agent-workspace-agent-state agent) '(asleep home))))))
             (agent-workspace-agents project)))

(defun agent-workspace--check-role (project role)
  "Signal a user error if PROJECT has no ROLE.

Signal a user error if PROJECT has no ROLE, or as many of it run as it
allows."
  (let ((roles (agent-workspace-roles project)))
    (unless (alist-get role roles nil nil #'equal)
      (user-error "No role %s: %s" role (string-join (mapcar #'car roles) ", ")))
    (agent-workspace--check-room project role)))

(defun agent-workspace--check-room (project role)
  "Signal a user error if ROLE is at its max in PROJECT's crew.
Its max: as many agents of ROLE run as the role allows."
  (when-let* ((max (plist-get (agent-workspace--project-role project role) :max)))
    (when (>= (agent-workspace-role-count project role) max)
      (user-error "%d %s%s run already, as many as the role allows"
                  max role (if (= max 1) "" "s")))))

(defun agent-workspace--copy-role-sources (project where)
  "The roles that can be copied into PROJECT's roles WHERE (project or local):
an alist of a name and its file.  Into the project's, the starters, those
it turns off too; into your local ones, the project's too (its own
replacing a starter)."
  (let (sources)
    ;; No project's: the starters, those PROJECT turns off too.
    (dolist (file (append (agent-workspace--role-files nil)
                          (when (eq where 'local)
                            (seq-filter (lambda (file) (eq (car file) 'project))
                                        (agent-workspace--role-files project)))))
      (setf (alist-get (file-name-base (cdr file)) sources nil nil #'equal) (cdr file)))
    (nreverse sources)))

(defun agent-workspace-copy-role (name &optional project where)
  "Copy the role NAME into PROJECT's roles (default: the current project's).

Copy the role NAME into PROJECT's roles (default: the current project's),
to change it there: its file.  WHERE: project (default), its committed
roles, shared, a starter copied; local, your own, out of git, a starter or
the project's own copied.  Interactively, both asked, then visited."
  (interactive
   (let* ((where (if (equal (completing-read "Copy into: "
                                             '("project: committed, shared" "local: yours, out of git")
                                             nil t)
                            "local: yours, out of git")
                     'local
                   'project))
          (sources (agent-workspace--copy-role-sources (agent-workspace-project) where)))
     (list (completing-read "Copy the role: " (mapcar #'car sources) nil t)
           nil where)))
  (let* ((project (or project (agent-workspace-project)
                      (user-error "Not in a git repository")))
         (where (or where 'project))
         (from (alist-get name (agent-workspace--copy-role-sources project where) nil nil #'equal))
         (dir (expand-file-name (if (eq where 'local)
                                    agent-workspace-local-roles-directory
                                  agent-workspace-roles-directory)
                                project))
         (to (expand-file-name (concat name ".md") dir)))
    (unless from
      (user-error (if (eq where 'local) "No starter or project role %s" "No starter role %s") name))
    (when (file-exists-p to)
      (user-error "%s has %s %s already" (file-name-nondirectory (directory-file-name project))
                  (if (eq where 'local) "a local" "its own") name))
    (make-directory dir t)
    (copy-file from to)
    (when (called-interactively-p 'any) (find-file to))
    to))

(provide 'agent-workspace-roles)

;;; agent-workspace-roles.el ends here
