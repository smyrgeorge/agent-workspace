;;; media.el --- The README's screenshots  -*- lexical-binding: t; -*-

;;; Commentary:

;; Run by scripts/media.sh, in a GUI `emacs -Q' of its own (its own temp
;; folders: your Emacs and its settings aren't touched).  Each scene is
;; played in one frame, with a dark theme (doom-one if it's on the
;; load-path, `make media-deps' clones it; else modus-vivendi), then
;; captured with macOS's screencapture into OUT/NAME.png.
;;
;; A crew made here, offline: a small compiler project (a git repository in
;; the temp folder, its issues imported into Beads), three stand-in agents
;; (tests/stand-in.el: they speak ACP as Claude Code does, at no cost): ada,
;; a builder, on demo-1's branch, working; sam, an investigator, on demo-3,
;; its hand raised (it wants to run npm install); ken, a builder, its turn
;; done.  Needs bd and git.
;;
;; Scenes (MEDIA_SCENES picks some, space-separated; default all):
;;   app       the crew's app: its issues, the stage (a pane per agent),
;;             sam's raised hand: app.png
;;   room      the room: what the crew did and said: room.png
;;   branches  the branches waiting to be merged (b): branches.png
;;
;; Its progress, lines starting with "media:", go to stderr.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'subr-x)

