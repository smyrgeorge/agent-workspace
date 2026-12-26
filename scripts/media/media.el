;;; media.el --- The README's and the docs' screenshots  -*- lexical-binding: t; -*-

;;; Commentary:

;; Run by scripts/media.sh, in a GUI `emacs -Q' of its own (its own temp
;; folders: your Emacs and its settings aren't touched).  Each scene is
;; played in one frame, with a dark theme (doom-one if it's on the
;; load-path, `make media-deps' clones it; else modus-vivendi), then
;; captured with macOS's screencapture into OUT/NAME.png: the whole frame,
;; or the part of it the scene is about (the issues, the stage), cut out
;; with sips.
;;
;; A crew made here, offline: a small compiler project (a git repository in
;; the temp folder, its issues imported into Beads), three stand-in agents
;; (tests/stand-in.el: they speak ACP as Claude Code does, at no cost): ada,
;; a builder, on demo-1's branch, working; sam, an investigator, on demo-3,
;; its hand raised (it wants to run npm install); ken, a builder, its turn
;; done.  Its two weeks before are made up too, so that no panel is empty:
;; the issues closed each day, the crew's log (the agents' hours, their
;; turns' tokens and cost, the monitors' firings), the Activity panel's
;; feed (talk, messages between agents, issues, monitors), the project's
;; monitors (trusted).  Every name, path and identity in them is made up:
;; git and bd run as "Alex Example", the frame's title names no host.
;; scripts/media.sh runs it with none of your environment, its HOME a temp
;; folder: nothing of yours is read (your settings, git's, bd's and Dolt's,
;; your Beads database), and bd on the scenes' database alone (BEADS_DIR).
;; Needs bd and git.
;;
;; Scenes (MEDIA_SCENES picks some, space-separated; default all):
;;   app       the crew's app: its issues, the stage (a pane per agent),
;;             sam's raised hand: app.png
;;   issues    the issue list, its sections and their counts, demo-1 read
;;             below it: issues.png (the issues alone)
;;   stage     the stage: ada at work, her plan on her canvas, the other
;;             agents' bars, the pulse's, the monitors' and the Activity
;;             panel's: stage.png (the stage alone)
;;   pulse     the pulse's pane open on the stage, ada stalled: pulse.png
;;             (the stage alone)
;;   monitors  the monitors' pane open on the stage: monitors.png (the
;;             stage alone)
;;   activity  the Activity panel full size (V), a message in its compose
;;             line: activity.png (the stage alone)
;;   branches  the branches waiting to be merged (b): branches.png
;;   flow      the flow's pane open on the stage, one of its flows folded:
;;             flow.png (the stage alone).  Last: the project has flows from
;;             then on, their bar in no other scene.  Needs agent-workflow
;;             and yaml, which read them
;;
;; Its progress, lines starting with "media:", go to stderr.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'seq)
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

;; Nobody real in a screenshot: what git commits and bd files without a name
;; of its own (the project's first commit, its issues imported, a label
;; changed) is Alex Example's, not the user's (their login, their full name).
;; Each agent's bd runs as its name (BEADS_ACTOR, set by Agent workspace).
(setenv "GIT_AUTHOR_NAME" "Alex Example")
(setenv "GIT_AUTHOR_EMAIL" "alex@example.com")
(setenv "GIT_COMMITTER_NAME" "Alex Example")
(setenv "GIT_COMMITTER_EMAIL" "alex@example.com")
(setenv "BEADS_ACTOR" "alex")

(defvar media-root (expand-file-name "../../" (file-name-directory (or load-file-name buffer-file-name)))
  "The repository's folder.")

(defvar media-out (or (getenv "MEDIA_OUT") (expand-file-name "docs/images/" media-root))
  "Where the screenshots go.")

(defvar media-tmp (file-name-as-directory (or (getenv "MEDIA_TMP") (make-temp-file "agent-workspace-media-" t)))
  "This run's temp folder: its HOME and Emacs directory, the scenes' project.")

