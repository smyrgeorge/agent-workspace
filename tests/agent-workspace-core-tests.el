;;; agent-workspace-core-tests.el --- Tests for Agent workspace: core  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace.el and its core (agent-workspace-core.el):
;; agents' names and colours, the crews, the states and their words, how
;; agent-shell's events move them; what a session is configured with
;; (session.el's config, environment, what the agent is told). No agent starts
;; here: test-agent-workspace-session.el runs real sessions.

;;; Code:

(require 'agent-workspace-test-helper)

;; What Claude is told of a project's issues: not this config's.

;; ====== HELPERS ======

(defun agent-workspace-test-core--agent (&rest args)
  "An agent record (not in a crew, no session): ARGS its slots."
  (apply #'agent-workspace--make-agent
         (append args (list :name (or (plist-get args :name) "ada")
                            :role (or (plist-get args :role) "builder")
                            :colour "blue" :project "/tmp/project/"
                            :worktree "/tmp/project/.agent-shell/worktrees/ada/"
                            :branch "agent/ada"))))

(defun agent-workspace-test-core--emit (agent event &optional data)
  "AGENT gets agent-shell's EVENT with DATA (an alist)."
  (agent-workspace--event agent (append (list (cons :event event))
                                        (when data (list (cons :data data))))))

(defmacro agent-workspace-test-core--with-crew (project agents &rest body)
  "BODY with PROJECT's crew AGENTS (records), the crews put back after."
  (declare (indent 2))
  `(let ((agent-workspace--crews (make-hash-table :test #'equal)))
     (puthash (agent-workspace--root ,project) ,agents agent-workspace--crews)
     ,@body))

;; ====== LOADING ======

(ert-deftest agent-workspace/wired-in ()
  "`agent-workspace-mode' on: what an agent is told goes first in its first
message, for an agent that takes no system prompt; a question on its
canvas raises its hand; quitting Emacs closes the crews.  Off: none of it."
  (should agent-workspace-mode)
  (should (advice-member-p #'agent-workspace--new-session-a 'agent-shell--initiate-new-session))
  (should (advice-member-p #'agent-workspace--content-blocks-a 'agent-shell--prompt-content-blocks))
  (should (memq #'agent-workspace--question-waiting agent-ui-question-waiting-functions))
  (should (memq #'agent-workspace--display-canvas-h agent-ui-display-functions))
  (should (memq #'agent-workspace--kill-emacs-h kill-emacs-hook))
  (should (member agent-workspace--display-rule display-buffer-alist))
  (unwind-protect
      (progn
        (agent-workspace-mode -1)
        (should-not (advice-member-p #'agent-workspace--new-session-a 'agent-shell--initiate-new-session))
        (should-not (advice-member-p #'agent-workspace--content-blocks-a 'agent-shell--prompt-content-blocks))
        (should-not (memq #'agent-workspace--question-waiting agent-ui-question-waiting-functions))
        (should-not (memq #'agent-workspace--display-canvas-h agent-ui-display-functions))
        (should-not (memq #'agent-workspace--kill-emacs-h kill-emacs-hook))
        (should-not (member agent-workspace--display-rule display-buffer-alist)))
    (agent-workspace-mode 1)))

(ert-deftest agent-workspace/canvases-taken-beside-another-package-s ()
  "Another package wrapping Agent UI's display function (as agent-workflow
did), it and the stage's file loaded again (a library reloaded): a canvas
of no crew's agent opens, once.  The stage wrapped it too, as its file
loaded: each wrapped the other's, and no canvas opened (Lisp nesting
exceeds `max-lisp-eval-depth')."
  (let* ((opened nil)
         (canvas (generate-new-buffer " a canvas of no crew's"))
         (agent-ui-display-function (lambda (canvas) (push canvas opened)))
         (before nil)
         (theirs (lambda (canvas) (funcall before canvas)))
         (take (lambda ()
                 (unless (eq agent-ui-display-function theirs)
                   (setq before agent-ui-display-function
                         agent-ui-display-function theirs)))))
    (unwind-protect
        (progn
          (funcall take)
          (load "agent-workspace-app-stage" nil t)
          (funcall take)
          (load "agent-workspace-app-stage" nil t)
          (agent-ui-display canvas)
          (should (equal opened (list canvas))))
      (kill-buffer canvas))))

(ert-deftest agent-workspace/told-first-in-its-first-message ()
  "A new session whose agent takes no system prompt, a crew's agent's (what
it's told in its config): that first in its first message, once; one that
takes a system prompt, or any other session: its messages as they are."
  (with-temp-buffer
    (setq-local agent-shell--state '((:supports-system-prompt . nil)
                                     (:agent-config . ((:agent-workspace-context . "You are ada.")))))
    (agent-workspace--new-session-a :shell-buffer (current-buffer))
    (let ((first (agent-workspace--content-blocks-a (vector '((type . "text") (text . "Hi"))))))
      (should (= (length first) 2))
      (should (string-match-p "<system-prompt>\nYou are ada.\n</system-prompt>" (alist-get 'text (aref first 0))))
      (should (equal (aref first 1) '((type . "text") (text . "Hi")))))
    (should (equal (agent-workspace--content-blocks-a (vector '((type . "text") (text . "Again"))))
                   (vector '((type . "text") (text . "Again")))))
    ;; One that takes a system prompt: told there.
    (setq-local agent-shell--state '((:supports-system-prompt . t)
                                     (:agent-config . ((:agent-workspace-context . "You are ada.")))))
    (agent-workspace--new-session-a :shell-buffer (current-buffer))
    (should-not agent-workspace--context-pending)
    ;; Any other session: nothing kept to tell.
    (setq-local agent-shell--state '((:supports-system-prompt . nil) (:agent-config . ((:buffer-name . "x")))))
    (agent-workspace--new-session-a :shell-buffer (current-buffer))
    (should-not agent-workspace--context-pending)))

;; ====== NAMES AND COLOURS ======

(ert-deftest agent-workspace/names ()
  "A name: a lowercase letter, then lowercase letters, digits or -, at most
20."
  (dolist (name '("ada" "builder-3" "a" "x2" "abcdefghijabcdefghij"))
    (should (agent-workspace-name-valid-p name)))
  (dolist (name '("" "3ada" "-ada" "Ada" "x_y" "ada lovelace" "ada/b" "abcdefghijabcdefghijk" "ádá" nil "a.b"))
    (should-not (agent-workspace-name-valid-p name))))

(ert-deftest agent-workspace/a-name-taken ()
  "A name taken in the crew is refused, but the agent's own; one not valid
too."
  (let ((ada (agent-workspace-test-core--agent :name "ada")))
    (agent-workspace-test-core--with-crew "/tmp/project/" (list ada)
      (should (string-match-p "There.s an agent named ada already"
                              (cadr (should-error (agent-workspace--check-name "ada" "/tmp/project/")
                                                  :type 'user-error))))
      (should-error (agent-workspace--check-name "no good" "/tmp/project/") :type 'user-error)
      (should-error (agent-workspace--check-name "Ada" "/tmp/project/") :type 'user-error)
      (should-not (agent-workspace--check-name "grace" "/tmp/project/"))
      (should-not (agent-workspace--check-name "ada" "/tmp/project/" ada)))))

(ert-deftest agent-workspace/its-kind-follows-its-role ()
  "An agent's kind its role's unless one was given it: its role changed (or
its role file's kind), its kind follows, the old kind's own mode, model and
effort dropped; one given, kept. crew.json says a kind given only (doom-pbk.167)."
  (let* ((agent-workspace-kind 'claude-code)
         (agent-workspace-role-function
          (lambda (_project role) (pcase role ("builder" '(:name "builder")) ("coder" '(:name "coder" :kind codex)))))
         (ada (agent-workspace--make-agent :name "ada" :role "builder" :kind 'claude-code
                                           :mode "acceptEdits" :model "haiku" :effort "high"
                                           :project "/p/"))
         (bob (agent-workspace--make-agent :name "bob" :role "builder" :kind 'gemini-cli :kind-given t :project "/p/")))
    (dolist (agent (list ada bob))
      (setf (agent-workspace-agent-role agent) "coder")
      (agent-workspace--follow-role-kind agent))
    (should (eq (agent-workspace-agent-kind ada) 'codex))
    (should-not (agent-workspace-agent-mode ada))
    (should-not (agent-workspace-agent-model ada))
    (should-not (agent-workspace-agent-effort ada))
    (should (eq (agent-workspace-agent-kind bob) 'gemini-cli))
    (should-not (plist-get (agent-workspace--crew-entry ada) :kind))
    (should (equal (plist-get (agent-workspace--crew-entry bob) :kind) "gemini-cli"))))

(ert-deftest agent-workspace/inherit-over-its-role-s-model ()
  "An agent's own model inherit, its role naming one: its agent's default,
not its role's; none of its own: its role's (doom-pbk.175)."
  (let* ((agent-workspace-role-function (lambda (_project _role) '(:name "triager" :model "haiku")))
         (own (agent-workspace--make-agent :name "ada" :role "triager" :model "inherit" :project "/p/"))
         (none (agent-workspace--make-agent :name "bob" :role "triager" :project "/p/"))
         (sonnet (agent-workspace--make-agent :name "cy" :role "triager" :model "sonnet" :project "/p/")))
    (should-not (agent-workspace-model-of own))
    (should (equal (agent-workspace-model-of none) "haiku"))
    (should (equal (agent-workspace-model-of sonnet) "sonnet"))
    (should (equal (plist-get (agent-workspace--crew-entry own) :model) "inherit"))))

;; ====== WHAT A KIND OFFERS ======

(defmacro agent-workspace-test-core--with-offers (&rest body)
  "BODY in a new `project' with no lists kept, `says' what sessions offer.
`says' is an alist of a category to its values, or to `several'."
  (declare (indent 0))
  `(let ((project (file-name-as-directory
                   (file-truename (make-temp-file (agent-workspace-test-tmp-file "offers") t))))
         (agent-workspace--kind-offers (make-hash-table :test #'equal))
         (agent-workspace-kinds '((claude-code :config ignore :claude-code t)
                                  (codex :config ignore :modes ("read-only"))
                                  (goose :config ignore)))
         (agent-workspace-models '("opus" "haiku"))
         (says nil))
     (cl-letf (((symbol-function 'agent-shell-config-option)
                (cl-function
                 (lambda (&key category &allow-other-keys)
                   (pcase (alist-get category says nil nil #'equal)
                     ('nil nil)
                     ('several (error "Several %s options" category))
                     (values `((:options . ,(mapcar (lambda (value) `((:value . ,value))) values)))))))))
       (with-temp-buffer
         ,@body))))

(defun agent-workspace-test-core--starts (project kind &optional state)
  "A session of KIND in PROJECT, the current buffer, has started.
Its agent is in STATE, `waking' by default."
  (agent-workspace-test-core--emit
   (agent-workspace-test-core--agent :project project :kind kind :state (or state 'waking) :buffer (current-buffer))
   'init-finished))

(ert-deftest agent-workspace/what-a-kind-offers ()
  "The models and modes a session says as it starts, kept for its kind.
Those known until then; each start puts its own in their place, a list it
doesn't say, or says twice, left as it was; there after Emacs restarts."
  (agent-workspace-test-core--with-offers
    (let ((offered (lambda (kind) (list (agent-workspace-offered-models project kind)
                                        (agent-workspace-offered-modes project kind)))))
      (should (equal (funcall offered 'claude-code) (list '("opus" "haiku") agent-workspace-modes)))
      (should (equal (funcall offered 'codex) '(nil ("read-only"))))
      ;; Nothing said: nothing kept.
      (agent-workspace-test-core--starts project 'codex)
      (should-not (file-exists-p (expand-file-name ".agent-shell/agent-workspace/offered.json" project)))
      (setq says '(("model" "gpt-a" "gpt-b") ("mode" "ask" "agent")))
      (agent-workspace-test-core--starts project 'codex)
      (setq says '(("model" "default" "opus") ("mode" "default" "plan")))
      ;; Its first prompt sent before it was ready: read all the same.
      (agent-workspace-test-core--starts project 'claude-code 'working)
      (should (equal (funcall offered 'codex) '(("gpt-a" "gpt-b") ("ask" "agent"))))
      (should (equal (funcall offered 'claude-code) '(("default" "opus") ("default" "plan"))))
      (should (equal (funcall offered 'goose) '(nil nil)))
      (setq says '(("model" "gpt-c") ("mode" . several)))
      (agent-workspace-test-core--starts project 'codex)
      (should (equal (funcall offered 'codex) '(("gpt-c") ("ask" "agent"))))
      ;; What role files and crew.json are checked against: as it was.
      (should (equal (agent-workspace-kind-models 'claude-code) '("opus" "haiku")))
      (should (equal (agent-workspace-kind-modes 'codex) '("read-only")))
      ;; Emacs again.
      (clrhash agent-workspace--kind-offers)
      (should (equal (funcall offered 'codex) '(("gpt-c") ("ask" "agent"))))
      (should (equal (funcall offered 'claude-code) '(("default" "opus") ("default" "plan")))))))

(ert-deftest agent-workspace/what-a-kind-offers-not-to-be-read ()
  "An offered.json that can't be read is said, and a list not as it's
written there left out; those known are offered then, and the next
session's take its place."
  (agent-workspace-test-core--with-offers
    (let ((file (expand-file-name ".agent-shell/agent-workspace/offered.json" project))
          (warned nil))
      (make-directory (file-name-directory file) t)
      (cl-letf (((symbol-function 'display-warning) (lambda (_ text &rest _) (push text warned))))
        (pcase-dolist (`(,text . ,said) '(("{\"codex\": {" . 1) ("[1]" . 1) ("{\"codex\": 3}" . 0)
                                          ("{\"codex\": {\"models\": [7], \"modes\": null}}" . 0)))
          (write-region text nil file nil 'silent)
          (clrhash agent-workspace--kind-offers)
          (setq warned nil)
          (should (equal (agent-workspace-offered-models project 'claude-code) '("opus" "haiku")))
          (should (equal (agent-workspace-offered-modes project 'codex) '("read-only")))
          (should (= (length warned) said))))
      (setq says '(("model" "gpt-a")))
      (agent-workspace-test-core--starts project 'codex)
      (clrhash agent-workspace--kind-offers)
      (should (equal (agent-workspace-offered-models project 'codex) '("gpt-a"))))))

(ert-deftest agent-workspace/a-mode-crew-json-refuses-isn-t-offered ()
  "A Claude Code mode crew.json's check doesn't know isn't offered.
An agent saved with it would be left out of its crew."
  (agent-workspace-test-core--with-offers
    (setq says '(("mode" "plan" "brand-new")))
    (agent-workspace-test-core--starts project 'claude-code)
    (should (equal (agent-workspace-offered-modes project 'claude-code) '("plan")))))

(ert-deftest agent-workspace/a-claude-model-on-another-kind ()
  "A role's Claude Code model isn't another kind's agent's; one you picked is,
whatever its name, and it's in crew.json though it's its role's too."
  (let* ((agent-workspace-role-function (lambda (_project _role) '(:name "triager" :model "haiku")))
         (made (lambda (kind model)
                 (agent-workspace--make-agent :name "ada" :role "triager" :kind kind :kind-given t
                                              :model model :project "/p/")))
         (saved (lambda (agent) (plist-get (agent-workspace--crew-entry agent) :model))))
    (should-not (agent-workspace-model-of (funcall made 'codex nil)))
    (should (equal (agent-workspace-model-of (funcall made 'codex "haiku")) "haiku"))
    (should (equal (funcall saved (funcall made 'codex "haiku")) "haiku"))
    (should (equal (agent-workspace-model-of (funcall made 'claude-code nil)) "haiku"))
    (should-not (funcall saved (funcall made 'claude-code "haiku")))))

(ert-deftest agent-workspace/its-effort-reaches-its-session ()
  "An agent's own effort over its role's, its own inherit its agent's
default; set last, as thought_level, after your own options for its kind,
which stay as they are; none: only yours."
  (let* ((yours '(("fast" . "on") ("thought_level" . "max")))
         (role '(:name "triager" :effort "low"))
         (agent-workspace-role-function (lambda (_project _role) role))
         (agent-workspace-kinds `((plain :config ,(lambda () (list (cons :buffer-name "plain"))))
                                  (yours :config ,(lambda () (list (cons :default-config-options (lambda () yours)))))))
         (options (lambda (kind effort)
                    (when-let* ((function (alist-get :default-config-options
                                                     (agent-workspace--config
                                                      (agent-workspace--make-agent :name "ada" :role "triager" :kind kind
                                                                                   :effort effort :project "/p/")))))
                      (funcall function)))))
    (should (equal (funcall options 'plain nil) '(("thought_level" . "low"))))
    (should (equal (funcall options 'plain "high") '(("thought_level" . "high"))))
    (should-not (funcall options 'plain "inherit"))
    (should (equal (funcall options 'yours nil) (append yours '(("thought_level" . "low")))))
    (should (equal (funcall options 'yours "inherit") yours))
    (setq role '(:name "triager"))
    (should-not (funcall options 'plain nil))
    (should (equal (funcall options 'yours nil) yours))
    (should (equal yours '(("fast" . "on") ("thought_level" . "max"))))))

(ert-deftest agent-workspace/another-crew-opened-from-a-session ()
  "Another crew opened from an agent's session (its tally clicked, one of
its agents selected): that crew, not the session's (doom-pbk.173)."
  (let ((opened nil))
    (with-temp-buffer
      ;; A session of crew A.
      (setq-local agent-workspace--agent (agent-workspace-test-core--agent :project "/tmp/project-a/"))
      (cl-letf (((symbol-function 'agent-workspace-open)
                 (lambda (&rest _) (setq opened (list (agent-workspace-buffer-agent) default-directory)))))
        (agent-workspace--open-project "/tmp/project-b")))
    (should (equal opened '(nil "/tmp/project-b/")))))

(ert-deftest agent-workspace/a-free-colour ()
  "The first colour no agent has; all taken, the one fewest have."
  (let ((agent-workspace-colours '("blue" "green" "red")))
    (agent-workspace-test-core--with-crew "/tmp/project/" nil
      (should (equal (agent-workspace-free-colour "/tmp/project/") "blue")))
    (agent-workspace-test-core--with-crew "/tmp/project/" (list (agent-workspace-test-core--agent :colour "blue"))
      (should (equal (agent-workspace-free-colour "/tmp/project/") "green")))
    (agent-workspace-test-core--with-crew "/tmp/project/"
        (list (agent-workspace-test-core--agent) (agent-workspace-test-core--agent) (agent-workspace-test-core--agent))
      (setf (agent-workspace-agent-colour (nth 1 (agent-workspace-agents "/tmp/project/"))) "green")
      (setf (agent-workspace-agent-colour (nth 2 (agent-workspace-agents "/tmp/project/"))) "red")
      ;; One each: the first.
      (should (equal (agent-workspace-free-colour "/tmp/project/") "blue"))
      (setf (agent-workspace-agent-colour (nth 2 (agent-workspace-agents "/tmp/project/"))) "blue")
      (should (equal (agent-workspace-free-colour "/tmp/project/") "red")))))

(ert-deftest agent-workspace/colours-are-faces ()
  "An agent's colour is a face (never a hex): the theme's 8 ANSI faces, in
their order, red the last of their hues; then 13 of the agent workspace's
own.  One for each name, none twice."
  (should (eq (agent-workspace-agent-face (agent-workspace-test-core--agent)) 'ansi-color-blue))
  (should (eq (agent-workspace-agent-face (agent-workspace-test-core--agent :colour "orange"))
              'agent-workspace-colour-orange))
  (should (equal (seq-take agent-workspace-colours 8)
                 '("blue" "magenta" "green" "yellow" "cyan" "red" "white" "black")))
  (dolist (colour (seq-take agent-workspace-colours 8))
    (should (eq (agent-workspace-colour-face colour) (intern (concat "ansi-color-" colour)))))
  (dolist (colour (nthcdr 8 agent-workspace-colours))
    (should (eq (agent-workspace-colour-face colour) (intern (concat "agent-workspace-colour-" colour)))))
  (dolist (colour agent-workspace-colours)
    (should (facep (agent-workspace-colour-face colour))))
  (should (= (length agent-workspace-colours) (length agent-workspace-names) 21))
  (should (equal (seq-uniq agent-workspace-colours) agent-workspace-colours)))

(defun agent-workspace-test-core--agents-of (colours)
  "An agent of each of COLOURS."
  (mapcar (lambda (colour) (agent-workspace-test-core--agent :colour colour)) colours))

(ert-deftest agent-workspace/a-free-colour-that-can-be-seen ()
  "A colour too close to the theme's background isn't given while another is
free, a role's neither: a dark theme's black, a light one's white.  All the
others in use, the one fewest have, not it.  The rest in their order."
  (let ((free (lambda (used &optional prefer)
                (agent-workspace-test-core--with-crew "/tmp/project/" (agent-workspace-test-core--agents-of used)
                  (agent-workspace-free-colour "/tmp/project/" prefer))))
        (black (remove "black" agent-workspace-colours)))
    (agent-workspace-test-with-theme "#282c34" "#bbc2cf" '((ansi-color-black . "#282c34"))
      (should (equal (funcall free (seq-take agent-workspace-colours 7)) "orange"))
      (should (equal (funcall free nil "black") "blue"))
      (should (equal (funcall free nil "white") "white"))
      (dotimes (n (length black))
        (should (equal (funcall free (seq-take black n)) (nth n black))))
      (should (equal (funcall free black) "blue"))
      (should (equal (funcall free (cons "blue" black) "black") "magenta"))
      ;; None can be seen: as if all could.
      (let ((agent-workspace-colours '("black")))
        (should (equal (funcall free nil) "black"))))
    (agent-workspace-test-with-theme "#fafafa" "#383a42"
        '((ansi-color-white . "#f0f0f0") (ansi-color-black . "#383a42") (ansi-color-blue . "#4078f2")
          (ansi-color-magenta . "#a626a4") (ansi-color-green . "#50a14f") (ansi-color-yellow . "#986801")
          (ansi-color-cyan . "#0184bc") (ansi-color-red . "#e45649"))
      (should (equal (funcall free (seq-take agent-workspace-colours 6)) "black"))
      (should (equal (funcall free nil "white") "blue")))
    ;; modus-operandi's white, 2.4 on its background: lost too.
    (agent-workspace-test-with-theme "#ffffff" "#000000"
        '((ansi-color-white . "#a6a6a6") (ansi-color-blue . "#0031a9"))
      (should (equal (funcall free nil "white") "blue")))))

(ert-deftest agent-workspace/a-colour-lost-in-the-background-drawn-readable ()
  "An agent whose colour is the background's is drawn in one that can be
read: its avatar, its name, its role's icon and its ↻ in the minimap, its
line, on its tint too.  Its colour stays; the others' faces are their own."
  (agent-workspace-test-with-theme "#282c34" "#bbc2cf" '((ansi-color-black . "#282c34"))
    (dolist (colour (remove "black" agent-workspace-colours))
      (should (eq (agent-workspace-agent-face (agent-workspace-test-core--agent :colour colour))
                  (agent-workspace-colour-face colour))))
    (let* ((agent (agent-workspace-test-core--agent :name "tim" :colour "black" :state 'desk :loop t
                                                    :project "/tmp/project/"))
           (shown (face-foreground (agent-workspace-agent-face agent) nil t))
           ;; The colours TEXT's characters are drawn in, those of its own.
           (drawn (lambda (text)
                    (cl-loop for i below (length text)
                             for face = (get-text-property i 'face text)
                             append (cl-loop for part in (if (keywordp (car-safe face)) (list face) (ensure-list face))
                                             for fg = (and (consp part) (plist-get part :foreground))
                                             when fg collect fg)))))
      (should (>= (agent-workspace--contrast shown "#282c34") 3))
      (should (>= (agent-workspace--contrast shown (agent-ui-blend "#282c34" shown 0.3)) 3))
      (should (equal (seq-uniq (funcall drawn (agent-workspace-agent-avatar agent))) (list shown)))
      (should (equal (seq-uniq (funcall drawn (agent-workspace-agent-name-text agent))) (list shown)))
      ;; The avatar's bar and letter, the role's icon, the ↻.
      (let ((who (agent-workspace--minimap-who agent)))
        (should (equal (seq-uniq (funcall drawn who)) (list shown)))
        (should (member shown (funcall drawn (substring who -2)))))
      (let ((line (funcall drawn (agent-workspace-line agent 120 t))))
        (should (member shown line))
        (should-not (member "#282c34" line)))
      ;; What crew.json has of it.
      (should (equal (plist-get (agent-workspace--crew-entry agent) :colour) "black")))))

;; Not a `cl-letf' of `require': it's a primitive, advised as one.
(defmacro agent-workspace-test-core--requires (&rest body)
  "The features `require' was called for while BODY ran, the first first."
  `(let* ((required nil)
          (note (lambda (feature &rest _) (push feature required))))
     (advice-add 'require :before note)
     (unwind-protect (progn ,@body)
       (advice-remove 'require note))
     (nreverse required)))

(ert-deftest agent-workspace/a-colour-loads-ansi-color-once ()
  "The first colour drawn loads ansi-color, its face there; none after it
calls `require', nor does an avatar, a minimap's cell or a nerd icon."
  (let ((agent (agent-workspace-test-core--agent)))
    ;; Its `symbol-value': `features' isn't special, a `let' of it is lexical.
    (should (equal (agent-workspace-test-core--requires
                    (cl-letf (((symbol-value 'features) (remq 'ansi-color features)))
                      (should (facep (agent-workspace-colour-face "blue")))
                      (should (featurep 'ansi-color))))
                   '(ansi-color)))
    (require 'ansi-color)
    (should-not (agent-workspace-test-core--requires
                 (mapc #'agent-workspace-colour-face agent-workspace-colours)
                 (agent-workspace-agent-avatar agent)
                 (agent-workspace-avatar agent)
                 (agent-workspace--minimap-cell agent '(edit))))
    (cl-letf (((symbol-value 'features) (cons 'nerd-icons features))
              ((symbol-function 'nerd-icons-mdicon) #'identity)
              (agent-workspace--nerd-font t))
      (should-not (agent-workspace-test-core--requires
                   (should (equal (agent-workspace--nerd "nf-md-hammer") "nf-md-hammer")))))))

(ert-deftest agent-workspace/own-colours-differ ()
  "The agent workspace's own colours: each a colour for a light background
and one for a dark one, none of them twice on either."
  (dolist (light '(t nil))
    (let ((colours (mapcar (lambda (colour)
                             (let ((spec (face-default-spec (agent-workspace-colour-face colour))))
                               (plist-get (cdr (if light (assoc '((background light)) spec) (assq t spec)))
                                          :foreground)))
                           (nthcdr 8 agent-workspace-colours))))
      (should (= (length colours) 13))
      (should (seq-every-p (lambda (colour) (string-match-p "\\`#[0-9a-f]\\{6\\}\\'" colour)) colours))
      (should (equal (seq-uniq colours) colours)))))

(ert-deftest agent-workspace/create-checks-what-it-gets ()
  "A role and a valid, free name, a known colour, a git repository: else
nothing is made."
  (let ((default-directory temporary-file-directory))
    (cl-letf (((symbol-function 'agent-workspace-project) (lambda (&rest _) nil)))
      (should-error (agent-workspace-create :role "builder" :name "ada") :type 'user-error)))
  (agent-workspace-test-core--with-crew "/tmp/project/" nil
    (cl-letf (((symbol-function 'agent-workspace-worktree-ensure) (lambda (&rest _) (error "Made one")))
              ((symbol-function 'agent-workspace--start) (lambda (&rest _) (error "Started one"))))
      (should-error (agent-workspace-create :project "/tmp/project/" :name "ada") :type 'user-error)
      (should-error (agent-workspace-create :project "/tmp/project/" :role "builder") :type 'user-error)
      (should-error (agent-workspace-create :project "/tmp/project/" :role "builder" :name "a b")
                    :type 'user-error)
      (should-error (agent-workspace-create :project "/tmp/project/" :role "builder" :name "ada"
                                            :colour "#ff0000")
                    :type 'user-error)
      (should-not (agent-workspace-agents "/tmp/project/")))))

(ert-deftest agent-workspace/create-makes-it-in-order ()
  "Made: its worktree, then in the crew (said), then its session started,
then its first message."
  (let ((calls nil)
        (temporary-file-directory (file-truename temporary-file-directory)))
    (agent-workspace-test-core--with-crew "/tmp/elsewhere/" nil
      (cl-letf (((symbol-function 'agent-workspace-worktree-ensure)
                 (lambda (agent) (push (list 'worktree (agent-workspace-agent-name agent)) calls)))
                ((symbol-function 'agent-workspace--start)
                 (lambda (agent) (push (list 'start (agent-workspace-agent-colour agent)) calls)))
                ((symbol-function 'agent-workspace-send)
                 (lambda (_agent text &rest args) (push (list 'send text args) calls))))
        (let* ((agent-workspace-change-functions
                (list (lambda (agent what) (push (list what (agent-workspace-agent-name agent)) calls))))
               (agent (agent-workspace-create :project temporary-file-directory
                                              :role "builder" :name "ada" :prompt "hi")))
          (should (equal (reverse calls)
                         '((worktree "ada") (created "ada") (start "blue") (send "hi" (:submit t)))))
          (should (equal (agent-workspace-agents temporary-file-directory) (list agent)))
          (should (eq (agent-workspace-agent "ada" temporary-file-directory) agent))
          (should (equal (agent-workspace-agent-project agent)
                         (file-name-as-directory temporary-file-directory))))))))

;; ====== THE STATES ======

(ert-deftest agent-workspace/state-words ()
  "Each state in words, the same for every role: working on its issue (its
bar's words, after its role's icon, its issue alone), napping with nothing
to do; a raised hand what it wants.  A role with words of its own (a
:verb, as roles had) changes none of them."
  (let ((agent (agent-workspace-test-core--agent :role "tester"))
        (agent-workspace-role-function #'agent-workspace--bare-role))
    (dolist (case '((waking . "waking up") (desk . "at the desk") (working . "working")
                    (done . "done, have a look") (nap . "napping: nothing to do") (stuck . "stuck")
                    (asleep . "asleep") (home . "gone home") (hand . "asks you something")))
      (setf (agent-workspace-agent-state agent) (car case))
      (should (equal (agent-workspace-state-text agent) (cdr case))))
    (setf (agent-workspace-agent-issue agent) "proj-a1b")
    (setf (agent-workspace-agent-state agent) 'working)
    (should (equal (agent-workspace-state-text agent) "working on proj-a1b"))
    (should (equal (agent-workspace-state-words agent) "proj-a1b"))
    (let ((agent-workspace-role-function (lambda (_project name) (list :name name :verb "building"))))
      (should (equal (agent-workspace-state-text agent) "working on proj-a1b"))
      (should (equal (agent-workspace-state-words agent) "proj-a1b"))
      (setf (agent-workspace-agent-issue agent) nil)
      (should (equal (agent-workspace-state-text agent) "working"))
      (should (equal (agent-workspace-state-words agent) ""))
      (setf (agent-workspace-agent-state agent) 'nap)
      (should (equal (agent-workspace-state-text agent) "napping: nothing to do"))
      (setf (agent-workspace-agent-state agent) 'working)
      (setf (agent-workspace-agent-issue agent) "proj-a1b"))
    (setf (agent-workspace-agent-state agent) 'stuck)
    (should (equal (agent-workspace-state-text agent) "stuck on proj-a1b"))
    (setf (agent-workspace-agent-state agent) 'hand)
    (dolist (case '(((:kind permission :title "npm install" :tool-kind "execute") . "wants to run npm install")
                    ((:kind permission :title "src/a.el" :tool-kind "edit") . "wants to edit src/a.el")
                    ((:kind permission :title "a thing") . "wants to use a thing")
                    ((:kind permission) . "wants your permission")
                    ((:kind question :title "restore or rebuild?") . "asks: restore or rebuild?")))
      (setf (agent-workspace-agent-ask agent) (car case))
      (should (equal (agent-workspace-state-text agent) (cdr case))))))

(ert-deftest agent-workspace/events-move-its-state ()
  "agent-shell's events, in a session's life: its states, and the hooks
told each change once."
  (let* ((agent (agent-workspace-test-core--agent :state 'waking))
         (changes nil)
         (agent-workspace-state-change-functions
          (list (lambda (a old new) (should (eq a agent)) (push (cons old new) changes)))))
    (agent-workspace-test-core--emit agent 'init-client)
    (agent-workspace-test-core--emit agent 'init-session)
    (should (eq (agent-workspace-agent-state agent) 'waking))
    (agent-workspace-test-core--emit agent 'init-finished)
    (should (eq (agent-workspace-agent-state agent) 'desk))
    (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "hi")))
    (should (eq (agent-workspace-agent-state agent) 'working))
    (let ((since (agent-workspace-agent-since agent)))
      (should since)
      ;; More of its turn: the same.
      (agent-workspace-test-core--emit agent 'tool-call-update)
      (agent-workspace-test-core--emit agent 'agent-message-chunk)
      (should (eq (agent-workspace-agent-state agent) 'working))
      (agent-workspace-test-core--emit agent 'permission-request
                       `((:request-id . 7) (:tool-call . ((:title . "npm install") (:kind . "execute")))))
      (should (eq (agent-workspace-agent-state agent) 'hand))
      (let ((ask (agent-workspace-agent-ask agent)))
        ;; A key of its own (doom-pbk.44), then what it asks.
        (should (stringp (plist-get ask :key)))
        (should (equal (butlast ask 2)
                       '(:kind permission :title "npm install" :tool-kind "execute" :request-id 7))))
      (agent-workspace-test-core--emit agent 'permission-response)
      (should (eq (agent-workspace-agent-state agent) 'working))
      (should-not (agent-workspace-agent-ask agent))
      ;; Its time counts from its turn's start.
      (should (equal (agent-workspace-agent-since agent) since))
      (agent-workspace-test-core--emit agent 'elicitation-request '((:message . "restore or rebuild?")))
      (should (equal (agent-workspace-state-text agent) "asks: restore or rebuild?"))
      (should (equal (agent-workspace-agent-since agent) since))
      (agent-workspace-test-core--emit agent 'tool-call-update)
      (should (eq (agent-workspace-agent-state agent) 'working)))
    (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "end_turn")))
    (should (eq (agent-workspace-agent-state agent) 'done))
    (should-not (agent-workspace-agent-since agent))
    ;; Updates after its turn's end leave it done.
    (agent-workspace-test-core--emit agent 'tool-call-update)
    (should (eq (agent-workspace-agent-state agent) 'done))
    (agent-workspace-seen agent)
    (should (eq (agent-workspace-agent-state agent) 'desk))
    ;; Interrupted: at the desk, not done.
    (agent-workspace-test-core--emit agent 'input-submitted)
    (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "cancelled")))
    (should (eq (agent-workspace-agent-state agent) 'desk))
    ;; An error: stuck, saying it; a message: working again, the error gone.
    (agent-workspace-test-core--emit agent 'error '((:code . -32603) (:message . "it broke")))
    (should (eq (agent-workspace-agent-state agent) 'stuck))
    (should (equal (agent-workspace-agent-error agent) "it broke"))
    (agent-workspace-test-core--emit agent 'input-submitted)
    (should-not (agent-workspace-agent-error agent))
    ;; Its session cleaned up, not by us: gone home.
    (agent-workspace-test-core--emit agent 'clean-up)
    (should (eq (agent-workspace-agent-state agent) 'home))
    (should (equal (reverse changes)
                   '((waking . desk) (desk . working) (working . hand) (hand . working)
                     (working . hand) (hand . working) (working . done) (done . desk)
                     (desk . working) (working . desk) (desk . stuck) (stuck . working)
                     (working . home))))))

(ert-deftest agent-workspace/its-hand-kept-while-its-session-question-waits ()
  "Its hand raised for a question in its session (agent-shell's form, its
request kept): a prompt submitted meanwhile (steered into the turn asking
it) and that turn's updates leave it raised; the form answered, it works,
its time from its turn's start (doom-pbk.199: 6 hours shown working, its
question open)."
  (with-temp-buffer
    (setq-local agent-shell--state
                (list (cons :elicitations
                            (list (cons 4 (list (cons :id 4) (cons :fields nil) (cons :status 'pending)))))))
    (let ((agent (agent-workspace-test-core--agent :state 'desk :buffer (current-buffer))))
      (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "hi")))
      (let ((since (agent-workspace-agent-since agent)))
        (agent-workspace-test-core--emit agent 'elicitation-request
                                         '((:request-id . 4) (:message . "Restore or rebuild?")))
        (should (eq (agent-workspace-agent-state agent) 'hand))
        (should (eql (plist-get (agent-workspace-agent-ask agent) :request-id) 4))
        (should (agent-workspace--session-question agent))
        (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "Try again")))
        (should (eq (agent-workspace-agent-state agent) 'hand))
        (agent-workspace-test-core--emit agent 'tool-call-update)
        (agent-workspace-test-core--emit agent 'agent-message-chunk)
        (should (eq (agent-workspace-agent-state agent) 'hand))
        (should (equal (agent-workspace-state-text agent) "asks: Restore or rebuild?"))
        ;; Answered: agent-shell settles it, then says so.
        (setf (alist-get :status (alist-get 4 (alist-get :elicitations agent-shell--state))) 'answered)
        (should-not (agent-workspace--session-question agent))
        (agent-workspace-test-core--emit agent 'elicitation-response '((:request-id . 4) (:action . accept)))
        (should (eq (agent-workspace-agent-state agent) 'working))
        (should (equal (agent-workspace-agent-since agent) since))))))

(defun agent-workspace-test-core--ask-permission (agent id request title)
  "AGENT's tool call ID asks a permission to run TITLE, its request's id
REQUEST: kept in its session (the current buffer), as agent-shell does,
then said."
  (setf (alist-get id (alist-get :tool-calls agent-shell--state) nil nil #'equal)
        (list (cons :title title) (cons :kind "execute") (cons :permission-request-id request)))
  (agent-workspace-test-core--emit agent 'permission-request
                   `((:request-id . ,request) (:tool-call-id . ,id)
                     (:tool-call . ((:title . ,title) (:kind . "execute"))))))

(defun agent-workspace-test-core--permission-over (agent id request &optional cancelled)
  "AGENT's tool call ID's permission REQUEST answered, or CANCELLED:
forgotten by its session, as agent-shell does, then said."
  (setf (alist-get :permission-request-id (alist-get id (alist-get :tool-calls agent-shell--state) nil nil #'equal)
                   nil t)
        nil)
  (agent-workspace-test-core--emit agent 'permission-response
                   `((:request-id . ,request) (:tool-call-id . ,id) (:cancelled . ,cancelled))))

(defmacro agent-workspace-test-core--with-permissions (&rest body)
  "BODY in a session's buffer, `agent' the agent it is, its turn started."
  (declare (indent 0))
  `(with-temp-buffer
     (setq-local agent-shell--state (list (cons :tool-calls nil)))
     (let ((agent (agent-workspace-test-core--agent :state 'desk :buffer (current-buffer))))
       (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "hi")))
       ,@body)))

(ert-deftest agent-workspace/its-hand-kept-while-its-permission-waits ()
  "Its hand raised for a permission: another tool call's updates, a
message's chunks and a prompt steered in leave it raised, the same hand;
answered, it works, its time from its turn's start."
  (agent-workspace-test-core--with-permissions
    (let ((since (agent-workspace-agent-since agent)))
      (agent-workspace-test-core--ask-permission agent "t1" 7 "npm install")
      (let ((ask (agent-workspace-agent-ask agent)))
        (agent-workspace-test-core--tool agent "t2" "in_progress")
        (agent-workspace-test-core--tool agent "t2" "completed")
        (agent-workspace-test-core--emit agent 'agent-message-chunk)
        (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "Try again")))
        (should (eq (agent-workspace-agent-state agent) 'hand))
        (should (eq (agent-workspace-agent-ask agent) ask))
        (should (equal (agent-workspace-state-text agent) "wants to run npm install"))
        (let ((status (agent-workspace--request-agent-status agent)))
          (should (equal (plist-get status :state) "hand"))
          (should (equal (plist-get (plist-get status :asking) :title) "npm install"))))
      (agent-workspace-test-core--permission-over agent "t1" 7)
      (should (eq (agent-workspace-agent-state agent) 'working))
      (should-not (agent-workspace-agent-ask agent))
      (should (equal (agent-workspace-agent-since agent) since)))))

(ert-deftest agent-workspace/its-hand-kept-for-its-other-permission ()
  "Two permissions waiting: the later one answered, its hand is raised for
the first again, its key the one it had; the first answered first, it's
still raised for the later one.  Either way said as a change, the one
answered no longer among its keys.  Both: it works."
  (agent-workspace-test-core--with-permissions
    (dolist (first '("t1" "t2"))
      (agent-workspace-test-core--ask-permission agent "t1" 7 "npm install")
      (let ((one (agent-workspace-agent-ask agent)))
        (agent-workspace-test-core--ask-permission agent "t2" 8 "npm test")
        (let* ((two (agent-workspace-agent-ask agent))
               (left (if (equal first "t1") two one))
               (changes 0)
               (agent-workspace-change-functions (list (lambda (&rest _) (cl-incf changes)))))
          (should-not (equal (plist-get one :key) (plist-get two :key)))
          (agent-workspace-test-core--permission-over agent first (if (equal first "t1") 7 8))
          (should (eq (agent-workspace-agent-state agent) 'hand))
          (should (equal (agent-workspace-hand-key agent) (plist-get left :key)))
          (should (equal (agent-workspace-hand-keys agent) (list (plist-get left :key))))
          (should (= changes 1))
          (agent-workspace-test-core--tool agent "t3" "completed")
          (should (equal (agent-workspace-hand-keys agent) (list (plist-get left :key))))))
      (if (equal first "t1")
          (agent-workspace-test-core--permission-over agent "t2" 8)
        (agent-workspace-test-core--permission-over agent "t1" 7))
      (should (eq (agent-workspace-agent-state agent) 'working)))))

(ert-deftest agent-workspace/its-hand-lowered-with-its-turn ()
  "Its turn interrupted with permissions waiting (agent-shell cancels each,
then the turn ends cancelled): its hand is down, at the desk.  Its turn
over with one never answered: down too."
  (agent-workspace-test-core--with-permissions
    (agent-workspace-test-core--ask-permission agent "t1" 7 "npm install")
    (agent-workspace-test-core--ask-permission agent "t2" 8 "npm test")
    (agent-workspace-test-core--permission-over agent "t1" 7 t)
    (agent-workspace-test-core--permission-over agent "t2" 8 t)
    (should (eq (agent-workspace-agent-state agent) 'working))
    (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "cancelled")))
    (should (eq (agent-workspace-agent-state agent) 'desk))
    (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "again")))
    (agent-workspace-test-core--ask-permission agent "t3" 9 "npm install")
    (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "end_turn")))
    (should (eq (agent-workspace-agent-state agent) 'done))
    (should-not (agent-workspace-agent-ask agent))))

(ert-deftest agent-workspace/its-permission-under-its-question ()
  "A question in its session asked while a permission waits: answered, its
hand is raised for the permission again."
  (agent-workspace-test-core--with-permissions
    (agent-workspace-test-core--ask-permission agent "t1" 7 "npm install")
    (setf (alist-get :elicitations agent-shell--state)
          (list (cons 4 (list (cons :id 4) (cons :fields nil) (cons :status 'pending)))))
    (agent-workspace-test-core--emit agent 'elicitation-request
                                     '((:request-id . 4) (:message . "Restore or rebuild?")))
    (should (equal (agent-workspace-state-text agent) "asks: Restore or rebuild?"))
    (setf (alist-get :status (alist-get 4 (alist-get :elicitations agent-shell--state))) 'answered)
    (agent-workspace-test-core--emit agent 'elicitation-response '((:request-id . 4) (:action . accept)))
    (should (equal (agent-workspace-state-text agent) "wants to run npm install"))
    (agent-workspace-test-core--permission-over agent "t1" 7)
    (should (eq (agent-workspace-agent-state agent) 'working))))

(defun agent-workspace-test-core--tool (agent id status &optional meta)
  "AGENT's tool call ID updated, STATUS (ACP's: \"in_progress\"...), with
META (its _meta)."
  (agent-workspace-test-core--emit agent 'tool-call-update
                   (append `((:tool-call-id . ,id) (:tool-call . ((:status . ,status))))
                           (when meta (list (cons :meta meta))))))

(defun agent-workspace-test-core--long-after (agent)
  "AGENT's last turn ended long ago: its updates aren't late ones."
  (puthash agent (- (float-time) 60) agent-workspace--turn-ends))

(ert-deftest agent-workspace/a-turn-it-starts-by-itself ()
  "Woken by a background task (updates, no input-submitted, no
turn-complete): working from its first update, timed from then, a tool
running holding its turn however quiet; done once its session is quiet.
Its model's result (a usage update naming its origin) ends one at once."
  (let* ((agent (agent-workspace-test-core--agent :state 'desk))
         (changes nil)
         (agent-workspace-quiet-turn 0.2)
         (agent-workspace-state-change-functions
          (list (lambda (_agent old new) (push (cons old new) changes)))))
    (unwind-protect
        (progn
          (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "The suite runs.")))
          (should (eq (agent-workspace-agent-state agent) 'working))
          (should (agent-workspace-agent-since agent))
          ;; A command running: its turn goes on, quiet as it is.
          (agent-workspace-test-core--tool agent "t1" "in_progress")
          (should-not (agent-workspace-test-wait-for (lambda () (not (eq (agent-workspace-agent-state agent) 'working))) 0.6))
          (agent-workspace-test-core--tool agent "t1" "completed")
          ;; Then quiet: done.
          (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'done)) 5))
          (should-not (agent-workspace-agent-since agent))
          (should-not (gethash agent agent-workspace--self-turns))
          (should (equal (reverse changes) '((desk . working) (working . done))))
          ;; Its model's result: over at once, a tool still said running.
          (agent-workspace-test-core--long-after agent)
          (let ((agent-workspace-quiet-turn 60))
            (agent-workspace-test-core--tool agent "t2" "pending")
            (should (eq (agent-workspace-agent-state agent) 'working))
            ;; Its context's size only: not a result.
            (agent-workspace-test-core--emit agent 'usage-update '((:usage . ((:context-used . 1000)))))
            (should (eq (agent-workspace-agent-state agent) 'working))
            (agent-workspace-test-core--emit agent 'usage-update
                             '((:usage . ((:context-used . 1200)))
                               (:meta . ((_claude/origin . ((kind . "task-notification")))))))
            (should (eq (agent-workspace-agent-state agent) 'done))
            (should-not (gethash agent agent-workspace--self-turns))))
      (agent-workspace--self-turn-stop agent))))

(ert-deftest agent-workspace/a-subagent-s-update-by-its-kind ()
  "A subagent's update told apart where its kind's adapter says whose (its
:subagent-meta): Claude Code's by claude-agent-acp's parentToolUseId, a
kind's own by its own key; a kind with none (ACP saying nothing of
subagents) is its agent at work.  A background command's end, aside
whoever's."
  (let ((agent-workspace-kinds (append '((own :config ignore :subagent-meta (_x/sub parent)))
                                       agent-workspace-kinds))
        (claude (agent-workspace-test-core--agent))
        (own (agent-workspace-test-core--agent :kind 'own))
        (other (agent-workspace-test-core--agent :kind 'mock))
        (claude-meta '((:data . ((:meta . ((claudeCode . ((parentToolUseId . "toolu_1"))))))))))
    (should (agent-workspace--update-aside-p claude claude-meta))
    (should-not (agent-workspace--update-aside-p claude '((:data . ((:meta . ((parentToolUseId . "x"))))))))
    (should-not (agent-workspace--update-aside-p claude '((:data . ((:meta . nil))))))
    (should (agent-workspace--update-aside-p own '((:data . ((:meta . ((_x/sub . ((parent . "t9"))))))))))
    (should-not (agent-workspace--update-aside-p own claude-meta))
    (should-not (agent-workspace--update-aside-p other claude-meta))
    (dolist (agent (list claude own other))
      (should (agent-workspace--update-aside-p
               agent '((:data . ((:meta . ((terminal_exit . ((exitCode . 0)))))))))))))

(ert-deftest agent-workspace/a-turn-it-started-ends-by-its-kind ()
  "Its model's result ends a turn it started by itself only where its
kind's adapter names it (its :turn-end-meta): a kind's own key ends it at
once, claude-agent-acp's doesn't; a kind with none ends it once quiet."
  (let ((agent-workspace-kinds (append '((own :config ignore :turn-end-meta _x/result)) agent-workspace-kinds))
        (own (agent-workspace-test-core--agent :kind 'own :state 'desk))
        (other (agent-workspace-test-core--agent :kind 'mock :state 'desk))
        (claude '((:meta . ((_claude/origin . ((kind . "task-notification"))))))))
    (unwind-protect
        (progn
          (let ((agent-workspace-quiet-turn 60))
            (agent-workspace-test-core--emit own 'agent-message-chunk '((:text-chunk . "The suite passed.")))
            (should (eq (agent-workspace-agent-state own) 'working))
            (agent-workspace-test-core--emit own 'usage-update claude)
            (should (eq (agent-workspace-agent-state own) 'working))
            (agent-workspace-test-core--emit own 'usage-update '((:meta . ((_x/result . t)))))
            (should (eq (agent-workspace-agent-state own) 'done)))
          (let ((agent-workspace-quiet-turn 0.2))
            (agent-workspace-test-core--emit other 'agent-message-chunk '((:text-chunk . "The suite passed.")))
            (should (eq (agent-workspace-agent-state other) 'working))
            (agent-workspace-test-core--emit other 'usage-update claude)
            (should (eq (agent-workspace-agent-state other) 'working))
            (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state other) 'done)) 5))))
      (agent-workspace--self-turn-stop own)
      (agent-workspace--self-turn-stop other))))

(ert-deftest agent-workspace/a-kind-s-own-or-claude-code-s ()
  "A kind's key in `agent-workspace-kinds': its own, else Claude Code's for
one that is (:claude-code), even one saying nothing more (a kind set
before these keys were), else nil; its own nil kept."
  (let ((agent-workspace-kinds '((claude-code :config ignore :claude-code t)
                                 (claudish :config ignore :claude-code t :turn-end-meta nil)
                                 (other :config ignore :command-regexp "x"))))
    (should (eq (agent-workspace--kind-get 'claude-code :turn-end-meta) '_claude/origin))
    (should (equal (agent-workspace--kind-get 'claude-code :subagent-meta) '(claudeCode parentToolUseId)))
    (should-not (agent-workspace--kind-get 'claudish :turn-end-meta))
    (should (equal (agent-workspace--kind-get 'claudish :command-regexp) "shell-snapshots/snapshot-"))
    (should (equal (agent-workspace--kind-get 'other :command-regexp) "x"))
    (should-not (agent-workspace--kind-get 'other :turn-end-meta))
    (should-not (agent-workspace--kind-get 'none :turn-end-meta))
    (should (equal (agent-workspace--meta-get '((a . ((b . 1)))) '(a b)) 1))
    (should-not (agent-workspace--meta-get '((a . "x")) '(a b)))
    (should-not (agent-workspace--meta-get '((a . 1)) nil))))

(ert-deftest agent-workspace/a-hand-raised-in-a-turn-it-started ()
  "Its hand raised in a turn it started by itself, then answered: working
again, its time from its turn's start, then done once its turn is over, no
prompt of yours. Its hand raised as it rests, nothing before: a turn of its
own too."
  (let ((agent (agent-workspace-test-core--agent :state 'nap))
        (agent-workspace-quiet-turn 0.2))
    (unwind-protect
        (progn
          (agent-workspace-test-core--tool agent "q1" "pending")
          (should (eq (agent-workspace-agent-state agent) 'working))
          (let ((since (agent-workspace-agent-since agent)))
            (agent-workspace-test-core--emit agent 'permission-request
                             '((:request-id . 3) (:tool-call . ((:title . "Which branch?")))))
            (should (eq (agent-workspace-agent-state agent) 'hand))
            ;; Raised, it stays raised, quiet or not.
            (should-not (agent-workspace-test-wait-for (lambda () (not (eq (agent-workspace-agent-state agent) 'hand))) 0.6))
            (agent-workspace-test-core--emit agent 'permission-response)
            (should (eq (agent-workspace-agent-state agent) 'working))
            (should (equal (agent-workspace-agent-since agent) since)))
          (agent-workspace-test-core--tool agent "q1" "completed")
          (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "Merging main.")))
          (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'done)) 5))
          ;; Asked first thing.
          (agent-workspace-test-core--long-after agent)
          (agent-workspace-test-core--emit agent 'permission-request
                           '((:request-id . 4) (:tool-call . ((:title . "rm -rf build")))))
          (should (eq (agent-workspace-agent-state agent) 'hand))
          (should (agent-workspace-agent-since agent))
          (agent-workspace-test-core--emit agent 'permission-response)
          (should (eq (agent-workspace-agent-state agent) 'working))
          (should (agent-workspace-test-wait-for (lambda () (eq (agent-workspace-agent-state agent) 'done)) 5)))
      (agent-workspace--self-turn-stop agent))))

(ert-deftest agent-workspace/a-permission-s-step-in-its-agent-s-words ()
  "A permission's description, its agent's own words, while its hand is
raised: `agent-shell''s, else its input's; none, blank or its title again,
nil.  An input that isn't an object (a string, a vector) raises it all the
same."
  (let ((agent (agent-workspace-test-core--agent :state 'working)))
    (pcase-dolist (`(,more . ,said)
                   '((((:description . "Run the unit tests\n")) . "Run the unit tests")
                     (((:raw-input . ((command . "make test") (description . "Run them")))) . "Run them")
                     (((:description . " ")))
                     (((:description . "make test")))
                     (((:raw-input . "make test")))
                     (((:raw-input . [1 2])))
                     (())))
      (agent-workspace-test-core--emit agent 'permission-request
                       `((:request-id . 7) (:tool-call . ((:title . "make test") (:kind . "execute") ,@more))))
      (should (eq (agent-workspace-agent-state agent) 'hand))
      (should (equal (agent-workspace-hand-description agent) said))
      (should (equal (agent-workspace-state-text agent) "wants to run make test"))
      (agent-workspace-test-core--emit agent 'permission-response)
      (should-not (agent-workspace-hand-description agent)))))

(ert-deftest agent-workspace/a-question-on-its-canvas-through-a-turn-it-started ()
  "Its hand raised for a question on its canvas (asked at its turn's end),
then woken by a background task: its updates don't lower it (its answer
is a prompt), the turn tracked all the same, over when quiet or at its
model's result, the hand still raised; not free meanwhile (its loop, the
inbox)."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-core--agent :state 'desk :loop t :buffer buffer))
           (agent-workspace-state-change-functions nil)
           (agent-workspace-quiet-turn 0.2)
           (ask '(:kind question :canvas nil :id "q1" :title "Merge it?")))
      (unwind-protect
          (progn
            (agent-workspace--raise-hand agent ask)
            (should (eq (agent-workspace-agent-state agent) 'hand))
            (agent-workspace-test-core--long-after agent)
            (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "The suite passed.")))
            (should (eq (agent-workspace-agent-state agent) 'hand))
            (should (equal (plist-get (agent-workspace-agent-ask agent) :id) "q1"))
            (should (equal (plist-get (gethash agent agent-workspace--self-turns) :ask)
                           (agent-workspace-agent-ask agent)))
            (should-not (agent-workspace--at-rest-p agent))
            (should-not (agent-workspace--inbox-free-p agent))
            ;; A tool running holds it; then quiet: over, the hand kept.
            (agent-workspace-test-core--tool agent "t1" "in_progress")
            (should-not (agent-workspace-test-wait-for (lambda () (not (gethash agent agent-workspace--self-turns))) 0.6))
            (agent-workspace-test-core--tool agent "t1" "completed")
            (should (agent-workspace-test-wait-for (lambda () (not (gethash agent agent-workspace--self-turns))) 5))
            (should (eq (agent-workspace-agent-state agent) 'hand))
            (should (equal (plist-get (agent-workspace-agent-ask agent) :id) "q1"))
            ;; Its model's result: over at once, the hand kept.
            (agent-workspace-test-core--long-after agent)
            (let ((agent-workspace-quiet-turn 60))
              (agent-workspace-test-core--tool agent "t2" "pending")
              (should (gethash agent agent-workspace--self-turns))
              (agent-workspace-test-core--emit agent 'usage-update '((:meta . ((_claude/origin . ((kind . "task-notification")))))))
              (should-not (gethash agent agent-workspace--self-turns))
              (should (eq (agent-workspace-agent-state agent) 'hand)))
            ;; Its answer, a prompt: to work.
            (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "Answer to choice q1 (Merge it?): Yes")))
            (should (eq (agent-workspace-agent-state agent) 'working)))
        (agent-workspace--self-turn-stop agent)
        (kill-buffer buffer)))))

(ert-deftest agent-workspace/its-canvas-question-asked-again-after-a-permission ()
  "Its hand raised for a question on its canvas, a turn it started by
itself asking a permission (that hand in its place), answered: working;
over, the question asked again if it still waits (a new hand), else done."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (canvas (get-buffer-create "Agent UI: ada"))
           (agent (agent-workspace-test-core--agent :state 'desk :buffer buffer))
           (agent-workspace-state-change-functions nil)
           (agent-workspace-quiet-turn 0.2)
           (waiting (list (cons canvas "q1"))))
      (cl-letf (((symbol-function 'agent-ui-waiting)
                 (lambda (session &rest _) (and (eq session buffer) waiting))))
        (unwind-protect
            (dolist (still '(t nil))
              (setq waiting (and still (list (cons canvas "q1"))))
              (agent-workspace--set-state agent 'desk)
              (agent-workspace--raise-hand agent (list :kind 'question :canvas canvas :id "q1" :title "Merge it?"))
              (let ((key (plist-get (agent-workspace-agent-ask agent) :key)))
                (agent-workspace-test-core--long-after agent)
                (agent-workspace-test-core--tool agent "t1" "in_progress")
                (agent-workspace-test-core--emit agent 'permission-request
                                 '((:request-id . 3) (:tool-call . ((:title . "git push")))))
                (should (eq (plist-get (agent-workspace-agent-ask agent) :kind) 'permission))
                (agent-workspace-test-core--emit agent 'permission-response)
                (should (eq (agent-workspace-agent-state agent) 'working))
                (agent-workspace-test-core--tool agent "t1" "completed")
                (should (agent-workspace-test-wait-for (lambda () (not (gethash agent agent-workspace--self-turns))) 5))
                (if still
                    (progn
                      (should (eq (agent-workspace-agent-state agent) 'hand))
                      (should (equal (plist-get (agent-workspace-agent-ask agent) :id) "q1"))
                      (should (eq (plist-get (agent-workspace-agent-ask agent) :canvas) canvas))
                      (should-not (equal (plist-get (agent-workspace-agent-ask agent) :key) key))
                      (should (= (cl-count :key (agent-workspace-agent-ask agent)) 1)))
                  (should (eq (agent-workspace-agent-state agent) 'done)))))
          (agent-workspace--self-turn-stop agent)
          (kill-buffer buffer)
          (kill-buffer canvas))))))

(ert-deftest agent-workspace/updates-that-start-no-turn ()
  "No turn of its own from its turn's late updates (just after its
turn-complete), a subagent's (it waits on that one: background.el), a
background command's end, a stale answer.  Your prompt into a turn it
started makes it the prompt's: over at its turn-complete, not when quiet
nor at a result."
  (let ((agent (agent-workspace-test-core--agent :state 'desk))
        (agent-workspace-quiet-turn 0.2))
    (unwind-protect
        (progn
          (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "hi")))
          (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "end_turn")))
          (should (eq (agent-workspace-agent-state agent) 'done))
          (agent-workspace-test-core--tool agent "t1" "completed")
          (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "…")))
          (should (eq (agent-workspace-agent-state agent) 'done))
          (agent-workspace-test-core--long-after agent)
          (agent-workspace-test-core--emit agent 'agent-message-chunk
                           '((:text-chunk . "found it") (:meta . ((claudeCode . ((parentToolUseId . "toolu_1")))))))
          (agent-workspace-test-core--tool agent "b1" "completed"
                           '((terminal_exit . ((terminal_id . "b1") (exit_code) (signal)))))
          (agent-workspace-test-core--emit agent 'permission-response)
          (should (eq (agent-workspace-agent-state agent) 'waiting))
          (should-not (gethash agent agent-workspace--self-turns))
          ;; A turn it starts, your prompt into it.
          (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "The suite passed.")))
          (should (eq (agent-workspace-agent-state agent) 'working))
          (let ((since (agent-workspace-agent-since agent)))
            (agent-workspace-test-core--emit agent 'input-submitted '((:prompt . "then merge it")))
            (should-not (gethash agent agent-workspace--self-turns))
            (should (equal (agent-workspace-agent-since agent) since)))
          (should-not (agent-workspace-test-wait-for (lambda () (not (eq (agent-workspace-agent-state agent) 'working))) 0.6))
          (agent-workspace-test-core--emit agent 'usage-update '((:meta . ((_claude/origin . ((kind . "task-notification")))))))
          (should (eq (agent-workspace-agent-state agent) 'working))
          (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "end_turn")))
          (should (eq (agent-workspace-agent-state agent) 'done)))
      (agent-workspace--self-turn-stop agent)
      (agent-workspace--background-forget agent))))

(ert-deftest agent-workspace/no-issue-nor-event-in-a-turn-it-started ()
  "In a turn it started by itself, an agent isn't free: its loop gives it no
issue, the inbox no event. Over, it's free again."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-core--agent :state 'nap :loop t :buffer buffer))
           (agent-workspace-state-change-functions nil)
           (agent-workspace-quiet-turn 60))
      (unwind-protect
          (progn
            (should (agent-workspace--at-rest-p agent))
            (should (agent-workspace--inbox-free-p agent))
            (agent-workspace-test-core--emit agent 'agent-message-chunk '((:text-chunk . "Still running.")))
            (should (eq (agent-workspace-agent-state agent) 'working))
            (should-not (agent-workspace--at-rest-p agent))
            (should-not (agent-workspace--inbox-free-p agent))
            (agent-workspace-test-core--emit agent 'usage-update '((:meta . ((_claude/origin . ((kind . "task-notification")))))))
            (should (eq (agent-workspace-agent-state agent) 'done))
            (should (agent-workspace--at-rest-p agent))
            (should (agent-workspace--inbox-free-p agent)))
        (agent-workspace--self-turn-stop agent)
        (kill-buffer buffer)))))

(ert-deftest agent-workspace/stopped-on-purpose-isn-t-gone-home ()
  "Its session cleaned up while we stop it (sleep, restart): not gone home."
  (let ((agent (agent-workspace-test-core--agent :state 'desk :stopping t)))
    (agent-workspace-test-core--emit agent 'clean-up)
    (should (eq (agent-workspace-agent-state agent) 'desk))))

(ert-deftest agent-workspace/a-change-said ()
  "Each change said to `agent-workspace-change-functions': its state, its
colour, its issue."
  (let* ((agent (agent-workspace-test-core--agent :state 'desk))
         (whats nil)
         (agent-workspace-change-functions (list (lambda (_agent what) (push what whats)))))
    (agent-workspace-test-core--emit agent 'input-submitted)
    (agent-workspace-recolour agent "green")
    (should (equal (agent-workspace-agent-colour agent) "green"))
    (should-error (agent-workspace-recolour agent "#00ff00") :type 'user-error)
    (agent-workspace-give agent "proj-a1b" "Its title")
    (should (equal (agent-workspace-agent-issue-title agent) "Its title"))
    (should (equal (reverse whats) '(state colour issue)))))

(ert-deftest agent-workspace/done-or-looked-at ()
  "Its turn over while its session is shown: at the desk at once."
  (agent-workspace-test-with-reset
    (let* ((buffer (get-buffer-create "ada · builder"))
           (agent (agent-workspace-test-core--agent :state 'working :buffer buffer)))
      (switch-to-buffer buffer)
      (agent-workspace-test-core--emit agent 'turn-complete '((:stop-reason . "end_turn")))
      (should (eq (agent-workspace-agent-state agent) 'desk))
      ;; Shown again later (its pane opened): looked at.
      (setf (agent-workspace-agent-state agent) 'done)
      (with-current-buffer buffer (setq agent-workspace--agent agent))
      (agent-workspace--shown-h (selected-window))
      (should (eq (agent-workspace-agent-state agent) 'desk)))))

(ert-deftest agent-workspace/a-buffer-s-agent-stays ()
  "A buffer's agent stays when its major mode is run again."
  (with-temp-buffer
    (setq agent-workspace--agent 'ada)
    (fundamental-mode)
    (should (eq (agent-workspace-buffer-agent) 'ada))))

;; ====== ITS SESSION'S CONFIG ======

(ert-deftest agent-workspace/what-the-agent-is-told ()
  "Who it is and how it works (a branch made for each piece of its work, an
issue's renamed once by it, never one of its own; one issue at a time, the
one the crew gave it, never claiming another while it holds one, the next
coming fresh), then its role's instructions, after what every
session is told; nothing for a session not an agent's."
  (let ((agent (agent-workspace-test-core--agent))
        (agent-workspace-role-function
         (lambda (_project name) (list :name name :instructions "  Build what you're given.\n"))))
    (should-not (agent-workspace-agent-context))
    (let* ((agent-workspace--starting agent)
           (text (agent-workspace-agent-context)))
      (dolist (part '("You are ada, the builder" "crew of coding agents" "on project"
                      "You work for the user" "Don't hand work to other agents"
                      "your own git worktree, /tmp/project/.agent-shell/worktrees/ada:"
                      "never in the project's main checkout (/tmp/project)"
                      "Each piece of work gets a branch of its own there, made and named for you as it starts"
                      "an issue's after its type, id and title: fix/proj-a1b-lexer-escapes"
                      "never switch, make or rename branches yourself"
                      "bd commands run as ada"
                      "the project's issues. You hold one issue at a time: the one the crew gave you (its coordinator, or the user with t or give), claimed for you already."
                      "While you hold it, never take another yourself."
                      "When another must come first, say so, in your answer or with your hand raised"
                      "finish the one you hold or hand it back"
                      "the crew gives you the next, in a fresh session, on a branch of its own. Holding none,"
                      " take ID), only when they ask, and end your turn; it comes to you as your next message, on its branch. Never change an issue's labels, status or assignee with bd, nor close, reopen or delete one:"
                      "or its command is denied too. Your notifications carry your name already"))
        (should (string-search part text)))
      (should-not (string-search "claim it as yourself" text))
      (should-not (string-search "agent/ada" text))
      (should-not (string-search "You run the crew" text))
      (should (string-suffix-p "\n\nBuild what you're given." text)))))

(ert-deftest agent-workspace/a-role-s-placeholders-filled-in ()
  "Its role's tools, deny and instructions with {main}, {main-branch},
{name} and {project} filled in, shell-quoted, as its session starts (in
Claude Code's options and what it's told); any other {word} left; the
role itself untouched; the main branch asked once."
  (let* ((role (list :name "reviewer"
                     :tools '("Read" "Bash(git -C {main} merge --no-ff *)"
                              "Bash(git -C /tmp/merge-{project}-{name} merge --no-ff *)" "Bash(ls {other}:*)")
                     :deny '("Bash(git -C * push)" "Bash(git -C {main} reset:*)")
                     :instructions "git -C {main} merge --no-ff BRANCH, into {main-branch} ({main-branch}); {NAME}."))
         (agent-workspace-role-function (lambda (_project _name) role))
         (asked 0))
    (cl-letf (((symbol-function 'agent-workspace-main-branch)
               (lambda (project)
                 (cl-incf asked)
                 (should (string-prefix-p "/tmp/" project))
                 ;; A lookup changing the match data: the value still
                 ;; where its placeholder was.
                 (string-match "o\\(o\\)" "xoo")
                 "main")))
      (let ((filled (agent-workspace-role-filled (agent-workspace-test-core--agent :name "ken" :role "reviewer"))))
        (should (equal (plist-get filled :tools)
                       '("Read" "Bash(git -C /tmp/project merge --no-ff *)"
                         "Bash(git -C /tmp/merge-project-ken merge --no-ff *)" "Bash(ls {other}:*)")))
        (should (equal (plist-get filled :deny) '("Bash(git -C * push)" "Bash(git -C /tmp/project reset:*)")))
        (should (equal (plist-get filled :instructions)
                       "git -C /tmp/project merge --no-ff BRANCH, into main (main); {NAME}."))
        (should (= asked 1))
        (setq asked 0)
        ;; The role as it was.
        (should (equal (plist-get role :tools)
                       '("Read" "Bash(git -C {main} merge --no-ff *)"
                         "Bash(git -C /tmp/merge-{project}-{name} merge --no-ff *)" "Bash(ls {other}:*)"))))
      ;; Reaching Claude Code's options and what it's told.
      (let* ((agent (agent-workspace-test-core--agent :name "ken" :role "reviewer" :project "/tmp/my project/"))
             (config (let ((agent-workspace--starting agent)) (agent-workspace--config agent)))
             (meta (alist-get :session-meta config))
             (options (alist-get 'options (alist-get 'claudeCode meta))))
        ;; A path with a space: quoted, as the command the agent runs has it.
        (should (equal (alist-get 'allowedTools options)
                       (vconcat (list "Read" "Bash(git -C /tmp/my\\ project merge --no-ff *)"
                                      "Bash(git -C /tmp/merge-my\\ project-ken merge --no-ff *)" "Bash(ls {other}:*)")
                                (agent-workspace--every-role-tools))))
        (should (equal (alist-get 'disallowedTools options)
                       (vconcat '("Bash(git -C * push)" "Bash(git -C /tmp/my\\ project reset:*)")
                                agent-workspace--bd-denied)))
        (should (string-suffix-p "git -C /tmp/my\\ project merge --no-ff BRANCH, into main (main); {NAME}."
                                 (let ((agent-workspace--starting agent)) (agent-workspace-agent-context))))))))

;; agent-workflow's, not loaded in these tests: bound here for one.
(defvar agent-workflow-command)

(ert-deftest agent-workspace/a-package-s-placeholder ()
  "{agent-workflow}: agent-workflow's command once it's loaded, abbreviated
as its sessions are told it, its ~/ left for the shell, the rest quoted;
not loaded, a tools or deny entry naming it left out, without a warning,
its instructions keeping it.  A placeholder a package adds filled in, or
its entries left out while it has no value."
  (let* ((role (list :name "lead"
                     :tools '("Read" "Bash({command}:*)" "Bash({agent-workflow}:*)")
                     :deny '("Edit" "Bash({agent-workflow} done:*)")
                     :instructions "Run {agent-workflow} status."))
         (agent-workspace-role-function (lambda (_project _name) role))
         (agent (agent-workspace-test-core--agent :name "max" :role "lead")))
    (should-not (boundp 'agent-workflow-command))
    (let ((filled (agent-workspace-role-filled agent)))
      (should (equal (plist-get filled :tools)
                     (list "Read" (format "Bash(%s:*)" (agent-workspace--shell-quote agent-workspace-command)))))
      (should (equal (plist-get filled :deny) '("Edit")))
      (should (equal (plist-get filled :instructions) "Run {agent-workflow} status.")))
    (let ((agent-workflow-command (expand-file-name "my dev/agent-workflow/bin/agent-workflow" "~")))
      (let ((filled (agent-workspace-role-filled agent)))
        (should (equal (plist-get filled :tools)
                       (list "Read" (format "Bash(%s:*)" (agent-workspace--shell-quote agent-workspace-command))
                             "Bash(~/my\\ dev/agent-workflow/bin/agent-workflow:*)")))
        (should (equal (plist-get filled :deny) '("Edit" "Bash(~/my\\ dev/agent-workflow/bin/agent-workflow done:*)")))
        (should (equal (plist-get filled :instructions) "Run ~/my\\ dev/agent-workflow/bin/agent-workflow status.")))
      ;; Not under the home folder: its full path.
      (let ((agent-workflow-command "/opt/agent-workflow/bin/agent-workflow"))
        (should (member "Bash(/opt/agent-workflow/bin/agent-workflow:*)"
                        (plist-get (agent-workspace-role-filled agent) :tools)))))
    ;; One a package adds.
    (setq role (list :name "lead" :tools '("Read" "Bash({my-tool} run:*)") :instructions "{my-tool} run"))
    (let* ((value "/opt/my tool/bin/my-tool")
           (agent-workspace-role-placeholders
            (cons (cons "my-tool" (lambda (one) (should (eq one agent)) value))
                  agent-workspace-role-placeholders)))
      (should (equal (plist-get (agent-workspace-role-filled agent) :tools)
                     '("Read" "Bash(/opt/my\\ tool/bin/my-tool run:*)")))
      (setq value nil)
      (should (equal (plist-get (agent-workspace-role-filled agent) :tools) '("Read")))
      (should (equal (plist-get (agent-workspace-role-filled agent) :instructions) "{my-tool} run")))))

(ert-deftest agent-workspace/what-a-lead-is-told ()
  "An agent whose role leads is told it runs the crew for the user, on their
word, from its shell, never starting work by itself; that the issues are
its to keep (all of bd), but never to hand work to another agent by
itself; not that it does the code itself (its role says what it does with
a change), nor the others' lines, that it doesn't hand work to other
agents and holds one issue at a time (it takes none)."
  (let* ((agent (agent-workspace-test-core--agent :name "max" :role "lead"))
         (agent-workspace-role-function
          (lambda (_project name) (list :name name :leads t :instructions "Run the crew.")))
         (text (let ((agent-workspace--starting agent)) (agent-workspace-agent-context))))
    (dolist (part '("You are max, the lead" "You run the crew for the user, on their word"
                    "bin/agent-workspace status" "only when they ask you to"
                    "Never start work by yourself." "your own git worktree"
                    "The project's issues are yours to keep as they ask, all of bd (open, change, close, reopen, delete)"
                    "never hand work to another agent by yourself" "add an agent or a crew's agents: new, crew"))
      (should (string-search part text)))
    (should-not (string-search "Don't hand work to other agents" text))
    (should-not (string-search "one issue at a time" text))
    (should-not (string-search "never take another" text))
    (should-not (string-search "denied you" text))
    (should (string-search "on the project's issues. Your notifications carry your name already" text))
    (should-not (string-search "you may do yourself" text))
    (should (string-suffix-p "\n\nRun the crew." text))))

(ert-deftest agent-workspace/a-session-s-config ()
  "Claude Code's config for an agent: its buffer's name, its role's model and
mode, tools and MCP servers, its environment added to its client's, what
it's told as it starts; the maker's own config untouched."
  (let* ((agent (agent-workspace-test-core--agent))
         (agent-shell-mcp-servers '(((name . "agent-ui"))))
         (agent-workspace-role-function
          (lambda (_project name)
            (list :name name :model "opus" :mode "acceptEdits" :tools '("Read" "Bash(git:*)")
                  :deny '("WebFetch") :mcp-servers '(((name . "role-server")))
                  :instructions "Build it."))))
    (cl-letf (((symbol-function 'file-directory-p)
               (lambda (dir) (equal dir "/tmp/project/.beads"))))
      (let* ((config (let ((agent-workspace--starting agent)) (agent-workspace--config agent)))
             (meta (alist-get :session-meta config))
             (options (alist-get 'options (alist-get 'claudeCode meta))))
        (should (equal (alist-get :buffer-name config) "ada · builder"))
        (should (equal (funcall (alist-get :default-model-id config)) "opus"))
        (should (equal (funcall (alist-get :default-session-mode-id config)) "acceptEdits"))
        ;; Its own mode over its role's; neither: auto (agent-workspace-permission-mode).
        (setf (agent-workspace-agent-mode agent) "plan")
        (should (equal (funcall (alist-get :default-session-mode-id (agent-workspace--config agent))) "plan"))
        (setf (agent-workspace-agent-mode agent) nil)
        (should (equal (default-value 'agent-workspace-permission-mode) "auto"))
        (let ((agent-workspace-role-function (lambda (_project name) (list :name name))))
          (should (equal (funcall (alist-get :default-session-mode-id (agent-workspace--config agent))) "auto"))
          (should (equal (agent-workspace-mode-of agent) "auto")))
        (should (equal (alist-get :mcp-servers config) '(((name . "agent-ui")) ((name . "role-server")))))
        (should (equal (alist-get 'allowedTools options)
                       (vconcat '("Read" "Bash(git:*)") (agent-workspace--every-role-tools))))
        (should (equal (alist-get 'disallowedTools options)
                       (vconcat '("WebFetch") agent-workspace--bd-denied)))
        ;; agent-shell's own options kept.
        (should (alist-get 'thinking options))
        ;; What it's told, worked out as it starts (it bound).
        (let ((prompt (let ((agent-workspace--starting agent)) (agent-workspace-agent-context))))
          (should (string-prefix-p "You are ada, the builder" prompt))
          (should (string-suffix-p "Build it." prompt)))
        (with-temp-buffer
          (let ((client (funcall (alist-get :client-maker config) (current-buffer))))
            (should (equal (seq-take (alist-get :environment-variables client) 3)
                           '("BEADS_ACTOR=ada" "AGENT_WORKSPACE_AGENT=ada"
                             "BEADS_DIR=/tmp/project/.beads")))
            ;; Its project, for a command run in a worktree of another repository.
            (should (member "AGENT_WORKSPACE_PROJECT=/tmp/project" (alist-get :environment-variables client)))
            ;; The kind's own (the login's) kept.
            (should (member "ANTHROPIC_API_KEY=" (alist-get :environment-variables client)))))))
    ;; The maker's config as it was; another agent's own.
    (let ((plain (agent-shell-anthropic-make-claude-code-config)))
      (should-not (alist-get 'allowedTools (alist-get 'options (alist-get 'claudeCode (alist-get :session-meta plain))))))
    (let* ((agent-workspace-role-function #'agent-workspace--bare-role)
           (config (agent-workspace--config (agent-workspace-test-core--agent :name "grace" :model "sonnet"))))
      (should (equal (alist-get :buffer-name config) "grace · builder"))
      (should (equal (funcall (alist-get :default-model-id config)) "sonnet"))
      (should-not (alist-get :mcp-servers config)))))

(ert-deftest agent-workspace/an-unknown-kind ()
  (should-error (agent-workspace--config (agent-workspace-test-core--agent :kind 'nope))))

;; ====== CLOSING ======

(ert-deftest agent-workspace/close-a-crew ()
  "Closing a crew: each agent stopped (gone home), said, the crew gone;
another project's crew stays."
  (let* ((ada (agent-workspace-test-core--agent :state 'working))
         (grace (agent-workspace-test-core--agent :name "grace" :state 'hand))
         (other (agent-workspace-test-core--agent :name "linus" :project "/tmp/other/"))
         (stopped nil)
         (whats nil)
         (agent-workspace-change-functions (list (lambda (agent what) (push (cons (agent-workspace-agent-name agent) what) whats)))))
    (let ((agent-workspace--crews (make-hash-table :test #'equal)))
      (puthash "/tmp/project/" (list ada grace) agent-workspace--crews)
      (puthash "/tmp/other/" (list other) agent-workspace--crews)
      (cl-letf (((symbol-function 'agent-workspace--root) #'identity)
                ((symbol-function 'agent-workspace--stop)
                 (lambda (agent state &optional _table)
                   (push (agent-workspace-agent-name agent) stopped)
                   (setf (agent-workspace-agent-state agent) state)
                   (list (cons 1 (agent-workspace-agent-name agent))))))
        (should (equal (agent-workspace-close "/tmp/project/") '((1 . "ada") (1 . "grace"))))
        (should (equal (reverse stopped) '("ada" "grace")))
        (should (eq (agent-workspace-agent-state grace) 'home))
        (should (member '("grace" . closed) whats))
        (should (equal (agent-workspace-crews) '("/tmp/other/")))
        (should-not (agent-workspace-close "/tmp/project/"))
        (agent-workspace-close-all)
        (should-not (agent-workspace-crews))))))

(provide 'agent-workspace-core-tests)

;;; agent-workspace-core-tests.el ends here
