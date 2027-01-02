;;; agent-workspace-app-theme-tests.el --- Tests for Agent workspace: the app in a new theme  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-app-theme.el: every part of the app drawn again in a new
;; theme's colours, by nothing but the theme's change.  Each part's own colours
;; (not its faces': they follow by themselves) before and after a switch
;; between two themes that share none: its avatars as in the GUI.  A part
;; hidden meanwhile; each drawn once; the places kept.  The issue list's own is
;; in agent-workspace-app-tests.el.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== TWO THEMES ======

(defconst agent-workspace-test-theme--faces
  (append '(default shadow error warning success link font-lock-keyword-face font-lock-string-face
            agent-workspace-coordinator agent-workspace-step-yellow agent-workspace-step-orange
            agent-workspace-step-violet agent-workspace-step-green agent-workspace-step-to-do)
          (mapcar (lambda (name) (intern (concat "ansi-color-" name)))
                  '("black" "red" "green" "yellow" "blue" "magenta" "cyan" "white"))
          (mapcar (lambda (name) (intern (concat "agent-workspace-colour-" name)))
                  '("orange" "violet" "teal")))
  "The faces the tests' themes set.")

(defun agent-workspace-test-theme--declare (theme background base)
  "THEME declared: on BACKGROUND, each face a colour of its own from BASE on.
BASE, a number: the first one's red, green and blue."
  (custom-declare-theme theme nil)
  (apply #'custom-theme-set-faces theme
         (cl-loop for face in agent-workspace-test-theme--faces
                  for i from 0
                  for colour = (format "#%06x" (+ base (* i #x010203)))
                  collect `(,face ((t :foreground ,colour ,@(and (eq face 'default) (list :background background))))))))

(agent-workspace-test-theme--declare 'agent-workspace-test-dark "#101418" #xb0a090)
(agent-workspace-test-theme--declare 'agent-workspace-test-light "#f8f4f0" #x302010)

(defun agent-workspace-test-theme--switch ()
  "From the dark theme to the light one, as `load-theme' does: what it runs."
  (disable-theme 'agent-workspace-test-dark)
  (enable-theme 'agent-workspace-test-light)
  (agent-workspace-test-due-timers))

;; ====== HELPERS ======

(defun agent-workspace-test-theme--colours (text)
  "The colours in TEXT itself: its faces' hex ones, its images'.
A named face's only if it's named for its colour."
  (let ((found nil) (pos 0) (case-fold-search t))
    (cl-labels ((look (value)
                  (cond ((stringp value)
                         (let ((from 0))
                           (while (string-match "#[0-9a-f]\\{6\\}\\b" value from)
                             (push (downcase (match-string 0 value)) found)
                             (setq from (match-end 0)))))
                        ((and value (symbolp value))
                         (when (string-match "\\`agent-workspace-readable-\\([0-9a-f]+\\)\\'" (symbol-name value))
                           (push (concat "#" (downcase (match-string 1 (symbol-name value)))) found)))
                        ((consp value) (look (car value)) (look (cdr value))))))
      (while (< pos (length text))
        (look (get-text-property pos 'face text))
        (look (get-text-property pos 'display text))
        (setq pos (next-property-change pos text (length text)))))
    (sort (seq-uniq found) #'string<)))

(defun agent-workspace-test-theme--drawn (buffer)
  "BUFFER's text as it's drawn."
  (with-current-buffer buffer (buffer-string)))

(defun agent-workspace-test-theme--header (buffer)
  "BUFFER's window's header line, as redisplay makes it."
  (let ((window (get-buffer-window buffer)))
    (with-selected-window window
      (let ((format (or (window-parameter window 'header-line-format) header-line-format)))
        (should (eq (car-safe format) :eval))
        (eval (cadr format) t)))))

(defmacro agent-workspace-test-theme (name &rest body)
  "BODY in a new project NAME (`project'), in the dark theme, as in a GUI.
A crew of ada, orange and working, and ken, blue; its app (`app') open in
a frame 220x60 with every bar and the minimap; a flow and a monitor; an
issue of ada's in the list; a post in the room.  Agents' sessions plain
buffers; bd not run."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (file-name-as-directory
                      (file-truename (agent-workspace-test-tmp-file ,(concat "awth/" name "/")))))
            (default-directory project)
            (trust (agent-workspace-test-tmp-file ,(format "awth-trust/%s.eld" name)))
            (agent-ui-trust-file trust)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--pulse-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--flow-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--monitors-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--activity-pane-opened (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--flow-pane-folded (make-hash-table :test #'equal))
            (agent-workspace--sidebar-projects (make-hash-table :test #'equal))
            (agent-workspace--sidebar-timers (make-hash-table :test #'equal))
            (agent-workspace--sidebar-stale (make-hash-table :test #'equal))
            (agent-workspace--monitors (make-hash-table :test #'equal))
            (agent-workspace--logs (make-hash-table :test #'equal))
            (agent-workspace--activity-pane-shown t)
            (agent-workspace--theme-timer nil)
            (agent-workspace-loop nil)
            (agent-workspace-pulse t)
            (agent-workspace-monitors-bar t)
            (agent-workspace-minimap t))
       (agent-workspace-test--call "git" "init" "-q" "-b" "main")
       (agent-workspace-test-git-user)
       (agent-workspace-test--call "git" "commit" "-q" "--allow-empty" "-m" "first")
       (let ((file (expand-file-name ".agent-workspace/monitors/standup.el" project)))
         (make-directory (file-name-directory file) t)
         (with-temp-file file
           (insert "(agent-workspace-monitor :when (:daily \"09:00\") :do (:send \"What are you on?\" :to \"ada\"))"))
         (agent-ui-dashboard-trust file))
       (agent-workspace-test-frame-size 220 60)
       (cl-letf (((symbol-function 'agent-workspace-flows) (lambda (&optional _) agent-workspace-test-flows--data))
                 ((symbol-function 'agent-workspace--bd) #'ignore)
                 ((symbol-function 'agent-workspace--start)
                  (lambda (agent)
                    (let ((buffer (get-buffer-create (agent-workspace-buffer-name agent))))
                      (with-current-buffer buffer (setq agent-workspace--agent agent))
                      (setf (agent-workspace-agent-buffer agent) buffer
                            (agent-workspace-agent-state agent) 'desk)
                      (agent-workspace--changed agent 'session)
                      buffer)))
                 ((symbol-function 'agent-workspace--stop)
                  (lambda (agent state &rest _)
                    (when (buffer-live-p (agent-workspace-agent-buffer agent))
                      (kill-buffer (agent-workspace-agent-buffer agent)))
                    (setf (agent-workspace-agent-buffer agent) nil
                          (agent-workspace-agent-state agent) state)
                    nil))
                 ((symbol-function 'agent-workspace--issues-refresh) #'ignore)
                 ;; Colours as they are (batch Emacs takes the nearest of 8),
                 ;; the avatars images.
                 ((symbol-function 'color-name-to-rgb)
                  (lambda (colour &rest _)
                    (mapcar (lambda (part) (/ part 65535.0)) (color-values-from-color-spec colour))))
                 ((symbol-function 'agent-workspace--graphic-p) #'always)
                 ((symbol-function 'image-type-available-p) #'always)
                 ((symbol-function 'agent-ui-svg-image)
                  (lambda (svg) (list 'image :type 'svg :data (agent-ui-svg-string svg)))))
         (unwind-protect
             (progn
               (enable-theme 'agent-workspace-test-dark)
               (let ((ada (agent-workspace-create :role "builder" :name "ada" :colour "orange"))
                     (ken (agent-workspace-create :role "reviewer" :name "ken" :colour "blue")))
                 (ignore ken)
                 (setf (agent-workspace-agent-state ada) 'working))
               (let ((app (agent-workspace-open t)))
                 (ignore app)
                 (with-current-buffer (agent-workspace--issues-buffer project)
                   (setq agent-workspace--issues-prefix "p-"
                         agent-workspace--issues-data
                         (agent-workspace--issues-parse
                          project (let ((issue '((id . "p-1") (title . "Fix the lexer") (status . "in_progress")
                                                 (issue_type . "bug") (priority . 1) (assignee . "ada")
                                                 (labels . ("builder" "flow:ticket")))))
                                    (list :all (list issue) :ready nil :done nil)))))
                 (agent-workspace-room-post project :kind 'note :agent "ada" :text "On the lexer")
                 (agent-workspace--redraw app)
                 (agent-workspace-test-due-timers)
                 ,@body))
           (disable-theme 'agent-workspace-test-dark)
           (disable-theme 'agent-workspace-test-light)
           (when (timerp agent-workspace--theme-timer) (cancel-timer agent-workspace--theme-timer))
           (dolist (project (hash-table-keys agent-workspace--apps))
             (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (agent-workspace--monitors-stop project)
           (set-frame-parameter nil 'agent-workspace nil))))))

(defun agent-workspace-test-theme--follows (&rest parts)
  "Each of PARTS, (NAME . FUNCTION giving its text), in the new theme's colours.
Coloured before; after the theme's change, coloured, in none of the old."
  (let ((before (mapcar (lambda (part) (agent-workspace-test-theme--colours (funcall (cdr part)))) parts)))
    (agent-workspace-test-theme--switch)
    (cl-loop for (name . text) in parts
             for old in before
             for new = (agent-workspace-test-theme--colours (funcall text))
             do (ert-info ((format "%s: %S, then %S" name old new))
                  (should old)
                  (should new)
                  (should-not (seq-intersection old new))))))

(defun agent-workspace-test-theme--part (name buffer &optional header)
  "BUFFER's text as a part NAME for `agent-workspace-test-theme--follows'.
HEADER: its header line's."
  (cons name (lambda () (if header
                            (agent-workspace-test-theme--header buffer)
                          (agent-workspace-test-theme--drawn buffer)))))

;; ====== EACH PART ======

(ert-deftest agent-workspace-app-theme/the-bars ()
  "Every bar folded on the stage: an agent's, the pulse's, the flow's, the
monitors' and the Activity panel's."
  (agent-workspace-test-theme "bars"
    (agent-workspace-select (agent-workspace-agent "ken" project) t)
    (let ((bars (seq-filter (lambda (buffer) (eq (buffer-local-value 'major-mode buffer) 'agent-workspace-bar-mode))
                            (mapcar #'window-buffer (window-list nil 'nomini)))))
      (should (= (length bars) 5))
      (apply #'agent-workspace-test-theme--follows
             (mapcar (lambda (bar) (agent-workspace-test-theme--part (buffer-name bar) bar)) bars)))))

(ert-deftest agent-workspace-app-theme/an-agent-in-its-shade ()
  "An agent already there, its colour one of our own, is drawn in its shade
for the new theme: worked out before the app is drawn again."
  (agent-workspace-test-theme "shade"
    (let ((user-emacs-directory (file-name-as-directory (make-temp-file "shades" t)))
          (ivan (agent-workspace-create :role "builder" :name "ivan" :colour "pink")))
      (setf (agent-workspace-agent-state ivan) 'working)
      (agent-workspace--redraw app)
      (unwind-protect
          (let ((drawn (lambda ()
                         (agent-workspace-test-theme--colours
                          (mapconcat (lambda (window) (agent-workspace-test-theme--drawn (window-buffer window)))
                                     (window-list) ""))))
                (fixed (face-foreground 'agent-workspace-colour-pink nil t)))
            (should (member fixed (funcall drawn)))
            (cl-letf (((symbol-function 'display-color-cells) (lambda (&rest _) 16777216)))
              (agent-workspace-test-theme--switch)
              (let ((shade (face-foreground 'agent-workspace-colour-pink nil t)))
                (should-not (equal shade fixed))
                (should (member shade (funcall drawn)))
                (should-not (member fixed (funcall drawn))))))
        (agent-workspace--shades-use nil)))))

(ert-deftest agent-workspace-app-theme/the-open-session-s-header-line ()
  "The open pane's header line, its agent's line kept as made."
  (agent-workspace-test-theme "header"
    (let ((ada (agent-workspace-agent "ada" project)))
      (agent-workspace-select ada t)
      (agent-workspace-test-theme--follows
       (agent-workspace-test-theme--part "header" (agent-workspace-agent-buffer ada) t)))))

(ert-deftest agent-workspace-app-theme/the-pulse ()
  "The pulse's pane, the same figures in it, and its header line."
  (agent-workspace-test-theme "pulse"
    (agent-workspace--pulse-open app)
    (let ((pane (agent-workspace--pulse-buffer project)))
      (agent-workspace-test-theme--follows (agent-workspace-test-theme--part "pane" pane)
                                           (agent-workspace-test-theme--part "header" pane t)))))

(ert-deftest agent-workspace-app-theme/the-flow ()
  "The flow's pane, the same figures in it, and its header line."
  (agent-workspace-test-theme "flow"
    (agent-workspace--flow-pane-open app)
    (let ((pane (agent-workspace--flow-pane-buffer project)))
      (agent-workspace-test-theme--follows (agent-workspace-test-theme--part "pane" pane)
                                           (agent-workspace-test-theme--part "header" pane t)))))

(ert-deftest agent-workspace-app-theme/the-monitors-header-line ()
  "The monitors' pane's header line (its text is in faces)."
  (agent-workspace-test-theme "monitors"
    (agent-workspace--monitors-open app)
    (agent-workspace-test-theme--follows
     (agent-workspace-test-theme--part "header" (agent-workspace--monitors-buffer project) t))))

(define-derived-mode agent-workspace-test-theme-gauges-mode special-mode "Gauges"
  "An extension's pane.")

(ert-deftest agent-workspace-app-theme/an-extension-s-pane ()
  "An extension's pane, its components the same, and its header line: drawn
again, and folded meanwhile, as it's opened."
  (agent-workspace-test-theme "extra"
    (unwind-protect
        (progn
          (agent-workspace-pane-add 'gauges
            :title "Gauges" :icon "G" :mode 'agent-workspace-test-theme-gauges-mode :key "H" :command 'ignore :label "the gauges"
            :line (lambda (_project) '("3 up" . nil))
            :components (lambda (_project _ctx) (list (list :type "text" :text "up"))))
          (agent-workspace--extra-open app 'gauges)
          (let ((pane (agent-workspace--extra-buffer project 'gauges))
                (drawn 0)
                (render (symbol-function 'agent-ui-render)))
            (cl-letf (((symbol-function 'agent-ui-render)
                       (lambda (component &rest args)
                         (when (equal (plist-get component :text) "up") (cl-incf drawn))
                         (apply render component args))))
              (agent-workspace-test-theme--follows (agent-workspace-test-theme--part "header" pane t))
              (should (= drawn 1))
              (agent-workspace-select (agent-workspace-agent "ken" project) t)
              (disable-theme 'agent-workspace-test-light)
              (enable-theme 'agent-workspace-test-dark)
              (agent-workspace-test-due-timers)
              (should (= drawn 1))
              (agent-workspace--extra-open app 'gauges)
              (should (= drawn 2)))))
      (agent-workspace-pane-remove 'gauges))))

(ert-deftest agent-workspace-app-theme/the-activity-feed ()
  "The Activity panel open: its feed and its header line."
  (agent-workspace-test-theme "feed"
    (agent-workspace--activity-pane-open app)
    (let ((feed (agent-workspace--room-buffer project)))
      (agent-workspace-test-theme--follows (agent-workspace-test-theme--part "feed" feed)
                                           (agent-workspace-test-theme--part "header" feed t)))))

(ert-deftest agent-workspace-app-theme/the-compose-line ()
  "The line below the Activity feed: its prompt, an overlay's, who it goes to."
  (agent-workspace-test-theme "compose"
    (agent-workspace-select (agent-workspace-agent "ada" project) t)
    (agent-workspace--activity-pane-open app)
    (let ((compose (agent-workspace--compose-buffer project)))
      (should (get-buffer-window compose))
      (agent-workspace-test-theme--follows
       (cons "prompt" (lambda ()
                        (overlay-get (buffer-local-value 'agent-workspace--compose-prompt compose)
                                     'before-string)))))))

(defun agent-workspace-test-theme--read (project)
  "PROJECT's p-1 read below its list, ada's: the reader's buffer."
  (let ((buffer (agent-workspace--reader-show project "p-1")))
    (with-current-buffer buffer
      (setq agent-workspace--reader-data
            (list :issue `((id . "p-1") (title . "Fix the lexer") (status . "in_progress") (issue_type . "bug")
                           (priority . 1) (assignee . "ada") (labels . ("builder" "flow:ticket"))
                           (description . ,(mapconcat (lambda (i) (format "Line %d.\n" i)) (number-sequence 1 60) "\n")))))
      (agent-workspace--reader-draw buffer))
    buffer))

(ert-deftest agent-workspace-app-theme/the-issue-reader ()
  "The issue read below the list."
  (agent-workspace-test-theme "reader"
    (agent-workspace-test-theme--follows
     (agent-workspace-test-theme--part "reader" (agent-workspace-test-theme--read project)))))

(ert-deftest agent-workspace-app-theme/the-minimap ()
  "The minimap's lanes, with no lane doing anything."
  (agent-workspace-test-theme "minimap"
    (agent-workspace-test-theme--follows
     (agent-workspace-test-theme--part "minimap" (window-buffer (agent-workspace--minimap-window project))))))

(ert-deftest agent-workspace-app-theme/the-branches ()
  "The branches to merge, drawn from the rows worked out already: git isn't
asked again."
  (agent-workspace-test-theme "branches"
    (let ((asked 0))
      (cl-letf (((symbol-function 'agent-workspace-branches-to-merge)
                 (lambda (&rest _)
                   (cl-incf asked)
                   (list (list :branch "agent/ada" :agent (agent-workspace-agent "ada" project) :name "ada"
                               :ahead 2 :behind 0 :merges 'clean)))))
        (agent-workspace-branches)
        (setq asked 0)
        (agent-workspace-test-theme--follows
         (agent-workspace-test-theme--part "branches" (agent-workspace--branches-find project)))
        (should (= asked 0))))))

(ert-deftest agent-workspace-app-theme/a-tab-s-avatar ()
  "A tab's start for a file of an agent's worktree: made anew when asked."
  (agent-workspace-test-theme "tab"
    (let ((ada (agent-workspace-agent "ada" project)))
      (agent-workspace-worktree-ensure ada)
      (with-temp-buffer
        (setq buffer-file-name (expand-file-name "a.el" (agent-workspace-agent-worktree ada)))
        (let ((file (current-buffer)))
          (agent-workspace-test-theme--follows
           (cons "tab" (lambda () (agent-workspace-tab-prefix file)))))
        (setq buffer-file-name nil)))))

(ert-deftest agent-workspace-app-theme/the-lanes-under-treemacs ()
  "The app left, its lanes under treemacs: drawn again there."
  (agent-workspace-test-theme "lanes"
    (agent-workspace-leave t)
    (let ((treemacs (display-buffer-in-side-window (get-buffer-create " *Treemacs-Scoped-Buffer-test*")
                                                   '((side . left) (slot . -1) (window-width . 35)))))
      (cl-letf (((symbol-function 'treemacs-get-local-window)
                 (lambda () (and (window-live-p treemacs) treemacs)))
                ((symbol-function 'treemacs-current-workspace) (lambda () 'workspace))
                ((symbol-function 'treemacs-workspace->projects) (lambda (_) (list 'project)))
                ((symbol-function 'treemacs-project->path) (lambda (_) (directory-file-name project))))
        (unwind-protect
            (progn
              (agent-workspace--sidebar-sync)
              (should-not (agent-workspace--shown-p app))
              (agent-workspace-test-theme--follows
               (agent-workspace-test-theme--part
                "lanes" (window-buffer (agent-workspace--sidebar-window (selected-frame))))))
          (delete-window treemacs)
          (agent-workspace--sidebar-sync))))))

;; ====== HIDDEN MEANWHILE ======

(ert-deftest agent-workspace-app-theme/a-part-hidden-meanwhile ()
  "A pane folded as the theme changes, then opened; the app left with it
open, then come back to: in the new colours, its figures the same."
  (agent-workspace-test-theme "hidden"
    (cl-flet ((coloured (buffer header)
                (append (agent-workspace-test-theme--colours (agent-workspace-test-theme--header buffer))
                        (unless (eq header 'only)
                          (agent-workspace-test-theme--colours (agent-workspace-test-theme--drawn buffer))))))
      (pcase-dolist (`(,open ,buffer ,header)
                     (list (list #'agent-workspace--pulse-open (agent-workspace--pulse-buffer project) nil)
                           (list #'agent-workspace--flow-pane-open (agent-workspace--flow-pane-buffer project) nil)
                           (list #'agent-workspace--monitors-open (agent-workspace--monitors-buffer project) 'only)
                           (list #'agent-workspace--activity-pane-open (agent-workspace--room-feed project) nil)))
        (pcase-dolist (`(,hide ,show)
                       (list (list (lambda () (agent-workspace-select (agent-workspace-agent "ken" project) t))
                                   (lambda () (funcall open app)))
                             (list (lambda () (agent-workspace-leave t))
                                   (lambda () (agent-workspace-open t)))))
          (ert-info ((buffer-name buffer))
            (disable-theme 'agent-workspace-test-light)
            (enable-theme 'agent-workspace-test-dark)
            (funcall open app)
            (agent-workspace-test-due-timers)
            (let ((old (coloured buffer header)))
              (should old)
              (funcall hide)
              (should-not (get-buffer-window buffer))
              (agent-workspace-test-theme--switch)
              (funcall show)
              ;; Batch Emacs doesn't redisplay: the feed, stale, is drawn as
              ;; its window shows it.
              (with-current-buffer buffer
                (run-hook-with-args 'window-buffer-change-functions (get-buffer-window buffer)))
              (let ((new (coloured buffer header)))
                (should new)
                (should-not (seq-intersection old new))))))))))

;; ====== ONCE ======

(ert-deftest agent-workspace-app-theme/each-part-drawn-once ()
  "A theme disabled, another enabled, the hook run again: each part drawn
once, each bar too; the Activity feed folded, then open."
  (agent-workspace-test-theme "once"
    (agent-workspace-test-theme--read project)
    (dolist (open (list #'agent-workspace--pulse-open #'agent-workspace--flow-pane-open
                        #'agent-workspace--monitors-open #'agent-workspace--activity-pane-open))
      (disable-theme 'agent-workspace-test-light)
      (enable-theme 'agent-workspace-test-dark)
      (funcall open app)
      (agent-workspace-test-due-timers)
      (let* ((drawn nil)
             (functions '(agent-workspace--bar-draw agent-workspace--pulse-draw agent-workspace--flow-pane-draw
                          agent-workspace--monitors-draw agent-workspace--issues-redraw agent-workspace--minimap-draw
                          agent-workspace--sidebar-draw agent-workspace--reader-draw agent-workspace--room-redraw
                          agent-workspace--compose-prompt-draw))
             (advice (mapcar (lambda (function)
                               (cons function (lambda (&rest args) (push (cons function args) drawn))))
                             functions)))
        (unwind-protect
            (progn
              (pcase-dolist (`(,function . ,its) advice) (advice-add function :before its))
              (disable-theme 'agent-workspace-test-dark)
              (enable-theme 'agent-workspace-test-light)
              (run-hook-with-args 'enable-theme-functions 'user)
              (should-not drawn)
              (agent-workspace-test-due-timers))
          (pcase-dolist (`(,function . ,its) advice) (advice-remove function its)))
        (ert-info ((format "%s: %S" open (mapcar #'car drawn)))
          (should (assq 'agent-workspace--bar-draw drawn))
          (should (assq 'agent-workspace--reader-draw drawn))
          (should (assq 'agent-workspace--minimap-draw drawn))
          (should (assq 'agent-workspace--compose-prompt-draw drawn))
          (should (equal (length drawn) (length (seq-uniq drawn)))))))))

;; ====== THE PLACES KEPT ======

(ert-deftest agent-workspace-app-theme/the-places-kept ()
  "The feed and the reader read back in, the flow's pane too: the cursor and
the window's start stay on their lines, the selected window selected."
  (agent-workspace-test-theme "places"
    (dotimes (i 80) (agent-workspace-room-post project :kind 'note :agent "ada" :text (format "note %02d" i)))
    (cl-flet ((place (buffer)
                (let ((window (get-buffer-window buffer)))
                  (with-current-buffer buffer
                    (mapcar (lambda (pos) (save-excursion
                                            (goto-char pos)
                                            (list (line-number-at-pos) (current-column)
                                                  (buffer-substring-no-properties (pos-bol) (pos-eol)))))
                            (list (window-start window) (window-point window))))))
              (put (buffer start line)
                (let ((window (get-buffer-window buffer)))
                  (with-current-buffer buffer
                    (save-excursion
                      (goto-char (point-min))
                      (forward-line start)
                      (set-window-start window (point))
                      (forward-line (- line start))
                      (set-window-point window (min (+ (point) 3) (pos-eol))))))))
      (let ((reader (agent-workspace-test-theme--read project)))
        (agent-workspace--activity-pane-open app)
        (let ((feed (agent-workspace--room-buffer project)))
          (put feed 20 25)
          (put reader 12 15)
          (let ((before (list (place feed) (place reader)))
                (selected (selected-window)))
            (agent-workspace-test-theme--switch)
            (should (equal (list (place feed) (place reader)) before))
            (should (eq (selected-window) selected)))))
      (agent-workspace--flow-pane-open app)
      (let ((pane (agent-workspace--flow-pane-buffer project)))
        (put pane 4 6)
        (let ((before (place pane)))
          (disable-theme 'agent-workspace-test-light)
          (enable-theme 'agent-workspace-test-dark)
          (agent-workspace-test-due-timers)
          (should (equal (place pane) before)))))))

(provide 'agent-workspace-app-theme-tests)

;;; agent-workspace-app-theme-tests.el ends here
