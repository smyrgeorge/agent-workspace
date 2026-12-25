;;; agent-workspace-session.el --- An agent's session  -*- lexical-binding: t; -*-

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

;; An agent's session.
;;
;; agent-shell's, started in its worktree with a config of its own (its name
;; on its buffer, its role's model, mode, tools and instructions, its
;; environment), its events moving its state (core.el), and stopped without a
;; question, leaving no process behind.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'map)
(require 'agent-workspace)
(require 'agent-workspace-core)

;; Defined in its other parts, loaded with it (agent-workspace-parts.el).
(declare-function agent-workspace--model-p "agent-workspace-roles")
(declare-function agent-workspace-branch-quiet "agent-workspace-worktree")
(declare-function agent-workspace--branch-quiet-p "agent-workspace-worktree")
(declare-function agent-workspace-worktree-ensure "agent-workspace-worktree")
(declare-function agent-workspace--rest-follow "agent-workspace-worktree")
(declare-function agent-workspace--pause-rouse "agent-workspace-pause")

(declare-function agent-shell--start "agent-shell")
(declare-function agent-shell-subscribe-to "agent-shell")
(declare-function agent-shell-interrupt "agent-shell")
(declare-function agent-shell-insert "agent-shell")
(declare-function agent-shell-status "agent-shell")
(declare-function agent-shell-steering-supported-p "agent-shell")
(declare-function agent-shell-prompt-steer "agent-shell-prompt-queue")
(declare-function agent-shell--prompt-queue-enqueue "agent-shell-prompt-queue")
(declare-function agent-shell--prompt-queue-confirm-kill-buffer "agent-shell-prompt-queue")
(declare-function shell-maker-busy "shell-maker")
(declare-function shell-maker--process "shell-maker")
(defvar agent-shell--state)
(defvar agent-shell-mcp-servers)
(defvar agent-shell-buffer-name-format)
(defvar shell-maker-prompt-before-killing-buffer)
(defvar agent-workspace-session-rules-function)

;; ====== VARIABLES ======

(defcustom agent-workspace-kinds
  '((claude-code :config agent-shell-anthropic-make-claude-code-config :claude-code t)
    (codex :config agent-shell-openai-make-codex-config
           :modes ("read-only" "workspace-write" "agent" "agent-full-access")
           :asking-mode "read-only")
    (gemini-cli :config agent-shell-google-make-gemini-config
                :modes ("default" "autoEdit" "yolo" "plan")
                :rules agent-workspace--gemini-cli-rules
                :holds agent-workspace--gemini-cli-rule
                :asking-mode "default")
    (opencode :config agent-shell-opencode-make-agent-config
              :modes ("build" "plan")
              :rules agent-workspace--opencode-rules)
    (qwen-code :config agent-shell-qwen-make-agent-config
               :modes ("plan" "default" "auto-edit" "auto" "yolo")
               :rules agent-workspace--qwen-code-rules
               :subagent-meta (parentToolCallId)
               :question-permission answers)
    (copilot :config agent-shell-github-make-copilot-config
             :modes ("https://agentclientprotocol.com/protocol/session-modes#agent"
                     "https://agentclientprotocol.com/protocol/session-modes#plan"
                     "https://agentclientprotocol.com/protocol/session-modes#autopilot")
             :rules agent-workspace--copilot-rules)
    (goose :config agent-shell-goose-make-agent-config
           :modes ("auto" "approve" "smart_approve" "chat")
           :asking-mode "approve")
    (cursor :config agent-shell-cursor-make-agent-config
            :modes ("agent" "plan" "ask")
            :asking-mode "agent"))
  "The agents a crew can have.
A kind (a symbol: agent-shell's identifier for it) and a plist saying
how its session starts and what its adapter does.  A role says which
\(kind:), else `agent-workspace-kind'.

:config         a function returning agent-shell's config for it
:claude-code    non-nil if it's Claude Code: its models and modes are
                Claude Code's, and the keys below Claude Code's unless
                given (`agent-workspace--claude-code-kind')
:models         the models it's offered, and a role's checked against
:modes          its permission modes' ids, and a role's checked against
:mode           the mode its agents start in (none: its own default)
:rules          a function holding a role's tools and deny itself,
                called with agent-shell's config and (:tools RULES
                :deny RULES) in Claude Code's syntax: the config
                returned, its own settings given them
:holds          a function of a deny rule, Claude Code's syntax:
                non-nil if its :rules hold it in any mode (none: they
                hold every one)
:asking-mode    the mode that asks before each tool: a role's agents
                with deny it doesn't hold itself start in it, so their
                permission requests are answered by its rules
                \(`agent-workspace-session-rules-function')
:turn-end-meta  the key of a usage update's _meta naming its model's
                result: a turn it started by itself over at it
:subagent-meta  the keys in an update's _meta to the id of the
                sub-agent's tool call it is of
:command-regexp what its commands' command lines hold (none: a shell
                running a command, zsh -lc ...)
:question-permission  its questions asked as permission requests (the
                questions its tool call's input), answered with the
                field of the response this names

None of its keys but :config needed: one it lacks, nothing done for it."
  :type '(alist :key-type symbol :value-type plist)
  :group 'agent-workspace)

(defcustom agent-workspace-exit-timeout 7
  "Seconds a stopped session's processes have to exit.

Seconds a stopped session's processes have to exit, before any left is
killed (acp.el gives the agent's process group 5, then kills the group: this
catches what left the group)."
  :type 'number
  :group 'agent-workspace)

(defvar agent-workspace-session-functions nil
  "Called with an agent and its session's buffer, once its session started.")

(defvar agent-workspace--starting nil
  "The agent whose session starts, while its config is made.

The agent whose session starts, while its config is made (see
`agent-workspace-agent-context').")

(defvar-local agent-workspace--watched nil
  "In an agent's session: its agent's process, once watched for its end.")

;; ====== STARTING ======

(defun agent-workspace--start (agent)
  "Start AGENT's session, fresh, in its worktree (made again if it went):
its buffer, not shown.  At rest, its worktree is brought to the main
branch's tip first (see AT REST, AT MAIN'S TIP), as a turn starts: the
session reads its instructions from there.  If it can't start, AGENT is
stuck, saying why; a session `agent-shell' made before the failure (a
hook failing after) stopped, its processes with it."
  (require 'agent-shell)
  (when (buffer-live-p (agent-workspace-agent-buffer agent))
    (agent-workspace--stop agent 'waking))
  (setf (agent-workspace-agent-buffer agent) nil)
  (agent-workspace--set-state agent 'waking)
  ;; Its last turn was its old session's: a fresh one has had none (a
  ;; monitor's (:idle MINUTES) counts from its turn's end).
  (remhash agent agent-workspace--turn-ends)
  ;; Its role's kind, its role file changed meanwhile (one given: kept).
  (condition-case nil (agent-workspace--follow-role-kind agent) (error nil))
  (let ((made nil))
    (condition-case err
        (let* ((dir (agent-workspace-worktree-ensure agent))
               ;; At rest, at the main branch's tip before its session
               ;; reads its files there (CLAUDE.md, skills, settings), kept
               ;; for the whole session: see AT REST, AT MAIN'S TIP.
               (_ (agent-workspace--rest-follow agent dir (agent-workspace-agent-branch agent)))
               (config (let ((agent-workspace--starting agent))
                         (agent-workspace--config agent)))
               ;; Its buffer named as its config says: "ada · builder".
               (agent-shell-buffer-name-format (lambda (name _project) name))
               ;; Its kind's welcome (Claude Code's banner) as any
               ;; agent-shell buffer's: `agent-shell-show-welcome-message'.
               ;; What it's told worked out as it starts, it bound
               ;; (`agent-workspace-agent-context').
               (buffer (setq made (let ((agent-workspace--starting agent))
                                    (agent-shell--start :config config :no-focus t :new-session t
                                                        :session-strategy 'new :cwd dir)))))
          (with-current-buffer buffer
            (setq agent-workspace--agent agent)
            ;; Stopping it asks nothing: not agent-shell's "N prompts
            ;; queued. Kill anyway?", nor shell-maker's to save its transcript,
            ;; nor Emacs's about its process when quitting.
            (remove-hook 'kill-buffer-query-functions #'agent-shell--prompt-queue-confirm-kill-buffer t)
            (setq-local shell-maker-prompt-before-killing-buffer nil)
            (when-let* ((process (condition-case nil (shell-maker--process) (error nil))))
              (set-process-query-on-exit-flag process nil))
            (add-hook 'window-buffer-change-functions #'agent-workspace--shown-h nil t)
            ;; An agent other than Claude Code (which takes them as its
            ;; options): its role's tools and deny answer its permission
            ;; requests (`agent-workspace-session-rules-function').
            (when (and agent-workspace-session-rules-function
                       (not (plist-get (alist-get (agent-workspace-agent-kind agent) agent-workspace-kinds)
                                       :claude-code)))
              (funcall agent-workspace-session-rules-function
                       (agent-workspace--session-rules (agent-workspace-role-filled agent)))))
          (setf (agent-workspace-agent-buffer agent) buffer)
          (agent-shell-subscribe-to
           :shell-buffer buffer
           :on-event (lambda (event)
                       ;; An old session's events, once it's been replaced, aren't its.
                       (when (eq (agent-workspace-agent-buffer agent) buffer)
                         (agent-workspace--watch-process agent buffer)
                         (agent-workspace--event agent event))))
          (agent-workspace--run-hook agent-workspace--session-handlers 'agent-workspace-session-functions agent buffer)
          (agent-workspace--changed agent 'session)
          buffer)
      (error
       ;; Its error first: the state's hooks say it (the room's stuck line).
       (setf (agent-workspace-agent-error agent) (concat "its session: " (error-message-string err)))
       ;; Made before it failed: stopped, out of reach otherwise.
       (when (buffer-live-p made)
         (setf (agent-workspace-agent-buffer agent) made)
         (condition-case nil (agent-workspace--stop agent 'stuck) (error nil)))
       (setf (agent-workspace-agent-buffer agent) nil)
       (agent-workspace--set-state agent 'stuck)
       (agent-workspace--changed agent 'state)
       (message "%s's session didn't start: %s" (agent-workspace-agent-name agent) (error-message-string err))
       nil))))

(defun agent-workspace-mode-of (agent)
  "The permission mode AGENT's session starts in.

The permission mode AGENT's session starts in (its kind's id: Claude
Code's, auto...): its own (e, c with a prefix argument), else its
role's, else its kind's mode that asks if its role has deny its kind
doesn't hold itself, else its kind's (`agent-workspace-role-mode':
Claude Code's `agent-workspace-permission-mode', auto); nil, its agent's
own default."
  (or (agent-workspace-agent-mode agent)
      (agent-workspace-role-mode (agent-workspace-role agent) (agent-workspace-agent-kind agent))))

;; ====== ITS ROLE, FILLED IN ======
;; A role's tools, deny and instructions may name what's the agent's own,
;; in braces: {main} its project's main checkout, {main-branch} the branch
;; that's on, {name} the agent's name, {project} the main checkout's folder
;; name, {command} bin/agent-workspace's full path (`agent-workspace-command'),
;; {agent-workflow} agent-workflow's command (bin/agent-workflow), once that
;; package is loaded, {worktree:NAME} the agent's worktree of its role's
;; repository NAME (repositories.el: where it is or goes, whatever its
;; issue); and what other packages add
;; (`agent-workspace-role-placeholders'). Each is filled in, shell-quoted, as
;; its session starts. A rule then names the exact command, with no * where
;; git's own options go (-c, --exec-path: they'd run anything without a
;; prompt): the reviewer's Bash(git -C {main} merge --no-ff *). Its
;; instructions say that command, so it runs one its rules allow. A
;; placeholder with no value ({agent-workflow} without agent-workflow): a
;; tools or deny entry naming it is left out, its instructions keep it as it
;; is. Any other {word} is left as it is.

(declare-function agent-workspace-main-branch "agent-workspace-worktree")
(declare-function agent-workspace--worktree-placeholder "agent-workspace-repositories")

(defvar agent-workspace-role-placeholders
  `(("main" . ,(lambda (agent) (directory-file-name (agent-workspace-agent-project agent))))
    ("main-branch" . ,(lambda (agent)
                        (agent-workspace-main-branch (directory-file-name (agent-workspace-agent-project agent)))))
    ("name" . agent-workspace-agent-name)
    ("project" . ,(lambda (agent)
                    (file-name-nondirectory (directory-file-name (agent-workspace-agent-project agent)))))
    ("command" . ,(lambda (_agent) agent-workspace-command))
    ;; As every session is told it (agent-workflow's
    ;; `agent-workflow-skill-context'), so a rule matches the command the
    ;; agent runs.
    ("agent-workflow" . ,(lambda (_agent)
                           (when-let* ((command (bound-and-true-p agent-workflow-command)))
                             (abbreviate-file-name command))))
    ("worktree:" . agent-workspace--worktree-placeholder))
  "What a role's tools, deny and instructions may name in braces.
Each entry is (NAME . FUNCTION): {NAME} in a role is what FUNCTION
returns, called with the agent whose session starts: a string, not
quoted, or nil when it has none (a tools or deny entry naming it is
then left out).  A NAME ending in a colon takes an argument: {NAME:ARG},
FUNCTION called with the agent and ARG ({worktree:agent-ui}).  A package
adds its own:

  (add-to-list \\='agent-workspace-role-placeholders
               (cons \"my-tool\" (lambda (_agent) my-tool-command)))

See ITS ROLE, FILLED IN, in agent-workspace-session.el.")

(defconst agent-workspace--placeholder-regexp "{\\([a-z-]+\\(?::[^{}\n]+\\)?\\)}"
  "A placeholder in a role: {NAME}, or {NAME:ARG}; its word the 1st group.")

(defun agent-workspace--placeholder-function (word)
  "The function of the agent giving the placeholder WORD's value, or nil.
WORD as it's in braces: \"main\", or a placeholder taking an argument
with it, \"worktree:agent-ui\" (`agent-workspace-role-placeholders').
nil if it's none of them."
  (if-let* ((placeholder (assoc word agent-workspace-role-placeholders)))
      (cdr placeholder)
    (when-let* (((string-match "\\`\\([a-z-]+:\\)\\(.+\\)\\'" word))
                (argument (match-string 2 word))
                (placeholder (assoc (match-string 1 word) agent-workspace-role-placeholders)))
      (lambda (agent) (funcall (cdr placeholder) agent argument)))))

(defun agent-workspace--shell-quote (value)
  "VALUE quoted for a shell, a home folder's ~/ before it kept.
\"~/my dev/bin/x\" is \"~/my\\ dev/bin/x\": the shell reads the path
the agent is told, abbreviated (`abbreviate-file-name'), and runs."
  (if (string-prefix-p "~/" value)
      (concat "~/" (shell-quote-argument (substring value 2)))
    (shell-quote-argument value)))

(defun agent-workspace-role-filled (agent)
  "AGENT's role (a copy), its tools.

AGENT's role (a copy), its tools, deny and instructions with their
placeholders filled in (see ITS ROLE, FILLED IN): a tools or deny entry
naming one with no value left out."
  (let* ((role (copy-sequence (agent-workspace-role agent)))
         (values nil)
         (fill (lambda (text &optional entry)
                 ;; An ENTRY of tools or deny naming a placeholder with no
                 ;; value: nil, left out.
                 (catch 'none
                   (replace-regexp-in-string
                    agent-workspace--placeholder-regexp
                    ;; replace-match runs on the match data REP leaves: a
                    ;; value's lookup mustn't change it.
                    (lambda (match)
                      (let ((word (match-string 1 match)))
                        (save-match-data
                          (if-let* ((value-of (agent-workspace--placeholder-function word)))
                              (or (with-memoization (alist-get word values nil nil #'equal)
                                    (when-let* ((value (funcall value-of agent)))
                                      (agent-workspace--shell-quote value)))
                                  (if entry (throw 'none nil) match))
                            match))))
                    text t t)))))
    (dolist (key '(:tools :deny))
      (when (plist-get role key)
        (setq role (plist-put role key (delq nil (mapcar (lambda (entry) (funcall fill entry t))
                                                         (plist-get role key)))))))
    (when (plist-get role :instructions)
      (setq role (plist-put role :instructions (funcall fill (plist-get role :instructions)))))
    role))

(defun agent-workspace--skill-context (_agent)
  "Where the skill on how a crew works is, for every agent, in one line.
nil if the package was installed without it (a recipe with no skills).
In `agent-workspace-context-functions'."
  (when (file-exists-p agent-workspace-skill)
    (format "How this crew works (its roles, loops, hand-overs, flows and monitors), and how to write one of \
their files: the agent-workspace skill, %s. Before you file an issue, or route one, read its writing-issues.md, %s."
            agent-workspace-skill
            (expand-file-name "references/writing-issues.md" (file-name-directory agent-workspace-skill)))))

(defun agent-workspace--skill-tools ()
  "Rules to read the skill, and the docs and starters it points to.
Claude Code's syntax: a path from the home folder is ~/PATH, any other
//PATH.  A file that's a link (straight.el's build folder) is read only if
where it leads is allowed too: that folder's as well.  nil without the
skill."
  (when (file-exists-p agent-workspace-skill)
    (let ((folders (delete-dups
                    (mapcar (lambda (skill) (expand-file-name "../../" (file-name-directory skill)))
                            (list agent-workspace-skill (file-truename agent-workspace-skill))))))
      (cl-loop for folder in folders
               for path = (abbreviate-file-name folder)
               append (mapcar (lambda (name)
                                (format "Read(%s%s%s/**)" (if (string-prefix-p "~/" path) "" "/") path name))
                              '("skills" "docs" "starters"))))))

(defun agent-workspace--every-role-tools ()
  "What every role may do without asking, as rules: it all only reads.
The command's flows, a new issue's labels for whoever files one, and the
skill (`agent-workspace--skill-tools')."
  (cons (format "Bash(%s flows:*)" (agent-workspace--shell-quote agent-workspace-command))
        (agent-workspace--skill-tools)))

(defun agent-workspace--session-rules (role)
  "ROLE's rules, filled in, as its sessions hold them: (:tools T :deny D).
Its tools, then what every role may run (`agent-workspace--every-role-tools')."
  (list :tools (append (plist-get role :tools) (agent-workspace--every-role-tools))
        :deny (plist-get role :deny)))

(defun agent-workspace--config (agent)
  "The `agent-shell' config for AGENT's session (see the top of this file)."
  (let* ((kind (or (alist-get (agent-workspace-agent-kind agent) agent-workspace-kinds)
                   (error "No such kind of agent: %s" (agent-workspace-agent-kind agent))))
         (role (agent-workspace-role-filled agent))
         ;; Its model; a Claude Code one (a starter's haiku) only for Claude
         ;; Code: another agent keeps its own default.
         (model (let ((model (agent-workspace-model-of agent)))
                  (unless (and model (not (agent-workspace-kind-claude-code-p (agent-workspace-agent-kind agent)))
                               (agent-workspace--model-p model))
                    model)))
         (mode (agent-workspace-mode-of agent))
         ;; A copy: the maker's own values (a quoted session meta) stay.
         (config (copy-tree (funcall (plist-get kind :config))))
         (environment (agent-workspace--environment agent)))
    (setf (alist-get :buffer-name config) (agent-workspace-buffer-name agent))
    (when model
      (setf (alist-get :default-model-id config) (lambda () model)))
    (when mode
      (setf (alist-get :default-session-mode-id config) (lambda () mode)))
    (when-let* ((servers (plist-get role :mcp-servers)))
      (setf (alist-get :mcp-servers config)
            (append (bound-and-true-p agent-shell-mcp-servers) servers)))
    ;; Its role's rules held by its kind itself, where it can (its :rules:
    ;; Claude Code's options, another's own settings).
    (when-let* ((rules (agent-workspace--kind-get (agent-workspace-agent-kind agent) :rules)))
      (setq config (funcall rules config (agent-workspace--session-rules role))))
    ;; What it's told (`agent-workspace-system-prompt'), worked out now, as
    ;; it starts: after agent-shell's system prompt, for an agent that takes
    ;; one; kept for the first message of one that doesn't
    ;; (`agent-workspace--content-blocks-a').
    (when-let* ((agent-workspace-system-prompt)
                (context (agent-workspace-agent-context)))
      (setf (alist-get :agent-workspace-context config) context
            (alist-get :system-prompt config)
            (string-join (delq nil (list (or (alist-get :system-prompt config)
                                             (bound-and-true-p agent-shell-system-prompt))
                                         context))
                         "\n\n")))
    ;; Its environment added to whatever the kind's client has.
    (agent-workspace--client-with config :environment-variables environment)))

(defun agent-workspace--client-with (config key added &optional after)
  "CONFIG, its client made with ADDED put to its KEY's.
ADDED, a list, goes before what its client has there (AFTER non-nil:
after): KEY :environment-variables (\"NAME=VALUE\"...) or
:command-params.  Its :client-maker wrapped; none, or ADDED nil: CONFIG
as it is.  Return CONFIG."
  (when-let* ((maker (alist-get :client-maker config))
              (added))
    (setf (alist-get :client-maker config)
          (lambda (buffer)
            (let ((client (funcall maker buffer)))
              (when client
                (setf (alist-get key client)
                      (if after
                          (append (alist-get key client) added)
                        (append added (alist-get key client)))))
              client))))
  config)

;; ====== A ROLE'S RULES, ITS KIND'S OWN ======
;; A role's tools and deny, Claude Code's syntax, given to an agent of
;; another kind in its own settings (its :rules in `agent-workspace-kinds'),
;; where it takes them from outside without your config changed: Qwen Code's
;; flags (its syntax Claude Code's), Copilot's flags, OpenCode's config from
;; its environment, Gemini CLI's policy file. What its syntax can't say is
;; left out: the role's rules still answer what it asks
;; (`agent-workspace-session-rules-function'), and a kind with :holds starts
;; a role's agents in its :asking-mode for a deny it can't hold.

(defun agent-workspace--rule-parse (rule)
  "RULE, Tool or Tool(pattern), as (TOOL . PATTERN), PATTERN nil for none.
\"Bash(git push:*)\" is (\"Bash\" . \"git push:*\")."
  (if (string-match "\\`\\([A-Za-z0-9_]+\\)(\\(.*\\))\\'" rule)
      (cons (match-string 1 rule) (match-string 2 rule))
    (cons rule nil)))

(defun agent-workspace--command-stem (pattern)
  "PATTERN, a Bash rule's, without its trailing :* or \" *\".
\"git push:*\" and \"git push *\" are \"git push\", \"git -C * push\" as
it is."
  (replace-regexp-in-string "\\(?::\\*\\| \\*\\)\\'" "" pattern))

(defun agent-workspace--command-prefix (pattern)
  "PATTERN, a Bash rule's, as the command it starts with, or nil.
\"git push:*\" and \"git push *\" are \"git push\", \"make\" is \"make\";
nil for one with a * elsewhere (\"git -C * push\")."
  (let ((prefix (agent-workspace--command-stem pattern)))
    (unless (string-search "*" prefix)
      prefix)))

(defconst agent-workspace--edit-tools '("Edit" "Write" "MultiEdit" "NotebookEdit")
  "Claude Code's tools that edit files.")

(defun agent-workspace--qwen-code-rules (config rules)
  "CONFIG, agent-shell's for a Qwen Code agent, holding RULES itself.
RULES, (:tools RULES :deny RULES), are Qwen Code's syntax too: each
tool --allowed-tools, each denied one --exclude-tools, its flags, on
its command line.  A deny holds in any mode."
  (agent-workspace--client-with
   config :command-params
   (append (mapcan (lambda (rule) (list "--allowed-tools" rule)) (plist-get rules :tools))
           (mapcan (lambda (rule) (list "--exclude-tools" rule)) (plist-get rules :deny)))
   t))

(defun agent-workspace--copilot-rule (rule)
  "RULE, Claude Code's syntax, as Copilot's tool pattern, or nil.
Bash(git push:*) is shell(git push:*), Bash shell; Edit, Write and the
other edits write (with a path, write(PATH), but not a glob); Read read;
mcp__github__get_issue github(get_issue), mcp__github github.  nil for
what Copilot's patterns can't say (a command with a * inside it)."
  (pcase-let ((`(,tool . ,pattern) (agent-workspace--rule-parse rule)))
    (cond
     ((equal tool "Bash")
      (if-let* ((pattern))
          (when-let* ((prefix (agent-workspace--command-prefix pattern)))
            (if (string-match-p "[: ]\\*\\'" pattern)
                (format "shell(%s:*)" prefix)
              (format "shell(%s)" prefix)))
        "shell"))
     ((member tool agent-workspace--edit-tools)
      (cond ((null pattern) "write")
            ((not (string-search "*" pattern)) (format "write(%s)" pattern))))
     ((and (equal tool "Read") (null pattern)) "read")
     ((and (null pattern) (string-match "\\`mcp__\\([^_]+\\(?:_[^_]+\\)*\\)\\(?:__\\(.+\\)\\)?\\'" tool))
      (if (match-string 2 tool)
          (format "%s(%s)" (match-string 1 tool) (match-string 2 tool))
        (match-string 1 tool))))))

(defun agent-workspace--copilot-rules (config rules)
  "CONFIG, agent-shell's for a Copilot agent, holding RULES itself.
RULES, (:tools RULES :deny RULES): each tool --allow-tool, each denied
one --deny-tool, its flags, in its patterns
\(`agent-workspace--copilot-rule'); one it can't say left out.  A deny
holds in any mode, --allow-all too."
  (agent-workspace--client-with
   config :command-params
   (append (mapcan (lambda (rule) (list "--allow-tool" rule))
                   (delq nil (mapcar #'agent-workspace--copilot-rule (plist-get rules :tools))))
           (mapcan (lambda (rule) (list "--deny-tool" rule))
                   (delq nil (mapcar #'agent-workspace--copilot-rule (plist-get rules :deny)))))
   t))

(defun agent-workspace--opencode-permission (deny)
  "DENY, rules in Claude Code's syntax, as OpenCode's permission config.
An alist for its JSON: Bash(git push:*) {\"bash\": {\"git push *\":
\"deny\"}} (a trailing \" *\" also its bare command), Bash all its
commands, Edit and the other edits {\"edit\": \"deny\"}, WebFetch
{\"webfetch\": \"deny\"}.  What it can't say left out (an edit's path).
nil for none."
  (let (commands edit fetch)
    (dolist (rule deny)
      (pcase-let ((`(,tool . ,pattern) (agent-workspace--rule-parse rule)))
        (cond
         ((equal tool "Bash")
          (push (if pattern (replace-regexp-in-string ":\\*\\'" " *" pattern) "*") commands))
         ((and (member tool agent-workspace--edit-tools) (null pattern)) (setq edit t))
         ((and (equal tool "WebFetch") (null pattern)) (setq fetch t)))))
    (delq nil (list (and commands
                         (cons 'bash (mapcar (lambda (command) (cons (intern command) "deny"))
                                             (delete-dups (nreverse commands)))))
                    (and edit '(edit . "deny"))
                    (and fetch '(webfetch . "deny"))))))

(defun agent-workspace--opencode-rules (config rules)
  "CONFIG, agent-shell's for an OpenCode agent, holding RULES' deny itself.
In its config from its environment, OPENCODE_CONFIG_CONTENT (above
yours and the project's): its permission
\(`agent-workspace--opencode-permission').  Its tools aren't given: it
asks nothing in its modes (build allows all)."
  (if-let* ((permission (agent-workspace--opencode-permission (plist-get rules :deny))))
      (agent-workspace--client-with
       config :environment-variables
       (list (concat "OPENCODE_CONFIG_CONTENT=" (json-serialize (list (cons 'permission permission))))))
    config))

(defconst agent-workspace--gemini-cli-tools
  '(("Edit" "replace" "write_file") ("Write" "replace" "write_file")
    ("MultiEdit" "replace" "write_file") ("NotebookEdit" "replace" "write_file")
    ("Read" "read_file" "read_many_files") ("Grep" "grep_search") ("Glob" "glob")
    ("WebFetch" "web_fetch") ("WebSearch" "google_web_search"))
  "Claude Code's tools, each with Gemini CLI's doing what it does.")

(defun agent-workspace--json-text (string)
  "STRING as a JSON string's text between its quotes, a TOML one's too.
A \" is \\\" and a \\ is \\\\: echo \"hi\" is echo \\\"hi\\\"."
  (replace-regexp-in-string "[\"\\\\]" "\\\\\\&" string t))

(defun agent-workspace--toml-value (value)
  "VALUE, a string, a number or a list of strings, as TOML.
\"git push\", 999, [\"replace\", \"write_file\"]."
  (cond ((stringp value) (concat "\"" (agent-workspace--json-text value) "\""))
        ((numberp value) (number-to-string value))
        (t (concat "[" (mapconcat #'agent-workspace--toml-value value ", ") "]"))))

(defun agent-workspace--gemini-cli-regexp (stem)
  "STEM, a Bash rule's command with a * in it, as Gemini CLI's commandRegex.
RE2, matched from the start of the command as its JSON string's text
\(a \" in it is \\\"): each * any of that text, the rest as it is, then
the end of a word, as its commandPrefix.  \"git -C * push\" is
git -C (?:[^\"\\\\]|\\\\.)* push(?:[\\s\"]|\\\\\")."
  (concat (mapconcat (lambda (part)
                       (replace-regexp-in-string "[][\\\\.+*?(){}|^$]" "\\\\\\&" (agent-workspace--json-text part)))
                     (split-string stem "\\*")
                     "(?:[^\"\\\\]|\\\\.)*")
          "(?:[\\s\"]|\\\\\")"))

(defun agent-workspace--gemini-cli-rule (rule)
  "RULE, a deny in Claude Code's syntax, as a Gemini CLI policy rule, or nil.
A TOML [[rule]] denying it: Bash(git push:*) the shell's commands
starting with git push (commandPrefix), Bash(git -C * push) a regular
expression (`agent-workspace--gemini-cli-regexp'), Edit and the other
edits replace and write_file, mcp__github__get_issue github's get_issue,
mcp__github its every tool.  A command is denied as a prefix: Bash(git
push) is git push and what follows it.  Each holds in any mode: a tool
denied without arguments isn't offered to the model.  nil for one it
can't hold so (an edit's path: autoEdit edits without asking its policy)
or say (Task).  Gemini CLI's :holds and its :rules' rules."
  (pcase-let ((`(,tool . ,pattern) (agent-workspace--rule-parse rule)))
    (when-let* ((fields
                 (cond
                  ((equal tool "Bash")
                   (cons '("toolName" . "run_shell_command")
                         (when pattern
                           (if-let* ((prefix (agent-workspace--command-prefix pattern)))
                               `(("commandPrefix" . ,prefix))
                             `(("commandRegex"
                                . ,(agent-workspace--gemini-cli-regexp (agent-workspace--command-stem pattern))))))))
                  (pattern nil)
                  ((assoc tool agent-workspace--gemini-cli-tools)
                   `(("toolName" . ,(cdr (assoc tool agent-workspace--gemini-cli-tools)))))
                  ((string-match "\\`mcp__\\([^_]+\\(?:_[^_]+\\)*\\)\\(?:__\\(.+\\)\\)?\\'" tool)
                   `(("mcpName" . ,(match-string 1 tool)) ("toolName" . ,(or (match-string 2 tool) "*")))))))
      (concat "[[rule]]\n"
              (mapconcat (lambda (field)
                           (format "%s = %s\n" (car field) (agent-workspace--toml-value (cdr field))))
                         (append fields '(("decision" . "deny") ("priority" . 999)))
                         "")))))

(defun agent-workspace--gemini-cli-policy (deny)
  "DENY, rules in Claude Code's syntax, as a Gemini CLI policy file's text.
Its [[rule]]s (`agent-workspace--gemini-cli-rule'), each once; nil if
it can say none."
  (when-let* ((rules (delete-dups (delq nil (mapcar #'agent-workspace--gemini-cli-rule deny)))))
    (concat "# The agent workspace's: its role's deny, written as its session starts.\n\n"
            (string-join rules "\n"))))

(defun agent-workspace--gemini-cli-policy-file (agent)
  "Where AGENT's Gemini CLI policy is written as its session starts.
Its project's .agent-shell/agent-workspace/gemini-cli/NAME.toml, read
by its session for its life."
  (expand-file-name (concat ".agent-shell/agent-workspace/gemini-cli/" (agent-workspace-agent-name agent) ".toml")
                    (agent-workspace-agent-project agent)))

(defun agent-workspace--gemini-cli-rules (config rules)
  "CONFIG, agent-shell's for a Gemini CLI agent, holding RULES' deny itself.
Its policy (`agent-workspace--gemini-cli-policy'), written to the
starting agent's file (`agent-workspace--gemini-cli-policy-file'; none:
a temporary one), --admin-policy FILE on its command line: its policy
engine's highest tier, above yours, held in any mode.  Gemini CLI
ignores it when your system's admin policies folder has one
\(/Library/Application Support/GeminiCli/policies on macOS).  Its tools
aren't given: in a mode that asks, its requests are answered by them."
  (if-let* ((policy (agent-workspace--gemini-cli-policy (plist-get rules :deny))))
      (let ((file (if agent-workspace--starting
                      (agent-workspace--gemini-cli-policy-file agent-workspace--starting)
                    (make-temp-file "agent-workspace-gemini-cli-" nil ".toml"))))
        (make-directory (file-name-directory file) t)
        (let ((coding-system-for-write 'utf-8-unix))
          (write-region policy nil file nil 'silent))
        (agent-workspace--client-with config :command-params (list "--admin-policy" file) t))
    config))

(defun agent-workspace--claude-code-rules (config rules)
  "CONFIG, agent-shell's for a Claude Code agent, holding RULES.
RULES, (:tools RULES :deny RULES) in Claude Code's syntax, go to its
session meta's options (`agent-workspace--claude-options'), with what its
adapter is asked to pass on (`agent-workspace--claude-raw-messages').
Claude Code's :rules (`agent-workspace--claude-code-kind')."
  (setf (alist-get :session-meta config)
        (agent-workspace--claude-raw-messages
         (agent-workspace--claude-options (alist-get :session-meta config) rules)))
  config)

(defun agent-workspace--claude-raw-messages (meta)
  "META, Claude Code's session meta, asking for its background tasks' ends.
Its SDK's task_notification messages, which claude-agent-acp passes on as
they are (emitRawSDKMessages): ACP itself says nothing of a command left
running in the background.  flow-parts.el reads them.  A META that asks for
some already: these too; for all of them (t): as it is."
  (let* ((claude (alist-get 'claudeCode meta))
         (asked (alist-get 'emitRawSDKMessages claude)))
    (unless (eq asked t)
      (setf (alist-get 'emitRawSDKMessages claude)
            (vconcat (and (sequencep asked) asked) '(((type . "system") (subtype . "task_notification"))))
            (alist-get 'claudeCode meta) claude))
    meta))

(defun agent-workspace--claude-options (meta role)
  "META, Claude Code's session meta.

META, Claude Code's session meta, with ROLE's tools in Claude Code's
options (allowedTools, disallowedTools): in place of META's own, but
those of a role that names none, added to them.  Its model goes through
`agent-shell' (:default-model-id), checked by the agent."
  (let* ((claude (alist-get 'claudeCode meta))
         (options (alist-get 'options claude)))
    (when-let* ((tools (plist-get role :tools)))
      (setf (alist-get 'allowedTools options)
            (vconcat (and (equal tools (agent-workspace--every-role-tools)) (alist-get 'allowedTools options))
                     tools)))
    (when-let* ((deny (plist-get role :deny)))
      (setf (alist-get 'disallowedTools options) (vconcat deny)))
    (when options
      (setf (alist-get 'options claude) options
            (alist-get 'claudeCode meta) claude))
    meta))

(defun agent-workspace--environment (agent)
  "AGENT's environment variables (\"NAME=VALUE\"):
its name for Beads (BEADS_ACTOR: who it is in the issues' history, the
assignee of an issue it claims) and for us (AGENT_WORKSPACE_AGENT); the
project's issues (BEADS_DIR: it works in a worktree); the project itself
\(AGENT_WORKSPACE_PROJECT), as its commands may run in a worktree of
another repository."
  (let ((name (agent-workspace-agent-name agent))
        (beads (expand-file-name ".beads" (agent-workspace-agent-project agent))))
    (append (list (concat "BEADS_ACTOR=" name)
                  (concat "AGENT_WORKSPACE_AGENT=" name))
            (when (file-directory-p beads)
              (list (concat "BEADS_DIR=" beads)))
            (list (concat "AGENT_WORKSPACE_PROJECT="
                          (directory-file-name (agent-workspace-agent-project agent)))))))

(defvar agent-workspace-context-functions nil
  "Called with the agent whose session starts:
a paragraph more it's told (its crew and messages: messages.el), or nil.")

(defun agent-workspace-agent-context ()
  "What the agent whose session starts is told, after what every session is:
who it is and how it works (one whose role leads, that it runs the crew
on the user's word; the others, that they don't hand work to each
other, and hold one issue at a time, the one the crew gave them), then
its role's instructions.  nil for any other session."
  (when-let* ((agent agent-workspace--starting))
    (let* ((name (agent-workspace-agent-name agent))
           (project (agent-workspace-agent-project agent))
           (role (agent-workspace-role-filled agent))
           (instructions (plist-get role :instructions)))
      (concat
       (format "You are %s, the %s in a crew of coding agents the user runs at once on \
%s, from Emacs (its agent workspace). Each agent has a name, a role and a colour. %s

You work in your own git worktree, %s: make your changes and commits there, never \
in the project's main checkout (%s), which is the user's. Each piece of work gets a \
branch of its own there, made and named for you as it starts (an issue's after its \
type, id and title: fix/proj-a1b-lexer-escapes). Commit on the branch you're on, and \
never switch, make or rename branches yourself. The user reviews each branch and \
merges it (or the crew's reviewer does). Your bd commands run as %s (BEADS_ACTOR), on \
the project's issues: an issue the user gives you, claim it as yourself.%s Your \
notifications carry your name already."
               name (agent-workspace-agent-role agent)
               (file-name-nondirectory (directory-file-name project))
               (if (plist-get role :leads)
                   (format "You run the crew for the user, on their word: you see it from your \
shell (%s status) and act on it (give an issue to an agent, wake one or \
put it to sleep, turn its loop on or off, message one, pause the whole crew or resume it, \
add an agent or a crew's agents: new, crew) only when they ask you to, in your session or from the crew's room, and you \
answer them. The project's issues are yours to keep as they ask, all of bd (open, \
change, close, reopen, delete); but never hand work to another agent by yourself (an issue given, a message, a wake, a loop, a new \
agent's first prompt, an issue for another role): only when they ask. Never start work by \
yourself."
                           agent-workspace-command)
                 "You work for the user: your work comes from them (in your session, from \
the crew's room, an issue they give you), and you answer them. Don't hand work to other \
agents or wait for them.")
               (directory-file-name (agent-workspace-agent-worktree agent))
               (directory-file-name project)
               name
               ;; A lead takes no issues.
               (if (plist-get role :leads)
                   ""
                 " You hold one issue at a time: the one the crew gave you (your loop, or the \
user with t or give). While you hold it, never claim another yourself (bd update \
--claim, bd ready --claim). When another must come first, say so, in your answer or \
with your hand raised: finish the one you hold or hand it back, and the crew gives you \
the next, in a fresh session, on a branch of its own."))
       (mapconcat (lambda (more) (concat "\n\n" more))
                  (delq nil (mapcar (lambda (function) (funcall function agent))
                                    (append agent-workspace--context-handlers
                                            agent-workspace-context-functions)))
                  "")
       (when (and instructions (not (string-empty-p (string-trim instructions))))
         (concat "\n\n" (string-trim instructions)))))))

;; ====== WHILE IT RUNS ======

(defun agent-workspace--session-process (buffer)
  "The agent's process of the session BUFFER (its ACP client's), or nil."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when-let* ((client (and (boundp 'agent-shell--state)
                               (map-elt agent-shell--state :client))))
        (map-elt client :process)))))

(defun agent-workspace--watch-process (agent buffer)
  "AGENT's process watched, once BUFFER has one:
its end (not stopped by us) sends AGENT home."
  (unless (buffer-local-value 'agent-workspace--watched buffer)
    (when-let* ((process (agent-workspace--session-process buffer)))
      (with-current-buffer buffer
        (setq agent-workspace--watched process))
      (add-function :after (process-sentinel process)
                    (lambda (process _event)
                      (when (and (not (process-live-p process))
                                 (eq (agent-workspace-agent-buffer agent) buffer)
                                 (not (agent-workspace-agent-stopping agent)))
                        (agent-workspace--set-state agent 'home)))))))

(defun agent-workspace--shown-h (window)
  "An agent's session shown in WINDOW: you looked (done becomes at the desk).
Buffer-local in `window-buffer-change-functions'."
  (when-let* ((agent (agent-workspace-buffer-agent (window-buffer window))))
    (agent-workspace-seen agent)))

(declare-function agent-ui-ask-question "agent-ui-ask")
(declare-function agent-ui-get "agent-ui-canvas")

(defun agent-workspace--question-waiting (session canvas id)
  "SESSION's turn ended with question ID waiting on its Agent UI CANVAS:
its agent raises its hand, asking it.  In
`agent-ui-question-waiting-functions'."
  (when-let* ((agent (agent-workspace-buffer-agent session)))
    (when (eq (agent-workspace-agent-buffer agent) session)
      (agent-workspace--raise-hand
       agent (list :kind 'question :canvas canvas :id id
                   :title (or (and (buffer-live-p canvas) (fboundp 'agent-ui-ask-question)
                                   (condition-case nil
                                       (agent-ui-ask-question (agent-ui-get id :canvas canvas))
                                     (error nil)))
                              "a question on its canvas"))))))

(defvar-local agent-workspace--sent nil
  "In an agent's session: the prompts the app sent it (`agent-workspace-send')
not submitted yet.  The room says what you send in a session as yours
\(room.el), not these: it said them already (a message from its compose
line), or they aren't yours (an issue given, a loop's next one, an event).
Those of a queue removed go (`agent-workspace--queue-removed-a'), and those
of a prompt steered, never said submitted
\(`agent-workspace--steer-request-a').")

(defvar agent-workspace--steering nil
  "While `agent-shell' steers an app's prompt: (PROMPT SESSION DECLINED).

While `agent-shell' steers an app's prompt: (PROMPT SESSION DECLINED),
PROMPT the very string the app marked, DECLINED nil or a function called
with no argument if the agent declines it.")

(defun agent-workspace-steerable-p (agent)
  "Non-nil if a prompt can be steered into AGENT's turn now.

Non-nil if a prompt can be steered into AGENT's turn now: it works, in a
turn its session runs (agent-shell's status busy), no permission's
question and no form waiting in it, and its agent says it can steer.  A
turn blocked on a question isn't: a prompt steered there would answer it,
or cancel it with the turn."
  (when-let* ((buffer (agent-workspace-agent-buffer agent))
              ((buffer-live-p buffer))
              ((eq (agent-workspace-agent-state agent) 'working))
              ((fboundp 'agent-shell-prompt-steer))
              ((fboundp 'agent-shell-steering-supported-p)))
    (with-current-buffer buffer
      ;; Busy, not blocked: a turn running, no question waiting in it.
      (and (eq (agent-shell-status) 'busy)
           (agent-shell-steering-supported-p)))))

(cl-defun agent-workspace-send (agent text &key submit no-branch steer)
  "Put TEXT in AGENT's prompt; SUBMIT: send it.
Working, it gets it after its turn (agent-shell's queue); still waking
up, once it's ready.  STEER, with SUBMIT: into the turn it works on
instead (agent-shell's steering), if it can take it now
\(`agent-workspace-steerable-p'); else as without STEER.  STEER a
function: called with no argument if its agent declines the steer, once
that turn is interrupted.  NO-BRANCH: it's no work of its
own (it's told something): the turn it starts makes no branch for it at
rest \(worktree.el).  Sent, it's the app's
\(`agent-workspace--not-sent-by-app'), not yours.  Asleep because its crew
is paused, AGENT is woken for it (pause.el).  Return `sent', `queued',
`steered' or `inserted'."
  (agent-workspace--pause-rouse agent)
  (let ((buffer (agent-workspace--live-or-error agent))
        (steering (and submit steer (agent-workspace-steerable-p agent)))
        (done nil))
    (when (and submit no-branch)
      (agent-workspace-branch-quiet agent text))
    ;; Marked before it's sent: agent-shell says it's submitted as it sends
    ;; it, now or once the turn it waits for ends.
    (when submit
      (with-current-buffer buffer (push text agent-workspace--sent)))
    (unwind-protect
        (prog1
            (cond
             (steering
              ;; Its mark goes once its agent has answered, if nothing took
              ;; it (`agent-workspace--steer-request-a'). Its status checked
              ;; just now: agent-shell asks nothing before steering.
              (with-current-buffer buffer
                (let ((agent-workspace--steering
                       (list text buffer (lambda ()
                                           (when no-branch (agent-workspace--branch-quiet-p agent text))
                                           (when (functionp steer) (funcall steer))))))
                  (agent-shell-prompt-steer text)))
              'steered)
             ((and submit (memq (agent-workspace-agent-state agent) '(working hand))
                   (with-current-buffer buffer (shell-maker-busy)))
              (with-current-buffer buffer
                (agent-shell--prompt-queue-enqueue :prompt text))
              'queued)
             (t
              (agent-shell-insert :text text :submit submit :no-focus t :shell-buffer buffer)
              (if submit 'sent 'inserted)))
          (setq done t))
      ;; Not sent: not waited for.
      (when (and submit (not done) (buffer-live-p buffer))
        (with-current-buffer buffer
          (setq agent-workspace--sent (cl-remove text agent-workspace--sent :test #'eq :count 1)))))))

(defun agent-workspace--part-at (whole part)
  "Where PART is in WHOLE as one of its parts, joined by blank lines.

Where PART is in WHOLE as one of its parts, joined by blank lines (or as
all of it): (START . END), or nil."
  (let ((start 0)
        (found nil))
    (while (and (not found) (setq start (string-search part whole start)))
      (let ((end (+ start (length part))))
        (if (and (or (= start 0) (string-suffix-p "\n\n" (substring whole 0 start)))
                 (or (= end (length whole)) (string-prefix-p "\n\n" (substring whole end))))
            (setq found (cons start end))
          (setq start (1+ start)))))
    found))

(defun agent-workspace--queued ()
  "The prompts waiting in this session's queue (agent-shell's)
for its turn's end: each the very string queued."
  (and (local-variable-p 'agent-shell--state)
       (map-elt agent-shell--state :pending-prompts)))

(defun agent-workspace--not-sent-by-app (buffer prompt)
  "What of PROMPT, just submitted in the session BUFFER.

What of PROMPT, just submitted in the session BUFFER, the app didn't send
it (`agent-workspace-send'): all of it, or what's left once the app's are
taken out, each of their marks taken once (agent-shell sends the prompts
queued during a turn as one, joined by blank lines: one the app queued, and
one you typed meanwhile); nil if it's all the app's. A mark whose prompt
still waits in the queue isn't of PROMPT, whatever its text."
  (let ((left (string-trim prompt)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        ;; The turn it waited for interrupted (or failed), agent-shell keeps
        ;; the queue for a turn after; a message you send meanwhile isn't it.
        (let ((waiting (agent-workspace--queued)))
          (dolist (mark (reverse agent-workspace--sent))
            (when-let* (((not (memq mark waiting)))
                        (text (string-trim mark))
                        ((not (string-empty-p text)))
                        (at (agent-workspace--part-at left text)))
              (let ((before (string-trim-right (substring left 0 (car at))))
                    (after (string-trim-left (substring left (cdr at)))))
                (setq left (concat before (and (not (string-empty-p before)) (not (string-empty-p after)) "\n\n")
                                   after)
                      agent-workspace--sent (cl-remove mark agent-workspace--sent :test #'eq :count 1 :from-end t))))))))
    (unless (string-empty-p left) left)))

;; THE QUEUE DROPPED
;; agent-shell keeps its queue when a turn is interrupted or fails: it asks
;; whether to go on with it (interrupted), or says how to resume or remove it;
;; kept, it goes after the next turn that ends well (or on M-x
;; agent-shell-prompt-queue-resume). Removed (M-x
;; agent-shell-prompt-queue-remove, all of it or one), it's never sent, and
;; nothing says so (no event, no hook): the marks of the app's prompts in it
;; go then, or a message of yours with the same text would be taken for one
;; (not shown in the room).
(defun agent-workspace--sent-drop (buffer prompt)
  "The app's mark of PROMPT (its very string)
in the session BUFFER gone, if it's there: PROMPT was never sent, or
never said submitted."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq agent-workspace--sent (cl-remove prompt agent-workspace--sent :test #'eq :count 1)))))

(defun agent-workspace--queue-removed-a (fn &rest args)
  "Prompts queued in `agent-shell' removed (FN with ARGS):
the marks of the app's among them go (see `agent-workspace--sent').
Around `agent-shell-prompt-queue-remove'."
  (let ((before (delq nil (mapcar (lambda (buffer)
                                    (when (buffer-local-value 'agent-workspace--sent buffer)
                                      (cons buffer (with-current-buffer buffer
                                                     (copy-sequence (agent-workspace--queued))))))
                                  (buffer-list)))))
    (unwind-protect (apply fn args)
      (pcase-dolist (`(,buffer . ,queued) before)
        (when (buffer-live-p buffer)
          (dolist (prompt (seq-difference queued (with-current-buffer buffer (agent-workspace--queued)) #'eq))
            (agent-workspace--sent-drop buffer prompt)))))))


;; A QUEUED PROMPT STEERED INSTEAD
;; agent-shell's override at an empty prompt while the agent works (C-u RET)
;; offers the last queued prompt as a steer instead
;; (`agent-shell-busy-submit-reroute-queue-to-steer'): out of the queue, it's
;; sent into the running turn. Injected, or left to be submitted, it's said
;; submitted (input-submitted takes its mark). Declined, the turn interrupted,
;; it's dropped; started as a turn of its own, it's never said submitted; and
;; nothing says either (no event, no hook). A mark left would take a message
;; of yours with the same text (not shown in the room): an app's prompt
;; steered so loses its mark once the agent has answered the steer (or the
;; request failed), if input-submitted didn't take it then.
;;
;; The app steers its own too (`agent-workspace-send' with :steer): its
;; mark the same; declined, its sender told (an event goes back to its
;; inbox: inbox.el).
(defun agent-workspace--reroute-a (fn &rest args)
  "`agent-shell' steering its last queued prompt instead (FN with ARGS):
an app's, noted for `agent-workspace--steer-request-a'.  Around
`agent-shell-busy-submit-reroute-queue-to-steer' (run in the session)."
  (let ((agent-workspace--steering
         (when-let* ((last (car (last (agent-workspace--queued))))
                     ((memq last agent-workspace--sent)))
           (list last (current-buffer) nil))))
    (apply fn args)))

(defun agent-workspace--steer-request-a (fn &rest args)
  "The steering request of an app's prompt (`agent-workspace--steering'):
once the agent answers it (or it fails), after `agent-shell' has acted on
the answer, the prompt's mark goes if nothing took it.  Not taken (never
said submitted) and not started as a turn of its own: declined, its
DECLINED called.  Around `agent-shell--send-request' (FN with ARGS)."
  (if-let* ((steering agent-workspace--steering)
            ((equal (map-elt (plist-get args :request) :method) "_session/steering")))
      (pcase-let* ((`(,prompt ,session ,declined) steering)
                   (success (plist-get args :on-success))
                   (failure (plist-get args :on-failure))
                   (done (lambda (response)
                           (let ((landed (or (equal (map-elt response 'outcome) "startedNewTurn")
                                             (and (buffer-live-p session)
                                                  (not (memq prompt (buffer-local-value 'agent-workspace--sent
                                                                                        session)))))))
                             (agent-workspace--sent-drop session prompt)
                             (when (and declined (not landed))
                               (funcall declined))))))
        (setq agent-workspace--steering nil)
        ;; The first of a key wins: these over the ones in ARGS.
        (apply fn :on-success (lambda (response)
                                (unwind-protect (when success (funcall success response))
                                  (funcall done response)))
               :on-failure (lambda (error raw)
                             (unwind-protect (when failure (funcall failure error raw))
                               (funcall done nil)))
               args))
    (apply fn args)))


;; ====== STOPPING ======
;; A session's buffer killed: agent-shell shuts its agent down (acp.el: the
;; agent's process group sent SIGTERM, then SIGKILL 5 s later). What it
;; started outside its group (a command in a session of its own) is found
;; first, and killed if it's still there `agent-workspace-exit-timeout' later.

(defun agent-workspace--system-processes ()
  "Every process's pid, or nil when the system doesn't say.
On macOS `list-system-processes' gives nothing now and then, while many
processes start.  Emacs itself runs, so that's no answer: it's asked again
at once, up to 5 times.  nil: what runs isn't known, never that nothing
does."
  (cl-loop repeat 6 thereis (list-system-processes)))

(defun agent-workspace--process-table ()
  "Every process: (PID PPID START STATE).
nil when what runs isn't known (`agent-workspace--system-processes')."
  (delq nil (mapcar (lambda (pid)
                      (when-let* ((attributes (process-attributes pid)))
                        (list pid (alist-get 'ppid attributes) (alist-get 'start attributes)
                              (alist-get 'state attributes))))
                    (agent-workspace--system-processes))))

(defun agent-workspace--process-tree (pid table)
  "PID and its descendants in TABLE (`agent-workspace--process-table'), each.

PID and its descendants in TABLE (`agent-workspace--process-table'), each
\(PID . START)."
  (let ((tree (list pid))
        (more t))
    (while more
      (setq more nil)
      (dolist (entry table)
        (when (and (memq (nth 1 entry) tree) (not (memq (car entry) tree)))
          (push (car entry) tree)
          (setq more t))))
    (delq nil (mapcar (lambda (pid)
                        (when-let* ((entry (assq pid table)))
                          (cons pid (nth 2 entry))))
                      tree))))

(defun agent-workspace--same-start-p (a b)
  "Non-nil if A and B, start times `process-attributes' gave for one pid.

Non-nil if A and B, start times `process-attributes' gave for one pid,
are the same process's: under a second apart.  On Linux Emacs works a
process's start out at each call, as now minus its time since boot (each
rounded to 1/100 s): two reads of one process differ by 10 ms now and
then.  A pid used again starts later than that."
  (and a b (< (abs (float-time (time-subtract a b))) 1.0)))

(defun agent-workspace--alive-p (process)
  "Non-nil if PROCESS, (PID . START), still runs.

Non-nil if PROCESS, (PID . START), still runs (the same one: not a pid
used again, nor a zombie)."
  (when-let* ((attributes (process-attributes (car process))))
    (and (agent-workspace--same-start-p (alist-get 'start attributes) (cdr process))
         (not (member (alist-get 'state attributes) '("Z" "X"))))))

(defun agent-workspace--reap (processes)
  "Kill PROCESSES, each (PID . START), still running."
  (dolist (process processes)
    (when (agent-workspace--alive-p process)
      (condition-case nil (signal-process (car process) 'SIGKILL) (error nil)))))

(defun agent-workspace--stop (agent state &optional table)
  "Stop AGENT's session, if it runs, without asking; AGENT then in STATE.
TABLE: the processes now (`agent-workspace--process-table'), when several
are stopped at once.  Return its processes, (PID . START) each, killed
`agent-workspace-exit-timeout' later if still running."
  (let ((buffer (agent-workspace-agent-buffer agent))
        processes)
    (setf (agent-workspace-agent-stopping agent) t)
    (unwind-protect
        (when (buffer-live-p buffer)
          (when-let* ((process (agent-workspace--session-process buffer))
                      (pid (and (process-live-p process) (process-id process))))
            (setq processes (agent-workspace--process-tree
                             pid (or table (agent-workspace--process-table)))))
          (let ((kill-buffer-query-functions nil))
            (kill-buffer buffer))
          (when processes
            (run-at-time agent-workspace-exit-timeout nil #'agent-workspace--reap processes)))
      (setf (agent-workspace-agent-stopping agent) nil
            (agent-workspace-agent-buffer agent) nil))
    (agent-workspace--set-state agent state)
    processes))

(defun agent-workspace--quit-h ()
  "Emacs quits:
every crew closed, their processes given a second to exit, then killed.
In `kill-emacs-hook'."
  (let ((processes (agent-workspace-close-all))
        (deadline (+ (float-time) 1.0)))
    (while (and (seq-some #'agent-workspace--alive-p processes)
                (< (float-time) deadline))
      (sleep-for 0.05))
    (agent-workspace--reap processes)))


(defun agent-workspace--no-question-a (fn &rest args)
  "`agent-shell' asking, as Emacs quits, about queued prompts (FN with ARGS):
not the crews' (their sessions end with Emacs, asking nothing)."
  (let (held)
    (dolist (buffer (buffer-list))
      (when-let* ((agent (agent-workspace-buffer-agent buffer))
                  ((boundp 'agent-shell--state))
                  (state (buffer-local-value 'agent-shell--state buffer))
                  (prompts (map-elt state :pending-prompts)))
        (push (cons state prompts) held)
        (map-put! state :pending-prompts nil)))
    (unwind-protect (apply fn args)
      (dolist (entry held)
        (map-put! (car entry) :pending-prompts (cdr entry))))))


(provide 'agent-workspace-session)

;;; agent-workspace-session.el ends here
