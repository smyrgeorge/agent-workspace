;;; stand-in.el --- A stand-in coding agent for Agent workspace's tests  -*- lexical-binding: t; -*-
;;; Commentary:

;; A stand-in coding agent, for Agent workspace's tests and screenshots
;; (scripts/media/): it speaks ACP (JSON-RPC, a
;; message a line, on stdin and stdout), as claude-agent-acp does, so
;; agent-shell runs a real session with it, offline, at no cost. Run by a
;; batch Emacs (agent-shell's mock agent kind runs it):
;;
;;   emacs --batch -Q -l tests/stand-in.el -f mock-acp-main
;;
;; What a prompt says decides what it does:
;;   "Release"     (at its start) runs the tests (failed, 3 s), then the build
;;                 (3 s), says one test fails, ends its turn
;;   "permission"  asks to run a tool (a permission request), runs it once
;;                 answered, ends its turn
;;   "Look into"   (at its start) the same: asks to run npm install
;;   "question permission"  (at its start) asks a question as a permission
;;                 request, as Qwen Code's ask_user_question does (its
;;                 tool call's input the questions; Submit, Cancel), answered
;;                 (the answers in the response's answers), ends its turn;
;;                 "question permission two": two questions
;;   "ask"         (at its start) asks a question in its session, as Claude
;;                 Code's AskUserQuestion does through claude-agent-acp (its
;;                 tool call, then a form: one select, Restore or Rebuild, and
;;                 its free answer); answered, says what it got
;;                 ("answered: {...}"), ends its turn; "ask two": two questions,
;;                 the second a multi-select, its first option recommended
;;   "Work on ID: close..."  (an issue whose title starts with close, as a
;;                 loop gives one) closes ID with bd (as its BEADS_ACTOR, in
;;                 its BEADS_DIR), says so, ends its turn
;;   "Work on ID: fail..."  fails the prompt (an error)
;;   "Work on"     (at its start, else) says it's on it, then works until it's
;;                 cancelled (session/cancel); with a src/lexer.el where it
;;                 runs (the example's), reads it and starts editing it first
;;   "hold"        says so, then works until it's cancelled
;;   "background"  (at its start) says it runs a command in the background,
;;                 ends its turn; 2.5 seconds later, woken by it as Claude
;;                 Code is (a task notification), works with no prompt: a
;;                 tool call for a second, its answer, its model's result (a
;;                 usage update naming its origin), as claude-agent-acp sends
;;   "command FILE"  (at its start) starts a command it doesn't wait for (a
;;                 shell running one, its child, while FILE is there), ends
;;                 its turn
;;   "sub-agent"   (at its start) starts a sub-agent (its Task tool call),
;;                 ends its turn; 2.5 seconds later the sub-agent works, its
;;                 tool call's updates naming it as claude-agent-acp does
;;                 (_meta's claudeCode.parentToolUseId), its step a second
;;                 long, then a second later its Task tool call completes
;;   "slow"        says so, works a second and a half, ends its turn
;;   "until FILE"  (at its start) says so, works until FILE is there (a
;;                 minute at most), ends its turn: a turn a test ends, however
;;                 slow the machine
;;   "read FILE"   reads FILE (a tool call of kind read, at its line 3), ends
;;   "edit FILE"   edits FILE (a tool call of kind edit; agent-shell writes it,
;;                 fs/write_text_file), ends its turn
;;   "child"       starts a child process (sleep 300, in a process group of its
;;                 own) and holds, saying its pid
;;   "orphan"      starts a command it doesn't wait for (sleep 300, in a process
;;                 group of its own), which outlives it, and holds, saying its pid
;;   "fail"        fails the prompt (an error)
;;   "exit"        exits, as an agent that crashed
;;   else          answers "ok: PROMPT" and ends its turn
;; A prompt steered into its turn (_session/steering) is injected, or declined
;; when it says "decline"; injected into a turn it holds, answered there
;; ("steered: PROMPT"), as an agent does, the turn still held.
;;
;; With MOCK_ACP_LOG set, every message it gets is appended to that file (a
;; JSON object a line: its agent, cwd, method, params), its environment, the
;; arguments after its own and the commit its folder is at (what an agent
;; reads its instructions from) when it starts, and the branch its folder is
;; on as each prompt comes, for the tests to read.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'subr-x)

