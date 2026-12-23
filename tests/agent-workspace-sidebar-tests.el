;;; agent-workspace-sidebar-tests.el --- Tests for Agent workspace: sidebar  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-sidebar.el: the crew under treemacs once you've left
;; the app. Its lanes at treemacs's widths (too narrow for their words: more
;; cells in their place, the │ lined up, the state's glyph at the edge, the
;; words on hover; never past the edge); shown under treemacs's window while it
;; shows the crew's project, gone when it's hidden or on another project, not
;; in the crew's frame; the mode line's tally meanwhile; RET on a lane. treemacs
;; stood in for (its window, its project); agents' sessions plain buffers (no
;; agent runs); bd not run.

;;; Code:

(require 'agent-workspace-test-helper)

(setenv "GIT_CONFIG_GLOBAL" "/dev/null")
(setenv "GIT_CONFIG_NOSYSTEM" "1")

;; ====== HELPERS ======

(defun agent-workspace-test-sidebar--project (name)
  "A git repository NAME in the temp folder, with a commit: its folder."
  (let ((dir (file-name-as-directory (expand-file-name (concat "aws/" name) agent-workspace-test-tmp))))
    (when (file-exists-p dir) (delete-directory dir t))
    (make-directory (expand-file-name "src" dir) t)
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q" "-b" "main")
      (write-region "(a)\n" nil "src/a.el")
      (call-process "git" nil nil nil "add" ".")
      (call-process "git" nil nil nil "-c" "user.name=Test" "-c" "user.email=test@example.com"
                    "commit" "-q" "-m" "first"))
    (file-name-as-directory (file-truename dir))))