(defvar media-size '(1500 . 900)
  "The frame's text area in pixels: the app's issues and stage side by side,
narrow enough that GitHub shrinks the text little.")

(defvar media--now nil
  "When the scenes' made-up past ends: the crew's project made, a `float-time'.")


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

(defun media--shows-p (mode text)
  "Non-nil if a window shows a buffer in MODE whose text has TEXT."
  (seq-some (lambda (window)
              (with-current-buffer (window-buffer window)
                (and (derived-mode-p mode)
                     (save-excursion
                       (goto-char (point-min))
                       (search-forward text nil t)))))
            (window-list nil 'nomini)))

;; ====== THE LOOK ======

(defun media--setup ()
  "A dark theme, a coding font, a plain frame, nobody's name in it."
  (tool-bar-mode -1)
  (scroll-bar-mode -1)
  (menu-bar-mode -1)
  (blink-cursor-mode -1)
  (setq-default cursor-in-non-selected-windows nil)
  (setq inhibit-startup-screen t
        ring-bell-function #'ignore
        ;; Its title bar is captured: no host's name in it (Emacs's default
        ;; title says "GNU Emacs at HOST").
        frame-title-format "Agent workspace"
        icon-title-format "Agent workspace"
        user-full-name "Alex Example"
        user-mail-address "alex@example.com")
  (if (require 'doom-themes nil t)
      (load-theme 'doom-one t)
    (load-theme 'modus-vivendi t))
  (when (find-font (font-spec :family "JetBrains Mono"))
    (set-frame-font (font-spec :family "JetBrains Mono" :size 13) nil t))
  (require 'agent-ui)
  (require 'agent-ui-parts)
  (require 'agent-ui-dashboards)
  (require 'agent-workspace)
  (require 'agent-workspace-parts)
  (server-start)
  (agent-ui-mode 1)
  (agent-workspace-mode 1)
  (setq agent-ui-focus-questions nil))

(defun media--place (frame &optional size)
  "FRAME at SIZE (default `media-size'), near its screen's top left, on top.
Narrower than its screen; no taller than its bottom: a tall pane (the
pulse) shows as much as the screen holds."
  (let ((size (or size media-size)))
    (pcase-let ((`(,x ,y ,width ,height) (frame-monitor-workarea frame))
                (`(,_ ,outer-top ,_ ,outer-bottom) (frame-edges frame 'outer-edges)))
      (set-frame-parameter frame 'fullscreen nil)
      (set-frame-parameter frame 'z-group 'above)
      ;; Sized once, its room worked out first: macOS cuts a frame much
      ;; taller than the screen to fit, not one a little taller, whose part
      ;; past the screen's bottom isn't drawn (captured black); and a second
      ;; resize can leave its size in its title ("(179 × 53)").
      (set-frame-size frame (min (car size) (- width 80))
                      (min (cdr size)
                           (- height 40 (- outer-bottom outer-top (frame-text-height frame)) 4))
                      t)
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

(defun media--png-width (file)
  "FILE's width in pixels, read from its PNG header."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file nil 16 20)
    (seq-reduce (lambda (width byte) (+ (* width 256) byte)) (buffer-string) 0)))

(defun media--crop (frame file windows)
  "FILE, FRAME as captured, cut to the box around WINDOWS (sips).
Their edges are FRAME's points, from its native area's corner; the
capture's from its outer corner (its title bar), in pixels: as many per
point as its width says (2 on a Retina screen)."
  (pcase-let* ((`(,outer-left ,outer-top ,outer-right ,_) (frame-edges frame 'outer-edges))
               (`(,native-left ,native-top ,_ ,_) (frame-edges frame 'native-edges))
               (edges (mapcar #'window-pixel-edges windows))
               (left (apply #'min (mapcar #'car edges)))
               (top (apply #'min (mapcar #'cadr edges)))
               (right (apply #'max (mapcar #'caddr edges)))
               (bottom (apply #'max (mapcar (lambda (edge) (nth 3 edge)) edges)))
               (scale (/ (float (media--png-width file)) (- outer-right outer-left))))
    (cl-flet ((pixels (points) (number-to-string (round (* scale points)))))
      (media--run "sips" "--cropToHeightWidth" (pixels (- bottom top)) (pixels (- right left))
                  "--cropOffset" (pixels (+ (- native-top outer-top) top)) (pixels (+ (- native-left outer-left) left))
                  file))))

(defun media--capture (frame file &optional crop)
  "Capture FRAME's window into FILE; non-nil if it was.
CROP: a function of FRAME, the windows the image is cut to (all of it,
nil).  Captured into the temp folder first, then moved: FILE as it was,
left there when screencapture makes nothing (no Screen Recording
permission), isn't taken for this capture."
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
        (when-let* ((crop)
                    (windows (funcall crop frame)))
          (media--crop frame new windows))
        (rename-file new file t)
        t))))

(defun media-still (name scene &optional size crop)
  "Play SCENE (it returns a predicate: ready), capture it into NAME.png.
SIZE: the frame's (default `media-size'); CROP: a function of the frame,
the windows the image is cut to (see `media--capture').  The scenes share
one crew: nothing reset between them but what `media--stop' closes."
  (media--place (selected-frame) size)
  (let ((ready (funcall scene)))
    (unless (media--wait ready 40)
      (media--say "%s: not ready after 40 s, captured as it is" name))
    (media--sleep 1.5)
    (message nil)
    (let ((file (expand-file-name (concat name ".png") media-out)))
      (if (media--capture (selected-frame) file crop)
          (media--say "%s" file)
        (media--say "%s: not captured (the terminal needs the Screen Recording permission)" name))))
  (media--stop))

(defconst media--left-modes
  '(agent-workspace-issues-mode agent-workspace-reader-mode agent-workspace-minimap-mode)
  "The modes of the app's left column: the issues, an issue read, the minimap.")

(defun media--windows (frame modes &optional others)
  "FRAME's windows whose buffer is in one of MODES; OTHERS: in none of them."
  (seq-filter (lambda (window)
                (let ((in (memq (buffer-local-value 'major-mode (window-buffer window)) modes)))
                  (if others (not in) in)))
              (window-list frame 'nomini)))

(defun media--issues-windows (frame)
  "FRAME's issue list, and the issue read below it."
  (media--windows frame '(agent-workspace-issues-mode agent-workspace-reader-mode)))

(defun media--stage-windows (frame)
  "FRAME's stage, or what's in its place: every window but the left column's."
  (media--windows frame media--left-modes t))

;; ====== THE PROJECT ======

(defconst media--stand-in (expand-file-name "tests/stand-in.el" media-root)
  "The stand-in agent.")

(defconst media--unstick
  "You've shown no progress for half an hour. If a command of yours hangs, stop it and say why in the issue's notes; if you wait on something, say what, then go on with the rest of the issue."
  "What the monitor unstick sends: long enough to wrap in the monitors' pane.")

(defconst media--standup
  "Morning: say in a line what you hold, and what's in your way."
  "What the monitor standup sends.")

(defun media--files ()
  "The project's files, committed: its code, and its monitors."
  `(("README.md" . "# A small compiler\n\nThe crew's project.\n")
    ("src/lexer.el" . ";;; lexer.el --- the lexer -*- lexical-binding: t; -*-\n")
    ("src/parser.el" . ";;; parser.el --- the parser -*- lexical-binding: t; -*-\n")
    (".agent-workspace/monitors/unstick.el"
     . ,(format ";;; unstick.el --- Monitor: nudge a stalled agent -*- lexical-binding: t; -*-
\(agent-workspace-monitor
 :version 1
 :when (:stalled 30)
 :do (:send %S)
 :tries 3 :cooldown 15
 :then (:tell-user))
" media--unstick))
    (".agent-workspace/monitors/standup.el"
     . ,(format ";;; standup.el --- Monitor: the crew says where it is, each morning -*- lexical-binding: t; -*-
\(agent-workspace-monitor
 :version 1
 :when (:daily \"09:00\")
 :do (:send %S :to \"#all\"))
" media--standup))
    (".agent-workspace/monitors/hands.el"
     . ";;; hands.el --- Monitor: a hand left raised -*- lexical-binding: t; -*-
\(agent-workspace-monitor
 :version 1
 :when (:hand 15)
 :do (:tell-user))
")))

;; ====== ITS ISSUES ======
;; Times as `float-time's, made up back from `media--now'.

(defun media--ago (minutes)
  "MINUTES before `media--now'."
  (- media--now (* 60 minutes)))

(defun media--today (time)
  "TIME, or today's first minute if TIME is before it: closed today."
  (let ((day (decode-time media--now)))
    (max time (+ 60 (float-time (encode-time (list 0 0 0 (nth 3 day) (nth 4 day) (nth 5 day) nil -1 nil)))))))

(defun media--iso (time)
  "TIME as bd has it: \"2026-11-02T09:00:00Z\"."
  (format-time-string "%FT%TZ" time t))

(defun media--vary (n bound)
  "A number under BOUND made from N, the same for the same N."
  (mod (* (1+ n) 2654435761) bound))

(defun media--open-issues ()
  "The crew's issues now: in progress, ready, blocked, their epics, one
closed today; each a plist (see `media--issue-json')."
  (list
   (list :id "demo-1" :title "Lexer: strings with escapes" :type "feature" :labels '("build") :priority 1
         :status "in_progress" :assignee "ada" :epic "demo-9"
         :created (media--ago (* 26 60)) :started (media--ago 28)
         :description "Strings hold escapes: `\\n`, `\\t`, `\\\"`, `\\\\` and `\\u{...}`. The lexer reads each into the \
string's value, so the parser never sees a backslash.

An escape it doesn't know is an error at its column, as the lexer's other errors are."
         :acceptance "- [x] `\\n`, `\\t`, `\\\"` and `\\\\` read
- [x] A test for each
- [ ] `\\u{...}` read, up to 6 hex digits
- [ ] An unknown escape an error at its column"
         :notes (format "ada, %s: The simple escapes are read, a test each. `\\u{...}` next."
                        (format-time-string "%F" media--now)))
   ;; Its label given after it's imported, then changed: handed to the
   ;; reviewers and sent back (`media--make-project').
   (list :id "demo-2" :title "Parser: recover after a missing brace" :type "bug" :priority 1
         :status "open" :epic "demo-7" :created (media--ago (* 30 60)))
   (list :id "demo-3" :title "Why does the REPL hang on paste?" :type "bug" :labels '("investigation") :priority 2
         :status "in_progress" :assignee "sam" :created (media--ago 300) :started (media--ago 12))
   (list :id "demo-4" :title "Review the number tokens" :type "task" :labels '("review") :priority 2
         :status "open" :created (media--ago 32))
   (list :id "demo-5" :title "Release 0.3" :type "task" :priority 2 :status "open" :blocker "demo-2"
         :created (media--ago (* 3 24 60)))
   (list :id "demo-6" :title "Lexer: tokens for numbers" :type "feature" :labels '("build") :priority 2
         :status "closed" :assignee "ken" :epic "demo-9"
         :created (media--ago (* 28 60)) :started (media--ago 90) :closed (media--today (media--ago 30)))
   (list :id "demo-7" :title "Error recovery" :type "epic" :priority 2 :status "open"
         :created (media--ago (* 6 24 60)))
   (list :id "demo-8" :title "Errors point at their line" :type "feature" :labels '("build") :priority 2
         :status "open" :epic "demo-7" :created (media--ago (* 2 24 60)))
   (list :id "demo-9" :title "Lexer: every token" :type "epic" :priority 1 :status "open"
         :created (media--ago (* 13 24 60)))
   (list :id "demo-10" :title "Lexer: raw strings" :type "feature" :labels '("build") :priority 2
         :status "open" :epic "demo-9" :blocker "demo-1" :created (media--ago (* 26 60)))
   (list :id "demo-11" :title "Docs: the grammar in the README" :type "task" :labels '("docs") :priority 3
         :status "open" :created (media--ago (* 4 60)))))

(defconst media--done
  ;; title                                         label            who   days ago  epic
  '(("Parser: empty blocks"                        "build"          "ken" 0 nil)
    ("Why does the formatter drop a blank line?"   "investigation"  "sam" 0 nil)
    ("Lexer: identifiers with digits"              "build"          "ada" 0 "demo-9")
    ("Lexer: comments to the end of the line"      "build"          "ada" 1 "demo-9")
    ("Parser: precedence of unary minus"           "build"          "ken" 1 nil)
    ("Why do long files take seconds to parse?"    "investigation"  "sam" 1 nil)
    ("REPL: history kept across sessions"          "build"          "ken" 2 nil)
    ("Errors: a caret under the column"            "build"          "ada" 2 "demo-7")
    ("Lexer: unicode letters in identifiers"       "build"          "ada" 3 "demo-9")
    ("Parser: trailing commas in argument lists"   "build"          "ken" 3 nil)
    ("Why is the build slower on CI?"              "investigation"  "sam" 3 nil)
    ("Codegen: constants folded"                   "build"          "ken" 4 nil)
    ("Tests: a fixture per token type"             "build"          "ada" 5 nil)
    ("REPL: multi-line input"                      "build"          "ken" 6 nil)
    ("Parser: if without else"                     "build"          "ada" 6 nil)
    ("Why does the REPL print twice?"              "investigation"  "sam" 8 nil)
    ("Codegen: tail calls"                         "build"          "ken" 9 nil)
    ("Lexer: keywords as a table"                  "build"          "ada" 10 "demo-9")
    ("Parser: labelled loops"                      "build"          "ken" 11 nil)
    ("Errors: one message per missing brace"       "build"          "ada" 12 "demo-7"))
  "The issues the crew closed over its last two weeks, demo-20 on.
For the pulse: closed a day, how long they take, what they cost.")

(defun media--day-start (days)
  "When the crew opened DAYS days before `media--now': 15 hours before."
  (- media--now (* days 86400) (* 15 3600)))

(defun media--day-end (days)
  "When the crew closed DAYS days before `media--now': an hour before;
today, 5 minutes before."
  (- media--now (* days 86400) (if (zerop days) 300 3600)))

(defun media--done-issues ()
  "`media--done' as issues (see `media--issue-json'): a day's spread over
its hours, each claimed 20 to 60 minutes before it closed."
  (let ((n 0) (per-day (make-hash-table)))
    (mapcar (pcase-lambda (`(,title ,label ,who ,days ,epic))
              (let* ((j (cl-incf (gethash days per-day 0)))
                     (closed (min (+ (media--day-start days) (* j 4 3600)) (- (media--day-end days) 600)))
                     (closed (if (zerop days) (media--today closed) closed))
                     (started (- closed (* 60 (+ 20 (media--vary (+ n days) 40))))))
                (prog1 (list :id (format "demo-%d" (+ 20 n)) :title title :labels (list label) :priority 2
                             :type (if (string-prefix-p "Why " title) "bug" "feature")
                             :status "closed" :assignee who :epic epic
                             :created (- started (* 86400 (1+ (mod n 3)))) :started started :closed closed)
                  (cl-incf n))))
            media--done)))

(defun media--issues ()
  "Every issue of the crew's: those now, those closed before."
  (append (media--open-issues) (media--done-issues)))

(defun media--issue-json (issue)
  "ISSUE, a plist, as a line bd imports.
Its :id, :title, :type, :labels, :priority, :status, :assignee,
:description, :acceptance, :notes; :created, :started, :closed (times);
:blocker, the issue blocking it; :epic, its parent."
  (let ((id (plist-get issue :id))
        (blocker (plist-get issue :blocker))
        (epic (plist-get issue :epic))
        (last (or (plist-get issue :closed) (plist-get issue :started) (plist-get issue :created))))
    (json-encode
     `((id . ,id) (title . ,(plist-get issue :title)) (issue_type . ,(plist-get issue :type))
       (priority . ,(plist-get issue :priority)) (status . ,(plist-get issue :status))
       (created_at . ,(media--iso (plist-get issue :created))) (updated_at . ,(media--iso last))
       ,@(and (plist-get issue :started) `((started_at . ,(media--iso (plist-get issue :started)))))
       ,@(and (plist-get issue :closed) `((closed_at . ,(media--iso (plist-get issue :closed)))))
       ,@(and (plist-get issue :assignee) `((assignee . ,(plist-get issue :assignee))))
       ,@(and (plist-get issue :labels) `((labels . ,(vconcat (plist-get issue :labels)))))
       ,@(and (plist-get issue :description) `((description . ,(plist-get issue :description))))
       ,@(and (plist-get issue :acceptance) `((acceptance_criteria . ,(plist-get issue :acceptance))))
       ,@(and (plist-get issue :notes) `((notes . ,(plist-get issue :notes))))
       ,@(and (or blocker epic)
              `((dependencies
                 . ,(vconcat (and blocker `(((issue_id . ,id) (depends_on_id . ,blocker) (type . "blocks"))))
                             (and epic `(((issue_id . ,id) (depends_on_id . ,epic) (type . "parent-child"))))))))))))

;; ====== ITS PAST ======
;; What the crew's log and its Activity panel's feed hold as the crew opens
;; (.agent-shell/agent-workspace/log.jsonl, room.jsonl): made up, so the
;; pulse, the monitors and the feed show two weeks of a crew at work.

(defconst media--agents
  ;; name role   its hours, cycled: (STATE . MINUTES)..., an hour each
  '(("ada" "builder"
     ((working . 40) (desk . 5) (working . 15))
     ((working . 50) (hand . 4) (working . 6))
     ((working . 30) (done . 30)))
    ("sam" "investigator"
     ((working . 20) (hand . 12) (working . 18) (desk . 10))
     ((nap . 60))
     ((working . 45) (done . 15)))
    ("ken" "builder"
     ((working . 55) (done . 5))
     ((working . 25) (desk . 35))
     ((hand . 8) (working . 52))))
  "The crew's agents in its log: each one's name, role and hours.")

(defun media--issue-at (issues name time)
  "The issue of ISSUES agent NAME worked on at TIME: its id, or nil.
The next it closed after TIME, or the one it holds now: an issue's turns
are spread over the days before it closed, as a long one's are."
  (plist-get (car (seq-sort-by
                   (lambda (issue) (or (plist-get issue :closed) media--now)) #'<
                   (seq-filter (lambda (issue)
                                 (and (equal (plist-get issue :assignee) name)
                                      (plist-get issue :started)
                                      (<= time (or (plist-get issue :closed) media--now))))
                               issues)))
             :id))

(defun media--firing (monitor fired settled agent issue event try sent outcome)
  "MONITOR's firing at FIRED, its OUTCOME known at SETTLED, as the log keeps it.
For AGENT on ISSUE, on EVENT, its TRY; SENT, what it did (a plist,
`agent-workspace--monitor-sent's)."
  (append (list :time (round settled) :kind "monitor" :monitor monitor :fired (round fired)
                :agent agent :issue issue :event event :try try)
          sent
          (list :outcome outcome)))

(defun media--firings ()
  "The monitors' firings over the last two days, as the log keeps them."
  (let ((standup (let ((day (decode-time media--now)))
                   (float-time (encode-time (list 0 0 9 (nth 3 day) (nth 4 day) (nth 5 day) nil -1 nil))))))
    (when (> standup (- media--now 600))
      (setq standup (- standup 86400)))
    (list
     (media--firing "unstick" (media--ago (+ 1440 200)) (media--ago (+ 1440 185)) "sam" nil "stalled" 1
                    (agent-workspace--monitor-sent "sent sam" media--unstick) "still")
     (media--firing "unstick" (media--ago (+ 1440 185)) (media--ago (+ 1440 179)) "sam" nil "stalled" 2
                    (agent-workspace--monitor-sent "sent sam" media--unstick) "moved")
     (media--firing "hands" (media--ago (+ 1440 90)) (media--ago (+ 1440 90)) "ken" nil "hand" 1
                    (list :did "told you") "told")
     (media--firing "standup" standup (+ standup 5) nil nil "daily" nil
                    (agent-workspace--monitor-sent "sent ada, sam, ken" media--standup) "done")
     (media--firing "unstick" (media--ago 64) (media--ago 60) "ken" "demo-6" "stalled" 1
                    (agent-workspace--monitor-sent "sent ken" media--unstick) "moved"))))

(defun media--log (issues)
  "The crew's log over `agent-workspace-log-days', its ISSUES' turns in it:
entries (plists), oldest first.  Each day open 14 to 15 hours, each agent's
states hour by hour (`media--agents'), a turn's tokens and cost as it
ends, the monitors' firings."
  (let ((entries (media--firings)) (n 0))
    (dotimes (days (min 14 agent-workspace-log-days))
      (let ((start (media--day-start days))
            (end (media--day-end days)))
        (push (list :time (round start) :kind "open") entries)
        (push (list :time (round end) :kind "close") entries)
        (cl-loop for (name role . hours) in media--agents for a from 0
                 do (cl-loop for hour from 0 for at = (+ start (* hour 3600)) while (< at end)
                             do (let ((time at))
                                  (pcase-dolist (`(,state . ,minutes) (nth (mod (+ hour days a) (length hours)) hours))
                                    (when (< time end)
                                      (let ((issue (and (memq state '(working hand)) (media--issue-at issues name time)))
                                            (ended (min end (+ time (* 60 minutes)))))
                                        (push (list :time (round time) :kind "state" :agent name :role role
                                                    :state (symbol-name state) :issue issue)
                                              entries)
                                        ;; A turn's tokens and cost as it ends.
                                        (when (eq state 'working)
                                          (let ((tokens (+ 18000 (media--vary (cl-incf n) 60000))))
                                            (push (list :time (round ended) :kind "usage" :agent name :role role
                                                        :issue issue :tokens tokens)
                                                  entries)
                                            (push (list :time (round ended) :kind "usage" :agent name :role role
                                                        :issue issue :cost (/ (round (* tokens 0.0015)) 100.0)
                                                        :currency "USD")
                                                  entries)))
                                        (setq time ended)))))))))
    (seq-sort-by (lambda (entry) (plist-get entry :time)) #'< entries)))

(defun media--feed ()
  "The Activity panel's feed before the crew opens: entries (plists)."
  (cl-flet ((at (minutes) (format-time-string "%H:%M" (media--ago minutes))))
    (list
     (list :time (at 95) :kind "you" :to "ada" :text "Strings with escapes next, once ken's number tokens are in")
     (list :time (at 94) :kind "reply" :agent "ada" :text "On it after demo-6: I'll start from the token table ken leaves.")
     (list :time (at 90) :kind "issue" :agent "ken" :issue-id "demo-6" :text "claimed demo-6")
     (list :time (at 64) :kind "monitor" :monitor "unstick" :agent "ken" :to "ken"
           :text (format "ken stalled 31m: %s (try 1 of 3)"
                         (plist-get (agent-workspace--monitor-sent "sent ken" media--unstick) :did)))
     (list :time (at 60) :kind "monitor" :monitor "unstick" :agent "ken" :text "ken moved, 4m after")
     (list :time (at 41) :kind "event" :agent "ken" :to "ada" :issue "demo-6"
           :text "Number tokens are in: next-token returns them. The token table is yours.")
     (list :time (at 41) :kind "event-done" :agent "ken" :to "ada" :text "delivered to ada")
     (list :time (at 39) :kind "event" :agent "ada" :to "ken" :issue "demo-1"
           :text "Does next-token take the minus before a number, or does the parser?")
     (list :time (at 39) :kind "event-done" :agent "ada" :to "ken" :text "delivered to ken")
     (list :time (at 37) :kind "event" :agent "ken" :to "ada" :issue "demo-6"
           :text "The parser: the minus is a token of its own.")
     (list :time (at 37) :kind "event-done" :agent "ken" :to "ada" :text "delivered to ada")
     (list :time (at 30) :kind "issue" :agent "ken" :issue-id "demo-6" :text "closed demo-6")
     (list :time (at 28) :kind "issue" :agent "ada" :issue-id "demo-1" :text "claimed demo-1")
     (list :time (at 13) :kind "you" :to "sam" :text "Look into why the REPL hangs on paste")
     (list :time (at 12) :kind "issue" :agent "sam" :issue-id "demo-3" :text "claimed demo-3"))))

(defun media--write-lines (file entries)
  "ENTRIES (plists) into FILE, a line of JSON each.
Each line ends with a newline: what the crew appends starts a line of its own."
  (media--write (file-name-directory file) (file-name-nondirectory file)
                (mapconcat (lambda (entry)
                             (concat (decode-coding-string
                                      (json-serialize (cl-loop for (key value) on entry by #'cddr
                                                               unless (null value) append (list key value)))
                                      'utf-8 t)
                                     "\n"))
                           entries "")))

;; ====== THE CREW ======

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

(defun media--as (name program &rest args)
  "PROGRAM run with ARGS as NAME: its bd (BEADS_ACTOR) and git identity."
  (let ((process-environment
         (append (list (concat "BEADS_ACTOR=" name)
                       (concat "GIT_AUTHOR_NAME=" name) (concat "GIT_COMMITTER_NAME=" name)
                       "GIT_AUTHOR_EMAIL=agent@example.com" "GIT_COMMITTER_EMAIL=agent@example.com")
                 process-environment)))
    (apply #'media--run program args)))

(defun media--make-project ()
  "The crew's project: its files and monitors, committed and trusted; its
issues in Beads, a comment and a hand-back among them; its log and feed."
  (let* ((dir (file-name-as-directory (file-truename (expand-file-name "compiler/" media-tmp))))
         (default-directory dir)
         (issues (media--issues)))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory dir t)
    (pcase-dolist (`(,file . ,text) (media--files))
      (media--write dir file text))
    (media--run "git" "init" "-q" "-b" "main")
    (media--run "git" "add" ".")
    (media--run "git" "commit" "-q" "-m" "A small compiler")
    (dolist (file (directory-files (expand-file-name ".agent-workspace/monitors/" dir) t "\\.el\\'"))
      (agent-ui-dashboard-trust file))
    (let ((file (make-temp-file (expand-file-name "issues-" media-tmp) nil ".jsonl"
                                (mapconcat #'media--issue-json issues "\n"))))
      (media--run "bd" "init" "--quiet" "--skip-agents" "--prefix" "demo")
      ;; Every bd the scenes run on this database, wherever it runs from.
      (setenv "BEADS_DIR" (expand-file-name ".beads" dir))
      (media--run "bd" "import" file "--quiet"))
    (media--as "ken" "bd" "comment" "demo-1" "Number tokens are in (demo-6): next-token returns them. Strings come next in the token table.")
    ;; demo-2 for the builders, handed to the reviewers, then sent back: the
    ;; pulse's Sent back, from bd's history's label events.  A second apart:
    ;; their times are to the second, and their order is theirs.
    (media--as "alex" "bd" "update" "demo-2" "--add-label" "build")
    (sleep-for 1.1)
    (media--as "ken" "bd" "update" "demo-2" "--remove-label" "build" "--add-label" "review")
    (sleep-for 1.1)
    (media--as "alex" "bd" "update" "demo-2" "--remove-label" "review" "--add-label" "build")
    (media--write-lines (expand-file-name ".agent-shell/agent-workspace/log.jsonl" dir) (media--log issues))
    (media--write-lines (expand-file-name ".agent-shell/agent-workspace/room.jsonl" dir) (media--feed))
    dir))

(defun media--kind ()
  "The stand-in agent, an agent kind of the crew's (agent-shell's mock agent
running it)."
  (require 'agent-shell)
  (require 'agent-shell-mock-agent)
  ;; Its banner's last lines show above a session in a tall pane, cut.
  (setq agent-shell-show-welcome-message nil)
  (setq agent-shell-mock-agent-acp-command
        (list (expand-file-name invocation-name invocation-directory) "--batch" "-Q"
              (concat "--init-directory=" (expand-file-name "stand-in-home/" media-tmp))
              "-l" media--stand-in "-f" "mock-acp-main"))
  (setf (alist-get 'stand-in agent-workspace-kinds)
        (list :config #'agent-shell-mock-agent-make-agent-config :modes agent-workspace-modes :mode "auto")))

(defun media--commit (agent file text message)
  "A commit of AGENT's in its worktree: FILE with TEXT, MESSAGE."
  (let ((default-directory (agent-workspace-agent-worktree agent))
        (name (agent-workspace-agent-name agent)))
    (media--write default-directory file text)
    (media--run "git" "add" file)
    (media--as name "git" "commit" "-q" "-m" message)))

(defun media--crew ()
  "The crew made, its app open, ada selected (see the top of this file)."
  (unless media--project
    (setq media--now (float-time)
          media--project (media--make-project))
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

(defun media--plan (agent)
  "AGENT's plan on its canvas, as an agent shows its issue's: steps, one running."
  (agent-ui-show '(:type "steps" :id "plan" :title "demo-1 · Lexer: strings with escapes"
                   :steps ((:name "Read the lexer and its tests" :status "done")
                           (:name "\\n, \\t, \\\" and \\\\ read" :status "done" :detail "4 tests")
                           (:name "\\u{...} read, up to 6 hex digits" :status "running")
                           (:name "An unknown escape an error at its column")
                           (:name "The whole suite")))
                 :canvas (agent-ui-session-name (agent-workspace-agent-buffer agent))))

(defun media--canvas-shown-p (agent)
  "Non-nil if AGENT's canvas is in a window."
  (when-let* ((session (agent-workspace-agent-buffer agent))
              (canvas (get-buffer (agent-ui-canvas-buffer-name (agent-ui-session-name session)))))
    (get-buffer-window canvas)))

(defun media--stalled (agent)
  "AGENT stalled 25 minutes, as the pulse tells it: no tool call, no change
of state and no commit for so long (its worktree's HEAD's reflog as old)."
  (let ((since (- (float-time) (* 25 60))))
    (puthash agent (plist-put (agent-workspace--stalls-get agent) :heard since)
             agent-workspace--stalls-progress)
    (let ((default-directory (agent-workspace-agent-worktree agent)))
      (set-file-times (car (process-lines "git" "rev-parse" "--path-format=absolute" "--git-path" "logs/HEAD"))
                      (seconds-to-time since)))))

(defun media--pulse-read-p ()
  "Non-nil once the pulse's pane shows all it read: Sent back's history too."
  (and (media--shows-p 'agent-workspace-pulse-mode "Cost per issue")
       (media--shows-p 'agent-workspace-pulse-mode "Sent back · the last")
       (not (media--shows-p 'agent-workspace-pulse-mode "reading bd's history"))))

(defun media--draft (text)
  "TEXT in the Activity panel's compose line, not sent."
  (with-current-buffer (agent-workspace--compose-buffer media--project)
    (erase-buffer)
    (insert text)))

(defun media--stop ()
  "What a scene opened that the next one wouldn't close: the issue read."
  (when-let* ((media--project)
              (reader (agent-workspace--reader-find media--project)))
    (kill-buffer reader)))

;; ====== THE SCENES ======

(defun media-scene-app ()
  "The crew's app: its issues, the stage, sam's raised hand."
  (media--crew)
  #'media--ready)

(defun media-scene-issues ()
  "The issue list, its sections and their counts; demo-1 read below it."
  (media--crew)
  (agent-workspace--reader-show media--project "demo-1")
  (lambda () (and (media--ready)
                  (media--shows-p 'agent-workspace-reader-mode "epic 9")
                  (media--shows-p 'agent-workspace-reader-mode "Acceptance")
                  (media--shows-p 'agent-workspace-reader-mode "Story"))))

(defun media-scene-stage ()
  "The stage: ada at work, her plan on her canvas, the bars after hers."
  (media--crew)
  (media--plan (car media--crew))
  (lambda () (and (media--ready) (media--canvas-shown-p (car media--crew)))))

(defun media-scene-pulse ()
  "The pulse's pane open on the stage, ada stalled."
  (media--crew)
  (media--stalled (car media--crew))
  (agent-workspace-pulse-open)
  (lambda () (and (media--ready) (media--pulse-read-p))))

(defun media-scene-monitors ()
  "The monitors' pane open on the stage: each monitor, the recent firings."
  (media--crew)
  (agent-workspace--monitors-open (agent-workspace--app media--project) t)
  (lambda () (and (media--ready) (media--shows-p 'agent-workspace-monitors-mode "Recent firings"))))

(defun media-scene-activity ()
  "The Activity panel full size: what the crew did and said, a message
being written."
  (media--crew)
  (agent-workspace-activity-pane-full)
  (media--draft "#ken demo-2 is yours once the lexer's tests pass")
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
  (lambda () (and (media--ready) (media--shows-p 'agent-workspace-branches-mode "cleanly"))))

(defconst media--flows
  '(("change" . "name: change
description: A change to the compiler, up to its merge.
jobs:
  build:
    role: builder
  review:
    needs: build
    role: reviewer
  approve:
    needs: review
    role: user
    outcomes:
      approved: continue
      changes: rerun build
  merge:
    needs: approve
    role: reviewer
")
    ("question" . "name: question
description: Something odd, looked into.
jobs:
  investigate:
    role: investigator
    outcomes:
      fix: flow change build
      answered: end
")
    ("release" . "name: release
description: A version, out.
jobs:
  cut:
    role: builder
  announce:
    needs: cut
    role: user
"))
  "The project's flows, in the scene of them: a name, its file's text.")

(defconst media--flow-moves
  '(("demo-1" ("flow:change") (28 "ada" claimed))
    ("demo-2" ("flow:change") (300 "ken" claimed) (200 "ken" "+review" "-build")
     (150 "alex" "+step:approve") (45 "alex" "-step:approve" "-review" "+build"))
    ("demo-3" ("flow:question") (12 "sam" claimed))
    ("demo-4" ("flow:change" "step:review") (90 "ken" claimed) (32 "ken" "+review" "+step:review" "-build"))
    ("demo-5" ("flow:release" "step:announce") (400 "ken" claimed) (75 "ken" "+step:announce"))
    ("demo-8" ("flow:change" "review" "step:approve") (600 "ken" claimed) (400 "ken" "+review" "-build")
     (130 "alex" "+step:approve")))
  "The issues put in a flow: each its labels to add, then how it came there.
\(MINUTES-AGO WHO WHAT...) a move, WHAT claimed, \"+LABEL\" or \"-LABEL\".")

(defun media--flow-history (id)
  "ID's history as bd has it, made up from `media--flow-moves', newest first.
bd's own says all of it happened just now."
  (let* ((moves (cddr (assoc id media--flow-moves)))
         (flow (car (cadr (assoc id media--flow-moves))))
         (first (if (equal id "demo-3") "+investigation" "+build"))
         (events nil))
    (pcase-dolist (`(,minutes ,who . ,whats) (cons (list (+ 60 (caar moves)) "alex" 'created (concat "+" flow) first) moves))
      (dolist (what whats)
        (push `((actor . ,who) (created_at . ,(media--iso (media--ago minutes)))
                ,@(pcase what
                    ('created '((event_type . "created") (new_value . "")))
                    ('claimed `((event_type . "claimed")
                                (new_value . ,(json-encode `((assignee . ,who) (status . "in_progress"))))))
                    ((pred (string-prefix-p "+"))
                     `((event_type . "label_added") (comment . ,(concat "Added label: " (substring what 1)))))
                    (_ `((event_type . "label_removed") (comment . ,(concat "Removed label: " (substring what 1)))))))
              events)))
    events))

(defun media-scene-flow ()
  "The flow's pane open on the stage: what waits for you, one flow folded."
  (media--crew)
  (pcase-dolist (`(,name . ,text) media--flows)
    (media--write media--project (concat ".agent-workspace/flows/" name ".yml") text))
  (pcase-dolist (`(,id ,labels . ,_) media--flow-moves)
    (let ((default-directory media--project))
      (apply #'media--as "alex" "bd" "update" id (seq-mapcat (lambda (label) (list "--add-label" label)) labels))))
  (let ((default-directory media--project))
    (media--as "alex" "bd" "update" "demo-8" "--remove-label" "build"))
  (advice-add 'agent-workspace--bd :around
              (lambda (bd project args callback &rest more)
                (apply bd project args
                       (if (and (equal (car args) "history") (assoc (cadr args) media--flow-moves))
                           (lambda (json) (funcall callback (if (eq json 'error) json (media--flow-history (cadr args)))))
                         callback)
                       more))
              '((name . media-flow)))
  ;; At work first: her state's change is progress.
  (media--wait #'media--ready 20)
  (media--stalled (car media--crew))
  (puthash media--project (list "release" 'outside) agent-workspace--flow-pane-folded)
  (agent-workspace--issues-refresh media--project)
  (media--wait (lambda () (agent-workspace-flows media--project)) 10)
  (agent-workspace--flow-pane-open (agent-workspace--app media--project) t)
  (lambda () (and (media--ready)
                  (media--shows-p 'agent-workspace-flow-mode "Waiting for you · 2")
                  ;; Every history in.
                  (not (media--shows-p 'agent-workspace-flow-mode "…")))))

(defconst media-scenes
  '(("app" media-scene-app)
    ("issues" media-scene-issues :crop media--issues-windows)
    ("stage" media-scene-stage :crop media--stage-windows)
    ("pulse" media-scene-pulse :size (1500 . 1500) :crop media--stage-windows)
    ("monitors" media-scene-monitors :size (1500 . 1100) :crop media--stage-windows)
    ("activity" media-scene-activity :crop media--stage-windows)
    ("branches" media-scene-branches)
    ("flow" media-scene-flow :size (1500 . 720) :crop media--stage-windows))
  "The scenes, in order: (NAME SCENE :size SIZE :crop CROP) each.
SIZE: the frame's, if not `media-size'; CROP, a function of the frame:
the windows the image is cut to (see `media--capture').")

(defun media-run ()
  "Play the scenes MEDIA_SCENES names (all if empty), then quit."
  (media--setup)
  (let ((names (split-string (or (getenv "MEDIA_SCENES") "") " " t)))
    (pcase-dolist (`(,name ,scene . ,keys) media-scenes)
      (when (or (null names) (member name names))
        (condition-case err
            (media-still name scene (plist-get keys :size) (plist-get keys :crop))
          (error (media--say "%s: %s" name (error-message-string err)))))))
  (let ((agent-workspace-loop nil))
    (ignore-errors (agent-workspace-quit)))
  (kill-emacs 0))

(provide 'media)

;;; media.el ends here