(defvar mock-acp--holding nil "The id of the prompt being held (until cancelled).")
(defvar mock-acp--asking nil "Our permission request's id and the prompt's: (OURS . PROMPT).")
(defvar mock-acp--next-id 1000 "The next id of a request of ours.")
(defvar mock-acp--writing nil "Our file write request's id and the prompt's: (OURS . PROMPT).")
(defvar mock-acp--eliciting nil "Our question's (a form's) request id and the prompt's: (OURS . PROMPT).")

(defun mock-acp--questions (count)
  "COUNT questions, as AskUserQuestion's input: (QUESTION...), each a plist."
  (butlast (list '(:question "Restore or rebuild?" :header "Next" :multiSelect :false
                   :options [(:label "Restore" :description "From the backup")
                             (:label "Rebuild" :description "From scratch")])
                 '(:question "Which branches?" :header "Branches" :multiSelect t
                   :options [(:label "main (Recommended)") (:label "next")]))
           (- 2 count)))

(defun mock-acp--ask (session id count)
  "Ask COUNT questions in SESSION, prompt ID's turn waiting on the answer:
as claude-agent-acp does, the tool call first (its input the questions),
then a form, each question a select (question_N: its options' labels; a
multi-select's, an array of them) and its free answer (question_N_custom),
none required."
  (let ((questions (mock-acp--questions count))
        (ours (cl-incf mock-acp--next-id))
        (properties nil))
    (mock-acp--update session `(:sessionUpdate "tool_call" :toolCallId "q1" :title "AskUserQuestion"
                                :kind "other" :status "pending"
                                :rawInput (:questions ,(vconcat questions))))
    (cl-loop for question in questions for index from 0
             do (setq properties
                      (append properties
                              (list (intern (format ":question_%d" index))
                                    (let ((options (vconcat (mapcar (lambda (option)
                                                                      `(:const ,(plist-get option :label)
                                                                        :title ,(plist-get option :label)))
                                                                    (plist-get question :options)))))
                                      `(:title ,(plist-get question :header)
                                        ,@(when (> count 1) (list :description (plist-get question :question)))
                                        ,@(if (eq (plist-get question :multiSelect) t)
                                              (list :type "array" :items (list :anyOf options))
                                            (list :type "string" :oneOf options))))
                                    (intern (format ":question_%d_custom" index))
                                    '(:type "string" :title "Other"
                                      :description "Type your own answer, or add a note to the option you chose above (optional).")))))
    (setq mock-acp--eliciting (cons ours id))
    (mock-acp--send
     `(:jsonrpc "2.0" :id ,ours :method "elicitation/create"
       :params (:sessionId ,session :mode "form" :toolCallId "q1"
                :message ,(if (= count 1) (plist-get (car questions) :question)
                            "Please answer the following questions.")
                :requestedSchema (:type "object" :properties ,properties))))))

(defun mock-acp--send (object)
  "Write OBJECT as a JSON line."
  (princ (concat (json-serialize object) "\n")))