;; git: none of the user's settings (their hooks, signing), nor the system's.
(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; Run from a crew's agent, none of its environment: the scenes' bd on their
;; own project's issues (BEADS_DIR: bd init refused there), and the scenes'
;; agents not taken for it (AGENT_WORKSPACE_AGENT).
(setenv "BEADS_DIR")
(setenv "BEADS_DB")
(setenv "AGENT_WORKSPACE_AGENT")

(defvar media-root (expand-file-name "../../" (file-name-directory (or load-file-name buffer-file-name)))
  "The repository's folder.")

(defvar media-out (or (getenv "MEDIA_OUT") (expand-file-name "docs/images/" media-root))
  "Where the screenshots go.")

(defvar media-tmp (file-name-as-directory (or (getenv "MEDIA_TMP") (make-temp-file "agent-workspace-media-" t)))
  "This run's temp folder: the user's Emacs directory, the scenes' projects.")

(defvar media-size '(1500 . 900)
  "The frame's text area in pixels: the app's issues and stage side by side,
the room under the stage, narrow enough that GitHub shrinks the text little.")


;; ====== TOOLS ======

(defun media--say (format-string &rest args)
  "A progress line on stderr: FORMAT-STRING with ARGS."
  (princ (concat "media: " (apply #'format format-string args) "\n") #'external-debugging-output))

(defun media--sleep (seconds)
  "Let SECONDS pass, redisplaying, timers and processes running."
  (let ((end (+ (float-time) seconds)))
    (while (< (float-time) end)
      (redisplay t)
      (accept-process-output nil (min 0.05 (max 0.001 (- end (float-time))))))))

(defun media--wait (predicate timeout)
  "Wait until PREDICATE returns non-nil, TIMEOUT seconds at most."
  (let ((end (+ (float-time) timeout)))
    (while (and (not (funcall predicate)) (< (float-time) end))
      (media--sleep 0.1))
    (funcall predicate)))

(defun media--reset ()
  "One window on *scratch*, the scenes' buffers killed, the echo area empty."
  (let ((ignore-window-parameters t))
    (delete-other-windows))
  (switch-to-buffer (get-buffer-create "*scratch*"))
  (dolist (buffer (buffer-list))
    (unless (or (not (buffer-live-p buffer))
                (eq buffer (current-buffer))
                (string-prefix-p " " (buffer-name buffer))
                (member (buffer-name buffer) '("*Messages*" "*scratch*")))
      (let ((kill-buffer-query-functions nil))
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer))))
  (message nil)
  (redisplay t))

;; ====== THE LOOK ======

(defun media--setup ()
  "A dark theme, a coding font, a plain frame."
  (tool-bar-mode -1)
  (scroll-bar-mode -1)
  (menu-bar-mode -1)
  (blink-cursor-mode -1)
  (setq-default cursor-in-non-selected-windows nil)
  (setq inhibit-startup-screen t
        ring-bell-function #'ignore)
  (if (require 'doom-themes nil t)
      (load-theme 'doom-one t)
    (load-theme 'modus-vivendi t))
  (when (find-font (font-spec :family "JetBrains Mono"))
    (set-frame-font (font-spec :family "JetBrains Mono" :size 13) nil t))
  (require 'agent-ui)
  (require 'agent-ui-parts)
  (require 'agent-workspace)
  (require 'agent-workspace-parts)
  (server-start)
  (agent-ui-mode 1)
  (agent-workspace-mode 1)
  (setq agent-ui-focus-questions nil
        ;; The app with every part, the room open under the stage.
        agent-workspace-room-shown t))

(defun media--place (frame &optional size)
  "FRAME at SIZE (default `media-size'), near its screen's top left, on top."
  (let ((size (or size media-size)))
    (pcase-let ((`(,x ,y ,width ,height) (frame-monitor-workarea frame)))
      (set-frame-parameter frame 'fullscreen nil)
      (set-frame-parameter frame 'z-group 'above)
      (set-frame-size frame (min (car size) (- width 80)) (min (cdr size) (- height 120)) t)
      (set-frame-position frame (+ x 40) (+ y 40))
      (select-frame-set-input-focus frame)
      (media--sleep 0.5))))

;; ====== CAPTURING ======
;; The frame's window captured (screencapture -l: its title bar too, no
;; shadow), by its macOS window number, asked of the window list (JavaScript
;; for Automation): Emacs's own `window-id' isn't it.

(defconst media--windows-script
  "ObjC.import('CoreGraphics');
function run(argv) {
  const list = ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly, 0));
  const lines = [];
  for (let i = 0; i < list.count; i++) {
    const w = ObjC.deepUnwrap(list.objectAtIndex(i));
    if (w.kCGWindowOwnerPID == argv[0]) {
      const b = w.kCGWindowBounds;
      lines.push([w.kCGWindowNumber, b.X, b.Y, b.Width, b.Height].join(' '));
    }
  }
  return lines.join('\\n');
}"
  "Prints this Emacs's windows: \"NUMBER X Y WIDTH HEIGHT\" a line each.")

(defun media--window-number (frame)
  "FRAME's macOS window number, or nil."
  (pcase-let* ((`(,left ,top ,right ,bottom) (frame-edges frame 'outer-edges))
               (windows
                (with-temp-buffer
                  (and (eql 0 (call-process "osascript" nil '(t nil) nil "-l" "JavaScript"
                                            "-e" media--windows-script (number-to-string (emacs-pid))))
                       (mapcar (lambda (line) (mapcar #'string-to-number (split-string line)))
                               (split-string (buffer-string) "\n" t))))))
    (car (or (seq-find (lambda (w) (equal (cdr w) (list left top (- right left) (- bottom top)))) windows)
             (and (= (length windows) 1) (car windows))))))

(defun media--capture (frame file)
  "Capture FRAME's window into FILE; non-nil if it was.
Captured into the temp folder first, then moved: FILE as it was, left
there when screencapture makes nothing (no Screen Recording permission),
isn't taken for this capture."
  (let ((number (media--window-number frame))
        (new (expand-file-name (file-name-nondirectory file) media-tmp)))
    (pcase-let ((`(,left ,top ,right ,bottom) (frame-edges frame 'outer-edges)))
      (redisplay t)
      (when (file-exists-p new) (delete-file new))
      (apply #'call-process "screencapture" nil nil nil
             (append '("-x" "-t" "png")
                     (if number
                         (list "-o" "-l" (number-to-string number))
                       (list "-R" (format "%d,%d,%d,%d" left top (- right left) (- bottom top))))
                     (list new)))
      (when (file-exists-p new)
        (rename-file new file t)
        t))))

(defun media-still (name scene &optional size)
  "Play SCENE (it returns a predicate: ready), capture it into NAME.png.
The scenes share one crew: nothing reset between them."
  (media--place (selected-frame) size)
  (let ((ready (funcall scene)))
    (unless (media--wait ready 40)
      (media--say "%s: not ready after 40 s, captured as it is" name))
    (media--sleep 1.5)
    (message nil)
    (let ((file (expand-file-name (concat name ".png") media-out)))
      (if (media--capture (selected-frame) file)
          (media--say "%s" file)
        (media--say "%s: not captured (the terminal needs the Screen Recording permission)" name))))
  (media--stop))

;; ====== THE CREW ======

(defconst media--stand-in (expand-file-name "tests/stand-in.el" media-root)
  "The stand-in agent.")

(defconst media--issues
  ;; id      title                                    type      labels            priority status        assignee blocker  epic
  '(("demo-1" "Lexer: strings with escapes"             "feature" ("build")          1 "in_progress" "ada"    nil      nil)
    ("demo-2" "Parser: recover after a missing brace"   "bug"     ("build")          1 "open"        nil      nil      "demo-7")
    ("demo-3" "Why does the REPL hang on paste?"        "bug"     ("investigation")  2 "in_progress" "sam"    nil      nil)
    ("demo-4" "Review ken's branch"                     "task"    ("review")         2 "open"        nil      nil      nil)
    ("demo-5" "Release 0.3"                             "task"    nil                2 "open"        nil      "demo-2" nil)
    ("demo-6" "Tokens for numbers"                      "feature" ("build")          2 "closed"      "ken"    nil      nil)
    ("demo-7" "Error recovery"                          "epic"    nil                2 "open"        nil      nil      nil)
    ("demo-8" "Errors point at their line"              "feature" ("build")          2 "open"        nil      nil      "demo-7"))
  "The crew's issues.")

(defconst media--files
  '(("README.md" . "# A small compiler\n\nThe crew's project.\n")
    ("src/lexer.el" . ";;; lexer.el --- the lexer -*- lexical-binding: t; -*-\n")
    ("src/parser.el" . ";;; parser.el --- the parser -*- lexical-binding: t; -*-\n"))
  "The project's files.")

(defvar media--crew nil "The crew's agents, as made.")
(defvar media--project nil "The crew's project.")

(defun media--run (program &rest args)
  "PROGRAM run with ARGS in this folder; an error saying why if it failed."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process program nil t nil args))
      (error "%s %s: %s" program (string-join args " ") (string-trim (buffer-string))))))

(defun media--write (dir file text)
  "Write TEXT to FILE in DIR."
  (let ((path (expand-file-name file dir))
        (coding-system-for-write 'utf-8-unix))
    (make-directory (file-name-directory path) t)
    (write-region text nil path nil 'silent)))

(defun media--jsonl ()
  "The issues as bd imports them: a line of JSON each."
  (mapconcat
   (lambda (issue)
     (seq-let (id title type labels priority status assignee blocker epic) issue
       (json-encode
        `((id . ,id) (title . ,title) (issue_type . ,type) (priority . ,priority) (status . ,status)
          (created_at . "2026-11-02T09:00:00Z") (updated_at . "2026-11-02T09:00:00Z")
          ,@(and (equal status "closed") `((closed_at . ,(format-time-string "%FT%TZ" nil t))))
          ,@(and assignee `((assignee . ,assignee)))
          ,@(and labels `((labels . ,(vconcat labels))))
          ,@(and (or blocker epic)
                 `((dependencies
                    . ,(vconcat (and blocker `(((issue_id . ,id) (depends_on_id . ,blocker) (type . "blocks"))))
                                (and epic `(((issue_id . ,id) (depends_on_id . ,epic) (type . "parent-child"))))))))))))
   media--issues "\n"))

(defun media--make-project ()
  "The crew's project: its files, committed; its issues, in Beads."
  (let* ((dir (file-name-as-directory (file-truename (expand-file-name "compiler/" media-tmp))))
         (default-directory dir))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (pcase-dolist (`(,file . ,text) media--files)
      (media--write dir file text))
    (media--run "git" "init" "-q" "-b" "main")
    (media--run "git" "add" ".")
    (media--run "git" "-c" "user.name=Example" "-c" "user.email=example@example.com"
                "commit" "-q" "-m" "A small compiler")
    (let ((issues (make-temp-file (expand-file-name "issues-" media-tmp) nil ".jsonl" (media--jsonl))))
      (media--run "bd" "init" "--quiet" "--skip-agents" "--prefix" "demo")
      (media--run "bd" "import" issues "--quiet"))
    dir))

(defun media--kind ()
  "The stand-in agent, an agent kind of the crew's (agent-shell's mock agent
running it)."
  (require 'agent-shell)
  (require 'agent-shell-mock-agent)
  (setq agent-shell-mock-agent-acp-command
        (list (expand-file-name invocation-name invocation-directory) "--batch" "-Q"
              (concat "--init-directory=" (expand-file-name "stand-in-home/" media-tmp))
              "-l" media--stand-in "-f" "mock-acp-main"))
  (setf (alist-get 'stand-in agent-workspace-kinds)
        (list :config #'agent-shell-mock-agent-make-agent-config :modes agent-workspace-modes :mode "auto")))

(defun media--commit (agent file text message)
  "A commit of AGENT's in its worktree: FILE with TEXT, MESSAGE."
  (let ((default-directory (agent-workspace-agent-worktree agent)))
    (media--write default-directory file text)
    (media--run "git" "add" file)
    (media--run "git" "-c" (concat "user.name=" (agent-workspace-agent-name agent)) "-c" "user.email=agent@example.com"
                "commit" "-q" "-m" message)))

(defun media--crew ()
  "The crew made, its app open, ada selected (see the top of this file)."
  (unless media--project
    (setq media--project (media--make-project))
    (media--kind)
    (let ((default-directory media--project)
          (agent-workspace-loop nil))
      (setq media--crew
            (list (agent-workspace-create :role "builder" :name "ada" :kind 'stand-in
                                          :issue "demo-1" :issue-title "Lexer: strings with escapes"
                                          :issue-type "feature")
                  (agent-workspace-create :role "investigator" :name "sam" :kind 'stand-in
                                          :issue "demo-3" :issue-title "Why does the REPL hang on paste?"
                                          :issue-type "bug" :prompt "Look into why the REPL hangs on paste")
                  (agent-workspace-create :role "builder" :name "ken" :kind 'stand-in
                                          :prompt "Tokens for numbers")))))
  (let ((default-directory media--project))
    (agent-workspace-open)
    (agent-workspace-select (car media--crew))))

(defun media--ready ()
  "Non-nil once the crew is as the scenes show it: ada working, sam's hand
raised, ken done."
  (pcase media--crew
    (`(,ada ,sam ,ken)
     (and (eq (agent-workspace-agent-state ada) 'working)
          (eq (agent-workspace-agent-state sam) 'hand)
          (memq (agent-workspace-agent-state ken) '(done desk))))))

(defun media--stop ()
  "Nothing of a scene left running but the crew.")

;; ====== THE SCENES ======

(defun media-scene-app ()
  "The crew's app: its issues, the stage, sam's raised hand."
  (media--crew)
  #'media--ready)

(defun media-scene-room ()
  "The room: what the crew did and said."
  (media--crew)
  (agent-workspace-view-room)
  #'media--ready)

(defun media-scene-branches ()
  "The branches waiting to be merged: ada's and ken's commits."
  (media--crew)
  (pcase-let ((`(,ada ,_ ,ken) media--crew))
    (unless (plist-get (symbol-plist 'media--crew) :committed)
      (put 'media--crew :committed t)
      (media--commit ada "src/lexer.el" ";;; lexer.el --- the lexer -*- lexical-binding: t; -*-\n;; Escapes read.\n"
                     "Lexer: escapes in strings")
      (media--commit ken "src/numbers.el" ";;; numbers.el --- number tokens -*- lexical-binding: t; -*-\n"
                     "Lexer: tokens for numbers")))
  (agent-workspace-branches)
  #'media--ready)

(defconst media-scenes
  '(("app" . media-scene-app) ("room" . media-scene-room) ("branches" . media-scene-branches))
  "The scenes, by name, in order.")

(defun media-run ()
  "Play the scenes MEDIA_SCENES names (all if empty), then quit."
  (media--setup)
  (let ((names (split-string (or (getenv "MEDIA_SCENES") "") " " t)))
    (pcase-dolist (`(,name . ,scene) media-scenes)
      (when (or (null names) (member name names))
        (condition-case err
            (media-still name scene)
          (error (media--say "%s: %s" name (error-message-string err)))))))
  (let ((agent-workspace-loop nil))
    (ignore-errors (agent-workspace-quit)))
  (kill-emacs 0))

(provide 'media)

;;; media.el ends here