(defvar agent-workspace-test-sidebar--treemacs nil
  "(WINDOW . PATH): treemacs as it's stood in for: its window, the project
it shows; nil, hidden.")

(defmacro agent-workspace-test-sidebar (name &rest body)
  "BODY in a new project NAME (`project'), its crew made, no app before or
after; agents' sessions plain buffers, at the desk; treemacs stood in for
\(`agent-workspace-test-sidebar--treemacs')."
  (declare (indent 1))
  `(agent-workspace-test-with-reset
     (let* ((project (agent-workspace-test-sidebar--project ,name))
            (default-directory project)
            (agent-workspace--crews (make-hash-table :test #'equal))
            (agent-workspace--apps (make-hash-table :test #'equal))
            (agent-workspace--activity (make-hash-table :test #'eq :weakness 'key))
            (agent-workspace--sidebar-projects (make-hash-table :test #'equal))
            (agent-workspace--sidebar-timers (make-hash-table :test #'equal))
            (agent-workspace--sidebar-stale (make-hash-table :test #'equal))
            (agent-workspace-minimap nil)
            (agent-workspace-test-sidebar--treemacs nil))
       (agent-workspace-test-frame-size 160 40)
       (cl-letf (((symbol-function 'agent-workspace--start)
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
                 ((symbol-function 'treemacs-get-local-window)
                  (lambda () (and agent-workspace-test-sidebar--treemacs (window-live-p (car agent-workspace-test-sidebar--treemacs))
                                  (car agent-workspace-test-sidebar--treemacs))))
                 ((symbol-function 'treemacs-current-workspace) (lambda () 'workspace))
                 ((symbol-function 'treemacs-workspace->projects) (lambda (_) (list 'project)))
                 ((symbol-function 'treemacs-project->path) (lambda (_) (cdr agent-workspace-test-sidebar--treemacs))))
         (unwind-protect (progn ,@body)
           (when (agent-workspace--app project) (agent-workspace--close-app project))
           (agent-workspace-close-all)
           (agent-workspace--sidebar-sync))))))

(defun agent-workspace-test-sidebar--treemacs-show (path)
  "treemacs shown on the left, on PATH: its window."
  (let ((window (or (car-safe agent-workspace-test-sidebar--treemacs)
                    (display-buffer-in-side-window (get-buffer-create " *Treemacs-Scoped-Buffer-test*")
                                                   '((side . left) (slot . -1) (window-width . 35))))))
    (setq agent-workspace-test-sidebar--treemacs (cons window (directory-file-name path)))
    (agent-workspace--sidebar-sync)
    window))

(defun agent-workspace-test-sidebar--treemacs-hide ()
  (when (window-live-p (car-safe agent-workspace-test-sidebar--treemacs))
    (delete-window (car agent-workspace-test-sidebar--treemacs)))
  (setq agent-workspace-test-sidebar--treemacs nil)
  (agent-workspace--sidebar-sync))

(defun agent-workspace-test-sidebar--tool (agent kind)
  "AGENT's tool call of KIND (ACP's)."
  (agent-workspace--activity-event
   agent `((:event . tool-call-update) (:data . ((:tool-call . ((:kind . ,kind))))))))

(defun agent-workspace-test-sidebar--bar-column (lane)
  "Where LANE's │ goes: the space before it, aligned."
  (get-text-property (1- (string-search "│" lane)) 'display lane))

;; ====== ITS LINES ======

(ert-deftest agent-workspace-sidebar/the-minimap-s-lines ()
  "Under treemacs, the minimap's lines as the app shows them (doom-pbk.127):
a lane each (its minutes, │, its state's glyph, where it is now; a quiet
agent's all ·, no name), nothing under them, cut to treemacs's width,
never past it; the lane's agent for RET and a click (doom-pbk.130). Now one
minute throughout: a minute turning between ada's edit and the drawing put
its edit a slot early, rightly (\" ▌A ⚙ ···+· │\", now and then in a full run:
doom-pbk.165). treemacs's 35 columns too narrow for the words: none, the
cells that fit in their place, the state's glyph at the edge, the words on
hover (doom-pbk.232)."
  (agent-workspace-test-sidebar "lanes"
	     (let* ((ada (agent-workspace-create :role "builder" :name "ada"))
		    (_ken (agent-workspace-create :role "builder" :name "ken"))
		    (minute (agent-workspace--minute)))
	       (cl-letf (((symbol-function 'agent-workspace--minute)
			  (lambda (&optional time) (if time (floor time 60) minute))))
		 (setf (agent-workspace-agent-state ada) 'working)
		 (agent-workspace-test-sidebar--tool ada "edit")
		 (agent-workspace-open t)
		 (agent-workspace-leave)
		 (agent-workspace-test-sidebar--treemacs-show project)
		 (let* ((window (agent-workspace--sidebar-window (selected-frame)))
			(text (with-current-buffer (window-buffer window) (buffer-string))))
		   (should (equal (substring-no-properties text)
				  (concat (mapconcat #'substring-no-properties
						     (agent-workspace-minimap-text project (1- (window-body-width window)))
						     "\n")
					  "\n")))
		   (should (string-match-p "\\` ▌A ⚙   ·+\\+ │" text))
		   (let ((cells (agent-workspace--minimap-cells (1- (window-body-width window)))))
		     (should-not (cdr cells))
		     (should (> (car cells) agent-workspace-activity-minutes))
		     (should (string-match-p (format "\n ▌K ⚙   %s │ ○ ?\n" (make-string (car cells) ?·)) text)))
		   (should (equal (get-text-property (string-search "○" text) 'help-echo text) "at the desk"))
		   (should-not (string-search "ken" text))
		   ;; Its two lanes, then its padding, a terminal's: a blank line.
		   (should (= (length (split-string text "\n")) 3))
		   (dolist (line (split-string text "\n"))
		     (should (< (string-width line) (window-body-width window))))
		   (should (eq (get-text-property 1 'agent-workspace-minimap-agent text) ada)))))))

;; ====== SHOWN UNDER TREEMACS ======

(ert-deftest agent-workspace-sidebar/under-treemacs-while-it-shows-the-crew ()
  "The app left: treemacs on the crew's project, its lanes under it (as wide,
a line each and its header); the mode line's tally leaves this frame. treemacs
on another project, or hidden: gone, the tally (what needs you) back. Not
while the crew isn't open, nor in the crew's own frame."
  (agent-workspace-test-sidebar "under"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (other (agent-workspace-test-sidebar--project "elsewhere")))
      (agent-workspace-create :role "builder" :name "ken")
      ;; No crew open: nothing.
      (agent-workspace-test-sidebar--treemacs-show project)
      (should-not (agent-workspace--sidebar-window (selected-frame)))
      (agent-workspace-open t)
      ;; In the crew's own frame: nothing.
      (should (frame-parameter nil 'agent-workspace))
      (agent-workspace--sidebar-sync)
      (should-not (agent-workspace--sidebar-window (selected-frame)))
      (agent-workspace-leave)
      (agent-workspace-test-sidebar--treemacs-show project)
      (let ((window (agent-workspace--sidebar-window (selected-frame)))
            (treemacs (car agent-workspace-test-sidebar--treemacs)))
        (should window)
        (should (eq (window-in-direction 'below treemacs t) window))
        (should (= (window-total-width window) (window-total-width treemacs)))
        ;; Its header line, a lane each, its padding (a terminal's: a line
        ;; under them).
        (should (= (window-total-height window) 4))
        (should (string-search "▌K" (with-current-buffer (window-buffer window) (buffer-string))))
        (with-selected-window window
          (should (string-match-p "CREW · under" (substring-no-properties (agent-workspace--sidebar-header)))))
        ;; Its tally isn't in this frame's mode line.
        (setf (agent-workspace-agent-state ada) 'hand)
        (should (equal (agent-workspace--tally-mode-line) "")))
      ;; treemacs on another project: gone, its tally back.
      (agent-workspace-test-sidebar--treemacs-show other)
      (should-not (agent-workspace--sidebar-window (selected-frame)))
      (should (string-match-p "!1" (agent-workspace--tally-mode-line)))
      ;; Back on the crew's, then hidden: gone, no timer left.
      (agent-workspace-test-sidebar--treemacs-show project)
      (should (agent-workspace--sidebar-window (selected-frame)))
      (agent-workspace-test-sidebar--treemacs-hide)
      (should-not (agent-workspace--sidebar-window (selected-frame)))
      (agent-workspace-test-sidebar--tool ada "edit")
      (agent-workspace--changed ada 'state)
      (should (= (hash-table-count agent-workspace--sidebar-timers) 0)))))

(ert-deftest agent-workspace-sidebar/drawn-again-as-agents-change ()
  "Shown: a change drawn again in a moment (a timer), a new agent a line
more (its window taller), a loop turned on its ↻; no agent doing
anything: no redraw at the next minute (a lane of dots doesn't change)."
  (agent-workspace-test-sidebar "drawn"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-open t)
    (agent-workspace-leave)
    (agent-workspace-test-sidebar--treemacs-show project)
    (let ((window (agent-workspace--sidebar-window (selected-frame)))
          (ken nil))
      (should (= (window-total-height window) 3))
      (setq ken (agent-workspace-create :role "builder" :name "ken"))
      (should (gethash project agent-workspace--sidebar-timers))
      (agent-workspace--sidebar-draw project)
      (should (= (window-total-height window) 4))
      (should (string-search "▌K ⚙   " (with-current-buffer (window-buffer window) (buffer-string))))
      (should-not (gethash project agent-workspace--sidebar-timers))
      (setf (agent-workspace-agent-loop ken) t)
      (agent-workspace--changed ken 'loop)
      (should (gethash project agent-workspace--sidebar-timers))
      (agent-workspace--sidebar-draw project)
      (should (string-search "▌K ⚙ ↻ " (with-current-buffer (window-buffer window) (buffer-string)))))))

(ert-deftest agent-workspace-sidebar/role-files-checked-once-a-second ()
  "A draw under treemacs checks the role files once, however many lanes
take their glyphs from roles; another within the second, not at all; a
second on, once again (doom-ijuj.6: each glyph, and the lanes' order,
listed the role folders and read every file's time)."
  (agent-workspace-test-sidebar "roles-once"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (kim (agent-workspace-create :role "reviewer" :name "kim"))
          (checked 0)
          (aged (lambda () (setf (nth 3 (gethash project agent-workspace--roles-cache)) (- (float-time) 5)))))
      (agent-workspace-open t)
      (agent-workspace-leave)
      (agent-workspace-test-sidebar--treemacs-show project)
      (setf (agent-workspace-agent-state ada) 'working
            (agent-workspace-agent-state kim) 'working)
      (funcall aged)
      (cl-letf* ((role-files (symbol-function 'agent-workspace--role-files))
                 ((symbol-function 'agent-workspace--role-files)
                  (lambda (&rest args) (cl-incf checked) (apply role-files args))))
        (agent-workspace--sidebar-draw project)
        (should (= checked 1))
        (agent-workspace--sidebar-draw project)
        (should (= checked 1))
        (funcall aged)
        (agent-workspace--sidebar-draw project)
        (should (= checked 2))))))

(ert-deftest agent-workspace-sidebar/drawn-again-when-its-windows-are-put-back ()
  "Its windows taken away (another workspace: treemacs and the lanes gone)
and put back as they were (that workspace's windows restored, not shown
again by us): what changed meanwhile drawn, not the lanes as they were
left. ada done, then seen in the app (at the desk) while they were away:
the lanes said done until something else changed. Its state's glyph
\(treemacs's 35 columns have no room for its words), ✓ then ○."
  (agent-workspace-test-sidebar "back"
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (agent-workspace-open t)
      (agent-workspace-leave)
      (agent-workspace--set-state ada 'done)
      (agent-workspace-test-sidebar--treemacs-show project)
      (let ((buffer (window-buffer (agent-workspace--sidebar-window (selected-frame))))
            (config (current-window-configuration)))
        (should (string-search "│ ✓" (with-current-buffer buffer (buffer-string))))
        ;; Another workspace: no treemacs, no lanes.
        (delete-window (car agent-workspace-test-sidebar--treemacs))
        (agent-workspace--sidebar-sync)
        (should-not (agent-workspace--sidebar-window (selected-frame)))
        ;; Seen in the app meanwhile: at the desk; nothing shows the lanes,
        ;; no redraw to come.
        (agent-workspace--set-state ada 'desk)
        (should-not (gethash project agent-workspace--sidebar-timers))
        ;; Back: its windows put back as they were.
        (set-window-configuration config)
        (agent-workspace--sidebar-sync)
        (should (eq (window-buffer (agent-workspace--sidebar-window (selected-frame))) buffer))
        (with-current-buffer buffer
          (should-not (string-search "│ ✓" (buffer-string)))
          (should (string-search "│ ○" (buffer-string))))))))

(ert-deftest agent-workspace-sidebar/as-tall-as-the-minimap-s-lanes ()
  "Under treemacs as tall as the minimap: its header line, a line an agent,
nothing under them (quiet agents' too), its padding (a terminal's: a blank
line under them), the cursor on a lane; twelve agents, 10 lanes
\(`agent-workspace-minimap-lines'), nothing under them, the wheel scrolling
the lanes (doom-pbk.139). Whatever made
it otherwise, back to that as its frame's windows change: treemacs quit and shown again at once (a workspace switch: its new
window split from the crew's, half each), a border dragged (doom-pbk.127)."
  (agent-workspace-test-sidebar "tall"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-open t)
    (agent-workspace-leave)
    (agent-workspace-test-sidebar--treemacs-show project)
    (let ((window (agent-workspace--sidebar-window (selected-frame))))
      (should (= (window-total-height window) 3))
      (with-current-buffer (window-buffer window)
        (should (string-match-p "│ ○ ?\n\\'" (buffer-string)))
        (should (get-text-property (window-point window) 'agent-workspace-minimap-agent)))
      ;; treemacs quit and shown again, nothing in between (treemacs--change-
      ;; buffer-on-scope-change): the crew's window the whole column, then
      ;; split, half each.
      (delete-window (car agent-workspace-test-sidebar--treemacs))
      (setcar agent-workspace-test-sidebar--treemacs (display-buffer-in-side-window
                                   (get-buffer-create " *Treemacs-Scoped-Buffer-test*")
                                   '((side . left) (slot . -1) (window-width . 35))))
      (should (> (window-total-height window) 10))
      (agent-workspace--sidebar-sync)
      (should (eq (agent-workspace--sidebar-window (selected-frame)) window))
      (should (= (window-total-height window) 3))
      ;; A border dragged: back.
      (window-resize window 6 nil t)
      (should (= (window-total-height window) 9))
      (agent-workspace--sidebar-sync)
      (should (= (window-total-height window) 3))
      ;; Twelve agents: 10 lanes, then it scrolls.
      (pcase-dolist (`(,name ,role) '(("bo" "builder") ("cy" "builder") ("di" "builder") ("ed" "investigator")
                                      ("sam" "investigator") ("kim" "reviewer") ("fay" "reviewer")
                                      ("gus" "tester") ("hal" "tester") ("ivy" "designer") ("jo" "planner")))
        (agent-workspace-create :role role :name name))
      (agent-workspace--sidebar-draw project)
      (should (= (window-total-height window) 12))
      (should (= (agent-workspace--lanes project) 10))
      (cl-flet ((first-lane ()
                  (with-current-buffer (window-buffer window)
                    (agent-workspace-agent-name (get-text-property (point-min) 'agent-workspace-minimap-agent)))))
        (with-current-buffer (window-buffer window)
          (should (= (count-lines (point-min) (point-max)) 10))
          (should (string-match-p "│ ○ ?\n\\'" (buffer-string))))
        (should (equal (first-lane) "ada"))
        ;; The wheel: the lanes from the second, nothing under them.
        (agent-workspace-lanes-wheel `(wheel-down (,window ,(window-point window) (0 . 0) 0)))
        (should (equal (first-lane) "bo"))
        (with-current-buffer (window-buffer window)
          (should (= (count-lines (point-min) (point-max)) 10))
          (should (string-match-p "│ ○ ?\n\\'" (buffer-string)))
          (should (get-text-property (window-point window) 'agent-workspace-minimap-agent))))
      ;; ada edits: as tall.
      (agent-workspace-test-sidebar--tool (agent-workspace-agent "ada" project) "edit")
      (agent-workspace--sidebar-draw project)
      (should (= (window-total-height window) 12)))))

(ert-deftest agent-workspace-sidebar/treemacs-gives-and-takes ()
  "An agent more, taller; one forgotten, shorter: treemacs's window giving
and taking it; another's window under it (a workflow's runs, slot 2)
keeping its height."
  (agent-workspace-test-sidebar "against"
    (agent-workspace-create :role "builder" :name "ada")
    (agent-workspace-open t)
    (agent-workspace-leave)
    (agent-workspace-test-sidebar--treemacs-show project)
    (let* ((window (agent-workspace--sidebar-window (selected-frame)))
           (treemacs (car agent-workspace-test-sidebar--treemacs))
           (runs (display-buffer-in-side-window (get-buffer-create " *runs stand-in*")
                                                '((side . left) (slot . 2) (window-height . 4)))))
      (agent-workspace--sidebar-sync)
      ;; Its height kept, as the runs' window does (agent-workflow's).
      (window-preserve-size runs nil t)
      (let ((runs-height (window-pixel-height runs))
            (column (+ (window-pixel-height treemacs) (window-pixel-height window))))
        (should (equal (mapcar (lambda (w) (nth 1 (window-pixel-edges w))) (list treemacs window runs))
                       (sort (mapcar (lambda (w) (nth 1 (window-pixel-edges w))) (list treemacs window runs)) #'<)))
        (should (= (window-total-height window) 3))
        (let ((bo (agent-workspace-create :role "builder" :name "bo")))
          (agent-workspace--sidebar-draw project)
          (should (= (window-total-height window) 4))
          (should (= (window-pixel-height runs) runs-height))
          (should (= (+ (window-pixel-height treemacs) (window-pixel-height window)) column))
          (agent-workspace-forget bo 'remove)
          (agent-workspace--sidebar-draw project)
          (should (= (window-total-height window) 3))
          (should (= (window-pixel-height runs) runs-height))
          (should (= (+ (window-pixel-height treemacs) (window-pixel-height window)) column)))))))

(ert-deftest agent-workspace-sidebar/a-folder-made-a-repository ()
  "treemacs on a folder before it's a git repository: no crew there; git
init, a commit, its crew opened and left: its lanes under treemacs
\(doom-pbk.156: no repository kept for good, no lanes)."
  (agent-workspace-test-sidebar "later"
    (let ((dir (file-name-as-directory (make-temp-file (agent-workspace-test-tmp-file "aws-later-") t))))
      (should-not (agent-workspace--sidebar-project-of (directory-file-name dir)))
      (let ((default-directory dir))
        (call-process "git" nil nil nil "init" "-q" "-b" "main")
        (write-region "hello\n" nil "README")
        (call-process "git" nil nil nil "add" "README")
        (call-process "git" nil nil nil "-c" "user.name=T" "-c" "user.email=t@t" "commit" "-q" "-m" "first")
        (agent-workspace-create :role "builder" :name "ada")
        (agent-workspace-open t)
        (agent-workspace-leave))
      (should (equal (agent-workspace--sidebar-project-of (directory-file-name dir)) (agent-workspace--root dir)))
      (agent-workspace-test-sidebar--treemacs-show dir)
      (should (agent-workspace--sidebar-window (selected-frame)))
      (agent-workspace-test-sidebar--treemacs-hide)
      (let ((default-directory dir))
        (when (agent-workspace--app dir) (agent-workspace--close-app dir))))))

(ert-deftest agent-workspace-sidebar/ret-opens-the-app-its-agent-selected ()
  (agent-workspace-test-sidebar "ret"
    (let ((_ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken"))
          (opened nil)
          (selected nil))
      (agent-workspace-open t)
      (agent-workspace-leave)
      (agent-workspace-test-sidebar--treemacs-show project)
      (cl-letf (((symbol-function 'agent-workspace-open) (lambda (&rest _) (setq opened default-directory)))
                ((symbol-function 'agent-workspace-select) (lambda (agent &rest _) (setq selected agent))))
        (with-current-buffer (window-buffer (agent-workspace--sidebar-window (selected-frame)))
          (goto-char (point-min))
          (search-forward "▌K")
          (should (eq (key-binding (kbd "RET")) #'agent-workspace-sidebar-open))
          (agent-workspace-sidebar-open)))
      (should (equal opened project))
      (should (eq selected ken)))))

;; ====== THE TALLY ======

(ert-deftest agent-workspace-sidebar/the-mode-line-s-tally ()
  "Elsewhere, the mode line says what needs you: hands raised, done, stuck
\(not who works); all: who works too; nil: nothing."
  (agent-workspace-test-sidebar "tally"
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (ken (agent-workspace-create :role "builder" :name "ken")))
      (agent-workspace-open t)
      (agent-workspace-leave)
      (setf (agent-workspace-agent-state ada) 'working
            (agent-workspace-agent-state ken) 'done)
      (let ((agent-workspace-mode-line-tally 'needs-you))
        (should (equal (substring-no-properties (agent-workspace--tally-mode-line)) " ✓1 ")))
      (let ((agent-workspace-mode-line-tally 'all))
        (should (string-match-p "1 ✓1" (substring-no-properties (agent-workspace--tally-mode-line)))))
      (let ((agent-workspace-mode-line-tally nil))
        (should-not (agent-workspace--tally-mode-line)))
      (setf (agent-workspace-agent-state ken) 'desk)
      (should (equal (agent-workspace--tally-mode-line) "")))))

(provide 'agent-workspace-sidebar-tests)

;;; agent-workspace-sidebar-tests.el ends here