(defun mock-acp--log (object)
  "Append OBJECT to MOCK_ACP_LOG, if set. No lock file: the crew's stand-ins
log to the same file at once, and a lock conflict can't be resolved in
batch (the stand-in would exit)."
  (when-let* ((file (getenv "MOCK_ACP_LOG")))
    (let ((create-lockfiles nil))
      (write-region (concat (json-serialize
                           `(:agent ,(or (getenv "AGENT_WORKSPACE_AGENT") :null)
                             :cwd ,(expand-file-name default-directory)
                             ,@object))
                          "\n")
                  nil file t 'silent))))

(defun mock-acp--result (id result)
  (mock-acp--send `(:jsonrpc "2.0" :id ,id :result ,result)))

(defun mock-acp--update (session update)
  (mock-acp--send `(:jsonrpc "2.0" :method "session/update"
                    :params (:sessionId ,session :update ,update))))

(defun mock-acp--say (session text)
  (mock-acp--update session `(:sessionUpdate "agent_message_chunk"
                              :content (:type "text" :text ,text))))

(defun mock-acp--prompt-text (params)
  "The text of a prompt's PARAMS."
  (mapconcat (lambda (block) (or (gethash "text" block) "")) (gethash "prompt" params) ""))

(defun mock-acp--prompt (id params)
  "Prompt ID with PARAMS: do what it says (see above)."
  (let ((session (gethash "sessionId" params))
        (text (mock-acp--prompt-text params)))
    (when (getenv "MOCK_ACP_LOG")
      (mock-acp--log `(:branch ,(or (car (process-lines-ignore-status "git" "branch" "--show-current")) :null))))
    (cond
     ((string-match-p "\\`Release" text)
      ;; A release: the tests run (one fails), the build, as long as a
      ;; canvas takes to show them.
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "v1" :title "make test"
                                  :kind "execute" :status "in_progress"))
      (sleep-for 3)
      (mock-acp--update session '(:sessionUpdate "tool_call_update" :toolCallId "v1" :status "failed"))
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "v2" :title "make build"
                                  :kind "execute" :status "in_progress"))
      (sleep-for 3)
      (mock-acp--update session '(:sessionUpdate "tool_call_update" :toolCallId "v2" :status "completed"))
      (mock-acp--say session "The build is done, but `checker` fails: its test still expects the old error message. I haven't published v2.4; the steps, the tests and the build are under us, and I've asked you there how to go on.")
      (mock-acp--result id '(:stopReason "end_turn")))
     ((string-match "\\`read \\(.+\\)" text)
      (let ((file (expand-file-name (string-trim (match-string 1 text)))))
        (mock-acp--update session `(:sessionUpdate "tool_call" :toolCallId "r1" :title ,(concat "Read " file)
                                    :kind "read" :status "completed"
                                    :locations [(:path ,file :line 3)]))
        (mock-acp--say session (format "read %s" file))
        (mock-acp--result id '(:stopReason "end_turn"))))
     ((string-match "\\`edit \\(.+\\)" text)
      (let ((file (expand-file-name (string-trim (match-string 1 text))))
            (ours (cl-incf mock-acp--next-id)))
        (mock-acp--update session `(:sessionUpdate "tool_call" :toolCallId "e1" :title ,(concat "Edit " file)
                                    :kind "edit" :status "in_progress"
                                    :locations [(:path ,file :line 1)]))
        (setq mock-acp--writing (cons ours id))
        (mock-acp--send `(:jsonrpc "2.0" :id ,ours :method "fs/write_text_file"
                          :params (:sessionId ,session :path ,file :content "edited by the stand-in\n")))))
     ((string-match "\\`Work on \\([^ :]+\\): close" text)
      (let* ((issue (match-string 1 text))
             (status (call-process "bd" nil nil nil "close" issue)))
        (mock-acp--log `(:closed ,issue :status ,status))
        (mock-acp--say session (if (eql status 0) (format "closed %s" issue) (format "couldn't close %s" issue)))
        (mock-acp--result id '(:stopReason "end_turn"))))
     ((string-match-p "\\`Work on [^ :]+: fail" text)
      (mock-acp--send `(:jsonrpc "2.0" :id ,id :error (:code -32603 :message "mock failure"))))
     ((string-match-p "\\`Work on" text)
      ;; In the example's project: reads the lexer, starts editing it.  Its
      ;; titles name the file as the project has it: the screenshots show
      ;; them, and its folder is a temp one.
      (when (file-exists-p "src/lexer.el")
        (let ((file (expand-file-name "src/lexer.el")))
          (mock-acp--update session `(:sessionUpdate "tool_call" :toolCallId "w1" :title "Read src/lexer.el"
                                      :kind "read" :status "completed" :locations [(:path ,file :line 1)]))
          (mock-acp--update session `(:sessionUpdate "tool_call" :toolCallId "w2" :title "Edit src/lexer.el"
                                      :kind "edit" :status "in_progress" :locations [(:path ,file :line 12)]))))
      (mock-acp--say session "On it: reading the code first, then the tests.")
      (setq mock-acp--holding id))
     ((string-match-p "\\`ask two" text) (mock-acp--ask session id 2))
     ((string-match-p "\\`ask" text) (mock-acp--ask session id 1))
     ((string-match-p "\\`question permission" text)
      (let* ((ours (cl-incf mock-acp--next-id))
             (two (string-match-p "\\`question permission two" text))
             (tool-call `(:toolCallId "t1" :title ,(if two "Restore or rebuild? Which branches?" "Restore or rebuild?")
                          :kind "other" :status "pending"
                          :rawInput (:questions ,(vconcat (mock-acp--questions (if two 2 1)))))))
        (mock-acp--update session (append '(:sessionUpdate "tool_call") tool-call))
        (setq mock-acp--asking (cons ours id))
        (mock-acp--send
         `(:jsonrpc "2.0" :id ,ours :method "session/request_permission"
           :params (:sessionId ,session :toolCall ,tool-call
                    :options [(:optionId "proceed_once" :name "Submit" :kind "allow_once")
                              (:optionId "cancel" :name "Cancel" :kind "reject_once")])))))
     ((or (string-match-p "permission" text) (string-match-p "\\`Look into" text))
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "t1"
                                  :title "npm install" :kind "execute" :status "pending"))
      (let ((ours (cl-incf mock-acp--next-id)))
        (setq mock-acp--asking (cons ours id))
        (mock-acp--send
         `(:jsonrpc "2.0" :id ,ours :method "session/request_permission"
           :params (:sessionId ,session
                    :toolCall (:toolCallId "t1" :title "npm install" :kind "execute" :status "pending")
                    :options [(:optionId "allow" :name "Allow" :kind "allow_once")
                              (:optionId "reject" :name "Reject" :kind "reject_once")])))))
     ((string-match-p "\\`background" text)
      (mock-acp--say session "running the suite in the background")
      (mock-acp--result id '(:stopReason "end_turn"))
      ;; Woken by its task, out of any turn. What it wrote sent first (a
      ;; batch Emacs's stdout to a pipe is written out when it reads).
      (send-string-to-terminal "")
      (sleep-for 2.5)
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "b1" :title "git log -1"
                                  :kind "execute" :status "in_progress"))
      (send-string-to-terminal "")
      (sleep-for 1)
      (mock-acp--update session '(:sessionUpdate "tool_call_update" :toolCallId "b1" :status "completed"))
      (mock-acp--say session "the suite passed")
      (mock-acp--update session '(:sessionUpdate "usage_update" :used 1000 :size 200000
                                  :cost (:amount 0.01 :currency "USD")
                                  :_meta (:_claude/origin (:kind "task-notification")))))
     ((string-match "\\`command \\(.+\\)" text)
      (let ((file (expand-file-name (string-trim (match-string 1 text)))))
        (make-process :name "command" :connection-type 'pipe :noquery t
                      :command (list "sh" "-c" (format "while [ -e %s ]; do sleep 0.1; done"
                                                       (shell-quote-argument file))))
        (mock-acp--say session "running it in the background")
        (mock-acp--result id '(:stopReason "end_turn"))))
     ((string-match-p "\\`sub-agent" text)
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "task1" :title "Task"
                                  :kind "think" :status "in_progress"))
      (mock-acp--say session "a sub-agent is on it")
      (mock-acp--result id '(:stopReason "end_turn"))
      (send-string-to-terminal "")
      (sleep-for 2.5)
      (mock-acp--update session '(:sessionUpdate "tool_call" :toolCallId "s1" :title "Read README"
                                  :kind "read" :status "in_progress"
                                  :_meta (:claudeCode (:parentToolUseId "task1"))))
      (send-string-to-terminal "")
      (sleep-for 1)
      (mock-acp--update session '(:sessionUpdate "tool_call_update" :toolCallId "s1" :status "completed"
                                  :_meta (:claudeCode (:parentToolUseId "task1"))))
      (send-string-to-terminal "")
      (sleep-for 1)
      (mock-acp--update session '(:sessionUpdate "tool_call_update" :toolCallId "task1" :status "completed")))
     ((string-match "\\`until \\(.+\\)" text)
      (let ((file (expand-file-name (string-trim (match-string 1 text))))
            (end (+ (float-time) 60)))
        (mock-acp--say session "working until told")
        (while (and (not (file-exists-p file)) (< (float-time) end))
          (sleep-for 0.05))
        (mock-acp--result id '(:stopReason "end_turn"))))
     ((string-match-p "slow" text)
      (mock-acp--say session "slowly")
      (sleep-for 1.5)
      (mock-acp--result id '(:stopReason "end_turn")))
     ((string-match-p "hold" text)
      (mock-acp--say session "holding")
      (setq mock-acp--holding id))
     ((string-match-p "orphan" text)
      ;; Not a process of its own (Emacs exiting kills those): call-process
      ;; with 0, its child all the same, outliving it, out of its group.
      (let ((file (make-temp-file "mock-acp-orphan-"))
            (end (+ (float-time) 5))
            pid)
        (call-process "perl" nil 0 nil "-e"
                      "setpgrp(0,0); open(my $f, '>', $ARGV[0]); print $f $$; close $f; exec q(sleep), 300"
                      file)
        (while (and (not pid) (< (float-time) end))
          (sleep-for 0.02)
          (setq pid (with-temp-buffer
                      (insert-file-contents file)
                      (and (> (buffer-size) 0) (string-to-number (buffer-string))))))
        (delete-file file)
        (mock-acp--log `(:orphan ,(or pid :null)))
        (mock-acp--say session (format "orphan %s" pid)))
      (setq mock-acp--holding id))
     ((string-match-p "child" text)
      ;; A child of its own, in a process group of its own (as a command
      ;; run in a session of its own): the agent's group signalled, it stays.
      (let ((pid (process-id (make-process :name "child" :connection-type 'pipe :noquery t
                                           :command '("perl" "-e" "setpgrp(0,0); exec q(sleep), 300")))))
        (mock-acp--log `(:child ,pid))
        (mock-acp--say session (format "child %s" pid)))
      (setq mock-acp--holding id))
     ((string-match-p "fail" text)
      (mock-acp--send `(:jsonrpc "2.0" :id ,id :error (:code -32603 :message "mock failure"))))
     ((string-match-p "exit" text)
      (kill-emacs 3))
     (t
      (mock-acp--say session (format "ok: %s" text))
      (mock-acp--result id '(:stopReason "end_turn"))))))

(defun mock-acp--config-options (effort)
  "Claude Code's config options as claude-agent-acp lists them (its effort
only), EFFORT its effort now."
  (vector (list :id "effort" :name "Effort" :category "thought_level" :type "select" :currentValue effort
                :options (vconcat (mapcar (lambda (level) (list :value level :name (capitalize level)))
                                          '("default" "low" "medium" "high" "xhigh" "max"))))))

(defun mock-acp--handle (message)
  "Handle MESSAGE, a JSON-RPC object (a hash table)."
  (let ((id (gethash "id" message))
        (method (gethash "method" message))
        (params (gethash "params" message)))
    ;; A response to its own request (a permission's): what was answered.
    (mock-acp--log `(:method ,(or method :null) :params ,(or params :null)
                     ,@(when-let* ((result (and (null method) (gethash "result" message)))) (list :result result))))
    (pcase method
      ("initialize"
       ;; A system prompt from Emacs taken, as claude-agent-acp does, unless
       ;; MOCK_ACP_NO_SYSTEM_PROMPT says not (an agent that takes none).
       (mock-acp--result id `(:protocolVersion 1
                              :agentCapabilities (:loadSession :false
                                                  :promptCapabilities (:image :false :embeddedContext :false)
                                                  ,@(unless (getenv "MOCK_ACP_NO_SYSTEM_PROMPT")
                                                      '(:sessionCapabilities (:systemPrompt (:mode "append")))))
                              :authMethods [])))
      ("session/new"
       ;; Claude Code's modes and models, as claude-agent-acp lists them.
       (mock-acp--result id `(:sessionId "mock-session"
                              :modes (:currentModeId "default"
                                      :availableModes [(:id "default" :name "Default")
                                                       (:id "acceptEdits" :name "Accept Edits")
                                                       (:id "plan" :name "Plan Mode")
                                                       (:id "auto" :name "Auto")
                                                       (:id "dontAsk" :name "Don't Ask")
                                                       (:id "bypassPermissions" :name "Bypass Permissions")])
                              :models (:currentModelId "default"
                                       :availableModels [(:modelId "default" :name "Default")
                                                         (:modelId "opus" :name "Opus")
                                                         (:modelId "sonnet" :name "Sonnet")
                                                         (:modelId "haiku" :name "Haiku")])
                              ;; Its effort, as claude-agent-acp offers it.
                              :configOptions ,(mock-acp--config-options "default"))))
      ("session/set_mode" (mock-acp--result id '()))
      ("session/set_model" (mock-acp--result id '()))
      ("session/set_config_option"
       (mock-acp--result id (list :configOptions (mock-acp--config-options (gethash "value" params)))))
      ("session/prompt" (mock-acp--prompt id params))
      ("_session/steering"
       ;; A prompt steered into the running turn (agent-shell sends one only
       ;; to an agent saying it can: a test says so for it): declined when it
       ;; says "decline", else injected, and answered in a turn it holds
       ;; (after its result: agent-shell starts the steer's text then).
       (let* ((text (mock-acp--prompt-text params))
              (declined (string-match-p "decline" text)))
         (mock-acp--result id (list :outcome (if declined "failed" "injected")))
         (when (and mock-acp--holding (not declined))
           (mock-acp--say (gethash "sessionId" params) (concat "steered: " text)))))
      ("session/cancel"
       (when mock-acp--asking
         (setq mock-acp--holding (cdr mock-acp--asking)
               mock-acp--asking nil))
       (when mock-acp--holding
         (mock-acp--result mock-acp--holding '(:stopReason "cancelled"))
         (setq mock-acp--holding nil)))
      ('nil
       ;; A response to our file write: the edit done, the turn ends.
       (when (and mock-acp--writing (equal id (car mock-acp--writing)))
         (let ((prompt (cdr mock-acp--writing)))
           (setq mock-acp--writing nil)
           (mock-acp--update "mock-session" '(:sessionUpdate "tool_call_update" :toolCallId "e1"
                                              :status "completed"))
           (mock-acp--result prompt '(:stopReason "end_turn"))))
       ;; A response to our question: what it got said, the turn ends
       ;; (cancelled: interrupted).
       (when (and mock-acp--eliciting (equal id (car mock-acp--eliciting)))
         (let ((prompt (cdr mock-acp--eliciting))
               (result (gethash "result" message)))
           (setq mock-acp--eliciting nil)
           (mock-acp--update "mock-session" '(:sessionUpdate "tool_call_update" :toolCallId "q1"
                                              :status "completed"))
           (mock-acp--say "mock-session" (format "answered: %s" (json-serialize result)))
           (mock-acp--result prompt (list :stopReason (if (equal (gethash "action" result) "cancel")
                                                          "cancelled"
                                                        "end_turn")))))
       ;; A response to our permission request: the tool runs, the turn ends.
       (when (and mock-acp--asking (equal id (car mock-acp--asking)))
         (let ((prompt (cdr mock-acp--asking)))
           (setq mock-acp--asking nil)
           (mock-acp--update "mock-session" '(:sessionUpdate "tool_call_update" :toolCallId "t1"
                                              :status "completed"))
           (mock-acp--say "mock-session" "ran it")
           (mock-acp--result prompt '(:stopReason "end_turn")))))
      (_
       (when id
         (mock-acp--send `(:jsonrpc "2.0" :id ,id
                           :error (:code -32601 :message ,(format "no method %s" method)))))))))

(defun mock-acp-main ()
  "Serve ACP on stdin and stdout until stdin closes."
  (when (getenv "MOCK_ACP_LOG")
    (mock-acp--log `(:start (:BEADS_ACTOR ,(or (getenv "BEADS_ACTOR") :null)
                             :BEADS_DIR ,(or (getenv "BEADS_DIR") :null)
                             :OPENCODE_CONFIG_CONTENT ,(or (getenv "OPENCODE_CONFIG_CONTENT") :null)
                             :args ,(vconcat command-line-args-left)
                             :commit ,(or (car (process-lines-ignore-status "git" "rev-parse" "HEAD")) :null)
                             :pid ,(emacs-pid)))))
  (while t
    (let ((line (condition-case nil
                    (read-from-minibuffer "")
                  (error (kill-emacs 0)))))
      (unless (string-empty-p (string-trim line))
        (mock-acp--handle (json-parse-string line :null-object nil :false-object nil))))))

(provide 'stand-in)

;;; stand-in.el ends here
